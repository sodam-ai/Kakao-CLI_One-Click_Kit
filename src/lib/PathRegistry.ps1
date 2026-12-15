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

# 키 이름(HKCU 아래)을 얕은 쪽부터 깊은 쪽까지 나눈다: Software\KakaoKit 이면 Software, Software\KakaoKit.
function Get-KitRegistryKeyChain {
    param([Parameter(Mandatory)][string]$Key)
    $ErrorActionPreference = 'Stop'
    $acc = ''
    $chain = New-Object System.Collections.Generic.List[string]
    foreach ($part in (Get-KitRegistrySubKey -Path $Key).Split('\')) {
        $acc = if ($acc -eq '') { $part } else { $acc + '\' + $part }
        $chain.Add($acc)
    }
    return @($chain)
}

# 키(와 그 위쪽 키)가 지금 있는지 적어 둔다(열기만 하고 만들지 않는다). 쓰기에서 키가 새로 생겼는지 가려내는 데 쓴다.
function Get-KitRegistryKeyExistence {
    param([Parameter(Mandatory)][string]$Key)
    $ErrorActionPreference = 'Stop'
    $map = @{}
    foreach ($sub in @(Get-KitRegistryKeyChain -Key $Key)) {
        $handle = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub, $false)
        $map[$sub] = ($null -ne $handle)
        if ($null -ne $handle) { $handle.Dispose() }
    }
    return $map
}

# 실패한 등록이 새로 만든 빈 키만 지운다: 이번 실행 전에 없던 키이고, 지우기 직전에 다시 열어 값도 하위 키도 없을 때만, 깊은 쪽부터 지운다. 이전부터 있던 키와 그 위쪽 키는 건드리지 않는다.
# 하나라도 못 지우면 거기서 멈추고 $false(되돌리기를 돕는 일이라 본래 오류를 가리지 않는다).
function Remove-KitCreatedEmptyKeys {
    param([Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][hashtable]$Existed)
    try {
        $chain = @(Get-KitRegistryKeyChain -Key $Key)
        [array]::Reverse($chain)
        foreach ($sub in $chain) {
            if ($Existed.ContainsKey($sub) -and [bool]$Existed[$sub]) { break }
            $handle = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub, $false)
            if ($null -eq $handle) { continue }
            try { $empty = ($handle.ValueCount -eq 0 -and $handle.SubKeyCount -eq 0) } finally { $handle.Dispose() }
            if (-not $empty) { break }
            [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($sub, $false)
        }
        return $true
    }
    catch { return $false }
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
    param([Parameter(Mandatory)][hashtable]$Settings)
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
    $target = [string]$Settings.Folder
    if (-not (Test-KitPathEntryText -Text $target) -or -not [string]::Equals([string]$entry.Value, $target, [System.StringComparison]::Ordinal)) { return @{ Status = 'mismatch' } }
    # 원래 값 보관에 이 폴더가 이미 들어 있는지는 등록할 때와 같은 정규화(따옴표·끝 역슬래시 제거, %변수% 풀기, 대소문자 무시)로 비교한다. 실제로 지우는 줄은 이것과 달리 글자 그대로 한 건이다.
    $targetKey = ConvertTo-KitPathKey $target
    foreach ($part in @(Split-KitPathValue ([string]$originalValue.Value))) {
        if ([string]::Equals($part, $target, [System.StringComparison]::Ordinal)) { return @{ Status = 'mismatch' } }
        if ($targetKey -ne '' -and (ConvertTo-KitPathKey $part) -eq $targetKey) { return @{ Status = 'mismatch' } }
    }
    return @{ Status = 'valid'; Entry = [string]$entry.Value; Id = [string]$id.Value; OriginalKind = [string]$originalKind.Value; OriginalValue = [string]$originalValue.Value }
}

# 등록: 'added' | 'already' | 'stale'. 잠금 안에서 상태를 다시 읽고, 원래 값과 등록 기록(식별자 포함)을 키트 전용 키에 먼저 적은 뒤 PATH 를 바꾼다.
# 어느 단계가 실패하면 적은 기록을 이전 모습으로 되돌린다(PATH 는 마지막 한 번만 쓰므로 그 앞에서 멈추면 PATH 는 그대로다).
# PATH 를 쓰기 직전에 다시 읽어 처음 읽은 값과 다르면(그 사이 다른 프로그램이 바꿨다) PATH 는 건드리지 않고 기록만 되돌린 뒤 path.add.changed 로 멈춘다.
# 실패하고 깨끗하게 되돌렸으면 이번에 새로 생긴 빈 키(없던 KakaoKit 키 등)도 지운다(이전부터 있던 키는 그대로).
function Add-KitPathEntry {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    if (-not (Test-KitPathFolder -Folder $Settings.Folder)) { throw (New-KitError -Key 'path.unsafe' -ExitCode 3) }
    $result = Invoke-KitPathLocked -Settings $Settings -Action {
        $state = Get-KitPathState -Settings $Settings
        if ($state.State -in 'registered', 'unrecorded') { return 'already' }
        if ($state.State -eq 'stale') { return 'stale' }
        $current = $state.Current
        $text = if ($current.Exists) { [string]$current.Value } else { '' }
        $new = if ($text.Trim().Length -eq 0) { [string]$Settings.Folder } else { $text.TrimEnd(';') + ';' + $Settings.Folder }
        if ($new.Length -gt 32767) { throw (New-KitError -Key 'path.tooLong' -ExitCode 3) }
        $kind = if ($current.Exists) { [string]$current.Kind } else { 'ExpandString' }

        $record = $Settings.RecordKey
        $snapshot = Get-KitRecordSnapshot -Settings $Settings -Names @('PathOriginalValue', 'PathOriginalKind', 'RegisteredAt', 'KitVersion', 'PathRegistrationId', 'PathEntry')
        $keysBefore = @{ Record = (Get-KitRegistryKeyExistence -Key $record); Env = (Get-KitRegistryKeyExistence -Key $Settings.EnvironmentKey) }
        $pathAttempted = $false
        $concurrent = $false
        try {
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
            # 깨끗하게 되돌렸다면 이번 등록이 새로 만든 빈 키(처음 등록 때의 KakaoKit 키 등)는 지운다. 되돌리지 못했으면 아무것도 더 건드리지 않는다.
            if ($clean) {
                [void](Remove-KitCreatedEmptyKeys -Key $record -Existed $keysBefore.Record)
                [void](Remove-KitCreatedEmptyKeys -Key $Settings.EnvironmentKey -Existed $keysBefore.Env)
            }
            $reason = if (-not $clean) { 'path.partial' } elseif ($concurrent) { 'path.add.changed' } else { 'path.failed' }
            throw (New-KitError -Key $reason -ExitCode 3)
        }
        return 'added'
    }
    if ($result -eq 'added') { try { & $Settings.Broadcast } catch { } }
    return $result
}

# 해제: 'removed' | 'none'. 지울 줄은 키트가 지금 계산한 자기 폴더(Settings.Folder)와 글자 그대로 같은 한 줄 한 건뿐이다. 기록(PathEntry)은 확인용이라 그 폴더와 같을 때만 믿는다. 다른 표기·나중에 사람이 넣은 줄은 그대로 둔다.
# -Expected(해제 확인 질문 전에 읽은 { Id, Path })를 주면 잠금 안에서 식별자와 PATH(있는지·종류·값)를 다시 읽어 대조하고, 하나라도 다르면 아무것도 바꾸지 않고 path.remove.changed 로 멈춘다.
# 기록이 손상됐거나, 같은 글자가 둘 이상이거나, 닮은 줄만 있어 키트 것을 가려낼 수 없을 때도 같은 이유로 멈춘다. 단계가 실패하면 이미 바꾼 것을 되돌린다(되돌리지 못하면 path.partial).
function Remove-KitPathEntry {
    param([Parameter(Mandatory)][hashtable]$Settings, [hashtable]$Expected)
    $ErrorActionPreference = 'Stop'
    $result = Invoke-KitPathLocked -Settings $Settings -Action {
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
        return 1
    }
    if ($change -and ($Argv.Count -ne 2 -or ([string]$Argv[1]) -cne '--human')) {
        if ($Argv.Count -eq 1) { Write-Host (Get-Msg -Key 'error.humanOnly') }
        else { Write-Host (Get-Msg -Key 'cmd.argInvalid' -FormatArgs @($usage)) }
        return 1
    }
    if ($change -and -not (Test-KitPathConsole)) {
        Write-Host (Get-Msg -Key 'error.humanNeedsConsole')
        return 1
    }
    try {
        if ($null -eq $Settings) { $Settings = Get-KitPathSettings }
        if ($status) {
            $key = 'path.state.' + (Get-KitPathState -Settings $Settings).State
            Write-Host (Get-Msg -Key $key)
            return 0
        }
        if ($sub -ceq 'add') {
            $state = (Get-KitPathState -Settings $Settings).State
            if ($state -in 'registered', 'unrecorded') {
                Write-Host (Get-Msg -Key 'path.add.already')
                return 0
            }
            if ($state -eq 'stale') {
                Write-Host (Get-Msg -Key 'path.state.stale')
                return 1
            }
            if (-not (Test-KitTypedWord (Read-Host (Get-Msg -Key 'path.add.confirm')) '등록')) {
                Write-Host (Get-Msg -Key 'path.cancelled')
                return 1
            }
            $result = Add-KitPathEntry -Settings $Settings
            Write-Host (Get-Msg -Key $(if ($result -eq 'added') { 'path.add.done' } elseif ($result -eq 'stale') { 'path.state.stale' } else { 'path.add.already' }))
            return $(if ($result -eq 'stale') { 1 } else { 0 })
        }
        # 확인 질문 전에 기록(등록 식별자)과 PATH 를 읽어 두고, 해제는 잠금 안에서 쓰기 직전에 다시 읽어 질문 때와 대조한다.
        $record = Read-KitPathRecord -Settings $Settings
        if ($record.Status -eq 'none') {
            Write-Host (Get-Msg -Key 'path.remove.none')
            return 0
        }
        if ($record.Status -ne 'valid') {
            Write-Host (Get-Msg -Key 'path.remove.changed')
            return 3
        }
        $expected = @{ Id = [string]$record.Id; Path = (Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path') }
        if (-not (Test-KitTypedWord (Read-Host (Get-Msg -Key 'path.remove.confirm')) '해제')) {
            Write-Host (Get-Msg -Key 'path.cancelled')
            return 1
        }
        $result = Remove-KitPathEntry -Settings $Settings -Expected $expected
        Write-Host (Get-Msg -Key $(if ($result -eq 'removed') { 'path.remove.done' } else { 'path.remove.none' }))
        return 0
    }
    catch {
        # 시스템 오류 원문에는 경로가 들어갈 수 있어 고정 문구만 보여 준다.
        $reason = [string]$_.Exception.Data['kitReason']
        $key = if ($reason -in 'path.unsafe', 'path.tooLong', 'path.failed', 'path.add.changed', 'path.remove.changed', 'path.partial') { $reason } else { 'path.failed' }
        Write-Host (Get-Msg -Key $key)
        return 3
    }
}
