$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Log', 'Foreground')
. (Join-Path $here '_Load.ps1')

# 방 창을 올리려는데 맨 앞을 "제목 없는 작은 카카오톡 창"이 잡고 있을 때(비대화 모드): 입력 0 으로 잠깐 기다린다.
# 가짜 제공자: 시계는 Sleep 과 Raise(RaiseMs 만큼 걸림)로만 흐른다. GoneMs 이후에는 작은 창이 사라져 Raise 가 성공한다.
# SendKey·Click·Close 는 불리면 기록하는 함정이다(불리면 안 된다). 방 창 번호 20, 메인 창 번호 10, 방 창의 프로세스 번호 100.
function global:New-FakeWin($Hwnd, $ProcId, $Name, $Title, $W, $H, $Owner = 0, $Class = 'EVA_Window_Dblclk') {
    return [pscustomobject]@{ Hwnd = $Hwnd; ProcessId = $ProcId; ProcessName = $Name; Class = $Class; Title = $Title; Width = $W; Height = $H; Owner = $Owner }
}

function New-FakePopupProvider([long]$GoneMs = 999999, [object]$Front = $null, [int]$RaiseMs = 0) {
    $s = @{ Ms = 0; Sleeps = (New-Object System.Collections.ArrayList); Raises = 0; RaiseAt = (New-Object System.Collections.ArrayList); KeyCalls = 0; ClickCalls = 0; CloseCalls = 0; FrontCalls = 0; Waits = 0; ThrowAtRaise = 0; ThrowErr = $null; Gone = $GoneMs; RoomPidVal = 100; RoomPidThrow = $false; RaiseMs = $RaiseMs }
    $popup = New-FakeWin 500 100 'KakaoTalk' '' 300 227 20
    if ($null -ne $Front) { $popup = $Front }
    $s.Popup = $popup
    $nonInt = ${function:Test-KitNonInteractive}; $mkErr = ${function:New-KitFocusRequiredError}
    $s.FrontFn = {
        if ($s.Ms -ge $s.Gone) { return (New-FakeWin 20 100 'KakaoTalk' '방' 400 600 0) }
        return $s.Popup
    }.GetNewClosure()
    $s.Provider = @{
        NowMs          = { $s.Ms }.GetNewClosure()
        Sleep          = { param($ms) [void]$s.Sleeps.Add([int]$ms); $s.Ms += $ms }.GetNewClosure()
        Raise          = {
            param($hwnd, $title)
            $s.Raises++
            [void]$s.RaiseAt.Add([long]$s.Ms)
            if ($s.ThrowAtRaise -gt 0 -and $s.Raises -eq $s.ThrowAtRaise) { throw $s.ThrowErr }
            $s.Ms += $s.RaiseMs
            return ($s.Ms -ge $s.Gone)
        }.GetNewClosure()
        FrontInfo      = { $s.FrontCalls++; & $s.FrontFn }.GetNewClosure()
        RoomPid        = { param($h) if ($s.RoomPidThrow) { throw 'pid unreadable' }; $s.RoomPidVal }.GetNewClosure()
        MainHwnd       = { [long]10 }.GetNewClosure()
        RoomEnabled    = { param($h) $false }.GetNewClosure()
        # 실제 WaitForeground 처럼: 비대화 모드에서 맨 앞이 아니면 바로 종료 8 로 던진다.
        WaitForeground = { param($hwnd) $s.Waits++; if ($s.Ms -lt $s.Gone -and (& $nonInt)) { throw (& $mkErr -Provider $s.Provider) } }.GetNewClosure()
        WaitIdle       = { }.GetNewClosure()
        FrontProcess   = { 'KakaoTalk' }.GetNewClosure()
        SendKey        = { $s.KeyCalls++ }.GetNewClosure()
        Click          = { $s.ClickCalls++ }.GetNewClosure()
        Close          = { $s.CloseCalls++ }.GetNewClosure()
    }
    return $s
}

function Assert-NoInput($f) {
    $f.KeyCalls | Should Be 0
    $f.ClickCalls | Should Be 0
    $f.CloseCalls | Should Be 0
}

# 방 창 올리기를 비대화 모드로 부르고 던진 오류(없으면 $null)를 돌려준다. 지점은 input-focus.
function Invoke-PopupRun($f, [string]$Title = '방') {
    try {
        $script:KitNonInteractive = $true
        return (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title $Title -Provider $f.Provider -Site 'input-focus' })
    }
    finally { $script:KitNonInteractive = $false }
}

Describe 'Foreground: 작은 새 창을 입력 0 으로 기다린다 (비대화 모드, 올리기 3라운드 실패 뒤에만)' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    It '1: the small window vanishes midway, so it goes on through the existing front check (no key, no click, no close)' {
        try {
            $script:KitNonInteractive = $true
            $f = New-FakePopupProvider 2400
            (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider -Site 'input-focus') | Should Be $false
            $f.Waits | Should Be 1
            Assert-NoInput $f
            ($f.Ms -lt 3000) | Should Be $true
            (@($f.Sleeps | Where-Object { $_ -eq 250 }).Count -ge 1) | Should Be $true
        }
        finally { $script:KitNonInteractive = $false }
    }

    It '1b: a small window that stays for 20 seconds and then vanishes is waited out (no key, no click, no close), and the log fields hold the waited ms and the result' {
        try {
            $script:KitNonInteractive = $true
            $f = New-FakePopupProvider 20900
            (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider -Site 'input-focus') | Should Be $false
            $f.Waits | Should Be 1
            Assert-NoInput $f
            ($f.Ms -ge 20900) | Should Be $true
            ($f.Ms -lt 30000) | Should Be $true
            (@($f.Sleeps | Where-Object { $_ -eq 250 }).Count -ge 79) | Should Be $true
        }
        finally { $script:KitNonInteractive = $false }
    }

    It '1c: a small window that vanishes only after the 30 second limit still stops with exit 8, timeout, the waited ms recorded, and no key' {
        $f = New-FakePopupProvider 31500
        $e = Invoke-PopupRun $f
        $e.ExitCode | Should Be 8
        $e.Data['kitPopupEnd'] | Should BeExactly 'timeout'
        ($e.Data['kitPopupMs'] -ge 30000) | Should Be $true
        (Get-KitStopReason $e).Contains('popupMs=') | Should Be $true
        $f.Waits | Should Be 0
        Assert-NoInput $f
    }

    It '1d: another window comes to the front after 20 seconds of waiting: the wait stops at once with front-changed and the waited ms are recorded' {
        $f = New-FakePopupProvider
        $f.FrontFn = { if ($f.Ms -ge 900 + 20000) { return (New-FakeWin 600 777 'notepad' '다른 창' 800 600) }; return $f.Popup }.GetNewClosure()
        $e = Invoke-PopupRun $f
        $e.ExitCode | Should Be 8
        $e.Data['kitPopupEnd'] | Should BeExactly 'front-changed'
        ($e.Data['kitPopupMs'] -ge 20000) | Should Be $true
        ($e.Data['kitPopupMs'] -lt 30000) | Should Be $true
        $f.Waits | Should Be 0
        Assert-NoInput $f
    }

    It '2: it never vanishes, so it stops with exit 8 within the 30 second limit, new site wording, zero key calls' {
        $f = New-FakePopupProvider 999999 $null 240
        $e = Invoke-PopupRun $f '비밀방이름'
        $e.ExitCode | Should Be 8
        $e.Data['kitFocusSite'] | Should BeExactly 'input-focus-popup'
        $e.Data['kitPopupClass'] | Should BeExactly 'EVA_Window_Dblclk'
        $e.Data['kitPopupSize'] | Should BeExactly '300x227'
        $e.Data['kitPopupOwner'] | Should BeExactly 'room'
        $e.Data['kitRoomEnabled'] | Should BeExactly '0'
        $e.Data['kitPopupRaised'] | Should Be 0
        $e.Data['kitPopupEnd'] | Should BeExactly 'timeout'
        # 시간 상한: 기다림은 30000ms 에서 끝나고, 마지막 올리기 한 번(240ms)을 넘지 않는다. 마감 뒤에는 올리기를 시작하지 않는다.
        ($e.Data['kitPopupMs'] -ge 30000) | Should Be $true
        ($e.Data['kitPopupMs'] -le 30000 + 240) | Should Be $true
        $waitStart = $f.Ms - $e.Data['kitPopupMs']
        foreach ($at in $f.RaiseAt) { ($at -lt $waitStart + 30000) | Should Be $true }
        Assert-NoInput $f
        $f.Waits | Should Be 0
        $reason = Get-KitStopReason $e
        $reason.Contains('site=input-focus-popup') | Should Be $true
        $reason.Contains('size=300x227') | Should Be $true
        $reason.Contains('owner=room') | Should Be $true
        $reason.Contains('end=timeout') | Should Be $true
        $reason.Contains('raised=0') | Should Be $true
    }

    It '3: a human touch during the wait stops it at once (no more raises, no more waiting)' {
        $stopErr = New-KitError -Key 'guard.cursorMoved' -ExitCode 2
        $f = New-FakePopupProvider
        $f.ThrowAtRaise = 5; $f.ThrowErr = $stopErr
        $e = Invoke-PopupRun $f
        [object]::ReferenceEquals($e, $stopErr) | Should Be $true
        $f.Raises | Should Be 5
        Assert-NoInput $f
    }

    It '4: another process or a titled or big window in front means no waiting at all (immediate exit 8, old site wording)' {
        $others = @(
            (New-FakeWin 500 777 'notepad' '' 300 200),
            (New-FakeWin 501 100 'KakaoTalk' '다른 방' 300 200),
            (New-FakeWin 502 100 'KakaoTalk' '' 1200 900))
        foreach ($o in $others) {
            $f = New-FakePopupProvider 999999 $o
            $e = Invoke-PopupRun $f
            $e.ExitCode | Should Be 8
            $e.Data['kitFocusSite'] | Should BeExactly 'input-focus'
            $e.Data.Contains('kitPopupClass') | Should Be $false
            $f.Raises | Should Be 3
            (($f.Sleeps | Measure-Object -Sum).Sum) | Should Be 900
            Assert-NoInput $f
        }
    }

    It '5: interactive mode never enters the wait path' {
        $f = New-FakePopupProvider 999999
        $f.Provider.Raise = { param($h, $t) $f.Raises++; $false }.GetNewClosure()
        (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider) | Should Be $true
        $f.Raises | Should Be 1
        $f.FrontCalls | Should Be 0
        $f.Sleeps.Count | Should Be 0
    }

    It '6: the wait limit, interval and size limits are fixed' {
        $script:PopupWaitMaxMs | Should Be 30000
        $script:PopupWaitPollMs | Should Be 250
        $script:PopupMaxWidth | Should Be 600
        $script:PopupMaxHeight | Should Be 600
        (Get-KitPopupOwnerRelation -Owner 0 -Room 20 -Main 10) | Should BeExactly 'none'
        (Get-KitPopupOwnerRelation -Owner 20 -Room 20 -Main 10) | Should BeExactly 'room'
        (Get-KitPopupOwnerRelation -Owner 10 -Room 20 -Main 10) | Should BeExactly 'main'
        (Get-KitPopupOwnerRelation -Owner 77 -Room 20 -Main 10) | Should BeExactly 'other'
    }

    It '7: the log line never carries a title or room name, only class, size, owner relation, enabled flag, times and the end reason' {
        $odd = New-FakeWin 500 100 'KakaoTalk' '' 300 227 0 'EVA 비밀|창'
        $f = New-FakePopupProvider 999999 $odd
        $e = Invoke-PopupRun $f '비밀방이름'
        $reason = Get-KitStopReason $e
        $reason.Contains('비밀') | Should Be $false
        $keys = @($e.Data.Keys | ForEach-Object { [string]$_ } | Sort-Object)
        ($keys -join ',') | Should BeExactly 'kitFocusFront,kitFocusSite,kitFocusTries,kitPopupClass,kitPopupEnd,kitPopupMs,kitPopupOwner,kitPopupRaised,kitPopupSize,kitReason,kitRoomEnabled'
        $e.Data['kitPopupOwner'] | Should BeExactly 'none'
    }

    It '8: source scan: no new key combos, no AttachThreadInput or Alt bypass, native calls only in Win32.ps1' {
        $root = Split-Path -Parent $here
        $guard = Get-Content -LiteralPath (Join-Path $root 'src\lib\Guard.ps1') -Raw -Encoding UTF8
        $m = [regex]::Match($guard, '(?s)function Get-KitFrontKind.*\z')
        $m.Success | Should Be $true
        foreach ($bad in 'SendKeys', 'keybd_event', 'SendInput', 'mouse_event', 'AttachThreadInput', 'Click', 'SetCursorPos', 'VK_MENU', 'Send-Kakao', 'Add-Type', 'DllImport', 'PostMessage', 'SendMessage', 'Stop-Process', 'CloseWindow') {
            $m.Value.Contains($bad) | Should Be $false
        }
        foreach ($f in 'Foreground.ps1', 'Log.ps1', 'Send.ps1') {
            $t = Get-Content -LiteralPath (Join-Path $root "src\lib\$f") -Raw -Encoding UTF8
            $t.Contains('DllImport') | Should Be $false
        }
        foreach ($f in Get-ChildItem -LiteralPath (Join-Path $root 'src') -Recurse -Filter *.ps1) {
            $t = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8
            $t.Contains('AttachThreadInput') | Should Be $false
        }
        $win = Get-Content -LiteralPath (Join-Path $root 'src\lib\Win32.ps1') -Raw -Encoding UTF8
        $win.Contains('IsWindowEnabled') | Should Be $true
    }

    It '9: the front window changes to another window while sleeping: no raise at all, stop at once with exit 8' {
        $f = New-FakePopupProvider
        $f.FrontFn = { if ($f.Ms -ge 900 + 250) { return (New-FakeWin 600 777 'notepad' '다른 창' 800 600) }; return $f.Popup }.GetNewClosure()
        $e = Invoke-PopupRun $f
        $e.ExitCode | Should Be 8
        $e.Data['kitFocusSite'] | Should BeExactly 'input-focus-popup'
        $e.Data['kitPopupEnd'] | Should BeExactly 'front-changed'
        $f.Raises | Should Be 3
        $f.Waits | Should Be 0
        Assert-NoInput $f
        # 같은 프로세스의 다른 작은 창으로 바뀌어도 기다리던 그 창이 아니므로 올리지 않고 멈춘다.
        $g = New-FakePopupProvider
        $g.FrontFn = { if ($g.Ms -ge 900 + 500) { return (New-FakeWin 501 100 'KakaoTalk' '' 200 100) }; return $g.Popup }.GetNewClosure()
        $e2 = Invoke-PopupRun $g
        $e2.Data['kitPopupEnd'] | Should BeExactly 'front-changed'
        $g.Raises | Should Be (3 + 1)
    }

    It '10: a raise that only succeeds after the deadline is never a success, and it does not hand over to the normal front wait' {
        # 올리기 한 번이 300ms 걸리고 마감 직전(29750ms)에 시작한다. 끝났을 때는 마감 뒤이므로 성공으로 치지 않는다.
        $f = New-FakePopupProvider (900 + 29750 + 300) $null 300
        $f.Provider.Raise = {
            param($hwnd, $title)
            $f.Raises++
            if ($f.Raises -gt 3) { if ($f.Ms -ge 900 + 29750) { $f.Ms += 300 }; return ($f.Ms -ge $f.Gone) }
            return $false
        }.GetNewClosure()
        $e = Invoke-PopupRun $f
        $e.ExitCode | Should Be 8
        $e.Data['kitFocusSite'] | Should BeExactly 'input-focus-popup'
        $e.Data['kitPopupEnd'] | Should BeExactly 'timeout'
        $e.Data['kitPopupRaised'] | Should Be 1
        $f.Waits | Should Be 0
        Assert-NoInput $f
    }

    It '11: a window with the same process name but another process id is not a popup (no waiting)' {
        $f = New-FakePopupProvider 999999 (New-FakeWin 500 999 'KakaoTalk' '' 300 227)
        $e = Invoke-PopupRun $f
        $e.Data['kitFocusSite'] | Should BeExactly 'input-focus'
        $f.Raises | Should Be 3
        (($f.Sleeps | Measure-Object -Sum).Sum) | Should Be 900
    }

    It '12: the target room window and the main window are explicitly excluded from the popup test' {
        foreach ($h in 20, 10) {
            $f = New-FakePopupProvider 999999 (New-FakeWin $h 100 'KakaoTalk' '' 300 227)
            $e = Invoke-PopupRun $f
            $e.ExitCode | Should Be 8
            $e.Data['kitFocusSite'] | Should BeExactly 'input-focus'
            $f.Raises | Should Be 3
        }
        (Get-KitFrontKind -Sample (New-FakeWin 20 100 'KakaoTalk' '' 300 227) -Hwnd 20 -Main 10 -RoomPid 100) | Should BeExactly 'room'
        (Get-KitFrontKind -Sample (New-FakeWin 10 100 'KakaoTalk' '' 300 227) -Hwnd 20 -Main 10 -RoomPid 100) | Should BeExactly 'other'
        (Get-KitFrontKind -Sample (New-FakeWin 500 100 'KakaoTalk' '' 300 227) -Hwnd 20 -Main 10 -RoomPid 100) | Should BeExactly 'popup'
    }

    It '13: any lookup failure (process id, title, size, missing field, unreadable room pid) means not a popup: no waiting, exit 8' {
        $broken = @(
            { return (New-FakeWin 500 0 'KakaoTalk' '' 300 227) },
            { return (New-FakeWin 500 100 'KakaoTalk' '' 0 0) },
            { return ([pscustomobject]@{ Hwnd = 500; ProcessId = 100; ProcessName = 'KakaoTalk'; Width = 300; Height = 227 }) },
            { throw 'front unreadable' })
        foreach ($b in $broken) {
            $f = New-FakePopupProvider
            $f.FrontFn = $b
            $e = Invoke-PopupRun $f
            $e.ExitCode | Should Be 8
            $e.Data['kitFocusSite'] | Should BeExactly 'input-focus'
            $f.Raises | Should Be 3
            (($f.Sleeps | Measure-Object -Sum).Sum) | Should Be 900
            Assert-NoInput $f
        }
        $g = New-FakePopupProvider; $g.RoomPidThrow = $true
        (Invoke-PopupRun $g).Data['kitFocusSite'] | Should BeExactly 'input-focus'
        $g.Raises | Should Be 3
        $h = New-FakePopupProvider; $h.RoomPidVal = 0
        (Invoke-PopupRun $h).Data['kitFocusSite'] | Should BeExactly 'input-focus'
        $h.Raises | Should Be 3
    }

    It '14: a lookup failure while waiting ends the wait at once without another raise' {
        $f = New-FakePopupProvider
        $f.FrontFn = { if ($f.Ms -ge 900 + 250) { throw 'front unreadable' }; return $f.Popup }.GetNewClosure()
        $e = Invoke-PopupRun $f
        $e.ExitCode | Should Be 8
        $e.Data['kitPopupEnd'] | Should BeExactly 'lookup-failed'
        $f.Raises | Should Be 3
        Assert-NoInput $f
    }

    It '15: no front window for a moment (null) during the wait keeps raising, and a success inside the limit goes on' {
        $f = New-FakePopupProvider 2400
        $f.FrontFn = { if ($f.Ms -ge $f.Gone) { return (New-FakeWin 20 100 'KakaoTalk' '방' 400 600) }; if ($f.Ms -ge 900 + 500) { return $null }; return $f.Popup }.GetNewClosure()
        $script:KitNonInteractive = $true
        try { (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider -Site 'input-focus') | Should Be $false }
        finally { $script:KitNonInteractive = $false }
        $f.Waits | Should Be 1
        Assert-NoInput $f
    }

    It '16: the front window is sampled only once per round and the same sample decides' {
        $f = New-FakePopupProvider 999999
        $e = Invoke-PopupRun $f
        # 시작 때 1번 + 라운드마다 1번(250ms 간격으로 마감 전까지 119번). 라운드 안에서 다시 읽지 않는다.
        $f.FrontCalls | Should Be (1 + 119)
        $e.Data['kitPopupEnd'] | Should BeExactly 'timeout'
    }

    It '17: a slow front lookup that crosses the deadline ends with timeout and zero raises (the clock is read again just before the raise)' {
        $f = New-FakePopupProvider
        # 라운드 119(경과 29750ms)의 전경 조회가 300ms 걸려 30050ms 가 된다.
        $f.FrontFn = { if ($f.Ms -ge 900 + 29750) { $f.Ms += 300 }; return $f.Popup }.GetNewClosure()
        $e = Invoke-PopupRun $f
        $e.ExitCode | Should Be 8
        $e.Data['kitFocusSite'] | Should BeExactly 'input-focus-popup'
        $e.Data['kitPopupEnd'] | Should BeExactly 'timeout'
        $e.Data['kitPopupRaised'] | Should Be 0
        # 앞 118라운드는 올렸고(3 + 118), 조회가 마감을 넘긴 119번째 라운드에서는 올리지 않는다.
        $f.Raises | Should Be (3 + 118)
        (($f.RaiseAt | Measure-Object -Maximum).Maximum) | Should BeLessThan (900 + 29750)
        $f.Waits | Should Be 0
        Assert-NoInput $f
        # 첫 라운드의 조회가 마감을 넘기면 올리기는 0번(앞의 3번뿐).
        $g = New-FakePopupProvider
        $g.FrontFn = { if ($g.Ms -ge 900 + 250) { $g.Ms += 30000 }; return $g.Popup }.GetNewClosure()
        $e2 = Invoke-PopupRun $g
        $e2.Data['kitPopupEnd'] | Should BeExactly 'timeout'
        $g.Raises | Should Be 3
        Assert-NoInput $g
    }

    It '18: an unknown main window (missing, throwing or zero) means no waiting at all: old path, exit 8, no front lookup' {
        $variants = @(
            { param($p) $p.Remove('MainHwnd') },
            { param($p) $p.MainHwnd = { throw 'main unreadable' } },
            { param($p) $p.MainHwnd = { [long]0 } })
        foreach ($v in $variants) {
            $f = New-FakePopupProvider
            & $v $f.Provider
            $e = Invoke-PopupRun $f
            $e.ExitCode | Should Be 8
            $e.Data['kitFocusSite'] | Should BeExactly 'input-focus'
            $f.Raises | Should Be 3
            $f.FrontCalls | Should Be 0
            (($f.Sleeps | Measure-Object -Sum).Sum) | Should Be 900
            Assert-NoInput $f
        }
    }

    It '19: a title length of 0 is not taken as an empty title: the last error is checked (source scan and a real invalid window)' {
        $root = Split-Path -Parent $here
        $win = Get-Content -LiteralPath (Join-Path $root 'src\lib\Win32.ps1') -Raw -Encoding UTF8
        $m = [regex]::Match($win, '(?s)public static string TitleStrict.*?\n    \}')
        $m.Success | Should Be $true
        $win -match 'SetLastError = true\)\] static extern int GetWindowTextW|CharSet = CharSet.Unicode, SetLastError = true\)\] static extern int GetWindowTextW' | Should Be $true
        $m.Value.Contains('Marshal.GetLastWin32Error()') | Should Be $true
        $win -match 'GetWindowTextLengthW\(IntPtr h\)' | Should Be $true
        $win -match 'SetLastError = true\)\] static extern int GetWindowTextLengthW' | Should Be $true
        # 없는 창 번호: 길이 0 + 오류 번호 -> 빈 제목이 아니라 예외.
        $threw = $false
        try { [void][KakaoWin32]::TitleStrict(305419896) } catch { $threw = $true }
        $threw | Should Be $true
    }

    It '20: front info reads the process id once from the window and the name by that id (no second window lookup)' {
        $log = New-Object System.Collections.ArrayList
        $api = @{
            Foreground = { [void]$log.Add('fg'); [long]500 }.GetNewClosure()
            Root       = { param($x) [long]$x }
            ProcessId  = { param($x) [void]$log.Add("pid:$x"); 100 }.GetNewClosure()
            NameByPid  = { param($p) [void]$log.Add("name:$p"); 'KakaoTalk' }.GetNewClosure()
            Rect       = { param($x) @(0, 0, 300, 227) }
            ClassName  = { param($x) 'EVA_Window_Dblclk' }
            Title      = { param($x) '' }
            Owner      = { param($x) [long]20 }
        }
        $i = Get-KakaoFrontInfo -Api $api
        $i.Hwnd | Should Be 500
        $i.ProcessId | Should Be 100
        $i.ProcessName | Should BeExactly 'KakaoTalk'
        @($log | Where-Object { $_ -like 'name:*' }).Count | Should Be 1
        $log -contains 'name:100' | Should Be $true
        $log -contains 'name:500' | Should Be $false
    }

    It '21: a sample whose window, process id or front window changes during the reading is rejected' {
        foreach ($case in 'fg', 'pid', 'root') {
            $n = @{ fg = 0; pid = 0 }
            $api = @{
                Foreground = { $n.fg++; if ($case -eq 'fg' -and $n.fg -ge 2) { [long]501 } else { [long]500 } }.GetNewClosure()
                Root       = { param($x) if ($case -eq 'root' -and $n.fg -ge 2) { [long]777 } else { [long]$x } }.GetNewClosure()
                ProcessId  = { param($x) $n.pid++; if ($case -eq 'pid' -and $n.pid -ge 2) { 999 } else { 100 } }.GetNewClosure()
                NameByPid  = { param($p) 'KakaoTalk' }
                Rect       = { param($x) @(0, 0, 300, 227) }
                ClassName  = { param($x) 'EVA_Window_Dblclk' }
                Title      = { param($x) '' }
                Owner      = { param($x) [long]0 }
            }
            $threw = $false
            try { [void](Get-KakaoFrontInfo -Api $api) } catch { $threw = $true }
            $threw | Should Be $true
        }
    }

    It '22: the room window number only counts as the room when the process id matches the room process id' {
        (Get-KitFrontKind -Sample (New-FakeWin 20 999 'KakaoTalk' '' 300 227) -Hwnd 20 -Main 10 -RoomPid 100) | Should BeExactly 'fail'
        (Get-KitFrontKind -Sample (New-FakeWin 20 0 'KakaoTalk' '' 300 227) -Hwnd 20 -Main 10 -RoomPid 100) | Should BeExactly 'fail'
        (Get-KitFrontKind -Sample (New-FakeWin 20 100 'KakaoTalk' '' 300 227) -Hwnd 20 -Main 10 -RoomPid 0) | Should BeExactly 'fail'
        $f = New-FakePopupProvider 999999 (New-FakeWin 20 999 'KakaoTalk' '' 300 227)
        $e = Invoke-PopupRun $f
        $e.Data['kitFocusSite'] | Should BeExactly 'input-focus'
        $f.Raises | Should Be 3
        Assert-NoInput $f
    }

    It '23: a leftover error value does not turn a normal untitled window into a lookup failure, while an invalid window still fails' {
        $root = Split-Path -Parent $here
        $win = Get-Content -LiteralPath (Join-Path $root 'src\lib\Win32.ps1') -Raw -Encoding UTF8
        $m = [regex]::Match($win, '(?s)public static string TitleStrict.*?\n    \}')
        $m.Value.Contains('SetLastError(0)') | Should Be $true
        $win -match 'kernel32\.dll"\)\] static extern void SetLastError' | Should Be $true
        # 실행 당시 화면에 보이는 창에 기대지 않는다: 시험이 직접 제목 없는 숨은 창을 만들고(키트 코드와 같은 user32 호출 경로로 읽는다), 끝나면 없앤다.
        if (-not ('PopupWaitTestWin' -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class PopupWaitTestWin {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowExW(int ex, string cls, string title, int style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll", SetLastError = true)] static extern bool DestroyWindow(IntPtr h);
    public static long Create() { return CreateWindowExW(0, "STATIC", "", 0, 0, 0, 10, 10, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero).ToInt64(); }
    public static void Destroy(long h) { DestroyWindow(new IntPtr(h)); }
}
"@
        }
        $untitled = [PopupWaitTestWin]::Create()
        try {
            $untitled | Should Not Be 0
            [KakaoWin32]::Title($untitled) | Should BeExactly ''
            [KakaoWin32]::PrimeLastError(1400)
            [KakaoWin32]::TitleStrict($untitled) | Should BeExactly ''
        }
        finally { if ($untitled -ne 0) { [PopupWaitTestWin]::Destroy($untitled) } }
        [KakaoWin32]::PrimeLastError(0)
        $threw = $false
        try { [void][KakaoWin32]::TitleStrict(305419896) } catch { $threw = $true }
        $threw | Should Be $true
    }

    It '24: a front window that exists but whose root window cannot be found is a lookup failure, while no front window at all is null' {
        $mk = {
            param($fgv, $rootv)
            @{ Foreground = { [long]$fgv }.GetNewClosure(); Root = { param($x) [long]$rootv }.GetNewClosure(); ProcessId = { param($x) 100 }; NameByPid = { param($p) 'KakaoTalk' }
               Rect = { param($x) @(0, 0, 300, 227) }; ClassName = { param($x) 'C' }; Title = { param($x) '' }; Owner = { param($x) [long]0 } }
        }
        $threw = $false
        try { [void](Get-KakaoFrontInfo -Api (& $mk 500 0)) } catch { $threw = $true }
        $threw | Should Be $true
        (Get-KakaoFrontInfo -Api (& $mk 0 0)) | Should BeNullOrEmpty
    }
}
