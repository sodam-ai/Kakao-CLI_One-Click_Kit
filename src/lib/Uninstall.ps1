# 제거 미리보기(kakao uninstall). 아무것도 지우거나 만들거나 바꾸지 않는다(기록 파일 포함. 그래서 Log.ps1 을 부르지 않는다).
# 나중에 지울 대상 = 만든 것 목록(manifest.json)에 적힌 분류이면서 아래에 고정한 키트 파일 이름인 것. 그 밖은 모두 남긴다.
# 방 폴더 이름·해시·전체 경로는 결과에 넣지 않는다(개수와 데이터 폴더 기준의 고정 이름만).

# 데이터 폴더 기준의 상대 경로에 대소문자까지 맞아야 한다. 차례가 화면에 보여 주는 차례다.
$script:KitUninstallItems = @(
    @{ Item = 'config'; Path = 'config.json'; Rule = '\Aconfig\.json(?:\.tmp)?\z' }
    @{ Item = 'logs'; Path = 'logs'; Rule = '\Alogs\\kakao\.log(?:\.[123])?\z' }
    @{ Item = 'send-state'; Path = 'state\send-state.json'; Rule = '\Astate\\send-state\.json(?:\.tmp)?\z' }
    @{ Item = 'verify'; Path = 'verify'; Rule = '\Averify\\v[0-9a-f]{12}\.txt\z' }
)
# 내보내기 방 폴더 이름은 "정리한 방 이름(30자까지)-해시 12자리"다(Export.ps1 의 Get-ExportRoomDir).
$script:KitUninstallExportRule = '\Aexports\\(?<folder>[\p{L}\p{N}_-]{1,30}-(?<hash>[0-9a-f]{12}))\\(?:latest\.txt|snapshot-[0-9]{8}-[0-9]{6}\.txt)(?:\.tmp)?\z'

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

function Get-KitUninstallPreview {
    $ErrorActionPreference = 'Stop'
    $paths = Get-KitPaths
    $rules = Get-KitUninstallFolderRules
    if (-not (Test-KitUninstallFolder -Path $paths.DataDir @rules)) { throw (New-KitError -Key 'uninstall.unsafeFolder' -ExitCode 3) }

    $exists = [System.IO.Directory]::Exists($paths.DataDir)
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

    $counts = @{}
    $exportFolders = @{}
    foreach ($file in $files) {
        foreach ($rule in $script:KitUninstallItems) {
            if ($file -cmatch $rule.Rule) { $counts[$rule.Item] = 1 + $counts[$rule.Item] }
        }
        if ($file -cmatch $script:KitUninstallExportRule) {
            $hash = $Matches['hash']
            $folder = $Matches['folder']
            if (-not $exportFolders.ContainsKey($hash)) { $exportFolders[$hash] = @{} }
            $exportFolders[$hash][$folder] = 1 + $exportFolders[$hash][$folder]
        }
    }

    $items = @()
    $targets = 0
    foreach ($rule in $script:KitUninstallItems) {
        if ($manifest.Items -cnotcontains $rule.Item) { continue }
        $count = [int]$counts[$rule.Item]
        $targets += $count
        $items += [pscustomobject]@{ item = $rule.Item; path = $rule.Path; files = $count }
    }
    # 손으로 고친 목록에 같은 항목이 두 번 있어도 한 번만 센다(두 번 세면 남길 파일 수가 음수가 된다).
    $recorded = @($manifest.Items | Where-Object { $_ -clike 'export:*' } | Select-Object -Unique)
    if ($recorded.Count -gt 0) {
        $count = 0
        $folders = 0
        foreach ($entry in $recorded) {
            $hash = $entry.Substring(7)
            # 같은 해시로 끝나는 폴더가 둘 이상이면 어느 것이 키트 것인지 알 수 없어 모두 남긴다.
            if (-not $exportFolders.ContainsKey($hash) -or $exportFolders[$hash].Count -ne 1) { continue }
            $folders++
            foreach ($n in $exportFolders[$hash].Values) { $count += $n }
        }
        $targets += $count
        $items += [pscustomobject]@{ item = 'exports'; path = 'exports'; files = $count; folders = $folders }
    }
    # 목록 파일과 그 임시 파일(Manifest.ps1 이 짓는 이름, 이전 판의 manifest.json.tmp 포함)은 남길 파일로 세지 않는다.
    $own = @($files | Where-Object { $_ -cmatch '\Amanifest\.json(?:(?:\.[0-9a-f]{32})?\.tmp)?\z' }).Count

    return [pscustomobject]@{
        preview             = $true
        dataDirExists       = $exists
        dataDirCreatedByKit = $manifest.CreatedDataDir
        manifest            = $state
        items               = [object[]]$items
        keptFiles           = $files.Count - $targets - $own
        deleted             = 0
    }
}

# 종료 코드를 돌려준다. -Json 일 때는 kakao.ps1 의 Write-InfoJson 을 쓴다(Write-InfoJsonError 는 기록을 남기므로 쓰지 않는다).
function Invoke-UninstallCommand {
    param([switch]$Json)
    $ErrorActionPreference = 'Stop'
    try { $preview = Get-KitUninstallPreview }
    catch {
        # 시스템 오류 원문에는 경로가 들어갈 수 있어 고정 문구만 보여 준다.
        $key = if ($_.Exception.Data['kitReason'] -eq 'uninstall.unsafeFolder') { 'uninstall.unsafeFolder' } else { 'uninstall.failed' }
        if ($Json) { return (Write-InfoJson -Code 3 -Notice (Get-Msg -Key $key)) }
        Write-Host (Get-Msg -Key $key)
        return 3
    }
    if ($Json) { return (Write-InfoJson -Code 0 -Data $preview) }

    Write-Host (Get-Msg -Key 'uninstall.title')
    if (-not $preview.dataDirExists) {
        Write-Host (Get-Msg -Key 'uninstall.noFolder')
        return 0
    }
    $stateKey = @{ ok = 'uninstall.manifestOk'; missing = 'uninstall.manifestMissing'; damaged = 'uninstall.manifestDamaged' }[$preview.manifest]
    Write-Host (Get-Msg -Key $stateKey)
    if ($preview.items.Count -eq 0) { Write-Host (Get-Msg -Key 'uninstall.noTargets') }
    else {
        Write-Host (Get-Msg -Key 'uninstall.targets')
        foreach ($item in $preview.items) {
            $values = if ($item.item -eq 'exports') { @($item.folders, $item.files) } else { @($item.files) }
            Write-Host (Get-Msg -Key ('uninstall.item.' + $item.item) -FormatArgs $values)
        }
    }
    Write-Host (Get-Msg -Key 'uninstall.kept' -FormatArgs @($preview.keptFiles))
    Write-Host (Get-Msg -Key 'uninstall.notYet')
    return 0
}
