$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Foreground')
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
