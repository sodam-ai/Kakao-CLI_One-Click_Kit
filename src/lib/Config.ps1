# 설정 파일(config.json): 허용 목록, 방별 권한, 사용 동의.
# 허용 목록 변경·동의는 사람만 할 수 있다: -Human 스위치 + 키보드 입력이 막혀 있지 않을 것.

. (Join-Path $PSScriptRoot 'Manifest.ps1')   # 새로 만든 것의 목록

# 시험이 가짜로 바꿀 수 있게 얇은 함수로 분리했다.
function Test-InputRedirected { return [Console]::IsInputRedirected }

function Assert-HumanPath {
    param([switch]$Human)
    $ErrorActionPreference = 'Stop'
    if (-not $Human) { throw (New-KitError -Key 'error.humanOnly' -ExitCode 7) }
    if (Test-InputRedirected) { throw (New-KitError -Key 'error.humanNeedsConsole' -ExitCode 7) }
}

# 설정 파일을 읽는 순간과 바꿔 넣는 순간이 겹치지 않게 하는 짧은 잠금(키트 실행끼리). 겹치면 읽는 쪽이 파일이 없는 순간을 보고
# "처음 설치"(허용 방 0, 동의 없음)로 읽었다. 입력 잠금(Guard 의 실행 잠금)과는 별개이고, 파일 하나를 읽거나 바꾸는 동안만 잡는다.
$script:ConfigLockWaitMs = 5000

function Invoke-WithConfigLock {
    param([Parameter(Mandatory)][scriptblock]$Action)
    $ErrorActionPreference = 'Stop'
    $mutex = New-Object System.Threading.Mutex($false, 'Local\KakaoKit.ConfigFileLock')
    $held = $false
    try {
        try { $held = $mutex.WaitOne($script:ConfigLockWaitMs) }
        catch [System.Threading.AbandonedMutexException] { $held = $true }
        if (-not $held) { throw (New-KitError -Key 'error.configBusy' -ExitCode 3) }
        & $Action
    }
    finally {
        if ($held) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Get-KitConfig {
    $ErrorActionPreference = 'Stop'
    $file = (Get-KitPaths).ConfigFile
    try {
        $text = Invoke-WithConfigLock {
            if (Test-Path -LiteralPath $file) { [System.IO.File]::ReadAllText($file, (New-Object System.Text.UTF8Encoding($false))) }
            else { $null }
        }
    }
    catch [KakaoKitException] { throw }
    # 설정 손상 안내는 어느 명령에서 나오든 파일 경로 대신 비공개만 담는다.
    catch { throw (New-KitError -Key 'error.configCorrupt' -FormatArgs @('비공개') -ExitCode 3) }
    if ($null -eq $text) {
        return [pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() }
    }
    try {
        $cfg = $text | ConvertFrom-Json
        # -is [pscustomobject] 는 숫자·글자에도 참이라 쓸 수 없다. 정확한 타입 이름으로 "JSON 객체"인지 확인한다.
        if ($null -eq $cfg -or $cfg.GetType().FullName -ne 'System.Management.Automation.PSCustomObject') { throw 'not an object' }
    }
    catch { throw (New-KitError -Key 'error.configCorrupt' -FormatArgs @('비공개') -ExitCode 3) }
    return $cfg
}

# 임시 파일을 원본 자리에 한 번에 넣는다(원본이 있으면 바꿔 넣고, 없으면 옮긴다). Save-KitConfig 와 Send.ps1 의 Save-SendState 가 같이 쓴다.
# 보안 검사 같은 다른 프로그램이 파일을 아주 잠깐 열고 있으면 바꿔 넣기가 "공유 위반"(0x80070020)으로 실패한다
# (2026-12-11 W9 진단: 저장 약 4,800번 중 1번). 같은 모양으로, 바꿔치울 파일을 잠깐 못 지울 때의 "바꿀 파일을 지우지 못함"(0x80070497)도 난다
# (2026-12-18 K-114 시험: 저장 1만 5천 번 중 8번, 둘 다 같은 오류 값). 점유한 쪽이 보안 검사나 색인일 것이라는 것은 추정이고, 이 오류에서도
# 원본과 임시 파일이 각자의 이름으로 남는 것까지만 믿는다. 그래서 두 오류일 때만 잠깐 기다렸다 같은 교체를 다시 한다(최대 4번, 합계 0.75초).
# 다른 오류이거나 끝내 안 되면 그 오류를 그대로 던진다(부르는 쪽이 지금처럼 거절한다). 다시 한 일은 기록에 남겨 얼마나 자주 나는지 볼 수 있게 한다.
# 백업 경로는 [NullString]::Value 여야 한다($null 은 빈 글자로 바뀌어 오류가 난다).
$script:KitReplaceRetryDelaysMs = @(50, 100, 200, 400)
$script:KitSharingViolation = -2147024864   # 0x80070020
$script:KitUnableToRemoveReplaced = -2147023721   # 0x80070497 (ERROR_UNABLE_TO_REMOVE_REPLACED)

# 실제 교체 단계 하나(원본이 있으면 바꿔 넣고, 없으면 옮긴다). 시험은 이 단계만 대신하는 함수로 오류를 흉내 낸다.
function Invoke-KitReplaceStep {
    param([Parameter(Mandatory)][string]$Temp, [Parameter(Mandatory)][string]$Target)
    if ([System.IO.File]::Exists($Target)) { [System.IO.File]::Replace($Temp, $Target, [NullString]::Value) }
    else { [System.IO.File]::Move($Temp, $Target) }
}

function Move-KitTempIntoPlace {
    param([Parameter(Mandatory)][string]$Temp, [Parameter(Mandatory)][string]$Target, [Parameter(Mandatory)][string]$Area)
    $ErrorActionPreference = 'Stop'
    $attempt = 0
    while ($true) {
        try {
            Invoke-KitReplaceStep -Temp $Temp -Target $Target
            return
        }
        catch {
            $inner = $_.Exception
            while ($null -ne $inner.InnerException) { $inner = $inner.InnerException }
            if (($inner.HResult -ne $script:KitSharingViolation -and $inner.HResult -ne $script:KitUnableToRemoveReplaced) -or $attempt -ge $script:KitReplaceRetryDelaysMs.Count) { throw }
            if (Get-Command Write-KitSaveFailure -ErrorAction SilentlyContinue) { try { Write-KitSaveFailure -Area $Area -Step 'replace-retry' -Exception $_.Exception } catch { } }
            Start-Sleep -Milliseconds $script:KitReplaceRetryDelaysMs[$attempt]
            $attempt++
        }
    }
}

# 임시 파일 쓰기·교체·실패 정리를 모두 같은 설정 잠금 한 번 안에서 한다. 재시도로 기다리는 동안 다른 실행이 공유 임시 파일을
# 덮어써서 남의 내용이 성공으로 반영되는 일을 막는다(이 잠금은 같은 스레드에서 다시 잡아도 막히지 않아 Get-KitConfig 와 겹쳐도 교착이 없다).
function Save-KitConfig {
    param([Parameter(Mandatory)]$Config)
    $ErrorActionPreference = 'Stop'
    $paths = Get-KitPaths
    $tmp = $paths.ConfigFile + '.tmp'
    $step = 'write-temp'
    $created = $null
    try {
        $created = Invoke-WithConfigLock {
            try {
                $newDataDir = -not (Test-Path -LiteralPath $paths.DataDir)
                $newConfig = -not [System.IO.File]::Exists($paths.ConfigFile)
                if ($newDataDir) { New-Item -ItemType Directory -Path $paths.DataDir -Force | Out-Null }
                $json = ConvertTo-Json -InputObject $Config -Depth 5
                [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
                $step = 'replace'
                # 한 번에 바꿔 넣는다. Move-Item -Force 는 먼저 지우고 옮겨서, 그 사이에 멈추면 설정이 사라진다.
                Move-KitTempIntoPlace -Temp $tmp -Target $paths.ConfigFile -Area 'config'
                [pscustomobject]@{ NewConfig = $newConfig; NewDataDir = $newDataDir }
            }
            catch {
                if (Get-Command Write-KitSaveFailure -ErrorAction SilentlyContinue) { try { Write-KitSaveFailure -Area 'config' -Step $step -Exception $_.Exception } catch { } }
                # 원본이 남아 있을 때만 임시 파일을 지운다. 원본 없이 새 파일만 남은 경우라면 그것이 하나뿐인 설정이다.
                if ([System.IO.File]::Exists($paths.ConfigFile)) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
                throw
            }
        }
        if ($created.NewConfig) { Add-KitManifestItem -Item 'config' -CreatedDataDir $created.NewDataDir }
    }
    catch {
        if ($_.Exception -is [KakaoKitException]) { throw }
        throw (New-KitError -Key 'error.configSaveFailed' -FormatArgs @($paths.ConfigFile) -ExitCode 3)
    }
}

function Get-ConfigRooms {
    param([Parameter(Mandatory)]$Config)
    return @($Config.rooms | Where-Object { $null -ne $_ })
}

function Set-ConfigRooms {
    param([Parameter(Mandatory)]$Config, [object[]]$Rooms = @())
    $Config | Add-Member -NotePropertyName rooms -NotePropertyValue @($Rooms) -Force
}

# 방 이름은 글자 그대로(Ordinal) 비교한다. PowerShell 5.1 의 -ceq 는 문화권 비교라
# 너비 0 글자·소프트 하이픈·BOM 이 끼어 있어도 같은 이름으로 보기 때문에 쓰지 않는다.
function Test-SameRoomName {
    param($A, $B)
    return [string]::Equals([string]$A, [string]$B, [System.StringComparison]::Ordinal)
}

# 이름이 정확히 하나만 맞을 때만 돌려준다(없거나 중복이면 $null). 대소문자 구분.
function Find-Room {
    param([Parameter(Mandatory)]$Config, [string]$Name)
    if ([string]::IsNullOrEmpty($Name)) { return $null }
    $hits = @(Get-ConfigRooms -Config $Config | Where-Object { Test-SameRoomName $_.name $Name })
    if ($hits.Count -ne 1) { return $null }
    return $hits[0]
}

function Assert-RoomNameValid {
    param([string]$Name)
    $ErrorActionPreference = 'Stop'
    # 보이지 않는 글자(제어 문자 Cc, 너비 0·방향 바꾸기 같은 서식 문자 Cf, 줄·문단 구분자)와 너무 긴 이름은 거부한다.
    if ([string]::IsNullOrWhiteSpace($Name) -or $Name -ne $Name.Trim() -or $Name.Length -gt 100 -or $Name -match '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]') {
        throw (New-KitError -Key 'error.roomNameInvalid' -ExitCode 1)
    }
}

function Add-AllowedRoom {
    param(
        [string]$Name,
        [string]$Type,
        [Parameter(Mandatory)][bool]$SelfOnly,
        [switch]$Human
    )
    $ErrorActionPreference = 'Stop'
    Assert-HumanPath -Human:$Human
    Assert-RoomNameValid -Name $Name
    if ($Type -cnotin 'open', 'self', 'normal') { throw (New-KitError -Key 'error.roomTypeInvalid' -FormatArgs @($Type) -ExitCode 1) }
    # 읽기→변경→저장을 같은 설정 잠금 한 번으로 묶는다(낡은 설정을 읽은 쪽이 나중에 덮어쓰지 않게).
    Invoke-WithConfigLock {
        $cfg = Get-KitConfig
        if (Find-Room -Config $cfg -Name $Name) { throw (New-KitError -Key 'error.roomExists' -FormatArgs @($Name) -ExitCode 1) }
        $verified = ($Type -ne 'normal')
        $room = [pscustomobject]@{
            name     = $Name
            type     = $Type
            verified = $verified
            canRead  = $true
            canSend  = $verified
            selfOnly = $SelfOnly
            aiRead   = $false
            aiSend   = $false
            # 사람이 "이 방 입력란에는 쓰다 만 글을 남기지 않는다"고 표시했는가. 카카오톡은 방 창을 닫았다 열어도 초안을 남기므로(2026-11-14 시험),
            # 이 표시가 없는 방에는 AI 가 보낼 수 없다. 처음에는 꺼져 있다.
            noDraft  = $false
        }
        Set-ConfigRooms -Config $cfg -Rooms (@(Get-ConfigRooms -Config $cfg) + $room)
        Save-KitConfig -Config $cfg
    }
}

function Remove-AllowedRoom {
    param([string]$Name, [switch]$Human)
    $ErrorActionPreference = 'Stop'
    Assert-HumanPath -Human:$Human
    # 읽기→변경→저장을 같은 설정 잠금 한 번으로 묶는다(낡은 설정을 읽은 쪽이 나중에 덮어쓰지 않게).
    Invoke-WithConfigLock {
        $cfg = Get-KitConfig
        # 손으로 고쳐 같은 이름이 둘이 된 경우에도 지울 수 있어야 한다(지우는 것은 권한을 줄이는 방향이라 안전하다).
        $same = @(Get-ConfigRooms -Config $cfg | Where-Object { Test-SameRoomName $_.name $Name })
        if ([string]::IsNullOrEmpty($Name) -or $same.Count -eq 0) { throw (New-KitError -Key 'error.roomNotFound' -FormatArgs @($Name) -ExitCode 1) }
        Set-ConfigRooms -Config $cfg -Rooms @(Get-ConfigRooms -Config $cfg | Where-Object { -not (Test-SameRoomName $_.name $Name) })
        Save-KitConfig -Config $cfg
    }
}

function Set-RoomPermission {
    param(
        [string]$Name,
        [string]$Permission,
        [Parameter(Mandatory)][bool]$Value,
        [switch]$Human,
        # 사람 경로·권한 이름·방 확인을 모두 통과한 뒤, 저장하기 직전에 한 번 실행한다(고지 문구용).
        [scriptblock]$BeforeSave
    )
    $ErrorActionPreference = 'Stop'
    Assert-HumanPath -Human:$Human
    if ($Permission -cnotin 'aiRead', 'aiSend', 'canSend', 'noDraft') { throw (New-KitError -Key 'error.permissionInvalid' -FormatArgs @($Permission) -ExitCode 1) }
    # 읽기→변경→저장을 같은 설정 잠금 한 번으로 묶는다(낡은 설정을 읽은 쪽이 나중에 덮어쓰지 않게).
    Invoke-WithConfigLock {
        $cfg = Get-KitConfig
        $room = Find-Room -Config $cfg -Name $Name
        if (-not $room) { throw (New-KitError -Key 'error.roomNotFound' -FormatArgs @($Name) -ExitCode 1) }
        $room | Add-Member -NotePropertyName $Permission -NotePropertyValue $Value -Force
        if ($null -ne $BeforeSave) { [void](& $BeforeSave) }
        Save-KitConfig -Config $cfg
    }
}

# 권한 값은 JSON 의 진짜 true 일 때만 켜진 것으로 본다. 손으로 고친 "true"(글자)·1(숫자)·[true](배열) 같은 값은 모두 꺼진 것으로 취급한다.
# (PowerShell 에서 "true" -ne $true 는 거짓이라 글자 "true" 가 통과해 버리는 함정이 있었다)
function Test-RoomFlag {
    param($Value)
    return (($Value -is [bool]) -and ($Value -eq $true))
}

# 사람이 "초안을 남기지 않는 방"으로 표시한 방만 $true(진짜 true 일 때만). 없는 방·항목 없음·글자 "true" 는 모두 $false.
function Test-RoomNoDraft {
    param([string]$Name)
    $room = Find-Room -Config (Get-KitConfig) -Name $Name
    if (-not $room) { return $false }
    return (Test-RoomFlag $room.noDraft)
}

# 허용 목록에 정확히 있는 방만 $true. 모르는 동작·호출자는 전부 $false(안전 쪽으로 닫힘).
function Test-RoomAllowed {
    param(
        [string]$Name,
        [string]$Action,
        [string]$Caller = 'human',
        [switch]$AllowUnverifiedRoom
    )
    if ($Caller -cne 'human' -and $Caller -cne 'ai') { return $false }
    $room = Find-Room -Config (Get-KitConfig) -Name $Name
    if (-not $room) { return $false }
    switch -CaseSensitive ($Action) {
        'read' {
            if (-not (Test-RoomFlag $room.canRead)) { return $false }
            if ($Caller -ceq 'ai' -and -not (Test-RoomFlag $room.aiRead)) { return $false }
            return $true
        }
        'send' {
            if (-not (Test-RoomFlag $room.canSend)) { return $false }
            if (-not (Test-RoomFlag $room.verified)) {
                # 미검증 유형(친구 방)은 사람이 -AllowUnverifiedRoom 으로 풀어야만 보낼 수 있고, AI는 풀 수 없다.
                if ($Caller -ceq 'ai' -or -not $AllowUnverifiedRoom) { return $false }
            }
            if ($Caller -ceq 'ai' -and -not (Test-RoomFlag $room.aiSend)) { return $false }
            return $true
        }
        default { return $false }
    }
}

function Set-KitConsent {
    param([switch]$Human)
    $ErrorActionPreference = 'Stop'
    Assert-HumanPath -Human:$Human
    # 읽기→변경→저장을 같은 설정 잠금 한 번으로 묶는다(낡은 설정을 읽은 쪽이 나중에 덮어쓰지 않게).
    Invoke-WithConfigLock {
        $cfg = Get-KitConfig
        $cfg | Add-Member -NotePropertyName consentAcceptedAt -NotePropertyValue ((Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')) -Force
        Save-KitConfig -Config $cfg
    }
}

# 동의는 키트가 적는 날짜 글자(yyyy-MM-ddTHH:mm:ss)일 때만 인정한다. 손으로 고친 false·0·"no" 는 글자로 바꾸면
# 비어 있지 않아 통과해 버리므로 "비어 있지 않음"으로 판단하지 않는다.
function Test-KitConsent {
    $value = (Get-KitConfig).consentAcceptedAt
    if ($value -is [datetime]) { return $true }
    if ($value -isnot [string]) { return $false }
    $parsed = [datetime]::MinValue
    return [datetime]::TryParseExact($value, 'yyyy-MM-ddTHH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$parsed)
}

function Assert-KitReady {
    $ErrorActionPreference = 'Stop'
    if (-not (Test-KitConsent)) { throw (New-KitError -Key 'error.consentRequired' -ExitCode 5) }
}

# 검증된(실제로 시험해 본) 카카오톡 버전 목록. 파일이 없으면 빈 목록(= 읽기 전용 모드).
function Get-VerifiedKakaoVersions {
    $file = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\config\verified-versions.json'))
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    $json = [System.IO.File]::ReadAllText($file, (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json
    return @($json.verified)
}
