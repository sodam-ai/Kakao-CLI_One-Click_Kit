# kakao import: 사람이 카카오톡의 "대화 내보내기"로 직접 저장한 txt 를 방 보관함의 imported.txt 로 가져온다.
# 카카오톡 창·키·실행 여부와 무관하다. 원본은 읽기만 하고, 자동 저장본(latest.txt·snapshot-*.txt)은 건드리지 않는다.
# 사람만 한다(--human + 키보드 + 확인 낱말): 머리글의 방 이름은 고칠 수 있고 이름이 같은 다른 방도 있어서,
# 사람이 대상 방을 확인하기 전에는 AI 가 읽는 자리에 넣지 않는다. 읽을 때의 AI 읽기 허용 검사는 read·search 가 그대로 한다.
# 오류 문구에는 파일 경로와 대화 내용을 넣지 않는다.
# 기록(로그)에는 방 이름·파일 경로·대화 내용을 넣지 않는다(개수와 종료 코드만).
# 필요한 부품: Errors, Config, Log, Parse, Export, Guard(실행 잠금), InfoCommands(인자 해석·화면 글), Messages.ko, Paths.

$script:UsageImport = 'kakao import (<방> | --room <방>) --file <파일> --human'
$script:ImportMaxBytes = 20971520          # 20MB. 파일 전체를 메모리에 올려 해석하므로 상한을 둔다.
$script:ImportFutureSlackMinutes = 10      # 저장 시각이 지금보다 이만큼 넘게 뒤면 거절한다(언제까지나 "가장 새 저장본"이 되지 않게).
# 첫 메시지 앞에 둘 수 있는 알림 줄(들어옴·나감·초대). 그 밖의 글이 있으면 읽을 때 버려지므로 받지 않는다.
$script:ReImportNotice = New-Object System.Text.RegularExpressions.Regex('\A[^\[\]]{1,100}님이 (?:(?:들어왔|나갔)습니다|[^\[\]]{1,1000}님을 초대했습니다)\.\s*\z')

# 인자 모양만 본다(아무것도 읽지 않는다). 라우터가 동의 확인보다 먼저 부르고, 실행도 같은 함수로 해석한다.
function ConvertFrom-ImportArgv {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $usage = $script:UsageImport
    $o = ConvertFrom-InfoArgv -Argv $Argv -ValueOptions @('--room', '--file') -FlagOptions @('--human') -Usage $usage
    $rooms = @($o.Positional)
    if ($o.Values.ContainsKey('--room')) { $rooms += [string]$o.Values['--room'] }
    if ($rooms.Count -ne 1 -or -not $o.Values.ContainsKey('--file')) { Stop-InfoUsage -Usage $usage }
    return @{ Room = [string]$rooms[0]; File = [string]$o.Values['--file']; Human = [bool]($o.Flags -ccontains '--human') }
}

function Stop-Import {
    param([Parameter(Mandatory)][string]$Reason, [object[]]$FormatArgs = @(), [int]$ExitCode = 3)
    $ErrorActionPreference = 'Stop'
    throw (New-KitError -Key $Reason -FormatArgs $FormatArgs -ExitCode $ExitCode)
}

# 적은 경로를 전체 경로로 바꾼다. 내 PC 드라이브의 파일 경로가 아니면 $null:
# 네트워크(\\서버\...)·장치(\\?\, NUL)·파일 스트림(이름:스트림)·드라이브 글자 없는 루트 경로·네트워크 드라이브.
function Resolve-ImportSourcePath {
    param(
        [AllowNull()][AllowEmptyString()][string]$Path,
        [string]$BaseDir = (Get-Location -PSProvider FileSystem).ProviderPath,
        [scriptblock]$DriveType
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $absolute = $Path -cmatch '\A[A-Za-z]:[\\/]'
    $rest = if ($absolute) { $Path.Substring(2) } else { $Path }
    if ($rest.Contains(':')) { return $null }
    try {
        if (-not $absolute -and [System.IO.Path]::IsPathRooted($Path)) { return $null }
        $full = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($BaseDir, $Path))
    }
    catch { return $null }
    $local = @{ Path = $full }
    if ($null -ne $DriveType) { $local.DriveType = $DriveType }
    if (-not (Test-KitLocalPath @local)) { return $null }
    return $full
}

# 드라이브 루트부터 끝까지 이미 있는 단계에 링크(ReparsePoint)가 하나도 없으면 $true. 확인하지 못하면 $false.
function Test-KitNoLinkOnPath {
    param([string]$FullPath)
    $ErrorActionPreference = 'Stop'
    try {
        $step = $FullPath.Substring(0, 3)
        foreach ($part in @($FullPath.Substring(3).Split('\') | Where-Object { $_ })) {
            $step = [System.IO.Path]::Combine($step, $part)
            try { $attr = [System.IO.File]::GetAttributes($step) }
            catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] { return $true }
            if ($attr -band [System.IO.FileAttributes]::ReparsePoint) { return $false }
        }
        return $true
    }
    catch { return $false }
}

# 원본을 읽기 전용으로 한 번만 열어 바이트를 가져온다. 검사·해석·저장은 모두 이 바이트로 한다(경로를 다시 열지 않는다).
function Read-ImportBytes {
    param([string]$Path, [long]$MaxBytes = $script:ImportMaxBytes)
    $ErrorActionPreference = 'Stop'
    try { $attr = [System.IO.File]::GetAttributes($Path) }
    catch [System.IO.FileNotFoundException], [System.IO.DirectoryNotFoundException] { Stop-Import -Reason 'import.fileNotFound' }
    catch { Stop-Import -Reason 'import.fileUnreadable' }
    if ($attr -band ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::Device)) { Stop-Import -Reason 'import.pathInvalid' }
    $stream = $null
    $buffer = New-Object System.IO.MemoryStream
    $tooLarge = $false
    try {
        $stream = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
        if ($stream.Length -gt $MaxBytes) { $tooLarge = $true }
        else {
            $chunk = New-Object 'byte[]' 65536
            while (($n = $stream.Read($chunk, 0, $chunk.Length)) -gt 0) {
                $buffer.Write($chunk, 0, $n)
                if ($buffer.Length -gt $MaxBytes) { $tooLarge = $true; break }
            }
        }
    }
    catch { Stop-Import -Reason 'import.fileUnreadable' }
    finally { if ($null -ne $stream) { $stream.Dispose() } }
    if ($tooLarge) { Stop-Import -Reason 'import.tooLarge' -FormatArgs @([int]($MaxBytes / 1MB)) }
    return , $buffer.ToArray()
}

# PC 카카오톡 "대화 내보내기" 모양인지 엄격하게 본 뒤 해석한다: 깨지지 않은 UTF-8, 1행 머리글, 2행 저장 날짜,
# 그다음 첫 글이 날짜 구분선, 메시지 1개 이상. 첫 메시지 앞에는 빈 줄·날짜 구분선·알림 줄만 받는다.
# (읽기용 해석기는 알 수 없는 줄을 그냥 넘기므로 여기서 먼저 거른다.)
function ConvertFrom-ImportBytes {
    param([byte[]]$Bytes, [datetime]$Now = (Get-Date))
    $ErrorActionPreference = 'Stop'
    try { $text = (New-Object System.Text.UTF8Encoding($false, $true)).GetString($Bytes) }
    catch { Stop-Import -Reason 'import.notExport' }
    if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
    if ($text.IndexOf([char]0) -ge 0) { Stop-Import -Reason 'import.notExport' }

    $reader = New-Object System.IO.StringReader($text)
    $first = $reader.ReadLine()
    $second = $reader.ReadLine()
    if ($null -eq $first -or $null -eq $second -or -not $script:ReExportHeader.IsMatch($first)) { Stop-Import -Reason 'import.notExport' }
    $saved = $script:ReExportSaved.Match($second)
    $savedAt = [datetime]::MinValue
    if (-not $saved.Success -or -not [datetime]::TryParseExact($saved.Groups['d'].Value, 'yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$savedAt)) { Stop-Import -Reason 'import.notExport' }
    $sawDate = $false
    while ($null -ne ($line = $reader.ReadLine())) {
        if ($line.Trim().Length -eq 0) { continue }
        if ($line.StartsWith('-') -and $null -ne (Get-KakaoDateLine -Line $line)) { $sawDate = $true; continue }
        if ($sawDate -and $script:ReExportMessage.IsMatch($line)) { break }
        if (-not $sawDate -or -not $script:ReImportNotice.IsMatch($line)) { Stop-Import -Reason 'import.notExport' }
    }

    $export = ConvertFrom-KakaoExportText -Text $text
    if ($export.Messages.Count -eq 0) { Stop-Import -Reason 'import.empty' }
    if ($null -eq $export.Messages[0].Timestamp) { Stop-Import -Reason 'import.notExport' }
    if ($savedAt -gt $Now.AddMinutes($script:ImportFutureSlackMinutes)) { Stop-Import -Reason 'import.futureDate' }
    return $export
}

function Get-ImportBytesId {
    param([byte[]]$Bytes)
    $ErrorActionPreference = 'Stop'
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return 'sha256:' + [System.BitConverter]::ToString($sha.ComputeHash($Bytes)) }
    finally { $sha.Dispose() }
}

# 지금 보관 중인 imported.txt 의 내용 식별값(없으면 빈 글). 메모리에 올리지 않고 흘려 읽어 계산한다.
# 상한을 넘는 파일은 내용을 읽지 않고 크기·수정 시각으로만 구별한다. 읽지 못하면 보관 실패로 멈춘다.
function Get-ImportedFileId {
    param([string]$Path)
    $ErrorActionPreference = 'Stop'
    if (-not [System.IO.File]::Exists($Path)) { return '' }
    try {
        $info = New-Object System.IO.FileInfo($Path)
        if ($info.Length -gt $script:ImportMaxBytes) { return ('large:{0}:{1}' -f $info.Length, $info.LastWriteTimeUtc.Ticks) }
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $stream = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
            try { return 'sha256:' + [System.BitConverter]::ToString($sha.ComputeHash($stream)) }
            finally { $stream.Dispose() }
        }
        finally { $sha.Dispose() }
    }
    catch { Stop-Import -Reason 'import.storeFailed' }
}

# 사람에게 보일 기존 파일의 상태: 식별값과 요약을 같은 바이트에서 만든다(상한 안에서만 읽고, 바이트는 들고 있지 않는다).
function Get-ImportedState {
    param([string]$Path)
    $ErrorActionPreference = 'Stop'
    $id = Get-ImportedFileId -Path $Path
    if (-not $id.StartsWith('sha256:')) { return @{ Id = $id; Summary = $null } }
    try { $bytes = Read-ImportBytes -Path $Path }
    catch { Stop-Import -Reason 'import.storeFailed' }
    return @{ Id = (Get-ImportBytesId -Bytes $bytes); Summary = (Get-ImportedSummary -Bytes $bytes) }
}

# 보관 중인 파일의 저장 시각과 메시지 수. 메시지 객체를 만들지 않고 머리글 줄만 센다(큰 파일 두 벌을 메모리에 두지 않는다).
# 내보내기 모양이 아니거나 내용을 읽지 않은 파일은 $null(개수를 지어내지 않는다).
function Get-ImportedSummary {
    param([AllowNull()][byte[]]$Bytes)
    $ErrorActionPreference = 'Stop'
    if ($null -eq $Bytes) { return $null }
    $reader = New-Object System.IO.StreamReader((New-Object System.IO.MemoryStream(, $Bytes)), (New-Object System.Text.UTF8Encoding($false)))
    try {
        $head = New-Object 'System.Collections.Generic.List[string]'
        $count = 0
        while ($null -ne ($line = $reader.ReadLine())) {
            if ($head.Count -lt 5) { $head.Add($line) }
            if ($script:ReExportMessage.IsMatch($line)) { $count++ }
        }
    }
    finally { $reader.Dispose() }
    $export = ConvertFrom-KakaoExportText -Text ($head -join "`n")
    if ($null -eq $export) { return $null }
    return @{ SavedAt = $export.SavedAt; Count = $count }
}

# 같은 바이트를 임시 파일(호출마다 새 이름)에 쓴 뒤 한 번에 imported.txt 자리에 넣는다.
# 지우기 기록(manifest)에 적힌 것을 확인하기 전에는 대화를 쓰지 않는다(기록에 없는 대화 사본이 남지 않게).
# 임시 파일은 키트 전용 verify 폴더에 내보내기 임시 파일과 같은 이름 모양으로 만든다: 쓰는 도중에 강제 종료돼도
# 다음 export·import 가 지우고 uninstall 목록에도 잡힌다. 방 폴더에서는 아무것도 지우지 않는다.
function New-ImportTempPath {
    return [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify', 'v' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.txt')
}

# -ExpectedId 는 사람이 확인할 때 본 imported.txt 의 식별값이다. 잠금 안에서 다르면 아무것도 쓰지 않고 $false.
function Save-ImportedExport {
    param([string]$Dir, [byte[]]$Bytes, [AllowEmptyString()][string]$ExpectedId)
    $ErrorActionPreference = 'Stop'
    Enter-KitLock
    try {
        $failed = $false
        try {
            $paths = Get-KitPaths
            $target = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($Dir, 'imported.txt'))
            $tmp = [System.IO.Path]::GetFullPath((New-ImportTempPath))
            # 폴더를 만들기 전에 링크를 먼저 본다(링크 너머에 폴더가 생기지 않게). 만든 뒤에 한 번 더 본다.
            if (-not (Test-KitNoLinkOnPath -FullPath $target) -or -not (Test-KitNoLinkOnPath -FullPath $tmp)) { throw 'link' }
            if ((Get-ImportedFileId -Path $target) -cne $ExpectedId) { return $false }
            $newDataDir = -not (Test-Path -LiteralPath $paths.DataDir)
            [void][System.IO.Directory]::CreateDirectory($Dir)
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($tmp))
            if (-not (Test-KitNoLinkOnPath -FullPath $target) -or -not (Test-KitNoLinkOnPath -FullPath $tmp)) { throw 'link' }
            foreach ($item in ('export:' + $Dir.Substring($Dir.Length - 12)), 'verify') {
                Add-KitManifestItem -Item $item -CreatedDataDir $newDataDir
                if ((Read-KitManifest -Path $paths.ManifestFile).Items -cnotcontains $item) { throw 'manifest' }
            }
            Remove-LeftoverExportTemps
            $created = $false
            try {
                $out = New-Object System.IO.FileStream($tmp, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write)
                $created = $true
                try { $out.Write($Bytes, 0, $Bytes.Length) }
                finally { $out.Dispose() }
                if ([System.IO.File]::Exists($target)) { [System.IO.File]::Replace($tmp, $target, [System.Management.Automation.Language.NullString]::Value) }
                else { [System.IO.File]::Move($tmp, $target) }
            }
            finally {
                if ($created -and [System.IO.File]::Exists($tmp)) { try { [System.IO.File]::Delete($tmp) } catch { } }
            }
        }
        catch { $failed = $true }
        if ($failed) { Stop-Import -Reason 'import.storeFailed' }
        return $true
    }
    finally { Exit-KitLock }
}

# 가져오기 전에 사람이 볼 요약. 대화 본문은 보이지 않는다.
function Write-ImportSummary {
    param([string]$Room, $Export, [string]$Dir, [hashtable]$Current)
    $ErrorActionPreference = 'Stop'
    $messages = @($Export.Messages)
    $range = foreach ($m in @($messages[0], $messages[$messages.Count - 1])) { Format-SavedAtText $m.Timestamp }
    Write-Host (Get-Msg -Key 'import.summary.room' -FormatArgs @(ConvertTo-SafeDisplay $Room))
    Write-Host (Get-Msg -Key 'import.summary.file' -FormatArgs @((Format-SavedAtText $Export.SavedAt), $messages.Count, $range[0], $range[1]))
    if ($Current.Id) {
        $old = $Current.Summary
        if ($null -eq $old) { Write-Host (Get-Msg -Key 'import.summary.replaceUnknown') }
        else {
            Write-Host (Get-Msg -Key 'import.summary.replace' -FormatArgs @((Format-SavedAtText $old.SavedAt), $old.Count))
            if ($null -ne $old.SavedAt -and $Export.SavedAt -lt $old.SavedAt) { Write-Host (Get-Msg -Key 'import.summary.older') }
        }
    }
    $auto = [System.IO.Path]::Combine($Dir, 'latest.txt')
    $useImported = $true
    if ([System.IO.File]::Exists($auto)) {
        Write-Host (Get-Msg -Key 'import.summary.auto' -FormatArgs @(Format-SavedAtText (Get-KakaoExportSavedAt -Path $auto)))
        $useImported = Test-ImportedIsNewer -ImportedAt $Export.SavedAt -AutoPath $auto
    }
    if ($useImported) { Write-Host (Get-Msg -Key 'import.summary.useImported') }
    else { Write-Host (Get-Msg -Key 'import.summary.useAuto') }
    if (Test-RoomAllowed -Name $Room -Action 'read' -Caller 'ai') { Write-Host (Get-Msg -Key 'import.summary.aiOn') }
    else { Write-Host (Get-Msg -Key 'import.summary.aiOff') }
    Write-Host (Get-Msg -Key 'import.summary.check')
}

# -Provider 는 시험이 키보드 대신 답(ReadAnswer)을 넣는 자리다.
function Invoke-ImportCommand {
    param([string[]]$Argv = @(), [datetime]$Now = (Get-Date), [AllowNull()][hashtable]$Provider)
    $ErrorActionPreference = 'Stop'
    Clear-KitWarnings
    try {
        $o = ConvertFrom-ImportArgv -Argv $Argv
        Assert-HumanPath -Human:$o.Human
        if (-not (Test-RoomAllowed -Name $o.Room -Action 'read' -Caller 'human')) { Stop-Import -Reason 'export.notAllowed' -FormatArgs @($o.Room) -ExitCode 6 }
        $dir = Get-ExportRoomDir -Room $o.Room

        $source = Resolve-ImportSourcePath -Path $o.File
        if ($null -eq $source) { Stop-Import -Reason 'import.pathInvalid' }
        $dataDir = [System.IO.Path]::GetFullPath([string](Get-KitPaths).DataDir)
        if ($source.StartsWith($dataDir.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase)) { Stop-Import -Reason 'import.pathInvalid' }
        if (-not (Test-KitNoLinkOnPath -FullPath $source)) { Stop-Import -Reason 'import.pathInvalid' }
        $target = [System.IO.Path]::Combine($dir, 'imported.txt')
        if (-not (Test-KitLocalPath -Path $dataDir) -or -not (Test-KitNoLinkOnPath -FullPath ([System.IO.Path]::GetFullPath($target)))) { Stop-Import -Reason 'import.storeFailed' }

        $bytes = Read-ImportBytes -Path $source
        $export = ConvertFrom-ImportBytes -Bytes $bytes -Now $Now
        if (-not (Test-SameRoomName $export.Room $o.Room)) { Stop-Import -Reason 'import.roomMismatch' -FormatArgs @($o.Room) }

        $newId = Get-ImportBytesId -Bytes $bytes
        while ($true) {
            $current = Get-ImportedState -Path $target
            if ($current.Id -ceq $newId) {
                Write-Host (Get-Msg -Key 'import.same')
                return 0
            }

            Write-ImportSummary -Room $o.Room -Export $export -Dir $dir -Current $current
            Write-Host (Get-Msg -Key 'import.confirm')
            $answer = if ($null -ne $Provider -and $Provider.ContainsKey('ReadAnswer')) { & $Provider.ReadAnswer } else { Read-Host }
            if ($answer -isnot [string] -or -not (Test-KitTypedWord $answer.Trim() '가져오기')) { Stop-Import -Reason 'import.cancelled' -ExitCode 1 }

            # 답을 기다리는 동안 동의나 허용 목록이 바뀌었을 수 있다.
            Assert-KitReady
            if (-not (Test-RoomAllowed -Name $o.Room -Action 'read' -Caller 'human')) { Stop-Import -Reason 'export.notAllowed' -FormatArgs @($o.Room) -ExitCode 6 }
            if (Save-ImportedExport -Dir $dir -Bytes $bytes -ExpectedId $current.Id) { break }
            # 다른 실행이 그 사이에 가져온 파일을 바꿨다. 새 상태를 보여 주고 다시 묻는다.
            Write-Host (Get-Msg -Key 'import.changed')
        }

        Write-InfoWarnings
        Write-Host (Get-Msg -Key 'import.done' -FormatArgs @($export.Messages.Count))
        Write-Host (Get-Msg -Key 'export.storedNotice')
        Write-KitLog -Level 'info' -Command 'import' -Result ('count=' + $export.Messages.Count)
        return 0
    }
    catch [KakaoKitException] {
        Write-InfoWarnings
        $reason = [string]$_.Exception.Data['kitReason']
        $next = @{}
        if ($reason -ceq 'error.humanOnly') { $next.Next = 'kakao import <방 이름> --file <파일> --human' }
        Write-Host $_.Exception.Message
        Write-KitNextHint -Key $reason -Message $_.Exception.Message @next
        if ($_.Exception.ExitCode -notin 5, 7) { Write-KitLog -Level 'warn' -Command 'import' -Result ('stopped exit=' + $_.Exception.ExitCode) }
        return [int]$_.Exception.ExitCode
    }
    catch {
        Write-InfoWarnings
        Write-Host (Get-Msg -Key 'error.unexpectedInfo')
        Write-KitNextHint -Key 'error.unexpectedInfo'
        Write-KitLog -Level 'error' -Command 'import' -Result 'stopped exit=error'
        return 3
    }
}
