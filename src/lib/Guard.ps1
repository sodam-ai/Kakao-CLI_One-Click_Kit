# 입력 가드. 카카오톡에 키·마우스를 보내는 길은 이 파일의 함수뿐이고, 모두 입력 직전에 대상 창을 확인한다.
# 하나라도 틀리면 입력을 한 번도 보내지 않고 KakaoGuardException(종료 코드 2)을 던진다.
#
# 규칙: 안전 정지를 throw 로 하는 모든 함수는 첫 줄에 `$ErrorActionPreference = 'Stop'` 을 둔다.
#       호출하는 쪽이 -ErrorAction SilentlyContinue 를 쓰거나 그런 설정을 물려줘도 throw 가 무시되어 입력이 나가는 일이 없게 하기 위해서다.
#       (tests/Bootstrap.Tests.ps1 이 소스를 구문 분석해 이 규칙을 강제한다)

# 허용하는 키는 이 여섯 개뿐이다. 표에 없는 키는 거부된다. (C# 쪽에도 같은 표가 한 번 더 있다)
# Esc 는 카카오톡에서 채팅(방) 창을 닫으므로 오래 금지였다. 2026-11-15 에 사용자가 "메인 창에서 검색을 닫는 용도"로만 허용했다:
# 대상 창 제목이 정확히 "카카오톡"(메인 창)일 때만 보낸다. 다른 제목이면 창을 건드리기 전에 거절한다(PowerShell 쪽 Send-KeyCombo 와 C# 쪽 SendCombo 양쪽).
# 메인 창에서 검색이 열려 있는지는 부르는 쪽(Room.ps1)이 구조로 읽어 확인한 뒤에만 보낸다.
# Ctrl+A 도 표에 없다: 카카오톡 메인 창에서 Ctrl+A 는 "전체 선택"이 아니라 "친구 추가" 창을 여는 단축키다(2026-11-12 화면의 툴팁으로 확인, D-25).
# Ctrl+F(검색 열기)는 2026-11-12 에 사용자가 승인해 추가했다: 좌표 클릭은 탭마다 같은 자리가 다른 버튼이라 사고가 났다(D-25).
$script:AllowedKeyCodes = @{
    'Ctrl+S' = @(0x11, 0x53)
    'Ctrl+V' = @(0x11, 0x56)
    'Ctrl+C' = @(0x11, 0x43)
    'Ctrl+F' = @(0x11, 0x46)
    'Enter'  = @(0x0D)
    'Esc'    = @(0x1B)
}
# Esc 를 보낼 수 있는 대상 창 제목(메인 창). 이 값과 정확히 같지 않으면 Esc 는 거절된다.
$script:EscOnlyForTitle = '카카오톡'

# C# 입력 함수가 돌려주는 결과 코드를 한글 메시지 키로 옮긴다.
$script:GuardStatusKeys = @{
    1  = 'guard.processMismatch'
    2  = 'guard.titleMismatch'
    3  = 'guard.notForeground'
    4  = 'guard.userInterference'
    5  = 'guard.keysHeld'
    6  = 'guard.keyNotAllowedNative'
    7  = 'guard.clickCovered'
    8  = 'guard.cursorMoved'
    9  = 'guard.sendFailed'
    10 = 'guard.sendFailed'
}

$script:KitInputBaseline = $null
# 이번 실행에서 키가 나갔는지(export 의 멈춤 안내가 읽는다): none = 안 보냄, maybe = 보내던 중이라 모름, sent = 보냄.
$script:KitKeyState = 'none'
$script:KitLockMutex = $null
# 대상 창을 앞으로 올리는 시도 횟수(입력 직전). 한 번도 안 올라오면 입력 0 으로 멈춘다.
$script:ForegroundRaiseTries = 3

function New-GuardError {
    param([Parameter(Mandatory)][string]$Key, [object[]]$FormatArgs = @())
    $e = New-Object KakaoGuardException -ArgumentList @(Get-Msg -Key $Key -FormatArgs $FormatArgs)
    # New-KitError 와 같이 문구 키를 남긴다: 기록의 reason= 과 AI 표준 입력 보내기의 안내가 원인별로 나뉜다(키에는 본문·방 이름이 없다).
    $e.Data['kitReason'] = $Key
    return $e
}

function New-GuardStatusError {
    param([Parameter(Mandatory)][int]$Status, [string]$ExpectedTitle)
    $key = $script:GuardStatusKeys[$Status]
    if (-not $key) { $key = 'guard.sendFailed' }
    return (New-GuardError -Key $key -FormatArgs @($ExpectedTitle))
}

# 표에서 정확히(대소문자·공백 포함) 같은 키만 찾는다. PowerShell 해시테이블은 대소문자를 가리지 않으므로 직접 비교한다.
function Get-AllowedKeyCodes {
    param([string]$Keys)
    $ErrorActionPreference = 'Stop'
    foreach ($name in $script:AllowedKeyCodes.Keys) {
        if ([string]::Equals($name, $Keys, [System.StringComparison]::Ordinal)) { return $script:AllowedKeyCodes[$name] }
    }
    throw (New-GuardError -Key 'guard.keyNotAllowed' -FormatArgs @($Keys))
}

function Assert-InputTarget {
    param(
        [Parameter(Mandatory)][long]$Hwnd,
        [string]$ExpectedTitle,
        [hashtable]$Provider
    )
    $ErrorActionPreference = 'Stop'
    if ([string]::IsNullOrEmpty($ExpectedTitle)) { throw (New-GuardError -Key 'guard.noExpectedTitle') }
    if (-not $Provider) { $Provider = Get-DefaultInputProvider }
    if ((& $Provider.ProcessName $Hwnd) -ine 'KakaoTalk') { throw (New-GuardError -Key 'guard.processMismatch') }
    if (-not [string]::Equals([string](& $Provider.Title $Hwnd), $ExpectedTitle, [System.StringComparison]::Ordinal)) {
        throw (New-GuardError -Key 'guard.titleMismatch' -FormatArgs @($ExpectedTitle))
    }
    if ([long](& $Provider.Foreground) -ne $Hwnd) { throw (New-GuardError -Key 'guard.notForeground') }
}

function Reset-InputBaseline { $script:KitInputBaseline = $null }

# 키트가 마지막으로 입력한 직후의 "마지막 입력 시각"을 기억해 둔다. 다음 입력 때 값이 바뀌었으면 사람이 손 댄 것이다.
function Set-InputBaseline {
    param([Parameter(Mandatory)][hashtable]$Provider)
    & $Provider.Sleep 30
    $script:KitInputBaseline = [long](& $Provider.LastInputTick)
}

# 기준 시각이 없으면 사람 손 감지가 꺼진 채로 입력하게 되므로 입력을 거부한다. (작업 시작 때 Wait-UserIdle 로 기준을 잡는다)
function Assert-NoUserInterference {
    param([Parameter(Mandatory)][hashtable]$Provider)
    $ErrorActionPreference = 'Stop'
    if ($null -eq $script:KitInputBaseline) { throw (New-GuardError -Key 'guard.noBaseline') }
    if ([long](& $Provider.LastInputTick) -ne $script:KitInputBaseline) { throw (New-GuardError -Key 'guard.userInterference') }
}

# 작업을 시작하기 전에 사람이 키보드·마우스에서 손을 뗄 때까지 잠깐 기다리고 기준 시각을 잡는다. 끝내 안 떼면 시작하지 않는다.
# 사람에게 질문(확인 Y/N 등)한 뒤에는 입력 기준이 어긋나므로 다시 호출해야 한다.
function Wait-UserIdle {
    param([int]$Seconds = 2, [int]$TimeoutSeconds = 5, [hashtable]$Provider)
    $ErrorActionPreference = 'Stop'
    if (-not $Provider) { $Provider = Get-DefaultInputProvider }
    $needMs = $Seconds * 1000
    $polls = [Math]::Max(1, [int]($TimeoutSeconds * 1000 / 200))
    for ($i = 0; $i -le $polls; $i++) {
        if ([long](& $Provider.IdleMs) -ge $needMs) {
            Set-InputBaseline -Provider $Provider
            return
        }
        & $Provider.Sleep 200
    }
    throw (New-GuardError -Key 'guard.userBusy')
}

function Send-KeyCombo {
    param(
        [Parameter(Mandatory)][long]$Hwnd,
        [string]$Keys,
        [string]$ExpectedTitle,
        [hashtable]$Provider,
        # 선택: 모든 확인을 통과한 뒤 키를 보내는 호출 바로 앞에서 부른다. 던지면 키는 하나도 안 나간다(막는 일만 할 수 있고 확인을 건너뛰게 하지는 못한다).
        [scriptblock]$FinalCheck
    )
    $ErrorActionPreference = 'Stop'
    $codes = Get-AllowedKeyCodes -Keys $Keys
    # Esc 는 메인 창 제목일 때만. 다르면 창을 올리기도 전에(아무것도 건드리지 않고) 거절한다.
    if ([string]::Equals($Keys, 'Esc', [System.StringComparison]::Ordinal) -and -not [string]::Equals($ExpectedTitle, $script:EscOnlyForTitle, [System.StringComparison]::Ordinal)) {
        throw (New-GuardError -Key 'guard.keyNotAllowed' -FormatArgs @($Keys))
    }
    if (-not $Provider) { $Provider = Get-DefaultInputProvider }
    Assert-NoUserInterference -Provider $Provider
    # 터미널이 포커스를 자주 되가져가므로 입력 직전마다 다시 앞으로 가져오고, 가져왔는지 확인한다.
    # 한 번에 안 올라오면 최대 3번까지 다시 올린다(2026-11-14 시험에서 같은 조건인데 앞 3번만 멈췄고 원인은 못 찾았다).
    # 다시 올리기 전마다 사람이 손댔는지 본다: 손댔으면 창을 다시 빼앗지 않고 멈춘다. 마지막 확인(Assert-InputTarget)은 그대로다.
    for ($try = 1; $try -le $script:ForegroundRaiseTries; $try++) {
        & $Provider.SetForeground $Hwnd
        & $Provider.Sleep 80
        if ([long](& $Provider.Foreground) -eq $Hwnd) { break }
        Assert-NoUserInterference -Provider $Provider
    }
    Assert-InputTarget -Hwnd $Hwnd -ExpectedTitle $ExpectedTitle -Provider $Provider
    Assert-NoUserInterference -Provider $Provider
    if ($null -ne $FinalCheck) { [void](& $FinalCheck) }
    # 마지막 확인과 입력은 C# 한 번의 호출 안에서 이어서 한다(그 사이에 끼어들 틈이 없다).
    $keyStateBefore = $script:KitKeyState
    if ($script:KitKeyState -cne 'sent') { $script:KitKeyState = 'maybe' }   # 부르는 도중에 터지면 나갔는지 알 수 없다
    $status = [int](& $Provider.SendCombo $Hwnd $ExpectedTitle ([byte[]]$codes) $script:KitInputBaseline)
    if ($status -eq 0) { $script:KitKeyState = 'sent' }
    elseif ($status -ge 1 -and $status -le 6) { $script:KitKeyState = $keyStateBefore }   # 확인에서 거절: 이번 키는 안 나갔다
    if ($status -ne 0) { throw (New-GuardStatusError -Status $status -ExpectedTitle $ExpectedTitle) }
    Set-InputBaseline -Provider $Provider
}

# 키도 클릭도 없이 창만 맨 앞으로 올린다(입력란 포커스 확인 전에 쓴다). 맨 앞이 되면 $true, 3번 올려도 안 되면 $false(오류 아님).
# 올리기 전에 프로세스·제목이 맞는지 보고(다르면 올리지 않고 멈춤), 다시 올리기 전마다 사람이 손댔는지 본다(손댔으면 창을 다시 빼앗지 않고 멈춤).
function Set-KakaoWindowFront {
    param(
        [Parameter(Mandatory)][long]$Hwnd,
        [string]$ExpectedTitle,
        [hashtable]$Provider
    )
    $ErrorActionPreference = 'Stop'
    if ([string]::IsNullOrEmpty($ExpectedTitle)) { throw (New-GuardError -Key 'guard.noExpectedTitle') }
    if (-not $Provider) { $Provider = Get-DefaultInputProvider }
    Assert-NoUserInterference -Provider $Provider
    if ((& $Provider.ProcessName $Hwnd) -ine 'KakaoTalk') { throw (New-GuardError -Key 'guard.processMismatch') }
    if (-not [string]::Equals([string](& $Provider.Title $Hwnd), $ExpectedTitle, [System.StringComparison]::Ordinal)) {
        throw (New-GuardError -Key 'guard.titleMismatch' -FormatArgs @($ExpectedTitle))
    }
    for ($try = 1; $try -le $script:ForegroundRaiseTries; $try++) {
        & $Provider.SetForeground $Hwnd
        & $Provider.Sleep 80
        if ([long](& $Provider.Foreground) -eq $Hwnd) { return $true }
        Assert-NoUserInterference -Provider $Provider
    }
    return $false
}

# 창 크기에 비례한 위치(0~1)를 왼쪽 버튼으로 클릭한다. 그 자리의 맨 위 창이 대상 창이 아니면 아무것도 하지 않는다.
function Invoke-RelClick {
    param(
        [Parameter(Mandatory)][long]$Hwnd,
        [Parameter(Mandatory)][double]$RelX,
        [Parameter(Mandatory)][double]$RelY,
        [switch]$Double,
        [string]$ExpectedTitle,
        [hashtable]$Provider
    )
    $ErrorActionPreference = 'Stop'
    if ([double]::IsNaN($RelX) -or [double]::IsNaN($RelY) -or $RelX -lt 0 -or $RelX -gt 1 -or $RelY -lt 0 -or $RelY -gt 1) {
        throw (New-GuardError -Key 'guard.clickRange')
    }
    if (-not $Provider) { $Provider = Get-DefaultInputProvider }
    Assert-NoUserInterference -Provider $Provider
    & $Provider.SetForeground $Hwnd
    & $Provider.Sleep 80
    Assert-InputTarget -Hwnd $Hwnd -ExpectedTitle $ExpectedTitle -Provider $Provider
    $r = & $Provider.Rect $Hwnd
    $x = [int][Math]::Round($r.Left + $RelX * ($r.Right - $r.Left))
    $y = [int][Math]::Round($r.Top + $RelY * ($r.Bottom - $r.Top))
    if ([long](& $Provider.RootAtPoint $x $y) -ne $Hwnd) { throw (New-GuardError -Key 'guard.clickCovered') }
    Assert-NoUserInterference -Provider $Provider
    $clicks = 1
    if ($Double) { $clicks = 2 }
    # 커서 이동, 위치·가림·맨 앞·사람 손 재확인, 클릭은 C# 한 번의 호출 안에서 이어서 한다.
    $status = [int](& $Provider.ClickAt $Hwnd $ExpectedTitle $x $y $clicks $script:KitInputBaseline)
    if ($status -ne 0) { throw (New-GuardStatusError -Status $status -ExpectedTitle $ExpectedTitle) }
    Set-InputBaseline -Provider $Provider
}

# 창 닫기 요청(WM_CLOSE)만 보낸다. 카카오톡 창이 아니거나 제목이 지정과 다르면 닫지 않는다. 키를 누르지 않는다.
function Close-KakaoWindow {
    param([Parameter(Mandatory)][long]$Hwnd, [string]$ExpectedTitle, [hashtable]$Provider, [scriptblock]$PreClose)
    $ErrorActionPreference = 'Stop'
    if (-not $Provider) { $Provider = Get-DefaultInputProvider }
    if ((& $Provider.ProcessName $Hwnd) -ine 'KakaoTalk') { throw (New-GuardError -Key 'guard.closeNotKakao') }
    if ($PSBoundParameters.ContainsKey('ExpectedTitle') -and -not [string]::Equals([string](& $Provider.Title $Hwnd), $ExpectedTitle, [System.StringComparison]::Ordinal)) {
        throw (New-GuardError -Key 'guard.titleMismatch' -FormatArgs @($ExpectedTitle))
    }
    # 방 재순환 전용 최종 확인: 위의 이름·제목 조회가 끝난 "바로 뒤", 닫기 요청 바로 앞에서 부르는 쪽이 다시 확인한다(그 사이 사람 손·맨 앞 창·프로세스가 바뀌었을 수 있다).
    # 진짜 true 하나일 때만 이어 가고, 아니면 닫기 요청을 보내지 않고 멈춘다. 이 인자를 주지 않는 일반 경로는 그대로다.
    if ($PSBoundParameters.ContainsKey('PreClose')) {
        $go = $null
        try { $go = @(& $PreClose) } catch { $go = $null }
        if ($null -eq $go -or $go.Count -ne 1 -or $go[0] -isnot [bool] -or $go[0] -ne $true) { throw (New-GuardError -Key 'guard.closeFailed') }
    }
    # 실제 PostClose 는 요청이 창 대기열에 들어갔는지(true/false)를 돌려준다. 분명한 false 면 요청이 가지 않은 것이다: 성공으로 넘기지 않고 멈춘다(호출한 쪽이 다시 닫지 않는다).
    $posted = @(& $Provider.PostClose $Hwnd)
    if ($posted.Count -ge 1 -and $posted[0] -is [bool] -and $posted[0] -eq $false) { throw (New-GuardError -Key 'guard.closeFailed') }
}

# 키트 작업은 한 번에 하나만. 같은 프로세스의 두 번째 호출과 다른 프로세스 모두 거부한다.
# 이름은 환경과 상관없이 고정이다(환경변수로 바꿔 우회하지 못하게). 시험만 -Name 으로 따로 지정한다.
function Enter-KitLock {
    param([string]$Name = 'Local\KakaoKit.InputLock')
    $ErrorActionPreference = 'Stop'
    if ($null -ne $script:KitLockMutex) { throw (New-GuardError -Key 'guard.locked') }
    $mutex = New-Object System.Threading.Mutex($false, $Name)
    $acquired = $false
    try { $acquired = $mutex.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $acquired = $true }
    if (-not $acquired) {
        $mutex.Dispose()
        throw (New-GuardError -Key 'guard.locked')
    }
    $script:KitLockMutex = $mutex
}

function Exit-KitLock {
    if ($null -ne $script:KitLockMutex) {
        try { $script:KitLockMutex.ReleaseMutex() } catch { }
        $script:KitLockMutex.Dispose()
        $script:KitLockMutex = $null
    }
    Reset-InputBaseline
}

# 비대화 모드에서만: 창을 키 없이 올렸는데 맨 앞이 아니면 짧게 쉬고 다시 올려 본다(최대 2번). 새로 생긴 방 창·저장 창이 닫힌 뒤의 창은 활성화가 0.25초보다 늦을 수 있다.
$script:ForegroundRecheckMax = 2
$script:ForegroundRecheckSleepMs = 450
# 마지막 올리기 결과(지점·시도 횟수와, 작은 창을 기다렸다면 그 창의 종류·크기·소유 관계 등). 비대화 정지 오류의 Data 에만 쓴다(방 이름·제목·본문은 담지 않는다).
$script:KitFocusTrace = $null
# 정지 오류 Data 로 옮겨 기록(kakao.log)에 남는 항목 이름. 제목·방 이름·본문은 여기에 없다.
$script:KitFocusDataKeys = @('kitFocusSite', 'kitFocusTries', 'kitFocusFront', 'kitPopupClass', 'kitPopupSize', 'kitPopupOwner', 'kitRoomEnabled', 'kitPopupMs', 'kitPopupRaised', 'kitPopupEnd')
# 맨 앞을 잡은 "제목 없는 작은 카카오톡 창"을 입력 0 으로 기다리는 한도와 간격(비대화 모드, 올리기 3라운드가 실패한 뒤에만).
$script:PopupWaitMaxMs = 30000
$script:PopupWaitPollMs = 250
$script:PopupMaxWidth = 600
$script:PopupMaxHeight = 600

# 창을 키 없이 올린다(Raise). 비대화 모드에서만, 맨 앞이 안 되면 400~500ms 쉬고 다시 올려 본다(최대 2번 더). 대화형은 한 번만 올리고 기존대로 사람의 클릭을 기다린다.
# Raise(Set-KakaoWindowFront)는 부를 때마다 사람 손 감지부터 하고 손댔으면 던진다(여기서 삼키지 않는다). 결과는 진짜 불리언 $true 하나일 때만 "맨 앞"이다.
# 이 함수는 키·클릭을 보내지 않고, 맨 앞 2초 연속 확인·유휴·키 직전 가드를 건드리지 않는다. 돌려주는 값: 맨 앞이면 $true, 아니면 $false(지점·시도 횟수를 기록해 둔다).
function Invoke-KitRaiseWithRecheck {
    param([long]$Hwnd, [string]$Title, [hashtable]$Provider, [string]$Site)
    $ErrorActionPreference = 'Stop'
    $script:KitFocusTrace = $null
    $popup = $null
    $tries = 1
    $raised = @(& $Provider.Raise $Hwnd $Title)
    if ($raised.Count -eq 1 -and $raised[0] -is [bool] -and $raised[0] -eq $true) { return $true }
    if (((Get-Command Test-KitNonInteractive -ErrorAction SilentlyContinue) -and (Test-KitNonInteractive)) -and $Provider.ContainsKey('Sleep')) {
        for ($i = 1; $i -le $script:ForegroundRecheckMax; $i++) {
            & $Provider.Sleep $script:ForegroundRecheckSleepMs
            $tries++
            $raised = @(& $Provider.Raise $Hwnd $Title)
            if ($raised.Count -eq 1 -and $raised[0] -is [bool] -and $raised[0] -eq $true) { return $true }
        }
        # 3라운드가 실패했고 맨 앞이 "제목 없는 작은 카카오톡 창"이면 그 창이 사라지기를 잠깐 입력 0 으로 기다린다(Wait-KitTransientPopup). 제공자에 읽기 장치가 없으면 이 단계는 없다.
        if ($Provider.ContainsKey('FrontInfo') -and $Provider.ContainsKey('NowMs') -and $Provider.ContainsKey('RoomPid') -and $Provider.ContainsKey('MainHwnd')) {
            $popup = Wait-KitTransientPopup -Hwnd $Hwnd -Title $Title -Provider $Provider
            if ($popup.Ok) { return $true }
            if ($null -ne $popup.Trace) {
                # 작은 창을 기다리기 시작했는데 끝내 방 창을 못 되찾았다: 여기서 곧바로 종료 8 로 끝낸다. 기존 맨 앞 대기로 넘기면 마감 뒤에 올라온 방 창을 성공으로 받아 줄 수 있다.
                $script:KitFocusTrace = @{ Site = ($Site + '-popup'); Tries = $tries }
                foreach ($k in $popup.Trace.Keys) { $script:KitFocusTrace[$k] = $popup.Trace[$k] }
                throw (New-KitFocusRequiredError -Provider $Provider)
            }
        }
    }
    $script:KitFocusTrace = @{ Site = $Site; Tries = $tries }
    return $false
}

# 맨 앞 창 표본 하나를 분류한다(읽기만). 돌려주는 값: none(맨 앞 창 없음) | room(방 창) | popup(같은 카카오톡 프로세스의 제목 없는 작은 창) | other(그 밖의 창) | fail(읽지 못함).
# 판별 조건은 모두 채워져야 popup 이다: 방 창·메인 창 번호가 아님, 창의 프로세스 번호가 대상 방 창의 프로세스 번호와 같음(이름만 같은 다른 프로세스는 거절), 제목이 빔, 크기가 1..600.
# 프로세스 번호·크기·필드를 읽지 못하면(또는 방 창의 프로세스 번호를 모르면) popup 이 아니라 fail 이다: 호출한 쪽은 기다리지 않는다.
function Get-KitFrontKind {
    param($Sample, [long]$Hwnd, [long]$Main, [long]$RoomPid)
    if ($null -eq $Sample) { return 'none' }
    foreach ($name in 'Hwnd', 'ProcessId', 'ProcessName', 'Title', 'Width', 'Height') {
        if ($null -eq $Sample.PSObject.Properties[$name]) { return 'fail' }
    }
    try {
        $h = [long]$Sample.Hwnd; $pid2 = [long]$Sample.ProcessId; $w = [int]$Sample.Width; $ht = [int]$Sample.Height
    }
    catch { return 'fail' }
    if ($h -le 0) { return 'fail' }
    if ($h -eq $Hwnd) {
        # 방 창 번호여도 프로세스 번호가 방 창의 것과 같을 때만 방 창으로 친다(모르거나 다르면 fail).
        if ($pid2 -gt 0 -and $RoomPid -gt 0 -and $pid2 -eq $RoomPid) { return 'room' }
        return 'fail'
    }
    if ($Main -gt 0 -and $h -eq $Main) { return 'other' }
    if ($pid2 -le 0 -or $RoomPid -le 0 -or $w -lt 1 -or $ht -lt 1) { return 'fail' }
    if ($pid2 -ne $RoomPid) { return 'other' }
    if ([string]$Sample.ProcessName -ine 'KakaoTalk') { return 'other' }
    if (-not [string]::IsNullOrEmpty([string]$Sample.Title)) { return 'other' }
    if ($w -gt $script:PopupMaxWidth -or $ht -gt $script:PopupMaxHeight) { return 'other' }
    return 'popup'
}

# 맨 앞 창 표본을 한 번 읽는다. 읽다가 예외가 나면 fail. 돌려주는 값: @{ Kind = ...; Sample = ... }.
function Read-KitFront {
    param([long]$Hwnd, [long]$Main, [long]$RoomPid, [hashtable]$Provider)
    $sample = $null
    try { $got = @(& $Provider.FrontInfo); if ($got.Count -gt 1) { return @{ Kind = 'fail'; Sample = $null } }; if ($got.Count -eq 1) { $sample = $got[0] } }
    catch { return @{ Kind = 'fail'; Sample = $null } }
    return @{ Kind = (Get-KitFrontKind -Sample $sample -Hwnd $Hwnd -Main $Main -RoomPid $RoomPid); Sample = $sample }
}

# 작은 창의 주인이 방 창인지·메인 창인지·없는지·그 밖인지(room|main|none|other). 번호만 비교한다.
function Get-KitPopupOwnerRelation {
    param([long]$Owner, [long]$Room, [long]$Main)
    if ($Owner -eq 0) { return 'none' }
    if ($Owner -eq $Room) { return 'room' }
    if ($Main -gt 0 -and $Owner -eq $Main) { return 'main' }
    return 'other'
}

# 올리기 3라운드가 실패했을 때, 맨 앞이 제목 없는 작은 카카오톡 창이면 그 창이 사라지기를 최대 PopupWaitMaxMs 동안 입력 0 으로 기다린다.
# 한 바퀴: 쉼(PopupWaitPollMs) → 마감 검사 → 맨 앞 표본 한 번 읽어 분류 → (기다리던 그 작은 창·방 창·맨 앞 없음이 아니면 Raise 없이 곧바로 끝) → Raise(내부 80ms 대기 포함) → 마감 검사.
# 마감(PopupWaitMaxMs)이 지난 뒤에는 Raise 가 성공해도 성공으로 치지 않는다. 성공은 마감 안에 방 창이 맨 앞이 된 경우뿐이고, 그때 기존 연속 확인(WaitForeground: 2초)을 거친다.
# Raise 는 부를 때마다 사람 손 감지부터 하고 손댔으면 던진다: 여기서 삼키지 않는다. 키·클릭·창 닫기를 하지 않는다.
# 돌려주는 값: @{ Ok ; Trace } (Trace 는 기다리기 시작하지 않았으면 $null). Trace 의 End 는 timeout | front-changed | lookup-failed | raised, Raised 는 Raise 가 성공했는지(창이 닫혔다는 뜻이 아니다).
function Wait-KitTransientPopup {
    param([long]$Hwnd, [string]$Title, [hashtable]$Provider)
    $roomPid = 0
    try { $roomPid = [long](@(& $Provider.RoomPid $Hwnd)[0]) } catch { $roomPid = 0 }
    # 메인 창 번호를 모르면(제공자에 없음·예외·0 이하) 판별을 이어 가지 않고 기다리지 않는다(기존 경로: 곧바로 종료 8).
    if (-not $Provider.ContainsKey('MainHwnd')) { return @{ Ok = $false; Trace = $null } }
    $main = 0
    try { $main = [long](@(& $Provider.MainHwnd)[0]) } catch { $main = 0 }
    if ($main -le 0) { return @{ Ok = $false; Trace = $null } }
    $first = Read-KitFront -Hwnd $Hwnd -Main $main -RoomPid $roomPid -Provider $Provider
    if ($first.Kind -ne 'popup') { return @{ Ok = $false; Trace = $null } }
    $popup = $first.Sample
    $popupHwnd = [long]$popup.Hwnd
    $enabled = 'unknown'
    if ($Provider.ContainsKey('RoomEnabled')) {
        try { $en = @(& $Provider.RoomEnabled $Hwnd); if ($en.Count -eq 1 -and $en[0] -is [bool]) { $enabled = [string][int]$en[0] } } catch { }
    }
    $class = [regex]::Replace([string]$popup.Class, '[^A-Za-z0-9_.-]', '?')
    if ($class.Length -gt 24) { $class = $class.Substring(0, 24) }
    $owner = 0
    try { $owner = [long]$popup.Owner } catch { $owner = 0 }
    $trace = @{
        PopupClass = $class
        PopupSize = ('{0}x{1}' -f [int]$popup.Width, [int]$popup.Height)
        PopupOwner = (Get-KitPopupOwnerRelation -Owner $owner -Room $Hwnd -Main $main)
        RoomEnabled = $enabled
        PopupMs = 0
        PopupRaised = 0
        PopupEnd = 'timeout'
    }
    $start = [long](& $Provider.NowMs)
    while ($true) {
        & $Provider.Sleep $script:PopupWaitPollMs
        $elapsed = [long](& $Provider.NowMs) - $start
        $trace.PopupMs = [int]$elapsed
        if ($elapsed -ge $script:PopupWaitMaxMs) { $trace.PopupEnd = 'timeout'; return @{ Ok = $false; Trace = $trace } }
        $now = Read-KitFront -Hwnd $Hwnd -Main $main -RoomPid $roomPid -Provider $Provider
        if ($now.Kind -eq 'fail') { $trace.PopupEnd = 'lookup-failed'; return @{ Ok = $false; Trace = $trace } }
        $same = ($now.Kind -eq 'popup' -and [long]$now.Sample.Hwnd -eq $popupHwnd)
        if (-not ($same -or $now.Kind -eq 'room' -or $now.Kind -eq 'none')) { $trace.PopupEnd = 'front-changed'; return @{ Ok = $false; Trace = $trace } }
        # 전경 조회가 오래 걸렸을 수 있다: Raise 바로 전에 시계를 다시 읽어 마감을 넘겼으면 Raise 없이 끝낸다.
        $elapsed = [long](& $Provider.NowMs) - $start
        $trace.PopupMs = [int]$elapsed
        if ($elapsed -ge $script:PopupWaitMaxMs) { $trace.PopupEnd = 'timeout'; return @{ Ok = $false; Trace = $trace } }
        $raised = @(& $Provider.Raise $Hwnd $Title)
        $elapsed = [long](& $Provider.NowMs) - $start
        $trace.PopupMs = [int]$elapsed
        if ($raised.Count -eq 1 -and $raised[0] -is [bool] -and $raised[0] -eq $true) {
            $trace.PopupRaised = 1
            if ($elapsed -gt $script:PopupWaitMaxMs) { $trace.PopupEnd = 'timeout'; return @{ Ok = $false; Trace = $trace } }
            $trace.PopupEnd = 'raised'
            # 마감 안에 방 창이 맨 앞이 됐다. 이어서 기존 연속 확인(2초)을 거친다: 못 하면 그 확인이 종료 8 로 던진다(그 오류에 기록 항목이 붙도록 미리 달아 둔다).
            if ($Provider.ContainsKey('WaitForeground')) {
                $script:KitFocusTrace = @{ Site = 'input-focus-popup'; Tries = 3 }
                foreach ($k in $trace.Keys) { $script:KitFocusTrace[$k] = $trace[$k] }
                [void](& $Provider.WaitForeground $Hwnd)
                $script:KitFocusTrace = $null
            }
            return @{ Ok = $true; Trace = $trace }
        }
        if ($elapsed -ge $script:PopupWaitMaxMs) { $trace.PopupEnd = 'timeout'; return @{ Ok = $false; Trace = $trace } }
    }
}