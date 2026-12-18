# README 변환기(tools\Build-Readme.ps1)와 README 4종(한글/영문 x md/html)을 검사한다.
# 이 시험은 문서가 거짓말을 하지 못하게 한다: 시험 개수·명령 상태·버전·링크·한글/영문 구조가 실제와 같아야 통과한다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Config', 'Help')
. (Join-Path $here '_Load.ps1')
. (Join-Path $kitRoot 'tools\Build-Readme.ps1')
. (Join-Path $here '_ReadmeSplit.ps1')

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

# K-112: 장을 docs\guide 로 옮겨도 같은 대조를 그대로 유지하려고, 내용 시험은 "안내 전체 글"(루트 README + docs\guide\<언어>\*.md 이름순을 이어 붙인 글)을 본다.
# 파일 하나씩 봐야 하는 시험(쪽 안 링크, html 안전, 최신성)은 아래 $allTargets(루트 두 개 + 폴더를 훑어 찾은 모든 장 파일)를 돈다.
$allTargets = @(Get-ReadmeTargets -Root $kitRoot)
function Get-GuideMdFiles([string]$Lang) {
    $dir = Join-Path $kitRoot ('docs\guide\' + $Lang)
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -Filter '*.md' -File | Sort-Object Name | ForEach-Object { $_.FullName })
}
function Read-GuideText($d) {
    $parts = @(Read-Utf8 $d.Md)
    foreach ($f in (Get-GuideMdFiles $d.Lang)) { $parts += (Read-Utf8 $f) }
    return ($parts -join "`n")
}
# 한글·영문 링크 비교용: 언어가 다른 쪽 파일 이름만 같게 맞춘다(docs/guide/ko|en/, README.en, CHANGELOG.en).
function Get-LinkNorm([string[]]$Links) {
    return ((@($Links) | ForEach-Object { ($_ -replace 'docs/guide/(ko|en)/', 'docs/guide/L/') -replace 'README\.en\.(md|html)', 'README.$1' -replace 'CHANGELOG\.en\.md', 'CHANGELOG.md' }) -join ' ')
}
function Assert-NoProblems($Problems) {
    $p = @($Problems | Where-Object { $null -ne $_ -and ([string]$_) -ne '' })
    if ($p.Count -gt 0) { throw ('문제 ' + $p.Count + '개: ' + ((@($p | Select-Object -First 15)) -join ' | ')) }
}
function New-SplitTempTree {
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ('kk-split-' + [guid]::NewGuid().ToString('N'))
    foreach ($d in @('', 'docs\guide\ko', 'docs\guide\en')) { New-Item -ItemType Directory -Path (Join-Path $root $d) -Force | Out-Null }
    return $root
}
function Write-SplitTemp([string]$Root, [string]$Rel, [string]$Text) { [System.IO.File]::WriteAllText((Join-Path $Root $Rel), $Text, (New-Object System.Text.UTF8Encoding($false))) }

$script:KnownAnchors = @(Get-SplitMapRows | ForEach-Object { $_.old_anchor } | Sort-Object -Unique)
function Get-DocShapeFromText([string]$text) {
    $plain = Remove-CodeBlocks $text
    return [pscustomobject]@{
        # 설명서 앵커 23개(앵커 대응표의 옛 앵커)만 센다: 옮긴 장 안내 구간에 복원한 제목 앵커는 언어마다 달라서 한·영 비교에서 뺀다.
        Anchors   = @([regex]::Matches($text, '(?m)^(?:<a id="[^"]+"></a>)+[ \t]*$') | ForEach-Object { [regex]::Matches($_.Value, '<a id="([^"]+)"></a>') | ForEach-Object { $_.Groups[1].Value } } | Where-Object { $script:KnownAnchors -ccontains $_ })
        Levels    = (@([regex]::Matches($plain, '(?m)^(#{1,4}) ') | ForEach-Object { $_.Groups[1].Value.Length }) -join ',')
        Tables    = [regex]::Matches($plain, '(?m)^\|[\s:|-]+\|[ \t]*$').Count
        TableRows = [regex]::Matches($plain, '(?m)^\|').Count
        Fences    = [regex]::Matches($text, '(?m)^```').Count
        Details   = [regex]::Matches($text, '<details>').Count
        ListItems = [regex]::Matches($plain, '(?m)^\s*(?:-|\d+\.) ').Count
        Links     = @([regex]::Matches($plain, '\]\(([^)\s]+)\)') | ForEach-Object { $_.Groups[1].Value })
    }
}
function Get-DocShape([string]$Path) { return (Get-DocShapeFromText (Read-Utf8 $Path)) }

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
        $ko = Get-DocShapeFromText (Read-GuideText $docs.ko)
        $en = Get-DocShapeFromText (Read-GuideText $docs.en)
        ($ko.Anchors -join ',') | Should Be ($en.Anchors -join ',')
        $ko.Levels | Should Be $en.Levels
        $ko.Anchors.Count -ge 19 | Should Be $true
    }

    It 'has the same number of tables, table rows, code blocks, toggles, list items and links' {
        $ko = Get-DocShapeFromText (Read-GuideText $docs.ko)
        $en = Get-DocShapeFromText (Read-GuideText $docs.en)
        $ko.Tables | Should Be $en.Tables
        $ko.TableRows | Should Be $en.TableRows
        $ko.Fences | Should Be $en.Fences
        $ko.Details | Should Be $en.Details
        $ko.ListItems | Should Be $en.ListItems
        (Get-LinkNorm $ko.Links) | Should Be (Get-LinkNorm $en.Links)
    }

    It 'links the two languages to each other' {
        (Read-Utf8 $docs.ko.Md).Contains('](README.en.md)') | Should Be $true
        (Read-Utf8 $docs.en.Md).Contains('](README.md)') | Should Be $true
    }
}

Describe 'README: 링크' {
    It 'every in-page link (#name) points to an existing anchor' {
        foreach ($d in $allTargets) {
            $shape = Get-DocShape $d.Md
            foreach ($t in $shape.Links) {
                if ($t.StartsWith('#')) { ($shape.Anchors -contains $t.Substring(1)) | Should Be $true }
            }
        }
    }

    It 'every link to another file points to a file that exists' {
        foreach ($d in $allTargets) {
            foreach ($t in (Get-DocShape $d.Md).Links) {
                # 웹 주소(https://)는 파일이 아니다. 공식 사이트로만 가는지는 아래 'README: 안전' 의 html 시험이 검사한다.
                # 상대 경로는 그 문서가 놓인 폴더 기준으로 풀어서 본다(장 파일은 docs\guide\ko|en 에 있다).
                if (-not $t.StartsWith('#') -and -not $t.StartsWith('https://')) {
                    $r = Resolve-ReadmeLink -Root $kitRoot -Source $d.Md -Dest $t
                    ($r.Inside -and $r.Exists) | Should Be $true
                }
            }
        }
    }
}

function Get-GuideSection([string]$Text, [string]$Id) {
    $pattern = '(?ms)^<a id="' + $Id + '"></a>\r?\n### (.+?)(?=^### |^<a id=)'
    return [regex]::Match($Text, $pattern).Groups[1].Value
}

Describe 'README: 처음 쓰는 분과 AI 도구 안내' {
    It 'shows how to open PowerShell, paste a command and recognise its output in both guides' {
        foreach ($d in $docs.Values) {
            $first = Get-GuideSection (Read-GuideText $d) 'first-use'
            $terms = if ($d.Lang -eq 'ko') {
                @('처음 쓰는 분', '주소창', '명령 창', '복사', '붙여넣기', '화면 예시', '자주 막히는 곳', '화면에서 본 말', '조치', '인식되지', '동의', '맨 앞')
            } else {
                @('First-time users', 'address bar', 'command window', 'Copy', 'paste', 'Example output', 'Common problems', 'On screen', 'Action', 'not recognized', 'consent', 'foreground')
            }
            foreach ($term in ($terms + @('powershell', 'Ctrl+C', 'Ctrl+V', 'Enter', 'KAKAO_KIT_HOME', 'home check'))) {
                $first | Should Match ([regex]::Escape($term))
            }
            $first | Should Match ('(?m)^카카오톡 키트 ' + (Get-KitVersionPattern) + '\r?$')
        }
    }

    It 'checks the same commands, subcommands and flags against the help table without running the examples' {
        $table = Get-KitHelpTable
        $examples = @{}
        foreach ($d in $docs.Values) {
            $text = (Get-GuideSection (Read-GuideText $d) 'first-use') + "`n" + (Get-GuideSection (Read-GuideText $d) 'ai-tools')
            $lines = @([regex]::Matches($text, '(?m)(?:^|`)(?:\.\\kakao\.cmd|kakao) ([^`\r\n]+)') | ForEach-Object { $_.Groups[1].Value })
            ($lines -ccontains 'version') | Should Be $true
            ($lines -ccontains 'home check') | Should Be $true
            ($lines -ccontains 'help --json') | Should Be $true
            foreach ($line in $lines) {
                $parts = $line -split ' +'
                $cmd = Find-KitHelpCommand -Name $parts[0] -Table $table
                ($null -ne $cmd) | Should Be $true
                $i = 1
                if ($cmd.Subs.Count) {
                    $cmd = Find-KitHelpSub -Command $cmd -Name $parts[$i]
                    ($null -ne $cmd) | Should Be $true
                    $i++
                }
                for (; $i -lt $parts.Count; $i++) {
                    (@($cmd.Options.Name) -ccontains $parts[$i]) | Should Be $true
                }
            }
            $examples[$d.Lang] = $lines -join '|'
        }
        $examples.ko | Should BeExactly $examples.en
    }

    It 'pairs AI permission and error guidance with a short approval rule in each language' {
        foreach ($d in $docs.Values) {
            $ai = Get-GuideSection (Read-GuideText $d) 'ai-tools'
            $terms = if ($d.Lang -eq 'ko') { @('AI 도구에서 쓰기', '종료 코드', '비대화 모드', '미리보기') } else { @('Using AI tools', 'exit code', 'non-interactive mode', 'preview') }
            foreach ($term in ($terms + @('--non-interactive', 'aiRead', 'aiSend', 'needsHuman', 'focusKakao', 'usage.unknownCommand', 'usage.invalid', 'send.unknownResult', 'send.unresolvedAttempt'))) {
                $ai | Should Match ([regex]::Escape($term))
            }
            $rules = [regex]::Match($ai, '(?ms)^```text\r?\n(.+?)^```').Groups[1].Value.Trim()
            $count = @($rules -split '\r?\n' | Where-Object { $_.Trim() }).Count
            ($count -ge 5 -and $count -le 10) | Should Be $true
            $rules | Should Match '--json'
            $rules | Should Match '--dry-run'
            if ($d.Lang -eq 'ko') { $rules | Should Match '사람의 승인' }
            else { $rules | Should Match 'human approval' }
        }
    }
}

Describe 'README: 내용이 실제와 같다' {
    It 'shows the real kit version and the verified KakaoTalk version' {
        $version = Get-KitVersion
        $verified = @(Get-VerifiedKakaoVersions)
        $verified.Count | Should BeGreaterThan 0
        foreach ($d in $docs.Values) {
            $text = Read-GuideText $d
            $text.Contains($version) | Should Be $true
            # 목록의 모든 버전이 문서에 나와야 한다(K-081: 26.9.0.5337, 26.10.0.5364, 26.11.0.5380).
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
            # 줄바꿈(\r, \n)과 탭(\t) 외의 제어 문자(수직 탭 U+000B 등)는 원문과 HTML 어느 쪽에도 없어야 한다(K-081).
            $html = Read-Utf8 $d.Html
            ([regex]::IsMatch($text, '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]')) | Should Be $false
            ([regex]::IsMatch($html, '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]')) | Should Be $false
        }
    }

    # K-076: 출력 예시의 버전은 실제 키트 버전과 같아야 한다(예전 1.1.0 이 남았던 적이 있다). 과거를 적는 변경 이력 표의 줄(`| 날짜 |`)은 뺀다.
    It 'every "카카오톡 키트 X.Y.Z" output example in the guide equals the real kit version' {
        $version = Get-KitVersion
        foreach ($d in $docs.Values) {
            $lines = @((Read-GuideText $d) -split "`n" | Where-Object { $_ -notmatch '^\| \d{4}-\d{2}-\d{2} \|' })
            $found = @($lines | ForEach-Object { [regex]::Matches($_, '(?:카카오톡 키트|KakaoTalk Kit) (\d+\.\d+\.\d+)') } | ForEach-Object { $_.Groups[1].Value })
            $found.Count -ge 4 | Should Be $true
            foreach ($f in $found) { $f | Should Be $version }
        }
    }

    # K-076(K-073 검토 낮음 a·b) + K-075 PR 02(AI 결정 P): 이미 게시된 키트 버전은 "준비 중·미게시" 로 적으면 안 된다(후보판은 해당 없음).
    # 최근 시험판 안내 두 문장(맨 위 기준일 아래 업데이트 절·18장 릴리스 줄)은 게시된 가장 높은 버전을 가리켜야 한다(키트 버전이 후보판이면 후보판이 아니다).
    # export 의 "AI 실행 미확인" 은 정식 CLI 경로(`kakao export` 직접 호출)로 한정해야 한다.
    It 'does not call an already published kit version "in preparation / unpublished", names the highest published version as the latest pre-release, and limits the "AI has not run export" notice to the official CLI path' {
        $version = Get-KitVersion
        $v = [regex]::Escape($version)
        # K-075 PR 01: "게시판" 검사. 최근 시험판 안내는 CHANGELOG 에서 "게시됨" 으로 적힌 가장 높은 버전을 가리킨다(후보판이 있어도 후보판이 아니다).
        $published = [string](Get-PublishedVersion (Read-Utf8 $changelogPath))
        $published | Should Not BeNullOrEmpty
        foreach ($d in $docs.Values) {
            $text = Read-GuideText $d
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
            $plain = Remove-CodeBlocks (Read-GuideText $d)
            $claimed = @([regex]::Matches($plain, '(?m)^\|\s*`kakao (\w+)[^`]*`\s*\|\s*✅') | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
            ($claimed -join ',') | Should Be ($real -join ',')
        }
    }

    # 문서가 코드 문구(``...``)로 인용한 한글 화면 문구는 문구 사전의 문장과 글자 그대로 같아야 한다. 일부만 잘라 인용하면 안 된다.
    # 자리 표시자 <...> 는 사전의 {0} 과 같은 것으로 본다.
    It 'every Korean on-screen message quoted in the guide is word for word in the message dictionary' {
        $known = @($script:KitMessages.Values)
        foreach ($d in $docs.Values) {
            $plain = Remove-CodeBlocks (Read-GuideText $d)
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
            $text = Read-GuideText $d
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
        if ([version]$kit -gt $published) {
            # 후보판: 설명서의 최근 시험판 안내가 후보판을 게시됐다고 하면 안 된다.
            foreach ($d in $docs.Values) {
                $body = (@((Read-GuideText $d) -split "`n" | Where-Object { $_ -notmatch '^\| \d{4}-\d{2}-\d{2} \|' })) -join "`n"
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
        # K-075 PR 03: 5(동의 필요)·6(권한 없음)·7(사람 전용)이 더해졌다. PR 07: 8(비대화 모드에서 카카오톡이 맨 앞이 아님)을 코드가 쓴다.
        $source | Should Be '0,1,2,3,4,5,6,7,8'
        foreach ($d in $docs.Values) {
            $plain = Remove-CodeBlocks (Read-GuideText $d)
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
            $row8 = @($section -split "`n" | Where-Object { $_ -match '^\| 8 \|' })
            $row8.Count | Should Be 1
            $row8[0] | Should Match '--non-interactive'
            $row8[0] | Should Not Match $(if ($d.Lang -eq 'ko') { '예약' } else { 'Reserved' })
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
            $headLines = (((Read-GuideText $d) -split "`n") | Select-Object -First 14) -join "`n"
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
            $plain = Remove-CodeBlocks (Read-GuideText $d)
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
            $t = Read-GuideText $d
            $t.Contains('Apache License 2.0') | Should Be $true
            $t.Contains('SoDam AI Studio') | Should Be $true
            ([regex]::IsMatch($t, '\]\((?:\.\./)*LICENSE\)')) | Should Be $true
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
        foreach ($d in $allTargets) {
            $html = Read-Utf8 $d.Html
            $html -match '<script|<link|<img|<iframe|<object|<embed|<source|<base|<form|http-equiv|src=|@import|url\(' | Should Be $false
            [regex]::Matches($html, '(?i)https?://').Count | Should Be ([regex]::Matches($html, '<a href="https://[^"]*">')).Count
            $hrefs = [regex]::Matches($html, 'href="([^"]*)"')
            [regex]::Matches($html, '(?i)href\s*=').Count | Should Be $hrefs.Count
            foreach ($m in $hrefs) {
                $v = $m.Groups[1].Value
                if ($v -match '^https://([^/]+)(/|$)') { $official -contains $Matches[1] | Should Be $true }
                else { $v -match '^(#[^:&]*|(?:\.\./)*[A-Za-z0-9][A-Za-z0-9._/-]*(#[^:&]*)?)$' | Should Be $true }
            }
        }
    }

    It 'contains no e-mail address, phone number or personal user folder' {
        foreach ($d in $allTargets) {
            foreach ($path in $d.Md, $d.Html) {
                $text = Read-Utf8 $path
                ($text -match '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}') | Should Be $false
                ($text -match '01[016-9][- ]?\d{3,4}[- ]?\d{4}') | Should Be $false
                ($text -match '(?i)C:\\Users\\') | Should Be $false
            }
        }
    }

    It 'has no unfinished-work markers' {
        foreach ($d in $allTargets) {
            # 대문자 표식만 본다: 실제 파일 이름 tasks/todo.md 의 소문자 todo 는 미완성 표식이 아니다.
            (Read-Utf8 $d.Md) -cmatch '\bTBD\b|\bTODO\b|\bFIXME\b|추후 결정|미정입니다' | Should Be $false
        }
    }
}

# 실물로 확인한 범위와 가짜 자료로만 확인한 범위가 문서 안에서 어긋나지 않게 한다(K-003 검토 6).
Describe 'Readme: 실물 시험 범위 설명' {
    It 'separates what a person checked on the real app from what was only tested with synthetic data, in both languages' {
        $ko = Read-GuideText $docs.ko
        $en = Read-GuideText $docs.en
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

# K-112: 설명서를 장 파일(docs\guide\ko|en\NN-slug.md)로 나눈 뒤에도 내용이 줄거나 어긋나지 않게 지킨다.
# 기준 = 분리 직전 main(d4affdf)의 README 고정 사본(tests\fixtures\readme-split\baseline) + 장 기준표(chapters.json) + 앵커 대응표(anchor-map.csv). .git 이 없어도 돈다.
# 읽기만 한다: 네트워크·카카오톡·클립보드·레지스트리를 쓰지 않는다.
Describe 'README 분리: 장 목록과 파일' {
    It 'has exactly the chapter files listed in chapters.json (both directions), as md and html, in ko and en, and every chapter anchor and heading' {
        $list = Get-SplitChapterList
        @($list.chapters).Count | Should Be 19
        $problems = @()
        foreach ($lang in @('ko', 'en')) {
            $want = @($list.chapters | Where-Object { $_.location -ne 'root' } | ForEach-Object { $_.fileName } | Sort-Object)
            $have = @(Get-GuideMdFiles $lang | ForEach-Object { [System.IO.Path]::GetFileName($_) } | Sort-Object)
            foreach ($n in $want) { if ($have -cnotcontains $n) { $problems += ($lang + ' 장 파일 없음: ' + $n) } }
            foreach ($n in $have) { if ($want -cnotcontains $n) { $problems += ($lang + ' 기준표에 없는 장 파일: ' + $n) } }
            foreach ($n in $want) {
                if (-not (Test-Path -LiteralPath (Join-Path $kitRoot ('docs\guide\' + $lang + '\' + [System.IO.Path]::ChangeExtension($n, '.html'))))) { $problems += ($lang + ' html 없음: ' + $n) }
            }
            $rootText = Read-Utf8 (Join-Path $kitRoot (Get-SplitRootName $lang))
            foreach ($c in $list.chapters) {
                if ($rootText -cnotmatch ('(?m)^<a id="' + [regex]::Escape($c.anchor) + '"></a>\s*$')) { $problems += ($lang + ' 루트에 장 앵커 없음: ' + $c.anchor) }
                $body = $rootText
                if ($c.location -ne 'root') {
                    $f = Join-Path $kitRoot ('docs\guide\' + $lang + '\' + $c.fileName)
                    if (-not (Test-Path -LiteralPath $f)) { continue }
                    $body = Read-Utf8 $f
                    if ($body -cnotmatch ('(?m)^<a id="' + [regex]::Escape($c.anchor) + '"></a>\s*$')) { $problems += ($lang + ' 장 파일에 앵커 없음: ' + $c.fileName) }
                }
                if (-not (($body -split "`n" | ForEach-Object { $_.TrimEnd() }) -ccontains ('## ' + $c.$lang.title))) { $problems += ($lang + ' ' + $c.n + '장 제목 줄 없음: ' + $c.$lang.title) }
            }
        }
        Assert-NoProblems $problems
    }

    It 'has every guide html fresh, no orphan html, and a ko/en pair for every chapter file' {
        $problems = @()
        foreach ($t in @(Get-ReadmeTargets -Root $kitRoot)) {
            $want = New-ReadmePage -Markdown (Read-Utf8 $t.Md) -Lang $t.Lang
            if (-not (Test-Path -LiteralPath $t.Html)) { $problems += ('html 없음: ' + $t.Html); continue }
            if ((Read-Utf8 $t.Html) -cne $want) { $problems += ('최신이 아님: ' + $t.Html) }
        }
        foreach ($p in @(Get-ReadmeGuideProblems -Root $kitRoot)) { $problems += $p }
        Assert-NoProblems $problems
    }

    It 'keeps the checkers honest: a temporary tree with a missing pair, an orphan html, a broken anchor and a bad link is reported' {
        $root = New-SplitTempTree
        try {
            Write-SplitTemp $root 'README.md' "<a id=`"top`"></a>`n# t`n[ok](docs/guide/ko/01-a.md#a) [bad](docs/guide/ko/01-a.md#nope) [gone](docs/guide/ko/09-z.md) [out](../outside.md)`n"
            Write-SplitTemp $root 'README.en.md' "<a id=`"top`"></a>`n# t`n"
            Write-SplitTemp $root 'docs\guide\ko\01-a.md' "<a id=`"a`"></a>`n## 1. a`n"
            Write-SplitTemp $root 'docs\guide\ko\02-b.html' '<html></html>'
            Write-SplitTemp $root 'docs\guide\en\03-c.md' "<a id=`"c`"></a>`n## 3. c`n"
            $guide = (@(Get-ReadmeGuideProblems -Root $root)) -join "`n"
            $links = (@(Get-ReadmeLinkProblems -Root $root)) -join "`n"
            $guide | Should Match '낡은 html'
            $guide | Should Match '영문 짝이 없는'
            $guide | Should Match '한글 짝이 없는'
            $links | Should Match '#nope'
            $links | Should Match '09-z'
            $links | Should Match 'outside'
            ($links -match '#a\)') | Should Be $false
        }
        finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'README 분리: 링크와 앵커' {
    It 'has no broken link in any md or html (file, fragment, outside-repo, html-to-md)' {
        Assert-NoProblems (Get-ReadmeLinkProblems -Root $kitRoot)
    }

    It 'keeps every old anchor working through the anchor map (md and html, ko and en)' {
        $rows = Get-SplitMapRows
        @($rows).Count | Should Be 92
        Assert-NoProblems (Get-SplitAnchorMapProblems -Root $kitRoot)
    }

    It 'keeps every baseline anchor including the automatic heading anchors (duplicate suffixes, Korean headings), points them to the moved chapter, and has no anchor twice in one file' {
        Assert-NoProblems (Get-SplitHeadingAnchorProblems -Root $kitRoot)
    }

    It 'splits the root guide into kept lines and one stub per moved chapter (a stub ends at the first anchor that is not its own)' {
        $info = @(
            [pscustomobject]@{ Anchor = 'about'; Ids = @('r1', 'r2') },
            [pscustomobject]@{ Anchor = 'status'; Ids = @('s1') }
        )
        $lines = @('head', '<a id="about"></a>', '<a id="r1"></a><a id="r2"></a>', '', '> link', '<a id="status"></a>', '<a id="s1"></a>', '> link2', '', '<a id="quickstart"></a>', '## 5.')
        $p = Split-SplitRootStubs $lines $info
        ($p.Kept -join '|') | Should Be 'head|<a id="quickstart"></a>|## 5.'
        $p.Stubs.Count | Should Be 2
        @($p.Stubs['about']).Count | Should Be 4
        @($p.Stubs['status']).Count | Should Be 4
        # 다른 장의 앵커가 끼면 구간이 거기서 끝난다
        $p2 = Split-SplitRootStubs @('<a id="about"></a>', '<a id="s1"></a>', '> x') $info
        @($p2.Stubs['about']).Count | Should Be 1
        (@($p2.Kept) -join '|') | Should Be '<a id="s1"></a>|> x'
    }
}

Describe 'README 분리: 내용이 줄지 않았다' {
    It 'keeps the fixed baseline copies equal to the recorded sha256 values and chapter ranges' {
        $list = Get-SplitChapterList
        foreach ($lang in @('ko', 'en')) {
            $base = Get-SplitBaselineLines $lang
            $base.Count | Should Be 2352
            $h = $list.rootHead.$lang
            (Get-TextSha256 ((@($base | Select-Object -Skip ($h.startLine - 1) -First $h.lineCount)) -join "`n")) | Should Be $h.sha256
            $next = $h.startLine + $h.lineCount
            foreach ($c in @($list.chapters | Sort-Object { [int]$_.n })) {
                $e = $c.$lang
                $e.startLine | Should Be $next
                (Get-TextSha256 ((@($base | Select-Object -Skip ($e.startLine - 1) -First $e.lineCount)) -join "`n")) | Should Be $e.sha256
                $next = $e.startLine + $e.lineCount
            }
            $next | Should Be 2353
        }
    }

    It 'detects tampering: one changed character, one dropped line or one added line is not accepted' {
        $list = Get-SplitChapterList
        $c = $list.chapters | Where-Object { $_.n -eq 17 }
        $base = Get-SplitBaselineLines 'ko'
        $lines = @($base | Select-Object -Skip ($c.ko.startLine - 1) -First $c.ko.lineCount)
        (Get-TextSha256 ($lines -join "`n")) | Should Be $c.ko.sha256
        $changed = @($lines); $changed[3] = $changed[3] + '.'
        (Get-TextSha256 ($changed -join "`n")) | Should Not Be $c.ko.sha256
        (Get-TextSha256 ((@($lines | Select-Object -First ($lines.Count - 1))) -join "`n")) | Should Not Be $c.ko.sha256
        (Get-TextSha256 ((@($lines) + @('x')) -join "`n")) | Should Not Be $c.ko.sha256
        (@(Compare-SplitExact -Want @('a', 'b', 'c') -Got @('a', 'b', 'c'))).Count | Should Be 0
        (@(Compare-SplitExact -Want @('a', 'b', 'c', '') -Got @('a', 'b', 'c'))).Count | Should Be 0
        (@(Compare-SplitExact -Want @('a', 'b', 'c') -Got @('a', 'c'))).Count | Should BeGreaterThan 0
        (@(Compare-SplitExact -Want @('a', 'b', 'c') -Got @('a', 'b', 'x', 'c'))).Count | Should BeGreaterThan 0
        (@(Compare-SplitExact -Want @('a', 'b', 'c') -Got @('a', 'b', 'c', 'x'))).Count | Should BeGreaterThan 0
        (@(Compare-SplitExact -Want @('a', 'b', 'c') -Got @('a', 'b', 'c', 'c'))).Count | Should BeGreaterThan 0
        (@(Compare-SplitExact -Want @('a', 'b', 'c') -Got @('c', 'b', 'a'))).Count | Should BeGreaterThan 0
        (@(Compare-SplitExact -Want @('a', '', 'c') -Got @('a', 'c'))).Count | Should BeGreaterThan 0
        # 허용 편집: 기준 줄 번호 한 곳에만, 한 번만 적용된다(번호가 없거나 remove 가 기준과 다르면 문제).
        $probs = New-Object 'System.Collections.Generic.List[string]'
        $edit = [pscustomobject]@{ File = 'f'; AfterLine = 1; Remove = @('b'); Add = @('B', 'B2') }
        $r1 = Add-SplitEdits -Texts @('a', 'b', 'c') -Nums @(1, 2, 3) -Edits @($edit) -Label 'x' -Problems $probs
        ($r1.Texts -join ',') | Should Be 'a,B,B2,c'
        $probs.Count | Should Be 0
        $null = Add-SplitEdits -Texts @('a', 'b', 'c') -Nums @(1, 2, 3) -Edits @([pscustomobject]@{ File = 'f'; AfterLine = 9; Remove = @(); Add = @('x') }) -Label 'x' -Problems $probs
        $null = Add-SplitEdits -Texts @('a', 'b', 'c') -Nums @(1, 2, 3) -Edits @([pscustomobject]@{ File = 'f'; AfterLine = 1; Remove = @('zzz'); Add = @('x') }) -Label 'x' -Problems $probs
        $probs.Count | Should Be 2
    }

    It 'keeps every baseline line (root and moved chapters, ko and en) in order, except values masked as volatile or edits listed in approved-edits.json' {
        $problems = @()
        foreach ($lang in @('ko', 'en')) {
            $r = Get-SplitLosslessReport -Root $kitRoot -Lang $lang
            foreach ($p in $r.Problems) { $problems += $p }
        }
        Assert-NoProblems $problems
    }

    It 'keeps chapter 17 (legal) identical to the baseline apart from link destinations rewritten for the new folder' {
        $problems = @()
        foreach ($lang in @('ko', 'en')) { foreach ($p in (Get-SplitVerbatimShaProblems -Root $kitRoot -Lang $lang)) { $problems += $p } }
        Assert-NoProblems $problems
    }

    It 'ends every guide md and CHANGELOG.en.md with exactly one line feed (no blank line at the end, no CR)' {
        Assert-NoProblems (Get-SplitWhitespaceProblems -Root $kitRoot)
    }

    It 'rejects approved edits that sit outside their chapter file, in the legal chapter, or in a file that is not in the chapter table' {
        $list = Get-SplitChapterList
        $dev = $list.chapters | Where-Object { $_.n -eq 18 }
        $legal = $list.chapters | Where-Object { $_.n -eq 17 }
        $edits = @(
            @{ file = 'docs/guide/ko/18-dev.md'; afterLine = 10; remove = @(); add = @('x') },
            @{ file = 'docs/guide/ko/17-legal.md'; afterLine = ($legal.ko.startLine + 1); remove = @(); add = @('x') },
            @{ file = 'docs/guide/ko/99-nope.md'; afterLine = 5; remove = @(); add = @('x') },
            @{ file = 'docs/guide/ko/18-dev.md'; afterLine = ($dev.ko.startLine + 1); remove = @('이 줄은 기준에 없습니다'); add = @('x') }
        )
        $script:SplitEditsText = (@{ ko = $edits; en = @() } | ConvertTo-Json -Depth 6)
        try { $r = Get-SplitLosslessReport -Root $kitRoot -Lang 'ko' } finally { $script:SplitEditsText = $null }
        $all = $r.Problems -join "`n"
        $all | Should Match '장 밖'
        $all | Should Match '편집을 둘 수 없음'
        $all | Should Match '기준표에 없음'
        $all | Should Match 'remove 가 기준 줄과 다름'
    }

    It 'accepts only new history rows right under the table header of the chapter 14 table, and keeps every approved old row as it was (ko and en)' {
        Assert-NoProblems (Get-SplitHistoryProblems -Root $kitRoot)
        foreach ($lang in @('ko', 'en')) {
            $lines = Split-TextLines (Read-SplitText (Join-Path $kitRoot ('docs\guide\' + $lang + '\14-changelog.md')))
            $tb = Get-SplitHistoryTable -Lines $lines -Lang $lang
            $tb.Problems.Count | Should Be 0
            $row = '| 2026-12-18 | ' + $lang + ' new row |'
            $row2 = '| 2026-12-19 | ' + $lang + ' second \| row |'
            # 올바른 새 행 1개·2개: 문제 없고 새 행으로 세어진다
            $one = @($lines[0..($tb.Start - 1)]) + @($row) + @($lines[$tb.Start..($lines.Count - 1)])
            $r1 = Get-SplitHistoryReport -Lines $one -Lang $lang
            $r1.Problems.Count | Should Be 0
            @($r1.New).Count | Should Be 1
            $two = @($lines[0..($tb.Start - 1)]) + @($row2, $row) + @($lines[$tb.Start..($lines.Count - 1)])
            $r2 = Get-SplitHistoryReport -Lines $two -Lang $lang
            $r2.Problems.Count | Should Be 0
            @($r2.New).Count | Should Be 2
            # 새 행을 빼면 원래 줄과 똑같다
            ((Remove-SplitNewHistoryRows $two $lang) -join "`n") | Should Be ($lines -join "`n")
        }
    }

    It 'rejects every way of breaking the chapter 14 history table: old rows deleted, edited, copied or reordered, new rows in the wrong place or with a bad date, cells, text, repeat or header' {
        foreach ($lang in @('ko', 'en')) {
            $lines = Split-TextLines (Read-SplitText (Join-Path $kitRoot ('docs\guide\' + $lang + '\14-changelog.md')))
            $tb = Get-SplitHistoryTable -Lines $lines -Lang $lang
            $s = $tb.Start; $e = $tb.End
            $good = '| 2026-12-18 | ' + $lang + ' new row |'
            $pre = @($lines[0..($s - 1)])
            $rows = @($lines[$s..($e - 1)])
            $post = @($lines[$e..($lines.Count - 1)])
            $cases = [ordered]@{
                'delete an old row'                = @($pre) + @($rows | Select-Object -Skip 1) + $post
                'delete the last old row'          = @($pre) + @($rows | Select-Object -First ($rows.Count - 1)) + $post
                'edit an old row'                  = @($pre) + @($rows[0..2]) + @($rows[3] + ' x') + @($rows[4..($rows.Count - 1)]) + $post
                'copy an old row on top'           = @($pre) + @($rows[0]) + $rows + $post
                'copy an old row in the middle'    = @($pre) + @($rows[0..4]) + @($rows[4]) + @($rows[5..($rows.Count - 1)]) + $post
                'reorder two old rows'             = @($pre) + @($rows[1], $rows[0]) + @($rows[2..($rows.Count - 1)]) + $post
                'new row in the middle'            = @($pre) + @($rows[0..4]) + @($good) + @($rows[5..($rows.Count - 1)]) + $post
                'new row at the end of the table'  = @($pre) + $rows + @($good) + $post
                'impossible date'                  = @($pre) + @('| 2026-02-30 | x |') + $rows + $post
                'wrong date format'                = @($pre) + @('| 18.12.2026 | x |') + $rows + $post
                'date before the last approved one' = @($pre) + @('| 2026-12-17 | x |') + $rows + $post
                'one cell'                         = @($pre) + @('| 2026-12-18 |') + $rows + $post
                'three cells'                      = @($pre) + @('| 2026-12-18 | a | b |') + $rows + $post
                'empty text cell'                  = @($pre) + @('| 2026-12-18 |   |') + $rows + $post
                'two equal new rows'               = @($pre) + @($good, $good) + $rows + $post
                'old row copied with spaces around cells' = @($pre) + @($rows[2].Replace('| ', '|  ') + '  ') + $rows + $post
                'old row copied with a trailing space' = @($pre) + @($rows[2] + ' ') + $rows + $post
                'second table with a valid row (separator twice)' = @($pre) + $rows + $post + @('', '| a | b |', '|---|---|', '| 2026-12-19 | x |')
                'separator twice right after the table' = @($pre) + @('|---|---|') + $rows + $post
                'line that is not a table row'     = @($pre) + @('2026-12-18 not a row') + $rows + $post
                'header missing'                   = @($lines | Where-Object { $_ -cne $lines[$s - 2] })
                'header twice'                     = @($lines) + @($lines[($s - 2)..($s - 1)]) + @($good)
                'separator missing'                = @($lines | Where-Object { $_ -cne '|---|---|' })
            }
            foreach ($k in $cases.Keys) {
                $r = Get-SplitHistoryReport -Lines @($cases[$k]) -Lang $lang
                if ($r.Problems.Count -eq 0) { throw ('[' + $lang + '] 이 경우가 통과해서는 안 됨: ' + $k) }
            }
        }
    }

    It 'lets an approved new history row move into history-rows.json without any approved-edits entry (add the row, update the list, still passes)' {
        $root = New-SplitTempTree
        try {
            foreach ($f in @('README.md', 'README.en.md', 'CHANGELOG.md', 'CHANGELOG.en.md')) { Copy-Item -LiteralPath (Join-Path $kitRoot $f) -Destination (Join-Path $root $f) }
            foreach ($lang in @('ko', 'en')) { Get-ChildItem -LiteralPath (Join-Path $kitRoot ('docs\guide\' + $lang)) -Filter '*.md' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $root ('docs\guide\' + $lang + '\' + $_.Name)) } }
            $pinJson = Read-SplitText (Join-Path $script:SplitFix 'history-rows.json') | ConvertFrom-Json
            $newRows = @{}
            $stage = 0
            foreach ($lang in @('ko', 'en')) {
                $f = Join-Path $root ('docs\guide\' + $lang + '\14-changelog.md')
                $lines = Split-TextLines (Read-SplitText $f)
                $tb = Get-SplitHistoryTable -Lines $lines -Lang $lang
                $newRows[$lang] = '| 2026-12-19 | ' + $lang + ' approved row |'
                $new = @($lines | Select-Object -First $tb.Start) + @($newRows[$lang]) + @($lines | Select-Object -Skip $tb.Start)
                Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') (($new -join "`n") + "`n")
            }
            # 1) 승인 전: 새 행으로 통과
            Assert-NoProblems (Get-SplitHistoryProblems -Root $root)
            foreach ($lang in @('ko', 'en')) { (Get-SplitLosslessReport -Root $root -Lang $lang).Problems.Count | Should Be 0 }
            # 2) 승인 뒤: 목록 맨 앞에 행을 더하고 개수·sha256 을 고침(approved-edits 는 그대로) -> 여전히 통과
            foreach ($lang in @('ko', 'en')) {
                $rows = @($newRows[$lang]) + @($pinJson.$lang.rows)
                $pinJson.$lang.rows = $rows
                $pinJson.$lang.count = $rows.Count
                $pinJson.$lang.sha256 = Get-TextSha256 ($rows -join "`n")
            }
            $script:SplitHistoryText = ($pinJson | ConvertTo-Json -Depth 6)
            try {
                Assert-NoProblems (Get-SplitHistoryProblems -Root $root)
                foreach ($lang in @('ko', 'en')) { (Get-SplitLosslessReport -Root $root -Lang $lang).Problems.Count | Should Be 0 }
                # 3) 승인된 목록 위에 또 새 행: 통과
                foreach ($lang in @('ko', 'en')) {
                    $f = Join-Path $root ('docs\guide\' + $lang + '\14-changelog.md')
                    $lines = Split-TextLines (Read-SplitText $f)
                    $tb = Get-SplitHistoryTable -Lines $lines -Lang $lang
                    $new = @($lines | Select-Object -First $tb.Start) + @('| 2026-12-20 | ' + $lang + ' next |') + @($lines | Select-Object -Skip $tb.Start)
                    Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') (($new -join "`n") + "`n")
                }
                Assert-NoProblems (Get-SplitHistoryProblems -Root $root)
                foreach ($lang in @('ko', 'en')) { (Get-SplitLosslessReport -Root $root -Lang $lang).Problems.Count | Should Be 0 }
                # 4) 목록에 행이 있는데 파일에서 그 행이 지워졌으면 실패
                foreach ($lang in @('ko', 'en')) {
                    $f = Join-Path $root ('docs\guide\' + $lang + '\14-changelog.md')
                    $lines = Split-TextLines (Read-SplitText $f)
                    $tb = Get-SplitHistoryTable -Lines $lines -Lang $lang
                    $cut = @($lines | Select-Object -First $tb.Start) + @($lines | Select-Object -Skip ($tb.Start + 2))
                    Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') (($cut -join "`n") + "`n")
                }
                (Get-SplitHistoryProblems -Root $root).Count | Should BeGreaterThan 0
            } finally { $script:SplitHistoryText = $null }
        } finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'fails when only one language gets a new history row, or a new history row lands in another chapter or the legal chapter' {
        $root = New-SplitTempTree
        try {
            foreach ($f in @('README.md', 'README.en.md', 'CHANGELOG.md', 'CHANGELOG.en.md')) { Copy-Item -LiteralPath (Join-Path $kitRoot $f) -Destination (Join-Path $root $f) }
            foreach ($lang in @('ko', 'en')) { Get-ChildItem -LiteralPath (Join-Path $kitRoot ('docs\guide\' + $lang)) -Filter '*.md' | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $root ('docs\guide\' + $lang + '\' + $_.Name)) } }
            Assert-NoProblems (Get-SplitHistoryProblems -Root $root)
            foreach ($lang in @('ko', 'en')) { (Get-SplitLosslessReport -Root $root -Lang $lang).Problems.Count | Should Be 0 }
            # 올바른 새 행(한·영 하나씩)은 표 비교와 줄 대조 모두 통과
            foreach ($lang in @('ko', 'en')) {
                $f = Join-Path $root ('docs\guide\' + $lang + '\14-changelog.md')
                $lines = Split-TextLines (Read-SplitText $f)
                $tb = Get-SplitHistoryTable -Lines $lines -Lang $lang
                $new = @($lines[0..($tb.Start - 1)]) + @('| 2026-12-19 | ' + $lang + ' ok |') + @($lines[$tb.Start..($lines.Count - 1)])
                Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') (($new -join "`n") + "`n")
            }
            Assert-NoProblems (Get-SplitHistoryProblems -Root $root)
            foreach ($lang in @('ko', 'en')) { (Get-SplitLosslessReport -Root $root -Lang $lang).Problems.Count | Should Be 0 }
            # 한쪽 언어만
            $f = Join-Path $root 'docs\guide\en\14-changelog.md'
            $lines = Split-TextLines (Read-SplitText $f)
            $tb = Get-SplitHistoryTable -Lines $lines -Lang 'en'
            Write-SplitTemp $root 'docs\guide\en\14-changelog.md' ((@($lines | Select-Object -First $tb.Start) + @($lines | Select-Object -Skip ($tb.Start + 1)) -join "`n") + "`n")
            (Get-SplitHistoryProblems -Root $root) -join "`n" | Should Match '한·영이 다름'
            Write-SplitTemp $root 'docs\guide\en\14-changelog.md' (($lines -join "`n") + "`n")
            # 표 밖(표 끝난 뒤)에 더한 새 행: 줄 대조가 막는다
            foreach ($lang in @('ko', 'en')) {
                $p14 = Join-Path $root ('docs\guide\' + $lang + '\14-changelog.md')
                $orig14 = Read-SplitText $p14
                $tbx = Get-SplitHistoryTable -Lines (Split-TextLines $orig14) -Lang $lang
                $ls = Split-TextLines $orig14
                $bad = @($ls | Select-Object -First $tbx.End) + @('', '| 2026-12-19 | after the table |') + @($ls | Select-Object -Skip $tbx.End)
                Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') (($bad -join "`n") + "`n")
                if ((Get-SplitLosslessReport -Root $root -Lang $lang).Problems.Count -eq 0) { throw ('표 밖 새 행이 통과함: ' + $lang) }
                Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') $orig14
            }
            # 14장 안의 다른 표(표 아래)에 넣은 유효 모양 행: 줄 대조가 막는다
            foreach ($lang in @('ko', 'en')) {
                $p14 = Join-Path $root ('docs\guide\' + $lang + '\14-changelog.md')
                $orig14 = Read-SplitText $p14
                Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') ($orig14.TrimEnd("`n") + "`n`n| Date | Text |`n| --- | --- |`n| 2026-12-19 | other table |`n")
                if ((Get-SplitLosslessReport -Root $root -Lang $lang).Problems.Count -eq 0) { throw ('다른 머리의 표 행이 통과함: ' + $lang) }
                Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') ($orig14.TrimEnd("`n") + "`n`n| a | b |`n|---|---|`n| 2026-12-19 | other table |`n")
                if ((Get-SplitHistoryProblems -Root $root).Count -eq 0) { throw ('다른 표의 구분선이 통과함: ' + $lang) }
                if ((Get-SplitLosslessReport -Root $root -Lang $lang).Problems.Count -eq 0) { throw ('다른 표의 행이 통과함: ' + $lang) }
                Write-SplitTemp $root ('docs\guide\' + $lang + '\14-changelog.md') $orig14
            }
            # 다른 장과 17장의 같은 모양 새 행
            foreach ($name in @('18-dev.md', '17-legal.md', '16-faq.md')) {
                $p = Join-Path $root ('docs\guide\ko\' + $name)
                $orig = Read-SplitText $p
                Write-SplitTemp $root ('docs\guide\ko\' + $name) ($orig.TrimEnd("`n") + "`n| 2026-12-19 | extra |`n")
                $rep = Get-SplitLosslessReport -Root $root -Lang 'ko'
                if ($rep.Problems.Count -eq 0) { throw ('다른 장에 더한 새 행이 통과함: ' + $name) }
                Write-SplitTemp $root ('docs\guide\ko\' + $name) $orig
            }
        } finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'has the same shape in the ko and en file of every chapter (anchors, headings, tables, fences, lists, links)' {
        $problems = @()
        foreach ($c in @((Get-SplitChapterList).chapters | Where-Object { $_.location -ne 'root' })) {
            $kf = Join-Path $kitRoot ('docs\guide\ko\' + $c.fileName)
            $ef = Join-Path $kitRoot ('docs\guide\en\' + $c.fileName)
            if (-not ((Test-Path -LiteralPath $kf) -and (Test-Path -LiteralPath $ef))) { $problems += ('짝 파일 없음: ' + $c.fileName); continue }
            $k = Get-DocShape $kf
            $e = Get-DocShape $ef
            foreach ($f in @('Levels', 'Tables', 'TableRows', 'Fences', 'Details', 'ListItems')) { if ($k.$f -ne $e.$f) { $problems += ($c.fileName + ' ' + $f + ' 다름: ' + $k.$f + ' / ' + $e.$f) } }
            if (($k.Anchors -join ',') -cne ($e.Anchors -join ',')) { $problems += ($c.fileName + ' 앵커 다름') }
            if ((Get-LinkNorm $k.Links) -cne (Get-LinkNorm $e.Links)) { $problems += ($c.fileName + ' 링크 다름') }
        }
        Assert-NoProblems $problems
    }
}

Describe 'CHANGELOG 영문판' {
    $enPath = Join-Path $kitRoot 'CHANGELOG.en.md'

    It 'exists and has the same version headings as the Korean CHANGELOG for every version from 1.10.0 on' {
        Test-Path -LiteralPath $enPath | Should Be $true
        $ko = Get-ChangelogSections (Read-Utf8 $changelogPath)
        $en = Get-ChangelogSections (Read-Utf8 $enPath)
        $koNew = @($ko.Sections | Where-Object { $_.Version -and [version]$_.Version -ge [version]'1.10.0' })
        $koNew.Count | Should BeGreaterThan 13
        $enNew = @($en.Sections | Where-Object { $_.Version })
        ($enNew | ForEach-Object { $_.Version }) -join ',' | Should Be (@($koNew | ForEach-Object { $_.Version }) -join ',')
        # 제목은 글자까지 같을 필요가 없다: 버전·날짜·게시 상태를 각각 비교한다(영문은 `(날짜, pre-release published)` 꼴, 한글 낱말을 쓰지 않는다).
        for ($i = 0; $i -lt $koNew.Count; $i++) {
            $kp = Get-ChangelogHeadingParts $koNew[$i].Heading 'ko'
            $ep = Get-ChangelogHeadingParts $enNew[$i].Heading 'en'
            ($null -ne $kp) | Should Be $true
            ($null -ne $ep) | Should Be $true
            $ep.Version | Should Be $kp.Version
            $ep.Date | Should Be $kp.Date
            $ep.Status | Should Be $kp.Status
        }
        (Get-ChangelogHeadingParts '## v1.0.0 (2026-01-01, 시험판 게시됨)' 'en') | Should BeNullOrEmpty
        (Get-ChangelogHeadingParts '## v1.0.0 (2026-01-01, pre-release published)' 'en').Status | Should Be 'published'
        (Get-ChangelogHeadingParts '## v1.0.0 (2026-01-01, pre-release to be published after merge)' 'en').Status | Should Be 'pending'
        $scope = @(Get-ChangelogScope | Where-Object { $_.Kind -eq 'translate' } | ForEach-Object { $_.Version.TrimStart('v') })
        $scope.Count | Should Be 14
        foreach ($v in $scope) { (@($enNew | ForEach-Object { $_.Version }) -contains $v) | Should Be $true }
    }

    It 'keeps every number and `code span` of each Korean section (and the preface) in the English one, with the same counts' {
        $ko = Get-ChangelogSections (Read-Utf8 $changelogPath)
        $en = Get-ChangelogSections (Read-Utf8 $enPath)
        $problems = @()
        foreach ($p in (Compare-ChangelogTokens $ko.Preface $en.Preface '머리말')) { $problems += $p }
        foreach ($s in @($en.Sections | Where-Object { $_.Version })) {
            $k = @($ko.Sections | Where-Object { $_.Version -eq $s.Version })
            if ($k.Count -ne 1) { $problems += ('한글판에 없는 버전 ' + $s.Version); continue }
            foreach ($p in (Compare-ChangelogTokens @($k[0].Lines) @($s.Lines) ('v' + $s.Version))) { $problems += $p }
        }
        Assert-NoProblems $problems
    }

    It 'contains no Hangul outside code spans and link URLs (the version headings are English too), and points older history to the Korean file' {
        $text = Read-Utf8 $enPath
        $problems = @()
        $inCode = $false
        $n = 0
        foreach ($line in ($text -split "`n")) {
            $n++
            if ($line -match '^```') { $inCode = -not $inCode; continue }
            if ($inCode) { continue }
            $x = [regex]::Replace($line, '`[^`]*`', ' ')
            $x = [regex]::Replace($x, '\]\([^)]*\)', '] ')
            if ($x -match '[\uAC00-\uD7A3\u3131-\u318E]') { $problems += ('줄 ' + $n + ' 에 한글') }
        }
        Assert-NoProblems $problems
        # 이전 기록 안내: 버전 절이 아닌 `## ` 절(영문 제목)에 '이전' 뜻의 말과 한글판 CHANGELOG.md 링크가 있어야 한다.
        $older = @((Get-ChangelogSections $text).Sections | Where-Object { -not $_.Version -and ($_.Heading -match '(?i)older|earlier|previous') })
        $older.Count | Should Be 1
        (($older[0].Lines -join "`n") -match '\]\(CHANGELOG\.md[^)]*\)') | Should Be $true
    }

    It 'links only to files and anchors that exist, and the English guide points to CHANGELOG.en.md rather than the Korean file' {
        $problems = @()
        foreach ($dest in @(Get-ReadmeLinkTargets -Path $enPath)) {
            $r = Resolve-ReadmeLink -Root $kitRoot -Source $enPath -Dest $dest
            if ($r.External) { continue }
            if (-not ($r.Inside -and $r.Exists)) { $problems += ('링크 대상 없음: ' + $dest); continue }
            if ($r.Fragment -ne '' -and (@(Get-ReadmeAnchors -Path $r.Full) -cnotcontains $r.Fragment)) { $problems += ('앵커 없음: ' + $dest) }
        }
        $guideEn = Read-GuideText $docs.en
        if ([regex]::IsMatch($guideEn, '\]\((?:\.\./)*CHANGELOG\.md\)')) { $problems += '영문 설명서가 한글 CHANGELOG.md 로 바로 이어짐' }
        ([regex]::IsMatch($guideEn, '\]\((?:\.\./)*CHANGELOG\.en\.md[^)]*\)')) | Should Be $true
        Assert-NoProblems $problems
    }
}
