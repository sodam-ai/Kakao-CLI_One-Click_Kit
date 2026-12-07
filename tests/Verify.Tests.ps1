$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Verify')
. (Join-Path $here '_Load.ps1')

# 보낸 글 확인(VerifySent)의 "판정" 부분만 시험한다. 내보낸 파일에서 읽은 메시지 목록에서 방금 보낸 글을 찾는 순수 함수이며,
# 카카오톡·클립보드·키·파일을 건드리지 않는다. 내보내기를 실제로 하는 부분(Ctrl+S, 저장 창)은 사람 확인 라운드 뒤에 따로 만든다.
function New-Msg([string]$Text, $Stamp, [string]$Sender = '나') {
    return [pscustomobject]@{ Timestamp = $Stamp; Sender = $Sender; Text = $Text }
}
$t0 = [datetime]'2026-11-15 13:05:30'

Describe 'Verify: 내보낸 메시지에서 방금 보낸 글 찾기' {
    It 'confirms when the exact text appears at or after the send minute' {
        $r = Find-SentMessageInExport -Messages @((New-Msg '안녕' ([datetime]'2026-11-15 13:05:00'))) -Text '안녕' -Since $t0 -SelfOnly $true
        $r.State | Should Be 'confirmed'
        $r.Matches | Should Be 1
        $r = Find-SentMessageInExport -Messages @((New-Msg '안녕' ([datetime]'2026-11-15 13:07:00'))) -Text '안녕' -Since $t0 -SelfOnly $true
        $r.State | Should Be 'confirmed'
    }

    It 'does not count the same text from before the send minute (an old message is not proof)' {
        $r = Find-SentMessageInExport -Messages @((New-Msg '안녕' ([datetime]'2026-11-15 13:04:00'))) -Text '안녕' -Since $t0 -SelfOnly $true
        $r.State | Should Be 'unknown'
        $r.Matches | Should Be 0
    }

    It 'ignores line-ending differences and trailing spaces but nothing else (multi-line text)' {
        $r = Find-SentMessageInExport -Messages @((New-Msg "첫째 줄`n둘째 줄" ([datetime]'2026-11-15 13:06:00'))) -Text "첫째 줄  `r`n둘째 줄 " -Since $t0 -SelfOnly $true
        $r.State | Should Be 'confirmed'
        foreach ($other in '첫째 줄 둘째 줄', "둘째 줄`n첫째 줄", '첫째 줄', "첫째 줄`n둘째 줄`n셋째 줄") {
            (Find-SentMessageInExport -Messages @((New-Msg "첫째 줄`n둘째 줄" ([datetime]'2026-11-15 13:06:00'))) -Text $other -Since $t0 -SelfOnly $true).State | Should Be 'unknown'
        }
    }

    It 'needs the exact text: a longer or shorter message, another case or another symbol is not a match' {
        $m = @((New-Msg 'Hello World' ([datetime]'2026-11-15 13:06:00')))
        foreach ($other in 'Hello', 'Hello World!', 'hello world', 'Hello  World', 'ello World') {
            (Find-SentMessageInExport -Messages $m -Text $other -Since $t0 -SelfOnly $true).State | Should Be 'unknown'
        }
        (Find-SentMessageInExport -Messages $m -Text 'Hello World' -Since $t0 -SelfOnly $true).State | Should Be 'confirmed'
    }

    It 'matches emoji exactly' {
        $e = [char]::ConvertFromUtf32(0x1F600) + [char]::ConvertFromUtf32(0x1F44D)
        (Find-SentMessageInExport -Messages @((New-Msg ('이모지 ' + $e) ([datetime]'2026-11-15 13:06:00'))) -Text ('이모지 ' + $e) -Since $t0 -SelfOnly $true).State | Should Be 'confirmed'
        (Find-SentMessageInExport -Messages @((New-Msg ('이모지 ' + $e) ([datetime]'2026-11-15 13:06:00'))) -Text ('이모지 ' + [char]::ConvertFromUtf32(0x1F600)) -Since $t0 -SelfOnly $true).State | Should Be 'unknown'
    }

    It 'never confirms for a room that is not self-only (the sender cannot be told apart)' {
        $m = @((New-Msg '안녕' ([datetime]'2026-11-15 13:06:00') '다른사람'))
        (Find-SentMessageInExport -Messages $m -Text '안녕' -Since $t0 -SelfOnly $false).State | Should Be 'unknown'
        (Find-SentMessageInExport -Messages $m -Text '안녕' -Since $t0 -SelfOnly 'true').State | Should Be 'unknown'
        (Find-SentMessageInExport -Messages $m -Text '안녕' -Since $t0 -SelfOnly 1).State | Should Be 'unknown'
    }

    It 'reports how many matches there are (two means the same text may have gone out twice)' {
        $m = @((New-Msg '안녕' ([datetime]'2026-11-15 13:06:00')), (New-Msg '다른 글' ([datetime]'2026-11-15 13:06:10')), (New-Msg '안녕' ([datetime]'2026-11-15 13:06:40')))
        $r = Find-SentMessageInExport -Messages $m -Text '안녕' -Since $t0 -SelfOnly $true
        $r.State | Should Be 'confirmed'
        $r.Matches | Should Be 2
    }

    It 'skips messages with an unknown time and never throws on empty or odd input' {
        (Find-SentMessageInExport -Messages @((New-Msg '안녕' $null)) -Text '안녕' -Since $t0 -SelfOnly $true).State | Should Be 'unknown'
        (Find-SentMessageInExport -Messages @() -Text '안녕' -Since $t0 -SelfOnly $true).State | Should Be 'unknown'
        (Find-SentMessageInExport -Messages $null -Text '안녕' -Since $t0 -SelfOnly $true).State | Should Be 'unknown'
        (Find-SentMessageInExport -Messages @($null, 5, 'x', (New-Msg '안녕' ([datetime]'2026-11-15 13:06:00'))) -Text '안녕' -Since $t0 -SelfOnly $true).State | Should Be 'confirmed'
        foreach ($bad in $null, '', '   ') {
            (Find-SentMessageInExport -Messages @((New-Msg '안녕' ([datetime]'2026-11-15 13:06:00'))) -Text $bad -Since $t0 -SelfOnly $true).State | Should Be 'unknown'
        }
        (Find-SentMessageInExport -Messages @([pscustomobject]@{ Timestamp = 'not a date'; Sender = 'a'; Text = '안녕' }) -Text '안녕' -Since $t0 -SelfOnly $true).State | Should Be 'unknown'
    }

    # 보내기 "전" 목록(Baseline)과 "후" 목록을 비교한다. 확인됨 = 앞부분이 그대로이고, 맨 끝에 새 글이 정확히 1개 덧붙었고, 그 글이 보낸 글과 같을 때만.
    # 한 번의 내보내기로 확인됨을 내는 길은 없다(2026-11-29 재현: 아무것도 보내지 않았는데 확인됨으로 판정됨).
    It 'confirms only when the list before the send is untouched and exactly one new message equal to the sent text was appended' {
        $t0 = [datetime]'2026-11-15 13:05:40'
        $old1 = New-Msg '옛 글 하나' ([datetime]'2026-11-15 12:00:00')
        $old2 = New-Msg '안녕' ([datetime]'2026-11-15 13:05:10')
        $new = New-Msg '안녕' ([datetime]'2026-11-15 13:05:00')
        $script:seen = @{}
        $exp = { param($room, $since) $script:seen.Room = $room; $script:seen.Since = $since; @($old1, $old2, $new) }
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export $exp -Baseline @($old1, $old2)) | Should Be $true
        $script:seen.Room | Should Be '방'
        $script:seen.Since | Should Be $t0
        # 방이 비어 있던 경우도 맞다: 보내기 전 0개, 후 1개.
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($new) } -Baseline @()) | Should Be $true
    }

    It 'never confirms from a single export: no baseline (missing, null, not a list) is always unknown' {
        $t0 = [datetime]'2026-11-15 13:05:40'
        $one = { param($r, $s) @((New-Msg '안녕' ([datetime]'2026-11-15 13:06:00'))) }
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export $one) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export $one -Baseline $null) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export $one -Baseline '목록 아님') | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export $one -Baseline 5) | Should Be $false
    }

    It 'is unknown when nothing was actually sent: the same text was already there in the same minute (the false-confirm case of 2026-11-29)' {
        $t0 = [datetime]'2026-11-15 13:05:40'
        $already = New-Msg '안녕' ([datetime]'2026-11-15 13:05:10')
        # 보내기가 조용히 실패해서 보내기 전과 후의 목록이 똑같다.
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($already) } -Baseline @($already)) | Should Be $false
    }

    It 'is unknown when a fake header line inside an older message already looks like a new message (the parser cannot tell)' {
        $t0 = [datetime]'2026-11-15 13:05:40'
        # 옛 글 속 가짜 줄이 파서에서 "[나] [오후 1:06] 안녕" 메시지가 된 경우: 보내기 전부터 목록에 있으므로 새 글이 아니다.
        $fake = New-Msg '안녕' ([datetime]'2026-11-15 13:06:00')
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($fake) } -Baseline @($fake)) | Should Be $false
    }

    It 'is unknown when the part before the send changed (a message was deleted, edited, re-ordered or the head was cut off)' {
        $t0 = [datetime]'2026-11-15 13:05:40'
        $a = New-Msg 'A' ([datetime]'2026-11-15 12:00:00'); $b = New-Msg 'B' ([datetime]'2026-11-15 12:01:00')
        $new = New-Msg '안녕' ([datetime]'2026-11-15 13:06:00')
        # 앞 글 A 가 지워짐(개수가 안 맞음) / 두 글의 순서가 바뀜 / 앞 글의 글·보낸 사람·시각이 다름: 모두 앞부분이 그대로가 아니다.
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($b, $new) } -Baseline @($a, $b)) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($b, $a, $new) } -Baseline @($a, $b)) | Should Be $false
        $a2 = New-Msg 'A 고침' ([datetime]'2026-11-15 12:00:00')
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($a2, $b, $new) } -Baseline @($a, $b)) | Should Be $false
        $a3 = New-Msg 'A' ([datetime]'2026-11-15 12:00:00') '다른사람'
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($a3, $b, $new) } -Baseline @($a, $b)) | Should Be $false
        $a4 = New-Msg 'A' ([datetime]'2026-11-15 12:05:00')
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($a4, $b, $new) } -Baseline @($a, $b)) | Should Be $false
    }

    It 'is unknown when more or fewer than one new message appeared, or the new one is not the sent text, is too old, or is not last' {
        $t0 = [datetime]'2026-11-15 13:05:40'
        $old = New-Msg '옛 글' ([datetime]'2026-11-15 12:00:00')
        $new = New-Msg '안녕' ([datetime]'2026-11-15 13:06:00')
        $base = @($old)
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($old, $new, $new) } -Baseline $base) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($old, (New-Msg '다른 글' ([datetime]'2026-11-15 13:06:00'))) } -Baseline $base) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($old, (New-Msg '안녕' ([datetime]'2026-11-15 13:04:00'))) } -Baseline $base) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($new, $old) } -Baseline $base) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($old) } -Baseline $base) | Should Be $false
    }

    It 'stays unknown (false) for a non-self-only room, a missing exporter result or an exporter that throws, a bad send time, or a text that is empty' {
        $t0 = [datetime]'2026-11-15 13:05:40'
        $new = New-Msg '안녕' ([datetime]'2026-11-15 13:06:00')
        $one = { param($r, $s) @($new) }
        $nul = { param($r, $s) $null }
        $boom = { param($r, $s) throw 'export broke' }
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $false -Export $one -Baseline @()) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export $nul -Baseline @()) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export $boom -Baseline @()) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export $null -Baseline @()) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since 'nope' -SelfOnly $true -Export $one -Baseline @()) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '   ' -Since $t0 -SelfOnly $true -Export $one -Baseline @()) | Should Be $false
    }

    It 'compares the whole earlier list message by message with the same text rules (line endings and trailing spaces only), never throwing on odd items' {
        $t0 = [datetime]'2026-11-15 13:05:40'
        $oldA = New-Msg "첫째 줄`n둘째 줄" ([datetime]'2026-11-15 12:00:00')
        $oldB = New-Msg "첫째 줄  `r`n둘째 줄 " ([datetime]'2026-11-15 12:00:00')
        $new = New-Msg '안녕' ([datetime]'2026-11-15 13:06:00')
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($oldB, $new) } -Baseline @($oldA)) | Should Be $true
        # 시각을 모르는 옛 글(null)끼리는 같다고 본다. 한쪽만 null 이면 다르다.
        $noTime = New-Msg '머리글 앞 글' $null
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($noTime, $new) } -Baseline @($noTime)) | Should Be $true
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @((New-Msg '머리글 앞 글' ([datetime]'2026-11-15 12:00:00')), $new) } -Baseline @($noTime)) | Should Be $false
        # 이상한 항목(null, 글자, 숫자)이 목록 앞부분에 있으면 같다고 보지 않는다.
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @($null, $new) } -Baseline @($null)) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @('x', $new) } -Baseline @('x')) | Should Be $false
        (Confirm-SentMessage -Room '방' -Text '안녕' -Since $t0 -SelfOnly $true -Export { param($r, $s) @(5, $new) } -Baseline @(5)) | Should Be $false
    }
    It 'is a pure judgement: no keys, clicks, clipboard, windows, files or logging in the source' {
        $text = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\Verify.ps1'))
        $code = (($text -split "`r?`n") | Where-Object { $_.TrimStart() -notmatch '^#' }) -join "`n"
        foreach ($bad in 'Send-KeyCombo', 'Invoke-RelClick', 'SendKeys', 'SendInput', 'Set-Clipboard', 'Get-Clipboard', 'Use-TextClipboard', 'Add-Type', 'Write-Host', 'Write-KitLog', 'Out-File', 'Set-Content', 'WriteAllText', 'ReadAllText', 'Remove-Item') {
            $code.IndexOf($bad, [System.StringComparison]::OrdinalIgnoreCase) | Should Be -1
        }
    }
}
