# 오류 코드 표(src\lib\ErrorCodes.ps1)와 종료 코드·JSON 봉투·판정 순서 계약(K-075 PR 03). 임시 데이터 폴더(KAKAO_KIT_HOME)만 쓴다.
# 카카오톡·실제 사용자 폴더·PATH 에 닿지 않는다: 새 프로세스로 돌리는 명령은 동의 확인과 안내 단계에서 멈추거나 읽기만 하는 것뿐이다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'Config', 'Log', 'Consent')
. (Join-Path $here '_Load.ps1')

$script:SrcFiles = @(Get-ChildItem -LiteralPath (Join-Path $kitRoot 'src') -Recurse -Filter '*.ps1' | Where-Object { $_.Name -ne 'ErrorCodes.ps1' })
$script:SrcText = @{}
foreach ($f in $script:SrcFiles) { $script:SrcText[$f.Name] = [System.IO.File]::ReadAllText($f.FullName, (New-Object System.Text.UTF8Encoding($false))) }

# 소스에서 멈춤 키와 그 종료 코드를 줄 단위로 훑는다(키와 -ExitCode 는 같은 줄에 있다).
function Get-SourceKeyScan {
    $found = @()
    foreach ($name in $script:SrcText.Keys) {
        $n = 0
        foreach ($line in $script:SrcText[$name].Split("`n")) {
            $n++
            if ($line.TrimStart().StartsWith('#')) { continue }
            $m = [regex]::Match($line, "New-KitError\s+-Key\s+'([A-Za-z0-9_.]+)'")
            if ($m.Success) {
                $e = [regex]::Match($line, '-ExitCode\s+([0-9]+)')
                $found += [pscustomobject]@{ Key = $m.Groups[1].Value; Exit = $(if ($e.Success) { [int]$e.Groups[1].Value } else { 1 }); Kind = 'kit'; Where = "$name`:$n" }
            }
            $m = [regex]::Match($line, "New-GuardError\s+-Key\s+'([A-Za-z0-9_.]+)'")
            if ($m.Success) { $found += [pscustomobject]@{ Key = $m.Groups[1].Value; Exit = 2; Kind = 'guard'; Where = "$name`:$n" } }
            $m = [regex]::Match($line, "New-ClipboardError\s+-Key\s+'([A-Za-z0-9_.]+)'")
            if ($m.Success) { $found += [pscustomobject]@{ Key = $m.Groups[1].Value; Exit = 3; Kind = 'clip'; Where = "$name`:$n" } }
            $m = [regex]::Match($line, "Write-KitFailure\s+-Key\s+'([A-Za-z0-9_.]+)'")
            if ($m.Success) { $found += [pscustomobject]@{ Key = $m.Groups[1].Value; Exit = -1; Kind = 'router'; Where = "$name`:$n" } }
        }
    }
    # 손쉽게 찾기 어려운 두 곳: 표(GuardStatusKeys)의 값들은 모두 보호 장치 멈춤(종료 2)이다.
    foreach ($m in [regex]::Matches($script:SrcText['Guard.ps1'], "=\s+'(guard\.[A-Za-z0-9_.]+)'")) {
        $found += [pscustomobject]@{ Key = $m.Groups[1].Value; Exit = 2; Kind = 'guardStatus'; Where = 'Guard.ps1' }
    }
    return $found
}

# 코드와 같은 규칙으로 새 프로세스를 돌린다(표준 입력은 닫아 둔다 = 키보드 없는 호출 = AI).
function Invoke-RealCli {
    param([string[]]$CliArgs)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $kitRoot 'src\kakao.ps1') + '" ' + ($CliArgs -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        $proc.StandardInput.Close()
        $stderr = $proc.StandardError.ReadToEndAsync()
        $out = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()
        return @{ Exit = $proc.ExitCode; Out = $out.Trim(); Err = $stderr.Result }
    }
    finally { $proc.Dispose() }
}

# 데이터 폴더의 파일·폴더 목록과 파일 해시(없으면 'absent'). 앞뒤가 같으면 아무것도 만들거나 바꾸지 않은 것이다.
function Get-HomeSnapshot {
    $h = $env:KAKAO_KIT_HOME
    if (-not (Test-Path -LiteralPath $h)) { return 'absent' }
    $items = @(Get-ChildItem -LiteralPath $h -Recurse -Force | Sort-Object FullName | ForEach-Object {
            $rel = $_.FullName.Substring($h.Length)
            if ($_.PSIsContainer) { $rel + '|dir' } else { $rel + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        })
    return ('present:' + ($items -join ';'))
}

# 동의가 있는 임시 폴더를 만든다(Set-TestConsent 는 폴더와 설정 파일만 만든다).
function Use-ConsentedHome([scriptblock]$Inner) {
    Use-TempHome { Set-TestConsent; & $Inner }
}

function Read-OneJson($Result) {
    $null = & { $Result.Out | Should Match '\A\{[^\r\n]+\}\z' }
    return ($Result.Out | ConvertFrom-Json)
}

$script:EnvelopeOrder = 'schemaVersion,ok,exitCode,code,data,error,next,needsHuman,retry,retryable,warnings'
# 보낼 시도 번호를 저장하기 전에 거절되는 키만 same 이다(원인을 없앤 뒤 같은 명령을 다시 해도 같은 글이 두 번 나가지 않는다).
# guard.locked 는 명령 시작에서 아무것도 입력하기 전에 막힌 것이고, focus.required 는 열기·내보내기 전용이다(보내기는 send.focusRequired: never).
$script:SameKeys = @('error.consentRequired', 'error.roomNotFound', 'error.sendLocked', 'focus.required', 'guard.locked', 'room.notAllowed', 'send.confirmRequired', 'send.draftUnknown', 'send.lockNotHeld', 'send.notReady', 'send.tooSoon')

Describe 'ErrorCodes: 표 모양' {
    It 'every row has a unique key that exists in the Korean messages, a dotted code, an exit 1 to 8, retry same or never and a known needsHuman' {
        $keys = @{}
        foreach ($row in $script:KitErrorRows) {
            $p = $row.Split('|')
            $p.Count | Should Be 6
            $keys.ContainsKey($p[0]) | Should Be $false
            $keys[$p[0]] = $true
            ($script:KitMessages.ContainsKey($p[0])) | Should Be $true
            $p[1] | Should Match '\A[a-z][A-Za-z]*(\.[A-Za-z]+)+\z'
            [int]$p[2] | Should BeGreaterThan 0
            [int]$p[2] | Should BeLessThan 9
            $p[3] | Should Match '\A(same|never)\z'
            $p[4] | Should Match '\A(-|consent|human|focusKakao|approval)\z'
            $p[5] | Should Not Match '[\\/:;"<>|]{2,}'
        }
        $keys.Count | Should BeGreaterThan 90
        $script:KitErrorTable.Count | Should Be $keys.Count
    }

    It 'the exit code names cover 0 to 8, and exit 8 is only the non-interactive focus stop: two rows, two files, nothing reserved' {
        ($script:KitExitCodeNames.Keys | Sort-Object) -join ',' | Should Be '0,1,2,3,4,5,6,7,8'
        (@($script:KitErrorTable.Values | Where-Object { $_.Exit -eq 8 } | ForEach-Object { $_.Key } | Sort-Object) -join ',') | Should BeExactly 'focus.required,send.focusRequired'
        @($script:KitReservedExitCodes).Count | Should Be 0
        (@($script:SrcText.Keys | Where-Object { $script:SrcText[$_] -match 'ExitCode\s+8\b' } | Sort-Object) -join ',') | Should BeExactly 'Foreground.ps1,Send.ps1'
    }

    It 'the focus rows need the KakaoTalk window: open and export may rerun the same command, a send stop is never and says check by hand' {
        $open = Get-KitErrorInfo -Key 'focus.required'
        $open.Code | Should BeExactly 'focus.required'
        $open.Human | Should BeExactly 'focusKakao'
        $open.Retry | Should BeExactly 'same'
        (Get-KitNextLine -Key 'focus.required' -Message '') | Should BeExactly '다음: 카카오톡 창을 한 번 클릭한 뒤 같은 명령을 다시 실행'
        $send = Get-KitErrorInfo -Key 'send.focusRequired'
        $send.Code | Should BeExactly 'focus.required'
        $send.Human | Should BeExactly 'focusKakao'
        $send.Retry | Should BeExactly 'never'
        $send.Next | Should BeExactly '카카오톡에서 직접 확인'
        (Get-KitErrorInfo -Key 'focus.required' -AfterAttempt).Retry | Should BeExactly 'never'
    }

    It 'a key that is not in the table has no info, and an unclassified key is never retryable' {
        (Get-KitErrorInfo -Key 'no.such.key') | Should Be $null
        (Get-KitErrorInfo -Key '') | Should Be $null
        (Get-KitErrorInfo -Key $null) | Should Be $null
        (Get-KitErrorInfo -Key 'error.consentRequired').Exit | Should Be 5
        (Get-KitErrorInfo -Key 'room.notAllowed').Exit | Should Be 6
        (Get-KitErrorInfo -Key 'error.humanOnly').Exit | Should Be 7
    }
}

Describe 'ErrorCodes: 소스 훑기 (표와 코드가 어긋나지 않는다)' {
    It 'every New-KitError key is in the table with the same exit code the call site gives (default 1)' {
        $scan = @(Get-SourceKeyScan | Where-Object { $_.Kind -eq 'kit' })
        $scan.Count | Should BeGreaterThan 100
        foreach ($s in $scan) {
            $info = Get-KitErrorInfo -Key $s.Key
            if ($null -eq $info) { throw ('table is missing ' + $s.Key + ' at ' + $s.Where) }
            if ($info.Exit -ne $s.Exit) { throw ('exit mismatch for ' + $s.Key + ' at ' + $s.Where + ': code ' + $s.Exit + ' table ' + $info.Exit) }
        }
    }

    It 'every guard key is exit 2 and every clipboard key is exit 3 in the table' {
        $scan = @(Get-SourceKeyScan | Where-Object { $_.Kind -in 'guard', 'guardStatus', 'clip' })
        $scan.Count | Should BeGreaterThan 20
        foreach ($s in $scan) {
            $info = Get-KitErrorInfo -Key $s.Key
            if ($null -eq $info) { throw ('table is missing ' + $s.Key + ' at ' + $s.Where) }
            if ($info.Exit -ne $s.Exit) { throw ('exit mismatch for ' + $s.Key + ': code ' + $s.Exit + ' table ' + $info.Exit) }
        }
        # 보호 장치 표의 모든 멈춤은 종료 2, 클립보드는 3 이다(예외 클래스가 정한다).
        [KakaoGuardException]::new('x').ExitCode | Should Be 2
        [KakaoClipboardException]::new('x').ExitCode | Should Be 3
    }

    It 'every key the router reports through Write-KitFailure is in the table, and the keys picked at run time are too' {
        $scan = @(Get-SourceKeyScan | Where-Object { $_.Kind -eq 'router' })
        $scan.Count | Should BeGreaterThan 8
        foreach ($s in $scan) { (Get-KitErrorInfo -Key $s.Key) | Should Not Be $null }
        foreach ($k in 'path.add.changed', 'path.remove.changed', 'path.partial', 'path.failed') {
            (Get-KitErrorInfo -Key $k).Exit | Should Be 3
            $script:SrcText['PathRegistry.ps1'].Contains("'" + $k + "'") | Should Be $true
        }
        # 라우터가 예외 없이 돌려주는 종료 코드는 표의 값과 같다(오류 키별로 하나씩).
        # 명령 없이 `kakao` 만 부르는 것은 오류가 아니라 입문 안내(종료 0)라 표에 행이 없다. 모르는 도움말 주제·하위 명령은 사용법 오류 1 이다.
        (Get-KitErrorInfo -Key 'error.noCommand') | Should Be $null
        (Get-KitErrorInfo -Key 'help.unknownTopic').Exit | Should Be 1
        (Get-KitErrorInfo -Key 'help.unknownSub').Exit | Should Be 1
        (Get-KitErrorInfo -Key 'help.extraArgs').Exit | Should Be 1
        (Get-KitErrorInfo -Key 'error.unknownCommand').Exit | Should Be 1
        (Get-KitErrorInfo -Key 'export.pathNotAscii').Exit | Should Be 3
        (Get-KitErrorInfo -Key 'error.humanNeedsConsole').Exit | Should Be 7
    }

    # 실행 중에 고르는 키(변수·목록·switch)와, 문구를 보여 준 바로 뒤 0 이 아닌 값을 돌려주는 곳도 모두 표에 있어야 한다.
    # 멈춤이 아닌 안내 문구(help·update·미리보기·확인됨·덮은 방 안내)는 빼고 훑는다.
    It 'every message key picked at run time (a $key or $reason variable, a key list, a switch that picks a key, a message shown right before a non-zero return) is in the table too' {
        $found = @{}
        foreach ($name in $script:SrcText.Keys) {
            $lines = $script:SrcText[$name].Split("`n")
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $line = $lines[$i]
                if ($line.TrimStart().StartsWith('#')) { continue }
                $chunk = $null
                if ($line -match '\$(key|reason)\s*=' -or $line -match '\$(key|reason)\s+-c?in\s') {
                    $chunk = $line
                    if ($line -match '=\s*switch\b') { $chunk = ($lines[$i..([Math]::Min($i + 6, $lines.Count - 1))] -join "`n") }
                }
                elseif ($line -match "Write-Host\s+\(Get-Msg\s+-Key\s+'[A-Za-z0-9_.]+'") {
                    $near = ($lines[$i..([Math]::Min($i + 2, $lines.Count - 1))] -join "`n")
                    if ($near -match 'return\s+[1-9]') { $chunk = $line }
                }
                elseif ($line -match "Write-KitNextHint\s+-Key\s+'[A-Za-z0-9_.]+'" -or $line -match '\$message\s*=\s*Get-Msg\s+-Key\s+') { $chunk = $line }
                if ($null -eq $chunk) { continue }
                foreach ($m in [regex]::Matches($chunk, "'([a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9]+)+)'")) {
                    $k = $m.Groups[1].Value
                    if (-not $script:KitMessages.ContainsKey($k)) { continue }
                    if ($k -match '\A(help|update)\.' -or $k -in 'send.preview', 'send.confirmed', 'room.hint.covered') { continue }
                    $found[$k] = ($name + ':' + ($i + 1))
                }
            }
        }
        $found.Count | Should BeGreaterThan 30
        $missing = @($found.Keys | Where-Object { $null -eq (Get-KitErrorInfo -Key $_) } | ForEach-Object { $_ + ' at ' + $found[$_] } | Sort-Object)
        ($missing -join ', ') | Should BeNullOrEmpty
        # 이 훑기가 실제로 동적 키를 잡는지 몇 개를 본다(메뉴·path·제거가 고르는 키).
        foreach ($k in 'uninstall.failed', 'uninstall.runFailed', 'menu.failed', 'path.add.cancelled', 'path.remove.cancelled', 'uninstall.cancelled', 'send.unknownResult') { $found.ContainsKey($k) | Should Be $true }
        # 실행 때 고르는 키 16개(재작업에서 표에 더한 줄)는 훑기로 모두 잡혀야 한다(하나라도 빠지면 훑기가 못 보는 동적 키가 있다는 뜻).
        foreach ($k in 'consent.argInvalid', 'consent.declined', 'menu.cancelled', 'path.add.cancelled', 'path.remove.cancelled', 'path.state.stale', 'uninstall.cancelled', 'menu.noExport', 'menu.error', 'menu.failed', 'uninstall.failed', 'uninstall.runFailed', 'uninstall.restored', 'uninstall.changed', 'uninstall.partial', 'uninstall.leftover', 'send.unknownResult') {
            if (-not $found.ContainsKey($k)) { throw ('the run-time key scan does not see: ' + $k) }
        }
    }

    It 'every table key is used somewhere in the source (no dead rows) and every source stop key has a message' {
        foreach ($k in $script:KitErrorTable.Keys) {
            $hit = @($script:SrcText.Keys | Where-Object { $script:SrcText[$_].Contains("'" + $k + "'") })
            if ($hit.Count -eq 0) { throw ('dead table row: ' + $k) }
        }
        foreach ($s in (Get-SourceKeyScan)) { ($script:KitMessages.ContainsKey($s.Key)) | Should Be $true }
    }
}

Describe 'ErrorCodes: retry 와 next 규칙' {
    It 'retry is same only for the rejections that happen before the attempt number is saved' {
        $same = @($script:KitErrorTable.Values | Where-Object { $_.Retry -ceq 'same' } | ForEach-Object { $_.Key } | Sort-Object)
        ($same -join ',') | Should BeExactly (($script:SameKeys | Sort-Object) -join ',')
        # 번호를 저장한 뒤의 보내기 결과와 보호 장치 멈춤은 모두 never 다.
        foreach ($k in 'send.alreadyOpen', 'send.draftFound', 'send.draftNotConfirmed', 'send.draftRecheck', 'send.baselineFailed', 'send.noInputFocus', 'send.keyTooLate', 'send.enterTooLate', 'send.stateUnusable', 'send.attemptRepeated', 'send.sameTextRecent', 'send.callerRequired', 'send.attemptInvalid', 'send.textInvalid') {
            (Get-KitErrorInfo -Key $k).Retry | Should BeExactly 'never'
        }
        foreach ($row in $script:KitErrorTable.Values) {
            # 실행 잠금(guard.locked)만 예외다: 다른 kakao 작업이 도는 중이라 아무것도 하지 않고 끝난 것이다.
            if (($row.Key -like 'guard.*' -and $row.Key -cne 'guard.locked') -or $row.Key -like 'clip.*') { $row.Retry | Should BeExactly 'never' }
            if ($row.Exit -in 2, 3, 4 -and $row.Key -notin $script:SameKeys) { $row.Retry | Should BeExactly 'never' }
        }
    }

    It 'a row that needs a human is never retryable, and unknown or unsafe families are never retryable:true' {
        foreach ($row in $script:KitErrorTable.Values) {
            $retryable = ($row.Retry -ceq 'same' -and $null -eq $row.Human)
            if ($null -ne $row.Human) { $retryable | Should Be $false }
            if ($row.Exit -in 5, 7) { ($null -ne $row.Human) | Should Be $true }
        }
        $retryableKeys = @($script:KitErrorTable.Values | Where-Object { $_.Retry -ceq 'same' -and $null -eq $_.Human } | ForEach-Object { $_.Key } | Sort-Object)
        ($retryableKeys -join ',') | Should BeExactly 'error.roomNotFound,guard.locked,send.lockNotHeld,send.tooSoon'
    }

    It 'next is one short line that never holds a send command, --yes, an attempt option, a path or a room name' {
        foreach ($row in $script:KitErrorTable.Values) {
            if ($null -eq $row.Next) { continue }
            # 예외는 하나(계획 §2-6): 미해결 표시 거절은 방을 확인한 사람이 칠 해제 명령을 함께 알려 준다. 보내는 명령이 아니고, 글자 전체를 고정해 본다.
            if ($row.Next -ceq $script:KitErrorTable['send.unresolvedAttempt'].Next) {
                $row.Next | Should BeExactly '카카오톡에서 그 방을 직접 확인한 뒤 사람이 kakao send resolve --room <방 이름> --human'
                continue
            }
            # 비대화 포커스 멈춤(열기·내보내기)은 고정 한 줄이다(계획 §2-6). 글자 전체를 고정해 본다.
            if ($row.Key -ceq 'focus.required') { $row.Next | Should BeExactly '카카오톡 창을 한 번 클릭한 뒤 같은 명령을 다시 실행'; continue }
            # 다음 안내는 "kakao 명령" 한 줄이거나, 사람이 카카오톡에서 직접 확인하라는 고정 한 줄이다(보낸 결과를 모를 때).
            if ($row.Next -cne '카카오톡에서 직접 확인') { $row.Next | Should Match '\Akakao [a-z]' }
            $row.Next | Should Not Match '[\r\n]'
            $row.Next | Should Not Match 'kakao send|--yes|-AttemptId|--attempt|[A-Za-z]:\\|K26_'
            $row.Next.Length | Should BeLessThan 80
        }
        foreach ($row in $script:KitErrorTable.Values) { $row.Next -ne 'kakao send' | Should Be $true }
    }
}

Describe 'ErrorCodes: 모든 멈춤에는 다음 명령이나 면제 이유가 있다' {
    It 'every table row has a next or a written reason in the exemption list, never both, and the list has no stale key (both ways, all rows)' {
        $noNext = @($script:KitErrorTable.Values | Where-Object { [string]::IsNullOrEmpty($_.Next) } | ForEach-Object { $_.Key } | Sort-Object)
        $exempt = @($script:KitNoNextReasons.Keys | Sort-Object)
        (@($noNext | Where-Object { $exempt -cnotcontains $_ }) -join ',') | Should BeExactly ''
        (@($exempt | Where-Object { $noNext -cnotcontains $_ }) -join ',') | Should BeExactly ''
        $noNext.Count | Should Be $exempt.Count
        foreach ($k in $exempt) { [string]::IsNullOrWhiteSpace($script:KitNoNextReasons[$k]) | Should Be $false }
        # 경로 거절은 면제가 아니라 home check 로 이어진다.
        (Get-KitErrorInfo -Key 'export.pathNotAscii').Next | Should BeExactly 'kakao home check'
    }

    It 'every send stop adds the dry-run and test-room note, except the rows that only say to check by hand and the resolve rows' {
        $note = Get-Msg -Key 'tail.sendDryRun'
        $note | Should Match '--dry-run'
        $note | Should Match '테스트방에서만'
        $skip = 'send.unknownResult', 'send.unknownReopened', 'send.attemptRepeated', 'send.sameTextRecent', 'send.enterTooLate', 'send.focusRequired', 'send.unresolvedAttempt', 'send.resolveArgInvalid', 'send.resolve.canceled', 'send.resolve.changed'
        $seen = 0
        foreach ($row in $script:KitErrorTable.Values) {
            if (-not ($row.Key -like 'send.*' -or $row.Key -ceq 'error.sendLocked')) { continue }
            $has = @(Get-KitTailKeys -Key $row.Key) -ccontains 'tail.sendDryRun'
            if ($has -eq ($skip -ccontains $row.Key)) { throw ('dry-run note rule broken for ' + $row.Key) }
            $seen++
        }
        $seen | Should BeGreaterThan 20
        @(Get-KitTailKeys -Key 'open.argInvalid').Count | Should Be 0
    }

    It 'a permission stop explains the four permission words and a guard stop says how to try again (not after input may have gone out)' {
        $words = Get-Msg -Key 'tail.permission'
        foreach ($w in 'aiRead', 'aiSend', 'canSend', 'noDraft', 'kakao rooms set') { $words.Contains($w) | Should Be $true }
        foreach ($k in 'room.notAllowed', 'export.notAllowed', 'error.permissionInvalid') { (@(Get-KitTailKeys -Key $k) -ccontains 'tail.permission') | Should Be $true }
        # send.draftUnknown 은 본문이 noDraft 설명을 이미 담아 권한 낱말 꼬리를 붙이지 않는다(보내기 주의 꼬리만).
        @(Get-KitTailKeys -Key 'send.draftUnknown') -join ',' | Should BeExactly 'tail.sendDryRun'
        foreach ($k in 'guard.userBusy', 'guard.userInterference', 'export.stopped', 'clip.busy') { (@(Get-KitTailKeys -Key $k) -ccontains 'tail.retry') | Should Be $true }
        @(Get-KitTailKeys -Key 'guard.sendFailed').Count | Should Be 0
        @(Get-KitTailKeys -Key 'guard.locked').Count | Should Be 0
        $lines = @(& { Write-KitNextHint -Key 'room.notAllowed' -Message '' } 6>&1 | ForEach-Object { [string]$_ })
        $lines.Count | Should Be 2
        $lines[0] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @('kakao rooms list'))
        $lines[1] | Should BeExactly $words
    }

    It 'every place that prints a stop message with a next or a shared note adds the hint right after it (source scan of direct prints)' {
        # uninstall.leftover 는 미리보기의 알림 줄이라 멈춤이 아니다.
        $informational = @('uninstall.leftover')
        $checked = 0
        $missing = @()
        foreach ($name in $script:SrcText.Keys) {
            $lines = $script:SrcText[$name].Split("`n")
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $m = [regex]::Match($lines[$i], "Write-Host\s+\(Get-Msg\s+-Key\s+'([A-Za-z0-9_.]+)'")
                if (-not $m.Success -or $lines[$i].TrimStart().StartsWith('#')) { continue }
                $k = $m.Groups[1].Value
                $info = Get-KitErrorInfo -Key $k
                if ($null -eq $info -or $informational -ccontains $k) { continue }
                if ([string]::IsNullOrEmpty($info.Next) -and @(Get-KitTailKeys -Key $k).Count -eq 0) { continue }
                $checked++
                $near = ($lines[$i..([Math]::Min($i + 2, $lines.Count - 1))] -join "`n")
                if ($near -notmatch 'Write-KitNextHint') { $missing += ($k + ' at ' + $name + ':' + ($i + 1)) }
            }
        }
        $checked | Should BeGreaterThan 8
        ($missing -join ', ') | Should BeExactly ''
    }

    It 'every place that prints a variable is a hint, a warning or is followed by the next line, and the router catch prints only through the stop helper' {
        # 위 훑기는 Write-Host (Get-Msg ...) 모양만 본다. 변수로 찍는 멈춤 문구(최상위 catch, 예외 문구)도 전부 센다.
        $lineOnly = '\bWrite-Host\s+\$(line|w)\b'
        $checked = 0
        $missing = @()
        foreach ($name in $script:SrcText.Keys) {
            $lines = $script:SrcText[$name].Split("`n")
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -notmatch '\bWrite-Host\s+\$' -or $lines[$i].TrimStart().StartsWith('#') -or $lines[$i] -match $lineOnly) { continue }
                # Errors.ps1 의 알림 출력(경고 줄)은 멈춤이 아니다.
                if ($name -eq 'Errors.ps1' -and $lines[$i] -match 'KitNoticeToStderr|else \{ Write-Host \$Text \}') { continue }
                $checked++
                $near = ($lines[$i..([Math]::Min($i + 3, $lines.Count - 1))] -join "`n")
                if ($near -notmatch 'Write-KitNextHint|\$hints|Get-KitNextLine') { $missing += ($name + ':' + ($i + 1)) }
            }
        }
        $checked | Should BeGreaterThan 8
        ($missing -join ', ') | Should BeExactly ''
        $router = $script:SrcText['kakao.ps1']
        $catch = $router.Substring($router.LastIndexOf("`ncatch {"))
        $catch | Should Not Match 'Write-Host|Write-Output|Console\]::'
        [regex]::Matches($catch, 'Write-KitTopStop -Notice \$notice').Count | Should Be 3
    }

    It 'the command name in next lines is kakao when the kit folder is on PATH and .\kakao.cmd when it is not' {
        Get-CallName -PathValue ('C:\a;' + $kitRoot + ';C:\b') -KitRoot $kitRoot | Should BeExactly 'kakao'
        Get-CallName -PathValue 'C:\a;C:\b' -KitRoot $kitRoot | Should BeExactly '.\kakao.cmd'
        Get-CallName -PathValue '' -KitRoot $kitRoot | Should BeExactly '.\kakao.cmd'
        $local = '.\kakao.cmd'
        foreach ($row in $script:KitErrorTable.Values) {
            if ([string]::IsNullOrEmpty($row.Next)) { continue }
            $shown = Convert-KitCallText -Text $row.Next -CallName $local
            if ($row.Next -cmatch 'kakao [a-z]') { $shown.Contains($local + ' ') | Should Be $true }
            $shown | Should Not Match '(?<![\w.\\-])kakao [a-z]'
        }
        Convert-KitCallText -Text 'kakao.cmd 와 .\kakao.cmd rooms list, kakaotalk export, kakao rooms list' -CallName $local | Should BeExactly 'kakao.cmd 와 .\kakao.cmd rooms list, kakaotalk export, .\kakao.cmd rooms list'
    }

    It 'a real run without the kit folder on PATH prints .\kakao.cmd in the words and in the JSON next, and with it prints kakao' {
        $savedPath = $env:PATH
        try {
            Use-TempHome {
                $env:PATH = (@($savedPath -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ne $kitRoot }) -join ';')
                (Invoke-RealCli @('bogus')).Out | Should Match '\.\\kakao\.cmd help'
                $j = Read-OneJson (Invoke-RealCli @('read', 'x', '--json'))
                $j.next | Should BeExactly '.\kakao.cmd consent --human'
                $env:PATH = $savedPath
                (Invoke-RealCli @('bogus')).Out | Should Not Match 'kakao\.cmd'
                (Read-OneJson (Invoke-RealCli @('read', 'x', '--json'))).next | Should BeExactly 'kakao consent --human'
            }
        }
        finally { $env:PATH = $savedPath }
    }
}

Describe 'ErrorCodes: 보낸 결과를 모르거나 반복일 때 사람 안내 (고정 문구)' {
    It 'the send result unknown, repeated, too late or failed rows say exactly 카카오톡에서 직접 확인 in the table and print it as the one 다음 line (and never repeat it when the message has it)' {
        $fixed = '카카오톡에서 직접 확인'
        foreach ($k in 'send.unknownResult', 'send.attemptRepeated', 'send.sameTextRecent', 'send.enterTooLate', 'guard.sendFailed') {
            $info = Get-KitErrorInfo -Key $k
            $info.Next | Should BeExactly $fixed
            $info.Human | Should BeExactly 'human'
            $info.Retry | Should BeExactly 'never'
            (Get-KitNextLine -Key $k -Message '') | Should BeExactly ('다음: ' + $fixed)
            $lines = @(& { Write-KitNextHint -Key $k -Message '' } 6>&1 | ForEach-Object { [string]$_ })
            $lines.Count | Should Be 1
            $lines[0] | Should BeExactly ('다음: ' + $fixed)
            # 메시지에 이미 같은 안내가 있으면 되풀이하지 않는다.
            (Get-KitNextLine -Key $k -Message ('x ' + $fixed + ' y')) | Should Be $null
        }
        # 표에 안내가 없는 줄(-)과 표에 없는 키는 아무것도 내지 않는다.
        $none = @(& { Write-KitNextHint -Key 'export.declined' -Message '' } 6>&1)
        $none.Count | Should Be 0
        $none = @(& { Write-KitNextHint -Key 'no.such.key' -Message '' } 6>&1)
        $none.Count | Should Be 0
    }

    It 'the send command prints that line for an unknown result and for every stop, taken from the table key (source check of the two places that print it)' {
        $cmd = $script:SrcText['SendCommand.ps1']
        $cmd.Contains('default { Write-Host $res.Message; Write-KitNextHint -Key ''send.unknownResult'' -Message $res.Message; return 2 }') | Should Be $true
        $cmd.Contains('Write-KitNextHint -Key ([string]$_.Exception.Data[''kitReason''])') | Should Be $true
        # 결과 객체의 안내 문구(unknown)도 같은 키다: 문구가 바뀌어 표와 어긋나지 않는다.
        $script:SrcText['Send.ps1'].Contains('if ($Status -ceq ''unknown'') { $message = Get-Msg -Key ''send.unknownResult'' }') | Should Be $true
        (Get-KitErrorInfo -Key 'send.unknownResult').Exit | Should Be 2
    }
}

Describe 'ErrorCodes: 단계별 retry (보낼 시도 번호를 저장한 뒤는 키가 같아도 언제나 never)' {
    function Get-StageEnvelope([scriptblock]$Inner) {
        $sw = New-Object System.IO.StringWriter
        $old = [Console]::Out
        [Console]::SetOut($sw)
        try { [void](& $Inner) }
        finally { [Console]::SetOut($old) }
        return ($sw.ToString().Trim() | ConvertFrom-Json)
    }

    It 'Get-KitErrorInfo -AfterAttempt turns every same row into never and changes nothing else; without it the row is unchanged' {
        foreach ($row in $script:KitErrorTable.Values) {
            $after = Get-KitErrorInfo -Key $row.Key -AfterAttempt
            $after.Retry | Should BeExactly 'never'
            $after.Exit | Should Be $row.Exit
            $after.Code | Should BeExactly $row.Code
            [string]$after.Next | Should BeExactly ([string]$row.Next)
            [string]$after.Human | Should BeExactly ([string]$row.Human)
        }
        foreach ($k in $script:SameKeys) {
            (Get-KitErrorInfo -Key $k).Retry | Should BeExactly 'same'
            (Get-KitErrorInfo -Key $k -AfterAttempt).Retry | Should BeExactly 'never'
        }
        (Get-KitErrorInfo -Key 'no.such.key' -AfterAttempt) | Should Be $null
    }

    It 'room.notAllowed is retry same before the attempt number is saved and never after it (permission changed after the save), in the JSON envelope too' {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        $before = Get-StageEnvelope { Write-KitFailure -Key 'room.notAllowed' -FormatArgs @('x') -Json }
        $before.exitCode | Should Be 6
        $before.retry | Should BeExactly 'same'
        $before.needsHuman | Should BeExactly 'human'
        $before.retryable | Should Be $false
        $after = Get-StageEnvelope { Write-KitFailure -Key 'room.notAllowed' -FormatArgs @('x') -Json -AfterAttempt }
        $after.exitCode | Should Be 6
        $after.code | Should BeExactly 'permission.denied'
        $after.retry | Should BeExactly 'never'
        $after.retryable | Should Be $false
        # 예외가 "저장 뒤" 표시를 달고 오면 오류 봉투 만들기(Write-InfoJsonError)가 그대로 따른다.
        Use-TempHome {
            $e = New-KitError -Key 'room.notAllowed' -FormatArgs @('x') -ExitCode 6
            $plain = Get-StageEnvelope { Write-InfoJsonError -Name 'send' -Exception $e }
            $plain.retry | Should BeExactly 'same'
            $e.Data['kitAfterAttempt'] = $true
            $marked = Get-StageEnvelope { Write-InfoJsonError -Name 'send' -Exception $e }
            $marked.retry | Should BeExactly 'never'
            $marked.retryable | Should Be $false
            ($marked.error -match 'x') | Should Be $false
        }
    }

    It 'the router passes the marker on: only Send.ps1 sets it, only after the attempt number save starts' {
        $send = $script:SrcText['Send.ps1']
        $send | Should Match "kitAfterAttempt'\]\s*=\s*\`$true"
        ([regex]::Matches($send, "kitAfterAttempt'\]\s*=")).Count | Should Be 1
        $iSave = $send.IndexOf('$attemptSaved = $true')
        $iSave | Should BeGreaterThan 0
        # 표시를 켜는 줄이 첫 Save-SendState 호출보다 앞에 있다(저장이 도중에 실패해도 번호가 쓰였을 수 있다).
        ($iSave -lt $send.IndexOf('Save-SendState -LastAttemptUtc')) | Should Be $true
    }
}

Describe 'ErrorCodes: JSON 봉투 계약 (schemaVersion 1)' {
    function Get-Envelope([scriptblock]$Body) {
        $sw = New-Object System.IO.StringWriter
        $old = [Console]::Out
        [Console]::SetOut($sw)
        try { [void](& $Body) }
        finally { [Console]::SetOut($old) }
        return ($sw.ToString().Trim() | ConvertFrom-Json)
    }

    It 'a success has code ok, no error, no next, no human, retry never and exactly the eleven fields in order' {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        $o = Get-Envelope { Write-InfoJson -Code 0 -Data @{ kitVersion = '1' } }
        ($o.PSObject.Properties.Name -join ',') | Should BeExactly $script:EnvelopeOrder
        $o.schemaVersion | Should Be 1
        $o.ok | Should Be $true
        $o.exitCode | Should Be 0
        $o.code | Should BeExactly 'ok'
        ($null -eq $o.error -and $null -eq $o.next -and $null -eq $o.needsHuman) | Should Be $true
        $o.retry | Should BeExactly 'never'
        $o.retryable | Should Be $false
    }

    It 'a failure takes code, next, needsHuman and retry from the table, and retryable only when retry is same without a human' {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        $o = Get-Envelope { Write-KitFailure -Key 'error.consentRequired' -Json }
        ($o.PSObject.Properties.Name -join ',') | Should BeExactly $script:EnvelopeOrder
        $o.ok | Should Be $false
        $o.exitCode | Should Be 5
        $o.code | Should BeExactly 'consent.required'
        $o.next | Should BeExactly 'kakao consent --human'
        $o.needsHuman | Should BeExactly 'consent'
        $o.retry | Should BeExactly 'same'
        $o.retryable | Should Be $false
        ($null -eq $o.data) | Should Be $true
        $o.error | Should Match '[가-힣]'
        $t = Get-Envelope { Write-KitFailure -Key 'send.tooSoon' -Json }
        $t.exitCode | Should Be 2
        $t.retry | Should BeExactly 'same'
        $t.retryable | Should Be $true
        $n = Get-Envelope { Write-KitFailure -Key 'send.draftFound' -Json }
        $n.retry | Should BeExactly 'never'
        $n.retryable | Should Be $false
    }

    It 'a key that is not in the table is still a failure with its exit code, retry never and a generic code' {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        $o = Get-Envelope { Write-InfoJson -Code 3 -Notice 'x' -Key 'no.such.key' }
        $o.ok | Should Be $false
        $o.exitCode | Should Be 3
        $o.code | Should BeExactly 'unclassified.exit3'
        $o.retry | Should BeExactly 'never'
        $o.retryable | Should Be $false
        $o.next | Should Be $null
    }

    It 'the failure helper without -Json prints the Korean message and returns the table exit code without any envelope' {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        $all = @(Write-KitFailure -Key 'error.humanOnly' 6>&1)
        $code = @($all | Where-Object { $_ -is [int] })
        $text = @($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
        $code[0] | Should Be 7
        $text[0] | Should Be (Get-Msg -Key 'error.humanOnly')
        # 사람 화면에는 다음에 할 일 한 줄이 더 붙는다(표의 고정 글자).
        $text[1] | Should Be (Get-Msg -Key 'error.next' -FormatArgs @('kakao help'))
        @($text).Count | Should Be 2
    }
}

Describe 'ErrorCodes: 동의 면제·필요 목록 (새 명령은 기본이 동의 필요)' {
    It 'the required and exempt lists do not overlap, and Test-ConsentRequiredFor agrees with each list' {
        foreach ($c in $script:ConsentRequiredCommands) { ($c -in $script:ConsentExemptCommands) | Should Be $false }
        foreach ($c in $script:ConsentRequiredCommands) { (Test-ConsentRequiredFor -Argv @($c.Split(' '))) | Should Be $true }
        foreach ($c in $script:ConsentExemptCommands) { (Test-ConsentRequiredFor -Argv @($c.Split(' '))) | Should Be $false }
        (Test-ConsentRequiredFor -Argv @()) | Should Be $false
        # 새 명령·새 하위 명령은 기본이 "동의 필요"다(AI 결정 V, 계획서 2-7).
        (Test-ConsentRequiredFor -Argv @('some-new-command')) | Should Be $true
    }

    It 'every command the router handles is in exactly one of the two lists (by its first word), so a new command cannot be added without choosing' {
        $router = $script:SrcText['kakao.ps1']
        $names = @()
        foreach ($m in [regex]::Matches($router, "(?m)^        '([a-z]+)' \{")) { $names += $m.Groups[1].Value }
        $group = [regex]::Match($router, "\{ \`$_ -cin ((?:'[a-z]+',? ?)+) \}")
        $group.Success | Should Be $true
        foreach ($m in [regex]::Matches($group.Groups[1].Value, "'([a-z]+)'")) { $names += $m.Groups[1].Value }
        $names.Count | Should BeGreaterThan 10
        $first = @(($script:ConsentRequiredCommands + $script:ConsentExemptCommands) | ForEach-Object { $_.Split(' ')[0] } | Sort-Object -Unique)
        foreach ($n in $names) { ($n -in $first) | Should Be $true }
        # 방 명령과 path 는 하위 명령으로 나뉜다: 두 목록이 모든 하위 명령을 한 번씩 갖는다.
        foreach ($s in 'rooms list', 'rooms add', 'rooms remove', 'rooms set', 'path status', 'path add', 'path remove', 'uninstall', 'uninstall --human', 'home check') {
            (@($script:ConsentRequiredCommands + $script:ConsentExemptCommands) -contains $s) | Should Be $true
        }
    }

    It 'the human-only commands are exactly rooms add/remove/set, consent --human, uninstall --human and path add/remove' {
        foreach ($a in @(@('rooms', 'add', 'x'), @('rooms', 'remove', 'x'), @('rooms', 'set', 'x', 'aiRead', 'on'), @('consent', '--human'), @('uninstall', '--human'), @('path', 'add'), @('path', 'remove'))) {
            $next = Get-HumanOnlyNext -Argv ($a + '--json')
            if ($null -eq $next) { throw ('not human-only: ' + ($a -join ' ')) }
            $next | Should Match '\Akakao [a-z]+'
            $next | Should Match '--human\z'
        }
        foreach ($a in @(@('rooms', 'list'), @('consent'), @('consent', '--json'), @('uninstall'), @('path', 'status'), @('version'), @('status'), @('read', 'x'), @('send'), @())) {
            (Get-HumanOnlyNext -Argv $a) | Should Be $null
        }
    }
}

Describe 'ErrorCodes: 판정 순서 표 (새 프로세스, 순서대로 첫 번째로 맞는 것이 이긴다)' {
    It '1 command shape: an unknown command (also with --json) and a bad help or version call are exit 1 before consent, with no file or folder made; a bare kakao is the intro (exit 0, no file)' {
        Use-TempHome {
            $before = Get-HomeSnapshot
            foreach ($row in @(@('bogus'), @('bogus', '--json'), @('version', 'extra'), @('help', 'extra'), @('help', 'rooms', 'nosuch'), @('--version', 'extra'))) {
                $r = Invoke-RealCli $row
                $r.Exit | Should Be 1
                Get-HomeSnapshot | Should BeExactly $before
            }
            $before | Should BeExactly 'absent'
            (Invoke-RealCli @()).Exit | Should Be 0
            Get-HomeSnapshot | Should BeExactly $before
        }
    }

    It '1 command options: a wrong option or argument is exit 1 before consent (in words and in JSON), not exit 5, and nothing is made' {
        Use-TempHome {
            $rows = @(@('menu', '--bogus'), @('menu', 'x'), @('read'), @('read', 'x', '--bogus'), @('read', 'x', '--since'), @('search'), @('search', 'x', '--bogus'),
                @('open'), @('open', '--room'), @('export'), @('export', 'a', 'b'), @('send'), @('send', '--room', 'x'), @('send', '--text', 'hi'), @('send', '--room', 'x', '--file'),
                @('rooms'), @('rooms', 'foo'), @('rooms', 'add', 'x'), @('rooms', 'set', 'x', 'aiRead'), @('path', 'foo'), @('path', 'status', 'extra'),
                @('path', 'add', '--bogus'), @('path', 'remove', '--human', 'extra'), @('uninstall', '--human', '--bogus'), @('uninstall', '--bogus'))
            foreach ($row in $rows) {
                $r = Invoke-RealCli $row
                if ($r.Exit -ne 1) { throw ('expected exit 1 for: ' + ($row -join ' ') + ' but got ' + $r.Exit) }
                $r.Out | Should Not Match '사용 동의가 필요합니다'
                Get-HomeSnapshot | Should BeExactly 'absent'
            }
            foreach ($row in @(@('read', 'x', '--bogus', '--json'), @('search', '--json', 'x'), @('read', '--json', 'x', '--since'), @('path', 'add', '--bogus', '--json'), @('path', 'remove', '--human', '--bogus', '--json'), @('path', 'foo', '--json'))) {
                $r = Invoke-RealCli $row
                $r.Exit | Should Be 1
                $o = Read-OneJson $r
                $o.code | Should BeExactly 'usage.invalid'
                $o.retryable | Should Be $false
                Get-HomeSnapshot | Should BeExactly 'absent'
            }
        }
    }

    It '1 command options: the same wrong options are still exit 1 after consent, and a right option set still reaches the consent check (exit 5) before it' {
        Use-ConsentedHome {
            foreach ($row in @(@('menu', '--bogus'), @('read', 'x', '--bogus'), @('open'), @('send', '--room', 'x'), @('rooms', 'foo'), @('path', 'add', '--bogus'), @('uninstall', '--human', '--bogus'))) {
                $r = Invoke-RealCli $row
                if ($r.Exit -ne 1) { throw ('expected exit 1 for: ' + ($row -join ' ') + ' but got ' + $r.Exit) }
            }
        }
        Use-TempHome {
            foreach ($row in @(@('menu'), @('read', 'x'), @('open', '--room', 'x'), @('export', 'x'), @('send', '--room', 'x', '--stdin'), @('rooms', 'add', 'x', '--type', 'normal'), @('path', 'add', '--human'), @('uninstall', '--human'))) {
                $r = Invoke-RealCli $row
                if ($r.Exit -ne 5) { throw ('expected exit 5 for: ' + ($row -join ' ') + ' but got ' + $r.Exit) }
            }
        }
    }

    It '3 human-only with --json is exit 7 before the consent check: code human.required, needsHuman human, data null, and nothing is made (no consent)' {
        Use-TempHome {
            foreach ($row in @(@('rooms', 'add', 'x', '--type', 'normal', '--json'), @('rooms', 'remove', 'x', '--json'), @('rooms', 'set', 'x', 'aiRead', 'on', '--json'), @('rooms', 'add', '--json'),
                    @('consent', '--human', '--json'), @('uninstall', '--human', '--json'), @('path', 'add', '--json'), @('path', 'remove', '--json'), @('path', 'add', '--human', '--json'))) {
                $r = Invoke-RealCli $row
                $r.Exit | Should Be 7
                $o = Read-OneJson $r
                ($o.PSObject.Properties.Name -join ',') | Should BeExactly $script:EnvelopeOrder
                $o.code | Should BeExactly 'human.required'
                $o.needsHuman | Should BeExactly 'human'
                $o.retryable | Should Be $false
                ($null -eq $o.data) | Should Be $true
                $o.next | Should Match '--human\z'
                $o.next | Should Not Match 'kakao send'
                Get-HomeSnapshot | Should BeExactly 'absent'
            }
        }
    }

    It '3 human-only with --json: a wrong option or argument is exit 1 (usage.invalid) before the human-only 7, with and without consent, and nothing is made' {
        $rows = @(@('path', 'add', '--bogus', '--json'), @('path', 'remove', '--bogus', '--json'), @('path', 'add', '--human', 'extra', '--json'), @('path', 'foo', '--json'),
            @('uninstall', '--human', '--bogus', '--json'), @('uninstall', '--bogus', '--human', '--json'), @('consent', '--human', '--bogus', '--json'))
        Use-TempHome {
            foreach ($row in $rows) {
                $r = Invoke-RealCli $row
                if ($r.Exit -ne 1) { throw ('expected exit 1 for: ' + ($row -join ' ') + ' but got ' + $r.Exit) }
                (Read-OneJson $r).code | Should BeExactly 'usage.invalid'
                Get-HomeSnapshot | Should BeExactly 'absent'
            }
        }
        Use-ConsentedHome {
            $before = Get-HomeSnapshot
            foreach ($row in $rows) {
                $r = Invoke-RealCli $row
                if ($r.Exit -ne 1) { throw ('expected exit 1 for: ' + ($row -join ' ') + ' but got ' + $r.Exit) }
                (Read-OneJson $r).code | Should BeExactly 'usage.invalid'
                Get-HomeSnapshot | Should BeExactly $before
            }
        }
    }

    It '3 human-only with --json is the same exit 7 after consent, and it changes nothing: no log line, no logs folder, no manifest, config untouched' {
        Use-ConsentedHome {
            $before = Get-HomeSnapshot
            foreach ($row in @(@('rooms', 'add', 'x', '--type', 'normal', '--json'), @('rooms', 'remove', 'x', '--json'), @('rooms', 'set', 'x', 'aiRead', 'on', '--json'),
                    @('consent', '--human', '--json'), @('uninstall', '--human', '--json'), @('path', 'add', '--json'), @('path', 'remove', '--json'))) {
                $r = Invoke-RealCli $row
                $r.Exit | Should Be 7
                (Read-OneJson $r).code | Should BeExactly 'human.required'
                Get-HomeSnapshot | Should BeExactly $before
            }
            Test-Path -LiteralPath (Get-KitPaths).LogsDir | Should Be $false
            Test-Path -LiteralPath (Get-KitPaths).ManifestFile | Should Be $false
        }
    }

    It '4 a command that needs consent is exit 5 without consent, in words and in JSON, and writes no log line and makes no logs folder, manifest or data folder' {
        Use-TempHome {
            foreach ($row in @(@('read', 'x'), @('read', 'x', '--json'), @('search', 'x'), @('search', 'x', '--json'), @('open', '--room', 'x'), @('export', 'x'), @('send', '--room', 'x', '--stdin'), @('menu'), @('rooms', 'add', 'x', '--type', 'normal'), @('rooms', 'remove', 'x'), @('rooms', 'set', 'x', 'aiRead', 'on'), @('path', 'add'), @('path', 'add', '--human'), @('path', 'remove', '--human'), @('uninstall', '--human'))) {
                $r = Invoke-RealCli $row
                if ($r.Exit -ne 5) { throw ('expected exit 5 for: ' + ($row -join ' ') + ' but got ' + $r.Exit) }
                if ($row -contains '--json') {
                    $o = Read-OneJson $r
                    $o.code | Should BeExactly 'consent.required'
                    $o.needsHuman | Should BeExactly 'consent'
                    $o.next | Should BeExactly 'kakao consent --human'
                    $o.retryable | Should Be $false
                }
                else { $r.Out | Should Match 'kakao consent --human' }
                Get-HomeSnapshot | Should BeExactly 'absent'
            }
        }
    }

    It '4 the same refusal leaves an existing data folder as it was (no log added) when the config exists but has no consent' {
        Use-TempHome {
            $p = Get-KitPaths
            New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
            [System.IO.File]::WriteAllText($p.ConfigFile, '{"version":1,"consentAcceptedAt":null,"lastRoom":null,"rooms":[]}', (New-Object System.Text.UTF8Encoding($false)))
            $before = Get-HomeSnapshot
            foreach ($row in @(@('read', 'x'), @('read', 'x', '--json'), @('rooms', 'add', 'x', '--type', 'normal'), @('send', '--room', 'x', '--stdin'))) {
                (Invoke-RealCli $row).Exit | Should Be 5
                Get-HomeSnapshot | Should BeExactly $before
            }
        }
    }

    It '4 after consent a human-only change without --human is exit 7 (words), and a read of a room that is not allowed is exit 6 (words and JSON)' {
        Use-ConsentedHome {
            foreach ($row in @(@('rooms', 'add', 'x', '--type', 'normal'), @('rooms', 'remove', 'x'), @('path', 'add'), @('path', 'remove'))) {
                (Invoke-RealCli $row).Exit | Should Be 7
            }
            $r = Invoke-RealCli @('read', 'nosuch')
            $r.Exit | Should Be 6
            $j = Invoke-RealCli @('read', 'nosuch', '--json')
            $j.Exit | Should Be 6
            $o = Read-OneJson $j
            $o.code | Should BeExactly 'permission.denied'
            $o.next | Should BeExactly 'kakao rooms list'
            $o.retryable | Should Be $false
            $o.error | Should Not Match 'nosuch'
            (Invoke-RealCli @('search', 'kw', '--room', 'nosuch')).Exit | Should Be 6
        }
    }

    It 'the commands that are exempt from consent still run without it and make no config file (version, status --json, rooms list --json, uninstall preview is not run here)' {
        Use-TempHome {
            (Invoke-RealCli @('version')).Exit | Should Be 0
            (Invoke-RealCli @('version', '--json')).Exit | Should Be 0
            $s = Invoke-RealCli @('status', '--json')
            $s.Exit | Should Be 0
            (Read-OneJson $s).data.consent | Should Be $false
            (Invoke-RealCli @('rooms', 'list', '--json')).Exit | Should Be 0
            (Invoke-RealCli @('consent')).Exit | Should Be 0
            (Invoke-RealCli @('help')).Exit | Should Be 0
            (Invoke-RealCli @('login')).Exit | Should Be 0
            (Invoke-RealCli @('update')).Exit | Should Be 0
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $false
        }
    }
}
