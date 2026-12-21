# 제거 실행(kakao uninstall --human). 지우는 대상은 미리보기와 같다: 만든 것 목록에 적힌 분류 ∩ 고정한 키트 파일 이름(Uninstall.ps1).
# 차례: 사람 키보드 확인 -> 실행 잠금 -> 목록·실제 경로 검사 -> 확인 낱말과 보관 대화 질문 -> 다시 검사·목록 대조
#       -> 데이터 폴더 안 임시 폴더로 옮기기(하나라도 실패하면 되돌림) -> 지우기.
# 폴더는 통째로 지우지 않고 비었을 때만 하나씩 지운다. 기록 파일을 만들지 않는다(Log.ps1 을 부르지 않는다).

function Test-KitUninstallConsole {
    return -not ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected)
}

function Initialize-KitRealPathType {
    if ('KakaoKitRealPath' -as [type]) { return }
    Add-KitCompiledType -Stage 'UninstallRun' -Definition @{ TypeDefinition = @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;
public static class KakaoKitRealPath {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFinalPathNameByHandleW(SafeFileHandle file, StringBuilder path, uint size, uint flags);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFileAttributesW(string name);
    // 있으면 0, 아니면 윈도우 오류 번호. 마지막 항목이 링크면 따라가지 않고 그 링크 자체를 본다.
    public static int Probe(string path) {
        if (GetFileAttributesW(path) != 0xFFFFFFFF) return 0;
        int error = Marshal.GetLastWin32Error();
        return error == 0 ? -1 : error;
    }
    // 내용은 읽지 않는다(접근 권한 0). 0x02000000 은 폴더를 열 때 필요하다. format: 0 드라이브 문자 형식, 1 볼륨 번호 형식.
    public static string Get(string path, uint format) {
        using (SafeFileHandle file = CreateFileW(path, 0, 7, IntPtr.Zero, 3, 0x02000000, IntPtr.Zero)) {
            if (file.IsInvalid) return null;
            StringBuilder result = new StringBuilder(32768);
            uint length = GetFinalPathNameByHandleW(file, result, (uint)result.Capacity, format);
            if (length == 0 || length >= result.Capacity) return null;
            return result.ToString();
        }
    }
}
'@ }
}

# 연결 지점·심볼릭 링크·subst·별칭 드라이브를 모두 풀어낸 실제 경로(볼륨 번호 형식, 끝에 \). 확인하지 못하면 $null.
# 아직 없는 끝부분은 가장 가까운 있는 폴더의 실제 경로에 글자 그대로 붙인다. "없음"이 확실할 때(윈도우 오류 2·3)만 그렇게 하고,
# 접근 거부 같은 다른 이유로 볼 수 없으면 $null 이다. -Dos 는 볼륨 번호 대신 드라이브 문자 형식(\\?\C:\...)으로 돌려준다.
function Resolve-KitRealPath {
    param([AllowEmptyString()][string]$Path, [switch]$Dos)
    try {
        Initialize-KitRealPathType
        $current = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
        $tail = ''
        while ($true) {
            $open = if ($current.EndsWith(':')) { $current + '\' } else { $current }
            $code = [KakaoKitRealPath]::Probe($open)
            if ($code -eq 0) { break }
            if ($code -ne 2 -and $code -ne 3) { return $null }
            $tail = [System.IO.Path]::GetFileName($current) + '\' + $tail
            $parent = [System.IO.Path]::GetDirectoryName($current)
            if ([string]::IsNullOrEmpty($parent)) { return $null }
            $current = $parent.TrimEnd('\')
        }
        $real = [KakaoKitRealPath]::Get($open, $(if ($Dos) { 0 } else { 1 }))
        if (-not $real) { return $null }
        return ($real.TrimEnd('\') + '\' + $tail).TrimEnd('\') + '\'
    }
    catch { return $null }
}

# 적힌 경로가 별칭(subst·네트워크 드라이브 문자·연결 지점·심볼릭 링크)을 거치지 않는지: 실제 위치의 드라이브 경로와 글자가 같아야 한다.
function Test-KitUninstallDirectPath([string]$Path) {
    $real = Resolve-KitRealPath -Path $Path -Dos
    if (-not $real) { return $false }
    return $real.Equals('\\?\' + [System.IO.Path]::GetFullPath($Path).TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase)
}

# 카카오톡이 설치된 폴더: 설치 정보(레지스트리)와 실행 중인 프로그램의 위치. 읽기만 한다.
# 설치 정보가 있는데 폴더를 알 수 없거나 실행 중인 프로그램의 위치를 읽지 못하면 던진다.
function Get-KitKakaoInstallFolders {
    param(
        [scriptblock]$ReadEntries = {
            foreach ($key in 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\KakaoTalk',
                'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\KakaoTalk',
                'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\KakaoTalk') {
                if (Test-Path -LiteralPath $key) { Get-ItemProperty -LiteralPath $key -ErrorAction Stop }
            }
        },
        [scriptblock]$ReadProcessPaths = {
            Get-Process -Name 'KakaoTalk' -ErrorAction SilentlyContinue | ForEach-Object {
                $exe = ''
                try { $exe = [string]$_.MainModule.FileName } catch { }
                $exe
            }
        }
    )
    $ErrorActionPreference = 'Stop'
    $rooted = '\A[A-Za-z]:\\'
    $folders = @()
    foreach ($entry in @(& $ReadEntries)) {
        $found = @()
        $location = ([string]$entry.InstallLocation).Trim().Trim('"')
        if ($location -match $rooted) { $found += $location }
        foreach ($value in [string]$entry.DisplayIcon, [string]$entry.UninstallString) {
            if ($value -match '\A\s*"([^"]+)"' -or $value -match '\A\s*(.+?\.(?:exe|ico))(?=\s|,|\z)') {
                $file = $Matches[1]
                if ($file -match $rooted) { $found += [System.IO.Path]::GetDirectoryName($file) }
            }
        }
        if ($found.Count -eq 0) { throw (New-KitError -Key 'uninstall.kakaoUnverified' -ExitCode 3) }
        $folders += $found
    }
    foreach ($exe in @(& $ReadProcessPaths)) {
        if ([string]$exe -notmatch $rooted) { throw (New-KitError -Key 'uninstall.kakaoUnverified' -ExitCode 3) }
        $folders += [System.IO.Path]::GetDirectoryName([string]$exe)
    }
    return $folders
}

# 지우기 직전 검사에 쓰는 값. 시험은 이 함수를 가짜로 바꾼다.
function Get-KitUninstallRunRules {
    $rules = Get-KitUninstallFolderRules
    return @{
        Protected     = $rules.Protected
        Exact         = $rules.Exact
        DefaultParent = $env:LOCALAPPDATA
        KakaoFolders  = { Get-KitKakaoInstallFolders }
        KitRoot       = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    }
}

# 데이터 폴더의 실제 위치를 돌려준다. 실제 위치를 알 수 없거나 보호 폴더와 겹치면 던진다.
# 카카오톡의 "받은 파일" 폴더를 바꿨는지는 카카오톡 설정 파일을 열지 않고는 알 수 없다. 그래서 기본 데이터 폴더이거나
# 키트가 직접 만든 폴더(CreatedDataDir)일 때만 지운다.
function Assert-KitUninstallRealFolder {
    param(
        [Parameter(Mandatory)][string]$DataDir,
        [Parameter(Mandatory)][hashtable]$Rules,
        [bool]$CreatedDataDir
    )
    $ErrorActionPreference = 'Stop'
    $ignoreCase = [System.StringComparison]::OrdinalIgnoreCase
    $data = Resolve-KitRealPath -Path $DataDir
    if (-not $data) { throw (New-KitError -Key 'uninstall.unverified' -ExitCode 3) }
    if ($data -match '\A\\\\\?\\Volume\{[0-9A-Fa-f-]+\}\\\z') { throw (New-KitError -Key 'uninstall.unsafeFolder' -ExitCode 3) }
    foreach ($other in @($Rules.Exact)) {
        $real = Resolve-KitRealPath -Path $other
        if (-not $real) { throw (New-KitError -Key 'uninstall.unverified' -ExitCode 3) }
        if ($real.StartsWith($data, $ignoreCase)) { throw (New-KitError -Key 'uninstall.unsafeFolder' -ExitCode 3) }
    }
    $kakao = @(& $Rules.KakaoFolders)
    foreach ($other in @(@($Rules.Protected) + $kakao)) {
        $real = Resolve-KitRealPath -Path $other
        if (-not $real) { throw (New-KitError -Key 'uninstall.unverified' -ExitCode 3) }
        if ($real.StartsWith($data, $ignoreCase) -or $data.StartsWith($real, $ignoreCase)) { throw (New-KitError -Key 'uninstall.unsafeFolder' -ExitCode 3) }
    }
    # 실제 위치가 괜찮아 보여도 별칭 경로로 적힌 데이터 폴더·키트 폴더에서는 지우지 않는다.
    foreach ($path in @($DataDir, $Rules.KitRoot) | Where-Object { $_ }) {
        if (-not (Test-KitUninstallDirectPath $path)) { throw (New-KitError -Key 'uninstall.aliasPath' -ExitCode 3) }
    }
    if (-not $CreatedDataDir) {
        # 기본 데이터 폴더 자체는 열지 않고, 그 위 폴더의 실제 경로에 이름을 붙여 비교한다.
        $parent = Resolve-KitRealPath -Path $Rules.DefaultParent
        if (-not $parent -or -not $data.Equals($parent + 'KakaoKit\', $ignoreCase)) { throw (New-KitError -Key 'uninstall.notOwned' -ExitCode 3) }
    }
    return $data
}

# 목록을 새로 읽고 검사한다. 파일마다 실제 위치가 "데이터 폴더의 실제 위치 + 상대 경로"인지도 본다.
function Get-KitUninstallPlan {
    $ErrorActionPreference = 'Stop'
    $plan = Get-KitUninstallInventory
    if (-not $plan.Preview.dataDirExists) { return $plan }
    $root = [System.IO.Path]::GetFullPath((Get-KitPaths).DataDir)
    $real = Assert-KitUninstallRealFolder -DataDir $root -Rules (Get-KitUninstallRunRules) -CreatedDataDir $plan.Preview.dataDirCreatedByKit
    foreach ($file in @($plan.Targets) + @($plan.ExportTargets) + @($plan.ManifestFiles)) {
        Assert-KitUninstallRealFile -Root $root -RealRoot $real -Relative $file
    }
    $plan.Root = $root
    $plan.RealRoot = $real
    return $plan
}

function Assert-KitUninstallRealFile {
    param([string]$Root, [string]$RealRoot, [string]$Relative)
    $ErrorActionPreference = 'Stop'
    $real = Resolve-KitRealPath -Path ([System.IO.Path]::Combine($Root, $Relative))
    if (-not $real -or -not $real.Equals($RealRoot + $Relative + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        throw (New-KitError -Key 'uninstall.unverified' -ExitCode 3)
    }
}

# 확인한 삭제 계획 전체(목록 항목, 파일, 빈 방 폴더를 포함한 폴더, 목록 파일)를 비교하는 글자. '|' 는 파일 이름에 쓸 수 없어 구분에 쓴다.
function Get-KitUninstallSignature($Plan) {
    $rows = @($Plan.Preview.manifest, $Plan.Preview.dataDirCreatedByKit, $Plan.RealRoot)
    foreach ($part in 'ManifestItems', 'Targets', 'ExportTargets', 'ExportFolders', 'ManifestFiles') {
        $rows += @('|' + $part) + @($Plan[$part] | Sort-Object)
    }
    return $rows -join "`n"
}

# 비어 있는 폴더 하나만 지운다(링크이거나 비어 있지 않으면 그대로 둔다).
function Remove-KitUninstallEmptyFolder([string]$Path) {
    try {
        $dir = New-Object System.IO.DirectoryInfo($Path)
        if (-not $dir.Exists -or ($dir.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { return }
        if (@($dir.GetFileSystemInfos()).Count -eq 0) { $dir.Delete() }
    }
    catch { }
}

# 지운 파일이 있던 폴더들을 깊은 것부터 본다(Base 자체는 남긴다).
function Remove-KitUninstallEmptyParents {
    param([string]$Base, [string[]]$Files = @(), [string[]]$Folders = @())
    $all = @{}
    foreach ($folder in $Folders) { $all[$folder] = $true }
    foreach ($file in $Files) {
        for ($dir = [System.IO.Path]::GetDirectoryName($file); $dir; $dir = [System.IO.Path]::GetDirectoryName($dir)) { $all[$dir] = $true }
    }
    foreach ($folder in @($all.Keys | Sort-Object { $_.Length } -Descending)) {
        Remove-KitUninstallEmptyFolder ([System.IO.Path]::Combine($Base, $folder))
    }
}

function Remove-KitUninstallFile([string]$Path) {
    [System.IO.File]::SetAttributes($Path, [System.IO.FileAttributes]::Normal)
    [System.IO.File]::Delete($Path)
}

# 대상을 모두 임시 폴더로 옮긴 뒤에 지운다. Result: done(모두 지움) | restored(되돌렸고 지운 것 없음) | partial(끝내지 못함).
# Last(목록 파일)는 함께 옮기되 맨 나중에 지우고, 다른 것을 다 지우지 못했으면 제자리에 돌려놓는다. Deleted 는 Files 만 센다.
function Move-KitUninstallTargets {
    param([string]$Root, [string]$RealRoot, [string[]]$Files, [string[]]$Last = @())
    $ErrorActionPreference = 'Stop'
    $staging = [System.IO.Path]::Combine($Root, '.uninstall-' + [guid]::NewGuid().ToString('N'))
    $moved = New-Object 'System.Collections.Generic.List[string]'
    $Last = @($Last | Where-Object { $_ })
    $all = @($Files) + $Last
    try {
        foreach ($file in $all) {
            Assert-KitUninstallRealFile -Root $Root -RealRoot $RealRoot -Relative $file
            $target = [System.IO.Path]::Combine($staging, $file)
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($target))
            [System.IO.File]::Move([System.IO.Path]::Combine($Root, $file), $target)
            $moved.Add($file)
        }
    }
    catch {
        $stuck = $false
        for ($i = $moved.Count - 1; $i -ge 0; $i--) {
            try { [System.IO.File]::Move([System.IO.Path]::Combine($staging, $moved[$i]), [System.IO.Path]::Combine($Root, $moved[$i])) }
            catch { $stuck = $true }
        }
        Remove-KitUninstallEmptyParents -Base $staging -Files $all
        Remove-KitUninstallEmptyFolder $staging
        return @{ Result = $(if ($stuck) { 'partial' } else { 'restored' }); Deleted = 0 }
    }
    $deleted = 0
    foreach ($file in $Files) {
        try {
            Remove-KitUninstallFile ([System.IO.Path]::Combine($staging, $file))
            $deleted++
        }
        catch { }
    }
    $done = $deleted -eq @($Files).Count
    foreach ($file in $Last) {
        try {
            if ($done) { Remove-KitUninstallFile ([System.IO.Path]::Combine($staging, $file)) }
            else { [System.IO.File]::Move([System.IO.Path]::Combine($staging, $file), [System.IO.Path]::Combine($Root, $file)) }
        }
        catch { $done = $false }
    }
    Remove-KitUninstallEmptyParents -Base $staging -Files $all
    Remove-KitUninstallEmptyFolder $staging
    return @{ Result = $(if ($done) { 'done' } else { 'partial' }); Deleted = $deleted }
}

# 지난번에 끝내지 못한 파일이 남아 있으면 알리고 2 를, 없으면 0 을 돌려준다(성공으로 알리지 않는다).
function Get-KitUninstallEndCode($Preview) {
    if ($Preview.leftoverFiles -eq 0) { return 0 }
    Write-Host (Get-Msg -Key 'uninstall.leftover' -FormatArgs @($Preview.leftoverFiles))
    return 2
}

function Invoke-KitUninstallRun {
    param([hashtable]$State)
    $ErrorActionPreference = 'Stop'
    $plan = Get-KitUninstallPlan
    $preview = $plan.Preview
    Write-Host (Get-Msg -Key 'uninstall.runTitle')
    if (-not $preview.dataDirExists) {
        Write-Host (Get-Msg -Key 'uninstall.noFolder')
        return 0
    }
    Write-KitUninstallPreview $preview
    if (@($plan.Targets).Count + @($plan.ExportTargets).Count -eq 0) {
        Write-Host (Get-Msg -Key 'uninstall.nothing')
        return (Get-KitUninstallEndCode $preview)
    }

    # 질문을 모두 마친 뒤에만 지운다.
    if (-not (Test-KitTypedWord (Read-Host (Get-Msg -Key 'uninstall.confirm')) '제거')) {
        Write-Host (Get-Msg -Key 'uninstall.cancelled')
        return 1
    }
    $withExports = $false
    if (@($plan.ExportTargets).Count -gt 0) {
        $answer = Read-Host (Get-Msg -Key 'uninstall.askExports' -FormatArgs @(@($plan.ExportTargets).Count))
        if ($null -eq $answer) {
            Write-Host (Get-Msg -Key 'uninstall.cancelled')
            return 1
        }
        $withExports = Test-KitTypedWord $answer '삭제'
    }

    $now = Get-KitUninstallPlan
    if ((Get-KitUninstallSignature $now) -cne (Get-KitUninstallSignature $plan)) {
        Write-Host (Get-Msg -Key 'uninstall.changed')
        Write-KitNextHint -Key 'uninstall.changed'
        return 2
    }
    $keepExports = -not $withExports -and @($now.ExportTargets).Count -gt 0
    $files = @($now.Targets) + @(if ($withExports) { $now.ExportTargets })
    if ($files.Count -eq 0) {
        Write-Host (Get-Msg -Key 'uninstall.nothing')
        Write-Host (Get-Msg -Key 'uninstall.exportsKept')
        return (Get-KitUninstallEndCode $preview)
    }

    # 남긴 보관 대화가 있으면 목록을 그대로 둔다(다음에 지울 수 있게). 지울 때는 대상과 함께 옮겨서, 잠겨 있으면 전부 되돌린다.
    $State.Started = $true
    $result = Move-KitUninstallTargets -Root $now.Root -RealRoot $now.RealRoot -Files $files -Last @(if (-not $keepExports) { $now.ManifestFiles })
    if ($result.Result -eq 'restored') {
        Write-Host (Get-Msg -Key 'uninstall.restored')
        Write-KitNextHint -Key 'uninstall.restored'
        return 3
    }
    if ($result.Result -eq 'partial') {
        Write-Host (Get-Msg -Key 'uninstall.partial')
        Write-KitNextHint -Key 'uninstall.partial'
        return 2
    }
    # 파일이 있던 폴더와, 보관 대화를 남기지 않을 때는 목록에 적힌 빈 방 폴더까지(비었을 때만) 정리한다.
    Remove-KitUninstallEmptyParents -Base $now.Root -Files $files -Folders $(if (-not $keepExports -and @($now.ExportFolders).Count -gt 0) { @($now.ExportFolders) + 'exports' })
    if (-not $keepExports -and $now.Preview.dataDirCreatedByKit) { Remove-KitUninstallEmptyFolder $now.Root }
    Write-Host (Get-Msg -Key 'uninstall.deleted' -FormatArgs @($result.Deleted))
    if ($keepExports) { Write-Host (Get-Msg -Key 'uninstall.exportsKept') }
    Write-Host (Get-Msg -Key 'uninstall.programFolder')
    return (Get-KitUninstallEndCode $preview)
}

# 종료 코드를 돌려준다. 0 끝남, 1 취소, 7 키보드 아님(사람 전용), 2 잠금 사용 중·목록 바뀜·일부만 끝남, 3 확인할 수 없어 멈춤.
function Invoke-UninstallRunCommand {
    $ErrorActionPreference = 'Stop'
    if (-not (Test-KitUninstallConsole)) {
        Write-Host (Get-Msg -Key 'error.humanNeedsConsole')
        Write-KitNextHint -Key 'error.humanNeedsConsole'
        return 7
    }
    $locked = $false
    $state = @{ Started = $false }
    try {
        # export·send 와 같은 실행 잠금: 겹쳐서 돌지 않는다.
        Enter-KitLock
        $locked = $true
        return (Invoke-KitUninstallRun -State $state)
    }
    catch [KakaoGuardException] {
        Write-Host $_.Exception.Message
        Write-KitNextHint -Key ([string]$_.Exception.Data['kitReason']) -Message $_.Exception.Message
        return 2
    }
    catch {
        # 시스템 오류 원문에는 경로가 들어갈 수 있어 고정 문구만 보여 준다. 옮기기 시작한 뒤라면 "지우지 않았다"고 말하지 않는다.
        if ($state.Started) {
            Write-Host (Get-Msg -Key 'uninstall.partial')
            Write-KitNextHint -Key 'uninstall.partial'
            return 2
        }
        $reason = [string]$_.Exception.Data['kitReason']
        $key = if ($reason -in 'uninstall.unsafeFolder', 'uninstall.unverified', 'uninstall.kakaoUnverified', 'uninstall.notOwned', 'uninstall.aliasPath') { $reason } else { 'uninstall.runFailed' }
        Write-Host (Get-Msg -Key $key)
        Write-KitNextHint -Key $key -Message (Get-Msg -Key $key)
        return 3
    }
    finally {
        if ($locked) { Exit-KitLock }
    }
}
