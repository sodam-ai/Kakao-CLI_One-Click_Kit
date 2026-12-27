# 메시지 보내기(M8)의 안전 틀. 이 파일은 "입력이 나가기 전에 거절해야 하는 것"과 "입력이 나간 뒤의 결과 분류"를 맡는다.
# 실제 제공자의 Ready 는 "VerifySent 구현"과 "사용자 승인"이 모두 참일 때만 참이다. 2026-12-15 사용자가 승인해 두 조건이 모두 참이 되었고(v1.2.0), 그 밖의 안전 가드(허용 목록·AI 권한·모드·같은 글 막기·포커스 확인·초안 확인·허용 키)는 그대로 둔다.
# 이 파일은 작업 전체를 감싸는 잠금(Enter-KitLock)을 잡지 않는다. 부르는 쪽(명령 계층, M11)이 잡아야 하고, 잡지 않았으면 여기서 거절한다
# (간격·시도 기록의 읽기와 쓰기가 한 덩어리로 안전하려면 한 번에 하나의 실행만 있어야 한다).
# 필요한 부품: Config(Test-RoomAllowed, Find-Room, Get-KitConfig, Move-KitTempIntoPlace), Status(Get-KitMode, Assert-SendAllowedByMode), Room, Clip, Guard, Log.
#
# 결과(설계서 13.7): 키가 나가기 전에 멈추면 예외(종료 코드가 붙은 한글 설명 = "실패"). 키가 나간 뒤에는 예외가 아니라
# 결과 객체를 돌려준다: 'confirmed'(보낸 글이 방에 나타난 것을 확인) 또는 'unknown'(입력은 보냈지만 확인 못 함). 'preview'는 -DryRun.
# 불명일 때 자동 재시도는 없다: 같은 글을 다시 보내면 중복 전송이 되기 때문이다.
#
# 풀기 전의 관문(Ready 를 참으로 바꾸기 전에 실제 카카오톡으로 확인해야 했던 것. 2026-12-15 사용자 승인으로 풀었고, 아래 "이 확인의 실제 시험" 같은 미확인 항목은 풀린 뒤에도 사람의 첫 실물 보내기에서 확인한다):
#   (1) 시험 완료(2026-11-15, 5342): 키트가 Enter 로 연 방 창은 입력란이 이미 키보드 포커스를 갖고 있다. 그래서 좌표 클릭 없이 UI 자동화로 포커스를 읽어 확인한다(Confirm-InputFocus).
#       이 확인의 실제 카카오톡 시험은 열기→보내기→확인→닫기 끝까지 시험(④) 때 한다.
#   (2) 시험 완료(2026-11-14, 5342): 방 창을 닫았다 열어도 쓰다 만 글(초안)이 남는다. 그래서 위의 "입력란이 비었다는 확인"을 둔다:
#       사람이 보내면 방을 연 뒤 y/N 으로 묻고, AI 가 보내면 사람이 미리 noDraft 로 표시한 방에만 보낸다.
#   (3) 시험 완료(2026-11-14~15, 5342, 같은 방·배율 100%): 한 줄·여러 줄·이모지가 붙여넣기로 그대로 들어가고, 0.8초 대기 뒤 클립보드가 원래대로 돌아온다.

. (Join-Path $PSScriptRoot 'Manifest.ps1')   # 새로 만든 것의 목록

$script:SendMaxLength = 1000
$script:SendMinIntervalSeconds = 2
$script:SendAttemptKeep = 100
# 같은 방에 같은 글을 이 초 안에 다시 보내지 않는다. 보낸 글 확인(Verify.ps1)은 분 단위라서 같은 분에 같은 글이 이미 있으면
# 두 번째 보내기가 실패해도 "확인됨"이 되거나, 성공해도 일치가 둘이라 "불명"이 되어 사람이 다시 보내게 된다(중복).
# 90초 = 분 단위 내림(최대 60초) + 방 열기·붙여넣기에 걸리는 시간 여유. 이 값은 실제 카카오톡 확인으로 조정할 수 있다.
$script:SendRepeatSeconds = 90
# 같은 글 지문과 시각을 적은 뒤 이 초 안에만 Ctrl+V 와 Enter 를 보낸다. 키가 많이 늦은 뒤 키 뒤 기록까지 실패하면 90초를 앞 시각부터 세게 되어
# 같은 분에 같은 글이 다시 허용될 수 있었다. 같은 분이 되지 않으려면 90 - (늦은 시간) 이 60초 이상이어야 해서 30초가 한계이고,
# 시간 확인과 실제 키 입력 사이의 짧은 틈을 위해 5초를 남겨 25초로 둔다. 시간은 PC 시계가 아니라 경과 시간 타이머로 잰다.
$script:SendKeyDeadlineSeconds = 25
# 붙여넣기(Ctrl+V)를 보낸 뒤 클립보드를 되돌리기 전에 기다리는 시간. 카카오톡이 아직 붙여넣기 전인데 사용자의 원래 클립보드 글로 되돌리면
# 그 글이 대신 전송될 수 있다(위험 R-04). Enter 가 실패해도 기다린다. 값(0.8초)은 측정 전 추정이며 실제 시험에서 확인해야 한다.
$script:SendSettleMs = 800
# 입력란 관찰 읽기(붙여넣기 직후·Enter 뒤)의 시간 상한(ms). 키 기한(25초)보다 훨씬 짧다. 넘으면 읽기를 버리고 timeout 으로만 기록한다.
$script:SendObserveMs = 1000
# 입력란이 키보드 포커스를 갖기를 기다리는 시간과 확인 간격(밀리초). 포커스 확인은 읽기만 하며 키·클릭은 없다.
$script:SendFocusWaitMs = 2000
$script:SendFocusPollMs = 100
# 방 재순환(기준 내보내기가 남긴 완료 창 정리): 키트가 연 방 창과 그 소유 창이 사라지기를 기다리는 한도와 간격(밀리초). 읽기만 하며 키·클릭은 없다.
$script:SendRecycleGoneMs = 5000
$script:SendRecyclePollMs = 250
# Ready(실제 보내기 열기)의 두 조건. 둘 다 참으로 출고한다(SendReadyApproved 는 2026-12-15 사용자 승인으로 참이 되었다).
#  - SendVerifySentImplemented: 보낸 글을 방에서 확인하는 일(VerifySent)이 만들어지고 실제로 시험된 뒤에만 참. 없으면 모든 전송이 "불명"이 되어 같은 글을 다시 보내게 된다.
#    (2026-11-20 참으로 바꿈: 내보내기 제공자를 명령 계층(SendCommand)에서 연결했고, 실제 카카오톡 D3 에서 "확인됨, 정확히 1건 일치"를 1회 확인했다.)
#  - SendReadyApproved: 사용자가 보내기를 열기로 승인한 뒤에만 참(2026-12-15 승인). 승인은 다른 가드를 대신하지 않는다: 허용 목록·AI 권한(aiSend·noDraft)·canSend·동의·모드·같은 글 막기·포커스 확인·초안 확인·허용 키는 그대로 적용된다.
$script:SendVerifySentImplemented = $true
$script:SendReadyApproved = $true
# 보낸 글 확인에 쓸 내보내기 제공자(param($room, $since) 로 메시지 목록을 돌려주는 블록). 아직 없다($null) = 항상 불명. 시험이 가짜를 끼운다.
$script:SendExporter = $null

# 아직 채워지지 않은 Ready 조건의 이름 목록('VerifySent', 'Approval'). 비어 있어야 Ready 가 참이다. 참/거짓은 진짜 불리언일 때만 인정한다("true" 글자나 1 은 아니다).
function Get-SendUnmetReadyConditions {
    $unmet = @()
    if (-not ($script:SendVerifySentImplemented -is [bool] -and $script:SendVerifySentImplemented -eq $true)) { $unmet += 'VerifySent' }
    if (-not ($script:SendReadyApproved -is [bool] -and $script:SendReadyApproved -eq $true)) { $unmet += 'Approval' }
    return $unmet
}

# 입력란 읽기 결과(돌려준 값 전부)를 한 낱말로 줄인다: 하나라도 draft 글자면 'draft', 글자 'empty' 하나뿐이면 'empty', 그 밖(못 읽음·애매함·여러 값)은 'other'.
# 글자일 때만 비교한다(배열 비교는 다른 형을 글자로 바꿔 우연히 같다고 볼 수 있다).
function Get-SendBoxStateKind {
    param($States)
    $list = @($States)
    if (@($list | Where-Object { $_ -is [string] -and [string]::Equals($_, 'draft', [System.StringComparison]::Ordinal) }).Count -gt 0) { return 'draft' }
    if ($list.Count -eq 1 -and $list[0] -is [string] -and [string]::Equals($list[0], 'empty', [System.StringComparison]::Ordinal)) { return 'empty' }
    return 'other'
}

# 입력란 관찰 기록용 낱말(기록만 하고 판정에는 쓰지 않는다): draft·empty 는 그대로, 그 밖(못 읽음·애매함·던짐)은 unknown.
function Get-SendObserveWord {
    param($Kind)
    $list = @($Kind)
    if ($list.Count -ne 1 -or $list[0] -isnot [string]) { return 'unknown' }
    foreach ($w in 'draft', 'empty', 'timeout', 'stuck') { if ([string]::Equals($list[0], $w, [System.StringComparison]::Ordinal)) { return $w } }
    return 'unknown'
}

# 시간 상한이 있는 읽기(자식 PowerShell). 키트가 직접 띄운 자식 프로세스 하나에서 글(ScriptText)을 돌리고, TimeoutMs 안에 끝나지 않으면 timeout 을 돌려준다.
# 자식이 시작된 뒤에는 어떤 길로 돌아가든(정상·시간 초과·스트림 예외) finally 에서 그 프로세스 객체(내가 시작한 것만)가 끝났는지 확인한다:
# 살아 있거나 HasExited 를 읽지 못하면 Kill 을 시도하고 최대 500ms 기다려 HasExited 를 다시 본다. 끝남을 확인하지 못하면(Kill 이 던지거나 HasExited 가 계속 던져도) 결과를 timeout 이 아닌 고정 상태 stuck 으로 돌려준다.
# 자식은 부르는 글이 시키는 읽기만 하고(키·클릭·포커스 없음), 표준 출력의 첫 줄만 돌려준다. State: ok(Value 에 첫 줄) / timeout / error / stuck.
# 걸리는 시간은 최대 TimeoutMs + 500ms 안팎이다(프로세스 시작 호출 자체는 제외). NewProcess 는 시험용으로 프로세스 객체를 대신 만드는 블록이다.
function Invoke-SendObserveChild {
    param([string]$ScriptText, [int]$TimeoutMs = 1000, [scriptblock]$NewProcess = $null)
    $ErrorActionPreference = 'Stop'
    $proc = $null
    $started = $false
    $state = 'error'
    $value = $null
    $childId = 0
    try {
        $exe = [System.IO.Path]::Combine([Environment]::GetFolderPath('System'), 'WindowsPowerShell', 'v1.0', 'powershell.exe')
        $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($ScriptText))
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ' + $enc
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        if ($null -ne $NewProcess) { $proc = & $NewProcess $psi } else { $proc = New-Object System.Diagnostics.Process; $proc.StartInfo = $psi }
        [void]$proc.Start()
        $started = $true
        $childId = [int]$proc.Id
        try { $proc.StandardInput.Close() } catch { }
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        [void]$proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit([Math]::Max(1, $TimeoutMs))) { $state = 'timeout' }
        else {
            [void]$outTask.Wait(500)
            $out = if ($outTask.IsCompleted) { [string]$outTask.Result } else { '' }
            if ([int]$proc.ExitCode -ne 0) { $state = 'error' }
            else {
                $state = 'ok'
                $value = [string](@($out -split "`r?`n") | Where-Object { $_ -ne '' } | Select-Object -First 1)
            }
        }
    }
    catch { $state = 'error'; $value = $null }
    finally {
        if ($started -and $null -ne $proc) {
            # 시작한 자식은 어떤 길이든 끝났는지 확인한다. 살아 있으면 그 객체만 Kill 한다.
            $gone = $false
            $alive = $true
            try { $alive = -not [bool]$proc.HasExited } catch { $alive = $true }
            if ($alive) {
                # HasExited 를 읽지 못해도 끝났다고 믿지 않는다: 그 객체만 Kill 을 시도한 뒤 다시 확인한다.
                try { $proc.Kill() } catch { }
                try { [void]$proc.WaitForExit(500) } catch { }
            }
            try { $gone = [bool]$proc.HasExited } catch { $gone = $false }
            if (-not $gone) { $state = 'stuck'; $value = $null }
            try { $proc.Dispose() } catch { }
        }
    }
    return [pscustomobject]@{ State = $state; Value = $value; ChildId = $childId }
}

# 입력란을 읽기만 해서 empty / draft / unknown / timeout 한 낱말로 돌려준다. 시간 상한(TimeoutMs) 안에 못 읽으면 timeout. 읽은 글은 돌려주지 않는다.
# 자식은 입력 상태 읽기(UIA 속성 조회)만 하고 고정 낱말 하나만 표준 출력에 쓴다(방 이름·글 없음).
function Read-InputBoxObserved {
    param([long]$Hwnd, [int]$TimeoutMs = 1000)
    $probe = (Join-Path $PSScriptRoot 'InputProbe.ps1') -replace "'", "''"
    $script = ". '$probe'; try { `$r = @(Get-KakaoInputState -Hwnd ([long]HWND)); if (`$r.Count -eq 1 -and `$r[0] -is [string] -and `$r[0] -ceq 'empty') { 'empty' } elseif (@(`$r | Where-Object { `$_ -is [string] -and `$_ -ceq 'draft' }).Count -gt 0) { 'draft' } else { 'unknown' } } catch { 'unknown' }".Replace('HWND', ([long]$Hwnd).ToString([System.Globalization.CultureInfo]::InvariantCulture))
    $r = Invoke-SendObserveChild -ScriptText $script -TimeoutMs $TimeoutMs
    if ($r.State -ceq 'timeout') { return 'timeout' }
    if ($r.State -ceq 'stuck') { return 'stuck' }
    if ($r.State -ceq 'ok') { return (Get-SendObserveWord -Kind @($r.Value)) }
    return 'unknown'
}

# 방을 연 직후(그리고 재순환으로 다시 연 직후)의 입력란 확인. 쓰다 만 글(draft)이 보이면 사람·AI 모두 키 0 으로 멈추고, 사람이 보내면 방을 연 뒤 y/N 으로 묻는다.
# 돌려주는 값: States(입력란 읽기 결과 전부. 뒤에서 붙여넣기 직전 다시 읽은 값과 비교한다).
function Assert-SendBoxClear {
    param([hashtable]$Provider, $Opened, [string]$Title, [string]$Caller)
    $ErrorActionPreference = 'Stop'
    # 돌려준 값 중 하나라도 draft 면 멈춘다(앞에 다른 출력이 끼어도 초안을 놓치지 않게 첫 값만 보지 않는다).
    $inputStates = @()
    try { $inputStates = @(& $Provider.ReadInputState ([long]$Opened.Hwnd) $Title) } catch { $inputStates = @() }
    # 글자일 때만 비교한다: 배열 비교는 다른 형(예: 참/거짓)을 글자로 바꿔 우연히 같다고 볼 수 있다.
    if (@($inputStates | Where-Object { $_ -is [string] -and [string]::Equals($_, 'draft', [System.StringComparison]::Ordinal) }).Count -gt 0) { throw (New-KitError -Key 'send.draftFound' -ExitCode 2) }
    # 키트가 새로 연 창에도 이전 초안이 남아 있을 수 있다. 사람이 보내면 방을 연 뒤, 입력란을 건드리기 전에 사람에게 묻는다.
    # 진짜 true 하나일 때만 "예"다. 물음이 실패하거나(키보드 없음 등) 다른 답이면 키를 하나도 보내지 않고 멈춘다.
    if ($Caller -ceq 'human') {
        $emptyAnswer = @(& $Provider.ConfirmInputEmpty $Title)
        if ($emptyAnswer.Count -ne 1 -or $emptyAnswer[0] -isnot [bool] -or $emptyAnswer[0] -ne $true) {
            throw (New-KitError -Key 'send.draftNotConfirmed' -ExitCode 2)
        }
        & $Provider.WaitIdle
    }
    return [pscustomobject]@{ States = @($inputStates) }
}

# 방 재순환을 쓸 수 있는 제공자인가: 읽기 장치(창 목록·맨 앞 창·프로세스 번호·메인 창·시계·쉼)가 모두 있고 판별 함수가 있을 때만 참. 하나라도 없으면 재순환 없이 기존 동작이다.
function Test-SendRecycleReady {
    param([hashtable]$Provider)
    foreach ($member in 'Windows', 'AllWindows', 'FrontInfo', 'RoomPid', 'MainHwnd', 'InputUntouched', 'NowMs', 'Sleep', 'CloseRoom', 'OpenRoom') {
        if (-not $Provider.ContainsKey($member)) { return $false }
    }
    return [bool](Get-Command Read-KitFront -ErrorAction SilentlyContinue)
}

# 기준 내보내기 뒤 맨 앞에 "이 방 창이 소유한, 방금 새로 생긴 제목 없는 작은 카카오톡 창"(내보내기 완료 창)이 남았는지 읽기만 한다.
# 기존 판별(Get-KitFrontKind 의 popup: 같은 프로세스·제목 없음·600x600 이하·방/메인 창 아님)에 두 조건을 더한다: 주인이 바로 이 방 창이고, 기준 내보내기 전 창 목록에 없던 창이다.
# 하나라도 읽지 못하거나 어긋나면 $null(재순환 없음). 키·클릭·창 닫기 없음.
function Get-SendRecyclePopup {
    param([hashtable]$Provider, [long]$Hwnd, $BeforeHwnds)
    $ErrorActionPreference = 'Stop'
    try {
        $roomPid = [long](@(& $Provider.RoomPid $Hwnd)[0])
        $main = [long](@(& $Provider.MainHwnd)[0])
        if ($roomPid -le 0 -or $main -le 0) { return $null }
        $front = Read-KitFront -Hwnd $Hwnd -Main $main -RoomPid $roomPid -Provider $Provider
        if ($front.Kind -cne 'popup') { return $null }
        $popup = $front.Sample
        $popupHwnd = [long]$popup.Hwnd
        if ((Get-KitPopupOwnerRelation -Owner ([long]$popup.Owner) -Room $Hwnd -Main $main) -cne 'room') { return $null }
        if (@($BeforeHwnds) -contains $popupHwnd) { return $null }
        $class = [regex]::Replace([string]$popup.Class, '[^A-Za-z0-9_.-]', '?')
        if ($class.Length -gt 24) { $class = $class.Substring(0, 24) }
        return [pscustomobject]@{ Hwnd = $popupHwnd; Pid = [long]$popup.ProcessId; Class = $class; Size = ('{0}x{1}' -f [int]$popup.Width, [int]$popup.Height) }
    }
    catch { return $null }
}

# 재순환이 끝내 안 됐을 때의 정지 오류(종료 8, 메시지 키 0). 종류·크기·시간·결과만 Data 에 붙인다(제목·방 이름·본문 없음).
function New-SendRecycleStop {
    param([string]$End, [int]$Ms, $Popup)
    $e = New-KitError -Key 'focus.required' -ExitCode 8
    $e.Data['kitFocusSite'] = 'send-recycle'
    $e.Data['kitFocusTries'] = 1
    $e.Data['kitPopupClass'] = [string]$Popup.Class
    $e.Data['kitPopupSize'] = [string]$Popup.Size
    $e.Data['kitPopupOwner'] = 'room'
    $e.Data['kitPopupMs'] = $Ms
    $e.Data['kitPopupEnd'] = $End
    return $e
}

# 닫기 직전 재검사(읽기만): 하나라도 확인되지 않으면 이유 낱말을, 모두 확인되면 $null 을 돌려준다(모르면 닫지 않는다).
#  - 방: 처음 연 방의 창 번호·프로세스 번호(방을 연 직후에 적어 둔 $Bind)와 지금이 같고, 키트가 연 창이며, 지금 보이는 창 목록에서 제목이 정확히 같다.
#  - 완료 창: 지금도 맨 앞이고 같은 창이며(이 방 소유·새 창·작은 제목 없는 창) 숨은 창까지 센 전체 목록에도 방 창과 함께 있다(목록을 못 읽으면 실패).
#  - 사람 손: 마지막 키 뒤로 키보드·마우스에 손댄 흔적이 없다(진짜 불리언 true 하나일 때만).
function Get-SendRecycleCloseBlocker {
    param([hashtable]$Provider, $Opened, [string]$Title, $Bind, $Popup, $BeforeHwnds)
    $ErrorActionPreference = 'Stop'
    try {
        if ($null -eq $Bind -or $null -eq $Popup) { return 'noBinding' }
        if ($Opened.OpenedByKit -isnot [bool] -or $Opened.OpenedByKit -ne $true) { return 'notOpenedByKit' }
        $hwnd = [long]$Opened.Hwnd
        if ($hwnd -le 0 -or $hwnd -ne [long]$Bind.Hwnd -or [long]$Bind.Pid -le 0) { return 'binding' }
        $nowPid = [long](@(& $Provider.RoomPid $hwnd)[0])
        if ($nowPid -ne [long]$Bind.Pid) { return 'pidChanged' }
        $visible = @(& $Provider.Windows)
        $mine = @($visible | Where-Object { [long]$_.Hwnd -eq $hwnd })
        if ($mine.Count -ne 1 -or -not [string]::Equals([string]$mine[0].Title, $Title, [System.StringComparison]::Ordinal)) { return 'roomTitle' }
        $all = @(@(& $Provider.AllWindows) | ForEach-Object { [long]$_.Hwnd })
        if ($all -notcontains $hwnd -or $all -notcontains [long]$Popup.Hwnd) { return 'notListed' }
        $again = Get-SendRecyclePopup -Provider $Provider -Hwnd $hwnd -BeforeHwnds $BeforeHwnds
        if ($null -eq $again -or [long]$again.Hwnd -ne [long]$Popup.Hwnd) { return 'popupChanged' }
        # 처음 적어 둔 방 프로세스 번호와 방금 읽은 완료 창 표본의 프로세스 번호를 직접 대조한다.
        if ([long]$again.Pid -ne [long]$Bind.Pid) { return 'popupPid' }
        $touch = @(& $Provider.InputUntouched)
        if ($touch.Count -ne 1 -or $touch[0] -isnot [bool] -or $touch[0] -ne $true) { return 'userTouched' }
        return $null
    }
    catch { return 'unreadable' }
}

# 방 한 번 재순환(방 닫기는 이 함수 한 곳에서만 하고, 순서는 [전부 검사 → 닫기 요청 1회 → 소멸 확인 → 다시 열기]뿐이다. 마지막 정리의 닫기는 이 함수가 비워 둔 것을 닫지 않는다): 기준 내보내기가 남긴 완료 창은 스스로 사라지지 않고 소유자인 방 창이 닫힐 때 같이 사라진다. 그래서 키트가 연 그 방 창을 기존 닫기(Close-KitOpenedWindow:
# 방 이름과 정확히 같은 제목에만 닫기 요청 하나)로 닫고, 방 창과 완료 창이 모두 사라진 것을 숨은 창까지 센 전체 창 목록으로 확인한 뒤, 기존 Open-KakaoRoom 으로 다시 연다. 새 키·클릭·창 닫기 수단은 없다.
# 닫기 직전에 Get-SendRecycleCloseBlocker 로 다시 확인하고, 하나라도 불확실하면 닫지 않고 종료 8(키 0)로 멈춘다. 닫기 요청은 이 함수에서 한 번만 보내고, 그 뒤에는 어떤 결과여도
# 같은 창에 두 번째 닫기 요청을 보내지 않는다(호출한 쪽의 마지막 닫기도 비운다). 창이 남거나 닫기가 실패하거나 목록을 못 읽으면 다시 열지도 않는다. 최대 1번(이 함수를 한 번만 부른다).
# 결과는 ok / stillOpen / openFailed / closeFailed / unsafe 와 걸린 ms 만 기록한다(방 이름·제목 없음). 못 하면 종료 8 로 멈추고 메시지 키는 하나도 나가지 않았다(방 열기 키는 기존 방 열기와 같다).
# $Ctx.Close 는 호출한 쪽이 마지막에 닫을 방 창이다: 닫기 요청을 보내는 순간 $null(두 번 닫지 않으려고), 다시 열었으면 새 창.
function Invoke-KitRoomRecycleOnce {
    param([hashtable]$Provider, $Opened, [string]$Title, [string]$Caller, $Popup, [hashtable]$Ctx, $Bind, $BeforeHwnds)
    $ErrorActionPreference = 'Stop'
    # 거절·실패·남음 어느 경로에서도 마지막 정리가 같은 방에 닫기 요청을 보내지 않도록 가장 먼저 비운다(다시 열면 새 창만 다시 채운다).
    $Ctx.Close = $null
    $start = [long](& $Provider.NowMs)
    Write-KitLog -Level 'info' -Command 'send' -Result 'recycle start'
    $blocker = Get-SendRecycleCloseBlocker -Provider $Provider -Opened $Opened -Title $Title -Bind $Bind -Popup $Popup -BeforeHwnds $BeforeHwnds
    if ($null -ne $blocker) {
        $ms = [int]([long](& $Provider.NowMs) - $start)
        Write-KitLog -Level 'warn' -Command 'send' -Result ('recycle result=unsafe ms={0} why={1}' -f $ms, $blocker)
        throw (New-SendRecycleStop -End 'unsafe' -Ms $ms -Popup $Popup)
    }
    # 닫기 요청은 이 한 번뿐이다(이미 위에서 마지막 정리 대상을 비웠으므로, 요청이 실패하거나 창이 남아도 같은 창에 두 번째 요청이 가지 않는다).
    $closeSent = $false
    # 실제 닫기 함수는 값을 돌려주지 않는다: 던지지 않고 돌아오면 요청을 보낸 것이다.
    # 최종 확인(rcGate)은 닫기 함수가 이름·제목을 다시 조회한 바로 뒤, 닫기 요청 바로 앞에서 불린다: 최초 PID·지금의 전경/소유·사람 손을 다시 보고 하나라도 어긋나면 요청을 보내지 않는다.
    # 변수 이름은 닫기 함수 안의 이름과 겹치지 않게 rc 로 시작한다(불린 쪽 범위에서도 같은 값을 본다).
    $rcProv = $Provider; $rcOpened = $Opened; $rcTitle = $Title; $rcBind = $Bind; $rcPopup = $Popup; $rcBefore = $BeforeHwnds
    $rcInfo = @{ Why = $null }
    $rcGate = { $rcWhy = Get-SendRecycleCloseBlocker -Provider $rcProv -Opened $rcOpened -Title $rcTitle -Bind $rcBind -Popup $rcPopup -BeforeHwnds $rcBefore; if ($null -ne $rcWhy) { $rcInfo.Why = $rcWhy; return $false }; return $true }
    try { [void](& $Provider.CloseRoom $Opened $rcGate); $closeSent = $true } catch { $closeSent = $false }
    if (-not $closeSent -and $null -ne $rcInfo.Why) {
        $ms = [int]([long](& $Provider.NowMs) - $start)
        Write-KitLog -Level 'warn' -Command 'send' -Result ('recycle result=unsafe ms={0} why={1}' -f $ms, $rcInfo.Why)
        throw (New-SendRecycleStop -End 'unsafe' -Ms $ms -Popup $Popup)
    }
    if (-not $closeSent) {
        $ms = [int]([long](& $Provider.NowMs) - $start)
        Write-KitLog -Level 'warn' -Command 'send' -Result ('recycle result=closeFailed ms={0}' -f $ms)
        throw (New-SendRecycleStop -End 'closeFailed' -Ms $ms -Popup $Popup)
    }
    # 사라졌는지는 숨은 창까지 센 전체 목록이 정한다. 목록을 못 읽은 회차는 "사라짐"이 아니다. 마감 확인이 성공 판정보다 먼저다: 마감을 넘겨서 본 것은 성공이 아니다.
    # 마감은 조회 전·후에 모두 본다. 5초 경계에서 창이 남아 있으면 남은 시간만 쉬고, 마감 시각의 마지막 조회 한 번 뒤에는 더 기다리지 않는다.
    $gone = $false
    while ($true) {
        if (([long](& $Provider.NowMs) - $start) -gt $script:SendRecycleGoneMs) { break }
        $seenGone = $false
        try {
            $present = @(@(& $Provider.AllWindows) | ForEach-Object { [long]$_.Hwnd })
            $seenGone = ($present -notcontains [long]$Opened.Hwnd -and $present -notcontains [long]$Popup.Hwnd)
        }
        catch { $seenGone = $false }
        $elapsed = [long](& $Provider.NowMs) - $start
        if ($elapsed -gt $script:SendRecycleGoneMs) { break }
        if ($seenGone) { $gone = $true; break }
        $remaining = $script:SendRecycleGoneMs - $elapsed
        if ($remaining -le 0) { break }
        & $Provider.Sleep ([int][Math]::Min([long]$script:SendRecyclePollMs, $remaining))
    }
    if (-not $gone) {
        $ms = [int]([long](& $Provider.NowMs) - $start)
        Write-KitLog -Level 'warn' -Command 'send' -Result ('recycle result=stillOpen ms={0}' -f $ms)
        throw (New-SendRecycleStop -End 'stillOpen' -Ms $ms -Popup $Popup)
    }
    $new = $null
    try { $new = & $Provider.OpenRoom $Title $Caller }
    catch {
        $ex = $_.Exception
        $ms = [int]([long](& $Provider.NowMs) - $start)
        Write-KitLog -Level 'warn' -Command 'send' -Result ('recycle result=openFailed ms={0} {1}' -f $ms, (Get-KitStopReason $ex))
        # 사람 손 감지 같은 종료 8 은 그 이유 그대로 알린다. 그 밖은 종료 8 로 모은다(키트가 보낸 방 열기 키 말고 메시지 키는 없다).
        if ($ex -is [KakaoKitException] -and $ex.ExitCode -eq 8) { throw }
        throw (New-SendRecycleStop -End 'openFailed' -Ms $ms -Popup $Popup)
    }
    $ms = [int]([long](& $Provider.NowMs) - $start)
    if ($null -eq $new -or $null -eq $new.PSObject.Properties['Hwnd'] -or $null -eq $new.PSObject.Properties['OpenedByKit']) {
        Write-KitLog -Level 'warn' -Command 'send' -Result ('recycle result=openFailed ms={0}' -f $ms)
        throw (New-SendRecycleStop -End 'openFailed' -Ms $ms -Popup $Popup)
    }
    if ($new.OpenedByKit -is [bool] -and $new.OpenedByKit -eq $true) { $Ctx.Close = $new }
    else {
        # 다시 열려는 사이 누군가 같은 방을 열어 두었다: 그 창은 키트가 연 것이 아니므로 닫지 않고 키도 보내지 않는다(기존 "이미 열려 있음" 정지).
        Write-KitLog -Level 'warn' -Command 'send' -Result ('recycle result=openFailed ms={0} notOpenedByKit' -f $ms)
        throw (New-KitError -Key 'send.alreadyOpen' -ExitCode 2)
    }
    # 보낸 뒤 결과 기록(불명 줄)이 쓸 걸린 시간과 끝 상태. 본문·이름은 없다.
    $Ctx.RecycleMs = $ms
    $Ctx.RecycleEnd = 'ok'
    Write-KitLog -Level 'info' -Command 'send' -Result ('recycle result=ok ms={0}' -f $ms)
    return $new
}

# 방 창을 앞으로 올리고 입력란에 키보드 포커스가 있는지 읽어 확인한다. 키도 클릭도 하지 않고, 포커스를 직접 옮기지도 않는다(읽기만).
# 순서: 창 올리기(키 없음) → 맨 앞이 아니면 Wait-KakaoForeground 로 사람이 창을 한 번 눌러 주기를 기다림(안 되면 정지) → 포커스를 짧게 기다리며 확인.
# 포커스가 확인되지 않으면 입력 0 으로 멈춘다(종료 코드 2). 확인 결과는 진짜 불리언 $true 하나일 때만 인정한다.
function Confirm-InputFocus {
    param([Parameter(Mandatory)][long]$Hwnd, [string]$Title, [hashtable]$Provider)
    $ErrorActionPreference = 'Stop'
    if (-not $Provider) { $Provider = Get-DefaultFocusProvider }
    # 비대화 모드에서만 올리기를 짧게 쉬며 최대 2번 더 한다(Invoke-KitRaiseWithRecheck). 정지하면 지점 input-focus 가 오류에 남는다.
    $front = [bool](Invoke-KitRaiseWithRecheck -Hwnd $Hwnd -Title $Title -Provider $Provider -Site 'input-focus')
    if (-not $front) {
        # 사람이 창을 눌러 준 것은 키보드·마우스 사용으로 잡히므로, 손을 뗄 때까지 기다려 사람 손 감지 기준을 다시 잡는다(방 열기·내보내기의 Wait-KakaoFrontBeforeKey 와 같은 순서).
        # 손 떼기를 확인할 장치가 없으면 건너뛰지 않고 키 없이 멈춘다.
        if (-not $Provider.ContainsKey('WaitIdle')) { throw (New-KitError -Key 'send.noInputFocus' -ExitCode 2) }
        [void](& $Provider.WaitForeground $Hwnd)
        [void](& $Provider.WaitIdle)
    }
    $start = [long](& $Provider.NowMs)
    while ($true) {
        $focused = $false
        try {
            $seen = @(& $Provider.HasFocus $Hwnd)
            $focused = ($seen.Count -eq 1 -and $seen[0] -is [bool] -and $seen[0] -eq $true)
        }
        catch { $focused = $false }
        if ($focused) { return $true }
        if (([long](& $Provider.NowMs) - $start) -ge $script:SendFocusWaitMs) { throw (New-KitError -Key 'send.noInputFocus' -ExitCode 2) }
        & $Provider.Sleep $script:SendFocusPollMs
    }
}

function Get-DefaultFocusProvider {
    return @{
        Raise          = { param($hwnd, $title) Set-KakaoWindowFront -Hwnd ([long]$hwnd) -ExpectedTitle $title }
        WaitForeground = { param($hwnd) [void](Wait-KakaoForeground -Hwnd ([long]$hwnd)) }
        WaitIdle       = { Wait-UserIdle -Seconds 2 -TimeoutSeconds 10 }
        HasFocus      = { param($hwnd) Get-KakaoInputFocus -Hwnd ([long]$hwnd) }
        # 올리기가 3번 실패했을 때 맨 앞에 무엇이 있는지 읽기만 한다(비대화 모드에서 작은 창을 기다릴지 판단). 제목은 기록하지 않는다.
        FrontInfo      = { Get-KakaoFrontInfo }
        RoomPid        = { param($hwnd) Get-KakaoWindowProcessId -Hwnd ([long]$hwnd) }
        MainHwnd       = { $m = @(Get-KakaoWindows | Where-Object { [string]$_.Title -ceq '카카오톡' }); if ($m.Count -eq 1) { [long]$m[0].Hwnd } else { [long]0 } }
        RoomEnabled    = { param($hwnd) Test-KakaoWindowEnabled -Hwnd ([long]$hwnd) }
        NowMs          = { [long]([System.Diagnostics.Stopwatch]::GetTimestamp() * 1000 / [System.Diagnostics.Stopwatch]::Frequency) }
        Sleep          = { param($ms) Start-Sleep -Milliseconds ([int]$ms) }
    }
}

# 실제 부품 묶음. 시험은 이 묶음을 가짜로 바꿔 끼운다(Room.ps1 의 제공자와 같은 방식).
function Get-DefaultSendProvider {
    $ErrorActionPreference = 'Stop'
    return @{
        # 두 조건(VerifySent 구현, 사용자 승인)이 모두 채워질 때만 참이다. 2026-12-15 사용자 승인으로 둘 다 참이다(Get-SendUnmetReadyConditions). 이것만으로는 보내지 않고, 뒤따르는 가드가 모두 통과해야 한다.
        Ready      = { @(Get-SendUnmetReadyConditions).Count -eq 0 }
        Mode       = { Get-KitMode }
        # 보내기를 시작할 때 기록에 남길 카카오톡 버전(읽기만). 읽지 못하거나 레지스트리·실행 파일 값이 다르면 'unknown'.
        KakaoVersion = { $info = Get-KakaoInstallInfo; if ($null -ne $info -and -not [string]::IsNullOrWhiteSpace([string]$info.Version)) { [string]$info.Version } else { 'unknown' } }
        Now        = { [datetime]::UtcNow }
        # 명령 계층이 Enter-KitLock 으로 잡은 실행 잠금을 이 프로세스가 쥐고 있는가.
        LockHeld   = { $null -ne $script:KitLockMutex }
        OpenRoom   = { param($name, $caller) Open-KakaoRoom -Name $name -Caller $caller -Action 'send' }
        # 입력란을 읽기만 해서 empty / draft / unknown 을 돌려준다(키·클릭·쓰기 없음). 읽지 못하면 unknown 이다.
        ReadInputState = { param($hwnd, $title) Get-KakaoInputState -Hwnd ([long]$hwnd) }
        # 관찰 전용 읽기(시간 상한 있음, 한 낱말만 돌려줌). 보내기 판정에 쓰지 않는다.
        ReadInputObserve = { param($hwnd, $timeoutMs) Read-InputBoxObserved -Hwnd ([long]$hwnd) -TimeoutMs ([int]$timeoutMs) }
        # 사람에게 "입력란이 비었습니까?"를 묻는다. 사람이 키보드 앞에 있을 때만 통과하고, y/Y 만 "예"다(그 밖의 모든 답은 "아니오").
        # 카카오톡은 방 창을 닫았다 열어도 쓰다 만 글을 남기고(2026-11-14 시험), 키트는 지우는 키를 쓸 수 없어서 비어 있는지 스스로 알 수 없다.
        ConfirmInputEmpty = { param($title)
            Assert-HumanPath -Human
            $answer = Read-Host (Get-Msg -Key 'send.askEmpty' -FormatArgs @($title))
            return (Test-KitTypedWord $answer 'y', 'Y') }
        # 사람에게 물은 뒤에는 키보드 사용 기준이 어긋나므로(답을 친 것이 "사람 손"으로 잡힌다) 다시 손이 떨어질 때까지 기다려 기준을 잡는다.
        WaitIdle   = { Wait-UserIdle -Seconds 2 -TimeoutSeconds 10 }
        # 클릭 없이 입력란 포커스를 읽어 확인한다(Confirm-InputFocus). 확인되지 않으면 입력 0 으로 멈춘다.
        FocusInput = { param($hwnd, $title) [void](Confirm-InputFocus -Hwnd ([long]$hwnd) -Title $title) }
        # 블록을 닫지 않는다(클로저 금지): 닫힌 블록은 전역 함수만 보여서 스크립트 안에서 불러온 실제 실행에서 Send-KeyCombo 를 못 찾는다(S5 에서 확인).
        # $progress.KeysSent 는 Ctrl+V 가 실제로 나간 뒤에만 참이 된다. 그 전에 멈추면 "실패", 그 뒤에 멈추면 "불명"이다.
        # $progress.ActionStarted 는 붙여넣기 동작이 시작됐는지다. 거짓이면(클립보드 준비에서 멈춤, 예: 이미지가 들어 있음) 키가 확실히 하나도 안 나갔다.
        # KeysSent 가 거짓인 것만으로는 확실하지 않다: 키 입력이 일부만 들어가고 오류가 날 수 있다.
        PasteEnter = { param($hwnd, $text, $title, $progress)
            $settleMs = $script:SendSettleMs
            $progress.ActionStarted = $false
            Use-TextClipboard -Text $text -Action {
                # 늦었으면 아직 아무 키도 안 나갔으므로 ActionStarted 를 거짓으로 둔 채 멈춘다(같은 글 차단이 풀린다).
                if (-not (Test-SendKeyWithinDeadline -Timer $progress['KeyTimer'])) { throw (New-KitError -Key 'send.keyTooLate' -ExitCode 2) }
                $progress.ActionStarted = $true
                # 키 함수는 창을 다시 올리고 확인하느라 시간이 걸릴 수 있어, 키를 보내는 바로 앞에서 한 번 더 확인한다(-FinalCheck).
                # 블록을 닫지 않는다(클로저 금지, 위와 같은 이유): $progress 는 부르는 쪽 범위에서 찾는다.
                Send-KeyCombo -Hwnd $hwnd -Keys 'Ctrl+V' -ExpectedTitle $title -FinalCheck {
                    if (-not (Test-SendKeyWithinDeadline -Timer $progress['KeyTimer'])) { $progress.ActionStarted = $false; throw (New-KitError -Key 'send.keyTooLate' -ExitCode 2) } }
                $progress.KeysSent = $true
                try {
                    # 붙여넣기 뒤에 늦었으면 Enter 를 누르지 않는다. 글이 입력란에 남을 수 있어 경고한다.
                    $enterCheck = {
                        if (-not (Test-SendKeyWithinDeadline -Timer $progress['KeyTimer'])) {
                            Add-KitWarning -Warning (Get-Msg -Key 'send.enterTooLate') -Key 'send.enterTooLate'
                            throw (New-KitError -Key 'send.enterTooLate' -ExitCode 2)
                        } }
                    & $enterCheck
                    Send-KeyCombo -Hwnd $hwnd -Keys 'Enter' -ExpectedTitle $title -FinalCheck $enterCheck
                }
                finally { Start-Sleep -Milliseconds $settleMs }
            } }
        # 키를 하나도 보내기 전에 방의 대화 목록을 읽어 둔다(보낸 뒤 목록과 비교할 기준). 메시지 목록은 $script:SendExporter 가 준다.
        # 내보내기 제공자가 없으면(시험이 끼우지 않았고 명령 계층도 연결하지 않음) 던진다: 보낸 뒤 확인할 수 없는 채로 보내지 않는다.
        # 내보내기 제공자는 (방 이름, $since) 를 받는다. 보내기 전 읽기는 $since 로 $null 을, 보낸 뒤 읽기(VerifySent)는 보낸 분을 넘긴다.
        # 기본 내보내기(Get-DefaultSendExporter)는 $since 를 쓰지 않고 항상 방의 전체 목록을 준다. 시각 조건은 Confirm-SentMessage 가 마지막 새 글에만 건다.
        # 블록을 닫지 않는다(클로저 금지, 위와 같은 이유).
        ReadBaseline = { param($room)
            if ($script:SendExporter -isnot [scriptblock]) { throw (New-KitError -Key 'send.baselineFailed' -ExitCode 2) }
            & $script:SendExporter $room $null }
        # 보낸 글이 방에 나타났는지 확인하는 판정(Confirm-SentMessage). 보낸 뒤 목록은 $script:SendExporter 가 주고, 보내기 전 목록($baseline)은 ReadBaseline 이 읽어 둔 것이다.
        # 확인됨은 보낸 뒤 목록이 보내기 전 목록에서 정확히 1개(보낸 글)만 늘었을 때뿐이다. 한 번의 내보내기만으로는 확인되지 않는다.
        # 블록을 닫지 않는다(클로저 금지, 위와 같은 이유).
        VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline)
            $cfgRoom = Find-Room -Config (Get-KitConfig) -Name $room
            $self = ($null -ne $cfgRoom -and $cfgRoom.selfOnly -is [bool] -and $cfgRoom.selfOnly -eq $true)
            Confirm-SentMessage -Room $room -Text $text -Since $sentAt -SelfOnly $self -Export $script:SendExporter -Baseline $baseline }
        CloseRoom  = { param($opened, $preClose) if ($null -ne $preClose) { [void](Close-KitOpenedWindow -Opened $opened -PreClose $preClose) } else { [void](Close-KitOpenedWindow -Opened $opened) } }
        # 방 재순환(Invoke-KitRoomRecycleOnce)이 읽기만 하는 장치: 창 목록·맨 앞 창·프로세스 번호·메인 창·시계·쉼. 키·클릭 없음.
        Windows    = { Get-KakaoWindows }
        # 숨은 창까지 센 전체 창 목록(창이 정말 사라졌는지 확인용). 열거에 실패하면 던진다. 읽기만.
        AllWindows = { Get-KakaoWindowHandlesStrict }
        # 마지막 키 뒤로 사람이 키보드·마우스에 손댔는지(읽기만). 손댔거나 알 수 없으면 거짓.
        InputUntouched = { try { Assert-NoUserInterference -Provider (Get-DefaultInputProvider); $true } catch { $false } }
        FrontInfo  = { Get-KakaoFrontInfo }
        RoomPid    = { param($hwnd) Get-KakaoWindowProcessId -Hwnd ([long]$hwnd) }
        MainHwnd   = { $m = @(Get-KakaoWindows | Where-Object { [string]$_.Title -ceq '카카오톡' }); if ($m.Count -eq 1) { [long]$m[0].Hwnd } else { [long]0 } }
        NowMs      = { [long]([System.Diagnostics.Stopwatch]::GetTimestamp() * 1000 / [System.Diagnostics.Stopwatch]::Frequency) }
        Sleep      = { param($ms) Start-Sleep -Milliseconds ([int]$ms) }
    }
}

# 보낼 글 검사: 눈에 보이는 글자가 있어야 하고(공백·보이지 않는 글자뿐이면 거절), 1000자 이하이고(UTF-16 단위로 센다, 이모지는 2),
# 탭·줄바꿈 말고 조작 문자(C0·C1, 줄/문단 구분자, 글자 방향 조작)가 없을 것. 이모지 이음 글자(U+200D 등)는 허용한다.
function Assert-SendTextValid {
    param([AllowNull()][AllowEmptyString()][string]$Text)
    $ErrorActionPreference = 'Stop'
    if ($null -eq $Text -or $Text.Length -gt $script:SendMaxLength) { throw (New-KitError -Key 'send.textInvalid' -ExitCode 1) }
    $visible = $Text -replace '[\s​-‍⁠﻿]', ''
    if ($visible.Length -eq 0 -or $Text -match '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F  ‪-‮⁦-⁩]') {
        throw (New-KitError -Key 'send.textInvalid' -ExitCode 1)
    }
    # 짝이 없는 서로게이트(깨진 UTF-16)는 클립보드를 거치며 다른 글자로 바뀌거나 깨질 수 있어 거절한다. 정상적인 이모지 짝은 통과한다.
    if ($Text -match '[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]') {
        throw (New-KitError -Key 'send.textInvalid' -ExitCode 1)
    }
}

function Get-SendStatePath {
    return (Resolve-KitStorePath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state', 'send-state.json')))
}

# 보내기 기록 파일에 연결(링크)이 있거나 확인하지 못하면 멈춘다(연결 너머를 읽어 보호가 비거나 거기에 쓰지 않게). 파일을 지우거나 옮기지 않는다.
# 읽고 쓰는 함수의 try 앞에서 부른다: 저장 실패 처리가 이 이유를 다른 이유로 바꾸지 않게 한다.
function Assert-SendStoreNoLink {
    param([string[]]$Paths)
    $ErrorActionPreference = 'Stop'
    $state = Get-KitStoreLinkSummary -Paths $Paths
    if ($state -ceq 'link') { throw (New-KitError -Key 'send.storeLinked' -ExitCode 3) }
    if ($state -cne 'none') { throw (New-KitError -Key 'send.storeUnverified' -ExitCode 3) }
}

# 데이터 폴더가 드라이브 문자로 시작하는 전체 경로가 아니면(상대, C:이름, \이름, PowerShell 드라이브 등) 설정·기록이 보는 곳이 서로 달라질 수 있어
# 설정을 읽기 전에 멈춘다. 파일에 닿지 않고 경로 글자만 본다.
function Assert-SendDataDirFull {
    $ErrorActionPreference = 'Stop'
    if ([string](Get-KitPaths).DataDir -cnotmatch '\A[A-Za-z]:[\\/]') { throw (New-KitError -Key 'send.storeUnverified' -ExitCode 3) }
}

# 아직 키를 보내도 되는 시간인가. 타이머가 없거나 경과 시간을 읽을 수 없거나 음수이면 $false(모르면 보내지 않는다).
function Test-SendKeyWithinDeadline {
    param($Timer)
    try {
        if ($null -eq $Timer) { return $false }
        $elapsed = $Timer.Elapsed
        if ($elapsed -isnot [timespan]) { return $false }
        return ($elapsed -ge [timespan]::Zero -and $elapsed.TotalSeconds -le $script:SendKeyDeadlineSeconds)
    }
    catch { return $false }
}

# 방 이름과 글(줄바꿈·줄 끝 공백 차이는 같은 글로 본다. 보낸 글 확인과 같은 기준)의 한 방향 지문. 기록 파일에 방 이름·본문을 남기지 않으려고 지문만 쓴다.
function Get-SendRepeatKey {
    param([string]$Room, [AllowNull()][AllowEmptyString()][string]$Text)
    $norm = ConvertTo-ComparableMessageText -Text $Text
    if ($null -eq $norm) { $norm = '' }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(([string]$Room) + "`n" + $norm)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = $sha.ComputeHash($bytes) } finally { $sha.Dispose() }
    return (($hash | ForEach-Object { $_.ToString('x2') }) -join '')
}

# 마지막 시도 시각과 최근 시도(번호, 같은 글 지문 key, 시각 at). 파일이 없으면 빈 기록. 있는데 읽을 수 없거나 모양이 틀리면 멈춘다(모르면 보내지 않는다).
# key 와 at 은 둘 다 있거나 둘 다 없어야 한다(옛 기록에는 둘 다 없고, 그런 시도는 "같은 글 확인"에서 빠질 뿐 읽기는 된다).
# 본 파일은 없고 임시 파일(.tmp)만 있으면 교체 도중 멈춘 흔적일 수 있어 기록이 사라진 것으로 보고 멈춘다.
function Read-SendState {
    $ErrorActionPreference = 'Stop'
    $path = Get-SendStatePath
    Assert-SendStoreNoLink @($path, ($path + '.tmp'))
    $empty = [pscustomobject]@{ LastAttemptUtc = $null; Attempts = @(); Entries = @() }
    if (-not (Test-Path -LiteralPath $path)) {
        if (Test-Path -LiteralPath ($path + '.tmp')) { throw (New-KitError -Key 'send.stateUnusable' -FormatArgs @($path + '.tmp') -ExitCode 2) }
        return $empty
    }
    try {
        $raw = [System.IO.File]::ReadAllText($path, (New-Object System.Text.UTF8Encoding($false)))
        $json = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $json -or $json -isnot [System.Management.Automation.PSCustomObject]) { throw 'shape' }
        $names = @($json.PSObject.Properties.Name)
        if ($names -cnotcontains 'lastAttemptUtc' -or $names -cnotcontains 'attempts') { throw 'shape' }
        $last = $null
        if ($null -ne $json.lastAttemptUtc) {
            if ($json.lastAttemptUtc -isnot [string]) { throw 'shape' }
            $last = [datetime]::Parse($json.lastAttemptUtc, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            $last = $last.ToUniversalTime()
        }
        if ($null -ne $json.attempts -and $json.attempts -isnot [System.Array]) { throw 'shape' }
        $ids = @()
        $entries = @()
        foreach ($a in @($json.attempts)) {
            if ($a -isnot [System.Management.Automation.PSCustomObject] -or $a.id -isnot [string] -or $a.id.Length -eq 0) { throw 'shape' }
            $ids += [string]$a.id
            $aNames = @($a.PSObject.Properties.Name)
            # 아는 이름(id, key, at)만 받는다. 대소문자가 바뀐 이름("Key" 등)이나 모르는 이름은 손상으로 본다(옛 기록으로 잘못 읽어 같은 글 확인에서 빠지지 않게).
            foreach ($n in $aNames) { if (@('id', 'key', 'at') -cnotcontains [string]$n) { throw 'shape' } }
            $hasKey = ($aNames -ccontains 'key')
            $hasAt = ($aNames -ccontains 'at')
            if ($hasKey -ne $hasAt) { throw 'shape' }
            $entryKey = $null; $entryAt = $null
            if ($hasKey) {
                # 시각은 이 키트가 쓰는 모양(UTC, 소수 7자리, Z) 그대로만 받는다. 다른 날짜 모양을 넓게 해석하지 않는다.
                if ($a.key -isnot [string] -or $a.key -cnotmatch '\A[0-9a-f]{64}\z' -or $a.at -isnot [string] -or $a.at -cnotmatch '\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}Z\z') { throw 'shape' }
                $entryKey = [string]$a.key
                $entryAt = ([datetime]::Parse($a.at, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)).ToUniversalTime()
            }
            $entries += [pscustomobject]@{ Id = [string]$a.id; Key = $entryKey; At = $entryAt }
        }
        return [pscustomobject]@{ LastAttemptUtc = $last; Attempts = @($ids); Entries = @($entries) }
    }
    catch { throw (New-KitError -Key 'send.stateUnusable' -FormatArgs @($path) -ExitCode 2) }
}

# 기록을 임시 파일에 쓴 뒤 교체한다. 기존 파일이 있으면 File.Replace(한 번에 교체)를 쓴다: Move-Item -Force 는 먼저 지우고 옮겨서
# 그 사이에 멈추면 기록이 사라진다. 쓰지 못하면 멈춘다(기록 없이 보내지 않는다).
function Save-SendState {
    param([Parameter(Mandatory)][datetime]$LastAttemptUtc, [Parameter(Mandatory)][object[]]$Entries)
    $ErrorActionPreference = 'Stop'
    $path = Get-SendStatePath
    Assert-SendStoreNoLink @($path, ($path + '.tmp'))
    $step = 'write-temp'
    try {
        $dir = Split-Path -Parent $path
        $newDataDir = -not (Test-Path -LiteralPath (Get-KitPaths).DataDir)
        $newState = -not [System.IO.File]::Exists($path)
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $keep = @($Entries | Select-Object -Last $script:SendAttemptKeep)
        $attempts = @($keep | ForEach-Object {
            $o = [ordered]@{ id = [string]$_.Id }
            if ($null -ne $_.Key) { $o['key'] = [string]$_.Key; $o['at'] = ([datetime]$_.At).ToUniversalTime().ToString('o', [System.Globalization.CultureInfo]::InvariantCulture) }
            $o })
        $doc = [ordered]@{ lastAttemptUtc = $LastAttemptUtc.ToUniversalTime().ToString('o', [System.Globalization.CultureInfo]::InvariantCulture); attempts = $attempts }
        $json = ConvertTo-Json -InputObject $doc -Depth 4
        $tmp = $path + '.tmp'
        [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
        # 바꿔 넣기(원본이 없으면 옮기기)와 "다른 프로그램이 잠깐 잡은 경우"의 짧은 재시도는 Config.ps1 의 Move-KitTempIntoPlace 가 한다.
        $step = 'replace'
        Move-KitTempIntoPlace -Temp $tmp -Target $path -Area 'send-state'
        if ($newState) { Add-KitManifestItem -Item 'send-state' -CreatedDataDir $newDataDir }
    }
    catch {
        if (Get-Command Write-KitSaveFailure -ErrorAction SilentlyContinue) { try { Write-KitSaveFailure -Area 'send-state' -Step $step -Exception $_.Exception } catch { } }
        throw (New-KitError -Key 'send.stateUnusable' -FormatArgs @($path) -ExitCode 2)
    }
}

# 방별 미해결 시도 표시(state\send-unresolved.json). 불명·진행 중·응답 유실인 시도가 남은 방에는 AI 가 다시 보내지 못하게 막는다.
# 방 이름과 본문은 적지 않는다(방 지문만). 표시는 쓸 때마다 새 mark 를 받고, 지울 때는 mark 로만 고른다.
# 표시를 지우는 길은 둘뿐이다: 확인됨 결과가 화면에 나간 직후(Clear-SendUnresolvedAfterOutput)와 사람이 치는 kakao send resolve.
function Get-SendUnresolvedPath { return (Resolve-KitStorePath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state', 'send-unresolved.json'))) }

function Get-SendRoomKey {
    param([Parameter(Mandatory)][string]$Room)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes("room`n" + $Room)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = $sha.ComputeHash($bytes) } finally { $sha.Dispose() }
    return (($hash | ForEach-Object { $_.ToString('x2') }) -join '')
}

# 표시 파일의 글자를 변환 전에 본다. PS 5.1 ConvertFrom-Json 은 같은 키가 두 번 있으면 뒤의 것만 남기고 작은따옴표·따옴표 없는 키도 받으므로,
# 뒤에 붙은 빈 목록이 잠금을 지울 수 있다. 키트가 쓰는 모양(큰따옴표 글자·숫자·괄호, 역슬래시 0, 한 객체에 같은 키 0)이 아니면 거짓이다.
function Test-SendUnresolvedRaw {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Raw)
    if ($Raw.IndexOf('\') -ge 0) { return $false }
    if ([regex]::Replace($Raw, '"[^"]*"', '') -cnotmatch '\A[\s{}\[\]:,0-9]*\z') { return $false }
    $open = New-Object System.Collections.Stack
    foreach ($token in [regex]::Matches($Raw, '("[^"]*")(\s*:)?|[{}]')) {
        if ($token.Value -ceq '{') { $open.Push((New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase))) }
        elseif ($token.Value -ceq '}') { if ($open.Count -eq 0) { return $false }; [void]$open.Pop() }
        elseif ($token.Groups[2].Success) { if ($open.Count -eq 0 -or -not $open.Peek().Add($token.Groups[1].Value)) { return $false } }
    }
    return $true
}

# 표시 목록. 파일이 없으면 빈 목록이고, 읽을 수 없거나 모양이 틀리거나 임시 파일만 남았으면 멈춘다(모르면 보내지 않는다).
function Read-SendUnresolved {
    $ErrorActionPreference = 'Stop'
    $path = Get-SendUnresolvedPath
    Assert-SendStoreNoLink @($path, ($path + '.tmp'))
    if (-not (Test-Path -LiteralPath $path)) {
        if (Test-Path -LiteralPath ($path + '.tmp')) { throw (New-KitError -Key 'send.stateUnusable' -FormatArgs @($path + '.tmp') -ExitCode 2) }
        return @()
    }
    try {
        $raw = [System.IO.File]::ReadAllText($path, (New-Object System.Text.UTF8Encoding($false)))
        if (-not (Test-SendUnresolvedRaw -Raw $raw)) { throw 'shape' }
        $json = $raw | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $json -or $json -isnot [System.Management.Automation.PSCustomObject]) { throw 'shape' }
        if ((@($json.PSObject.Properties.Name) -join ',') -cne 'schemaVersion,unresolved') { throw 'shape' }
        if ($json.schemaVersion -isnot [int] -or $json.schemaVersion -ne 1 -or $json.unresolved -isnot [System.Array]) { throw 'shape' }
        $list = @()
        # 해제와 확인됨 뒤 지우기는 mark 로 지운다. 같은 mark 가 둘이면 다른 방까지 풀리므로 파일 전체를 쓰지 않는다.
        $marks = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
        foreach ($e in @($json.unresolved)) {
            if ($e -isnot [System.Management.Automation.PSCustomObject]) { throw 'shape' }
            if ((@($e.PSObject.Properties.Name) -join ',') -cne 'id,room,at,mark') { throw 'shape' }
            if ($e.id -isnot [string] -or $e.id -cnotmatch '\A[A-Za-z0-9_-]{1,64}\z') { throw 'shape' }
            if ($e.room -isnot [string] -or $e.room -cnotmatch '\A[0-9a-f]{64}\z') { throw 'shape' }
            if ($e.at -isnot [string] -or $e.at -cnotmatch '\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}Z\z') { throw 'shape' }
            if ($e.mark -isnot [string] -or $e.mark -cnotmatch '\A[0-9a-f]{32}\z') { throw 'shape' }
            if (-not $marks.Add($e.mark)) { throw 'shape' }
            $list += [pscustomobject]@{ Id = [string]$e.id; Room = [string]$e.room; At = [string]$e.at; Mark = [string]$e.mark }
        }
        return $list
    }
    catch { throw (New-KitError -Key 'send.stateUnusable' -FormatArgs @($path) -ExitCode 2) }
}

# 표시 목록 전체를 바꿔 쓴다. 반드시 실행 잠금 안에서, 방금 읽은 목록으로 부른다. 쓰지 못하면 멈춘다.
function Save-SendUnresolved {
    param([AllowEmptyCollection()][object[]]$Entries = @())
    $ErrorActionPreference = 'Stop'
    $path = Get-SendUnresolvedPath
    Assert-SendStoreNoLink @($path, ($path + '.tmp'))
    $step = 'write-temp'
    try {
        $dir = Split-Path -Parent $path
        $newDataDir = -not (Test-Path -LiteralPath (Get-KitPaths).DataDir)
        $newFile = -not [System.IO.File]::Exists($path)
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $items = @($Entries | ForEach-Object { [ordered]@{ id = [string]$_.Id; room = [string]$_.Room; at = [string]$_.At; mark = [string]$_.Mark } })
        $json = ConvertTo-Json -InputObject ([ordered]@{ schemaVersion = 1; unresolved = $items }) -Depth 4
        $tmp = $path + '.tmp'
        [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
        $step = 'replace'
        Move-KitTempIntoPlace -Temp $tmp -Target $path -Area 'send-unresolved'
        if ($newFile) { Add-KitManifestItem -Item 'send-unresolved' -CreatedDataDir $newDataDir }
    }
    catch {
        if (Get-Command Write-KitSaveFailure -ErrorAction SilentlyContinue) { try { Write-KitSaveFailure -Area 'send-unresolved' -Step $step -Exception $_.Exception } catch { } }
        throw (New-KitError -Key 'send.stateUnusable' -FormatArgs @($path) -ExitCode 2)
    }
}

# 확인됨 결과가 표준 출력으로 나간 뒤에 부른다(실행 잠금 안). 이 시도가 만든 mark 하나만 지운다.
# 이미 없으면 아무것도 쓰지 않고, 읽거나 쓰지 못하면 표시를 남긴 채 기록에 한 줄만 남긴다(막힌 쪽이 안전하다).
function Clear-SendUnresolvedAfterOutput {
    param([AllowNull()][string]$Mark, [string]$AttemptId)
    if ([string]::IsNullOrEmpty($Mark)) { return }
    try {
        $all = @(Read-SendUnresolved)
        $rest = @($all | Where-Object { $_.Mark -cne $Mark })
        if ($rest.Count -eq $all.Count) { return }
        Save-SendUnresolved -Entries $rest
    }
    catch { Write-KitLog -Level 'warn' -Command 'send' -Room '-' -Result ('unresolvedClearSkipped id={0}' -f $AttemptId) }
}

# 한 방에 한 글을 보낸다. 키가 나가기 전의 모든 검사는 "하나라도 틀리면 입력 0"이다.
#   -Caller         : human 또는 ai. 반드시 정확히 써야 한다(기본값 없음): 빠뜨린 호출이 사람 권한을 얻으면 안 되기 때문이다.
#   -DryRun         : 검사만 하고 미리보기 결과를 돌려준다(입력·기록 없음).
#   -Yes            : 실제로 보내는 데 필요한 확인. 없으면 거절한다.
#   -AllowUnverified: 시험 안 한 카카오톡 버전에서도 보내기를 허용한다. 사람만 쓸 수 있다.
#   -AttemptId      : 시도 번호(영문·숫자·밑줄·붙임표 64자 이내). 같은 번호로 다시 보낼 수 없다. AI 호출에는 반드시 필요하다:
#                     번호가 없으면 같은 명령을 다시 실행했을 때 중복 전송을 막을 수 없다. 사람 호출은 없으면 새로 만든다.
function Send-KakaoMessage {
    param(
        [string]$Room,
        [AllowNull()][AllowEmptyString()][string]$Text,
        [string]$Caller,
        [switch]$DryRun,
        [switch]$Yes,
        [switch]$AllowUnverified,
        [string]$AttemptId,
        [hashtable]$Provider,
        [switch]$HideRoom
    )
    $ErrorActionPreference = 'Stop'
    if (-not $Provider) { $Provider = Get-DefaultSendProvider }

    # 기록에 남길 방 이름. 방 권한 확인을 지나기 전의 입력 글자는 어느 방인지 모르는 글자이므로 남기지 않는다.
    $logRoom = '-'
    # 보낼 시도 번호를 저장하기 시작한 뒤에는 true. 이 뒤에 나는 모든 멈춤은 같은 명령을 되풀이해도 안전하다고 말할 수 없으므로 예외에 표시를 붙여 retry 를 never 로 고정한다.
    $attemptSaved = $false
    $id = $null
    try {
        # --- 입력 전의 검사(여기서 멈추면 입력 0) ---
        if ($Caller -cne 'human' -and $Caller -cne 'ai') { throw (New-KitError -Key 'send.callerRequired' -ExitCode 1) }
        Assert-SendTextValid -Text $Text
        $hasId = $PSBoundParameters.ContainsKey('AttemptId') -and -not [string]::IsNullOrEmpty($AttemptId)
        # \A ... \z: 끝에 줄바꿈이 붙은 번호("abc`n")를 통과시키지 않는다($ 는 마지막 줄바꿈 앞에서도 맞는다).
        if ($PSBoundParameters.ContainsKey('AttemptId') -and $AttemptId -cnotmatch '\A[A-Za-z0-9_-]{1,64}\z') {
            throw (New-KitError -Key 'send.attemptInvalid' -ExitCode 1)
        }
        Assert-SendDataDirFull
        if (-not [bool](& $Provider.Ready)) { throw (New-KitError -Key 'send.notReady' -ExitCode 3) }
        Assert-SendAllowedByMode -Mode ([string](& $Provider.Mode)) -AllowUnverified:$AllowUnverified -Caller $Caller
        if (-not (Test-RoomAllowed -Name $Room -Action 'send' -Caller $Caller)) {
            throw (New-KitError -Key 'room.notAllowed' -FormatArgs @($Room) -ExitCode 6)
        }
        # AI 는 사람에게 "입력란이 비었습니까?"를 물을 수 없다. 그래서 사람이 미리 "이 방에는 쓰다 만 글을 남기지 않는다"고 표시한 방에만 보낸다.
        if ($Caller -ceq 'ai' -and -not (Test-RoomNoDraft -Name $Room)) { throw (New-KitError -Key 'send.draftUnknown' -ExitCode 6) }
        # 부르는 쪽이 넘긴 글자가 아니라 설정에 저장된 방 이름을 쓴다.
        $title = [string](Find-Room -Config (Get-KitConfig) -Name $Room).name
        if (-not $HideRoom) { $logRoom = $title }

        if ($DryRun) {
            # 기록 자리를 쓸 수 없거나(사람·AI) 잠긴 방이면(AI) 미리보기도 실제 보내기와 같은 이유로 멈춘다(읽기만 한다).
            Assert-SendStoreNoLink @(Get-KitSendStoreFiles -DataDir (Get-KitPaths).DataDir)
            if ($Caller -ceq 'ai') {
                $previewKey = Get-SendRoomKey -Room $title
                if (@(Read-SendUnresolved | Where-Object { $_.Room -ceq $previewKey }).Count -gt 0) { throw (New-KitError -Key 'send.unresolvedAttempt' -ExitCode 2) }
            }
            return [pscustomobject]@{ Status = 'preview'; Sent = $false; Reason = 'dryRun'; AttemptId = $null; Room = $logRoom; Message = $null }
        }
        if (-not $Yes) { throw (New-KitError -Key 'send.confirmRequired' -ExitCode 1) }
        if ($Caller -ceq 'ai' -and -not $hasId) { throw (New-KitError -Key 'send.attemptInvalid' -ExitCode 1) }
        if (-not [bool](& $Provider.LockHeld)) { throw (New-KitError -Key 'send.lockNotHeld' -ExitCode 2) }

        # --- 간격과 시도 번호: 입력 전에 기록한다(입력 뒤에 멈춰도 같은 시도가 반복되지 않게) ---
        $now = ([datetime](& $Provider.Now)).ToUniversalTime()
        # 읽거나 쓰기 전에 기록 파일 네 개를 한꺼번에 본다(여기서 멈추면 아무것도 쓰지 않았다). 읽기와 저장은 각자 다시 본다.
        Assert-SendStoreNoLink @(Get-KitSendStoreFiles -DataDir (Get-KitPaths).DataDir)
        $state = Read-SendState
        # AI 는 이 방에 미해결 시도 표시가 하나라도 있으면 간격·번호 검사보다 먼저 멈춘다. 시간·시도 번호·건수와 무관하고 아무 파일도 쓰지 않는다.
        $roomKey = Get-SendRoomKey -Room $title
        $unresolved = @()
        if ($Caller -ceq 'ai') {
            $unresolved = @(Read-SendUnresolved)
            if (@($unresolved | Where-Object { $_.Room -ceq $roomKey }).Count -gt 0) { throw (New-KitError -Key 'send.unresolvedAttempt' -ExitCode 2) }
        }
        if ($null -ne $state.LastAttemptUtc) {
            # 시계가 거꾸로 갔으면(차이가 음수) 안전 쪽으로 너무 이르다고 본다.
            if (($now - $state.LastAttemptUtc).TotalSeconds -lt $script:SendMinIntervalSeconds) { throw (New-KitError -Key 'send.tooSoon' -ExitCode 2) }
        }
        $id = if ($hasId) { $AttemptId } else { [guid]::NewGuid().ToString('N') }
        if ($state.Attempts -ccontains $id) { throw (New-KitError -Key 'send.attemptRepeated' -ExitCode 2) }
        # 다른 방의 미해결 표시가 쓰는 번호도 다시 쓸 수 없다(최근 100건에서 밀려난 뒤에도).
        if (@($unresolved | Where-Object { $_.Id -ceq $id }).Count -gt 0) { throw (New-KitError -Key 'send.attemptRepeated' -ExitCode 2) }
        # 같은 방에 같은 글을 90초 안에 다시 보내려 하면 키를 하나도 보내지 않고 멈춘다. 기록은 바꾸지 않으므로 시도 번호도 쓰이지 않는다.
        # 시계가 거꾸로 갔으면(차이가 음수) 안전 쪽으로 "아직 90초 안"으로 본다. 옛 기록의 시도(key 없음)는 여기서 빠진다.
        # 지문(key)과 시각(at)은 키가 나가기 바로 전에 기록하고(아래), 키가 나간 뒤 시각을 한 번 더 늦춰 적는다. 그래서 90초는 "시도를 시작한 때"가 아니라
        # 키를 보낸 때부터 잰다(사람 확인이나 느린 붙여넣기가 끼어도 줄지 않는다). 지문을 적기 전에 멈춘 시도(방 열기·입력란 확인·사람 답)는 같은 글을 막지 않고,
        # 적은 뒤에는 붙여넣기 동작이 시작조차 안 한 것이 확실할 때만 되돌린다. 확실하지 않으면 계속 막는다.
        $repeatKey = Get-SendRepeatKey -Room $title -Text $Text
        foreach ($past in @($state.Entries)) {
            if ($null -ne $past.Key -and [string]::Equals([string]$past.Key, $repeatKey, [System.StringComparison]::Ordinal) -and (($now - $past.At).TotalSeconds -lt $script:SendRepeatSeconds)) {
                throw (New-KitError -Key 'send.sameTextRecent' -ExitCode 2)
            }
        }
        # 번호를 저장하기 전에 이 시도의 미해결 표시를 먼저 적는다(AI·사람 모두). 못 적으면 키도 번호 저장도 없이 멈춘다.
        if ($Caller -cne 'ai') { $unresolved = @(Read-SendUnresolved) }
        $mark = [guid]::NewGuid().ToString('N')
        $markedAt = $now.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
        Save-SendUnresolved -Entries (@($unresolved) + [pscustomobject]@{ Id = $id; Room = $roomKey; At = $markedAt; Mark = $mark })
        # 저장이 도중에 실패해도 번호가 쓰였는지 알 수 없으므로 저장을 시작하기 전에 표시한다(안전한 쪽).
        $attemptSaved = $true
        Save-SendState -LastAttemptUtc $now -Entries (@($state.Entries) + [pscustomobject]@{ Id = $id; Key = $null; At = $null })

        # 입력 전에 카카오톡 버전을 기록한다(본문 없음). 실물 결과가 어느 버전에서 나왔는지 나중에 알 수 있게 하려는 것이다.
        # 버전을 못 읽어도, 기록이 실패해도 보내기는 막지 않는다(막는 것은 위의 모드 검사 몫).
        $kakaoVersion = 'unknown'
        if ($Provider.ContainsKey('KakaoVersion')) {
            try { $readVersion = [string](& $Provider.KakaoVersion); if (-not [string]::IsNullOrWhiteSpace($readVersion)) { $kakaoVersion = $readVersion } } catch { }
        }
        Write-KitLog -Level 'info' -Command 'send' -Room $logRoom -Result ('start id={0} kakao={1}' -f $id, $kakaoVersion)

        # --- 방 열기와 입력 ---
        $opened = & $Provider.OpenRoom $title $Caller
        # 처음 연 방의 창 번호·프로세스 번호를 열자마자 적어 둔다(재순환이 닫기 전에 같은 창인지 다시 확인한다). 못 읽으면 0: 재순환이 필요해져도 닫지 않는다.
        $bind = $null
        if (Test-SendRecycleReady -Provider $Provider) {
            $bindPid = [long]0
            try { $bindPid = [long](@(& $Provider.RoomPid ([long]$opened.Hwnd))[0]) } catch { $bindPid = [long]0 }
            $bind = @{ Hwnd = [long]$opened.Hwnd; Pid = $bindPid }
        }
        $recycled = $false
        # 마지막에 닫을 방 창. 재순환이 방을 닫고 다시 열면 따라서 바뀐다(키트가 연 창만 닫는다).
        $ctx = @{ Close = $opened }
        try {
            # 이미 열려 있던 창에는 보내지 않는다: 입력란에 쓰다 만 글이 있는지 확인할 방법이 없다(설계서 13.2). 그 창은 닫지도 않는다.
            if (-not $opened.OpenedByKit) { throw (New-KitError -Key 'send.alreadyOpen' -ExitCode 2) }
            # 입력란을 읽어서 쓰다 만 글이 보이면 사람·AI 모두 키를 하나도 보내지 않고 멈춘다. 못 읽으면(unknown) 이 확인만 건너뛰고 아래 확인은 그대로 한다.
            # 사람이 보내면 방을 연 뒤 사람에게 비었는지 묻는다(Assert-SendBoxClear).
            $inputStates = @((Assert-SendBoxClear -Provider $Provider -Opened $opened -Title $title -Caller $Caller).States)
            # 기준 내보내기 전의 창 목록(숨은 창 포함 엄격 목록: 이미 있던 숨은 소유 창을 새 완료 창으로 오판하지 않으려는 것. 열거 실패=목록 없음). 완료 창이 이때 없던 새 창인지 가리는 데 쓴다. 읽을 수 없거나 재순환을 쓸 수 없는 제공자면 $null: 재순환 없이 기존 동작이다.
            $beforeBaseline = $null
            if (Test-SendRecycleReady -Provider $Provider) {
                try { $beforeBaseline = @(@(& $Provider.AllWindows) | ForEach-Object { [long]$_.Hwnd }) } catch { $beforeBaseline = $null }
            }
            # 보낼 글을 입력하기 전에 방의 대화 목록을 읽어 둔다. 보낸 뒤 목록과 비교해야만 확인됨이 되기 때문이다(한 번의 내보내기로는 확인하지 않는다).
            # 주의: 목록을 읽는 일 자체가 내보내기라서 Ctrl+S·붙여넣기·Enter 를 쓴다(글 입력 키가 아니다). 저장 창이 닫힌 뒤 입력란 포커스가 돌아오는지는 실제 카카오톡에서 확인하지 못했다(돌아오지 않으면 바로 아래 FocusInput 의 포커스 확인이 키 0 으로 멈춘다: 시험 'regain focus').
            # 읽지 못하거나 읽는 장치가 없으면 키를 하나도 보내지 않고 멈춘다(보낸 뒤 확인할 수 없는 채로 보내면 같은 글을 다시 보내게 된다).
            # 같은 글 지문은 아직 기록하기 전이라 이 멈춤은 같은 글을 막지 않는다. 키트가 내는 멈춤(사람 손 감지, 창 확인 등)은 그 이유 그대로 알린다.
            $baseline = $null
            if ($Provider.ContainsKey('ReadBaseline')) {
                try { $baseline = @(& $Provider.ReadBaseline $title) }
                catch { if ($_.Exception -is [KakaoKitException]) { throw }; $baseline = $null }
            }
            if ($baseline -isnot [array]) { throw (New-KitError -Key 'send.baselineFailed' -ExitCode 2) }
            # @() 로 감싸면 $null 이나 글자 하나도 "1개짜리 목록"이 되므로, 항목이 모두 메시지 객체일 때만 읽은 것으로 본다(아니면 키 0 으로 멈춤).
            foreach ($item in $baseline) {
                if ($null -eq $item -or $item -is [string] -or $item -is [ValueType]) { throw (New-KitError -Key 'send.baselineFailed' -ExitCode 2) }
            }
            # 기준 내보내기가 남긴 "내보내기 완료" 창이 맨 앞을 잡고 있으면(이 방 소유의 새 작은 창) 입력란 확인이 30초를 기다려도 소용없다: 완료 창은 방 창이 닫힐 때 같이 사라진다.
            # 키트가 연 방일 때만(위에서 보장) 방을 한 번 닫고 다시 연다. 다시 연 뒤에는 입력란 확인·포커스·붙여넣기 직전 확인을 처음과 똑같이 거친다. 재순환 뒤에 키 제한 타이머가 켜진다.
            # 기준 목록은 재순환 전에 읽은 그대로 쓴다(새로 내보내면 또 완료 창이 남는다). 그 사이 도착한 글은 보낸 뒤 목록에서 "더 늘어남"이라 확인됨이 되지 않고 불명이 된다(안전한 쪽).
            if ($null -ne $beforeBaseline) {
                $leftover = Get-SendRecyclePopup -Provider $Provider -Hwnd ([long]$opened.Hwnd) -BeforeHwnds $beforeBaseline
                if ($null -ne $leftover) {
                    $preKind = Get-SendBoxStateKind -States $inputStates
                    $opened = Invoke-KitRoomRecycleOnce -Provider $Provider -Opened $opened -Title $title -Caller $Caller -Popup $leftover -Ctx $ctx -Bind $bind -BeforeHwnds $beforeBaseline
                    $recycled = $true
                    $inputStates = @((Assert-SendBoxClear -Provider $Provider -Opened $opened -Title $title -Caller $Caller).States)
                    # 재열기 전에 분명히 비어 있다고 읽었다면 재열기 뒤에도 분명히 비어 있어야 한다(못 읽거나 애매하면 멈춘다). 전후 근거를 모두 지킨다: 둘 중 하나라도 비었다고 읽었으면 붙여넣기 직전 확인도 비었어야 한다.
                    $postKind = Get-SendBoxStateKind -States $inputStates
                    if ($preKind -ceq 'empty' -and $postKind -cne 'empty') { throw (New-KitError -Key 'send.draftRecheck' -ExitCode 2) }
                }
            }
            [void](& $Provider.FocusInput ([long]$opened.Hwnd) $title)

            # 붙여넣기 바로 전에 입력란을 한 번 더 읽는다(K-071 검토). 처음 확인 뒤 사람 답을 기다리고(WaitIdle) 기준 목록을 읽는 동안 입력란에 새 글이 생길 수 있고,
            # 포커스 확인만으로는 그 글을 알 수 없다. draft 가 보이면 사람·AI 모두 키 0 으로 멈춘다. 처음에 분명히 비어 있다고 읽었다면 이번에도 분명히 비어 있어야 한다:
            # 못 읽거나 애매하거나 던지면 멈춘다. 처음에도 못 읽었던(unknown) 환경은 그 확인만 건너뛰는 기존 약속을 그대로 두되, draft 가 보이면 멈춘다.
            # 같은 글 지문은 아직 기록하기 전이라 이 멈춤은 같은 글을 막지 않는다.
            $firstKind = Get-SendBoxStateKind -States $inputStates
            $recheckStates = $null
            try { $recheckStates = @(& $Provider.ReadInputState ([long]$opened.Hwnd) $title) } catch { $recheckStates = $null }
            $recheckKind = if ($null -eq $recheckStates) { 'unreadable' } else { Get-SendBoxStateKind -States $recheckStates }
            if ($recheckKind -ceq 'draft') { throw (New-KitError -Key 'send.draftFound' -ExitCode 2) }
            if ($firstKind -ceq 'empty' -and $recheckKind -cne 'empty') { throw (New-KitError -Key 'send.draftRecheck' -ExitCode 2) }

            # 키가 하나라도 나갔으면 중간에 멈춰도 오류가 아니라 '불명'이고 다시 시도하지 않는다. 하나도 안 나갔으면 "실패"(예외)다.
            # 보낸 분(내보낸 시각은 지역 시각의 분 단위). 키가 나가기 바로 전에 잡는다.
            # 키를 보낼 수 있는 시간은 여기서부터 잰다. 기록할 시각을 읽기 전에 타이머를 켜야 잰 시간이 실제보다 짧아지지 않는다.
            $keyTimer = if ($Provider.ContainsKey('NewKeyTimer')) { & $Provider.NewKeyTimer } else { [System.Diagnostics.Stopwatch]::StartNew() }
            $keyTimeUtc = ([datetime](& $Provider.Now)).ToUniversalTime()
            $sentAt = $keyTimeUtc.ToLocalTime()
            # 아래에서 늦춰 적는 것은 같은 글 시각(at)뿐이다. 2초 간격의 기준(lastAttemptUtc)은 시도 시작 시각($now) 그대로 둔다:
            # 보내는 중에 시계가 잠깐 앞섰다가 보정돼도 다른 글까지 막지 않게 하려는 것이다.
            # 같은 글 시각은 뒤로 가지 않는다: 시도 중에 시계가 거꾸로 가면 더 늦은 시각(시작 시각)을 쓴다.
            $recordTime = if ($keyTimeUtc -lt $now) { $now } else { $keyTimeUtc }
            # 같은 글 지문과 시각을 여기서 기록한다(키가 나가기 전). 기록하지 못하면 키를 하나도 보내지 않고 멈춘다.
            Save-SendState -LastAttemptUtc $now -Entries (@($state.Entries) + [pscustomobject]@{ Id = $id; Key = $repeatKey; At = $recordTime })
            $progress = @{ KeysSent = $false; KeyTimer = $keyTimer }
            $interrupted = $false
            try { [void](& $Provider.PasteEnter ([long]$opened.Hwnd) $Text $title $progress) }
            catch {
                if (-not $progress.KeysSent) {
                    # 붙여넣기 동작이 시작조차 안 했다고 분명히(진짜 거짓) 알려 준 때만 지문을 되돌린다. 시도 번호는 쓴 것으로 남긴다.
                    # 되돌리지 못하면 막힌 채로 두고(안전 쪽) 원래 오류를 그대로 알린다.
                    if ($progress.ContainsKey('ActionStarted') -and $progress['ActionStarted'] -is [bool] -and $progress['ActionStarted'] -eq $false) {
                        try { Save-SendState -LastAttemptUtc $now -Entries (@($state.Entries) + [pscustomobject]@{ Id = $id; Key = $null; At = $null }) } catch { }
                    }
                    throw
                }
                $interrupted = $true
            }

            # 키가 나갔으니 같은 글 시각을 지금으로 늦춰 적는다. 적지 못해도 앞 기록이 남아 있고, 키는 이미 나갔으므로 결과는 그대로 알리고 기록에만 남긴다.
            try {
                $afterUtc = ([datetime](& $Provider.Now)).ToUniversalTime()
                if ($afterUtc -lt $recordTime) { $afterUtc = $recordTime }
                Save-SendState -LastAttemptUtc $now -Entries (@($state.Entries) + [pscustomobject]@{ Id = $id; Key = $repeatKey; At = $afterUtc })
            }
            catch { Write-KitLog -Level 'warn' -Command 'send' -Room $logRoom -Result ('repeatTimeNotUpdated id={0}' -f $id) }
            $recycleMs = if ($recycled -and $ctx.ContainsKey('RecycleMs')) { [int]$ctx.RecycleMs } else { -1 }
            # 입력란 관찰 기록(결정에 쓰지 않음): 방을 다시 열었을 때만 붙여넣기 직전(S2)과 Enter 뒤(S4)를 한 줄로 남긴다. Ctrl+V 와 Enter 사이는 읽지 않는다.
            # Enter 뒤 읽기(S4)는 보내기가 모두 끝나고(Enter 확인, 클립보드 복원) 판정이 정해진 뒤에만 한다(아래). 중단됐으면 읽지 않고 '-' 로 둔다.
            $inputSeq = ''
            if ($recycled -and $interrupted) { $inputSeq = ('{0}/-' -f (Get-SendObserveWord -Kind $recheckKind)) }
            if ($interrupted) { return (New-SendResult -Status 'unknown' -Reason 'inputInterrupted' -AttemptId $id -Room $logRoom -Mark $mark -Reopened $recycled -ReopenMs $recycleMs -InputSeq $inputSeq) }

            # 확인은 "진짜 true 하나"일 때만 확인됨이다. 아무것도 못 돌려주거나 예외가 나거나 true 가 아닌 값(1, 글자 "true", 둘 이상)이면 불명이다.
            $verified = @()
            $verifyState = 'false'
            try { $verified = @(& $Provider.VerifySent $title $Text $id $sentAt $baseline) } catch { $verified = @(); $verifyState = 'threw' }
            if ($verified.Count -eq 1 -and $verified[0] -is [bool] -and $verified[0] -eq $true) { $verifyState = 'true' }
            # 방을 한 번 재순환했으면 기준 목록을 읽은 뒤 방이 닫혔다 열린 시간이 끼어 있어, 그 사이 다른 곳에서 올라온 같은 글(같은 분·같은 본문)과 보낸 글을 구별할 증거가 없다. 확인됨으로 올리지 않고 불명으로 둔다.
            if (-not $recycled -and $verified.Count -eq 1 -and $verified[0] -is [bool] -and $verified[0] -eq $true) {
                return (New-SendResult -Status 'confirmed' -Reason 'verified' -AttemptId $id -Room $logRoom -Mark $mark)
            }
            # 재순환 때문에 확인됨으로 올리지 않은 경우(비교는 참)를 일반 불명과 기록에서 구별한다. 판정은 위 조건 그대로다.
            $unknownReason = if ($recycled -and $verifyState -ceq 'true') { 'reopenedUnverifiable' } else { 'notVerified' }
            # 판정은 위에서 이미 정해졌다(읽기는 판정·종료 코드·키·가드에 쓰지 않는다). 방이 아직 열려 있는 지금, 시간 상한이 있는 자식 읽기를 한 번만 한다.
            $s4 = '-'
            if ($recycled -and $Provider.ContainsKey('ReadInputObserve')) {
                try { $s4 = Get-SendObserveWord -Kind @(& $Provider.ReadInputObserve ([long]$opened.Hwnd) $script:SendObserveMs) } catch { $s4 = 'unknown' }
            }
            if ($recycled) { $inputSeq = ('{0}/{1}' -f (Get-SendObserveWord -Kind $recheckKind), $s4) }
            return (New-SendResult -Status 'unknown' -Reason $unknownReason -AttemptId $id -Room $logRoom -Mark $mark -Reopened $recycled -ReopenMs $recycleMs -VerifyState $verifyState -InputSeq $inputSeq)
        }
        finally {
            $toClose = $ctx.Close
            if ($null -ne $toClose -and $toClose.OpenedByKit) {
                try { & $Provider.CloseRoom $toClose } catch { Add-KitWarning -Warning (Get-Msg -Key 'send.closeFailed') -Key 'send.closeFailed' }
            }
        }
    }
    catch {
        # 시도 번호를 저장한 뒤의 비대화 포커스 멈춤은 "같은 명령을 다시 실행"이라고 안내하면 안 된다. 보내기 전용 열쇠(직접 확인)로 바꾼다.
        $stop = $_.Exception
        $replaced = $attemptSaved -and [string]$stop.Data['kitReason'] -ceq 'focus.required'
        if ($replaced) {
            $old = $stop
            $stop = New-KitError -Key 'send.focusRequired' -ExitCode 8
            foreach ($k in $script:KitFocusDataKeys) { if ($old.Data.Contains($k)) { $stop.Data[$k] = $old.Data[$k] } }
        }
        # 멈춘 이유를 기록한다(본문은 기록하지 않는다). 기록 실패는 Write-KitLog 가 경고로 처리한다.
        $code = if ($stop -is [KakaoKitException]) { $stop.ExitCode } else { 'error' }
        if ($attemptSaved) { $stop.Data['kitAfterAttempt'] = $true; $stop.Data['kitAttemptId'] = $id }
        # 링크 때문에 멈춘 기록에는 방 이름을 남기지 않는다.
        $stopRoom = if ([string]$stop.Data['kitReason'] -cin 'export.storeLinked', 'export.storeUnverified', 'send.storeLinked', 'send.storeUnverified') { '-' } else { $logRoom }
        Write-KitLog -Level 'warn' -Command 'send' -Room $stopRoom -Result ('stopped exit=' + $code + ' ' + (Get-KitStopReason $stop))
        if ($replaced) { throw $stop }
        throw
    }
}

# 키가 나간 뒤의 결과 객체를 만들고 기록한다(본문 없음).
function New-SendResult {
    param([string]$Status, [string]$Reason, [string]$AttemptId, [string]$Room, [string]$Mark, [bool]$Reopened = $false, [int]$ReopenMs = -1, [string]$VerifyState = '', [string]$InputSeq = '')
    $message = $null
    if ($Status -ceq 'unknown') { $message = Get-Msg -Key 'send.unknownResult' }
    # 방을 한 번 닫았다 다시 열었으면 자동 확인을 하지 않았다는 것을 안내문에 덧붙인다(보내졌다고 단정하지 않는다).
    if ($Status -ceq 'unknown' -and $Reopened) { $message = Get-Msg -Key 'send.unknownReopened' }
    # 불명 줄에는 이유 코드와 방을 다시 열었는지·걸린 시간·비교 결과 상태만 더한다(방 이름·제목·본문 없음, 고정 낱말과 숫자뿐). 확인됨 줄은 그대로다.
    $detail = ''
    if ($Status -ceq 'unknown') {
        $detail = ' reason=' + ($Reason -replace '[^A-Za-z0-9_.-]', '?')
        if ($Reopened) { $detail += ' reopened=1'; if ($ReopenMs -ge 0) { $detail += (' reopenMs=' + $ReopenMs + ' end=ok') } }
        if ($VerifyState -cin 'true', 'false', 'threw') { $detail += ' verify=' + $VerifyState }
        # 입력란 관찰: 고정 낱말 두 칸(empty|draft|unknown|timeout|stuck|-)만 통과시킨다. 읽은 글은 어디에도 없다.
        if ($InputSeq -cmatch '^(empty|draft|unknown|timeout|stuck|-)/(empty|draft|unknown|timeout|stuck|-)$') { $detail += ' input=' + $InputSeq }
    }
    Write-KitLog -Level 'info' -Command 'send' -Room $Room -Result ('{0} id={1}{2}' -f $Status, $AttemptId, $detail)
    # 방을 다시 연 보내기에서 비교가 진짜 참(reopenedUnverifiable: 보내기 전 목록에서 늘어난 글이 보낸 글과 같은 것 정확히 1개)일 때만 참고 값을 남긴다.
    # 판정은 그대로 불명이다. 고정 낱말만 담는다(본문·방 이름 없음).
    $evidence = $null
    if ($Status -ceq 'unknown' -and $Reason -ceq 'reopenedUnverifiable') { $evidence = 'oneMatchingNewMessage' }
    # UnresolvedMark 는 확인됨 뒤 표시를 지우는 데만 쓰는 안쪽 값이다(화면·JSON·기록에 내지 않는다).
    return [pscustomobject]@{ Status = $Status; Sent = $true; Reason = $Reason; AttemptId = $AttemptId; Room = $Room; Message = $message; UnconfirmedEvidence = $evidence; UnresolvedMark = $Mark }
}
