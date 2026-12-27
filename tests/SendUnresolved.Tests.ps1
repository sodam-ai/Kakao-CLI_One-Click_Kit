$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Manifest', 'Clip', 'Status', 'Room', 'Verify', 'Send', 'SendCommand', 'Consent', 'Errors', 'ErrorCodes', 'Help')
. (Join-Path $here '_Load.ps1')

# 방별 미해결 시도 표시(state\send-unresolved.json), 사람 전용 해제(send resolve), send --json.
# 가짜 제공자와 임시 KAKAO_KIT_HOME 만 쓴다. 실제 카카오톡·PATH·레지스트리를 건드리지 않는다.
$sendAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $here 'Send.Tests.ps1'), [ref]$null, [ref]$null)
. ([scriptblock]::Create((@($sendAst.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq 'New-FakeSendProvider' })[0].Extent.Text)))

$uBase = [datetime]::SpecifyKind([datetime]'2026-11-13T09:00:00', [System.DateTimeKind]::Utc)
$Room = '표식방'
$Other = '다른방'
$UText = '본문표식글'

function New-URoom([string]$Name) { [pscustomobject]@{ name = $Name; type = 'open'; verified = $true; canRead = $true; canSend = $true; selfOnly = $true; aiRead = $false; aiSend = $true; noDraft = $true } }
function Set-URooms { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @((New-URoom $Room), (New-URoom $Other)) }) }
function New-UFake([double]$Seconds) {
    $f = New-FakeSendProvider
    $f.Verify = $true
    $f.Now = $uBase.AddSeconds($Seconds)
    return $f
}
# 보내기 한 번. 표시는 지우지 않는다(출력 뒤 지우기는 명령 계층의 일이라 따로 본다).
function Send-U {
    param([double]$Seconds, [string]$Id, [string]$To = $Room, [string]$Text = $UText, [string]$Caller = 'ai', $Fake)
    $f = if ($Fake) { $Fake } else { New-UFake $Seconds }
    $p = @{ Caller = $Caller; Room = $To; Text = $Text; Yes = $true; Provider = $f.Provider }
    if ($Id) { $p.AttemptId = $Id }
    $err = $null; $res = $null
    try { $res = Send-KakaoMessage @p } catch { $err = $_.Exception }
    return [pscustomobject]@{ F = $f; Error = $err; Result = $res }
}
function Get-UReason($r) { if ($null -eq $r.Error) { return '' } return [string]$r.Error.Data['kitReason'] }
function Get-UKeys($f) { return @($f.Calls | Where-Object { $_ -like 'Open:*' -or $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' }).Count }
function Get-UStatePath { return [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state', 'send-state.json') }
function Get-UFileText([string]$Path) { if (Test-Path -LiteralPath $Path -PathType Leaf) { return [System.IO.File]::ReadAllText($Path) } return '(none)' }
function Get-UFiles { return (Get-UFileText (Get-UStatePath)) + '|' + (Get-UFileText (Get-SendUnresolvedPath)) }
function Add-UMark([string]$Id, [string]$To) {
    $all = @(Read-SendUnresolved)
    $new = [pscustomobject]@{ Id = $Id; Room = (Get-SendRoomKey -Room $To); At = '2026-11-13T09:00:00.0000000Z'; Mark = [guid]::NewGuid().ToString('N') }
    Save-SendUnresolved -Entries (@($all) + $new)
    return $new.Mark
}
function Get-URoomMarks([string]$To) { $k = Get-SendRoomKey -Room $To; return @(@(Read-SendUnresolved) | Where-Object { $_.Room -ceq $k } | ForEach-Object { $_.Mark }) }
function Get-ULog { return ((Get-TestLogLines) -join "`n") }
# 이번 변경 시험은 실제 TMP/TEMP(와 TestDrive)를 쓰지 않는다: 폴더·본문·상태 파일은 공용 문서 폴더(안 되면 tests 폴더) 아래에만 만든다.
function Use-IsolatedHome {
    param([scriptblock]$Body)
    Use-TempHome -Body $Body -Roots @([Environment]::GetFolderPath('CommonDocuments'), $here)
}
function New-UBodyFile {
    $file = Join-Path $TestDrive 'body.txt'
    [System.IO.File]::WriteAllText($file, $UText, (New-Object System.Text.UTF8Encoding($false)))
    return $file
}
# 명령 계층을 부르고 사람 화면 글과 종료 코드를 받는다.
function Invoke-UScreen([string[]]$Argv, $Provider) {
    $all = if ($Provider) { @(Invoke-SendCommand -Argv $Argv -Provider $Provider 6>&1) } else { @(Invoke-SendCommand -Argv $Argv 6>&1) }
    return [pscustomobject]@{ Exit = $all[-1]; Text = (@($all | Select-Object -First ($all.Count - 1) | ForEach-Object { [string]$_ }) -join "`n") }
}
function Invoke-UCaptured([scriptblock]$Run) {
    $oldOut = [Console]::Out; $oldErr = [Console]::Error
    $out = New-Object IO.StringWriter; $err = New-Object IO.StringWriter
    try { [Console]::SetOut($out); [Console]::SetError($err); $all = @(& $Run 6>$null) }
    finally { [Console]::SetOut($oldOut); [Console]::SetError($oldErr) }
    return [pscustomobject]@{ Exit = $all[-1]; Out = $out.ToString().Trim(); Json = ($out.ToString().Trim() | ConvertFrom-Json) }
}
function Invoke-UJson([string[]]$Argv, $Provider) {
    . (Join-Path $kitRoot 'src\kakao.ps1')
    Invoke-UCaptured { Invoke-SendCommand -Argv $Argv -Provider $Provider -Json }
}
function Invoke-URouter([string[]]$Argv) {
    . (Join-Path $kitRoot 'src\kakao.ps1')
    Invoke-UCaptured { Invoke-KakaoCommand -Argv $Argv }
}

Describe 'SendUnresolved: 표시를 쓰는 때와 막는 범위' {
    It 'the mark is on disk before the attempt number is first saved, and holds a room fingerprint only (no room name, no text)' {
        Use-TempHome {
            Set-URooms
            $script:seenAtFirstSave = $null
            $realSave = ${function:Save-SendState}
            function Save-SendState { param($LastAttemptUtc, $Entries) if ($null -eq $script:seenAtFirstSave) { $script:seenAtFirstSave = @(Read-SendUnresolved).Count }; & $realSave -LastAttemptUtc $LastAttemptUtc -Entries $Entries }
            $f = New-UFake 0
            $f.Verify = $false
            (Send-U 0 'u-1' -Fake $f).Result.Status | Should Be 'unknown'
            $script:seenAtFirstSave | Should Be 1
            $marks = @(Read-SendUnresolved)
            $marks.Count | Should Be 1
            $marks[0].Id | Should BeExactly 'u-1'
            $marks[0].Room | Should BeExactly (Get-SendRoomKey -Room $Room)
            $marks[0].Mark | Should Match '\A[0-9a-f]{32}\z'
            $raw = Get-UFileText (Get-SendUnresolvedPath)
            $raw | Should Not Match ([regex]::Escape($Room))
            $raw | Should Not Match $UText
            (Get-UFileText (Join-Path (Get-KitPaths).DataDir 'manifest.json')) | Should Match 'send-unresolved'
        }
    }

    It 'every unfinished outcome closes the room to AI: 91 seconds later a new number gets unresolvedAttempt, no key, both files unchanged' {
        foreach ($case in 'notVerified', 'inputInterrupted', 'alreadyOpen', 'draftFound') {
            Use-TempHome {
                Set-URooms
                $f = New-UFake 0
                if ($case -eq 'notVerified') { $f.Verify = $false }
                if ($case -eq 'inputInterrupted') { $f.PasteThrows = $true }
                if ($case -eq 'alreadyOpen') { $f.OpenedByKit = $false }
                if ($case -eq 'draftFound') { $f.InputState = 'draft' }
                [void](Send-U 0 'u-1' -Fake $f)
                @(Get-URoomMarks $Room).Count | Should Be 1
                $before = Get-UFiles
                $next = Send-U 91 'u-2'
                ($case + ' ' + (Get-UReason $next)) | Should Be ($case + ' send.unresolvedAttempt')
                $next.Error.ExitCode | Should Be 2
                (Get-UKeys $next.F) | Should Be 0
                (Get-UFiles) | Should BeExactly $before
            }
        }
    }

    It 'age and count do not open it, and the number held by the mark cannot be reused in another room after it left the 100-entry record' {
        Use-TempHome {
            Set-URooms
            $f = New-UFake 0
            $f.Verify = $false
            [void](Send-U 0 'u-old' -Fake $f)
            $entries = @(1..101 | ForEach-Object { [pscustomobject]@{ Id = ('fill-' + $_); Key = $null; At = $null } })
            Save-SendState -LastAttemptUtc $uBase.AddSeconds(10) -Entries $entries
            (Get-UFileText (Get-UStatePath)) | Should Not Match 'u-old'
            (Get-UReason (Send-U 300000 'u-old')) | Should Be 'send.unresolvedAttempt'
            (Get-UReason (Send-U 300000 'u-new')) | Should Be 'send.unresolvedAttempt'
            $elsewhere = Send-U 300000 'u-old' -To $Other
            (Get-UReason $elsewhere) | Should Be 'send.attemptRepeated'
            (Get-UKeys $elsewhere.F) | Should Be 0
        }
    }

    It 'other rooms and a person are not locked: another room still sends, a --human send to the marked room still goes' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            (Send-U 10 'u-2' -To $Other).Result.Status | Should Be 'confirmed'
            (Send-U 200 -Caller 'human').Result.Status | Should Be 'confirmed'
            @(Get-URoomMarks $Room).Count | Should Be 2
        }
    }

    It 'a preview and every stop before the save write no mark' {
        Use-TempHome {
            Set-URooms
            $f = New-UFake 0
            (Send-KakaoMessage -Caller 'ai' -Room $Room -Text $UText -DryRun -Provider $f.Provider).Status | Should Be 'preview'
            { Send-KakaoMessage -Caller 'ai' -Room $Room -Text $UText -AttemptId 'u-1' -Provider $f.Provider } | Should Throw
            $locked = New-UFake 0
            $locked.LockHeld = $false
            (Get-UReason (Send-U 0 'u-1' -Fake $locked)) | Should Be 'send.lockNotHeld'
            (Test-Path -LiteralPath (Get-SendUnresolvedPath)) | Should Be $false
        }
    }

    It 'a mark without a saved number, a broken file, an unknown field or a leftover temp file stop before any key (AI and human)' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-crash' $Room)
            (Get-UReason (Send-U 0 'u-2')) | Should Be 'send.unresolvedAttempt'
            $path = Get-SendUnresolvedPath
            $good = [System.IO.File]::ReadAllText($path)
            foreach ($bad in '{', '{"schemaVersion":2,"unresolved":[]}', $good.Replace('"mark"', '"Mark"'), '{"schemaVersion":1,"unresolved":[{"id":"a","room":"x","at":"y","mark":"z"}]}') {
                [System.IO.File]::WriteAllText($path, $bad)
                foreach ($caller in 'ai', 'human') {
                    $r = Send-U 0 'u-3' -Caller $caller
                    (Get-UReason $r) | Should Be 'send.stateUnusable'
                    (Get-UKeys $r.F) | Should Be 0
                }
                (Test-Path -LiteralPath (Get-UStatePath)) | Should Be $false
            }
            Remove-Item -LiteralPath $path
            [System.IO.File]::WriteAllText($path + '.tmp', $good)
            (Get-UReason (Send-U 0 'u-4')) | Should Be 'send.stateUnusable'
        }
    }

    It 'when the mark cannot be written there is no key and no attempt number save' {
        Use-TempHome {
            Set-URooms
            New-Item -ItemType Directory -Path ((Get-SendUnresolvedPath) + '.tmp') -Force | Out-Null
            function Read-SendUnresolved { return @() }
            $r = Send-U 0 'u-1'
            (Get-UReason $r) | Should Be 'send.stateUnusable'
            $r.Error.Data['kitAfterAttempt'] | Should BeNullOrEmpty
            (Get-UKeys $r.F) | Should Be 0
            (Test-Path -LiteralPath (Get-UStatePath)) | Should Be $false
        }
    }

    It 'current limit: an older record without a mark does not lock the room (a new number passes, an old number stays refused)' {
        Use-TempHome {
            Set-URooms
            Save-SendState -LastAttemptUtc $uBase -Entries @([pscustomobject]@{ Id = 'old-1'; Key = $null; At = $null })
            (Get-UReason (Send-U 100 'old-1')) | Should Be 'send.attemptRepeated'
            (Send-U 100 'new-1').Result.Status | Should Be 'confirmed'
        }
    }
}

Describe 'SendUnresolved: 같은 키·같은 표시가 겹친 파일' {
    It 'a key written twice (also single-quoted, unquoted or escaped) is unusable: a later empty list never removes the lock' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            $path = Get-SendUnresolvedPath
            $good = [System.IO.File]::ReadAllText($path)
            $head = $good.TrimEnd().TrimEnd('}')
            $bad = @(
                ($head + ',"unresolved":[]}'),
                ($head + ",'unresolved':[]}"),
                ($head + ',unresolved:[]}'),
                ($head + ',"\u0075nresolved":[]}'),
                ($good -replace '("room":\s*"[0-9a-f]{64}")', ('$1,"room":"' + ('0' * 64) + '"'))
            )
            $i = 0
            foreach ($text in $bad) {
                $i++
                [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
                $r = Send-U (100 * $i) ('u-2' + $i)
                ([string]$i + ' ' + (Get-UReason $r) + ' ' + (Get-UKeys $r.F)) | Should BeExactly ([string]$i + ' send.stateUnusable 0')
                [System.IO.File]::ReadAllText($path) | Should BeExactly $text
            }
        }
    }

    It 'two entries with the same mark are unusable: nothing is sent and resolve releases neither room' {
        Use-TempHome {
            Set-URooms
            $mark = [guid]::NewGuid().ToString('N')
            $at = '2026-11-13T09:00:00.0000000Z'
            Save-SendUnresolved -Entries @(
                [pscustomobject]@{ Id = 'u-1'; Room = (Get-SendRoomKey -Room $Room); At = $at; Mark = $mark },
                [pscustomobject]@{ Id = 'u-2'; Room = (Get-SendRoomKey -Room $Other); At = $at; Mark = $mark })
            $before = Get-UFiles
            $r = Send-U 100 'u-3'
            ((Get-UReason $r) + ' ' + (Get-UKeys $r.F)) | Should BeExactly 'send.stateUnusable 0'
            function Test-InputRedirected { return $false }
            function Read-Host { param($Prompt) '1' }
            (Invoke-UScreen @('resolve', '--room', $Room, '--human')).Exit | Should Be 2
            (Get-UFiles) | Should BeExactly $before
        }
    }
}

Describe 'SendUnresolved: 잠긴 방의 미리보기' {
    It 'an AI preview of a locked room says what the real send would say, with no key and no state write; a person and another room preview as before' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            $before = Get-UFiles
            $f = New-UFake 100
            $r = Invoke-UJson @('--room', $Room, '--file', (New-UBodyFile), '--dry-run') $f.Provider
            ($r.Exit, $r.Json.code, $r.Json.data.stage, $r.Json.retry, $r.Json.needsHuman) -join ' ' | Should BeExactly '2 send.unresolvedAttempt beforeAttempt never human'
            (Get-UKeys $f) | Should Be 0
            (Send-KakaoMessage -Caller 'human' -Room $Room -Text $UText -DryRun -Provider (New-UFake 100).Provider).Status | Should Be 'preview'
            (Send-KakaoMessage -Caller 'ai' -Room $Other -Text $UText -DryRun -Provider (New-UFake 100).Provider).Status | Should Be 'preview'
            (Get-UFiles) | Should BeExactly $before
        }
    }

    It 'the refusal log line of a locked AI preview has no room name with --json, and a plain --file run logs the room as before' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            $file = New-UBodyFile
            (Invoke-UJson @('--room', $Room, '--file', $file, '--dry-run') (New-UFake 100).Provider).Exit | Should Be 2
            $lines = @(Get-TestLogLines | Where-Object { $_ -match 'send\.unresolvedAttempt' })
            $lines.Count | Should Be 1
            $lines[0] | Should Not Match ([regex]::Escape($Room))
            (Invoke-UScreen @('--room', $Room, '--file', $file, '--dry-run') (New-UFake 100).Provider).Exit | Should Be 2
            $lines = @(Get-TestLogLines | Where-Object { $_ -match 'send\.unresolvedAttempt' })
            $lines.Count | Should Be 2
            $lines[1] | Should Match ([regex]::Escape($Room))
        }
    }
}

Describe 'SendUnresolved: 확인됨 결과가 나간 뒤에만 지운다' {
    It 'confirmed and delivered clears its own mark; the next send meets only the existing guards' {
        Use-TempHome {
            Set-URooms
            $file = New-UBodyFile
            function Test-KitStdoutDelivered { return $true }
            $s = Invoke-UScreen @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') (New-UFake 0).Provider
            $s.Exit | Should Be 0
            @(Read-SendUnresolved).Count | Should Be 0
            (Get-UReason (Send-U 10 'u-2')) | Should Be 'send.sameTextRecent'
            (Send-U 91 'u-3').Result.Status | Should Be 'confirmed'
        }
    }

    It 'confirmed but not delivered keeps the mark, so the next AI send is refused' {
        Use-TempHome {
            Set-URooms
            $file = New-UBodyFile
            function Test-KitStdoutDelivered { return $false }
            (Invoke-UScreen @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') (New-UFake 0).Provider).Exit | Should Be 0
            @(Get-URoomMarks $Room).Count | Should Be 1
            (Get-UReason (Send-U 91 'u-2')) | Should Be 'send.unresolvedAttempt'
        }
    }

    It 'the delivery check is true for a redirected stdout and false once the reader has closed the pipe' {
        Use-IsolatedHome {
        $work = Split-Path -Parent $env:KAKAO_KIT_HOME
        $child = Join-Path $work 'child.ps1'
        $lib = Join-Path $kitRoot 'src\lib\SendCommand.ps1'
        $paths = Join-Path $kitRoot 'src\lib\Paths.ps1'
        [System.IO.File]::WriteAllText($child, "param([string]`$Out)`r`n. '$paths'`r`n. '$lib'`r`nStart-Sleep -Milliseconds 1500`r`n[Console]::Out.WriteLine('x')`r`n[System.IO.File]::WriteAllText(`$Out, [string](Test-KitStdoutDelivered))`r`n", (New-Object System.Text.UTF8Encoding($true)))
        foreach ($close in $false, $true) {
            $result = Join-Path $work ('r-' + $close + '.txt')
            $psi = New-Object Diagnostics.ProcessStartInfo 'powershell', ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Out "{1}"' -f $child, $result)
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            # 자식이 C# 부품을 컴파일할 수 있으니 임시 파일 자리를 격리 폴더로 지정한다(부모 환경은 그대로).
            $psi.EnvironmentVariables['TEMP'] = $work
            $psi.EnvironmentVariables['TMP'] = $work
            $p = [Diagnostics.Process]::Start($psi)
            if ($close) { $p.StandardOutput.Close() } else { [void]$p.StandardOutput.ReadToEnd() }
            $p.WaitForExit()
            [System.IO.File]::ReadAllText($result) | Should Be ([string](-not $close))
        }
        }
    }

    It 'clearing by mark removes only that item; an unreadable file is left alone and only a skip line is logged' {
        Use-TempHome {
            Set-URooms
            $mine = Add-UMark 'u-1' $Room
            $theirs = Add-UMark 'u-1' $Other
            Clear-SendUnresolvedAfterOutput -Mark $mine -AttemptId 'u-1'
            (@(Read-SendUnresolved | ForEach-Object { $_.Mark }) -join ',') | Should BeExactly $theirs
            $stamp = Get-UFiles
            Clear-SendUnresolvedAfterOutput -Mark $mine -AttemptId 'u-1'
            (Get-UFiles) | Should BeExactly $stamp
            [System.IO.File]::WriteAllText((Get-SendUnresolvedPath), '{')
            Clear-SendUnresolvedAfterOutput -Mark $theirs -AttemptId 'u-1'
            (Get-UFileText (Get-SendUnresolvedPath)) | Should BeExactly '{'
            (Get-ULog) | Should Match 'unresolvedClearSkipped id=u-1'
            (Get-ULog) | Should Not Match $theirs
        }
    }
}

Describe 'SendUnresolved: send --json' {
    It 'confirmed: one line with stage attempt and retry never, no room name, text or mark; the mark is cleared and the log has no room name' {
        Use-TempHome {
            Set-URooms
            $file = New-UBodyFile
            function Test-KitStdoutDelivered { return $true }
            $r = Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') (New-UFake 0).Provider
            $r.Exit | Should Be 0
            (@($r.Json.data.PSObject.Properties.Name) -join ',') | Should BeExactly 'stage,attemptId,status'
            ($r.Json.data.stage + ' ' + $r.Json.data.attemptId + ' ' + $r.Json.data.status + ' ' + $r.Json.retry) | Should BeExactly 'attempt u-1 confirmed never'
            $r.Out | Should Not Match ([regex]::Escape($Room) + '|' + $UText + '|[0-9a-f]{32}')
            @(Read-SendUnresolved).Count | Should Be 0
            (Get-ULog) | Should Not Match ([regex]::Escape($Room))
        }
    }

    It 'unknown result then the same room again: attempt/never first, then beforeAttempt/never/human with the resolve line as next' {
        Use-TempHome {
            Set-URooms
            $file = New-UBodyFile
            $f = New-UFake 0
            $f.Verify = $false
            $r = Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') $f.Provider
            $r.Exit | Should Be 2
            ($r.Json.code + ' ' + $r.Json.data.stage + ' ' + $r.Json.data.status + ' ' + $r.Json.retry + ' ' + $r.Json.needsHuman) | Should BeExactly 'send.unknownResult attempt unknown never human'
            $r.Json.next | Should Not Match 'kakao send'
            $r2 = Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-2', '--yes') (New-UFake 91).Provider
            $r2.Exit | Should Be 2
            ($r2.Json.code + ' ' + $r2.Json.data.stage + ' ' + $r2.Json.retry + ' ' + $r2.Json.needsHuman) | Should BeExactly 'send.unresolvedAttempt beforeAttempt never human'
            $r2.Json.data.attemptId | Should BeNullOrEmpty
            $r2.Json.next | Should Match 'kakao send resolve --room <방 이름> --human'
            $r2.Out | Should Not Match ([regex]::Escape($Room) + '|' + $UText)
            (Get-ULog) | Should Not Match ([regex]::Escape($Room))
        }
    }

    It 'preview and a missing --yes are retry same before the attempt; a reused number is never' {
        Use-TempHome {
            Set-URooms
            $file = New-UBodyFile
            function Test-KitStdoutDelivered { return $true }
            $r = Invoke-UJson @('--room', $Room, '--file', $file, '--dry-run') (New-UFake 0).Provider
            ($r.Json.data.stage + ' ' + $r.Json.data.status + ' ' + $r.Json.retry + ' ' + $r.Json.retryable) | Should BeExactly 'beforeAttempt preview same True'
            $r = Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-1') (New-UFake 0).Provider
            ($r.Json.data.stage + ' ' + $r.Json.retry + ' ' + $r.Json.needsHuman) | Should BeExactly 'beforeAttempt same approval'
            (Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') (New-UFake 0).Provider).Exit | Should Be 0
            $r = Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') (New-UFake 100).Provider
            ($r.Json.code + ' ' + $r.Json.data.stage + ' ' + $r.Json.retry) | Should BeExactly 'send.attemptRepeated beforeAttempt never'
        }
    }

    It 'a stop after the number was saved is stage attempt and never, with that number' {
        Use-TempHome {
            Set-URooms
            $file = New-UBodyFile
            $f = New-UFake 0
            $f.OpenedByKit = $false
            $r = Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') $f.Provider
            ($r.Json.code + ' ' + $r.Json.data.stage + ' ' + $r.Json.data.attemptId + ' ' + $r.Json.retry) | Should BeExactly 'send.alreadyOpen attempt u-1 never'
            $r.Out | Should Not Match ([regex]::Escape($Room))
        }
    }

    It 'the router stops before consent with a send stage, and a bad command shape too (no files)' {
        Use-TempHome {
            $r = Invoke-URouter @('send', '--room', $Room, '--file', 'a.txt', '--json')
            ($r.Exit, $r.Json.code, $r.Json.data.stage, $r.Json.retry) -join ' ' | Should BeExactly '5 consent.required beforeAttempt same'
            $r = Invoke-URouter @('send', '--room', $Room, '--json')
            ($r.Exit, $r.Json.data.stage, $r.Json.retry) -join ' ' | Should BeExactly '1 beforeAttempt never'
            (Test-Path -LiteralPath (Get-KitPaths).DataDir) | Should Be $false
        }
    }

    It 'with --stdin the other stops (attemptRepeated, tooSoon) and every JSON answer carry no room name either; a stop before the save is retry same' {
        Use-TempHome {
            Set-URooms
            function Test-InputRedirected { return $true }
            function Open-SendInputStream { return (New-Object IO.MemoryStream (, [System.Text.Encoding]::UTF8.GetBytes($UText))) }
            Save-SendState -LastAttemptUtc $uBase -Entries @([pscustomobject]@{ Id = 'u-1'; Key = $null; At = $null })
            foreach ($case in @(@{ At = 100; Id = 'u-1'; Want = 'send.attemptRepeated'; Retry = 'never' }, @{ At = 1; Id = 'u-2'; Want = 'send.tooSoon'; Retry = 'same' })) {
                $s = Invoke-UScreen @('--room', $Room, '--stdin', '--attempt-id', $case.Id, '--yes') (New-UFake $case.At).Provider
                $s.Exit | Should Be 2
                $s.Text | Should Not Match ([regex]::Escape($Room))
                $r = Invoke-UJson @('--room', $Room, '--stdin', '--attempt-id', $case.Id, '--yes') (New-UFake $case.At).Provider
                ($r.Json.code, $r.Json.data.stage, $r.Json.retry) -join ' ' | Should BeExactly ($case.Want + ' beforeAttempt ' + $case.Retry)
                $r.Out | Should Not Match ([regex]::Escape($Room) + '|' + $UText)
                (Get-ULog) | Should Match ('stopped exit=2 reason=' + [regex]::Escape($case.Want))
            }
            (Get-ULog) | Should Not Match ([regex]::Escape($Room) + '|' + $UText)
        }
    }

    It 'the screen path without --stdin keeps the stored room name in the stop line; with --stdin neither log nor screen shows it' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-0' $Room)
            $file = New-UBodyFile
            (Invoke-UScreen @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') (New-UFake 0).Provider).Exit | Should Be 2
            (Get-ULog) | Should Match ([regex]::Escape($Room))
        }
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-0' $Room)
            function Test-InputRedirected { return $true }
            function Open-SendInputStream { return (New-Object IO.MemoryStream (, [System.Text.Encoding]::UTF8.GetBytes($UText))) }
            $s = Invoke-UScreen @('--room', $Room, '--stdin', '--attempt-id', 'u-1', '--yes') (New-UFake 0).Provider
            $s.Exit | Should Be 2
            $s.Text | Should Match 'kakao send resolve'
            $s.Text | Should Not Match ([regex]::Escape($Room))
            (Get-ULog) | Should Match 'stopped exit=2 reason=send\.unresolvedAttempt'
            (Get-ULog) | Should Not Match ([regex]::Escape($Room))
        }
    }
}

Describe 'SendUnresolved: --human 과 --json 은 함께 쓸 수 없다' {
    It 'the router refuses it as a usage error before consent, without the room name, files or log' {
        Use-TempHome {
            foreach ($argv in @('send', '--room', $Room, '--file', 'x.txt', '--yes', '--human', '--json'), @('send', '--json', '--human', '--room', $Room, '--file', 'x.txt', '--yes')) {
                $r = Invoke-URouter $argv
                ($r.Exit, $r.Json.code, $r.Json.data.stage, $r.Json.retry) -join ' ' | Should BeExactly '1 usage.invalid beforeAttempt never'
                $r.Out | Should Not Match ([regex]::Escape($Room))
            }
            (Test-Path -LiteralPath (Get-KitPaths).DataDir) | Should Be $false
        }
    }

    It 'the command layer refuses it before any question to the person, key or state' {
        Use-TempHome {
            Set-URooms
            $file = New-UBodyFile
            $script:asked = 0
            function Assert-HumanPath { param([switch]$Human) }
            function Read-Host { param($Prompt) $script:asked++; 'y' }
            $f = New-UFake 0
            $before = Get-UFiles
            $r = Invoke-UJson @('--room', $Room, '--file', $file, '--yes', '--human') $f.Provider
            ($r.Exit, $r.Json.code, $r.Json.data.stage) -join ' ' | Should BeExactly '1 usage.invalid beforeAttempt'
            $r.Out | Should Not Match ([regex]::Escape($Room))
            $script:asked | Should Be 0
            $f.Calls.Count | Should Be 0
            (Get-UFiles) | Should BeExactly $before
        }
    }
}

Describe 'SendUnresolved: kakao send resolve (사람 전용)' {
    It '--json, no --human and a redirected input all stop with exit 7 and change nothing (no log line)' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            $before = Get-UFiles
            $logs = Get-ULog
            $r = Invoke-URouter @('send', 'resolve', '--room', $Room, '--human', '--json')
            ($r.Exit, $r.Json.code, $r.Json.data, $r.Json.next) -join ' ' | Should BeExactly '7 human.required  kakao send resolve --room <방 이름> --human'
            (Invoke-UScreen @('resolve', '--room', $Room)).Exit | Should Be 7
            function Test-InputRedirected { return $true }
            (Invoke-UScreen @('resolve', '--room', $Room, '--human')).Exit | Should Be 7
            (Get-UFiles) | Should BeExactly $before
            (Get-ULog) | Should BeExactly $logs
        }
    }

    It 'needs consent like every send command, and a room outside the list is refused' {
        Use-TempHome {
            (Invoke-URouter @('send', 'resolve', '--room', $Room, '--human', '--json')).Exit | Should Be 7
            function Test-InputRedirected { return $false }
            $r = @(& { . (Join-Path $kitRoot 'src\kakao.ps1'); Invoke-KakaoCommand -Argv @('send', 'resolve', '--room', $Room, '--human') } 6>$null)
            $r[-1] | Should Be 5
            (Test-Path -LiteralPath (Get-KitPaths).DataDir) | Should Be $false
            Set-URooms
            (Invoke-UScreen @('resolve', '--room', '없는방', '--human')).Exit | Should Be 6
            (Invoke-UScreen @('resolve', '--human')).Exit | Should Be 1
        }
    }

    It 'answer 1 or 2 removes only that room, logs no room name, and the next AI send meets only the existing guards' {
        foreach ($reply in '1', '2') {
            Use-TempHome {
                Set-URooms
                [void](Add-UMark 'u-1' $Room)
                [void](Add-UMark 'u-2' $Room)
                $keep = Add-UMark 'u-3' $Other
                function Test-InputRedirected { return $false }
                function Read-Host { param($Prompt) $reply }
                $s = Invoke-UScreen @('resolve', '--room', $Room, '--human')
                $s.Exit | Should Be 0
                $s.Text | Should Match ([regex]::Escape($Room))
                (@(Read-SendUnresolved | ForEach-Object { $_.Mark }) -join ',') | Should BeExactly $keep
                $word = if ($reply -eq '1') { 'yes' } else { 'no' }
                (Get-ULog) | Should Match ('resolve sent=' + $word + ' count=2')
                (Get-ULog) | Should Not Match ([regex]::Escape($Room))
                (Send-U 100 'u-9').Result.Status | Should Be 'confirmed'
            }
        }
    }

    It 'answer 3, any other answer or a failing prompt cancel with exit 7 and change nothing; nothing to clear is exit 0' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            $before = Get-UFiles
            function Test-InputRedirected { return $false }
            foreach ($reply in '3', '', 'yes', 'throw') {
                function Read-Host { param($Prompt) if ($reply -eq 'throw') { throw 'no keyboard' } $reply }
                (Invoke-UScreen @('resolve', '--room', $Room, '--human')).Exit | Should Be 7
            }
            (Get-UFiles) | Should BeExactly $before
            (Invoke-UScreen @('resolve', '--room', $Other, '--human')).Exit | Should Be 0
            (Get-UFiles) | Should BeExactly $before
        }
    }

    It 'only a plain 1 or 2 releases: an answer with an invisible or look-alike character cancels' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            $before = Get-UFiles
            function Test-InputRedirected { return $false }
            foreach ($code in 0x200C, 0x200B, 0x00AD, 0xFEFF) {
                foreach ($digit in '1', '2') {
                    $reply = $digit + [string][char]$code
                    function Read-Host { param($Prompt) $reply }
                    (Invoke-UScreen @('resolve', '--room', $Room, '--human')).Exit | Should Be 7
                }
            }
            foreach ($reply in ' 1', '1 ', [string][char]0xFF11) {
                function Read-Host { param($Prompt) $reply }
                (Invoke-UScreen @('resolve', '--room', $Room, '--human')).Exit | Should Be 7
            }
            (Get-UFiles) | Should BeExactly $before
        }
    }

    It 'a mark added for another room while the person answers is kept' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            function Test-InputRedirected { return $false }
            function Read-Host { param($Prompt) $script:added = Add-UMark 'u-2' $Other; '1' }
            (Invoke-UScreen @('resolve', '--room', $Room, '--human')).Exit | Should Be 0
            (@(Read-SendUnresolved | ForEach-Object { $_.Mark }) -join ',') | Should BeExactly $script:added
        }
    }

    It 'if the marks of that room changed while the person answered (replaced with the same number, added or gone) nothing is removed' {
        foreach ($change in 'replaced', 'added', 'gone') {
            Use-TempHome {
                Set-URooms
                $script:first = Add-UMark 'u-1' $Room; $script:target = $Room
                function Test-InputRedirected { return $false }
                function Read-Host {
                    param($Prompt)
                    if ($change -ne 'added') { Clear-SendUnresolvedAfterOutput -Mark $script:first -AttemptId 'u-1' }
                    if ($change -ne 'gone') { [void](Add-UMark 'u-1' $script:target) }
                    $script:after = Get-UFiles
                    '1'
                }
                $s = Invoke-UScreen @('resolve', '--room', $Room, '--human')
                ($change + ' ' + $s.Exit) | Should Be ($change + ' 2')
                (Get-UFiles) | Should BeExactly $script:after
            }
        }
    }

    It 'a held run lock stops the lookup (nothing read) and stops the release after the answer' {
        Use-TempHome {
            Set-URooms
            [void](Add-UMark 'u-1' $Room)
            $before = Get-UFiles
            function Test-InputRedirected { return $false }
            $script:asked = 0
            function Read-Host { param($Prompt) $script:asked++; '1' }
            $script:allow = 0
            function Enter-KitLock { if ($script:allow -le 0) { throw (New-KitError -Key 'guard.locked' -ExitCode 2) } $script:allow-- }
            function Exit-KitLock { }
            (Invoke-UScreen @('resolve', '--room', $Room, '--human')).Exit | Should Be 2
            $script:asked | Should Be 0
            $script:allow = 1
            (Invoke-UScreen @('resolve', '--room', $Room, '--human')).Exit | Should Be 2
            $script:asked | Should Be 1
            (Get-UFiles) | Should BeExactly $before
        }
    }
}

Describe 'SendUnresolved: 번호를 저장한 뒤의 멈춤은 다시 실행하라고 말하지 않는다' {
    $retryWords = '다시\s*(해\s*주|하세요|실행하세요|실행해|하려면)|--dry-run'

    It 'screen (file and --stdin) and --json say only check the room yourself, for guard, busy, window, focus and unknown stops' {
        $cases = @(
            @{ Name = 'userBusy'; Where = 'OpenThrows'; Thrown = { New-KitError -Key 'guard.userBusy' -ExitCode 2 }; Exit = 2; Kept = '키보드나 마우스를 쓰는 중이라 시작하지 못했습니다.' },
            @{ Name = 'interference'; Where = 'OpenThrows'; Thrown = { New-KitError -Key 'guard.userInterference' -ExitCode 2 }; Exit = 2 },
            @{ Name = 'configBusy'; Where = 'OpenThrows'; Thrown = { New-KitError -Key 'error.configBusy' -ExitCode 3 }; Exit = 3 },
            @{ Name = 'openTimeout'; Where = 'OpenThrows'; Thrown = { New-KitError -Key 'room.openTimeout' -FormatArgs @($Room) -ExitCode 3 }; Exit = 3 },
            @{ Name = 'focus'; Where = 'OpenThrows'; Thrown = { New-KitError -Key 'focus.required' -ExitCode 8 }; Exit = 8 },
            @{ Name = 'enterTooLate'; Where = 'PreKeyThrows'; Thrown = { New-KitError -Key 'send.enterTooLate' -ExitCode 2 }; Exit = 2 },
            @{ Name = 'unknown'; Where = 'OpenThrows'; Thrown = { 'boom' }; Exit = 3 }
        )
        foreach ($case in $cases) {
            foreach ($way in 'file', 'stdin', 'json') {
                Use-TempHome {
                    Set-URooms
                    $mark = $case.Name + '/' + $way
                    function Test-InputRedirected { return $true }
                    function Open-SendInputStream { return (New-Object IO.MemoryStream (, [System.Text.Encoding]::UTF8.GetBytes($UText))) }
                    $f = New-UFake 0
                    $f[$case.Where] = & $case.Thrown
                    $source = if ($way -ceq 'stdin') { @('--stdin') } else { @('--file', (New-UBodyFile)) }
                    $argv = @('--room', $Room) + $source + @('--attempt-id', 'after-1', '--yes')
                    if ($way -ceq 'json') {
                        $r = Invoke-UJson $argv $f.Provider
                        ($mark + ' ' + $r.Exit) | Should BeExactly ($mark + ' ' + $case.Exit)
                        ($r.Json.data.stage, $r.Json.retry, [string]$r.Json.retryable) -join ' ' | Should BeExactly 'attempt never False'
                        ($mark + ' ' + $r.Json.error) | Should Not Match $retryWords
                        if ($case.Kept) { $r.Json.error | Should Match ([regex]::Escape($case.Kept)) }
                        $r.Json.error | Should Match '직접 확인'
                        ($mark + ' ' + $r.Json.next) | Should Match '직접 확인'
                        $r.Out | Should Not Match ([regex]::Escape($Room) + '|' + $UText)
                    }
                    else {
                        $s = Invoke-UScreen $argv $f.Provider
                        ($mark + ' ' + $s.Exit) | Should BeExactly ($mark + ' ' + $case.Exit)
                        ($mark + ' ' + $s.Text) | Should Not Match $retryWords
                        if ($case.Kept) { $s.Text | Should Match ([regex]::Escape($case.Kept)) }
                        $s.Text | Should Match ([regex]::Escape((Get-Msg -Key 'send.afterAttempt')))
                        @($s.Text -split "`n")[-1] | Should Match '^다음: .*직접 확인'
                        $s.Text | Should Not Match ([regex]::Escape((Get-Msg -Key 'tail.retry')) + '|' + [regex]::Escape((Get-Msg -Key 'tail.sendDryRun')))
                        if ($way -ceq 'stdin') { $s.Text | Should Not Match ([regex]::Escape($Room) + '|' + $UText) }
                    }
                    @(Get-URoomMarks $Room).Count | Should Be 1
                }
            }
        }
    }

    It 'the real paste step: when the time runs out between Ctrl+V and Enter, screen and --json never say to do it again and still say to check and empty the input box' {
        foreach ($way in 'file', 'stdin', 'json') {
            Use-TempHome {
                Set-URooms
                $script:keys = New-Object System.Collections.ArrayList
                $script:timer = [pscustomobject]@{ Elapsed = [timespan]::Zero }
                function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) & $Action }
                function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle, [scriptblock]$FinalCheck) [void]$script:keys.Add($Keys); if ($Keys -ceq 'Ctrl+V') { $script:timer.Elapsed = [timespan]::FromSeconds(26) } }
                function Start-Sleep { param([int]$Milliseconds) }
                function Test-InputRedirected { return $true }
                function Open-SendInputStream { return (New-Object IO.MemoryStream (, [System.Text.Encoding]::UTF8.GetBytes($UText))) }
                $f = New-UFake 0
                $f.Provider.PasteEnter = (Get-DefaultSendProvider).PasteEnter
                $f.Provider.NewKeyTimer = { $script:timer }
                $source = if ($way -ceq 'stdin') { @('--stdin') } else { @('--file', (New-UBodyFile)) }
                $argv = @('--room', $Room) + $source + @('--attempt-id', 'late-1', '--yes')
                $late = Get-Msg -Key 'send.enterTooLate'
                if ($way -ceq 'json') {
                    $r = Invoke-UJson $argv $f.Provider
                    $r.Exit | Should Be 2
                    @($r.Json.warnings) -ccontains $late | Should Be $true
                    $said = (@($r.Json.warnings) + @([string]$r.Json.error, [string]$r.Json.next)) -join "`n"
                }
                else {
                    $s = Invoke-UScreen $argv $f.Provider
                    $s.Exit | Should Be 2
                    $s.Text | Should Match ([regex]::Escape($late))
                    $said = $s.Text
                }
                ($way + ' ' + $said) | Should Not Match $retryWords
                $said | Should Match '직접 확인'
                $said | Should Match '입력란.*남아'
                $said | Should Match '직접 비워'
                ($script:keys -join ',') | Should BeExactly 'Ctrl+V'
                @(Get-URoomMarks $Room).Count | Should Be 1
            }
        }
    }

    It 'the next line names send resolve as a person-only step, the same on screen and in --json' {
        $line = (Get-KitErrorInfo -Key 'send.unresolvedAttempt').Next
        $line | Should Match '사람이 kakao send resolve'
        Use-TempHome {
            Set-URooms
            $f = New-UFake 0
            $f.OpenThrows = New-KitError -Key 'guard.userBusy' -ExitCode 2
            $s = Invoke-UScreen @('--room', $Room, '--file', (New-UBodyFile), '--attempt-id', 'after-2', '--yes') $f.Provider
            @($s.Text -split "`n")[-1] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @(Convert-KitCallText -Text $line))
        }
        Use-TempHome {
            Set-URooms
            $f = New-UFake 0
            $f.OpenThrows = New-KitError -Key 'guard.userBusy' -ExitCode 2
            $r = Invoke-UJson @('--room', $Room, '--file', (New-UBodyFile), '--attempt-id', 'after-3', '--yes') $f.Provider
            $r.Json.next | Should BeExactly (Convert-KitCallText -Text $line)
        }
    }

    It 'a stop before the number is saved keeps its own retry words (only the stage after the save changes)' {
        Use-TempHome {
            Set-URooms
            $f = New-UFake 0
            $f.Provider.Now = { throw (New-KitError -Key 'guard.userBusy' -ExitCode 2) }
            $s = Invoke-UScreen @('--room', $Room, '--file', (New-UBodyFile), '--attempt-id', 'before-1', '--yes') $f.Provider
            $s.Exit | Should Be 2
            $s.Text | Should Match ([regex]::Escape((Get-Msg -Key 'guard.userBusy')))
            $s.Text | Should Match ([regex]::Escape((Get-Msg -Key 'tail.retry')))
            $s.Text | Should Not Match ([regex]::Escape((Get-Msg -Key 'send.afterAttempt')))
            @(Get-URoomMarks $Room).Count | Should Be 0
        }
    }
}

Describe 'SendUnresolved: delivery probe compile failure' {
    It 'the delivery probe cannot compile: both output paths (screen and --json) keep the mark, print no TEMP guidance, and never throw' {
        # 앞선 시험이 같은 세션에서 전달 확인 형식을 이미 올려 두었으면(내릴 수 없다) 새 세션에서 이 Describe 를 다시 돌려 확인한다.
        if ('KakaoKit.StdoutProbe' -as [type]) {
            $fresh = Invoke-DescribeInFreshSession -TestFile (Join-Path $here 'SendUnresolved.Tests.ps1') -DescribeName 'SendUnresolved: delivery probe compile failure'
            (Get-FreshSessionSummary $fresh) | Should BeExactly '1 1 0 0 0 0 0'
            return
        }
        Use-IsolatedHome {
            Set-URooms
            $calls = @{ n = 0 }
            function Add-Type { if ($args -contains '-AssemblyName') { Microsoft.PowerShell.Utility\Add-Type @args } else { $calls.n++; throw (New-Object System.InvalidOperationException 'fake compile failure') } }
            $file = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'body.txt'
            [System.IO.File]::WriteAllText($file, $UText, (New-Object System.Text.UTF8Encoding($false)))
            $s = Invoke-UScreen @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') (New-UFake 0).Provider
            $s.Exit | Should Be 0
            $afterScreen = $calls.n
            ($afterScreen -ge 1) | Should Be $true
            $s.Out | Should Not Match '\bTEMP\b|\bTMP\b|프로그램 부품'
            @(Get-URoomMarks $Room).Count | Should Be 1
            # 첫 방의 표시가 남아 있으면 같은 방은 막히므로(위 시험), --json 은 다른 방으로 본다.
            $j = Invoke-UJson @('--room', $Other, '--file', $file, '--attempt-id', 'u-2', '--yes') (New-UFake 91).Provider
            $j.Exit | Should Be 0
            # --json 경로도 탐침을 스스로 시도한다(사람 화면 호출 수와 별개로 늘어나야 한다).
            ($calls.n -gt $afterScreen) | Should Be $true
            $j.Out | Should Not Match '\bTEMP\b|\bTMP\b|프로그램 부품'
            $j.Json.next | Should BeNullOrEmpty
            $j.Json.code | Should BeExactly 'ok'
            @(Get-URoomMarks $Other).Count | Should Be 1
            @(Get-URoomMarks $Room).Count | Should Be 1
            (Get-ULog) | Should Not Match 'kind=compile|stage='
        }
    }
}

Describe 'SendUnresolved: 방을 다시 연 보내기의 참고 표시(확정 아님)' {
    . ([scriptblock]::Create((@($sendAst.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq 'New-RecycleFake' })[0].Extent.Text)))

    # 가짜 내보내기 + 실제 비교 함수(Confirm-SentMessage). $After 는 "보낸 뒤 목록"의 새 끝부분 모양이다.
    function New-SeenFake([string]$After, [bool]$Popup = $true) {
        $f = New-RecycleFake -Popup $Popup
        $f.Now = $uBase
        $script:seenOld = [pscustomobject]@{ Timestamp = [datetime]'2026-11-13 08:00:00'; Sender = 'me'; Text = 'old' }
        $script:seenAfter = $After
        $f.Baseline = @($script:seenOld)
        if ($After -ceq 'verifyThrows') { $f.Provider.VerifySent = { throw 'verify failed' }; return $f }
        $f.Provider.VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline)
            $script:seenText = $text; $script:seenAt = $sentAt
            $exp = { param($r, $s)
                $new = [pscustomobject]@{ Timestamp = $script:seenAt; Sender = 'me'; Text = $script:seenText }
                $other = [pscustomobject]@{ Timestamp = $script:seenAt; Sender = 'me'; Text = 'different' }
                switch -CaseSensitive ($script:seenAfter) {
                    'one' { @($script:seenOld, $new) }
                    'zero' { @($script:seenOld) }
                    'other' { @($script:seenOld, $other) }
                    'two' { @($script:seenOld, $new, $new) }
                    'oneAndOther' { @($script:seenOld, $new, $other) }
                    'empty' { }
                    'readFails' { throw 'export failed' }
                } }
            Confirm-SentMessage -Room $room -Text $text -Since $sentAt -SelfOnly $true -Export $exp -Baseline $baseline
        }
        return $f
    }
    function Set-SeenRoom { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @((New-URoom '테스트방')) }) }
    $note = '방에 같은 새 글 1건이 보임, 확정은 아님'

    It '--json: exactly one matching new message adds one fixed field and the sentence; status, code, exit, retry and the unresolved mark stay as before' {
        Use-TempHome {
            Set-SeenRoom
            $file = New-UBodyFile
            $f = New-SeenFake 'one'
            $r = Invoke-UJson @('--room', '테스트방', '--file', $file, '--attempt-id', 'u-1', '--yes') $f.Provider
            $f.R.Opens | Should Be 2
            $r.Exit | Should Be 2
            (@($r.Json.data.PSObject.Properties.Name) -join ',') | Should BeExactly 'stage,attemptId,status,unconfirmedEvidence'
            ($r.Json.data.status + ' ' + $r.Json.data.unconfirmedEvidence) | Should BeExactly 'unknown oneMatchingNewMessage'
            ($r.Json.ok.ToString() + ' ' + $r.Json.code + ' ' + $r.Json.data.stage + ' ' + $r.Json.retry + ' ' + $r.Json.retryable + ' ' + $r.Json.needsHuman) | Should BeExactly 'False send.unknownResult attempt never False human'
            $r.Json.error.StartsWith((Get-Msg -Key 'send.unknownReopened'), [System.StringComparison]::Ordinal) | Should Be $true
            $r.Json.error.Contains($note) | Should Be $true
            $r.Json.error.Contains('성공으로 처리하지 말고') | Should Be $true
            $r.Out | Should Not Match ('테스트방|' + $UText)
            (Get-ULog) | Should Not Match ('테스트방|' + $UText)
            @(Get-URoomMarks '테스트방').Count | Should Be 1
            # 같은 방의 다음 AI 보내기는 그대로 막힌다.
            $r2 = Invoke-UJson @('--room', '테스트방', '--file', $file, '--attempt-id', 'u-2', '--yes') (New-UFake 91).Provider
            $r2.Json.code | Should BeExactly 'send.unresolvedAttempt'
            (@($r2.Json.data.PSObject.Properties.Name) -join ',') | Should BeExactly 'stage,attemptId,status'
            $r2.Out | Should Not Match 'unconfirmedEvidence'
        }
    }

    It 'screen: exactly one matching new message prints the sentence after the usual unknown guidance, exit 2' {
        Use-TempHome {
            Set-SeenRoom
            $file = New-UBodyFile
            $f = New-SeenFake 'one'
            $r = Invoke-UScreen @('--room', '테스트방', '--file', $file, '--attempt-id', 'u-1', '--yes') $f.Provider
            $r.Exit | Should Be 2
            $r.Text.Contains((Get-Msg -Key 'send.unknownReopened')) | Should Be $true
            $r.Text.Contains($note) | Should Be $true
            ($r.Text.IndexOf($note) -gt $r.Text.IndexOf((Get-Msg -Key 'send.unknownReopened'))) | Should Be $true
            $r.Text | Should Not Match $UText
            @(Get-URoomMarks '테스트방').Count | Should Be 1
        }
    }

    It 'nothing is added for zero, a different message, two, one plus another, an empty or failed read, or a failed comparison (--json and screen)' {
        foreach ($case in 'zero', 'other', 'two', 'oneAndOther', 'empty', 'readFails', 'verifyThrows') {
            foreach ($json in $true, $false) {
                Use-TempHome {
                    Set-SeenRoom
                    $file = New-UBodyFile
                    $f = New-SeenFake $case
                    $argv = @('--room', '테스트방', '--file', $file, '--attempt-id', 'u-1', '--yes')
                    if ($json) {
                        $r = Invoke-UJson $argv $f.Provider
                        (@($r.Json.data.PSObject.Properties.Name) -join ',') | Should BeExactly 'stage,attemptId,status'
                        $r.Json.error | Should BeExactly (Get-Msg -Key 'send.unknownReopened')
                    }
                    else {
                        $r = Invoke-UScreen $argv $f.Provider
                        $r.Text.Contains((Get-Msg -Key 'send.unknownReopened')) | Should Be $true
                        $r.Text.Contains('1건') | Should Be $false
                    }
                    $f.R.Opens | Should Be 2
                    $r.Exit | Should Be 2
                }
            }
        }
    }

    It 'without a reopen one matching new message is confirmed as before (no field, no sentence); an interrupted paste after a reopen adds nothing' {
        Use-TempHome {
            Set-SeenRoom
            function Test-KitStdoutDelivered { return $true }
            $file = New-UBodyFile
            $f = New-SeenFake 'one' $false
            $r = Invoke-UJson @('--room', '테스트방', '--file', $file, '--attempt-id', 'u-1', '--yes') $f.Provider
            $f.R.Opens | Should Be 1
            $r.Exit | Should Be 0
            (@($r.Json.data.PSObject.Properties.Name) -join ',') | Should BeExactly 'stage,attemptId,status'
            $r.Out | Should Not Match '1건'
        }
        Use-TempHome {
            Set-SeenRoom
            $file = New-UBodyFile
            $f = New-SeenFake 'one'
            $f.PasteThrows = $true
            $r = Invoke-UJson @('--room', '테스트방', '--file', $file, '--attempt-id', 'u-1', '--yes') $f.Provider
            $r.Exit | Should Be 2
            (@($r.Json.data.PSObject.Properties.Name) -join ',') | Should BeExactly 'stage,attemptId,status'
            $r.Out | Should Not Match '1건'
        }
    }
}

# 임시 저장 폴더(verify)를 연결 지점으로 만든다. 확인용 내보내기의 링크 검사는 진짜를 부른다(내보내기 자체는 가짜).
function New-ULinkedVerify {
    $outside = [System.IO.Path]::Combine((Split-Path -Parent $env:KAKAO_KIT_HOME), 'outside')
    [void][System.IO.Directory]::CreateDirectory($outside)
    [void][System.IO.Directory]::CreateDirectory($env:KAKAO_KIT_HOME)
    $link = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify')
    New-Item -ItemType Junction -Path $link -Value $outside | Out-Null
    return $link
}

Describe 'SendUnresolved: 임시 저장 폴더가 링크면' {
    It 'before the send: exit 3, no send key, the screen says why, and the log line has no room name or path' {
        Use-TempHome {
            Set-URooms
            $script:lkVerify = New-ULinkedVerify
            try {
                $f = New-UFake 0
                $f.Provider.ReadBaseline = { param($room) Assert-KitExportNoLink -Path $script:lkVerify; @() }
                $s = Invoke-UScreen @('--room', $Room, '--file', (New-UBodyFile), '--attempt-id', 'u-1', '--yes') $f.Provider
                $s.Exit | Should Be 3
                $s.Text.Contains([string]$script:SendAfterAttemptCauseMap['export.storeLinked']) | Should Be $true
                $s.Text.Contains($env:KAKAO_KIT_HOME) | Should Be $false
                @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' -or $_ -like 'Verify' }).Count | Should Be 0
                # 시도 번호를 저장한 뒤의 멈춤이라, 보내기 전의 다른 멈춤(기준 목록 읽기 실패 등)과 같이 미해결 표시는 남는다.
                @(Read-SendUnresolved).Count | Should Be 1
                $lines = @(Get-TestLogLines | Where-Object { $_ -match 'export\.storeLinked' })
                $lines.Count | Should Be 1
                $lines[0] | Should Match '\| warn \| send \| - \| stopped exit=3 reason=export\.storeLinked$'
                $lines[0] | Should Not Match ([regex]::Escape($Room))
                $lines[0].Contains($env:KAKAO_KIT_HOME) | Should Be $false
            }
            finally { [System.IO.Directory]::Delete($script:lkVerify) }
        }
    }

    It 'after the send: unknown (exit 2), the mark stays and the next AI send is refused with no send key' {
        Use-TempHome {
            Set-URooms
            $script:lkVerify = New-ULinkedVerify
            $script:lkVerifies = 0
            try {
                $f = New-UFake 0
                $f.Provider.VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline)
                    $script:lkVerifies++
                    Confirm-SentMessage -Room $room -Text $text -Since $sentAt -SelfOnly $true -Export { Assert-KitExportNoLink -Path $script:lkVerify; @() } -Baseline @() }
                $s = Invoke-UScreen @('--room', $Room, '--file', (New-UBodyFile), '--attempt-id', 'u-1', '--yes') $f.Provider
                $s.Exit | Should Be 2
                $script:lkVerifies | Should Be 1
                @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
                @(Read-SendUnresolved).Count | Should Be 1
                $again = Send-U 200 'u-2'
                (Get-UReason $again) | Should BeExactly 'send.unresolvedAttempt'
                @($again.F.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
                @(Read-SendUnresolved).Count | Should Be 1
            }
            finally { [System.IO.Directory]::Delete($script:lkVerify) }
        }
    }
}

# --- KK-LINK2: 보내기 기록(state)·기록(logs)이 연결(링크)이면 ---
# 보내기 기록 자리(폴더 이름이든 파일 이름이든)에 빈 바깥 폴더로 가는 정션을 만든다. 파일 심볼릭 링크는 권한이 있어야 해서 정션으로 같은 속성(ReparsePoint)을 만든다.
function New-UStoreLink([string]$Relative) {
    $outside = [System.IO.Path]::Combine((Split-Path -Parent $env:KAKAO_KIT_HOME), 'outside-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    [void][System.IO.Directory]::CreateDirectory($outside)
    $link = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, $Relative).TrimEnd('\')
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $link))
    New-Item -ItemType Junction -Path $link -Value $outside | Out-Null
    return [pscustomobject]@{ Link = $link; Outside = $outside }
}
# 연결만 지운다(재귀 삭제를 하지 않아 대상은 그대로다).
function Remove-UStoreLink($L) { if (Test-Path -LiteralPath $L.Link) { [System.IO.Directory]::Delete($L.Link) } }
function Get-UOutsideCount($L) { return @(Get-ChildItem -LiteralPath $L.Outside -Recurse -Force).Count }
$uStoreFiles = 'state\send-state.json', 'state\send-state.json.tmp', 'state\send-unresolved.json', 'state\send-unresolved.json.tmp'
$uRetryAdvice = '다시\s*(해|하세요|실행|시도|하려면)|실행해\s*주세요|실행하세요|시도해\s*주세요|시도하세요|재실행|재시도|파일을\s*지우고|지워\s*주세요|지우세요|삭제해\s*주세요|삭제하세요'

Describe 'SendUnresolved: 보내기 기록이 연결(링크)이면 (KK-LINK2)' {
    It 'each of the four state files as a link stops both callers before the send: exit 3, no room open, no key, no file written' {
        foreach ($name in $uStoreFiles) {
            foreach ($caller in 'ai', 'human') {
                Use-TempHome {
                    Set-URooms
                    $l = New-UStoreLink $name
                    try {
                        $r = Send-U 0 'u-1' -Caller $caller
                        ($name + ' ' + $caller + ' ' + (Get-UReason $r)) | Should BeExactly ($name + ' ' + $caller + ' send.storeLinked')
                        $r.Error.ExitCode | Should Be 3
                        (Get-UKeys $r.F) | Should Be 0
                        @(Get-ChildItem -LiteralPath (Join-Path $env:KAKAO_KIT_HOME 'state') -Force).Count | Should Be 1
                        (Get-UOutsideCount $l) | Should Be 0
                    }
                    finally { Remove-UStoreLink $l }
                }
            }
        }
    }

    It 'a link in place of the state folder or the data folder does not empty the protection: the same number and text are refused' {
        foreach ($place in 'state', '') {
            Use-TempHome {
                Set-URooms
                (Send-U 0 'u-1').Result.Status | Should Be 'confirmed'
                $real = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, $place).TrimEnd('\')
                [System.IO.Directory]::Move($real, $real + '-kept')
                $l = New-UStoreLink $place
                try {
                    if ($place -eq '') { Copy-Item -LiteralPath (Join-Path ($real + '-kept') 'config.json') -Destination $l.Outside }
                    $before = Get-UOutsideCount $l
                    $r = Send-U 15 'u-1'
                    ($place + ' ' + (Get-UReason $r)) | Should BeExactly ($place + ' send.storeLinked')
                    (Get-UKeys $r.F) | Should Be 0
                    (Get-UOutsideCount $l) | Should Be $before
                }
                finally { Remove-UStoreLink $l }
            }
        }
    }

    It 'the AI preview checks all four files, the same as a real send' {
        foreach ($name in $uStoreFiles) {
            Use-TempHome {
                Set-URooms
                $l = New-UStoreLink $name
                try {
                    $f = New-UFake 0
                    $e = Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room $Room -Text $UText -DryRun -Provider $f.Provider }
                    ($name + ' ' + [string]$e.Data['kitReason']) | Should BeExactly ($name + ' send.storeLinked')
                    $e.ExitCode | Should Be 3
                    (Get-UKeys $f) | Should Be 0
                }
                finally { Remove-UStoreLink $l }
            }
        }
    }

    It 'a lookup that fails blocks as unverified, while folders and files that do not exist yet are allowed' {
        Use-TempHome {
            Set-URooms
            function Get-KitPathLinkState { return 'unknown' }
            $r = Send-U 0 'u-1'
            (Get-UReason $r) | Should BeExactly 'send.storeUnverified'
            $r.Error.ExitCode | Should Be 3
            (Get-UKeys $r.F) | Should Be 0
            Test-Path -LiteralPath (Join-Path $env:KAKAO_KIT_HOME 'state') | Should Be $false
        }
        Use-TempHome {
            $missing = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'state', 'send-state.json')
            Get-KitStoreLinkState -Path $missing | Should BeExactly 'none'
            Get-KitStoreLinkState -Path $missing -Attributes { param($p) throw (New-Object System.UnauthorizedAccessException) } | Should BeExactly 'unknown'
            Get-KitStoreLinkState -Path $missing -Attributes { param($p) throw (New-Object System.IO.IOException) } | Should BeExactly 'unknown'
            Get-KitStoreLinkState -Path $missing -Attributes { param($p) throw (New-Object System.IO.FileNotFoundException) } | Should BeExactly 'none'
            Get-KitStoreLinkState -Path $missing -Attributes { param($p) throw (New-Object System.IO.DirectoryNotFoundException) } | Should BeExactly 'none'
        }
    }

    It 'only a drive-letter path on a real disk volume is judged: network, device, relative and alias drives are unknown and nothing is asked' {
        $script:uAsked = 0
        $attr = { param($p) $script:uAsked++; [System.IO.FileAttributes]::Directory }
        foreach ($path in '\\server\share\kit\state', '\\?\C:\kit', 'kit\state', 'C:kit', 'HKCU:\kit', '') {
            ($path + ' ' + (Get-KitStoreLinkState -Path $path -Attributes $attr)) | Should BeExactly ($path + ' unknown')
        }
        $script:uAsked | Should Be 0
        # 이 시험 프로세스는 HomeCheck.ps1 을 불러오지 않았다: 드라이브 확인은 Paths.ps1 만으로 된다(없는 드라이브는 확인할 수 없음).
        $absent = @('Q', 'R', 'S', 'U', 'V', 'W', 'Y', 'Z' | Where-Object { -not (Test-Path -LiteralPath ($_ + ':\')) })[0]
        Get-KitStoreLinkState -Path ($absent + ':\kit') -Attributes $attr | Should BeExactly 'unknown'
        $script:uAsked | Should Be 0
        Get-KitStoreLinkState -Path $kitRoot | Should BeExactly 'none'
        . (Join-Path $kitLibDir 'HomeCheck.ps1')
        foreach ($target in '\??\C:\linked\inner', '\Device\LanmanRedirector\;X:0\server\share') {
            $script:uTarget = $target
            function Get-HomeDriveTarget { param($Drive) return $script:uTarget }
            Get-KitStoreLinkState -Path ($absent + ':\kit') -Attributes $attr | Should BeExactly 'unknown'
        }
        $script:uAsked | Should Be 0
        function Get-HomeDriveTarget { param($Drive) return '\Device\HarddiskVolume9' }
        Get-KitStoreLinkState -Path ($absent + ':\kit') -Attributes $attr | Should BeExactly 'none'
        $script:uAsked | Should Be 1
    }

    It 'a data folder that is not a full drive path is refused before the send even when two places hold the same relative name: no key, both kept' {
        Use-TempHome {
            function Test-KitStdoutDelivered { return $true }
            Set-URooms
            $base = Split-Path -Parent $env:KAKAO_KIT_HOME
            $config = Join-Path $env:KAKAO_KIT_HOME 'config.json'
            $file = New-UBodyFile
            # A(프로세스 작업 폴더)에는 미해결 시도가 남은 기록, B(PowerShell 현재 위치)에는 빈 기록. 둘 다 같은 상대 이름 'rel'.
            $a = Join-Path $base 'a'
            $b = Join-Path $base 'b'
            foreach ($place in $a, $b) {
                [void][System.IO.Directory]::CreateDirectory((Join-Path $place 'rel\state'))
                Copy-Item -LiteralPath $config -Destination (Join-Path $place 'rel\config.json')
            }
            $env:KAKAO_KIT_HOME = Join-Path $a 'rel'
            [void](Add-UMark 'kept' $Room)
            Save-SendState -LastAttemptUtc $uBase -Entries @([pscustomobject]@{ Id = 'kept'; Key = $null; At = $null })
            $all = { @(Get-ChildItem -LiteralPath $a, $b -Recurse -Force | ForEach-Object { $_.FullName + '=' + $(if ($_.PSIsContainer) { 'dir' } else { [System.IO.File]::ReadAllText($_.FullName) }) }) -join "`n" }
            $before = & $all
            $oldCurrent = [Environment]::CurrentDirectory
            $drive = $base.Substring(0, 2)
            New-PSDrive -Name 'uKitHome' -PSProvider FileSystem -Root $b | Out-Null
            Push-Location -LiteralPath $b
            try {
                [Environment]::CurrentDirectory = $a
                foreach ($value in 'rel', '.\rel', ($drive + 'rel'), ($b.Substring(2) + '\rel'), 'uKitHome:\rel') {
                    $env:KAKAO_KIT_HOME = $value
                    foreach ($words in @('--dry-run'), @('--yes', '--attempt-id', 'u-1')) {
                        $r = Invoke-UJson (@('--room', $Room, '--file', $file) + $words) (New-UFake 600).Provider
                        ($value + ' ' + $r.Exit + ' ' + $r.Json.code + ' ' + $r.Json.data.stage) | Should BeExactly ($value + ' 3 send.storeUnverified beforeAttempt')
                    }
                    foreach ($caller in 'ai', 'human') {
                        $sent = Send-U 600 'u-2' -Caller $caller
                        ($value + ' ' + $caller + ' ' + (Get-UReason $sent)) | Should BeExactly ($value + ' ' + $caller + ' send.storeUnverified')
                        $sent.Error.ExitCode | Should Be 3
                        (Get-UKeys $sent.F) | Should Be 0
                        $f = New-UFake 600
                        $e = Get-ThrownError { Send-KakaoMessage -Caller $caller -Room $Room -Text $UText -DryRun -Provider $f.Provider }
                        ($value + ' ' + $caller + ' ' + [string]$e.Data['kitReason']) | Should BeExactly ($value + ' ' + $caller + ' send.storeUnverified')
                        (Get-UKeys $f) | Should Be 0
                    }
                    # send resolve 가 쓰는 읽기 함수와, 기록을 읽고 쓰는 함수(--human 명령은 실행하지 않는다).
                    foreach ($run in { Get-SendRoomMarks (Get-SendRoomKey -Room $Room) }, { Read-SendState }, { Save-SendUnresolved -Entries @() }) {
                        $e = Get-ThrownError $run
                        ($value + ' ' + [string]$e.Data['kitReason']) | Should BeExactly ($value + ' send.storeUnverified')
                    }
                    (& $all) | Should BeExactly $before
                }
                (Get-Msg -Key 'send.storeUnverified') | Should Match 'KAKAO_KIT_HOME .*드라이브 문자로 시작하는 전체 경로'
            }
            finally { Pop-Location; [Environment]::CurrentDirectory = $oldCurrent; Remove-PSDrive -Name 'uKitHome' }
        }
    }

    It 'each read and save re-checks its own two files and keeps the new key, including what resolve reads (no --human run)' {
        foreach ($case in @(
                @{ Name = 'state\send-state.json'; Run = { Read-SendState } },
                @{ Name = 'state\send-state.json.tmp'; Run = { Read-SendState } },
                @{ Name = 'state\send-state.json'; Run = { Save-SendState -LastAttemptUtc $uBase -Entries @([pscustomobject]@{ Id = 'x'; Key = $null; At = $null }) } },
                @{ Name = 'state\send-state.json.tmp'; Run = { Save-SendState -LastAttemptUtc $uBase -Entries @([pscustomobject]@{ Id = 'x'; Key = $null; At = $null }) } },
                @{ Name = 'state\send-unresolved.json'; Run = { Save-SendUnresolved -Entries @() } },
                @{ Name = 'state\send-unresolved.json.tmp'; Run = { Save-SendUnresolved -Entries @() } },
                @{ Name = 'state\send-unresolved.json'; Run = { Get-SendRoomMarks (Get-SendRoomKey -Room $Room) } },
                @{ Name = 'state\send-unresolved.json.tmp'; Run = { Get-SendRoomMarks (Get-SendRoomKey -Room $Room) } })) {
            Use-TempHome {
                Set-URooms
                $l = New-UStoreLink $case.Name
                try {
                    $e = Get-ThrownError $case.Run
                    ($case.Name + ' ' + [string]$e.Data['kitReason']) | Should BeExactly ($case.Name + ' send.storeLinked')
                    $e.ExitCode | Should Be 3
                    (Get-ULog) | Should Not Match 'failed area='
                    (Get-UOutsideCount $l) | Should Be 0
                }
                finally { Remove-UStoreLink $l }
            }
        }
    }

    It 'the screen and JSON name the link and never advise a retry or deleting a file, before and after the attempt is recorded' {
        foreach ($when in 'before', 'after') {
            foreach ($mode in 'screen', 'json') {
                Use-TempHome {
                    Set-URooms
                    $file = New-UBodyFile
                    $f = New-UFake 0
                    $script:uLink = $null
                    if ($when -eq 'before') { $script:uLink = New-UStoreLink 'state\send-state.json' }
                    else { $f.OnBaseline = { $script:uLink = New-UStoreLink 'state\send-state.json.tmp' } }
                    try {
                        $argv = @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes')
                        if ($mode -eq 'json') {
                            $r = Invoke-UJson $argv $f.Provider
                            $r.Json.code | Should BeExactly 'send.storeLinked'
                            $r.Json.retry | Should BeExactly 'never'
                            $r.Json.data.stage | Should BeExactly $(if ($when -eq 'before') { 'beforeAttempt' } else { 'attempt' })
                            $text = [string]$r.Json.error
                            $r.Out.Contains('outside-') | Should Be $false
                        }
                        else {
                            $r = Invoke-UScreen $argv $f.Provider
                            $text = $r.Text
                        }
                        $r.Exit | Should Be 3
                        $text.Contains((Get-Msg -Key 'send.storeLinked')) | Should Be $true
                        ($text -replace '다시\s*(보내지\s*마세요|실행하지\s*말고)', '') | Should Not Match $uRetryAdvice
                        @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
                        @(Get-ChildItem -LiteralPath $script:uLink.Outside -Force).Count | Should Be 0
                    }
                    finally { if ($script:uLink) { Remove-UStoreLink $script:uLink } }
                }
            }
        }
    }

    It 'a link that appears after Enter does not turn a confirmed send into a failure, and a mark that cannot be removed stays' {
        foreach ($name in 'state\send-state.json.tmp', 'state\send-unresolved.json.tmp') {
            Use-TempHome {
                Set-URooms
                function Test-KitStdoutDelivered { return $true }
                $file = New-UBodyFile
                $f = New-UFake 0
                $script:uLink = $null
                $script:uName = $name
                $realPaste = $f.Provider.PasteEnter
                $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) & $realPaste $hwnd $text $title $progress; $script:uLink = New-UStoreLink $script:uName }
                try {
                    $r = Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') $f.Provider
                    $r.Exit | Should Be 0
                    $r.Json.ok | Should Be $true
                    $r.Json.data.status | Should BeExactly 'confirmed'
                    $r.Json.retry | Should BeExactly 'never'
                    (Get-UOutsideCount $script:uLink) | Should Be 0
                    if ($name -like '*unresolved*') {
                        (Get-ULog) | Should Match 'unresolvedClearSkipped id=u-1'
                        Remove-UStoreLink $script:uLink
                        @(Get-URoomMarks $Room).Count | Should Be 1
                    }
                    else {
                        (Get-ULog) | Should Match 'repeatTimeNotUpdated id=u-1'
                        @(Get-URoomMarks $Room).Count | Should Be 0
                    }
                }
                finally { if ($script:uLink) { Remove-UStoreLink $script:uLink } }
            }
        }
    }

    It 'with a linked logs folder a confirmed send stays one success line: only the usual log warning, nothing written in the target' {
        Use-TempHome {
            Set-URooms
            function Test-KitStdoutDelivered { return $true }
            $file = New-UBodyFile
            $l = New-UStoreLink 'logs'
            try {
                $f = New-UFake 0
                $r = Invoke-UJson @('--room', $Room, '--file', $file, '--attempt-id', 'u-1', '--yes') $f.Provider
                $r.Exit | Should Be 0
                @($r.Out -split "`n").Count | Should Be 1
                $r.Json.ok | Should Be $true
                $r.Json.code | Should BeExactly 'ok'
                (@($r.Json.data.PSObject.Properties.Name) -join ',') | Should BeExactly 'stage,attemptId,status'
                (@($r.Json.warnings) -join '|') | Should BeExactly (Get-Msg -Key 'warn.logFailed')
                (Get-UOutsideCount $l) | Should Be 0
            }
            finally { Remove-UStoreLink $l }
        }
    }
}
