# kakao home check: 저장 위치를 읽기만 해서 점검한다(K-075 R22). 아무것도 만들거나 바꾸지 않고, 기록도 남기지 않는다.
# 설정·대화 내용을 읽지 않는다: 폴더·파일이 있는지만 본다. 실제 경로·방 이름은 화면과 --json 어디에도 내지 않는다.
# 지금 데이터 폴더와 기본 위치는 매개변수로 넣을 수 있다(시험은 임시 폴더를 넣어 실제 %LOCALAPPDATA%\KakaoKit 에 닿지 않는다).

# 경로 하나의 속성. 마지막 이름이 링크면 링크 자체의 속성이다(따라가지 않는다). 없는 경로는 $null, 그 밖의 실패는 예외다.
function Get-HomePathAttribute {
    param([string]$Path, [scriptblock]$Attributes)
    try { return [System.IO.FileAttributes](& $Attributes $Path) }
    catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] { return $null }
}

# 드라이브 확인(Get-HomeDriveTarget·Test-HomeDriveDirect)은 보관 위치 검사도 쓰므로 항상 불러오는 Paths.ps1 에 있다.

# 키트 자료가 있는가: $true 있음, $false 없음, $null 확인 불가("없음"이 아니다).
# 드라이브 글자부터 확인해(Test-HomeDriveDirect) 별칭·알 수 없는 드라이브면 바로 확인 불가다. 내 PC 드라이브의 경로가 아니면(네트워크 폴더 등) 조회하지 않는다. 내 PC 경로라도 연결 지점·심볼릭 링크는 네트워크로 이어질 수 있어,
# 드라이브 루트부터 한 단계씩 속성을 보고 링크(ReparsePoint)이거나 속성을 알 수 없으면 그 아래는 조회하지 않는다. 자료 항목이 링크여도 따라가지 않는다.
function Test-HomeKitData {
    param(
        [AllowNull()][AllowEmptyString()][string]$Dir,
        [scriptblock]$DriveType,
        [scriptblock]$Attributes = { param($path) [System.IO.File]::GetAttributes($path) },
        [hashtable]$Refused = @{},
        # 길을 걸으며 알게 된 것을 적는 자리: 'missing' 폴더가 없음, 'file' 끝이 폴더가 아님. 조회를 늘리지 않는다.
        [hashtable]$State = @{}
    )
    if (-not (Test-HomeDriveDirect -Path $Dir -Refused $Refused)) { return $null }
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
            if ($null -eq $found) {
                # 드라이브 루트를 못 찾는 것은 폴더가 없다는 확인이 아니다(확인 불가).
                if (-not $part) { return $null }
                $State['missing'] = $true
                return $false
            }
            if ($found -band $link) { return $null }
        }
        if (-not ($found -band [System.IO.FileAttributes]::Directory)) { $State['file'] = $true }
    }
    catch { return $null }
    $unknown = $false
    # logs 와 manifest.json 만 있는 것은 자료로 치지 않는다(받다 만 키트의 실행 기록뿐일 수 있다). 설정·보낸 기록·보관한 대화는 잃으면 안 되는 자료다.
    # config.json.tmp 는 설정 저장이 끝나지 못했을 때 하나뿐인 설정일 수 있다(Save-KitConfig). 다른 임시본은 state·exports 안이나 manifest 의 것이다.
    foreach ($name in 'config.json', 'config.json.tmp', 'state', 'exports', 'verify') {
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

# kakao export 가 링크 때문에 거절할 폴더인가(속성만 읽고 링크는 따라가지 않는다): 데이터 폴더까지의 길, exports, verify.
# 링크가 하나라도 있으면 $false, 링크는 못 찾았지만 속성을 못 읽은 곳이 있으면 $null, 그 밖에는 $true.
# 부르는 쪽이 드라이브를 먼저 확인한다(Test-HomeDriveDirect). 방별 보관 폴더·파일까지는 보지 않는다.
function Test-HomeExportNoLink {
    param(
        [string]$Dir,
        [scriptblock]$Attributes = { param($path) [System.IO.File]::GetAttributes($path) }
    )
    $link = [System.IO.FileAttributes]::ReparsePoint
    $unknown = $false
    try {
        $parts = @($Dir.Substring(3) -split '[\\/]' | Where-Object { $_ -ne '' -and $_ -ne '.' })
        if (@($parts | Where-Object { $_.TrimEnd(' ', '.') -eq '' -or $_.Contains(':') }).Count -gt 0) { return $null }
        $step = $Dir.Substring(0, 3)
        foreach ($part in @('') + $parts) {
            if ($part) { $step = [System.IO.Path]::Combine($step, $part) }
            $found = Get-HomePathAttribute -Path $step -Attributes $Attributes
            if ($null -eq $found) { return $true }
            if ($found -band $link) { return $false }
        }
    }
    catch { return $null }
    foreach ($name in 'exports', 'verify') {
        try {
            $found = Get-HomePathAttribute -Path ([System.IO.Path]::Combine($Dir, $name)) -Attributes $Attributes
            if ($null -ne $found -and ($found -band $link)) { return $false }
        }
        catch { $unknown = $true }
    }
    if ($unknown) { return $null }
    return $true
}

# 보내기가 쓰는 기록(state 폴더와 파일 네 개)까지의 길에 링크가 있는가(속성만 읽고 링크는 따라가지 않는다). 기록(logs)은 보지 않는다.
# 링크가 하나라도 있으면 $false, 링크는 못 찾았지만 속성을 못 읽은 곳이 있으면 $null, 그 밖에는 $true. 부르는 쪽이 드라이브를 먼저 확인한다.
function Test-HomeSendNoLink {
    param(
        [string]$Dir,
        [scriptblock]$Attributes = { param($path) [System.IO.File]::GetAttributes($path) }
    )
    $link = [System.IO.FileAttributes]::ReparsePoint
    $unknown = $false
    try {
        $parts = @($Dir.Substring(3) -split '[\\/]' | Where-Object { $_ -ne '' -and $_ -ne '.' })
        if (@($parts | Where-Object { $_.TrimEnd(' ', '.') -eq '' -or $_.Contains(':') }).Count -gt 0) { return $null }
        $step = $Dir.Substring(0, 3)
        foreach ($part in @('') + $parts + 'state') {
            if ($part) { $step = [System.IO.Path]::Combine($step, $part) }
            $found = Get-HomePathAttribute -Path $step -Attributes $Attributes
            if ($null -eq $found) { return $true }
            if ($found -band $link) { return $false }
        }
        foreach ($file in @(Get-KitSendStoreFiles -DataDir $Dir)) {
            try {
                $found = Get-HomePathAttribute -Path $file -Attributes $Attributes
                if ($null -ne $found -and ($found -band $link)) { return $false }
            }
            catch { $unknown = $true }
        }
    }
    catch { return $null }
    if ($unknown) { return $null }
    return $true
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
    # 별칭·알 수 없는 드라이브면 드라이브 종류도 묻지 않고 경로 글자만 본다: 글자로 거절되면 false, 아니면 알 수 없음($null).
    # 이 점검 한 번 동안 확인에 실패한 드라이브.
    $refused = @{}
    $direct = Test-HomeDriveDirect -Path $CurrentDir -Refused $refused
    if (-not $direct) { $check.DriveType = { param($root) [System.IO.DriveType]::Fixed } }
    $exportOk = [bool](Test-ExportDataDirLocal @check)
    if ($exportOk -and -not $direct) { $exportOk = $null }
    if ($exportOk) {
        $links = @{ Dir = $CurrentDir }
        if ($null -ne $Attributes) { $links.Attributes = $Attributes }
        $exportOk = Test-HomeExportNoLink @links
    }
    # 보내기 기록 자리를 쓸 수 있는가. export 가 되는지와 따로 본다(한글 이름 폴더도 보내기는 된다). 내 PC 드라이브가 아니면 묻지 않고 $null.
    $sendOk = $null
    if ($direct -and (Test-KitLocalPath @check)) {
        $store = @{ Dir = $CurrentDir }
        if ($null -ne $Attributes) { $store.Attributes = $Attributes }
        $sendOk = Test-HomeSendNoLink @store
    }
    $look = @{ Refused = $refused }
    if ($null -ne $DriveType) { $look.DriveType = $DriveType }
    if ($null -ne $Attributes) { $look.Attributes = $Attributes }
    $seen = @{}
    $currentHas = Test-HomeKitData -Dir $CurrentDir -State $seen @look
    $defaultHas = Test-HomeKitData -Dir $DefaultDir @look
    # KAKAO_KIT_HOME 으로 지정한 데이터 폴더가 없거나 파일인가, 또는 그 드라이브가 지금 없는가. 이때는 다른 안내보다 먼저 알린다.
    $homeState = $null
    if ($Custom) {
        if ($seen.ContainsKey('file')) { $homeState = 'file' }
        elseif ($seen.ContainsKey('missing')) { $homeState = 'missing' }
        elseif ($CurrentDir -cmatch '\A.:[\\/]' -and $refused.ContainsKey('absent:' + $CurrentDir.Substring(0, 2))) { $homeState = 'nodrive' }
    }
    # 파일 안에는 아무것도 저장할 수 없다.
    if ($homeState -ceq 'file') { $exportOk = $false; $sendOk = $false }
    # 확인 불가가 하나라도 있으면(내보낼 수 있는지 모르는 것 포함) KAKAO_KIT_HOME 을 지정하라고 하지 않는다.
    $advice = if ($homeState -ceq 'file') { 'home.folderFile' } elseif ($homeState -ceq 'missing') { 'home.folderMissing' } elseif ($homeState -ceq 'nodrive') { 'home.driveMissing' } elseif ($currentHas -or $defaultHas){ 'home.advice.keep' } elseif ($null -eq $currentHas -or $null -eq $defaultHas -or $null -eq $exportOk) { if ($refused.ContainsKey('compile')) { 'home.advice.compile' } else { 'home.advice.unknown' } } elseif ($exportOk) { 'home.advice.fine' } else { 'home.advice.set' }
    return [ordered]@{
        dataDir = if ($Custom) { 'KAKAO_KIT_HOME 지정' } else { '%LOCALAPPDATA%\KakaoKit' }
        dataDirCustom = $Custom
        exportPathOk = $exportOk
        currentHasData = $currentHas
        defaultHasData = $defaultHas
        sendPathOk = $sendOk
        next = Get-Msg -Key $advice
    }
}

# 종료 코드를 돌려준다. 점검 결과가 무엇이든 0 이고, 점검 자체가 실패하면 3.
function Invoke-HomeCheckCommand {
    param([switch]$Json, [hashtable]$Source = @{})
    $ErrorActionPreference = 'Stop'
    try { $data = Get-HomeCheckData @Source }
    catch {
        # 시스템 오류 원문에는 경로가 들어갈 수 있어 고정 문구만 보여 준다. 컴파일 실패 표시가 있을 때만 "다음" 줄이 임시 폴더 안내로 바뀐다.
        $hint = if ($null -ne (Get-KitCompileStage -Exception $_.Exception)) { Get-Msg -Key 'error.compileHint' } else { $null }
        if ($Json) {
            if ($null -ne $hint) { return (Write-KitFailure -Key 'error.unexpectedInfo' -Json -Exit 3 -Next $hint) }
            return (Write-KitFailure -Key 'error.unexpectedInfo' -Json -Exit 3)
        }
        Write-Host (Get-Msg -Key 'error.unexpectedInfo')
        if ($null -ne $hint) { Write-KitNextHint -Key 'error.unexpectedInfo' -Next $hint }
        else { Write-KitNextHint -Key 'error.unexpectedInfo' }
        return 3
    }
    if ($Json) { return (Write-InfoJson -Code 0 -Data $data) }
    $yes = Get-Msg -Key 'report.yes'
    $no = Get-Msg -Key 'report.no'
    $word = { param($has) if ($null -eq $has) { Get-Msg -Key 'home.data.unknown' } elseif ($has) { Get-Msg -Key 'home.data.exists' } else { Get-Msg -Key 'home.data.none' } }
    Write-Host (Get-Msg -Key 'home.dataDir' -FormatArgs @($data.dataDir))
    Write-Host (Get-Msg -Key 'home.custom' -FormatArgs @($(if ($data.dataDirCustom) { $yes } else { $no })))
    Write-Host (Get-Msg -Key 'home.exportPath' -FormatArgs @($(if ($null -eq $data.exportPathOk) { Get-Msg -Key 'home.data.unknown' } elseif ($data.exportPathOk) { $yes } else { $no })))
    Write-Host (Get-Msg -Key 'home.currentData' -FormatArgs @((& $word $data.currentHasData)))
    Write-Host (Get-Msg -Key 'home.defaultData' -FormatArgs @((& $word $data.defaultHasData)))
    Write-Host (Get-Msg -Key 'home.sendPath' -FormatArgs @($(if ($null -eq $data.sendPathOk) { Get-Msg -Key 'home.data.unknown' } elseif ($data.sendPathOk) { $yes } elseif ($data.next -ceq (Get-Msg -Key 'home.folderFile')) { $no } else { Get-Msg -Key 'home.sendPath.linked' })))
    Write-Host (Get-Msg -Key 'error.next' -FormatArgs @($data.next))
    return 0
}
