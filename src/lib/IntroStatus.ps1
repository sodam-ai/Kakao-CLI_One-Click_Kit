# `kakao` 만 쳤을 때 입문 안내 위에 보여 주는 "지금 상태 + 다음 할 일" (K-117 묶음 4).
# - 읽기만 한다: 레지스트리(전역 등록)와 설정 파일(사용 동의)을 읽을 뿐 쓰기·기록·잠금 파일·폴더 만들기가 없다.
# - 읽기는 별도 작업(runspace) 하나가 하고, 작업 시작부터 두 읽기·결과 받기까지 합쳐 $script:KitIntroProbeTimeoutMs(2초)가 확정 상한이다.
#   넘으면 결과도 정리도 기다리지 않고(중단 신호만 보냄) 바로 입문 안내만 낸다. 작업은 두 읽기 뒤 스스로 끝나고, 작업 안에서는 아무것도 출력하지 않는다.
# - 읽기 실패·손상·알 수 없는 값·시간 초과·일부만 성공은 모두 "조회 실패"다: 상태 줄과 다음 할 일을 전부 빼고 기존 입문 안내만 낸다.
# - 동의는 Test-KitConsent 와 별도의 읽기 판정(Get-KitConsentReadState)을 쓴다. Test-KitConsent 는 값이 없을 때와 서식이 잘못됐을 때 모두 false 라
#   "정상 미동의"와 "손상"을 가를 수 없다. 동의 가드(Assert-KitReady)와 Test-KitConsent 의 동작은 그대로다.
# - 경로·계정·방 이름·동의 시각·예외 원문은 어디에도 내지 않는다(고정 문구만).

$script:KitIntroProbeTimeoutMs = 2000
$script:KitConsentReadMaxBytes = 1048576

# 사용 동의 읽기 판정: accepted(동의함) / notAccepted(정상 미동의) / invalid(판독 불가). 읽기만 하고 오류를 밖으로 던지지 않는다.
# notAccepted 는 설정 파일이 없거나, 읽혔고 consentAcceptedAt 이 없음·null 일 때만이다. 그 밖(손상·객체 아님·읽기 실패·큰 파일·링크·
# 날짜가 아닌 값·서식이 다른 날짜)은 모두 invalid 다.
function Get-KitConsentReadState {
    try {
        $file = (Get-KitPaths).ConfigFile
        if ([System.IO.Directory]::Exists($file)) { return 'invalid' }
        if (-not [System.IO.File]::Exists($file)) { return 'notAccepted' }
        $info = New-Object System.IO.FileInfo($file)
        if (($info.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return 'invalid' }
        if ($info.Length -gt $script:KitConsentReadMaxBytes) { return 'invalid' }
        $text = [System.IO.File]::ReadAllText($file, (New-Object System.Text.UTF8Encoding($false)))
        $cfg = $text | ConvertFrom-Json
        if ($null -eq $cfg -or $cfg.GetType().FullName -ne 'System.Management.Automation.PSCustomObject') { return 'invalid' }
        $prop = $cfg.PSObject.Properties['consentAcceptedAt']
        if ($null -eq $prop -or $null -eq $prop.Value) { return 'notAccepted' }
        $value = $prop.Value
        if ($value -is [datetime]) { return 'accepted' }
        if ($value -isnot [string]) { return 'invalid' }
        $parsed = [datetime]::MinValue
        if ([datetime]::TryParseExact($value, 'yyyy-MM-ddTHH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsed)) { return 'accepted' }
        return 'invalid'
    }
    catch { return 'invalid' }
}

# 별도 작업 안에서 도는 읽기 본문(글). 부품 폴더 경로를 인자로 받아 필요한 부품만 불러온다. 출력은 마지막 해시 하나뿐이다.
$script:KitIntroReaderScript = @'
param($LibDir)
$ErrorActionPreference = 'Stop'
. (Join-Path $LibDir 'Paths.ps1')
. (Join-Path $LibDir 'Errors.ps1')
. (Join-Path $LibDir 'PathRegistry.ps1')
. (Join-Path $LibDir 'IntroStatus.ps1')
$pathState = [string](Get-KitPathState -Settings (Get-KitPathSettings)).State
@{ PathState = $pathState; Consent = (Get-KitConsentReadState) }
'@

# 읽기 작업을 시간 상한 안에서 돌린다. 성공하면 @{ PathState; Consent }, 아니면 $null(조회 실패).
# 시계는 작업을 만들기 전에 켠다. 시간이 지나면 중단 신호만 보내고 기다리지 않는다(작업·출력이 남지 않는다: 프로세스가 끝나면 함께 사라진다).
function Invoke-KitIntroProbe {
    param([string]$ReaderScript = $script:KitIntroReaderScript, [int]$TimeoutMs = $script:KitIntroProbeTimeoutMs, [string]$LibDir = $PSScriptRoot)
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $ps = $null
    try {
        $ps = [powershell]::Create()
        [void]$ps.AddScript($ReaderScript).AddArgument($LibDir)
        $handle = $ps.BeginInvoke()
        $remaining = [int][Math]::Max(0, $TimeoutMs - $clock.ElapsedMilliseconds)
        if (-not $handle.AsyncWaitHandle.WaitOne($remaining)) {
            [void]$ps.BeginStop($null, $null)
            return $null
        }
        $out = @($ps.EndInvoke($handle))
        if ($ps.HadErrors -or $out.Count -ne 1) { $ps.Dispose(); return $null }
        $res = $out[0]
        $ps.Dispose()
        if ($res -isnot [hashtable]) { return $null }
        if ($res.PathState -cnotin 'registered', 'notRegistered', 'stale', 'unrecorded') { return $null }
        if ($res.Consent -cnotin 'accepted', 'notAccepted') { return $null }
        return @{ PathState = [string]$res.PathState; Consent = [string]$res.Consent }
    }
    catch { return $null }
}

# 조회 결과로 화면 줄을 만든다(상태 1 + 다음 할 일 3 + 확인 1 + 빈 줄 1 = 6줄). 조회 실패($null)면 빈 목록이다.
function Get-KitIntroStatusLines {
    param([AllowNull()]$Probe)
    if ($null -eq $Probe) { return @() }
    $state = [string]$Probe.PathState
    if ($state -cnotin 'registered', 'notRegistered', 'stale', 'unrecorded') { return @() }
    if ([string]$Probe.Consent -cnotin 'accepted', 'notAccepted') { return @() }
    $c = if ($Probe.Consent -ceq 'accepted') { 'y' } else { 'n' }
    $consentKey = if ($c -ceq 'y') { 'intro.consent.yes' } else { 'intro.consent.no' }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add((Get-Msg -Key ('intro.state.' + $state)) + ' ' + (Get-Msg -Key $consentKey))
    foreach ($i in 1, 2, 3) { $lines.Add('  ' + (Get-Msg -Key ('intro.next.' + $state + '.' + $c + '.' + $i))) }
    $lines.Add('  ' + (Get-Msg -Key ('intro.check.' + $state + '.' + $c)))
    $lines.Add('')
    return @($lines)
}

# kakao 만 쳤을 때 호출한다. 어떤 실패도 밖으로 내지 않고(빈 목록) 화면에 아무것도 쓰지 않는다.
function Get-KitIntroStatusBlock {
    try { return @(Get-KitIntroStatusLines -Probe (Invoke-KitIntroProbe)) }
    catch { return @() }
}
