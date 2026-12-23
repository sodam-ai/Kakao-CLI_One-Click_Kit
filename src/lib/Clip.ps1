# 텍스트 클립보드 보존. 붙여넣기 자동화가 사용자의 기존 복사 내용을 지우지 않게 "저장 -> 사용 -> 복원"을 한 덩어리로 묶는다.
# 윈도우 클립보드 기록(Win+V)이나 캡처 도구가 변경 직후 클립보드를 잠깐 붙잡거나 빈 값으로 읽히게 하는 일이 실제로 있어서,
# 모든 읽기·쓰기는 "읽혔는지 확인하고, 안 읽히면 재시도하고, 끝내 안 되면 중단"한다. (빈 값을 그대로 믿고 복원하면 사용자의 복사 내용이 지워진다)
Add-Type -AssemblyName System.Windows.Forms

# 윈도우 클립보드에 닿는 호출은 전부 이 함수 한 곳에 모은다(시험이 이 접점만 가짜로 바꿔 실제 클립보드를 건드리지 않게 하려는 것).
# 각 항목은 호출 한 줄을 인자 그대로 감쌀 뿐이다. 재시도·대기·예외 처리·판정은 아래 제품 함수에 그대로 있고, 여기에는 넣지 않는다.
function New-KitRealClipboardApi {
    return @{
        ContainsImage        = { [System.Windows.Forms.Clipboard]::ContainsImage() }
        ContainsFileDropList = { [System.Windows.Forms.Clipboard]::ContainsFileDropList() }
        ContainsAudio        = { [System.Windows.Forms.Clipboard]::ContainsAudio() }
        ContainsText         = { [System.Windows.Forms.Clipboard]::ContainsText() }
        GetText              = { [System.Windows.Forms.Clipboard]::GetText() }
        GetDataObject        = { [System.Windows.Forms.Clipboard]::GetDataObject() }
        SetDataObject        = { param($Data) [System.Windows.Forms.Clipboard]::SetDataObject($Data, $true, 10, 100) }
        Clear                = { [System.Windows.Forms.Clipboard]::Clear() }
    }
}

# 제품은 항상 진짜 접점을 쓴다. 불러올 때 무조건 이 값으로 정하고, 환경 변수·명령줄·설정은 읽지 않는다(시험만 같은 범위 변수를 잠깐 바꾼다).
$script:KitClipApi = New-KitRealClipboardApi

function New-ClipboardError {
    param([Parameter(Mandatory)][string]$Key)
    $e = New-Object KakaoClipboardException -ArgumentList @(Get-Msg -Key $Key)
    # New-KitError 와 같이 문구 키를 남긴다(기록의 reason= 과 ErrorCodes 표가 쓴다. 키에는 본문이 없다).
    $e.Data['kitReason'] = $Key
    return $e
}

# 클립보드는 STA 스레드에서만 안정적으로 쓸 수 있다.
function Assert-ClipboardSta {
    $ErrorActionPreference = 'Stop'
    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
        throw (New-ClipboardError -Key 'clip.notSta')
    }
}

# 다른 프로그램이 클립보드를 잠깐 잡고 있으면 실패하므로 몇 번 다시 시도한다. 키트가 일부러 던진 거부는 재시도하지 않는다.
function Invoke-ClipboardRetry {
    param([Parameter(Mandatory)][scriptblock]$Body)
    $ErrorActionPreference = 'Stop'
    for ($i = 1; $i -le 5; $i++) {
        try { return (& $Body) }
        catch {
            if ($_.Exception -is [KakaoKitException]) { throw }
            if ($i -eq 5) { throw (New-ClipboardError -Key 'clip.busy') }
            Start-Sleep -Milliseconds 100
        }
    }
}

# 클립보드에 기대한 글이 읽힐 때까지(최대 TimeoutMs) 기다린다. 읽기가 일시적으로 비어 보이는 경우를 견딘다.
function Wait-ClipboardText {
    param([string]$Expected, [int]$TimeoutMs = 2000)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    do {
        try { if ([string]::Equals((& $script:KitClipApi.GetText), $Expected, [System.StringComparison]::Ordinal)) { return $true } } catch { }
        Start-Sleep -Milliseconds 50
    } while ([DateTime]::UtcNow -lt $deadline)
    return $false
}

# 지금 클립보드를 텍스트로 저장한다. 이미지·파일처럼 텍스트로 되돌릴 수 없는 내용이면 바꾸기 전에 거부한다.
# 글자가 있다고 나오는데 내용이 비어 읽히면(일시적 현상) 다시 읽고, 끝내 못 읽으면 중단한다: 비어 있다고 착각해 복원하면 원래 내용이 지워진다.
function Get-ClipboardSnapshot {
    $ErrorActionPreference = 'Stop'
    Assert-ClipboardSta
    $emptySeen = 0
    $emptyTextSeen = 0
    for ($i = 1; $i -le 40; $i++) {
        try {
            if ((& $script:KitClipApi.ContainsImage) -or (& $script:KitClipApi.ContainsFileDropList) -or (& $script:KitClipApi.ContainsAudio)) { throw (New-ClipboardError -Key 'clip.nonText') }
            if (& $script:KitClipApi.ContainsText) {
                $emptySeen = 0
                $text = & $script:KitClipApi.GetText
                if ($text.Length -gt 0) { return @{ HasText = $true; Text = $text } }
                # 일시적 빈 값은 곧 글이 읽히지만, 계속 비어 있으면 진짜 빈 글(보존할 내용 없음)이다.
                $emptyTextSeen++
                if ($emptyTextSeen -ge 20) { return @{ HasText = $false; Text = $null } }
            }
            else {
                $data = & $script:KitClipApi.GetDataObject
                if ($null -ne $data -and @($data.GetFormats()).Count -gt 0) { throw (New-ClipboardError -Key 'clip.nonText') }
                $emptySeen++
                if ($emptySeen -ge 2) { return @{ HasText = $false; Text = $null } }
            }
        }
        catch {
            if ($_.Exception -is [KakaoKitException]) { throw }
        }
        Start-Sleep -Milliseconds 80
    }
    throw (New-ClipboardError -Key 'clip.busy')
}

# 글을 클립보드에 넣는다. 기본은 윈도우 클립보드 기록·클라우드 동기화에서 빼 달라는 표시를 붙인다(대화 내용이 기록에 남지 않게).
function Set-KitClipboardText {
    param([Parameter(Mandatory)][string]$Text, [switch]$KeepInHistory)
    $data = New-Object System.Windows.Forms.DataObject
    $data.SetText($Text, [System.Windows.Forms.TextDataFormat]::UnicodeText)
    if (-not $KeepInHistory) {
        foreach ($format in 'CanIncludeInClipboardHistory', 'CanUploadToCloudClipboard', 'ExcludeClipboardContentFromMonitorProcessing') {
            $data.SetData($format, (New-Object System.IO.MemoryStream (, [byte[]](0, 0, 0, 0))))
        }
    }
    [void](Invoke-ClipboardRetry { & $script:KitClipApi.SetDataObject $data })
}

function Restore-ClipboardSnapshot {
    param([Parameter(Mandatory)][hashtable]$Snapshot)
    $ErrorActionPreference = 'Stop'
    if ($Snapshot.HasText) {
        Set-KitClipboardText -Text ([string]$Snapshot.Text) -KeepInHistory
        if (-not (Wait-ClipboardText -Expected ([string]$Snapshot.Text) -TimeoutMs 2000)) { throw (New-ClipboardError -Key 'clip.restoreFailed') }
    }
    else { [void](Invoke-ClipboardRetry { & $script:KitClipApi.Clear }) }
}

# 글만 되돌려도 잃을 것이 없는 형식 이름: 글, 윈도우가 글에서 만들어 주는 것, 클립보드 부속·표식. 이 밖의 이름은 모두 추가 형식으로 본다(서식이 아니라 표 자료·앱 내부 자료일 수도 있다).
$script:KitPlainTextFormats = @(
    'UnicodeText', 'Text', 'System.String', 'OEMText', 'Locale', 'DataObject', 'Ole Private Data',
    'CanIncludeInClipboardHistory', 'CanUploadToCloudClipboard', 'ExcludeClipboardContentFromMonitorProcessing', 'Clipboard Viewer Ignore'
)

# 덮어쓰기 전에 형식 이름 목록만 읽는다(내용은 읽지도 남기지도 않는다). 추가 형식이 없으면 $null, 있거나 확인하지 못했으면 알릴 문구 키.
# 읽기에 실패해도 던지지 않는다: 알림 때문에 원래 작업이 멈추면 안 된다.
function Get-ClipboardFormatNoticeKey {
    try {
        $names = @(Invoke-ClipboardRetry {
                $data = & $script:KitClipApi.GetDataObject
                if ($null -ne $data) { $data.GetFormats($false) }
            })
    }
    catch { return 'clip.formatUnknown' }
    # 글이 있는데 형식이 하나도 안 보이면 제대로 읽은 것이 아니다.
    if ($names.Count -eq 0) { return 'clip.formatUnknown' }
    foreach ($n in $names) { if ($script:KitPlainTextFormats -notcontains $n) { return 'clip.formatLost' } }
    return $null
}

function Use-TextClipboard {
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][scriptblock]$Action
    )
    $ErrorActionPreference = 'Stop'
    # 형식 이름은 스냅샷·거절 검사보다 먼저 읽는다(재시도 대기가 있어서). 검사와 첫 쓰기 사이에는 아무것도 넣지 않는다:
    # 그 사이가 길어지면 새로 복사한 글·이미지를 덮는다.
    Assert-ClipboardSta
    $formatNotice = Get-ClipboardFormatNoticeKey
    $snapshot = Get-ClipboardSnapshot
    if (-not $snapshot.HasText) { $formatNotice = $null }
    try {
        Set-KitClipboardText -Text $Text
        # 넣은 글이 정말 읽히는지 확인한다. 아니면 Ctrl+V가 엉뚱한 글을 붙여넣게 된다.
        if (-not (Wait-ClipboardText -Expected $Text)) { throw (New-ClipboardError -Key 'clip.setFailed') }
        return (& $Action)
    }
    finally {
        $restored = $false
        try { Restore-ClipboardSnapshot -Snapshot $snapshot; $restored = $true }
        catch {
            if (Get-Command Add-KitWarning -ErrorAction SilentlyContinue) { Add-KitWarning -Warning (Get-Msg -Key 'clip.restoreFailed') -Key 'clip.restoreFailed' }
        }
        # 글을 되돌려 쓴 뒤에만 알린다. 되돌리지 못한 때는 위의 복원 실패 경고만 낸다. 작업 성공 여부와는 상관없는 안내다.
        if ($restored -and $formatNotice -and (Get-Command Add-KitWarning -ErrorAction SilentlyContinue)) { Add-KitWarning -Warning (Get-Msg -Key $formatNotice) -Key $formatNotice }
    }
}
