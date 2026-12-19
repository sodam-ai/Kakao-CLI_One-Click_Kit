# 전역 kakao 등록(PATH). 키트 폴더 하나를 "내 계정의 PATH"에 더하거나 빼기만 한다. 관리자 권한이 필요 없다(현재 사용자 레지스트리만 쓴다).
# - 실제 위치(HKCU\Environment, HKCU\Software\KakaoKit)는 Get-KitPathRegistryDefaults 한 곳에만 적는다. 나머지 함수는 설정(-Settings)으로 받은 위치만 쓴다.
#   그래서 시험은 시험 전용 키를 넘기고, 시험에서 실제 PATH 에는 쓰지도 읽지도 않는다.
# - HKCU 밖(컴퓨터 전체 설정)은 거절한다. 환경 변수를 한 번에 바꾸는 시스템 명령은 쓰지 않는다(값이 잘리거나 %변수%가 풀려 버린다).
# - PATH 값은 원래 종류(REG_EXPAND_SZ 등)와 %변수% 그대로 읽고 쓴다. 더하기 전에 원래 값을 키트 전용 키에 보관한다.
# - 뺄 때 지울 대상은 기록에 적힌 글자가 아니라 키트가 지금 계산한 자기 폴더(Settings.Folder) 한 줄이다. 기록(PathEntry·식별자·원래 값 보관)은 그 폴더와 글자 그대로 맞을 때만 확인용으로 쓴다.
#   같은 글자 한 줄만 뺀다. 같은 폴더의 다른 표기(%변수%·대소문자·끝 역슬래시)나 나중에 사람이 넣은 줄은 건드리지 않는다.
#   기록이 손상됐거나 폴더와 다르거나, 같은 글자가 둘 이상이거나, 닮은 줄만 있어 어느 것이 키트 것인지 모르면 아무것도 바꾸지 않고 멈춘다.
# - 등록마다 식별자(PathRegistrationId)를 적고, 해제는 확인 질문 전에 읽은 식별자·PATH 값·종류를 잠금 안에서 쓰기 직전에 다시 읽어 대조한다(다르면 멈춤).
# - 여러 단계 중 하나가 실패하면 이미 바꾼 것을 단계별로 되돌린다. PATH 는 '비교 후 교체'로만 되돌린다: 지금 값이 키트가 방금 쓴 값과 글자·종류까지 같을 때만 쓰고,
#   다르면(다른 프로그램이 그 사이에 바꿈) PATH 를 건드리지 않는다. 되돌리기까지 실패하면 path.partial 로 알린다(보장 범위는 설명서 참고).
# - 상태는 경로를 밖으로 내지 않는다(registered / notRegistered / stale / unrecorded 네 가지 이름만).

# 실제로 쓰는 레지스트리 위치. 이 두 줄 밖에는 실제 위치를 적지 않는다(시험이 소스를 훑어 확인한다).
function Get-KitPathRegistryDefaults {
    return @{
        EnvironmentKey = 'HKCU:\Environment'
        RecordKey      = 'HKCU:\Software\KakaoKit'
    }
}

# 등록할 폴더 = 이 키트가 있는 폴더(kakao.cmd 가 있는 곳). 알림은 Win32.ps1 의 Send-KitEnvironmentChange 한 곳이다.
function Get-KitPathSettings {
    $defaults = Get-KitPathRegistryDefaults
    return @{
        EnvironmentKey = [string]$defaults.EnvironmentKey
        RecordKey      = [string]$defaults.RecordKey
        Folder         = [System.IO.Path]::GetFullPath((Split-Path -Parent (Split-Path -Parent $PSScriptRoot))).TrimEnd('\')
        LockName       = 'Local\KakaoKit.PathLock'
        Broadcast      = { [void](Send-KitEnvironmentChange) }
    }
}

# HKCU:\ 로 시작하는 위치만 받는다. 현재 사용자 아래의 하위 키 이름을 돌려준다.
function Get-KitRegistrySubKey {
    param([Parameter(Mandatory)][string]$Path)
    $ErrorActionPreference = 'Stop'
    if ($Path -notmatch '\AHKCU:\\(?<sub>[^\\\r\n][^\r\n]*)\z') { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
    return $Matches['sub'].TrimEnd('\')
}

# 값 하나를 있는 그대로(%변수% 를 풀지 않고) 읽는다. 키나 값이 없으면 Exists 가 $false.
function Read-KitRegistryValue {
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Name)
    $ErrorActionPreference = 'Stop'
    $sub = Get-KitRegistrySubKey -Path $Key
    $handle = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub, $false)
    if ($null -eq $handle) { return @{ Exists = $false; Value = $null; Kind = '' } }
    try {
        $real = @($handle.GetValueNames() | Where-Object { $_ -ieq $Name })[0]
        if ($null -eq $real) { return @{ Exists = $false; Value = $null; Kind = '' } }
        $kind = [string]$handle.GetValueKind($real)
        $value = $handle.GetValue($real, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        return @{ Exists = $true; Value = $value; Kind = $kind }
    }
    finally { $handle.Dispose() }
}

function Write-KitRegistryValue {
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Value,
        [ValidateSet('String', 'ExpandString')][string]$Kind = 'String'
    )
    $ErrorActionPreference = 'Stop'
    $sub = Get-KitRegistrySubKey -Path $Key
    $handle = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    try { $handle.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind) }
    finally { $handle.Dispose() }
}

function Remove-KitRegistryValue {
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Name)
    $ErrorActionPreference = 'Stop'
    $sub = Get-KitRegistrySubKey -Path $Key
    $handle = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub, $true)
    if ($null -eq $handle) { return }
    try { $handle.DeleteValue($Name, $false) }
    finally { $handle.Dispose() }
}

# PATH 한 줄을 비교용 글자로 바꾼다: 따옴표·끝의 \ 를 떼고 %변수% 를 풀며, 비교는 대소문자를 가리지 않는다.
function ConvertTo-KitPathKey {
    param([AllowNull()][AllowEmptyString()][string]$Entry)
    if ([string]::IsNullOrWhiteSpace($Entry)) { return '' }
    return [Environment]::ExpandEnvironmentVariables($Entry.Trim().Trim('"')).TrimEnd('\', '/')
}

function Split-KitPathValue {
    param([AllowNull()][AllowEmptyString()][string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return [string[]]@() }
    return [string[]]$Value.Split(';')
}

# 등록할 수 있는 폴더인가: 드라이브 글자로 시작, ; " % 같은 글자 없음, kakao.cmd 가 실제로 있음.
function Test-KitPathFolder {
    param([AllowNull()][AllowEmptyString()][string]$Folder)
    if ($Folder -cnotmatch '\A[A-Za-z]:\\[^;"<>|*?%\r\n]+\z') { return $false }
    return [System.IO.File]::Exists([System.IO.Path]::Combine($Folder, 'kakao.cmd'))
}

# 상태 이름: registered(지금 폴더가 PATH 에 있고 키트가 더한 기록과 같음), stale(키트가 더한 줄이 있으나 다른 폴더),
# unrecorded(지금 폴더가 PATH 에 있지만 키트가 더한 기록이 없음), notRegistered(없음).
function Get-KitPathState {
    param([Parameter(Mandatory)][hashtable]$Settings, [switch]$Raw)
    $ErrorActionPreference = 'Stop'
    $current = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
    if ($current.Exists -and $current.Kind -notin 'String', 'ExpandString') { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
    $keys = @(Split-KitPathValue ([string]$current.Value) | ForEach-Object { ConvertTo-KitPathKey $_ })
    $folderKey = ConvertTo-KitPathKey $Settings.Folder
    $record = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
    $recordKey = if ($record.Exists -and $record.Value -is [string]) { ConvertTo-KitPathKey $record.Value } else { '' }
    $folderOn = $folderKey -ne '' -and ($keys -contains $folderKey)
    $recordOn = $recordKey -ne '' -and ($keys -contains $recordKey)
    $state = 'notRegistered'
    if ($folderOn -and $recordKey -eq $folderKey) { $state = 'registered' }
    elseif ($recordOn) { $state = 'stale' }
    elseif ($folderOn) { $state = 'unrecorded' }
    # 변경 예정 단계 표식이 남아 있으면 PATH 와 기록이 맞아 보여도 등록됐다고 말하지 않는다(새 상태 이름 없이 stale). -Raw 는 변경 예정을 따로 보는 쪽(등록·해제 본체)이 쓴다.
    if (-not $Raw -and $state -in 'registered', 'unrecorded') {
        if ((Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingStage').Exists) { $state = 'stale' }
    }
    return @{ State = $state; Current = $current }
}

# JSON·화면에 낼 값(경로 없음).
function Get-KitPathStatusData {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    $state = (Get-KitPathState -Settings $Settings).State
    return [ordered]@{ state = $state; registered = ($state -eq 'registered') }
}

# 키트가 적은 PATH 한 줄(PathEntry)로 쓸 수 있는 글자인가: 드라이브 글자로 시작, ; " % 같은 글자 없음. kakao.cmd 가 아직 있는지는 보지 않는다(폴더가 옮겨졌어도 풀 수 있어야 한다).
function Test-KitPathEntryText {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    return ($Text -cmatch '\A[A-Za-z]:\\[^;"<>|*?%\r\n]+\z')
}

# 두 번 읽은 값이 글자 그대로 같은가(있는지, 종류, 값. 대소문자도 구분한다).
function Test-KitSameRegistryValue {
    param([Parameter(Mandatory)][hashtable]$A, [Parameter(Mandatory)][hashtable]$B)
    if ([bool]$A.Exists -ne [bool]$B.Exists) { return $false }
    if (-not [bool]$A.Exists) { return $true }
    return ([string]::Equals([string]$A.Kind, [string]$B.Kind, [System.StringComparison]::Ordinal) -and
        [string]::Equals([string]$A.Value, [string]$B.Value, [System.StringComparison]::Ordinal))
}

# 바꾸는 작업 전체를 감싸는 잠금(같은 계정의 kakao path 두 개가 서로 끼어들지 않게 한다). 이름과 기다리는 시간은 설정(LockName, LockWaitMs)으로 받는다.
# 잠금을 못 잡으면 아무것도 바꾸지 않고 path.failed. 잠금은 같은 키트끼리만 지킨다(윈도우 설정 창 같은 다른 프로그램은 막지 못한다).
function Invoke-KitPathLocked {
    param([Parameter(Mandatory)][hashtable]$Settings, [Parameter(Mandatory)][scriptblock]$Action)
    $ErrorActionPreference = 'Stop'
    $name = if ($Settings.ContainsKey('LockName') -and -not [string]::IsNullOrWhiteSpace([string]$Settings.LockName)) { [string]$Settings.LockName } else { 'Local\KakaoKit.PathLock' }
    $wait = if ($Settings.ContainsKey('LockWaitMs')) { [int]$Settings.LockWaitMs } else { 10000 }
    $mutex = $null
    $owned = $false
    try {
        $mutex = [System.Threading.Mutex]::new($false, $name)
        try { $owned = $mutex.WaitOne($wait) }
        catch [System.Threading.AbandonedMutexException] { $owned = $true }
        if (-not $owned) { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
        & $Action
    }
    finally {
        if ($owned) { try { $mutex.ReleaseMutex() } catch { } }
        if ($null -ne $mutex) { $mutex.Dispose() }
    }
}

# 기록 키의 값 몇 개를 지금 모습 그대로 저장해 둔다(되돌리기용). 문자열이 아닌 값이 끼어 있으면 되돌릴 수 없으니 바꾸기 전에 멈춘다.
function Get-KitRecordSnapshot {
    param([Parameter(Mandatory)][hashtable]$Settings, [Parameter(Mandatory)][string[]]$Names)
    $ErrorActionPreference = 'Stop'
    $snapshot = @{}
    foreach ($n in $Names) {
        $v = Read-KitRegistryValue -Key $Settings.RecordKey -Name $n
        if ($v.Exists -and ($v.Kind -notin 'String', 'ExpandString' -or $v.Value -isnot [string])) { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
        $snapshot[$n] = $v
    }
    return $snapshot
}

# 저장해 둔 모습으로 되돌린다. 모두 되돌렸으면 $true, 하나라도 실패했으면 $false(멈추지 않고 끝까지 시도한다).
function Restore-KitRecordSnapshot {
    param([Parameter(Mandatory)][hashtable]$Settings, [Parameter(Mandatory)][hashtable]$Snapshot)
    $ok = $true
    foreach ($n in @($Snapshot.Keys)) {
        $v = $Snapshot[$n]
        try {
            if ($v.Exists) { Write-KitRegistryValue -Key $Settings.RecordKey -Name $n -Value ([string]$v.Value) -Kind ([string]$v.Kind) }
            else { Remove-KitRegistryValue -Key $Settings.RecordKey -Name $n }
        }
        catch { $ok = $false }
    }
    return $ok
}

# PATH 를 '비교 후 교체'로만 되돌린다. 지금 값이 처음 값(Original)이면 'unchanged'(쓸 것 없음), 키트가 방금 쓴 값(Written)이면 처음 값으로 되돌리고 'restored',
# 둘 다 아니면(다른 프로그램이 바꿨다) 건드리지 않고 'foreign', 읽거나 쓰다 실패하면 'failed'. 값은 있는지·종류·글자까지 그대로 비교한다.
# 비교와 쓰기 사이는 잠글 수 없다: 그 짧은 틈에 다른 프로그램이 바꾸는 것까지는 막지 못한다(설명서 참고).
function Restore-KitPathValue {
    param([Parameter(Mandatory)][hashtable]$Settings, [Parameter(Mandatory)][hashtable]$Written, [Parameter(Mandatory)][hashtable]$Original)
    try {
        $now = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
        if (Test-KitSameRegistryValue -A $now -B $Original) { return 'unchanged' }
        if (-not (Test-KitSameRegistryValue -A $now -B $Written)) { return 'foreign' }
        if ([bool]$Original.Exists) { Write-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' -Value ([string]$Original.Value) -Kind ([string]$Original.Kind) }
        else { Remove-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' }
        return 'restored'
    }
    catch { return 'failed' }
}

# 해제에 쓸 키트 기록을 읽고 검사한다. Status: none(PathEntry 가 없음) | corrupt(있지만 믿을 수 없음) | mismatch(형식은 맞지만 키트가 지금 계산한 폴더와 다르거나 원래 값 보관에 그 폴더가 이미 들어 있음) | valid(Entry, Id, OriginalKind, OriginalValue 포함).
# 기록은 확인용이다. 지울 줄은 기록이 아니라 Settings.Folder 로 정하므로, 기록이 그 폴더와 글자 그대로 같지 않으면 믿지 않는다.
# 기록 필드끼리 앞뒤가 안 맞아도(원래 PATH 가 없었다는데 보관한 원래 값은 비어 있지 않음) 믿지 않는다(corrupt).
function Read-KitPathRecord {
    param([Parameter(Mandatory)][hashtable]$Settings)
    return (Read-KitPathRecordCore -Settings $Settings -Folder ([string]$Settings.Folder))
}

# Read-KitPathRecord 의 속살. 기록이 어느 폴더(Folder)의 것인지 인자로 받는다. 해제는 언제나 Settings.Folder 로 부르고(위 껍질), 이어 주기만 기록에 적힌 옛 폴더로 부른다.
function Read-KitPathRecordCore {
    param([Parameter(Mandatory)][hashtable]$Settings, [Parameter(Mandatory)][AllowEmptyString()][string]$Folder)
    $ErrorActionPreference = 'Stop'
    $entry = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
    if (-not $entry.Exists) { return @{ Status = 'none' } }
    $id = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathRegistrationId'
    $originalKind = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathOriginalKind'
    $originalValue = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathOriginalValue'
    $valid = $entry.Kind -ceq 'String' -and $entry.Value -is [string] -and (Test-KitPathEntryText -Text ([string]$entry.Value)) -and
        $id.Exists -and $id.Kind -ceq 'String' -and $id.Value -is [string] -and ([string]$id.Value) -cmatch '\A[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\z' -and
        $originalKind.Exists -and $originalKind.Kind -ceq 'String' -and $originalKind.Value -is [string] -and ([string]$originalKind.Value) -cin 'String', 'ExpandString', 'absent' -and
        $originalValue.Exists -and $originalValue.Kind -ceq 'String' -and $originalValue.Value -is [string] -and
        -not ([string]$originalKind.Value -ceq 'absent' -and -not [string]::IsNullOrEmpty([string]$originalValue.Value))
    if (-not $valid) { return @{ Status = 'corrupt' } }
    $target = $Folder
    if (-not (Test-KitPathEntryText -Text $target) -or -not [string]::Equals([string]$entry.Value, $target, [System.StringComparison]::Ordinal)) { return @{ Status = 'mismatch' } }
    # 원래 값 보관에 이 폴더가 이미 들어 있는지는 등록할 때와 같은 정규화(따옴표·끝 역슬래시 제거, %변수% 풀기, 대소문자 무시)로 비교한다. 실제로 지우는 줄은 이것과 달리 글자 그대로 한 건이다.
    $targetKey = ConvertTo-KitPathKey $target
    foreach ($part in @(Split-KitPathValue ([string]$originalValue.Value))) {
        if ([string]::Equals($part, $target, [System.StringComparison]::Ordinal)) { return @{ Status = 'mismatch' } }
        if ($targetKey -ne '' -and (ConvertTo-KitPathKey $part) -eq $targetKey) { return @{ Status = 'mismatch' } }
    }
    return @{ Status = 'valid'; Entry = [string]$entry.Value; Id = [string]$id.Value; OriginalKind = [string]$originalKind.Value; OriginalValue = [string]$originalValue.Value }
}

# ---- 업데이트 때 등록 이어 주기(다른 폴더로 등록된 줄을 이 폴더로 바꾼다) ----
# 키트는 폴더를 옮기거나 지우거나 내려받지 않는다. 바꾸는 것은 PATH 의 키트 줄 한 줄과 키트 기록뿐이다.
# 순서(모두 같은 잠금 안): 사람 확인 → 쓰기 직전 양쪽 다시 읽기·대조 → 기록에 변경 예정(옛→새, 바꾸기 전·후 PATH)을 먼저 남김(단계 표식은 맨 마지막)
#   → PATH 를 '비교 후 교체'로 한 번 씀 → 다시 읽어 확인 → 기록 확정(PathEntry·새 식별자, 변경 예정은 단계 표식부터 지움) → 다시 읽어 성공 판정.
# 읽기→비교→쓰기는 한 번에 일어나는 일(원자적)이 아니다: 비교와 쓰기 사이의 짧은 틈에 다른 프로그램이 바꾸는 것까지는 막지 못한다(잠금도 같은 키트끼리만 지킨다).

# 변경 예정 기록의 값 이름. 단계 표식(PathPendingStage)은 맨 마지막에 쓰고 맨 처음에 지운다.
function Get-KitPendingNames {
    return [string[]]@('PathPendingOld', 'PathPendingNew', 'PathPendingBefore', 'PathPendingAfter', 'PathPendingKind', 'PathPendingId', 'PathPendingStage')
}

# 화면에 보이거나 PATH 에 쓸 폴더 글자인가: 드라이브 글자로 시작, ; " < > | * ? % 와 제어 문자(0x00~0x1F, 0x7F~0x9F: ESC 포함)가 없다.
function Test-KitPathDisplayText {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    return ($Text -cmatch '\A[A-Za-z]:\\[^;"<>|*?%\x00-\x1f\x7f-\x9f]+\z')
}

# PATH 항목 목록에서 한 줄을 찾는다. Exact = 글자 그대로 같은 자리들, Similar = 정규화(따옴표·끝 역슬래시·%변수%·대소문자)하면 같지만 글자는 다른 줄 수.
function Find-KitPathItem {
    param([AllowEmptyCollection()][string[]]$Parts = @(), [AllowNull()][AllowEmptyString()][string]$Item)
    $exact = New-Object System.Collections.Generic.List[int]
    $similar = 0
    $key = ConvertTo-KitPathKey $Item
    for ($i = 0; $i -lt $Parts.Count; $i++) {
        if ([string]::Equals([string]$Parts[$i], $Item, [System.StringComparison]::Ordinal)) { $exact.Add($i) }
        elseif ($key -ne '' -and (ConvertTo-KitPathKey ([string]$Parts[$i])) -eq $key) { $similar++ }
    }
    return @{ Exact = @($exact); Similar = $similar }
}

# PATH 값에서 옛 줄 한 항목만 새 줄로 바꾼 값을 돌려준다(; 로 나눈 항목 중 인덱스로 찾은 한 개만 바꾸고 다시 합친다. 문자열 전체 바꾸기는 쓰지 않는다).
# 옛 줄이 글자 그대로 정확히 한 건이고 닮은 줄이 없을 때만 값을 돌려주고, 아니면 $null.
function Set-KitPathItem {
    param([AllowNull()][AllowEmptyString()][string]$Value, [string]$Old, [string]$New)
    $parts = @(Split-KitPathValue $Value)
    $found = Find-KitPathItem -Parts $parts -Item $Old
    if ($found.Exact.Count -ne 1 -or $found.Similar -ne 0) { return $null }
    $parts[$found.Exact[0]] = $New
    return ($parts -join ';')
}

# 변경 예정 값들을 읽는다(PATH 는 읽지 않는다). Status: none(하나도 없음) | partial(단계 표식이 없음: PATH 는 아직 쓰지 않은 조각) |
# broken(단계 표식은 있는데 값이 빠졌거나 형식·앞뒤 관계가 맞지 않음) | valid(Old, New, Before, After, Kind, Id). Raw 는 읽은 그대로다.
function Read-KitPathPending {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    $raw = @{}
    $any = $false
    foreach ($n in (Get-KitPendingNames)) {
        $raw[$n] = Read-KitRegistryValue -Key $Settings.RecordKey -Name $n
        if ($raw[$n].Exists) { $any = $true }
    }
    if (-not $any) { return @{ Status = 'none'; Raw = $raw } }
    if (-not $raw['PathPendingStage'].Exists) { return @{ Status = 'partial'; Raw = $raw } }
    foreach ($n in (Get-KitPendingNames)) {
        $v = $raw[$n]
        if (-not ($v.Exists -and $v.Kind -ceq 'String' -and $v.Value -is [string])) { return @{ Status = 'broken'; Raw = $raw } }
    }
    $old = [string]$raw['PathPendingOld'].Value
    $new = [string]$raw['PathPendingNew'].Value
    $before = [string]$raw['PathPendingBefore'].Value
    $after = [string]$raw['PathPendingAfter'].Value
    $kind = [string]$raw['PathPendingKind'].Value
    $id = [string]$raw['PathPendingId'].Value
    $good = ([string]$raw['PathPendingStage'].Value) -ceq 'ready' -and
        (Test-KitPathDisplayText -Text $old) -and (Test-KitPathDisplayText -Text $new) -and -not [string]::Equals($old, $new, [System.StringComparison]::Ordinal) -and
        $kind -cin 'String', 'ExpandString' -and $id -cmatch '\A[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\z' -and
        $before.Length -gt 0 -and $before.Length -le 32767 -and $after.Length -gt 0 -and $after.Length -le 32767
    if ($good) {
        $derived = Set-KitPathItem -Value $before -Old $old -New $new
        $good = $null -ne $derived -and [string]::Equals($derived, $after, [System.StringComparison]::Ordinal)
    }
    if (-not $good) { return @{ Status = 'broken'; Raw = $raw } }
    return @{ Status = 'valid'; Raw = $raw; Old = $old; New = $new; Before = $before; After = $after; Kind = $kind; Id = $id }
}

# 변경 예정과 지금 PATH 를 견준다. Case: none | partial | broken | a(PATH 가 바꾸기 전 값 그대로: 아직 안 씀) | b(PATH 가 바꾼 뒤 값이고 새 줄이 지금 폴더: 이어서 끝낼 수 있음) |
# other(PATH 가 바꾼 뒤 값이지만 새 줄이 지금 폴더가 아님) | c(둘 다 아님: 다른 프로그램이 바꿨거나 믿을 수 없음). valid 일 때만 PATH 를 읽는다.
function Get-KitPathPendingCase {
    param([Parameter(Mandatory)][hashtable]$Settings, [hashtable]$Pending)
    $ErrorActionPreference = 'Stop'
    if ($null -eq $Pending) { $Pending = Read-KitPathPending -Settings $Settings }
    if ($Pending.Status -ne 'valid') { return @{ Case = [string]$Pending.Status; Pending = $Pending; Current = $null } }
    $current = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
    $case = 'c'
    if (Test-KitSameRegistryValue -A $current -B @{ Exists = $true; Value = $Pending.Before; Kind = $Pending.Kind }) { $case = 'a' }
    elseif (Test-KitSameRegistryValue -A $current -B @{ Exists = $true; Value = $Pending.After; Kind = $Pending.Kind }) {
        $case = if ([string]::Equals([string]$Pending.New, [string]$Settings.Folder, [System.StringComparison]::Ordinal)) { 'b' } else { 'other' }
    }
    return @{ Case = $case; Pending = $Pending; Current = $current }
}

# 변경 예정 값을 지운다: 단계 표식을 가장 먼저, 그 뒤 나머지(중간에 끊겨도 표식이 없으면 조각일 뿐이다).
function Clear-KitPathPendingValues {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    Remove-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingStage'
    foreach ($n in (Get-KitPendingNames)) { if ($n -cne 'PathPendingStage') { Remove-KitRegistryValue -Key $Settings.RecordKey -Name $n } }
}

# 이어 줄 수 있는지 읽기만 하고 계획을 돌려준다(아무것도 쓰지 않는다). Ok 가 아니면 Reason: unsafe(새 폴더 등록 불가) | tooLong | record(기록을 믿을 수 없음) | path(PATH 에 옛 줄이 정확히 한 건이 아니거나 새 폴더가 이미 있음) | original(새 폴더가 원래 PATH 에 있었음).
# ① PATH 에 옛 줄이 글자 그대로 한 건(닮은 줄 없음) ② 키트 기록이 그 옛 줄의 것으로 믿을 만함(원래 PATH 에 옛 줄이 없었음 포함) ③ 새 폴더가 등록 가능(path.unsafe 검사)이고 PATH·원래 PATH 에 없음.
function Get-KitPathContinuePlan {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    $bad = { param($r) return @{ Ok = $false; Reason = $r } }
    $entry = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
    if (-not ($entry.Exists -and $entry.Kind -ceq 'String' -and $entry.Value -is [string])) { return (& $bad 'record') }
    $old = [string]$entry.Value
    if (-not (Test-KitPathDisplayText -Text $old)) { return (& $bad 'record') }
    $core = Read-KitPathRecordCore -Settings $Settings -Folder $old
    if ($core.Status -ne 'valid') { return (& $bad 'record') }
    $new = [string]$Settings.Folder
    if (-not (Test-KitPathDisplayText -Text $new) -or -not (Test-KitPathFolder -Folder $new)) { return (& $bad 'unsafe') }
    $newKey = ConvertTo-KitPathKey $new
    if ([string]::Equals($old, $new, [System.StringComparison]::Ordinal) -or (ConvertTo-KitPathKey $old) -eq $newKey) { return (& $bad 'record') }
    $current = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
    if (-not $current.Exists -or $current.Kind -notin 'String', 'ExpandString' -or $current.Value -isnot [string]) { return (& $bad 'path') }
    $parts = @(Split-KitPathValue ([string]$current.Value))
    $foundOld = Find-KitPathItem -Parts $parts -Item $old
    if ($foundOld.Exact.Count -ne 1 -or $foundOld.Similar -ne 0) { return (& $bad 'path') }
    foreach ($p in $parts) { if ((ConvertTo-KitPathKey $p) -eq $newKey) { return (& $bad 'path') } }
    foreach ($p in @(Split-KitPathValue ([string]$core.OriginalValue))) { if ((ConvertTo-KitPathKey $p) -eq $newKey) { return (& $bad 'original') } }
    $after = Set-KitPathItem -Value ([string]$current.Value) -Old $old -New $new
    if ($null -eq $after) { return (& $bad 'path') }
    if ($after.Length -gt 32767) { return (& $bad 'tooLong') }
    return @{ Ok = $true; Reason = ''; Old = $old; New = $new; Id = [string]$core.Id; Current = $current; After = $after }
}

# 이어졌는지 판정한다(읽기 전용). 모두 다시 읽어서 확인될 때만 $true: PATH 가 바꾸기 전 값에서 옛 줄 자리만 새 줄로 바꾼 것과 항목·순서·종류까지 같고,
# 기록 PathEntry 가 새 줄, PathRegistrationId 가 새 식별자이며, 변경 예정 값이 하나도 남아 있지 않다. '이어졌습니다' 문구는 이 함수가 $true 일 때만 보인다.
function Test-KitPathContinued {
    param([Parameter(Mandatory)][hashtable]$Settings, [Parameter(Mandatory)][hashtable]$Plan)
    try {
        $now = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
        if (-not $now.Exists -or $now.Value -isnot [string] -or -not [string]::Equals([string]$now.Kind, [string]$Plan.Kind, [System.StringComparison]::Ordinal)) { return $false }
        $expected = @(Split-KitPathValue ([string]$Plan.Before))
        $found = Find-KitPathItem -Parts $expected -Item ([string]$Plan.Old)
        if ($found.Exact.Count -ne 1) { return $false }
        $expected[$found.Exact[0]] = [string]$Plan.New
        $actual = @(Split-KitPathValue ([string]$now.Value))
        if ($actual.Count -ne $expected.Count) { return $false }
        for ($i = 0; $i -lt $actual.Count; $i++) { if (-not [string]::Equals([string]$actual[$i], [string]$expected[$i], [System.StringComparison]::Ordinal)) { return $false } }
        $entry = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
        if (-not ($entry.Exists -and $entry.Kind -ceq 'String' -and [string]::Equals([string]$entry.Value, [string]$Plan.New, [System.StringComparison]::Ordinal))) { return $false }
        $id = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathRegistrationId'
        if (-not ($id.Exists -and $id.Kind -ceq 'String' -and [string]::Equals([string]$id.Value, [string]$Plan.Id, [System.StringComparison]::Ordinal))) { return $false }
        foreach ($n in (Get-KitPendingNames)) { if ((Read-KitRegistryValue -Key $Settings.RecordKey -Name $n).Exists) { return $false } }
        return $true
    }
    catch { return $false }
}

# 이어 주기 본체(Add-KitPathEntry 의 잠금 안에서만 부른다). Expected 는 사람이 확인 질문을 받은 때 읽은 계획(Old, New, Id, Path)이다.
function Invoke-KitPathContinueInLock {
    param([Parameter(Mandatory)][hashtable]$Settings, [Parameter(Mandatory)][hashtable]$Expected, [bool]$ClearPending)
    $ErrorActionPreference = 'Stop'
    $plan = Get-KitPathContinuePlan -Settings $Settings
    if (-not $plan.Ok) {
        $why = switch ($plan.Reason) { 'unsafe' { 'path.unsafe' } 'tooLong' { 'path.tooLong' } default { 'path.add.changed' } }
        throw (New-KitError -Key $why -ExitCode 3)
    }
    if (-not [string]::Equals([string]$plan.Old, [string]$Expected.Old, [System.StringComparison]::Ordinal) -or
        -not [string]::Equals([string]$plan.New, [string]$Expected.New, [System.StringComparison]::Ordinal) -or
        -not [string]::Equals([string]$plan.Id, [string]$Expected.Id, [System.StringComparison]::Ordinal) -or
        -not (Test-KitSameRegistryValue -A $plan.Current -B $Expected.Path)) { throw (New-KitError -Key 'path.add.changed' -ExitCode 3) }
    $current = $plan.Current
    $kind = [string]$current.Kind
    $newId = [guid]::NewGuid().ToString('D')
    $snapshot = Get-KitRecordSnapshot -Settings $Settings -Names (@('PathEntry', 'PathRegistrationId') + (Get-KitPendingNames))
    $pathAttempted = $false
    $concurrent = $false
    try {
        if ($ClearPending) { Clear-KitPathPendingValues -Settings $Settings }
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingOld' -Value ([string]$plan.Old)
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingNew' -Value ([string]$plan.New)
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingBefore' -Value ([string]$current.Value)
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingAfter' -Value ([string]$plan.After)
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingKind' -Value $kind
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingId' -Value $newId
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingStage' -Value 'ready'
        # 쓰기 직전에 PATH 와 기록의 옛 줄을 다시 읽어 대조한다. 그 사이 바뀌었으면 PATH 는 쓰지 않고 변경 예정만 되돌린다.
        $latest = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
        $entryNow = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
        if (-not (Test-KitSameRegistryValue -A $latest -B $current) -or -not ($entryNow.Exists -and [string]::Equals([string]$entryNow.Value, [string]$plan.Old, [System.StringComparison]::Ordinal))) { $concurrent = $true; throw 'path changed before write' }
        $pathAttempted = $true
        Write-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' -Value ([string]$plan.After) -Kind $kind
        $written = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
        if (-not (Test-KitSameRegistryValue -A $written -B @{ Exists = $true; Value = [string]$plan.After; Kind = $kind })) { throw 'path is not what was written' }
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry' -Value ([string]$plan.New)
        Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathRegistrationId' -Value $newId
        Clear-KitPathPendingValues -Settings $Settings
    }
    catch {
        $pathResult = 'untouched'
        if ($pathAttempted) { $pathResult = Restore-KitPathValue -Settings $Settings -Written @{ Exists = $true; Value = [string]$plan.After; Kind = $kind } -Original $current }
        $clean = $pathResult -in 'untouched', 'unchanged', 'restored'
        if ($clean) { $clean = Restore-KitRecordSnapshot -Settings $Settings -Snapshot $snapshot }
        $reason = if (-not $clean) { 'path.partial' } elseif ($concurrent) { 'path.add.changed' } else { 'path.failed' }
        throw (New-KitError -Key $reason -ExitCode 3)
    }
    $judged = Test-KitPathContinued -Settings $Settings -Plan @{ Before = [string]$current.Value; Kind = $kind; Old = [string]$plan.Old; New = [string]$plan.New; Id = $newId }
    if (-not $judged) { throw (New-KitError -Key 'path.partial' -ExitCode 3) }
    return 'continued'
}

# 이어 주기를 끝낸다(4⒝): 변경 예정의 PATH 후값이 이미 PATH 에 있고 새 줄이 지금 폴더일 때만, PATH 는 쓰지 않고 기록만 확정한다.
function Complete-KitPathContinue {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    $result = Invoke-KitPathLocked -Settings $Settings -Action {
        $pc = Get-KitPathPendingCase -Settings $Settings
        if ($pc.Case -ne 'b') { throw (New-KitError -Key 'path.add.changed' -ExitCode 3) }
        $p = $pc.Pending
        $entry = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
        if (-not ($entry.Exists -and $entry.Kind -ceq 'String' -and $entry.Value -is [string])) { throw (New-KitError -Key 'path.add.changed' -ExitCode 3) }
        $entryText = [string]$entry.Value
        if (-not ([string]::Equals($entryText, [string]$p.Old, [System.StringComparison]::Ordinal) -or [string]::Equals($entryText, [string]$p.New, [System.StringComparison]::Ordinal))) { throw (New-KitError -Key 'path.add.changed' -ExitCode 3) }
        if ((Read-KitPathRecordCore -Settings $Settings -Folder $entryText).Status -ne 'valid') { throw (New-KitError -Key 'path.add.changed' -ExitCode 3) }
        $snapshot = Get-KitRecordSnapshot -Settings $Settings -Names (@('PathEntry', 'PathRegistrationId') + (Get-KitPendingNames))
        try {
            Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry' -Value ([string]$p.New)
            Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathRegistrationId' -Value ([string]$p.Id)
            Clear-KitPathPendingValues -Settings $Settings
        }
        catch {
            $ok = Restore-KitRecordSnapshot -Settings $Settings -Snapshot $snapshot
            throw (New-KitError -Key $(if ($ok) { 'path.failed' } else { 'path.partial' }) -ExitCode 3)
        }
        if (-not (Test-KitPathContinued -Settings $Settings -Plan @{ Before = [string]$p.Before; Kind = [string]$p.Kind; Old = [string]$p.Old; New = [string]$p.New; Id = [string]$p.Id })) { throw (New-KitError -Key 'path.partial' -ExitCode 3) }
        return 'continued'
    }
    try { & $Settings.Broadcast } catch { }
    return $result
}

# 변경 예정 표식만 지운다(PATH 는 읽기만 하고 쓰지 않는다. 등록 해제가 아니다). Expected = @{ Raw(질문 때 읽은 값들); Path(질문 때 읽은 PATH) }.
# 표식이 있는데 PATH 가 이미 바뀐 값(b·other)이면 지우지 않는다: 지우면 키트가 더한 줄의 주인 기록이 사라진다.
function Clear-KitPathPendingMarker {
    param([Parameter(Mandatory)][hashtable]$Settings, [Parameter(Mandatory)][hashtable]$Expected)
    $ErrorActionPreference = 'Stop'
    return (Invoke-KitPathLocked -Settings $Settings -Action {
        $pc = Get-KitPathPendingCase -Settings $Settings
        if ($pc.Case -in 'none', 'b', 'other') { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        foreach ($n in (Get-KitPendingNames)) {
            if (-not (Test-KitSameRegistryValue -A $pc.Pending.Raw[$n] -B $Expected.Raw[$n])) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        }
        $latest = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
        if (-not (Test-KitSameRegistryValue -A $latest -B $Expected.Path)) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        $snapshot = Get-KitRecordSnapshot -Settings $Settings -Names (Get-KitPendingNames)
        try { Clear-KitPathPendingValues -Settings $Settings }
        catch {
            $ok = Restore-KitRecordSnapshot -Settings $Settings -Snapshot $snapshot
            throw (New-KitError -Key $(if ($ok) { 'path.failed' } else { 'path.partial' }) -ExitCode 3)
        }
        return 'cleared'
    })
}

# 등록: 'added' | 'already' | 'stale'. 잠금 안에서 상태를 다시 읽고, 원래 값과 등록 기록(식별자 포함)을 키트 전용 키에 먼저 적은 뒤 PATH 를 바꾼다.
# 어느 단계가 실패하면 적은 기록을 이전 모습으로 되돌린다(PATH 는 마지막 한 번만 쓰므로 그 앞에서 멈추면 PATH 는 그대로다).
# PATH 를 쓰기 직전에 다시 읽어 처음 읽은 값과 다르면(그 사이 다른 프로그램이 바꿨다) PATH 는 건드리지 않고 기록만 되돌린 뒤 path.add.changed 로 멈춘다.
# 레지스트리 키는 어떤 경우에도 지우지 않는다(값만 비교한 뒤 되돌린다). 그래서 처음 등록이 실패하면 값은 처음 모습으로 돌아가도 빈 KakaoKit 키가 남을 수 있다(한계, 설명서에 적음).
# 'pending' = 변경 예정 표식이 남아 있어 쓰지 않고 멈춤. -Expected(확인 질문 때 읽은 계획)를 줄 때만 다른 폴더로 등록된 줄을 이 폴더로 이어 'continued' 를 돌려준다(없으면 stale 은 그대로 'stale').
function Add-KitPathEntry {
    param([Parameter(Mandatory)][hashtable]$Settings, [hashtable]$Expected)
    $ErrorActionPreference = 'Stop'
    if (-not (Test-KitPathFolder -Folder $Settings.Folder)) { throw (New-KitError -Key 'path.unsafe' -ExitCode 3) }
    $result = Invoke-KitPathLocked -Settings $Settings -Action {
        # 변경 예정은 상태 판정보다 먼저 본다(PATH 가 바뀐 뒤 끊긴 경우를 '이미 등록됨' 으로 착각하지 않게).
        $pend = Read-KitPathPending -Settings $Settings
        $pendCase = Get-KitPathPendingCase -Settings $Settings -Pending $pend
        if ($pendCase.Case -in 'broken', 'b', 'other', 'c') { return 'pending' }
        $clearPending = $pendCase.Case -in 'a', 'partial'
        $state = Get-KitPathState -Settings $Settings -Raw
        if ($state.State -in 'registered', 'unrecorded') {
            if ($pendCase.Case -eq 'a') { return 'pending' }
            if ($clearPending) {
                $leftover = Get-KitRecordSnapshot -Settings $Settings -Names (Get-KitPendingNames)
                try { Clear-KitPathPendingValues -Settings $Settings }
                catch { throw (New-KitError -Key $(if (Restore-KitRecordSnapshot -Settings $Settings -Snapshot $leftover) { 'path.failed' } else { 'path.partial' }) -ExitCode 3) }
            }
            return 'already'
        }
        if ($state.State -eq 'stale') {
            if ($null -eq $Expected) { return 'stale' }
            return (Invoke-KitPathContinueInLock -Settings $Settings -Expected $Expected -ClearPending $clearPending)
        }
        if ($null -ne $Expected) { throw (New-KitError -Key 'path.add.changed' -ExitCode 3) }
        $current = $state.Current
        $text = if ($current.Exists) { [string]$current.Value } else { '' }
        $new = if ($text.Trim().Length -eq 0) { [string]$Settings.Folder } else { $text.TrimEnd(';') + ';' + $Settings.Folder }
        if ($new.Length -gt 32767) { throw (New-KitError -Key 'path.tooLong' -ExitCode 3) }
        $kind = if ($current.Exists) { [string]$current.Kind } else { 'ExpandString' }

        $record = $Settings.RecordKey
        $snapshotNames = @('PathOriginalValue', 'PathOriginalKind', 'RegisteredAt', 'KitVersion', 'PathRegistrationId', 'PathEntry')
        if ($clearPending) { $snapshotNames += @(Get-KitPendingNames) }
        $snapshot = Get-KitRecordSnapshot -Settings $Settings -Names $snapshotNames
        $pathAttempted = $false
        $concurrent = $false
        try {
            if ($clearPending) { Clear-KitPathPendingValues -Settings $Settings }
            Write-KitRegistryValue -Key $record -Name 'PathOriginalValue' -Value $text
            Write-KitRegistryValue -Key $record -Name 'PathOriginalKind' -Value $(if ($current.Exists) { [string]$current.Kind } else { 'absent' })
            Write-KitRegistryValue -Key $record -Name 'RegisteredAt' -Value ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'))
            Write-KitRegistryValue -Key $record -Name 'KitVersion' -Value (Get-KitVersion)
            Write-KitRegistryValue -Key $record -Name 'PathRegistrationId' -Value ([guid]::NewGuid().ToString('D'))
            Write-KitRegistryValue -Key $record -Name 'PathEntry' -Value ([string]$Settings.Folder)
            # 쓰기 직전에 PATH 를 다시 읽어(있는지·종류·글자) 처음 읽은 값과 대조한다. 기록을 쓰는 사이 다른 프로그램이 바꿨다면 PATH 는 쓰지 않고 기록만 되돌린다.
            $latest = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
            if (-not (Test-KitSameRegistryValue -A $latest -B $current)) { $concurrent = $true; throw 'path changed before write' }
            $pathAttempted = $true
            Write-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' -Value $new -Kind $kind
        }
        catch {
            # PATH 는 쓰기를 시도했을 때만 '비교 후 교체'로 되돌린다. 되돌리지 못하면(다른 프로그램이 바꿈·쓰기 실패) PATH 에 키트 줄이 남아 있을 수 있으므로 기록도 그대로 둔다(상태가 어긋나지 않게).
            $pathResult = 'untouched'
            if ($pathAttempted) { $pathResult = Restore-KitPathValue -Settings $Settings -Written @{ Exists = $true; Value = $new; Kind = $kind } -Original $current }
            $clean = $pathResult -in 'untouched', 'unchanged', 'restored'
            if ($clean) { $clean = Restore-KitRecordSnapshot -Settings $Settings -Snapshot $snapshot }
            $reason = if (-not $clean) { 'path.partial' } elseif ($concurrent) { 'path.add.changed' } else { 'path.failed' }
            throw (New-KitError -Key $reason -ExitCode 3)
        }
        return 'added'
    }
    if ($result -in 'added', 'continued') { try { & $Settings.Broadcast } catch { } }
    return $result
}

# 해제: 'removed' | 'none'. 지울 줄은 키트가 지금 계산한 자기 폴더(Settings.Folder)와 글자 그대로 같은 한 줄 한 건뿐이다. 기록(PathEntry)은 확인용이라 그 폴더와 같을 때만 믿는다. 다른 표기·나중에 사람이 넣은 줄은 그대로 둔다.
# -Expected(해제 확인 질문 전에 읽은 { Id, Path })를 주면 잠금 안에서 식별자와 PATH(있는지·종류·값)를 다시 읽어 대조하고, 하나라도 다르면 아무것도 바꾸지 않고 path.remove.changed 로 멈춘다.
# 기록이 손상됐거나, 같은 글자가 둘 이상이거나, 닮은 줄만 있어 키트 것을 가려낼 수 없을 때도 같은 이유로 멈춘다. 단계가 실패하면 이미 바꾼 것을 되돌린다(되돌리지 못하면 path.partial).
function Remove-KitPathEntry {
    param([Parameter(Mandatory)][hashtable]$Settings, [hashtable]$Expected)
    $ErrorActionPreference = 'Stop'
    $result = Invoke-KitPathLocked -Settings $Settings -Action {
        # 변경 예정 표식이 있으면 PATH 줄을 지우지 않는다(표식 정리는 Clear-KitPathPendingMarker 가 따로 한다).
        if ((Read-KitPathPending -Settings $Settings).Status -in 'valid', 'broken') { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        $rec = Read-KitPathRecord -Settings $Settings
        if ($rec.Status -eq 'none') {
            if ($null -ne $Expected) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
            return 'none'
        }
        if ($rec.Status -ne 'valid') { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        $target = [string]$Settings.Folder
        if (-not [string]::Equals($target, [string]$rec.Entry, [System.StringComparison]::Ordinal)) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        if ($null -ne $Expected -and -not [string]::Equals([string]$rec.Id, [string]$Expected.Id, [System.StringComparison]::Ordinal)) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        $current = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
        if ($current.Exists -and $current.Kind -notin 'String', 'ExpandString') { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
        if ($null -ne $Expected -and -not (Test-KitSameRegistryValue -A $current -B $Expected.Path)) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }

        $text = if ($current.Exists) { [string]$current.Value } else { '' }
        $parts = @(Split-KitPathValue $text)
        $entryKey = ConvertTo-KitPathKey $target
        $exact = New-Object System.Collections.Generic.List[int]
        $similar = 0
        for ($i = 0; $i -lt $parts.Count; $i++) {
            if ([string]::Equals($parts[$i], $target, [System.StringComparison]::Ordinal)) { $exact.Add($i) }
            elseif ($entryKey -ne '' -and (ConvertTo-KitPathKey $parts[$i]) -eq $entryKey) { $similar++ }
        }
        if ($exact.Count -gt 1 -or ($exact.Count -eq 0 -and $similar -gt 0)) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }

        $snapshot = Get-KitRecordSnapshot -Settings $Settings -Names @('PathEntry', 'PathRegistrationId', 'PathRemovedAt')
        # 쓰기 직전에 PATH 와 키트 기록을 다시 읽어 처음 읽은 것과 대조한다. 하나라도 다르면 아무것도 쓰지 않고 path.remove.changed 로 멈춘다.
        try {
            $latest = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
            $again = Read-KitPathRecord -Settings $Settings
        }
        catch { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
        if (-not (Test-KitSameRegistryValue -A $latest -B $current)) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        if ($again.Status -ne 'valid' -or -not [string]::Equals([string]$again.Id, [string]$rec.Id, [System.StringComparison]::Ordinal) -or -not [string]::Equals([string]$again.Entry, [string]$rec.Entry, [System.StringComparison]::Ordinal)) { throw (New-KitError -Key 'path.remove.changed' -ExitCode 3) }
        $pathAttempted = $false
        $written = @{ Exists = $false; Value = $null; Kind = '' }
        try {
            if ($exact.Count -eq 1) {
                $kept = New-Object System.Collections.Generic.List[string]
                for ($i = 0; $i -lt $parts.Count; $i++) { if ($i -ne $exact[0]) { $kept.Add([string]$parts[$i]) } }
                $new = $kept -join ';'
                $pathAttempted = $true
                if ($new.Trim().Length -eq 0 -and $rec.OriginalKind -ceq 'absent') { Remove-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' }
                else {
                    $written = @{ Exists = $true; Value = $new; Kind = [string]$current.Kind }
                    Write-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' -Value $new -Kind ([string]$current.Kind)
                }
            }
            Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathRemovedAt' -Value ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'))
            Remove-KitRegistryValue -Key $Settings.RecordKey -Name 'PathRegistrationId'
            Remove-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
        }
        catch {
            # PATH 는 쓰기를 시도했을 때만 '비교 후 교체'로 되돌린다(다른 프로그램이 그 사이에 바꿨다면 건드리지 않고 path.partial). 기록은 항상 처음 모습으로 되돌려, 다시 해제하면 정리되게 한다.
            $pathResult = 'untouched'
            if ($pathAttempted) { $pathResult = Restore-KitPathValue -Settings $Settings -Written $written -Original $current }
            $recordOk = Restore-KitRecordSnapshot -Settings $Settings -Snapshot $snapshot
            $clean = $recordOk -and ($pathResult -in 'untouched', 'unchanged', 'restored')
            throw (New-KitError -Key $(if ($clean) { 'path.failed' } else { 'path.partial' }) -ExitCode 3)
        }
        if ($exact.Count -eq 1) { return 'removed' }
        return 'none'
    }
    if ($result -eq 'removed') { try { & $Settings.Broadcast } catch { } }
    return $result
}

# 키보드 앞의 사람인가(입력도 출력도 다른 곳으로 연결되지 않음).
function Test-KitPathConsole {
    return -not ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected)
}

# 종료 코드를 돌려준다(0 성공, 1 사용법·사람만, 3 환경). Argv 는 path 다음 인자(status | add --human | remove --human)다. JSON 은 라우터가 Get-KitPathStatusData 로 직접 낸다.
function Invoke-PathCommand {
    param([string[]]$Argv = @(), [hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    $usage = 'kakao path status [--json] | kakao path add --human | kakao path remove --human'
    $sub = if ($Argv.Count -ge 1) { [string]$Argv[0] } else { '' }
    $status = $sub -ceq 'status' -and $Argv.Count -eq 1
    $change = $sub -cin 'add', 'remove'
    if (-not $status -and -not $change) {
        Write-Host (Get-Msg -Key 'cmd.argInvalid' -FormatArgs @($usage))
        Write-KitNextHint -Key 'cmd.argInvalid'
        return 1
    }
    if ($change -and ($Argv.Count -ne 2 -or ([string]$Argv[1]) -cne '--human')) {
        if ($Argv.Count -eq 1) { Write-Host (Get-Msg -Key 'error.humanOnly'); Write-KitNextHint -Key 'error.humanOnly'; return 7 }
        Write-Host (Get-Msg -Key 'cmd.argInvalid' -FormatArgs @($usage))
        Write-KitNextHint -Key 'cmd.argInvalid'
        return 1
    }
    if ($change -and -not (Test-KitPathConsole)) {
        Write-Host (Get-Msg -Key 'error.humanNeedsConsole')
        Write-KitNextHint -Key 'error.humanNeedsConsole'
        return 7
    }
    try {
        if ($null -eq $Settings) { $Settings = Get-KitPathSettings }
        if ($status) {
            $key = 'path.state.' + (Get-KitPathState -Settings $Settings).State
            # 다른 폴더로 등록된 상태는 이어 줄 수 있는지에 따라 안내가 다르다(읽기만 하고 아무것도 쓰지 않는다).
            if ($key -ceq 'path.state.stale') {
                $key = if ((Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathPendingStage').Exists) { 'path.state.pending' }
                elseif ((Get-KitPathContinuePlan -Settings $Settings).Ok) { 'path.state.stale' }
                else { 'path.state.stale.manual' }
            }
            Write-Host (Get-Msg -Key $key)
            return 0
        }
        if ($sub -ceq 'add') {
            $pc = Get-KitPathPendingCase -Settings $Settings
            if ($pc.Case -in 'broken', 'c') {
                Write-Host (Get-Msg -Key 'path.pending.stuck')
                Write-KitNextHint -Key 'path.pending.stuck'
                return 1
            }
            if ($pc.Case -eq 'other') {
                Write-Host (Get-Msg -Key 'path.pending.other')
                Write-KitNextHint -Key 'path.pending.other'
                return 1
            }
            if ($pc.Case -eq 'b') {
                # 사람이 이미 확인해 쓴 변경 예정이고 PATH 가 그 후값과 글자·종류까지 같다: 확인 없이 기록만 마무리한다(PATH 는 쓰지 않는다).
                Write-Host (Get-Msg -Key 'path.continue.finalizing')
                [void](Complete-KitPathContinue -Settings $Settings)
                Write-Host (Get-Msg -Key 'path.continue.done')
                return 0
            }
            $state = (Get-KitPathState -Settings $Settings -Raw).State
            if ($state -in 'registered', 'unrecorded') {
                if ($pc.Case -eq 'a') {
                    Write-Host (Get-Msg -Key 'path.pending.stuck')
                    Write-KitNextHint -Key 'path.pending.stuck'
                    return 1
                }
                if ($pc.Case -eq 'partial') { [void](Add-KitPathEntry -Settings $Settings) }
                elseif ($pc.Case -eq 'none' -and (Get-KitShortcutFreeCount -Settings $Settings) -gt 0) {
                    # 이미 등록되어 있어도 만들 수 있는 바로가기가 있으면 PATH 는 다시 쓰지 않고 바로가기만 새 질문(등록 낱말)을 거쳐 보충한다.
                    if (-not (Test-KitTypedWord (Read-Host ((Get-Msg -Key 'path.shortcut.confirm') + [Environment]::NewLine + (Get-Msg -Key 'input.help') + [Environment]::NewLine + (Get-Msg -Key 'batch.terminateNote'))) '등록')) {
                        Write-Host (Get-Msg -Key 'path.shortcut.cancelled')
                        Write-KitNextHint -Key 'path.shortcut.cancelled'
                        return 1
                    }
                    [void](Invoke-KitShortcutCreate -Settings $Settings)
                    return 0
                }
                Write-Host (Get-Msg -Key 'path.add.already')
                return 0
            }
            if ($state -eq 'stale') {
                $plan = Get-KitPathContinuePlan -Settings $Settings
                if (-not $plan.Ok) {
                    if ($plan.Reason -ceq 'unsafe') { throw (New-KitError -Key 'path.unsafe' -ExitCode 3) }
                    if ($plan.Reason -ceq 'tooLong') { throw (New-KitError -Key 'path.tooLong' -ExitCode 3) }
                    Write-Host (Get-Msg -Key 'path.state.stale.manual')
                    Write-KitNextHint -Key 'path.state.stale.manual'
                    return 1
                }
                if (-not (Test-KitTypedWord (Read-Host ((Get-Msg -Key 'path.continue.confirm' -FormatArgs @([string]$plan.Old, [string]$plan.New, [Environment]::NewLine)) + [Environment]::NewLine + (Get-Msg -Key 'input.help') + [Environment]::NewLine + (Get-Msg -Key 'batch.terminateNote'))) '등록')) {
                    Write-Host (Get-Msg -Key 'path.add.cancelled')
                    Write-KitNextHint -Key 'path.add.cancelled'
                    return 1
                }
                $continued = Add-KitPathEntry -Settings $Settings -Expected @{ Old = [string]$plan.Old; New = [string]$plan.New; Id = [string]$plan.Id; Path = $plan.Current }
                if ($continued -ceq 'continued') {
                    Write-Host (Get-Msg -Key 'path.continue.done')
                    [void](Invoke-KitShortcutCreate -Settings $Settings)
                    return 0
                }
                $stopKey = if ($continued -ceq 'pending') { 'path.pending.stuck' } else { 'path.state.stale.manual' }
                Write-Host (Get-Msg -Key $stopKey)
                Write-KitNextHint -Key $stopKey
                return 1
            }
            if (-not (Test-KitTypedWord (Read-Host ((Get-Msg -Key 'path.add.confirm') + [Environment]::NewLine + (Get-Msg -Key 'input.help') + [Environment]::NewLine + (Get-Msg -Key 'batch.terminateNote'))) '등록')) {
                Write-Host (Get-Msg -Key 'path.add.cancelled')
                Write-KitNextHint -Key 'path.add.cancelled'
                return 1
            }
            $result = Add-KitPathEntry -Settings $Settings
            Write-Host (Get-Msg -Key $(if ($result -eq 'added') { 'path.add.done' } elseif ($result -eq 'stale') { 'path.state.stale' } else { 'path.add.already' }))
            if ($result -eq 'stale') { Write-KitNextHint -Key 'path.state.stale' }
            elseif ($result -eq 'added') { [void](Invoke-KitShortcutCreate -Settings $Settings) }
            return $(if ($result -eq 'stale') { 1 } else { 0 })
        }
        # 변경 예정 표식이 있으면 기록 검사보다 먼저 표식부터 다룬다. 표식이 없으면 이 갈래를 건너뛰어 아래 해제 흐름은 그대로다.
        $pc = Get-KitPathPendingCase -Settings $Settings
        if ($pc.Case -ne 'none') {
            if ($pc.Case -in 'b', 'other') {
                Write-Host (Get-Msg -Key 'path.pending.removeBlocked')
                Write-KitNextHint -Key 'path.pending.removeBlocked'
                return 1
            }
            $clearExpected = @{ Raw = $pc.Pending.Raw; Path = (Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path') }
            if (-not (Test-KitTypedWord (Read-Host ((Get-Msg -Key 'path.pending.clear.confirm') + [Environment]::NewLine + (Get-Msg -Key 'input.help') + [Environment]::NewLine + (Get-Msg -Key 'batch.terminateNote'))) '해제')) {
                Write-Host (Get-Msg -Key 'path.pending.clear.cancelled')
                Write-KitNextHint -Key 'path.pending.clear.cancelled'
                return 1
            }
            [void](Clear-KitPathPendingMarker -Settings $Settings -Expected $clearExpected)
            Write-Host (Get-Msg -Key 'path.pending.clear.done')
            Write-KitNextHint -Key 'path.pending.clear.done'
            return 1
        }
        # 확인 질문 전에 기록(등록 식별자)과 PATH 를 읽어 두고, 해제는 잠금 안에서 쓰기 직전에 다시 읽어 질문 때와 대조한다.
        $record = Read-KitPathRecord -Settings $Settings
        if ($record.Status -eq 'none') {
            Write-Host (Get-Msg -Key 'path.remove.none')
            Write-KitShortcutKeepNote -Settings $Settings
            return 0
        }
        if ($record.Status -ne 'valid') {
            Write-Host (Get-Msg -Key 'path.remove.changed')
            Write-KitNextHint -Key 'path.remove.changed'
            return 3
        }
        $expected = @{ Id = [string]$record.Id; Path = (Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path') }
        if (-not (Test-KitTypedWord (Read-Host ((Get-Msg -Key 'path.remove.confirm') + [Environment]::NewLine + (Get-Msg -Key 'input.help') + [Environment]::NewLine + (Get-Msg -Key 'batch.terminateNote'))) '해제')) {
            Write-Host (Get-Msg -Key 'path.remove.cancelled')
            Write-KitNextHint -Key 'path.remove.cancelled'
            return 1
        }
        $result = Remove-KitPathEntry -Settings $Settings -Expected $expected
        Write-Host (Get-Msg -Key $(if ($result -eq 'removed') { 'path.remove.done' } else { 'path.remove.none' }))
        # PATH 해제가 확정된 뒤에만 우리가 만든 바로가기를 정리한다(바로가기가 실패해도 PATH 결과·종료 코드는 그대로다).
        if ($result -eq 'removed') { [void](Invoke-KitShortcutRemove -Settings $Settings) }
        else { Write-KitShortcutKeepNote -Settings $Settings }
        return 0
    }
    catch {
        # 시스템 오류 원문에는 경로가 들어갈 수 있어 고정 문구만 보여 준다.
        $reason = [string]$_.Exception.Data['kitReason']
        $key = if ($reason -in 'path.unsafe', 'path.tooLong', 'path.failed', 'path.add.changed', 'path.remove.changed', 'path.partial') { $reason } else { 'path.failed' }
        Write-Host (Get-Msg -Key $key)
        Write-KitNextHint -Key $key
        return 3
    }
}

# ====================================================================================================================
# 바탕화면·시작 메뉴 바로가기(.lnk). 키트의 2_메뉴열기.bat 하나만 가리키는 바로가기를 사람이 확인한 뒤에만 만들고, 해제 때 '우리가 만든 것'만 지운다.
# - 호출은 Invoke-PathCommand 의 사람 확인(낱말 입력) 뒤 지점뿐이다. status·취소·표식만 정리·이어 줄 수 없는 갈래·kakao uninstall 은 바로가기를 만지지 않는다.
# - 두 폴더(바탕화면·시작 메뉴 프로그램)는 Get-KitShortcutFolders 한 곳에서만 얻는다. 시험은 설정(ShortcutFolders)으로 임시 폴더를 넣고,
#   시험 전용 기록 키와 임시 폴더 접두(kakaokit-test-)가 맞지 않으면 진짜 폴더로 되돌아가지 않고 던진다.
# - 같은 이름이 무엇이든 있으면 건너뛰고 덮어쓰지 않는다: 같은 폴더에 임시 .lnk 를 만들고 File.Move(이미 있으면 IOException)로 놓는다.
# - '우리 것' 증명: 만든 직후 파일의 SHA-256 을 기록 키(ShortcutHashDesktop·ShortcutHashStartMenu)에 적는다. 지울 때는 지금 파일의 해시와 속성(대상·인자·작업 폴더·설명·아이콘)이
#   모두 맞을 때만 지우고, 하나라도 다르면 그대로 둔다. 기록된 경로는 믿지 않고 지금의 폴더를 다시 얻는다. 경로·파일 이름은 화면·기록·로그에 내지 않는다.
# ====================================================================================================================
function Get-KitShortcutInfo {
    return @{
        FileName    = '카카오톡 키트.lnk'
        MenuFile    = '2_메뉴열기.bat'
        TempPrefix  = '~kakaokit-'
        Description = '카카오톡 키트 메뉴 열기 (kakaokit-menu-v1)'
        Slots       = @(
            @{ Slot = 'Desktop'; Hash = 'ShortcutHashDesktop' },
            @{ Slot = 'StartMenu'; Hash = 'ShortcutHashStartMenu' }
        )
    }
}

# 바탕화면·시작 메뉴 프로그램 폴더. 이 함수 한 곳에서만 운영체제에 묻는다. 시험이 넣은 폴더(ShortcutFolders)는 시험 전용 기록 키 + 임시 폴더 접두일 때만 받는다.
function Get-KitShortcutFolders {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    $fake = ([string]$Settings.RecordKey) -cmatch '\AHKCU:\\Software\\KakaoKitTest-[0-9a-f]{32}\\Record\z'
    if ($Settings.ContainsKey('ShortcutFolders')) {
        $given = $Settings.ShortcutFolders
        if (-not $fake -or $given -isnot [hashtable]) { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
        $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\') + '\'
        $out = @{}
        foreach ($name in 'Desktop', 'StartMenu') {
            $text = [string]$given[$name]
            if ([string]::IsNullOrWhiteSpace($text)) { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
            $full = [System.IO.Path]::GetFullPath($text)
            if (-not $full.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase)) { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
            $first = $full.Substring($tempRoot.Length).Split('\')[0]
            if (-not $first.StartsWith('kakaokit-test-', [System.StringComparison]::OrdinalIgnoreCase)) { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
            $out[$name] = $full
        }
        return $out
    }
    # 시험 전용 기록 키인데 폴더를 넣지 않았다: 진짜 바탕화면·시작 메뉴로 되돌아가지 않는다.
    if ($fake) { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
    $desktop = ''
    $programs = ''
    try { $desktop = [string][Environment]::GetFolderPath('Desktop') } catch { $desktop = '' }
    try { $programs = [string][Environment]::GetFolderPath('Programs') } catch { $programs = '' }
    return @{ Desktop = $desktop; StartMenu = $programs }
}

# 경로 하나의 속성(링크 자체, 따라가지 않는다). 없으면 Exists=$false, 그 밖의 읽기 실패는 '있는 것으로' 본다(건너뛰는 쪽이 안전하다).
function Get-KitShortcutAttr {
    param([string]$Path)
    try { return @{ Exists = $true; Unknown = $false; Attr = [System.IO.File]::GetAttributes($Path) } }
    catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] { return @{ Exists = $false; Unknown = $false; Attr = [System.IO.FileAttributes]0 } }
    catch { return @{ Exists = $true; Unknown = $true; Attr = [System.IO.FileAttributes]0 } }
}

# 일반 파일(폴더·재해석 지점이 아님)인가.
function Test-KitShortcutRegularFile {
    param($Info)
    if (-not $Info.Exists -or $Info.Unknown) { return $false }
    $bad = [System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::ReparsePoint
    return (($Info.Attr -band $bad) -eq 0)
}

# 바로가기를 둘 수 있는 폴더인가: 내 PC 의 고정 드라이브 글자 경로, 있는 폴더, 폴더 자신이 재해석 지점(링크)이 아님. 상위 폴더는 보지 않는다. 폴더는 만들지 않는다.
function Test-KitShortcutFolder {
    param([AllowNull()][AllowEmptyString()][string]$Folder)
    if ([string]::IsNullOrWhiteSpace($Folder) -or $Folder -cnotmatch '\A[A-Za-z]:\\') { return $false }
    try {
        $drive = New-Object System.IO.DriveInfo ($Folder.Substring(0, 1))
        if ($drive.DriveType -ne [System.IO.DriveType]::Fixed) { return $false }
        $attr = [System.IO.File]::GetAttributes($Folder)
    }
    catch { return $false }
    if (($attr -band [System.IO.FileAttributes]::Directory) -eq 0) { return $false }
    if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
    return $true
}

# 경로 비교용 글자: 전체 경로로 고치고(.NET 이 8.3 짧은 이름도 풀어 준다) 끝 \ 를 떼고 대소문자를 가리지 않는다. 단순 글자 비교를 쓰지 않는다.
function ConvertTo-KitShortcutPathKey {
    param([AllowNull()][AllowEmptyString()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    try { return [System.IO.Path]::GetFullPath($Path.Trim()).TrimEnd('\').ToUpperInvariant() }
    catch { return '' }
}

# 셸 개체를 만드는 곳(시험이 막힌 환경을 흉내 낼 때 바꿔 끼운다). 윈도우에 설치 없이 들어 있는 WScript.Shell 만 쓴다.
function New-KitShellObject {
    return (New-Object -ComObject WScript.Shell)
}

function Remove-KitComObject {
    param($Object)
    if ($null -eq $Object) { return }
    try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($Object) } catch { }
}

# 바로가기 파일의 속성을 읽는다. 읽지 못하면 $null.
function Read-KitShortcutProps {
    param([Parameter(Mandatory)][string]$Path)
    $shell = $null
    $link = $null
    try {
        $shell = New-KitShellObject
        $link = $shell.CreateShortcut($Path)
        return @{
            Target  = [string]$link.TargetPath
            Args    = [string]$link.Arguments
            WorkDir = [string]$link.WorkingDirectory
            Desc    = [string]$link.Description
            Icon    = [string]$link.IconLocation
        }
    }
    catch { return $null }
    finally { Remove-KitComObject $link; Remove-KitComObject $shell }
}

# 속성이 이 키트의 메뉴 바로가기와 맞는가: 'ours'(모두 맞음) | 'otherkit'(우리 표식·인자 없음, 대상이 다른 폴더의 메뉴 파일) | 'bad'.
function Get-KitShortcutVerdict {
    param($Props, [Parameter(Mandatory)][string]$KitFolder)
    if ($null -eq $Props) { return 'bad' }
    $info = Get-KitShortcutInfo
    if (-not [string]::Equals([string]$Props.Desc, $info.Description, [System.StringComparison]::Ordinal)) { return 'bad' }
    if ($Props.Args -ne '') { return 'bad' }
    if ($Props.Icon -notin ',0', '') { return 'bad' }
    $menuKey = ConvertTo-KitShortcutPathKey ([System.IO.Path]::Combine($KitFolder, $info.MenuFile))
    $targetKey = ConvertTo-KitShortcutPathKey $Props.Target
    $workKey = ConvertTo-KitShortcutPathKey $Props.WorkDir
    if ($targetKey -ne '' -and $targetKey -ceq $menuKey -and $workKey -ceq (ConvertTo-KitShortcutPathKey $KitFolder)) { return 'ours' }
    if ($targetKey -ne '' -and [string]::Equals([System.IO.Path]::GetFileName($targetKey), $info.MenuFile.ToUpperInvariant(), [System.StringComparison]::Ordinal)) { return 'otherkit' }
    return 'bad'
}

# 바이트의 SHA-256(소문자 16진수).
function Get-KitBytesHash {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([System.BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

# 파일을 읽기 공유로 열어 바이트를 읽는다(쓰는 쪽을 막지 않는다). 읽지 못하면 $null.
function Read-KitShortcutBytes {
    param([string]$Path)
    $stream = $null
    try {
        $stream = New-Object System.IO.FileStream ($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        $buffer = New-Object byte[] ([int]$stream.Length)
        $read = 0
        while ($read -lt $buffer.Length) {
            $n = $stream.Read($buffer, $read, $buffer.Length - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        if ($read -ne $buffer.Length) { return $null }
        return , $buffer
    }
    catch { return $null }
    finally { if ($null -ne $stream) { $stream.Dispose() } }
}

function Invoke-KitShortcutHook {
    param([hashtable]$Settings, [string]$Point)
    if ($Settings.ContainsKey('ShortcutHook') -and $Settings.ShortcutHook -is [scriptblock]) { & $Settings.ShortcutHook $Point }
}

# 한 자리(바탕화면 또는 시작 메뉴)의 지금 모습: 'folder'(둘 수 없는 폴더) | 'free'(만들 수 있음) | 'exists'(같은 이름이 있음, 우리 것인지 확인 못 함)
# | 'otherkit'(우리 것인데 다른 폴더의 키트를 가리킴) | 'broken'(읽을 수 없음·폴더·링크 등).
function Get-KitShortcutSlotState {
    param([hashtable]$Settings, [hashtable]$Slot, [string]$Folder, [string]$KitFolder)
    if (-not (Test-KitShortcutFolder -Folder $Folder)) { return 'folder' }
    $info = Get-KitShortcutInfo
    $final = [System.IO.Path]::Combine($Folder, $info.FileName)
    $attr = Get-KitShortcutAttr -Path $final
    if (-not $attr.Exists) { return 'free' }
    if (-not (Test-KitShortcutRegularFile -Info $attr)) { return 'broken' }
    $props = Read-KitShortcutProps -Path $final
    if ($null -eq $props) { return 'broken' }
    $verdict = Get-KitShortcutVerdict -Props $props -KitFolder $KitFolder
    if ($verdict -ceq 'otherkit') {
        $recorded = Read-KitRegistryValue -Key $Settings.RecordKey -Name $Slot.Hash
        $bytes = Read-KitShortcutBytes -Path $final
        if ($recorded.Exists -and $recorded.Value -is [string] -and $null -ne $bytes -and [string]::Equals([string]$recorded.Value, (Get-KitBytesHash -Bytes $bytes), [System.StringComparison]::OrdinalIgnoreCase)) { return 'otherkit' }
    }
    if ($props.Target -eq '' -and $props.Desc -eq '') { return 'broken' }
    return 'exists'
}

# 지금 만들 수 있는 자리 수(이름 속성만 읽는다). 등록되어 있는 사람에게 새 질문을 할지 정하는 데만 쓴다.
function Get-KitShortcutFreeCount {
    param([hashtable]$Settings)
    $folders = Get-KitShortcutFolders -Settings $Settings
    $info = Get-KitShortcutInfo
    $count = 0
    foreach ($slot in $info.Slots) {
        if ((Get-KitShortcutSlotState -Settings $Settings -Slot $slot -Folder ([string]$folders[$slot.Slot]) -KitFolder ([string]$Settings.Folder)) -ceq 'free') { $count++ }
    }
    return $count
}

# 방금 우리가 만든 임시 파일만 지운다: 이름 규칙 + 일반 파일 + 방금 쓴 바이트와 같음(해시) + 설명 표식. 하나라도 어긋나면 그대로 둔다.
function Remove-KitShortcutTemp {
    param([string]$Path, [string]$WrittenHash)
    $info = Get-KitShortcutInfo
    $attr = Get-KitShortcutAttr -Path $Path
    if (-not $attr.Exists) { return $true }
    if ([string]::IsNullOrEmpty($WrittenHash)) { return $false }
    if (-not [System.IO.Path]::GetFileName($Path).StartsWith($info.TempPrefix, [System.StringComparison]::Ordinal)) { return $false }
    if (-not (Test-KitShortcutRegularFile -Info $attr)) { return $false }
    $bytes = Read-KitShortcutBytes -Path $Path
    if ($null -eq $bytes -or -not [string]::Equals((Get-KitBytesHash -Bytes $bytes), $WrittenHash, [System.StringComparison]::Ordinal)) { return $false }
    $props = Read-KitShortcutProps -Path $Path
    if ($null -eq $props -or -not [string]::Equals([string]$props.Desc, $info.Description, [System.StringComparison]::Ordinal)) { return $false }
    try { [System.IO.File]::Delete($Path) } catch { return $false }
    return (-not (Get-KitShortcutAttr -Path $Path).Exists)
}

# 한 자리에 바로가기를 만든다. 돌려주는 값: @{ Status = created | exists | otherkit | broken | folder | fail; Leftover = 임시 파일이 남았는가 }
function New-KitShortcutOne {
    param([hashtable]$Settings, [hashtable]$Slot, [string]$Folder, [string]$KitFolder)
    $info = Get-KitShortcutInfo
    $state = Get-KitShortcutSlotState -Settings $Settings -Slot $Slot -Folder $Folder -KitFolder $KitFolder
    if ($state -cne 'free') { return @{ Status = $state; Leftover = $false } }
    $menu = [System.IO.Path]::Combine($KitFolder, $info.MenuFile)
    if (-not [System.IO.File]::Exists($menu)) { return @{ Status = 'fail'; Leftover = $false } }
    $final = [System.IO.Path]::Combine($Folder, $info.FileName)
    $temp = [System.IO.Path]::Combine($Folder, $info.TempPrefix + [guid]::NewGuid().ToString('N') + '.lnk')
    $written = ''
    $status = 'fail'
    try {
        $shell = $null
        $link = $null
        try {
            $shell = New-KitShellObject
            $link = $shell.CreateShortcut($temp)
            $link.TargetPath = $menu
            $link.WorkingDirectory = $KitFolder
            $link.Description = $info.Description
            $link.Save()
        }
        finally { Remove-KitComObject $link; Remove-KitComObject $shell }
        $bytes = Read-KitShortcutBytes -Path $temp
        if ($null -eq $bytes) { return @{ Status = 'fail'; Leftover = $true } }
        $written = Get-KitBytesHash -Bytes $bytes
        # 쓴 것을 다시 읽어 확인한다(한글·공백·특수 글자 폴더에서 대상이 깨질 수 있다). 맞지 않으면 만들지 않는다.
        if ((Get-KitShortcutVerdict -Props (Read-KitShortcutProps -Path $temp) -KitFolder $KitFolder) -cne 'ours') { return @{ Status = 'fail'; Leftover = $false } }
        Invoke-KitShortcutHook -Settings $Settings -Point 'beforeMove'
        try {
            [System.IO.File]::Move($temp, $final)
        }
        catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] { return @{ Status = 'fail'; Leftover = $false } }
        catch [System.IO.IOException] {
            # 존재 검사 뒤 Move 앞에 같은 이름이 생겼다: 덮어쓰지 않고 건너뛴다(그 밖의 실패와 구분한다).
            if ((Get-KitShortcutAttr -Path $final).Exists) {
                $now = Get-KitShortcutSlotState -Settings $Settings -Slot $Slot -Folder $Folder -KitFolder $KitFolder
                return @{ Status = $(if ($now -ceq 'free' -or $now -ceq 'folder') { 'exists' } else { $now }); Leftover = $false }
            }
            return @{ Status = 'fail'; Leftover = $false }
        }
        catch { return @{ Status = 'fail'; Leftover = $false } }
        Invoke-KitShortcutHook -Settings $Settings -Point 'afterMove'
        # 놓은 뒤 최종 파일의 해시를 다시 비교한다. 같을 때만 기록한다(다르면 기록하지도 지우지도 않는다).
        $placed = Read-KitShortcutBytes -Path $final
        if ($null -eq $placed -or -not [string]::Equals((Get-KitBytesHash -Bytes $placed), $written, [System.StringComparison]::Ordinal)) { return @{ Status = 'fail'; Leftover = $false } }
        try { Write-KitRegistryValue -Key $Settings.RecordKey -Name $Slot.Hash -Value $written }
        catch {
            # 기록하지 못했다: 방금 놓은 것이 그대로일 때만 되돌려 지운다(고아 파일을 남기지 않는다).
            $again = Read-KitShortcutBytes -Path $final
            if ($null -ne $again -and [string]::Equals((Get-KitBytesHash -Bytes $again), $written, [System.StringComparison]::Ordinal)) { try { [System.IO.File]::Delete($final) } catch { } }
            return @{ Status = 'fail'; Leftover = $false }
        }
        $status = 'created'
        return @{ Status = 'created'; Leftover = $false }
    }
    catch { return @{ Status = 'fail'; Leftover = $false } }
    finally {
        $left = $false
        if ((Get-KitShortcutAttr -Path $temp).Exists) { $left = -not (Remove-KitShortcutTemp -Path $temp -WrittenHash $written) }
        if ($left) { $script:KitShortcutLeftover = $true }
    }
}

function Write-KitShortcutCreateResult {
    param([hashtable]$Result)
    if ($Result.Created -gt 0) { Write-Host (Get-Msg -Key 'path.shortcut.created' -FormatArgs @([string]$Result.Created)) }
    foreach ($kind in 'exists', 'otherkit', 'broken', 'folder') {
        if ([int]$Result[$kind] -gt 0) { Write-Host (Get-Msg -Key ('path.shortcut.skip.' + $kind)) }
    }
    if ($Result.fail -gt 0) { Write-Host (Get-Msg -Key 'path.shortcut.partial') }
    if ($Result.Leftover) { Write-Host (Get-Msg -Key 'path.shortcut.leftover') }
}

# 두 자리에 바로가기를 만들고(기존 PATH 잠금 안) 결과를 한 줄씩 보인다. 바로가기가 실패해도 던지지 않는다(PATH 결과는 그대로이고 종료 코드도 그대로다).
function Invoke-KitShortcutCreate {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $folders = Get-KitShortcutFolders -Settings $Settings
    $info = Get-KitShortcutInfo
    $result = @{ Created = 0; exists = 0; otherkit = 0; broken = 0; folder = 0; fail = 0; Leftover = $false }
    $script:KitShortcutLeftover = $false
    try {
        Invoke-KitPathLocked -Settings $Settings -Action {
            foreach ($slot in $info.Slots) {
                $one = New-KitShortcutOne -Settings $Settings -Slot $slot -Folder ([string]$folders[$slot.Slot]) -KitFolder ([string]$Settings.Folder)
                if ($one.Status -ceq 'created') { $result.Created++ } else { $result[[string]$one.Status]++ }
            }
        } | Out-Null
    }
    catch {
        # 잠금을 얻지 못했거나 예기치 못한 오류: 아직 시도하지 못한 자리는 실패로 센다.
        $done = $result.Created + $result.exists + $result.otherkit + $result.broken + $result.folder + $result.fail
        $result.fail += [Math]::Max(0, $info.Slots.Count - $done)
    }
    $result.Leftover = [bool]$script:KitShortcutLeftover
    Write-KitShortcutCreateResult -Result $result
    return $result
}

# 한 자리의 바로가기를 지운다. 'removed' | 'none'(지울 것이 없음) | 'left'(우리 것임을 증명하지 못해 그대로 둠) | 'failed'(지우거나 기록을 지우지 못함).
function Remove-KitShortcutOne {
    param([hashtable]$Settings, [hashtable]$Slot, [string]$Folder, [string]$KitFolder)
    $info = Get-KitShortcutInfo
    $recorded = Read-KitRegistryValue -Key $Settings.RecordKey -Name $Slot.Hash
    $valid = $recorded.Exists -and $recorded.Value -is [string] -and ([string]$recorded.Value) -cmatch '\A[0-9a-f]{64}\z'
    if (-not (Test-KitShortcutFolder -Folder $Folder)) { return $(if ($recorded.Exists) { 'left' } else { 'none' }) }
    $final = [System.IO.Path]::Combine($Folder, $info.FileName)
    $attr = Get-KitShortcutAttr -Path $final
    if (-not $attr.Exists) {
        # 이미 없다: 남은 해시 기록만 정리한다.
        if ($recorded.Exists) {
            try { Remove-KitRegistryValue -Key $Settings.RecordKey -Name $Slot.Hash } catch { return 'failed' }
        }
        return 'none'
    }
    if (-not $valid) { return 'left' }
    if (-not (Test-KitShortcutRegularFile -Info $attr)) { return 'left' }
    $bytes = Read-KitShortcutBytes -Path $final
    if ($null -eq $bytes -or -not [string]::Equals((Get-KitBytesHash -Bytes $bytes), [string]$recorded.Value, [System.StringComparison]::Ordinal)) { return 'left' }
    if ((Get-KitShortcutVerdict -Props (Read-KitShortcutProps -Path $final) -KitFolder $KitFolder) -cne 'ours') { return 'left' }
    Invoke-KitShortcutHook -Settings $Settings -Point 'beforeDelete'
    # 판정과 지우기 사이에 바뀌지 않았는지 지우기 직전에 한 번 더 확인한다(남는 틈은 아주 짧다. 지우기 직전 해시가 다르면 지우지 않는다).
    $last = Read-KitShortcutBytes -Path $final
    if ($null -eq $last -or -not [string]::Equals((Get-KitBytesHash -Bytes $last), [string]$recorded.Value, [System.StringComparison]::Ordinal)) { return 'left' }
    if (-not (Test-KitShortcutRegularFile -Info (Get-KitShortcutAttr -Path $final))) { return 'left' }
    try { [System.IO.File]::Delete($final) } catch { return 'failed' }
    if ((Get-KitShortcutAttr -Path $final).Exists) { return 'failed' }
    # 해시 값은 지우기에 성공했을 때만 지운다.
    try { Remove-KitRegistryValue -Key $Settings.RecordKey -Name $Slot.Hash } catch { return 'failed' }
    return 'removed'
}

# PATH 해제가 일어나지 않은 갈래(이미 PATH 에서 빠져 있음 등)에서는 바로가기를 만지지 않는다. 우리가 만든 바로가기 기록이 있으면 그대로 둔다고만 알린다(레지스트리 값만 읽는다).
function Write-KitShortcutKeepNote {
    param([hashtable]$Settings)
    try {
        foreach ($slot in (Get-KitShortcutInfo).Slots) {
            if ((Read-KitRegistryValue -Key $Settings.RecordKey -Name $slot.Hash).Exists) { Write-Host (Get-Msg -Key 'path.shortcut.keep.manual'); return }
        }
    }
    catch { }
}

# 정상 해제(PATH 해제가 확정된 뒤)에서 우리가 만든 바로가기만 지운다. 잠금을 다시 잡고 기록·파일을 읽는다. 던지지 않는다.
function Invoke-KitShortcutRemove {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $folders = Get-KitShortcutFolders -Settings $Settings
    $info = Get-KitShortcutInfo
    $result = @{ removed = 0; none = 0; left = 0; failed = 0 }
    try {
        Invoke-KitPathLocked -Settings $Settings -Action {
            foreach ($slot in $info.Slots) {
                $one = Remove-KitShortcutOne -Settings $Settings -Slot $slot -Folder ([string]$folders[$slot.Slot]) -KitFolder ([string]$Settings.Folder)
                $result[$one]++
            }
        } | Out-Null
    }
    catch {
        $done = $result.removed + $result.none + $result.left + $result.failed
        $result.failed += [Math]::Max(0, $info.Slots.Count - $done)
    }
    if ($result.removed -gt 0) { Write-Host (Get-Msg -Key 'path.shortcut.removed' -FormatArgs @([string]$result.removed)) }
    if ($result.left -gt 0) { Write-Host (Get-Msg -Key 'path.shortcut.keep') }
    if ($result.failed -gt 0) { Write-Host (Get-Msg -Key 'path.shortcut.removefail') }
    return $result
}
