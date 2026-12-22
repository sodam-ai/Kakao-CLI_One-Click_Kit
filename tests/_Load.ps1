# 시험 파일이 점(.)으로 불러오는 공통 로더. 부르기 전에 $libs(추가로 불러올 src\lib 파일 이름, 확장자 제외)를 정해 둔다.
$kitRoot = Split-Path -Parent $PSScriptRoot
$kitLibDir = Join-Path $kitRoot 'src\lib'
foreach ($libName in (@('Messages.ko', 'Paths', 'Errors') + @($libs))) {
    $libPath = Join-Path $kitLibDir ($libName + '.ps1')
    if (Test-Path -LiteralPath $libPath) { . $libPath }
}

# 안내 문구의 명령 이름은 PATH 등록 여부를 따른다(kakao 또는 .\kakao.cmd). 어느 PC 에서나 같은 문구가 나오도록
# 이 시험 프로세스(와 자식 프로세스)의 PATH 에만 키트 폴더를 넣는다. 사용자·시스템 PATH 는 건드리지 않는다.
if (@($env:PATH -split ';') -notcontains $kitRoot) { $env:PATH = $kitRoot + ';' + $env:PATH }

# 시험에서 키트 버전을 정규식으로 쓸 때의 유일한 출처다. 시험 파일에 버전 숫자를 적지 말고 이것을 쓴다(버전을 올릴 때 한 곳만 바뀐다).
# 버전 숫자 자체를 적어 두는 시험은 Bootstrap.Tests.ps1 의 "Get-KitVersion is pinned" 한 개뿐이다.
function Get-KitVersionPattern { return [regex]::Escape((Get-KitVersion)) }

# export가 허용하는 로컬 영문 경로 중 처음으로 폴더를 만들 수 있는 곳을 쓴다.
function New-TestHomeParent([string[]]$Roots) {
    $name = 'kakaokit-test-' + [guid]::NewGuid().ToString('N')
    foreach ($root in $Roots) {
        if (-not (Test-ExportDataDirLocal -Path $root)) { continue }
        try {
            $path = [System.IO.Path]::Combine($root, $name)
            return (New-Item -ItemType Directory -Path $path -ErrorAction Stop).FullName
        }
        catch [System.UnauthorizedAccessException], [System.IO.IOException] { continue }
    }
    throw '시험 폴더를 만들 수 없습니다. TEMP와 TMP를 쓰기 가능한 로컬 영문 경로로 지정하세요.'
}

# 임시 데이터 폴더(KAKAO_KIT_HOME)에서 본문을 실행하고 반드시 정리한다.
function Use-TempHome {
    param(
        [scriptblock]$Body,
        # tests 폴더(키트 안)는 다른 후보를 모두 못 쓸 때만 쓴다. 제거 시험은 아예 쓰지 않는다(Uninstall.Tests.ps1).
        [string[]]$Roots = @($env:TMP, $env:TEMP, [Environment]::GetFolderPath('CommonDocuments'), $PSScriptRoot)
    )
    $old = $env:KAKAO_KIT_HOME
    $dir = New-TestHomeParent -Roots $Roots
    try {
        # Config 시험은 데이터 폴더 자리에 파일을 만들어 저장 오류를 재현한다.
        $env:KAKAO_KIT_HOME = [System.IO.Path]::Combine($dir, 'home')
        & $Body
    }
    finally {
        $env:KAKAO_KIT_HOME = $old
        $ErrorActionPreference = 'Stop'
        trap {
            Write-Warning ('시험 폴더를 지우지 못했습니다. ' + [System.IO.Path]::GetFileName($dir))
            break
        }
        if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    }
}

# 임시 데이터 폴더(KAKAO_KIT_HOME)에 "사용 동의함" 상태의 설정 파일을 만든다(새 프로세스로 명령을 돌리는 시험이 동의 게이트를 지나가게 할 때 쓴다).
function Set-TestConsent {
    $p = Get-KitPaths
    if (-not (Test-Path -LiteralPath $p.DataDir)) { New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null }
    [System.IO.File]::WriteAllText($p.ConfigFile, '{"version":1,"consentAcceptedAt":"2026-11-20T09:00:00","lastRoom":null,"rooms":[]}', (New-Object System.Text.UTF8Encoding($false)))
}

# 다른 프로그램(보안 검사 등)이 저장 파일을 아주 잠깐 열고 있는 상황을 만든다(2026-12-11 W9 진단에서 본 실패).
# 읽기만 함께 허용해서 열므로 그동안 바꿔 넣기는 "공유 위반"(0x80070020)으로 실패하고, 정한 시간이 지나면 다른 실행 흐름에서 저절로 닫힌다.
function Start-BriefFileHold([string]$Path, [int]$Milliseconds) {
    if (-not ('KitTestBriefHold' -as [type])) {
        Add-Type -TypeDefinition 'public static class KitTestBriefHold { public static void CloseLater(System.IO.Stream s, int ms) { System.Threading.Tasks.Task.Delay(ms).ContinueWith(t => s.Dispose()); } }'
    }
    $hold = [System.IO.File]::Open($Path, 'Open', 'Read', 'Read')
    [KitTestBriefHold]::CloseLater($hold, $Milliseconds)
}

# 데이터 폴더의 폴더·파일 목록과 파일 해시. 명령 전후를 대조해 "아무것도 만들거나 바꾸지 않았다"를 확인한다.
function Get-TestHomeSnapshot {
    if (-not (Test-Path -LiteralPath $env:KAKAO_KIT_HOME)) { return '(데이터 폴더 없음)' }
    @(Get-ChildItem -LiteralPath $env:KAKAO_KIT_HOME -Recurse -Force | Sort-Object FullName | ForEach-Object {
            if ($_.PSIsContainer) { $_.FullName } else { $_.FullName + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }) -join "`n"
}
# 기록 파일의 줄들. 파일이 없으면 빈 배열.
function Get-TestLogLines {
    $file = Join-Path (Get-KitPaths).LogsDir 'kakao.log'
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    return @([System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8))
}
# 새 프로세스로 라우터를 돌린다(동의 게이트는 라우터에 있다). KAKAO_KIT_HOME 은 이 프로세스의 것을 물려받는다.
function Invoke-TestRouterProcess([string]$Words) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $kitRoot 'src\kakao.ps1') + '" ' + $Words
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $out = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    return @{ Exit = $p.ExitCode; Out = $out; Err = $err }
}

# 자식 PowerShell 의 종료 코드를 견준다. 기대값과 정확히 같아야 통과한다(재시도·완화 없음).
# 어긋날 때만 원인을 가르는 수치와 오류 "종류"를 실패 메시지에 남긴다. 출력 내용·경로·개인 정보는 남기지 않는다.
# PC 의 가상 메모리가 바닥나면 자식이 -65536(PowerShell 시작 실패)·1·3 으로 끝난다.
function Get-ChildErrorKinds([string]$Text) {
    # PowerShell 시작 실패 글은 UTF-16 으로 나와 글자 사이에 0 이 끼므로 먼저 뺀다. 예외 형식 이름·오류 번호 모양만 뽑는다.
    $plain = ([string]$Text) -replace "`0", ''
    $pattern = '\b(?:[A-Za-z][A-Za-z0-9]*\.)*[A-Z][A-Za-z0-9]*(?:Exception|Error)\b|\b0x[0-9A-Fa-f]{8}\b|(?<=HRESULT\W{0,3})8[0-9A-Fa-f]{7}\b'
    $kinds = @([regex]::Matches($plain, $pattern) | ForEach-Object { $_.Value } | Select-Object -Unique | Select-Object -First 6)
    if ($kinds.Count -eq 0) { return '없음' }
    return ($kinds -join ',')
}
function Get-ChildMemoryNote($Since) {
    $free = '?'
    try { $free = [string][int]((Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).FreeVirtualMemory / 1KB) } catch { }
    $low = '?'
    if ($Since -is [datetime]) {
        $from = $Since.AddSeconds(-60).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ', [Globalization.CultureInfo]::InvariantCulture)
        $query = "*[System[Provider[@Name='Microsoft-Windows-Resource-Exhaustion-Detector'] and EventID=2004 and TimeCreated[@SystemTime>='$from']]]"
        try { $low = [string]@(Get-WinEvent -LogName System -FilterXPath $query -ErrorAction Stop).Count }
        catch { if ([string]$_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { $low = '0' } }
    }
    return ('가상 메모리 여유 {0}MB, 윈도우 메모리 부족 경고(시작 60초 전부터) {1}건' -f $free, $low)
}
# $Result 는 실행기가 돌려준 해시(Code 또는 Exit, Out, Err, 있으면 Started·Ms).
function Assert-ChildExit($Result, [int]$Expected, [string]$Label = '') {
    $Result = @($Result)[-1]   # 실행기가 앞에 다른 값을 흘려도 마지막 결과(해시)를 본다
    $actual = if ($Result.ContainsKey('Code')) { $Result.Code } else { $Result.Exit }
    if ($null -ne $actual -and [int]$actual -eq $Expected) { return }
    $started = if ($Result.Started -is [datetime]) { $Result.Started.ToString('HH:mm:ss.fff') } else { '?' }
    $ended = if ($Result.Started -is [datetime] -and $null -ne $Result.Ms) { $Result.Started.AddMilliseconds($Result.Ms).ToString('HH:mm:ss.fff') } else { '?' }
    $took = if ($null -ne $Result.Ms) { [string]$Result.Ms } else { '?' }
    $head = if ($Label) { $Label + ': ' } else { '' }
    # 표준 오류를 표준 출력에 합쳐 받은 호출(Err 없음)은 길이를 '?' 로 두고 합친 글에서 종류만 뽑는다.
    $split = $Result.ContainsKey('Err')
    $errLength = if ($split) { [string]([string]$Result.Err).Length } else { '?' }
    $errText = if ($split) { [string]$Result.Err } else { [string]$Result.Out }
    throw ('{0}자식 종료 코드 어긋남: 기대 {1}, 실제 {2} | 시작 {3} ~ 종료 {4} ({5}ms) | stdout {6}자, stderr {7}자 | 오류 종류: {8} | {9}' -f $head, $Expected, $actual, $started, $ended, $took, ([string]$Result.Out).Length, $errLength, (Get-ChildErrorKinds $errText), (Get-ChildMemoryNote $Result.Started))
}

# 낱말처럼 보이지만 글자가 다른 답들(확인 낱말 시험 공용): 화면에 보이지 않는 글자를 앞·가운데·뒤에 끼운 것,
# 한글 자모 분해형, 영문 전각(ｙ/Ｙ).
function Get-HiddenCharAnswers([string]$Word) {
    foreach ($code in 0x00AD, 0x200B, 0x200C, 0x200D, 0x200E, 0x2060, 0xFEFF, 0x0000, 0x034F) {
        $mark = [string][char]$code
        $mark + $Word
        if ($Word.Length -gt 1) { $Word.Insert(1, $mark) }
        $Word + $mark
    }
    $decomposed = $Word.Normalize([Text.NormalizationForm]::FormD)
    if (-not [string]::Equals($decomposed, $Word, [StringComparison]::Ordinal)) { $decomposed }
    # 반각 영문·기호(! ~ ~)는 코드에 0xFEE0 을 더하면 전각 글자가 된다.
    if ($Word -cmatch '^[!-~]+$') { -join ($Word.ToCharArray() | ForEach-Object { [char]([int]$_ + 0xFEE0) }) }
}

# 본문이 던진 예외 객체를 돌려준다(던지지 않으면 $null).
function Get-ThrownError([scriptblock]$Body) {
    try { & $Body } catch { return $_.Exception }
    return $null
}

# 실제 카카오톡을 조작하는 시험(E2E)은 환경 변수 KAKAO_E2E 가 정확히 글자 1 일 때만 실행한다.
# 0·true·yes·공백이 붙은 1 등 다른 값은 모두 꺼짐이다. E2E 시험을 만들 때는 Describe 전체를 이 함수의 if 안에 둔다
# (Pester 의 -Skip 은 "건너뜀"으로 세어져 기준선 "건너뜀 0"이 깨진다).
function Test-E2EEnabled {
    return [string]::Equals($env:KAKAO_E2E, '1', [System.StringComparison]::Ordinal)
}

# 같은 세션에서 앞선 시험이 C# 형식을 이미 올려 두었을 때(형식은 세션 안에서 내릴 수 없다), "형식이 아직 없다"를 전제로 하는 Describe 하나를
# 새 PowerShell 세션에서 다시 돌려 결과 수를 돌려준다. TEMP/TMP 는 자식 시작 설정에서만 격리 폴더로 바꾼다. 자식 안에서 다시 부르면 실패로 돌려준다(무한 반복 방지).
# 돌려주는 값을 한 줄로 만든다: "전체 통과 실패 건너뜀 보류 결론없음 종료코드". 부르는 쪽은 정확한 수(예: '5 5 0 0 0 0 0')와 견준다.
function Get-FreshSessionSummary($Result) {
    return (@($Result.Total, $Result.Passed, $Result.Failed, $Result.Skipped, $Result.Pending, $Result.Inconclusive, $Result.ExitCode) -join ' ')
}
function Invoke-DescribeInFreshSession {
    param([string]$TestFile, [string]$DescribeName)
    $fail = @{ Total = 0; Passed = 0; Failed = 1; Skipped = 0; Pending = 0; Inconclusive = 0; ExitCode = 1; Summary = 'no result' }
    if ($env:KAKAO_KIT_TEST_FRESH -eq '1') { return $fail }
    $work = New-TestHomeParent -Roots @([Environment]::GetFolderPath('CommonDocuments'), $PSScriptRoot)
    try {
        $runner = Join-Path $work 'run.ps1'
        $text = "param([string]`$File, [string]`$Name)`r`nImport-Module Pester -RequiredVersion 3.4.0`r`n`$r = Invoke-Pester -Path `$File -TestName `$Name -PassThru -Quiet`r`n`$inc = @(`$r.TestResult | Where-Object { `$_.Result -eq 'Inconclusive' }).Count`r`n'RESULT ' + (@(`$r.TotalCount, `$r.PassedCount, `$r.FailedCount, `$r.SkippedCount, `$r.PendingCount, `$inc) -join ' ')`r`nif (`$r.FailedCount -gt 0 -or `$r.PassedCount -ne `$r.TotalCount) { exit 1 }`r`nexit 0"
        [System.IO.File]::WriteAllText($runner, $text, (New-Object System.Text.UTF8Encoding($true)))
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'powershell.exe'
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $runner + '" "' + $TestFile + '" "' + $DescribeName + '"'
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.EnvironmentVariables['TEMP'] = $work; $psi.EnvironmentVariables['TMP'] = $work
        $psi.EnvironmentVariables['KAKAO_KIT_TEST_FRESH'] = '1'
        $proc = [Diagnostics.Process]::Start($psi)
        try {
            $out = $proc.StandardOutput.ReadToEndAsync(); $err = $proc.StandardError.ReadToEndAsync()
            if (-not $proc.WaitForExit(300000)) { try { $proc.Kill() } catch { }; return $fail }
            $line = @($out.Result -split "\r?\n" | Where-Object { $_ -match '^RESULT( \d+){6}$' } | Select-Object -Last 1)
            if ($line.Count -eq 0) { return $fail }
            $n = @($line[0] -split ' ')
            # 건너뜀·보류·결론 없음도 센다: 자식이 시험을 돌리지 않고 지나가도 통과로 보지 않게, 부르는 쪽이 정확한 수를 고정한다.
            return @{ Total = [int]$n[1]; Passed = [int]$n[2]; Failed = [int]$n[3]; Skipped = [int]$n[4]; Pending = [int]$n[5]; Inconclusive = [int]$n[6]; ExitCode = $proc.ExitCode; Summary = ($n[1..6] -join ' ') }
        }
        finally { $proc.Dispose() }
    }
    finally { try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop } catch { } }
}
