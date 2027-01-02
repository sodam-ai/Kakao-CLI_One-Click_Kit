# 키트 버전, 관리자 권한 여부, 데이터 폴더 위치, 확인 낱말 비교(어느 명령에서나 먼저 불러오는 파일이라 여기 둔다).

function Get-KitVersion { '1.13.5' }

# 이 터미널에서 `kakao` 를 바로 부를 수 있는가: 이 프로세스의 PATH 에 키트 폴더(kakao.cmd 가 있는 곳)가 들어 있는가. 레지스트리는 읽지 않는다(시험이 실제 사용자 PATH 에 닿지 않게).
function Test-KitFolderOnPath {
    param([AllowNull()][string]$PathValue = $env:PATH, [string]$KitRoot = [System.IO.Path]::GetFullPath((Split-Path -Parent (Split-Path -Parent $PSScriptRoot))))
    $root = $KitRoot.TrimEnd('\')
    foreach ($entry in ([string]$PathValue).Split(';')) {
        $e = $entry.Trim().Trim('"').TrimEnd('\')
        if ($e.Length -gt 0 -and [string]::Equals($e, $root, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# 이 터미널에서 키트를 부르는 이름: PATH 에 키트 폴더가 있으면 kakao, 아니면 .\kakao.cmd (키트 폴더에서 칠 때의 모양).
function Get-CallName {
    param([AllowNull()][string]$PathValue = $env:PATH, [string]$KitRoot)
    $onPath = if ($PSBoundParameters.ContainsKey('KitRoot')) { Test-KitFolderOnPath -PathValue $PathValue -KitRoot $KitRoot } else { Test-KitFolderOnPath -PathValue $PathValue }
    if ($onPath) { return 'kakao' }
    return '.\kakao.cmd'
}

# PATH 와 상관없이 키트 폴더에서 치는 모양(.\kakao.cmd <명령>)으로 고정한 호출 글. 본문이 이미 .\kakao.cmd 로 안내하는 사람 화면에서 다음 줄도 같은 모양으로 맞출 때 쓴다(JSON 의 next 에는 쓰지 않는다).
function Get-KitLocalCall {
    param([Parameter(Mandatory)][string]$Words)
    return ('.\kakao.cmd ' + $Words)
}

# 화면·JSON 에 보이는 글 속의 "kakao <명령>" 을 지금 부르는 이름으로 바꾼다. 명령 이름(또는 <명령>·{0} 자리)이 뒤따르는 것만 바꾸므로 "kakao 만"·"kakao.cmd" 같은 글은 그대로다.
$script:KitCallCommandWords = 'version|status|rooms|open|export|import|read|search|send|consent|menu|uninstall|path|home|login|update|help|--version|--help'
function Convert-KitCallText {
    param([AllowNull()][AllowEmptyString()][string]$Text, [AllowNull()][string]$CallName = (Get-CallName))
    if ([string]::IsNullOrEmpty($Text) -or $CallName -ceq 'kakao') { return $Text }
    $pattern = '(?<![\w.\\-])kakao (?=(?:' + $script:KitCallCommandWords + ')(?![\w-])|<명령>|\{0\})'
    return [regex]::Replace($Text, $pattern, ($CallName + ' ').Replace('$', '$$'))
}

# C# 를 컴파일하는 Add-Type(-TypeDefinition·-MemberDefinition)은 모두 이 도우미를 거친다(시험이 폴더 전체에서 강제한다). 컴파일은 한 번만 하고, 재시도·임시 폴더(TEMP/TMP) 변경·임시 파일 쓰기·자식 프로세스는 없다.
# 실패하면 첫 예외를 그대로 다시 던지고, 예외의 Data 에 어디서 컴파일에 실패했는지(고정 낱말)만 덧붙인다. 경로·원문은 덧붙이지 않는다.
# 부르는 쪽(맨 위 catch, home 점검)이 이 표시를 보고 "임시 폴더를 쓸 수 없는 경우가 흔합니다" 안내만 더한다.
$script:KitCompileStages = @('Win32', 'HomeCheck', 'SendCommand', 'UninstallRun')
function Add-KitCompiledType {
    param([Parameter(Mandatory)][string]$Stage, [Parameter(Mandatory)][hashtable]$Definition)
    $ErrorActionPreference = 'Stop'
    $name = if ($script:KitCompileStages -ccontains $Stage) { $Stage } else { '-' }
    try { Add-Type @Definition }
    catch {
        try { $_.Exception.Data['kitCompileStage'] = $name } catch { }
        throw
    }
}

# 예외(또는 그 안쪽 예외)가 컴파일 실패 표시를 달고 있으면 고정 낱말(Win32·HomeCheck·SendCommand·UninstallRun, 모르면 '-')을, 아니면 $null 을 돌려준다.
function Get-KitCompileStage {
    param($Exception)
    $e = $Exception
    for ($depth = 0; $depth -lt 4 -and $null -ne $e; $depth++) {
        try {
            if ($e.Data.Contains('kitCompileStage')) {
                $stage = [string]$e.Data['kitCompileStage']
                if ($script:KitCompileStages -ccontains $stage) { return $stage }
                return '-'
            }
        } catch { }
        $e = $e.InnerException
    }
    return $null
}

# 사람이 확인하려고 친 답이 정해진 낱말과 글자 번호까지 같은가. 확인 낱말은 모두 이 함수로 본다:
# -ceq 는 소프트 하이픈·0폭 비연결자(U+200C)처럼 안 보이는 글자를 무시한다. 글자가 아닌 값($null 등)은 아니오다.
function Test-KitTypedWord {
    param([AllowNull()]$Answer, [string[]]$Word)
    if ($Answer -isnot [string]) { return $false }
    foreach ($expected in $Word) {
        if ([string]::Equals($Answer, $expected, [System.StringComparison]::Ordinal)) { return $true }
    }
    return $false
}

function Test-KitElevated {
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object System.Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

# 폴더는 만들지 않는다(순수 계산). 시험은 KAKAO_KIT_HOME 으로 다른 위치를 쓴다.
# 경로 이음에는 Join-Path 가 아니라 [System.IO.Path]::Combine 을 쓴다: Join-Path 는 드라이브가 실제로 있는지 확인해서
# 없는 드라이브(예: Z:\...)이면 영어 시스템 오류로 멈추지만, 이 함수는 존재 여부를 따지지 않는 계산이어야 한다.
function Get-KitPaths {
    if ($env:KAKAO_KIT_HOME) { $data = $env:KAKAO_KIT_HOME }
    else { $data = [System.IO.Path]::Combine($env:LOCALAPPDATA, 'KakaoKit') }
    return @{
        DataDir      = $data
        ConfigFile   = [System.IO.Path]::Combine($data, 'config.json')
        ExportsDir   = [System.IO.Path]::Combine($data, 'exports')
        LogsDir      = [System.IO.Path]::Combine($data, 'logs')
        ManifestFile = [System.IO.Path]::Combine($data, 'manifest.json')
        LockName     = 'Local\KakaoKit.InputLock'
    }
}

# KAKAO_KIT_HOME 이 가리키는 것: 'unset' 지정 안 함, 'folder', 'file', 'missing' 있는 드라이브에 그 폴더가 없음, 'nodrive' 그 글자의 드라이브가 지금 없음,
# 'unknown' 확인하지 못함("없다"고 말하지 않는다).
# 속성만 읽는다(만들거나 바꾸지 않는다). 드라이브 문자 전체 경로만 보고, 시스템 드라이브가 아니면 그 글자가 디스크 볼륨에 바로 이어져야 한다
# (Get-KitStoreLinkState 와 같은 범위). 루트부터 한 단계씩 보다가 링크(ReparsePoint)를 만나면 그 너머는 묻지 않는다.
# -Attributes 는 시험이 속성 읽기를 바꿔 넣는 자리다.
function Get-KitHomeState {
    param(
        [AllowNull()][AllowEmptyString()][string]$Path = $env:KAKAO_KIT_HOME,
        [scriptblock]$Attributes = { param($path) [System.IO.File]::GetAttributes($path) }
    )
    if ([string]::IsNullOrEmpty($Path)) { return 'unset' }
    if ($Path -cnotmatch '\A[A-Za-z]:[\\/]') { return 'unknown' }
    try {
        if ($Path.Substring(0, 1) -ine [Environment]::SystemDirectory.Substring(0, 1)) {
            $refused = @{}
            if (-not (Test-HomeDriveDirect -Path $Path -Refused $refused)) {
                if ($refused.ContainsKey('absent:' + $Path.Substring(0, 2))) { return 'nodrive' }
                return 'unknown'
            }
        }
        $parts = @($Path.Substring(3) -split '[\\/]' | Where-Object { $_ -ne '' -and $_ -ne '.' })
        if (@($parts | Where-Object { $_.TrimEnd(' ', '.') -eq '' -or $_.Contains(':') }).Count -gt 0) { return 'unknown' }
        $step = $Path.Substring(0, 3)
        foreach ($part in @('') + $parts) {
            if ($part) { $step = [System.IO.Path]::Combine($step, $part) }
            try { $found = [System.IO.FileAttributes](& $Attributes $step) }
            catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] {
                # 드라이브 루트를 못 찾는 것은 폴더가 없다는 확인이 아니다.
                if ($part) { return 'missing' }
                return 'unknown'
            }
            if ($found -band [System.IO.FileAttributes]::ReparsePoint) { return 'unknown' }
        }
        if ($found -band [System.IO.FileAttributes]::Directory) { return 'folder' }
        return 'file'
    }
    # 접근 거절·경로가 너무 김·입출력 오류는 폴더가 있는데도 날 수 있다.
    catch { return 'unknown' }
}

# 지정한 데이터 폴더가 없거나 파일일 때 보여 줄 안내 한 줄(경로는 넣지 않는다). 그 밖에는 $null.
# 옮긴 폴더·빠진 드라이브를 "처음 쓰는 것"으로 알고 새로 동의하면 허용한 방·보낸 기록이 안 보인다(MOVE-1227).
function Get-KitHomeNotice {
    param([string]$State = (Get-KitHomeState))
    if ($State -ceq 'missing') { return (Get-Msg -Key 'home.folderMissing') }
    if ($State -ceq 'nodrive') { return (Get-Msg -Key 'home.driveMissing') }
    if ($State -ceq 'file') { return (Get-Msg -Key 'home.folderFile') }
    return $null
}

# 내 PC 드라이브의 경로인가(드라이브 문자로 시작하고 종류가 고정·이동식·RAM). 한글 이름 폴더도 된다.
# 네트워크 폴더(\\서버\..., 네트워크 드라이브 문자), 레지스트리 같은 PowerShell 드라이브, 상대 경로, 빈 값, 종류를 알 수 없는 경로는 아니다.
function Test-KitLocalPath {
    param(
        [AllowNull()][AllowEmptyString()][string]$Path,
        [scriptblock]$DriveType = { param($root) (New-Object System.IO.DriveInfo($root)).DriveType }
    )
    if ($Path -cnotmatch '\A[A-Za-z]:[\\/]') { return $false }
    try { $type = [System.IO.DriveType](& $DriveType $Path.Substring(0, 3)) }
    catch { return $false }
    return ($type -eq [System.IO.DriveType]::Fixed -or $type -eq [System.IO.DriveType]::Removable -or $type -eq [System.IO.DriveType]::Ram)
}

# 드라이브 루트부터 끝까지 이미 있는 단계에 링크(ReparsePoint: 정션·심볼릭 링크)가 있는가. 'none' 없음, 'link' 있음, 'unknown' 확인하지 못함.
# -FullPath 는 정규화한 절대 경로(드라이브 문자로 시작)다. 아직 없는 단계부터는 볼 것이 없다.
# -Attributes 는 시험이 속성 읽기를 바꿔 넣는 자리다.
function Get-KitPathLinkState {
    param([string]$FullPath, [scriptblock]$Attributes)
    $ErrorActionPreference = 'Stop'
    try {
        $step = $FullPath.Substring(0, 3)
        foreach ($part in @($FullPath.Substring(3).Split('\') | Where-Object { $_ })) {
            $step = [System.IO.Path]::Combine($step, $part)
            try { $attr = if ($null -ne $Attributes) { & $Attributes $step } else { [System.IO.File]::GetAttributes($step) } }
            catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] { return 'none' }
            if ($attr -band [System.IO.FileAttributes]::ReparsePoint) { return 'link' }
        }
        return 'none'
    }
    catch { return 'unknown' }
}

# 링크가 하나도 없다고 확인된 경우에만 $true.
function Test-KitNoLinkOnPath {
    param([string]$FullPath)
    return ((Get-KitPathLinkState -FullPath $FullPath) -ceq 'none')
}

# 내보내기·가져오기 보관 자리의 판정('none'·'link'·'unknown'): 경로를 정리한 뒤 보내기 기록과 같은 규칙(Get-KitStoreLinkState)으로 본다.
# 쓰기 전 검사와 보관 중 정리(지우기)가 모두 이 판정을 쓰고, 'none' 이 아니면 쓰지도 지우지도 않는다.
function Get-KitExportLinkState {
    param([AllowNull()][AllowEmptyString()][string]$Path)
    try { return (Get-KitStoreLinkState -Path ([System.IO.Path]::GetFullPath($Path))) }
    catch { return 'unknown' }
}

# 보관 위치의 한 자리에 링크(정션·심볼릭 링크)가 있거나 확인하지 못하면 멈춘다(링크 너머에 대화를 쓰거나 지우지 않게). 정규화한 절대 경로로 본다.
# 내보내기 부품을 쓰는 send 는 Export.ps1 을 불러오지 않아 항상 불러오는 이 파일에 둔다. 멈출 때 쓰는 New-KitError 는 Errors.ps1 것이다.
function Assert-KitExportNoLink {
    param([string]$Path)
    $ErrorActionPreference = 'Stop'
    $state = Get-KitExportLinkState -Path $Path
    if ($state -ceq 'link') { throw (New-KitError -Key 'export.storeLinked' -ExitCode 3) }
    if ($state -cne 'none') { throw (New-KitError -Key 'export.storeUnverified' -ExitCode 3) }
}

# --- 보내기 기록(state)과 기록(logs)의 자리 ---
# 기준 위치는 바꾸지 않는다. 드라이브 문자로 시작하는 전체 경로만 정리해(.. 등) 검사와 입출력에 똑같이 쓴다. 상대 경로 같은 그 밖의 모양은
# 그대로 돌려줘 판정에서 '모름'이 되게 한다(막힌다): 절대 경로로 바꾸면 설정·확인용 저장이 보는 곳과 다른 곳의 빈 기록을 읽을 수 있다.
function Resolve-KitStorePath {
    param([AllowNull()][AllowEmptyString()][string]$Path)
    if ($Path -cnotmatch '\A[A-Za-z]:[\\/]') { return $Path }
    try { return [System.IO.Path]::GetFullPath($Path) }
    catch { return $Path }
}

# 드라이브 글자가 무엇에 이어져 있는지 윈도우의 이름표만 읽는다(이어진 대상에는 닿지 않는다). 그런 글자가 없으면 $null, 읽지 못하면 예외다.
function Get-HomeDriveTarget {
    param([string]$Drive)
    if (-not ('KakaoKitHomeDrive' -as [type])) {
        Add-KitCompiledType -Stage 'HomeCheck' -Definition @{ TypeDefinition = @'
using System;
using System.Runtime.InteropServices;
public static class KakaoKitHomeDrive {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint QueryDosDeviceW(string device, [Out] char[] target, uint size);
    public static string Target(string device) {
        char[] buffer = new char[4096];
        if (QueryDosDeviceW(device, buffer, (uint)buffer.Length) == 0) {
            // 2 = 그런 이름이 없음. 그 밖의 실패는 "드라이브가 없다"가 아니라 확인 실패다.
            int error = Marshal.GetLastWin32Error();
            if (error == 2) return null;
            throw new System.ComponentModel.Win32Exception(error);
        }
        return new string(buffer).Split('\0')[0];
    }
}
'@ }
    }
    return [KakaoKitHomeDrive]::Target($Drive)
}

# 내 PC 의 디스크 볼륨에 바로 이어진 드라이브 글자의 경로인가. 별칭(subst 등)·네트워크·그 밖의 장치·확인 실패는 모두 아니오다.
# 별칭은 링크 폴더 아래를 가리킬 수 있고 그 윗단계는 드라이브 글자 쪽에서 보이지 않으므로, 여기서 아니면 드라이브에 아무것도 묻지 않는다.
function Test-HomeDriveDirect {
    param([AllowNull()][AllowEmptyString()][string]$Path, [hashtable]$Refused = @{})
    if ($Path.Length -lt 3 -or $Path[1] -cne ':') { return $false }
    $drive = $Path.Substring(0, 2)
    # 한 번 확인에 실패한 드라이브는 $Refused 에 적어, 같은 점검에서는 다시 묻지 않고 끝까지 아니오다.
    if ($Refused.ContainsKey($drive)) { return $false }
    $direct = $false
    try {
        $target = @(Get-HomeDriveTarget -Drive $drive)
        $direct = ($target.Count -eq 1 -and $target[0] -is [string] -and $target[0] -cmatch '\A\\Device\\HarddiskVolume[0-9]+\z')
        # 이름표가 아예 없으면 그 글자의 드라이브가 지금 없다(빠진 드라이브). 안내에만 쓰고 판정은 똑같이 아니오다.
        if ($target.Count -eq 0 -or ($target.Count -eq 1 -and $null -eq $target[0])) { $Refused['absent:' + $drive] = $true }
    }
    catch {
        $direct = $false
        # 확인을 못 한 까닭이 C# 부품 컴파일 실패면 이 점검의 $Refused 에만 적는다(전역 상태 없음: 다음 호출로 새지 않는다).
        if ($null -ne (Get-KitCompileStage -Exception $_.Exception)) { $Refused['compile'] = $true }
    }
    if (-not $direct) { $Refused[$drive] = $true }
    return $direct
}

# Resolve-KitStorePath 로 만든 경로에 링크가 있는가: 'none', 'link', 'unknown'. 드라이브 문자 경로만 판정한다.
# 시스템 드라이브가 아니면 그 글자가 디스크 볼륨에 바로 이어져야 한다(별칭·네트워크 드라이브는 링크 폴더 아래를 가리킬 수 있어 '모름'이고 아무것도 묻지 않는다).
# 아직 없는 폴더·파일은 'none'이고, 속성을 읽지 못한 것은 'unknown'이다.
function Get-KitStoreLinkState {
    param(
        [AllowNull()][AllowEmptyString()][string]$Path,
        [scriptblock]$Attributes,
        [hashtable]$Refused = @{}
    )
    if ($Path -cnotmatch '\A[A-Za-z]:\\') { return 'unknown' }
    try {
        if ($Path.Substring(0, 1) -ine [Environment]::SystemDirectory.Substring(0, 1)) {
            if (-not (Test-HomeDriveDirect -Path $Path -Refused $Refused)) { return 'unknown' }
        }
        $walk = @{ FullPath = $Path }
        if ($null -ne $Attributes) { $walk.Attributes = $Attributes }
        return [string](Get-KitPathLinkState @walk)
    }
    catch { return 'unknown' }
}

# 여러 자리를 한꺼번에 본다. 하나라도 링크면 'link', 링크 없이 하나라도 모르면 'unknown'.
function Get-KitStoreLinkSummary {
    param([string[]]$Paths)
    $refused = @{}
    $result = 'none'
    foreach ($path in $Paths) {
        $state = Get-KitStoreLinkState -Path $path -Refused $refused
        if ($state -ceq 'link') { return 'link' }
        if ($state -cne 'none') { $result = 'unknown' }
    }
    return $result
}

# 보내기가 읽고 쓰는 기록 파일 네 개(원본과 .tmp).
function Get-KitSendStoreFiles {
    param([string]$DataDir)
    foreach ($name in 'send-state.json', 'send-unresolved.json') {
        $file = Resolve-KitStorePath ([System.IO.Path]::Combine($DataDir, 'state', $name))
        $file
        $file + '.tmp'
    }
}

# 대화를 저장할 데이터 폴더는 내 PC 드라이브의 영문·숫자·기호 경로여야 한다. 네트워크 폴더(\\서버\..., 네트워크 드라이브 문자),
# 상대 경로, 드라이브 종류를 알 수 없는 경로는 거절한다(다른 사람의 대화가 PC 밖에 저장되지 않게, 저장 창에는 영문 경로만 확인했다).
function Test-ExportDataDirLocal {
    param(
        [AllowEmptyString()][string]$Path,
        [scriptblock]$DriveType = { param($root) (New-Object System.IO.DriveInfo($root)).DriveType }
    )
    if ($Path -cnotmatch '\A[A-Za-z]:[\\/][\x20-\x7E]*\z') { return $false }
    return (Test-KitLocalPath -Path $Path -DriveType $DriveType)
}
