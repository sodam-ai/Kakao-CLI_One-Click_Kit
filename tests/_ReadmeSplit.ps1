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

# 허용한 편집 목록(approved-edits.json): 기준 사본(d4affdf)과 달라도 되는 곳을 "파일·기준 줄 번호·지울 줄·넣을 줄"로 하나하나 적는다.
#   { "ko": [ { "file": "docs/guide/ko/18-dev.md", "afterLine": 2280, "remove": [], "add": ["..."] } ], "en": [ ... ] }
# afterLine = 기준 사본에서 바로 앞에 오는 줄의 번호(1부터). 그 줄 바로 다음의 remove 줄들이 기준과 똑같아야 하고, 그 자리에 add 줄들이 들어간다. 글자는 정규화한 글자(ConvertTo-SplitCanon) 그대로.
# 편집은 한 번만 적용되고, 그 파일이 맡은 기준 범위(장) 안의 줄 번호여야 한다. 17장(verbatim)에는 편집을 둘 수 없다.
function Get-SplitEdits([string]$Lang) {
    $path = Join-Path $script:SplitFix 'approved-edits.json'
    if ($null -ne $script:SplitEditsText) { $j = $script:SplitEditsText | ConvertFrom-Json }
    elseif (-not (Test-Path -LiteralPath $path)) { return @() }
    else { $j = Read-SplitText $path | ConvertFrom-Json }
    $out = @()
    if ($j.PSObject.Properties.Name -contains $Lang) {
        foreach ($e in @($j.$Lang)) {
            if ($null -eq $e) { continue }
            if (-not ($e.PSObject.Properties.Name -contains 'file')) { throw 'approved-edits.json 형식이 틀립니다: 편집마다 file·afterLine·remove·add 가 있어야 합니다.' }
            $out += [pscustomobject]@{ File = [string]$e.file; AfterLine = [int]$e.afterLine; Remove = @($e.remove | Where-Object { $null -ne $_ }); Add = @($e.add | Where-Object { $null -ne $_ }) }
        }
    }
    return @($out)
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

# 기준 줄 목록과 새 줄 목록이 글자까지 똑같은지 본다(맨 끝의 빈 줄 차이만 무시: 분리 경계의 빈 줄은 파일 끝에 두지 않는다). 다르면 설명 줄들을 돌려준다.
function Remove-TrailingBlankLines([string[]]$Lines) {
    $n = @($Lines).Count
    while ($n -gt 0 -and ([string]@($Lines)[$n - 1]).Trim() -eq '') { $n-- }
    if ($n -eq 0) { return , @() }
    return , @(@($Lines) | Select-Object -First $n)
}
function Get-SplitCut([string]$Text) { return $Text.Substring(0, [Math]::Min(100, $Text.Length)) }
function Compare-SplitExact {
    param([string[]]$Want, [string[]]$Got, [string]$Label = '')
    $w = Remove-TrailingBlankLines $Want
    $g = Remove-TrailingBlankLines $Got
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $same = ($w.Count -eq $g.Count)
    $first = -1
    $max = [Math]::Max($w.Count, $g.Count)
    for ($i = 0; $i -lt $max; $i++) {
        $a = $null; $b = $null
        if ($i -lt $w.Count) { $a = $w[$i] }
        if ($i -lt $g.Count) { $b = $g[$i] }
        if ($a -cne $b) { $same = $false; $first = $i; break }
    }
    if ($same) { return @() }
    if ($first -ge 0) {
        $a = '(없음)'; $b = '(없음)'
        if ($first -lt $w.Count) { $a = Get-SplitCut $w[$first] }
        if ($first -lt $g.Count) { $b = Get-SplitCut $g[$first] }
        $problems.Add(('{0} 줄 {1} 부터 다름: 기준 [{2}] / 새 [{3}] (기준 {4}줄, 새 {5}줄)' -f $Label, ($first + 1), $a, $b, $w.Count, $g.Count))
    }
    else { $problems.Add(('{0} 줄 수가 다름: 기준 {1}줄, 새 {2}줄' -f $Label, $w.Count, $g.Count)) }
    $count = @{}
    foreach ($x in $w) { if ($count.ContainsKey($x)) { $count[$x]++ } else { $count[$x] = 1 } }
    $extra = New-Object 'System.Collections.Generic.List[string]'
    foreach ($x in $g) { if ($count.ContainsKey($x) -and $count[$x] -gt 0) { $count[$x]-- } else { $extra.Add($x) } }
    $missing = New-Object 'System.Collections.Generic.List[string]'
    foreach ($k in $count.Keys) { for ($n = 0; $n -lt $count[$k]; $n++) { $missing.Add($k) } }
    foreach ($x in @($missing | Select-Object -First 3)) { $problems.Add($Label + ' 빠진 기준 줄: ' + (Get-SplitCut $x)) }
    foreach ($x in @($extra | Select-Object -First 3)) { $problems.Add($Label + ' 더해진 새 줄: ' + (Get-SplitCut $x)) }
    if ($missing.Count -gt 3 -or $extra.Count -gt 3) { $problems.Add($Label + ' 그 밖에도 다른 줄이 있음(빠진 ' + $missing.Count + ', 더해진 ' + $extra.Count + ')') }
    return @($problems.ToArray())
}

# 기준 줄(번호 붙은 목록)에 허용 편집을 적용한다. 편집 하나마다: afterLine 이 목록에 있고, 그 다음 줄들이 remove 와 같아야 한다. 문제 줄들은 Problems 에 쌓는다.
function Add-SplitEdits {
    param([string[]]$Texts, [int[]]$Nums, $Edits, [string]$Label, $Problems)
    $t = New-Object 'System.Collections.Generic.List[string]'
    $n = New-Object 'System.Collections.Generic.List[int]'
    foreach ($x in @($Texts)) { $t.Add($x) }
    foreach ($x in @($Nums)) { $n.Add($x) }
    foreach ($e in @($Edits | Sort-Object AfterLine -Descending)) {
        $idx = $n.IndexOf([int]$e.AfterLine)
        if ($idx -lt 0) { $Problems.Add($Label + ' 편집 위치 없음(afterLine ' + $e.AfterLine + ')'); continue }
        $ok = $true
        for ($k = 0; $k -lt @($e.Remove).Count; $k++) {
            if (($idx + 1 + $k) -ge $t.Count -or $t[$idx + 1 + $k] -cne @($e.Remove)[$k]) { $ok = $false }
        }
        if (-not $ok) { $Problems.Add($Label + ' 편집의 remove 가 기준 줄과 다름(afterLine ' + $e.AfterLine + ')'); continue }
        if (@($e.Remove).Count -gt 0) { $t.RemoveRange($idx + 1, @($e.Remove).Count); $n.RemoveRange($idx + 1, @($e.Remove).Count) }
        $pos = $idx + 1
        foreach ($a in @($e.Add)) { $t.Insert($pos, $a); $n.Insert($pos, 0); $pos++ }
    }
    return [pscustomobject]@{ Texts = @($t.ToArray()) }
}

# 기준 본문의 모든 앵커(명시 id 와 GitHub 제목 앵커, 같은 제목은 -1·-2)와 그 줄 번호·장 번호(0 = 맨 위 머리).
function Get-SplitBaselineAnchors([string]$Lang) {
    $list = Get-SplitChapterList
    $base = Get-SplitBaselineLines $Lang
    $first = ($list.chapters | ForEach-Object { [int]$_.$Lang.startLine } | Measure-Object -Minimum).Minimum
    $out = New-Object 'System.Collections.Generic.List[object]'
    $seen = @{}
    $inCode = $false
    for ($i = 0; $i -lt $base.Count; $i++) {
        $line = $base[$i]
        $num = $i + 1
        if ($line -match '^```') { $inCode = -not $inCode; continue }
        if ($inCode) { continue }
        $chapter = 0
        if ($num -ge $first) { foreach ($c in $list.chapters) { if ($num -ge $c.$Lang.startLine -and $num -le $c.$Lang.endLine) { $chapter = [int]$c.n } } }
        if ($line -match '^(?:<a id="[^"]+"></a>)+[ \t]*$') {
            foreach ($m in [regex]::Matches($line, '<a id="([^"]+)"></a>')) { $out.Add([pscustomobject]@{ Id = $m.Groups[1].Value; Line = $num; Kind = 'explicit'; Chapter = $chapter }) }
            continue
        }
        $h = [regex]::Match($line, '^#{1,6} (.+?)\s*$')
        if ($h.Success) {
            $slug = ConvertTo-HeadingSlug $h.Groups[1].Value
            if ($seen.ContainsKey($slug)) { $seen[$slug]++; $id = $slug + '-' + $seen[$slug] } else { $seen[$slug] = 0; $id = $slug }
            $out.Add([pscustomobject]@{ Id = $id; Line = $num; Kind = 'heading'; Chapter = $chapter })
        }
    }
    return @($out.ToArray())
}

# 옮겨진 장마다 루트에 남겨야 하는 안내 구간의 기대값: 장 앵커 + 그 장에 있던 모든 기준 앵커(제목 앵커 포함) + 링크 한 줄.
function Get-SplitStubInfo([string]$Lang) {
    $list = Get-SplitChapterList
    $anchors = Get-SplitBaselineAnchors $Lang
    $out = @()
    foreach ($c in @($list.chapters | Where-Object { $_.location -ne 'root' } | Sort-Object { [int]$_.n })) {
        $ids = @($anchors | Where-Object { $_.Chapter -eq [int]$c.n -and $_.Id -cne $c.anchor } | ForEach-Object { $_.Id })
        $out += [pscustomobject]@{ N = [int]$c.n; Anchor = [string]$c.anchor; File = [string]$c.fileName; Title = [string]$c.$Lang.title; Ids = $ids; Link = ('> [' + $c.$Lang.title + '](docs/guide/' + $Lang + '/' + $c.fileName + '#' + $c.anchor + ')') }
    }
    return @($out)
}

function Get-SplitAnchorLineIds([string]$Line) {
    if ($Line -match '^(?:<a id="[^"]+"></a>)+[ \t]*$') { return , @([regex]::Matches($Line, '<a id="([^"]+)"></a>') | ForEach-Object { $_.Groups[1].Value }) }
    return $null
}

# 루트 README 에서 "안내 구간"(옮겨진 장 앵커 줄부터, 그 장의 앵커 줄이 아닌 다음 줄 앞까지)을 떼어 낸다. Kept = 남은 줄, Stubs = 장 앵커 -> 구간 줄들.
function Split-SplitRootStubs([string[]]$RootLines, $StubInfo) {
    $kept = New-Object 'System.Collections.Generic.List[string]'
    $stubs = [ordered]@{}
    $byAnchor = @{}
    foreach ($s in @($StubInfo)) { $byAnchor[$s.Anchor] = $s }
    $current = $null
    foreach ($line in @($RootLines)) {
        $ids = Get-SplitAnchorLineIds $line
        if ($null -ne $ids) {
            if ($byAnchor.ContainsKey($ids[0])) { $current = $byAnchor[$ids[0]]; $stubs[$current.Anchor] = New-Object 'System.Collections.Generic.List[string]'; $stubs[$current.Anchor].Add($line); continue }
            if ($null -ne $current) {
                $inside = $true
                foreach ($id in $ids) { if (@($current.Ids) -cnotcontains $id) { $inside = $false } }
                if ($inside) { $stubs[$current.Anchor].Add($line); continue }
            }
            $current = $null
        }
        if ($null -ne $current) { $stubs[$current.Anchor].Add($line) } else { $kept.Add($line) }
    }
    return [pscustomobject]@{ Kept = @($kept.ToArray()); Stubs = $stubs }
}

# 14장 바뀐 점 표: 직전에 승인된 이력 행(history-rows.json)과 새 행 검사.
# 표 머리 줄과 구분선(한: `| 시기 | 큰 흐름 |`, 영: `| Period | Main flow |`, 그 아래 `|---|---|`)은 파일에 정확히 한 번 있어야 하고,
# 그 직후 이어지는 `|` 줄들이 표의 행이다. 행 목록의 맨 끝은 승인된 이력 행 전부가 원문·순서 그대로여야 하며, 그 앞에 붙은 행만 "새 행"이다.
function Get-SplitHistoryPin([string]$Lang) {
    if ($null -ne $script:SplitHistoryText) { $j = $script:SplitHistoryText | ConvertFrom-Json }
    else { $j = Read-SplitText (Join-Path $script:SplitFix 'history-rows.json') | ConvertFrom-Json }
    $rows = @($j.$Lang.rows | Where-Object { $null -ne $_ })
    return [pscustomobject]@{ Rows = $rows; Count = [int]$j.$Lang.count; Sha = [string]$j.$Lang.sha256; BaseCount = [int]$j.$Lang.baseCount }
}

# 행 비교용 글자: 셀로 나눠 앞뒤 공백을 뺀 값(행 끝 공백·셀 둘레 공백만 다른 복제를 같은 행으로 본다).
function Get-SplitRowKey([string]$Row) {
    $t = $Row.Trim()
    if ($t.StartsWith('|') -and $t.EndsWith('|') -and $t.Length -ge 2) { return (@([regex]::Split($t.Substring(1, $t.Length - 2), '(?<!\\)\|') | ForEach-Object { $_.Trim() }) -join [string][char]1) }
    return $t
}

function Get-SplitHistoryTable {
    param([string[]]$Lines, [string]$Lang)
    $head = if ($Lang -eq 'en') { '| Period | Main flow |' } else { '| 시기 | 큰 흐름 |' }
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $L = @($Lines)
    $hits = @(0..($L.Count - 1) | Where-Object { $L[$_].TrimEnd() -ceq $head })
    $seps = @(0..($L.Count - 1) | Where-Object { $L[$_].TrimEnd() -ceq '|---|---|' })
    $start = -1; $end = -1
    if ($hits.Count -ne 1) { $problems.Add('[' + $Lang + ' 14장] 표 머리 줄이 정확히 한 번 있어야 함(실제 ' + $hits.Count + '번): ' + $head) }
    elseif ($seps.Count -ne 1) { $problems.Add('[' + $Lang + ' 14장] 구분선 `|---|---|` 이 정확히 한 번 있어야 함(실제 ' + $seps.Count + '번)') }
    elseif ($seps[0] -ne ($hits[0] + 1)) { $problems.Add('[' + $Lang + ' 14장] 구분선이 표 머리 바로 아래에 없음') }
    else {
        $start = $seps[0] + 1
        $end = $start
        while ($end -lt $L.Count -and $L[$end].StartsWith('|')) { $end++ }
    }
    return [pscustomobject]@{ Start = $start; End = $end; Problems = @($problems.ToArray()) }
}

# 새 행 하나가 올바른지: 실제 달력 날짜(기준 이력의 마지막 날짜 이상), 셀 2개, 비어 있지 않음.
function Get-SplitNewRowProblems([string]$Row, [datetime]$MinDate, [string]$Label) {
    $p = @()
    $t = $Row.TrimEnd()
    if (-not ($t.StartsWith('|') -and $t.EndsWith('|') -and $t.Length -ge 2)) { return @($Label + ' 표 행 모양이 아님') }
    $cells = @([regex]::Split($t.Substring(1, $t.Length - 2), '(?<!\\)\|'))
    if ($cells.Count -ne 2) { return @($Label + ' 셀이 정확히 2개여야 함(실제 ' + $cells.Count + '개)') }
    $d = [datetime]::MinValue
    $c0 = $cells[0].Trim()
    if (-not ($c0 -match '^\d{4}-\d{2}-\d{2}$') -or -not [datetime]::TryParseExact($c0, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { $p += ($Label + ' 날짜가 실제 달력 날짜(YYYY-MM-DD)가 아님: ' + $c0) }
    elseif ($d -lt $MinDate) { $p += ($Label + ' 날짜가 기준 이력의 마지막 날짜보다 이름: ' + $c0) }
    if ($cells[1].Trim() -eq '') { $p += ($Label + ' 설명 셀이 비어 있음') }
    return @($p)
}

# 표 안의 행을 (새 행, 승인된 이력 행)으로 나누고 문제를 모은다. Lines 는 그 언어 14장 파일의 줄.
function Get-SplitHistoryReport {
    param([string[]]$Lines, [string]$Lang)
    $pin = Get-SplitHistoryPin $Lang
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $label = '[' + $Lang + ' 14장]'
    if ((Get-TextSha256 ($pin.Rows -join "`n")) -cne $pin.Sha -or $pin.Rows.Count -ne $pin.Count) { $problems.Add($label + ' history-rows.json 의 행 수나 sha256 이 맞지 않음') }
    $tb = Get-SplitHistoryTable -Lines $Lines -Lang $Lang
    foreach ($x in $tb.Problems) { $problems.Add($x) }
    $new = @(); $strip = 0
    if ($tb.Start -ge 0) {
        $rows = @(@($Lines)[$tb.Start..($tb.End - 1)])
        $nNew = $rows.Count - $pin.Rows.Count
        $ok = ($nNew -ge 0 -and $pin.BaseCount -ge 0 -and $pin.BaseCount -le $pin.Rows.Count)
        if ($ok) { for ($i = 0; $i -lt $pin.Rows.Count; $i++) { if ($rows[$nNew + $i] -cne $pin.Rows[$i]) { $ok = $false; break } } }
        if (-not $ok) {
            $problems.Add($label + ' 기존 이력 행이 원문·순서 그대로 표 맨 끝에 있지 않음(삭제·수정·복제·순서 바꿈·표 중간/끝에 끼움 중 하나): 표 행 ' + $rows.Count + '개, 승인된 행 ' + $pin.Rows.Count + '개')
        } else {
            $pinnedExtra = $pin.Rows.Count - $pin.BaseCount
            $strip = $nNew + $pinnedExtra
            $new = @($rows | Select-Object -First $nNew)
            $min = [datetime]'2000-01-01'
            foreach ($r in @($pin.Rows | Select-Object -Skip $pinnedExtra)) { $m = [regex]::Match($r, '^\|\s*(\d{4}-\d{2}-\d{2})\s*\|'); if ($m.Success) { $dd = [datetime]::ParseExact($m.Groups[1].Value, 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture); if ($dd -gt $min) { $min = $dd } } }
            # 새 행과 승인 목록에 더해진 행(기준 표 위에 얹힌 것)은 같은 검사를 받는다.
            $seen = @{}
            foreach ($r in @($pin.Rows | Select-Object -First $pinnedExtra)) { $seen[(Get-SplitRowKey $r)] = $true }
            $baseKeys = @{}
            foreach ($r in @($pin.Rows | Select-Object -Skip $pinnedExtra)) { $baseKeys[(Get-SplitRowKey $r)] = $true }
            foreach ($r in @($pin.Rows | Select-Object -First $pinnedExtra)) { foreach ($x in @(Get-SplitNewRowProblems -Row $r -MinDate $min -Label ($label + ' 승인된 새 행'))) { $problems.Add($x) } }
            foreach ($r in $new) {
                foreach ($x in @(Get-SplitNewRowProblems -Row $r -MinDate $min -Label ($label + ' 새 행'))) { $problems.Add($x) }
                $k = Get-SplitRowKey $r
                if ($seen.ContainsKey($k)) { $problems.Add($label + ' 새 행이 다른 새 행이나 승인된 행과 같음(공백 차이 무시)') }
                if ($baseKeys.ContainsKey($k)) { $problems.Add($label + ' 새 행이 기존 이력 행의 복제임(공백 차이 무시)') }
                $seen[$k] = $true
            }
        }
    }
    return [pscustomobject]@{ Problems = @($problems.ToArray()); New = @($new); Strip = $strip; Start = $tb.Start; End = $tb.End }
}

# 새 행을 뺀 줄 목록(표를 못 읽거나 기존 행이 어긋나면 그대로 돌려줘 줄 대조가 실패하게 한다).
function Remove-SplitNewHistoryRows([string[]]$Lines, [string]$Lang) {
    $r = Get-SplitHistoryReport -Lines $Lines -Lang $Lang
    if ($r.Start -lt 0 -or [int]$r.Strip -eq 0 -or @($r.Problems).Count -gt 0) { return , @($Lines) }
    $keep = @(@($Lines) | Select-Object -Skip 0 -First $r.Start) + @(@($Lines) | Select-Object -Skip ($r.Start + [int]$r.Strip))
    return , @($keep)
}

# 두 언어 모두: 표 검사 + 새 행 수가 같아야 함. 실제 파일 위치는 docs/guide/<언어>/14-changelog.md.
function Get-SplitHistoryProblems {
    param([Parameter(Mandatory)][string]$Root)
    $problems = @()
    $counts = @{}
    foreach ($lang in @('ko', 'en')) {
        $f = Join-Path $Root ('docs\guide\' + $lang + '\14-changelog.md')
        if (-not (Test-Path -LiteralPath $f)) { $problems += ('[' + $lang + ' 14장] 파일 없음'); continue }
        $r = Get-SplitHistoryReport -Lines (Split-TextLines (Read-SplitText $f)) -Lang $lang
        foreach ($x in $r.Problems) { $problems += $x }
        $counts[$lang] = @($r.New).Count
    }
    if ($counts.ContainsKey('ko') -and $counts.ContainsKey('en') -and $counts['ko'] -ne $counts['en']) { $problems += ('14장 새 행 수가 한·영이 다름: ' + $counts['ko'] + ' / ' + $counts['en']) }
    return @($problems)
}

# 내용 손실 비교 전체(한 언어). Problems 가 비어 있어야 통과. Normalized = 정규화로 글자가 바뀐 줄 수(보고용), Sections = 장별 한 줄 요약.
# 루트 = 머리 + 루트에 남은 장, 장 파일 = 기준 장 본문. 허용 편집(approved-edits.json)을 적용한 기대값과 글자까지 같아야 한다.
function Get-SplitLosslessReport {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Lang)
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $sections = New-Object 'System.Collections.Generic.List[string]'
    $normalized = 0
    $list = Get-SplitChapterList
    $base = Get-SplitBaselineLines $Lang
    $rootName = Get-SplitRootName $Lang
    $rootPath = Join-Path $Root $rootName
    $moved = @($list.chapters | Where-Object { $_.location -ne 'root' })
    $stubInfo = Get-SplitStubInfo $Lang
    $edits = @(Get-SplitEdits $Lang)

    # 각 파일이 맡은 기준 줄 범위(파일 이름은 저장소 기준 /)
    $ranges = @{}
    $head = $list.rootHead.$Lang
    $ranges[$rootName] = @(, @([int]$head.startLine, ([int]$head.startLine + [int]$head.lineCount - 1)))
    foreach ($c in @($list.chapters | Where-Object { $_.location -eq 'root' })) { $ranges[$rootName] += , @([int]$c.$Lang.startLine, [int]$c.$Lang.endLine) }
    foreach ($c in $moved) { $ranges['docs/guide/' + $Lang + '/' + $c.fileName] = @(, @([int]$c.$Lang.startLine, [int]$c.$Lang.endLine)) }
    $verbatimFiles = @($moved | Where-Object { $_.verbatim } | ForEach-Object { 'docs/guide/' + $Lang + '/' + $_.fileName })
    foreach ($e in $edits) {
        if (-not $ranges.ContainsKey($e.File)) { $problems.Add('[' + $Lang + '] 허용 편집의 파일이 기준표에 없음: ' + $e.File); continue }
        if ($verbatimFiles -contains $e.File) { $problems.Add('[' + $Lang + '] 17장(verbatim)에는 편집을 둘 수 없음: ' + $e.File); continue }
        $inRange = $false
        foreach ($r in $ranges[$e.File]) { if ($e.AfterLine -ge $r[0] -and $e.AfterLine -le $r[1]) { $inRange = $true } }
        if (-not $inRange) { $problems.Add('[' + $Lang + '] 허용 편집의 줄 번호가 그 파일이 맡은 장 밖임: ' + $e.File + ' ' + $e.AfterLine) }
    }

    # 기준 본문 한 범위 -> 글자·번호 목록(정규화 적용). Source = 링크를 풀 기준 파일.
    $slice = {
        param($Ranges)
        $texts = @(); $nums = @()
        foreach ($r in $Ranges) { for ($ln = $r[0]; $ln -le $r[1]; $ln++) { $texts += $base[$ln - 1]; $nums += $ln } }
        return [pscustomobject]@{ Texts = $texts; Nums = $nums }
    }

    # 루트
    $s = & $slice $ranges[$rootName]
    $canon = ConvertTo-SplitCanon -Lines $s.Texts -Root $Root -Source $rootPath -Lang $Lang
    for ($i = 0; $i -lt @($s.Texts).Count; $i++) { if ($s.Texts[$i] -cne $canon[$i]) { $normalized++ } }
    $want = Add-SplitEdits -Texts $canon -Nums $s.Nums -Edits @($edits | Where-Object { $_.File -ceq $rootName }) -Label ('[' + $Lang + ' 루트]') -Problems $problems
    $rootLines = Split-TextLines (Read-SplitText $rootPath)
    $parts = Split-SplitRootStubs $rootLines $stubInfo
    $got = ConvertTo-SplitCanon -Lines $parts.Kept -Root $Root -Source $rootPath -Lang $Lang
    foreach ($p in @(Compare-SplitExact -Want $want.Texts -Got $got -Label ('[' + $Lang + ' 루트]'))) { $problems.Add($p) }
    $sections.Add(('{0} 루트: 기준 {1}줄, 안내 구간 {2}개' -f $Lang, @($s.Texts).Count, $parts.Stubs.Count))

    # 안내 구간: 장 앵커 + 그 장의 기준 앵커 전부(중복 없이) + 링크 한 줄, 그 밖의 글은 없다.
    foreach ($si in $stubInfo) {
        if (-not $parts.Stubs.Contains($si.Anchor)) { $problems.Add('[' + $Lang + ' 루트] 안내 앵커 없음: ' + $si.Anchor); continue }
        $region = @($parts.Stubs[$si.Anchor])
        $ids = @(); $others = @()
        foreach ($l in $region) {
            if ($l.Trim() -eq '') { continue }
            $x = Get-SplitAnchorLineIds $l
            if ($null -ne $x) { $ids += $x } else { $others += $l }
        }
        $wantIds = @(@($si.Anchor) + @($si.Ids))
        foreach ($id in $wantIds) { if ($ids -cnotcontains $id) { $problems.Add('[' + $Lang + ' 루트 ' + $si.N + '장 안내] 빠진 앵커: ' + $id) } }
        foreach ($g in @($ids | Group-Object -CaseSensitive | Where-Object { $_.Count -gt 1 })) { $problems.Add('[' + $Lang + ' 루트 ' + $si.N + '장 안내] 앵커가 두 번 나옴: ' + $g.Name) }
        foreach ($id in $ids) { if ($wantIds -cnotcontains $id) { $problems.Add('[' + $Lang + ' 루트 ' + $si.N + '장 안내] 기준에 없는 앵커: ' + $id) } }
        if ($others.Count -ne 1 -or $others[0].TrimEnd() -cne $si.Link) { $problems.Add('[' + $Lang + ' 루트 ' + $si.N + '장 안내] 안내 줄이 기대와 다름(링크 한 줄 `' + $si.Link + '` 만 있어야 함, 실제 ' + $others.Count + '줄)') }
    }
    foreach ($a2 in $parts.Stubs.Keys) { if (@($stubInfo | ForEach-Object { $_.Anchor }) -cnotcontains $a2) { $problems.Add('[' + $Lang + ' 루트] 기준표에 없는 안내 앵커: ' + $a2) } }

    # 장 파일
    foreach ($c in $moved) {
        $rel = 'docs/guide/' + $Lang + '/' + $c.fileName
        $file = Join-Path $Root $rel.Replace('/', '\')
        if (-not (Test-Path -LiteralPath $file)) { $problems.Add('[' + $Lang + ' ' + $c.n + '장] 파일 없음: ' + $c.fileName); continue }
        $s2 = & $slice $ranges[$rel]
        $wa = ConvertTo-SplitCanon -Lines $s2.Texts -Root $Root -Source $rootPath -Lang $Lang
        $changed = 0
        for ($i = 0; $i -lt @($s2.Texts).Count; $i++) { if ($s2.Texts[$i] -cne $wa[$i]) { $changed++ } }
        $normalized += $changed
        $before = $problems.Count
        $w2 = Add-SplitEdits -Texts $wa -Nums $s2.Nums -Edits @($edits | Where-Object { $_.File -ceq $rel }) -Label ('[' + $Lang + ' ' + $c.n + '장]') -Problems $problems
        $gotLines = Split-TextLines (Read-SplitText $file)
        if ([int]$c.n -eq 14) { $gotLines = Remove-SplitNewHistoryRows $gotLines $Lang }
        $ga = ConvertTo-SplitCanon -Lines $gotLines -Root $Root -Source $file -Lang $Lang
        foreach ($p in @(Compare-SplitExact -Want $w2.Texts -Got $ga -Label ('[' + $Lang + ' ' + $c.n + '장]'))) { $problems.Add($p) }
        $sections.Add(('{0} {1}장 {2}: 기준 {3}줄, 새 {4}줄, 링크 정규화로 달라진 줄 {5}, 문제 {6}' -f $Lang, $c.n, $c.fileName, @($s2.Texts).Count, $gotLines.Count, $changed, ($problems.Count - $before)))
    }
    return [pscustomobject]@{ Problems = @($problems.ToArray()); Normalized = $normalized; Sections = @($sections.ToArray()) }
}

# 기준에 있던 앵커가 하나도 사라지지 않았는지(제목 앵커 포함, md): 모든 기준 앵커가 루트 README 에 있고, 옮겨진 장의 앵커는 그 장 파일에도 있다.
# 그리고 어느 md·html 파일에도 같은 앵커가 두 번 나오지 않는다.
function Get-SplitHeadingAnchorProblems {
    param([Parameter(Mandatory)][string]$Root)
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $list = Get-SplitChapterList
    foreach ($lang in @('ko', 'en')) {
        $rootPath = Join-Path $Root (Get-SplitRootName $lang)
        if (-not (Test-Path -LiteralPath $rootPath)) { $problems.Add($lang + ' 루트 README 없음'); continue }
        $rootIds = @(Get-ReadmeAnchors -Path $rootPath)
        $cache = @{}
        foreach ($a in @(Get-SplitBaselineAnchors $lang)) {
            if ($rootIds -cnotcontains $a.Id) { $problems.Add($lang + ' 루트에 옛 앵커 없음: #' + $a.Id + ' (기준 ' + $a.Line + '줄 ' + $a.Kind + ', ' + $a.Chapter + '장)'); continue }
            $c = $list.chapters | Where-Object { [int]$_.n -eq $a.Chapter }
            if ($null -ne $c -and $c.location -ne 'root') {
                $f = Join-Path $Root ('docs\guide\' + $lang + '\' + $c.fileName)
                if (-not (Test-Path -LiteralPath $f)) { continue }
                if (-not $cache.ContainsKey($f)) { $cache[$f] = @(Get-ReadmeAnchors -Path $f) }
                if ($cache[$f] -cnotcontains $a.Id) { $problems.Add($lang + ' ' + $c.n + '장 파일에 옛 앵커 없음(이동한 곳으로 가는 도착지 없음): #' + $a.Id) }
            }
        }
    }
    foreach ($t in @(Get-ReadmeTargets -Root $Root)) {
        foreach ($file in @($t.Md, $t.Html)) {
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
            foreach ($d in @(Get-ReadmeDuplicateAnchors -Path $file)) { $problems.Add('같은 앵커가 두 번 나옴: ' + $file.Substring($Root.TrimEnd('\').Length + 1) + ' #' + $d) }
        }
    }
    return @($problems.ToArray())
}

# 파일 끝에 빈 줄이나 줄 끝 공백이 없다(git diff --check 가 막는 것). 분리 경계의 빈 줄은 파일 끝에 남기지 않는다. 대상: 모든 md(루트 두 개·장 파일)와 CHANGELOG.en.md.
function Get-SplitWhitespaceProblems {
    param([Parameter(Mandatory)][string]$Root)
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $files = @(Get-ReadmeTargets -Root $Root | ForEach-Object { $_.Md })
    $en = Join-Path $Root 'CHANGELOG.en.md'
    if (Test-Path -LiteralPath $en) { $files += $en }
    foreach ($f in $files) {
        $t = Read-SplitText $f
        $label = $f.Substring($Root.TrimEnd('\').Length + 1)
        if (-not $t.EndsWith("`n")) { $problems.Add($label + ' 마지막 줄바꿈 없음') }
        if ($t.EndsWith("`n`n")) { $problems.Add($label + ' 파일 끝에 빈 줄') }
        if ($t.Contains("`r")) { $problems.Add($label + ' CR 문자') }
    }
    return @($problems.ToArray())
}

# 17장(verbatim): 새 파일 본문(끝의 경계 빈 줄은 기준만큼 되살림)의 링크 주소를 실제 파일 위치로 되돌려 쓴 글자의 sha256 이 기준 사본의 값과 같아야 한다.
# 옮기면서 바뀔 수 있는 것은 상대 경로(LICENSE -> ../../../LICENSE)뿐이다. 그 밖의 글자가 하나라도 다르면 해시가 달라진다.
function Get-SplitVerbatimShaProblems {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Lang)
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $list = Get-SplitChapterList
    $baseLines = Get-SplitBaselineLines $Lang
    $rootPath = Join-Path $Root (Get-SplitRootName $Lang)
    foreach ($c in @($list.chapters | Where-Object { $_.verbatim })) {
        $file = Join-Path $Root ('docs\guide\' + $Lang + '\' + $c.fileName)
        if (-not (Test-Path -LiteralPath $file)) { $problems.Add('파일 없음: ' + $file); continue }
        $want = @($baseLines | Select-Object -Skip ($c.$Lang.startLine - 1) -First $c.$Lang.lineCount)
        $k = 0
        for ($i = $want.Count - 1; $i -ge 0 -and $want[$i].Trim() -eq ''; $i--) { $k++ }
        $got = Split-TextLines (Read-SplitText $file)
        if ($got.Count -gt 0 -and $got[$got.Count - 1].Trim() -eq '') { $problems.Add($Lang + ' ' + $c.n + '장: 파일 끝에 빈 줄이 있음') }
        for ($i = 0; $i -lt $k; $i++) { $got += '' }
        $mk = {
            param($Source, $Lines)
            $ev = [System.Text.RegularExpressions.MatchEvaluator] {
                param($m)
                $r = Resolve-ReadmeLink -Root $Root -Source $Source -Dest $m.Groups[1].Value
                if ($r.External -or -not $r.Inside) { return $m.Value }
                $key = $r.Rel
                if ($r.Fragment -ne '') { $key = $r.Rel + '#' + $r.Fragment }
                return ('](' + $key + ')')
            }
            $o = New-Object 'System.Collections.Generic.List[string]'
            foreach ($line in $Lines) { $o.Add([regex]::Replace($line, '\]\(([^)\s]+)\)', $ev)) }
            return ($o.ToArray() -join "`n")
        }
        $sha = Get-TextSha256 (& $mk $file $got)
        $shaBase = Get-TextSha256 (& $mk $rootPath $want)
        if ($got.Count -ne $c.$Lang.lineCount) { $problems.Add($Lang + ' ' + $c.n + '장: 줄 수 ' + $got.Count + ' (기준 ' + $c.$Lang.lineCount + ')') }
        if ($shaBase -ne $sha) { $problems.Add($Lang + ' ' + $c.n + '장: 링크 주소만 되돌려 쓴 글자의 sha256 이 기준과 다름') }
        if ((Get-TextSha256 ($want -join "`n")) -ne $c.$Lang.sha256) { $problems.Add($Lang + ' ' + $c.n + '장: 기준 사본의 sha256 이 기준표와 다름') }
    }
    return @($problems.ToArray())
}

# 앵커 대응표 점검(md 와 html 모두, 한·영). 옛 앵커마다: 루트 파일에 같은 id 가 있고, 옮겨진 것은 안내 구간에서 새 (파일, 앵커)로 가는 링크가 있고, 새 파일에 같은 id 가 있다.
function Get-SplitAnchorMapProblems {
    param([Parameter(Mandatory)][string]$Root)
    $problems = New-Object 'System.Collections.Generic.List[string]'
    $rows = Get-SplitMapRows
    $stubInfoByLang = @{ ko = @(Get-SplitStubInfo 'ko'); en = @(Get-SplitStubInfo 'en') }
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
                # 안내 구간 = 그 장의 앵커부터, 그 장의 것이 아닌 앵커가 나오기 전까지(복원된 제목 앵커는 같은 구간).
                $allowed = @($row.old_anchor)
                $si = @($stubInfoByLang[$lang] | Where-Object { $_.Anchor -ceq $row.old_anchor })
                if ($si.Count -eq 1) { $allowed += @($si[0].Ids) }
                $start = $text.IndexOf('<a id="' + $row.old_anchor + '"></a>')
                $end = $text.Length
                foreach ($am in [regex]::Matches($text, '<a id="([^"]+)"></a>')) {
                    if ($am.Index -le $start) { continue }
                    if ($allowed -cnotcontains $am.Groups[1].Value) { $end = $am.Index; break }
                }
                $slice = $text.Substring($start, $end - $start)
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

# CHANGELOG 제목 줄 하나를 (버전, 날짜, 게시 상태) 로 나눈다. 게시 상태는 언어와 상관없는 낱말(published | pending)로 바꾼다. 형식이 다르면 $null.
#   한글: ## v1.10.13 (2026-12-18, 시험판 게시됨) / (..., 시험판 병합 뒤 게시 예정)
#   영문: ## v1.10.13 (2026-12-18, pre-release published) / (..., pre-release to be published after merge)
function Get-ChangelogHeadingParts([string]$Heading, [string]$Lang) {
    $h = $Heading.TrimEnd()
    if ($Lang -eq 'ko') { $m = [regex]::Match($h, '^## v(\d+\.\d+\.\d+) \((\d{4}-\d{2}-\d{2}), 시험판 (게시됨|병합 뒤 게시 예정)\)$'); $pub = '게시됨' }
    else { $m = [regex]::Match($h, '^## v(\d+\.\d+\.\d+) \((\d{4}-\d{2}-\d{2}), pre-release (published|to be published after merge)\)$'); $pub = 'published' }
    if (-not $m.Success) { return $null }
    $status = 'pending'
    if ($m.Groups[3].Value -ceq $pub) { $status = 'published' }
    return [pscustomobject]@{ Version = $m.Groups[1].Value; Date = $m.Groups[2].Value; Status = $status }
}
