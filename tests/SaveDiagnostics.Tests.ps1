$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'Verify', 'Send')
. (Join-Path $here '_Load.ps1')

# 저장이 실패하면 원인을 알 수 있게 "어느 단계에서 어떤 종류의 오류였나"만 기록한다. 경로·방 이름·내용은 남기지 않는다.
# 저장 파일을 다른 손이 잡고 있는 상황을 실제로 만들어 확인한다(시험용 임시 폴더만 쓴다).
function Get-DiagLog { return [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log')) }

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
}
