# 기록(로그)과 오류 보고서. 대화 본문은 절대 기록하지 않는다: Write-KitLog 에는 본문을 받는 매개변수가 아예 없다.

. (Join-Path $PSScriptRoot 'Manifest.ps1')   # 새로 만든 것의 목록

$script:KitWarnings = @()
$script:KitWarningEntries = @()

# 상태 화면(status)에 보여줄 경고 모음. 같은 경고는 한 번만 담는다. 키도 함께 보관해 번호 저장 뒤 허용 목록 판정에 쓴다.
function Add-KitWarning {
    param(
        [Parameter(Mandatory)][string]$Warning,
        [AllowNull()][AllowEmptyString()][string]$Key = ''
    )
    if ($script:KitWarnings -cnotcontains $Warning) {
        $script:KitWarnings += $Warning
    }
    $k = [string]$Key
    $exists = $false
    foreach ($e in $script:KitWarningEntries) {
        if ($e.Key -ceq $k -and $e.Text -ceq $Warning) { $exists = $true; break }
    }
    if (-not $exists) {
        $script:KitWarningEntries += [pscustomobject]@{ Key = $k; Text = $Warning }
    }
}
function Get-KitWarnings { return @($script:KitWarnings) }
function Get-KitWarningEntries { return @($script:KitWarningEntries) }
function Clear-KitWarnings { $script:KitWarnings = @(); $script:KitWarningEntries = @() }

# 한 줄을 깨뜨리는 문자(줄바꿈, 구분자 |)를 없애고 길이를 자른다. 긴 글이 통째로 남지 않게 하는 안전망.
# 결과 칸은 240자까지 남긴다(다른 칸은 120자): 멈춤 줄(stopped exit=… reason=… site=… popup=… owner=… popupMs=… end=…)이 120자에서 잘려 뒤의 popupMs·raised·end 가 빠졌던 것을 고쳤다.
function ConvertTo-LogField {
    param([string]$Value, [int]$Max = 120)
    $s = ($Value -replace '[\r\n|]+', ' ').Trim()
    if ($s.Length -gt $Max) { $s = $s.Substring(0, $Max) }
    if ($s.Length -eq 0) { $s = '-' }
    return $s
}

# 1MB를 넘으면 kakao.log -> .1 -> .2 -> .3 으로 밀고 가장 오래된 것은 지운다.
function Invoke-KitLogRotation {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    if ((Get-Item -LiteralPath $Path).Length -le 1048576) { return }
    if (Test-Path -LiteralPath ($Path + '.3')) { Remove-Item -LiteralPath ($Path + '.3') -Force }
    foreach ($n in 2, 1) {
        $from = $Path + '.' + $n
        if (Test-Path -LiteralPath $from) { Move-Item -LiteralPath $from -Destination ($Path + '.' + ($n + 1)) -Force }
    }
    Move-Item -LiteralPath $Path -Destination ($Path + '.1') -Force
}

function Write-KitLog {
    param(
        [Parameter(Mandatory)][string]$Level,
        [Parameter(Mandatory)][string]$Command,
        [string]$Room = '-',
        [Parameter(Mandatory)][string]$Result
    )
    $ErrorActionPreference = 'Stop'
    if ($Level -cnotin 'info', 'warn', 'error') { throw ('Unknown log level: ' + $Level) }
    try {
        $paths = Get-KitPaths
        $dir = Resolve-KitStorePath $paths.LogsDir
        $file = [System.IO.Path]::Combine($dir, 'kakao.log')
        # 만들기·옮기기·지우기·덧쓰기 전에 기록 파일과 회전 파일을 모두 본다. 링크가 있거나 확인하지 못하면 아무것도 건드리지 않고 경고만 남긴다.
        if ((Get-KitStoreLinkSummary -Paths @($file, ($file + '.1'), ($file + '.2'), ($file + '.3'))) -cne 'none') { throw 'log store not usable' }
        $newDataDir = -not (Test-Path -LiteralPath $paths.DataDir)
        $newLogs = -not (Test-Path -LiteralPath $dir)
        if ($newLogs) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Invoke-KitLogRotation -Path $file
        $time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
        $line = '{0} | {1} | {2} | {3} | {4}' -f $time, $Level, (ConvertTo-LogField $Command), (ConvertTo-LogField $Room), (ConvertTo-LogField $Result -Max 240)
        [System.IO.File]::AppendAllText($file, $line + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
        if ($newLogs) { Add-KitManifestItem -Item 'logs' -CreatedDataDir $newDataDir }
    }
    catch { Add-KitWarning -Warning (Get-Msg -Key 'warn.logFailed') -Key 'warn.logFailed' }
}

# 저장이 실패했을 때 원인을 찾을 단서만 남긴다: 어느 저장의 어느 단계에서 어떤 종류·번호의 오류였나.
# 오류 문장은 남기지 않는다(전체 경로가 들어 있다). 이 기록이 실패해도 부르는 쪽의 원래 오류는 바뀌지 않는다.
function Write-KitSaveFailure {
    param([string]$Area, [string]$Step, [System.Exception]$Exception)
    try {
        $inner = $Exception
        while ($null -ne $inner.InnerException) { $inner = $inner.InnerException }
        Write-KitLog -Level 'warn' -Command 'save' -Result ('failed area={0} step={1} type={2} hresult=0x{3:x8}' -f $Area, $Step, $inner.GetType().Name, $inner.HResult)
    }
    catch { }
}

# 멈춘 이유를 기록용 한 단어("reason=코드")로 만든다. 멈춤 예외가 정해 둔 고정 코드(Data['kitReason'])만 쓰고, 없으면 오류 종류 이름만 쓴다.
# 오류 글(메시지)에는 대화 내용·경로·방 이름이 섞일 수 있어 어떤 경우에도 쓰지 않는다. 코드는 영문·숫자와 _ . : - 만 남기고 60자로 자른다.
function Get-KitStopReason {
    param([AllowNull()][System.Exception]$Exception)
    if ($null -eq $Exception) { return 'reason=unknown' }
    $code = $null
    if ($Exception.Data.Contains('kitReason')) { $code = [string]$Exception.Data['kitReason'] }
    if ([string]::IsNullOrEmpty($code)) { $code = 'type-' + $Exception.GetType().Name }
    $code = $code -replace '[^A-Za-z0-9_.:-]', '?'
    if ($code.Length -gt 60) { $code = $code.Substring(0, 60) }
    $out = 'reason=' + $code
    # 맨 앞 확인 정지(focus.required)일 때: 지점·시도 횟수·맨 앞 프로세스 이름. 방 창 안 열림(room.openTimeout)일 때: 화면 낱말·창 수·예/아니오.
    # 어느 쪽에도 제목·방 이름·본문은 없다. 방 창 안 열림의 칸은 아래 정해 둔 값만 통과하고, 그 밖의 글은 'unknown' 으로 바꾼다.
    $roomWords = @{ kitRoomScreen = @('chat-list', 'chat-search'); kitRoomFrontWait = @('yes', 'no') }
    foreach ($pair in @(@('kitFocusSite', 'site'), @('kitFocusTries', 'tries'), @('kitFocusFront', 'front'), @('kitPopupClass', 'popup'), @('kitPopupSize', 'size'), @('kitPopupOwner', 'owner'), @('kitRoomEnabled', 'roomEnabled'), @('kitPopupMs', 'popupMs'), @('kitPopupRaised', 'raised'), @('kitPopupEnd', 'end'), @('kitRoomScreen', 'screen'), @('kitRoomUntitled', 'untitled'), @('kitRoomFrontWait', 'frontWait'))) {
        if ($Exception.Data.Contains($pair[0])) {
            $v = [string]$Exception.Data[$pair[0]]
            if ($roomWords.ContainsKey($pair[0]) -and $roomWords[$pair[0]] -cnotcontains $v) { $v = 'unknown' }
            if ($pair[0] -ceq 'kitRoomUntitled' -and $v -cnotmatch '\A[0-9]{1,3}\z') { $v = 'unknown' }
            $v = $v -replace '[^A-Za-z0-9_.-]', '?'
            if ($v.Length -gt 40) { $v = $v.Substring(0, 40) }
            $out += (' ' + $pair[1] + '=' + $v)
        }
    }
    return $out
}

# 오류 보고서에 옮길 때 방 이름 칸을 가린다(1:1 방이면 상대 이름이다. 옛 버전이 남긴, 권한 확인 전 이름도 여기서 걸린다).
# 다섯 칸 모양이 아닌 줄은 어디에 이름이 있는지 알 수 없으므로 옮기지 않는다. 기록 파일은 바꾸지 않는다.
function Hide-KitLogRoom {
    param([AllowEmptyString()][string]$Line)
    $m = [regex]::Match($Line, '\A(?<head>\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} \| (?:info|warn|error) \| [^|]* \| )(?<room>[^|]*)(?<tail> \| [^|]*)\z')
    if (-not $m.Success) { return (Get-Msg -Key 'report.lineDropped') }
    if ($m.Groups['room'].Value -ceq '-') { return $Line }
    return $m.Groups['head'].Value + (Get-Msg -Key 'report.roomHidden') + $m.Groups['tail'].Value
}

# 환경 정보 + 최근 기록 50줄. 사용자가 복사해서 개발자에게 보여주는 용도라 대화 내용과 방 이름이 들어갈 길이 없다.
function New-KitErrorReport {
    $kakao = Get-Msg -Key 'report.unknown'
    if (Get-Command Get-KakaoInstallInfo -ErrorAction SilentlyContinue) {
        try {
            $info = Get-KakaoInstallInfo
            if ($info -and $info.Version) { $kakao = [string]$info.Version }
        }
        catch { }
    }
    $yesNo = Get-Msg -Key 'report.no'
    if (Test-KitElevated) { $yesNo = Get-Msg -Key 'report.yes' }
    $logFile = [System.IO.Path]::Combine((Resolve-KitStorePath (Get-KitPaths).LogsDir), 'kakao.log')
    $tail = @()
    # 링크 너머의 파일 내용을 보고서에 옮기지 않는다.
    if ((Get-KitStoreLinkState -Path $logFile) -cne 'none') { $tail = @(Get-Msg -Key 'report.logSkipped') }
    elseif (Test-Path -LiteralPath $logFile) { $tail = @([System.IO.File]::ReadAllLines($logFile) | Select-Object -Last 50 | ForEach-Object { Hide-KitLogRoom -Line $_ }) }
    $lines = @(
        (Get-Msg -Key 'report.title'),
        (Get-Msg -Key 'report.kit' -FormatArgs @(Get-KitVersion)),
        (Get-Msg -Key 'report.kakao' -FormatArgs @($kakao)),
        (Get-Msg -Key 'report.os' -FormatArgs @([System.Environment]::OSVersion.VersionString)),
        (Get-Msg -Key 'report.ps' -FormatArgs @($PSVersionTable.PSVersion.ToString())),
        (Get-Msg -Key 'report.elevated' -FormatArgs @($yesNo)),
        (Get-Msg -Key 'report.recentLog')
    ) + $tail
    return ($lines -join "`r`n")
}
