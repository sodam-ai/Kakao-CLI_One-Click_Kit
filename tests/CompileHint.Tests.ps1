$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'HomeCheck')
. (Join-Path $here '_Load.ps1')

# C# 부품 컴파일 실패 안내: 컴파일(Add-Type)이 실패하면 첫 예외는 그대로 두고 화면 안내(와 --json 의 next)만 임시 폴더(TEMP) 안내로 바뀐다.
# 실패는 Add-Type 을 가로채는 함수로 흉내 낸다: 진짜 컴파일을 하지 않으므로 TEMP 에 아무것도 쓰지 않고, 실제 레지스트리·데스크톱·클립보드·카카오톡에 닿지 않는다.
# 제품 코드에는 시험용 틈이 없다(환경 변수·전역 변수 없음). 보내기·내보내기 같은 실제 명령은 부품을 불러오다 멈추므로 입력까지 가지 않는다.
$script:FakeSecret = 'k132secretpath'

# 자식 프로세스(새 PowerShell)에서 라우터를 돌린다. 컴파일형 Add-Type 만 실패하게 가로채고 -AssemblyName 형은 그대로 보낸다.
# 키트 폴더(KitRoot)는 진짜 저장소이거나 일부 부품을 바꾼 임시 사본이다. 데이터 폴더는 이 프로세스의 임시 KAKAO_KIT_HOME 을 물려받는다.
function Invoke-CompileCli {
    param([string]$KitRoot, [string]$Words, [switch]$FailCompile, [string]$Stdin = 'K132_body', [string]$LocalAppData, [switch]$NoopCompile)
    $work = Split-Path -Parent $env:KAKAO_KIT_HOME
    $entry = Join-Path $KitRoot 'src\kakao.ps1'
    $harness = Join-Path $work 'harness.ps1'
    $lines = @()
    if ($FailCompile) {
        $lines += ('function global:Add-Type { if ($args -contains ''-AssemblyName'') { Microsoft.PowerShell.Utility\Add-Type @args } else { throw (New-Object System.InvalidOperationException (''fake compile failure at C:\' + $script:FakeSecret + '\x'')) } }')
    }
    if ($NoopCompile) {
        $lines += 'function global:Add-Type { if ($args -contains ''-AssemblyName'') { Microsoft.PowerShell.Utility\Add-Type @args } }'
    }
    $lines += ('& ''' + $entry + ''' @args')
    $lines += 'exit $LASTEXITCODE'
    [System.IO.File]::WriteAllText($harness, ($lines -join "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.WorkingDirectory = $work
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $harness + '" ' + $Words
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $psi.EnvironmentVariables['TEMP'] = $work; $psi.EnvironmentVariables['TMP'] = $work
    if ($LocalAppData) { $psi.EnvironmentVariables['LOCALAPPDATA'] = $LocalAppData }
    $proc = [Diagnostics.Process]::Start($psi)
    try {
        $out = $proc.StandardOutput.ReadToEndAsync()
        $err = $proc.StandardError.ReadToEndAsync()
        $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($Stdin)
        $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
        $proc.StandardInput.Close()
        if (-not $proc.WaitForExit(60000)) { try { $proc.Kill() } catch { }; throw '자식 프로세스가 60초 안에 끝나지 않았습니다.' }
        return @{ Code = $proc.ExitCode; Out = $out.Result.Trim(); Err = $err.Result }
    }
    finally { $proc.Dispose() }
}

# 일부 부품을 바꾼 키트 사본(src, config)을 임시 폴더에 만든다. Win32 를 일반 오류를 던지는 부품으로 바꾸면 "컴파일 실패가 아닌" 같은 자리의 멈춤을 볼 수 있다.
function New-KitCopy {
    param([switch]$PlainWin32Failure, [hashtable]$Replace = @{})
    $dir = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'kitcopy'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $kitRoot 'src') -Destination $dir -Recurse -Force
    if (Test-Path -LiteralPath (Join-Path $kitRoot 'config')) { Copy-Item -LiteralPath (Join-Path $kitRoot 'config') -Destination $dir -Recurse -Force }
    if ($PlainWin32Failure) { [System.IO.File]::WriteAllText((Join-Path $dir 'src\lib\Win32.ps1'), "throw 'plain failure C:\$script:FakeSecret'", (New-Object System.Text.UTF8Encoding($true))) }
    foreach ($name in $Replace.Keys) { [System.IO.File]::WriteAllText((Join-Path $dir ('src\lib\' + $name)), $Replace[$name], (New-Object System.Text.UTF8Encoding($true))) }
    return $dir
}

# 이 파일의 시험은 실제 TMP/TEMP(이 PC 의 시스템 임시 폴더일 수 있다)를 쓰지 않는다: 폴더·자식 스크립트·키트 사본은 모두 명시한 시험 뿌리(공용 문서 폴더, 안 되면 tests 폴더) 아래에만 만든다.
# 자식 프로세스에도 그 폴더를 TEMP/TMP 로 준다(Invoke-CompileCli).
function Use-IsolatedHome {
    param([scriptblock]$Body)
    Use-TempHome -Body $Body -Roots @([Environment]::GetFolderPath('CommonDocuments'), $here)
}

$script:Hint = Get-Msg -Key 'error.compileHint'
$script:SendJson = 'send --room R1 --stdin --dry-run --json'
$script:SendHuman = 'send --room R1 --stdin --dry-run'
$script:EnvelopeFields = 'schemaVersion,ok,exitCode,code,data,error,next,needsHuman,retry,retryable,warnings'

Describe 'CompileHint: 도우미 Add-KitCompiledType' {
    It '컴파일은 한 번만 하고, 실패하면 첫 예외 그대로 다시 던지며 예외에는 고정 낱말 표시 하나만 붙고 TEMP·TMP 는 그대로다' {
        $tempBefore = $env:TEMP; $tmpBefore = $env:TMP
        $calls = @{ n = 0 }
        $first = New-Object System.InvalidOperationException ('fake C:\' + $script:FakeSecret)
        function Add-Type { $calls.n++; throw $first }
        $caught = $null
        try { Add-KitCompiledType -Stage 'Win32' -Definition @{ TypeDefinition = 'class X {}' } } catch { $caught = $_.Exception }
        $calls.n | Should Be 1
        [object]::ReferenceEquals($caught, $first) | Should Be $true
        @($caught.Data.Keys).Count | Should Be 1
        $caught.Data['kitCompileStage'] | Should BeExactly 'Win32'
        (Get-KitCompileStage -Exception $caught) | Should BeExactly 'Win32'
        $env:TEMP | Should BeExactly $tempBefore
        $env:TMP | Should BeExactly $tmpBefore
    }
    It '고정 목록에 없는 낱말은 "-" 로 적고, 있는 네 낱말은 그대로 적는다' {
        function Add-Type { throw (New-Object System.InvalidOperationException 'x') }
        foreach ($pair in @(@('Win32', 'Win32'), @('HomeCheck', 'HomeCheck'), @('SendCommand', 'SendCommand'), @('UninstallRun', 'UninstallRun'), @(('C:\' + $script:FakeSecret), '-'), @('win32', '-'), @('Win32 ', '-'))) {
            $caught = $null
            try { Add-KitCompiledType -Stage $pair[0] -Definition @{ TypeDefinition = 'x' } } catch { $caught = $_.Exception }
            (Get-KitCompileStage -Exception $caught) | Should BeExactly $pair[1]
            ([string]$caught.Data['kitCompileStage']).Contains($script:FakeSecret) | Should Be $false
        }
    }
    It '컴파일이 성공하면 아무 표시도 없고, 컴파일과 무관한 예외는 컴파일 실패로 보지 않는다' {
        $calls = @{ n = 0 }
        function Add-Type { $calls.n++ }
        { Add-KitCompiledType -Stage 'Win32' -Definition @{ TypeDefinition = 'x' } } | Should Not Throw
        $calls.n | Should Be 1
        (Get-KitCompileStage -Exception (New-Object System.IO.IOException 'plain')) | Should BeNullOrEmpty
        (Get-KitCompileStage -Exception $null) | Should BeNullOrEmpty
    }
    It '안쪽 예외에 표시가 있으면 바깥 예외에서도 찾고, 표시 값이 목록 밖이면 "-" 로 본다' {
        $inner = New-Object System.InvalidOperationException 'inner'
        $inner.Data['kitCompileStage'] = 'HomeCheck'
        (Get-KitCompileStage -Exception (New-Object System.Exception 'outer', $inner)) | Should BeExactly 'HomeCheck'
        $odd = New-Object System.InvalidOperationException 'odd'
        $odd.Data['kitCompileStage'] = 'C:\' + $script:FakeSecret
        (Get-KitCompileStage -Exception $odd) | Should BeExactly '-'
    }
}

Describe 'CompileHint: 맨 위 오류 처리(새 프로세스, 컴파일 실패 흉내)' {
    It 'send --json: 종료 3·code·retry·stage 는 그대로이고 error 는 시도 전 안내, next 는 임시 폴더 안내이며, 기록에는 고정 낱말만 남는다' {
        Use-IsolatedHome {
            Set-TestConsent
            $r = Invoke-CompileCli -KitRoot $kitRoot -Words $script:SendJson -FailCompile
            $r.Code | Should Be 3
            $r.Err | Should BeNullOrEmpty
            $r.Out | Should Match '^\{[^\r\n]+\}$'
            $r.Out | Should Not Match ($script:FakeSecret + '|\.ps1|fake compile')
            $o = $r.Out | ConvertFrom-Json
            (@($o.PSObject.Properties.Name) -join ',') | Should BeExactly $script:EnvelopeFields
            $o.schemaVersion | Should Be 1
            $o.ok | Should Be $false
            $o.exitCode | Should Be 3
            $o.code | Should BeExactly 'internal.unexpected'
            $o.retry | Should BeExactly 'never'
            $o.retryable | Should Be $false
            $o.needsHuman | Should BeNullOrEmpty
            $o.error | Should BeExactly (Get-Msg -Key 'error.unexpectedBeforeAttempt')
            (@($o.data.PSObject.Properties.Name) -join ',') | Should BeExactly 'stage,attemptId,status'
            $o.data.stage | Should BeExactly 'beforeAttempt'
            @($o.warnings).Count | Should Be 0
            $o.next | Should BeExactly $script:Hint
            $log = @(Get-TestLogLines | Where-Object { $_ -match ' cli ' })
            $log.Count | Should Be 1
            $log[0] | Should Match 'type=InvalidOperationException stage=Win32 kind=compile$'
            $log[0] | Should Not Match ($script:FakeSecret + '|fake compile')
        }
    }
    It '같은 자리의 컴파일이 아닌 멈춤의 --json 은 위와 error·next 만 다르고 기록에 stage 가 없다(안내가 일반 멈춤에 새지 않는다)' {
        Use-IsolatedHome {
            Set-TestConsent
            $compile = Invoke-CompileCli -KitRoot $kitRoot -Words $script:SendJson -FailCompile
            $copy = New-KitCopy -PlainWin32Failure
            $plain = Invoke-CompileCli -KitRoot $copy -Words $script:SendJson
            $plain.Code | Should Be 3
            $plain.Out | Should Not Match ($script:FakeSecret + '|\.ps1')
            $a = $compile.Out | ConvertFrom-Json
            $b = $plain.Out | ConvertFrom-Json
            foreach ($name in $a.PSObject.Properties.Name) {
                if ($name -ceq 'next' -or $name -ceq 'error') { continue }
                ($a.$name | ConvertTo-Json -Compress -Depth 5) | Should BeExactly ($b.$name | ConvertTo-Json -Compress -Depth 5)
            }
            $b.next | Should Not Be $script:Hint
            $b.error | Should BeExactly (Get-Msg -Key 'error.unexpected')
            $a.error | Should BeExactly (Get-Msg -Key 'error.unexpectedBeforeAttempt')
            $b.next | Should Match 'status$'
            $log = @(Get-TestLogLines | Where-Object { $_ -match ' cli ' })
            $log.Count | Should Be 2
            $log[1] | Should Not Match 'stage=|kind=compile'
        }
    }
    It 'send 사람 화면: 멈춤 문구 뒤 "다음" 줄이 임시 폴더 안내 하나뿐이고 경로·원문이 없다' {
        Use-IsolatedHome {
            Set-TestConsent
            $r = Invoke-CompileCli -KitRoot $kitRoot -Words $script:SendHuman -FailCompile
            $r.Code | Should Be 3
            $r.Err | Should BeNullOrEmpty
            $r.Out | Should Not Match ($script:FakeSecret + '|\.ps1|fake compile')
            $lines = @($r.Out -split "\r?\n")
            $lines.Count | Should Be 2
            $lines[0] | Should BeExactly (Get-Msg -Key 'error.unexpectedBeforeAttempt')
            $lines[1] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @($script:Hint))
            $log = @(Get-TestLogLines | Where-Object { $_ -match ' cli ' })
            $log.Count | Should Be 1
            $log[0] | Should Match 'type=InvalidOperationException stage=Win32 kind=compile$'
        }
    }
    It '컴파일이 아닌 멈춤의 사람 화면은 기존 그대로 status 안내이고 임시 폴더 안내가 없다' {
        Use-IsolatedHome {
            Set-TestConsent
            $copy = New-KitCopy -PlainWin32Failure
            $r = Invoke-CompileCli -KitRoot $copy -Words $script:SendHuman
            $r.Code | Should Be 3
            $r.Out | Should Match '\r?\n다음: (\.\\)?kakao(\.cmd)? status$'
            $r.Out | Should Not Match 'TEMP'
        }
    }
    It '기록하지 않는 분기(home 이 부품을 불러오다 멈춘 경우)는 안내만 바뀌고 기록·데이터 폴더를 만들지 않는다(--json·사람 화면)' {
        Use-IsolatedHome {
            Set-TestConsent
            $before = Get-TestHomeSnapshot
            # home 의 부품이 불러오는 중에 컴파일하다 멈추는 모양: 컴파일은 도우미를 거치고 실패는 맨 위 catch 로 올라온다.
            $copy = New-KitCopy -Replace @{ 'HomeCheck.ps1' = "Add-KitCompiledType -Stage 'HomeCheck' -Definition @{ TypeDefinition = 'public class K132X {}' }" }
            $j = Invoke-CompileCli -KitRoot $copy -Words 'home check --json' -FailCompile
            $j.Code | Should Be 3
            $o = $j.Out | ConvertFrom-Json
            ($o.code + ' ' + $o.exitCode + ' ' + $o.retry + ' ' + $o.next) | Should BeExactly ('internal.unexpected 3 never ' + $script:Hint)
            $o.error | Should BeExactly '예상하지 못한 오류로 멈췄습니다.'
            $j.Out | Should Not Match ($script:FakeSecret + '|\.ps1')
            $h = Invoke-CompileCli -KitRoot $copy -Words 'home check' -FailCompile
            $h.Code | Should Be 3
            $h.Out | Should Not Match ($script:FakeSecret + '|\.ps1')
            $lines = @($h.Out -split "\r?\n")
            $lines.Count | Should Be 2
            $lines[0] | Should BeExactly '예상하지 못한 오류로 멈췄습니다.'
            $lines[1] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @($script:Hint))
            Test-Path -LiteralPath (Get-KitPaths).LogsDir | Should Be $false
            (Get-TestHomeSnapshot) | Should BeExactly $before
        }
    }
}

# home 점검의 형식(KakaoKitHomeDrive)은 세션 안에서 내릴 수 없다. 앞선 시험이 이미 올려 두었으면 이 Describe 를 새 세션에서 다시 돌려 확인한다.
$script:FreshHome = $null
function Confirm-HomeInFreshSession {
    if ($null -eq $script:FreshHome) { $script:FreshHome = Invoke-DescribeInFreshSession -TestFile (Join-Path $here 'CompileHint.Tests.ps1') -DescribeName 'CompileHint: home check' }
    # 자식이 이 Describe 의 시험 5개를 모두 실제로 돌려 통과해야 한다(건너뜀·보류·결론 없음·실패 0, 종료 코드 0).
    (Get-FreshSessionSummary $script:FreshHome) | Should BeExactly '5 5 0 0 0 0 0'
}

Describe 'CompileHint: home check' {
    It '컴파일이 실패하면 값은 모두 확인 불가로 남고 안내만 임시 폴더 안내가 된다(데이터가 있는지 모르므로 keep 도 fine 도 아니다)' {
        if ('KakaoKitHomeDrive' -as [type]) { Confirm-HomeInFreshSession; return }
        Use-IsolatedHome {
            $default = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'local\KakaoKit'
            $calls = @{ n = 0 }
            function Add-Type { $calls.n++; throw (New-Object System.InvalidOperationException ('fake C:\' + $script:FakeSecret)) }
            $data = Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true
            ($calls.n -ge 1) | Should Be $true
            $data.exportPathOk | Should Be $null
            $data.currentHasData | Should Be $null
            $data.defaultHasData | Should Be $null
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.compile')
            $data.next | Should BeExactly $script:Hint
            ($data | ConvertTo-Json -Compress) | Should Not Match ($script:FakeSecret + '|fake')
        }
    }
    It '컴파일 실패 뒤 정상 호출·일반 실패 호출에는 안내가 새지 않는다(연속 호출)' {
        if ('KakaoKitHomeDrive' -as [type]) { Confirm-HomeInFreshSession; return }
        Use-IsolatedHome {
            $default = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'local\KakaoKit'
            $failing = {
                function Add-Type { throw (New-Object System.InvalidOperationException 'fake') }
                Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true
            }
            (& $failing).next | Should BeExactly $script:Hint
            (& $failing).next | Should BeExactly $script:Hint
            # 정상: 드라이브 확인이 되는 호출. 같은 프로세스의 앞선 실패는 아무 흔적도 남기지 않는다.
            function Get-HomeDriveTarget { return '\Device\HarddiskVolume3' }
            # 정상 상태의 안내를 보려면 지정한 데이터 폴더가 있어야 한다(없으면 그 안내가 먼저다).
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME -Force | Out-Null
            $ok = Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true
            $ok.exportPathOk | Should Be $true
            $ok.currentHasData | Should Be $false
            $ok.next | Should BeExactly (Get-Msg -Key 'home.advice.fine')
            # 컴파일이 아닌 실패(일반 예외)는 기존 "확인 불가" 안내다.
            function Get-HomeDriveTarget { throw (New-Object System.IO.IOException 'plain') }
            $plain = Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true
            $plain.currentHasData | Should Be $null
            $plain.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
        }
    }
    It '이미 자료가 있다고 확인된 위치는 컴파일 실패 안내가 아니라 keep 안내가 우선이다' {
        if ('KakaoKitHomeDrive' -as [type]) { Confirm-HomeInFreshSession; return }
        Use-IsolatedHome {
            $default = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'local\KakaoKit'
            function Get-HomeDriveTarget { return '\Device\HarddiskVolume3' }
            New-Item -ItemType Directory -Path (Join-Path $default 'state') -Force | Out-Null
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME -Force | Out-Null
            $data = Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.keep')
        }
    }
    It 'home check --json·사람 화면(새 프로세스, 컴파일 실패 흉내): 종료 0·data.next 와 "다음" 줄만 임시 폴더 안내, 기록 없음' {
        Use-IsolatedHome {
            $local = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'local'
            New-Item -ItemType Directory -Path $local -Force | Out-Null
            $before = Get-TestHomeSnapshot
            $j = Invoke-CompileCli -KitRoot $kitRoot -Words 'home check --json' -FailCompile -LocalAppData $local
            $j.Code | Should Be 0
            $o = $j.Out | ConvertFrom-Json
            ($o.ok.ToString() + ' ' + $o.code + ' ' + $o.exitCode) | Should BeExactly 'True ok 0'
            $o.data.currentHasData | Should Be $null
            $o.data.next | Should BeExactly $script:Hint
            $j.Out | Should Not Match ($script:FakeSecret + '|fake')
            $h = Invoke-CompileCli -KitRoot $kitRoot -Words 'home check' -FailCompile -LocalAppData $local
            $h.Code | Should Be 0
            @($h.Out -split "\r?\n")[-1] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @($script:Hint))
            (Get-TestHomeSnapshot) | Should BeExactly $before
        }
    }
    It '명령 안쪽 catch(Get-HomeCheckData 가 던짐): 컴파일 예외와 일반 예외의 사람 화면·--json 전체가 next(다음 줄)만 다르고 종료값 3 은 같다' {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        $compileEx = New-Object System.InvalidOperationException ('fake compile C:\' + $script:FakeSecret)
        $compileEx.Data['kitCompileStage'] = 'HomeCheck'
        $plainEx = New-Object System.IO.IOException ('plain C:\' + $script:FakeSecret)
        $run = {
            param($ex)
            function Get-HomeCheckData { throw $ex }
            $human = @(Invoke-HomeCheckCommand -Source @{} 6>&1 | ForEach-Object { $_ })
            $old = [Console]::Out
            $out = New-Object IO.StringWriter
            $code = $null
            try { [Console]::SetOut($out); $code = @(Invoke-HomeCheckCommand -Json -Source @{} 6>$null)[-1] }
            finally { [Console]::SetOut($old) }
            return @{ HumanExit = $human[-1]; Human = @($human | Select-Object -SkipLast 1 | ForEach-Object { [string]$_ }); JsonExit = $code; Json = $out.ToString().Trim() }
        }
        $c = & $run $compileEx
        $p = & $run $plainEx
        $c.HumanExit | Should Be 3
        $p.HumanExit | Should Be 3
        $c.JsonExit | Should Be 3
        $p.JsonExit | Should Be 3
        $c.Human.Count | Should Be 2
        $p.Human.Count | Should Be 2
        $c.Human[0] | Should BeExactly (Get-Msg -Key 'error.unexpectedInfo')
        $c.Human[0] | Should BeExactly $p.Human[0]
        $c.Human[1] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @($script:Hint))
        $p.Human[1] | Should Not BeExactly $c.Human[1]
        $p.Human[1] | Should Not Match 'TEMP'
        ($c.Human + $p.Human + $c.Json + $p.Json) -join "`n" | Should Not Match ($script:FakeSecret + '|fake|plain C')
        $cj = $c.Json | ConvertFrom-Json
        $pj = $p.Json | ConvertFrom-Json
        (@($cj.PSObject.Properties.Name) -join ',') | Should BeExactly $script:EnvelopeFields
        $cj.next | Should BeExactly $script:Hint
        $pj.next | Should Not BeExactly $script:Hint
        $cj.code | Should BeExactly 'internal.unexpected'
        $cj.exitCode | Should Be 3
        $cj.retry | Should BeExactly 'never'
        $cj.error | Should BeExactly (Get-Msg -Key 'error.unexpectedInfo')
        $cj.next = $null; $pj.next = $null
        ($cj | ConvertTo-Json -Depth 6 -Compress) | Should BeExactly ($pj | ConvertTo-Json -Depth 6 -Compress)
    }
}

Describe 'CompileHint: 폴더 전체 점검과 문구' {
    It '컴파일형 Add-Type 은 도우미 한 곳에만 있고, 어셈블리 로드형 11곳은 그대로이며, 도우미 호출 5곳은 고정 낱말을 쓴다' {
        $code = @{}
        $srcRoot = (Join-Path $kitRoot 'src')
        foreach ($f in Get-ChildItem -LiteralPath $srcRoot -Recurse -Filter '*.ps1' -File) {
            $lines = @([System.IO.File]::ReadAllLines($f.FullName, [System.Text.Encoding]::UTF8) | Where-Object { $_.TrimStart() -notmatch '^#' })
            $code[$f.FullName.Substring($srcRoot.Length + 1)] = $lines
        }
        $compile = @(); $assembly = @(); $helperCalls = @()
        foreach ($name in $code.Keys) {
            foreach ($line in $code[$name]) {
                if ($line -match '\bAdd-Type\b') {
                    if ($line -match 'Add-Type\s+-AssemblyName\b') { $assembly += $name } else { $compile += ($name + ': ' + $line.Trim()) }
                }
                if ($line -match 'Add-KitCompiledType\s+-Stage\s+''(\w+)''') { $helperCalls += ($name + '=' + $Matches[1]) }
            }
        }
        $compile.Count | Should Be 1
        $compile[0] | Should Be 'lib\Paths.ps1: try { Add-Type @Definition }'
        $assembly.Count | Should Be 9
        (@($assembly | Group-Object | Sort-Object Name | ForEach-Object { $_.Name + ':' + $_.Count }) -join ',') | Should BeExactly 'lib\Clip.ps1:1,lib\Exporter.ps1:2,lib\InputProbe.ps1:6'
        (@($helperCalls | Sort-Object) -join ',') | Should BeExactly 'lib\Paths.ps1=HomeCheck,lib\SendCommand.ps1=SendCommand,lib\UninstallRun.ps1=UninstallRun,lib\Win32.ps1=Win32,lib\Win32.ps1=Win32'
    }
    It '도우미는 재시도·TEMP/TMP 변경·임시 파일·자식 프로세스·레지스트리를 쓰지 않는다(원문 점검)' {
        $src = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'Paths.ps1'), [System.Text.Encoding]::UTF8)
        $start = $src.IndexOf('function Add-KitCompiledType')
        $end = $src.IndexOf('# 사람이 확인하려고 친 답이')
        $body = $src.Substring($start, $end - $start)
        $body | Should Not Match 'env:|\[Environment\]|SetEnvironmentVariable|Start-Process|Process\]|New-TemporaryFile|GetTempPath|Set-Content|WriteAllText|Out-File|HKCU|HKLM|Registry|while|retry|for \(\$i|Start-Sleep'
        ([regex]::Matches($body, 'Add-Type @Definition')).Count | Should Be 1
    }
    It '안내 문구는 TEMP 와 TMP 를 쓰는 방법만 말하고 두 곳(error.compileHint·home.advice.compile)이 같으며 새 오류 코드 열쇠는 없다' {
        $script:Hint | Should Match 'TEMP'
        $script:Hint | Should Match 'TMP'
        $script:Hint | Should Match '흔한 원인'
        $script:Hint | Should Not Match '[A-Za-z]:\\'
        (Get-Msg -Key 'home.advice.compile') | Should BeExactly $script:Hint
        (Get-KitErrorInfo -Key 'error.compileHint') | Should Be $null
        (Get-KitErrorInfo -Key 'home.advice.compile') | Should Be $null
        $table = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'ErrorCodes.ps1'), [System.Text.Encoding]::UTF8)
        $table | Should Not Match 'compile'
    }
}

# 늦은 실패 시험의 제공자: 부품 컴파일(Add-Type)만 가짜로 성공시키고, 실제 보내기 명령(Send-KakaoMessage)과 결과 출력 경로를 그대로 탄다.
# 가짜 제공자는 키트 사본의 SendCommand.ps1 끝에 덧붙여 Get-DefaultSendProvider 를 덮어쓴다(제품 코드에 시험용 틈은 없다). 실제 카카오톡·클립보드·레지스트리에 닿지 않는다.
# 부른 일은 자식 TEMP 의 calls.txt 에 적어서, 명령 안쪽(방 열기·붙여넣기)까지 실제로 갔는지 확인한다.
function New-LateSendKit {
    param([ValidateSet('open', 'paste', 'unknown', 'finally', 'early')][string]$Scenario)
    $mark = '$e = New-Object System.InvalidOperationException ''late failure''; $e.Data[''kitCompileStage''] = ''SendCommand''; throw $e'
    $openExtra = if ($Scenario -ceq 'open') { $mark } else { '' }
    $pasteExtra = if ($Scenario -ceq 'paste') { '$progress.KeysSent = $true; ' + $mark } else { '$progress.KeysSent = $true' }
    $verify = if ($Scenario -ceq 'unknown') { '$false' } else { '$true' }
    $log = 'Add-Content -LiteralPath (Join-Path $env:TEMP ''calls.txt'') -Value '
    $t = "`nfunction Get-DefaultSendProvider {`n    return @{`n"
    $t += '        Ready = { $true }' + "`n" + '        Mode = { ''full'' }' + "`n" + '        Now = { [datetime]::UtcNow }' + "`n"
    $t += '        LockHeld = { $null -ne $script:KitLockMutex }' + "`n"
    $t += '        OpenRoom = { param($name, $caller) ' + $log + '''Open''; ' + $openExtra + '; [pscustomobject]@{ Hwnd = 20; Title = $name; OpenedByKit = $true } }' + "`n"
    $t += '        ConfirmInputEmpty = { param($title) $true }' + "`n" + '        WaitIdle = { }' + "`n"
    $t += '        FocusInput = { param($hwnd, $title) ' + $log + '''Focus'' }' + "`n"
    $t += '        PasteEnter = { param($hwnd, $text, $title, $progress) ' + $log + '''PasteEnter''; ' + $pasteExtra + ' }' + "`n"
    $t += '        ReadBaseline = { param($room) @() }' + "`n"
    $t += '        VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline) ' + $verify + ' }' + "`n"
    $t += '        CloseRoom = { param($opened) ' + $log + '''Close'' }' + "`n    }`n}`n"
    # 명령 안쪽 catch 를 지나 맨 위 catch 까지 올라오는 늦은 멈춤 두 가지(Invoke-SendCommand 의 catch 는 try 안의 예외만 받는다):
    # finally = 보내기와 결과 출력이 끝난 뒤 실행 잠금 풀기에서 멈춤, early = try 에 들어가기 전(시도 기록 전)에 멈춤. 둘 다 컴파일 표시 예외다.
    if ($Scenario -ceq 'finally') { $t += 'function Exit-KitLock { ' + $mark + ' }' + "`n" }
    if ($Scenario -ceq 'early') { $t += 'function Clear-KitWarnings { ' + $mark + ' }' + "`n" }
    $real = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\SendCommand.ps1'), [System.Text.Encoding]::UTF8)
    return (New-KitCopy -Replace @{ 'SendCommand.ps1' = ($real + $t) })
}
# 격리 폴더 설정에 시험 방(AI 보내기 허용, 쓰다 만 글 없음 표시)을 넣는다.
function Set-LateRoom {
    Set-TestConsent
    $p = (Get-KitPaths).ConfigFile
    $json = '{"version":1,"consentAcceptedAt":"2026-11-20T09:00:00","lastRoom":null,"rooms":[{"name":"R1","type":"open","verified":true,"canRead":true,"canSend":true,"selfOnly":true,"aiRead":false,"aiSend":true,"noDraft":true}]}'
    [System.IO.File]::WriteAllText($p, $json, (New-Object System.Text.UTF8Encoding($false)))
}

# 보내기 전에 부품(C#) 컴파일이 멈추면 "시도 전 멈춤" 안내를 보인다. 확실할 때만 쓰고, 조금이라도 불확실하면 기존 문구를 쓴다.
# 시험은 자식 프로세스의 맨 위 처리를 그대로 거치며, 실제 TEMP·레지스트리·데스크톱·카카오톡에 닿지 않는다(가짜 Add-Type, 격리 폴더).
$script:NewText = Get-Msg -Key 'error.unexpectedBeforeAttempt'
$script:OldText = Get-Msg -Key 'error.unexpected'

# 데이터 폴더 안의 파일을 상대 경로로 나열한다(시도·상태·미해결 기록이 없음을 확인하는 데 쓴다).
function Get-TestHomeFiles {
    if (-not (Test-Path -LiteralPath $env:KAKAO_KIT_HOME)) { return @() }
    $root = (Get-Item -LiteralPath $env:KAKAO_KIT_HOME).FullName
    @(Get-ChildItem -LiteralPath $root -Recurse -Force -File | ForEach-Object { $_.FullName.Substring($root.Length).TrimStart('\') } | Sort-Object)
}
# 부품 하나가 던질 예외 코드(컴파일 표시와 시도 뒤 표시를 골라 붙인다). Where: self(예외 자신) / inner(안쪽) / aggregate(집계 안쪽).
function New-ThrowLib([bool]$Compile, [string]$Where) {
    $t = '$e = New-Object System.InvalidOperationException ''lib failure C:\' + $script:FakeSecret + '''' + "`n"
    if ($Where -eq 'self') {
        if ($Compile) { $t += '$e.Data[''kitCompileStage''] = ''Win32''' + "`n" }
        $t += '$e.Data[''kitAfterAttempt''] = $true' + "`n" + 'throw $e' + "`n"
    }
    elseif ($Where -eq 'inner') {
        $t += '$e.Data[''kitAfterAttempt''] = $true' + "`n" + '$o = New-Object System.Exception ''outer'', $e' + "`n"
        if ($Compile) { $t += '$o.Data[''kitCompileStage''] = ''Win32''' + "`n" }
        $t += 'throw $o' + "`n"
    }
    elseif ($Where -eq 'aggregate') {
        $t += '$e.Data[''kitAfterAttempt''] = $true' + "`n" + '$p = New-Object System.InvalidOperationException ''plain first''' + "`n" + '$o = New-Object System.AggregateException ''agg'', ([System.Exception[]]@($p, $e))' + "`n"
        if ($Compile) { $t += '$o.Data[''kitCompileStage''] = ''Win32''' + "`n" }
        $t += 'throw $o' + "`n"
    }
    else {
        if ($Compile) { $t += '$e.Data[''kitCompileStage''] = ''Win32''' + "`n" }
        $t += 'throw $e' + "`n"
    }
    return $t
}

Describe 'CompileHint: 시도 전 멈춤 안내(보내기)' {
    It '새 문구는 고정 문장이고 경로·개인 정보·내부 번호가 없다' {
        $script:NewText | Should BeExactly '이번 명령은 보내기를 시도하기 전에 멈췄습니다. 이번 명령으로는 아무것도 보내지 않았습니다. 이전에 보낸 글은 이 안내와 상관없이 그대로일 수 있습니다.'
        $script:NewText | Should Not Match 'K-\d|C:\\'
    }
    It 'send --json 부품 로드 컴파일 실패: 새 문구·종료 3·한 줄 JSON, error 와 next 외 필드는 일반 멈춤과 같고 시도·상태·미해결 기록은 없다' {
        Use-IsolatedHome {
            Set-TestConsent
            $filesBefore = @(Get-TestHomeFiles)
            $r = Invoke-CompileCli -KitRoot $kitRoot -Words $script:SendJson -FailCompile
            $r.Code | Should Be 3
            $r.Out | Should Match '^\{[^\r\n]+\}$'
            $o = $r.Out | ConvertFrom-Json
            $o.error | Should BeExactly $script:NewText
            $o.code | Should BeExactly 'internal.unexpected'
            $o.retry | Should BeExactly 'never'
            $o.data.stage | Should BeExactly 'beforeAttempt'
            $o.next | Should BeExactly $script:Hint
            $newFiles = @(Get-TestHomeFiles | Where-Object { $filesBefore -notcontains $_ })
            ($newFiles -join ',') | Should BeExactly 'logs\kakao.log,manifest.json'
            $copy = New-KitCopy -PlainWin32Failure
            $b = (Invoke-CompileCli -KitRoot $copy -Words $script:SendJson).Out | ConvertFrom-Json
            $b.error | Should BeExactly $script:OldText
            foreach ($name in $o.PSObject.Properties.Name) {
                if ($name -ceq 'next' -or $name -ceq 'error') { continue }
                ($o.$name | ConvertTo-Json -Compress -Depth 5) | Should BeExactly ($b.$name | ConvertTo-Json -Compress -Depth 5)
            }
            @(Get-TestLogLines | Where-Object { $_ -match ' cli ' }).Count | Should Be 2
        }
    }
    It 'send 사람 화면: 새 문구 한 줄과 다음 줄, 기존 최상위 오류 기록 한 줄은 그대로 남는다' {
        Use-IsolatedHome {
            Set-TestConsent
            $filesBefore = @(Get-TestHomeFiles)
            $r = Invoke-CompileCli -KitRoot $kitRoot -Words $script:SendHuman -FailCompile
            $r.Code | Should Be 3
            $lines = @($r.Out -split "\r?\n")
            $lines[0] | Should BeExactly $script:NewText
            $lines.Count | Should Be 2
            ((@(Get-TestHomeFiles | Where-Object { $filesBefore -notcontains $_ })) -join ',') | Should BeExactly 'logs\kakao.log,manifest.json'
            $log = @(Get-TestLogLines | Where-Object { $_ -match ' cli ' })
            $log.Count | Should Be 1
            $log[0] | Should Match 'type=InvalidOperationException stage=Win32 kind=compile$'
        }
    }
    It 'send resolve 는 컴파일 실패에서도 기존 문구를 쓰고, 대소문자만 다른 resolve 는 새 문구를 쓰지 않는다' {
        Use-IsolatedHome {
            Set-TestConsent
            $r = Invoke-CompileCli -KitRoot $kitRoot -Words 'send resolve --room R1' -FailCompile
            $r.Code | Should Be 3
            $r.Out | Should Not Match ([regex]::Escape($script:NewText))
            $r.Out | Should Match ([regex]::Escape($script:OldText))
            foreach ($w in @('send RESOLVE --room R1', 'send Resolve --room R1')) {
                $v = Invoke-CompileCli -KitRoot $kitRoot -Words $w -FailCompile
                $v.Out | Should Not Match ([regex]::Escape($script:NewText))
            }
        }
    }
    It '도움말·버전은 새 문구 없이 정상 끝난다(부품을 불러오지 않는다)' {
        Use-IsolatedHome {
            Set-TestConsent
            foreach ($w in @('send --help', 'help send', '--version')) {
                $r = Invoke-CompileCli -KitRoot $kitRoot -Words $w -FailCompile
                $r.Code | Should Be 0
                $r.Out | Should Not Match ([regex]::Escape($script:NewText))
            }
        }
    }
    It '컴파일 실패가 아닌 부품 로드 실패는 기존 문구를 쓴다(--json·사람 화면)' {
        Use-IsolatedHome {
            Set-TestConsent
            $copy = New-KitCopy -PlainWin32Failure
            (Invoke-CompileCli -KitRoot $copy -Words $script:SendJson).Out | Should Match ([regex]::Escape($script:OldText))
            (Invoke-CompileCli -KitRoot $copy -Words $script:SendHuman).Out | Should Not Match ([regex]::Escape($script:NewText))
        }
    }
    It '시도 뒤 표시(kitAfterAttempt)가 예외 자신·안쪽·집계 안에 있으면 컴파일 표시가 있어도 기존 문구를 쓴다' {
        Use-IsolatedHome {
            Set-TestConsent
            foreach ($where in @('self', 'inner', 'aggregate')) {
                $copy = New-KitCopy -Replace @{ 'Win32.ps1' = (New-ThrowLib -Compile $true -Where $where) }
                $r = Invoke-CompileCli -KitRoot $copy -Words $script:SendJson
                $r.Code | Should Be 3
                ($r.Out | ConvertFrom-Json).error | Should BeExactly $script:OldText
            }
        }
    }
    It '컴파일 표시가 없으면 기존 문구, 컴파일 표시만 있으면 새 문구를 쓴다' {
        Use-IsolatedHome {
            Set-TestConsent
            $c1 = New-KitCopy -Replace @{ 'Win32.ps1' = (New-ThrowLib -Compile $false -Where 'none') }
            ((Invoke-CompileCli -KitRoot $c1 -Words $script:SendJson).Out | ConvertFrom-Json).error | Should BeExactly $script:OldText
            $c2 = New-KitCopy -Replace @{ 'Win32.ps1' = (New-ThrowLib -Compile $true -Where 'none') }
            ((Invoke-CompileCli -KitRoot $c2 -Words $script:SendJson).Out | ConvertFrom-Json).error | Should BeExactly $script:NewText
        }
    }
    It '늦은 실패: Invoke-SendCommand 가 불린 뒤의 컴파일 표시 예외는 새 문구를 쓰지 않는다(--json·사람 화면)' {
        Use-IsolatedHome {
            Set-TestConsent
            $late = "function Invoke-SendCommand { param(`$Argv) `$e = New-Object System.InvalidOperationException 'late'; `$e.Data['kitCompileStage'] = 'SendCommand'; throw `$e }"
            $real = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\SendCommand.ps1'), [System.Text.Encoding]::UTF8)
            $copy = New-KitCopy -Replace @{ 'SendCommand.ps1' = ($real + "`n" + $late) }
            $j = Invoke-CompileCli -KitRoot $copy -Words $script:SendJson -NoopCompile
            $j.Code | Should Be 3
            ($j.Out | ConvertFrom-Json).error | Should BeExactly $script:OldText
            ($j.Out | ConvertFrom-Json).next | Should BeExactly $script:Hint
            $h = Invoke-CompileCli -KitRoot $copy -Words $script:SendHuman -NoopCompile
            $h.Out | Should Not Match ([regex]::Escape($script:NewText))
            $h.Out | Should Match ([regex]::Escape($script:OldText))
        }
    }
    It '늦은 실패(안쪽 catch 가 먼저 받는 경우): 방 열기·붙여넣기 뒤·결과 불명은 새 문구를 쓰지 않는다(--json·사람 화면). 이 경우는 맨 위 catch 에 오지 않는다' {
        foreach ($scenario in @('open', 'paste', 'unknown')) {
            foreach ($mode in @('json', 'human')) {
                Use-IsolatedHome {
                    Set-LateRoom
                    $copy = New-LateSendKit -Scenario $scenario
                    $words = 'send --room R1 --stdin --yes --attempt-id late1' + $(if ($mode -ceq 'json') { ' --json' } else { '' })
                    $r = Invoke-CompileCli -KitRoot $copy -Words $words -NoopCompile
                    $work = Split-Path -Parent $env:KAKAO_KIT_HOME
                    $calls = @(Get-Content -LiteralPath (Join-Path $work 'calls.txt') -ErrorAction SilentlyContinue)
                    # 명령 안쪽(방 열기)까지 실제로 갔다.
                    ($calls -contains 'Open') | Should Be $true
                    if ($scenario -cne 'open') { ($calls -contains 'PasteEnter') | Should Be $true }
                    $r.Out | Should Not Match ([regex]::Escape($script:NewText))
                    $r.Err | Should Not Match ([regex]::Escape($script:NewText))
                    if ($scenario -ceq 'open') { $r.Code | Should Be 3 } else { $r.Code | Should Be 2 }
                    if ($mode -ceq 'json') { ($r.Out | ConvertFrom-Json).data.stage | Should BeExactly 'attempt' }
                    # 시도 기록은 남아 있다(새 문구의 "아무것도 보내지 않았다"가 거짓이 되는 자리).
                    (@(Get-TestHomeFiles) | Where-Object { $_ -match 'unresolved' }).Count | Should BeGreaterThan 0
                }
            }
        }
    }
    It '늦은 실패(맨 위 catch 까지 오는 경우): 보내기·출력이 끝난 뒤 잠금 풀기 실패와 시도 기록 전 실패는 컴파일 안내와 기존 문구를 함께 보이고 새 문구는 없다' {
        foreach ($scenario in @('finally', 'early')) {
            foreach ($mode in @('json', 'human')) {
                Use-IsolatedHome {
                    Set-LateRoom
                    $copy = New-LateSendKit -Scenario $scenario
                    $words = 'send --room R1 --stdin --yes --attempt-id late1' + $(if ($mode -ceq 'json') { ' --json' } else { '' })
                    $r = Invoke-CompileCli -KitRoot $copy -Words $words -NoopCompile
                    $work = Split-Path -Parent $env:KAKAO_KIT_HOME
                    $calls = @(Get-Content -LiteralPath (Join-Path $work 'calls.txt') -ErrorAction SilentlyContinue)
                    if ($scenario -ceq 'finally') { ($calls -contains 'PasteEnter') | Should Be $true } else { $calls.Count | Should Be 0 }
                    $r.Code | Should Be 3
                    $r.Err | Should BeNullOrEmpty
                    $r.Out | Should Not Match ([regex]::Escape($script:NewText))
                    # 맨 위 catch 에 도달했다는 증거: 컴파일 안내(next)와 기록의 고정 낱말.
                    $log = @(Get-TestLogLines | Where-Object { $_ -match ' cli ' })
                    $log.Count | Should Be 1
                    $log[0] | Should Match 'stage=SendCommand kind=compile$'
                    if ($mode -ceq 'json') {
                        # 보내기가 끝난 뒤의 멈춤이면 성공 JSON 한 줄이 이미 나간 뒤 실패 JSON 한 줄이 이어진다(기존 동작). 마지막 줄이 실패다.
                        $jl = @($r.Out -split "\r?\n")
                        $jl.Count | Should Be $(if ($scenario -ceq 'finally') { 2 } else { 1 })
                        if ($scenario -ceq 'finally') { (($jl[0] | ConvertFrom-Json).data.status) | Should BeExactly 'confirmed' }
                        $jl[$jl.Count - 1] | Should Match '^\{[^\r\n]+\}$'
                        $o = $jl[$jl.Count - 1] | ConvertFrom-Json
                        $o.error | Should BeExactly $script:OldText
                        $o.next | Should BeExactly $script:Hint
                        $o.code | Should BeExactly 'internal.unexpected'
                        $o.exitCode | Should Be 3
                        $o.retry | Should BeExactly 'never'
                        $o.data.stage | Should BeExactly 'beforeAttempt'
                    }
                    else {
                        $lines = @($r.Out -split "\r?\n")
                        $lines[$lines.Count - 2] | Should BeExactly $script:OldText
                        $lines[$lines.Count - 1] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @($script:Hint))
                    }
                }
            }
        }
    }
    It '도움말·-h·버전의 맨 처음 부품 로드가 컴파일 표시로 멈춰도 새 문구를 쓰지 않는다(깃발이 아직 없다)' {
        Use-IsolatedHome {
            Set-TestConsent
            $bad = "`$e = New-Object System.InvalidOperationException 'initial load'; `$e.Data['kitCompileStage'] = 'Win32'; throw `$e"
            $copy = New-KitCopy -Replace @{ 'Help.ps1' = $bad }
            foreach ($w in @('send --help', 'send -h', 'help send', '--version')) {
                $r = Invoke-CompileCli -KitRoot $copy -Words $w
                $r.Code | Should Be 3
                $r.Out | Should Not Match ([regex]::Escape($script:NewText))
                $r.Out | Should Match ([regex]::Escape($script:Hint))
            }
        }
    }
    It '이전 호출이 남긴 참 값은 다음 라우터 호출이 처음에 지운다(도움말·버전·처음 로드)' {
        $ps = Join-Path $kitRoot 'src\kakao.ps1'
        . $ps
        Use-IsolatedHome {
            Set-TestConsent
            foreach ($argv in @(@('--version'), @('help'), @('send', '--help'), @('send', '-h'), @('help', 'send'))) {
                $script:KitSendLoading = $true
                [void](@(Invoke-KakaoCommand -Argv $argv 6>&1))
                $script:KitSendLoading | Should BeNullOrEmpty
            }
            # 처음 로드 직후(send 분기에 못 들어간 호출)에는 깃발을 켜지 않는다.
            $script:KitSendLoading = $true
            [void](@(Invoke-KakaoCommand -Argv @('--version') 6>&1))
            (Test-KitBeforeAttemptSure -Exception (New-Object System.InvalidOperationException 'x') -CompileStage 'Win32' -CliArgs @('send') -Json $false) | Should Be $false
        }
    }
    It '판정 함수: 깃발이 없음·false·문자열·다른 형식이면 기존 문구, --json 에서 stage 가 attempt 여도 기존 문구, 모두 맞을 때만 새 문구' {
        $ps = Join-Path $kitRoot 'src\kakao.ps1'
        . $ps
        function Test-Case($flag, [bool]$setFlag, [bool]$json, $data, [string[]]$argv) {
            Remove-Variable -Name KitSendLoading -Scope Script -ErrorAction SilentlyContinue
            if ($setFlag) { $script:KitSendLoading = $flag }
            $script:KitFailureData = $data
            Test-KitBeforeAttemptSure -Exception (New-Object System.InvalidOperationException 'x') -CompileStage 'Win32' -CliArgs $argv -Json $json
        }
        (Test-Case $true $true $false $null @('send')) | Should Be $true
        (Test-Case $true $true $true @{ stage = 'beforeAttempt' } @('send')) | Should Be $true
        (Test-Case $null $false $false $null @('send')) | Should Be $false
        (Test-Case $null $true $false $null @('send')) | Should Be $false
        (Test-Case $false $true $false $null @('send')) | Should Be $false
        (Test-Case 'True' $true $false $null @('send')) | Should Be $false
        (Test-Case 1 $true $false $null @('send')) | Should Be $false
        (Test-Case $true $true $true @{ stage = 'attempt' } @('send')) | Should Be $false
        (Test-Case $true $true $true $null @('send')) | Should Be $false
        (Test-Case $true $true $false $null @('status')) | Should Be $false
        (Test-Case $true $true $false $null @()) | Should Be $false
    }
}
