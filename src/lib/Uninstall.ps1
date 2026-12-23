# 제거 미리보기(kakao uninstall). 아무것도 지우거나 만들거나 바꾸지 않는다(기록 파일 포함. 그래서 Log.ps1 을 부르지 않는다).
# 실제 지우기(--human)는 UninstallRun.ps1 이 여기의 목록을 받아서 한다.
# 지울 대상 = 만든 것 목록(manifest.json)에 적힌 분류이면서 아래에 고정한 키트 파일 이름인 것. 그 밖은 모두 남긴다.
# 임시 파일(.tmp)은 목록에 파일 단위 기록이 없어 누가 만들었는지 확인할 수 없으므로 지우지 않는다.
# 방 폴더 이름·해시·전체 경로는 결과에 넣지 않는다(개수와 데이터 폴더 기준의 고정 이름만).

# 데이터 폴더 기준의 상대 경로에 대소문자까지 맞아야 한다. 차례가 화면에 보여 주는 차례다.
$script:KitUninstallItems = @(
    @{ Item = 'config'; Path = 'config.json'; Rule = '\Aconfig\.json\z' }
    @{ Item = 'logs'; Path = 'logs'; Rule = '\Alogs\\kakao\.log(?:\.[123])?\z' }
    @{ Item = 'send-state'; Path = 'state\send-state.json'; Rule = '\Astate\\send-state\.json\z' }
    # 읽기 호환 먼저: 이 파일을 쓰는 코드는 다음 단계에 들어온다. 이 버전은 있으면 미리보기에 올리고 제거한다.
    @{ Item = 'send-unresolved'; Path = 'state\send-unresolved.json'; Rule = '\Astate\\send-unresolved\.json\z' }
    @{ Item = 'verify'; Path = 'verify'; Rule = '\Averify\\v[0-9a-f]{12}\.txt\z' }
)
# 내보내기 방 폴더 이름은 "정리한 방 이름(30자까지)-해시 12자리"다(Export.ps1 의 Get-ExportRoomDir).
$script:KitUninstallExportRule = '\Aexports\\(?<folder>[\p{L}\p{N}_-]{1,30}-(?<hash>[0-9a-f]{12}))\\(?:latest\.txt|imported\.txt|snapshot-[0-9]{8}-[0-9]{6}\.txt)\z'

# Protected: 이 폴더와 같거나, 안에 있거나, 이 폴더를 품는 데이터 폴더는 거절한다.
# Exact: 이 폴더와 같거나 이 폴더를 품으면 거절한다(그 안의 폴더는 괜찮다. 기본 데이터 폴더가 LOCALAPPDATA 안이다).
function Get-KitUninstallFolderRules {
    $documents = [Environment]::GetFolderPath('MyDocuments')
    $under = @(
        @($env:LOCALAPPDATA, 'Kakao'), @($env:APPDATA, 'Kakao'), @($env:ProgramFiles, 'Kakao'),
        @(${env:ProgramFiles(x86)}, 'Kakao'), @($documents, '카카오톡 받은 파일')
    )
    $protected = @(Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) + @($env:SystemRoot)
    foreach ($pair in $under) {
        if ($pair[0]) { $protected += [System.IO.Path]::Combine($pair[0], $pair[1]) }
    }
    $exact = @($env:USERPROFILE, $documents, [Environment]::GetFolderPath('Desktop'), $env:LOCALAPPDATA, $env:APPDATA)
    return @{
        Protected = [string[]]@($protected | Where-Object { $_ })
        Exact     = [string[]]@($exact | Where-Object { $_ })
        DriveType = { param($root) (New-Object System.IO.DriveInfo($root)).DriveType }
    }
}

# 제거 대상으로 다뤄도 되는 데이터 폴더인지 본다. 확인하지 못하면 거절한다.
# Test-ExportDataDirLocal 은 영문 경로만 허용하므로 쓰지 않는다(한글 윈도우 사용자 이름도 되어야 한다).
function Test-KitUninstallFolder {
    param(
        [AllowEmptyString()][string]$Path,
        [string[]]$Protected = @(),
        [string[]]$Exact = @(),
        [Parameter(Mandatory)][scriptblock]$DriveType
    )
    if ($Path -cnotmatch '\A[A-Za-z]:[\\/]') { return $false }
    $ignoreCase = [System.StringComparison]::OrdinalIgnoreCase
    try {
        # 끝에 \ 를 붙여 폴더 이름 단위로 비교한다(KakaoKit 은 Kakao 안이 아니다).
        $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\') + '\'
        if ($full.Length -le 3) { return $false }
        $type = [System.IO.DriveType](& $DriveType $full.Substring(0, 3))
        if ($type -ne [System.IO.DriveType]::Fixed -and $type -ne [System.IO.DriveType]::Removable -and $type -ne [System.IO.DriveType]::Ram) { return $false }
        foreach ($other in $Exact) {
            if (([System.IO.Path]::GetFullPath($other).TrimEnd('\') + '\').StartsWith($full, $ignoreCase)) { return $false }
        }
        foreach ($other in $Protected) {
            $root = [System.IO.Path]::GetFullPath($other).TrimEnd('\') + '\'
            if ($root.StartsWith($full, $ignoreCase) -or $full.StartsWith($root, $ignoreCase)) { return $false }
        }
        if ([System.IO.File]::Exists($full.TrimEnd('\'))) { return $false }
        # 데이터 폴더 자체나 위 폴더가 링크(연결 지점)면 실제로는 다른 곳이다.
        for ($dir = New-Object System.IO.DirectoryInfo($full); $null -ne $dir; $dir = $dir.Parent) {
            if ($dir.Exists -and ($dir.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { return $false }
        }
    }
    catch { return $false }
    return $true
}

# 데이터 폴더 아래의 모든 파일을 상대 경로로 모은다. 링크는 따라가지 않고 멈춘다.
function Get-KitUninstallFiles {
    param([Parameter(Mandatory)][string]$Root)
    $ErrorActionPreference = 'Stop'
    $files = New-Object 'System.Collections.Generic.List[string]'
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push('')
    while ($pending.Count -gt 0) {
        $relative = $pending.Pop()
        $dir = New-Object System.IO.DirectoryInfo([System.IO.Path]::Combine($Root, $relative))
        foreach ($entry in $dir.GetFileSystemInfos()) {
            if ($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw (New-KitError -Key 'uninstall.unsafeFolder' -ExitCode 3) }
            $child = [System.IO.Path]::Combine($relative, $entry.Name)
            if ($entry -is [System.IO.DirectoryInfo]) { $pending.Push($child) }
            else { $files.Add($child) }
        }
    }
    return , $files.ToArray()
}

# 화면·JSON 에 낼 미리보기와, 실행 때만 쓰는 상대 경로 목록(방 폴더 이름이 들어가므로 출력하지 않는다)을 함께 만든다.
function Get-KitUninstallInventory {
    $ErrorActionPreference = 'Stop'
    $paths = Get-KitPaths
    $rules = Get-KitUninstallFolderRules
    if (-not (Test-KitUninstallFolder -Path $paths.DataDir @rules)) { throw (New-KitError -Key 'uninstall.unsafeFolder' -ExitCode 3) }

    # 없는 것이 확실할 때(윈도우 오류 2·3)만 "없음"이다. 접근 거부처럼 알 수 없는 오류는 그대로 던져 종료 3 으로 멈춘다.
    $exists = $true
    try { [void][System.IO.File]::GetAttributes($paths.DataDir) }
    catch [System.IO.FileNotFoundException] { $exists = $false }
    catch [System.IO.DirectoryNotFoundException] { $exists = $false }
    $files = @()
    $state = 'missing'
    $manifest = [pscustomobject]@{ CreatedDataDir = $false; Items = @() }
    if ($exists) {
        $files = Get-KitUninstallFiles -Root ([System.IO.Path]::GetFullPath($paths.DataDir))
        if (Test-Path -LiteralPath $paths.ManifestFile) {
            try {
                $manifest = Read-KitManifest -Path $paths.ManifestFile
                $state = 'ok'
            }
            catch { $state = 'damaged' }
        }
    }

    $found = @{}
    $exportFiles = @{}
    foreach ($file in $files) {
        foreach ($rule in $script:KitUninstallItems) {
            if ($file -cmatch $rule.Rule) { $found[$rule.Item] = @($found[$rule.Item]) + $file }
        }
        if ($file -cmatch $script:KitUninstallExportRule) { $exportFiles[$Matches['folder']] = @($exportFiles[$Matches['folder']]) + $file }
    }

    $items = @()
    $targets = @()
    $exportTargets = @()
    $roomFolders = @()
    $exportTempFiles = 0
    foreach ($rule in $script:KitUninstallItems) {
        if ($manifest.Items -cnotcontains $rule.Item) { continue }
        $own = @($found[$rule.Item] | Where-Object { $_ })
        $targets += $own
        $items += [pscustomobject]@{ item = $rule.Item; path = $rule.Path; files = $own.Count }
    }
    # 손으로 고친 목록에 같은 항목이 두 번 있어도 한 번만 센다(두 번 세면 남길 파일 수가 음수가 된다).
    $recorded = @($manifest.Items | Where-Object { $_ -clike 'export:*' } | Select-Object -Unique)
    if ($recorded.Count -gt 0) {
        # 같은 해시로 끝나는 방 폴더를 비어 있는 것까지 먼저 모두 센다. 둘 이상이면 어느 것이 키트 것인지 알 수 없어 파일도 폴더도 모두 남긴다.
        $sameHash = @{}
        $exportsDir = [System.IO.Path]::Combine($paths.DataDir, 'exports')
        if ([System.IO.Directory]::Exists($exportsDir)) {
            foreach ($dir in (New-Object System.IO.DirectoryInfo($exportsDir)).GetDirectories()) {
                if ($dir.Name -match '-([0-9a-f]{12})\z') { $sameHash[$Matches[1]] = @($sameHash[$Matches[1]] | Where-Object { $_ }) + $dir.Name }
            }
        }
        $folders = 0
        foreach ($entry in $recorded) {
            $dirs = @($sameHash[$entry.Substring(7)] | Where-Object { $_ })
            if ($dirs.Count -ne 1 -or $dirs[0] -cnotmatch '\A[\p{L}\p{N}_-]{1,30}-[0-9a-f]{12}\z') { continue }
            # 파일이 없는 방 폴더도 비어 있으면 실행 때 지울 수 있게 넣는다.
            $roomFolders += 'exports\' + $dirs[0]
            # 쓰는 도중에 멈춰 남은 임시 파일은 세기만 한다(지울 대상에 넣지 않으므로 남길 파일 수에 그대로 든다).
            $tempRule = '\Aexports\\' + [regex]::Escape($dirs[0]) + '\\kitexport-[0-9a-f]{32}\.tmp\z'
            $exportTempFiles += @($files | Where-Object { $_ -cmatch $tempRule }).Count
            $own = @($exportFiles[$dirs[0]] | Where-Object { $_ })
            if ($own.Count -gt 0) {
                $folders++
                $exportTargets += $own
            }
        }
        $items += [pscustomobject]@{ item = 'exports'; path = 'exports'; files = $exportTargets.Count; folders = $folders }
    }
    # 목록 파일은 남길 파일로 세지 않는다. 목록의 임시 파일(manifest.json.tmp 등)은 누가 만들었는지 확인할 수 없어 지우지 않고 남길 파일로 센다.
    $manifestFiles = @($files | Where-Object { $_ -ceq 'manifest.json' })
    # 지난 제거가 끝내지 못하고 남긴 임시 폴더의 파일은 따로 센다(자동으로 지우지 않는다).
    $leftover = @($files | Where-Object { $_ -cmatch '\A\.uninstall-[0-9a-f]{32}\\' }).Count

    $preview = [pscustomobject]@{
        preview             = $true
        dataDirExists       = $exists
        dataDirCreatedByKit = $manifest.CreatedDataDir
        manifest            = $state
        items               = [object[]]$items
        keptFiles           = $files.Count - $targets.Count - $exportTargets.Count - $manifestFiles.Count - $leftover
        leftoverFiles       = $leftover
        exportTempFiles     = $exportTempFiles
        deleted             = 0
    }
    return @{
        Preview       = $preview
        Targets       = [string[]]$targets
        ExportTargets = [string[]]$exportTargets
        ExportFolders = [string[]]@($roomFolders | Select-Object -Unique)
        ManifestFiles = [string[]]$manifestFiles
        ManifestItems = [string[]]@($manifest.Items)
    }
}

function Get-KitUninstallPreview { return (Get-KitUninstallInventory).Preview }

# 만든 것 목록 상태, 지울 대상 개수, 남길 파일 수를 보여 준다(경로·방 이름 없음).
function Write-KitUninstallPreview($Preview) {
    $stateKey = @{ ok = 'uninstall.manifestOk'; missing = 'uninstall.manifestMissing'; damaged = 'uninstall.manifestDamaged' }[$Preview.manifest]
    Write-Host (Get-Msg -Key $stateKey)
    if ($Preview.items.Count -eq 0) { Write-Host (Get-Msg -Key 'uninstall.noTargets') }
    else {
        Write-Host (Get-Msg -Key 'uninstall.targets')
        foreach ($item in $Preview.items) {
            $values = if ($item.item -eq 'exports') { @($item.folders, $item.files) } else { @($item.files) }
            Write-Host (Get-Msg -Key ('uninstall.item.' + $item.item) -FormatArgs $values)
        }
    }
    Write-Host (Get-Msg -Key 'uninstall.kept' -FormatArgs @($Preview.keptFiles))
    if ($Preview.exportTempFiles -gt 0) { Write-Host (Get-Msg -Key 'uninstall.exportTemp' -FormatArgs @($Preview.exportTempFiles)) }
    Write-Host (Get-Msg -Key 'uninstall.pathNote')
}

# 종료 코드를 돌려준다. -Json 일 때는 kakao.ps1 의 Write-InfoJson 을 쓴다(Write-InfoJsonError 는 기록을 남기므로 쓰지 않는다).
function Invoke-UninstallCommand {
    param([switch]$Json)
    $ErrorActionPreference = 'Stop'
    try { $preview = Get-KitUninstallPreview }
    catch {
        # 시스템 오류 원문에는 경로가 들어갈 수 있어 고정 문구만 보여 준다.
        $key = if ($_.Exception.Data['kitReason'] -eq 'uninstall.unsafeFolder') { 'uninstall.unsafeFolder' } else { 'uninstall.failed' }
        if ($Json) { return (Write-InfoJson -Code 3 -Notice (Get-Msg -Key $key) -Key $key) }
        Write-Host (Get-Msg -Key $key)
        Write-KitNextHint -Key $key -Message (Get-Msg -Key $key)
        return 3
    }
    if ($Json) { return (Write-InfoJson -Code 0 -Data $preview) }

    Write-Host (Get-Msg -Key 'uninstall.title')
    if (-not $preview.dataDirExists) {
        Write-Host (Get-Msg -Key 'uninstall.noFolder')
        Write-Host (Get-Msg -Key 'uninstall.pathNote')
        return 0
    }
    Write-KitUninstallPreview $preview
    if ($preview.leftoverFiles -gt 0) { Write-Host (Get-Msg -Key 'uninstall.leftover' -FormatArgs @($preview.leftoverFiles)) }
    Write-Host (Get-Msg -Key 'uninstall.next')
    return 0
}
