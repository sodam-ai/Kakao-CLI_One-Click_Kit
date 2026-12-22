# kakao 만 쳤을 때의 "지금 상태 + 다음 할 일" 블록(K-117 묶음 4, src\lib\IntroStatus.ps1). 카카오톡을 건드리지 않는다: 임시 데이터 폴더(KAKAO_KIT_HOME)만 쓰고, 실제 레지스트리·PATH 는 읽기만 하며 쓰지 않는다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'Config', 'Log', 'Consent', 'Help', 'PathRegistry', 'IntroStatus')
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
    $started = Get-Date; $watch = [Diagnostics.Stopwatch]::StartNew()
    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        $proc.StandardInput.Close()
        $out = $proc.StandardOutput.ReadToEndAsync()
        $err = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(20000)) { throw 'kakao timed out' }
        return @{ Exit = $proc.ExitCode; Out = $out.Result; Err = $err.Result; Started = $started; Ms = $watch.ElapsedMilliseconds }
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

    It 'access or path errors are invalid, never "no file": a path that is too long, and a remote (network) data folder even when it holds a consent' {
        Use-TempHome {
            $old = $env:KAKAO_KIT_HOME
            $env:KAKAO_KIT_HOME = Join-Path $old ('d' * 300)
            Get-KitConsentReadState | Should BeExactly 'invalid'
            $env:KAKAO_KIT_HOME = $old
            Set-TestConsent
            Get-KitConsentReadState | Should BeExactly 'accepted'
            Get-KitConsentReadState -DriveType { param($root) [System.IO.DriveType]::Network } | Should BeExactly 'invalid'
            Get-KitConsentReadState -DriveType { param($root) throw 'x' } | Should BeExactly 'invalid'
            $old2 = $env:KAKAO_KIT_HOME
            $env:KAKAO_KIT_HOME = '\\no-such-server-for-test\share\home'
            try { Get-KitConsentReadState | Should BeExactly 'invalid' } finally { $env:KAKAO_KIT_HOME = $old2 }
            $env:KAKAO_KIT_HOME = 'relative\home'
            try { Get-KitConsentReadState | Should BeExactly 'invalid' } finally { $env:KAKAO_KIT_HOME = $old2 }
        }
    }

    It 'a link (junction) on the way to the config is invalid even when the target holds a consent' {
        Use-TempHome {
            $parent = Split-Path -Parent $env:KAKAO_KIT_HOME
            $target = Join-Path $parent 'target'
            $link = Join-Path $parent 'link'
            New-Item -ItemType Directory -Path (Join-Path $target 'home') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $target 'home\config.json'), '{"consentAcceptedAt":"2026-11-20T09:00:00"}', $script:Utf8)
            & cmd.exe /c ('mklink /J "' + $link + '" "' + $target + '"') | Out-Null
            try {
                Test-Path -LiteralPath $link | Should Be $true
                $env:KAKAO_KIT_HOME = Join-Path $link 'home'
                Get-KitConsentReadState | Should BeExactly 'invalid'
            }
            finally { if (Test-Path -LiteralPath $link) { [System.IO.Directory]::Delete($link) } }
        }
    }

    It 'the size limit is on the amount actually read: 65537 bytes is refused even when the length pre-check is bypassed (a swap during the read), exactly 65536 passes' {
        Use-TempHome {
            $p = Get-KitPaths
            New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
            $limit = $script:KitConsentReadMaxBytes
            $head = '{"consentAcceptedAt":"2026-11-20T09:00:00","pad":"'
            $tail = '"}'
            # 정확히 64KiB(65536바이트)
            [System.IO.File]::WriteAllText($p.ConfigFile, ($head + ('a' * ($limit - $head.Length - $tail.Length)) + $tail), $script:Utf8)
            (New-Object System.IO.FileInfo($p.ConfigFile)).Length | Should Be $limit
            Read-KitBoundedText -Path $p.ConfigFile -MaxBytes $limit | Should Not Be $null
            Get-KitConsentReadState | Should BeExactly 'accepted'
            # 65537바이트: 길이 사전 확인을 거치지 않는 읽기 함수가 직접 거절한다
            [System.IO.File]::WriteAllText($p.ConfigFile, ($head + ('a' * ($limit + 1 - $head.Length - $tail.Length)) + $tail), $script:Utf8)
            (New-Object System.IO.FileInfo($p.ConfigFile)).Length | Should Be ($limit + 1)
            Read-KitBoundedText -Path $p.ConfigFile -MaxBytes $limit | Should Be $null
            # 훨씬 큰 파일도 한도+1 바이트까지만 읽고 거절한다
            [System.IO.File]::WriteAllText($p.ConfigFile, ($head + ('a' * ($limit * 4)) + $tail), $script:Utf8)
            Read-KitBoundedText -Path $p.ConfigFile -MaxBytes $limit | Should Be $null
            Get-KitConsentReadState | Should BeExactly 'invalid'
            # BOM 이 있는 정상 파일은 그대로 읽힌다
            [System.IO.File]::WriteAllText($p.ConfigFile, '{"consentAcceptedAt":"2026-11-20T09:00:00"}', (New-Object System.Text.UTF8Encoding($true)))
            Get-KitConsentReadState | Should BeExactly 'accepted'
        }
        $src = [System.IO.File]::ReadAllText((Join-Path $script:LibDirPath 'IntroStatus.ps1'), $script:Utf8)
        $src | Should Not Match 'ReadAllText'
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
        # 실제 명령 경로: 동의 날짜가 없거나 잘못되면 가드는 종료 5 로 막는다(이 블록의 판정과 무관).
        Use-TempHome {
            $r = Invoke-IntroCli @('menu')
            Assert-ChildExit $r 5
            Set-TestConfigText '{"version":1,"consentAcceptedAt":"2026-13-45T09:00:00","rooms":[]}'
            $r = Invoke-IntroCli @('menu')
            Assert-ChildExit $r 5
            Set-TestConfigText '{"version":1,"consentAcceptedAt":"yes","rooms":[]}'
            Assert-ChildExit (Invoke-IntroCli @('menu')) 5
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

    It 'every state names .\kakao.cmd for this folder (never plain kakao in the next lines); only stale mentions unregistering, and only from the original folder; registered/unrecorded never suggest a .bat' {
        foreach ($s in $script:States) {
            foreach ($c in 'accepted', 'notAccepted') {
                $text = (@(Get-KitIntroStatusLines -Probe @{ PathState = $s; Consent = $c }) | Select-Object -Skip 1 -First 4) -join "`n"
                $text | Should Match '\.\\kakao\.cmd'
                $text | Should Not Match '(?<![\w.\\])kakao [a-z]'
                if ($s -eq 'unrecorded' -or $s -eq 'registered') { $text | Should Not Match '\.bat' }
                if ($s -eq 'notRegistered') { $text | Should Not Match '3_등록취소' }
                if ($s -eq 'stale' -and $c -eq 'accepted') { $text | Should Match '처음 등록했던 폴더의 3_등록취소\.bat' }
            }
        }
        # 등록 기록과 "이 셸에서 실제로 되는 명령"을 섞지 않는다: 어느 상태의 어느 줄도 전역 kakao 로 쳐도 된다고 말하지 않는다.
        foreach ($s in $script:States) {
            foreach ($c in 'accepted', 'notAccepted') {
                $all = @(Get-KitIntroStatusLines -Probe @{ PathState = $s; Consent = $c }) -join "`n"
                $all | Should Not Match '(?<![\w.\\])kakao (로|를|가 나)'
                $all | Should Not Match '어느 폴더에서나|다른 폴더에서는'
            }
        }
        $first = @(Get-KitIntroStatusLines -Probe @{ PathState = 'registered'; Consent = 'accepted' })[0]
        $first | Should Match '\.\\kakao\.cmd'
        $first | Should Not Match '어느 폴더에서나'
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

Describe 'Get-KitIntroProbe (synchronous, bounded reads, any failure is a null)' {
    It 'there is no time-limit machinery left: no job, runspace, wait or forced exit in the intro files' {
        $isText = [System.IO.File]::ReadAllText((Join-Path $script:LibDirPath 'IntroStatus.ps1'), $script:Utf8)
        $kakaoText = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), $script:Utf8)
        foreach ($word in '\[powershell\]', 'BeginInvoke', 'BeginStop', 'WaitOne', 'Runspace', 'Start-Job', 'Environment\]::Exit', 'Stopwatch', 'TimeoutMs') {
            $isText | Should Not Match $word
            $kakaoText | Should Not Match $word
        }
    }

    It 'the read limits are pinned: a file of at most 64KB, a path of at most 200 characters' {
        $script:KitConsentReadMaxBytes | Should Be 65536
        $script:KitConsentReadMaxPathChars | Should Be 200
    }

    It 'the real reads return a known state and a consent value, write nothing, and create no data folder' {
        Use-TempHome {
            $r = Get-KitIntroProbe
            $r | Should Not Be $null
            ($script:States -contains $r.PathState) | Should Be $true
            $r.Consent | Should BeExactly 'notAccepted'
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
            Set-TestConsent
            $before = Get-TestFileList $env:KAKAO_KIT_HOME
            (Get-KitIntroProbe).Consent | Should BeExactly 'accepted'
            Get-TestFileList $env:KAKAO_KIT_HOME | Should BeExactly $before
        }
    }

    It 'a failing registration read, an unknown state or a wrong-case state is a null (whole block omitted)' {
        Use-TempHome {
            function Get-KitPathState { param($Settings) throw 'x' }
            Get-KitIntroProbe | Should Be $null
            function Get-KitPathState { param($Settings) return @{ State = 'weird' } }
            Get-KitIntroProbe | Should Be $null
            function Get-KitPathState { param($Settings) return @{ State = 'Registered' } }
            Get-KitIntroProbe | Should Be $null
            function Get-KitPathState { param($Settings) return @{ State = 'stale' } }
            (Get-KitIntroProbe).PathState | Should BeExactly 'stale'
        }
    }

    It 'a failing consent read (corrupted, invalid date, big file, directory) is a null even when the registration read works' {
        Use-TempHome {
            foreach ($text in '{ not json', '{"consentAcceptedAt":"2026-13-45T09:00:00"}', '{"consentAcceptedAt":"yes"}', '{"consentAcceptedAt":false}', '{"consentAcceptedAt":0}', '[]') {
                Set-TestConfigText $text
                Get-KitIntroProbe | Should Be $null
                @(Get-KitIntroStatusBlock).Count | Should Be 0
            }
        }
    }
}

Describe 'bare kakao shows the status block above the intro' {
    It 'exit 0, 6 status lines then the unchanged intro, no data folder, no stderr' {
        Use-TempHome {
            $r = Invoke-IntroCli @()
            Assert-ChildExit $r 0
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
            Assert-ChildExit $r 0
            @($r.Out -split "`r?`n")[0] | Should Match '사용 동의: 함\.$'
            Get-TestFileList $env:KAKAO_KIT_HOME | Should BeExactly $before
        }
    }

    It 'valid JSON with an invalid consent date: intro only (no status block), exit 0' {
        Use-TempHome {
            Set-TestConfigText '{"version":1,"consentAcceptedAt":"2026-13-45T09:00:00","rooms":[]}'
            $r = Invoke-IntroCli @()
            Assert-ChildExit $r 0
            @($r.Out -split "`r?`n")[0] | Should BeExactly (Get-Msg -Key 'intro.title' -FormatArgs @(Get-KitVersion))
            $r.Out | Should Not Match '지금 상태'
        }
    }

    It 'real command path: a big config, a too-long data path, a directory in the config place, or a link on the way each give the plain intro only (exit 0, empty stderr, same lines as the normal run minus its block)' {
        Use-TempHome {
            $base = Invoke-IntroCli @()
            Assert-ChildExit $base 0
            $baseLines = @($base.Out -split "`r?`n")
            $baseLines[0] | Should Match '^지금 상태: '
            $plain = ($baseLines | Select-Object -Skip 6) -join "`n"
            $home1 = $env:KAKAO_KIT_HOME
            $check = {
                param($r)
                Assert-ChildExit $r 0
                $r.Err | Should BeNullOrEmpty
                ($r.Out -replace "`r`n", "`n").TrimEnd("`n") | Should BeExactly $plain.TrimEnd("`n")
            }
            # 큰 설정 파일
            $p = Get-KitPaths
            New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
            [System.IO.File]::WriteAllText($p.ConfigFile, ('{"consentAcceptedAt":"2026-11-20T09:00:00","x":"' + ('a' * ($script:KitConsentReadMaxBytes + 10)) + '"}'), $script:Utf8)
            & $check (Invoke-IntroCli @())
            Remove-Item -LiteralPath $p.ConfigFile -Force
            # 설정 자리에 폴더
            New-Item -ItemType Directory -Path $p.ConfigFile -Force | Out-Null
            & $check (Invoke-IntroCli @())
            Remove-Item -LiteralPath $p.ConfigFile -Force
            # 너무 긴 데이터 폴더 경로
            $env:KAKAO_KIT_HOME = Join-Path $home1 ('d' * 190)
            & $check (Invoke-IntroCli @())
            $env:KAKAO_KIT_HOME = $home1
            # 상위 링크
            $parent = Split-Path -Parent $home1
            $target = Join-Path $parent 'target2'
            $link = Join-Path $parent 'link2'
            New-Item -ItemType Directory -Path (Join-Path $target 'home') -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $target 'home\config.json'), '{"consentAcceptedAt":"2026-11-20T09:00:00"}', $script:Utf8)
            & cmd.exe /c ('mklink /J "' + $link + '" "' + $target + '"') | Out-Null
            try {
                $env:KAKAO_KIT_HOME = Join-Path $link 'home'
                & $check (Invoke-IntroCli @())
            }
            finally {
                $env:KAKAO_KIT_HOME = $home1
                if (Test-Path -LiteralPath $link) { [System.IO.Directory]::Delete($link) }
            }
        }
    }

    It 'help, version and --json outputs carry no status block' {
        Use-TempHome {
            foreach ($a in @('help'), @('version'), @('version', '--json'), @('help', '--json')) {
                $r = Invoke-IntroCli $a
                Assert-ChildExit $r 0
                $r.Out | Should Not Match '지금 상태'
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }
}
