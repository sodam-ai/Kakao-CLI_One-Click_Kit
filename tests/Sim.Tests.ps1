# 압축 시험: 가짜 창·가짜 프로세스·가짜 내보내기 파일로 실제 사용 장면을 재현한다. 실제 카카오톡과 실제 입력 함수는 부르지 않는다.
# 제품의 명령 계층(open·export·send·status)과 가드(Send-KeyCombo 등)를 그대로 돌리고, 바닥의 입력·창·시계만 가짜로 바꾼다.
# 통과 기준(TASKS.md '압축 시험 통과 기준'): ① 실제 입력 함수 호출 0 ② 기대 결과·종료 코드 100% 일치 ③ 로그·출력의 방 이름·대화 표식 0건.
# ③의 예외(제품 설계): 화면 안내 문구 중 방 이름을 넣는 문구와 kakao.log 의 방 이름 칸. 이 두 곳만 빼고 검사한다. 대화 표식은 예외가 없다.
# AI 의 표준 입력 보내기(--stdin, 방 이름 비공개)는 예외 없이 0건이어야 한다.
$libs = @('ErrorCodes', 'Config', 'Log', 'Parse', 'Export', 'Clip', 'Win32', 'Guard', 'InputProbe', 'Foreground', 'Room', 'Exporter', 'Verify', 'Status', 'Send', 'SendCommand', 'OpenCommand', 'ExportCommand', 'InfoCommands')
. ([System.IO.Path]::Combine($PSScriptRoot, '_Load.ps1'))
# 로그인·잠금 화면의 구조 이름은 가정값이다(한곳에 모아 둔 파일).
. ([System.IO.Path]::Combine($PSScriptRoot, 'fixtures', 'AssumedScreens.ps1'))

# 전역 KitSim 에 원래 값이 있으면 보관했다가, 시험이 예외로 멈춰도 파일 끝의 finally 에서 되돌린다.
$SimHadGlobal = Test-Path -LiteralPath 'variable:global:KitSim'
$SimOldGlobal = $null
if ($SimHadGlobal) { $SimOldGlobal = $global:KitSim }
try {
$global:KitSim = @{ RealCalls = 0; Scenes = 0; LockHeld = $false; Redirected = $false; W = $null; Out = (New-Object System.Collections.ArrayList) }

$SimRoom = '모의비밀방QZX'
$SimMark = '대화표식QZX'
$SimBase = [datetime]'2026-12-15T10:00:30'

# ---------- 가짜 세계 ----------
function New-SimWindow([long]$Hwnd, [string]$Title, [string]$Class = 'EVA_Window_Dblclk', [string]$ProcessName = 'KakaoTalk') {
    return [pscustomobject]@{ Hwnd = $Hwnd; Title = $Title; Class = $Class; ProcessName = $ProcessName; Rect = [pscustomobject]@{ Left = 0; Top = 0; Right = 400; Bottom = 600 } }
}

function New-SimWorld {
    $w = @{
        Now = [long]1000000; Timers = New-Object System.Collections.ArrayList
        Windows = New-Object System.Collections.ArrayList; Fg = [long]100
        Login = 'loggedIn'; Search = $false; SearchText = ''; Clip = ''
        Covered = @(); ClickAfterMs = $null; ClickScheduled = $false; WaitHwnd = [long]0; Flicker = $false; Said = 0; CoverAtFocus = $false
        InputTick = [long]1; LastInputAt = [long]0; AlwaysBusy = $false
        OpenDelayMs = 200; SearchDelayMs = 0; DialogDelayMs = 100; FileDelayMs = 100
        OpenResult = 'ok'; NextRoomHwnd = [long]200; DialogOwner = $null; FileFocus = @(); FileNameOverride = $null; ExtraWindow = $false
        FileMode = 'normal'; FileRoom = $null; MessageCount = 3; Chat = New-Object System.Collections.ArrayList
        Status = @{}; After = @{}; Keys = New-Object System.Collections.ArrayList; Sent = 0; Draft = ''
        SendEffect = 'ok'; InputState = 'empty'; FocusOk = $true; EmptyAnswer = $true; BaselineFails = $false
        Mode = 'full'; Confirm = $true; RoomOpened = 0; RoomClosed = 0
    }
    [void]$w.Windows.Add((New-SimWindow 100 '카카오톡'))
    return $w
}

function Add-SimTimer([int]$DelayMs, [scriptblock]$Action, $Arg) {
    $w = $global:KitSim.W
    [void]$w.Timers.Add(@{ At = $w.Now + $DelayMs; Action = $Action; Arg = $Arg })
}

function Step-SimClock([int]$Ms) {
    $w = $global:KitSim.W
    $w.Now += $Ms
    foreach ($t in @($w.Timers | Where-Object { $_.At -le $w.Now } | Sort-Object { $_.At })) {
        $w.Timers.Remove($t)
        & $t.Action $w $t.Arg
    }
}

function Get-SimWindow([long]$Hwnd) { return @($global:KitSim.W.Windows | Where-Object { $_.Hwnd -eq $Hwnd })[0] }
function Remove-SimWindow([long]$Hwnd) { $x = Get-SimWindow $Hwnd; if ($x) { $global:KitSim.W.Windows.Remove($x) } }

function New-SimExportText {
    $w = $global:KitSim.W
    $head = $w.FileRoom; if (-not $head) { $head = $script:SimRoom }
    $lines = @(($head + ' 님과 카카오톡 대화'), '저장한 날짜 : 2026-12-15 10:00:00', '', '--------------- 2026년 12월 15일 화요일 ---------------')
    foreach ($m in $w.Chat) { $lines += ('[나] [오전 {0}] {1}' -f $m.Time, $m.Text) }
    return (($lines -join "`r`n") + "`r`n")
}

function Write-SimExportFile($Path) {
    $w = $global:KitSim.W
    $text = switch ($w.FileMode) { 'empty' { '' } 'malformed' { 'not an export ' + $script:SimMark } default { New-SimExportText } }
    [System.IO.File]::WriteAllText($Path, $text, (New-Object System.Text.UTF8Encoding($true)))
}

function Invoke-SimKeyEffect([long]$Hwnd, [string]$Key) {
    $w = $global:KitSim.W
    $kind = if ($Hwnd -eq 100) { 'main' } elseif ($Hwnd -ge 900) { 'dlg' } else { 'room' }
    $step = $kind + ':' + $Key
    [void]$w.Keys.Add($step)
    switch ($step) {
        'main:Ctrl+F' { if ($w.SearchDelayMs -gt 0) { Add-SimTimer $w.SearchDelayMs { param($x) $x.Search = $true } } else { $w.Search = $true } }
        'main:Ctrl+V' { $w.SearchText = $w.Clip }
        'main:Esc' { $w.Search = $false }
        'main:Enter' {
            Add-SimTimer $w.OpenDelayMs {
                param($x, $title)
                switch ($x.OpenResult) {
                    'ok' { [void]$x.Windows.Add((New-SimWindow $x.NextRoomHwnd $title)); $x.RoomOpened++ }
                    'wrongTitle' { [void]$x.Windows.Add((New-SimWindow $x.NextRoomHwnd ($title + ' 2'))) }
                    'two' { [void]$x.Windows.Add((New-SimWindow $x.NextRoomHwnd $title)); [void]$x.Windows.Add((New-SimWindow ($x.NextRoomHwnd + 1) $title)); $x.RoomOpened += 2 }
                    'none' { }
                }
                if ($x.OpenResult -ne 'none') { $x.Fg = $x.NextRoomHwnd }
            } $w.SearchText
        }
        'room:Ctrl+S' {
            Add-SimTimer $w.DialogDelayMs {
                param($x, $owner)
                [void]$x.Windows.Add((New-SimWindow 900 '다른 이름으로 저장' '#32770'))
                if ($x.ExtraWindow) { [void]$x.Windows.Add((New-SimWindow 901 '알림')) }
                $x.Fg = [long]900
                if ($null -eq $x.DialogOwner) { $x.DialogOwner = [long]$owner }
            } $Hwnd
        }
        'room:Ctrl+V' { $w.Draft = $w.Clip }
        'room:Enter' {
            $time = $script:SimBase.AddMilliseconds($w.Now - 1000000).ToString('h:mm')
            $add = { param($t) [void]$w.Chat.Add(@{ Time = $time; Text = $t }) }
            switch ($w.SendEffect) {
                'ok' { & $add $w.Draft }
                'lost' { }
                'altered' { & $add ($w.Draft + ' (수정)') }
                'otherAfter' { & $add $w.Draft; & $add ($script:SimMark + '-다른글') }
                'otherInstead' { & $add ($script:SimMark + '-다른글') }
                'twice' { & $add $w.Draft; & $add $w.Draft }
                'historyChanged' { $w.Chat[0] = @{ Time = $w.Chat[0].Time; Text = $script:SimMark + '-바뀐글' }; & $add $w.Draft }
                'historyRemoved' { $w.Chat.RemoveAt(0); & $add $w.Draft }
            }
            $w.Sent++
            $w.Draft = ''
        }
        'dlg:Ctrl+V' { $w.FileName = $w.Clip }
        'dlg:Enter' {
            Remove-SimWindow $Hwnd
            if ($w.FileMode -ne 'missing') { Add-SimTimer $w.FileDelayMs { param($x, $p) Write-SimExportFile $p } $w.FileName }
        }
    }
    if ($w.After.ContainsKey($step)) { & $w.After[$step] $w }
}

# ---------- 가짜 제공자(가드 함수는 제품 것 그대로) ----------
$SimKeyNames = @{ '17,83' = 'Ctrl+S'; '17,86' = 'Ctrl+V'; '17,70' = 'Ctrl+F'; '13' = 'Enter'; '27' = 'Esc' }

$SimInput = @{
    ProcessName   = { param($h) $x = Get-SimWindow $h; if ($x) { $x.ProcessName } else { '' } }
    Title         = { param($h) $x = Get-SimWindow $h; if ($x) { $x.Title } else { '' } }
    Foreground    = { $global:KitSim.W.Fg }
    SetForeground = { param($h) $w = $global:KitSim.W; if ($w.Covered -notcontains [long]$h -and (Get-SimWindow $h)) { $w.Fg = [long]$h } elseif ($w.Fg -eq [long]$h) { $w.Fg = [long]1 } }
    SendCombo     = {
        param($h, $title, $codes, $baseline)
        $w = $global:KitSim.W
        $key = $script:SimKeyNames[(($codes | ForEach-Object { [int]$_ }) -join ',')]
        $kind = if ($h -eq 100) { 'main' } elseif ($h -ge 900) { 'dlg' } else { 'room' }
        if ($w.Status.ContainsKey($kind + ':' + $key)) { return $w.Status[$kind + ':' + $key] }
        Invoke-SimKeyEffect ([long]$h) $key
        return 0
    }
    LastInputTick = { $global:KitSim.W.InputTick }
    IdleMs        = { $w = $global:KitSim.W; if ($w.AlwaysBusy) { 0 } else { $w.Now - $w.LastInputAt } }
    Sleep         = { param($ms) Step-SimClock $ms }
    PostClose     = { param($h) $x = Get-SimWindow $h; if ($x -and $x.Title -ceq $script:SimRoom) { $global:KitSim.W.RoomClosed++ }; Remove-SimWindow $h; if ($h -ge 900) { $global:KitSim.W.Fg = [long]1 } }
}

$SimForeground = @{
    NowMs        = { $global:KitSim.W.Now }
    Sleep        = { param($ms) Step-SimClock $ms }
    IsForeground = {
        param($h)
        $w = $global:KitSim.W
        $w.WaitHwnd = [long]$h
        if ($null -ne $w.ClickAfterMs -and -not $w.ClickScheduled) {
            $w.ClickScheduled = $true
            $click = {
                param($x)
                $x.Covered = @(); $x.Fg = $x.WaitHwnd; $x.InputTick++; $x.LastInputAt = $x.Now
                if ($x.Flicker) {
                    $x.Flicker = $false
                    Add-SimTimer 1000 { param($y) $y.Fg = [long]1 }
                    Add-SimTimer 5000 { param($y) $y.Fg = $y.WaitHwnd; $y.InputTick++; $y.LastInputAt = $y.Now }
                }
            }
            Add-SimTimer $w.ClickAfterMs $click
        }
        return ($w.Fg -eq [long]$h)
    }
    Say          = { param($t) $global:KitSim.W.Said++; Write-Host $t }
}

$SimRoomProvider = @{
    Windows        = { $global:KitSim.W.Windows.ToArray() }
    InputUntouched = { try { Assert-NoUserInterference -Provider $script:SimInput; $true } catch { $false } }
    WaitIdle       = { Wait-UserIdle -Seconds 2 -TimeoutSeconds 10 -Provider $script:SimInput }
    Raise          = { param($h, $t) Set-KakaoWindowFront -Hwnd ([long]$h) -ExpectedTitle $t -Provider $script:SimInput }
    WaitForeground = { param($h) [void](Wait-KakaoForeground -Hwnd ([long]$h) -Provider $script:SimForeground) }
    PressEnter     = { param($h, $t) Send-KeyCombo -Hwnd $h -Keys 'Enter' -ExpectedTitle $t -Provider $script:SimInput }
    OpenSearch     = { param($h, $t) Send-KeyCombo -Hwnd $h -Keys 'Ctrl+F' -ExpectedTitle $t -Provider $script:SimInput }
    PasteText      = { param($h, $text, $t) $global:KitSim.W.Clip = $text; Send-KeyCombo -Hwnd $h -Keys 'Ctrl+V' -ExpectedTitle $t -Provider $script:SimInput }
    MainScreen     = {
        param($h)
        $w = $global:KitSim.W
        $names = switch ($w.Login) {
            'loggedOut' { $script:AssumedScreenNames.loggedOut }
            'locked' { $script:AssumedScreenNames.locked }
            'friendsTab' { @('OnlineMainView_1', 'ContactListView_1') }
            default { @('OnlineMainView_1', 'ChatRoomListView_1', $(if ($w.Search) { 'SearchListCtrl_1' } else { 'ChatRoomListCtrl_1' })) }
        }
        ConvertTo-MainScreenState -Names $names
    }
    CloseSearch    = { param($h, $t) Send-KeyCombo -Hwnd $h -Keys 'Esc' -ExpectedTitle $t -Provider $script:SimInput }
    CloseWindow    = { param($h, $t) Close-KakaoWindow -Hwnd $h -ExpectedTitle $t -Provider $script:SimInput }
    Sleep          = { param($ms) Step-SimClock $ms }
}

$SimExporter = @{
    Windows         = $SimRoomProvider.Windows
    MakePath        = {
        $dir = [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify')
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.Path]::Combine($dir, 'v' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.txt')
    }
    WaitIdle        = $SimRoomProvider.WaitIdle
    Raise           = $SimRoomProvider.Raise
    WaitForeground  = $SimRoomProvider.WaitForeground
    PressCtrlS      = { param($h, $t) Send-KeyCombo -Hwnd $h -Keys 'Ctrl+S' -ExpectedTitle $t -Provider $script:SimInput }
    DialogOwner     = { param($d) $global:KitSim.W.DialogOwner }
    FileNameFocus   = {
        param($d)
        $w = $global:KitSim.W
        if ($w.FileFocus.Count -eq 0) { return $true }
        $answer = $w.FileFocus[0]
        $w.FileFocus = @($w.FileFocus | Select-Object -Skip 1)
        return $answer
    }
    PasteText       = { param($d, $p, $t, $check) $global:KitSim.W.Clip = $p; Send-KeyCombo -Hwnd $d -Keys 'Ctrl+V' -ExpectedTitle $t -Provider $script:SimInput -FinalCheck $check }
    FileNameValue   = { param($d) $w = $global:KitSim.W; if ($w.FileNameOverride) { $w.FileNameOverride } else { $w.FileName } }
    PressEnter      = { param($d, $t, $check) Send-KeyCombo -Hwnd $d -Keys 'Enter' -ExpectedTitle $t -Provider $script:SimInput -FinalCheck $check }
    FileReady       = { param($p) Test-Path -LiteralPath $p }
    ReadExport      = { param($p) ConvertFrom-KakaoExport -Path $p }
    DeleteFile      = { param($p) [System.IO.File]::Delete($p) }
    CloseWindow     = $SimRoomProvider.CloseWindow
    Sleep           = $SimRoomProvider.Sleep
    LogStray        = { param($line) Write-KitLog -Level 'warn' -Command 'export' -Result $line }
}

# 입력란 포커스 확인용 가짜 제공자(Confirm-InputFocus 의 Provider): 창 올리기·맨 앞 대기·손 떼기는 방 제공자와 같고, 포커스와 시계만 가짜 세계에서 읽는다.
$SimFocus = @{
    # CoverAtFocus: 방이 다 열린 뒤 입력란 확인이 창을 올리려는 순간 방 창이 다른 창에 가려지는 장면(한 번만).
    Raise          = { param($h, $t) $w = $global:KitSim.W; if ($w.CoverAtFocus) { $w.CoverAtFocus = $false; $w.Covered = @([long]$h); $w.Fg = [long]1 }; Set-KakaoWindowFront -Hwnd ([long]$h) -ExpectedTitle $t -Provider $script:SimInput }
    WaitForeground = { param($h) [void](Wait-KakaoForeground -Hwnd ([long]$h) -Provider $script:SimForeground) }
    WaitIdle       = { Wait-UserIdle -Seconds 2 -TimeoutSeconds 10 -Provider $script:SimInput }
    HasFocus       = { param($h) [bool]$global:KitSim.W.FocusOk }
    NowMs          = { $global:KitSim.W.Now }
    Sleep          = { param($ms) Step-SimClock $ms }
}

# 보내기 잠금은 이 가짜 제공자의 Ready 로만 연다. 제품의 승인 스위치와 확인 버전 파일은 건드리지 않는다.
$SimSend = @{
    Ready             = { $true }
    Mode              = { $global:KitSim.W.Mode }
    KakaoVersion      = { '0.0.0.sim' }
    Now               = { $script:SimBase.AddMilliseconds($global:KitSim.W.Now - 1000000) }
    LockHeld          = { $true }
    OpenRoom          = { param($name, $caller) Open-KakaoRoom -Name $name -Caller $caller -Action 'send' -Provider $script:SimRoomProvider }
    ReadInputState    = { param($h, $t) $global:KitSim.W.InputState }
    ConfirmInputEmpty = { param($t) $global:KitSim.W.EmptyAnswer }
    WaitIdle          = $SimRoomProvider.WaitIdle
    # 제품의 입력란 확인(Confirm-InputFocus)을 가짜 창·시계·포커스로 그대로 돌린다: 방을 연 뒤 창이 가려지면 클릭을 기다리다 멈추는 길도 거친다.
    FocusInput        = { param($h, $t) [void](Confirm-InputFocus -Hwnd ([long]$h) -Title $t -Provider $script:SimFocus) }
    PasteEnter        = {
        param($h, $text, $t, $progress)
        $global:KitSim.W.Clip = $text
        Send-KeyCombo -Hwnd $h -Keys 'Ctrl+V' -ExpectedTitle $t -Provider $script:SimInput
        $progress.KeysSent = $true
        Send-KeyCombo -Hwnd $h -Keys 'Enter' -ExpectedTitle $t -Provider $script:SimInput
    }
    ReadBaseline      = {
        param($room)
        if ($global:KitSim.W.BaselineFails) { return $null }
        return @(Export-KakaoRoomMessages -Room $room -Provider $script:SimExporter)
    }
    VerifySent        = {
        param($room, $text, $id, $since, $baseline)
        Confirm-SentMessage -Room $room -Text $text -Since $since -SelfOnly $true -Baseline $baseline -Export { param($r, $s) Export-KakaoRoomMessages -Room $r -Provider $script:SimExporter }
    }
    CloseRoom         = { param($opened) [void](Close-KitOpenedWindow -Opened $opened -Provider $script:SimRoomProvider) }
}

# ---------- 장면 실행과 판정 ----------
function Set-SimConfig($Room) {
    $p = Get-KitPaths
    New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
    $self = ($Room.Type -ne 'normal')
    $entry = @{ name = $script:SimRoom; type = $Room.Type; verified = $self; canRead = $true; canSend = $self; selfOnly = $self; aiRead = $Room.AiRead; aiSend = $Room.AiSend; noDraft = $Room.NoDraft }
    $json = @{ version = 1; consentAcceptedAt = '2026-12-15T09:00:00'; lastRoom = $null; rooms = @($entry) } | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($p.ConfigFile, $json, (New-Object System.Text.UTF8Encoding($false)))
}

# 장면 하나를 새 세계·새 데이터 폴더에서 돌리고 판정에 필요한 값을 모은다. 방 이름·대화 글은 결과의 참/거짓·개수로만 밖에 낸다.
function Invoke-SimScene($Case) {
    $sim = $global:KitSim
    $sim.Scenes++
    $sim.LockHeld = [bool]$Case.LockHeld
    $sim.Redirected = [bool]$Case.Redirected
    $sim.RealCalls = 0
    $sim.Out.Clear()
    $sim.W = New-SimWorld
    $w = $sim.W
    for ($i = 1; $i -le $w.MessageCount; $i++) { [void]$w.Chat.Add(@{ Time = '9:00'; Text = ('{0}-{1}' -f $script:SimMark, $i) }) }
    $room = @{ Type = 'self'; AiRead = $true; AiSend = $true; NoDraft = $true }
    if ($Case.Room) { foreach ($k in @($Case.Room.Keys)) { $room[$k] = $Case.Room[$k] } }
    if ($Case.World) { foreach ($k in @($Case.World.Keys)) { $w[$k] = $Case.World[$k] } }
    if ($Case.World -and $Case.World.ContainsKey('MessageCount')) {
        $w.Chat.Clear()
        for ($i = 1; $i -le $w.MessageCount; $i++) { [void]$w.Chat.Add(@{ Time = '9:00'; Text = ('{0}-{1}' -f $script:SimMark, $i) }) }
    }
    if ($Case.Before) { & $Case.Before $w }

    $result = @{}
    Use-TempHome {
        Set-SimConfig $room
        $data = (Get-KitPaths).DataDir
        Reset-InputBaseline
        $exits = @()
        $calls = New-Object System.Collections.ArrayList
        $runs = 1; if ($Case.Then) { $runs = 2 }
        $oldEnv = $env:KAKAO_NON_INTERACTIVE
        try {
            if ($Case.EnvNonInteractive) { $env:KAKAO_NON_INTERACTIVE = '1' }
            for ($run = 1; $run -le $runs; $run++) {
                $argv = @('--room', $script:SimRoom)
                if ($Case.Cmd -eq 'export') { $argv = @($script:SimRoom) }
                if ($Case.Human) { $argv += '--human' }
                # NonInteractive = 'first' 면 첫 실행에만 붙인다(다음 실행이 다시 대화형인지 본다).
                if ($Case.NonInteractive -and ($run -eq 1 -or $Case.NonInteractive -ne 'first')) { $argv += '--non-interactive' }
                $from = $sim.Out.Count
                switch ($Case.Cmd) {
                    'open' { $exits += Invoke-OpenCommand -Argv $argv -Provider $script:SimRoomProvider }
                    'export' {
                        $provider = @{ Room = $script:SimRoomProvider; Exporter = $script:SimExporter; Mode = { $global:KitSim.W.Mode }; ConfirmUnverified = { $global:KitSim.W.Confirm } }
                        $exits += Invoke-ExportCommand -Argv $argv -Provider $provider
                    }
                    'send' {
                        $body = $script:SimMark + '-보낼글'
                        $file = [System.IO.Path]::Combine($data, 'body.txt')
                        if ($Case.Via -eq 'stdin') {
                            $sim.Body = $body
                            $argv += '--stdin'
                        }
                        else {
                            [System.IO.File]::WriteAllText($file, $body, (New-Object System.Text.UTF8Encoding($false)))
                            $argv += @('--file', $file)
                        }
                        if ($Case.DryRun) { $argv += '--dry-run' }
                        if (-not $Case.NoYes) { $argv += '--yes' }
                        $attempt = 'sim-1'; if ($run -eq 2 -and $Case.RetryId) { $attempt = $Case.RetryId }
                        if (-not $Case.NoId) { $argv += @('--attempt-id', $attempt) }
                        $exits += Invoke-SendCommand -Argv $argv -Provider $script:SimSend
                        if (Test-Path -LiteralPath $file) { [System.IO.File]::Delete($file) }
                    }
                }
                # 호출마다 나온 줄을 따로 남긴다(안내가 호출별로 정확히 한 번인지 본다).
                [void]$calls.Add(@($sim.Out.ToArray() | Select-Object -Skip $from))
                if ($run -eq 1 -and $Case.Then) {
                    & $Case.Then $sim.W
                    # 재시도 직전 값: 두 번째 호출이 실제로 한 일만 따로 센다.
                    $base = @{ Opened = $sim.W.RoomOpened; Closed = $sim.W.RoomClosed; Enter = @($sim.W.Keys | Where-Object { $_ -ceq 'main:Enter' }).Count; Out = $sim.Out.Count }
                }
            }
            if ($Case.Then) {
                $result.Retry = @{
                    Opened = $sim.W.RoomOpened - $base.Opened
                    Closed = $sim.W.RoomClosed - $base.Closed
                    Enter  = @($sim.W.Keys | Where-Object { $_ -ceq 'main:Enter' }).Count - $base.Enter
                    Out    = @($sim.Out.ToArray() | Select-Object -Skip $base.Out)
                }
            }
        }
        finally { $env:KAKAO_NON_INTERACTIVE = $oldEnv }
        $files = Read-SimArtifacts
        $exportsDir = [System.IO.Path]::Combine($data, 'exports')
        $result.Stored = [bool]((Test-Path -LiteralPath $exportsDir) -and @(Get-ChildItem -LiteralPath $exportsDir -Recurse -File -Filter 'latest.txt').Count -gt 0)
        $verify = [System.IO.Path]::Combine($data, 'verify')
        $result.TempLeft = 0; if (Test-Path -LiteralPath $verify) { $result.TempLeft = @(Get-ChildItem -LiteralPath $verify -File).Count }
        $result.Exits = $exits
        $result.Calls = $calls.ToArray()
        $result.Log = $files.Log
        $result.Other = $files.Other
    }
    $result.Out = @($sim.Out.ToArray())
    $result.Leaks = Get-SimLeakCount $result ($Case.Via -eq 'stdin')
    $result.RoomWindows = @($w.Windows | Where-Object { $_.Title -eq $script:SimRoom }).Count
    $result.Keys = @($w.Keys)
    $result.Sent = $w.Sent
    $result.Said = $w.Said
    $result.Opened = $w.RoomOpened
    $result.Closed = $w.RoomClosed
    $result.RealCalls = $sim.RealCalls
    return $result
}

# 임시 데이터 폴더를 지우기 전에 기록과 그 밖의 파일을 읽는다(Use-TempHome 안에서 부른다).
# 저장 자료(설정·보관한 대화·목록)와 시험이 만든 본문 파일을 뺀 나머지 파일이 검사 대상이다.
function Read-SimArtifacts {
    $data = (Get-KitPaths).DataDir
    $logFile = [System.IO.Path]::Combine($data, 'logs', 'kakao.log')
    $log = @(); if (Test-Path -LiteralPath $logFile) { $log = @([System.IO.File]::ReadAllLines($logFile, [System.Text.Encoding]::UTF8)) }
    $other = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $data -Recurse -File)) {
        $rel = $f.FullName.Substring($data.Length).TrimStart('\')
        if ($rel -eq 'config.json' -or $rel -eq 'manifest.json' -or $rel -eq 'body.txt' -or $rel.StartsWith('exports\') -or $rel.StartsWith('logs\')) { continue }
        $other += [System.IO.File]::ReadAllText($f.FullName)
    }
    return @{ Log = $log; Other = $other }
}

# 방 이름을 넣도록 설계된 화면 문구(이 문구와 글자 그대로 같은 줄만 예외).
function Get-SimAllowedLines {
    $keys = 'open.done', 'open.alreadyOpen', 'open.readMarkWarning', 'room.notAllowed', 'room.ambiguousWindows', 'room.openTimeout', 'room.originUnclear', 'send.preview', 'send.confirmed', 'export.notAllowed', 'guard.titleMismatch'
    foreach ($k in $keys) { Get-Msg -Key $k -FormatArgs @($script:SimRoom) }
    foreach ($n in 0..5 + 500 + 3000) { Get-Msg -Key 'export.done' -FormatArgs @($script:SimRoom, $n) }
}

function Get-SimLeakCount($Result, [bool]$Hidden) {
    $allowed = @(Get-SimAllowedLines)
    $leaks = 0
    foreach ($line in @($Result.Out)) {
        if ($line.Contains($script:SimMark)) { $leaks++ }
        if ($line.Contains($script:SimRoom) -and ($Hidden -or $allowed -cnotcontains $line)) { $leaks++ }
    }
    foreach ($line in @($Result.Log)) {
        if ($line.Contains($script:SimMark)) { $leaks++ }
        $check = $line
        if (-not $Hidden) {
            $cols = @($line -split ' \| ')
            if ($cols.Count -ge 5) { $cols[3] = ''; $check = $cols -join ' | ' }
        }
        if ($check.Contains($script:SimRoom)) { $leaks++ }
    }
    foreach ($text in @($Result.Other)) {
        if ($text.Contains($script:SimMark) -or $text.Contains($script:SimRoom)) { $leaks++ }
    }
    return $leaks
}

function Assert-SimScene($Case) {
    $r = Invoke-SimScene $Case
    # ① 실제 입력 함수 호출 0
    $r.RealCalls | Should Be 0
    # ② 기대 결과·종료 코드
    ($r.Exits -join ',') | Should Be ([string]$Case.Exit)
    if ($Case.Msg) {
        $msgArgs = @(); if ($Case.MsgArgs) { $msgArgs = @($Case.MsgArgs) }
        $shownMsg = Get-Msg -Key $Case.Msg -FormatArgs $msgArgs
        if ($Case.Cut) {
            # 번호를 저장한 뒤의 멈춤: 다시 실행을 권하는 문장만 빠지고 원인은 남으며, 직접 확인 안내가 이어진다.
            $shownMsg.Contains(' ' + $Case.Cut) | Should Be $true
            $shownMsg = $shownMsg.Replace(' ' + $Case.Cut, '')
            ($r.Out -ccontains (Get-Msg -Key 'send.afterAttempt')) | Should Be $true
            @($r.Out | Where-Object { $_ -match '다시\s*(해\s*주|하세요|실행하세요|실행해|하려면)' }).Count | Should Be 0
        }
        ($r.Out -ccontains $shownMsg) | Should Be $true
        # 보낸 결과를 모르거나 같은 시도 번호를 반복한 경우, 사람 화면에는 고정 안내 한 줄이 더 나온다(카카오톡에서 직접 확인).
        $next = $null
        if ($Case.Msg -in 'send.unknownResult', 'send.attemptRepeated', 'send.focusRequired') { $next = '다음: 카카오톡에서 직접 확인' }
        if ($Case.Msg -eq 'focus.required') { $next = '다음: 카카오톡 창을 한 번 클릭한 뒤 같은 명령을 다시 실행' }
        if ($next) {
            # 호출별로 센다: 이 문구로 멈춘 호출에는 안내가 정확히 1번, 그 밖의 호출에는 0번.
            for ($i = 0; $i -lt $r.Calls.Count; $i++) {
                $want = 0; if (@($r.Calls[$i]) -ccontains (Get-Msg -Key $Case.Msg -FormatArgs $msgArgs)) { $want = 1 }
                @($r.Calls[$i] | Where-Object { $_ -ceq $next }).Count | Should Be $want
            }
        }
    }
    if ($Case.Reason) { (@($r.Log | Where-Object { $_.EndsWith('reason=' + $Case.Reason) }).Count -gt 0) | Should Be $true }
    if ($Case.Cmd -eq 'export') { $r.Stored | Should Be ([bool](([string]$Case.Exit).EndsWith('0') -or $Case.Stored)) }
    if ($Case.NoKeys) { $r.Keys.Count | Should Be 0 }
    # 방 창에 붙여넣기·Enter 가 하나도 가지 않았다(방을 열고 확인하느라 쓴 키는 따지지 않는다).
    if ($Case.NoRoomKeys) { @($r.Keys | Where-Object { $_ -ceq 'room:Ctrl+V' -or $_ -ceq 'room:Enter' }).Count | Should Be 0 }
    if ($Case.Cmd -eq 'send') {
        $sent = 0; if ($Case.Sent) { $sent = $Case.Sent }
        $r.Sent | Should Be $sent
    }
    else {
        # 열기·내보내기는 아무것도 보내지 않는다: 전송 0, 방 창의 Enter·붙여넣기 0(내보내기의 저장 단축키만 허용).
        $r.Sent | Should Be 0
        $roomKeys = @(); if ($Case.Cmd -eq 'export') { $roomKeys = @('room:Ctrl+S') }
        @($r.Keys | Where-Object { $_.StartsWith('room:') -and $roomKeys -cnotcontains $_ }).Count | Should Be 0
        # 성공하면 방 창을 하나 열고 닫는다. 원래 열려 있던 방은 열지도 닫지도 않는다.
        if (([string]$Case.Exit) -ceq '0') {
            $once = 1; if ($Case.RoomLeft) { $once = 0 }
            ('{0},{1}' -f $r.Opened, $r.Closed) | Should Be ('{0},{0}' -f $once)
            @($r.Keys | Where-Object { $_ -ceq 'main:Enter' }).Count | Should Be $once
            if ($Case.Cmd -eq 'open' -and $once -eq 1) { ($r.Out -ccontains (Get-Msg -Key 'open.done' -FormatArgs @($script:SimRoom))) | Should Be $true }
        }
        # 다시 시도해 성공하는 장면: 두 번째 호출만 보고 방을 한 번 열고 닫았는지(Enter 1번)와 완료 안내를 확인한다.
        if ($Case.Then -and ([string]$Case.Exit).EndsWith(',0')) {
            ('{0},{1},{2}' -f $r.Retry.Opened, $r.Retry.Closed, $r.Retry.Enter) | Should Be '1,1,1'
            $done = 'open.done'; $doneArgs = @($script:SimRoom)
            if ($Case.Cmd -eq 'export') { $done = 'export.done'; $doneArgs = @($script:SimRoom, 3) }
            (@($r.Retry.Out) -ccontains (Get-Msg -Key $done -FormatArgs $doneArgs)) | Should Be $true
        }
    }
    $left = 0; if ($Case.RoomLeft) { $left = $Case.RoomLeft }
    $r.RoomWindows | Should Be $left
    if (-not $Case.TempMayRemain) { $r.TempLeft | Should Be 0 }
    if ($null -ne $Case.Said) { $r.Said | Should Be $Case.Said }
    # ③ 로그·출력의 방 이름·대화 표식 0건
    $r.Leaks | Should Be 0
}

# 장면 만들기: 기본 값에 덧붙일 값을 합친다.
function New-SimCase([string]$Name, [hashtable]$Base, [hashtable]$More) {
    $c = @{}
    foreach ($k in @($Base.Keys)) { $c[$k] = $Base[$k] }
    if ($More) { foreach ($k in @($More.Keys)) { $c[$k] = $More[$k] } }
    return @{ name = $Name; c = $c }
}

# 명령×호출자 네 가지와, 그중 내보내기 두 가지.
$SimCommands = @(
    @{ Label = 'open ai'; Base = @{ Cmd = 'open' } },
    @{ Label = 'open human'; Base = @{ Cmd = 'open'; Human = $true } },
    @{ Label = 'export ai'; Base = @{ Cmd = 'export' } },
    @{ Label = 'export human'; Base = @{ Cmd = 'export'; Human = $true } }
)
$SimExports = @($SimCommands[2], $SimCommands[3])

Describe '압축 시험(가짜 카카오톡)' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    Mock Write-Host { [void]$global:KitSim.Out.Add([string]$Object) }
    # 실제 입력·창·클립보드 함수: 부르면 세고 던진다.
    Mock Get-DefaultInputProvider { $global:KitSim.RealCalls++; throw 'real input' }
    Mock Get-DefaultRoomProvider { $global:KitSim.RealCalls++; throw 'real room' }
    Mock Get-DefaultExporterProvider { $global:KitSim.RealCalls++; throw 'real exporter' }
    Mock Get-DefaultForegroundProvider { $global:KitSim.RealCalls++; throw 'real foreground' }
    Mock Get-KakaoWindows { $global:KitSim.RealCalls++; throw 'real windows' }
    Mock Get-KakaoWindowOwner { $global:KitSim.RealCalls++; throw 'real owner' }
    Mock Use-TextClipboard { $global:KitSim.RealCalls++; throw 'real clipboard' }
    Mock Set-KitClipboardText { $global:KitSim.RealCalls++; throw 'real clipboard' }
    Mock Get-ClipboardSnapshot { $global:KitSim.RealCalls++; throw 'real clipboard' }
    Mock Restore-ClipboardSnapshot { $global:KitSim.RealCalls++; throw 'real clipboard' }
    Mock Get-KakaoMainScreen { $global:KitSim.RealCalls++; throw 'real uia' }
    Mock Get-KakaoInputState { $global:KitSim.RealCalls++; throw 'real uia' }
    Mock Get-KakaoInputFocus { $global:KitSim.RealCalls++; throw 'real uia' }
    Mock Get-KakaoInstallProvider { $global:KitSim.RealCalls++; throw 'real install' }
    Mock Get-ExporterFileNameBox { $global:KitSim.RealCalls++; throw 'real uia' }
    Mock Wait-ClipboardText { $global:KitSim.RealCalls++; throw 'real clipboard' }
    # 실행 잠금(PC 공용)은 잡지 않는다.
    Mock Enter-KitLock { if ($global:KitSim.LockHeld) { throw (New-GuardError -Key 'guard.locked') } }
    Mock Exit-KitLock { Reset-InputBaseline }
    Mock Test-InputRedirected { $global:KitSim.Redirected }
    Mock Open-SendInputStream { New-Object System.IO.MemoryStream -ArgumentList (, [System.Text.Encoding]::UTF8.GetBytes($global:KitSim.Body)) }

    $normal = @()
    foreach ($cmd in $SimCommands) {
        foreach ($type in 'self', 'normal') {
            foreach ($count in 1, 5) {
                $normal += New-SimCase "$($cmd.Label) $type msgs=$count" $cmd.Base @{ Exit = '0'; Room = @{ Type = $type }; World = @{ MessageCount = $count } }
            }
        }
        $normal += New-SimCase "$($cmd.Label) leftover-search" $cmd.Base @{ Exit = '0'; World = @{ Search = $true } }
    }
    It '정상: <name>' -TestCases $normal { param($name, $c) Assert-SimScene $c }

    # 로그인 상태별 안내(T6)
    $states = @(
        @{ Label = 'logged-out-window'; More = @{ Exit = '2'; Msg = 'room.unknownScreen'; NoKeys = $true; World = @{ Login = 'loggedOut' } } },
        @{ Label = 'logged-out-no-window'; More = @{ Exit = '3'; Msg = 'room.mainNotFound'; NoKeys = $true; Before = { param($w) $w.Windows.Clear() } } },
        @{ Label = 'locked'; More = @{ Exit = '2'; Msg = 'room.unknownScreen'; NoKeys = $true; World = @{ Login = 'locked' } } },
        @{ Label = 'friends-tab'; More = @{ Exit = '2'; Msg = 'room.unknownScreen'; NoKeys = $true; World = @{ Login = 'friendsTab' } } },
        @{ Label = 'not-running'; More = @{ Exit = '3'; Msg = 'room.mainNotFound'; NoKeys = $true; Before = { param($w) $w.Windows.Clear(); $w.Fg = [long]1 } } },
        @{ Label = 'two-main-windows'; More = @{ Exit = '3'; Msg = 'room.mainNotFound'; NoKeys = $true; Before = { param($w) [void]$w.Windows.Add((New-SimWindow 101 '카카오톡')) } } },
        @{ Label = 'two-room-windows'; More = @{ Exit = '2'; Msg = 'room.ambiguousWindows'; MsgArgs = @($SimRoom); NoKeys = $true; RoomLeft = 2; Before = { param($w) [void]$w.Windows.Add((New-SimWindow 210 $script:SimRoom)); [void]$w.Windows.Add((New-SimWindow 211 $script:SimRoom)) } } },
        @{ Label = 'other-process-main'; More = @{ Exit = '2'; NoKeys = $true; Before = { param($w) $w.Windows.Clear(); [void]$w.Windows.Add((New-SimWindow 100 '카카오톡' 'X' 'notepad')) }; Msg = 'guard.processMismatch' } }
    )
    $login = @()
    foreach ($s in $states) { foreach ($cmd in $SimCommands) { $login += New-SimCase "$($s.Label) $($cmd.Label)" $cmd.Base $s.More } }
    foreach ($cmd in $SimCommands) {
        $more = @{ RoomLeft = 1; NoKeys = $true; Before = { param($w) [void]$w.Windows.Add((New-SimWindow 210 $script:SimRoom)) } }
        if ($cmd.Base.Cmd -eq 'open') { $more.Exit = '0'; $more.Msg = 'open.alreadyOpen'; $more.MsgArgs = @($SimRoom) }
        else { $more.Exit = '2'; $more.Msg = 'export.alreadyOpen' }
        $login += New-SimCase "room-already-open $($cmd.Label)" $cmd.Base $more
    }
    It '로그인 상태별: <name>' -TestCases $login { param($name, $c) Assert-SimScene $c }

    $statusCases = @()
    foreach ($installed in $true, $false) {
        foreach ($running in $true, $false) {
            foreach ($ver in '1.0.0.sim', '2.0.0.sim') {
                foreach ($sendReady in $true, $false) {
                    $statusCases += @{ name = "installed=$installed running=$running ver=$ver ready=$sendReady"; installed = $installed; running = $running; ver = $ver; sendReady = $sendReady }
                }
            }
        }
    }
    It '상태 안내: <name>' -TestCases $statusCases {
        param($name, $installed, $running, $ver, $sendReady)
        $sim = $global:KitSim
        $sim.Scenes++; $sim.RealCalls = 0; $sim.Out.Clear()
        $sim.Installed = $installed; $sim.Running = $running; $sim.Ver = $ver; $sim.Ready = $sendReady
        $exit = $null
        Use-TempHome {
            Set-SimConfig @{ Type = 'self'; AiRead = $true; AiSend = $true; NoDraft = $true }
            $install = @{
                RegistryVersion = { if ($global:KitSim.Installed) { $global:KitSim.Ver } else { $null } }
                Processes       = { if ($global:KitSim.Running) { @{ Version = $global:KitSim.Ver; ExePath = 'C:\sim\KakaoTalk.exe' } } }
            }
            $script:simExit = Invoke-StatusCommand -InstallProvider $install -VerifiedList @('1.0.0.sim') -SendProvider @{ Ready = { $global:KitSim.Ready } }
            $script:simFiles = Read-SimArtifacts
        }
        $out = @($sim.Out.ToArray())
        # 화면·기록·그 밖의 파일 어디에도 방 이름·대화 표식이 없다(예외 없음).
        Get-SimLeakCount @{ Out = $out; Log = $script:simFiles.Log; Other = $script:simFiles.Other } $true | Should Be 0
        $sim.RealCalls | Should Be 0
        $script:simExit | Should Be 0
        $yesNo = if ($running) { Get-Msg -Key 'report.yes' } else { Get-Msg -Key 'report.no' }
        ($out -ccontains (Get-Msg -Key 'status.running' -FormatArgs @($yesNo))) | Should Be $true
        $full = ($ver -eq '1.0.0.sim' -and ($installed -or $running))
        ($out -ccontains (Get-Msg -Key $(if ($full) { 'status.mode.full' } else { 'status.mode.readonly' }))) | Should Be $true
        ($out -ccontains (Get-Msg -Key 'status.sendLocked')) | Should Be (-not $sendReady)
    }

    # 창 가림·클릭 대기(N4)
    $click = @()
    foreach ($cmd in $SimCommands) {
        foreach ($ms in 200, 1000, 5000, 30000, 60000, 100000, 116000) {
            $click += New-SimCase "main-covered click=$ms $($cmd.Label)" $cmd.Base @{ Exit = '0'; Said = 1; World = @{ Covered = @([long]100); Fg = [long]1; ClickAfterMs = $ms } }
        }
        foreach ($ms in $null, 119000, 130000) {
            $click += New-SimCase "main-covered timeout click=$ms $($cmd.Label)" $cmd.Base @{ Exit = '2'; Said = 1; NoKeys = $true; Msg = 'guard.clickWaitTimeout'; Reason = 'guard.clickWaitTimeout'; World = @{ Covered = @([long]100); Fg = [long]1; ClickAfterMs = $ms } }
        }
        $click += New-SimCase "main-covered flicker $($cmd.Label)" $cmd.Base @{ Exit = '0'; World = @{ Covered = @([long]100); Fg = [long]1; ClickAfterMs = 1000; Flicker = $true } }
    }
    # 방 창이 열린 뒤 가려지는 경우(내보내기의 두 번째 대기)
    $script:SimCoverRoom = { param($w) $w.Covered = @([long]200); $w.Fg = [long]1 }
    foreach ($cmd in $SimExports) {
        foreach ($ms in 500, 20000, 115000) {
            $click += New-SimCase "room-covered click=$ms $($cmd.Label)" $cmd.Base @{ Exit = '0'; Said = 1; World = @{ ClickAfterMs = $ms; After = @{ 'main:Enter' = { param($w) Add-SimTimer ($w.OpenDelayMs + 1) $script:SimCoverRoom } } } }
        }
        $click += New-SimCase "room-covered timeout $($cmd.Label)" $cmd.Base @{ Exit = '2'; Said = 1; Msg = 'guard.clickWaitTimeout'; Reason = 'guard.clickWaitTimeout'; World = @{ After = @{ 'main:Enter' = { param($w) Add-SimTimer ($w.OpenDelayMs + 1) $script:SimCoverRoom } } } }
    }
    It '창 가림·클릭 대기: <name>' -TestCases $click { param($name, $c) Assert-SimScene $c }

    # 비대화 모드(--non-interactive, KAKAO_NON_INTERACTIVE=1): 맨 앞이 아니면 사람을 기다리지 않고 종료 8. 곧 클릭될 상황이어도 기다리지 않는다.
    $quiet = @()
    foreach ($cmd in $SimCommands) {
        $quiet += New-SimCase "front ok $($cmd.Label)" $cmd.Base @{ Exit = '0'; Said = 0; NonInteractive = $true }
        $quiet += New-SimCase "main-covered $($cmd.Label)" $cmd.Base @{ Exit = '8'; NonInteractive = $true; Said = 0; NoKeys = $true; Msg = 'focus.required'; Reason = 'focus.required site=room-main tries=3'; World = @{ Covered = @([long]100); Fg = [long]1; ClickAfterMs = 200 } }
        $quiet += New-SimCase "main-covered env-only $($cmd.Label)" $cmd.Base @{ Exit = '8'; EnvNonInteractive = $true; Said = 0; NoKeys = $true; Msg = 'focus.required'; Reason = 'focus.required site=room-main tries=3'; World = @{ Covered = @([long]100); Fg = [long]1; ClickAfterMs = 200 } }
        $quiet += New-SimCase "flag-does-not-leak $($cmd.Label)" $cmd.Base @{ Exit = '8,0'; NonInteractive = 'first'; Said = 1; Msg = 'focus.required'; World = @{ Covered = @([long]100); Fg = [long]1; ClickAfterMs = 3000 }; Then = { param($w) } }
    }
    foreach ($cmd in $SimExports) {
        $quiet += New-SimCase "room-covered $($cmd.Label)" $cmd.Base @{ Exit = '8'; NonInteractive = $true; Said = 0; Msg = 'focus.required'; Reason = 'focus.required site=room-window tries=3'; World = @{ After = @{ 'main:Enter' = { param($w) Add-SimTimer ($w.OpenDelayMs + 1) $script:SimCoverRoom } } } }
    }
    It '비대화 모드(열기·내보내기): <name>' -TestCases $quiet { param($name, $c) Assert-SimScene $c }

    # 지연
    $delay = @()
    foreach ($cmd in $SimCommands) {
        foreach ($ms in 0, 1000, 4000, 7500) { $delay += New-SimCase "open-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '0'; World = @{ OpenDelayMs = $ms } } }
        # 방 창 대기 한도는 open 8초, export 15초(KK-SAVE-STABLE ④).
        $isExport = $cmd.Base.Cmd -eq 'export'
        foreach ($ms in $(if ($isExport) { 9000, 14000 } else { @() })) { $delay += New-SimCase "open-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '0'; World = @{ OpenDelayMs = $ms } } }
        foreach ($ms in $(if ($isExport) { 16000, 30000 } else { 9000, 30000 })) { $delay += New-SimCase "open-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '3'; Msg = 'room.openTimeout'; MsgArgs = @($SimRoom); World = @{ OpenDelayMs = $ms } } }
        foreach ($ms in 300, 1000) { $delay += New-SimCase "search-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '0'; World = @{ SearchDelayMs = $ms } } }
        foreach ($ms in 2000, 9000) { $delay += New-SimCase "search-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '2'; Msg = 'room.searchNotOpened'; World = @{ SearchDelayMs = $ms } } }
        $delay += New-SimCase "user-busy-3s $($cmd.Label)" $cmd.Base @{ Exit = '0'; Before = { param($w) $w.LastInputAt = $w.Now + 3000 } }
        $delay += New-SimCase "user-busy-always $($cmd.Label)" $cmd.Base @{ Exit = '2'; NoKeys = $true; Msg = 'guard.userBusy'; World = @{ AlwaysBusy = $true } }
    }
    foreach ($cmd in $SimExports) {
        foreach ($ms in 0, 1000, 2500) { $delay += New-SimCase "dialog-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '0'; World = @{ DialogDelayMs = $ms } } }
        foreach ($ms in 4000, 20000) { $delay += New-SimCase "dialog-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'save-dialog-missing'; World = @{ DialogDelayMs = $ms } } }
        foreach ($ms in 0, 2000, 9000) { $delay += New-SimCase "file-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '0'; World = @{ FileDelayMs = $ms } } }
        foreach ($ms in 11000, 60000) { $delay += New-SimCase "file-delay=$ms $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'file-timeout'; World = @{ FileDelayMs = $ms } } }
    }
    It '지연: <name>' -TestCases $delay { param($name, $c) Assert-SimScene $c }

    # 오류: 키 단계마다 가드 실패 상태
    $guardKeys = @{ 1 = 'guard.processMismatch'; 2 = 'guard.titleMismatch'; 3 = 'guard.notForeground'; 4 = 'guard.userInterference'; 5 = 'guard.keysHeld'; 9 = 'guard.sendFailed' }
    $errors = @()
    foreach ($step in 'main:Ctrl+F', 'main:Ctrl+V', 'main:Enter', 'room:Ctrl+S', 'dlg:Ctrl+V', 'dlg:Enter') {
        foreach ($code in 1, 2, 3, 4, 5, 9) {
            $title = if ($step.StartsWith('main')) { '카카오톡' } elseif ($step.StartsWith('room')) { $SimRoom } else { '다른 이름으로 저장' }
            $case = @{ Cmd = 'export'; Exit = '2'; Reason = $guardKeys[$code]; World = @{ Status = @{ $step = $code } } }
            $case.Msg = $guardKeys[$code]; $case.MsgArgs = @($title)
            $errors += New-SimCase "guard=$code at $step" $case @{}
        }
    }
    foreach ($cmd in $SimCommands) {
        $errors += New-SimCase "wrong-title-window $($cmd.Label)" $cmd.Base @{ Exit = '2'; Msg = 'room.originUnclear'; MsgArgs = @($SimRoom); World = @{ OpenResult = 'wrongTitle' } }
        $errors += New-SimCase "two-windows-opened $($cmd.Label)" $cmd.Base @{ Exit = '2'; Msg = 'room.ambiguousWindows'; MsgArgs = @($SimRoom); RoomLeft = 2; World = @{ OpenResult = 'two' } }
        $errors += New-SimCase "no-window-opened $($cmd.Label)" $cmd.Base @{ Exit = '3'; Msg = 'room.openTimeout'; MsgArgs = @($SimRoom); World = @{ OpenResult = 'none' } }
        $errors += New-SimCase "human-touch-after-search $($cmd.Label)" $cmd.Base @{ Exit = '2'; Msg = 'guard.userInterference'; World = @{ After = @{ 'main:Ctrl+F' = { param($w) Add-SimTimer 50 { param($x) $x.InputTick++ } } } } }
    }
    foreach ($cmd in $SimExports) {
        $errors += New-SimCase "dialog-owner-wrong $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'save-dialog-owner'; World = @{ DialogOwner = [long]555 } }
        $errors += New-SimCase "dialog-owner-unknown $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'save-dialog-owner'; World = @{ DialogOwner = 'x' } }
        $errors += New-SimCase "filename-no-focus $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'filename-focus'; World = @{ FileFocus = @($false) } }
        $errors += New-SimCase "focus-lost-before-paste $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'paste-focus'; World = @{ FileFocus = @($true, $false) } }
        $errors += New-SimCase "focus-lost-before-enter $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'enter-focus'; World = @{ FileFocus = @($true, $true, $false) } }
        $errors += New-SimCase "filename-mismatch $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'filename-mismatch'; World = @{ FileNameOverride = 'C:\other.txt' } }
        $errors += New-SimCase "extra-window $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'extra-new-window'; World = @{ ExtraWindow = $true } }
    }
    $errors += New-SimCase 'room-not-read-allowed-for-ai open' @{ Cmd = 'open' } @{ Exit = '6'; NoKeys = $true; Msg = 'room.notAllowed'; MsgArgs = @($SimRoom); Room = @{ AiRead = $false } }
    $errors += New-SimCase 'room-not-read-allowed-for-ai export' @{ Cmd = 'export' } @{ Exit = '6'; NoKeys = $true; Msg = 'export.notAllowed'; MsgArgs = @($SimRoom); Room = @{ AiRead = $false } }
    $errors += New-SimCase 'ai-pretends-human open' @{ Cmd = 'open'; Human = $true } @{ Exit = '7'; NoKeys = $true; Redirected = $true }
    $errors += New-SimCase 'ai-pretends-human export' @{ Cmd = 'export'; Human = $true } @{ Exit = '7'; NoKeys = $true; Redirected = $true }
    $errors += New-SimCase 'unverified-version ai' @{ Cmd = 'export' } @{ Exit = '4'; NoKeys = $true; Msg = 'export.unverifiedAi'; World = @{ Mode = 'readonly' } }
    $errors += New-SimCase 'unverified-version human declines' @{ Cmd = 'export'; Human = $true } @{ Exit = '1'; NoKeys = $true; Msg = 'export.declined'; World = @{ Mode = 'readonly'; Confirm = $false } }
    $errors += New-SimCase 'unverified-version human accepts' @{ Cmd = 'export'; Human = $true } @{ Exit = '0'; World = @{ Mode = 'readonly' } }
    It '오류: <name>' -TestCases $errors { param($name, $c) Assert-SimScene $c }

    # 내보내기 파일
    $files = @()
    foreach ($cmd in $SimExports) {
        foreach ($n in 0, 1, 500, 3000) { $files += New-SimCase "file-normal msgs=$n $($cmd.Label)" $cmd.Base @{ Exit = '0'; World = @{ MessageCount = $n } } }
        $files += New-SimCase "file-empty $($cmd.Label)" $cmd.Base @{ Exit = '3'; World = @{ FileMode = 'empty' } }
        $files += New-SimCase "file-malformed $($cmd.Label)" $cmd.Base @{ Exit = '3'; World = @{ FileMode = 'malformed' } }
        $files += New-SimCase "file-other-room $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'file-room-mismatch'; World = @{ FileRoom = '다른방' } }
        $files += New-SimCase "file-late $($cmd.Label)" $cmd.Base @{ Exit = '0'; World = @{ FileDelayMs = 9500 } }
        $files += New-SimCase "file-missing $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'file-timeout'; World = @{ FileMode = 'missing' } }
    }
    It '내보내기 파일: <name>' -TestCases $files { param($name, $c) Assert-SimScene $c }

    # 재시작·종료
    $restart = @()
    $quit = { param($w) $w.Windows.Clear(); $w.Timers.Clear(); $w.Fg = [long]1 }
    $start = { param($w) $w.Windows.Clear(); [void]$w.Windows.Add((New-SimWindow 100 '카카오톡')); $w.Fg = [long]100; $w.Status = @{}; $w.After = @{}; $w.Search = $false; $w.DialogOwner = $null; $w.Covered = @(); Step-SimClock 5000 }
    foreach ($cmd in $SimCommands) {
        $restart += New-SimCase "not-running-then-started $($cmd.Label)" $cmd.Base @{ Exit = '3,0'; Msg = 'room.mainNotFound'; Before = $quit; Then = $start }
        $restart += New-SimCase "locked-then-unlocked $($cmd.Label)" $cmd.Base @{ Exit = '2,0'; Msg = 'room.unknownScreen'; World = @{ Login = 'locked' }; Then = { param($w) $w.Login = 'loggedIn' } }
        $restart += New-SimCase "quit-after-enter-then-restart $($cmd.Label)" $cmd.Base @{ Exit = '3,0'; Msg = 'room.openTimeout'; MsgArgs = @($SimRoom); World = @{ After = @{ 'main:Enter' = $quit } }; Then = $start }
        $restart += New-SimCase "restarted-during-click-wait $($cmd.Label)" $cmd.Base @{ Exit = '2'; NoKeys = $true; Msg = 'guard.clickWaitTimeout'; World = @{ Covered = @([long]100); Fg = [long]1; After = @{} }; Before = { param($w) Add-SimTimer 3000 { param($x) $x.Windows.Clear(); [void]$x.Windows.Add((New-SimWindow 111 '카카오톡')); $x.Fg = [long]111 } } }
        $restart += New-SimCase "other-run-holds-lock $($cmd.Label)" $cmd.Base @{ Exit = '2'; NoKeys = $true; Msg = 'guard.locked'; LockHeld = $true }
    }
    foreach ($cmd in $SimExports) {
        $restart += New-SimCase "quit-after-ctrl-s-then-restart $($cmd.Label)" $cmd.Base @{ Exit = '2,0'; Reason = 'save-dialog-missing'; World = @{ After = @{ 'room:Ctrl+S' = $quit } }; Then = $start }
        $restart += New-SimCase "quit-after-ctrl-s $($cmd.Label)" $cmd.Base @{ Exit = '2'; Reason = 'save-dialog-missing'; World = @{ After = @{ 'room:Ctrl+S' = $quit } } }
        $restart += New-SimCase "file-timeout-then-retry $($cmd.Label)" $cmd.Base @{ Exit = '2,0'; Reason = 'file-timeout'; Stored = $true; World = @{ FileMode = 'missing' }; Then = { param($w) $w.FileMode = 'normal'; $w.DialogOwner = $null; Step-SimClock 5000 } }
    }
    It '재시작: <name>' -TestCases $restart { param($name, $c) Assert-SimScene $c }

    # 보내기(T9): 잠금은 가짜 제공자의 Ready 로만 연다
    $ways = @(
        @{ Label = 'ai file'; Base = @{ Cmd = 'send'; Via = 'file' } },
        @{ Label = 'ai stdin'; Base = @{ Cmd = 'send'; Via = 'stdin'; Redirected = $true } },
        @{ Label = 'human file'; Base = @{ Cmd = 'send'; Via = 'file'; Human = $true } }
    )
    $send = @()
    foreach ($way in $ways) {
        # 안내 문구의 방 이름 자리: 표준 입력(stdin) 보내기는 '비공개'로 바뀐다.
        $who = if ($way.Base.Via -eq 'stdin') { '비공개' } else { $SimRoom }
        $shown = if ($way.Base.Via -eq 'stdin') { '-' } else { $SimRoom }
        $send += New-SimCase "ok $($way.Label)" $way.Base @{ Exit = '0'; Sent = 1; Msg = 'send.confirmed'; MsgArgs = @($shown) }
        $send += New-SimCase "ok empty-room $($way.Label)" $way.Base @{ Exit = '0'; Sent = 1; Msg = 'send.confirmed'; MsgArgs = @($shown); World = @{ MessageCount = 0 } }
        foreach ($effect in 'lost', 'altered', 'otherAfter', 'otherInstead', 'twice', 'historyChanged', 'historyRemoved') {
            $send += New-SimCase "mismatch=$effect $($way.Label)" $way.Base @{ Exit = '2'; Sent = 1; Msg = 'send.unknownResult'; World = @{ SendEffect = $effect } }
        }
        $send += New-SimCase "interrupted-after-paste $($way.Label)" $way.Base @{ Exit = '2'; Msg = 'send.unknownResult'; World = @{ Status = @{ 'room:Enter' = 4 } } }
        # 붙여넣기 직전의 가드 실패: 표준 입력 보내기도 원인별 문구를 보인다.
        foreach ($code in 1, 2, 3, 4, 5, 9) {
            $send += New-SimCase "guard=$code before-paste $($way.Label)" $way.Base @{ Exit = '2'; Msg = $guardKeys[$code]; MsgArgs = @($who); Reason = $guardKeys[$code]; World = @{ Status = @{ 'room:Ctrl+V' = $code } } }
        }
        $send += New-SimCase "draft-present $($way.Label)" $way.Base @{ Exit = '2'; Msg = 'send.draftFound'; Cut = '입력란을 직접 비운 뒤 다시 하세요.'; World = @{ InputState = 'draft' } }
        $send += New-SimCase "no-input-focus $($way.Label)" $way.Base @{ Exit = '2'; Msg = 'send.noInputFocus'; Cut = '카카오톡 방 창의 글 쓰는 곳을 직접 한 번 누른 뒤 다시 하세요.'; World = @{ FocusOk = $false } }
        $send += New-SimCase "baseline-fails $($way.Label)" $way.Base @{ Exit = '2'; Msg = 'send.baselineFailed'; Cut = '잠시 뒤 다시 하세요.'; World = @{ BaselineFails = $true } }
        $send += New-SimCase "room-already-open $($way.Label)" $way.Base @{ Exit = '2'; Msg = 'send.alreadyOpen'; Cut = '그 방 창을 닫고 다시 하세요(키트가 연 창에만 보냅니다).'; RoomLeft = 1; Before = { param($w) [void]$w.Windows.Add((New-SimWindow 210 $script:SimRoom)) } }
        $send += New-SimCase "logged-out $($way.Label)" $way.Base @{ Exit = '2'; NoKeys = $true; Msg = 'room.unknownScreen'; Cut = '카카오톡 메인 창을 채팅 탭(오픈채팅방이면 오픈채팅 탭)으로 바꾼 뒤 다시 하세요.'; World = @{ Login = 'loggedOut' } }
        $send += New-SimCase "not-running $($way.Label)" $way.Base @{ Exit = '3'; NoKeys = $true; Msg = 'room.mainNotFound'; Before = { param($w) $w.Windows.Clear() } }
        $send += New-SimCase "covered-click $($way.Label)" $way.Base @{ Exit = '0'; Sent = 1; World = @{ Covered = @([long]100); Fg = [long]1; ClickAfterMs = 3000 } }
        $send += New-SimCase "covered-timeout $($way.Label)" $way.Base @{ Exit = '2'; NoKeys = $true; Msg = 'guard.clickWaitTimeout'; Reason = 'guard.clickWaitTimeout'; World = @{ Covered = @([long]100); Fg = [long]1 } }
        # 방을 다 연 뒤 입력란 확인 단계에서 방 창이 가려지는 경우: 클릭하면 이어 가고, 끝내 안 하면 120초 뒤 입력 없이 멈춘다.
        $send += New-SimCase "input-step-covered-click $($way.Label)" $way.Base @{ Exit = '0'; Sent = 1; Said = 1; World = @{ CoverAtFocus = $true; ClickAfterMs = 3000 } }
        $send += New-SimCase "input-step-covered-timeout $($way.Label)" $way.Base @{ Exit = '2'; NoRoomKeys = $true; Said = 1; Msg = 'guard.clickWaitTimeout'; Reason = 'guard.clickWaitTimeout'; World = @{ CoverAtFocus = $true } }
        $send += New-SimCase "unverified-version $($way.Label)" $way.Base @{ Exit = '4'; NoKeys = $true; Msg = 'error.sendLocked'; World = @{ Mode = 'readonly' } }
        $send += New-SimCase "normal-room $($way.Label)" $way.Base @{ Exit = '6'; NoKeys = $true; Msg = 'room.notAllowed'; MsgArgs = @($who); Room = @{ Type = 'normal' } }
        $send += New-SimCase "dry-run $($way.Label)" $way.Base @{ Exit = '0'; NoKeys = $true; Msg = 'send.preview'; MsgArgs = @($shown); DryRun = $true }
        $send += New-SimCase "no-yes $($way.Label)" $way.Base @{ Exit = '1'; NoKeys = $true; Msg = 'send.confirmRequired'; NoYes = $true }
        $send += New-SimCase "resend-same-attempt $($way.Label)" $way.Base @{ Exit = '0,2'; Sent = 1; Msg = 'send.attemptRepeated'; Then = { param($w) Step-SimClock 100000 } }
        $send += New-SimCase "other-run-holds-lock $($way.Label)" $way.Base @{ Exit = '2'; NoKeys = $true; Msg = 'guard.locked'; LockHeld = $true }
    }
    $send += New-SimCase 'ai-without-attempt-id' @{ Cmd = 'send'; Via = 'file' } @{ Exit = '1'; NoKeys = $true; Msg = 'send.attemptInvalid'; NoId = $true }
    $send += New-SimCase 'ai-without-ai-send-permission' @{ Cmd = 'send'; Via = 'file' } @{ Exit = '6'; NoKeys = $true; Msg = 'room.notAllowed'; MsgArgs = @($SimRoom); Room = @{ AiSend = $false } }
    $send += New-SimCase 'ai-without-no-draft-flag' @{ Cmd = 'send'; Via = 'file' } @{ Exit = '6'; NoKeys = $true; Msg = 'send.draftUnknown'; Room = @{ NoDraft = $false } }
    $send += New-SimCase 'human-says-input-not-empty' @{ Cmd = 'send'; Via = 'file'; Human = $true } @{ Exit = '2'; Msg = 'send.draftNotConfirmed'; Cut = '방 창의 입력란을 직접 비운 뒤 다시 하세요.'; World = @{ EmptyAnswer = $false } }
    $send += New-SimCase 'human-option-with-stdin' @{ Cmd = 'send'; Via = 'stdin'; Human = $true } @{ Exit = '1'; NoKeys = $true; Redirected = $true }
    It '보내기(가짜 환경): <name>' -TestCases $send { param($name, $c) Assert-SimScene $c }

    # 보내기의 비대화 모드: 번호를 저장한 뒤에 멈추므로 안내는 "직접 확인"이고, 그 방은 미해결로 남는다.
    $quietSend = @()
    foreach ($way in $ways) {
        $shown = if ($way.Base.Via -eq 'stdin') { '-' } else { $SimRoom }
        $quietSend += New-SimCase "front ok $($way.Label)" $way.Base @{ Exit = '0'; Sent = 1; Said = 0; NonInteractive = $true; Msg = 'send.confirmed'; MsgArgs = @($shown) }
        $quietSend += New-SimCase "main-covered $($way.Label)" $way.Base @{ Exit = '8'; NonInteractive = $true; Said = 0; NoKeys = $true; Msg = 'send.focusRequired'; Reason = 'send.focusRequired site=room-main tries=3'; World = @{ Covered = @([long]100); Fg = [long]1; ClickAfterMs = 200 } }
        $quietSend += New-SimCase "input-step-covered $($way.Label)" $way.Base @{ Exit = '8'; NonInteractive = $true; Said = 0; NoRoomKeys = $true; Msg = 'send.focusRequired'; Reason = 'send.focusRequired site=input-focus tries=3'; World = @{ CoverAtFocus = $true; ClickAfterMs = 200 } }
        # Enter 뒤의 확인 단계에서 가려지면 기다리지 않고 결과 불명이다(보냈다고 하지 않는다).
        $quietSend += New-SimCase "covered-after-enter $($way.Label)" $way.Base @{ Exit = '2'; Sent = 1; NonInteractive = $true; Said = 0; Msg = 'send.unknownResult'; World = @{ After = @{ 'room:Enter' = $script:SimCoverRoom } } }
        # 창을 앞에 둔 뒤 새 시도 번호로 다시 해도, 남은 미해결 표시가 AI 를 막는다(사람의 --human 보내기는 원래대로 직접 확인 뒤 가능).
        if (-not $way.Base.Human) { $quietSend += New-SimCase "new-attempt-after-exit8 $($way.Label)" $way.Base @{ Exit = '8,2'; NonInteractive = $true; RetryId = 'sim-2'; NoKeys = $true; Msg = 'send.focusRequired'; World = @{ Covered = @([long]100); Fg = [long]1 }; Then = { param($w) $w.Covered = @(); $w.Fg = [long]100; Step-SimClock 100000 } } }
    }
    It '비대화 모드(보내기): <name>' -TestCases $quietSend { param($name, $c) Assert-SimScene $c }

    # K-071(2026-12-15): 사용자 승인으로 제품의 Ready 가 참이 되었다. 제품의 실제 제공자는 부르지 않고(실제 카카오톡 입력으로 이어질 수 있다),
    # 가짜 환경 제공자에 제품의 Ready 값만 끼워 넣어 가드가 그대로 막는지 본다.
    $unlocked = @()
    foreach ($way in $ways) {
        foreach ($extra in 'ok', 'dry-run', 'no-yes', 'unverified-version', 'normal-room') { $unlocked += @{ name = "$($way.Label) $extra"; way = $way.Base; extra = $extra } }
    }
    It '제품 Ready 는 승인 뒤 참이다(실제 제공자는 부르지 않는다)' {
        $script:SendReadyApproved | Should Be $true
        @(Get-SendUnmetReadyConditions).Count | Should Be 0
        [bool](& (Get-DefaultSendProvider).Ready) | Should Be $true
    }
    It '제품 Ready 를 끼워도 가드는 그대로다(가짜 환경): <name>' -TestCases $unlocked {
        param($name, $way, $extra)
        $shown = if ($way.Via -eq 'stdin') { '-' } else { $script:SimRoom }
        $who = if ($way.Via -eq 'stdin') { '비공개' } else { $script:SimRoom }
        $case = switch ($extra) {
            'ok'                 { New-SimCase $name $way @{ Exit = '0'; Sent = 1; Msg = 'send.confirmed'; MsgArgs = @($shown) } }
            'dry-run'            { New-SimCase $name $way @{ Exit = '0'; NoKeys = $true; Msg = 'send.preview'; MsgArgs = @($shown); DryRun = $true } }
            'no-yes'             { New-SimCase $name $way @{ Exit = '1'; NoKeys = $true; Msg = 'send.confirmRequired'; NoYes = $true } }
            'unverified-version' { New-SimCase $name $way @{ Exit = '4'; NoKeys = $true; Msg = 'error.sendLocked'; World = @{ Mode = 'readonly' } } }
            'normal-room'        { New-SimCase $name $way @{ Exit = '6'; NoKeys = $true; Msg = 'room.notAllowed'; MsgArgs = @($who); Room = @{ Type = 'normal' } } }
        }
        $orig = $script:SimSend
        try {
            $script:SimSend = $orig.Clone()
            $script:SimSend.Ready = (Get-DefaultSendProvider).Ready
            Assert-SimScene $case.c
        }
        finally { $script:SimSend = $orig }
    }

    It '장면 수는 200건 이상이다' {
        ($global:KitSim.Scenes -ge 200) | Should Be $true
    }
}

}
finally {
    if ($SimHadGlobal) { $global:KitSim = $SimOldGlobal }
    else { Remove-Variable -Name KitSim -Scope Global -ErrorAction SilentlyContinue }
}
