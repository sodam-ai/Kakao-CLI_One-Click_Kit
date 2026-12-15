# README 변환기(tools\Build-Readme.ps1)와 README 4종(한글/영문 x md/html)을 검사한다.
# 이 시험은 문서가 거짓말을 하지 못하게 한다: 시험 개수·명령 상태·버전·링크·한글/영문 구조가 실제와 같아야 통과한다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Config')
. (Join-Path $here '_Load.ps1')
. (Join-Path $kitRoot 'tools\Build-Readme.ps1')

function Join-Lines([string[]]$Lines) { return ($Lines -join "`n") }
function Get-Flat([string]$Html) { return ($Html -replace "`r?`n", '') }
function Read-Utf8([string]$Path) { return [System.IO.File]::ReadAllText($Path, (New-Object System.Text.UTF8Encoding($false))) }
# 코드 블록(``` ... ```) 안은 표·목록·제목 세기에서 뺀다.
function Remove-CodeBlocks([string]$Text) { return [regex]::Replace($Text, '(?ms)^```.*?^```[ \t]*$', '') }

# K-075 PR 01: CHANGELOG 머리줄은 `## vX.Y.Z (YYYY-MM-DD, 시험판 게시됨)` 또는 `## vX.Y.Z (YYYY-MM-DD, 시험판 병합 뒤 게시 예정)` 하나뿐이다.
# "게시됨" = 이미 GitHub Releases 에 시험판으로 올라간 버전, "병합 뒤 게시 예정" = 후보판(병합된 뒤 게시한다). 파일만 읽고 네트워크는 쓰지 않는다.
$changelogPath = Join-Path $kitRoot 'CHANGELOG.md'
$changelogHeading = '^## v(\d+\.\d+\.\d+) \((\d{4}-\d{2}-\d{2}), 시험판 (게시됨|병합 뒤 게시 예정)\)$'
function Get-ChangelogEntries([string]$Text) {
    $out = @()
    foreach ($raw in ($Text -split "`n")) {
        $line = $raw.TrimEnd()
        if ($line -notmatch '^## v') { continue }
        $m = [regex]::Match($line, $changelogHeading)
        if ($m.Success) { $out += [pscustomobject]@{ Ok = $true; Version = [version]$m.Groups[1].Value; Marker = $m.Groups[3].Value; Line = $line } }
        else { $out += [pscustomobject]@{ Ok = $false; Version = $null; Marker = ''; Line = $line } }
    }
    return $out
}
# 게시됨 으로 적힌 가장 높은 버전(없으면 $null).
function Get-PublishedVersion([string]$Text) {
    $p = @(@(Get-ChangelogEntries $Text) | Where-Object { $_.Ok -and $_.Marker -eq '게시됨' } | Sort-Object Version -Descending)
    if ($p.Count -eq 0) { return $null }
    return $p[0].Version
}
# K-075 PR 01 재작업: 설명서 머리말(맨 위 14줄)에는 후보판 상태 문구가 정확히 하나 있어야 한다.
#  후보판 없음 -> "후보판 없음(키트 버전 X 은 이미 게시됨)" / "no candidate (kit version X is already published)"
#  후보판 있음 -> "후보판 vX 은 병합 뒤 게시 예정(아직 게시 안 됨)" / "candidate vX is to be published after the merge (not published yet)"
function Get-CandidateStatus([string]$Text, [string]$Lang) {
    $head = (($Text -split "`n") | Select-Object -First 14) -join "`n"
    if ($Lang -eq 'ko') {
        $none = '후보판 없음\(키트 버전 (\d+\.\d+\.\d+) 은 이미 게시됨\)'
        $cand = '후보판 v(\d+\.\d+\.\d+) 은 병합 뒤 게시 예정\(아직 게시 안 됨\)'
    } else {
        $none = 'no candidate \(kit version (\d+\.\d+\.\d+) is already published\)'
        $cand = 'candidate v(\d+\.\d+\.\d+) is to be published after the merge \(not published yet\)'
    }
    $n = @([regex]::Matches($head, $none)); $c = @([regex]::Matches($head, $cand))
    if ($n.Count -eq 1 -and $c.Count -eq 0) { return [pscustomobject]@{ Kind = 'none'; Version = $n[0].Groups[1].Value } }
    if ($c.Count -eq 1 -and $n.Count -eq 0) { return [pscustomobject]@{ Kind = 'candidate'; Version = $c[0].Groups[1].Value } }
    return [pscustomobject]@{ Kind = 'invalid'; Version = '' }
}
# 머리말의 고정 후보판 문구(Get-CandidateStatus 가 읽는 것과 같은 글자).
function Get-CandidatePhrase([string]$Version, [string]$Lang) {
    if ($Lang -eq 'ko') { return ('후보판 v' + $Version + ' 은 병합 뒤 게시 예정(아직 게시 안 됨)') }
    return ('candidate v' + $Version + ' is to be published after the merge (not published yet)')
}
# 설명서에 나오는 다른 프로그램의 3마디 번호(키트 버전이 아님): Windows 빌드, Pester, 검사 도구. 새로 생기면 시험이 실패하므로 사람이 확인해 이 목록에 더한다.
$otherProgramVersions = @('10.0.26300', '3.4.0', '1.24.0')
# 후보판일 때 높은 번호(=키트 버전 H)가 나와도 되는 자리. 자리마다 모양(정규식)과 허용 횟수 상한(현재 설명서의 실제 개수)을 고정한다.
#  머리말 "키트 버전 H(시험판, " 1곳, 버전 출력 예시 "카카오톡 키트 H"(원본 md 는 모양 셋: 줄 전체 / `…` 안 / "…" 안, 영문 설명서는 "(KakaoTalk Kit H)" 1곳 더).
#  html 은 같은 글이 태그 사이에 놓이므로 예시를 모양 구분 없이 같은 개수(md 합계)까지만 허용한다.
function Get-AllowedVersionSpots([string]$Version, [string]$Lang, [string]$Kind) {
    $v = [regex]::Escape($Version)
    $spots = @()
    if ($Lang -eq 'ko') { $spots += @{ Pattern = '키트 버전 ' + $v + '\(시험판, '; Max = 1 } }
    else { $spots += @{ Pattern = 'kit version ' + $v + ' \(pre-release, '; Max = 1 } }
    if ($Kind -eq 'md') {
        $spots += @{ Pattern = '(?m)^카카오톡 키트 ' + $v + '\r?$'; Max = 1 }
        $spots += @{ Pattern = '`카카오톡 키트 ' + $v + '`'; Max = 3 }
        $spots += @{ Pattern = '"카카오톡 키트 ' + $v + '"'; Max = 1 }
    } else {
        $spots += @{ Pattern = '카카오톡 키트 ' + $v + '(?!\d)'; Max = 5 }
    }
    if ($Lang -eq 'en') { $spots += @{ Pattern = '\(KakaoTalk Kit ' + $v + '\)'; Max = 1 } }
    return $spots
}
# 게시된 가장 높은 버전보다 높은 X.Y.Z 번호(vX.Y.Z 든 X.Y.Z 든)가 나온 자리를 모은다. 문장 뜻은 보지 않는다.
# 후보판이 있으면($Candidate) 고정 후보판 문구 첫 한 곳과, 위 허용 자리를 상한 횟수까지만 빼고 센다. 상한을 넘는 자리나 허용 자리 밖은 모두 센다.
# 카카오톡 버전처럼 4마디 번호와 위 목록의 다른 프로그램 번호는 제외.
function Get-HigherVersionMentions([string]$Text, [version]$Published, [string]$Candidate, [string]$Lang, [string]$Kind = 'md') {
    $t = $Text
    if ($Candidate) {
        $phrase = Get-CandidatePhrase $Candidate $Lang
        $i = $t.IndexOf($phrase, [System.StringComparison]::Ordinal)
        if ($i -ge 0) { $t = $t.Remove($i, $phrase.Length) }
        foreach ($spot in @(Get-AllowedVersionSpots $Candidate $Lang $Kind)) {
            $t = (New-Object System.Text.RegularExpressions.Regex($spot.Pattern)).Replace($t, '', $spot.Max)
        }
    }
    $found = @()
    foreach ($m in [regex]::Matches($t, '(?<!\d)(?<!\d\.)(\d+\.\d+\.\d+)(?!\d)(?!\.\d)')) {
        $token = $m.Groups[1].Value
        if ($otherProgramVersions -contains $token) { continue }
        if ([version]$token -gt $Published) { $found += $token }
    }
    return @($found)
}
# 후보판 항목("병합 뒤 게시 예정")이 말하는 선언 시험 수들(게시된 항목은 게시 당시 수치를 그대로 두므로 보지 않는다).
function Get-CandidateDeclaredCounts([string]$Text) {
    $nums = @()
    foreach ($x in @(Get-ChangelogEntries $Text | Where-Object { $_.Ok -and $_.Marker -ne '게시됨' })) {
        $sec = [regex]::Match($Text, '(?ms)^## v' + [regex]::Escape($x.Version.ToString()) + ' \(.*?(?=^## v|\z)')
        foreach ($m in [regex]::Matches($sec.Value, '선언 (\d+)개')) { $nums += [int]$m.Groups[1].Value }
    }
    return @($nums)
}
# 머리줄 형식·순서와, 키트 버전과 게시판의 관계를 검사한다. 문제가 없으면 빈 목록.
#  같다 -> 그 버전은 게시됨이고 후보판은 없다 / 키트 버전이 더 높다 -> 맨 위에 그 버전 하나만 "병합 뒤 게시 예정" / 더 낮다 -> 잘못.
function Get-ChangelogProblems([string]$Text, [string]$KitVersion) {
    $problems = @()
    $entries = @(Get-ChangelogEntries $Text)
    if ($entries.Count -eq 0) { return @('no version heading') }
    foreach ($x in $entries) { if (-not $x.Ok) { $problems += ('bad heading: ' + $x.Line) } }
    $good = @($entries | Where-Object { $_.Ok })
    for ($i = 1; $i -lt $good.Count; $i++) { if ($good[$i].Version -ge $good[$i - 1].Version) { $problems += ('not descending: ' + $good[$i].Line) } }
    $published = @($good | Where-Object { $_.Marker -eq '게시됨' })
    $candidates = @($good | Where-Object { $_.Marker -ne '게시됨' })
    if ($published.Count -eq 0) { return @($problems + 'no published entry') }
    $high = (Get-PublishedVersion $Text)
    $kit = [version]$KitVersion
    if ($kit -lt $high) { $problems += 'kit version is lower than the highest published version' }
    elseif ($kit -eq $high) { if ($candidates.Count -gt 0) { $problems += 'a candidate entry exists although the kit version is already published' } }
    else {
        if ($candidates.Count -ne 1) { $problems += 'a newer kit version needs exactly one candidate entry' }
        elseif ($candidates[0].Version -ne $kit -or $good[0].Version -ne $kit) { $problems += 'the candidate must be the top entry and equal the kit version' }
    }
    return @($problems)
}

$docs = @{
    ko = @{ Md = (Join-Path $kitRoot 'README.md'); Html = (Join-Path $kitRoot 'README.html'); Lang = 'ko' }
    en = @{ Md = (Join-Path $kitRoot 'README.en.md'); Html = (Join-Path $kitRoot 'README.en.html'); Lang = 'en' }
}

function Get-DocShape([string]$Path) {
    $text = Read-Utf8 $Path
    $plain = Remove-CodeBlocks $text
    return [pscustomobject]@{
        Anchors   = @([regex]::Matches($text, '(?m)^<a id="([^"]+)"></a>[ \t]*$') | ForEach-Object { $_.Groups[1].Value })
        Levels    = (@([regex]::Matches($plain, '(?m)^(#{1,4}) ') | ForEach-Object { $_.Groups[1].Value.Length }) -join ',')
        Tables    = [regex]::Matches($plain, '(?m)^\|[\s:|-]+\|[ \t]*$').Count
        TableRows = [regex]::Matches($plain, '(?m)^\|').Count
        Fences    = [regex]::Matches($text, '(?m)^```').Count
        Details   = [regex]::Matches($text, '<details>').Count
        ListItems = [regex]::Matches($plain, '(?m)^\s*(?:-|\d+\.) ').Count
        Links     = @([regex]::Matches($plain, '\]\(([^)\s]+)\)') | ForEach-Object { $_.Groups[1].Value })
    }
}

Describe 'Readme 변환기: 문법' {
    It 'converts headings, paragraphs, bold and code spans' {
        $html = ConvertFrom-KitMarkdown (Join-Lines @('# 제목', '', '본문 **굵게** 와 `code` 입니다', '둘째 줄'))
        $html.Contains('<h1>제목</h1>') | Should Be $true
        $html.Contains('<p>본문 <strong>굵게</strong> 와 <code>code</code> 입니다 둘째 줄</p>') | Should Be $true
    }

    It 'escapes html in text and in code spans' {
        $html = ConvertFrom-KitMarkdown 'a < b & c > d `<script>x</script>`'
        $html.Contains('a &lt; b &amp; c &gt; d') | Should Be $true
        $html.Contains('<code>&lt;script&gt;x&lt;/script&gt;</code>') | Should Be $true
        $html.Contains('<script>') | Should Be $false
    }

    It 'bold may wrap a code span and a link text may contain one' {
        $html = ConvertFrom-KitMarkdown '**`kakao version`** 와 [`x`](#a)'
        $html.Contains('<strong><code>kakao version</code></strong>') | Should Be $true
        $html.Contains('<a href="#a"><code>x</code></a>') | Should Be $true
    }

    It 'keeps a fenced code block as it is (escaped, nothing formatted)' {
        $html = ConvertFrom-KitMarkdown (Join-Lines @('```text', '**not bold** <b> & `x`', '| not | a table |', '```'))
        $html.Contains('<pre><code class="language-text">**not bold** &lt;b&gt; &amp; `x`' + "`n" + '| not | a table |</code></pre>') | Should Be $true
    }

    It 'converts a table with header, body, inline markup and an escaped pipe' {
        $html = Get-Flat (ConvertFrom-KitMarkdown (Join-Lines @('| 이름 | 값 |', '|---|---|', '| `a\|b` | **1** |', '| 둘 | 2 |')))
        $html.Contains('<thead><tr><th>이름</th><th>값</th></tr></thead>') | Should Be $true
        $html.Contains('<tr><td><code>a|b</code></td><td><strong>1</strong></td></tr>') | Should Be $true
        $html.Contains('<tr><td>둘</td><td>2</td></tr>') | Should Be $true
        $html.Contains('class="table-wrap"') | Should Be $true
    }

    It 'stops with an error when a table row has the wrong number of cells' {
        $e = Get-ThrownError { ConvertFrom-KitMarkdown (Join-Lines @('| a | b |', '|---|---|', '| 1 |')) }
        $e | Should Not BeNullOrEmpty
    }

    It 'converts nested bullet lists and a following numbered list' {
        $html = Get-Flat (ConvertFrom-KitMarkdown (Join-Lines @('- 하나', '- 둘', '  - 안쪽', '- 셋', '', '1. 첫째', '2. 둘째')))
        $html.Contains('<ul><li>하나</li><li>둘<ul><li>안쪽</li></ul></li><li>셋</li></ul>') | Should Be $true
        $html.Contains('<ol><li>첫째</li><li>둘째</li></ol>') | Should Be $true
    }

    It 'passes details, summary and anchor lines through and still formats what is inside' {
        $html = Get-Flat (ConvertFrom-KitMarkdown (Join-Lines @('<a id="intro"></a>', '## 소개', '', '<details>', '<summary><strong>제목</strong></summary>', '', '- 항목 `x`', '', '</details>')))
        $html.Contains('<a id="intro"></a><h2>소개</h2>') | Should Be $true
        $html.Contains('<details><summary><strong>제목</strong></summary>') | Should Be $true
        $html.Contains('<li>항목 <code>x</code></li>') | Should Be $true
        $html.Contains('</details>') | Should Be $true
    }

    It 'turns a blockquote into a formatted block with paragraphs and a list' {
        $html = Get-Flat (ConvertFrom-KitMarkdown (Join-Lines @('> **주의**', '>', '> 둘째 문단', '> - 항목')))
        $html.Contains('<blockquote><p><strong>주의</strong></p><p>둘째 문단</p><ul><li>항목</li></ul></blockquote>') | Should Be $true
    }

    It 'rewrites links to the sibling README so the html pair links to each other; other links stay' {
        $html = ConvertFrom-KitMarkdown '[영문](README.en.md) [앵커](README.md#top) [문서](docs/spike-notes.md) [쪽](#a)'
        $html.Contains('href="README.en.html"') | Should Be $true
        $html.Contains('href="README.html#top"') | Should Be $true
        $html.Contains('href="docs/spike-notes.md"') | Should Be $true
        $html.Contains('href="#a"') | Should Be $true
    }

    It 'stops with an error instead of silently mis-rendering unsupported syntax' {
        (Get-ThrownError { ConvertFrom-KitMarkdown '![그림](a.png)' }) | Should Not BeNullOrEmpty
        (Get-ThrownError { ConvertFrom-KitMarkdown (Join-Lines @('```', '닫히지 않음')) }) | Should Not BeNullOrEmpty
        (Get-ThrownError { ConvertFrom-KitMarkdown (Join-Lines @('- 항목', '  이어 쓴 줄')) }) | Should Not BeNullOrEmpty
        (Get-ThrownError { ConvertFrom-KitMarkdown (Join-Lines @('문단', '---')) }) | Should Not BeNullOrEmpty
        (Get-ThrownError { ConvertFrom-KitMarkdown '##### 너무 깊은 제목' }) | Should Not BeNullOrEmpty
    }

    It 'builds a self-contained page: doctype, language, title, utf-8, no external files' {
        $page = New-ReadmePage -Markdown (Join-Lines @('# 제목 **굵게**', '', '본문')) -Lang 'en'
        $page.StartsWith('<!doctype html>') | Should Be $true
        $page.Contains('<html lang="en">') | Should Be $true
        $page.Contains('<meta charset="utf-8">') | Should Be $true
        $page.Contains('<title>제목 굵게</title>') | Should Be $true
        $page.Contains('prefers-color-scheme: dark') | Should Be $true
        ($page -match '<script|<link|<img|src=|https?://') | Should Be $false
    }
}

Describe 'README: 파일과 최신 상태' {
    It 'all four files exist at the project root' {
        foreach ($d in $docs.Values) {
            Test-Path -LiteralPath $d.Md | Should Be $true
            Test-Path -LiteralPath $d.Html | Should Be $true
        }
    }

    It 'README.html is exactly what Build-Readme makes from README.md (not stale)' {
        (Read-Utf8 $docs.ko.Html) | Should BeExactly (New-ReadmePage -Markdown (Read-Utf8 $docs.ko.Md) -Lang 'ko')
    }

    It 'README.en.html is exactly what Build-Readme makes from README.en.md (not stale)' {
        (Read-Utf8 $docs.en.Html) | Should BeExactly (New-ReadmePage -Markdown (Read-Utf8 $docs.en.Md) -Lang 'en')
    }
}

Describe 'README: 한글과 영문의 구조가 같다' {
    It 'has the same anchors and heading levels in the same order' {
        $ko = Get-DocShape $docs.ko.Md
        $en = Get-DocShape $docs.en.Md
        ($ko.Anchors -join ',') | Should Be ($en.Anchors -join ',')
        $ko.Levels | Should Be $en.Levels
        $ko.Anchors.Count -ge 19 | Should Be $true
    }

    It 'has the same number of tables, table rows, code blocks, toggles, list items and links' {
        $ko = Get-DocShape $docs.ko.Md
        $en = Get-DocShape $docs.en.Md
        $ko.Tables | Should Be $en.Tables
        $ko.TableRows | Should Be $en.TableRows
        $ko.Fences | Should Be $en.Fences
        $ko.Details | Should Be $en.Details
        $ko.ListItems | Should Be $en.ListItems
        ($ko.Links -join ' ') | Should Be ($en.Links -join ' ')
    }

    It 'links the two languages to each other' {
        (Read-Utf8 $docs.ko.Md).Contains('](README.en.md)') | Should Be $true
        (Read-Utf8 $docs.en.Md).Contains('](README.md)') | Should Be $true
    }
}

Describe 'README: 링크' {
    It 'every in-page link (#name) points to an existing anchor' {
        foreach ($d in $docs.Values) {
            $shape = Get-DocShape $d.Md
            foreach ($t in $shape.Links) {
                if ($t.StartsWith('#')) { ($shape.Anchors -contains $t.Substring(1)) | Should Be $true }
            }
        }
    }

    It 'every link to another file points to a file that exists' {
        foreach ($d in $docs.Values) {
            foreach ($t in (Get-DocShape $d.Md).Links) {
                # 웹 주소(https://)는 파일이 아니다. 공식 사이트로만 가는지는 아래 'README: 안전' 의 html 시험이 검사한다.
                if (-not $t.StartsWith('#') -and -not $t.StartsWith('https://')) {
                    $rel = ($t -split '#')[0]
                    Test-Path -LiteralPath (Join-Path $kitRoot $rel) | Should Be $true
                }
            }
        }
    }
}

Describe 'README: 내용이 실제와 같다' {
    It 'shows the real kit version and the verified KakaoTalk version' {
        $version = Get-KitVersion
        $verified = @(Get-VerifiedKakaoVersions)
        $verified.Count | Should BeGreaterThan 0
        foreach ($d in $docs.Values) {
            $text = Read-Utf8 $d.Md
            $text.Contains($version) | Should Be $true
            # 목록의 모든 버전이 문서에 나와야 한다(K-073: 26.9.0.5337 과 26.10.0.5364).
            foreach ($v in $verified) { $text.Contains($v) | Should Be $true }
            # 현재 안내 문구도 본다(K-073 검토): 맨 위 기준일 줄이 지금 키트 버전을 말하고, 전제 조건 표의 카카오톡 줄이 목록의 모든 버전을 적는다.
            $head = (($text -split "`n") | Select-Object -First 14) -join "`n"
            $head -match ('(키트 버전|kit version) ' + [regex]::Escape($version) + '[ (]') | Should Be $true
            $row = @(($text -split "`n") | Where-Object { $_ -match '^\| (카카오톡 PC|KakaoTalk PC) \| (개발 전 조사|It was)' })
            $row.Count | Should Be 1
            foreach ($v in $verified) { $row[0].Contains($v) | Should Be $true }
            # 목록이 바뀐 뒤에도 옛 안내가 남으면 안 된다: 목록에 하나뿐이라는 말, 이 PC 의 26.10 이 목록에 없다는 말, 지금 시험판이 1.1.0 이라는 말.
            $stale = @('26\.9\.0\.5337 만 있', 'contains only 26\.9\.0\.5337', '\*\*only 26\.9\.0\.5337', '26\.10\.0\.5364 도 해당', '26\.10\.0\.5364 on this PC is also not on the list',
                '시험 목록에 없는 버전이라 사람만', 'because this version is not on the tested list only a person', '지금의 시험판은 `v1\.1\.0`', 'the current pre-release is `v1\.1\.0`')
            foreach ($pat in $stale) { ([regex]::IsMatch($text, $pat)) | Should Be $false }
        }
    }

    # K-076: 출력 예시의 버전은 실제 키트 버전과 같아야 한다(예전 1.1.0 이 남았던 적이 있다). 과거를 적는 변경 이력 표의 줄(`| 날짜 |`)은 뺀다.
    It 'every "카카오톡 키트 X.Y.Z" output example in the guide equals the real kit version' {
        $version = Get-KitVersion
        foreach ($d in $docs.Values) {
            $lines = @((Read-Utf8 $d.Md) -split "`n" | Where-Object { $_ -notmatch '^\| \d{4}-\d{2}-\d{2} \|' })
            $found = @($lines | ForEach-Object { [regex]::Matches($_, '(?:카카오톡 키트|KakaoTalk Kit) (\d+\.\d+\.\d+)') } | ForEach-Object { $_.Groups[1].Value })
            $found.Count -ge 4 | Should Be $true
            foreach ($f in $found) { $f | Should Be $version }
        }
    }

    # K-076(K-073 검토 낮음 a·b): 현재 키트 버전을 "준비 중·미게시" 로 적으면 안 된다. 최근 시험판 안내(맨 위 기준일 아래 업데이트 절·18장 릴리스 줄)는 지금 버전을 가리켜야 한다.
    # export 의 "AI 실행 미확인" 은 정식 CLI 경로(`kakao export` 직접 호출)로 한정해야 한다.
    It 'does not call the current version "in preparation / unpublished", names it as the latest pre-release, and limits the "AI has not run export" notice to the official CLI path' {
        $version = Get-KitVersion
        $v = [regex]::Escape($version)
        # K-075 PR 01: "게시판" 검사. 최근 시험판 안내는 CHANGELOG 에서 "게시됨" 으로 적힌 가장 높은 버전을 가리킨다(후보판이 있어도 후보판이 아니다).
        $published = [string](Get-PublishedVersion (Read-Utf8 $changelogPath))
        $published | Should Not BeNullOrEmpty
        foreach ($d in $docs.Values) {
            $text = Read-Utf8 $d.Md
            $lines = @($text -split "`n" | Where-Object { $_ -notmatch '^\| \d{4}-\d{2}-\d{2} \|' })
            $body = $lines -join "`n"
            # 현재 버전 바로 뒤(같은 문장 안)에 준비 중·미게시 류 말이 붙으면 안 된다. 이미 게시된 버전에만 적용한다(후보판은 "병합 뒤 게시 예정" 이라고 적는 것이 맞다).
            if ($version -eq $published) {
                $stale = '(?:v?' + $v + '`?)[^.\n|]{0,80}?(?:준비 중|미게시|아직 게시|게시하지 않|Release 로 내지 않|in preparation|not (?:been )?published|unpublished)'
                ([regex]::IsMatch($body, $stale)) | Should Be $false
            }
            # 최근 시험판 안내 두 문장은 각각 정확히 한 번씩 나오고 게시된 가장 높은 버전을 가리킨다(두 문장을 합쳐 `-eq 2` 로 세지 않는다: 한쪽이 둘이고 다른 쪽이 없어도 통과하던 틈).
            if ($d.Lang -eq 'ko') {
                $patterns = @('Releases 에는 시험판 `v(\d+\.\d+\.\d+)`', '지금 게시된 가장 최근 시험판은 `v(\d+\.\d+\.\d+)`')
            } else {
                $patterns = @('Releases page on GitHub has the pre-release `v(\d+\.\d+\.\d+)`', 'the latest pre-release published now is `v(\d+\.\d+\.\d+)`')
            }
            foreach ($pat in $patterns) {
                $found = @([regex]::Matches($body, $pat))
                $found.Count | Should Be 1
                $found[0].Groups[1].Value | Should Be $published
            }
            # export 줄: AI 실행 미확인은 정식 CLI 경로로 한정한다(옛 문구는 범위를 한정하지 않았다).
            if ($d.Lang -eq 'ko') {
                $body.Contains('AI 가 이 명령으로 돌려 본 기록은 없습니다') | Should Be $false
                $body.Contains('정식 CLI 경로') | Should Be $true
            } else {
                $body.Contains('there is no record of an AI running this command') | Should Be $false
                $body.Contains('official CLI path') | Should Be $true
            }
        }
    }

    It 'marks as available (✅) exactly the commands the router really handles' {
        $router = Read-Utf8 (Join-Path $kitRoot 'src\kakao.ps1')
        $real = @([regex]::Matches($router, "(?m)^\s+'(\w+)'\s*\{") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $real.Count -ge 1 | Should Be $true
        foreach ($d in $docs.Values) {
            $plain = Remove-CodeBlocks (Read-Utf8 $d.Md)
            $claimed = @([regex]::Matches($plain, '(?m)^\|\s*`kakao (\w+)[^`]*`\s*\|\s*✅') | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
            ($claimed -join ',') | Should Be ($real -join ',')
        }
    }

    # 문서가 코드 문구(``...``)로 인용한 한글 화면 문구는 문구 사전의 문장과 글자 그대로 같아야 한다. 일부만 잘라 인용하면 안 된다.
    # 자리 표시자 <...> 는 사전의 {0} 과 같은 것으로 본다.
    It 'every Korean on-screen message quoted in the guide is word for word in the message dictionary' {
        $known = @($script:KitMessages.Values)
        foreach ($d in $docs.Values) {
            $plain = Remove-CodeBlocks (Read-Utf8 $d.Md)
            $checked = 0
            foreach ($m in [regex]::Matches($plain, '`([^`]+)`')) {
                $s = $m.Groups[1].Value
                if ($s -match '[가-힣]' -and $s.Length -gt 12 -and $s -match '[.)…]$') {
                    $norm = [regex]::Replace($s, '<[^>]+>', '{0}')
                    if (-not ($known -ccontains $norm)) { throw ('문구 사전에 없는 인용: ' + $s) }
                    $checked++
                }
            }
            $checked -ge 15 | Should Be $true
        }
    }

    # 키트가 사용자에게 보여 줄 수 있는 화면 문구는 두 설명서에 모두 있어야 한다(오류 보고서 줄은 제외). 새 문구를 만들고 설명서에 빼먹는 것을 막는다.
    # 자리 표시자({0}) 앞부분이 글자 그대로 들어 있으면 된다. "(방:" 처럼 끝에 걸친 열린 괄호는 뺀다.
    It 'every message the kit can show is described in the guide (report lines excepted)' {
        foreach ($d in $docs.Values) {
            $text = Read-Utf8 $d.Md
            foreach ($key in $script:KitMessages.Keys) {
                if ($key.StartsWith('report.')) { continue }
                $full = [string]$script:KitMessages[$key]
                $head = (($full -split '\{')[0]).Trim() -replace '\s*\([^)]*$', ''
                if ($head.Length -lt 6) { $head = $full.Trim() }
                if (-not $text.Contains($head)) { throw ('설명서에 없는 화면 문구 (' + $key + '): ' + $head) }
            }
        }
    }

    # K-075 PR 01: CHANGELOG 머리줄 형식(게시됨 / 병합 뒤 게시 예정). 옛 "시험판 Pre-release" 같은 자유 문구는 허용하지 않는다.
    It 'every CHANGELOG version heading uses the fixed form, versions go down, and at least one entry is marked as published' {
        $entries = @(Get-ChangelogEntries (Read-Utf8 $changelogPath))
        $entries.Count | Should BeGreaterThan 0
        foreach ($x in $entries) { $x.Ok | Should Be $true }
        $good = @($entries | Where-Object { $_.Ok })
        for ($i = 1; $i -lt $good.Count; $i++) { ($good[$i].Version -lt $good[$i - 1].Version) | Should Be $true }
        @($good | Where-Object { $_.Marker -eq '게시됨' }).Count | Should BeGreaterThan 0
        # 형식 규칙 자체도 본다: 옛 자유 문구와 표식 없는 머리줄은 문제로 잡힌다.
        @(Get-ChangelogProblems "## v1.2.1 (2026-12-15, 시험판 Pre-release)`n## v1.2.0 (2026-12-15, 시험판 게시됨)" '1.2.1').Count | Should BeGreaterThan 0
        @(Get-ChangelogProblems "## v1.2.1 (2026-12-15)`n## v1.2.0 (2026-12-15, 시험판 게시됨)" '1.2.1').Count | Should BeGreaterThan 0
        @(Get-ChangelogProblems "## v1.2.0 (2026-12-15, 시험판 게시됨)`n## v1.2.1 (2026-12-15, 시험판 게시됨)" '1.2.1').Count | Should BeGreaterThan 0
    }

    # K-075 PR 01: "후보판" 검사. 키트 버전이 게시된 가장 높은 버전과 같으면 그 항목은 게시됨이고 후보판이 없어야 하며,
    # 더 높으면 맨 위에 그 버전 하나만 "병합 뒤 게시 예정" 으로 적혀 있고 설명서는 그 버전을 게시됐다고 하지 않아야 한다.
    # (설명서 맨 위 버전·출력 예시 버전이 키트 버전과 같은지는 위의 두 시험이 이미 본다.)
    It 'the CHANGELOG candidate entry matches the kit version: published when equal, "to be published after the merge" when newer' {
        $text = Read-Utf8 $changelogPath
        $kit = Get-KitVersion
        $published = Get-PublishedVersion $text
        @(Get-ChangelogProblems $text $kit).Count | Should Be 0
        # 설명서 머리말(한·영)의 후보판 상태 문구가 CHANGELOG 와 맞아야 한다: 같으면 "후보판 없음", 높으면 "후보판 vX 은 병합 뒤 게시 예정".
        foreach ($d in $docs.Values) {
            $st = Get-CandidateStatus (Read-Utf8 $d.Md) $d.Lang
            if ([version]$kit -eq $published) { $st.Kind | Should Be 'none' } else { $st.Kind | Should Be 'candidate' }
            $st.Version | Should Be $kit
        }
        if ([version]$kit -gt $published) {
            # 후보판: 설명서의 최근 시험판 안내가 후보판을 게시됐다고 하면 안 된다.
            foreach ($d in $docs.Values) {
                $body = (@((Read-Utf8 $d.Md) -split "`n" | Where-Object { $_ -notmatch '^\| \d{4}-\d{2}-\d{2} \|' })) -join "`n"
                ([regex]::IsMatch($body, '(?:Releases 에는 시험판 |지금 게시된 가장 최근 시험판은 |has the pre-release |latest pre-release published now is )`v' + [regex]::Escape($kit) + '`')) | Should Be $false
            }
        }
        # 규칙이 두 경우 모두 제대로 동작하는지 가짜 CHANGELOG 로 확인한다.
        $pub = '시험판 게시됨'; $cand = '시험판 병합 뒤 게시 예정'
        @(Get-ChangelogProblems "## v1.2.1 (2026-12-15, $pub)`n## v1.2.0 (2026-12-15, $pub)" '1.2.1').Count | Should Be 0
        @(Get-ChangelogProblems "## v1.3.0 (2026-12-20, $cand)`n## v1.2.1 (2026-12-15, $pub)" '1.3.0').Count | Should Be 0
        @(Get-ChangelogProblems "## v1.2.1 (2026-12-15, $pub)" '1.3.0').Count | Should BeGreaterThan 0
        @(Get-ChangelogProblems "## v1.3.0 (2026-12-20, $cand)`n## v1.2.1 (2026-12-15, $pub)" '1.2.1').Count | Should BeGreaterThan 0
        @(Get-ChangelogProblems "## v1.2.1 (2026-12-15, $cand)`n## v1.2.1 (2026-12-15, $pub)" '1.2.1').Count | Should BeGreaterThan 0
        @(Get-ChangelogProblems "## v1.2.0 (2026-12-15, $cand)`n## v1.2.1 (2026-12-15, $pub)" '1.2.1').Count | Should BeGreaterThan 0
        @(Get-ChangelogProblems "## v1.2.1 (2026-12-15, $pub)" '1.2.0').Count | Should BeGreaterThan 0
        # 머리말 상태 문구 규칙도 가짜 머리말로 확인한다(없음·후보판·둘 다·하나도 없음·한영 뒤섞임).
        (Get-CandidateStatus '후보판 없음(키트 버전 1.2.1 은 이미 게시됨)' 'ko').Kind | Should Be 'none'
        (Get-CandidateStatus '후보판 v1.3.0 은 병합 뒤 게시 예정(아직 게시 안 됨)' 'ko').Version | Should Be '1.3.0'
        (Get-CandidateStatus '후보판 없음(키트 버전 1.2.1 은 이미 게시됨) 후보판 v1.3.0 은 병합 뒤 게시 예정(아직 게시 안 됨)' 'ko').Kind | Should Be 'invalid'
        (Get-CandidateStatus '키트 버전 1.2.1(시험판)' 'ko').Kind | Should Be 'invalid'
        (Get-CandidateStatus 'no candidate (kit version 1.2.1 is already published)' 'en').Kind | Should Be 'none'
        (Get-CandidateStatus 'candidate v1.3.0 is to be published after the merge (not published yet)' 'en').Version | Should Be '1.3.0'
        (Get-CandidateStatus '후보판 없음(키트 버전 1.2.1 은 이미 게시됨)' 'en').Kind | Should Be 'invalid'
    }

    # K-075 PR 01 재작업 2: 게시된 가장 높은 버전보다 높은 키트 버전 번호는 설명서(한·영, md·html)에서 "고정 후보판 문구" 한 곳에만 나올 수 있다.
    # 문장 뜻(게시했다·예정·아니다 …)은 보지 않는다: 그 밖 어디든 나오면 실패. 후보판이 없으면 높은 번호는 0곳. 반례의 번호는 게시판에서 만든다($higher).
    It 'a version number higher than the published one appears in the guide (md and html, both languages) only inside the fixed candidate sentence and, for a candidate, the fixed header and output-example spots' {
        $published = Get-PublishedVersion (Read-Utf8 $changelogPath)
        $published | Should Not BeNullOrEmpty
        $kit = [version](Get-KitVersion)
        $texts = @{}; $htmls = @{}
        foreach ($d in $docs.Values) {
            $cand = if ($kit -gt $published) { $kit.ToString() } else { '' }
            @(Get-HigherVersionMentions (Read-Utf8 $d.Md) $published $cand $d.Lang 'md').Count | Should Be 0
            @(Get-HigherVersionMentions (Read-Utf8 $d.Html) $published $cand $d.Lang 'html').Count | Should Be 0
            $texts[$d.Lang] = Read-Utf8 $d.Md
            $htmls[$d.Lang] = Read-Utf8 $d.Html
        }
        $p = $published.ToString()
        $H = ('{0}.{1}.0' -f $published.Major, ($published.Minor + 1))
        $H2 = ('{0}.{1}.0' -f $published.Major, ($published.Minor + 2))
        $koPhrase = Get-CandidatePhrase $H 'ko'; $enPhrase = Get-CandidatePhrase $H 'en'
        # 진짜 설명서 본문 뒤에 높은 번호를 덧붙이면(어떤 문장이든) 잡힌다. 고정 문구는 후보판일 때만 한 번 통과한다.
        @(Get-HigherVersionMentions ($texts['ko'] + "`n본문에서 v${H} 시험판을 게시했습니다.") $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions ($texts['en'] + "`nIn the text v${H} has been published.") $published '' 'en').Count | Should Be 1
        @(Get-HigherVersionMentions ($texts['ko'] + "`n" + $koPhrase) $published $H 'ko').Count | Should Be 0
        @(Get-HigherVersionMentions ($texts['en'] + "`n" + $enPhrase) $published $H 'en').Count | Should Be 0
        # 반례(한국어). 검증자가 든 문장들 포함: 게시했지만…, 시험판 게시됨, 게시됐으며 vH 는 후보판입니다.
        @(Get-HigherVersionMentions "v${H} 시험판을 게시했습니다." $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${H} 시험판을 게시했지만 자동 업데이트는 없습니다." $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${H} 시험판 게시됨" $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${p} 은 게시됐으며 v${H} 는 후보판입니다." $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${p} 은 게시됐으며 v${H} 는 후보판입니다." $published $H 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${p} 은 게시됐으며 $koPhrase" $published $H 'ko').Count | Should Be 0
        @(Get-HigherVersionMentions ('`v' + $H + '` 은 GitHub 에 올라와 있습니다.') $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${p} 과 v${H} 시험판을 모두 공개했습니다." $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "${H} 시험판을 배포했습니다." $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${H} 은 병합 뒤 게시 예정입니다." $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${H} 은 아직 게시하지 않았습니다." $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions "v${p} 시험판을 게시했습니다." $published '' 'ko').Count | Should Be 0
        # 고정 문구 자체의 규칙: 후보판이 없으면 문구도 안 되고, 두 번째 문구·다른 번호의 문구도 안 된다.
        @(Get-HigherVersionMentions $koPhrase $published $H 'ko').Count | Should Be 0
        @(Get-HigherVersionMentions $koPhrase $published '' 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions ($koPhrase + "`n" + $koPhrase) $published $H 'ko').Count | Should Be 1
        @(Get-HigherVersionMentions (Get-CandidatePhrase $H2 'ko') $published $H 'ko').Count | Should Be 1
        # 반례(영어).
        @(Get-HigherVersionMentions "v${H} has been published." $published '' 'en').Count | Should Be 1
        @(Get-HigherVersionMentions "v${H} has been published, but automatic updates are not available." $published '' 'en').Count | Should Be 1
        @(Get-HigherVersionMentions "v${H} pre-release published" $published '' 'en').Count | Should Be 1
        @(Get-HigherVersionMentions "v${p} has been published and v${H} is the candidate." $published '' 'en').Count | Should Be 1
        @(Get-HigherVersionMentions "v${p} has been published and $enPhrase" $published $H 'en').Count | Should Be 0
        @(Get-HigherVersionMentions "The pre-release ${H} was released today." $published '' 'en').Count | Should Be 1
        @(Get-HigherVersionMentions "Release v${H} is out now" $published '' 'en').Count | Should Be 1
        @(Get-HigherVersionMentions "v${H} is to be published after the merge." $published '' 'en').Count | Should Be 1
        @(Get-HigherVersionMentions "v${p} has been published." $published '' 'en').Count | Should Be 0
        @(Get-HigherVersionMentions $enPhrase $published '' 'en').Count | Should Be 1
        # 다른 번호 모양: 카카오톡 4마디 번호와 다른 프로그램 번호(목록)는 높아 보여도 센 자리가 아니다.
        @(Get-HigherVersionMentions 'KakaoTalk 26.10.0.5364 was released.' $published '' 'en').Count | Should Be 0
        @(Get-HigherVersionMentions 'Windows 10.0.26300, Pester 3.4.0 and 1.24.0' $published '' 'en').Count | Should Be 0

        # 후보판 설명서(진짜 설명서의 허용 자리 글만 H 로 바꾼 가짜): 허용 상한이 현재 설명서의 실제 개수와 같다는 것부터 확인한다(상한을 몰래 늘리지 못하게).
        foreach ($lang in @('ko', 'en')) {
            foreach ($kind in @('md', 'html')) {
                $src = if ($kind -eq 'md') { $texts[$lang] } else { $htmls[$lang] }
                foreach ($spot in @(Get-AllowedVersionSpots $p $lang $kind)) {
                    $spot.Max | Should Be ([regex]::Matches($src, $spot.Pattern).Count)
                }
            }
        }
        foreach ($lang in @('ko', 'en')) {
            foreach ($kind in @('md', 'html')) {
                $real = if ($kind -eq 'md') { $texts[$lang] } else { $htmls[$lang] }
                # 허용 자리 글만 H 로(번호 앞뒤 글은 그대로): 머리말 버전과 버전 출력 예시.
                $fake = $real
                # (쉼표가 + 보다 먼저 묶이므로 각 글은 괄호로 감싼다)
                $pairs = @(
                    @(('키트 버전 ' + $p + '(시험판, '), ('키트 버전 ' + $H + '(시험판, ')),
                    @(('kit version ' + $p + ' (pre-release, '), ('kit version ' + $H + ' (pre-release, ')),
                    @(('카카오톡 키트 ' + $p), ('카카오톡 키트 ' + $H)),
                    @(('(KakaoTalk Kit ' + $p + ')'), ('(KakaoTalk Kit ' + $H + ')')))
                foreach ($pair in $pairs) {
                    $fake = $fake.Replace($pair[0], $pair[1])
                }
                # 바꾼 뒤에는 허용 자리가 모두 H 로 되어 있어야 한다(가짜가 비어 있으면 시험이 아무것도 못 증명한다).
                ([regex]::Matches($fake, [regex]::Escape($H))).Count | Should BeGreaterThan 5
                # ⓐ 허용 자리만 H 이고 고정 후보판 문구가 있으면 통과(문구는 머리말 줄 바로 뒤에 둔다).
                $phrase = Get-CandidatePhrase $H $lang
                $withPhrase = $fake + "`n" + $phrase
                @(Get-HigherVersionMentions $withPhrase $published $H $lang $kind).Count | Should Be 0
                # 후보판이 아닐 때는 같은 글이 모두 실패(허용 자리도 게시판 번호여야 한다).
                @(Get-HigherVersionMentions $withPhrase $published '' $lang $kind).Count | Should BeGreaterThan 0
                # ⓑ 허용 자리 밖 H 한 곳(본문 어디든)이면 실패.
                @(Get-HigherVersionMentions ($withPhrase + "`n본문 어딘가의 v${H} 입니다") $published $H $lang $kind).Count | Should Be 1
                @(Get-HigherVersionMentions ($withPhrase + "`nSomewhere in the text: ${H}") $published $H $lang $kind).Count | Should Be 1
                # ⓒ 허용 자리의 횟수가 상한을 넘으면 실패(머리말 줄 하나 더, 출력 예시 하나 더).
                $extraHeader = if ($lang -eq 'ko') { '키트 버전 ' + $H + '(시험판, ' } else { 'kit version ' + $H + ' (pre-release, ' }
                @(Get-HigherVersionMentions ($withPhrase + "`n" + $extraHeader) $published $H $lang $kind).Count | Should Be 1
                @(Get-HigherVersionMentions ($withPhrase + "`n" + '카카오톡 키트 ' + $H) $published $H $lang $kind).Count | Should BeGreaterThan 0
                if ($kind -eq 'md') {
                    @(Get-HigherVersionMentions ($withPhrase + "`n" + '`카카오톡 키트 ' + $H + '`') $published $H $lang 'md').Count | Should Be 1
                    @(Get-HigherVersionMentions ($withPhrase + "`n" + '"카카오톡 키트 ' + $H + '"') $published $H $lang 'md').Count | Should Be 1
                    # 줄 모양이 다르면 허용 자리가 아니다(문장 속 맨 글자).
                    @(Get-HigherVersionMentions ($withPhrase + "`n그냥 문장 속의 카카오톡 키트 ${H} 입니다.") $published $H $lang 'md').Count | Should Be 1
                }
            }
        }
    }

    # K-075 PR 01 (A5): 종료 코드 표의 번호 모음은 코드가 실제로 돌려주는 번호 모음과 같아야 한다.
    # 코드 쪽: 라우터(src\kakao.ps1)와 명령 파일(src\lib\*.ps1)의 `-ExitCode N`, `return N`, `exit N`. Win32.ps1 은 창 도우미가 쓰는 내부 값이라 뺀다.
    It 'the exit code table lists exactly the codes the router and the commands use, and row 3 no longer names the approved send' {
        $codes = @{}
        $files = @(Join-Path $kitRoot 'src\kakao.ps1') + @(Get-ChildItem -LiteralPath (Join-Path $kitRoot 'src\lib') -Filter '*.ps1' -File | Where-Object { $_.Name -ne 'Win32.ps1' } | ForEach-Object { $_.FullName })
        foreach ($f in $files) {
            foreach ($m in [regex]::Matches((Read-Utf8 $f), '(?<![\w-])(?:-ExitCode\s+|return\s+|exit\s+)(\d+)\b')) { $codes[[int]$m.Groups[1].Value] = $true }
        }
        $source = (@($codes.Keys | Sort-Object) -join ',')
        $source | Should Be '0,1,2,3,4'
        foreach ($d in $docs.Values) {
            $plain = Remove-CodeBlocks (Read-Utf8 $d.Md)
            $head = if ($d.Lang -eq 'ko') { '### 종료 코드 (결과 번호)' } else { '### Exit codes (result numbers)' }
            $start = $plain.IndexOf($head)
            $start | Should BeGreaterThan -1
            $rest = $plain.Substring($start + $head.Length)
            $next = [regex]::Match($rest, '(?m)^#')
            $section = if ($next.Success) { $rest.Substring(0, $next.Index) } else { $rest }
            $rows = @([regex]::Matches($section, '(?m)^\| (\d+) \|'))
            $rows.Count | Should BeGreaterThan 0
            $documented = (@($rows | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object) -join ',')
            $documented | Should Be $source
            # 3번 줄: 지금 제품은 승인되어 있으므로 "코드에서 승인 값이 꺼진 send" 를 지금 나오는 경우처럼 앞세우면 안 된다.
            $row3 = @($section -split "`n" | Where-Object { $_ -match '^\| 3 \|' })
            $row3.Count | Should Be 1
            $stale = if ($d.Lang -eq 'ko') { '코드에서 승인 값이 꺼진 `send`' } else { '`send` while the approval switch is off in the code' }
            $row3[0].Contains($stale) | Should Be $false
        }
    }

    # K-075 PR 01: 현재 선언된 시험 수는 설명서 맨 위(한·영)와 실제 It 개수가 같아야 한다(표의 수는 아래 시험이 본다).
    # CHANGELOG 의 게시된 항목은 게시 당시 수치를 그대로 둔다(현재 수로 강제하지 않는다). 후보판 항목("병합 뒤 게시 예정")이 수를 말하면 그것만 현재 수와 같아야 한다.
    It 'the declared test count in the guide header equals the real count; a CHANGELOG candidate entry, if it states one, too, but published entries keep their own' {
        $total = 0
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $kitRoot 'tests') -Filter '*.Tests.ps1' -File)) { $total += [regex]::Matches((Read-Utf8 $f.FullName), "(?m)^\s+It '").Count }
        $total | Should BeGreaterThan 0
        foreach ($d in $docs.Values) {
            $headLines = (((Read-Utf8 $d.Md) -split "`n") | Select-Object -First 14) -join "`n"
            $pat = if ($d.Lang -eq 'ko') { '선언된 자동 시험 (\d+)개' } else { '(\d+) declared automated tests' }
            $m = @([regex]::Matches($headLines, $pat))
            $m.Count | Should Be 1
            [int]$m[0].Groups[1].Value | Should Be $total
        }
        foreach ($n in @(Get-CandidateDeclaredCounts (Read-Utf8 $changelogPath))) { $n | Should Be $total }
        # 규칙 확인: 게시된 항목의 수치는 보지 않고, 후보판 항목의 수치만 본다.
        $pub = '시험판 게시됨'; $cand = '시험판 병합 뒤 게시 예정'
        @(Get-CandidateDeclaredCounts "## v1.3.0 (2026-12-20, $cand)`n- 시험 (선언 1000개)`n## v1.2.1 (2026-12-15, $pub)`n- 시험 (선언 993개)") -join ',' | Should Be '1000'
        @(Get-CandidateDeclaredCounts "## v1.2.1 (2026-12-15, $pub)`n- 시험 (선언 993개)").Count | Should Be 0
    }

    It 'lists the real number of tests per test file and in total' {
        $actual = @{}
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $kitRoot 'tests') -Filter '*.Tests.ps1' -File)) {
            $actual[($f.Name -replace '\.Tests\.ps1$', '')] = [regex]::Matches((Read-Utf8 $f.FullName), "(?m)^\s+It '").Count
        }
        $total = 0
        foreach ($v in $actual.Values) { $total += $v }
        foreach ($d in $docs.Values) {
            $plain = Remove-CodeBlocks (Read-Utf8 $d.Md)
            $claimed = @{}
            foreach ($m in [regex]::Matches($plain, '(?m)^\|\s*`(\w+)\.Tests\.ps1`\s*\|\s*(\d+)\s*\|')) { $claimed[$m.Groups[1].Value] = [int]$m.Groups[2].Value }
            $claimed.Count | Should Be $actual.Count
            foreach ($k in $actual.Keys) { $claimed[$k] | Should Be $actual[$k] }
            $sum = [regex]::Match($plain, '(?m)^\|\s*\*\*(?:합계|Total)\*\*\s*\|\s*\*\*(\d+)\*\*')
            $sum.Success | Should Be $true
            [int]$sum.Groups[1].Value | Should Be $total
        }
    }
}

Describe 'README: 라이선스' {
    # LICENSE 는 Apache License 2.0(최신판) 전문이어야 하고, 권리자 SoDam AI Studio 가 채워져 있어야 하며, 두 README 가 같은 라이선스를 말해야 한다.
    It 'LICENSE is the full Apache License 2.0 text owned by SoDam AI Studio, and both guides name the same license' {
        $lic = Read-Utf8 (Join-Path $kitRoot 'LICENSE')
        $lic.Length -gt 10000 | Should Be $true
        $lic.Contains('Apache License') | Should Be $true
        $lic.Contains('Version 2.0, January 2004') | Should Be $true
        $lic.Contains('TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION') | Should Be $true
        $lic.Contains('END OF TERMS AND CONDITIONS') | Should Be $true
        $lic.Contains('Copyright 2026 SoDam AI Studio') | Should Be $true
        ($lic -match '\[yyyy\]|\[name of copyright owner\]') | Should Be $false
        foreach ($d in $docs.Values) {
            $t = Read-Utf8 $d.Md
            $t.Contains('Apache License 2.0') | Should Be $true
            $t.Contains('SoDam AI Studio') | Should Be $true
            $t.Contains('](LICENSE)') | Should Be $true
        }
    }
}

Describe 'README: 안전' {
    It 'the html files load nothing from outside, and web addresses appear only as links to the listed official sites' {
        # 불러오는 것(스크립트·스타일 파일·그림·틀·글꼴)과 주소를 바꾸는 태그(base·form·자동 이동)는 하나도 없어야 한다.
        # 링크(href)는 큰따옴표로 쓴 세 가지만 허용한다: 문서 안 이동(#…), 저장소 안 파일(영문·숫자로 시작하는 상대 경로),
        # 아래 공식 사이트로 가는 https 링크(사칭·추적 주소가 섞이지 않게). 그래서 http 주소, //로 시작하는 주소,
        # 문자 코드(&#…;)로 감춘 주소, 링크가 아닌 곳에 쓴 주소도 막힌다.
        $official = @('www.kakaocorp.com', 'www.kakao.com', 'talksafety.kakao.com', 'git-scm.com', 'cli.github.com', 'www.apache.org', 'www.law.go.kr')
        foreach ($d in $docs.Values) {
            $html = Read-Utf8 $d.Html
            $html -match '<script|<link|<img|<iframe|<object|<embed|<source|<base|<form|http-equiv|src=|@import|url\(' | Should Be $false
            [regex]::Matches($html, '(?i)https?://').Count | Should Be ([regex]::Matches($html, '<a href="https://[^"]*">')).Count
            $hrefs = [regex]::Matches($html, 'href="([^"]*)"')
            [regex]::Matches($html, '(?i)href\s*=').Count | Should Be $hrefs.Count
            foreach ($m in $hrefs) {
                $v = $m.Groups[1].Value
                if ($v -match '^https://([^/]+)(/|$)') { $official -contains $Matches[1] | Should Be $true }
                else { $v -match '^(#[^:&]*|[A-Za-z0-9][A-Za-z0-9._/-]*(#[^:&]*)?)$' | Should Be $true }
            }
        }
    }

    It 'contains no e-mail address, phone number or personal user folder' {
        foreach ($d in $docs.Values) {
            foreach ($path in $d.Md, $d.Html) {
                $text = Read-Utf8 $path
                ($text -match '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}') | Should Be $false
                ($text -match '01[016-9][- ]?\d{3,4}[- ]?\d{4}') | Should Be $false
                ($text -match '(?i)C:\\Users\\') | Should Be $false
            }
        }
    }

    It 'has no unfinished-work markers' {
        foreach ($d in $docs.Values) {
            # 대문자 표식만 본다: 실제 파일 이름 tasks/todo.md 의 소문자 todo 는 미완성 표식이 아니다.
            (Read-Utf8 $d.Md) -cmatch '\bTBD\b|\bTODO\b|\bFIXME\b|추후 결정|미정입니다' | Should Be $false
        }
    }
}

# 실물로 확인한 범위와 가짜 자료로만 확인한 범위가 문서 안에서 어긋나지 않게 한다(K-003 검토 6).
Describe 'Readme: 실물 시험 범위 설명' {
    It 'separates what a person checked on the real app from what was only tested with synthetic data, in both languages' {
        $ko = Read-Utf8 $docs.ko.Md
        $en = Read-Utf8 $docs.en.Md
        ($ko -match '실제 카카오톡 내보내기 파일로 보관해 본 적이 없') | Should Be $false
        ($en -match 'never kept a real KakaoTalk export') | Should Be $false
        $koRow = [regex]::Match($ko, '(?m)^\| `kakao export [^\r\n]*').Value
        $enRow = [regex]::Match($en, '(?m)^\| `kakao export [^\r\n]*').Value
        ($koRow -match '가짜 부품 시험만 거쳤습니다') | Should Be $false
        ($enRow -match 'Tested with fake parts and succeeded') | Should Be $false
        $koRow | Should Match '실제 카카오톡에서 일부러 확인하지는 않았습니다'
        $enRow | Should Match 'not deliberately checked on the real KakaoTalk'
        [regex]::Match($ko, '(?m)^> - \*\*지금 되는 것:[^\r\n]*').Value | Should Match '`read`·`search` 는 합성'
        [regex]::Match($en, '(?m)^> - \*\*What works now:[^\r\n]*').Value | Should Match '`read` and `search` were tested only with synthetic'
    }
}
