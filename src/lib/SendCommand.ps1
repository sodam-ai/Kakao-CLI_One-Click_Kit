# kakao send 명령 계층: 인자 해석, 본문 읽기, 호출자(사람/AI) 판정, 실행 잠금, 결과 표시.
# 실제 보내기는 Send.ps1 이 한다. 여기서는 입력을 만들지 않는다. 실제 제공자는 2026-12-15 사용자 승인으로 Ready = $true 이지만, Send.ps1 의 가드(허용 목록·AI 권한·모드·같은 글 막기·포커스 확인·초안 확인)를 모두 통과해야 보낸다.
# 규칙: 호출자는 --human 이 있고 키보드 입력이 막혀 있지 않을 때만 사람이다. 그 밖에는 모두 AI 로 본다(기본이 더 엄격한 쪽).

$script:SendFileMaxBytes = 8192

# Windows PowerShell 5.1 -File은 단독 -를 스크립트 실행 전에 거절하므로 --stdin도 받는다.
# --text 는 받지 않는다(D-07): 윈도우 cmd 는 명령줄 안의 %이름% 을 환경 변수 값으로 바꾼 뒤 넘기고(kakao.cmd 를 거치든 cmd/.bat 이 powershell 을 직접 부르든 같다),
# 키트 안에서는 원래 글자를 되살릴 수 없다. 본문은 명령줄을 거치지 않는다.
function ConvertFrom-SendArgv {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $valueOptions = @('--room', '--file', '--attempt-id')
    $flagOptions = @('--dry-run', '--yes', '--human')
    $o = @{ Room = $null; File = $null; Stdin = $false; AttemptId = $null; DryRun = $false; Yes = $false; Human = $false }
    $seen = @()
    $i = 0
    while ($i -lt $Argv.Count) {
        $a = [string]$Argv[$i]
        if ($a -ceq '--text') { throw (New-KitError -Key 'send.textRemoved' -ExitCode 1) }
        # 옵션 이름은 대소문자를 구분한다(-ccontains / -cin)
        if ($seen -ccontains $a) { throw (New-KitError -Key 'send.argInvalid' -ExitCode 1) }
        if ($a.Equals('-') -or $a.Equals('--stdin')) {
            if ($o.Stdin) { throw (New-KitError -Key 'send.argInvalid') }
            $o.Stdin = $true
            $i++
            continue
        }
        if ($a -cin $flagOptions) {
            $seen += $a
            switch ($a) { '--dry-run' { $o.DryRun = $true } '--yes' { $o.Yes = $true } '--human' { $o.Human = $true } }
            $i += 1
            continue
        }
        if ($a -cin $valueOptions) {
            if ($i + 1 -ge $Argv.Count) { throw (New-KitError -Key 'send.argInvalid' -ExitCode 1) }
            $v = [string]$Argv[$i + 1]
            # 값이 --로 시작하면 옵션 이름을 빠뜨린 것으로 본다. 그런 글을 보내려면 --file 을 쓴다.
            if ($v.StartsWith('--', [System.StringComparison]::Ordinal)) { throw (New-KitError -Key 'send.argInvalid' -ExitCode 1) }
            $seen += $a
            switch ($a) { '--room' { $o.Room = $v } '--file' { $o.File = $v } '--attempt-id' { $o.AttemptId = $v } }
            $i += 2
            continue
        }
        throw (New-KitError -Key 'send.argInvalid' -ExitCode 1)
    }
    if ([string]::IsNullOrEmpty($o.Room)) { throw (New-KitError -Key 'send.argInvalid' -ExitCode 1) }
    if ($o.Stdin -eq ($seen -ccontains '--file') -or $o.File -eq '-' -or ($o.Stdin -and $o.Human)) {
        throw (New-KitError -Key 'send.argInvalid' -ExitCode 1)
    }
    return $o
}

function ConvertFrom-SendBytes([byte[]]$Bytes, [int]$Count) {
    $skip = 0
    if ($Count -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { $skip = 3 }
    $strict = [Text.UTF8Encoding]::new($false, $true)
    $text = $strict.GetString($Bytes, $skip, $Count - $skip)
    return [regex]::Replace($text, '(\r\n|\n|\r)\z', '')
}

function Open-SendInputStream { return [Console]::OpenStandardInput() }

# 부분 읽기가 이어져도 제한 시간은 처음부터 센다. 초과 여부는 한 바이트만 더 읽어 판단한다.
function Read-SendStdin([IO.Stream]$Stream) {
    $ErrorActionPreference = 'Stop'
    try {
        $bytes = [byte[]]::new($script:SendFileMaxBytes + 1)
        $count = 0
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while ($count -lt $bytes.Length) {
            $left = 3000 - $timer.ElapsedMilliseconds
            if ($left -le 0) { throw 'timeout' }
            $read = $Stream.ReadAsync($bytes, $count, ($bytes.Length - $count))
            if (-not $read.Wait([int]$left)) { throw 'timeout' }
            if ($read.Result -eq 0) { return (ConvertFrom-SendBytes $bytes $count) }
            $count += $read.Result
        }
        throw 'too big'
    }
    catch { throw (New-KitError -Key 'send.stdinInvalid' -ExitCode 1) }
}

# 글 파일을 읽는다: 8KB 이하, 엄격한 UTF-8(BOM 은 있어도 없어도 됨). 끝의 줄바꿈 한 번만 뗀다. 실패 이유는 하나의 안내로 묶는다.
function Read-SendTextFile {
    param([string]$Path)
    $ErrorActionPreference = 'Stop'
    try {
        $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw 'not a file' }
        if ((New-Object System.IO.FileInfo -ArgumentList $full).Length -gt $script:SendFileMaxBytes) { throw 'too big' }
        $bytes = [System.IO.File]::ReadAllBytes($full)
        if ($bytes.Length -gt $script:SendFileMaxBytes) { throw 'too big' }
        return (ConvertFrom-SendBytes $bytes $bytes.Length)
    }
    catch { throw (New-KitError -Key 'send.fileInvalid' -ExitCode 1) }
}

function Write-SendWarnings {
    foreach ($w in @(Get-KitWarnings)) { Write-Host $w }
    Clear-KitWarnings
}

# kakao send 를 실행하고 종료 코드를 돌려준다. -Provider 는 시험이 가짜를 넣는 자리이고, 없으면 실제 제공자를 쓴다.
function Invoke-SendCommand {
    param(
        [string[]]$Argv = @(),
        [AllowNull()][hashtable]$Provider
    )
    $ErrorActionPreference = 'Stop'
    Clear-KitWarnings
    $locked = $false
    $o = $null
    try {
        $o = ConvertFrom-SendArgv -Argv $Argv
        if ($o.Stdin) {
            if (-not (Test-InputRedirected)) { throw (New-KitError -Key 'send.stdinInvalid') }
            $stream = Open-SendInputStream
            try { $text = Read-SendStdin -Stream $stream }
            finally { $stream.Dispose() }
        }
        else { $text = Read-SendTextFile -Path $o.File }
        $caller = 'ai'
        if ($o.Human) {
            Assert-HumanPath -Human
            $caller = 'human'
        }
        # 작업 전체를 감싸는 실행 잠금: 한 번에 하나만. 못 잡으면 입력 0 으로 멈춘다.
        Enter-KitLock
        $locked = $true
        # 실제 실행이면 보낸 글 확인용 내보내기 제공자를 연결한다(실행 잠금은 위에서 잡았다. 내보내기 부품은 잠금을 잡지 않는다). 시험 제공자가 있으면 그쪽이 확인을 정한다.
        if ($null -eq $Provider) { $script:SendExporter = Get-DefaultSendExporter }
        $params = @{ Room = $o.Room; Text = $text; Caller = $caller; DryRun = [bool]$o.DryRun; Yes = [bool]$o.Yes }
        if ($null -ne $o.AttemptId) { $params.AttemptId = $o.AttemptId }
        if ($null -ne $Provider) { $params.Provider = $Provider }
        if ($o.Stdin) { $params.HideRoom = $true }
        $res = Send-KakaoMessage @params
        Write-SendWarnings
        switch ($res.Status) {
            'preview' { Write-Host (Get-Msg -Key 'send.preview' -FormatArgs @($res.Room)); return 0 }
            'confirmed' { Write-Host (Get-Msg -Key 'send.confirmed' -FormatArgs @($res.Room)); return 0 }
            default { Write-Host $res.Message; Write-KitNextHint -Key 'send.unknownResult' -Message $res.Message; return 2 }
        }
    }
    catch [KakaoKitException] {
        Write-SendWarnings
        if ($o.Stdin) {
            $reason = [string]$_.Exception.Data['kitReason']
            if ($reason -and $script:KitMessages.ContainsKey($reason)) { Write-Host (Get-Msg -Key $reason -FormatArgs @('비공개')) }
            elseif (-not $locked -and $_.Exception.ExitCode -eq 2) { Write-Host (Get-Msg -Key 'guard.locked') }
            else { Write-Host (Get-Msg -Key 'error.unexpected') }
        }
        else { Write-Host $_.Exception.Message }
        Write-KitNextHint -Key ([string]$_.Exception.Data['kitReason']) -Message $(if ($o.Stdin) { '' } else { $_.Exception.Message })
        return [int]$_.Exception.ExitCode
    }
    catch {
        # 알 수 없는 오류: 원문(본문이 섞였을 수 있음)을 화면에 내지 않는다.
        Write-SendWarnings
        Write-Host (Get-Msg -Key 'error.unexpected')
        return 3
    }
    finally {
        if ($locked) { Exit-KitLock }
    }
}
