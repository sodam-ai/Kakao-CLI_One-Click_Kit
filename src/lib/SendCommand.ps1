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
    $flagOptions = @('--dry-run', '--yes', '--human', '--non-interactive')
    $o = @{ Room = $null; File = $null; Stdin = $false; AttemptId = $null; DryRun = $false; Yes = $false; Human = $false; NonInteractive = $false }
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
            switch ($a) { '--dry-run' { $o.DryRun = $true } '--yes' { $o.Yes = $true } '--human' { $o.Human = $true } '--non-interactive' { $o.NonInteractive = $true } }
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

# 시도 번호를 저장한 뒤(kitAfterAttempt·결과 불명·확정 반환)에 허용하는 경고 키 목록.
# 목록 밖이거나 키가 없는 경고는 원문을 내지 않고 고정 경고(send.afterAttempt.unknownWarning)를 정확히 1회만 낸다.
$script:SendAfterAttemptAllowedWarningKeys = @(
    'send.enterTooLate',
    'send.closeFailed',
    'clip.restoreFailed',
    'clip.formatLost',
    'clip.formatUnknown',
    'export.tempFileLeft',
    'export.strayWindow',
    'export.closeFailed',
    'export.tempMayRemain',
    'room.searchLeftOpen',
    'warn.logFailed',
    'warn.manifestFailed'
)

function Get-SendAfterAttemptWarnings {
    $out = @()
    $hasUnknown = $false
    $entries = if (Get-Command -Name 'Get-KitWarningEntries' -CommandType Function -ErrorAction SilentlyContinue) { @(Get-KitWarningEntries) } else { @(Get-KitWarnings | ForEach-Object { [pscustomobject]@{ Key = ''; Text = [string]$_ } }) }
    foreach ($entry in $entries) {
        $k = [string]$entry.Key
        $t = [string]$entry.Text
        if (-not [string]::IsNullOrEmpty($k) -and ($script:SendAfterAttemptAllowedWarningKeys -ccontains $k)) {
            if ($out -cnotcontains $t) { $out += $t }
        }
        else {
            $hasUnknown = $true
        }
    }
    if ($hasUnknown) {
        $fallback = Get-Msg -Key 'send.afterAttempt.unknownWarning'
        if ($out -cnotcontains $fallback) { $out += $fallback }
    }
    return @($out)
}

function Write-SendWarnings {
    param([switch]$AfterAttempt)
    $list = @(if ($AfterAttempt) { Get-SendAfterAttemptWarnings } else { Get-KitWarnings })
    foreach ($w in $list) { Write-Host $w }
    Clear-KitWarnings
}

# 방금 쓴 결과가 표준 출력에 받아들여졌는지 본다. .NET 의 Console 은 읽는 쪽이 끊긴 파이프에 써도 오류를 내지 않으므로
# 같은 핸들에 0바이트를 써 본다(끊겼으면 실패한다). 모르면 $false 로 보고 미해결 표시를 남긴다.
function Test-KitStdoutDelivered {
    try {
        [Console]::Out.Flush()
        if (-not ('KakaoKit.StdoutProbe' -as [type])) {
            Add-KitCompiledType -Stage 'SendCommand' -Definition @{ Namespace = 'KakaoKit'; Name = 'StdoutProbe'; MemberDefinition = @'
[DllImport("kernel32.dll", SetLastError = true)] public static extern System.IntPtr GetStdHandle(int which);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool WriteFile(System.IntPtr handle, byte[] buffer, int length, out int written, System.IntPtr overlapped);
'@ }
        }
        $written = 0
        return [bool][KakaoKit.StdoutProbe]::WriteFile([KakaoKit.StdoutProbe]::GetStdHandle(-11), (New-Object byte[] 1), 0, [ref]$written, [System.IntPtr]::Zero)
    }
    catch { return $false }
}

function ConvertFrom-SendResolveArgv {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $o = @{ Room = $null; Human = $false }
    $i = 0
    while ($i -lt $Argv.Count) {
        $a = [string]$Argv[$i]
        if ($a -ceq '--human' -and -not $o.Human) { $o.Human = $true; $i += 1; continue }
        if ($a -ceq '--room' -and $null -eq $o.Room -and ($i + 1 -lt $Argv.Count) -and -not ([string]$Argv[$i + 1]).StartsWith('--', [System.StringComparison]::Ordinal)) {
            $o.Room = [string]$Argv[$i + 1]; $i += 2; continue
        }
        throw (New-KitError -Key 'send.resolveArgInvalid' -ExitCode 1)
    }
    if ([string]::IsNullOrEmpty($o.Room)) { throw (New-KitError -Key 'send.resolveArgInvalid' -ExitCode 1) }
    return $o
}

# 실행 잠금 안에서 표시를 읽는다. 잠금을 못 잡으면(다른 보내기가 진행 중) 아무것도 읽지 않고 멈춘다.
function Get-SendRoomMarks([string]$RoomKey) {
    Enter-KitLock
    try { return @(@(Read-SendUnresolved) | Where-Object { $_.Room -ceq $RoomKey } | ForEach-Object { $_.Mark }) }
    finally { Exit-KitLock }
}

# kakao send resolve: 사람이 방을 직접 확인한 뒤 그 방의 미해결 표시를 지운다. 사람 전용이며 아무것도 보내지 않는다.
function Invoke-SendResolve {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    Clear-KitWarnings
    try {
        $o = ConvertFrom-SendResolveArgv -Argv $Argv
        Assert-HumanPath -Human:$o.Human
        Assert-SendDataDirFull
        $room = Find-Room -Config (Get-KitConfig) -Name $o.Room
        if (-not $room) { throw (New-KitError -Key 'room.notAllowed' -FormatArgs @($o.Room) -ExitCode 6) }
        $title = [string]$room.name
        $roomKey = Get-SendRoomKey -Room $title
        $seen = @(Get-SendRoomMarks $roomKey)
        if ($seen.Count -eq 0) { Write-Host (Get-Msg -Key 'send.resolve.none'); return 0 }
        Write-Host (Get-Msg -Key 'send.resolve.count' -FormatArgs @($title, $seen.Count))
        # 답을 기다리는 동안에는 잠금을 잡지 않는다(다른 방 보내기를 막지 않는다).
        $answer = ''
        try { $answer = [string](Read-Host (Get-Msg -Key 'send.resolve.question')) } catch { $answer = '' }
        if (-not (Test-KitTypedWord $answer '1', '2')) { Write-Host (Get-Msg -Key 'send.resolve.canceled'); return 7 }
        Enter-KitLock
        try {
            # 잠금을 다시 잡고 새로 읽는다. 질문할 때 본 표시와 정확히 같을 때만 지운다(그 사이 생긴 표시를 지우지 않게).
            $all = @(Read-SendUnresolved)
            $current = @($all | Where-Object { $_.Room -ceq $roomKey } | ForEach-Object { $_.Mark })
            if ((@($current | Sort-Object) -join ',') -cne (@($seen | Sort-Object) -join ',')) { Write-Host (Get-Msg -Key 'send.resolve.changed'); return 2 }
            Save-SendUnresolved -Entries @($all | Where-Object { $_.Room -cne $roomKey })
            $sent = if (Test-KitTypedWord $answer '1') { 'yes' } else { 'no' }
            Write-KitLog -Level 'info' -Command 'send' -Room '-' -Result ('resolve sent={0} count={1}' -f $sent, $current.Count)
        }
        finally { Exit-KitLock }
        Write-SendWarnings
        Write-Host (Get-Msg -Key 'send.resolve.done' -FormatArgs @($current.Count))
        return 0
    }
    catch [KakaoKitException] {
        Write-SendWarnings
        Write-Host $_.Exception.Message
        Write-KitNextHint -Key ([string]$_.Exception.Data['kitReason']) -Message $_.Exception.Message
        return [int]$_.Exception.ExitCode
    }
    catch {
        Write-SendWarnings
        Write-Host (Get-Msg -Key 'error.unexpected')
        Write-KitNextHint -Key 'error.unexpected'
        return 3
    }
}

# --json 결과의 data. stage 는 시도 번호를 저장하기 전(beforeAttempt)인지 뒤(attempt)인지다. 방 이름·본문은 담지 않는다.
function New-SendData([string]$Stage, [AllowNull()]$AttemptId, [AllowNull()]$Status) {
    return [ordered]@{ stage = $Stage; attemptId = $AttemptId; status = $Status }
}

# 시도 번호를 저장한 뒤의 멈춤에서는 같은 명령을 다시 치거나 기록 파일을 지우라고 말하면 안 된다(이미 보냈을 수 있다).
# 키별 허용 목록: 'raw' 는 원문 자체에 재시도·삭제 권고가 없어 그대로 허용하고, 그 외는 재시도·삭제 권고를 뺀 전용 문구를 보여 준다.
# 목록에 없거나 키가 비어 있으면 원문을 숨기고 고정 안내(send.afterAttempt)만 보여 준다.
$script:SendAfterAttemptCauseMap = @{
    'send.focusRequired'       = 'raw'
    'send.unknownResult'       = 'raw'
    'send.enterTooLate'        = 'raw'
    'error.unexpected'         = 'raw'
    'guard.keyNotAllowed'      = 'raw'
    'guard.noExpectedTitle'    = 'raw'
    'guard.processMismatch'    = 'raw'
    'guard.titleMismatch'      = 'raw'
    'guard.notForeground'      = 'raw'
    'guard.clickWaitTimeout'   = 'raw'
    'guard.clickRange'         = 'raw'
    'guard.clickCovered'       = 'raw'
    'guard.userInterference'   = 'raw'
    'guard.noBaseline'         = 'raw'
    'guard.keysHeld'           = 'raw'
    'guard.keyNotAllowedNative'= 'raw'
    'guard.cursorMoved'        = 'raw'
    'guard.sendFailed'         = 'raw'
    'guard.closeNotKakao'      = 'raw'
    'guard.closeFailed'        = 'raw'
    'room.mainNotFound'        = 'raw'
    'room.ambiguousWindows'    = 'raw'
    'room.searchNotOpened'     = 'raw'
    'room.openTimeout'         = '방 창이 시간 안에 열리지 않았습니다. 아무 창도 닫지 않았습니다.'
    'clip.notSta'              = '클립보드를 사용할 수 없는 실행 환경(비-STA)이라 작업을 진행하지 못했습니다.'
    'clip.setFailed'           = 'raw'
    'export.stopped'           = 'raw'
    'export.storeLinked'       = '보내기 전 확인용 내보내기 자리까지의 폴더에 연결(정션·심볼릭 링크)이 있어 멈췄습니다. 보낼 글은 입력하지 않았습니다. 그 연결을 직접 확인해 주세요.'
    'export.storeUnverified'   = '보내기 전 확인용 내보내기 자리까지의 폴더를 확인하지 못해 멈췄습니다. 보낼 글은 입력하지 않았습니다. 그 폴더를 직접 확인해 주세요.'
    'guard.userBusy'           = '키보드나 마우스를 쓰는 중이라 시작하지 못했습니다.'
    'send.stateUnusable'       = '보내기 간격·시도 기록을 읽거나 쓸 수 없어 보내지 않았습니다.'
    'send.storeLinked'         = 'raw'
    'send.storeUnverified'     = 'raw'
    'send.alreadyOpen'         = '이미 열려 있는 방이라 보내지 않았습니다. 아무것도 보내지 않았습니다.'
    'send.draftFound'          = '방 창의 입력란에 쓰다 만 글이 있어 보내지 않았습니다. 그 글 뒤에 덧붙어 잘못 전송될 수 있어서입니다. 아무것도 보내지 않았습니다.'
    'send.draftNotConfirmed'   = '입력란이 비어 있다는 확인을 받지 못해 보내지 않았습니다. 아무것도 보내지 않았습니다.'
    'send.noInputFocus'        = '방 창은 앞으로 가져왔지만 입력란에 키보드 포커스가 있다고 확인되지 않아 보내지 않았습니다. 아무것도 입력하지 않았습니다.'
    'send.baselineFailed'      = '보내기 전에 방의 대화 내용을 읽어 두지 못해 보내지 않았습니다. 보낸 뒤에 정말 보내졌는지 확인하려면 보내기 전 내용이 필요합니다. 아무것도 보내지 않았습니다.'
    'send.draftRecheck'        = '붙여넣기 직전에 입력란이 비어 있는지 다시 확인하지 못해 보내지 않았습니다. 아무것도 보내지 않았습니다.'
    'send.keyTooLate'          = '키를 보내기 전 준비가 25초를 넘겨 보내지 않았습니다(늦게 보내면 같은 글이 중복될 수 있어서). 아무것도 보내지 않았습니다.'
    'room.unknownScreen'       = '카카오톡 메인 창이 확인된 채팅 목록 화면이 아니어서 방을 열지 않았습니다. 지금은 채팅·오픈채팅 탭에서만 열 수 있습니다. 아무것도 입력하지 않았습니다.'
    'room.searchNotClosed'     = '이전 검색 화면이 닫히지 않아 방을 열지 않았습니다. 보낸 입력은 검색을 닫으려는 Esc 한 번뿐입니다.'
    'room.originUnclear'       = '방을 여는 중에 키트가 연 것인지 알 수 없는 카카오톡 창이 나타나 멈췄습니다. 어떤 창도 닫지 않았습니다.'
    'clip.nonText'             = '클립보드에 이미지나 파일이 들어 있어 작업하지 않았습니다.'
    'clip.busy'                = '클립보드를 다른 프로그램이 쓰고 있어 작업하지 못했습니다.'
    'guard.locked'             = '다른 키트 작업이 이미 실행 중입니다.'
    'room.notAllowed'          = '허용 목록에 없는 방이라 진행하지 않았습니다.'
    'error.configCorrupt'      = '설정 파일을 읽을 수 없어 작업을 진행하지 못했습니다.'
}

function Get-SendAfterAttemptLines {
    param(
        [AllowNull()][string]$Cause,
        [AllowNull()][AllowEmptyString()][string]$Key = ''
    )
    $lines = @()
    if (-not [string]::IsNullOrEmpty($Key) -and $script:SendAfterAttemptCauseMap.ContainsKey($Key)) {
        $mapped = [string]$script:SendAfterAttemptCauseMap[$Key]
        if ($mapped -ceq 'raw') {
            if (-not [string]::IsNullOrWhiteSpace($Cause)) { $lines += $Cause }
        }
        else {
            $lines += $mapped
        }
    }
    $lines += (Get-Msg -Key 'send.afterAttempt')
    return $lines
}
function Get-SendAfterAttemptNext {
    param([AllowNull()][AllowEmptyString()][string]$Key)
    $check = (Get-KitErrorInfo -Key 'send.unknownResult').Next
    $info = Get-KitErrorInfo -Key $Key
    if ($null -ne $info -and $info.Next -ceq $check) { return $check }
    return (Get-KitErrorInfo -Key 'send.unresolvedAttempt').Next
}
# 사람 화면: 위 문구와 "다음:" 한 줄만 낸다(공용 꼬리는 붙이지 않는다).
function Write-SendAfterAttempt {
    param([AllowNull()][string]$Cause, [AllowNull()][AllowEmptyString()][string]$Key)
    foreach ($line in @(Get-SendAfterAttemptLines -Cause $Cause -Key $Key)) { Write-Host $line }
    # 오류 코드 표가 불러와져 있을 때만 "다음:" 을 낸다(Write-KitNextHint 와 같은 규칙).
    if (-not (Get-Command -Name 'Get-KitErrorInfo' -CommandType Function -ErrorAction SilentlyContinue)) { return }
    $line = Get-Msg -Key 'error.next' -FormatArgs @(Convert-KitCallText -Text (Get-SendAfterAttemptNext -Key $Key))
    Write-Host $line
}

# 멈춤을 --json 으로 낸다.
function Write-SendJsonFailure($ErrorRecord, [int]$Exit) {
    $after = [bool]$ErrorRecord.Exception.Data['kitAfterAttempt']
    $data = if ($after) { New-SendData 'attempt' ([string]$ErrorRecord.Exception.Data['kitAttemptId']) $null } else { New-SendData 'beforeAttempt' $null $null }
    $safe = Get-KitSafeNotice -Exception $ErrorRecord.Exception
    $notes = @(if ($after) { Get-SendAfterAttemptWarnings } else { Get-KitWarnings })
    Clear-KitWarnings
    $p = @{ Key = $safe.Key; Json = $true; Message = $safe.Text; Exit = $Exit; Warnings = $notes; Data = $data }
    if ($after) {
        $p.AfterAttempt = $true
        $p.Message = @(Get-SendAfterAttemptLines -Cause $safe.Text -Key $safe.Key) -join ' '
        $p.Next = Get-SendAfterAttemptNext -Key $safe.Key
    }
    elseif ($safe.Key -ceq 'room.notAllowed') {
        $p.Next = '방 추가와 권한 변경은 사람만 직접 입력합니다: kakao rooms add <방> --type <open|self|normal> --human, 그 뒤 kakao rooms set <방> <권한> <on|off> --human'
    }
    return (Write-KitFailure @p)
}

# kakao send 를 실행하고 종료 코드를 돌려준다. -Provider 는 시험이 가짜를 넣는 자리이고, 없으면 실제 제공자를 쓴다.
function Invoke-SendCommand {
    param(
        [string[]]$Argv = @(),
        [AllowNull()][hashtable]$Provider,
        [switch]$Json
    )
    $ErrorActionPreference = 'Stop'
    if (-not $Json -and $Argv.Count -gt 0 -and [string]$Argv[0] -ceq 'resolve') {
        return (Invoke-SendResolve -Argv @($Argv | Select-Object -Skip 1))
    }
    Clear-KitWarnings
    $script:KitNoticeToStderr = [bool]$Json
    $locked = $false
    $o = $null
    try {
        $o = ConvertFrom-SendArgv -Argv $Argv
        $script:KitNonInteractive = [bool]$o.NonInteractive
        # 사람에게 묻는 문구(방 이름 포함)가 --json 출력에 섞이지 않게, 글을 읽기 전에 거절한다.
        if ($Json -and $o.Human) { throw (New-KitError -Key 'send.argInvalid' -ExitCode 1) }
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
        # --stdin 과 --json 실행은 기록에도 방 이름을 적지 않는다.
        if ($o.Stdin -or $Json) { $params.HideRoom = $true }
        $res = Send-KakaoMessage @params
        $isAfterStatus = ($res.Status -cne 'preview')
        if ($Json) {
            $notes = @(if ($isAfterStatus) { Get-SendAfterAttemptWarnings } else { Get-KitWarnings })
            Clear-KitWarnings
            switch ($res.Status) {
                'preview' { return (Write-InfoJson -Code 0 -Data (New-SendData 'beforeAttempt' $null 'preview') -Warnings $notes -Retry 'same') }
                'confirmed' {
                    $exit = Write-InfoJson -Code 0 -Data (New-SendData 'attempt' $res.AttemptId 'confirmed') -Warnings $notes
                    # 결과가 밖으로 나간 것이 확인될 때만 표시를 지운다(실행 잠금 안).
                    if (Test-KitStdoutDelivered) { Clear-SendUnresolvedAfterOutput -Mark $res.UnresolvedMark -AttemptId $res.AttemptId }
                    return $exit
                }
                default {
                    $data = New-SendData 'attempt' $res.AttemptId 'unknown'
                    $notice = $res.Message
                    # 참고 값이 있을 때만 필드와 문장을 덧붙인다(status·code·종료 코드·retry 는 그대로).
                    if ($res.UnconfirmedEvidence) {
                        $data.unconfirmedEvidence = $res.UnconfirmedEvidence
                        $notice += ' ' + (Get-Msg -Key 'send.oneMatchingSeen')
                    }
                    return (Write-InfoJson -Code 2 -Data $data -Notice $notice -Warnings $notes -Key 'send.unknownResult' -AfterAttempt)
                }
            }
        }
        Write-SendWarnings -AfterAttempt:$isAfterStatus
        switch ($res.Status) {
            'preview' { Write-Host (Get-Msg -Key 'send.preview' -FormatArgs @($res.Room)); return 0 }
            'confirmed' {
                Write-Host (Get-Msg -Key 'send.confirmed' -FormatArgs @($res.Room))
                if (Test-KitStdoutDelivered) { Clear-SendUnresolvedAfterOutput -Mark $res.UnresolvedMark -AttemptId $res.AttemptId }
                return 0
            }
            # 참고 값이 있는 불명: 안내문 뒤에 참고 한 줄을 더 보일 뿐 next 안내와 종료 코드는 아래 불명 갈래와 같다.
            { $res.UnconfirmedEvidence } {
                Write-Host $res.Message
                $line = Get-Msg -Key 'send.oneMatchingSeen'
                Write-Host $line
                Write-KitNextHint -Key 'send.unknownResult' -Message $res.Message
                return 2
            }
            default { Write-Host $res.Message; Write-KitNextHint -Key 'send.unknownResult' -Message $res.Message; return 2 }
        }
    }
    catch [KakaoKitException] {
        if ($Json) { return (Write-SendJsonFailure $_ ([int]$_.Exception.ExitCode)) }
        $after = [bool]$_.Exception.Data['kitAfterAttempt']
        Write-SendWarnings -AfterAttempt:$after
        if ($after) {
            $safe = Get-KitSafeNotice -Exception $_.Exception
            $cause = if ($o.Stdin) { $safe.Text } else { $_.Exception.Message }
            Write-SendAfterAttempt -Cause $cause -Key $safe.Key
            return [int]$_.Exception.ExitCode
        }
        if ($o.Stdin) {
            $reason = [string]$_.Exception.Data['kitReason']
            if ($reason -and $script:KitMessages.ContainsKey($reason)) { Write-Host (Get-Msg -Key $reason -FormatArgs @('비공개')) }
            elseif (-not $locked -and $_.Exception.ExitCode -eq 2) { Write-Host (Get-Msg -Key 'guard.locked'); Write-KitNextHint -Key 'guard.locked' }
            else { Write-Host (Get-Msg -Key 'error.unexpected'); Write-KitNextHint -Key 'error.unexpected' }
        }
        else { Write-Host $_.Exception.Message }
        $hintKey = [string]$_.Exception.Data['kitReason']; $hintMsg = if ($o.Stdin) { '' } else { $_.Exception.Message }; if ($hintKey -ceq 'send.draftUnknown') { Write-KitNextHint -Key $hintKey -Message $hintMsg -Next '.\kakao.cmd rooms list' } elseif ($hintKey -ceq 'room.notAllowed') { Write-KitNextHint -Key $hintKey -Message $hintMsg -Next '방 추가와 권한 변경은 사람만 직접 입력합니다: kakao rooms add <방> --type <open|self|normal> --human, 그 뒤 kakao rooms set <방> <권한> <on|off> --human' } else { Write-KitNextHint -Key $hintKey -Message $hintMsg }
        return [int]$_.Exception.ExitCode
    }
    catch {
        # 알 수 없는 오류: 원문(본문이 섞였을 수 있음)을 화면에 내지 않는다.
        if ($Json) { return (Write-SendJsonFailure $_ 3) }
        $after = [bool]$_.Exception.Data['kitAfterAttempt']
        Write-SendWarnings -AfterAttempt:$after
        if ($after) {
            Write-SendAfterAttempt -Cause (Get-Msg -Key 'error.unexpected') -Key 'error.unexpected'
            return 3
        }
        Write-Host (Get-Msg -Key 'error.unexpected')
        Write-KitNextHint -Key 'error.unexpected'
        return 3
    }
    finally {
        $script:KitNoticeToStderr = $false
        $script:KitNonInteractive = $false
        if ($locked) { Exit-KitLock }
    }
}
