$libs = @()
. (Join-Path $PSScriptRoot '_Load.ps1')

# 라우터와 기본 부품만 격리 폴더에 복사한다. 명령 부품은 시험용으로만 채워 실제 입력을 막는다.
function Invoke-CliFixture {
    param([string]$Words, [hashtable]$Parts = @{}, [switch]$DotSource, [switch]$UnsafeExport, [switch]$NoKitPath)
    $dir = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'fixture'
    $lib = New-Item -ItemType Directory -Path (Join-Path $dir 'lib') -Force
    Copy-Item -LiteralPath (Join-Path $kitRoot 'src\kakao.ps1') -Destination $dir
    foreach ($name in 'Messages.ko', 'Paths', 'ErrorCodes', 'Consent', 'Help', 'Log', 'Manifest', 'Errors', 'Config', 'Win32', 'Guard', 'Clip',
                      'Status', 'Room', 'InputProbe', 'Foreground', 'Verify', 'Parse', 'Exporter', 'Send', 'SendCommand', 'PathRegistry') {
        $target = Join-Path $lib.FullName ($name + '.ps1')
        if ($name -eq 'SendCommand') {
            # 명령 모양(옵션) 판정은 진짜 해석 함수를 쓴다. 시험 부품은 그 뒤에 덧붙여 Invoke-SendCommand 만 가짜로 바꾼다.
            $real = [IO.File]::ReadAllText((Join-Path $kitLibDir 'SendCommand.ps1'), [Text.Encoding]::UTF8)
            $extra = if ($Parts.ContainsKey($name) -and $null -ne $Parts[$name]) { "`n" + $Parts[$name] } else { '' }
            [IO.File]::WriteAllText($target, $real + $extra, [Text.Encoding]::UTF8)
        }
        elseif ($Parts.ContainsKey($name)) {
            if ($null -ne $Parts[$name]) { [IO.File]::WriteAllText($target, $Parts[$name], [Text.Encoding]::UTF8) }
        }
        elseif ($name -in 'Messages.ko', 'Paths', 'ErrorCodes', 'Consent', 'Help', 'Log', 'Manifest') {
            Copy-Item -LiteralPath (Join-Path $kitLibDir ($name + '.ps1')) -Destination $target
        }
        else { [IO.File]::WriteAllText($target, '', [Text.Encoding]::UTF8) }
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.WorkingDirectory = $dir
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\kakao.ps1 ' + $Words
    if ($DotSource) {
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ". .\kakao.ps1; Get-KitVersion"'
    }
    if ($UnsafeExport) { $psi.EnvironmentVariables['KAKAO_KIT_HOME'] = Join-Path $env:KAKAO_KIT_HOME '한글' }
    $psi.UseShellExecute = $false
    # 가짜 배치의 키트 폴더는 lib 의 두 단계 위다. 저장소와 같이 'kakao' 로 안내하도록 이 자식 프로세스의 PATH 에만 넣는다.
    $psi.EnvironmentVariables['PATH'] = if ($NoKitPath) { $env:PATH } else { (Split-Path -Parent $dir) + ';' + $env:PATH }
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $started = Get-Date; $watch = [Diagnostics.Stopwatch]::StartNew()
    $proc = [Diagnostics.Process]::Start($psi)
    try {
        $stdout = $proc.StandardOutput.ReadToEndAsync()
        $stderr = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        return @{ Code = $proc.ExitCode; Out = $stdout.Result.Trim(); Err = $stderr; Started = $started; Ms = $watch.ElapsedMilliseconds }
    }
    finally { $proc.Dispose() }
}

function Assert-CliStopped($Result) {
    Assert-ChildExit $Result 3
    $Result.Err | Should BeNullOrEmpty
    $Result.Out | Should Match '^예상하지 못한 오류로 멈췄습니다\.'
    $Result.Out | Should Not Match 'fixture|\.ps1|K23_|[A-Za-z]:\\'
    $Result.Out | Should Match '\r?\n다음: (\.\\)?kakao(\.cmd)? status$'
}

# 출력 줄을 | 로 이어 정확히 비교한다. 고정 중단 문구 다음에는 "다음:" 한 줄만 온다.
function Get-CliLines($Result) { return (@($Result.Out -split "`r?`n") -join '|') }
function Get-CliStopLines([string]$Call = 'kakao', [string]$Notice = '예상하지 못한 오류로 멈췄습니다.') { return ($Notice + '|다음: ' + $Call + ' status') }

# 자식 프로세스로 부르는 send 는 작업 전체를 감싸는 실행 잠금(Local\KakaoKit.InputLock, 같은 로그인 세션에서 공유)을 권한 판정보다 먼저 잡는다.
# 같은 PC 에서 다른 키트 시험이 동시에 돌면 그 잠금이 겹쳐 종료 2(guard.locked)로 끝나 시험이 엉뚱하게 실패한다.
# 그래서 "종료 2 이고 출력에 잠금 문구가 있을 때"만 잠깐 기다렸다 다시 부른다(최대 5번). 다른 종료 코드·다른 문구는 다시 부르지 않아 단언은 그대로 엄격하다.
# 다시 부른 횟수는 결과의 LockRetries 와 시험 출력(경고 한 줄)에 남겨, 잠금 충돌이 조용히 가려지지 않게 한다. 잠금 동작 자체를 보는 시험은 이 도우미를 쓰지 않는다.
$script:CliLockRetryTotal = 0
function Test-CliLockBusy($Result) {
    return ([int]$Result.Exit -eq 2 -and ([string]$Result.Out).Contains((Get-Msg -Key 'guard.locked')))
}
function Invoke-CliSendWithLockRetry([scriptblock]$Call, [int]$MaxRetries = 5, [int]$DelayMs = 600, [scriptblock]$Sleep = { param($ms) Start-Sleep -Milliseconds $ms }) {
    $retries = 0
    while ($true) {
        $r = @(& $Call)[-1]   # 호출이 앞에 다른 출력을 흘려도 마지막 결과(해시)만 쓴다
        if (-not (Test-CliLockBusy $r) -or $retries -ge $MaxRetries) {
            $r.LockRetries = $retries
            return $r
        }
        $retries++
        $script:CliLockRetryTotal++
        Write-Warning ('실행 잠금이 다른 키트 작업과 겹쳐 send 를 다시 부릅니다 ({0}/{1}, 이 시험 파일 합계 {2})' -f $retries, $MaxRetries, $script:CliLockRetryTotal)
        & $Sleep $DelayMs
    }
}

Describe 'CLI 표준입력과 보내기 가드' {
    # 별도 프로세스에 합성 바이트만 보낸다. 승인 뒤에도 미리보기 요청만 보내며, 허용 목록에 없는 방은 가드가 입력 전에 멈춘다.
    function Invoke-StdinCli([byte[]]$Bytes, [switch]$KeepOpen, [switch]$Direct) {
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.WorkingDirectory = $kitRoot
        $psi.Arguments = '/d /c .\kakao.cmd send --room K36_room --stdin --dry-run'
        if ($Direct) {
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "& .\src\kakao.ps1 send --room K36_room ''-'' --dry-run; exit $LASTEXITCODE"'
        }
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $psi.RedirectStandardOutput = $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
        $started = Get-Date; $watch = [Diagnostics.Stopwatch]::StartNew()
        $proc = [Diagnostics.Process]::Start($psi)
        try {
            $stdout = $proc.StandardOutput.ReadToEndAsync()
            $stderr = $proc.StandardError.ReadToEndAsync()
            $proc.StandardInput.BaseStream.Write($Bytes,0,$Bytes.Length)
            if (-not $KeepOpen) { $proc.StandardInput.Close() }
            $finished = $proc.WaitForExit(12000)
            if (-not $finished) { $proc.StandardInput.Close() }
            $finished | Should Be $true
            $stderr.Result | Should BeNullOrEmpty
            $stdout.Result | Should Not Match 'K36_|[A-Za-z]:\\|config\.json'
            $log = Join-Path (Get-KitPaths).LogsDir 'kakao.log'
            if (Test-Path $log) { [IO.File]::ReadAllText($log) | Should Not Match 'K36_|[A-Za-z]:\\' }
            Test-Path (Join-Path (Get-KitPaths).DataDir 'state') | Should Be $false
            return @{ Out = $stdout.Result; Exit = $proc.ExitCode; Log = $log; Err = $stderr.Result; Started = $started; Ms = $watch.ElapsedMilliseconds }
        }
        finally { $proc.Dispose() }
    }
    It '동의 전에는 열려 있는 입력을 읽지 않고 종료 5 로 멈추며 기록 줄도 폴더도 만들지 않는다' {
        Use-TempHome {
            $r = Invoke-StdinCli @(255) -KeepOpen
            Assert-ChildExit $r 5
            $r.Out | Should Match '먼저 사용 동의'
            Test-Path -LiteralPath $r.Log | Should Be $false
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }
    It '손상된 설정은 경로 없이 종료 3과 기존 동의 오류 기록을 남긴다' {
        Use-TempHome {
            Set-TestConsent
            [IO.File]::WriteAllText((Get-KitPaths).ConfigFile,'{K36_bad')
            $r = Invoke-StdinCli @(65) -KeepOpen
            Assert-ChildExit $r 3
            [IO.File]::ReadAllText($r.Log) | Should Match 'consent .+stopped exit=3'
        }
    }
    # 승인 뒤(2026-12-15)에는 허용 목록에 없는 방이라 가드가 막는다(종료 코드 6, 시험 안 한 카카오톡 버전이면 4). 미리보기 요청이라 카카오톡에는 입력하지 않는다.
    It '동의 후 정상 UTF-8 파이프도 허용 목록에 없는 방이라 미리보기 전에 가드가 멈춘다' {
        Use-TempHome {
            Set-TestConsent
            foreach ($direct in $false,$true) {
                # 종료 4/6 가드 경로를 기대하는 이 호출만, 다른 시험과 실행 잠금이 겹친 경우(종료 2 + 잠금 문구)에 한해 다시 부른다.
                $bytes = [Text.Encoding]::UTF8.GetBytes("K36_body 한글 😀`n")
                $r = Invoke-CliSendWithLockRetry { Invoke-StdinCli $bytes -Direct:$direct }
                (@(4, 6) -contains $r.Exit) | Should Be $true
                $r.Out | Should Not Match '아직 열리지 않았습니다'
                [IO.File]::ReadAllText($r.Log) | Should Match 'send .+stopped exit=(4|6)'
            }
        }
    }
    It '본문 일부가 온 뒤 입력이 닫히지 않으면 시간 제한으로 끝나고 기록을 만들지 않는다' {
        Use-TempHome {
            Set-TestConsent
            $r = Invoke-StdinCli @(65) -KeepOpen
            Assert-ChildExit $r 1
            $r.Out | Should Match '시간'
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }
}

Describe 'CLI 직접 실행의 최상위 오류 처리' {
    It '문구 사전이 없어도 JSON 요청은 원문 없는 오류 객체 하나와 종료 3으로 끝난다' {
        foreach ($cmd in 'version', 'status', 'rooms list', 'read K30_A', 'search K30_B') {
            Use-TempHome {
                $r = Invoke-CliFixture "$cmd --json" @{'Messages.ko' = $null}
                Assert-ChildExit $r 3
                $r.Err | Should BeNullOrEmpty
                $r.Out | Should Match '^\{[^\r\n]+\}$'
                $r.Out | Should Not Match 'fixture|\.ps1|[A-Za-z]:\\'
                $obj = $r.Out | ConvertFrom-Json
                $obj.ok | Should Be $false
                $obj.exitCode | Should Be $r.Code
                $obj.error | Should Match '[가-힣]'
            }
        }
    }

    It '문구 사전이 없어도 한글로 안내하고 경로와 예외를 숨긴다' {
        Use-TempHome {
            Assert-CliStopped (Invoke-CliFixture 'version' @{'Messages.ko' = $null})
        }
    }

    It 'help·--help·-h와 menu는 경로·동의·도움말 부품이 없으면 고정 안내와 종료 3만 내고 기록을 만들지 않는다' {
        foreach ($missing in 'Paths', 'Consent', 'Help') {
            foreach ($cmd in 'help', 'MeNu', '--help', '-h') {
                Use-TempHome {
                    $r = Invoke-CliFixture $cmd @{$missing = $null}
                    Assert-CliStopped $r
                    Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
                    $call = if ($missing -eq 'Paths') { '.\kakao.cmd' } else { 'kakao' }
                    Get-CliLines $r | Should BeExactly (Get-CliStopLines $call)
                }
            }
        }
    }

    It '도움말 부품이 없으면 send --help 같은 접미 도움말도 고정 안내와 종료 3만 내고 기록·폴더를 만들지 않으며, help·--version 의 --json 은 JSON 한 줄이다' {
        foreach ($cmd in 'send --help', 'send -h', 'rooms add --help', 'read K80_A -h', 'export --help', '--version', 'help', 'help rooms', 'rooms list -h --bogus') {
            Use-TempHome {
                $r = Invoke-CliFixture $cmd @{Help = $null}
                Assert-CliStopped $r
                Get-CliLines $r | Should BeExactly (Get-CliStopLines)
                Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
            }
        }
        foreach ($cmd in 'help --json', '--version --json', 'send --help --json', 'rooms add -h --json', 'help rooms --json') {
            Use-TempHome {
                $r = Invoke-CliFixture $cmd @{Help = $null}
                Assert-ChildExit $r 3
                $r.Err | Should BeNullOrEmpty
                $r.Out | Should Match '^\{[^\r\n]+\}$'
                $r.Out | Should Not Match 'fixture|\.ps1|[A-Za-z]:\\'
                $obj = $r.Out | ConvertFrom-Json
                $obj.ok | Should Be $false
                $obj.exitCode | Should Be 3
                $obj.error | Should Match '[가-힣]'
                Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
            }
        }
    }

    It '명령별 부품이 없으면 파일 이름과 호출 위치를 숨긴다' {
        Use-TempHome {
            Assert-CliStopped (Invoke-CliFixture 'consent' @{Config = $null})
        }
    }

    It '예외 원문과 인자를 숨기고 기록에는 오류 종류만 한 번 남긴다' {
        Use-TempHome {
            $stub = 'function Test-ConsentRequiredFor($Argv) { throw [InvalidOperationException]::new("K23_BODY " + $Argv[1] + $PSScriptRoot) }'
            Assert-CliStopped (Invoke-CliFixture 'read K23_ROOM' @{Consent = $stub})
            $lines = @(Get-Content -LiteralPath (Join-Path (Get-KitPaths).LogsDir 'kakao.log') -Encoding UTF8)
            $lines.Count | Should Be 1
            $lines[0] | Should Match '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d \| error \| cli \| - \| type=InvalidOperationException$'
        }
    }

    It '기록 부품이 예외를 던져도 처음 오류와 기록 오류가 모두 노출되지 않는다' {
        Use-TempHome {
            $r = Invoke-CliFixture 'send' @{Consent = "throw 'K23_FIRST'"; Log = "throw 'K23_LOG'"}
            Assert-CliStopped $r
            Get-CliLines $r | Should BeExactly (Get-CliStopLines -Notice (Get-Msg -Key 'error.unexpected'))
        }
    }

    It '내보내기의 데이터 경로가 부적합하면 초기 로드 실패도 기록을 만들지 않는다' {
        Use-TempHome {
            Assert-CliStopped (Invoke-CliFixture 'EXPORT' @{Consent = "throw 'K23_FIRST'"} -UnsafeExport)
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It '최상위 오류의 세 중단 출력 모두 다음: 줄이 붙고 --json 의 next 와 같다(PATH 에 있으면 kakao, 없으면 .\kakao.cmd, 표 부품이 없어도)' {
        # 도움말·로그인 계열, 기록을 남기지 않는 명령(path·home), 그 밖의 명령이 라우터의 서로 다른 세 출력 지점이다.
        $cases = @(
            @{ Words = 'help'; Parts = @{ Help = $null } },
            @{ Words = 'home check'; Parts = @{} },
            @{ Words = 'path status'; Parts = @{ PathRegistry = "throw 'K23_PATH'" } },
            @{ Words = 'status'; Parts = @{} }
        )
        foreach ($case in $cases) {
            foreach ($noKitPath in $false, $true) {
                Use-TempHome {
                    $call = if ($noKitPath) { '.\kakao.cmd' } else { 'kakao' }
                    $r = Invoke-CliFixture $case.Words $case.Parts -NoKitPath:$noKitPath
                    Assert-CliStopped $r
                    @($r.Out -split "`r?`n").Count | Should Be 2
                    @($r.Out -split "`r?`n")[1] | Should BeExactly ('다음: ' + $call + ' status')
                    $j = Invoke-CliFixture ($case.Words + ' --json') $case.Parts -NoKitPath:$noKitPath
                    Assert-ChildExit $j 3
                    ($j.Out | ConvertFrom-Json).next | Should BeExactly ($call + ' status')
                }
            }
        }
        # 다음 명령 표(ErrorCodes)를 못 불러와도 사람 화면의 다음: 줄은 남는다.
        Use-TempHome {
            $r = Invoke-CliFixture 'version' @{ ErrorCodes = $null }
            Assert-CliStopped $r
            @($r.Out -split "`r?`n")[1] | Should BeExactly '다음: kakao status'
        }
    }

    It '점으로 불러올 때 라우터를 실행하거나 호출자를 종료하지 않는다' {
        Use-TempHome {
            $r = Invoke-CliFixture -DotSource
            Assert-ChildExit $r 0
            $r.Out | Should Be (Get-KitVersion)
            $r.Err | Should BeNullOrEmpty
        }
    }

    It '정상 버전 조회와 도움말 사용법 오류는 0과 1이고 Help 로드 실패도 기존 기록을 바꾸지 않는다' {
        Use-TempHome {
            Assert-ChildExit (Invoke-CliFixture 'version') 0
            Assert-ChildExit (Invoke-CliFixture 'help extra') 1
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
        Use-TempHome {
            # 1MB를 넘겨 기록을 한 줄이라도 쓰면 가장 오래된 파일까지 바뀌는 조건을 만든다.
            $dir = New-Item -ItemType Directory -Path (Get-KitPaths).LogsDir -Force
            $log = Join-Path $dir.FullName 'kakao.log'
            [IO.File]::WriteAllBytes($log, (New-Object byte[] 1048577))
            foreach ($n in 1, 2, 3) { [IO.File]::WriteAllText("$log.$n", "sample-$n") }
            $files = @($log, "$log.1", "$log.2", "$log.3")
            $before = (Get-FileHash -LiteralPath $files).Hash
            $r = Invoke-CliFixture 'HeLp' @{Consent = $null}
            Assert-CliStopped $r
            ((Get-FileHash -LiteralPath $files).Hash -join ',') | Should Be ($before -join ',')
            Get-CliLines $r | Should BeExactly (Get-CliStopLines)
        }
    }

    It '가짜 보내기의 전송 상태 불명 안내와 종료 2를 보존하고 재호출하지 않는다' {
        Use-TempHome {
            $r = Invoke-CliFixture 'send --room x --stdin' @{Config = 'function Assert-KitReady {}'
                SendCommand = 'function Invoke-SendCommand { Write-Host "전송 상태 불명"; return 2 }'}
            Assert-ChildExit $r 2
            $r.Out | Should Be '전송 상태 불명'
            $r.Err | Should BeNullOrEmpty
        }
    }

    It '명령이 반환한 환경 오류 3과 버전 잠금 4는 그대로 전달한다' {
        Use-TempHome {
            foreach ($code in 3, 4) {
                $r = Invoke-CliFixture 'consent' @{Config = ('function Invoke-ConsentCommand { Write-Host "처리됨"; return ' + $code + ' }')}
                Assert-ChildExit $r $code
                $r.Out | Should Be '처리됨'
            }
        }
    }

    # 전역 등록(PATH): 라우터가 하위 명령을 어떻게 나눠 주는지만 본다. 부품은 가짜이고 실제 레지스트리는 열지 않는다.
    It 'path status 는 동의 없이도 가짜 부품으로 넘어가고 add·remove 는 동의가 있고 --human 이 있을 때만 부품에 닿는다' {
        Use-TempHome {
            $stub = 'function Invoke-PathCommand { param([string[]]$Argv) Write-Host (''ARGV='' + ($Argv -join ''|'')); return 5 }'
            $consented = 'function Assert-KitReady {}'
            $r = Invoke-CliFixture 'path status' @{PathRegistry = $stub}
            Assert-ChildExit $r 5
            $r.Out | Should Be 'ARGV=status'
            $r = Invoke-CliFixture 'path add --human' @{PathRegistry = $stub; Config = $consented}
            Assert-ChildExit $r 5
            $r.Out | Should Be 'ARGV=add|--human'
            $r = Invoke-CliFixture 'path remove --human' @{PathRegistry = $stub; Config = $consented}
            $r.Out | Should Be 'ARGV=remove|--human'
            # 동의가 없으면(변경이라 면제가 아니다) 부품에 닿기 전에 멈춘다.
            $reach = 'function Invoke-PathCommand { param([string[]]$Argv) Write-Host (''ARGV='' + ($Argv -join ''|'')); return 0 }'
            foreach ($words in 'path add --human', 'path remove --human') {
                $r = Invoke-CliFixture $words @{PathRegistry = $reach}
                $r.Code | Should Not Be 0
                $r.Out | Should Not Match 'ARGV='
            }
            foreach ($words in 'path add', 'path remove') {
                $r = Invoke-CliFixture $words @{PathRegistry = $stub; Config = $consented}
                Assert-ChildExit $r 7
                (($r.Out -split '\r?\n')[0]) | Should Be (Get-Msg -Key 'error.humanOnly')
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'path 의 잘못된 하위 명령과 남는 인자는 사용법 오류(1)이고 부품을 부르지 않는다' {
        Use-TempHome {
            $stub = 'function Invoke-PathCommand { Write-Host ''CALLED''; return 0 }'
            foreach ($words in 'path', 'path list', 'path status extra', 'path add --human extra', 'path remove --HUMAN') {
                $r = Invoke-CliFixture $words @{PathRegistry = $stub}
                Assert-ChildExit $r 1
                $r.Out | Should Match '사용법'
                $r.Out | Should Not Match 'CALLED'
            }
            # 사람 전용 + --json 은 사용법 오류가 아니라 종료 7 의 JSON 오류다(부품은 부르지 않는다).
            $r = Invoke-CliFixture 'path add --json' @{PathRegistry = $stub}
            Assert-ChildExit $r 7
            ($r.Out | ConvertFrom-Json).code | Should BeExactly 'human.required'
            $r.Out | Should Not Match 'CALLED'
        }
    }

    It 'path status --json 은 동의 전에도 state 와 registered 만 담아 한 줄 JSON 으로 낸다' {
        Use-TempHome {
            $stub = 'function Get-KitPathSettings { return @{} }; function Get-KitPathStatusData { param($Settings) return [ordered]@{ state = ''registered''; registered = $true } }'
            $r = Invoke-CliFixture 'path status --json' @{PathRegistry = $stub}
            Assert-ChildExit $r 0
            $o = $r.Out | ConvertFrom-Json
            # R24·M1: stdout 에는 한 줄 봉투만, stderr 는 비어 있다.
            $r.Err | Should BeNullOrEmpty
            $r.Out | Should Match '\A\{[^\r\n]+\}\z'
            ($o.PSObject.Properties.Name -join ',') | Should Be 'schemaVersion,ok,exitCode,code,data,error,next,needsHuman,retry,retryable,warnings'
            $o.code | Should BeExactly 'ok'
            $o.ok | Should Be $true
            ($o.data.PSObject.Properties.Name -join ',') | Should Be 'state,registered'
            $o.data.state | Should Be 'registered'
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'path 는 명령 이름의 대소문자와 관계없이 status --json 이 종료 0 의 한 줄 JSON 이고, 하위 명령의 대소문자 틀림은 지금처럼 사용법 오류(1)다' {
        Use-TempHome {
            $stub = 'function Get-KitPathSettings { return @{} }; function Get-KitPathStatusData { param($Settings) return [ordered]@{ state = ''registered''; registered = $true } }; function Invoke-PathCommand { Write-Host ''CALLED''; return 0 }'
            foreach ($words in 'path status --json', 'Path status --json', 'PATH status --json', 'pAtH status --json') {
                $r = Invoke-CliFixture $words @{PathRegistry = $stub}
                Assert-ChildExit $r 0 -Label $words
                $r.Err | Should BeNullOrEmpty
                $r.Out | Should Match '\A\{[^\r\n]+\}\z'
                $o = $r.Out | ConvertFrom-Json
                $o.ok | Should Be $true
                $o.data.state | Should Be 'registered'
            }
            # 남는 인자가 있는 JSON 호출은 이름의 대소문자와 관계없이 같은 JSON 오류(1)다.
            $lower = Invoke-CliFixture 'path status extra --json' @{PathRegistry = $stub}
            Assert-ChildExit $lower 1
            foreach ($words in 'Path status extra --json', 'PATH status extra --json') {
                $r = Invoke-CliFixture $words @{PathRegistry = $stub}
                Assert-ChildExit $r 1
                $r.Out | Should Be $lower.Out
                ($r.Out | ConvertFrom-Json).ok | Should Be $false
            }
            foreach ($words in 'path STATUS --json', 'Path Status --json', 'PATH STATUS') {
                $r = Invoke-CliFixture $words @{PathRegistry = $stub}
                Assert-ChildExit $r 1 -Label $words
                $r.Out | Should Not Match 'CALLED'
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'path status --json 이 읽기에 실패하면 고정 문구와 종료 3 이고, 사용법이 틀리면 JSON 오류 1 이다' {
        Use-TempHome {
            $stub = 'function Get-KitPathSettings { return @{} }; function Get-KitPathStatusData { param($Settings) throw ''secret C:\\x\\y'' }'
            $r = Invoke-CliFixture 'path status --json' @{PathRegistry = $stub}
            Assert-ChildExit $r 3
            $o = $r.Out | ConvertFrom-Json
            $o.ok | Should Be $false
            $o.error | Should Be (Get-Msg -Key 'path.failed')
            $r.Out | Should Not Match 'secret'
            $r = Invoke-CliFixture 'path status --json --json' @{PathRegistry = $stub}
            Assert-ChildExit $r 1
            ($r.Out | ConvertFrom-Json).ok | Should Be $false
            $r = Invoke-CliFixture 'path status extra --json' @{PathRegistry = $stub}
            Assert-ChildExit $r 1
            ($r.Out | ConvertFrom-Json).error | Should Match 'kakao path status \[--json\]'
        }
    }
}

Describe 'CLI 계층 도움말은 보기만 하는 명령이라 동의·기록·파일이 필요 없다' {
    It '모든 명령의 --help 와 -h 는 동의 없이 종료 0 이고 데이터 폴더도 기록도 만들지 않는다' {
        Use-TempHome {
            foreach ($name in 'version', 'status', 'rooms', 'open', 'export', 'read', 'search', 'send', 'consent', 'menu', 'uninstall', 'path', 'home', 'login', 'update', 'help') {
                foreach ($flag in '--help', '-h') {
                    $r = Invoke-CliFixture ($name + ' ' + $flag)
                    Assert-ChildExit $r 0
                    $r.Err | Should BeNullOrEmpty
                    $r.Out | Should Not BeNullOrEmpty
                    $r.Out | Should Not Match '예상하지 못한 오류|동의가 필요'
                }
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'kakao 단독은 입문 안내와 종료 0 이고, --version 은 version 과 같은 출력·종료이며 둘 다 파일을 만들지 않는다' {
        Use-TempHome {
            $bare = Invoke-CliFixture ''
            Assert-ChildExit $bare 0
            $bare.Out | Should Match 'kakao help'
            $v = Invoke-CliFixture 'version'
            $alias = Invoke-CliFixture '--version'
            Assert-ChildExit $alias $v.Code
            $alias.Out | Should Be $v.Out
            $alias.Out | Should Match 'updateCheck|새 버전|kakao update'
            (Invoke-CliFixture 'version --json').Out | Should Be (Invoke-CliFixture '--version --json').Out
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }
}

Describe '쓰기가 막힌 환경(읽기 전용 샌드박스)에서도 기본 예외 로드와 동의 판정이 정상 동작한다' {
    It 'Errors.ps1 은 %TEMP% 에 임시 파일을 쓰는 Add-Type 을 쓰지 않고, 반복 로드에도 예외 타입이 유지된다' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\src\lib\Errors.ps1'), [System.Text.Encoding]::UTF8)
        $src | Should Not Match 'Add-Type'
        . (Join-Path $PSScriptRoot '..\src\lib\Errors.ps1')
        $t1 = [KakaoKitException]
        . (Join-Path $PSScriptRoot '..\src\lib\Errors.ps1')
        $t2 = [KakaoKitException]
        [object]::ReferenceEquals($t1, $t2) | Should Be $true
        (New-Object KakaoGuardException 'g') -is [KakaoKitException] | Should Be $true
        (New-Object KakaoClipboardException 'c') -is [KakaoKitException] | Should Be $true
    }

    It '임시 폴더(%TEMP%)와 KAKAO_KIT_HOME 쓰기가 막힌 환경에서도 read --json 은 internal.unexpected(3) 대신 consent.required(5)를 낸다' {
        $tmpRoot = Join-Path $env:TEMP ('kakao-ro-cli-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $roTemp = Join-Path $tmpRoot 'rotemp'
        $roHome = Join-Path $tmpRoot 'rohome'
        New-Item -ItemType Directory -Force -Path $roTemp, $roHome | Out-Null
        $me = "$env:USERDOMAIN\$env:USERNAME"
        $oldHome = $env:KAKAO_KIT_HOME; $oldTemp = $env:TEMP; $oldTmp = $env:TMP
        try {
            & icacls $roTemp /deny "${me}:(OI)(CI)(W)" | Out-Null
            $LASTEXITCODE | Should Be 0
            & icacls $roHome /deny "${me}:(OI)(CI)(W)" | Out-Null
            $LASTEXITCODE | Should Be 0
            foreach ($roDir in @($roTemp, $roHome)) {
                $probe = Join-Path $roDir 'probe.tmp'
                $writeBlocked = $false
                try {
                    [System.IO.File]::WriteAllText($probe, 'x')
                }
                catch [System.UnauthorizedAccessException] {
                    $writeBlocked = $true
                }
                $writeBlocked | Should Be $true
                (Test-Path -LiteralPath $probe) | Should Be $false
            }
            $env:KAKAO_KIT_HOME = $roHome
            $env:TEMP = $roTemp
            $env:TMP = $roTemp
            $cli = Join-Path $PSScriptRoot '..\src\kakao.ps1'
            $outJson = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli read --room 테스트방 --json 2>&1
            $codeJson = $LASTEXITCODE
            $codeJson | Should Be 5
            $parsed = (($outJson -join "
").Trim() | ConvertFrom-Json)
            $parsed.ok | Should Be $false
            $parsed.exitCode | Should Be 5
            $parsed.code | Should BeExactly 'consent.required'
            $parsed.needsHuman | Should BeExactly 'consent'
            $outPlain = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli read --room 테스트방 2>&1
            $LASTEXITCODE | Should Be 5
            ($outPlain -join "
") | Should Match '사용 동의'
            $outRooms = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli rooms list --json 2>&1
            $LASTEXITCODE | Should Be 0
            (($outRooms -join "
").Trim() | ConvertFrom-Json).ok | Should Be $true
        }
        finally {
            if ($null -eq $oldHome) { Remove-Item Env:KAKAO_KIT_HOME -ErrorAction SilentlyContinue } else { $env:KAKAO_KIT_HOME = $oldHome }
            $env:TEMP = $oldTemp; $env:TMP = $oldTmp
            & icacls $roTemp /remove:d $me | Out-Null
            & icacls $roHome /remove:d $me | Out-Null
            Remove-Item -Recurse -Force $tmpRoot -ErrorAction SilentlyContinue
        }
    }
}

Describe '모르는 명령 --json 과 사람/방 안내 문구 (K-088)' {
    It '모르는 명령에 --json 을 붙이면 종료 1과 usage.unknownCommand JSON 한 줄을 내고, --json 이 없으면 평문으로 안내한다' {
        $tmpHome = Join-Path $env:TEMP ('kakao-k088-unk-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $tmpHome | Out-Null
        $oldHome = $env:KAKAO_KIT_HOME
        try {
            $env:KAKAO_KIT_HOME = $tmpHome
            $cli = Join-Path $PSScriptRoot '..\src\kakao.ps1'
            $outJson = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli unknowncmd --json 2>&1
            $LASTEXITCODE | Should Be 1
            $rawJson = ($outJson -join "`n").Trim()
            $rawJson | Should Not Match 'unknowncmd'
            $doc = $rawJson | ConvertFrom-Json
            $doc.ok | Should Be $false
            $doc.exitCode | Should Be 1
            $doc.code | Should BeExactly 'usage.unknownCommand'
            $doc.retry | Should BeExactly 'never'
            $doc.retryable | Should Be $false
            $doc.next | Should Match 'help'

            $outPlain = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli unknowncmd 2>&1
            $LASTEXITCODE | Should Be 1
            $rawPlain = ($outPlain -join "`n").Trim()
            $rawPlain | Should Match '알 수 없는 명령입니다'
            $rawPlain.StartsWith('{') | Should Be $false
        }
        finally {
            if ($null -eq $oldHome) { Remove-Item Env:KAKAO_KIT_HOME -ErrorAction SilentlyContinue } else { $env:KAKAO_KIT_HOME = $oldHome }
            Remove-Item -Recurse -Force $tmpHome -ErrorAction SilentlyContinue
        }
    }

    It '동의 후 rooms add 를 --human 없이 부르면 평문 종료 7과 함께 다음 줄에 --human 형태를 안내한다' {
        $tmpHome = Join-Path $env:TEMP ('kakao-k088-rm-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $tmpHome | Out-Null
        $oldHome = $env:KAKAO_KIT_HOME
        try {
            $env:KAKAO_KIT_HOME = $tmpHome
            Set-TestConsent
            $cli = Join-Path $PSScriptRoot '..\src\kakao.ps1'
            $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli rooms add 테스트방 --type normal 2>&1
            $LASTEXITCODE | Should Be 7
            $text = ($out -join "`n")
            $text | Should Match '사람이 직접 해야 합니다'
            $text | Should Match '다음: .*rooms add <방 이름> --type normal --human'
            $text | Should Not Match '테스트방'
        }
        finally {
            if ($null -eq $oldHome) { Remove-Item Env:KAKAO_KIT_HOME -ErrorAction SilentlyContinue } else { $env:KAKAO_KIT_HOME = $oldHome }
            Remove-Item -Recurse -Force $tmpHome -ErrorAction SilentlyContinue
        }
    }

    It '허용 목록에 없는 방으로 send --dry-run 을 부르면 평문·JSON 모두 --type 이 든 rooms add --human 뒤 rooms set --human 순서를 안내하고 안내대로 쳐도 사용법 오류가 아니다 (PATH 에 키트 폴더가 없을 때와 있을 때 각각)' {
        $tmpHome = Join-Path $env:TEMP ('kakao-k088-snd-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $tmpHome | Out-Null
        $msgFile = Join-Path $tmpHome 'msg.txt'
        [System.IO.File]::WriteAllText($msgFile, 'hello', [System.Text.UTF8Encoding]::new($false))
        $oldHome = $env:KAKAO_KIT_HOME
        $oldPath = $env:PATH
        try {
            $env:KAKAO_KIT_HOME = $tmpHome
            Set-TestConsent
            $cli = Join-Path $PSScriptRoot '..\src\kakao.ps1'
            # 호출 이름은 Paths.ps1 규칙 그대로: PATH 에 키트 폴더가 있으면 kakao, 없으면 .\kakao.cmd. 두 경우를 각각 만든다.
            $rootNorm = $kitRoot.TrimEnd('\')
            $others = @(([string]$oldPath).Split(';') | Where-Object { $_.Trim().Trim('"').TrimEnd('\') -ine $rootNorm })
            foreach ($callCase in @(@{ OnPath = $false; Call = '.\kakao.cmd' }, @{ OnPath = $true; Call = 'kakao' })) {
                $env:PATH = if ($callCase.OnPath) { (@($rootNorm) + $others) -join ';' } else { $others -join ';' }
                $call = [regex]::Escape($callCase.Call)
                $sentence = '사람만 직접 입력합니다: ' + $call + ' rooms add <방> --type <open\|self\|normal> --human, 그 뒤 ' + $call + ' rooms set <방> <권한> <on\|off> --human'
                $outPlain = Invoke-CliSendWithLockRetry { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli send --room 테스트방 --file $msgFile --attempt-id k088_01 --dry-run 2>&1; @{ Exit = $LASTEXITCODE; Out = ($o -join "`n") } }
                Assert-ChildExit $outPlain 6
                $outPlain.Out | Should Match $sentence

                $outJson = Invoke-CliSendWithLockRetry { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli send --room 테스트방 --file $msgFile --attempt-id k088_02 --dry-run --json 2>&1; @{ Exit = $LASTEXITCODE; Out = ($o -join "`n") } }
                Assert-ChildExit $outJson 6
                $doc = ($outJson.Out.Trim() | ConvertFrom-Json)
                $doc.ok | Should Be $false
                $doc.exitCode | Should Be 6
                $doc.code | Should BeExactly 'permission.denied'
                $doc.next | Should Match $sentence

                # 안내 문장을 그대로 치되 --human 만 뺀다(AI 호출 모양). 사용법 오류(종료 1)가 아니라 사람 전용 거절(종료 7)이어야 한다.
                foreach ($step in @(($callCase.Call + ' rooms add <방> --type <open|self|normal> --human'), ($callCase.Call + ' rooms set <방> <권한> <on|off> --human'))) {
                    $doc.next.Contains($step) | Should Be $true
                    $argText = (($step.Substring($callCase.Call.Length + 1) -replace ' --human$', '') -replace '<open\|self\|normal>', 'normal') -replace '<on\|off>', 'on'
                    $argText = ($argText -replace '<권한>', 'aiRead') -replace '<방>', '시험방'
                    $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $cli ($argText -split ' ') 2>&1
                    $LASTEXITCODE | Should Be 7
                }
            }
        }
        finally {
            $env:PATH = $oldPath
            if ($null -eq $oldHome) { Remove-Item Env:KAKAO_KIT_HOME -ErrorAction SilentlyContinue } else { $env:KAKAO_KIT_HOME = $oldHome }
            Remove-Item -Recurse -Force $tmpHome -ErrorAction SilentlyContinue
        }
    }
}

# 위 도우미 자체의 시험: 가짜 호출과 가짜 기다림만 쓰므로 실제 잠금·자식 프로세스·시간이 필요 없다.
Describe 'CLI 시험 도우미: 보내기 잠금 충돌 재시도' {
    $locked = Get-Msg -Key 'guard.locked'
    $noWait = { param($ms) }

    It '종료 6 은 다시 부르지 않고 그대로 돌려준다' {
        $script:calls = 0
        $r = Invoke-CliSendWithLockRetry { $script:calls++; @{ Exit = 6; Out = '거절' } } -Sleep $noWait
        $r.Exit | Should Be 6
        $r.LockRetries | Should Be 0
        $script:calls | Should Be 1
    }

    It '종료 2 와 잠금 문구가 두 번 나온 뒤 6 이 나오면 두 번만 다시 부르고 횟수를 남긴다' {
        $script:calls = 0
        $before = $script:CliLockRetryTotal
        $r = Invoke-CliSendWithLockRetry { $script:calls++; if ($script:calls -le 2) { @{ Exit = 2; Out = $locked } } else { @{ Exit = 6; Out = '거절' } } } -Sleep $noWait 3>$null
        $r.Exit | Should Be 6
        $r.LockRetries | Should Be 2
        $script:calls | Should Be 3
        ($script:CliLockRetryTotal - $before) | Should Be 2
    }

    It '잠금이 끝내 안 풀리면 다시 부르기는 5번에서 멈추고 종료 2 를 그대로 돌려줘 시험이 실패하게 둔다' {
        $script:calls = 0
        $r = Invoke-CliSendWithLockRetry { $script:calls++; @{ Exit = 2; Out = $locked } } -Sleep $noWait 3>$null
        $r.Exit | Should Be 2
        $r.LockRetries | Should Be 5
        $script:calls | Should Be 6
    }

    It '종료 2 라도 잠금 문구가 아니면, 다른 종료 코드는 문구가 있어도 다시 부르지 않는다' {
        foreach ($case in @{ Exit = 2; Out = '다른 이유로 종료 2' }, @{ Exit = 3; Out = $locked }, @{ Exit = 4; Out = $locked }, @{ Exit = 7; Out = $locked }, @{ Exit = 0; Out = $locked }) {
            $script:calls = 0
            $c = $case
            $r = Invoke-CliSendWithLockRetry { $script:calls++; $c.Clone() } -Sleep $noWait
            $r.Exit | Should Be $case.Exit
            $r.LockRetries | Should Be 0
            $script:calls | Should Be 1
        }
    }

    It '기다림 간격과 횟수를 정한 값 그대로 쓴다(5번, 번마다 정확히 600 ms)' {
        $script:waits = @()
        $r = Invoke-CliSendWithLockRetry { @{ Exit = 2; Out = $locked } } -Sleep { param($ms) $script:waits += $ms } 3>$null
        $script:waits.Count | Should Be 5
        (@($script:waits | Select-Object -Unique)).Count | Should Be 1
        @($script:waits | Where-Object { [int]$_ -ne 600 }).Count | Should Be 0   # 기다림은 정확히 600 ms
    }
}

# 종료 코드가 어긋났을 때의 실패 메시지(_Load.ps1 의 Assert-ChildExit). 가짜 결과와 가짜 조회만 쓴다(자식 프로세스·실제 이벤트 기록 없음).
Describe 'CLI 시험 도우미: 자식 종료 코드 어긋남 메시지' {
    $quick = { '100'; '0' }

    It '오류 글의 원문은 옮기지 않고 정해 둔 분류만 남긴다' {
        $leak = 'Fixture|Private|FIXTURE|1234ABCD|8FEDCBA9'
        $unknown = 'C:\Fixture\Example.PrivateError 0x1234ABCD HRESULT: 8FEDCBA9 PrivateOutOfMemoryException FIXTURE_ROOM'
        $m = (Get-ThrownError { Assert-ChildExit @{ Code = 1; Out = $unknown; Err = $unknown } 0 -MemoryQuery $quick }).Message
        $m | Should Match '기대 0, 실제 1 .* 오류 분류: 기타 \| 가상 메모리 여유 100MB, .* 0건$'
        $m | Should Not Match $leak
        # 표준 오류를 합쳐 받은 결과도 같다.
        $m = (Get-ThrownError { Assert-ChildExit @{ Exit = 1; Out = $unknown } 0 -MemoryQuery $quick }).Message
        $m | Should Match 'stderr \?자 \| 오류 분류: 기타 '
        $m | Should Not Match $leak
        # 알려진 형식·번호는 고정 이름으로 바뀐다. 시작 실패 글처럼 글자 사이에 0 이 끼어도 찾는다.
        $native = (('HRESULT 800705AF'.ToCharArray()) -join "`0") + ' System.OutOfMemoryException C:\Fixture\Example.PrivateError'
        $m = (Get-ThrownError { Assert-ChildExit @{ Code = -65536; Out = ''; Err = $native } 0 -MemoryQuery $quick }).Message
        $m | Should Match '실제 -65536 .* 오류 분류: 메모리부족,페이징파일부족\(0x800705AF\) \|'
        $m | Should Not Match $leak
        # 조회가 글을 돌려줘도 숫자가 아니면 옮기지 않는다.
        $m = (Get-ThrownError { Assert-ChildExit @{ Code = 1; Out = ''; Err = '' } 0 -MemoryQuery { 'C:\Fixture'; 'FIXTURE' } }).Message
        $m | Should Match '오류 분류: 없음 \| 가상 메모리 여유 \?MB, .* \?건$'
        $m | Should Not Match $leak
    }

    It '진단이 늦거나 실패해도 기대·실제 종료 코드는 남고 판정은 그대로다' {
        $failed = @{ Code = 3; Out = ''; Err = '' }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $m = (Get-ThrownError { Assert-ChildExit $failed 0 -MemoryQuery { param($Since) Start-Sleep -Seconds 30; '1'; '0' } -QueryTimeoutMs 300 }).Message
        $watch.Elapsed.TotalSeconds -lt 20 | Should Be $true
        $m | Should Match '기대 0, 실제 3 .* 메모리 조회 시간 초과$'
        $m = (Get-ThrownError { Assert-ChildExit $failed 0 -MemoryQuery { throw 'C:\Fixture\Example.PrivateError' } }).Message
        $m | Should Match '기대 0, 실제 3 .* 메모리 조회 실패$'
        $m | Should Not Match 'Fixture|Private'
        # 결과 모양이 달라도 통과시키지 않는다.
        (Get-ThrownError { Assert-ChildExit $true 0 -MemoryQuery $quick }).Message | Should Match '기대 0, 실제 \? '
        # 맞으면 진단을 돌리지 않고 지나간다.
        Get-ThrownError { Assert-ChildExit @{ Code = 0 } 0 -MemoryQuery { throw 'must not run' } } | Should BeNullOrEmpty
        # 진단 전체가 실패해도 종료 코드는 남는다.
        Mock Get-ChildExitDetail { throw 'C:\Fixture\Example.PrivateError' }
        (Get-ThrownError { Assert-ChildExit $failed 0 }).Message | Should BeExactly '자식 종료 코드 어긋남: 기대 0, 실제 3 | 진단 실패'
    }
}

# 화면에 나가는 "kakao <명령>" 글귀는 모두 Convert-KitCallText 를 거쳐 지금 부르는 이름으로 나가야 한다(PATH 에 키트 폴더가 없으면 .\kakao.cmd).
# 실제 명령을 별도 프로세스로 돌려 본다. 카카오톡·방 창에 닿는 입력은 없고(동의 전에 멈추거나, 인자 오류·사람 전용 안내로 끝나는 호출만), 가짜 KAKAO_KIT_HOME 만 쓴다.
Describe 'CLI 화면 글귀: kakao <명령> 은 모두 지금 부르는 이름으로 바뀌어 나간다' {
    $words = 'version|status|rooms|open|export|read|search|send|consent|menu|uninstall|path|home|login|update|help|--version|--help'
    $bare = '(?<![\w.\\-])kakao (?=(?:' + $words + ')(?![\w-])|<명령>|\{0\})'
    # 진입점 kakao.cmd 를 실제로 부른다. 자식 PATH 에서는 제품과 같은 판정(Test-KitFolderOnPath)으로 키트 폴더 항목을 모두 빼서 호출 이름이 .\kakao.cmd 가 되게 한다.
    # 시간이 넘으면 이 시험이 시작한 그 자식(과 그 아래 프로세스)만 끝내고 끝났는지 확인한 뒤 실패로 알린다.
    function Invoke-CliText([string]$Words) {
        $parts = @($env:PATH -split ';' | Where-Object { $_ -and -not (Test-KitFolderOnPath -PathValue $_ -KitRoot $kitRoot) })
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.Arguments = '/d /c ""' + (Join-Path $kitRoot 'kakao.cmd') + '" ' + $Words + '"'
        $psi.WorkingDirectory = $kitRoot
        $psi.UseShellExecute = $false
        $psi.EnvironmentVariables['PATH'] = ($parts -join ';')
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $psi.RedirectStandardOutput = $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
        $proc = [Diagnostics.Process]::Start($psi)
        try {
            $proc.StandardInput.Close()
            $out = $proc.StandardOutput.ReadToEndAsync()
            $err = $proc.StandardError.ReadToEndAsync()
            if (-not $proc.WaitForExit(30000)) {
                & taskkill.exe /T /F /PID $proc.Id 2>&1 | Out-Null
                $ended = $proc.WaitForExit(10000)
                throw ('kakao 가 30초 안에 끝나지 않아 시험이 시작한 자식을 끝냈다(끝남 확인: ' + $ended + ')')
            }
            $proc.WaitForExit()
            return @{ Words = $Words; Exit = $proc.ExitCode; Out = $out.Result.Trim(); Err = $err.Result }
        }
        finally { $proc.Dispose() }
    }
    # 안 바꾸고 그대로 두는 화면 글은 두 개뿐이다(첫 줄 사용법 제목과 등록 완료 문구, 본문이 이미 두 이름을 같이 적는다). 더 늘면 이 시험이 알려 준다.
    It 'Get-Msg 가 바꾸지 않고 두는 키는 help.title 과 path.add.done 두 개뿐이다' {
        $src = [IO.File]::ReadAllText((Join-Path $kitLibDir 'Messages.ko.ps1'), [Text.Encoding]::UTF8)
        $m = [regex]::Match($src, '\$Key -cnotin ([^\r\n]+?) -and \(Test-Path -Path Function:\\Convert-KitCallText\)')
        $m.Success | Should Be $true
        (($m.Groups[1].Value -split ',' | ForEach-Object { $_.Trim().Trim("'") }) -join '|') | Should BeExactly 'help.title|path.add.done'
    }
    # 사례마다: 종료 코드, 출력 모양(사람 글은 비어 있지 않은 화면 글, --json 은 한 줄 봉투)을 확인하고, 바뀌지 않은 kakao <명령> 이 없음을 본다.
    # Next 가 참이면 그 화면(JSON 은 next 칸)에 바뀐 이름(.\kakao.cmd )이 실제로 나와야 한다.
    # 실제 설치 정보(레지스트리)·카카오톡 프로세스를 읽는 status 는 여기서 돌리지 않는다(안내 글귀는 ErrorUx.Tests 와 위 전수 검사가 본다).
    function Assert-CliTextCase($Case) {
        $r = Invoke-CliText $Case.W
        $label = $Case.W + ' (종료 ' + $r.Exit + ')'
        if ($r.Exit -ne $Case.E) { return $label + ': 종료 코드가 ' + $Case.E + ' 이어야 한다' }
        if ($r.Err -match $bare) { return $label + ': 오류 출력에 바뀌지 않은 kakao <명령>' }
        if ($Case.Json) {
            if ($r.Out.Contains("`n") -or $r.Err.Trim().Length -gt 0) { return $label + ': 한 줄 봉투가 아니다' }
            try { $o = $r.Out | ConvertFrom-Json } catch { return $label + ': JSON 이 아니다' }
            if ([int]$o.exitCode -ne $Case.E) { return $label + ': 봉투 exitCode 불일치' }
            if ([bool]$o.ok -ne ($Case.E -eq 0)) { return $label + ': 봉투 ok 불일치' }
            $texts = @([string]$o.next, [string]$o.error)
            foreach ($t in $texts) { if ($t -match $bare) { return $label + ': JSON 칸에 바뀌지 않은 kakao <명령>' } }
            if ($Case.Next -and -not ([string]$o.next).Contains('.\kakao.cmd ')) { return $label + ': next 칸에 .\kakao.cmd 가 없다' }
        }
        else {
            if ($r.Out.Length -eq 0 -and $r.Err.Trim().Length -eq 0) { return $label + ': 화면 글이 비어 있다' }
            if ($r.Out -match $bare) { return $label + ': 화면에 바뀌지 않은 kakao <명령>' }
            if ($Case.Next -and -not (($r.Out + "`n" + $r.Err).Contains('.\kakao.cmd '))) { return $label + ': 화면에 .\kakao.cmd 가 없다' }
        }
        return $null
    }
    It '동의 전과 동의 후, 사람 글과 --json 모두 종료 코드·출력 모양이 맞고 바뀌지 않은 kakao <명령> 이 없다' {
        $before = @(
            @{ W = 'rooms list'; E = 0 }, @{ W = 'rooms list --json'; E = 0; Json = $true }
            @{ W = 'read nosuchroom'; E = 5; Next = $true }, @{ W = 'read nosuchroom --json'; E = 5; Json = $true; Next = $true }
            @{ W = 'open nosuchroom'; E = 1 }, @{ W = 'export nosuchroom'; E = 5; Next = $true }
            @{ W = 'search aaa'; E = 5 }, @{ W = 'send --room nosuchroom --dry-run'; E = 1 }
            @{ W = 'uninstall'; E = 0 }, @{ W = 'consent bogus'; E = 1 }
        )
        $after = @(
            @{ W = 'help rooms'; E = 0 }, @{ W = 'help send'; E = 0 }, @{ W = 'help path --json'; E = 0; Json = $true }
            @{ W = 'rooms --json'; E = 1; Json = $true; Next = $true }, @{ W = 'rooms bogus'; E = 1; Next = $true }
            @{ W = 'rooms add x --type normal'; E = 7 }, @{ W = 'rooms set x aiRead on'; E = 7 }
            @{ W = 'open'; E = 1; Next = $true }, @{ W = 'open --json'; E = 1; Json = $true; Next = $true }
            @{ W = 'read'; E = 1; Next = $true }, @{ W = 'search'; E = 1; Next = $true }, @{ W = 'search --limit 0 aaa'; E = 1 }
            @{ W = 'export'; E = 1; Next = $true }, @{ W = 'send'; E = 1; Next = $true }
            @{ W = 'send resolve --room nosuchroom'; E = 7 }, @{ W = 'consent bogus'; E = 1; Next = $true }
            @{ W = 'menu bogus'; E = 1 }, @{ W = 'uninstall bogus'; E = 1 }, @{ W = 'path add'; E = 7 }, @{ W = 'path remove'; E = 7 }
            @{ W = 'path bogus'; E = 1 }, @{ W = 'home bogus'; E = 1 }, @{ W = 'login bogus'; E = 1 }, @{ W = 'update bogus'; E = 1 }
            @{ W = 'zzz'; E = 1; Next = $true }, @{ W = 'zzz --json'; E = 1; Json = $true; Next = $true }
        )
        $acc = @{ Bad = @(); Total = 0 }   # Use-TempHome 안(자식 범위)에서도 모이게 해시에 둔다
        Use-TempHome {
            foreach ($c in $before) { $acc.Total++; $m = Assert-CliTextCase $c; if ($m) { $acc.Bad += $m } }
        }
        Use-TempHome {
            Set-TestConsent
            foreach ($c in $after) { $acc.Total++; $m = Assert-CliTextCase $c; if ($m) { $acc.Bad += $m } }
        }
        ($acc.Bad -join ' / ') | Should BeNullOrEmpty
        $acc.Total | Should Be ($before.Count + $after.Count)
    }
}
