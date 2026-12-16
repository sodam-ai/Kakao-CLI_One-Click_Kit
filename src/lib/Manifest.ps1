# 키트가 새로 만든 것의 목록(manifest.json). 나중의 제거 기능이 "여기 적힌 것만" 지우기 위한 기록이다.
# 분류 이름만 적는다: 경로·방 이름·시각은 적지 않는다(내보내기 방 폴더는 이름 끝의 16진수 12자리만).
# 전부터 있던 것은 적지 않는다. 적지 못해도 본 작업은 계속하고 경고만 남긴다(기록이 빠지면 제거가 덜 지우는 쪽이 된다).

$script:KitManifestItemPattern = '\A(?:config|logs|send-state|send-unresolved|verify|export:[0-9a-f]{12})\z'
$script:KitManifestLockWaitMs = 5000
$script:KitManifestRetryDelaysMs = @(50, 100, 200)

# 파일이 없으면 빈 목록. 읽을 수 없거나 이 키트가 쓴 모양이 아니면 던진다(부른 쪽이 덮어쓰지 않게).
function Read-KitManifest {
    param([Parameter(Mandatory)][string]$Path)
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Path -LiteralPath $Path)) { return [pscustomobject]@{ CreatedDataDir = $false; Items = @() } }
    $doc = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
    # 비교(-ne 1)만으로는 "1"·true 도 통과하므로 형까지 본다. 객체를 감싼 목록도 다른 모양이다.
    if ($null -eq $doc -or $doc.GetType().FullName -ne 'System.Management.Automation.PSCustomObject' -or
        $doc.version -isnot [int] -or $doc.version -ne 1 -or $doc.createdDataDir -isnot [bool] -or $doc.items -isnot [array]) { throw 'manifest shape' }
    foreach ($item in $doc.items) {
        if ($item -isnot [string] -or $item -cnotmatch $script:KitManifestItemPattern) { throw 'manifest item' }
    }
    return [pscustomobject]@{ CreatedDataDir = $doc.createdDataDir; Items = @($doc.items) }
}

# 파일 생성이 성공한 뒤에만 부른다. 던지지 않는다.
# -CreatedDataDir: 그 파일을 만들면서 데이터 폴더까지 새로 만들었으면 $true.
function Add-KitManifestItem {
    param([Parameter(Mandatory)][string]$Item, [bool]$CreatedDataDir = $false)
    $ErrorActionPreference = 'Stop'
    try {
        if ($Item -cnotmatch $script:KitManifestItemPattern) { throw 'manifest item' }
        $path = (Get-KitPaths).ManifestFile
        $mutex = New-Object System.Threading.Mutex($false, 'Local\KakaoKit.ManifestLock')
        $got = $false
        try {
            try { $got = $mutex.WaitOne($script:KitManifestLockWaitMs) }
            catch [System.Threading.AbandonedMutexException] { $got = $true }
            if (-not $got) { throw 'manifest busy' }

            $old = Read-KitManifest -Path $path
            $known = $old.Items -ccontains $Item
            if ($known -and ($old.CreatedDataDir -or -not $CreatedDataDir)) { return }
            $items = @($old.Items)
            if (-not $known) { $items += $Item }

            $doc = [ordered]@{ version = 1; createdDataDir = ($old.CreatedDataDir -or $CreatedDataDir); items = [string[]]$items }
            # 임시 파일은 호출마다 새 이름으로 새로 만든다(CreateNew). 전부터 있던 파일은 덮어쓰지도 지우지도 않는다.
            $tmp = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
            $created = $false
            try {
                $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes((ConvertTo-Json -InputObject $doc))
                $stream = New-Object System.IO.FileStream($tmp, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write)
                $created = $true
                try { $stream.Write($bytes, 0, $bytes.Length) }
                finally { $stream.Dispose() }
                # 한 번에 바꿔 넣는다. 다른 프로그램이 잠깐 잡은 경우에만 조금 기다려 다시 한다.
                for ($try = 0; ; $try++) {
                    try {
                        if ([System.IO.File]::Exists($path)) { [System.IO.File]::Replace($tmp, $path, [System.Management.Automation.Language.NullString]::Value) }
                        else { [System.IO.File]::Move($tmp, $path) }
                        break
                    }
                    catch {
                        if ($try -ge $script:KitManifestRetryDelaysMs.Count) { throw }
                        Start-Sleep -Milliseconds $script:KitManifestRetryDelaysMs[$try]
                    }
                }
            }
            finally {
                # 이번에 만든 임시 파일을 바꿔 넣지 못했으면 남기지 않는다(성공했으면 이미 없다). 지우기 실패가 원래 오류를 가리지 않게 한다.
                if ($created -and [System.IO.File]::Exists($tmp)) { try { [System.IO.File]::Delete($tmp) } catch { } }
            }
        }
        finally {
            if ($got) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
    }
    catch {
        try { Add-KitWarning -Warning (Get-Msg -Key 'warn.manifestFailed') -Key 'warn.manifestFailed' } catch { }
    }
}
