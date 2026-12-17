# 포그라운드(맨 앞 창) 대기: 설계서 13.8. 키트는 카카오톡을 맨 앞으로 가져오지 못하므로, 사람이 창을 한 번 클릭할 때까지 입력 0 으로 기다린다.
# 이 파일은 맨 앞 창을 "읽기만" 한다. 키·클릭·포커스 변경은 하지 않는다(시험이 소스를 검사해 강제한다).
# 규칙: 카카오톡이 2초 연속 맨 앞이면 진행하고, 최대 120초 안에 안 되면 입력 0 으로 멈춘다(종료 코드 2).
# [연결됨, 2026-11-15] 보내기의 입력란 포커스 확인(Send.ps1 의 Confirm-InputFocus)이 창을 키 없이 올려 본 뒤에도 맨 앞이 아닐 때만 이 대기로 넘어온다(마지막 수단).
# [연결됨, 2026-12-06] 방 열기(Room.ps1)와 내보내기(Exporter.ps1)도 첫 키 직전에 같은 방식으로 쓴다(Wait-KakaoFrontBeforeKey). 2026-12-05 E1 에서 4번 중 2번 "맨 앞에 있지 않습니다"로 멈춘 일(원인은 추정).

$script:ForegroundStableMs = 2000
$script:ForegroundMaxWaitMs = 120000
$script:ForegroundPollMs = 200

# 비대화 모드(K-075 PR 07): --non-interactive 옵션이나 환경 변수 KAKAO_NON_INTERACTIVE=1 일 때만이다. 스스로 알아채지 않는다.
# 바뀌는 것은 하나다: 카카오톡이 맨 앞이 아니면 사람의 클릭을 기다리지 않고 바로 멈춘다(종료 코드 8). 확인 자체(2초 연속 맨 앞)와 다른 검사는 그대로다.
# 옵션은 open·export·send 명령이 실행하는 동안에만 켜고 끝나면 끈다.
$script:KitNonInteractive = $false
function Test-KitNonInteractive {
    return ($script:KitNonInteractive -eq $true -or [string]$env:KAKAO_NON_INTERACTIVE -ceq '1')
}

function Get-DefaultForegroundProvider {
    return @{
        NowMs        = { [long]([System.Diagnostics.Stopwatch]::GetTimestamp() * 1000 / [System.Diagnostics.Stopwatch]::Frequency) }
        Sleep        = { param($ms) Start-Sleep -Milliseconds ([int]$ms) }
        # Guard 와 같은 읽기: 맨 앞 창의 최상위 창 번호. 네이티브 호출은 Win32.ps1 한 곳에만 둔다(시험이 강제).
        IsForeground = { param($hwnd) [long](& (Get-DefaultInputProvider).Foreground) -eq [long]$hwnd }
        Say          = { param($text) Write-KitNotice -Text $text }
        # 정지 때 맨 앞에 있던 창의 프로세스 이름만(제목은 읽지 않는다). 읽지 못하면 빈 글자.
        FrontProcess = { try { $h = [long](& (Get-DefaultInputProvider).Foreground); [string](& (Get-DefaultInputProvider).ProcessName $h) } catch { '' } }
    }
}

# 비대화 정지 오류(종료 코드 8). 지점·시도 횟수·맨 앞 프로세스 이름만 Data 에 붙인다(제목·방 이름·본문 금지). 기록 문구는 Get-KitStopReason 이 만든다.
function New-KitFocusRequiredError {
    param([hashtable]$Provider)
    $e = New-KitError -Key 'focus.required' -ExitCode 8
    # 맨 앞 프로세스 이름은 한 번만 읽는다(문구와 기록이 같은 값을 쓴다).
    $name = ''
    if ($Provider -and $Provider.ContainsKey('FrontProcess')) {
        try { $name = [string](& $Provider.FrontProcess) } catch { $name = '' }
    }
    # 맨 앞이 Windows 의 "열기" 선택 창(OpenWith)이면 안내 한 줄만 문구에 덧붙인다. 종료 코드·멈춘 이유 키·Raise·입력은 그대로다(이 창은 닫지 않는다).
    if ($name -cmatch '\A(?i:OpenWith)(\.exe)?\z') {
        $e = New-Object KakaoKitException -ArgumentList @(($e.Message + ' ' + (Get-Msg -Key 'focus.openWithNote')), 8)
        $e.Data['kitReason'] = 'focus.required'
    }
    $trace = $script:KitFocusTrace
    $script:KitFocusTrace = $null
    if ($null -ne $trace) {
        $e.Data['kitFocusSite'] = [string]$trace.Site
        $e.Data['kitFocusTries'] = [int]$trace.Tries
        # 작은 창을 기다리다 멈춘 경우에만 있는 항목(종류·크기·소유 관계·방 창 활성 여부·보인 시간). 제목·방 이름·본문은 없다.
        foreach ($pair in @(@('PopupClass', 'kitPopupClass'), @('PopupSize', 'kitPopupSize'), @('PopupOwner', 'kitPopupOwner'), @('RoomEnabled', 'kitRoomEnabled'), @('PopupMs', 'kitPopupMs'), @('PopupRaised', 'kitPopupRaised'), @('PopupEnd', 'kitPopupEnd'))) {
            if ($trace.ContainsKey($pair[0])) { $e.Data[$pair[1]] = $trace[$pair[0]] }
        }
    }
    if ($Provider -and $Provider.ContainsKey('FrontProcess')) {
        if ($name -cmatch '\A[A-Za-z0-9_.-]{1,40}\z') { $e.Data['kitFocusFront'] = $name } else { $e.Data['kitFocusFront'] = 'unknown' }
    }
    return $e
}

# 대상 창($Hwnd)이 2초 연속 맨 앞이 될 때까지 기다린다. 성공하면 $true, 시간 안에 안 되면 가드 예외(종료 코드 2).
# 확인이 실패하거나 던지면 그대로 멈춘다(삼키지 않는다). 안내 문구는 기다리기 시작할 때 한 번만 보인다.
# 비대화 모드에서는 맨 앞이 아닌 것을 본 즉시 안내 없이 멈춘다(종료 코드 8).
function Wait-KakaoForeground {
    param([long]$Hwnd, [hashtable]$Provider)
    $ErrorActionPreference = 'Stop'
    if (-not $Provider) { $Provider = Get-DefaultForegroundProvider }
    foreach ($member in 'NowMs', 'Sleep', 'IsForeground', 'Say') {
        if (-not $Provider.ContainsKey($member)) { throw (New-GuardError -Key 'guard.notForeground') }
    }
    if ($Hwnd -le 0) { throw (New-GuardError -Key 'guard.notForeground') }

    $start = [long](& $Provider.NowMs)
    $stableSince = $null
    $said = $false
    while ($true) {
        $now = [long](& $Provider.NowMs)
        $front = [bool](& $Provider.IsForeground $Hwnd)
        if ($front) {
            if ($null -eq $stableSince) { $stableSince = $now }
            if (($now - $stableSince) -ge $script:ForegroundStableMs) { return $true }
        }
        else {
            $stableSince = $null
            if (Test-KitNonInteractive) { throw (New-KitFocusRequiredError -Provider $Provider) }
            if (-not $said) {
                $said = $true
                & $Provider.Say (Get-Msg -Key 'wait.clickKakao' -FormatArgs @([int]($script:ForegroundMaxWaitMs / 1000)))
            }
        }
        # 시간 초과는 "맨 앞이 아님"과 다른 코드를 쓴다: 기록과 안내에서 클릭을 기다리다 멈춘 것인지 구별한다.
        if (($now - $start) -ge $script:ForegroundMaxWaitMs) { throw (New-GuardError -Key 'guard.clickWaitTimeout') }
        & $Provider.Sleep $script:ForegroundPollMs
    }
}

# 첫 키를 보내기 직전의 맨 앞 확인(방 열기·내보내기가 쓴다). 순서: 창을 키 없이 올려 본다(Raise) → 맨 앞이 아니면 사람이 한 번 클릭하기를 기다린다(WaitForeground)
# → 클릭이 키보드·마우스 사용으로 잡히므로 손 뗄 때까지 기다려 사람 손 감지 기준을 다시 잡는다(WaitIdle). 이 함수는 키·클릭을 보내지 않는다.
# 돌려주는 값: 기다렸으면 $true(부르는 쪽은 기다리는 동안 바뀐 화면·창을 처음부터 다시 읽어야 한다), 기다리지 않았으면 $false.
# Raise 의 결과는 진짜 불리언 $true 하나일 때만 "맨 앞"으로 인정한다. 기다려도 맨 앞이 안 되면 WaitForeground 가 던진다(종료 코드 2).
function Wait-KakaoFrontBeforeKey {
    # -NoWait: 한 번 기다린 뒤 다시 읽은 두 번째 실행에서 쓴다. 올려도 맨 앞이 아니면 다시 기다리지 않고 멈춘다(종료 코드 2).
    param([long]$Hwnd, [string]$Title, [hashtable]$Provider, [switch]$NoWait, [string]$Site = 'room-main')
    $ErrorActionPreference = 'Stop'
    foreach ($member in 'Raise', 'WaitForeground', 'WaitIdle') {
        if (-not $Provider -or -not $Provider.ContainsKey($member)) { throw (New-GuardError -Key 'guard.notForeground') }
    }
    if ($Hwnd -le 0) { throw (New-GuardError -Key 'guard.notForeground') }
    if ([string]::IsNullOrEmpty($Title)) { throw (New-GuardError -Key 'guard.noExpectedTitle') }
    if (Invoke-KitRaiseWithRecheck -Hwnd $Hwnd -Title $Title -Provider $Provider -Site $Site) { return $false }
    if ($NoWait) { throw (New-GuardError -Key 'guard.notForeground') }
    [void](& $Provider.WaitForeground $Hwnd)
    [void](& $Provider.WaitIdle)
    return $true
}
