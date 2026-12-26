# 내보내기 파일의 보관과 읽기. 이 파일의 함수는 카카오톡이나 클립보드를 건드리지 않는다(저장 대화상자를 여는 일은 따로 만든다).
#   exports\<방 폴더>\snapshot-yyyyMMdd-HHmmss.txt   방마다 최근 3개만, 30일이 지난 것은 지운다
#   exports\<방 폴더>\latest.txt                     가장 새 스냅샷의 복사본(자동 저장)
#   exports\<방 폴더>\imported.txt                   사람이 직접 저장해 가져온 파일(ImportCommand.ps1). 읽기·검색은 둘 중 저장 시각이 나중인 것을 본다
# 내보낸 파일에는 다른 사람의 대화가 들어 있다: 이 키트의 데이터 폴더 밖으로 내보내지 않고, 로그에 본문을 쓰지 않는다.
# 필요한 부품: Config(Assert-RoomNameValid, Test-SameRoomName, Test-RoomAllowed), Parse(ConvertFrom-KakaoExport), Errors, Messages.ko, Paths.

. (Join-Path $PSScriptRoot 'Manifest.ps1')   # 새로 만든 것의 목록

$script:ExportKeepCount = 3
$script:ExportKeepDays = 30
$script:ReSnapshotName = New-Object System.Text.RegularExpressions.Regex('^snapshot-(?<t>\d{8}-\d{6})\.txt$')

# 방 이름으로 보관 폴더 이름을 만든다(폴더는 만들지 않는 순수 계산).
# 방 이름에는 폴더 이름에 못 쓰는 글자가 있을 수 있으므로 글자·숫자·밑줄·붙임표만 남기고 나머지는 밑줄로 바꾼 뒤 30자로 자르고,
# 원래 이름의 해시를 붙여 비슷하게 생긴 이름("a/b" 와 "a?b")이 같은 폴더를 쓰지 못하게 한다. 해시가 항상 끝에 붙으므로
# ".." 나 "CON" 같은 이름도 그 자체로는 폴더 이름이 되지 않고, 결과는 언제나 exports 폴더 바로 아래의 한 칸이다.
function Get-ExportRoomDir {
    param([string]$Room)
    $ErrorActionPreference = 'Stop'
    Assert-RoomNameValid -Name $Room
    $clean = [System.Text.RegularExpressions.Regex]::Replace($Room, '[^\p{L}\p{N}_-]', '_')
    if ($clean.Length -gt 30) { $clean = $clean.Substring(0, 30) }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Room)) }
    finally { $sha.Dispose() }
    $hex = -join (@($hash[0..5]) | ForEach-Object { $_.ToString('x2') })
    return [System.IO.Path]::Combine((Get-KitPaths).ExportsDir, ($clean + '-' + $hex))
}

# 한 방의 보관 위치 전체: 데이터 폴더부터 방 폴더까지, latest.txt, 스냅샷 이름의 자리(-Snapshot 으로 받은 이번에 쓸 것과 정리에서 지울 수 있는 것).
function Assert-KitExportStoreNoLink {
    param([string]$Dir, [string]$Snapshot = '')
    $ErrorActionPreference = 'Stop'
    Assert-KitExportNoLink -Path $Dir
    $targets = @([System.IO.Path]::Combine($Dir, 'latest.txt'))
    if ($Snapshot) { $targets += $Snapshot }
    try {
        if ([System.IO.Directory]::Exists($Dir)) {
            foreach ($entry in [System.IO.Directory]::GetFileSystemEntries($Dir)) {
                if ($script:ReSnapshotName.IsMatch([System.IO.Path]::GetFileName($entry))) { $targets += $entry }
            }
        }
    }
    catch { throw (New-KitError -Key 'export.storeUnverified' -ExitCode 3) }
    foreach ($target in $targets) { Assert-KitExportNoLink -Path $target }
}

# 방 폴더의 임시 파일 이름: 호출마다 새로 만든다(가져오기도 같이 쓴다). uninstall 은 이 모양의 파일을 지우지 않고 개수만 알린다.
function New-KitExportTempPath {
    param([string]$Dir)
    return [System.IO.Path]::Combine($Dir, 'kitexport-' + [guid]::NewGuid().ToString('N') + '.tmp')
}

# 같은 폴더의 새 임시 파일(CreateNew: 이미 있으면 실패)에 쓴 뒤 한 번에 제자리에 넣는다(중간에 멈춰도 반쯤 쓴 파일이 이름을 차지하지 않는다).
# 있던 파일의 내용에는 쓰지 않는다(그 자리가 하드 링크여도 건너편 파일은 그대로다). 지우는 것은 이번 호출이 만든 임시 파일 하나뿐이다.
function Copy-ExportFileAtomic {
    param([string]$From, [string]$To)
    $ErrorActionPreference = 'Stop'
    $target = [System.IO.Path]::GetFullPath($To)
    $tmp = [System.IO.Path]::GetFullPath((New-KitExportTempPath -Dir ([System.IO.Path]::GetDirectoryName($target))))
    Assert-KitExportNoLink -Path $tmp
    $source = New-Object System.IO.FileStream($From, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    $created = $false
    try {
        $out = New-Object System.IO.FileStream($tmp, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write)
        $created = $true
        try { $source.CopyTo($out) }
        finally { $out.Dispose() }
        if ([System.IO.File]::Exists($target)) {
            # Replace 는 읽기 전용 파일을 바꾸지 못한다. 그 속성만 풀고, 바꾸지 못하면 되돌린다.
            $info = New-Object System.IO.FileInfo($target)
            $readOnly = $info.IsReadOnly
            if ($readOnly) { $info.IsReadOnly = $false }
            try { [System.IO.File]::Replace($tmp, $target, [System.Management.Automation.Language.NullString]::Value) }
            catch {
                if ($readOnly) { try { $info.IsReadOnly = $true } catch { } }
                throw
            }
        }
        else { [System.IO.File]::Move($tmp, $target) }
    }
    finally {
        $source.Dispose()
        if ($created -and [System.IO.File]::Exists($tmp)) { try { [System.IO.File]::Delete($tmp) } catch { } }
    }
}

# snapshot-yyyyMMdd-HHmmss.txt 꼴의 파일만 본다(그 밖의 파일은 사용자가 둔 것일 수 있어 절대 지우지 않는다).
# 가장 새 것부터 3개만 남기고, 30일을 넘긴 것은 3개 안이어도 지운다. -Keep 으로 받은 방금 저장한 파일은 지우지 않는다.
function Remove-ExpiredExportSnapshots {
    param([string]$Dir, [string]$Keep, [datetime]$Now)
    $ErrorActionPreference = 'Stop'
    $items = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -File)) {
        $m = $script:ReSnapshotName.Match($f.Name)
        if (-not $m.Success) { continue }
        $t = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($m.Groups['t'].Value, 'yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$t)) { continue }
        $items += [pscustomobject]@{ Path = $f.FullName; Time = $t }
    }
    $sorted = @($items | Sort-Object -Property Time -Descending)
    $cutoff = $Now.AddDays(-$script:ExportKeepDays)
    $removed = 0
    for ($i = 0; $i -lt $sorted.Count; $i++) {
        if ([string]::Equals($sorted[$i].Path, $Keep, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($i -ge $script:ExportKeepCount -or $sorted[$i].Time -lt $cutoff) {
            # 지우기 직전에 다시 본다. 링크이거나 확인하지 못하면 남긴다.
            $state = 'unknown'
            try { $state = [string](Get-KitPathLinkState -FullPath ([System.IO.Path]::GetFullPath($sorted[$i].Path))) } catch { }
            if ($state -cne 'none') { continue }
            Remove-Item -LiteralPath $sorted[$i].Path -Force
            $removed++
        }
    }
    return $removed
}

# 지난 실행이 남긴 임시 파일(verify\v + 16진수 12자리 + .txt)을 지운다. 대화 내용이 들어 있다.
# 남는 경우: 저장이 늦어 기다리기를 끝낸 뒤에 파일이 생김, 작업 중에 창을 닫음·강제 종료. 이름이 정확히 이 모양이고 카카오톡 대화 내보내기 머리글
# (1행 제목, 저장한 날짜)이 있는 파일만 지운다. 이름만 같고 머리글이 없거나 읽지 못하는 파일은 남기고 알린다. 그 밖의 파일은 건드리지 않는다.
# 부르는 쪽이 실행 잠금을 잡은 상태에서만 부른다(다른 실행이 지금 쓰는 파일을 지우지 않게). 던지지 않고, 못 지우면 경고만 남긴다.
# verify 까지의 길이나 파일 자리에 링크가 있거나 확인하지 못하면 그 너머를 열지도 지우지도 않고 경고를 남긴다.
function Remove-LeftoverExportTemps {
    $ErrorActionPreference = 'Stop'
    try {
        $dir = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify'))
        if (-not (Test-KitNoLinkOnPath -FullPath $dir)) {
            [void](Add-KitWarning -Warning (Get-Msg -Key 'export.tempFileLeft') -Key 'export.tempFileLeft')
            return
        }
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return }
        foreach ($f in @(Get-ChildItem -LiteralPath $dir)) {
            if ($f.Name -cnotmatch '\Av[0-9a-f]{12}\.txt\z') { continue }
            try {
                if (-not (Test-KitNoLinkOnPath -FullPath $f.FullName)) { throw 'linked' }
                if ($f.PSIsContainer) { continue }
                if ($null -eq (Get-KakaoExportSavedAt -Path $f.FullName)) { throw 'not an export' }
                Remove-Item -LiteralPath $f.FullName -Force
            }
            catch { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.tempFileLeft') -Key 'export.tempFileLeft') }
        }
    }
    catch { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.tempFileLeft') -Key 'export.tempFileLeft') }
}

# 이번 실행이 저장 Enter 를 보낸 임시 파일 하나가 늦게 생겼으면 지운다. -Path 는 Export-KakaoRoomMessages 의 -SentTemp 가 적어 준 것만 넣는다
# (Enter 전에 멈춘 실행은 경로가 없어 아무것도 지우지 않는다). 던지지 않고, 링크이거나 못 지우면 경고만 남긴다.
function Remove-KitExportSentTemp {
    param([AllowNull()][AllowEmptyString()][string]$Path)
    $ErrorActionPreference = 'Stop'
    if ([string]::IsNullOrEmpty($Path)) { return }
    try {
        $full = [System.IO.Path]::GetFullPath($Path)
        if (-not (Test-KitNoLinkOnPath -FullPath $full)) { throw 'linked' }
        if ([System.IO.File]::Exists($full)) { Remove-Item -LiteralPath $full -Force }
    }
    catch { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.tempFileLeft') -Key 'export.tempFileLeft') }
}

# 방 폴더 이름(-12자리)과 겹치지 않는 임시 이름. 같은 상위 폴더라 이름 바꾸기만으로 옮겨진다.
function New-KitExportStagingPath {
    param([string]$Dir)
    return [System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($Dir), 'kitroom-' + [guid]::NewGuid().ToString('N') + '.new')
}

# 이번 호출이 방 폴더를 직접 만들었을 때만 $true. 먼저 있던 폴더(방금 남이 만든 것 포함)는 손대지 않는다.
function New-KitExportRoomDir {
    param([string]$Dir)
    $ErrorActionPreference = 'Stop'
    if (Test-Path -LiteralPath $Dir) {
        New-Item -ItemType Directory -Path $Dir -Force | Out-Null
        return $false
    }
    [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Dir))
    $staging = New-KitExportStagingPath -Dir $Dir
    New-Item -ItemType Directory -Path $staging | Out-Null
    try {
        # 옮길 자리에 무엇이든 있으면 Move 는 실패한다.
        [System.IO.Directory]::Move($staging, $Dir)
        return $true
    }
    catch {
        # 지우는 것은 방금 만든 빈 임시 폴더뿐이다.
        try { [System.IO.Directory]::Delete($staging) } catch { }
        if (Test-Path -LiteralPath $Dir -PathType Container) { return $false }
        throw
    }
}

# 내보낸 파일 하나를 그 방의 보관함에 넣는다. 원본 파일은 건드리지 않는다(임시 파일 정리는 부른 쪽이 한다).
# 파일이 카카오톡 내보내기가 아니거나 머리글의 방 이름이 -Room 과 글자 그대로 다르면 아무것도 쓰지 않고 멈춘다
# (다른 방의 대화가 이 방의 이름으로 보관되어 AI 읽기 권한을 통해 새는 것을 막는다).
function Update-ExportStore {
    param([string]$Room, [string]$SourcePath, [datetime]$Now = (Get-Date))
    $ErrorActionPreference = 'Stop'
    $dir = Get-ExportRoomDir -Room $Room
    $parsed = ConvertFrom-KakaoExport -Path $SourcePath
    if (-not (Test-SameRoomName $parsed.Room $Room)) { throw (New-KitError -Key 'export.roomMismatch' -FormatArgs @($Room) -ExitCode 3) }
    $stamp = $Now.ToString('yyyyMMdd-HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)
    $snapshot = [System.IO.Path]::Combine($dir, 'snapshot-' + $stamp + '.txt')
    $latest = [System.IO.Path]::Combine($dir, 'latest.txt')
    try {
        # 폴더를 만들기 전에 링크를 먼저 본다(링크 너머에 폴더가 생기지 않게). 만든 뒤에 한 번 더 본다.
        Assert-KitExportStoreNoLink -Dir $dir -Snapshot $snapshot
        $newDataDir = -not (Test-Path -LiteralPath (Get-KitPaths).DataDir)
        if (-not (Test-Path -LiteralPath $dir)) {
            # 새 방인데 목록을 읽거나 쓸 수 없으면 폴더를 만들기 전에 멈춘다. 만든 뒤에 멈추면 다음에는 목록 없이 복사된다.
            $manifest = (Get-KitPaths).ManifestFile
            [void](Read-KitManifest -Path $manifest)
            if ((Test-Path -LiteralPath $manifest) -and (Get-Item -LiteralPath $manifest -Force).IsReadOnly) { throw 'manifest' }
        }
        $newRoom = New-KitExportRoomDir -Dir $dir
        Assert-KitExportStoreNoLink -Dir $dir -Snapshot $snapshot
        if ($newRoom) {
            # 방 이름은 적지 않고 폴더 이름 끝의 해시 12자리만 적는다. 지우기 기록(manifest)에 적힌 것을 읽어 확인하기 전에는 대화를 복사하지 않는다.
            $item = 'export:' + $dir.Substring($dir.Length - 12)
            Add-KitManifestItem -Item $item -CreatedDataDir $newDataDir
            if ((Read-KitManifest -Path (Get-KitPaths).ManifestFile).Items -cnotcontains $item) { throw 'manifest' }
        }
        Copy-ExportFileAtomic -From $SourcePath -To $snapshot
        Copy-ExportFileAtomic -From $snapshot -To $latest
        $removed = Remove-ExpiredExportSnapshots -Dir $dir -Keep $snapshot -Now $Now
    }
    catch {
        if ($_.Exception.Data['kitReason'] -in 'export.storeLinked', 'export.storeUnverified') { throw }
        throw (New-KitError -Key 'export.storeFailed' -ExitCode 3)
    }
    return [pscustomobject]@{ Snapshot = $snapshot; Latest = $latest; Removed = $removed }
}

# 저장본 머리글에 적힌 저장 시각. 앞 5줄만 읽어 일반 해석기에 그대로 넘긴다(어느 줄까지를 머리글로 보는지가 같다).
# 내보내기 머리글이 아니거나, 시각이 없거나, 읽지 못하면 $null.
function Get-KakaoExportSavedAt {
    param([string]$Path)
    $ErrorActionPreference = 'Stop'
    try {
        $reader = New-Object System.IO.StreamReader($Path, (New-Object System.Text.UTF8Encoding($false)))
        $head = New-Object 'System.Collections.Generic.List[string]'
        try {
            while ($head.Count -lt 5) {
                $line = $reader.ReadLine()
                if ($null -eq $line) { break }
                $head.Add($line)
            }
        }
        finally { $reader.Dispose() }
        $export = ConvertFrom-KakaoExportText -Text ($head -join "`n")
        if ($null -ne $export) { return $export.SavedAt }
    }
    catch { }
    return $null
}

# 가져온 파일(직접 저장)이 자동 저장본보다 나중에 저장된 것인가. 같거나 어느 한쪽 시각이라도 알 수 없으면 아니오(자동 저장본이 이긴다).
# 파일이 쓰인 시각으로 짐작하지 않는다.
function Test-ImportedIsNewer {
    param([AllowNull()]$ImportedAt, [string]$AutoPath)
    if ($null -eq $ImportedAt) { return $false }
    $autoAt = Get-KakaoExportSavedAt -Path $AutoPath
    if ($null -eq $autoAt) { return $false }
    return ([datetime]$ImportedAt -gt [datetime]$autoAt)
}

# 그 방에서 읽고 찾을 저장본 하나. latest.txt(자동 저장)와 imported.txt(직접 저장해 가져온 것) 가운데 파일에 적힌 저장 시각이 나중인 쪽이다.
# 돌려주는 값: Path, Source('auto'|'imported'). 둘 다 없으면 $null.
function Get-KakaoRoomSource {
    param([string]$Dir)
    $ErrorActionPreference = 'Stop'
    $auto = [System.IO.Path]::Combine($Dir, 'latest.txt')
    $imported = [System.IO.Path]::Combine($Dir, 'imported.txt')
    $hasAuto = Test-Path -LiteralPath $auto -PathType Leaf
    if (Test-Path -LiteralPath $imported -PathType Leaf) {
        if (-not $hasAuto -or (Test-ImportedIsNewer -ImportedAt (Get-KakaoExportSavedAt -Path $imported) -AutoPath $auto)) {
            return [pscustomobject]@{ Path = $imported; Source = 'imported' }
        }
    }
    if ($hasAuto) { return [pscustomobject]@{ Path = $auto; Source = 'auto' } }
    return $null
}

# 보관된 저장본(Get-KakaoRoomSource 가 고른 것)에서 메시지를 읽는다. 카카오톡을 조작하지 않는다.
# 허용 목록·읽기 권한은 Test-RoomAllowed 와 같다(AI 는 방마다 aiRead 가 켜진 곳만).
# -Last N 은 가장 새 N개, -Since 는 지금(-Now)에서 그만큼 거슬러 올라간 시각 이후의 메시지. 둘을 같이 쓰면 기간 안에서 마지막 N개다.
# 시각을 알 수 없는 메시지(첫 날짜 줄보다 앞선 글)는 최근 것임을 보일 수 없으므로 -Since 를 쓰면 뺀다.
# 돌려주는 값: SavedAt(저장본에 적힌 저장 시각, 없으면 $null), StoredCount(저장본의 메시지 전체 수), Messages(조건에 맞는 메시지).
function Read-KakaoRoomSnapshot {
    param([string]$Room, [int]$Last = 0, [timespan]$Since, [string]$Caller = 'human', [datetime]$Now = (Get-Date))
    $ErrorActionPreference = 'Stop'
    if (-not (Test-RoomAllowed -Name $Room -Action 'read' -Caller $Caller)) { throw (New-KitError -Key 'export.notAllowed' -FormatArgs @($Room) -ExitCode 6) }
    $useLast = $PSBoundParameters.ContainsKey('Last')
    $useSince = $PSBoundParameters.ContainsKey('Since')
    if (($useLast -and $Last -lt 1) -or ($useSince -and $Since -le [timespan]::Zero)) { throw (New-KitError -Key 'export.optionInvalid' -ExitCode 1) }
    $source = Get-KakaoRoomSource -Dir (Get-ExportRoomDir -Room $Room)
    if ($null -eq $source) { throw (New-KitError -Key 'export.noExport' -FormatArgs @($Room) -ExitCode 3) }
    $export = ConvertFrom-KakaoExport -Path $source.Path
    $messages = @($export.Messages)
    $stored = $messages.Count
    if ($useSince) {
        $cutoff = $Now - $Since
        $messages = @($messages | Where-Object { $null -ne $_.Timestamp -and $_.Timestamp -ge $cutoff })
    }
    if ($useLast -and $messages.Count -gt $Last) { $messages = @($messages | Select-Object -Last $Last) }
    return [pscustomobject]@{ SavedAt = $export.SavedAt; StoredCount = $stored; Messages = $messages; Source = $source.Source }
}

# 메시지만 필요한 곳에서 쓴다. 인자와 검사는 Read-KakaoRoomSnapshot 과 같다.
function Read-KakaoRoom {
    param([string]$Room, [int]$Last = 0, [timespan]$Since, [string]$Caller = 'human', [datetime]$Now = (Get-Date))
    $ErrorActionPreference = 'Stop'
    return (Read-KakaoRoomSnapshot @PSBoundParameters).Messages
}
