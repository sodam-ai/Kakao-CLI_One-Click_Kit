$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'Verify', 'Send')
. (Join-Path $here '_Load.ps1')

# 저장이 실패하면 원인을 알 수 있게 "어느 단계에서 어떤 종류의 오류였나"만 기록한다. 경로·방 이름·내용은 남기지 않는다.
# 저장 파일을 다른 손이 잡고 있는 상황을 실제로 만들어 확인한다(시험용 임시 폴더만 쓴다).
function Get-DiagLog { return [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log')) }


# 교체 단계(Invoke-KitReplaceStep)만 대신하는 가짜: 처음 $script:FakeFail 번은 HResult 가 $script:FakeHr 인 IOException 을 던지고, 그 뒤에는 진짜 교체를 한다.
# 부른 임시·대상 경로와 기다린 시간을 기록하고, 실제로는 기다리지 않는다. It 안에서 `. ([scriptblock]::Create((Get-ReplaceFakeCode)))` 로 부른다.
function Get-ReplaceFakeCode {
    return @'
$script:RealStep = ${function:Invoke-KitReplaceStep}
$script:FakeCalls = New-Object System.Collections.ArrayList
$script:FakeSleeps = New-Object System.Collections.ArrayList
$script:Probes = New-Object System.Collections.ArrayList
function Invoke-KitReplaceStep {
    param([string]$Temp, [string]$Target)
    [void]$script:FakeCalls.Add($Temp + '|' + $Target)
    if ($script:FakeProbe) { [void]$script:Probes.Add((& $script:FakeProbe)) }
    if ($script:FakeCalls.Count -le $script:FakeFail) { throw (New-Object System.IO.IOException('fake', $script:FakeHr)) }
    & $script:RealStep -Temp $Temp -Target $Target
}
function Start-Sleep { param([int]$Milliseconds) [void]$script:FakeSleeps.Add($Milliseconds) }
'@
}
# 다른 스레드(다른 키트 실행의 대역)가 설정 잠금을 150ms 안에 잡을 수 있는지 본다. 잡았다면 곧바로 놓는다.
function Test-ConfigLockFreeFromOtherThread {
    $ps = [powershell]::Create()
    try {
        [void]$ps.AddScript({
                $m = New-Object System.Threading.Mutex($false, 'Local\KakaoKit.ConfigFileLock')
                try { $ok = $m.WaitOne(150); if ($ok) { $m.ReleaseMutex() }; return $ok } finally { $m.Dispose() }
            })
        return [bool]($ps.Invoke() | Select-Object -First 1)
    }
    finally { $ps.Dispose() }
}
function Get-FileBytesHex([string]$Path) { return [System.BitConverter]::ToString([System.IO.File]::ReadAllBytes($Path)) }

Describe 'SaveDiagnostics: 저장 실패의 원인 기록' {
    It 'config save: a locked file still fails with the same error, and the log gets the step, error type and code without any path' {
        Use-TempHome {
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            $hold = [System.IO.File]::Open((Get-KitPaths).ConfigFile, 'Open', 'Read', 'None')
            try { $e = Get-ThrownError { Save-KitConfig -Config $cfg } }
            finally { $hold.Dispose() }
            $e.ExitCode | Should Be 3
            $log = Get-DiagLog
            $log | Should Match '\| warn \| save \| - \| failed area=config step=replace type=IOException hresult=0x80070020'
            $log.Contains($env:KAKAO_KIT_HOME) | Should Be $false
            $log | Should Not Match 'config\.json'
        }
    }

    It 'send record save: a locked file still fails closed, and the log gets the step, error type and code without any path' {
        Use-TempHome {
            Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries @([pscustomobject]@{ Id = 'a1'; Key = $null; At = $null })
            $hold = [System.IO.File]::Open((Get-SendStatePath), 'Open', 'Read', 'None')
            try { $e = Get-ThrownError { Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries @([pscustomobject]@{ Id = 'a2'; Key = $null; At = $null }) } }
            finally { $hold.Dispose() }
            $e.ExitCode | Should Be 2
            $log = Get-DiagLog
            $log | Should Match 'failed area=send-state step=replace type=IOException hresult=0x80070020'
            $log.Contains($env:KAKAO_KIT_HOME) | Should Be $false
            $log | Should Not Match 'send-state\.json|a2'
        }
    }

    It 'a failure while writing the temp file is told apart from a failure while replacing' {
        Use-TempHome {
            Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries @([pscustomobject]@{ Id = 'a1'; Key = $null; At = $null })
            [void][System.IO.Directory]::CreateDirectory((Get-SendStatePath) + '.tmp')
            (Get-ThrownError { Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries @([pscustomobject]@{ Id = 'a2'; Key = $null; At = $null }) }).ExitCode | Should Be 2
            Get-DiagLog | Should Match 'failed area=send-state step=write-temp type=UnauthorizedAccessException hresult=0x80070005'
        }
    }

    It 'a replace that goes through after waiting out a brief hold leaves a retry line in the log, without any path' {
        Use-TempHome {
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            Start-BriefFileHold -Path (Get-KitPaths).ConfigFile -Milliseconds 300
            Save-KitConfig -Config $cfg
            $log = Get-DiagLog
            $log | Should Match 'failed area=config step=replace-retry type=IOException hresult=0x80070020'
            $log | Should Not Match 'step=replace type='
            $log.Contains($env:KAKAO_KIT_HOME) | Should Be $false
        }
    }

    # K-114: 바꿔칠 파일을 잠깐 못 지우는 오류(0x80070497, 저장 1만 5천 번 중 8번)도 같은 재시도 규칙(최대 4번, 50·100·200·400ms)을 탄다.
    It 'config save: 0x80070497 twice and then a real replace succeeds after waiting 50 and 100 ms, with the same temp and target path every time' {
        Use-TempHome {
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            $cfg2 = [pscustomobject]@{ version = 1; consentAcceptedAt = '2026-01-01T00:00:00'; lastRoom = $null; rooms = @() }
            $script:FakeFail = 2; $script:FakeHr = -2147023721
            . ([scriptblock]::Create((Get-ReplaceFakeCode)))
            Save-KitConfig -Config $cfg2
            $script:FakeCalls.Count | Should Be 3
            @($script:FakeCalls | Select-Object -Unique).Count | Should Be 1
            ($script:FakeSleeps -join ',') | Should Be '50,100'
            (Get-KitConfig).consentAcceptedAt | Should Be '2026-01-01T00:00:00'
            Test-Path -LiteralPath ((Get-KitPaths).ConfigFile + '.tmp') | Should Be $false
            @([regex]::Matches((Get-DiagLog), 'failed area=config step=replace-retry type=IOException hresult=0x80070497')).Count | Should Be 2
            (Get-DiagLog).Contains($env:KAKAO_KIT_HOME) | Should Be $false
        }
    }

    It 'config save: when every try fails with 0x80070497 it stops after the first call plus four retries, keeps the old bytes and fails as before' {
        Use-TempHome {
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            $before = Get-FileBytesHex (Get-KitPaths).ConfigFile
            $script:FakeFail = 99; $script:FakeHr = -2147023721
            . ([scriptblock]::Create((Get-ReplaceFakeCode)))
            $e = Get-ThrownError { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = 'changed'; lastRoom = $null; rooms = @() }) }
            $e.ExitCode | Should Be 3
            $script:FakeCalls.Count | Should Be 5
            ($script:FakeSleeps -join ',') | Should Be '50,100,200,400'
            Get-FileBytesHex (Get-KitPaths).ConfigFile | Should Be $before
            Get-DiagLog | Should Match 'failed area=config step=replace type=IOException hresult=0x80070497'
        }
    }

    It 'send record and unresolved record: the same retry rule, and when it runs out the old bytes stay and the save fails closed (exit 2)' {
        Use-TempHome {
            $e1 = @([pscustomobject]@{ Id = 'a1'; Key = $null; At = $null })
            $u1 = @([pscustomobject]@{ Id = 'u1'; Room = ('a' * 64); At = '2026-01-01T00:00:00.0000000Z'; Mark = ('1' * 32) })
            Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries $e1
            Save-SendUnresolved -Entries $u1
            $stateBefore = Get-FileBytesHex (Get-SendStatePath)
            $unresBefore = Get-FileBytesHex (Get-SendUnresolvedPath)
            $script:FakeFail = 99; $script:FakeHr = -2147023721
            . ([scriptblock]::Create((Get-ReplaceFakeCode)))
            (Get-ThrownError { Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries @([pscustomobject]@{ Id = 'a2'; Key = $null; At = $null }) }).ExitCode | Should Be 2
            $script:FakeCalls.Count | Should Be 5
            ($script:FakeSleeps -join ',') | Should Be '50,100,200,400'
            Get-FileBytesHex (Get-SendStatePath) | Should Be $stateBefore
            $script:FakeCalls.Clear(); $script:FakeSleeps.Clear()
            (Get-ThrownError { Save-SendUnresolved -Entries @([pscustomobject]@{ Id = 'u2'; Room = ('a' * 64); At = '2026-01-01T00:00:00.0000000Z'; Mark = ('2' * 32) }) }).ExitCode | Should Be 2
            $script:FakeCalls.Count | Should Be 5
            ($script:FakeSleeps -join ',') | Should Be '50,100,200,400'
            Get-FileBytesHex (Get-SendUnresolvedPath) | Should Be $unresBefore
            # 한 번 실패한 뒤 성공: 두 번 불러 성공, 성공 뒤에는 더 부르지 않음
            $script:FakeCalls.Clear(); $script:FakeSleeps.Clear(); $script:FakeFail = 1
            Save-SendUnresolved -Entries @([pscustomobject]@{ Id = 'u3'; Room = ('a' * 64); At = '2026-01-01T00:00:00.0000000Z'; Mark = ('3' * 32) })
            $script:FakeCalls.Count | Should Be 2
            ($script:FakeSleeps -join ',') | Should Be '50'
            @(Read-SendUnresolved | ForEach-Object { $_.Mark }) -contains ('3' * 32) | Should Be $true
        }
    }

    It 'only the two brief-hold error codes are retried: access denied and a first-try success each call the replace step exactly once and never wait' {
        Use-TempHome {
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            $before = Get-FileBytesHex (Get-KitPaths).ConfigFile
            $script:FakeFail = 99; $script:FakeHr = -2147024891   # 0x80070005
            . ([scriptblock]::Create((Get-ReplaceFakeCode)))
            (Get-ThrownError { Save-KitConfig -Config $cfg }).ExitCode | Should Be 3
            $script:FakeCalls.Count | Should Be 1
            $script:FakeSleeps.Count | Should Be 0
            Get-FileBytesHex (Get-KitPaths).ConfigFile | Should Be $before
            $script:FakeCalls.Clear(); $script:FakeFail = 0
            Save-KitConfig -Config $cfg
            $script:FakeCalls.Count | Should Be 1
            $script:FakeSleeps.Count | Should Be 0
        }
    }

    It 'the sharing violation 0x80070020 keeps retrying exactly as before through the replace step' {
        Use-TempHome {
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            $script:FakeFail = 3; $script:FakeHr = -2147024864
            . ([scriptblock]::Create((Get-ReplaceFakeCode)))
            Save-KitConfig -Config $cfg
            $script:FakeCalls.Count | Should Be 4
            ($script:FakeSleeps -join ',') | Should Be '50,100,200'
        }
    }

    It 'a successful save writes no failure line' {
        Use-TempHome {
            Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() })
            Test-Path -LiteralPath (Join-Path (Get-KitPaths).LogsDir 'kakao.log') | Should Be $false
        }
    }

    It 'if the diagnostic itself cannot run, the original save error is still the one that comes out' {
        Use-TempHome {
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            function Write-KitLog { throw 'log broke' }
            $hold = [System.IO.File]::Open((Get-KitPaths).ConfigFile, 'Open', 'Read', 'None')
            try { $e = Get-ThrownError { Save-KitConfig -Config $cfg } }
            finally { $hold.Dispose() }
            $e.ExitCode | Should Be 3
            $e.Message | Should Not Match 'log broke'
        }
    }

    It 'config save overlap: while a save is retrying, no other run can get the config lock, and it is free again after the save' {
        Use-TempHome {
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            $script:FakeFail = 2; $script:FakeHr = -2147023721
            $script:FakeProbe = { Test-ConfigLockFreeFromOtherThread }
            . ([scriptblock]::Create((Get-ReplaceFakeCode)))
            try { Save-KitConfig -Config $cfg }
            finally { $script:FakeProbe = $null }
            $script:FakeCalls.Count | Should Be 3
            ($script:Probes | ForEach-Object { [string]$_ }) -join ',' | Should Be 'False,False,False'
            (Test-ConfigLockFreeFromOtherThread) | Should Be $true
        }
    }

    It 'config save overlap: a run that does not get the lock neither writes the shared temp file nor changes the config (exit 3)' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            $cfg = [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
            Save-KitConfig -Config $cfg
            $paths = Get-KitPaths
            $before = Get-FileBytesHex $paths.ConfigFile
            # 잠금 없이 임시 파일을 썼다면 실패 정리에서 지우려는 임시 파일이 보인다. 지우기 호출을 지켜보기만 하고 그대로 넘긴다.
            $script:TmpSeenAtRemove = $false
            function Remove-Item {
                [CmdletBinding()] param([string]$LiteralPath, [switch]$Force, [switch]$Recurse)
                if ($LiteralPath -and $LiteralPath.EndsWith('config.json.tmp') -and [System.IO.File]::Exists($LiteralPath)) { $script:TmpSeenAtRemove = $true }
                Microsoft.PowerShell.Management\Remove-Item @PSBoundParameters
            }
            $held = New-Object System.Threading.ManualResetEvent($false)
            $release = New-Object System.Threading.ManualResetEvent($false)
            $holder = [powershell]::Create()
            [void]$holder.AddScript({
                    param($held, $release)
                    $m = New-Object System.Threading.Mutex($false, 'Local\KakaoKit.ConfigFileLock')
                    try { [void]$m.WaitOne(); [void]$held.Set(); [void]$release.WaitOne(30000); $m.ReleaseMutex() } finally { $m.Dispose() }
                }).AddArgument($held).AddArgument($release)
            $oldWait = $script:ConfigLockWaitMs
            try {
                $handle = $holder.BeginInvoke()
                $held.WaitOne(30000) | Should Be $true
                $script:ConfigLockWaitMs = 200
                $changed = [pscustomobject]@{ version = 1; consentAcceptedAt = '2026-01-01T00:00:00'; lastRoom = $null; rooms = @() }
                (Get-ThrownError { Save-KitConfig -Config $changed }).ExitCode | Should Be 3
                [System.IO.File]::Exists($paths.ConfigFile + '.tmp') | Should Be $false
                $script:TmpSeenAtRemove | Should Be $false
                (Get-ThrownError { Set-KitConsent -Human }).ExitCode | Should Be 3
            }
            finally {
                $script:ConfigLockWaitMs = $oldWait
                [void]$release.Set()
                [void]$holder.EndInvoke($handle)
                $holder.Dispose(); $held.Close(); $release.Close()
            }
            Get-FileBytesHex $paths.ConfigFile | Should Be $before
        }
    }

    It 'read-change-save is one locked step: the nested lock inside it does not deadlock, and the change is saved' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Add-AllowedRoom -Name 'testroom' -Type 'open' -SelfOnly $true -Human
            Set-RoomPermission -Name 'testroom' -Permission 'aiRead' -Value $true -Human
            (Get-KitConfig).rooms[0].aiRead | Should Be $true
            # 같은 스레드가 이미 잠금을 쥔 채로 불러도(바깥 잠금) 안쪽 읽기·저장이 막히지 않는다.
            Invoke-WithConfigLock { Set-RoomPermission -Name 'testroom' -Permission 'aiRead' -Value $false -Human }
            (Get-KitConfig).rooms[0].aiRead | Should Be $false
        }
    }
}
