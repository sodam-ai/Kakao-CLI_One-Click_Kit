# `kakao` 만 쳤을 때 입문 안내 위에 보여 주는 "지금 상태 + 다음 할 일" (K-117 묶음 4).
# - 읽기만 한다: 레지스트리(전역 등록)와 설정 파일(사용 동의)을 읽을 뿐 쓰기·기록·잠금 파일·폴더 만들기가 없다.
# - 시간 상한 장치(작업·스레드·대기·강제 종료)는 없다. 대신 읽는 대상과 양에 구조적 상한을 둔다: 내 PC 고정·이동식 드라이브의 짧은 경로(200자 이하)에 있는
#   64KB 이하의 설정 파일 하나와 현재 사용자 레지스트리 값 둘만 동기로 읽는다. 원격(네트워크) 폴더·링크·긴 경로·큰 파일·읽기 예외는 파일을 열기 전에 또는 즉시 invalid 다.
# - 읽기 실패·손상·알 수 없는 값·일부만 성공은 모두 "조회 실패"다: 상태 줄과 다음 할 일을 전부 빼고 기존 입문 안내만 낸다.
# - 동의는 Test-KitConsent 와 별도의 읽기 판정(Get-KitConsentReadState)을 쓴다. Test-KitConsent 는 값이 없을 때와 서식이 잘못됐을 때 모두 false 라
#   "정상 미동의"와 "손상"을 가를 수 없다. 동의 가드(Assert-KitReady)와 Test-KitConsent 의 동작은 그대로다.
# - 경로·계정·방 이름·동의 시각·예외 원문은 어디에도 내지 않는다(고정 문구만).

$script:KitConsentReadMaxBytes = 65536
$script:KitConsentReadMaxPathChars = 200

# 열린 스트림 하나(읽기 전용·공유 허용)에서 최대 MaxBytes+1 바이트만 읽는다. MaxBytes 를 넘는 내용이면 $null(끝까지 읽지 않는다). 글자 변환은 BOM 을 알아본다.
function Read-KitBoundedText {
    param([string]$Path, [int]$MaxBytes)
    $stream = $null
    try {
        $share = [System.IO.FileShare]([int][System.IO.FileShare]::ReadWrite -bor [int][System.IO.FileShare]::Delete)
        $stream = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        $limit = $MaxBytes + 1
        $buffer = New-Object 'byte[]' $limit
        $total = 0
        while ($total -lt $limit) {
            $n = $stream.Read($buffer, $total, $limit - $total)
            if ($n -le 0) { break }
            $total += $n
        }
        if ($total -gt $MaxBytes) { return $null }
        $ms = New-Object System.IO.MemoryStream($buffer, 0, $total)
        $reader = New-Object System.IO.StreamReader($ms, (New-Object System.Text.UTF8Encoding($false)), $true)
        return $reader.ReadToEnd()
    }
    catch { return $null }
    finally { if ($null -ne $stream) { $stream.Dispose() } }
}

# 사용 동의 읽기 판정: accepted(동의함) / notAccepted(정상 미동의) / invalid(판독 불가). 읽기만 하고 오류를 밖으로 던지지 않는다.
# notAccepted 는 "파일이 없음이 확정"일 때(없는 파일·없는 폴더 오류가 분명히 났을 때)나, 읽혔고 consentAcceptedAt 이 없음·null 일 때만이다.
# 접근 거부·경로 오류·원격(네트워크) 폴더·상위 폴더 링크·큰 파일·손상·객체 아님·날짜가 아닌 값·서식이 다른 날짜는 모두 invalid 다(File.Exists 는 접근 오류도 false 라 쓰지 않는다).
# 원격 폴더와 링크는 파일을 열어 보기 전에 막는다(인자 없는 실행이 네트워크를 기다리지 않게).
function Get-KitConsentReadState {
    param([scriptblock]$DriveType = { param($root) (New-Object System.IO.DriveInfo($root)).DriveType })
    try {
        $raw = [string](Get-KitPaths).ConfigFile
        if ($raw.Length -gt $script:KitConsentReadMaxPathChars) { return 'invalid' }
        if (-not (Test-KitLocalPath -Path $raw -DriveType $DriveType)) { return 'invalid' }
        $file = [System.IO.Path]::GetFullPath($raw)
        if (-not (Test-KitLocalPath -Path $file -DriveType $DriveType)) { return 'invalid' }
        # 위에서부터(드라이브 뿌리 다음) 한 칸씩 확인한다: 분명히 없으면 정상 미동의, 링크이거나 확인이 안 되면 판독 불가.
        $parts = New-Object System.Collections.Generic.List[string]
        $cursor = $file
        while ($cursor -and ($cursor.Length -gt 3)) { $parts.Insert(0, $cursor); $cursor = [System.IO.Path]::GetDirectoryName($cursor) }
        foreach ($part in $parts) {
            try { $attr = [System.IO.File]::GetAttributes($part) }
            catch [System.IO.FileNotFoundException] { return 'notAccepted' }
            catch [System.IO.DirectoryNotFoundException] { return 'notAccepted' }
            catch { return 'invalid' }
            if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return 'invalid' }
            if ($part -ceq $file -and ($attr -band [System.IO.FileAttributes]::Directory) -ne 0) { return 'invalid' }
        }
        # 길이 확인은 보조일 뿐이다(확인과 읽기 사이에 파일이 바뀔 수 있다). 실제 한도는 읽는 양이다.
        $info = New-Object System.IO.FileInfo($file)
        if ($info.Length -gt $script:KitConsentReadMaxBytes) { return 'invalid' }
        $text = Read-KitBoundedText -Path $file -MaxBytes $script:KitConsentReadMaxBytes
        if ($null -eq $text) { return 'invalid' }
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

# 두 읽기를 동기로 한 번씩 한다. 성공하면 @{ PathState; Consent }, 하나라도 실패·알 수 없는 값이면 $null(조회 실패). 어떤 예외도 밖으로 내지 않는다.
function Get-KitIntroProbe {
    try {
        $consent = Get-KitConsentReadState
        if ($consent -cnotin 'accepted', 'notAccepted') { return $null }
        $pathState = [string](Get-KitPathState -Settings (Get-KitPathSettings)).State
        if ($pathState -cnotin 'registered', 'notRegistered', 'stale', 'unrecorded') { return $null }
        return @{ PathState = $pathState; Consent = [string]$consent }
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
    try { return @(Get-KitIntroStatusLines -Probe (Get-KitIntroProbe)) }
    catch { return @() }
}
