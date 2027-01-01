# 방 열기. 허용 목록에 있는 방만 "검색으로만" 열고, 연 뒤 새 창의 제목이 방 이름과 글자 그대로 같을 때만 성공으로 본다.
# 하나라도 확인하지 못하면 계속하지 않는다(fail-closed). 방을 열면 읽음 처리가 되돌릴 수 없으므로, 보내기 직전의 하드 관문은 "열린 창 제목이 정확히 같은가"다.
# 2026-11-15 구조 기반으로 바꿨다: 화면 글자 읽기(OCR)와 고정 픽셀 위치를 더는 쓰지 않는다(다른 화면 배율·창 크기에서 못 쓰는 문제).
#   - 어떤 화면인지는 메인 창의 컨테이너 이름(구조)으로 읽는다(InputProbe.ps1 의 Get-KakaoMainScreen). 채팅 목록 화면에서만 연다.
#   - 검색이 열렸는지도 같은 방식으로 읽는다. 열린 것이 확인되지 않으면 Enter 를 보내지 않는다.
#   - 연 뒤에는 검색을 Esc 로 닫아 다음 사용을 막지 않게 한다(검색창에 글자가 남으면 다음 검색어가 덧붙어 열리지 않는다, 2026-11-15 T3).
#     Esc 는 메인 창 제목일 때만 가드가 보내고, 이 파일은 "검색이 열려 있다고 읽힐 때만" 보낸다(Close-KakaoMainSearch).
# 이 파일은 작업 전체를 감싸는 잠금(Enter-KitLock)을 잡지 않는다. 부르는 쪽(명령 계층)이 잡는다.
# 필요한 부품: Config(Test-RoomAllowed, Find-Room, Get-KitConfig), Log(Add-KitWarning), Guard, Win32, Clip, InputProbe(Get-KakaoMainScreen), Foreground(Wait-KakaoFrontBeforeKey).

$script:RoomMainTitle = '카카오톡'
# 검색은 돋보기 좌표를 누르지 않고 Ctrl+F 로 연다: 같은 좌표가 탭에 따라 다른 버튼(친구 탭=친구 추가, 채팅 탭=새 채팅)이라 S5 에서 사고가 났다(D-25).
# 방은 마우스 클릭 없이 연다: Enter 하나로 첫 결과가 열린다(2026-11-15 확인). 클릭 좌표는 쓰지 않는다.
$script:RoomResultRenderMs = 1200   # 붙여넣은 뒤 검색 결과가 그려질 때까지 기다리는 시간
$script:RoomSearchCloseMs = 600     # Esc 를 보낸 뒤 화면이 바뀌기를 기다리는 시간
$script:RoomPollCount = 40          # 방 창이 열리기를 기다리는 횟수
$script:RoomExportPollCount = 75    # export 만(-LongWindowWait): 75 x 200ms = 최대 15초
$script:RoomPollSleepMs = 200       # 40 x 200ms = 최대 8초

# 실제 부품 묶음. 시험은 이 묶음을 가짜로 바꿔 끼운다(Guard.ps1 의 제공자와 같은 방식).
function Get-DefaultRoomProvider {
    return @{
        Windows        = { Get-KakaoWindows }
        # 마지막으로 보낸 키(Enter) 뒤로 사람이 키보드·마우스에 손대지 않았는지 본다. 손댔거나 알 수 없으면 거짓: 그 뒤에 생긴 창은 누가 연 것인지 알 수 없다.
        InputUntouched = { try { Assert-NoUserInterference -Provider (Get-DefaultInputProvider); $true } catch { $false } }
        WaitIdle       = { Wait-UserIdle -Seconds 2 -TimeoutSeconds 10 }
        # 첫 키 직전의 맨 앞 확인(Wait-KakaoFrontBeforeKey): 창을 키 없이 올려 보고, 안 되면 사람이 한 번 클릭하기를 입력 0 으로 기다린다.
        Raise          = { param($hwnd, $title) Set-KakaoWindowFront -Hwnd ([long]$hwnd) -ExpectedTitle $title }
        WaitForeground = { param($hwnd) [void](Wait-KakaoForeground -Hwnd ([long]$hwnd)) }
        # 첫 결과를 여는 Enter 하나. 2026-11-15 에 실제로 확인했다: 클릭 없이 Enter 로 방 창이 열린다(200ms).
        # 키 하나도 가드를 거친다(대상 창·제목·맨 앞·사람 손 확인).
        PressEnter     = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Enter' -ExpectedTitle $title }
        # 검색을 Ctrl+F 로 연다(좌표 클릭 없음). 채팅 탭에서 검색이 열리는 것을 2026-11-15 에 구조 읽기로 확인했다(친구 탭처럼 채팅 목록으로 읽히지 않는 화면에서는 열지 않는다. 오픈채팅 탭은 채팅 탭과 화면 이름이 같아 구별하지 못한다).
        OpenSearch     = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Ctrl+F' -ExpectedTitle $title }
        PasteText      = { param($hwnd, $text, $title)
            # .GetNewClosure() 를 쓰지 않는다: 닫힌 블록은 전역 함수만 보여서, 라이브러리를 스크립트 안에서 불러온 실제 실행에서는 Send-KeyCombo 를 못 찾는다(S5 에서 확인).
            # 여기서는 $hwnd·$title 이 호출 스택으로 보이므로 닫지 않아도 된다.
            Use-TextClipboard -Text $text -Action { Send-KeyCombo -Hwnd $hwnd -Keys 'Ctrl+V' -ExpectedTitle $title } }
        # 메인 창 화면을 구조 이름으로 읽는다(읽기만, 배율·창 크기와 무관): 'chat-list' / 'chat-search' / 'other' / 'unknown'.
        MainScreen     = { param($hwnd) Get-KakaoMainScreen -Hwnd ([long]$hwnd) }
        # 검색 닫기: Esc 한 번. 가드가 메인 창 제목("카카오톡")일 때만 보낸다. 부르는 곳은 Close-KakaoMainSearch 하나뿐이고, 거기서 검색이 열려 있다고 읽힌 뒤에만 부른다.
        CloseSearch    = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Esc' -ExpectedTitle $title }
        CloseWindow    = { param($hwnd, $title, $preClose) if ($null -ne $preClose) { Close-KakaoWindow -Hwnd $hwnd -ExpectedTitle $title -PreClose $preClose } else { Close-KakaoWindow -Hwnd $hwnd -ExpectedTitle $title } }
        Sleep          = { param($ms) Start-Sleep -Milliseconds $ms }
        # 아래 둘은 검색 닫기 진단 기록용이다(KK-MAINHIDE). 읽기와 기록만 하고 키·클릭·창 조작은 없다. Log 가 없는 제공자는 아무것도 더 읽거나 쓰지 않는다.
        MainVisible    = { param($hwnd) Test-KakaoWindowShown -Hwnd ([long]$hwnd) }
        Log            = { param($line) Write-KitLog -Level 'info' -Command 'room' -Result $line }
    }
}

# 진단 기록용: 메인 창이 지금 보이는지 'yes' / 'no' / 'unknown'. 읽기에 실패하면 'unknown' 이고 부른 쪽의 흐름은 그대로다.
function Read-KitMainShown {
    param([long]$Main, [hashtable]$Provider)
    try {
        $answer = @(& $Provider.MainVisible $Main)
        if ($answer.Count -eq 1 -and $answer[0] -is [bool]) { if ($answer[0]) { return 'yes' } else { return 'no' } }
    }
    catch { }
    return 'unknown'
}

# 진단 기록 한 줄. 정해 둔 낱말과 멈춘 이유 코드만 쓴다(방 이름·창 제목·본문 없음). 무엇이 실패해도 던지지 않고 아무 값도 돌려주지 않는다.
# after=- 는 "Esc 를 시도하지 않아 다시 읽지 않았다"는 뜻이다.
function Write-KitSearchCloseLog {
    param([string]$At, [string]$Screen, [string]$Esc, [string]$After, [string]$Why, [string]$ShownBefore, [long]$Main, [hashtable]$Provider)
    try {
        $words = @('chat-list', 'chat-search', 'other', 'unknown')
        if ($Esc -cne 'none' -and -not $After) {
            try { $After = [string](& $Provider.MainScreen $Main) } catch { $After = 'unknown' }
        }
        if ($words -cnotcontains $Screen) { $Screen = 'unknown' }
        if ($Esc -ceq 'none') { $After = '-' } elseif ($words -cnotcontains $After) { $After = 'unknown' }
        $line = 'searchClose at={0} screen={1} esc={2} after={3} mainBefore={4} mainAfter={5}' -f $At, $Screen, $Esc, $After, $ShownBefore, (Read-KitMainShown -Main $Main -Provider $Provider)
        if ($Why) { $line += ' ' + $Why }
        [void](& $Provider.Log $line)
    }
    catch { }
}

# 진단 기록용(KK-MAINHIDE): 검색을 닫은 뒤에 메인 창이 숨으면 어느 구간인지 좁히려고, kakao export 가 두 시점에 같은 메인 창 핸들의 보임 속성을 한 번 더 읽어 남긴다.
# afterExport = 내보내기가 끝난 직후(성공이든 멈춤이든), 방 닫기 요청 전. afterRoomClose = 방 닫기 요청과 창이 사라졌는지 확인을 마친 뒤(실패해도).
# 읽기와 기록만 한다. 무엇이 실패해도 던지지 않고 아무 값도 돌려주지 않는다. Log 가 없는 제공자는 아무것도 읽거나 쓰지 않는다.
function Write-KitMainShownLog {
    param([string]$At, $Opened, [hashtable]$Provider)
    try {
        if (-not $Provider) { $Provider = Get-DefaultRoomProvider }
        if (-not $Provider.ContainsKey('Log')) { return }
        $main = [long]$Opened.MainHwnd
        if ($main -eq 0) { return }
        [void](& $Provider.Log ('mainShown at={0} main={1}' -f $At, (Read-KitMainShown -Main $main -Provider $Provider)))
    }
    catch { }
}

# 메인 창의 검색을 닫는다. 검색이 열려 있다고 읽힐 때만 Esc 를 한 번 보내고, 보낸 뒤 채팅 목록으로 돌아왔는지 읽어 돌려준다(참 = 닫힘 또는 원래 열려 있지 않음).
# 검색이 열려 있다고 읽히지 않으면 아무 키도 보내지 않는다: Esc 는 방 창을 닫기 때문에, 확인되지 않은 화면에는 절대 보내지 않는다.
function Close-KakaoMainSearch {
    # At 은 진단 기록에만 쓴다: start = 이전 작업이 남긴 검색을 닫을 때, end = 방 열기를 끝내며 닫을 때.
    param([Parameter(Mandatory)][long]$Main, [Parameter(Mandatory)][hashtable]$Provider, [ValidateSet('start', 'end')][string]$At = 'end')
    $ErrorActionPreference = 'Stop'
    # 창 보임은 화면 읽기보다 먼저 읽는다: "검색이 열려 있음 확인 -> Esc" 사이에는 아무것도 끼우지 않는다.
    $diag = $Provider.ContainsKey('Log')
    $shownBefore = 'unknown'
    if ($diag) { $shownBefore = Read-KitMainShown -Main $Main -Provider $Provider }
    $screen = ''; $after = ''; $esc = 'none'; $why = ''
    try {
        $screen = [string](& $Provider.MainScreen $Main)
        if ($screen -cne 'chat-search') { return ($screen -ceq 'chat-list') }
        try { & $Provider.CloseSearch $Main $script:RoomMainTitle }
        catch {
            # refused = 가드가 키를 보내기 전에 거절 / failed = 키가 나갔는지 알 수 없음. 오류는 그대로 다시 던진다.
            $esc = 'failed'
            try {
                $why = Get-KitStopReason $_.Exception
                if ($why -cmatch '\Areason=guard\.' -and $why -cnotmatch '\Areason=guard\.sendFailed') { $esc = 'refused' }
            }
            catch { }
            throw
        }
        $esc = 'sent'
        & $Provider.Sleep $script:RoomSearchCloseMs
        $after = [string](& $Provider.MainScreen $Main)
        return ($after -ceq 'chat-list')
    }
    finally {
        if ($diag) { Write-KitSearchCloseLog -At $At -Screen $screen -Esc $esc -After $after -Why $why -ShownBefore $shownBefore -Main $Main -Provider $Provider }
    }
}

# 창 목록을 읽어 방 창이 이미 있는지, 메인 창이 하나인지 본다(읽기만). 같은 이름의 창이 둘 이상이거나, 방 창이 없는데 메인 창이 하나가 아니면 던진다.
# 돌려주는 값: Existing(이미 열린 방 창, 키트가 연 것이 아님. 없으면 $null), Main(메인 창 번호), Hwnds(지금 있는 창 번호 전부).
function Read-KitRoomWindows {
    param([Parameter(Mandatory)][string]$Title, [Parameter(Mandatory)][hashtable]$Provider)
    $ErrorActionPreference = 'Stop'
    $windows = @(& $Provider.Windows)
    $same = @($windows | Where-Object { Test-SameRoomName $_.Title $Title })
    if ($same.Count -gt 1) { throw (New-KitError -Key 'room.ambiguousWindows' -FormatArgs @($Title) -ExitCode 2) }
    if ($same.Count -eq 1) {
        # 이미 열려 있는 창은 재사용한다. 키트가 연 것이 아니므로 닫지 않는다.
        $existing = [pscustomobject]@{ Hwnd = [long]$same[0].Hwnd; Title = $Title; OpenedByKit = $false }
        return [pscustomobject]@{ Existing = $existing; Main = [long]0; Hwnds = @() }
    }
    $mains = @($windows | Where-Object { Test-SameRoomName $_.Title $script:RoomMainTitle })
    if ($mains.Count -ne 1) { throw (New-KitError -Key 'room.mainNotFound' -ExitCode 3) }
    return [pscustomobject]@{ Existing = $null; Main = [long]$mains[0].Hwnd; Hwnds = @($windows | ForEach-Object { [long]$_.Hwnd }) }
}

# 방을 연다. 돌려주는 값: Hwnd, Title(설정에 저장된 방 이름), OpenedByKit(키트가 연 창이면 참). 키트가 연 창이면 MainHwnd(방을 연 메인 창 번호, 진단 기록용)도 있다.
function Open-KakaoRoom {
    param(
        [string]$Name,
        [string]$Caller = 'human',
        [string]$Action = 'read',
        [hashtable]$Provider,
        # 안쪽에서만 쓴다: 클릭을 기다린 뒤 처음부터 다시 읽는 두 번째 실행이다. 두 번째에도 맨 앞이 아니면 다시 기다리지 않고 멈춘다.
        [switch]$AfterFrontWait,
        # kakao export 만 켠다: Enter 뒤 방 창이 생기기를 더 오래(15초) 기다린다. 읽기만 하며 키·클릭·재시도는 늘지 않는다. open·send 는 켜지 않는다.
        [switch]$LongWindowWait
    )
    $ErrorActionPreference = 'Stop'
    # 허용 목록 확인이 먼저다. 통과하지 못하면 창 목록을 읽는 것을 포함해 아무 호출도 하지 않는다.
    if (-not (Test-RoomAllowed -Name $Name -Action $Action -Caller $Caller)) {
        throw (New-KitError -Key 'room.notAllowed' -FormatArgs @($Name) -ExitCode 6)
    }
    $room = Find-Room -Config (Get-KitConfig) -Name $Name
    if (-not $room) { throw (New-KitError -Key 'room.notAllowed' -FormatArgs @($Name) -ExitCode 6) }
    # 부르는 쪽이 넘긴 글자가 아니라 설정에 저장된 방 이름을 제목 확인에 쓴다.
    $title = [string]$room.name
    if (-not $Provider) { $Provider = Get-DefaultRoomProvider }

    $state = Read-KitRoomWindows -Title $title -Provider $Provider
    if ($null -ne $state.Existing) { return $state.Existing }
    $main = $state.Main
    $mainTitle = $script:RoomMainTitle

    # 첫 입력 전에 메인 창이 채팅 목록(또는 이전 작업이 남긴 검색) 화면인지 구조로 읽는다. 그 밖의 화면에서는 아무것도 입력하지 않는다.
    # (다른 탭에서 Ctrl+F 가 같은 검색창을 여는지는 확인하지 못했다. 확인된 화면에서만 연다.)
    $screen = [string](& $Provider.MainScreen $main)
    if ($screen -cne 'chat-list' -and $screen -cne 'chat-search') { throw (New-KitError -Key 'room.unknownScreen' -ExitCode 2) }
    & $Provider.WaitIdle
    # 첫 키 직전: 메인 창이 맨 앞이 아니면 키를 보내도 가드가 거절하므로(2026-12-05 E1 에서 4번 중 2번), 사람이 한 번 클릭하기를 입력 0 으로 기다린다.
    # 기다리는 동안 사람이 탭을 바꾸거나 창을 열었을 수 있으므로, 기다렸으면 허용·창 목록·메인 창·화면을 처음부터 다시 읽는다(두 번째 실행). 다시 읽기 전에는 키가 하나도 나가지 않는다.
    if (Wait-KakaoFrontBeforeKey -Hwnd $main -Title $mainTitle -Provider $Provider -NoWait:$AfterFrontWait -Site 'room-main') {
        return (Open-KakaoRoom -Name $Name -Caller $Caller -Action $Action -Provider $Provider -AfterFrontWait -LongWindowWait:$LongWindowWait)
    }
    # 손 뗄 때까지 기다리고 창을 올리는 사이에 사람이 창을 열었을 수 있다. 첫 키 전에 창 목록을 다시 읽어, 그 사이에 생긴 창은 키트가 연 창으로 치지 않는다(방 창이면 그대로 돌려주고 닫지 않는다).
    $state = Read-KitRoomWindows -Title $title -Provider $Provider
    if ($null -ne $state.Existing) { return $state.Existing }
    if ($state.Main -ne $main) { throw (New-KitError -Key 'room.mainNotFound' -ExitCode 3) }
    $beforeHwnds = @($state.Hwnds)
    # 위의 첫 화면 읽기는 손 뗄 때까지 기다리고 창을 올리는 사이(최대 10초)에 낡을 수 있다(사람이 다른 탭을 누르면 채팅 목록이 아닌 화면에 Ctrl+F 가 나간다).
    # 그래서 첫 키 직전에 한 번 더 읽고, 이 값으로 결정한다. 위의 첫 읽기는 아무것도 하기 전에 빨리 멈추기 위해 남겨 둔다.
    $screen = [string](& $Provider.MainScreen $main)
    if ($screen -cne 'chat-list' -and $screen -cne 'chat-search') { throw (New-KitError -Key 'room.unknownScreen' -ExitCode 2) }
    if ($screen -ceq 'chat-search') {
        # 이전 작업이 남긴 검색 화면: 검색창에 글자가 남아 있어 새 검색어가 덧붙으므로, 먼저 닫는다. 닫히지 않으면 더 입력하지 않는다.
        if (-not (Close-KakaoMainSearch -Main $main -Provider $Provider -At 'start')) { throw (New-KitError -Key 'room.searchNotClosed' -ExitCode 2) }
    }

    try {
        & $Provider.OpenSearch $main $mainTitle
        # 전체 선택(Ctrl+A)은 하지 않는다: 카카오톡 메인 창에서 Ctrl+A 는 "친구 추가" 창을 연다(2026-11-12 확인). 검색창은 위에서 이미 닫아 비웠다.
        & $Provider.PasteText $main $title $mainTitle
        & $Provider.Sleep $script:RoomResultRenderMs
        # Enter 직전의 관문: 검색이 열린 것이 구조로 읽히지 않으면 Enter 를 보내지 않는다.
        if ([string](& $Provider.MainScreen $main) -cne 'chat-search') { throw (New-KitError -Key 'room.searchNotOpened' -ExitCode 2) }
        # Enter 직전에 창 목록을 한 번 더 대조한다. 키를 보내는 사이에 방 이름의 창이나 제목 있는 새 창이 생겼으면 누가 연 것인지 알 수 없으므로 Enter 를 보내지 않고, 닫지도 않는다.
        $now = @(& $Provider.Windows)
        $appeared = @($now | Where-Object { (Test-SameRoomName $_.Title $title) -or ($beforeHwnds -notcontains [long]$_.Hwnd -and -not [string]::IsNullOrEmpty([string]$_.Title)) })
        if ($appeared.Count -gt 0) { throw (New-KitError -Key 'room.originUnclear' -FormatArgs @($title) -ExitCode 2) }
        # Enter 전에 생긴 제목 없는 창은 Enter 가 만든 것이 아니므로, 뒤의 확인에서 새 창으로 세지 않는다.
        $beforeHwnds = @($beforeHwnds) + @($now | ForEach-Object { [long]$_.Hwnd })
        & $Provider.PressEnter $main $mainTitle

        # 방 창은 1~3초 늦게 생긴다. 새로 생긴 창만 본다. 제목이 아직 없는 새 창은 만드는 중일 수 있으므로 기다리고 닫지 않는다.
        $new = @(); $hit = @(); $others = @()
        $polls = if ($LongWindowWait) { $script:RoomExportPollCount } else { $script:RoomPollCount }
        for ($i = 0; $i -lt $polls; $i++) {
            & $Provider.Sleep $script:RoomPollSleepMs
            $new = @(@(& $Provider.Windows) | Where-Object { $beforeHwnds -notcontains [long]$_.Hwnd })
            $hit = @($new | Where-Object { Test-SameRoomName $_.Title $title })
            $others = @($new | Where-Object { -not [string]::IsNullOrEmpty([string]$_.Title) -and -not (Test-SameRoomName $_.Title $title) })
            if ($hit.Count -gt 0 -or $others.Count -gt 0) { break }
        }
        if (($hit.Count + $others.Count) -gt 0) {
            # 새 창이 키트의 Enter 로 생겼다고 말할 수 있을 때만 이어 간다: Enter 뒤에 사람이 손대지 않았고(진짜 불리언 $true 하나), 제목이 다른 새 창이 하나도 없어야 한다.
            # 제목이 다른 창은 사람이 열었거나 다른 방일 수 있어 키트가 열었다고 확인할 수 없다(방 창보다 먼저 나타날 수도 있다). 아니면 어느 창도 닫지 않고, 키트가 연 창으로 치지도 않는다.
            $answer = @(& $Provider.InputUntouched)
            $untouched = ($answer.Count -eq 1 -and $answer[0] -is [bool] -and $answer[0] -eq $true)
            if (-not $untouched -or $others.Count -gt 0) {
                throw (New-KitError -Key 'room.originUnclear' -FormatArgs @($title) -ExitCode 2)
            }
        }
        if ($hit.Count -gt 1) { throw (New-KitError -Key 'room.ambiguousWindows' -FormatArgs @($title) -ExitCode 2) }
        if ($hit.Count -eq 0) {
            $timeout = New-KitError -Key 'room.openTimeout' -FormatArgs @($title) -ExitCode 3
            # 기록(kakao.log)용 단서. 이미 가진 값만 붙인다(카카오톡을 새로 읽지 않는다). Get-KitStopReason 이 정해 둔 값만 통과시킨다.
            # 화면: 첫 키 직전에 읽은 화면 / 제목 없는 새 창 수(이름 있는 새 창은 위에서 걸렸다) / 맨 앞 클릭을 기다린 뒤였는지.
            $timeout.Data['kitRoomScreen'] = $screen
            $timeout.Data['kitRoomUntitled'] = [string]$new.Count
            $timeout.Data['kitRoomFrontWait'] = if ($AfterFrontWait) { 'yes' } else { 'no' }
            throw $timeout
        }
        return [pscustomobject]@{ Hwnd = [long]$hit[0].Hwnd; Title = $title; OpenedByKit = $true; MainHwnd = [long]$main }
    }
    finally {
        # 성공하든 멈추든 메인 창의 검색을 닫아 다음 사용을 막지 않는다. 여기서 실패해도 원래의 결과(성공 또는 멈춘 이유)를 바꾸지 않고 경고만 남긴다.
        $closed = $false
        try { $closed = [bool](Close-KakaoMainSearch -Main $main -Provider $Provider) } catch { $closed = $false }
        if (-not $closed) { [void](Add-KitWarning -Warning (Get-Msg -Key 'room.searchLeftOpen') -Key 'room.searchLeftOpen') }
    }
}

# 키트가 연 창만 닫는다(닫기 요청 하나만 보낸다). 원래 열려 있던 창은 닫지 않고 거짓을 돌려준다.
function Close-KitOpenedWindow {
    param([Parameter(Mandatory)]$Opened, [hashtable]$Provider, [scriptblock]$PreClose)
    $ErrorActionPreference = 'Stop'
    if (-not $Opened.OpenedByKit) { return $false }
    if (-not $Provider) { $Provider = Get-DefaultRoomProvider }
    # PreClose 는 방 재순환만 준다(닫기 요청 바로 앞 최종 확인). 주지 않으면 예전 그대로 인자 두 개로 부른다.
    if ($PSBoundParameters.ContainsKey('PreClose')) { & $Provider.CloseWindow ([long]$Opened.Hwnd) ([string]$Opened.Title) $PreClose }
    else { & $Provider.CloseWindow ([long]$Opened.Hwnd) ([string]$Opened.Title) }
    return $true
}
