$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Log', 'Foreground')
. (Join-Path $here '_Load.ps1')

# 가짜 제공자: 시계는 Sleep 으로만 흐른다. FgFrom/FgUntil(밀리초) 사이에만 카카오톡이 맨 앞이다(여러 구간은 Windows 에 배열로).
function New-FakeFgProvider([object[]]$Windows, [int]$StartMs = 0) {
    $s = @{ Ms = $StartMs; Said = 0; Polls = 0; Windows = $Windows; Throw = $false }
    $s.Provider = @{
        NowMs        = { $s.Ms }.GetNewClosure()
        Sleep        = { param($ms) $s.Ms += $ms }.GetNewClosure()
        IsForeground = {
            param($hwnd)
            $s.Polls++
            if ($s.Throw) { throw 'win32 broke' }
            foreach ($w in $s.Windows) { if ($s.Ms -ge $w[0] -and $s.Ms -lt $w[1]) { return $true } }
            return $false
        }.GetNewClosure()
        Say          = { param($text) $s.Said++ }.GetNewClosure()
    }
    return $s
}

Describe 'Foreground: 카카오톡이 맨 앞이 될 때까지 입력 0 으로 기다린다 (설계서 13.8)' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'returns after the window has been in front for 2 seconds in a row, without any guidance when it was already in front' {
        $f = New-FakeFgProvider @(, @(0, 999999))
        $r = Wait-KakaoForeground -Hwnd 20 -Provider $f.Provider
        $r | Should Be $true
        ($f.Ms -ge 2000) | Should Be $true
        ($f.Ms -lt 2500) | Should Be $true
        $f.Said | Should Be 0
    }

    It 'prints the click guidance once while waiting and returns 2 seconds after the window comes to the front' {
        $f = New-FakeFgProvider @(, @(5000, 999999))
        (Wait-KakaoForeground -Hwnd 20 -Provider $f.Provider) | Should Be $true
        $f.Said | Should Be 1
        ($f.Ms -ge 7000) | Should Be $true
        ($f.Ms -lt 7500) | Should Be $true
    }

    It 'restarts the 2 seconds when the window leaves the front for a moment' {
        # 0~1.5초 맨 앞, 1.5~3초 아님, 3초부터 계속 맨 앞 => 5초 지나서야 끝난다
        $f = New-FakeFgProvider @(@(0, 1500), @(3000, 999999))
        (Wait-KakaoForeground -Hwnd 20 -Provider $f.Provider) | Should Be $true
        ($f.Ms -ge 5000) | Should Be $true
        ($f.Ms -lt 5500) | Should Be $true
    }

    It 'stops with a guard error (exit 2) after 120 seconds when it never comes to the front' {
        $f = New-FakeFgProvider @()
        $e = Get-ThrownError { Wait-KakaoForeground -Hwnd 20 -Provider $f.Provider }
        $e.GetType().Name | Should Be 'KakaoGuardException'
        $e.ExitCode | Should Be 2
        $e.Data['kitReason'] | Should Be 'guard.clickWaitTimeout'
        ($f.Ms -ge 120000) | Should Be $true
        ($f.Ms -lt 120500) | Should Be $true
        $f.Said | Should Be 1
    }

    It 'boundary: a window that is stable exactly at 120 seconds still succeeds, one that needs more time fails' {
        $ok = New-FakeFgProvider @(, @(118000, 999999))
        (Wait-KakaoForeground -Hwnd 20 -Provider $ok.Provider) | Should Be $true
        $late = New-FakeFgProvider @(, @(118500, 999999))
        (Get-ThrownError { Wait-KakaoForeground -Hwnd 20 -Provider $late.Provider }).ExitCode | Should Be 2
    }

    It 'a failing check stops the wait with the original error (nothing is typed, nothing is swallowed)' {
        $f = New-FakeFgProvider @(, @(0, 999999))
        $f.Throw = $true
        $e = Get-ThrownError { Wait-KakaoForeground -Hwnd 20 -Provider $f.Provider }
        $e.Message | Should Match 'win32 broke'
    }

    It 'refuses a missing window handle and a provider without the needed members' {
        (Get-ThrownError { Wait-KakaoForeground -Hwnd 0 -Provider (New-FakeFgProvider @()).Provider }).ExitCode | Should Be 2
        (Get-ThrownError { Wait-KakaoForeground -Hwnd 20 -Provider @{ NowMs = { 0 } } }).ExitCode | Should Be 2
    }

    It 'the source never sends keys or clicks: it only reads the foreground window' {
        $text = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\Foreground.ps1'))
        foreach ($bad in 'Send-KeyCombo', 'SendInput', 'SetForegroundWindow', 'SetForeground', 'Send-Click', 'SendKeys', 'Use-TextClipboard') {
            $text.IndexOf($bad, [System.StringComparison]::Ordinal) | Should Be -1
        }
    }

    It 'the real provider reads the real foreground window without changing anything' {
        $p = Get-DefaultForegroundProvider
        [void][bool](& $p.IsForeground 1)   # 존재하지 않는 창이면 거짓이어야 한다(던지지 않는다)
        (& $p.IsForeground 1) | Should Be $false
        ((& $p.NowMs) -is [long]) | Should Be $true
    }
}

# 첫 키 직전의 "창 올려 보기 → 안 되면 사람이 한 번 클릭하기를 입력 0 으로 기다림 → 손 뗄 때까지 기다려 기준 다시 잡기".
# 가짜 제공자는 호출 순서만 기록한다. 실제 카카오톡·키·클릭은 없다.
function New-FakeFrontProvider {
    $s = @{ Calls = (New-Object System.Collections.ArrayList); RaiseResult = $true; WaitThrows = $false; IdleThrows = $false }
    $stopErr = New-KitError -Key 'guard.notForeground' -ExitCode 2
    $s.Provider = @{
        Raise          = { param($hwnd, $title) [void]$s.Calls.Add(('Raise:{0}:{1}' -f $hwnd, $title)); $s.RaiseResult }.GetNewClosure()
        WaitForeground = { param($hwnd) [void]$s.Calls.Add(('Wait:{0}' -f $hwnd)); if ($s.WaitThrows) { throw $stopErr } }.GetNewClosure()
        WaitIdle       = { [void]$s.Calls.Add('Idle'); if ($s.IdleThrows) { throw $stopErr } }.GetNewClosure()
    }
    return $s
}

Describe 'Foreground: Wait-KakaoFrontBeforeKey (첫 키 직전, 입력 0)' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'does not wait and returns false when raising the window brought it to the front' {
        $f = New-FakeFrontProvider
        (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider) | Should Be $false
        ($f.Calls -join ',') | Should Be 'Raise:20:방'
    }

    It 'waits for a person to click, then waits for hands-off to reset the input baseline, and returns true' {
        $f = New-FakeFrontProvider
        $f.RaiseResult = $false
        (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider) | Should Be $true
        ($f.Calls -join ',') | Should Be 'Raise:20:방,Wait:20,Idle'
    }

    It 'treats anything but a single real true as "not in front" (no truthy guessing)' {
        foreach ($odd in @($null, 1, 'True', @(), @($true, $true))) {
            $f = New-FakeFrontProvider
            $f.RaiseResult = $odd
            (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider) | Should Be $true
            ($f.Calls -join ',') | Should Be 'Raise:20:방,Wait:20,Idle'
        }
    }

    It 'stops with exit 2 when the wait ends without the window in front, and never resets the baseline' {
        $f = New-FakeFrontProvider
        $f.RaiseResult = $false
        $f.WaitThrows = $true
        (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
        ($f.Calls -join ',') | Should Be 'Raise:20:방,Wait:20'
    }

    It 'with -NoWait it never waits: in front returns false, not in front stops with exit 2 right after the raise' {
        $f = New-FakeFrontProvider
        (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider -NoWait) | Should Be $false
        $g = New-FakeFrontProvider
        $g.RaiseResult = $false
        (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $g.Provider -NoWait }).ExitCode | Should Be 2
        ($g.Calls -join ',') | Should Be 'Raise:20:방'
    }

    It 'stops with exit 2 when hands never come off after the click' {
        $f = New-FakeFrontProvider
        $f.RaiseResult = $false
        $f.IdleThrows = $true
        (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
    }

    It 'refuses a missing window handle, an empty title and a provider without the needed members (exit 2, no call)' {
        $f = New-FakeFrontProvider
        (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 0 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
        (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '' -Provider $f.Provider }).ExitCode | Should Be 2
        (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider @{ Raise = { $true } } }).ExitCode | Should Be 2
        $f.Calls.Count | Should Be 0
    }
}

# 비대화 모드(--non-interactive, KAKAO_NON_INTERACTIVE=1): 사람을 기다리는 시간만 0 이 된다. 맨 앞 2초 연속 확인은 그대로다.
Describe 'Foreground: 비대화 모드는 기다리지 않고 종료 8' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'non-interactive: a window that is not in front stops at once with exit 8 (one look, no waiting, no guidance)' {
        $f = New-FakeFgProvider @(, @(200, 999999))
        try {
            $script:KitNonInteractive = $true
            $e = Get-ThrownError { Wait-KakaoForeground -Hwnd 20 -Provider $f.Provider }
        }
        finally { $script:KitNonInteractive = $false }
        $e.GetType().Name | Should Be 'KakaoKitException'
        $e.ExitCode | Should Be 8
        $e.Data['kitReason'] | Should BeExactly 'focus.required'
        $f.Ms | Should Be 0
        $f.Polls | Should Be 1
        $f.Said | Should Be 0
    }

    It 'non-interactive: a window already in front still needs 2 seconds in a row; losing the front in between stops with exit 8' {
        $ok = New-FakeFgProvider @(, @(0, 999999))
        $lost = New-FakeFgProvider @(@(0, 1500), @(3000, 999999))
        try {
            $script:KitNonInteractive = $true
            (Wait-KakaoForeground -Hwnd 20 -Provider $ok.Provider) | Should Be $true
            $e = Get-ThrownError { Wait-KakaoForeground -Hwnd 20 -Provider $lost.Provider }
        }
        finally { $script:KitNonInteractive = $false }
        ($ok.Ms -ge 2000) | Should Be $true
        $e.ExitCode | Should Be 8
        ($lost.Ms -ge 1500) | Should Be $true
        ($lost.Ms -lt 2000) | Should Be $true
    }

    It 'the environment variable turns it on only when it is exactly 1' {
        $old = $env:KAKAO_NON_INTERACTIVE
        try {
            foreach ($v in $null, '', '0', 'true', 'yes', ' 1') {
                $env:KAKAO_NON_INTERACTIVE = $v
                (Test-KitNonInteractive) | Should Be $false
            }
            $env:KAKAO_NON_INTERACTIVE = '1'
            (Test-KitNonInteractive) | Should Be $true
            $f = New-FakeFgProvider @()
            (Get-ThrownError { Wait-KakaoForeground -Hwnd 20 -Provider $f.Provider }).ExitCode | Should Be 8
            $f.Ms | Should Be 0
        }
        finally { $env:KAKAO_NON_INTERACTIVE = $old }
    }
}

# 비대화 모드에서만: 창을 올렸는데 맨 앞이 아니면 400~500ms 쉬고 최대 2번 더 올려 본다. 대화형은 한 번만 올리고 기존대로 기다린다.
# 가짜 제공자는 Raise 결과를 순서대로 돌려주고 Sleep 은 시간만 더한다. 실제 카카오톡·키·클릭은 없다.
function New-FakeRaiseSeqProvider([object[]]$Results, [string]$Front = 'KakaoTalk') {
    # 닫힌 블록은 전역 함수만 보므로 필요한 함수를 미리 쥐어 둔다.
    $nonInt = ${function:Test-KitNonInteractive}; $mkErr = ${function:New-KitFocusRequiredError}
    $s = @{ Calls = (New-Object System.Collections.ArrayList); Sleeps = (New-Object System.Collections.ArrayList); Results = $Results; Throw = $null; Raises = 0 }
    $s.Provider = @{
        Raise          = {
            param($hwnd, $title)
            $i = $s.Raises; $s.Raises++
            [void]$s.Calls.Add('Raise')
            if ($null -ne $s.Throw -and $i -eq 1) { throw $s.Throw }
            if ($i -lt $s.Results.Count) { return $s.Results[$i] }
            return $false
        }.GetNewClosure()
        Sleep          = { param($ms) [void]$s.Sleeps.Add([int]$ms); [void]$s.Calls.Add('Sleep') }.GetNewClosure()
        # 실제 제공자의 WaitForeground(Wait-KakaoForeground)는 비대화 모드에서 기다리지 않고 바로 종료 8 로 던진다.
        WaitForeground = { param($hwnd) [void]$s.Calls.Add('Wait'); if (& $nonInt) { throw (& $mkErr -Provider $s.Provider) } }.GetNewClosure()
        WaitIdle       = { [void]$s.Calls.Add('Idle') }.GetNewClosure()
        FrontProcess   = { $Front }.GetNewClosure()
    }
    return $s
}

Describe 'Foreground: 비대화 모드의 창 올리기 재확인 (최대 2번, 입력 0)' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'non-interactive: raises again after a short pause and accepts only a single real true (no wait, no key)' {
        try {
            $script:KitNonInteractive = $true
            $a = New-FakeRaiseSeqProvider @($false, $false, $true)
            (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $a.Provider) | Should Be $false
            ($a.Calls -join ',') | Should Be 'Raise,Sleep,Raise,Sleep,Raise'
            $a.Sleeps.Count | Should Be 2
            foreach ($ms in $a.Sleeps) { (($ms -ge 400) -and ($ms -le 500)) | Should Be $true }
            # 처음 올리기에 성공하면 쉬지도 다시 올리지도 않는다.
            $b = New-FakeRaiseSeqProvider @($true)
            (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $b.Provider) | Should Be $false
            ($b.Calls -join ',') | Should Be 'Raise'
            # 진짜 $true 가 아닌 값(null·1·글자·배열)은 끝까지 인정하지 않는다: 3번 올리고 종료 8.
            foreach ($odd in @($null, 1, 'True', @(), @($true, $true))) {
                $c = New-FakeRaiseSeqProvider @($odd, $odd, $odd)
                (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $c.Provider }).ExitCode | Should Be 8
                $c.Raises | Should Be 3
                ($c.Calls -contains 'Idle') | Should Be $false
            }
        }
        finally { $script:KitNonInteractive = $false }
    }

    It 'non-interactive: three failed raises stop with exit 8 and the error holds only site, tries and the front process name' {
        try {
            $script:KitNonInteractive = $true
            foreach ($site in 'room-main', 'room-window', 'input-focus') {
                $f = New-FakeRaiseSeqProvider @($false, $false, $false) 'notepad.exe'
                $e = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '비밀방이름' -Provider $f.Provider -Site $site }
                $e.ExitCode | Should Be 8
                $e.Data['kitReason'] | Should BeExactly 'focus.required'
                $e.Data['kitFocusSite'] | Should BeExactly $site
                $e.Data['kitFocusTries'] | Should Be 3
                $e.Data['kitFocusFront'] | Should BeExactly 'notepad.exe'
                $f.Raises | Should Be 3
                (($f.Sleeps | Measure-Object -Sum).Sum -le 1500) | Should Be $true
                ($f.Calls -contains 'Idle') | Should Be $false
                $reason = Get-KitStopReason $e
                $reason | Should BeExactly ('reason=focus.required site={0} tries=3 front=notepad.exe' -f $site)
                $reason.Contains('비밀방이름') | Should Be $false
                $keys = @($e.Data.Keys | ForEach-Object { [string]$_ } | Sort-Object)
                ($keys -join ',') | Should BeExactly 'kitFocusFront,kitFocusSite,kitFocusTries,kitReason'
            }
            # 프로세스 이름이 이상하거나 읽지 못하면 이름 대신 unknown 만 남긴다.
            $g = New-FakeRaiseSeqProvider @($false, $false, $false) 'a b|비밀'
            (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $g.Provider }).Data['kitFocusFront'] | Should BeExactly 'unknown'
        }
        finally { $script:KitNonInteractive = $false }
    }

    It 'non-interactive: an OpenWith front adds only one note line; exit 8, reason, raises and keys stay the same' {
        try {
            $script:KitNonInteractive = $true
            $plain = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider (New-FakeRaiseSeqProvider @($false, $false, $false) 'notepad.exe').Provider }
            $plain.Message.Contains((Get-Msg -Key 'focus.openWithNote')) | Should Be $false
            foreach ($front in 'OpenWith.exe', 'OpenWith.EXE', 'openwith.Exe', 'openwith', 'OpenWith') {
                $f = New-FakeRaiseSeqProvider @($false, $false, $false) $front
                $e = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider }
                $e.ExitCode | Should Be 8
                $e.Data['kitReason'] | Should BeExactly 'focus.required'
                $e.Data['kitFocusFront'] | Should BeExactly $front
                $e.Message.StartsWith((Get-Msg -Key 'focus.required')) | Should Be $true
                $e.Message.Contains((Get-Msg -Key 'focus.openWithNote')) | Should Be $true
                $f.Raises | Should Be 3
                ($f.Calls -contains 'Idle') | Should Be $false
                $keys = @($e.Data.Keys | ForEach-Object { [string]$_ } | Sort-Object)
                ($keys -join ',') | Should BeExactly 'kitFocusFront,kitFocusSite,kitFocusTries,kitReason'
                (Get-KitStopReason $e) | Should BeExactly ('reason=focus.required site=room-main tries=3 front={0}' -f $front)
            }
            # --json 문구는 문구 키로 다시 만들므로 추가 안내 문장이 들어가지 않는다.
            $je = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider (New-FakeRaiseSeqProvider @($false, $false, $false) 'OpenWith.exe').Provider }
            (Get-KitSafeNotice $je).Text.Contains((Get-Msg -Key 'focus.openWithNote')) | Should Be $false
            # 이름이 비슷할 뿐인 프로세스에는 붙이지 않는다.
            foreach ($front in 'OpenWithX.exe', 'myopenwith.exe') {
                $g = New-FakeRaiseSeqProvider @($false, $false, $false) $front
                (Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $g.Provider }).Message.Contains((Get-Msg -Key 'focus.openWithNote')) | Should Be $false
            }
        }
        finally { $script:KitNonInteractive = $false }
    }

    It 'an interference stop on a re-raise propagates at once: no further raise, no wait' {
        $stopErr = New-KitError -Key 'guard.cursorMoved' -ExitCode 2
        try {
            $script:KitNonInteractive = $true
            $f = New-FakeRaiseSeqProvider @($false, $false, $true)
            $f.Throw = $stopErr
            $e = Get-ThrownError { Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider }
            [object]::ReferenceEquals($e, $stopErr) | Should Be $true
            $f.Raises | Should Be 2
            ($f.Calls -contains 'Wait') | Should Be $false
        }
        finally { $script:KitNonInteractive = $false }
    }

    It 'interactive mode raises only once and then waits for a person exactly as before' {
        $f = New-FakeRaiseSeqProvider @($false, $true)
        (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider) | Should Be $true
        ($f.Calls -join ',') | Should Be 'Raise,Wait,Idle'
        $f.Sleeps.Count | Should Be 0
    }

    It 'non-interactive: three raises that all say false still go on when the following front check passes (the 2-second check decides)' {
        try {
            $script:KitNonInteractive = $true
            # 가짜 WaitForeground 는 던지지 않는다 = 뒤이은 맨 앞 확인(2초 연속)이 통과한 경우.
            $f = New-FakeRaiseSeqProvider @($false, $false, $false)
            $f.Provider.WaitForeground = { param($hwnd) [void]$f.Calls.Add('Wait') }.GetNewClosure()
            (Wait-KakaoFrontBeforeKey -Hwnd 20 -Title '방' -Provider $f.Provider) | Should Be $true
            ($f.Calls -join ',') | Should Be 'Raise,Sleep,Raise,Sleep,Raise,Wait,Idle'
        }
        finally { $script:KitNonInteractive = $false }
    }

    It 'the re-check code sends no keys or clicks and starts no new input path' {
        $src = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $here) 'src\lib\Guard.ps1') -Raw -Encoding UTF8
        $m = [regex]::Match($src, '(?s)function Invoke-KitRaiseWithRecheck.*?\n}\n')
        $m.Success | Should Be $true
        foreach ($bad in 'SendKeys', 'keybd_event', 'SendInput', 'mouse_event', 'AttachThreadInput', 'Click', 'SetCursorPos', 'VK_MENU', 'Send-Kakao') {
            $m.Value.Contains($bad) | Should Be $false
        }
    }
}