# 전역 kakao 등록(PATH). 키트 폴더 하나를 "내 계정의 PATH"에 더하거나 빼기만 한다. 관리자 권한이 필요 없다(현재 사용자 레지스트리만 쓴다).
# - 실제 위치(HKCU\Environment, HKCU\Software\KakaoKit)는 Get-KitPathRegistryDefaults 한 곳에만 적는다. 나머지 함수는 설정(-Settings)으로 받은 위치만 쓴다.
#   그래서 시험은 시험 전용 키를 넘기고, 시험에서 실제 PATH 에는 쓰지도 읽지도 않는다.
# - HKCU 밖(컴퓨터 전체 설정)은 거절한다. 환경 변수를 한 번에 바꾸는 시스템 명령은 쓰지 않는다(값이 잘리거나 %변수%가 풀려 버린다).
# - PATH 값은 원래 종류(REG_EXPAND_SZ 등)와 %변수% 그대로 읽고 쓴다. 더하기 전에 원래 값을 키트 전용 키에 보관하고, 뺄 때는 키트가 더한 그 한 줄만 뺀다.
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

# 등록: 'added' | 'already' | 'stale'. 원래 값은 키트 전용 키에 먼저 적고, 그 뒤에 PATH 를 바꾼다(바꾸기가 실패하면 적은 기록을 지운다).
function Add-KitPathEntry {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    if (-not (Test-KitPathFolder -Folder $Settings.Folder)) { throw (New-KitError -Key 'path.unsafe' -ExitCode 3) }
    $state = Get-KitPathState -Settings $Settings
    if ($state.State -in 'registered', 'unrecorded') { return 'already' }
    if ($state.State -eq 'stale') { return 'stale' }
    $current = $state.Current
    $text = if ($current.Exists) { [string]$current.Value } else { '' }
    $new = if ($text.Trim().Length -eq 0) { [string]$Settings.Folder } else { $text.TrimEnd(';') + ';' + $Settings.Folder }
    if ($new.Length -gt 32767) { throw (New-KitError -Key 'path.tooLong' -ExitCode 3) }
    $kind = if ($current.Exists) { [string]$current.Kind } else { 'ExpandString' }

    $record = $Settings.RecordKey
    Write-KitRegistryValue -Key $record -Name 'PathOriginalValue' -Value $text
    Write-KitRegistryValue -Key $record -Name 'PathOriginalKind' -Value $(if ($current.Exists) { [string]$current.Kind } else { 'absent' })
    Write-KitRegistryValue -Key $record -Name 'RegisteredAt' -Value ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'))
    Write-KitRegistryValue -Key $record -Name 'KitVersion' -Value (Get-KitVersion)
    Write-KitRegistryValue -Key $record -Name 'PathEntry' -Value ([string]$Settings.Folder)
    try { Write-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' -Value $new -Kind $kind }
    catch {
        try { Remove-KitRegistryValue -Key $record -Name 'PathEntry' } catch { }
        throw (New-KitError -Key 'path.failed' -ExitCode 3)
    }
    try { & $Settings.Broadcast } catch { }
    return 'added'
}

# 해제: 'removed' | 'none'. 키트가 더했다고 적어 둔 그 한 줄(같은 줄이 여러 번이면 모두)만 빼고 나머지는 그대로 둔다.
function Remove-KitPathEntry {
    param([Parameter(Mandatory)][hashtable]$Settings)
    $ErrorActionPreference = 'Stop'
    $record = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
    $recordKey = if ($record.Exists -and $record.Value -is [string]) { ConvertTo-KitPathKey $record.Value } else { '' }
    if ($recordKey -eq '') { return 'none' }
    $current = Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path'
    $removed = $false
    if ($current.Exists) {
        if ($current.Kind -notin 'String', 'ExpandString') { throw (New-KitError -Key 'path.failed' -ExitCode 3) }
        $parts = @(Split-KitPathValue ([string]$current.Value))
        $kept = @($parts | Where-Object { (ConvertTo-KitPathKey $_) -ne $recordKey })
        if ($kept.Count -ne $parts.Count) {
            $new = $kept -join ';'
            $originalKind = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathOriginalKind'
            if ($new.Trim().Length -eq 0 -and $originalKind.Value -ceq 'absent') { Remove-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' }
            else { Write-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' -Value $new -Kind ([string]$current.Kind) }
            $removed = $true
        }
    }
    Remove-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
    Write-KitRegistryValue -Key $Settings.RecordKey -Name 'PathRemovedAt' -Value ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss'))
    if (-not $removed) { return 'none' }
    try { & $Settings.Broadcast } catch { }
    return 'removed'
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
        $record = Read-KitRegistryValue -Key $Settings.RecordKey -Name 'PathEntry'
        if (-not $record.Exists -or [string]::IsNullOrWhiteSpace([string]$record.Value)) {
            Write-Host (Get-Msg -Key 'path.remove.none')
            return 0
        }
        if (-not (Test-KitTypedWord (Read-Host (Get-Msg -Key 'path.remove.confirm')) '해제')) {
            Write-Host (Get-Msg -Key 'path.cancelled')
            return 1
        }
        $result = Remove-KitPathEntry -Settings $Settings
        Write-Host (Get-Msg -Key $(if ($result -eq 'removed') { 'path.remove.done' } else { 'path.remove.none' }))
        return 0
    }
    catch {
        # 시스템 오류 원문에는 경로가 들어갈 수 있어 고정 문구만 보여 준다.
        $reason = [string]$_.Exception.Data['kitReason']
        $key = if ($reason -in 'path.unsafe', 'path.tooLong', 'path.failed') { $reason } else { 'path.failed' }
        Write-Host (Get-Msg -Key $key)
        return 3
    }
}
