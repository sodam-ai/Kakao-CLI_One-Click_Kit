$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Log', 'Foreground')
. (Join-Path $here '_Load.ps1')

# 방 창을 올리려는데 맨 앞을 "제목 없는 작은 카카오톡 창"이 잡고 있을 때(비대화 모드): 입력 0 으로 잠깐 기다린다.
# 가짜 제공자: 시계는 Sleep 으로만 흐른다. GoneMs 이후에는 작은 창이 사라져 Raise 가 성공한다. SendKey 는 불리면 기록하는 함정이다(불리면 안 된다).
function New-FakePopupProvider([long]$GoneMs = 999999, [object]$Front = $null) {
    $s = @{ Ms = 0; Sleeps = (New-Object System.Collections.ArrayList); Raises = 0; KeyCalls = 0; FrontCalls = 0; Waits = 0; ThrowAtRaise = 0; ThrowErr = $null; Gone = $GoneMs }
    $popup = [pscustomobject]@{ Hwnd = 500; ProcessName = 'KakaoTalk'; Class = 'EVA_Window_Dblclk'; Title = ''; Width = 300; Height = 227; Owner = 20 }
    if ($null -ne $Front) { $popup = $Front }
    $s.Popup = $popup
    $nonInt = ${function:Test-KitNonInteractive}; $mkErr = ${function:New-KitFocusRequiredError}
    $s.Provider = @{
        NowMs          = { $s.Ms }.GetNewClosure()
        Sleep          = { param($ms) [void]$s.Sleeps.Add([int]$ms); $s.Ms += $ms }.GetNewClosure()
        Raise          = {
            param($hwnd, $title)
            $s.Raises++
            if ($s.ThrowAtRaise -gt 0 -and $s.Raises -eq $s.ThrowAtRaise) { throw $s.ThrowErr }
            return ($s.Ms -ge $s.Gone)
        }.GetNewClosure()
        FrontInfo      = {
            $s.FrontCalls++
            if ($s.Ms -ge $s.Gone) { return [pscustomobject]@{ Hwnd = 20; ProcessName = 'KakaoTalk'; Class = 'EVA_Window_Dblclk'; Title = '방'; Width = 400; Height = 600; Owner = 0 } }
            return $s.Popup
        }.GetNewClosure()
        MainHwnd       = { [long]10 }.GetNewClosure()
        RoomEnabled    = { param($h) $false }.GetNewClosure()
        # 실제 WaitForeground 처럼: 비대화 모드에서 맨 앞이 아니면 바로 종료 8 로 던진다.
        WaitForeground = { param($hwnd) $s.Waits++; if ($s.Ms -lt $s.Gone -and (& $nonInt)) { throw (& $mkErr -Provider $s.Provider) } }.GetNewClosure()
        WaitIdle       = { }.GetNewClosure()
        FrontProcess   = { 'KakaoTalk' }.GetNewClosure()
        SendKey        = { $s.KeyCalls++ }.GetNewClosure()
    }
    return $s
}

Describe 'Foreground: 작은 새 창을 입력 0 으로 기다린다 (비대화 모드, 올리기 3라운드 실패 뒤에만)' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    It '1: the small window vanishes midway, so it goes on through the existing front check (no key, no close)' {
        try {
            $script:KitNonInteractive = $true
            $f = New-FakePopupProvider 2400
            (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider -Site 'input-focus') | Should Be $false
            $f.Waits | Should Be 1
            $f.KeyCalls | Should Be 0
            ($f.Ms -lt 3000) | Should Be $true
            (@($f.Sleeps | Where-Object { $_ -eq 250 }).Count -ge 1) | Should Be $true
        }
        finally { $script:KitNonInteractive = $false }
    }

    It '2: it never vanishes, so it stops with exit 8 after about 5 seconds, new site wording, zero key calls' {
        try {
            $script:KitNonInteractive = $true
            $f = New-FakePopupProvider
            $e = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '비밀방이름' -Provider $f.Provider -Site 'input-focus' }
            $e.ExitCode | Should Be 8
            $e.Data['kitFocusSite'] | Should BeExactly 'input-focus-popup'
            $e.Data['kitPopupClass'] | Should BeExactly 'EVA_Window_Dblclk'
            $e.Data['kitPopupSize'] | Should BeExactly '300x227'
            $e.Data['kitPopupOwner'] | Should BeExactly 'room'
            $e.Data['kitRoomEnabled'] | Should BeExactly '0'
            $e.Data['kitPopupGone'] | Should Be 0
            ($e.Data['kitPopupMs'] -ge 5000) | Should Be $true
            $f.KeyCalls | Should Be 0
            $f.Waits | Should Be 1
            $reason = Get-KitStopReason $e
            $reason.Contains('site=input-focus-popup') | Should Be $true
            $reason.Contains('size=300x227') | Should Be $true
            $reason.Contains('owner=room') | Should Be $true
        }
        finally { $script:KitNonInteractive = $false }
    }

    It '3: a human touch during the wait stops it at once (no more raises, no more waiting)' {
        $stopErr = New-KitError -Key 'guard.cursorMoved' -ExitCode 2
        try {
            $script:KitNonInteractive = $true
            $f = New-FakePopupProvider
            $f.ThrowAtRaise = 5; $f.ThrowErr = $stopErr
            $e = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider -Site 'input-focus' }
            [object]::ReferenceEquals($e, $stopErr) | Should Be $true
            $f.Raises | Should Be 5
            $f.KeyCalls | Should Be 0
        }
        finally { $script:KitNonInteractive = $false }
    }

    It '4: another process or a titled or big window in front means no waiting at all (immediate exit 8, old site wording)' {
        try {
            $script:KitNonInteractive = $true
            $others = @(
                [pscustomobject]@{ Hwnd = 500; ProcessName = 'notepad'; Class = 'Notepad'; Title = ''; Width = 300; Height = 200; Owner = 0 },
                [pscustomobject]@{ Hwnd = 501; ProcessName = 'KakaoTalk'; Class = 'EVA_Window_Dblclk'; Title = '다른 방'; Width = 300; Height = 200; Owner = 0 },
                [pscustomobject]@{ Hwnd = 502; ProcessName = 'KakaoTalk'; Class = 'EVA_Window_Dblclk'; Title = ''; Width = 1200; Height = 900; Owner = 0 })
            foreach ($o in $others) {
                $f = New-FakePopupProvider 999999 $o
                $e = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider -Site 'input-focus' }
                $e.ExitCode | Should Be 8
                $e.Data['kitFocusSite'] | Should BeExactly 'input-focus'
                $e.Data.Contains('kitPopupClass') | Should Be $false
                $f.Raises | Should Be 3
                (($f.Sleeps | Measure-Object -Sum).Sum) | Should Be 900
                $f.KeyCalls | Should Be 0
            }
        }
        finally { $script:KitNonInteractive = $false }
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
        $script:PopupWaitMaxMs | Should Be 5000
        $script:PopupWaitPollMs | Should Be 250
        $script:PopupMaxWidth | Should Be 600
        $script:PopupMaxHeight | Should Be 600
        (Get-KitPopupOwnerRelation -Owner 0 -Room 20 -Main 10) | Should BeExactly 'none'
        (Get-KitPopupOwnerRelation -Owner 20 -Room 20 -Main 10) | Should BeExactly 'room'
        (Get-KitPopupOwnerRelation -Owner 10 -Room 20 -Main 10) | Should BeExactly 'main'
        (Get-KitPopupOwnerRelation -Owner 77 -Room 20 -Main 10) | Should BeExactly 'other'
    }

    It '7: the log line never carries a title or room name, only class, size, owner relation, enabled flag and times' {
        try {
            $script:KitNonInteractive = $true
            $odd = [pscustomobject]@{ Hwnd = 500; ProcessName = 'KakaoTalk'; Class = 'EVA 비밀|창'; Title = ''; Width = 300; Height = 227; Owner = 0 }
            $f = New-FakePopupProvider 999999 $odd
            $e = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '비밀방이름' -Provider $f.Provider -Site 'input-focus' }
            $reason = Get-KitStopReason $e
            $reason.Contains('비밀') | Should Be $false
            $keys = @($e.Data.Keys | ForEach-Object { [string]$_ } | Sort-Object)
            ($keys -join ',') | Should BeExactly 'kitFocusFront,kitFocusSite,kitFocusTries,kitPopupClass,kitPopupGone,kitPopupMs,kitPopupOwner,kitPopupSize,kitReason,kitRoomEnabled'
            $e.Data['kitPopupOwner'] | Should BeExactly 'none'
        }
        finally { $script:KitNonInteractive = $false }
    }

    It '8: source scan: no new key combos, no AttachThreadInput or Alt bypass, native calls only in Win32.ps1' {
        $root = Split-Path -Parent $here
        $guard = Get-Content -LiteralPath (Join-Path $root 'src\lib\Guard.ps1') -Raw -Encoding UTF8
        $m = [regex]::Match($guard, '(?s)function Get-KitTransientPopup.*\z')
        $m.Success | Should Be $true
        foreach ($bad in 'SendKeys', 'keybd_event', 'SendInput', 'mouse_event', 'AttachThreadInput', 'Click', 'SetCursorPos', 'VK_MENU', 'Send-Kakao', 'Add-Type', 'DllImport', 'PostMessage', 'SendMessage', 'Stop-Process') {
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
}
