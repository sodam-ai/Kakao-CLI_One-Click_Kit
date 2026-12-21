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
    param([string]$KitRoot, [string]$Words, [switch]$FailCompile, [string]$Stdin = 'K132_body', [string]$LocalAppData)
    $work = Split-Path -Parent $env:KAKAO_KIT_HOME
    $entry = Join-Path $KitRoot 'src\kakao.ps1'
    $harness = Join-Path $work 'harness.ps1'
    $lines = @()
    if ($FailCompile) {
        $lines += ('function global:Add-Type { if ($args -contains ''-AssemblyName'') { Microsoft.PowerShell.Utility\Add-Type @args } else { throw (New-Object System.InvalidOperationException (''fake compile failure at C:\' + $script:FakeSecret + '\x'')) } }')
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
    It 'send --json: 종료 3·code·retry·stage·error 는 그대로이고 next 만 임시 폴더 안내이며, 기록에는 고정 낱말만 남는다' {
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
            $o.error | Should BeExactly (Get-Msg -Key 'error.unexpected')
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
    It '같은 자리의 컴파일이 아닌 멈춤의 --json 은 위와 next 만 다르고 기록에 stage 가 없다(안내가 일반 멈춤에 새지 않는다)' {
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
                if ($name -ceq 'next') { continue }
                ($a.$name | ConvertTo-Json -Compress -Depth 5) | Should BeExactly ($b.$name | ConvertTo-Json -Compress -Depth 5)
            }
            $b.next | Should Not Be $script:Hint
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
            $lines[0] | Should BeExactly (Get-Msg -Key 'error.unexpected')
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
        $assembly.Count | Should Be 11
        (@($assembly | Group-Object | Sort-Object Name | ForEach-Object { $_.Name + ':' + $_.Count }) -join ',') | Should BeExactly 'lib\Clip.ps1:1,lib\Exporter.ps1:2,lib\InputProbe.ps1:6,lib\Ocr.ps1:2'
        (@($helperCalls | Sort-Object) -join ',') | Should BeExactly 'lib\HomeCheck.ps1=HomeCheck,lib\SendCommand.ps1=SendCommand,lib\UninstallRun.ps1=UninstallRun,lib\Win32.ps1=Win32,lib\Win32.ps1=Win32'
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
