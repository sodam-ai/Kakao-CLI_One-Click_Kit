# "내보내기" 부품(kakao export 와 보낸 글 확인이 함께 쓴다). 열려 있는 방 창에서 카카오톡 공식 대화 내보내기(Ctrl+S)를 한 번 하고, 저장된 파일을 읽어 메시지 목록을 돌려준다.
# 실제 확인(2026-11-15 D1·D2, 카카오톡 26.9.2.5342, 100%, 채팅 탭, 한국어)에 맞춰 만들었다:
#   Ctrl+S → "다른 이름으로 저장" 창(#32770)이 0.8초쯤 뒤 뜸 → 파일 이름 칸(Edit, id 1001)에 처음부터 키보드 포커스가 있음 →
#   임시 경로를 붙여넣고(클립보드는 저장→복원) → 칸의 값을 읽어 같은지 확인 → Enter → 파일이 0.8초쯤 뒤 생김 → ConvertFrom-KakaoExport 로 읽음.
# 규칙(모두 fail-closed: 확인되지 않은 것에는 다음 키를 보내지 않고 멈춘다):
#   - 방을 열지 않는다. 이미 열려 있는 방 창이 정확히 하나일 때만 쓴다(방 열기는 Open-KakaoRoom 의 일).
#   - 쓰는 키는 Ctrl+S, Ctrl+V(붙여넣기), Enter 뿐이다. 클릭, 전체 선택, Esc, 지우기 키는 쓰지 않는다.
#   - 저장 경로는 키트 데이터 폴더 아래 영문·숫자·기호(ASCII) 임시 경로만 쓴다(한글 경로는 확인하지 못했다).
#   - 저장 창은 "제목과 종류가 정확히 맞고, 그것 하나만 새로 뜬" 경우에만 다룬다. 남은 저장 창은 그 창 자신의 제목으로만 닫는다.
#   - 저장 창의 바로 위 주인 창이 Ctrl+S 를 누른 방 창과 같을 때만 경로를 붙여넣는다(2026-12-02 E0 실측: 3회 모두 일치, 다른 방과는 불일치. 한 PC·방 2개·수동으로 연 방 기준).
#   - 제목이 비었거나 낯선 새 창은 어떤 경우에도 닫지 않는다(D2 에서 제목 확인 없이 닫기 요청을 보낸 일이 있었다). 경고만 남긴다.
#   - 읽은 뒤 임시 파일은 지운다(대화 내용을 디스크에 남기지 않는다). 저장 Enter 를 보낸 뒤에만 지운다: 그 전에 멈췄으면 그 자리의 파일은 우리가 만든 것이 아니므로 남기고 알린다.
#   - 저장 창과 함께 작은 창(제목 없음, 310x130)과 그 그림자 창이 뜨면 kakao export 만 입력 없이 최대 30초 사라지기를 기다린다(2026-12-25 실측).
#     조건이 하나라도 다르거나 읽지 못하면 지금처럼 멈춘다. 이 창은 누르지도 닫지도 않는다. 보내기의 확인용 저장은 기다리지 않는다.
#   - 저장에 성공한 뒤 남는 "대화 내보내기 완료" 창(제목 없음, 300x227, 방 창 소유) 하나뿐이면 kakao export 는 낯선 창 경고를 내지 않는다.
#     경고만 생략한다(누르지도 닫지도 않는다). 저장 창에 닫기를 요청했거나, 조건이 하나라도 다르거나 읽지 못하면 지금처럼 알린다. 보내기의 확인용 저장은 지금 그대로다.
# 이 파일은 작업 전체를 감싸는 잠금(Enter-KitLock)을 잡지 않는다. 부르는 쪽(명령 계층)이 잡는다.
# 필요한 부품: Errors, Messages, Paths(Get-KitPaths), Config(Test-SameRoomName), Log(Add-KitWarning), Guard, Win32, Clip, Parse, Foreground(Wait-KakaoFrontBeforeKey).

. (Join-Path $PSScriptRoot 'Manifest.ps1')   # 새로 만든 것의 목록

$script:ExporterDialogTitle = '다른 이름으로 저장'
$script:ExporterDialogClass = '#32770'
$script:ExporterDialogPollCount = 30      # 저장 창이 뜨기를 기다리는 횟수
$script:ExporterDialogPollSleepMs = 100   # 30 x 100ms = 최대 3초
$script:ExporterFilePollCount = 100       # 파일이 생기기를 기다리는 횟수
$script:ExporterFilePollSleepMs = 100     # 100 x 100ms = 최대 10초

# 함께 뜬 작은 창과 그림자 창의 판정 값(크기는 배율 100% 기준이며 모니터 배율을 곱한다).
$script:ExporterNoticeClass = 'EVA_Window_Dblclk'
$script:ExporterNoticeShadowClass = 'KakaoTalkShadowWndClass'
$script:ExporterNoticeWidth = 310
$script:ExporterNoticeHeight = 130
$script:ExporterNoticeSizeSlack = 6       # 작은 창 크기 허용 폭
$script:ExporterNoticeShadowExtra = 8     # 그림자가 작은 창보다 큰 만큼(양쪽 합, 한쪽 여백의 최대값이기도 하다)
$script:ExporterNoticeShadowSlack = 4     # 그림자 크기 허용 폭
$script:ExporterNoticePollSleepMs = 250
$script:ExporterNoticePollCount = 120     # 120 x 250ms = 최대 30초
$script:ExporterNoticeTimeoutMs = 30000

# "대화 내보내기 … 완료되었습니다 [폴더열기][확인]" 창의 판정 값(2026-12-18 화면 확인, 크기는 배율 100% 기준이며 모니터 배율을 곱한다).
$script:ExporterDoneWidth = 300
$script:ExporterDoneHeight = 227
$script:ExporterDoneSizeSlack = 6

# 저장 창의 파일 이름 칸(Edit, id 1001)을 구조로 읽는다(읽기만). 정확히 하나일 때만 돌려준다.
function Get-ExporterFileNameBox {
    param([Parameter(Mandatory)][long]$Dialog)
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    $root = [System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]$Dialog)
    $idCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, '1001')
    $clsCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ClassNameProperty, 'Edit')
    $cond = New-Object System.Windows.Automation.AndCondition($idCond, $clsCond)
    $found = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
    if ($found.Count -ne 1) { return $null }
    return $found[0]
}

# 임시 저장 파일의 자리(윗단계 포함)에 링크가 있거나 확인하지 못하면 멈춘다. 저장 창은 영문 드라이브 경로만 받으므로 그 모양의 경로만 본다
# (네트워크 주소 꼴은 단계별로 물으면 엉뚱한 서버 이름을 찾게 되어 여기서 묻지 않는다). 검사 직후에 바꿔치기하는 것까지는 막지 못한다.
function Assert-ExporterTempNoLink {
    param([string]$Path)
    $ErrorActionPreference = 'Stop'
    if ($Path -cmatch '\A[A-Za-z]:[\\/]') { Assert-KitExportNoLink -Path $Path }
}

# 그 이름 자리에 파일이나 폴더가 이미 있는가.
function Test-ExporterTempOccupied {
    param([string]$Path)
    return ([System.IO.File]::Exists($Path) -or [System.IO.Directory]::Exists($Path))
}

# 실제 부품 묶음. 시험은 이 묶음을 가짜로 바꿔 끼운다(Room.ps1 의 제공자와 같은 방식).
function Get-DefaultExporterProvider {
    return @{
        Windows       = { Get-KakaoWindows }
        # 완료 창 알림을 생략하기 직전에만 쓴다: 창 열거가 실패하면 던진다.
        StrictWindows = { Get-KakaoWindows -Strict }
        MakePath      = {
            $data = (Get-KitPaths).DataDir
            $dir = [System.IO.Path]::Combine($data, 'verify')
            # 폴더에 닿기 전에 본다(윗단계 포함). 만든 뒤에는 파일 자리까지 다시 보고, 이미 있는 것은 덮어쓰지 않는다.
            Assert-ExporterTempNoLink -Path $dir
            $newDataDir = -not [System.IO.Directory]::Exists($data)
            $newVerify = -not [System.IO.Directory]::Exists($dir)
            [void][System.IO.Directory]::CreateDirectory($dir)
            if ($newVerify) { Add-KitManifestItem -Item 'verify' -CreatedDataDir $newDataDir }
            $file = [System.IO.Path]::Combine($dir, ('v' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.txt'))
            Assert-ExporterTempNoLink -Path $file
            if (Test-ExporterTempOccupied -Path $file) { Stop-Export '임시 저장 자리에 이미 파일이나 폴더가 있습니다' -Code 'temp-path-occupied' }
            $file }
        WaitIdle      = { Wait-UserIdle -Seconds 2 -TimeoutSeconds 10 }
        # 첫 키 직전의 맨 앞 확인(Wait-KakaoFrontBeforeKey): 창을 키 없이 올려 보고, 안 되면 사람이 한 번 클릭하기를 입력 0 으로 기다린다.
        Raise         = { param($hwnd, $title) Set-KakaoWindowFront -Hwnd ([long]$hwnd) -ExpectedTitle $title }
        WaitForeground = { param($hwnd) [void](Wait-KakaoForeground -Hwnd ([long]$hwnd)) }
        # 키 하나도 가드를 거친다(대상 창·제목·맨 앞·사람 손 확인).
        PressCtrlS    = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Ctrl+S' -ExpectedTitle $title }
        # 저장 창의 바로 위 주인 창 번호(읽기만). 정상이면 Ctrl+S 를 누른 방 창이다(2026-12-02 실측).
        DialogOwner   = { param($dlg) Get-KakaoWindowOwner -Hwnd ([long]$dlg) }
        FileNameFocus = { param($dlg) $box = Get-ExporterFileNameBox -Dialog ([long]$dlg); return ($null -ne $box -and $box.Current.HasKeyboardFocus -eq $true) }
        # 닫지 않은 블록(.GetNewClosure() 없음): 라이브러리를 스크립트 안에서 불러온 실제 실행에서 함수를 찾아야 한다(Room.ps1 와 같은 이유).
        # 마지막 확인($pasteFinalCheck)은 Send-KeyCombo 가 저장 창을 다시 올린 뒤, 키를 보내기 바로 앞에서 부른다(Enter 와 같은 방식).
        PasteText     = { param($dlg, $text, $title, $pasteFinalCheck) Use-TextClipboard -Text $text -Action { Send-KeyCombo -Hwnd $dlg -Keys 'Ctrl+V' -ExpectedTitle $title -FinalCheck $pasteFinalCheck } }
        # 칸의 UIA 이름이 현재 값(붙여넣은 전체 경로)을 그대로 보여 준다(2026-11-15 D2 확인).
        FileNameValue = { param($dlg) $box = Get-ExporterFileNameBox -Dialog ([long]$dlg); if ($null -eq $box) { return $null }; return [string]$box.Current.Name }
        PressEnter    = { param($dlg, $title, $finalCheck) Send-KeyCombo -Hwnd $dlg -Keys 'Enter' -ExpectedTitle $title -FinalCheck $finalCheck }
        # 파일이 있고, 비어 있지 않고, 잠깐 사이에 크기가 변하지 않으면(쓰기가 끝났으면) 참.
        FileReady     = { param($p)
            if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $false }
            $a = (Get-Item -LiteralPath $p).Length
            if ($a -le 0) { return $false }
            Start-Sleep -Milliseconds 150
            return ((Get-Item -LiteralPath $p).Length -eq $a) }
        ReadExport    = { param($p) ConvertFrom-KakaoExport -Path $p }
        DeleteFile    = { param($p) [System.IO.File]::Delete($p) }
        CloseWindow   = { param($hwnd, $title) Close-KakaoWindow -Hwnd $hwnd -ExpectedTitle $title }
        Sleep         = { param($ms) Start-Sleep -Milliseconds $ms }
        LogStray      = { param($line) Write-KitLog -Level 'warn' -Command 'export' -Result $line }
        # 아래는 저장 창과 함께 뜬 작은 창을 판정하고 기다릴 때만 쓴다(전부 읽기 전용).
        Front         = { Get-KakaoFrontInfo }
        ProcessId     = { param($hwnd) Get-KakaoWindowProcessId -Hwnd ([long]$hwnd) }
        Facts         = { param($hwnd, $readTitle) Get-KakaoWindowFacts -Hwnd ([long]$hwnd) -ReadTitle:([bool]$readTitle) }
        Screen        = { param($hwnd) Get-KakaoMonitorWork -Hwnd ([long]$hwnd) }
        Scale         = { param($hwnd) Get-KitWindowScale -Hwnd ([long]$hwnd) }
        # 완료 창 판정에만 쓴다: 화면 배율이 확인되지 않으면 0.
        SizeAndScale  = { param($hwnd) Get-KakaoWindowSizeAndScale -Hwnd ([long]$hwnd) }
        NowMs         = { [long]([System.Diagnostics.Stopwatch]::GetTimestamp() * 1000 / [System.Diagnostics.Stopwatch]::Frequency) }
        LogNotice     = { param($line) Write-KitLog -Level 'info' -Command 'export' -Result $line }
    }
}

# 저장 창의 주인 창 번호가 Ctrl+S 를 누른 방 창과 같은지 본다. 숫자(long·int)가 아니거나 0(주인 없음)이거나 다르면 거짓.
function Test-ExporterDialogOwner {
    param($Owner, [long]$RoomHwnd)
    if ($Owner -isnot [long] -and $Owner -isnot [int]) { return $false }
    if ([long]$Owner -eq 0) { return $false }
    return ([long]$Owner -eq $RoomHwnd)
}

# 낯선 창 경고의 기록용 한 줄. 창 제목·방 이름은 절대 넣지 않는다: 개수, 저장 창이 남았는지(1/0), 앞의 두 창의 종류 이름(영문·숫자·기호만), 제목이 있는지(1/0), 크기.
function Get-ExporterStrayLogLine {
    param([object[]]$Strays = @(), [bool]$DialogLeft)
    $line = 'stray-window count={0} dialog-left={1}' -f $Strays.Count, [int]$DialogLeft
    foreach ($w in @($Strays | Select-Object -First 2)) {
        $class = [regex]::Replace([string]$w.Class, '[^A-Za-z0-9_#.:-]', '?')
        if ($class.Length -gt 24) { $class = $class.Substring(0, 24) }
        $titled = [int](-not [string]::IsNullOrEmpty([string]$w.Title))
        $width = [int]$w.Rect.Right - [int]$w.Rect.Left
        $height = [int]$w.Rect.Bottom - [int]$w.Rect.Top
        $line += ' [{0},t={1},{2}x{3}]' -f $class, $titled, $width, $height
    }
    return $line
}

# 확인되지 않아 멈춘다. -Reason 은 화면에 보이는 한글 설명, -Code 는 기록(kakao.log)에 남는 고정 영문 코드다(본문·경로를 넣지 않는다).
function Stop-Export {
    param([Parameter(Mandatory)][string]$Reason, [Parameter(Mandatory)][string]$Code)
    $ErrorActionPreference = 'Stop'
    $e = New-KitError -Key 'export.stopped' -FormatArgs @($Reason) -ExitCode 2
    $e.Data['kitReason'] = $Code
    throw $e
}

# 기록에는 창 제목·방 이름을 넣지 않는다. 맨 앞 창은 종류 이름만 영문·숫자·기호로 남긴다.
function Get-ExporterFrontClass {
    param($Front)
    if ($null -eq $Front) { return 'none' }
    $class = [regex]::Replace([string]$Front.Class, '[^A-Za-z0-9_#.:-]', '?')
    if ($class.Length -gt 24) { $class = $class.Substring(0, 24) }
    return $class
}

function Write-ExporterNoticeLog {
    param([hashtable]$Provider, [string]$Line)
    if ($Provider.ContainsKey('LogNotice')) {
        try { [void](& $Provider.LogNotice $Line) }
        catch { }   # 기록 실패는 결과를 바꾸지 않는다
    }
}

# 저장 창과 함께 뜬 창들($Extras)이 "작은 창 1 + 그 그림자 1"이고 모든 조건이 맞으면 처음 본 값을 돌려준다. 아니거나 읽지 못하면 $null(기록에 이유만 남긴다).
function Get-ExporterNoticeSet {
    param([hashtable]$Provider, [object[]]$Extras = @(), [long]$Dialog, [long]$RoomHwnd)
    $ErrorActionPreference = 'Stop'
    $why = 'read'
    $frontNote = ''
    try {
        foreach ($member in 'Front', 'ProcessId', 'Facts', 'Screen', 'Scale', 'NowMs') {
            if (-not $Provider.ContainsKey($member)) { $why = 'provider'; throw 'skip' }
        }
        if ($Extras.Count -ne 2) { $why = 'count'; throw 'skip' }
        $popupWin = @($Extras | Where-Object { [string]$_.Class -ceq $script:ExporterNoticeClass })
        $shadowWin = @($Extras | Where-Object { [string]$_.Class -ceq $script:ExporterNoticeShadowClass })
        if ($popupWin.Count -ne 1 -or $shadowWin.Count -ne 1) { $why = 'class'; throw 'skip' }
        $started = [long](& $Provider.NowMs)
        $front = & $Provider.Front
        if ($null -eq $front -or [long]$front.Hwnd -ne $Dialog) { $why = 'front'; $frontNote = ' front=' + (Get-ExporterFrontClass $front); throw 'skip' }
        $roomPid = [int](& $Provider.ProcessId $RoomHwnd)
        if ($roomPid -le 0) { $why = 'process'; throw 'skip' }
        $popup = & $Provider.Facts ([long]$popupWin[0].Hwnd) $true
        $shadow = & $Provider.Facts ([long]$shadowWin[0].Hwnd) $false
        if ([string]$popup.Class -cne $script:ExporterNoticeClass -or [string]$shadow.Class -cne $script:ExporterNoticeShadowClass) { $why = 'class'; throw 'skip' }
        if ([int]$popup.ProcessId -ne $roomPid -or [int]$shadow.ProcessId -ne $roomPid) { $why = 'process'; throw 'skip' }
        if ($popup.Title -isnot [string] -or $popup.Title.Length -ne 0) { $why = 'title'; throw 'skip' }
        if (($popup.Owner -isnot [long] -and $popup.Owner -isnot [int]) -or [long]$popup.Owner -ne 0) { $why = 'owner'; throw 'skip' }
        $k = [double](& $Provider.Scale ([long]$popup.Hwnd))
        if (-not ($k -gt 0)) { throw 'skip' }
        $left = [int]$popup.Left; $top = [int]$popup.Top; $width = [int]$popup.Width; $height = [int]$popup.Height
        if ([math]::Abs($width - $script:ExporterNoticeWidth * $k) -gt $script:ExporterNoticeSizeSlack * $k -or
            [math]::Abs($height - $script:ExporterNoticeHeight * $k) -gt $script:ExporterNoticeSizeSlack * $k) { $why = 'size'; throw 'skip' }
        $screen = & $Provider.Screen ([long]$popup.Hwnd)
        if ($screen.Primary -isnot [bool] -or -not $screen.Primary -or
            $left -lt $screen.Left -or $top -lt $screen.Top -or ($left + $width) -gt $screen.Right -or ($top + $height) -gt $screen.Bottom -or
            ($left + $width / 2) -lt (($screen.Left + $screen.Right) / 2) -or ($top + $height / 2) -lt (($screen.Top + $screen.Bottom) / 2)) { $why = 'position'; throw 'skip' }
        $margins = @(
            ($left - [int]$shadow.Left), ($top - [int]$shadow.Top),
            (([int]$shadow.Left + [int]$shadow.Width) - ($left + $width)), (([int]$shadow.Top + [int]$shadow.Height) - ($top + $height)))
        if ([math]::Abs([int]$shadow.Width - ($width + $script:ExporterNoticeShadowExtra * $k)) -gt $script:ExporterNoticeShadowSlack * $k -or
            [math]::Abs([int]$shadow.Height - ($height + $script:ExporterNoticeShadowExtra * $k)) -gt $script:ExporterNoticeShadowSlack * $k -or
            @($margins | Where-Object { $_ -lt 0 -or $_ -gt $script:ExporterNoticeShadowExtra * $k }).Count -gt 0) { $why = 'shadow'; throw 'skip' }
        return @{ Popup = $popup; Shadow = $shadow; RoomPid = $roomPid; Started = $started }
    }
    catch {
        Write-ExporterNoticeLog -Provider $Provider -Line ('notice-skip why=' + $why + $frontNote)
        return $null
    }
}

# 처음 본 두 창이 2번 이어 없을 때까지 입력 0 으로 기다린다. End: gone(사라짐), timeout(30초), changed(달라짐·새 창·읽기 실패), front(맨 앞이 바뀜).
function Wait-ExporterNoticeGone {
    param([hashtable]$Provider, [hashtable]$Notice, [long[]]$Before = @(), [long]$Dialog, [long]$RoomHwnd)
    $popup = $Notice.Popup; $shadow = $Notice.Shadow
    $pinned = @{ ([long]$popup.Hwnd) = $popup; ([long]$shadow.Hwnd) = $shadow }
    $result = @{ End = 'timeout'; Ms = [long]0; FrontClass = $null; OwnerLost = $false }
    $absent = 0
    for ($i = 0; $i -lt $script:ExporterNoticePollCount; $i++) {
        try {
            & $Provider.Sleep $script:ExporterNoticePollSleepMs
            $result.Ms = [long](& $Provider.NowMs) - $Notice.Started
            if ($result.Ms -gt $script:ExporterNoticeTimeoutMs) { return $result }
            $windows = @(& $Provider.Windows)
            $same = @($windows | Where-Object { [long]$_.Hwnd -eq $Dialog -and [string]$_.Title -ceq $script:ExporterDialogTitle -and [string]$_.Class -ceq $script:ExporterDialogClass -and [string]$_.ProcessName -ieq 'KakaoTalk' })
            if ($same.Count -ne 1) { $result.End = 'changed'; return $result }
            if (-not (Test-ExporterDialogOwner -Owner (& $Provider.DialogOwner $Dialog) -RoomHwnd $RoomHwnd)) { $result.OwnerLost = $true; $result.End = 'changed'; return $result }
            $front = $null
            try { $front = & $Provider.Front }
            catch { $result.End = 'front'; $result.FrontClass = 'unreadable'; return $result }
            if ($null -eq $front -or [long]$front.Hwnd -ne $Dialog) { $result.End = 'front'; $result.FrontClass = Get-ExporterFrontClass $front; return $result }
            $left = @($windows | Where-Object { $Before -notcontains [long]$_.Hwnd -and [long]$_.Hwnd -ne $Dialog })
            if (@($left | Where-Object { -not $pinned.ContainsKey([long]$_.Hwnd) }).Count -gt 0) { $result.End = 'changed'; return $result }
            $vanished = $false
            foreach ($w in $left) {
                $first = $pinned[[long]$w.Hwnd]
                $isPopup = ([long]$w.Hwnd -eq [long]$popup.Hwnd)
                try { $now = & $Provider.Facts ([long]$w.Hwnd) $isPopup }
                catch {
                    # 읽는 사이에 사라진 창은 이번 확인을 "아직 사라지지 않음"으로 친다. 남아 있는데 못 읽으면 멈춘다.
                    if (@(@(& $Provider.Windows) | Where-Object { [long]$_.Hwnd -eq [long]$w.Hwnd }).Count -gt 0) { $result.End = 'changed'; return $result }
                    $vanished = $true
                    break
                }
                if ([string]$now.Class -cne [string]$first.Class -or [int]$now.ProcessId -ne $Notice.RoomPid -or
                    [int]$now.Width -ne [int]$first.Width -or [int]$now.Height -ne [int]$first.Height) { $result.End = 'changed'; return $result }
                if ($isPopup -and ($now.Title -isnot [string] -or $now.Title.Length -ne 0 -or [long]$now.Owner -ne 0)) { $result.End = 'changed'; return $result }
            }
            if ($left.Count -eq 0 -and -not $vanished) { $absent++ } else { $absent = 0 }
            if ($absent -ge 2) { $result.End = 'gone'; return $result }
        }
        catch { $result.End = 'changed'; return $result }
    }
    return $result
}

# 작은 창이 사라진 뒤 저장을 이어 가기 전에 처음 상태 그대로인지 다시 본다. 하나라도 다르거나 읽지 못하면 $false.
function Test-ExporterNoticeRecheck {
    param([hashtable]$Provider, [string]$Room, [long[]]$Before = @(), [long]$Dialog, [long]$RoomHwnd)
    try {
        $windows = @(& $Provider.Windows)
        $rooms = @($windows | Where-Object { Test-SameRoomName $_.Title $Room })
        if ($rooms.Count -ne 1 -or [long]$rooms[0].Hwnd -ne $RoomHwnd) { return $false }
        $new = @($windows | Where-Object { $Before -notcontains [long]$_.Hwnd })
        if ($new.Count -ne 1 -or [long]$new[0].Hwnd -ne $Dialog) { return $false }
        if ([string]$new[0].Title -cne $script:ExporterDialogTitle -or [string]$new[0].Class -cne $script:ExporterDialogClass -or [string]$new[0].ProcessName -ine 'KakaoTalk') { return $false }
        if (-not (Test-ExporterDialogOwner -Owner (& $Provider.DialogOwner $Dialog) -RoomHwnd $RoomHwnd)) { return $false }
        $front = & $Provider.Front
        return ($null -ne $front -and [long]$front.Hwnd -eq $Dialog)
    }
    catch { return $false }
}

# 저장에 성공한 뒤의 새 창이 카카오톡의 "내보내기 완료" 창 하나뿐인지 본다(읽기만). 모두 맞아야 참: 새 창 1개, 종류, 제목 빔,
# 방 창과 같은 프로세스, 바로 위 주인이 이 방 창, 크기. 마지막으로 새 창 목록을 한 장 다시 떠서(열거 실패는 예외) 새 창이 그 창 하나인지 본다.
# 하나라도 다르거나 읽지 못하면 $false(지금처럼 알린다). 창 제목·방 이름은 기록하지 않는다.
function Test-ExporterDoneWindow {
    param([hashtable]$Provider, [object[]]$Strays = @(), [object[]]$Before = @(), [long]$RoomHwnd)
    $ErrorActionPreference = 'Stop'
    if ($Strays.Count -ne 1 -or [string]$Strays[0].Class -cne $script:ExporterNoticeClass) { return $false }
    $why = 'provider'
    try {
        foreach ($member in 'ProcessId', 'Facts', 'SizeAndScale', 'StrictWindows') {
            if (-not $Provider.ContainsKey($member)) { throw 'skip' }
        }
        $why = 'read'
        # 크기 비교에는 화면 배율이 확인돼야 한다. SizeAndScale 은 크기와 배율을 함께 읽고, 확인하지 못하면 Scale 0 을 준다(Scale 의 1.0 대체값은 여기서 쓰지 않는다).
        $hwnd = [long]$Strays[0].Hwnd
        $facts = & $Provider.Facts $hwnd $true
        if ([string]$facts.Class -cne $script:ExporterNoticeClass) { $why = 'class'; throw 'skip' }
        $roomPid = [int](& $Provider.ProcessId $RoomHwnd)
        if ($roomPid -le 0 -or [int]$facts.ProcessId -ne $roomPid) { $why = 'process'; throw 'skip' }
        if ($facts.Title -isnot [string] -or $facts.Title.Length -ne 0) { $why = 'title'; throw 'skip' }
        if (-not (Test-ExporterDialogOwner -Owner $facts.Owner -RoomHwnd $RoomHwnd)) { $why = 'owner'; throw 'skip' }
        $seen = & $Provider.SizeAndScale $hwnd
        if ($seen.RestoreFailed) { $why = 'restore'; throw 'skip' }   # 스레드의 DPI 인식을 되돌리지 못했다. 기록하고 알림을 남긴다.
        $k = [double]$seen.Scale
        # why: scale = 읽지 못함, scale-ratio = 두 번째 방법을 읽지 못함, scale-mismatch = 두 방법의 배율이 다름
        if (-not ($k -gt 0)) { $why = 'scale'; if ($seen.Why) { $why = 'scale-' + $seen.Why }; throw 'skip' }
        if ([math]::Abs([int]$seen.Width - $script:ExporterDoneWidth * $k) -gt $script:ExporterDoneSizeSlack * $k -or
            [math]::Abs([int]$seen.Height - $script:ExporterDoneHeight * $k) -gt $script:ExporterDoneSizeSlack * $k) { $why = 'size'; throw 'skip' }
        # 생략 직전의 새 목록 1장. 열거가 실패하면 던지고, 비었거나 새 창이 이 창 하나가 아니면 알린다.
        $why = 'list'
        $fresh = @(@(& $Provider.StrictWindows) | Where-Object { $Before -notcontains [long]$_.Hwnd })
        if ($fresh.Count -ne 1 -or [long]$fresh[0].Hwnd -ne $hwnd) { throw 'skip' }
        return $true
    }
    catch {
        Write-ExporterNoticeLog -Provider $Provider -Line ('done-window-skip why=' + $why)
        return $false
    }
}

# 방 창 하나에서 내보내기를 해 메시지 목록을 돌려준다. 어느 단계든 확인되지 않으면 던진다(종료 코드 2). 잠금은 부르는 쪽이 잡는다.
# -OnExportFile 은 방 이름까지 확인된 저장 파일의 경로를 받는 선택 단계다(kakao export 의 보관). 임시 파일을 지우기 전에 한 번 부르고, 그 출력은 버린다.
function Export-KakaoRoomMessages {
    # -ExpectedHwnd 는 부른 쪽이 직접 연 방 창의 번호다. 주면 그 창일 때만 진행한다(제목이 같은 다른 창으로 바뀐 경우를 막는다).
    # -WaitNotice 는 kakao export 만 준다: 저장 창과 함께 뜬 작은 창이 사라지기를 기다리고, 저장 뒤의 완료 창은 낯선 창으로 알리지 않는다. 보내기의 확인용 저장은 주지 않는다.
    # -SentTemp 를 주면 저장 Enter 를 보낸 뒤 그 임시 파일 경로를 Path 에 적는다(부른 쪽이 늦게 생긴 파일을 치울 때 이 경로만 쓴다).
    param([string]$Room, [hashtable]$Provider, [scriptblock]$OnExportFile, [long]$ExpectedHwnd, [switch]$WaitNotice, [hashtable]$SentTemp)
    $ErrorActionPreference = 'Stop'
    if ([string]::IsNullOrEmpty($Room)) { Stop-Export '방 이름이 비어 있습니다' -Code 'room-empty' }
    if (-not $Provider) { $Provider = Get-DefaultExporterProvider }

    $windows = @(& $Provider.Windows)
    $roomWins = @($windows | Where-Object { Test-SameRoomName $_.Title $Room })
    if ($roomWins.Count -ne 1) { Stop-Export '열려 있는 방 창을 정확히 하나만 찾지 못했습니다' -Code 'room-window-count' }
    $roomHwnd = [long]$roomWins[0].Hwnd
    if ($PSBoundParameters.ContainsKey('ExpectedHwnd') -and $roomHwnd -ne $ExpectedHwnd) { Stop-Export '방 창이 처음에 연 창과 다릅니다' -Code 'room-window-changed' }
    $path =& $Provider.MakePath
    if ($path -isnot [string] -or $path -cnotmatch '^[\x20-\x7E]+\.txt$') { Stop-Export '임시 저장 경로가 영문·숫자·기호만으로 된 .txt 경로가 아닙니다' -Code 'temp-path-invalid' }
    $before = @($windows | ForEach-Object { [long]$_.Hwnd })
    $dlgTitle = $script:ExporterDialogTitle
    $dlg = $null
    # 키 직전 확인에서 저장 창의 주인을 잃은 것으로 보이면 참이 된다(확인 블록이 Send-KeyCombo 안에서 바꾸므로 해시 테이블로 둔다). 그 창은 정리 단계에서 닫지 않는다.
    # Sent: 저장 Enter 를 보냈는가. 참일 때만 임시 파일 자리의 것을 우리가 만든 것으로 보고 지운다.
    # Saved: 저장 파일을 읽어 방 이름까지 확인하고 보관 단계까지 끝났는가. 참일 때만 정리 단계에서 완료 창인지 본다.
    $exportState = @{ OwnerLost = $false; Sent = $false; Saved = $false }

    & $Provider.WaitIdle
    # 첫 키(Ctrl+S) 직전: 방 창이 맨 앞이 아니면 키를 보내도 가드가 거절하므로, 사람이 한 번 클릭하기를 입력 0 으로 기다린다.
    # 기다리는 동안 방 창이 바뀌거나 다른 창이 열렸을 수 있으므로, 기다렸으면 방 창이 처음 그 창 하나뿐인지 다시 보고 기준 창 목록을 다시 잡는다(그 사이 생긴 창을 저장 창과 함께 뜬 새 창으로 오해하지 않게).
    if (Wait-KakaoFrontBeforeKey -Hwnd $roomHwnd -Title $Room -Provider $Provider -Site 'room-window') {
        $windows = @(& $Provider.Windows)
        $roomAgain = @($windows | Where-Object { Test-SameRoomName $_.Title $Room })
        if ($roomAgain.Count -ne 1 -or [long]$roomAgain[0].Hwnd -ne $roomHwnd) { Stop-Export '기다리는 동안 방 창이 바뀌었거나 사라졌습니다' -Code 'room-window-changed-wait' }
        $before = @($windows | ForEach-Object { [long]$_.Hwnd })
    }
    try {
        & $Provider.PressCtrlS $roomHwnd $Room
        # 새로 생긴 창만 본다. 저장 창은 1초 안에 뜬다.
        $new = @(); $dialogs = @()
        for ($i = 0; $i -lt $script:ExporterDialogPollCount; $i++) {
            & $Provider.Sleep $script:ExporterDialogPollSleepMs
            $new = @(@(& $Provider.Windows) | Where-Object { $before -notcontains [long]$_.Hwnd })
            $dialogs = @($new | Where-Object { [string]$_.Title -ceq $dlgTitle -and [string]$_.Class -ceq $script:ExporterDialogClass -and [string]$_.ProcessName -ieq 'KakaoTalk' })
            if ($dialogs.Count -gt 0) { break }
        }
        if ($dialogs.Count -ne 1) { Stop-Export '저장 창이 확인되지 않았습니다' -Code 'save-dialog-missing' }
        # 이 저장 창이 Ctrl+S 를 누른 그 방 창에 딸린 창인지 확인한다(다른 방·메인 창에서 뜬 저장 창에 경로를 붙이는 사고를 막는다).
        # 읽을 수 없거나 숫자가 아니거나 0(주인 없음)이거나 다르면 키를 더 보내지 않는다.
        # 주인이 확인되지 않은 창은 $dlg 에 넣지 않는다: 정리 단계가 닫지 않고(다른 방의 창일 수 있음) 낯선 새 창으로 경고만 남긴다.
        $dlgCandidate = [long]$dialogs[0].Hwnd
        if (-not (Test-ExporterDialogOwner -Owner (& $Provider.DialogOwner $dlgCandidate) -RoomHwnd $roomHwnd)) { Stop-Export '저장 창이 Ctrl+S 를 누른 방 창에 딸린 창으로 확인되지 않았습니다' -Code 'save-dialog-owner' }
        $dlg = $dlgCandidate
        if ($new.Count -ne 1) {
            $notice = $null
            if ($WaitNotice) { $notice = Get-ExporterNoticeSet -Provider $Provider -Extras @($new | Where-Object { [long]$_.Hwnd -ne $dlg }) -Dialog $dlg -RoomHwnd $roomHwnd }
            if ($null -eq $notice) { Stop-Export '저장 창 말고 다른 새 창이 함께 떴습니다' -Code 'extra-new-window' }
            Write-KitNotice -Text (Get-Msg -Key 'export.noticeWait')
            $wait = Wait-ExporterNoticeGone -Provider $Provider -Notice $notice -Before $before -Dialog $dlg -RoomHwnd $roomHwnd
            if ($wait.End -ceq 'gone' -and -not (Test-ExporterNoticeRecheck -Provider $Provider -Room $Room -Before $before -Dialog $dlg -RoomHwnd $roomHwnd)) { $wait.End = 'recheck' }
            $line = 'notice-wait ms={0} end={1}' -f $wait.Ms, $wait.End
            if ($null -ne $wait.FrontClass) { $line += ' front=' + $wait.FrontClass }
            Write-ExporterNoticeLog -Provider $Provider -Line $line
            if ($wait.OwnerLost) { $exportState.OwnerLost = $true }
            if ($wait.End -ceq 'timeout') { Stop-Export '함께 뜬 작은 창이 30초 안에 사라지지 않았습니다' -Code 'notice-timeout' }
            if ($wait.End -ceq 'changed') { Stop-Export '기다리는 동안 창의 상태가 달라졌습니다' -Code 'notice-changed' }
            if ($wait.End -ceq 'front') { Stop-Export '기다리는 동안 다른 창이 맨 앞으로 왔습니다' -Code 'notice-front-changed' }
            if ($wait.End -cne 'gone') { Stop-Export '작은 창이 사라진 뒤 창의 상태가 처음과 다릅니다' -Code 'notice-recheck' }
        }

        $focus = & $Provider.FileNameFocus $dlg
        if ($focus -isnot [bool] -or -not $focus) { Stop-Export '파일 이름 칸에 키보드 포커스가 확인되지 않았습니다' -Code 'filename-focus' }
        # 붙여넣기와 Enter 는 키를 보내기 바로 앞(저장 창을 다시 올린 뒤)에 포커스와 주인 창을 한 번 더 본다.
        # 터미널이 포커스를 가져간 경우는 저장 창을 다시 올린 뒤에 봐야 하므로, 여기서 바로 보지 않고 키 보내기의 마지막 확인으로 넘긴다.
        # 변수 이름은 Send-KeyCombo 의 매개변수($Provider, $Hwnd 등)와 겹치면 안 된다(블록은 그 함수 안에서 실행된다).
        $exportFocusProbe = $Provider.FileNameFocus
        $exportDialogHandle = $dlg
        $exportOwnerProbe = $Provider.DialogOwner
        $exportRoomHandle = $roomHwnd
        $beforePaste = {
            $stillThere = & $exportFocusProbe $exportDialogHandle
            if ($stillThere -isnot [bool] -or -not $stillThere) { Stop-Export '붙여넣기 직전에 파일 이름 칸의 키보드 포커스가 확인되지 않았습니다' -Code 'paste-focus' }
            if (-not (Test-ExporterDialogOwner -Owner (& $exportOwnerProbe $exportDialogHandle) -RoomHwnd $exportRoomHandle)) { $exportState.OwnerLost = $true; Stop-Export '붙여넣기 직전에 저장 창이 Ctrl+S 를 누른 방 창에 딸린 창으로 확인되지 않았습니다' -Code 'paste-owner' }
        }
        & $Provider.PasteText $dlg $path $dlgTitle $beforePaste
        $shown = & $Provider.FileNameValue $dlg
        if ($shown -isnot [string] -or -not [string]::Equals($shown, $path, [System.StringComparison]::Ordinal)) { Stop-Export '파일 이름 칸의 값이 붙여넣은 경로와 다릅니다' -Code 'filename-mismatch' }
        # Enter 직전에 다시 본다: 값이 맞아도 포커스가 다른 곳(다른 단추 등)으로 옮겨 갔으면 Enter 가 그곳을 누른다. 주인 창도 다시 읽는다.
        $beforeEnter = {
            $stillThere = & $exportFocusProbe $exportDialogHandle
            if ($stillThere -isnot [bool] -or -not $stillThere) { Stop-Export 'Enter 직전에 파일 이름 칸의 키보드 포커스가 확인되지 않았습니다' -Code 'enter-focus' }
            if (-not (Test-ExporterDialogOwner -Owner (& $exportOwnerProbe $exportDialogHandle) -RoomHwnd $exportRoomHandle)) { $exportState.OwnerLost = $true; Stop-Export 'Enter 직전에 저장 창이 Ctrl+S 를 누른 방 창에 딸린 창으로 확인되지 않았습니다' -Code 'enter-owner' }
            # 저장하면 쓰게 될 자리를 다시 본다(그 사이 링크로 바뀌었거나 무언가 생겼으면 Enter 를 누르지 않는다).
            Assert-ExporterTempNoLink -Path $exportTempPath
            if (Test-ExporterTempOccupied -Path $exportTempPath) { Stop-Export 'Enter 직전에 임시 저장 자리에 이미 파일이나 폴더가 있습니다' -Code 'enter-occupied' }
        }
        $exportTempPath = $path
        & $Provider.PressEnter $dlg $dlgTitle $beforeEnter
        $exportState.Sent = $true
        if ($null -ne $SentTemp) { $SentTemp.Path = $path }

        $ready = $false
        for ($i = 0; $i -lt $script:ExporterFilePollCount; $i++) {
            Assert-ExporterTempNoLink -Path $path
            $r = & $Provider.FileReady $path
            if ($r -is [bool] -and $r) { $ready = $true; break }
            & $Provider.Sleep $script:ExporterFilePollSleepMs
        }
        if (-not $ready) { Stop-Export '저장된 파일이 시간 안에 생기지 않았습니다' -Code 'file-timeout' }
        Assert-ExporterTempNoLink -Path $path
        $parsed = & $Provider.ReadExport $path
        if ($null -eq $parsed -or -not (Test-SameRoomName $parsed.Room $Room)) { Stop-Export '내보낸 파일의 방 이름이 요청한 방과 다릅니다' -Code 'file-room-mismatch' }
        if ($null -ne $OnExportFile) {
            Assert-ExporterTempNoLink -Path $path
            [void](& $OnExportFile $path)
        }
        $exportState.Saved = $true
        return @($parsed.Messages)
    }
    catch {
        if ($_.Exception -is [KakaoKitException]) { throw }
        Stop-Export ('예상하지 못한 오류(' + $_.Exception.GetType().Name + ')') -Code ('unexpected:' + $_.Exception.GetType().Name)
    }
    finally {
        # 정리: 남은 저장 창은 그 창 자신의 제목으로만 닫는다(주인이 확인된 창만. 주인을 잃은 창은 다른 방의 것일 수 있어 닫지 않는다).
        # 그 밖의 새 창과 닫히지 않은 창은 닫지 않고 경고만 남긴다(제목이 비어 있어도 마찬가지). 경고는 한 번만 남긴다.
        try {
            $closable = ($null -ne $dlg -and -not $exportState.OwnerLost)
            $now = @(& $Provider.Windows)
            # 닫기 직전에 주인 창을 한 번 더 읽는다. 앞 단계가 어디서 멈췄든, 지금 이 방 창의 것으로 확인되지 않으면(읽기 실패 포함) 닫지 않고 아래에서 경고만 남긴다.
            if ($closable -and @($now | Where-Object { [long]$_.Hwnd -eq $dlg }).Count -gt 0) {
                try { $closable = [bool](Test-ExporterDialogOwner -Owner (& $Provider.DialogOwner $dlg) -RoomHwnd $roomHwnd) }
                catch { $closable = $false }
            }
            $warnStray = $false
            $dialogLeft = $false
            $closeRequested = $false
            if ($closable -and @($now | Where-Object { [long]$_.Hwnd -eq $dlg }).Count -gt 0) {
                $closeRequested = $true
                & $Provider.CloseWindow $dlg $dlgTitle
                # 닫기 요청은 결과를 돌려주지 않으므로 잠깐 뒤에 다시 보고, 남아 있으면 알린다.
                & $Provider.Sleep 300
                if (@(@(& $Provider.Windows) | Where-Object { [long]$_.Hwnd -eq $dlg }).Count -gt 0) { $warnStray = $true; $dialogLeft = $true }
            }
            $strays = @($now | Where-Object { $before -notcontains [long]$_.Hwnd -and (-not $closable -or [long]$_.Hwnd -ne $dlg) })
            # 저장에 성공했고 저장 창에 닫기를 한 번도 요청하지 않았을 때만 완료 창인지 본다. 완료 창이면 알리지 않고 기록에만 남긴다.
            $doneWindow = $false
            if ($WaitNotice -and $exportState.Saved -and -not $closeRequested) { $doneWindow = Test-ExporterDoneWindow -Provider $Provider -Strays $strays -Before $before -RoomHwnd $roomHwnd }
            if ($strays.Count -gt 0 -and -not $doneWindow) { $warnStray = $true }
            if ($warnStray) { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.strayWindow') -Key 'export.strayWindow') }
            if (($warnStray -or $doneWindow) -and $Provider.ContainsKey('LogStray')) {
                $strayLine = Get-ExporterStrayLogLine -Strays $strays -DialogLeft $dialogLeft
                if ($doneWindow) { $strayLine += ' known=done-window' }
                try { [void](& $Provider.LogStray $strayLine) }
                catch { }
            }
        }
        catch { }
        # 임시 파일에는 대화 내용이 들어 있다. 지우기가 실패하면 조용히 넘기지 않고 알린다(경고에는 본문과 전체 경로를 넣지 않는다).
        # 파일이 아직 없으면 지우기는 예외 없이 끝나므로, 예외가 났다는 것은 실제로 지우지 못했다는 뜻이다. 결과와 종료 코드는 바꾸지 않는다.
        # 링크 너머나 우리가 만든 것이 확인되지 않은 항목(저장 Enter 를 보내기 전에 생긴 것)은 지우지 않고 같은 경고로 알린다.
        $deleteFailed = $false
        try {
            Assert-ExporterTempNoLink -Path $path
            if ($exportState.Sent) { & $Provider.DeleteFile $path }
            elseif (Test-ExporterTempOccupied -Path $path) { $deleteFailed = $true }
        }
        catch { $deleteFailed = $true }
        if ($deleteFailed) { try { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.tempFileLeft') -Key 'export.tempFileLeft') } catch { } }
    }
}

# 보내기(Send)의 내보내기 훅($script:SendExporter)에 넣을 스크립트 블록: 방 이름과 보낸 분을 받아 그 방의 메시지 목록을 돌려준다.
# kakao send 명령이 실제 실행일 때 연결한다(SendCommand.ps1). 보내기 전·후에 보낸 글을 확인할 때 불린다(사용자 승인으로 보내기가 열린 뒤 2026-12-15).
function Get-DefaultSendExporter {
    return { param($room, $since) Export-KakaoRoomMessages -Room ([string]$room) }
}
