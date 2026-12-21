$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
foreach ($f in 'Messages.ko.ps1', 'Paths.ps1') {
    $p = Join-Path $root ('src\lib\' + $f)
    if (Test-Path $p) { . $p }
}
# 버전 정규식의 유일한 출처(Get-KitVersionPattern)를 다른 시험 파일과 같이 _Load.ps1 에서 가져온다.
$libs = @()
. (Join-Path $here '_Load.ps1')

function Get-RepoFiles([string[]]$Extensions) {
    Get-ChildItem -Path $root -Recurse -File |
        Where-Object { $Extensions -contains $_.Extension.ToLowerInvariant() } |
        Where-Object { $_.FullName -notmatch '\\(\.remember|\.git|\.superpowers)\\' }
}

function Invoke-Cli([string[]]$CliArgs) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $env:ComSpec
    $psi.Arguments = '/c ""' + (Join-Path $root 'kakao.cmd') + '" ' + ($CliArgs -join ' ') + '"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $out = $proc.StandardOutput.ReadToEnd()
    $err = $proc.StandardError.ReadToEnd()
    $proc.WaitForExit()
    @{ ExitCode = $proc.ExitCode; Out = $out; Err = $err }
}

Describe 'Bootstrap: 인코딩 규칙' {
    It 'every .ps1 file starts with a UTF-8 BOM' {
        $bad = @()
        foreach ($f in (Get-RepoFiles @('.ps1'))) {
            $b = [System.IO.File]::ReadAllBytes($f.FullName)
            if (-not ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)) { $bad += $f.Name }
        }
        ($bad -join ', ') | Should BeNullOrEmpty
    }

    It 'every .bat/.cmd file has no BOM and only CRLF line endings' {
        $bad = @()
        foreach ($f in (Get-RepoFiles @('.bat', '.cmd'))) {
            $b = [System.IO.File]::ReadAllBytes($f.FullName)
            $hasBom = ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
            $lf = 0; $crlf = 0
            for ($i = 0; $i -lt $b.Length; $i++) {
                if ($b[$i] -eq 10) { $lf++; if ($i -gt 0 -and $b[$i - 1] -eq 13) { $crlf++ } }
            }
            if ($hasBom -or $lf -ne $crlf) { $bad += $f.Name }
        }
        ($bad -join ', ') | Should BeNullOrEmpty
    }
}

Describe 'Bootstrap: 관리자 권한 없음' {
    It 'src never asks for elevation or installs services/tasks' {
        $patterns = 'RunAs', '-Verb', 'Register-ScheduledTask', 'New-Service', 'schtasks'
        $hits = @()
        foreach ($f in (Get-ChildItem -Path (Join-Path $root 'src') -Recurse -File -Include *.ps1, *.cmd, *.bat)) {
            $text = [System.IO.File]::ReadAllText($f.FullName)
            foreach ($pat in $patterns) {
                if ($text.IndexOf($pat, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $hits += ($f.Name + ':' + $pat) }
            }
        }
        ($hits -join ', ') | Should BeNullOrEmpty
    }

    It 'no line writes to Program Files or HKLM' {
        $write = 'Set-Content|Add-Content|Out-File|New-Item|Copy-Item|Move-Item|Remove-Item|Set-ItemProperty|New-ItemProperty|Remove-ItemProperty'
        $hits = @()
        foreach ($f in (Get-ChildItem -Path (Join-Path $root 'src') -Recurse -File -Include *.ps1)) {
            foreach ($line in [System.IO.File]::ReadAllLines($f.FullName)) {
                if ($line -match 'Program Files|HKLM' -and $line -match $write) { $hits += ($f.Name + ': ' + $line.Trim()) }
            }
        }
        ($hits -join ' | ') | Should BeNullOrEmpty
    }

    It 'Test-KitElevated is false in this session' {
        Test-KitElevated | Should Be $false
    }
}

Describe 'Bootstrap: 한글 문구와 경로' {
    It 'Get-Msg formats a Korean message' {
        Get-Msg -Key 'version.banner' -FormatArgs @('9.8.7') | Should Be '카카오톡 키트 9.8.7'
    }

    It 'Get-KitVersion is pinned to 1.10.28 here: the only test that writes the number (all other tests derive it)' {
        Get-KitVersion | Should BeExactly '1.10.28'
        (Get-KitVersionPattern) | Should BeExactly '1\.10\.28'
    }

    It 'Get-Msg throws for an unknown key' {
        { Get-Msg -Key 'no.such.key' } | Should Throw 'Unknown message key'
    }

    It 'Get-KitPaths honors KAKAO_KIT_HOME' {
        $old = $env:KAKAO_KIT_HOME
        try {
            $env:KAKAO_KIT_HOME = 'C:\KitTestHome'
            $p = Get-KitPaths
            $p.DataDir | Should Be 'C:\KitTestHome'
            $p.ConfigFile | Should Be 'C:\KitTestHome\config.json'
            $p.ExportsDir | Should Be 'C:\KitTestHome\exports'
            $p.LogsDir | Should Be 'C:\KitTestHome\logs'
            $p.ManifestFile | Should Be 'C:\KitTestHome\manifest.json'
            $p.LockName | Should Not BeNullOrEmpty
        }
        finally { $env:KAKAO_KIT_HOME = $old }
    }

    It 'Get-KitPaths is a pure calculation: a data folder on a drive that does not exist gives paths and no error' {
        $used = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
        $free = @('Z', 'Y', 'X', 'W', 'V', 'U', 'T') | Where-Object { $used -notcontains $_ } | Select-Object -First 1
        if (-not $free) { return }   # 이 PC 에 비어 있는 드라이브 문자가 없으면 확인할 수 없다(통과로 센다)
        $old = $env:KAKAO_KIT_HOME
        $oldEap = $ErrorActionPreference
        try {
            $env:KAKAO_KIT_HOME = $free + ':\no such folder'
            $ErrorActionPreference = 'Stop'   # 제품(kakao.ps1)과 같은 설정: 여기서 던지면 사용자에게 영어 시스템 오류가 보인다
            $p = Get-KitPaths
            $p.ConfigFile | Should Be ($free + ':\no such folder\config.json')
            $p.LogsDir | Should Be ($free + ':\no such folder\logs')
            $p.ExportsDir | Should Be ($free + ':\no such folder\exports')
        }
        finally { $ErrorActionPreference = $oldEap; $env:KAKAO_KIT_HOME = $old }
    }

    It 'Get-KitPaths defaults to LOCALAPPDATA\KakaoKit' {
        $old = $env:KAKAO_KIT_HOME
        try {
            $env:KAKAO_KIT_HOME = $null
            (Get-KitPaths).DataDir | Should Be (Join-Path $env:LOCALAPPDATA 'KakaoKit')
        }
        finally { $env:KAKAO_KIT_HOME = $old }
    }
}

Describe 'Bootstrap: 안전 규칙 (throw 하는 함수는 항상 중단한다)' {
    # 호출하는 쪽이 -ErrorAction SilentlyContinue 를 쓰면 throw 가 무시되어 안전 정지가 뚫린다(실제로 확인됨).
    # 함수 첫 줄의 $ErrorActionPreference = 'Stop' 이 이를 막는다. 앞으로 만드는 함수도 빼먹지 못하게 소스를 구문 분석해 강제한다.
    It 'every function in src that contains throw starts with $ErrorActionPreference = Stop' {
        $bad = @()
        foreach ($f in (Get-ChildItem -Path (Join-Path $root 'src') -Recurse -File -Include *.ps1)) {
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
            if (@($errors).Count -gt 0) { $bad += ($f.Name + ':parse-error'); continue }
            $functions = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
            foreach ($fn in $functions) {
                $throws = $fn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.ThrowStatementAst] }, $true)
                if (@($throws).Count -eq 0) { continue }
                $first = @($fn.Body.EndBlock.Statements) | Select-Object -First 1
                $ok = ($first -is [System.Management.Automation.Language.AssignmentStatementAst]) -and
                    ($first.Left.ToString() -eq '$ErrorActionPreference') -and
                    ($first.Right.ToString().Trim("'", '"') -eq 'Stop')
                if (-not $ok) { $bad += ($f.Name + ':' + $fn.Name) }
            }
        }
        ($bad -join ', ') | Should BeNullOrEmpty
    }
}

# 2_메뉴열기.bat 을 폴더 이름이 다른 복사본에서 실제로 실행해 본다. 입력은 닫아 둔다(마지막의 "아무 키나" 대기가 바로 끝나게).
function Invoke-StartBatInFolder([string]$FolderName, [switch]$WithoutSrc, [switch]$LauncherOnly) {
    $base = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-startbat-' + [guid]::NewGuid().ToString('N'))
    $dir = Join-Path $base $FolderName
    try {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $root '2_메뉴열기.bat') -Destination $dir
        if (-not $LauncherOnly) {
            Copy-Item -LiteralPath (Join-Path $root 'kakao.cmd') -Destination $dir
            if (-not $WithoutSrc) { Copy-Item -LiteralPath (Join-Path $root 'src') -Destination $dir -Recurse }
        }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.Arguments = '/c ""' + (Join-Path $dir '2_메뉴열기.bat') + '""'
        $psi.EnvironmentVariables['KAKAO_KIT_HOME'] = Join-Path $base 'empty-home'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc.StandardInput.Close()
        $done = $proc.WaitForExit(30000)
        if (-not $done) { $proc.Kill() }
        $out = $proc.StandardOutput.ReadToEnd()
        return @{ TimedOut = (-not $done); ExitCode = $proc.ExitCode; Out = $out; Err = $proc.StandardError.ReadToEnd() }
    }
    finally { Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Bootstrap: 2_메뉴열기.bat 은 폴더 이름에 특수 글자가 있어도 동작한다' {
    # plain 은 대조군(시험 도구 자체가 맞는지 보여 준다). ^ 와 % 는 call 이 한 번 더 해석해서 예전에는 버전 줄 없이 조용히 끝났다.
    # 존재하는 환경 변수 이름을 %...% 로 감싼 폴더(A%TEMP%B)는 시험하지 않는다: cmd /c 가 배치 파일을 열기 전에 이름을 바꿔 버려서 배치 파일 안에서는 고칠 수 없다(README 알려진 한계).
    # 반복문 대신 It 를 하나씩 쓴다: Readme.Tests 가 소스의 "It '" 줄 수로 시험 개수를 세므로 반복문으로 만든 시험은 개수에서 빠진다.
    function Assert-StartBatShowsBanner([string]$Folder) {
        $r = Invoke-StartBatInFolder $Folder
        $r.TimedOut | Should Be $false
        $r.Out | Should Match ('카카오톡 키트 ' + (Get-KitVersionPattern))
        $r.Out | Should Match '먼저 사용 동의가 필요합니다'
        $r.Out | Should Not Match '실행하지 못했습니다'
        $r.ExitCode | Should Be 5
    }

    It 'shows the version banner in a plain folder (control: proves the test itself works)' { Assert-StartBatShowsBanner 'plain' }
    It 'shows the version banner when the folder name contains ^' { Assert-StartBatShowsBanner 'A^B' }
    It 'shows the version banner when the folder name contains %20' { Assert-StartBatShowsBanner 'A%20B' }
    It 'shows the version banner when the folder name contains &' { Assert-StartBatShowsBanner 'A&B' }
    It 'shows the version banner when the folder name contains !' { Assert-StartBatShowsBanner 'A!B' }
    It 'shows the version banner when the folder name has Korean, spaces and parentheses' { Assert-StartBatShowsBanner '한글 (복사본) 1' }

    It 'says in Korean that it could not run, instead of ending silently' {
        $r = Invoke-StartBatInFolder 'nosrc' -WithoutSrc
        $r.TimedOut | Should Be $false
        $r.Out | Should Match '실행하지 못했습니다'
        $r.Out | Should Not Match '먼저 사용 동의가 필요합니다'
        ($r.Out + $r.Err).Contains('kakaokit-startbat-') | Should Be $false
        $r.ExitCode | Should Not Be 0
    }

    It '시작 파일만 있으면 설치 안내와 마지막 대기를 유지하고 종료 코드 3을 반환한다' {
        $r = Invoke-StartBatInFolder 'launcher' -LauncherOnly
        $r.TimedOut | Should Be $false
        $r.Out | Should Match '실행하지 못했습니다'
        $r.Out | Should Match '아무 키나 누르면 닫힙니다'
        $r.ExitCode | Should Be 3
    }
}

Describe 'Bootstrap: 저장소에 올리면 안 되는 것' {
    It '.gitignore excludes tool state folders and capture images' {
        $lines = @([System.IO.File]::ReadAllLines((Join-Path $root '.gitignore'), (New-Object System.Text.UTF8Encoding($false))) | ForEach-Object { $_.Trim() })
        $missing = @('.omc/', '.codex/', 'captures/', '*.png', '*.jpg') | Where-Object { $lines -cnotcontains $_ }
        ($missing -join ', ') | Should BeNullOrEmpty
    }
}

Describe 'Bootstrap: kakao.cmd' {
    It 'version prints the Korean banner and exits 0' {
        $r = Invoke-Cli @('version')
        $r.ExitCode | Should Be 0
        $r.Out | Should Match '카카오톡 키트'
        $r.Out | Should Match (Get-KitVersionPattern)
    }

    It 'unknown command exits 1 with a Korean hint' {
        $r = Invoke-Cli @('nosuchcommand')
        $r.ExitCode | Should Be 1
        $r.Out | Should Match '[가-힣]'
    }

    # help 명령이 생겼으므로 "모르는 명령" 안내는 kakao help 를 가리킨다. 명령 없이 `kakao` 만 부르면 오류가 아니라 입문 안내(종료 0)다(PR 04).
    It 'the unknown-command hint points to "kakao help" and still names the commands that work; a bare kakao is the intro, exit 0, and also points to "kakao help"' {
        $r = Invoke-Cli @('nosuchcommand')
        $r.ExitCode | Should Be 1
        $r.Out | Should Match 'kakao help'
        $r.Out | Should Match 'version'
        $r = Invoke-Cli @()
        $r.ExitCode | Should Be 0
        $r.Out | Should Match 'kakao help'
        $r.Out | Should Match 'kakao consent --human'
    }

    It 'help prints the usage, exits 0, and shows every connected command with no "in preparation" line left' {
        $r = Invoke-Cli @('help')
        $r.ExitCode | Should Be 0
        $r.Out | Should Match '카카오톡 키트 사용법'
        # export 는 2026-12-01 에 연결했다: 쓸 수 있는 명령 줄에 있어야 하고 "준비 중" 줄에는 없어야 한다.
        @($r.Out -split "`r?`n" | Where-Object { $_ -match '^\s+export\s' }).Count | Should Be 1
        $r.Out | Should Not Match '준비 중인 기능.*export'
        @($r.Out -split "`r?`n" | Where-Object { $_ -match '^\s+menu\s.*선택' }).Count | Should Be 1
        $r.Out | Should Not Match '준비 중인 기능.*menu'
        # update 는 2026-12-15 에 안내 명령으로 연결했다: 명령 줄이 있고, 아직 없는 명령이 없으므로 "준비 중" 줄도 없다.
        @($r.Out -split "`r?`n" | Where-Object { $_ -match '^\s+update\s.*안내' }).Count | Should Be 1
        $r.Out | Should Not Match '준비 중'
        # uninstall 은 미리보기와 사람 확인(--human) 삭제가 연결됐다: 명령 줄이 있고 "준비 중" 줄에는 없다.
        @($r.Out -split "`r?`n" | Where-Object { $_ -match '^\s+uninstall\s.*미리.*--human' }).Count | Should Be 1
        $r.Out | Should Not Match '준비 중인 기능.*uninstall'
    }

    It 'help lists exactly the commands the router really handles (it cannot drift from the router)' {
        $router = [System.IO.File]::ReadAllText((Join-Path $root 'src\kakao.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $real = @([regex]::Matches($router, "(?m)^\s+'(\w+)'\s*\{") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $r = Invoke-Cli @('help')
        $listed = @(($r.Out -split "`r?`n") | ForEach-Object { if ($_ -match '^\s{2}(\w+)\s{2,}\S') { $Matches[1] } } | Sort-Object)
        ($listed -join ',') | Should Be ($real -join ',')
    }

    It 'help takes only a known command (and subcommand) and --json: anything else is a usage error (exit 1) and no overview is printed' {
        foreach ($extra in @('nosuch'), @('--bogus'), @('status', 'extra'), @('rooms', 'nosuch'), @('a', 'b', 'c')) {
            $r = Invoke-Cli (@('help') + $extra)
            $r.ExitCode | Should Be 1
            $r.Out | Should Match 'kakao help'
            $r.Out | Should Not Match '카카오톡 키트 사용법'
        }
        foreach ($ok in @('status'), @('--json'), @('help'), @('rooms', 'add')) {
            (Invoke-Cli (@('help') + $ok)).ExitCode | Should Be 0
        }
    }
}

Describe 'Bootstrap: 종료 신호는 부모 환경의 errorlevel 변수에 가려지지 않는다 (kakao.cmd, 2_메뉴열기.bat)' {
    # 부모 환경에 errorlevel 이라는 일반 환경 변수가 있으면 cmd 는 %errorlevel% 을 진짜 종료 코드가 아니라 그 변수의 값으로 바꾼다.
    # 그러면 실패(1)가 성공(0)으로, 성공(0)이 실패(1)로 바뀐다. 결과를 종료 코드로 판단하는 호출자(2_메뉴열기.bat, 앞으로의 메뉴)가 속는다.
    # 키트 코드·카카오톡·클립보드는 쓰지 않는다: src\kakao.ps1 자리에 "KK_STUB_CODE 의 숫자로 그냥 끝나는" 가짜를 두고 kakao.cmd 와 2_메뉴열기.bat 만 진짜로 실행한다.
    # 변수는 자식 프로세스에만 넣는다(시험 프로세스의 환경은 건드리지 않는다).
    function Invoke-WrapperWithStub([string]$Wrapper, [string]$Code, [string]$ShadowErrorlevel, [string]$MenuCode = '0', [string]$ConsentCode = '0', [string]$StubLine = '', [string]$FolderName = '', [string]$StartDir = '') {
        $base = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-errlvl-' + [guid]::NewGuid().ToString('N'))
        $dir = if ($FolderName) { Join-Path $base $FolderName } else { $base }
        try {
            New-Item -ItemType Directory -Path (Join-Path $dir 'src') -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $root 'kakao.cmd') -Destination $dir
            Copy-Item -LiteralPath (Join-Path $root '2_메뉴열기.bat') -Destination $dir
            if ($Wrapper -in '1_처음한번_등록.bat', '3_등록취소.bat') { Copy-Item -LiteralPath (Join-Path $root $Wrapper) -Destination $dir }
            [System.IO.File]::WriteAllText((Join-Path $dir 'src\kakao.ps1'), 'Write-Host ("stub=" + ($args -join ",")); if ($args[0] -eq "menu") { exit ([int]$env:KK_MENU_CODE) }; if ($args[0] -eq "consent") { exit ([int]$env:KK_CONSENT_CODE) }; if ($env:KK_STUB_LINE) { Write-Host $env:KK_STUB_LINE }; exit ([int]$env:KK_STUB_CODE)', (New-Object System.Text.UTF8Encoding($false)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $env:ComSpec
            $psi.Arguments = '/c ""' + (Join-Path $dir $Wrapper) + '""'
            $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            $psi.CreateNoWindow = $true
            if ($StartDir) { New-Item -ItemType Directory -Path $StartDir -Force | Out-Null; $psi.WorkingDirectory = $StartDir }
            $psi.EnvironmentVariables['KK_STUB_CODE'] = $Code
            $psi.EnvironmentVariables['KK_MENU_CODE'] = $MenuCode
            $psi.EnvironmentVariables['KK_CONSENT_CODE'] = $ConsentCode
            if ($StubLine) { $psi.EnvironmentVariables['KK_STUB_LINE'] = $StubLine }
            if ($ShadowErrorlevel) { $psi.EnvironmentVariables['errorlevel'] = $ShadowErrorlevel }
            $proc = [System.Diagnostics.Process]::Start($psi)
            $proc.StandardInput.Close()
            $done = $proc.WaitForExit(30000)
            if (-not $done) { $proc.Kill() }
            $out = $proc.StandardOutput.ReadToEnd()
            return @{ TimedOut = (-not $done); ExitCode = $proc.ExitCode; Out = $out }
        }
        finally { Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'control: kakao.cmd passes exit code 1 through when no errorlevel variable exists (proves the stub setup works)' {
        $r = Invoke-WrapperWithStub 'kakao.cmd' '1' ''
        $r.TimedOut | Should Be $false
        $r.ExitCode | Should Be 1
    }
    It 'kakao.cmd still reports failure (1) when the parent has an errorlevel variable set to 0' {
        $r = Invoke-WrapperWithStub 'kakao.cmd' '1' '0'
        $r.TimedOut | Should Be $false
        $r.ExitCode | Should Be 1
    }
    It 'kakao.cmd passes exit code 4 through when the parent has an errorlevel variable set to 0' {
        $r = Invoke-WrapperWithStub 'kakao.cmd' '4' '0'
        $r.ExitCode | Should Be 4
    }
    It 'kakao.cmd passes a negative exit code through when the parent has an errorlevel variable set to 0' {
        $r = Invoke-WrapperWithStub 'kakao.cmd' '-196608' '0'
        $r.ExitCode | Should Be -196608
    }
    It 'kakao.cmd still reports success (0) when the parent has an errorlevel variable set to 1' {
        $r = Invoke-WrapperWithStub 'kakao.cmd' '0' '1'
        $r.ExitCode | Should Be 0
    }
    It '시작 파일은 버전 확인에 성공할 때만 menu를 한 번 호출한다' {
        $ok = Invoke-WrapperWithStub '2_메뉴열기.bat' '0' '1'
        ($ok.Out -split '\r?\n' -like 'stub=*') -join ',' | Should Be 'stub=version,stub=menu'
        $ok.ExitCode | Should Be 0
        $bad = Invoke-WrapperWithStub '2_메뉴열기.bat' '1' '0'
        ($bad.Out -split '\r?\n' -like 'stub=*') -join ',' | Should Be 'stub=version'
        $bad.ExitCode | Should Be 1
    }

    It '버전 확인이 음수로 실패하면 메뉴를 열지 않고 그 값을 유지한다' {
        $r = Invoke-WrapperWithStub '2_메뉴열기.bat' '-196608' '0'
        $r.Out | Should Not Match 'stub=menu'
        $r.Out | Should Match '아무 키나 누르면 닫힙니다'
        $r.ExitCode | Should Be -196608
    }

    It '메뉴의 오류 코드는 일시정지와 부모의 errorlevel 변수에 가려지지 않는다' {
        foreach ($code in 1,3,4,-196608) {
            $r = Invoke-WrapperWithStub '2_메뉴열기.bat' '0' '0' $code
            $r.Out | Should Match 'stub=menu'
            $r.Out | Should Not Match '실행하지 못했습니다'
            $r.Out | Should Match '아무 키나 누르면 닫힙니다'
            $r.ExitCode | Should Be $code
        }
    }

    It 'control: 2_메뉴열기.bat says in Korean that it could not run when the kit fails and no errorlevel variable exists' {
        $r = Invoke-WrapperWithStub '2_메뉴열기.bat' '1' ''
        $r.TimedOut | Should Be $false
        $r.Out | Should Match '실행하지 못했습니다'
    }
    It '2_메뉴열기.bat still says it could not run when the kit fails (1) and the parent has an errorlevel variable set to 0' {
        $r = Invoke-WrapperWithStub '2_메뉴열기.bat' '1' '0'
        $r.TimedOut | Should Be $false
        $r.Out | Should Match '실행하지 못했습니다'
    }
    It '2_메뉴열기.bat still says it could not run when the kit fails with a negative code and the parent has an errorlevel variable set to 0' {
        $r = Invoke-WrapperWithStub '2_메뉴열기.bat' '-196608' '0'
        $r.Out | Should Match '실행하지 못했습니다'
    }
    It '2_메뉴열기.bat does not raise a false alarm when the kit succeeds (0) and the parent has an errorlevel variable set to 1' {
        $r = Invoke-WrapperWithStub '2_메뉴열기.bat' '0' '1'
        $r.TimedOut | Should Be $false
        $r.Out | Should Not Match '실행하지 못했습니다'
    }

    It '1_처음한번_등록.bat 은 설명을 보인 뒤 kakao consent --human 을 먼저 한 번, 이어서 kakao path add --human 을 한 번만 부르고 마지막에 대기한다' {
        $r = Invoke-WrapperWithStub '1_처음한번_등록.bat' '0' ''
        $r.TimedOut | Should Be $false
        $r.ExitCode | Should Be 0
        $r.Out | Should Match 'stub=consent,--human'
        $r.Out | Should Match 'stub=path,add,--human'
        ([regex]::Matches($r.Out, 'stub=')).Count | Should Be 2
        $r.Out.IndexOf('stub=consent,--human') | Should BeLessThan $r.Out.IndexOf('stub=path,add,--human')
        $r.Out | Should Match '관리자 권한은 필요 없고'
        $r.Out | Should Match '처음 한 번은 사용 동의가 먼저 필요합니다'
        $r.Out | Should Match '아무 키나 누르면 닫힙니다'
        $r.Out | Should Not Match '실행하지 못했습니다|마치지 않았어요'
    }
    It '3_등록취소.bat 은 설명을 보인 뒤 kakao consent --human 을 먼저 한 번, 이어서 kakao path remove --human 을 한 번만 부른다' {
        $r = Invoke-WrapperWithStub '3_등록취소.bat' '0' ''
        $r.TimedOut | Should Be $false
        $r.ExitCode | Should Be 0
        $r.Out | Should Match 'stub=consent,--human'
        $r.Out | Should Match 'stub=path,remove,--human'
        ([regex]::Matches($r.Out, 'stub=')).Count | Should Be 2
        $r.Out.IndexOf('stub=consent,--human') | Should BeLessThan $r.Out.IndexOf('stub=path,remove,--human')
        $r.Out | Should Match '다른 PATH 항목과 보관한 대화는 건드리지 않습니다'
        $r.Out | Should Match '아직 사용 동의를 하지 않았다면 동의 확인이 먼저 나오고'
        $r.Out | Should Match '아무 키나 누르면 닫힙니다'
        $r.Out | Should Not Match '마치지 않았어요'
    }
    It '1_처음한번_등록.bat 과 3_등록취소.bat 은 동의가 거절되거나 확인되지 않으면 path 를 부르지 않고 쉬운 말로 알린 뒤 0 이 아닌 종료 코드(그대로)로 끝난다' {
        foreach ($case in @(@('1_처음한번_등록.bat', '설치', 'path,add'), @('3_등록취소.bat', '되돌리기', 'path,remove'))) {
            foreach ($code in '1', '3', '5', '7') {
                foreach ($shadow in '', '0') {
                    $r = Invoke-WrapperWithStub $case[0] '0' $shadow '0' $code
                    $r.TimedOut | Should Be $false
                    $r.ExitCode | Should Be ([int]$code)
                    $r.Out | Should Match 'stub=consent,--human'
                    $r.Out | Should Not Match ('stub=' + $case[2])
                    ([regex]::Matches($r.Out, 'stub=')).Count | Should Be 1
                    $r.Out | Should Match ('동의 단계가 끝나지 않아 ' + $case[1] + '를 마치지 않았어요')
                    $r.Out | Should Match '바로 위에 표시된 안내를 따르세요'
                    $r.Out | Should Match ([regex]::Escape('.\kakao.cmd consent --human'))
                    $r.Out | Should Match ([regex]::Escape($case[0]) + ' 을 다시 여세요')
                    $r.Out | Should Not Match '동의하지 않아'
                    $r.Out | Should Not Match '입력이 .* 같지 않'
                    $r.Out | Should Not Match 'kakao path (add|remove)'
                    $r.Out | Should Not Match '(?<!\.\\)kakao consent --human'
                    $r.Out | Should Match 'PATH 는 바꾸지 않았습니다'
                    $r.Out | Should Match '아무 키나 누르면 닫힙니다'
                    $r.Out | Should Not Match '실행하지 못했습니다'
                }
            }
        }
    }
    It '1_처음한번_등록.bat 과 3_등록취소.bat 은 동의 답을 대신 넣지 않는다 (동의는 kakao consent --human 이 사람 키보드에서 받는다)' {
        foreach ($name in '1_처음한번_등록.bat', '3_등록취소.bat') {
            $text = [System.IO.File]::ReadAllText((Join-Path $root $name))
            $code = @($text -split "`r?`n" | Where-Object { $_ -notmatch '^\s*(rem\b|echo\b)' })
            # kakao 를 부르는 곳은 consent --human 과 path add|remove --human 두 곳뿐이고, 둘 다 있는 그대로 부른다.
            $calls = @($code | Where-Object { $_ -match '^\s*call ' })
            $calls.Count | Should Be 2
            @($calls | Where-Object { $_ -match '^\s*call \.\\kakao\.cmd consent --human\s*$' }).Count | Should Be 1
            @($calls | Where-Object { $_ -match '^\s*call \.\\kakao\.cmd path (add|remove) --human\s*$' }).Count | Should Be 1
            @($code | Where-Object { $_ -match 'consent' }).Count | Should Be 1
            foreach ($line in $code) {
                # 미리 넣은 답·확인 생략·입력 받기 흉내가 없고, 호출 줄에는 파이프·리디렉션이 없다.
                ($line -match '동의합니다|(?i)\bset /p\b|--yes|--force|--accept|--consent|\bchoice\b') | Should Be $false
            }
            foreach ($line in $calls) { ($line -match '[|<>&]') | Should Be $false }
            # 동의 문장은 설명(echo 줄) 어디에도 정답으로 적혀 있지 않다.
            ($text -match '동의합니다') | Should Be $false
            # 동의 단계가 path 단계보다 앞에 있다.
            ($calls[0] -match 'consent --human') | Should Be $true
            ($calls[1] -match 'path (add|remove) --human') | Should Be $true
        }
    }
    It '진짜 kakao 로 동의 단계를 돌리면(입력 연결 상태, 격리 임시 폴더) 사람 키보드가 아니라서 7 로 멈추고 path 단계에 닿지 않으며 아무것도 만들지 않는다' {
        foreach ($name in '1_처음한번_등록.bat', '3_등록취소.bat') {
            $dir = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-batreal-' + [guid]::NewGuid().ToString('N'))
            $home2 = Join-Path $dir 'home'
            try {
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
                Copy-Item -LiteralPath (Join-Path $root 'src') -Destination (Join-Path $dir 'src') -Recurse
                Copy-Item -LiteralPath (Join-Path $root 'kakao.cmd') -Destination $dir
                Copy-Item -LiteralPath (Join-Path $root $name) -Destination $dir
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $env:ComSpec
                $psi.Arguments = '/c ""' + (Join-Path $dir $name) + '""'
                $psi.UseShellExecute = $false
                $psi.RedirectStandardInput = $true
                $psi.RedirectStandardOutput = $true
                $psi.RedirectStandardError = $true
                $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
                $psi.CreateNoWindow = $true
                $psi.EnvironmentVariables['KAKAO_KIT_HOME'] = $home2
                $proc = [System.Diagnostics.Process]::Start($psi)
                $proc.StandardInput.WriteLine('동의합니다')
                $proc.StandardInput.Close()
                $done = $proc.WaitForExit(60000)
                if (-not $done) { $proc.Kill() }
                $out = $proc.StandardOutput.ReadToEnd()
                $done | Should Be $true
                $proc.ExitCode | Should Be 7
                $out | Should Match '동의 단계가 끝나지 않아 (설치|되돌리기)를 마치지 않았어요'
                $out | Should Not Match '이 키트 폴더를 내 계정의 PATH 에 한 줄 더합니다'
                $out | Should Not Match '등록했습니다|등록을 풀었습니다|동의했습니다'
                (Test-Path -LiteralPath $home2) | Should Be $false
            }
            finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
    It '1_처음한번_등록.bat 과 3_등록취소.bat 은 kakao 가 실패하면 그 종료 코드를 그대로 돌려주고 부모의 errorlevel 변수에 속지 않는다' {
        foreach ($wrapper in '1_처음한번_등록.bat', '3_등록취소.bat') {
            foreach ($shadow in '', '0') {
                $r = Invoke-WrapperWithStub $wrapper '1' $shadow
                $r.TimedOut | Should Be $false
                $r.ExitCode | Should Be 1
                $r.Out | Should Not Match '실행하지 못했습니다'
            }
            (Invoke-WrapperWithStub $wrapper '3' '0').ExitCode | Should Be 3
            (Invoke-WrapperWithStub $wrapper '0' '1').ExitCode | Should Be 0
        }
    }

    It '1_처음한번_등록.bat 은 [1/3] [2/3] [3/3] 단계 제목을 이 순서로 보이고 각 단계에 왜·끝난 뒤 확인·다음 할 일이 있다 (호출은 여전히 두 번뿐)' {
        $r = Invoke-WrapperWithStub '1_처음한번_등록.bat' '0' ''
        $r.ExitCode | Should Be 0
        $i1 = $r.Out.IndexOf('[1/3] 준비 확인'); $i2 = $r.Out.IndexOf('[2/3] 사용 동의'); $i3 = $r.Out.IndexOf('[3/3] 전역 등록')
        $i1 | Should BeGreaterThan -1
        $i2 | Should BeGreaterThan $i1
        $i3 | Should BeGreaterThan $i2
        $r.Out.IndexOf('stub=consent,--human') | Should BeGreaterThan $i2
        $r.Out.IndexOf('stub=consent,--human') | Should BeLessThan $i3
        $r.Out.IndexOf('stub=path,add,--human') | Should BeGreaterThan $i3
        $r.Out | Should Match '동의가 없으면 등록과 전송이 막혀'
        $r.Out | Should Match '동의는 이 PC 에 저장되었습니다. 이후 등록을 취소하거나 마치지 못해도 동의는 남습니다'
        $r.Out | Should Match '다음 할 일: 이 키트 폴더의 2_메뉴열기.bat 을 여세요'
        $r.Out | Should Not Match '새 명령 창|새 창|전역 kakao|\.\\kakao\.cmd 로 입력'
        ([regex]::Matches($r.Out, 'stub=')).Count | Should Be 2
        $r.Out | Should Not Match '완료되지 않았습니다'
        $r.Out | Should Not Match '(?<!\.\\)kakao (consent|path|status|rooms|menu)\b[^\r\n]*--human'
    }
    It '1_처음한번_등록.bat 은 바로가기 수동 안내를 따로 찍지 않는다: 등록 성공 때 kakao 가 찍은 안내는 한 번만 보이고, kakao 가 안내를 찍지 않은(이미 등록 등) 종료 0 에서는 한 번도 안 보인다' {
        $manualLine = 'MANUAL-GUIDE-MARKER'
        $ok = Invoke-WrapperWithStub '1_처음한번_등록.bat' '0' '' '0' '0' $manualLine
        $ok.ExitCode | Should Be 0
        ([regex]::Matches($ok.Out, [regex]::Escape($manualLine))).Count | Should Be 1
        $ok.Out | Should Not Match '바로 가기 만들기|바로가기가 필요하면'
        $already = Invoke-WrapperWithStub '1_처음한번_등록.bat' '0' ''
        $already.ExitCode | Should Be 0
        ([regex]::Matches($already.Out, [regex]::Escape($manualLine))).Count | Should Be 0
        $already.Out | Should Not Match '바로 가기 만들기|바로가기가 필요하면'
    }
    It '1_처음한번_등록.bat 은 동의 뒤 등록이 0 이 아니면(취소·실패·path.partial 부분 실패) 종료 코드를 그대로 돌리고, 엔진 안내를 보존한 채 등록 상태를 단정하지 않으며 성공 안내를 찍지 않는다' {
        foreach ($code in '1', '3', '4', '7') {
            foreach ($shadow in '', '0') {
                $r = Invoke-WrapperWithStub '1_처음한번_등록.bat' $code $shadow '0' '0' 'ENGINE-GUIDE-MARKER'
                $r.TimedOut | Should Be $false
                $r.ExitCode | Should Be ([int]$code)
                ([regex]::Matches($r.Out, 'stub=')).Count | Should Be 2
                $r.Out | Should Match 'ENGINE-GUIDE-MARKER'
                $r.Out.IndexOf('ENGINE-GUIDE-MARKER') | Should BeLessThan $r.Out.IndexOf('동의는 저장됐고 등록 단계가 완료되지 않았습니다')
                $r.Out | Should Match '동의는 저장됐고 등록 단계가 완료되지 않았습니다. 바로 위 안내를 확인하세요'
                $r.Out | Should Not Match '등록 안 됨|등록되지 않았|등록하지 못했|다시 여세요|다시 실행'
                $r.Out | Should Not Match '새 명령 창을 연 뒤|다음 할 일|확인 끝: 위 안내가 등록 결과'
                $r.Out | Should Not Match '실행하지 못했습니다'
                $r.Out | Should Match '아무 키나 누르면 닫힙니다'
            }
        }
    }
    It '1_처음한번_등록.bat 은 폴더 이름에 ^ & % ! 한글이 있고 시작 작업 폴더가 달라도 직접 실행해 같은 호출 순서와 종료 코드를 지킨다' {
        foreach ($name in 'A^B', 'A%20B', 'A&B', 'A!B', '한글 (복사본) 1') {
            $start = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-b3start-' + [guid]::NewGuid().ToString('N'))
            try {
                $ok = Invoke-WrapperWithStub '1_처음한번_등록.bat' '0' '' '0' '0' '' $name $start
                $ok.TimedOut | Should Be $false
                $ok.ExitCode | Should Be 0
                ([regex]::Matches($ok.Out, 'stub=')).Count | Should Be 2
                $ok.Out.IndexOf('stub=consent,--human') | Should BeGreaterThan -1
                $ok.Out.IndexOf('stub=consent,--human') | Should BeLessThan $ok.Out.IndexOf('stub=path,add,--human')
                $ok.Out | Should Match '다음 할 일: 이 키트 폴더의 2_메뉴열기.bat 을 여세요'
                $bad = Invoke-WrapperWithStub '1_처음한번_등록.bat' '4' '0' '0' '0' 'ENGINE-GUIDE-MARKER' $name $start
                $bad.ExitCode | Should Be 4
                ([regex]::Matches($bad.Out, 'stub=')).Count | Should Be 2
                $bad.Out | Should Match '동의는 저장됐고 등록 단계가 완료되지 않았습니다'
                $bad.Out | Should Not Match '다음 할 일'
                $no = Invoke-WrapperWithStub '1_처음한번_등록.bat' '0' '' '0' '7' '' $name $start
                $no.ExitCode | Should Be 7
                ([regex]::Matches($no.Out, 'stub=')).Count | Should Be 1
                $no.Out | Should Not Match 'stub=path'
            }
            finally { Remove-Item -LiteralPath $start -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
    It '1_처음한번_등록.bat 은 kakao.cmd 가 없으면 아무것도 부르지 않고 종료 3 으로 끝나며 단계 안내는 [1/3] 까지만 나온다' {
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-b3none-' + [guid]::NewGuid().ToString('N'))
        try {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $root '1_처음한번_등록.bat') -Destination $dir
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $env:ComSpec
            $psi.Arguments = '/c ""' + (Join-Path $dir '1_처음한번_등록.bat') + '""'
            $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            $psi.CreateNoWindow = $true
            $psi.EnvironmentVariables['errorlevel'] = '0'
            $proc = [System.Diagnostics.Process]::Start($psi)
            $proc.StandardInput.Close()
            $done = $proc.WaitForExit(30000)
            if (-not $done) { $proc.Kill() }
            $out = $proc.StandardOutput.ReadToEnd()
            $done | Should Be $true
            $proc.ExitCode | Should Be 3
            $out | Should Match '\[1/3\] 준비 확인'
            $out | Should Match '실행하지 못했습니다'
            $out | Should Not Match '\[2/3\]|\[3/3\]|stub='
        }
        finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    It '1_처음한번_등록.bat 은 고정 상대 호출·지연 확장 끔·errorlevel 변수 제거·pushd 실패 시 종료 3 을 파일에 그대로 두고, 읽기 호출·답 흘리기가 없다' {
        $text = [System.IO.File]::ReadAllText((Join-Path $root '1_처음한번_등록.bat'))
        $text | Should Match '(?m)^setlocal EnableExtensions DisableDelayedExpansion\r?$'
        $text | Should Match '(?m)^set "errorlevel="\r?$'
        $text | Should Match '(?m)^set "kitExit=3"\r?$'
        $text | Should Match '(?m)^pushd "%~dp0" 2>nul \|\| goto :failed\r?$'
        $code = @($text -split "`r?`n" | Where-Object { $_ -notmatch '^\s*(rem\b|echo\b)' })
        @($code | Where-Object { $_ -match '^\s*call ' }).Count | Should Be 2
        @($code | Where-Object { $_ -match '\b(status|timeout|ping|choice)\b|set /p|\|' }).Count | Should Be 1   # 유일한 '|' 는 pushd 줄의 '||'
        $text | Should Match '(?m)^exit /b %kitExit%\r?$'
    }
}

Describe 'Bootstrap: 인자의 특수 글자는 어디서 실행되는가 (알려진 한계 D-07 를 시험으로 고정)' {
    function Invoke-PsDirect([string]$ArgText, [string]$WorkDir) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'powershell.exe'
        $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $root 'src\kakao.ps1') + '" ' + $ArgText
        $psi.WorkingDirectory = $WorkDir
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.RedirectStandardInput = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc.StandardInput.Close()
        $out = $proc.StandardOutput.ReadToEnd()
        [void]$proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        @{ ExitCode = $proc.ExitCode; Lines = @(($out -split "`r?`n") | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }) }
    }

    It 'src\kakao.ps1 called directly (the path automatic callers should use) treats shell characters as plain text: exit 1, nothing runs, no file is created' {
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-argtest-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            foreach ($payload in 'a&echo PWNED', 'a|echo PWNED', '$(echo PWNED)', 'a>PWNED_FILE.txt', '%OS%', ('a' * 6000)) {
                $r = Invoke-PsDirect $payload $dir
                $r.ExitCode | Should Be 1
                @($r.Lines | Where-Object { $_ -ceq 'PWNED' }).Count | Should Be 0
                @($r.Lines | Where-Object { $_ -like '*Windows_NT*' }).Count | Should Be 0
            }
            @(Get-ChildItem -LiteralPath $dir -Force).Count | Should Be 0
        }
        finally { Remove-Item -LiteralPath $dir -Force -Recurse -ErrorAction SilentlyContinue }
    }

    It 'control: a bare & that reaches kakao.cmd unquoted DOES run what follows (known limit D-07), while a quoted one does not - so the PWNED check can see an execution' {
        # 이 대조군이 거짓이 되면(= kakao.cmd 쪽이 고쳐지면) 이 시험과 README 의 "알려진 한계" 문구를 함께 고친다.
        $bare = Invoke-Cli @('a^&echo PWNED')
        @($bare.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ceq 'PWNED' }).Count | Should Be 1
        $quoted = Invoke-Cli @('"a&echo PWNED"')
        @($quoted.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ceq 'PWNED' }).Count | Should Be 0
        $quoted.ExitCode | Should Be 1
    }
}

Describe 'Bootstrap: 더블클릭 3종 이름 (1_처음한번_등록 · 2_메뉴열기 · 3_등록취소) 과 옛 이름 안내 파일' {
    $pairs = @(
        @{ Old = '설치.bat'; New = '1_처음한번_등록.bat'; Intro = '이 파일은 kakao 를 어느 폴더에서나 치게 등록합니다'; CallsOk = @('stub=consent,--human', 'stub=path,add,--human'); CallsFail = @('stub=consent,--human') },
        @{ Old = '시작.bat'; New = '2_메뉴열기.bat'; Intro = '이 파일은 번호 메뉴를 엽니다'; CallsOk = @('stub=version', 'stub=menu'); CallsFail = @('stub=version') },
        @{ Old = '되돌리기.bat'; New = '3_등록취소.bat'; Intro = '이 파일은 등록한 PATH 한 줄만 뺍니다'; CallsOk = @('stub=consent,--human', 'stub=path,remove,--human'); CallsFail = @('stub=consent,--human') }
    )

    # 폴더 이름에 % 와 ^ 가 든 임시 폴더에서 옛 이름 파일을 실행한다(새 파일은 가짜 kakao 를 부른다). 키트 코드·카카오톡·클립보드는 쓰지 않는다.
    function Invoke-OldNameWrapper([string]$Old, [string]$New, [string]$Code, [switch]$BreakPushd, [switch]$OmitNew) {
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-old%x^y-' + [guid]::NewGuid().ToString('N'))
        $elsewhere = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-other-' + [guid]::NewGuid().ToString('N'))
        try {
            New-Item -ItemType Directory -Path (Join-Path $dir 'src') -Force | Out-Null
            New-Item -ItemType Directory -Path $elsewhere -Force | Out-Null
            foreach ($f in 'kakao.cmd', $Old, $New) { Copy-Item -LiteralPath (Join-Path $root $f) -Destination $dir }
            if ($New -ne '2_메뉴열기.bat') { Copy-Item -LiteralPath (Join-Path $root '2_메뉴열기.bat') -Destination $dir }
            if ($OmitNew) { Remove-Item -LiteralPath (Join-Path $dir $New) -Force }
            if ($BreakPushd) {
                # 옛 이름 파일의 pushd 대상만 없는 폴더로 바꾼 사본으로, 진입 실패 분기를 시험한다.
                $oldPath = Join-Path $dir $Old
                $oldText = [System.IO.File]::ReadAllText($oldPath, [System.Text.Encoding]::UTF8)
                $broken = $oldText.Replace('pushd "%~dp0"', 'pushd "' + (Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-nodir-' + [guid]::NewGuid().ToString('N'))) + '"')
                if ($broken -eq $oldText) { throw 'pushd line not found' }
                [System.IO.File]::WriteAllText($oldPath, $broken, (New-Object System.Text.UTF8Encoding($false)))
            }
            [System.IO.File]::WriteAllText((Join-Path $dir 'src\kakao.ps1'), 'Write-Host ("stub=" + ($args -join ",")); if ($args[0] -eq "menu") { exit ([int]$env:KK_MENU_CODE) }; if ($args[0] -eq "consent") { exit ([int]$env:KK_CONSENT_CODE) }; exit ([int]$env:KK_STUB_CODE)', (New-Object System.Text.UTF8Encoding($false)))
            # PATH 맨 앞에 다른 폴더의 가짜 kakao.cmd 를 둔다: 옛 이름 파일은 자기 폴더의 파일만 불러야 한다.
            [System.IO.File]::WriteAllText((Join-Path $elsewhere 'kakao.cmd'), "@echo off`r`necho WRONGKIT`r`nexit /b 9`r`n", (New-Object System.Text.UTF8Encoding($false)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $env:ComSpec
            $psi.Arguments = '/c ""' + (Join-Path $dir $Old) + '""'
            $psi.UseShellExecute = $false
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            $psi.CreateNoWindow = $true
            $psi.EnvironmentVariables['KK_STUB_CODE'] = $Code
            $psi.EnvironmentVariables['KK_MENU_CODE'] = $Code
            $psi.EnvironmentVariables['KK_CONSENT_CODE'] = $Code
            $psi.EnvironmentVariables['PATH'] = $elsewhere + ';' + $env:PATH
            $proc = [System.Diagnostics.Process]::Start($psi)
            $proc.StandardInput.Close()
            $done = $proc.WaitForExit(30000)
            if (-not $done) { $proc.Kill() }
            $out = $proc.StandardOutput.ReadToEnd()
            $calls = @(($out -split "`r?`n") | Where-Object { $_ -like 'stub=*' })
            return @{ TimedOut = (-not $done); ExitCode = $proc.ExitCode; Out = $out; Calls = $calls }
        }
        finally {
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $elsewhere -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'the three new files and the three old name notice files all exist, and the new files are CRLF without BOM' {
        foreach ($p in $pairs) {
            foreach ($n in $p.Old, $p.New) {
                $path = Join-Path $root $n
                (Test-Path -LiteralPath $path) | Should Be $true
                $bytes = [System.IO.File]::ReadAllBytes($path)
                ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should Be $false
                $text = [System.Text.Encoding]::UTF8.GetString($bytes)
                ($text -match "(?<!`r)`n") | Should Be $false
            }
        }
    }

    It 'a new file starts with a fixed one-line notice of what it does and when to use it, without reading any state' {
        foreach ($p in $pairs) {
            $lines = [System.IO.File]::ReadAllLines((Join-Path $root $p.New), [System.Text.Encoding]::UTF8)
            $firstEcho = @($lines | Where-Object { $_ -match '^echo   \S' })[1]
            $firstEcho | Should Match ([regex]::Escape($p.Intro))
            $text = [string]::Join("`n", $lines)
            $text | Should Not Match 'path status|consent status|for /f'
            $text | Should Not Match '아무것도 바뀌지 않|아무것도 바꾸지 않'
        }
    }

    It 'an old name file only prints the rename notice and calls the new file once through pushd and a fixed relative path, keeping the exit code, even in a folder whose name has % and ^' {
        foreach ($p in $pairs) {
            $src = [System.IO.File]::ReadAllText((Join-Path $root $p.Old), [System.Text.Encoding]::UTF8)
            $src | Should Match ('이름이 바뀌었습니다: ' + [regex]::Escape($p.New))
            $src | Should Match 'pushd "%~dp0"'
            $src | Should Match ('call \.\\' + [regex]::Escape($p.New))
            $src | Should Not Match 'call "%~dp0'
            $src | Should Not Match 'path (add|remove)|consent|--human|reg(\.exe)?\b|setx|SetEnvironmentVariable'
            ([regex]::Matches($src, '(?m)^call ')).Count | Should Be 1
            foreach ($code in '0', '1', '3', '5', '7') {
                $r = Invoke-OldNameWrapper $p.Old $p.New $code
                $r.TimedOut | Should Be $false
                $r.ExitCode | Should Be ([int]$code)
                $r.Out | Should Match ('이름이 바뀌었습니다: ' + [regex]::Escape($p.New))
                $r.Out | Should Not Match 'WRONGKIT'
                $expected = if ($code -eq '0') { $p.CallsOk } else { $p.CallsFail }
                ($r.Calls -join '|') | Should BeExactly ($expected -join '|')
                $r.Calls.Count | Should Be $expected.Count
            }
        }
    }

    It 'an old name file makes no call at all and ends with exit code 3 when it cannot enter its folder or the new file is missing' {
        foreach ($p in $pairs) {
            $r = Invoke-OldNameWrapper $p.Old $p.New '0' -BreakPushd
            $r.TimedOut | Should Be $false
            $r.ExitCode | Should Be 3
            $r.Calls.Count | Should Be 0
            $r.Out | Should Not Match 'WRONGKIT'
            $r = Invoke-OldNameWrapper $p.Old $p.New '0' -OmitNew
            $r.TimedOut | Should Be $false
            $r.ExitCode | Should Be 3
            $r.Calls.Count | Should Be 0
            $r.Out | Should Not Match 'WRONGKIT'
        }
    }

    It 'the cancel file tells that the consent record may be saved first, and never claims that settings stay untouched' {
        $text = [System.IO.File]::ReadAllText((Join-Path $root '3_등록취소.bat'), [System.Text.Encoding]::UTF8)
        $text | Should Match '동의 기록이 먼저 저장될 수 있습니다'
        $text | Should Not Match '설정[^\r\n]*그대로|그대로입니다'
    }

    # 이름 검색 허용 목록(이 한 곳에서만 관리). 포함 판정이 아니라 정확 일치만 쓴다.
    # (1) 이력·날짜 기록 파일: 저장소 상대 경로가 아래와 정확히 같을 때만 파일 전체를 건너뛴다. 사유: 옛 이름이 실제로 쓰이던 때의 변경 이력·조사 기록.
    $historyFiles = @(
        'CHANGELOG.md',
        'CHANGELOG.en.md',
        'docs/guide/ko/14-changelog.md',
        'docs/guide/ko/14-changelog.html',
        'docs/guide/en/14-changelog.md',
        'docs/guide/en/14-changelog.html',
        'docs/spike-notes.md',
        'docs/superpowers/plans/2026-10-27-kakao-kit-plan.md',
        'docs/superpowers/specs/2026-10-27-kakao-kit-design.md'
    )
    # (2) 안내 문장: '파일 상대 경로|줄 전체(앞뒤 공백 제거)' 쌍이 정확히 같을 때만 허용. 사유: 옛 이름도 열린다는 현행 안내와 옛 이름 파일 설명 표.
    $allowedNoticeLines = @(
        'README.en.html|<p>The old names (<code>설치.bat</code>, <code>시작.bat</code>, <code>되돌리기.bat</code>) still open. They first show a notice that the name changed and then open the new file for you.</p>',
        'README.en.md|The old names (`설치.bat`, `시작.bat`, `되돌리기.bat`) still open. They first show a notice that the name changed and then open the new file for you.',
        'README.html|<p>예전 이름(<code>설치.bat</code>·<code>시작.bat</code>·<code>되돌리기.bat</code>)도 그대로 열 수 있습니다. 열면 이름이 바뀌었다는 안내를 먼저 보여 주고 새 이름 파일을 대신 엽니다.</p>',
        'README.md|예전 이름(`설치.bat`·`시작.bat`·`되돌리기.bat`)도 그대로 열 수 있습니다. 열면 이름이 바뀌었다는 안내를 먼저 보여 주고 새 이름 파일을 대신 엽니다.',
        'docs/guide/en/06-run.html|<p>The file names changed. The old <code>설치.bat</code>, <code>시작.bat</code> and <code>되돌리기.bat</code> still open. They first show a notice that the name changed together with the new name, then open the new file for you. From now on open the new file. Each of the three new files starts with one line that says what the file does and when to use it.</p>',
        'docs/guide/en/06-run.md|The file names changed. The old `설치.bat`, `시작.bat` and `되돌리기.bat` still open. They first show a notice that the name changed together with the new name, then open the new file for you. From now on open the new file. Each of the three new files starts with one line that says what the file does and when to use it.',
        'docs/guide/en/13-files.html|├─ 설치.bat                           old name: shows a notice that the name changed, then calls the new file',
        'docs/guide/en/13-files.html|├─ 시작.bat                           old name: shows a notice that the name changed, then calls the new file',
        'docs/guide/en/13-files.html|├─ 되돌리기.bat                         old name: shows a notice that the name changed, then calls the new file',
        'docs/guide/en/13-files.md|├─ 설치.bat                           old name: shows a notice that the name changed, then calls the new file',
        'docs/guide/en/13-files.md|├─ 시작.bat                           old name: shows a notice that the name changed, then calls the new file',
        'docs/guide/en/13-files.md|├─ 되돌리기.bat                         old name: shows a notice that the name changed, then calls the new file',
        'docs/guide/ko/06-run.html|<p>파일 이름이 바뀌었습니다. 예전 <code>설치.bat</code>·<code>시작.bat</code>·<code>되돌리기.bat</code> 도 그대로 열 수 있습니다. 열면 먼저 이름이 바뀌었다는 안내와 새 이름을 보여 주고, 새 이름 파일을 대신 엽니다. 앞으로는 새 이름 파일을 여세요. 새 이름 파일 셋은 열면 맨 위에 이 파일이 무엇을 하는지, 언제 쓰는지 한 줄로 알려 줍니다.</p>',
        'docs/guide/ko/06-run.md|파일 이름이 바뀌었습니다. 예전 `설치.bat`·`시작.bat`·`되돌리기.bat` 도 그대로 열 수 있습니다. 열면 먼저 이름이 바뀌었다는 안내와 새 이름을 보여 주고, 새 이름 파일을 대신 엽니다. 앞으로는 새 이름 파일을 여세요. 새 이름 파일 셋은 열면 맨 위에 이 파일이 무엇을 하는지, 언제 쓰는지 한 줄로 알려 줍니다.',
        'docs/guide/ko/13-files.html|├─ 설치.bat                           옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름',
        'docs/guide/ko/13-files.html|├─ 시작.bat                           옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름',
        'docs/guide/ko/13-files.html|├─ 되돌리기.bat                         옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름',
        'docs/guide/ko/13-files.md|├─ 설치.bat                           옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름',
        'docs/guide/ko/13-files.md|├─ 시작.bat                           옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름',
        'docs/guide/ko/13-files.md|├─ 되돌리기.bat                         옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름'
    )

    function Find-OldNameViolations($Files, $HistoryFiles, $AllowedLines) {
        $bad = @()
        foreach ($f in $Files) {
            if ($HistoryFiles -contains $f.Rel) { continue }
            $n = 0
            foreach ($line in $f.Lines) {
                $n++
                if ($line -match '(설치|시작|되돌리기)\.bat') {
                    if (-not ($AllowedLines -ccontains ($f.Rel + '|' + $line.Trim()))) { $bad += ($f.Rel + ':' + $n) }
                }
            }
        }
        return $bad
    }

    It 'the shipped documents use the old names only in the exact allowed notice lines and in the listed history files' {
        $rootFull = (Resolve-Path -LiteralPath $root).Path.TrimEnd('\')
        $files = @()
        foreach ($f in (Get-ChildItem -LiteralPath $root -File -Recurse -ErrorAction SilentlyContinue | Where-Object { @('.md', '.html') -contains $_.Extension })) {
            $rel = $f.FullName.Substring($rootFull.Length + 1).Replace('\', '/')
            if ($rel -match '^(\.git|tests|tasks|artifacts)/') { continue }
            $files += [pscustomobject]@{ Rel = $rel; Lines = [System.IO.File]::ReadAllLines($f.FullName, [System.Text.Encoding]::UTF8) }
        }
        $files.Count | Should BeGreaterThan 10
        foreach ($h in $historyFiles) { (@($files | Where-Object { $_.Rel -ceq $h }).Count) | Should Be 1 }
        $bad = Find-OldNameViolations $files $historyFiles $allowedNoticeLines
        ($bad -join ', ') | Should BeNullOrEmpty
        # 허용 목록의 줄도 실제 파일에 모두 남아 있어야 한다(낡은 항목을 쌓아 두지 않는다).
        foreach ($a in $allowedNoticeLines) {
            $rel = $a.Substring(0, $a.IndexOf('|'))
            $txt = $a.Substring($a.IndexOf('|') + 1)
            $hit = @($files | Where-Object { $_.Rel -ceq $rel } | ForEach-Object { $_.Lines } | Where-Object { $_.Trim() -ceq $txt })
            $hit.Count | Should BeGreaterThan 0
        }
    }

    It 'the document name search catches a violating line even when a notice word is on the line, and a look-alike history path or an edited allowed line' {
        $sample = $allowedNoticeLines[0]
        $rel = $sample.Substring(0, $sample.IndexOf('|'))
        $txt = $sample.Substring($sample.IndexOf('|') + 1)
        $violation = [pscustomobject]@{ Rel = 'README.md'; Lines = @('예전 이름인 시작.bat 을 열어 주세요') }
        (@(Find-OldNameViolations @($violation) $historyFiles $allowedNoticeLines)).Count | Should Be 1
        $lookAlike = [pscustomobject]@{ Rel = 'docs/guide/ko/CHANGELOG-copy.md'; Lines = @('시작.bat 을 열어 주세요') }
        (@(Find-OldNameViolations @($lookAlike) $historyFiles $allowedNoticeLines)).Count | Should Be 1
        $edited = [pscustomobject]@{ Rel = $rel; Lines = @($txt + ' 예전 이름인 시작.bat 을 열어 주세요.') }
        (@(Find-OldNameViolations @($edited) $historyFiles $allowedNoticeLines)).Count | Should Be 1
        $otherFile = [pscustomobject]@{ Rel = 'docs/other.md'; Lines = @($txt) }
        (@(Find-OldNameViolations @($otherFile) $historyFiles $allowedNoticeLines)).Count | Should Be 1
        $exact = [pscustomobject]@{ Rel = $rel; Lines = @('  ' + $txt + '  ') }
        (@(Find-OldNameViolations @($exact) $historyFiles $allowedNoticeLines)).Count | Should Be 0
        $hist = [pscustomobject]@{ Rel = $historyFiles[0]; Lines = @('시작.bat 이 있었다') }
        (@(Find-OldNameViolations @($hist) $historyFiles $allowedNoticeLines)).Count | Should Be 0
    }

    It 'the old names appear only in the old name notice files, their notices and tests, and the history; everything else uses the new names' {
        $allowedFiles = @('설치.bat', '시작.bat', '되돌리기.bat', 'Bootstrap.Tests.ps1')
        $hits = @()
        $targets = @(Get-ChildItem -LiteralPath $root -File -Recurse -ErrorAction SilentlyContinue |
                Where-Object { @('.bat', '.cmd', '.ps1') -contains $_.Extension } |
                Where-Object { $_.FullName -notmatch '[\\/](\.git|fixtures|tasks)[\\/]' })
        foreach ($f in $targets) {
            if ($allowedFiles -contains $f.Name) { continue }
            $text = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
            if ($text -match '(설치|시작|되돌리기)(\\)?\.bat') { $hits += $f.Name }
        }
        ($hits -join ', ') | Should BeNullOrEmpty
        $targets.Count | Should BeGreaterThan 20
    }

    It 'every new name that a message or the source mentions is a real file next to kakao.cmd' {
        $text = ''
        foreach ($f in (Get-ChildItem -LiteralPath (Join-Path $root 'src') -File -Recurse | Where-Object { $_.Extension -eq '.ps1' })) { $text += [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8) + "`n" }
        $names = @([regex]::Matches($text, '\b[0-9]_[가-힣_]+\.bat') | ForEach-Object { $_.Value } | Sort-Object -Unique)
        $names.Count | Should BeGreaterThan 0
        foreach ($n in $names) { (Test-Path -LiteralPath (Join-Path $root $n)) | Should Be $true }
        foreach ($p in $pairs) { ($names -contains $p.New) | Should Be $true }
    }
}
