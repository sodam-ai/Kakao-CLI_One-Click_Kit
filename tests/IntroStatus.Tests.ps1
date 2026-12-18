# kakao 만 쳤을 때의 "지금 상태 + 다음 할 일" 블록(K-117 묶음 4, src\lib\IntroStatus.ps1). 카카오톡을 건드리지 않는다: 임시 데이터 폴더(KAKAO_KIT_HOME)만 쓰고, 실제 레지스트리·PATH 는 읽기만 하며 쓰지 않는다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'Config', 'Log', 'Consent', 'Help', 'IntroStatus')
. (Join-Path $here '_Load.ps1')

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)

function Get-TestFileList([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir)) { return '(none)' }
    return ((Get-ChildItem -LiteralPath $Dir -Recurse -Force | ForEach-Object { $_.FullName.Substring($Dir.Length) + '|' + $_.Length }) -join ';')
}

function Set-TestConfigText([string]$Text) {
    $p = Get-KitPaths
    if (-not (Test-Path -LiteralPath $p.DataDir)) { New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null }
    [System.IO.File]::WriteAllText($p.ConfigFile, $Text, $script:Utf8)
}

function Invoke-IntroCli {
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
        $out = $proc.StandardOutput.ReadToEndAsync()
        $err = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(60000)) { throw 'kakao timed out' }
        return @{ Exit = $proc.ExitCode; Out = $out.Result; Err = $err.Result }
    }
    finally { $proc.Dispose() }
}

$script:States = 'registered', 'notRegistered', 'stale', 'unrecorded'
$script:LibDirPath = Join-Path $kitRoot 'src\lib'

Describe 'Get-KitConsentReadState (read-only, three ways)' {
    It 'no config file is notAccepted, and nothing is created' {
        Use-TempHome {
            Get-KitConsentReadState | Should BeExactly 'notAccepted'
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'a readable config without consentAcceptedAt (or null) is notAccepted' {
        Use-TempHome {
            Set-TestConfigText '{"version":1,"lastRoom":null,"rooms":[]}'
            Get-KitConsentReadState | Should BeExactly 'notAccepted'
            Set-TestConfigText '{"version":1,"consentAcceptedAt":null,"rooms":[]}'
            Get-KitConsentReadState | Should BeExactly 'notAccepted'
        }
    }

    It 'a valid consent date is accepted' {
        Use-TempHome {
            Set-TestConsent
            Get-KitConsentReadState | Should BeExactly 'accepted'
        }
    }

    It 'garbage, non-object JSON, bad dates and other value types are invalid' {
        Use-TempHome {
            foreach ($text in '{ not json', '[]', '"x"', '5', 'null', '',
                '{"consentAcceptedAt":"2026-13-45T09:00:00"}', '{"consentAcceptedAt":"yes"}', '{"consentAcceptedAt":false}',
                '{"consentAcceptedAt":0}', '{"consentAcceptedAt":"2026-11-20"}', '{"consentAcceptedAt":"2026-11-20 09:00:00"}', '{"consentAcceptedAt":[]}') {
                Set-TestConfigText $text
                Get-KitConsentReadState | Should BeExactly 'invalid'
            }
        }
    }

    It 'a directory in the config place and an oversize file are invalid' {
        Use-TempHome {
            $p = Get-KitPaths
            New-Item -ItemType Directory -Path $p.ConfigFile -Force | Out-Null
            Get-KitConsentReadState | Should BeExactly 'invalid'
            Remove-Item -LiteralPath $p.ConfigFile -Force
            [System.IO.File]::WriteAllText($p.ConfigFile, ('{"x":"' + ('a' * ($script:KitConsentReadMaxBytes + 10)) + '"}'), $script:Utf8)
            Get-KitConsentReadState | Should BeExactly 'invalid'
        }
    }

    It 'reads only: the file list is identical before and after' {
        Use-TempHome {
            Set-TestConsent
            $before = Get-TestFileList $env:KAKAO_KIT_HOME
            Get-KitConsentReadState | Out-Null
            Get-TestFileList $env:KAKAO_KIT_HOME | Should BeExactly $before
        }
    }

    It 'the guard is unchanged: an invalid or missing date is still "not consented" and Assert-KitReady still stops with exit 5' {
        Use-TempHome {
            Set-TestConfigText '{"version":1,"consentAcceptedAt":"2026-13-45T09:00:00","rooms":[]}'
            Test-KitConsent | Should Be $false
            Set-TestConfigText '{"version":1,"rooms":[]}'
            Test-KitConsent | Should Be $false
            Set-TestConsent
            Test-KitConsent | Should Be $true
        }
        $guard = [System.IO.File]::ReadAllText((Join-Path $script:LibDirPath 'Config.ps1'), $script:Utf8)
        $guard | Should Match 'function Assert-KitReady'
        $guard | Should Not Match 'Get-KitConsentReadState'
        ([System.IO.File]::ReadAllText((Join-Path $script:LibDirPath 'Consent.ps1'), $script:Utf8)) | Should Not Match 'Get-KitConsentReadState'
    }
}

Describe 'Get-KitIntroStatusLines (eight cells)' {
    It 'each of the 4 registration states x 2 consent values gives exactly 6 lines: state+consent, 3 next, 1 check, 1 blank' {
        foreach ($s in $script:States) {
            foreach ($c in 'accepted', 'notAccepted') {
                $lines = @(Get-KitIntroStatusLines -Probe @{ PathState = $s; Consent = $c })
                $lines.Count | Should Be 6
                $lines[0] | Should Match '^지금 상태: '
                $lines[0] | Should Match ($(if ($c -eq 'accepted') { '사용 동의: 함\.$' } else { '사용 동의: 아직 안 함\.$' }))
                foreach ($i in 1..3) { $lines[$i] | Should Match ('^  다음 ' + $i + '\. ') }
                $lines[4] | Should Match '^  확인: '
                $lines[5] | Should BeExactly ''
            }
        }
    }

    It 'registered uses plain kakao; the other three states use .\kakao.cmd; unrecorded never suggests register or unregister' {
        foreach ($s in $script:States) {
            foreach ($c in 'accepted', 'notAccepted') {
                $text = (@(Get-KitIntroStatusLines -Probe @{ PathState = $s; Consent = $c }) | Select-Object -Skip 1 -First 4) -join "`n"
                if ($s -eq 'registered') { $text | Should Not Match '\.\\kakao\.cmd'; $text | Should Match 'kakao ' }
                else { $text | Should Match '\.\\kakao\.cmd' }
                if ($s -eq 'unrecorded') { $text | Should Not Match '\.bat' }
                if ($s -eq 'registered') { $text | Should Not Match '\.bat' }
            }
        }
    }

    It 'every command in the lines is a real kakao command, every .bat named exists at the repo root, and --human is only suggested for the user, never run' {
        $names = @(Get-KitHelpCommandNames)
        foreach ($s in $script:States) {
            foreach ($c in 'accepted', 'notAccepted') {
                foreach ($line in @(Get-KitIntroStatusLines -Probe @{ PathState = $s; Consent = $c }) | Select-Object -Skip 1 -First 4) {
                    foreach ($m in [regex]::Matches($line, '(?:(?<![\w.\\])kakao|\.\\kakao\.cmd) ([a-z]+)(?=\s|$)')) {
                        ($names -contains $m.Groups[1].Value) | Should Be $true
                        (Find-KitHelpCommand -Name $m.Groups[1].Value) | Should Not Be $null
                    }
                    foreach ($m in [regex]::Matches($line, '\d_[^\s]+\.bat')) {
                        Test-Path -LiteralPath (Join-Path $kitRoot $m.Value) | Should Be $true
                    }
                }
            }
        }
    }

    It 'the block holds no path, drive, time, user name or room name, and no sending command' {
        foreach ($s in $script:States) {
            foreach ($c in 'accepted', 'notAccepted') {
                $text = (@(Get-KitIntroStatusLines -Probe @{ PathState = $s; Consent = $c }) -join "`n")
                $text | Should Not Match '[A-Za-z]:\\'
                $text | Should Not Match '\d{4}-\d{2}-\d{2}'
                $text | Should Not Match 'kakao send'
                $text | Should Not Match [regex]::Escape($env:USERNAME)
            }
        }
    }

    It 'a null, partial, unknown or wrong-case probe gives an empty block' {
        @(Get-KitIntroStatusLines -Probe $null).Count | Should Be 0
        @(Get-KitIntroStatusLines -Probe @{ PathState = 'registered' }).Count | Should Be 0
        @(Get-KitIntroStatusLines -Probe @{ Consent = 'accepted' }).Count | Should Be 0
        @(Get-KitIntroStatusLines -Probe @{ PathState = 'weird'; Consent = 'accepted' }).Count | Should Be 0
        @(Get-KitIntroStatusLines -Probe @{ PathState = 'registered'; Consent = 'invalid' }).Count | Should Be 0
        @(Get-KitIntroStatusLines -Probe @{ PathState = 'Registered'; Consent = 'accepted' }).Count | Should Be 0
        @(Get-KitIntroStatusLines -Probe @{ PathState = 'registered'; Consent = 'Accepted' }).Count | Should Be 0
    }
}

Describe 'Invoke-KitIntroProbe (separate job, hard time limit, any failure is a null)' {
    It 'the limit is pinned at 2 seconds' {
        $script:KitIntroProbeTimeoutMs | Should Be 2000
    }

    It 'the real reader returns a known state and a consent value, writes nothing, and creates no data folder' {
        Use-TempHome {
            $r = Invoke-KitIntroProbe
            $r | Should Not Be $null
            ($script:States -contains $r.PathState) | Should Be $true
            $r.Consent | Should BeExactly 'notAccepted'
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
            Set-TestConsent
            $before = Get-TestFileList $env:KAKAO_KIT_HOME
            (Invoke-KitIntroProbe).Consent | Should BeExactly 'accepted'
            Get-TestFileList $env:KAKAO_KIT_HOME | Should BeExactly $before
        }
    }

    It 'a never-returning reader stops at the limit (not waited for) and gives null' {
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $r = Invoke-KitIntroProbe -ReaderScript 'param($LibDir) Start-Sleep -Seconds 30; @{ PathState = ''registered''; Consent = ''accepted'' }' -TimeoutMs 400
        $clock.Stop()
        $r | Should Be $null
        ($clock.ElapsedMilliseconds -lt 3000) | Should Be $true
        ($clock.ElapsedMilliseconds -ge 300) | Should Be $true
    }

    It 'failures give null: throw, no output, two outputs, wrong type, unknown state, invalid consent, missing key, wrong case' {
        $cases = @(
            'param($LibDir) throw ''x''',
            'param($LibDir) $null',
            'param($LibDir) @{ PathState = ''registered''; Consent = ''accepted'' }; @{ PathState = ''registered''; Consent = ''accepted'' }',
            'param($LibDir) ''registered''',
            'param($LibDir) @{ PathState = ''weird''; Consent = ''accepted'' }',
            'param($LibDir) @{ PathState = ''registered''; Consent = ''invalid'' }',
            'param($LibDir) @{ PathState = ''registered'' }',
            'param($LibDir) @{ Consent = ''accepted'' }',
            'param($LibDir) @{ PathState = ''REGISTERED''; Consent = ''accepted'' }',
            'param($LibDir) Write-Error ''boom''; @{ PathState = ''registered''; Consent = ''accepted'' }'
        )
        foreach ($s in $cases) { (Invoke-KitIntroProbe -ReaderScript $s -TimeoutMs 5000) | Should Be $null }
        (Invoke-KitIntroProbe -ReaderScript 'param($LibDir) @{ PathState = ''stale''; Consent = ''notAccepted'' }' -TimeoutMs 5000).PathState | Should BeExactly 'stale'
    }

    It 'a missing lib folder (reader cannot load) gives null; corrupted or invalid-date config makes the real reader return null or an empty block, never an error' {
        (Invoke-KitIntroProbe -LibDir (Join-Path $env:TEMP 'no-such-kit-lib-folder')) | Should Be $null
        Use-TempHome {
            foreach ($text in '{ not json', '{"consentAcceptedAt":"2026-13-45T09:00:00"}', '{"consentAcceptedAt":"yes"}', '{"consentAcceptedAt":false}', '{"consentAcceptedAt":0}') {
                Set-TestConfigText $text
                (Invoke-KitIntroProbe) | Should Be $null
                @(Get-KitIntroStatusBlock).Count | Should Be 0
            }
        }
    }

    It 'one failing read (path only or consent only) is a whole-block omission' {
        $a = 'param($LibDir) @{ PathState = ''registered'' }'
        $b = 'param($LibDir) @{ Consent = ''accepted'' }'
        (Invoke-KitIntroProbe -ReaderScript $a -TimeoutMs 5000) | Should Be $null
        (Invoke-KitIntroProbe -ReaderScript $b -TimeoutMs 5000) | Should Be $null
    }
}

Describe 'bare kakao shows the status block above the intro' {
    It 'exit 0, 6 status lines then the unchanged intro, no data folder, no stderr' {
        Use-TempHome {
            $r = Invoke-IntroCli @()
            $r.Exit | Should Be 0
            $r.Err | Should BeNullOrEmpty
            $lines = @($r.Out -split "`r?`n")
            $title = Get-Msg -Key 'intro.title' -FormatArgs @(Get-KitVersion)
            $idx = [array]::IndexOf($lines, $title)
            $idx | Should Be 6
            $lines[0] | Should Match '^지금 상태: .*사용 동의: 아직 안 함\.$'
            foreach ($k in 'intro.step.status', 'intro.step.consent', 'intro.step.rooms', 'intro.step.export', 'intro.step.read', 'intro.note', 'intro.more') {
                ($lines -contains (Get-Msg -Key $k)) | Should Be $true
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'consented: the status line says 함 and the files stay identical' {
        Use-TempHome {
            Set-TestConsent
            $before = Get-TestFileList $env:KAKAO_KIT_HOME
            $r = Invoke-IntroCli @()
            $r.Exit | Should Be 0
            @($r.Out -split "`r?`n")[0] | Should Match '사용 동의: 함\.$'
            Get-TestFileList $env:KAKAO_KIT_HOME | Should BeExactly $before
        }
    }

    It 'valid JSON with an invalid consent date: intro only (no status block), exit 0' {
        Use-TempHome {
            Set-TestConfigText '{"version":1,"consentAcceptedAt":"2026-13-45T09:00:00","rooms":[]}'
            $r = Invoke-IntroCli @()
            $r.Exit | Should Be 0
            @($r.Out -split "`r?`n")[0] | Should BeExactly (Get-Msg -Key 'intro.title' -FormatArgs @(Get-KitVersion))
            $r.Out | Should Not Match '지금 상태'
        }
    }

    It 'help, version and --json outputs carry no status block' {
        Use-TempHome {
            foreach ($a in @('help'), @('version'), @('version', '--json'), @('help', '--json')) {
                $r = Invoke-IntroCli $a
                $r.Exit | Should Be 0
                $r.Out | Should Not Match '지금 상태'
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }
}
