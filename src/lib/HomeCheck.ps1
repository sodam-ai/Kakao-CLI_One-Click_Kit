# kakao home check: 저장 위치를 읽기만 해서 점검한다(K-075 R22). 아무것도 만들거나 바꾸지 않고, 기록도 남기지 않는다.
# 설정·대화 내용을 읽지 않는다: 폴더·파일이 있는지만 본다. 실제 경로·방 이름은 화면과 --json 어디에도 내지 않는다.
# 지금 데이터 폴더와 기본 위치는 매개변수로 넣을 수 있다(시험은 임시 폴더를 넣어 실제 %LOCALAPPDATA%\KakaoKit 에 닿지 않는다).

# 경로 하나의 속성. 마지막 이름이 링크면 링크 자체의 속성이다(따라가지 않는다). 없는 경로는 $null, 그 밖의 실패는 예외다.
function Get-HomePathAttribute {
    param([string]$Path, [scriptblock]$Attributes)
    try { return [System.IO.FileAttributes](& $Attributes $Path) }
    catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] { return $null }
}

# 키트 자료가 있는가: $true 있음, $false 없음, $null 확인 불가("없음"이 아니다).
# 내 PC 드라이브의 경로가 아니면(네트워크 폴더 등) 조회하지 않는다. 내 PC 경로라도 연결 지점·심볼릭 링크는 네트워크로 이어질 수 있어,
# 드라이브 루트부터 한 단계씩 속성을 보고 링크(ReparsePoint)이거나 속성을 알 수 없으면 그 아래는 조회하지 않는다. 자료 항목이 링크여도 따라가지 않는다.
function Test-HomeKitData {
    param(
        [AllowNull()][AllowEmptyString()][string]$Dir,
        [scriptblock]$DriveType,
        [scriptblock]$Attributes = { param($path) [System.IO.File]::GetAttributes($path) }
    )
    $local = @{ Path = $Dir }
    if ($null -ne $DriveType) { $local.DriveType = $DriveType }
    if (-not (Test-KitLocalPath @local)) { return $null }
    $link = [System.IO.FileAttributes]::ReparsePoint
    try {
        $parts = @($Dir.Substring(3) -split '[\\/]' | Where-Object { $_ -ne '' -and $_ -ne '.' })
        # '..'(또는 점·공백뿐인 이름)은 검사한 단계를 되짚고, ':' 는 다른 드라이브로 바뀔 수 있다.
        if (@($parts | Where-Object { $_.TrimEnd(' ', '.') -eq '' -or $_.Contains(':') }).Count -gt 0) { return $null }
        $step = $Dir.Substring(0, 3)
        foreach ($part in @('') + $parts) {
            if ($part) { $step = [System.IO.Path]::Combine($step, $part) }
            $found = Get-HomePathAttribute -Path $step -Attributes $Attributes
            if ($null -eq $found) { return $false }
            if ($found -band $link) { return $null }
        }
    }
    catch { return $null }
    $unknown = $false
    foreach ($name in 'config.json', 'state', 'logs', 'exports', 'verify', 'manifest.json') {
        try {
            $found = Get-HomePathAttribute -Path ([System.IO.Path]::Combine($Dir, $name)) -Attributes $Attributes
            if ($null -eq $found) { continue }
            if (-not ($found -band $link)) { return $true }
            $unknown = $true
        }
        catch { $unknown = $true }
    }
    if ($unknown) { return $null }
    return $false
}

# --json 의 data 와 화면이 함께 쓰는 값. next 는 사람이 읽는 안내 문장이다(봉투의 next 는 성공이라 null).
function Get-HomeCheckData {
    param(
        [AllowEmptyString()][string]$CurrentDir = ([string](Get-KitPaths).DataDir),
        [AllowEmptyString()][string]$DefaultDir = $(if ($env:LOCALAPPDATA) { [System.IO.Path]::Combine($env:LOCALAPPDATA, 'KakaoKit') } else { '' }),
        [bool]$Custom = [bool]$env:KAKAO_KIT_HOME,
        [scriptblock]$DriveType,
        [scriptblock]$Attributes
    )
    $ErrorActionPreference = 'Stop'
    $check = @{ Path = $CurrentDir }
    if ($null -ne $DriveType) { $check.DriveType = $DriveType }
    $exportOk = [bool](Test-ExportDataDirLocal @check)
    $look = @{}
    if ($null -ne $DriveType) { $look.DriveType = $DriveType }
    if ($null -ne $Attributes) { $look.Attributes = $Attributes }
    $currentHas = Test-HomeKitData -Dir $CurrentDir @look
    $defaultHas = Test-HomeKitData -Dir $DefaultDir @look
    # 확인 불가가 하나라도 있으면 KAKAO_KIT_HOME 을 지정하라고 하지 않는다.
    $advice = if ($currentHas -or $defaultHas) { 'home.advice.keep' } elseif ($null -eq $currentHas -or $null -eq $defaultHas) { 'home.advice.unknown' } elseif ($exportOk) { 'home.advice.fine' } else { 'home.advice.set' }
    return [ordered]@{
        dataDir = if ($Custom) { 'KAKAO_KIT_HOME 지정' } else { '%LOCALAPPDATA%\KakaoKit' }
        dataDirCustom = $Custom
        exportPathOk = $exportOk
        currentHasData = $currentHas
        defaultHasData = $defaultHas
        next = Get-Msg -Key $advice
    }
}

# 종료 코드를 돌려준다. 점검 결과가 무엇이든 0 이고, 점검 자체가 실패하면 3.
function Invoke-HomeCheckCommand {
    param([switch]$Json, [hashtable]$Source = @{})
    $ErrorActionPreference = 'Stop'
    try { $data = Get-HomeCheckData @Source }
    catch {
        # 시스템 오류 원문에는 경로가 들어갈 수 있어 고정 문구만 보여 준다.
        if ($Json) { return (Write-KitFailure -Key 'error.unexpectedInfo' -Json -Exit 3) }
        Write-Host (Get-Msg -Key 'error.unexpectedInfo')
        Write-KitNextHint -Key 'error.unexpectedInfo'
        return 3
    }
    if ($Json) { return (Write-InfoJson -Code 0 -Data $data) }
    $yes = Get-Msg -Key 'report.yes'
    $no = Get-Msg -Key 'report.no'
    $word = { param($has) if ($null -eq $has) { Get-Msg -Key 'home.data.unknown' } elseif ($has) { Get-Msg -Key 'home.data.exists' } else { Get-Msg -Key 'home.data.none' } }
    Write-Host (Get-Msg -Key 'home.dataDir' -FormatArgs @($data.dataDir))
    Write-Host (Get-Msg -Key 'home.custom' -FormatArgs @($(if ($data.dataDirCustom) { $yes } else { $no })))
    Write-Host (Get-Msg -Key 'home.exportPath' -FormatArgs @($(if ($data.exportPathOk) { $yes } else { $no })))
    Write-Host (Get-Msg -Key 'home.currentData' -FormatArgs @((& $word $data.currentHasData)))
    Write-Host (Get-Msg -Key 'home.defaultData' -FormatArgs @((& $word $data.defaultHasData)))
    Write-Host (Get-Msg -Key 'error.next' -FormatArgs @($data.next))
    return 0
}
