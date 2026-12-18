# README 장 분리(K-112) 시험 도우미. tests\Readme.Tests.ps1 이 점(.)으로 불러온다(Build-Readme.ps1 을 먼저 불러온 뒤).
# 기준 = 분리 직전 main(d4affdf)의 README 두 개 고정 사본 + 장 기준표(chapters.json) + 앵커 대응표(anchor-map.csv) + CHANGELOG 번역 범위(changelog-scope.txt).
# 이 파일은 시험과 사람이 보는 보고서(artifacts)가 같은 계산을 쓰게 하려고 따로 둔다. 제품 코드(src\)와 무관하다.
$script:SplitFix = Join-Path $PSScriptRoot 'fixtures\readme-split'

function Read-SplitText([string]$Path) { return ([System.IO.File]::ReadAllText($Path, (New-Object System.Text.UTF8Encoding($false))).Replace("`r`n", "`n")) }

# 글 -> 줄 목록. 맨 끝 줄바꿈 하나는 줄이 아니다.
function Split-TextLines([string]$Text) {
    $lines = @($Text.Replace("`r`n", "`n") -split "`n")
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines = @($lines | Select-Object -First ($lines.Count - 1)) }
    return , $lines
}

function Get-TextSha256([string]$Text) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return (($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) | ForEach-Object { $_.ToString('x2') }) -join '') }
    finally { $sha.Dispose() }
}

function Get-SplitChapterList { return (Read-SplitText (Join-Path $script:SplitFix 'chapters.json') | ConvertFrom-Json) }
function Get-SplitMapRows { return @(Import-Csv -LiteralPath (Join-Path $script:SplitFix 'anchor-map.csv') -Encoding UTF8) }
function Get-SplitBaselineLines([string]$Lang) {
    $name = 'README.md'
    if ($Lang -eq 'en') { $name = 'README.en.md' }
    return , (Split-TextLines (Read-SplitText (Join-Path $script:SplitFix ('baseline\' + $name))))
}
function Get-SplitRootName([string]$Lang) { if ($Lang -eq 'en') { return 'README.en.md' } else { return 'README.md' } }

# 허용한 편집 목록(approved-edits.json): 줄 비교에서 "없어도 되는 기준 줄(removed)"과 "더해져도 되는 새 줄(added)". 정규화한 글자로 적는다.
function Get-SplitApproved([string]$Lang) {
    $path = Join-Path $script:SplitFix 'approved-edits.json'
    $r = [pscustomobject]@{ Removed = @(); Added = @() }
    if (-not (Test-Path -LiteralPath $path)) { return $r }
    $j = Read-SplitText $path | ConvertFrom-Json
    if ($j.PSObject.Properties.Name -contains $Lang) {
        $r.Removed = @($j.$Lang.removed | Where-Object { $null -ne $_ })
        $r.Added = @($j.$Lang.added | Where-Object { $null -ne $_ })
    }
    return $r
}

# 시험·보고서가 "값이 바뀌는 줄"로 인정하는 것: 선언 시험 수, 시험 파일별 개수 표, 합계 줄. 숫자만 가리고 나머지 글자는 그대로 비교한다.
function ConvertTo-SplitMasked([string]$Line) {
    $s = $Line
    $s = [regex]::Replace($s, '선언된 자동 시험 \d+개', '선언된 자동 시험 #개')
    $s = [regex]::Replace($s, '\d+ declared automated tests', '# declared automated tests')
    $s = [regex]::Replace($s, '^(\|\s*`\w+\.Tests\.ps1`\s*\|\s*)\d+(\s*\|)', '${1}#${2}')
    $s = [regex]::Replace($s, '^(\|\s*\*\*(?:합계|Total)\*\*\s*\|\s*\*\*)\d+(\*\*)', '${1}#${2}')
    return $s
}

# 줄 목록을 "비교용 글자"로 바꾼다: 링크 주소를 실제 파일 위치(저장소 루트 기준)로 풀고, 옮겨진 앵커는 새 위치로 맞춘 뒤(anchor-map.csv 의 옛→새 쌍만),
# 값이 바뀌는 줄의 숫자를 가린다. Source 는 그 줄이 들어 있는 파일의 전체 경로(기준 본문은 루트 README 경로).
function ConvertTo-SplitCanon {
    param([string[]]$Lines, [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Source, [Parameter(Mandatory)][string]$Lang)
    $map = @{}
    foreach ($row in @(Get-SplitMapRows | Where-Object { $_.lang -eq $Lang -and $_.format -eq 'md' -and $_.root_stub -eq 'yes' })) { $map[$row.old_file + '#' + $row.old_anchor] = $row.new_file + '#' + $row.new_anchor }
    $eval = [System.Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $r = Resolve-ReadmeLink -Root $Root -Source $Source -Dest $m.Groups[1].Value
        if ($r.External -or -not $r.Inside) { return $m.Value }
        $rel = $r.Rel
        if ($rel -ceq 'CHANGELOG.en.md') { $rel = 'CHANGELOG.md' }
        $key = $rel
        if ($r.Fragment -ne '') { $key = $rel + '#' + $r.Fragment }
        if ($map.ContainsKey($key)) { $key = $map[$key] }
        return ('](' + $key + ')')
    }
    $out = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in @($Lines)) {
        $x = [regex]::Replace($line, '\]\(([^)\s]+)\)', $eval)
        $out.Add((ConvertTo-SplitMasked $x))
    }
    return , @($out.ToArray())
}

# 기준 줄 목록 Base 가 새 줄 목록 New 안에 같은 순서로 모두 들어 있는지 본다. 빠진 기준 줄·끼어든 새 줄은 허용 목록에 있어야 한다. 문제 설명 줄들을 돌려준다.
function Compare-SplitLines {
    param([string[]]$Base, [string[]]$New, [string[]]$AllowRemoved = @(), [string[]]$AllowAdded = @(), [string]$Label = '')
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $i = 0
    foreach ($b in @($Base)) {
        $j = $i
        while ($j -lt $New.Count -and $New[$j] -cne $b) { $j++ }
        if ($j -ge $New.Count) {
            if ($AllowRemoved -ccontains $b) { continue }
            $problems.Add($Label + ' 빠지거나 바뀐 기준 줄: ' + $b.Substring(0, [Math]::Min(120, $b.Length)))
            continue
        }
        for ($k = $i; $k -lt $j; $k++) {
            if ($AllowAdded -cnotcontains $New[$k]) { $problems.Add($Label + ' 허용되지 않은 새 줄: ' + $New[$k].Substring(0, [Math]::Min(120, $New[$k].Length))) }
        }
        $i = $j + 1
    }
    for ($k = $i; $k -lt $New.Count; $k++) {
        if ($AllowAdded -cnotcontains $New[$k]) { $problems.Add($Label + ' 허용되지 않은 새 줄: ' + $New[$k].Substring(0, [Math]::Min(120, $New[$k].Length))) }
    }
    return @($problems.ToArray())
}

# 루트 README 에서 "안내 앵커 구간"(옮겨진 장의 <a id> 줄부터 다음 <a id> 줄 앞까지)을 떼어 낸다. Kept = 남은 줄, Stubs = id -> 구간 줄들.
function Split-SplitRootStubs([string[]]$RootLines, [string[]]$MovedAnchors) {
    $kept = New-Object 'System.Collections.Generic.List[string]'
    $stubs = [ordered]@{}
    $current = $null
    foreach ($line in @($RootLines)) {
        $m = [regex]::Match($line, '^<a id="([^"]+)"></a>\s*$')
        if ($m.Success) {
            if ($MovedAnchors -ccontains $m.Groups[1].Value) { $current = $m.Groups[1].Value; $stubs[$current] = New-Object 'System.Collections.Generic.List[string]'; $stubs[$current].Add($line); continue }
            $current = $null
        }
        if ($null -ne $current) { $stubs[$current].Add($line) } else { $kept.Add($line) }
    }
    return [pscustomobject]@{ Kept = @($kept.ToArray()); Stubs = $stubs }
}

# 내용 손실 비교 전체(한 언어). Problems 가 비어 있어야 통과. Normalized = 정규화 때문에 글자가 바뀐 줄 수(보고용), Sections = 장별 한 줄 요약.
function Get-SplitLosslessReport {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Lang)
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $sections = New-Object 'System.Collections.Generic.List[string]'
    $normalized = 0
    $list = Get-SplitChapterList
    $base = Get-SplitBaselineLines $Lang
    $approved = Get-SplitApproved $Lang
    $rootName = Get-SplitRootName $Lang
    $rootPath = Join-Path $Root $rootName
    $moved = @($list.chapters | Where-Object { $_.location -ne 'root' })
    $movedAnchors = @($moved | ForEach-Object { $_.anchor })

    # 루트: 머리(rootHead) + 루트에 남는 장 = 루트 README 에서 안내 앵커 구간을 뺀 것.
    $head = $list.rootHead.$Lang
    $expectRoot = @($base | Select-Object -Skip ($head.startLine - 1) -First $head.lineCount)
    foreach ($c in @($list.chapters | Where-Object { $_.location -eq 'root' })) { $expectRoot += @($base | Select-Object -Skip ($c.$Lang.startLine - 1) -First $c.$Lang.lineCount) }
    $rootLines = Split-TextLines (Read-SplitText $rootPath)
    $parts = Split-SplitRootStubs $rootLines $movedAnchors
    $a = ConvertTo-SplitCanon -Lines $expectRoot -Root $Root -Source $rootPath -Lang $Lang
    $b = ConvertTo-SplitCanon -Lines $parts.Kept -Root $Root -Source $rootPath -Lang $Lang
    foreach ($p in @(Compare-SplitLines -Base $a -New $b -AllowRemoved $approved.Removed -AllowAdded $approved.Added -Label ('[' + $Lang + ' 루트]'))) { $problems.Add($p) }
    for ($i = 0; $i -lt $expectRoot.Count; $i++) { if ($expectRoot[$i] -cne $a[$i]) { $normalized++ } }
    $sections.Add(('{0} 루트: 기준 {1}줄, 안내 앵커 구간 {2}개' -f $Lang, $expectRoot.Count, $parts.Stubs.Count))
    foreach ($c in $moved) {
        if (-not $parts.Stubs.Contains($c.anchor)) { $problems.Add('[' + $Lang + ' 루트] 안내 앵커 없음: ' + $c.anchor); continue }
        $stubLen = @($parts.Stubs[$c.anchor] | Where-Object { $_.Trim() -ne '' }).Count
        if ($stubLen -gt 6) { $problems.Add('[' + $Lang + ' 루트] 안내 구간이 너무 김(' + $stubLen + '줄): ' + $c.anchor) }
    }
    foreach ($a2 in $parts.Stubs.Keys) { if ($movedAnchors -cnotcontains $a2) { $problems.Add('[' + $Lang + ' 루트] 기준표에 없는 안내 앵커: ' + $a2) } }

    # 장 파일: 기준 장 본문 = 새 파일 본문(링크 주소 정규화만 적용).
    foreach ($c in $moved) {
        $file = Join-Path $Root ('docs\guide\' + $Lang + '\' + $c.fileName)
        if (-not (Test-Path -LiteralPath $file)) { $problems.Add('[' + $Lang + ' ' + $c.n + '장] 파일 없음: ' + $c.fileName); continue }
        $want = @($base | Select-Object -Skip ($c.$Lang.startLine - 1) -First $c.$Lang.lineCount)
        $got = Split-TextLines (Read-SplitText $file)
        $wa = ConvertTo-SplitCanon -Lines $want -Root $Root -Source $rootPath -Lang $Lang
        $ga = ConvertTo-SplitCanon -Lines $got -Root $Root -Source $file -Lang $Lang
        $before = $problems.Count
        $allowR = $approved.Removed
        $allowA = $approved.Added
        if ($c.verbatim) { $allowR = @(); $allowA = @() }
        foreach ($p in @(Compare-SplitLines -Base $wa -New $ga -AllowRemoved $allowR -AllowAdded $allowA -Label ('[' + $Lang + ' ' + $c.n + '장]'))) { $problems.Add($p) }
        $changed = 0
        for ($i = 0; $i -lt $want.Count; $i++) { if ($want[$i] -cne $wa[$i]) { $changed++ } }
        $normalized += $changed
        $sections.Add(('{0} {1}장 {2}: 기준 {3}줄, 새 {4}줄, 링크 정규화로 달라진 줄 {5}, 문제 {6}' -f $Lang, $c.n, $c.fileName, $want.Count, $got.Count, $changed, ($problems.Count - $before)))
    }
    return [pscustomobject]@{ Problems = @($problems.ToArray()); Normalized = $normalized; Sections = @($sections.ToArray()) }
}

# 17장(verbatim): 새 파일 본문의 링크 주소를 실제 파일 위치로 되돌려 쓴 글자의 sha256 이 기준 사본의 값과 같아야 한다.
# 옮기면서 바뀔 수 있는 것은 상대 경로(LICENSE -> ../../../LICENSE)뿐이다. 그 밖의 글자가 하나라도 다르면 해시가 달라진다.
function Get-SplitVerbatimShaProblems {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Lang)
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $list = Get-SplitChapterList
    foreach ($c in @($list.chapters | Where-Object { $_.verbatim })) {
        $file = Join-Path $Root ('docs\guide\' + $Lang + '\' + $c.fileName)
        if (-not (Test-Path -LiteralPath $file)) { $problems.Add('파일 없음: ' + $file); continue }
        $got = Split-TextLines (Read-SplitText $file)
        $restored = New-Object 'System.Collections.Generic.List[string]'
        $eval = [System.Text.RegularExpressions.MatchEvaluator] {
            param($m)
            $r = Resolve-ReadmeLink -Root $Root -Source $file -Dest $m.Groups[1].Value
            if ($r.External -or -not $r.Inside) { return $m.Value }
            $key = $r.Rel
            if ($r.Fragment -ne '') { $key = $r.Rel + '#' + $r.Fragment }
            return ('](' + $key + ')')
        }
        foreach ($line in $got) { $restored.Add([regex]::Replace($line, '\]\(([^)\s]+)\)', $eval)) }
        $baseLines = Get-SplitBaselineLines $Lang
        $want = @($baseLines | Select-Object -Skip ($c.$Lang.startLine - 1) -First $c.$Lang.lineCount)
        $wantRestored = New-Object 'System.Collections.Generic.List[string]'
        $rootPath = Join-Path $Root (Get-SplitRootName $Lang)
        $evalBase = [System.Text.RegularExpressions.MatchEvaluator] {
            param($m)
            $r = Resolve-ReadmeLink -Root $Root -Source $rootPath -Dest $m.Groups[1].Value
            if ($r.External -or -not $r.Inside) { return $m.Value }
            $key = $r.Rel
            if ($r.Fragment -ne '') { $key = $r.Rel + '#' + $r.Fragment }
            return ('](' + $key + ')')
        }
        foreach ($line in $want) { $wantRestored.Add([regex]::Replace($line, '\]\(([^)\s]+)\)', $evalBase)) }
        $sha = Get-TextSha256 ($restored -join "`n")
        $shaBase = Get-TextSha256 ($wantRestored -join "`n")
        if ($got.Count -ne $c.$Lang.lineCount) { $problems.Add($Lang + ' ' + $c.n + '장: 줄 수 ' + $got.Count + ' (기준 ' + $c.$Lang.lineCount + ')') }
        if ($shaBase -ne $sha) { $problems.Add($Lang + ' ' + $c.n + '장: 링크 주소만 되돌려 쓴 글자의 sha256 이 기준과 다름') }
        $rawBase = Get-TextSha256 ($want -join "`n")
        if ($rawBase -ne $c.$Lang.sha256) { $problems.Add($Lang + ' ' + $c.n + '장: 기준 사본의 sha256 이 기준표와 다름') }
    }
    return @($problems.ToArray())
}

# 앵커 대응표 점검(md 와 html 모두, 한·영). 옛 앵커마다: 루트 파일에 같은 id 가 있고, 옮겨진 것은 안내 구간에서 새 (파일, 앵커)로 가는 링크가 있고, 새 파일에 같은 id 가 있다.
function Get-SplitAnchorMapProblems {
    param([Parameter(Mandatory)][string]$Root)
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $rows = Get-SplitMapRows
    foreach ($lang in @('ko', 'en')) {
        $baseText = (Get-SplitBaselineLines $lang) -join "`n"
        $baseIds = @([regex]::Matches($baseText, '(?m)^<a id="([^"]+)"></a>\s*$') | ForEach-Object { $_.Groups[1].Value })
        foreach ($fmt in @('md', 'html')) {
            $mine = @($rows | Where-Object { $_.lang -eq $lang -and $_.format -eq $fmt })
            $mapped = @($mine | ForEach-Object { $_.old_anchor })
            foreach ($id in $baseIds) { if ($mapped -cnotcontains $id) { $problems.Add($lang + ' ' + $fmt + ': 대응표에 없는 옛 앵커 ' + $id) } }
            foreach ($id in $mapped) { if ($baseIds -cnotcontains $id) { $problems.Add($lang + ' ' + $fmt + ': 기준 본문에 없는 앵커가 표에 있음 ' + $id) } }
            foreach ($row in $mine) {
                $oldPath = Join-Path $Root ($row.old_file.Replace('/', '\'))
                $newPath = Join-Path $Root ($row.new_file.Replace('/', '\'))
                foreach ($p in @($oldPath, $newPath)) { if (-not (Test-Path -LiteralPath $p)) { $problems.Add($lang + ' ' + $fmt + ' ' + $row.old_anchor + ': 파일 없음 ' + $p) } }
                if (-not ((Test-Path -LiteralPath $oldPath) -and (Test-Path -LiteralPath $newPath))) { continue }
                if (@(Get-ReadmeAnchors -Path $oldPath) -cnotcontains $row.old_anchor) { $problems.Add($lang + ' ' + $fmt + ': 옛 자리에 앵커 없음 ' + $row.old_file + '#' + $row.old_anchor); continue }
                if (@(Get-ReadmeAnchors -Path $newPath) -cnotcontains $row.new_anchor) { $problems.Add($lang + ' ' + $fmt + ': 새 자리에 앵커 없음 ' + $row.new_file + '#' + $row.new_anchor); continue }
                if ($row.root_stub -ne 'yes') {
                    if ($row.old_file -cne $row.new_file -or $row.old_anchor -cne $row.new_anchor) { $problems.Add($lang + ' ' + $fmt + ': 안내 없음(stub=no)인데 위치가 바뀜 ' + $row.old_anchor) }
                    continue
                }
                $text = Read-SplitText $oldPath
                $m = [regex]::Match($text, '(?s)<a id="' + [regex]::Escape($row.old_anchor) + '"></a>(.*?)(?=<a id="|\z)')
                $slice = $m.Groups[1].Value
                if ($fmt -eq 'html') { $dests = @([regex]::Matches($slice, 'href="([^"]*)"') | ForEach-Object { $_.Groups[1].Value }) }
                else { $dests = @([regex]::Matches($slice, '\]\(([^)\s]+)\)') | ForEach-Object { $_.Groups[1].Value }) }
                $ok = $false
                foreach ($d in $dests) {
                    $r = Resolve-ReadmeLink -Root $Root -Source $oldPath -Dest $d
                    if (-not $r.External -and $r.Inside -and $r.Rel -ceq $row.new_file -and $r.Fragment -ceq $row.new_anchor) { $ok = $true }
                }
                if (-not $ok) { $problems.Add($lang + ' ' + $fmt + ': 옛 자리의 안내 링크가 새 위치로 가지 않음 ' + $row.old_anchor + ' -> ' + $row.new_file + '#' + $row.new_anchor) }
            }
        }
    }
    return @($problems.ToArray())
}

# ===== CHANGELOG 영문판 =====
# 절 목록: `## ` 제목 줄과 그 절의 줄들(버전 절은 Version 이 있고, 그 밖의 `## ` 절은 Version 이 $null). 코드 블록 안의 ## 는 제목이 아니다.
function Get-ChangelogSections([string]$Text) {
    $lines = Split-TextLines $Text
    $sections = New-Object 'System.Collections.Generic.List[object]'
    $cur = $null
    $inCode = $false
    $pre = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in $lines) {
        if ($line -match '^```') { $inCode = -not $inCode }
        if (-not $inCode -and $line -match '^## ') {
            $ver = $null
            if ($line -match '^## v(\d+\.\d+\.\d+)\b') { $ver = $Matches[1] }
            $cur = [pscustomobject]@{ Version = $ver; Heading = $line; Lines = (New-Object 'System.Collections.Generic.List[string]') }
            $sections.Add($cur)
            continue
        }
        if ($null -eq $cur) { $pre.Add($line) } else { $cur.Lines.Add($line) }
    }
    return [pscustomobject]@{ Preface = @($pre.ToArray()); Sections = @($sections.ToArray()) }
}

function Get-ChangelogScope {
    $rows = @()
    foreach ($line in (Split-TextLines (Read-SplitText (Join-Path $script:SplitFix 'changelog-scope.txt')))) {
        if ($line.StartsWith('#') -or $line.Trim() -eq '') { continue }
        $f = $line -split '\|'
        $rows += [pscustomobject]@{ Kind = $f[0]; Version = $f[1]; Date = $f[2]; Status = $f[3]; StartLine = [int]$f[4]; EndLine = [int]$f[5]; LineCount = [int]$f[6]; Sha256 = $f[7] }
    }
    return @($rows)
}

# 한 절에서 뽑는 "값 목록": `코드 조각` 과 숫자(날짜·버전·해시 앞뒤 숫자 포함). 번역해도 값은 같아야 하므로 종류별로 센 목록(값=횟수)을 비교한다.
function Get-ChangelogTokens([string[]]$Lines) {
    $text = $Lines -join "`n"
    $tokens = @{}
    foreach ($m in [regex]::Matches($text, '`([^`]+)`')) { $k = 'code:' + $m.Groups[1].Value; if ($tokens.ContainsKey($k)) { $tokens[$k]++ } else { $tokens[$k] = 1 } }
    $noCode = [regex]::Replace($text, '`[^`]+`', ' ')
    foreach ($m in [regex]::Matches($noCode, '\d+(?:[.,:-]\d+)*')) { $k = 'num:' + $m.Value; if ($tokens.ContainsKey($k)) { $tokens[$k]++ } else { $tokens[$k] = 1 } }
    return $tokens
}

# 한글판과 영문판의 한 절 값 목록 차이를 설명 줄로 돌려준다(없으면 빈 목록).
function Compare-ChangelogTokens([string[]]$KoLines, [string[]]$EnLines, [string]$Label) {
    $a = Get-ChangelogTokens $KoLines
    $b = Get-ChangelogTokens $EnLines
    $out = New-Object 'System.Collections.Generic.List[string]'
    foreach ($k in ($a.Keys | Sort-Object)) {
        $n2 = 0
        if ($b.ContainsKey($k)) { $n2 = $b[$k] }
        if ($n2 -ne $a[$k]) { $out.Add(('{0} 값 {1}: 한글판 {2}번, 영문판 {3}번' -f $Label, $k, $a[$k], $n2)) }
    }
    foreach ($k in ($b.Keys | Sort-Object)) { if (-not $a.ContainsKey($k)) { $out.Add(('{0} 영문판에만 있는 값 {1}' -f $Label, $k)) } }
    return @($out.ToArray())
}
