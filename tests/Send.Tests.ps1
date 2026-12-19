$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'Verify', 'Send')
. (Join-Path $here '_Load.ps1')

# 가짜 제공자: 모드·시계·방 열기·입력·확인을 시험이 정하고, 호출을 모두 기록한다. 실제 카카오톡은 건드리지 않는다.
function New-FakeSendProvider {
    $s = @{
        Calls       = (New-Object System.Collections.ArrayList)
        Bodies      = (New-Object System.Collections.ArrayList)
        Ready       = $true
        Mode        = 'full'
        Now         = ([datetime]::SpecifyKind([datetime]'2026-11-13T09:00:00', [System.DateTimeKind]::Utc))
        OpenedByKit = $true
        OpenThrows  = $null
        FocusThrows = $false
        PasteThrows = $false
        PreKeyThrows = $null
        LockHeld    = $true
        CloseThrows = $false
        VerifyThrows = $false
        Verify      = $null
        EmptyAnswer = $true
        EmptyThrows = $false
        InputState  = 'unknown'
        InputThrows = $false
        # 기다리는 동안(사람 답 뒤 WaitIdle, 기준 목록 읽기) 입력란에 일이 생기는 것을 흉내 내는 자리(K-071). 호출될 때 실행된다.
        OnWaitIdle  = $null
        OnBaseline  = $null
        # 보내기 전에 읽어 두는 대화 목록(비교 기준)과, 읽기를 던지게 하는 자리(글자나 오류 객체).
        Baseline       = @()
        BaselineThrows = $null
        VerifyBaseline = 'not called'
    }
    $s.Provider = @{
        Ready      = { [void]$s.Calls.Add('Ready'); $s.Ready }.GetNewClosure()
        Mode       = { [void]$s.Calls.Add('Mode'); $s.Mode }.GetNewClosure()
        Now        = { $s.Now }.GetNewClosure()
        OpenRoom   = { param($name, $caller) [void]$s.Calls.Add(('Open:{0}:{1}' -f $name, $caller)); if ($s.OpenThrows) { throw $s.OpenThrows }; [pscustomobject]@{ Hwnd = 20; Title = $name; OpenedByKit = $s.OpenedByKit } }.GetNewClosure()
        # 사람이 입력란이 비었다고 답하는 자리. 답은 시험이 정한다(EmptyAnswer). 던지게도 할 수 있다(EmptyThrows).
        ConfirmInputEmpty = { param($title) [void]$s.Calls.Add(('Confirm:{0}' -f $title)); if ($s.EmptyThrows) { throw 'confirm stopped' }; $s.EmptyAnswer }.GetNewClosure()
        WaitIdle   = { [void]$s.Calls.Add('WaitIdle'); if ($null -ne $s.OnWaitIdle) { & $s.OnWaitIdle } }.GetNewClosure()
        # 입력란을 읽기만 해서 empty / draft / unknown 을 돌려주는 자리. 던지게도 할 수 있다(InputThrows).
        ReadInputState = { param($hwnd, $title) [void]$s.Calls.Add('ReadInput'); if ($s.InputThrows) { throw 'read failed' }; $s.InputState }.GetNewClosure()
        FocusInput = { param($hwnd, $title) [void]$s.Calls.Add(('Focus:{0}:{1}' -f $hwnd, $title)); if ($s.FocusThrows) { throw 'focus stopped' } }.GetNewClosure()
        LockHeld   = { [void]$s.Calls.Add('LockHeld'); $s.LockHeld }.GetNewClosure()
        # 키가 나가기 전에 멈추면 KeysSent 를 켜지 않고 던진다. 키가 나간 뒤 멈추면 KeysSent 를 켜고 던진다.
        PasteEnter = { param($hwnd, $text, $title, $progress) [void]$s.Bodies.Add($text); [void]$s.Calls.Add(('PasteEnter:{0}:{1}' -f $hwnd, $title)); if ($s.PreKeyThrows) { throw $s.PreKeyThrows }; $progress.KeysSent = $true; if ($s.PasteThrows) { throw 'paste interrupted' } }.GetNewClosure()
        # 키가 하나라도 나가기 전에 대화 목록을 읽어 두는 자리(보낸 뒤 목록과 비교하려는 기준). 던지면 키를 하나도 보내지 않고 멈춰야 한다.
        ReadBaseline = { param($room) [void]$s.Calls.Add(('Baseline:{0}' -f $room)); if ($null -ne $s.OnBaseline) { & $s.OnBaseline }; if ($null -ne $s.BaselineThrows) { throw $s.BaselineThrows }; $s.Baseline }.GetNewClosure()
        VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline) [void]$s.Calls.Add('Verify'); $s.VerifySentAt = $sentAt; $s.VerifyBaseline = $baseline; if ($s.VerifyThrows) { throw 'verify broke' }; $s.Verify }.GetNewClosure()
        CloseRoom  = { param($opened) [void]$s.Calls.Add(('Close:{0}' -f $opened.Hwnd)); if ($s.CloseThrows) { throw 'close failed' } }.GetNewClosure()
    }
    return $s
}

# Elapsed 를 시험이 마음대로 정하는 가짜 경과 시간 타이머. 진짜 붙여넣기 제공자는 타이머가 없으면 키를 보내지 않는다.
function New-FakeKeyTimer([double]$Seconds = 0) { return [pscustomobject]@{ Elapsed = [timespan]::FromTicks([long]($Seconds * [timespan]::TicksPerSecond)) } }

# 같은 글 확인 시험들이 함께 쓰는 기준 시각과 "그 시각에 한 번 보내 보기" 도우미.
$repeatBase = [datetime]::SpecifyKind([datetime]'2026-11-13T09:00:00', [System.DateTimeKind]::Utc)
function Invoke-SendAt {
    param([double]$Seconds, [string]$Text, [string]$Room = '테스트방', [string]$Caller = 'human', [string]$AttemptId = '')
    $f = New-FakeSendProvider
    $f.Verify = $true
    $f.Now = $repeatBase.AddSeconds($Seconds)
    $p = @{ Caller = $Caller; Room = $Room; Text = $Text; Yes = $true; Provider = $f.Provider }
    if ($Caller -eq 'ai') { $p.AttemptId = $(if ($AttemptId) { $AttemptId } else { 'ai-' + [guid]::NewGuid().ToString('N').Substring(0, 8) }) }
    $err = $null; $res = $null
    try { $res = Send-KakaoMessage @p } catch { $err = $_.Exception }
    # 명령 계층이 확인됨 결과를 화면에 낸 뒤 하는 일(이 시도의 미해결 표시 지우기)을 흉내 낸다.
    if ($null -ne $res -and $res.Status -ceq 'confirmed') { Clear-SendUnresolvedAfterOutput -Mark $res.UnresolvedMark -AttemptId $res.AttemptId }
    return [pscustomobject]@{ F = $f; Error = $err; Result = $res }
}
# 같은 글 90초 거절은 종료 코드와 이유를 함께 확인한다: 코드만 보면 다른 확인(2초 간격 등)에서 멈춰도 통과하고, 문구만 보면 종료 코드가 바뀌어도 통과한다.
function Assert-RefusedAsRepeat($Refusal) {
    $Refusal.ExitCode | Should Be 2
    $Refusal.Message | Should Match '90초'
}

function Set-TestRooms([object[]]$Rooms) { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = $Rooms }) }
# NoDraft 기본값이 참인 것은 기존 시험이 "초안 없음 표시가 된 방"에서 원래 뜻대로 돌게 하려는 것이다. 새 시험은 -NoDraft $false 를 직접 쓴다.
function New-TestRoom([string]$Name, [bool]$AiSend = $false, [bool]$Verified = $true, [bool]$CanSend = $true, [bool]$NoDraft = $true) {
    [pscustomobject]@{ name = $Name; type = 'open'; verified = $Verified; canRead = $true; canSend = $CanSend; selfOnly = $true; aiRead = $false; aiSend = $AiSend; noDraft = $NoDraft }
}
# 방을 열거나 키를 누르는 "입력이 나가는" 호출만 센다(Ready·Mode·Verify 는 읽기라 세지 않는다).
function Get-SendInputCalls($s) { return @($s.Calls | Where-Object { $_ -like 'Open:*' -or $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' -or $_ -like 'Close:*' }) }
function Get-StateFilePath { return [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state', 'send-state.json') }

Describe 'Send: 입력 전에 거절하는 것들 (입력 호출 0)' {
    It 'rejects an empty, blank or missing text with exit 1' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($bad in @($null, '', ' ', "`r`n", "  `t ")) {
                $f = New-FakeSendProvider
                $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text $bad -Yes -Provider $f.Provider }
                $e.GetType().Name | Should Be 'KakaoKitException'
                $e.ExitCode | Should Be 1
                (Get-SendInputCalls $f).Count | Should Be 0
            }
        }
    }

    It 'accepts exactly 1000 characters and rejects 1001 (dry run, so nothing is recorded)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text ('가' * 1000) -DryRun -Provider $f.Provider).Status | Should Be 'preview'
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text ('가' * 1001) -DryRun -Provider $f.Provider }
            $e.ExitCode | Should Be 1
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'rejects hidden control characters (NUL, ESC, DEL) but allows tab, line breaks and ordinary symbols' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            foreach ($code in 0x00, 0x01, 0x08, 0x0B, 0x0C, 0x1B, 0x7F) {
                $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text ('a' + [char]$code + 'b') -DryRun -Provider $f.Provider }
                $e.ExitCode | Should Be 1
            }
            foreach ($ok in "a`tb", "a`nb", "a`r`nb", 'a"b&c|d^e%f!g', '😀 이모지') {
                (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text $ok -DryRun -Provider $f.Provider).Status | Should Be 'preview'
            }
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'rejects a room that is not on the allowed list, or cannot send, or is an unverified type (friend room), with exit 6' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'), (New-TestRoom '읽기전용' -CanSend $false), (New-TestRoom '친구방' -Verified $false))
            foreach ($name in '없는방', '테스트방 ', '읽기전용', '친구방', '') {
                $f = New-FakeSendProvider
                $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room $name -Text 'hi' -Yes -Provider $f.Provider }
                $e.ExitCode | Should Be 6
                (Get-SendInputCalls $f).Count | Should Be 0
            }
        }
    }

    It 'an AI caller needs the per-room AI-send switch; a person does not' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '꺼짐'), (New-TestRoom '켜짐' -AiSend $true))
            $f = New-FakeSendProvider
            (Get-ThrownError { Send-KakaoMessage -Room '꺼짐' -Text 'hi' -Yes -Caller 'ai' -AttemptId 'ai-0001' -Provider $f.Provider }).ExitCode | Should Be 6
            (Get-SendInputCalls $f).Count | Should Be 0
            (Send-KakaoMessage -Room '켜짐' -Text 'hi' -Yes -Caller 'ai' -AttemptId 'ai-0002' -Provider $f.Provider).Sent | Should Be $true
            $f2 = New-FakeSendProvider
            $f2.Now = $f.Now.AddSeconds(10)
            (Send-KakaoMessage -Room '꺼짐' -Text 'hi' -Yes -Caller 'human' -Provider $f2.Provider).Sent | Should Be $true
        }
    }

    It 'stops with exit 3 and makes no input call while sending is not connected (input box position not measured)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Ready = $false
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    # 실제 제공자로는 부르지 않는다(승인 뒤에는 실제 카카오톡 입력으로 이어질 수 있다). 제품의 Ready 값만 읽는다.
    It 'the real provider is ready after the 2026-12-15 approval (only its Ready value is read, no real send is made)' {
        @(Get-SendUnmetReadyConditions).Count | Should Be 0
        [bool](& (Get-DefaultSendProvider).Ready) | Should Be $true
    }

    It 'stops with exit 4 in readonly mode, even for a dry run; only a person can lift it' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'), (New-TestRoom 'AI방' -AiSend $true))
            $f = New-FakeSendProvider
            $f.Mode = 'readonly'
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 4
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -DryRun -Provider $f.Provider }).ExitCode | Should Be 4
            (Get-ThrownError { Send-KakaoMessage -Room 'AI방' -Text 'hi' -Yes -Caller 'ai' -AllowUnverified -Provider $f.Provider }).ExitCode | Should Be 4
            (Get-SendInputCalls $f).Count | Should Be 0
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -AllowUnverified -Provider $f.Provider).Sent | Should Be $true
        }
    }

    It 'a real send without the confirmation switch is refused with exit 1 and no input' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Provider $f.Provider }
            $e.ExitCode | Should Be 1
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'a dry run only previews: no input call, nothing recorded, no confirmation needed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hello' -DryRun -Provider $f.Provider
            $r.Status | Should Be 'preview'
            $r.Sent | Should Be $false
            $r.Room | Should Be '테스트방'
            (Get-SendInputCalls $f).Count | Should Be 0
            (Test-Path -LiteralPath (Get-StateFilePath)) | Should Be $false
        }
    }

    It 'refuses a window that was already open (not opened by the kit): no focus, no paste, and it is not closed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.OpenedByKit = $false
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' -or $_ -like 'Close:*' }).Count | Should Be 0
        }
    }

    It 'rejects an attempt number with odd characters or more than 64 characters (exit 1, no input)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($bad in 'a b', 'a/b', "a`nb", "abc`n", "abc`r`n", ('x' * 65), 'a"b') {
                $f = New-FakeSendProvider
                (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -AttemptId $bad -Provider $f.Provider }).ExitCode | Should Be 1
                (Get-SendInputCalls $f).Count | Should Be 0
            }
        }
    }
}

Describe 'Send: 검토에서 나온 빈틈 (호출자 구분·AI 시도 번호·실행 잠금·키 전 실패)' {
    It 'refuses a call that does not say exactly human or ai (a forgotten -Caller must not gain a person''s rights)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($bad in @($null, '', 'HUMAN', 'Human', 'ai ', 'robot')) {
                $f = New-FakeSendProvider
                $e = Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'hi' -Yes -Caller $bad -Provider $f.Provider }
                $e.ExitCode | Should Be 1
                (Get-SendInputCalls $f).Count | Should Be 0
            }
            $f = New-FakeSendProvider
            $e = Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 1
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'an AI caller must give an attempt number for a real send (a re-run without one could send twice), but a dry run needs none' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom 'AI방' -AiSend $true))
            $f = New-FakeSendProvider
            $e = Get-ThrownError { Send-KakaoMessage -Room 'AI방' -Text 'hi' -Yes -Caller 'ai' -Provider $f.Provider }
            $e.ExitCode | Should Be 1
            $e.Message | Should Match '시도 번호'
            (Get-SendInputCalls $f).Count | Should Be 0
            (Test-Path -LiteralPath (Get-StateFilePath)) | Should Be $false
            (Send-KakaoMessage -Room 'AI방' -Text 'hi' -DryRun -Caller 'ai' -Provider $f.Provider).Status | Should Be 'preview'
        }
    }

    It 'refuses a real send when this process does not hold the run lock, with exit 2 and no record and no input; a dry run does not need the lock' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.LockHeld = $false
            $e = Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'hi' -Yes -Caller 'human' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '실행 잠금'
            (Get-SendInputCalls $f).Count | Should Be 0
            (Test-Path -LiteralPath (Get-StateFilePath)) | Should Be $false
            (Send-KakaoMessage -Room '테스트방' -Text 'hi' -DryRun -Caller 'human' -Provider $f.Provider).Status | Should Be 'preview'
        }
    }

    It 'a stop before the first key (for example the clipboard holds an image, or the guard refuses Ctrl+V) is a failure, not unknown, and the window is still closed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.PreKeyThrows = (New-KitError -Key 'room.openTimeout' -FormatArgs @('테스트방') -ExitCode 3)
            $e = Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'hi' -Yes -Caller 'human' -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -eq 'Verify' }).Count | Should Be 0
        }
    }

    It 'rejects text made only of invisible characters, control characters from other ranges, and text-direction overrides, but allows emoji joiners' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            foreach ($bad in @(([string][char]0x200B), (([string][char]0x200B) * 5), "$([char]0xFEFF) $([char]0x2060)", "a$([char]0x0085)b", "a$([char]0x202E)b", "a$([char]0x2028)b", "a$([char]0x2029)b", "a$([char]0x2066)b", "a$([char]0x009F)b")) {
                (Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text $bad -DryRun -Caller 'human' -Provider $f.Provider }).ExitCode | Should Be 1
            }
            $family = [string]::Concat([char]::ConvertFromUtf32(0x1F468), [char]0x200D, [char]::ConvertFromUtf32(0x1F469), [char]0x200D, [char]::ConvertFromUtf32(0x1F467))
            (Send-KakaoMessage -Room '테스트방' -Text $family -DryRun -Caller 'human' -Provider $f.Provider).Status | Should Be 'preview'
        }
    }

    It 'rejects a lone surrogate (broken UTF-16 would reach the clipboard damaged) but accepts a proper emoji pair' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $pair = [char]::ConvertFromUtf32(0x1F600)
            foreach ($bad in @("a$([char]0xD800)b", "a$([char]0xDC00)b", ([string][char]0xD83D), ([string][char]0xDE00), ($pair + [char]0xD800), ([char]0xDC00 + $pair), ($pair.Substring(1) + $pair.Substring(0, 1)))) {
                (Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text $bad -DryRun -Caller 'human' -Provider $f.Provider }).ExitCode | Should Be 1
            }
            foreach ($ok in @($pair, "a${pair}b", ($pair + $pair))) {
                (Send-KakaoMessage -Room '테스트방' -Text $ok -DryRun -Caller 'human' -Provider $f.Provider).Status | Should Be 'preview'
            }
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'the reason for each exit-2 stop is the right one (the tests do not only look at the code)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f1 = New-FakeSendProvider
            [void](Send-KakaoMessage -Room '테스트방' -Text 'one' -Yes -Caller 'human' -AttemptId 'r-1' -Provider $f1.Provider)
            $f2 = New-FakeSendProvider
            $f2.Now = $f1.Now.AddMilliseconds(500)
            (Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'x' -Yes -Caller 'human' -Provider $f2.Provider }).Message | Should Match '2초가 지나지 않았습니다'
            $f2.Now = $f1.Now.AddHours(-1)
            (Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'x' -Yes -Caller 'human' -Provider $f2.Provider }).Message | Should Match '2초가 지나지 않았습니다'
            $f2.Now = $f1.Now.AddSeconds(10)
            (Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'x' -Yes -Caller 'human' -AttemptId 'r-1' -Provider $f2.Provider }).Message | Should Match '같은 시도 번호'
            $f2.OpenedByKit = $false
            (Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'x' -Yes -Caller 'human' -AttemptId 'r-2' -Provider $f2.Provider }).Message | Should Match '이미 열려 있는 방'
            $path = Get-StateFilePath
            [System.IO.File]::WriteAllText($path, '{ broken', (New-Object System.Text.UTF8Encoding($false)))
            $f3 = New-FakeSendProvider
            $f3.Now = $f1.Now.AddSeconds(60)
            (Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'x' -Yes -Caller 'human' -Provider $f3.Provider }).Message | Should Match '기록을 읽거나 쓸 수 없어'
        }
    }

    It 'a leftover temporary record without the main record (a stop while replacing) is treated as a lost record: refuse, name the temporary file' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $path = Get-StateFilePath
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
            [System.IO.File]::WriteAllText(($path + '.tmp'), '{"lastAttemptUtc":null,"attempts":[]}', (New-Object System.Text.UTF8Encoding($false)))
            $f = New-FakeSendProvider
            $e = Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'hi' -Yes -Caller 'human' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Match 'send-state\.json\.tmp'
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'replaces the record in place when it already exists, and leaves no temporary file behind' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            [void](Send-KakaoMessage -Room '테스트방' -Text 'one' -Yes -Caller 'human' -AttemptId 'p-1' -Provider $f.Provider)
            $f.Now = $f.Now.AddSeconds(10)
            [void](Send-KakaoMessage -Room '테스트방' -Text 'two' -Yes -Caller 'human' -AttemptId 'p-2' -Provider $f.Provider)
            (Test-Path -LiteralPath ((Get-StateFilePath) + '.tmp')) | Should Be $false
            $state = [System.IO.File]::ReadAllText((Get-StateFilePath), (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json
            (@($state.attempts | ForEach-Object { $_.id }) -join ',') | Should Be 'p-1,p-2'
        }
    }

    It 'saves the record even when another program holds the record file for a moment, and leaves no temporary file behind' {
        Use-TempHome {
            Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries @([pscustomobject]@{ Id = 'a1'; Key = $null; At = $null })
            Start-BriefFileHold -Path (Get-SendStatePath) -Milliseconds 300
            Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries @([pscustomobject]@{ Id = 'a1'; Key = $null; At = $null }, [pscustomobject]@{ Id = 'a2'; Key = $null; At = $null })
            (Test-Path -LiteralPath ((Get-SendStatePath) + '.tmp')) | Should Be $false
            $state = [System.IO.File]::ReadAllText((Get-SendStatePath), (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json
            (@($state.attempts | ForEach-Object { $_.id }) -join ',') | Should Be 'a1,a2'
        }
    }
}

Describe 'Send: 2초 간격과 시도 번호 (프로세스가 달라도 지켜진다)' {
    It 'refuses a second send within 2 seconds, even from a fresh provider (state is stored in the data folder), and allows it after 2 seconds' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f1 = New-FakeSendProvider
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'one' -Yes -Provider $f1.Provider).Sent | Should Be $true
            $f2 = New-FakeSendProvider
            $f2.Now = $f1.Now.AddMilliseconds(1999)
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'two' -Yes -Provider $f2.Provider }
            $e.ExitCode | Should Be 2
            (Get-SendInputCalls $f2).Count | Should Be 0
            $f3 = New-FakeSendProvider
            $f3.Now = $f1.Now.AddSeconds(2)
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'three' -Yes -Provider $f3.Provider).Sent | Should Be $true
        }
    }

    It 'treats a clock that moved backwards as too soon (fail closed)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f1 = New-FakeSendProvider
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'one' -Yes -Provider $f1.Provider)
            $f2 = New-FakeSendProvider
            $f2.Now = $f1.Now.AddHours(-1)
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'two' -Yes -Provider $f2.Provider }).ExitCode | Should Be 2
            (Get-SendInputCalls $f2).Count | Should Be 0
        }
    }

    It 'refuses the same attempt number a second time (no duplicate send), but a different number is fine' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f1 = New-FakeSendProvider
            $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'one' -Yes -AttemptId 'try-0001' -Provider $f1.Provider
            $r.AttemptId | Should Be 'try-0001'
            $f2 = New-FakeSendProvider
            $f2.Now = $f1.Now.AddSeconds(10)
            # 글을 다르게 써서, 같은 글 90초 거절이 아니라 "같은 시도 번호" 검사만으로 멈추는지 가린다.
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'other text' -Yes -AttemptId 'try-0001' -Provider $f2.Provider }).ExitCode | Should Be 2
            (Get-SendInputCalls $f2).Count | Should Be 0
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'one again' -Yes -AttemptId 'try-0002' -Provider $f2.Provider).Sent | Should Be $true
        }
    }

    It 'makes a new attempt number by itself when none is given, and every number is different' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f1 = New-FakeSendProvider
            $a = (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'one' -Yes -Provider $f1.Provider).AttemptId
            $f2 = New-FakeSendProvider
            $f2.Now = $f1.Now.AddSeconds(5)
            $b = (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'two' -Yes -Provider $f2.Provider).AttemptId
            $a | Should Match '^[A-Za-z0-9_-]{1,64}$'
            $b | Should Match '^[A-Za-z0-9_-]{1,64}$'
            $a | Should Not Be $b
        }
    }

    It 'refuses (fail closed, exit 2) when the record file is damaged, and the record is made before any input' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $path = Get-StateFilePath
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
            [System.IO.File]::WriteAllText($path, '{ this is not json', (New-Object System.Text.UTF8Encoding($false)))
            $f = New-FakeSendProvider
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 2
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'refuses (fail closed) when the record file has the wrong shape, for example an array or a wrong date' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $path = Get-StateFilePath
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
            foreach ($bad in '[]', '{"lastAttemptUtc":"not a date","attempts":[]}', '{"lastAttemptUtc":null,"attempts":"x"}', '42') {
                [System.IO.File]::WriteAllText($path, $bad, (New-Object System.Text.UTF8Encoding($false)))
                $f = New-FakeSendProvider
                (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 2
                (Get-SendInputCalls $f).Count | Should Be 0
            }
        }
    }

    It 'the record is written before the room is opened (a crash after the input still blocks a repeat)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.OpenThrows = 'window stopped'
            [void](Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -AttemptId 'crash-1' -Provider $f.Provider })
            (Test-Path -LiteralPath (Get-StateFilePath)) | Should Be $true
            $f2 = New-FakeSendProvider
            $f2.Now = $f.Now.AddSeconds(10)
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -AttemptId 'crash-1' -Provider $f2.Provider }).ExitCode | Should Be 2
        }
    }

    It 'keeps only the most recent attempt numbers so the record file does not grow forever' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            for ($i = 0; $i -lt 130; $i++) {
                $f.Now = $f.Now.AddSeconds(5)
                [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text ('x' + $i) -Yes -AttemptId ('n' + $i) -Provider $f.Provider)
            }
            $state = [System.IO.File]::ReadAllText((Get-StateFilePath), (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json
            @($state.attempts).Count | Should Be 100
            @($state.attempts | Where-Object { $_.id -eq 'n129' }).Count | Should Be 1
            @($state.attempts | Where-Object { $_.id -eq 'n0' }).Count | Should Be 0
        }
    }
}

Describe 'Send: 결과는 확인됨·불명 둘 중 하나이고 자동 재시도는 없다' {
    It 'is confirmed only when the check finds the sent text; the text is pasted exactly once' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider
            $r.Status | Should Be 'confirmed'
            $r.Sent | Should Be $true
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
        }
    }

    It 'is unknown when the check finds nothing, cannot run, or throws; the input is still sent exactly once (no retry)' {
        foreach ($case in @(@{ V = $null; T = $false }, @{ V = $false; T = $false }, @{ V = $null; T = $true })) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $f.Verify = $case.V
                $f.VerifyThrows = $case.T
                $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider
                $r.Status | Should Be 'unknown'
                $r.Sent | Should Be $true
                $r.Message | Should Match '확인하지 못했습니다'
                @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
            }
        }
    }

    It 'a truthy value that is not exactly one real true (the number 1, the text "true", two results) does not count as confirmed' {
        foreach ($v in @(1, 'true', 'yes', @($true, $true))) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $f.Verify = $v
                (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider).Status | Should Be 'unknown'
            }
        }
    }

    It 'is unknown (not an error, not retried) when the input is interrupted after it started' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.PasteThrows = $true
            $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider
            $r.Status | Should Be 'unknown'
            $r.Sent | Should Be $true
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -eq 'Verify' }).Count | Should Be 0
        }
    }

    It 'a stop before any key (the input box could not be focused) is an error with no paste, and the kit-opened window is closed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.FocusThrows = $true
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e | Should Not BeNullOrEmpty
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
        }
    }

    It 'a stop while opening the room is an error with no focus and no paste' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.OpenThrows = (New-KitError -Key 'room.openTimeout' -FormatArgs @('테스트방') -ExitCode 3)
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' -or $_ -like 'Close:*' }).Count | Should Be 0
        }
    }

    It 'a stop after the attempt number is saved is marked kitAfterAttempt (even for room.notAllowed from the permission recheck); a rejection before the save is not marked' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            # 번호를 저장한 뒤 방 권한이 바뀌어 방을 열 때 거절되는 경우(원래 같은 키가 저장 전에는 retry same 이다).
            $f = New-FakeSendProvider
            $f.OpenThrows = (New-KitError -Key 'room.notAllowed' -FormatArgs @('테스트방') -ExitCode 6)
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 6
            [string]$e.Data['kitReason'] | Should BeExactly 'room.notAllowed'
            $e.Data['kitAfterAttempt'] | Should Be $true
            (Test-Path -LiteralPath (Get-StateFilePath)) | Should Be $true
            # 저장 전에 거절되는 것(준비 안 됨·허용 목록 밖의 방·확인 없음)은 표시가 없다.
            Remove-Item -LiteralPath (Get-StateFilePath) -Force
            $f = New-FakeSendProvider
            $f.Ready = $false
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.Data.Contains('kitAfterAttempt') | Should Be $false
            $f = New-FakeSendProvider
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '없는방' -Text 'hi' -Yes -Provider $f.Provider }
            [string]$e.Data['kitReason'] | Should BeExactly 'room.notAllowed'
            $e.Data.Contains('kitAfterAttempt') | Should Be $false
            (Test-Path -LiteralPath (Get-StateFilePath)) | Should Be $false
        }
    }

    It 'closes the window the kit opened after sending, and a failure to close does not change the result (it becomes a warning)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            Clear-KitWarnings
            $f = New-FakeSendProvider
            $f.CloseThrows = $true
            $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider
            $r.Status | Should Be 'unknown'
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            @(Get-KitWarnings).Count | Should Be 1
            Clear-KitWarnings
        }
    }
}

Describe 'Send: 보낸 글 확인(VerifySent)에 보낸 시각을 넘긴다 (읽기 연결, 실제 내보내기는 아직 없음)' {
    It 'hands the send time (local) taken after the room is open and before the keys go out' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider)
            $f.VerifySentAt | Should BeOfType [datetime]
            $f.VerifySentAt.ToUniversalTime() | Should Be $f.Now
            $f.VerifySentAt.Kind | Should Be 'Local'
        }
    }

    It 'the real provider has no exporter yet: it never confirms and never throws (Ready is open since the 2026-12-15 approval)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $real = Get-DefaultSendProvider
            $out = @(& $real.VerifySent '테스트방' 'hi' 'id1' ([datetime]::Now))
            ($out.Count -eq 1 -and $out[0] -is [bool] -and $out[0] -eq $true) | Should Be $false
            [bool](& $real.Ready) | Should Be $true
        }
    }

    It 'the real provider confirms only by comparing with the list read before the send: exactly one new message appended (self-only room)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $real = Get-DefaultSendProvider
            $since = [datetime]'2026-11-15 13:05:40'
            $old = [pscustomobject]@{ Timestamp = [datetime]'2026-11-15 12:00:00'; Sender = '나'; Text = '옛 글' }
            $new = [pscustomobject]@{ Timestamp = [datetime]'2026-11-15 13:06:00'; Sender = '나'; Text = 'hi' }
            # 블록은 닫지 않는다(닫으면 $script: 가 다른 곳을 가리킨다). 값은 $script: 변수로 넘긴다.
            $script:t1old = $old; $script:t1new = $new
            try {
                $script:SendExporter = { param($room, $s) @($script:t1old, $script:t1new) }
                $okOut = @(& $real.VerifySent '테스트방' 'hi' 'id1' $since @($old))
                # 보내기 전 목록이 없으면(넘기지 않음) 같은 내보내기로도 확인되지 않는다.
                $noBaseOut = @(& $real.VerifySent '테스트방' 'hi' 'id1' $since)
                # 아무것도 보내지 않았다: 보낸 뒤 목록이 보내기 전 목록과 같다.
                $script:SendExporter = { param($room, $s) @($script:t1old) }
                $nothingOut = @(& $real.VerifySent '테스트방' 'hi' 'id1' $since @($old))
            }
            finally { $script:SendExporter = $null }
            ($okOut.Count -eq 1 -and $okOut[0] -is [bool] -and $okOut[0] -eq $true) | Should Be $true
            ($noBaseOut.Count -eq 1 -and $noBaseOut[0] -is [bool] -and $noBaseOut[0] -eq $false) | Should Be $true
            ($nothingOut.Count -eq 1 -and $nothingOut[0] -is [bool] -and $nothingOut[0] -eq $false) | Should Be $true
        }
    }

    It 'the real provider reads the list before the send through the exporter, and throws when there is no exporter (so no keys are sent)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $real = Get-DefaultSendProvider
            $real.ContainsKey('ReadBaseline') | Should Be $true
            $e = Get-ThrownError { & $real.ReadBaseline '테스트방' }
            ($null -ne $e) | Should Be $true
            $m = [pscustomobject]@{ Timestamp = [datetime]'2026-11-15 12:00:00'; Sender = '나'; Text = '옛 글' }
            $script:seen = @{}
            $script:t1m = $m
            try {
                $script:SendExporter = { param($room, $s) $script:seen.Room = $room; @($script:t1m) }
                $out = @(& $real.ReadBaseline '테스트방')
            }
            finally { $script:SendExporter = $null }
            $out.Count | Should Be 1
            [object]::ReferenceEquals($out[0], $m) | Should Be $true
            $script:seen.Room | Should Be '테스트방'
        }
    }
}

Describe 'Send: 키를 보내기 전에 대화 목록을 읽어 두고 보낸 뒤 목록과 비교하게 넘긴다 (한 번의 내보내기만으로는 확인됨이 없다)' {
    It 'reads the list after the person answered and before any key, and hands the very same list to the check' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $m1 = [pscustomobject]@{ Timestamp = [datetime]'2026-11-15 12:00:00'; Sender = '나'; Text = 'a' }
            $m2 = [pscustomobject]@{ Timestamp = [datetime]'2026-11-15 12:01:00'; Sender = '나'; Text = 'b' }
            $f.Baseline = @($m1, $m2)
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider)
            $calls = @($f.Calls)
            $at = { param($name) [array]::IndexOf($calls, $name) }
            (& $at 'Confirm:테스트방') | Should BeGreaterThan -1
            (& $at 'Baseline:테스트방') | Should BeGreaterThan (& $at 'Confirm:테스트방')
            (& $at 'Focus:20:테스트방') | Should BeGreaterThan (& $at 'Baseline:테스트방')
            (& $at 'PasteEnter:20:테스트방') | Should BeGreaterThan (& $at 'Focus:20:테스트방')
            (& $at 'Verify') | Should BeGreaterThan (& $at 'PasteEnter:20:테스트방')
            @($f.VerifyBaseline).Count | Should Be 2
            [object]::ReferenceEquals($f.VerifyBaseline[0], $m1) | Should Be $true
            [object]::ReferenceEquals($f.VerifyBaseline[1], $m2) | Should Be $true
        }
    }

    It 'hands an empty list (a room with no messages yet) as a real empty list, not as nothing' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Baseline = @()
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider)
            ($f.VerifyBaseline -is [array]) | Should Be $true
            $f.VerifyBaseline.Count | Should Be 0
        }
    }

    # 통합: 읽기·확인 연결(ReadBaseline, VerifySent)은 진짜를 쓰고 내보내기만 가짜로 바꿔, 보내기 전체 흐름에서 두 번 읽은 목록이 맞게 비교되는지 본다.
    # 첫 호출은 보내기 전 목록, 둘째 호출은 보낸 뒤 목록을 준다. 가짜 카카오톡은 나머지 부품(방 열기·키·초안 확인)만 대신한다.
    It 'end to end with the real read/check wiring: an identical old message in the same minute does not make a failed send "confirmed"; exactly one new message does' {
        foreach ($case in @(@('failed send: nothing new appeared', 0, 'unknown'), @('real send: one new message appeared', 1, 'confirmed'), @('two new messages appeared', 2, 'unknown'))) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $provider = Get-DefaultSendProvider
                foreach ($k in @($f.Provider.Keys)) { if ($k -ne 'ReadBaseline' -and $k -ne 'VerifySent') { $provider[$k] = $f.Provider[$k] } }
                # 보낸 분(지역 시각)과 같은 분에 이미 같은 글이 있다: 옛 글 하나만으로는 확인됨이 되면 안 된다.
                $minute = $f.Now.ToLocalTime(); $minute = $minute.AddSeconds(-$minute.Second).AddMilliseconds(-$minute.Millisecond)
                $other = [pscustomobject]@{ Timestamp = $minute.AddMinutes(-5); Sender = '나'; Text = '다른 글' }
                $old = [pscustomobject]@{ Timestamp = $minute; Sender = '나'; Text = 'hi' }
                $new = [pscustomobject]@{ Timestamp = $minute; Sender = '나'; Text = 'hi' }
                $script:t2before = @($other, $old)
                $after = @($other, $old)
                for ($i = 0; $i -lt $case[1]; $i++) { $after += $new }
                $script:t2after = $after
                $script:t2n = 0; $script:t2f = $f
                try {
                    $script:SendExporter = { param($room, $s) $script:t2n++; [void]$script:t2f.Calls.Add('Export'); if ($script:t2n -eq 1) { $script:t2before } else { $script:t2after } }
                    $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $provider
                }
                finally { $script:SendExporter = $null }
                $r.Status | Should Be $case[2]
                $script:t2n | Should Be 2
                $calls = @($f.Calls)
                $first = [array]::IndexOf($calls, 'Export')
                $first | Should BeGreaterThan -1
                $first | Should BeLessThan ([array]::IndexOf($calls, 'Focus:20:테스트방'))
                [array]::IndexOf($calls, 'PasteEnter:20:테스트방') | Should BeGreaterThan $first
                [array]::LastIndexOf($calls, 'Export') | Should BeGreaterThan ([array]::IndexOf($calls, 'PasteEnter:20:테스트방'))
            }
        }
    }

    It 'reads the list for an AI caller too (before any key)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' -AiSend $true))
            $f = New-FakeSendProvider
            $f.Verify = $true
            [void](Send-KakaoMessage -Caller 'ai' -AttemptId 'ai-0001' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider)
            $calls = @($f.Calls)
            [array]::IndexOf($calls, 'Baseline:테스트방') | Should BeGreaterThan -1
            [array]::IndexOf($calls, 'Focus:20:테스트방') | Should BeGreaterThan ([array]::IndexOf($calls, 'Baseline:테스트방'))
        }
    }

    It 'stops with no key (exit 2) when the list cannot be read: the window is closed, and the same text is not blocked afterwards' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.BaselineThrows = 'export broke'
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.GetType().Name | Should Be 'KakaoKitException'
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '읽어 두지 못'
            @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' -or $_ -eq 'Verify' }).Count | Should Be 0
            ($f.Calls -contains 'Close:20') | Should Be $true
            # 키가 하나도 안 나갔으므로 같은 글이 막히지 않는다(간격 2초만 지나면 다시 된다).
            $f.BaselineThrows = $null
            $f.Now = $f.Now.AddSeconds(10)
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider).Status | Should Be 'confirmed'
        }
    }

    It 'stops with no key (exit 2) when the reader hands back something that is not a list of messages (nothing, text, a null or a plain value inside)' {
        foreach ($bad in @($null, 'x', 5)) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $f.Verify = $true
                $f.Baseline = $bad
                $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
                $e.GetType().Name | Should Be 'KakaoKitException'
                $e.ExitCode | Should Be 2
                @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' -or $_ -eq 'Verify' }).Count | Should Be 0
            }
        }
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Baseline = @([pscustomobject]@{ Timestamp = [datetime]'2026-11-15 12:00:00'; Sender = '나'; Text = 'a' }, $null)
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' }).Count | Should Be 0
        }
    }

    It 'stops with no key (exit 2) when the provider has no way to read the list at all (fail closed)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Provider.Remove('ReadBaseline')
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '읽어 두지 못'
            @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' -or $_ -eq 'Verify' }).Count | Should Be 0
        }
    }

    It 'lets a stop reason from the reader (a kit stop such as the person touching the keyboard) through unchanged' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.BaselineThrows = (New-KitError -Key 'send.noInputFocus' -ExitCode 2)
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '키보드 포커스'
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
        }
    }
}
Describe 'Send: 본문은 변형 없이 붙여넣기까지 전달된다' {
    It 'passes quotes, & | ^ % !, emoji, tabs and multiple lines through letter for letter' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Now = $f.Now.AddSeconds(-100)
            $bodies = @('"a&b|c^d%e!"', '😀 한글 + emoji', "line1`r`nline2`nline3`tTab", '  앞뒤 공백  ', '`$(Get-Date) ; calc.exe', '%PATH% ^& echo hi')
            foreach ($body in $bodies) {
                $f.Now = $f.Now.AddSeconds(10)
                [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text $body -Yes -Provider $f.Provider)
            }
            $f.Bodies.Count | Should Be $bodies.Count
            for ($i = 0; $i -lt $bodies.Count; $i++) { ($f.Bodies[$i] -ceq $bodies[$i]) | Should Be $true }
        }
    }
}

Describe 'Send: 붙여넣기 뒤에 기다린 다음 클립보드를 복원한다 (R-04)' {
    It 'real provider: sets the text, presses Ctrl+V then Enter, waits, and only then lets the clipboard be restored' {
        $script:ev = New-Object System.Collections.ArrayList
        # 진짜 Use-TextClipboard 처럼 오류가 나도 복원은 반드시 한다(finally).
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) [void]$script:ev.Add('set:' + $Text); try { & $Action } finally { [void]$script:ev.Add('restore') } }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys + ':' + $ExpectedTitle) }
        function Start-Sleep { param([int]$Milliseconds) [void]$script:ev.Add('sleep:' + $Milliseconds) }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = (New-FakeKeyTimer) }
        & $p.PasteEnter 20 'a&b|c^d%e!' '테스트방' $progress
        ($script:ev -join ',') | Should Be 'set:a&b|c^d%e!,key:Ctrl+V:테스트방,key:Enter:테스트방,sleep:800,restore'
        $progress.KeysSent | Should Be $true
    }

    It 'real provider: nothing is read between Ctrl+V and Enter, even if a reader is handed in (the key order is exactly as before)' {
        $script:ev = New-Object System.Collections.ArrayList
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) [void]$script:ev.Add('set'); try { & $Action } finally { [void]$script:ev.Add('restore') } }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys) }
        function Start-Sleep { param([int]$Milliseconds) [void]$script:ev.Add('sleep:' + $Milliseconds) }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = (New-FakeKeyTimer); ReadInput = { [void]$script:ev.Add('read'); 'draft' } }
        & $p.PasteEnter 20 'hello' '테스트방' $progress
        ($script:ev -join ',') | Should Be 'set,key:Ctrl+V,key:Enter,sleep:800,restore'
        $progress.ContainsKey('MidInput') | Should Be $false
    }

    It 'child read: a child that finishes returns its first line; a child that never returns is killed at the limit (only the one the kit started) and no process is left; a failing child is an error' {
        $ok = Invoke-SendObserveChild -ScriptText '"empty"; "second"' -TimeoutMs 20000
        $ok.State | Should Be 'ok'
        $ok.Value | Should Be 'empty'
        (Invoke-SendObserveChild -ScriptText 'exit 3' -TimeoutMs 20000).State | Should Be 'error'
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $slow = Invoke-SendObserveChild -ScriptText 'Start-Sleep -Seconds 120' -TimeoutMs 1000
        $sw.Stop()
        $slow.State | Should Be 'timeout'
        $sw.ElapsedMilliseconds | Should BeLessThan 8000
        $slow.ChildId | Should BeGreaterThan 0
        # 끝난 뒤 그 PID 의 프로세스가 남아 있지 않다(PID 가 다른 프로세스에 다시 쓰였을 수 있어 시작 시각까지 맞는 것만 본다: 여기서는 간단히 존재 여부).
        $left = $null
        for ($i = 0; $i -lt 20 -and $null -eq $left; $i++) { $left = $null; $pr = Get-Process -Id $slow.ChildId -ErrorAction SilentlyContinue; if ($null -eq $pr) { $left = 'gone' } else { Start-Sleep -Milliseconds 250 } }
        $left | Should Be 'gone'
        $busy = Invoke-SendObserveChild -ScriptText 'while ($true) { [System.Threading.Thread]::Sleep(200) }' -TimeoutMs 1000
        $busy.State | Should Be 'timeout'
        (Get-Process -Id $busy.ChildId -ErrorAction SilentlyContinue) | Should BeNullOrEmpty
    }

    It 'child read cleanup: after the child has started, every way out (normal, timeout, stream or wait exception, kill exception, no exit confirmed) ends in a checked child; a child that cannot be confirmed gone is the fixed state stuck, not timeout' {
        $mk = {
            param($S)
            $std = New-Object psobject
            $std | Add-Member -MemberType NoteProperty -Name S -Value $S
            $std | Add-Member -MemberType ScriptMethod -Name ReadToEndAsync -Value { if ($this.S.StreamThrows) { throw 'stream failed' }; [System.Threading.Tasks.Task]::FromResult([string]$this.S.Out) }
            $std | Add-Member -MemberType ScriptMethod -Name Close -Value { }
            $o = New-Object psobject
            $o | Add-Member -MemberType NoteProperty -Name S -Value $S
            $o | Add-Member -MemberType NoteProperty -Name Id -Value 4242
            $o | Add-Member -MemberType NoteProperty -Name ExitCode -Value 0
            $o | Add-Member -MemberType NoteProperty -Name StandardInput -Value $std
            $o | Add-Member -MemberType NoteProperty -Name StandardOutput -Value $std
            $o | Add-Member -MemberType NoteProperty -Name StandardError -Value $std
            $o | Add-Member -MemberType ScriptProperty -Name HasExited -Value { [bool]$this.S.Exited }
            $o | Add-Member -MemberType ScriptMethod -Name Start -Value { if ($this.S.StartThrows) { throw 'start failed' }; $this.S.Started++; $this.S.Exited = [bool]$this.S.ExitsOnStart; $true }
            $o | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { param($ms) if ($this.S.WaitThrows) { throw 'wait failed' }; [bool]$this.S.Exited }
            $o | Add-Member -MemberType ScriptMethod -Name Kill -Value { $this.S.Kills++; if ($this.S.KillThrows) { throw 'kill failed' }; if (-not $this.S.KillNoEffect) { $this.S.Exited = $true } }
            $o | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.S.Disposed++ }
            $o
        }
        $cases = @(
            @{ N = 'normal'; Exits = $true; Out = 'empty'; Want = 'ok'; Kills = 0 }
            @{ N = 'timeout'; Exits = $false; Want = 'timeout'; Kills = 1 }
            @{ N = 'stream'; Exits = $false; StreamThrows = $true; Want = 'error'; Kills = 1 }
            @{ N = 'wait'; Exits = $false; WaitThrows = $true; Want = 'error'; Kills = 1 }
            @{ N = 'killthrows'; Exits = $false; KillThrows = $true; Want = 'stuck'; Kills = 1 }
            @{ N = 'noexit'; Exits = $false; KillNoEffect = $true; Want = 'stuck'; Kills = 1 }
            @{ N = 'start'; Exits = $false; StartThrows = $true; Want = 'error'; Kills = 0 }
        )
        foreach ($c in $cases) {
            $S = @{ Started = 0; Kills = 0; Disposed = 0; Exited = $false; ExitsOnStart = [bool]$c.Exits; Out = [string]$c.Out; StreamThrows = [bool]$c.StreamThrows; WaitThrows = [bool]$c.WaitThrows; KillThrows = [bool]$c.KillThrows; KillNoEffect = [bool]$c.KillNoEffect; StartThrows = [bool]$c.StartThrows }
            $np = { param($psi) & $mk $S }.GetNewClosure()
            $r = Invoke-SendObserveChild -ScriptText 'x' -TimeoutMs 50 -NewProcess $np
            ('{0}:{1}' -f $c.N, $r.State) | Should Be ('{0}:{1}' -f $c.N, $c.Want)
            ('{0}:kills={1}' -f $c.N, $S.Kills) | Should Be ('{0}:kills={1}' -f $c.N, $c.Kills)
            if ($c.Want -ceq 'ok') { $r.Value | Should Be 'empty' }
            # 시작된 자식은 stuck 이 아니면 끝난 것으로 확인됐고(잔류 0), 시작 못 했으면 정리할 것이 없다.
            if ($c.N -cne 'start' -and $c.Want -cne 'stuck') { $S.Exited | Should Be $true }
            if ($c.N -cne 'start') { $S.Disposed | Should Be 1 }
        }
        # stuck 은 고정 낱말로만 기록에 남고 판정은 바뀌지 않는다.
        (Get-SendObserveWord -Kind 'stuck') | Should Be 'stuck'
    }

    It 'child read cleanup (reinforcement of existing behavior, also passes on the code before the fix): when HasExited cannot be read, Kill is still tried once; stuck only if its end cannot be confirmed (fake process object, no real child)' {
        # 기존 동작의 보강 시험이다(수정 전 코드도 통과함, 회귀 방지 증거 아님): Windows PowerShell 5.1 은 던지는 속성(ScriptProperty 든 진짜 .NET 속성이든) 읽기를 예외 없이 값 없음으로 읽어 이전 코드도 Kill 을 한 번 시도했다. 진짜 .NET 속성이 던지는 가짜 클래스로 그 동작을 고정한다(실제 자식·카카오톡 0).
        if (-not ('K109FakeChild' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Threading.Tasks;
public class K109FakeStream {
    public string Out = "";
    public void Close() { }
    public Task<string> ReadToEndAsync() { return Task.FromResult(Out); }
}
public class K109FakeChild {
    public int Kills; public int Disposed; public int Reads;
    public bool Exited; public bool ExitsOnStart; public bool ThrowAlways; public bool ThrowOnce;
    public K109FakeStream StandardInput = new K109FakeStream();
    public K109FakeStream StandardOutput = new K109FakeStream();
    public K109FakeStream StandardError = new K109FakeStream();
    public int Id { get { return 4243; } }
    public int ExitCode { get { return 0; } }
    public bool HasExited {
        get {
            Reads++;
            if (ThrowAlways) { throw new InvalidOperationException("has failed"); }
            if (ThrowOnce && Reads == 1) { throw new InvalidOperationException("has failed once"); }
            return Exited;
        }
    }
    public bool Start() { Exited = ExitsOnStart; return true; }
    public bool WaitForExit(int ms) { return Exited; }
    public void Kill() { Kills++; Exited = true; }
    public void Dispose() { Disposed++; }
}
'@
        }
        $cases = @(
            @{ N = 'always-throws'; Exits = $false; Always = $true; Want = 'stuck'; Kills = 1 }
            @{ N = 'first-throws-timeout'; Exits = $false; Once = $true; Want = 'timeout'; Kills = 1 }
            @{ N = 'first-throws-normal'; Exits = $true; Once = $true; Out = 'empty'; Want = 'ok'; Kills = 1 }
        )
        foreach ($c in $cases) {
            $f = New-Object K109FakeChild
            $f.ExitsOnStart = [bool]$c.Exits; $f.ThrowAlways = [bool]$c.Always; $f.ThrowOnce = [bool]$c.Once
            $f.StandardOutput.Out = [string]$c.Out
            $np = { param($psi) $f }.GetNewClosure()
            $r = Invoke-SendObserveChild -ScriptText 'x' -TimeoutMs 50 -NewProcess $np
            ('{0}:{1}' -f $c.N, $r.State) | Should Be ('{0}:{1}' -f $c.N, $c.Want)
            ('{0}:kills={1}' -f $c.N, $f.Kills) | Should Be ('{0}:kills={1}' -f $c.N, $c.Kills)
            $f.Disposed | Should Be 1
            if ($c.Want -ceq 'stuck') { $r.Value | Should BeNullOrEmpty }
        }
    }

    It 'child read: the real observe reader gives one fixed word (no window -> unknown, no UI contact), never any read text; the limit is much shorter than the key deadline' {
        (Read-InputBoxObserved -Hwnd 0 -TimeoutMs 20000) | Should Be 'unknown'
        $script:SendObserveMs | Should BeLessThan 5000
        $script:SendObserveMs | Should BeGreaterThan 0
        (Get-DefaultSendProvider).ContainsKey('ReadInputObserve') | Should Be $true
        $src = (Get-Content -LiteralPath (Join-Path $kitRoot 'src\lib\Send.ps1') -Raw -Encoding UTF8)
        $src -match 'AttachThreadInput' | Should Be $false
    }

    It 'real provider: still waits before restoring when Enter fails after Ctrl+V went out, and says keys were sent' {
        $script:ev = New-Object System.Collections.ArrayList
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) [void]$script:ev.Add('set:' + $Text); try { & $Action } finally { [void]$script:ev.Add('restore') } }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys); if ($Keys -eq 'Enter') { throw 'enter refused' } }
        function Start-Sleep { param([int]$Milliseconds) [void]$script:ev.Add('sleep:' + $Milliseconds) }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = (New-FakeKeyTimer) }
        { & $p.PasteEnter 20 'hello' '테스트방' $progress } | Should Throw 'enter refused'
        ($script:ev -join ',') | Should Be 'set:hello,key:Ctrl+V,key:Enter,sleep:800,restore'
        $progress.KeysSent | Should Be $true
    }

    It 'real provider: when Ctrl+V itself is refused, no key went out, so the progress flag stays off (a failure, not unknown) and the clipboard is restored without waiting' {
        $script:ev = New-Object System.Collections.ArrayList
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) [void]$script:ev.Add('set:' + $Text); try { & $Action } finally { [void]$script:ev.Add('restore') } }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys); throw 'guard refused' }
        function Start-Sleep { param([int]$Milliseconds) [void]$script:ev.Add('sleep:' + $Milliseconds) }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = (New-FakeKeyTimer) }
        { & $p.PasteEnter 20 'hello' '테스트방' $progress } | Should Throw 'guard refused'
        ($script:ev -join ',') | Should Be 'set:hello,key:Ctrl+V,restore'
        $progress.KeysSent | Should Be $false
    }

    It 'real provider: says the paste step never started when the clipboard refuses before the action (so certainly no key), and says it started once the action runs' {
        $script:ev = New-Object System.Collections.ArrayList
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) throw 'clipboard holds an image' }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys) }
        function Start-Sleep { param([int]$Milliseconds) }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = (New-FakeKeyTimer) }
        { & $p.PasteEnter 20 'hello' '테스트방' $progress } | Should Throw 'clipboard holds an image'
        $progress.ContainsKey('ActionStarted') | Should Be $true
        ($progress.ActionStarted -is [bool] -and $progress.ActionStarted -eq $false) | Should Be $true
        $script:ev.Count | Should Be 0

        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) & $Action }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) throw 'guard refused or only part of the keys went in' }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = (New-FakeKeyTimer) }
        { & $p.PasteEnter 20 'hello' '테스트방' $progress } | Should Throw 'guard refused or only part'
        ($progress.ActionStarted -is [bool] -and $progress.ActionStarted -eq $true) | Should Be $true
    }
}

# 키는 지문·시각을 적은 뒤 25초 안에만 나간다. 늦은 키 뒤에 기록까지 실패하면 같은 분에 같은 글이 다시 허용될 수 있었기 때문이다.
# 시간은 PC 시계가 아니라 경과 시간 타이머로 잰다(가짜 타이머 New-FakeKeyTimer 는 파일 위쪽).
Describe 'Send: 키는 기록 뒤 25초 안에만 나간다 (늦은 키로 생기는 같은 분 중복 방지)' {
    It 'real provider: refuses Ctrl+V once more than 25 seconds have passed, sends no key, and says the paste step never started' {
        $script:ev = New-Object System.Collections.ArrayList
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) try { & $Action } finally { [void]$script:ev.Add('restore') } }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys) }
        function Start-Sleep { param([int]$Milliseconds) [void]$script:ev.Add('sleep:' + $Milliseconds) }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = (New-FakeKeyTimer 25.001) }
        $e = Get-ThrownError { & $p.PasteEnter 20 'hello' '테스트방' $progress }
        $e.ExitCode | Should Be 2
        $e.Message | Should Be (Get-Msg -Key 'send.keyTooLate')
        ($script:ev -join ',') | Should Be 'restore'
        $progress.KeysSent | Should Be $false
        ($progress.ActionStarted -is [bool] -and $progress.ActionStarted -eq $false) | Should Be $true
    }

    It 'real provider: exactly 25 seconds is still allowed for both keys' {
        $script:ev = New-Object System.Collections.ArrayList
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) & $Action }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys) }
        function Start-Sleep { param([int]$Milliseconds) }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = (New-FakeKeyTimer 25) }
        & $p.PasteEnter 20 'hello' '테스트방' $progress
        ($script:ev -join ',') | Should Be 'key:Ctrl+V,key:Enter'
    }

    It 'real provider: when the limit passes between Ctrl+V and Enter, Enter is not pressed, it still waits before restoring, and it warns that text may be left in the input box' {
        Clear-KitWarnings
        $script:ev = New-Object System.Collections.ArrayList
        $script:timer = New-FakeKeyTimer 1
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) try { & $Action } finally { [void]$script:ev.Add('restore') } }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys); if ($Keys -eq 'Ctrl+V') { $script:timer.Elapsed = [timespan]::FromSeconds(26) } }
        function Start-Sleep { param([int]$Milliseconds) [void]$script:ev.Add('sleep:' + $Milliseconds) }
        $p = Get-DefaultSendProvider
        $progress = @{ KeysSent = $false; KeyTimer = $script:timer }
        $e = Get-ThrownError { & $p.PasteEnter 20 'hello' '테스트방' $progress }
        $e.Message | Should Be (Get-Msg -Key 'send.enterTooLate')
        ($script:ev -join ',') | Should Be 'key:Ctrl+V,sleep:800,restore'
        $progress.KeysSent | Should Be $true
        @(Get-KitWarnings) -ccontains (Get-Msg -Key 'send.enterTooLate') | Should Be $true
        Clear-KitWarnings
    }

    It 'real provider: refuses to send any key when the timer is missing or unreadable (fails closed)' {
        $script:ev = New-Object System.Collections.ArrayList
        function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) & $Action }
        function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys) }
        function Start-Sleep { param([int]$Milliseconds) }
        $p = Get-DefaultSendProvider
        foreach ($bad in @($null, [pscustomobject]@{ Elapsed = '00:00:01' }, [pscustomobject]@{ Elapsed = 1 }, (New-FakeKeyTimer -1), [pscustomobject]@{ Other = 1 }, 'timer')) {
            $progress = @{ KeysSent = $false; KeyTimer = $bad }
            (Get-ThrownError { & $p.PasteEnter 20 'hello' '테스트방' $progress }).ExitCode | Should Be 2
        }
        $progress = @{ KeysSent = $false }
        (Get-ThrownError { & $p.PasteEnter 20 'hello' '테스트방' $progress }).ExitCode | Should Be 2
        $script:ev.Count | Should Be 0
    }

    It 'real provider: a delay inside the key function itself (bringing the window to the front) is also caught, before Ctrl+V and before Enter' {
        foreach ($slowKey in @('Ctrl+V', 'Enter')) {
            Clear-KitWarnings
            $script:ev = New-Object System.Collections.ArrayList
            $script:timer = New-FakeKeyTimer 1
            $script:slow = $slowKey
            function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) & $Action }
            # 진짜 Send-KeyCombo 처럼: 창을 올리는 동안 시간이 흐르고, 그 뒤 마지막 확인을 부르고, 그 다음에야 키를 보낸다.
            function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle, [scriptblock]$FinalCheck) if ($Keys -eq $script:slow) { $script:timer.Elapsed = [timespan]::FromSeconds(26) }; if ($null -ne $FinalCheck) { & $FinalCheck }; [void]$script:ev.Add('key:' + $Keys) }
            function Start-Sleep { param([int]$Milliseconds) }
            $p = Get-DefaultSendProvider
            $progress = @{ KeysSent = $false; KeyTimer = $script:timer }
            $e = Get-ThrownError { & $p.PasteEnter 20 'hello' '테스트방' $progress }
            if ($slowKey -eq 'Ctrl+V') {
                $e.Message | Should Be (Get-Msg -Key 'send.keyTooLate')
                $script:ev.Count | Should Be 0
                $progress.KeysSent | Should Be $false
                ($progress.ActionStarted -is [bool] -and $progress.ActionStarted -eq $false) | Should Be $true
            }
            else {
                $e.Message | Should Be (Get-Msg -Key 'send.enterTooLate')
                ($script:ev -join ',') | Should Be 'key:Ctrl+V'
                $progress.KeysSent | Should Be $true
                @(Get-KitWarnings) -ccontains (Get-Msg -Key 'send.enterTooLate') | Should Be $true
            }
        }
        Clear-KitWarnings
    }

    It 'turns the timer on before reading the time that gets recorded' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $script:seq = New-Object System.Collections.ArrayList
            $script:clock = $f.Now
            $f.Provider.Now = { [void]$script:seq.Add('now'); $script:clock }
            $f.Provider.NewKeyTimer = { [void]$script:seq.Add('timer'); New-FakeKeyTimer 0 }
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '순서' -Yes -Provider $f.Provider)
            # 순서: 시도 시작 시각 -> 타이머 켜기 -> 기록할 시각 -> 키 뒤 시각
            ($script:seq -join ',') | Should Be 'now,timer,now,now'
        }
    }

    It 'the real stopwatch is already running while the recorded time is read (time spent there counts against the limit)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $script:nowCalls = 0
            $script:clock = $f.Now
            # 두 번째로 읽는 시각이 기록할 시각이다. 여기서 400ms 를 쓰면, 타이머가 먼저 켜졌을 때만 잰 시간이 400ms 이상이다.
            $f.Provider.Now = { $script:nowCalls++; if ($script:nowCalls -eq 2) { [System.Threading.Thread]::Sleep(400) }; $script:clock }
            $script:elapsedAtPaste = $null
            $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) $script:elapsedAtPaste = $progress.KeyTimer.Elapsed.TotalMilliseconds; $progress.ActionStarted = $true; $progress.KeysSent = $true }
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '실제타이머' -Yes -Provider $f.Provider)
            ($script:elapsedAtPaste -ge 390) | Should Be $true
        }
    }

    It 'starts a running stopwatch before the same-text record is written and hands it to the paste step' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $script:seenTimer = $null
            $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) $script:seenTimer = $progress.KeyTimer; $progress.ActionStarted = $true; $progress.KeysSent = $true }
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '타이머' -Yes -Provider $f.Provider)
            ($script:seenTimer -is [System.Diagnostics.Stopwatch]) | Should Be $true
            $script:seenTimer.IsRunning | Should Be $true

            $f2 = New-FakeSendProvider
            $f2.Verify = $true
            $f2.Now = $f.Now.AddMinutes(5)
            $script:keyAtTimerStart = 'not called'
            $script:statePath = Get-StateFilePath
            $f2.Provider.NewKeyTimer = { $script:keyAtTimerStart = @((([System.IO.File]::ReadAllText($script:statePath)) | ConvertFrom-Json).attempts | Where-Object { $_.id -eq 'timer-0002' }).key; New-FakeKeyTimer 0 }
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '타이머둘' -Yes -AttemptId 'timer-0002' -Provider $f2.Provider)
            $script:keyAtTimerStart | Should BeNullOrEmpty
        }
    }

    It 'a send that is too late before Ctrl+V fails with no key, closes the window, and does not block the same text' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $script:ev = New-Object System.Collections.ArrayList
            function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) & $Action }
            function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys) }
            function Start-Sleep { param([int]$Milliseconds) }
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Now = $repeatBase
            $f.Provider.PasteEnter = (Get-DefaultSendProvider).PasteEnter
            $f.Provider.NewKeyTimer = { New-FakeKeyTimer 40 }
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '늦은시작' -Yes -Provider $f.Provider }
            $e.Message | Should Be (Get-Msg -Key 'send.keyTooLate')
            $script:ev.Count | Should Be 0
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -eq 'Verify' }).Count | Should Be 0
            (Invoke-SendAt 5 '늦은시작').Result.Status | Should Be 'confirmed'
        }
    }

    It 'a send that becomes too late between Ctrl+V and Enter is unknown, never presses Enter, and keeps blocking the same text' {
        Use-TempHome {
            Clear-KitWarnings
            Set-TestRooms @((New-TestRoom '테스트방'))
            $script:ev = New-Object System.Collections.ArrayList
            $script:timer = New-FakeKeyTimer 1
            function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) & $Action }
            function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys); $script:timer.Elapsed = [timespan]::FromSeconds(40) }
            function Start-Sleep { param([int]$Milliseconds) }
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Now = $repeatBase
            $f.Provider.PasteEnter = (Get-DefaultSendProvider).PasteEnter
            $f.Provider.NewKeyTimer = { $script:timer }
            $res = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '늦은엔터' -Yes -Provider $f.Provider
            $res.Status | Should Be 'unknown'
            ($script:ev -join ',') | Should Be 'key:Ctrl+V'
            @($f.Calls | Where-Object { $_ -eq 'Verify' }).Count | Should Be 0
            Assert-RefusedAsRepeat (Invoke-SendAt 30 '늦은엔터').Error
            Clear-KitWarnings
        }
    }

    It 'the double failure can no longer happen: a 40 second delay plus an unwritable later record sends no key, even if the PC clock went backwards meanwhile' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $script:ev = New-Object System.Collections.ArrayList
            $script:timer = New-FakeKeyTimer 0
            $script:tmpPath = (Get-StateFilePath) + '.tmp'
            # 클립보드 준비가 40초 걸리고, 그 사이에 기록 파일을 더는 쓸 수 없게 된다.
            function Use-TextClipboard { param([string]$Text, [scriptblock]$Action) $script:timer.Elapsed = [timespan]::FromSeconds(40); New-Item -ItemType Directory -Path $script:tmpPath | Out-Null; & $Action }
            function Send-KeyCombo { param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle) [void]$script:ev.Add('key:' + $Keys) }
            function Start-Sleep { param([int]$Milliseconds) }
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Now = $repeatBase
            $f.Provider.FocusInput = { param($hwnd, $title) $f.Now = $f.Now.AddHours(-1) }.GetNewClosure()
            $f.Provider.PasteEnter = (Get-DefaultSendProvider).PasteEnter
            $f.Provider.NewKeyTimer = { $script:timer }
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '두실패' -Yes -Provider $f.Provider }
            $e.Message | Should Be (Get-Msg -Key 'send.keyTooLate')
            $script:ev.Count | Should Be 0
            Remove-Item -LiteralPath $script:tmpPath -Force
            # 키가 없었어도 차단을 푸는 기록까지 실패하면, 안전 쪽으로 같은 글 차단은 남는다.
            Assert-RefusedAsRepeat (Invoke-SendAt 30 '두실패').Error
        }
    }
}

Describe 'Send: 기록에 본문이 남지 않는다' {
    It 'neither the log nor the record file contains the text of the message' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'ZZZ-BODY-7731 a' -Yes -Provider $f.Provider)
            $f2 = New-FakeSendProvider
            $f2.Now = $f.Now.AddSeconds(10)
            $f2.PasteThrows = $true
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'ZZZ-BODY-7731 b' -Yes -Provider $f2.Provider)
            $f3 = New-FakeSendProvider
            $f3.Now = $f.Now.AddSeconds(20)
            $f3.OpenThrows = 'stopped ZZZ-BODY-7731'
            [void](Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'ZZZ-BODY-7731 c' -Yes -Provider $f3.Provider })
            $dir = (Get-KitPaths).DataDir
            $texts = @(Get-ChildItem -LiteralPath $dir -Recurse -File | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName, (New-Object System.Text.UTF8Encoding($false))) })
            $texts.Count | Should BeGreaterThan 1
            foreach ($t in $texts) { $t | Should Not Match 'ZZZ-BODY-7731' }
            @(Get-ChildItem -LiteralPath (Get-KitPaths).LogsDir -File).Count | Should BeGreaterThan 0
        }
    }
}

Describe 'Send: 소스 규칙 (키·클릭·창 닫기)' {
    BeforeAll { $script:sendText = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'Send.ps1')) }

    It 'sends only Ctrl+V and Enter, and never Esc, Alt, Delete, Ctrl+A or any other key' {
        $keys = @([regex]::Matches($script:sendText, "-Keys\s+'([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        ($keys -join ',') | Should Be 'Ctrl+V,Enter'
        $script:sendText | Should Not Match '(?i)Esc|Alt\+|Delete|Ctrl\+A|VK_|0x1B'
    }

    It 'does not click anywhere yet (the input box position has not been measured)' {
        $script:sendText | Should Not Match 'Invoke-RelClick|ClickAt|SendInput|mouse_event'
    }

    It 'does not use .GetNewClosure() (a closed block cannot see script-scope functions in a real run; found in S5)' {
        $script:sendText | Should Not Match 'GetNewClosure'
    }

    It 'has no parameter that takes the message body into the log (the log call has no text)' {
        $script:sendText | Should Not Match 'Write-KitLog[^\r\n]*\$Text'
    }
}


Describe 'Send: 입력란이 비었다는 확인 (4번 시험: 닫았다 열어도 초안이 남는다)' {
    It 'an AI caller is refused (exit 6, no input, nothing recorded) in a room the person has not marked as draft-free' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom 'AI방' -AiSend $true -NoDraft $false))
            $f = New-FakeSendProvider
            $e = Get-ThrownError { Send-KakaoMessage -Room 'AI방' -Text 'hi' -Yes -Caller 'ai' -AttemptId 'ai-0100' -Provider $f.Provider }
            $e.GetType().Name | Should Be 'KakaoKitException'
            $e.ExitCode | Should Be 6
            (Get-SendInputCalls $f).Count | Should Be 0
            (Test-Path -LiteralPath (Get-StateFilePath)) | Should Be $false
        }
    }

    It 'the dry run of an AI caller is refused too, so a preview never promises what a real send would refuse' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom 'AI방' -AiSend $true -NoDraft $false))
            $f = New-FakeSendProvider
            (Get-ThrownError { Send-KakaoMessage -Room 'AI방' -Text 'hi' -DryRun -Caller 'ai' -AttemptId 'ai-0101' -Provider $f.Provider }).ExitCode | Should Be 6
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'an AI caller sends in a draft-free room and nobody is asked' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom 'AI방' -AiSend $true -NoDraft $true))
            $f = New-FakeSendProvider
            (Send-KakaoMessage -Room 'AI방' -Text 'hi' -Yes -Caller 'ai' -AttemptId 'ai-0102' -Provider $f.Provider).Sent | Should Be $true
            @($f.Calls | Where-Object { $_ -like 'Confirm:*' }).Count | Should Be 0
        }
    }

    It 'only a real JSON true counts as draft-free ("true", 1 and missing do not)' {
        Use-TempHome {
            foreach ($bad in '"true"', '1', '[true]', 'null') {
                $raw = '{"version":1,"rooms":[{"name":"AI방","type":"open","verified":true,"canRead":true,"canSend":true,"selfOnly":true,"aiRead":false,"aiSend":true,"noDraft":' + $bad + '}]}'
                $p = Get-KitPaths
                New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
                [System.IO.File]::WriteAllText($p.ConfigFile, $raw, (New-Object System.Text.UTF8Encoding($false)))
                $f = New-FakeSendProvider
                (Get-ThrownError { Send-KakaoMessage -Room 'AI방' -Text 'hi' -Yes -Caller 'ai' -AttemptId 'ai-0103' -Provider $f.Provider }).ExitCode | Should Be 6
                (Get-SendInputCalls $f).Count | Should Be 0
            }
            # 항목이 아예 없는(예전에 만든) 방도 막힌다.
            $raw = '{"version":1,"rooms":[{"name":"AI방","type":"open","verified":true,"canRead":true,"canSend":true,"selfOnly":true,"aiRead":false,"aiSend":true}]}'
            [System.IO.File]::WriteAllText((Get-KitPaths).ConfigFile, $raw, (New-Object System.Text.UTF8Encoding($false)))
            $f = New-FakeSendProvider
            (Get-ThrownError { Send-KakaoMessage -Room 'AI방' -Text 'hi' -Yes -Caller 'ai' -AttemptId 'ai-0104' -Provider $f.Provider }).ExitCode | Should Be 6
        }
    }

    It 'a person is asked after the room is opened and before the input box is touched; "yes" goes on to send' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' -NoDraft $false))
            $f = New-FakeSendProvider
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider).Sent | Should Be $true
            $order = @($f.Calls | Where-Object { $_ -like 'Open:*' -or $_ -like 'Confirm:*' -or $_ -eq 'WaitIdle' -or $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' })
            ($order -join '|') | Should Be 'Open:테스트방:human|Confirm:테스트방|WaitIdle|Focus:20:테스트방|PasteEnter:20:테스트방'
        }
    }

    It 'anything but a real true answer stops with exit 2: no focus, no keys, and the window the kit opened is closed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' -NoDraft $false))
            $minutes = 0
            foreach ($answer in $false, $null, 'y', 'true', 1, @($true, $true)) {
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddMinutes($minutes); $minutes += 5
                $f.EmptyAnswer = $answer
                $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
                $e.GetType().Name | Should Be 'KakaoKitException'
                $e.ExitCode | Should Be 2
                @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' }).Count | Should Be 0
                @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            }
        }
    }

    It 'a question that fails (no keyboard, error) stops before any key, and the person is not treated as having said yes' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' -NoDraft $false))
            $f = New-FakeSendProvider
            $f.EmptyThrows = $true
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }) | Should Not BeNullOrEmpty
            @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' }).Count | Should Be 0
        }
    }

    It 'a window that was already open is still refused before anybody is asked' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' -NoDraft $false))
            $f = New-FakeSendProvider
            $f.OpenedByKit = $false
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'Confirm:*' }).Count | Should Be 0
        }
    }

    It 'the real provider asks a person, with a keyboard, and takes only y or Y as yes' {
        $p = Get-DefaultSendProvider
        $p.ContainsKey('ConfirmInputEmpty') | Should Be $true
        $p.ContainsKey('WaitIdle') | Should Be $true
        $p.ContainsKey('NoDraftRoom') | Should Be $false
    }

    It 'the real question takes only the exact y or Y: an invisible character makes it no' {
        function Test-InputRedirected { return $false }
        $ask = (Get-DefaultSendProvider).ConfirmInputEmpty
        foreach ($case in @(@('y', $true), @('Y', $true), @('n', $false), @('', $false), @(' y', $false))) {
            $script:answer = $case[0]
            function Read-Host { param($Prompt) $script:answer }
            (& $ask '테스트방') | Should Be $case[1]
        }
        foreach ($answer in @(Get-HiddenCharAnswers 'y') + @(Get-HiddenCharAnswers 'Y')) {
            $script:answer = $answer
            function Read-Host { param($Prompt) $script:answer }
            (& $ask '테스트방') | Should Be $false
        }
    }
}

Describe 'Send: 입력란을 읽어서 초안이 보이면 멈춘다 (UI 자동화, 읽기만)' {
    It 'stops with exit 2 when the box holds a draft: nobody is asked, no focus, no keys, the window the kit opened is closed (person and AI alike)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false), (New-TestRoom 'AI방' -AiSend $true -NoDraft $true))
            $minutes = 0
            $script:caseNo = 0
            foreach ($case in @(@('human', '사람방'), @('ai', 'AI방'))) {
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddMinutes($minutes); $minutes += 5
                $f.InputState = 'draft'
                $e = Get-ThrownError { Send-KakaoMessage -Caller $case[0] -Room $case[1] -Text 'hi' -Yes -AttemptId ('draft-' + $case[0]) -Provider $f.Provider }
                $e.GetType().Name | Should Be 'KakaoKitException'
                $e.ExitCode | Should Be 2
                @($f.Calls | Where-Object { $_ -like 'Confirm:*' -or $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' }).Count | Should Be 0
                @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            }
        }
    }

    It 'goes on when the box reads empty or cannot be read: a person is still asked, an AI still needs the draft-free mark' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false), (New-TestRoom 'AI방' -AiSend $true -NoDraft $true), (New-TestRoom '표시없음' -AiSend $true -NoDraft $false))
            $minutes = 0
            foreach ($state in 'empty', 'unknown') {
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddMinutes($minutes); $minutes += 5
                $f.InputState = $state
                (Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f.Provider).Sent | Should Be $true
                @($f.Calls | Where-Object { $_ -like 'Confirm:*' }).Count | Should Be 1
                $f2 = New-FakeSendProvider
                $f2.Now = $f.Now.AddMinutes(2)
                $f2.InputState = $state
                ($r2 = Send-KakaoMessage -Caller 'ai' -Room 'AI방' -Text 'hi' -Yes -AttemptId ('ok-' + $state) -Provider $f2.Provider).Sent | Should Be $true
                Clear-SendUnresolvedAfterOutput -Mark $r2.UnresolvedMark -AttemptId $r2.AttemptId
                $f3 = New-FakeSendProvider
                $f3.InputState = $state
                (Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room '표시없음' -Text 'hi' -Yes -AttemptId ('no-' + $state) -Provider $f3.Provider }).ExitCode | Should Be 6
                (Get-SendInputCalls $f3).Count | Should Be 0
            }
        }
    }

    It 'a failing or odd read is the same as unknown: it never stops a send by itself and never lets a draft-free check be skipped' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false))
            $f = New-FakeSendProvider
            $f.InputThrows = $true
            (Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f.Provider).Sent | Should Be $true
            @($f.Calls | Where-Object { $_ -like 'Confirm:*' }).Count | Should Be 1
            $f2 = New-FakeSendProvider
            $f2.Now = $f.Now.AddMinutes(5)
            $f2.InputState = $true
            (Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f2.Provider).Sent | Should Be $true
            @($f2.Calls | Where-Object { $_ -like 'Confirm:*' }).Count | Should Be 1
        }
    }

    It 'a draft is never missed because of stray output: if any returned value says draft, it stops' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false))
            $minutes = 0
            foreach ($odd in @(@('noise', 'draft'), @('draft', 'empty'), @('empty', 'draft', 'unknown'), @(1, 'draft'))) {
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddMinutes($minutes); $minutes += 5
                $f.InputState = $odd
                (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 2
                @($f.Calls | Where-Object { $_ -like 'Confirm:*' -or $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' }).Count | Should Be 0
            }
        }
    }

    It 'reads the box after the room is opened and before anybody is asked or any key is sent' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false))
            $f = New-FakeSendProvider
            $f.InputState = 'empty'
            (Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f.Provider).Sent | Should Be $true
            $order = @($f.Calls | Where-Object { $_ -like 'Open:*' -or $_ -eq 'ReadInput' -or $_ -like 'Confirm:*' -or $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' })
            ($order -join '|') | Should Be 'Open:사람방:human|ReadInput|Confirm:사람방|Focus:20:사람방|ReadInput|PasteEnter:20:사람방'
        }
    }

    It 'a window that was already open is still refused before the box is read' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false))
            $f = New-FakeSendProvider
            $f.OpenedByKit = $false
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 2
            @($f.Calls | Where-Object { $_ -eq 'ReadInput' }).Count | Should Be 0
        }
    }

    It 'the real provider reads the box through the read-only helper' {
        $p = Get-DefaultSendProvider
        $p.ContainsKey('ReadInputState') | Should Be $true
        ($p.ReadInputState.ToString()).Contains('Get-KakaoInputState') | Should Be $true
    }
}

# ③: 클릭 없는 입력란 포커스 확인(Confirm-InputFocus)과 Ready 조건. 가짜 부품만 쓰고 카카오톡은 건드리지 않는다.
function New-FakeFocusProvider {
    $stopErr = New-KitError -Key 'guard.notForeground' -ExitCode 2
    $s = @{ Calls = (New-Object System.Collections.ArrayList); Ms = 0; Front = $true; WaitThrows = $false; RaiseThrows = $false; IdleThrows = $false; FocusOnPoll = 1; HasFocusThrows = $false; FocusValue = $true; Polls = 0 }
    $s.Provider = @{
        Raise          = { param($hwnd, $title) [void]$s.Calls.Add('Raise'); if ($s.RaiseThrows) { throw $stopErr }; $s.Front }.GetNewClosure()
        WaitForeground = { param($hwnd) [void]$s.Calls.Add('Wait'); if ($s.WaitThrows) { throw $stopErr } }.GetNewClosure()
        WaitIdle       = { [void]$s.Calls.Add('Idle'); if ($s.IdleThrows) { throw $stopErr } }.GetNewClosure()
        HasFocus       = { param($hwnd)
            [void]$s.Calls.Add('HasFocus'); $s.Polls++
            if ($s.HasFocusThrows) { throw 'uia broke' }
            if ($s.FocusOnPoll -gt 0 -and $s.Polls -ge $s.FocusOnPoll) { return $s.FocusValue }
            return $false }.GetNewClosure()
        NowMs          = { $s.Ms }.GetNewClosure()
        Sleep          = { param($ms) $s.Ms += $ms }.GetNewClosure()
    }
    return $s
}

Describe 'Send: Confirm-InputFocus (③-a, 클릭 없이 창을 올리고 입력란 포커스를 읽어 확인)' {
    It 'passes when the window is in front and the input box already has keyboard focus (no waiting for a person)' {
        $f = New-FakeFocusProvider
        (Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider) | Should Be $true
        ($f.Calls -join ',') | Should Be 'Raise,HasFocus'
    }

    It 'falls back to waiting for the window only when raising did not bring it to the front' {
        $f = New-FakeFocusProvider
        $f.Front = $false
        (Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider) | Should Be $true
        # 사람이 창을 눌러 준 직후에는 손을 뗄 때까지 기다려 사람 손 감지 기준을 다시 잡은 뒤 포커스를 읽는다(방 열기·내보내기와 같은 순서).
        ($f.Calls -join ',') | Should Be 'Raise,Wait,Idle,HasFocus'
    }

    It 'does not wait for hands when the window was already in front (no click from a person to account for)' {
        $f = New-FakeFocusProvider
        [void](Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider)
        @($f.Calls | Where-Object { $_ -eq 'Idle' }).Count | Should Be 0
    }

    It 'stops (exit 2) when hands do not come off the keyboard after the click, and never reads the box' {
        $f = New-FakeFocusProvider
        $f.Front = $false
        $f.IdleThrows = $true
        (Get-ThrownError { Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
        @($f.Calls | Where-Object { $_ -eq 'HasFocus' }).Count | Should Be 0
    }

    It 'stops (exit 2) rather than skip the hands-off wait when the provider has no WaitIdle' {
        $f = New-FakeFocusProvider
        $f.Front = $false
        $f.Provider.Remove('WaitIdle')
        (Get-ThrownError { Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
        @($f.Calls | Where-Object { $_ -eq 'HasFocus' }).Count | Should Be 0
    }

    It 'the real focus provider can wait for hands off (WaitIdle is wired in)' {
        (Get-DefaultFocusProvider).ContainsKey('WaitIdle') | Should Be $true
    }

    It 'stops (exit 2) when the window never comes to the front, and never reads the box' {
        $f = New-FakeFocusProvider
        $f.Front = $false
        $f.WaitThrows = $true
        (Get-ThrownError { Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
        @($f.Calls | Where-Object { $_ -eq 'HasFocus' }).Count | Should Be 0
    }

    It 'lets an error from raising pass through unchanged' {
        $f = New-FakeFocusProvider
        $f.RaiseThrows = $true
        (Get-ThrownError { Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
        @($f.Calls | Where-Object { $_ -eq 'HasFocus' }).Count | Should Be 0
    }

    It 'waits a short while for the focus to arrive (focus on the 5th look is still fine)' {
        $f = New-FakeFocusProvider
        $f.FocusOnPoll = 5
        (Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider) | Should Be $true
        $f.Polls | Should Be 5
    }

    It 'stops with exit 2 and a clear message when the box never gets focus, after a bounded number of looks' {
        $f = New-FakeFocusProvider
        $f.FocusOnPoll = 0
        $e = Get-ThrownError { Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        $e.Message | Should Match '포커스'
        $e.Message | Should Match '입력하지 않았습니다'
        ($f.Polls -ge 2) | Should Be $true
        ($f.Polls -le 40) | Should Be $true
        ($f.Ms -le 3000) | Should Be $true
    }

    It 'treats a failing read as "no focus" (stops with exit 2, never crashes in another way)' {
        $f = New-FakeFocusProvider
        $f.HasFocusThrows = $true
        (Get-ThrownError { Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
    }

    It 'counts only a real boolean true as focus (a text "true", 1 or stray output does not pass)' {
        foreach ($junk in 'true', 1, 'yes', @('noise', $true)) {
            $f = New-FakeFocusProvider
            $f.FocusValue = $junk
            (Get-ThrownError { Confirm-InputFocus -Hwnd 100 -Title '방' -Provider $f.Provider }).ExitCode | Should Be 2
        }
    }

    It 'the real provider uses it (no longer the always-stop stub) and the code never moves focus itself, clicks or sends keys' {
        $p = Get-DefaultSendProvider
        ($p.FocusInput.ToString()).Contains('Confirm-InputFocus') | Should Be $true
        $text = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\Send.ps1'))
        $start = $text.IndexOf('function Confirm-InputFocus')
        $start | Should BeGreaterThan -1
        $body = $text.Substring($start)
        $end = $body.IndexOf("`nfunction ", 10)
        if ($end -gt 0) { $body = $body.Substring(0, $end) }
        $code = (($body -split "`r?`n") | Where-Object { $_.TrimStart() -notmatch '^#' }) -join "`n"
        foreach ($bad in 'SetFocus', 'Send-KeyCombo', 'Invoke-RelClick', 'SendKeys', 'mouse_event') {
            $code.IndexOf($bad, [System.StringComparison]::OrdinalIgnoreCase) | Should Be -1
        }
    }
}

Describe 'Send: Ready 조건 함수 (③-b, 2026-12-15 사용자 승인으로 둘 다 참)' {
    It 'lists nothing missing after the approval, and the product Ready is true' {
        $unmet = @(Get-SendUnmetReadyConditions)
        # Z3(2026-11-20): 보낸 글 확인 장치 연결. K-071(2026-12-15): 사용자 승인. 둘 다 채워져 목록이 비고 Ready 가 참이다.
        ($unmet -contains 'VerifySent') | Should Be $false
        ($unmet -contains 'Approval') | Should Be $false
        $unmet.Count | Should Be 0
        $p = Get-DefaultSendProvider
        [bool](& $p.Ready) | Should Be $true
    }

    It 'stays locked when only one of the two conditions is met, and opens only when both are' {
        $oldV = $script:SendVerifySentImplemented
        $oldA = $script:SendReadyApproved
        try {
            $p = Get-DefaultSendProvider
            $script:SendVerifySentImplemented = $true; $script:SendReadyApproved = $false
            [bool](& $p.Ready) | Should Be $false
            $script:SendVerifySentImplemented = $false; $script:SendReadyApproved = $true
            [bool](& $p.Ready) | Should Be $false
            $script:SendVerifySentImplemented = $true; $script:SendReadyApproved = $true
            [bool](& $p.Ready) | Should Be $true
            @(Get-SendUnmetReadyConditions).Count | Should Be 0
        }
        finally { $script:SendVerifySentImplemented = $oldV; $script:SendReadyApproved = $oldA }
    }

    It 'only the exact boolean true opens it (text "true" or 1 does not)' {
        $oldV = $script:SendVerifySentImplemented
        $oldA = $script:SendReadyApproved
        try {
            $p = Get-DefaultSendProvider
            $script:SendVerifySentImplemented = 'true'; $script:SendReadyApproved = 1
            [bool](& $p.Ready) | Should Be $false
        }
        finally { $script:SendVerifySentImplemented = $oldV; $script:SendReadyApproved = $oldA }
    }

    It 'both switches ship as true in the source (verification wired in Z3, approval given by the user on 2026-12-15)' {
        $text = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\Send.ps1'))
        $text | Should Match '\$script:SendVerifySentImplemented\s*=\s*\$true'
        $text | Should Match '\$script:SendReadyApproved\s*=\s*\$true'
    }
}

# K-071(2026-12-15): 사용자 승인으로 SendReadyApproved 가 참이 되었다. 승인은 Ready 만 열 뿐이고 다른 가드를 대신하지 않는다.
# 아래 시험은 제품의 진짜 Ready 값(Get-DefaultSendProvider).Ready 를 가짜 제공자에 끼워 넣고, 가드마다 입력 0 으로 멈추는지 확인한다. 실제 카카오톡·실제 제공자의 입력 함수는 부르지 않는다.
function New-UnlockedSendProvider {
    $f = New-FakeSendProvider
    $f.Verify = $true
    $f.Provider.Ready = (Get-DefaultSendProvider).Ready
    return $f
}
# 키(붙여넣기·Enter)와 포커스 입력은 하나도 나가지 않았다(방 열기와 닫기는 제외).
function Assert-NoKeysOrFocus($f) { @($f.Calls | Where-Object { $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' }).Count | Should Be 0 }

Describe 'Send: 잠금 해제 뒤에도 각 가드가 그대로 막는다 (K-071, 제품 Ready 값 + 가짜 부품)' {
    It 'the product Ready is true after the approval, and a fully allowed human send then goes through the fake input once' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            @(Get-SendUnmetReadyConditions).Count | Should Be 0
            $f = New-UnlockedSendProvider
            $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider
            $r.Status | Should Be 'confirmed'
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
        }
    }

    It 'a missing or odd caller, a bad text, a room off the list, a no-send room and an unverified room type still stop with exit 1 and no input' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'), (New-TestRoom '읽기전용' -CanSend $false), (New-TestRoom '친구방' -Verified $false))
            $f = New-UnlockedSendProvider
            (Get-ThrownError { Send-KakaoMessage -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 1
            (Get-ThrownError { Send-KakaoMessage -Caller 'HUMAN' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 1
            foreach ($bad in @($null, '', ' ', ('가' * 1001), ('a' + [char]0x1B + 'b'))) {
                (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text $bad -Yes -Provider $f.Provider }).ExitCode | Should Be 1
            }
            foreach ($name in '없는방', '읽기전용', '친구방') {
                (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room $name -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 6
            }
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'readonly mode (a version that was never tested) still stops everything with exit 4, even a dry run and an AI call that asks to skip the check' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'), (New-TestRoom 'AI방' -AiSend $true))
            $f = New-UnlockedSendProvider
            $f.Mode = 'readonly'
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 4
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -DryRun -Provider $f.Provider }).ExitCode | Should Be 4
            (Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room 'AI방' -Text 'hi' -Yes -AttemptId 'ro-1' -AllowUnverified -Provider $f.Provider }).ExitCode | Should Be 4
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'an AI caller still needs aiSend on the room, the draft-free mark (noDraft) and an attempt number; a person never skips them for the AI' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '꺼짐'), (New-TestRoom '표시없음' -AiSend $true -NoDraft $false), (New-TestRoom '켜짐' -AiSend $true -NoDraft $true))
            $f = New-UnlockedSendProvider
            (Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room '꺼짐' -Text 'hi' -Yes -AttemptId 'a-1' -Provider $f.Provider }).ExitCode | Should Be 6
            (Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room '표시없음' -Text 'hi' -Yes -AttemptId 'a-2' -Provider $f.Provider }).ExitCode | Should Be 6
            (Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room '켜짐' -Text 'hi' -Yes -Provider $f.Provider }).ExitCode | Should Be 1
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'the confirmation switch is still required for a real send; a dry run still previews with no input and nothing recorded' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-UnlockedSendProvider
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Provider $f.Provider }).ExitCode | Should Be 1
            $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -DryRun -Provider $f.Provider
            $r.Status | Should Be 'preview'
            $r.Sent | Should Be $false
            (Get-SendInputCalls $f).Count | Should Be 0
            (Test-Path -LiteralPath (Get-StateFilePath)) | Should Be $false
        }
    }

    It 'the run lock, the 2-second gap, a repeated attempt number and the same text within 90 seconds still stop with exit 2 and no key' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'), (New-TestRoom 'AI방' -AiSend $true -NoDraft $true))
            $f0 = New-UnlockedSendProvider
            $f0.LockHeld = $false
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f0.Provider }).ExitCode | Should Be 2
            (Get-SendInputCalls $f0).Count | Should Be 0
            # 첫 보내기는 성공한다(가짜 입력).
            $f1 = New-UnlockedSendProvider
            ($r1 = Send-KakaoMessage -Caller 'ai' -Room 'AI방' -Text '첫 글' -Yes -AttemptId 'unlock-1' -Provider $f1.Provider).Sent | Should Be $true
            Clear-SendUnresolvedAfterOutput -Mark $r1.UnresolvedMark -AttemptId $r1.AttemptId
            # 1초 뒤: 2초 간격에 걸린다.
            $f2 = New-UnlockedSendProvider
            $f2.Now = $f1.Now.AddSeconds(1)
            (Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room 'AI방' -Text '다른 글' -Yes -AttemptId 'unlock-2' -Provider $f2.Provider }).ExitCode | Should Be 2
            Assert-NoKeysOrFocus $f2
            # 10초 뒤: 같은 시도 번호는 다시 쓸 수 없다.
            $f3 = New-UnlockedSendProvider
            $f3.Now = $f1.Now.AddSeconds(10)
            (Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room 'AI방' -Text '다른 글' -Yes -AttemptId 'unlock-1' -Provider $f3.Provider }).ExitCode | Should Be 2
            Assert-NoKeysOrFocus $f3
            # 10초 뒤: 같은 방에 같은 글은 90초 안에 다시 보낼 수 없다.
            $f4 = New-UnlockedSendProvider
            $f4.Now = $f1.Now.AddSeconds(10)
            Assert-RefusedAsRepeat (Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room 'AI방' -Text '첫 글' -Yes -AttemptId 'unlock-3' -Provider $f4.Provider })
            Assert-NoKeysOrFocus $f4
            # 다른 글은 막지 않는다(과하게 막지 않는다).
            $f5 = New-UnlockedSendProvider
            $f5.Now = $f1.Now.AddSeconds(10)
            (Send-KakaoMessage -Caller 'ai' -Room 'AI방' -Text '다른 글' -Yes -AttemptId 'unlock-4' -Provider $f5.Provider).Sent | Should Be $true
        }
    }

    It 'a window that was already open, a draft in the box, and a person who says the box is not empty still stop with exit 2 and no key' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false))
            $f1 = New-UnlockedSendProvider
            $f1.OpenedByKit = $false
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f1.Provider }).ExitCode | Should Be 2
            Assert-NoKeysOrFocus $f1
            # 2초 간격 막기(exit 2)가 먼저 걸리지 않도록 시도마다 시각을 10초씩 뒤로 한다(이유가 그 막기가 아니라 각 가드임을 보이려는 것이다).
            $f2 = New-UnlockedSendProvider
            $f2.Now = $f1.Now.AddSeconds(10)
            $f2.InputState = 'draft'
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f2.Provider }).ExitCode | Should Be 2
            Assert-NoKeysOrFocus $f2
            $f3 = New-UnlockedSendProvider
            $f3.Now = $f1.Now.AddSeconds(20)
            $f3.EmptyAnswer = $false
            (Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f3.Provider }).ExitCode | Should Be 2
            Assert-NoKeysOrFocus $f3
            # 세 번 모두 방을 열기까지 갔다. 키트가 연 창은 닫고, 이미 열려 있던 창은 닫지 않는다.
            foreach ($x in @($f1, $f2, $f3)) { @($x.Calls | Where-Object { $_ -like 'Open:*' }).Count | Should Be 1 }
            @($f1.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 0
            @($f2.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            @($f3.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
        }
    }

    It 'when the list before the send cannot be read, nothing is typed (exit 2, no key) and the same text is not blocked afterwards' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $step = 0
            foreach ($bad in @('read failed', $null)) {
                $f = New-UnlockedSendProvider
                $f.Now = $f.Now.AddSeconds(10 * $step)
                $step++
                if ($null -eq $bad) { $f.Baseline = 'not a list' } else { $f.BaselineThrows = $bad }
                $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
                $e.ExitCode | Should Be 2
                Assert-NoKeysOrFocus $f
                @($f.Calls | Where-Object { $_ -like 'Baseline:*' }).Count | Should Be 1
                @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            }
            $ok = New-UnlockedSendProvider
            $ok.Now = $ok.Now.AddSeconds(25)
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $ok.Provider).Sent | Should Be $true
        }
    }

    # 보류 메모(Send.ps1 의 기준 목록 읽기 ↔ Ctrl+S 저장 창 뒤 입력란 포커스 복귀 미확인)에 대한 시험:
    # 진짜 Confirm-InputFocus 를 가짜 포커스 제공자(포커스가 끝내 안 옴)로 돌려, 기준 목록을 읽은 "뒤에" 포커스 확인이 있고 거기서 멈추면 키가 0 인지 본다.
    It 'when the input box does not regain focus after the baseline read, the real focus check stops with exit 2 before any paste key and the kit window is closed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $focus = New-FakeFocusProvider
            $focus.FocusOnPoll = 0
            $f = New-UnlockedSendProvider
            $s = $f
            $confirm = ${function:Confirm-InputFocus}
            $fp = $focus.Provider
            # 제품의 FocusInput 과 같은 모양(Confirm-InputFocus 를 부르고 결과를 버림)이고, 실제 창 대신 가짜 포커스 제공자를 쓴다.
            $f.Provider.FocusInput = { param($hwnd, $title) [void]$s.Calls.Add(('Focus:{0}:{1}' -f $hwnd, $title)); [void](& $confirm -Hwnd ([long]$hwnd) -Title $title -Provider $fp) }.GetNewClosure()
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider }
            $e.GetType().Name | Should Be 'KakaoKitException'
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '포커스'
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            @($f.Bodies).Count | Should Be 0
            # 순서: 기준 목록 읽기 → 포커스 확인(여기서 멈춤). 붙여넣기·보낸 글 확인은 불리지 않는다.
            $order = @($f.Calls | Where-Object { $_ -like 'Baseline:*' -or $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' -or $_ -eq 'Verify' })
            ($order -join '|') | Should Be 'Baseline:테스트방|Focus:20:테스트방'
            @($focus.Calls | Where-Object { $_ -eq 'HasFocus' }).Count | Should BeGreaterThan 1
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            # 키가 나가지 않았으므로 같은 글은 막히지 않는다(같은 글 90초 차단은 키 전 멈춤에서 풀린다).
            $again = New-UnlockedSendProvider
            $again.Now = $f.Now.AddSeconds(5)
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $again.Provider).Sent | Should Be $true
        }
    }

    It 'the real provider reads the baseline first and confirms the focus after it, before the keys (source order)' {
        $text = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\Send.ps1'))
        $iBase = $text.IndexOf('& $Provider.ReadBaseline')
        $iFocus = $text.IndexOf('& $Provider.FocusInput')
        $iPaste = $text.IndexOf('& $Provider.PasteEnter')
        $iBase | Should BeGreaterThan -1
        $iFocus | Should BeGreaterThan $iBase
        $iPaste | Should BeGreaterThan $iFocus
    }

    It 'the other switches did not move: the verification switch is true, the version list file is unchanged (read from disk) and the approval is a real boolean true' {
        $text = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\Send.ps1'))
        $text | Should Match '\$script:SendVerifySentImplemented\s*=\s*\$true'
        $text | Should Match '\$script:SendReadyApproved\s*=\s*\$true'
        ($script:SendReadyApproved -is [bool]) | Should Be $true
        # 버전 목록은 파일을 실제로 읽어 비교한다(K-071 검토). 2026-12-15 26.10(K-073), 2026-12-17 사용자가 "26.11 추가해" 라고 승인해(K-081) 목록은 정확히 세 개다. 이 세 개 말고는 늘리지 않는다.
        $file = Join-Path $kitRoot 'config\verified-versions.json'
        Test-Path -LiteralPath $file | Should Be $true
        $json = [System.IO.File]::ReadAllText($file, (New-Object System.Text.UTF8Encoding($false))) | ConvertFrom-Json
        $onDisk = @($json.verified)
        $onDisk.Count | Should Be 3
        $onDisk[0] | Should BeExactly '26.9.0.5337'
        $onDisk[1] | Should BeExactly '26.10.0.5364'
        $onDisk[2] | Should BeExactly '26.11.0.5380'
        $loaded = @(Get-VerifiedKakaoVersions)
        $loaded.Count | Should Be 3
        $loaded[0] | Should BeExactly '26.9.0.5337'
        $loaded[1] | Should BeExactly '26.10.0.5364'
        $loaded[2] | Should BeExactly '26.11.0.5380'
        # 목록에 없는 다른 버전(예: 26.9.1.5339, 26.10.1.0, 26.11.1.0)은 여전히 시험 안 한 버전이다.
        ($onDisk -ccontains '26.9.1.5339') | Should Be $false
        ($onDisk -ccontains '26.10.1.0') | Should Be $false
        ($onDisk -ccontains '26.11.1.0') | Should Be $false
    }

    # 붙여넣기 직전 재확인(K-071 검토 ①): 처음 초안 검사 뒤 기다리는 동안 입력란에 새 글이 생겨도 사람·AI 모두 키 0 으로 멈춘다.
    It 'a draft that appears while waiting (after the person answered, while the baseline is read) stops with exit 2 and no paste key, for a person and for the AI' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false), (New-TestRoom 'AI방' -AiSend $true -NoDraft $true))
            # 사람: 입력란이 비었다고 답한 뒤 WaitIdle 동안 글이 생김.
            $h = New-UnlockedSendProvider
            $h.InputState = 'empty'
            $hf = $h
            $h.OnWaitIdle = { $hf.InputState = 'draft' }.GetNewClosure()
            $e1 = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $h.Provider }
            $e1.ExitCode | Should Be 2
            $e1.Message | Should Match '쓰다 만 글'
            @($h.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            @($h.Bodies).Count | Should Be 0
            @($h.Calls | Where-Object { $_ -eq 'ReadInput' }).Count | Should Be 2
            @($h.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            # AI: 기준 목록을 읽는 동안 글이 생김.
            $a = New-UnlockedSendProvider
            $a.Now = $h.Now.AddSeconds(10)
            $a.InputState = 'empty'
            $af = $a
            $a.OnBaseline = { $af.InputState = 'draft' }.GetNewClosure()
            $e2 = Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room 'AI방' -Text 'hi' -Yes -AttemptId 'wait-draft-1' -Provider $a.Provider }
            $e2.ExitCode | Should Be 2
            $e2.Message | Should Match '쓰다 만 글'
            @($a.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            @($a.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            # 순서: 기준 목록 → 포커스 → 재확인(두 번째 읽기) → 멈춤. 붙여넣기는 없다.
            $order = @($a.Calls | Where-Object { $_ -like 'Baseline:*' -or $_ -like 'Focus:*' -or $_ -eq 'ReadInput' -or $_ -like 'PasteEnter:*' })
            ($order -join '|') | Should Be 'ReadInput|Baseline:AI방|Focus:20:AI방|ReadInput'
            # 키가 나가지 않았으므로 같은 글은 막히지 않는다.
            $again = New-UnlockedSendProvider
            $again.Now = $h.Now.AddSeconds(20)
            (Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $again.Provider).Sent | Should Be $true
        }
    }

    It 'when the box read as empty at first cannot be read as empty again right before the paste (read fails, unknown, odd value), nothing is typed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false))
            $step = 0
            foreach ($how in @('throws', 'unknown', 'odd', 'two')) {
                $f = New-UnlockedSendProvider
                $f.Now = $f.Now.AddSeconds(10 * $step)
                $step++
                $f.InputState = 'empty'
                $ff = $f
                $mode = $how
                $f.OnBaseline = {
                    switch ($mode) {
                        'throws' { $ff.InputThrows = $true }
                        'unknown' { $ff.InputState = 'unknown' }
                        'odd' { $ff.InputState = $true }
                        'two' { $ff.InputState = @('empty', 'empty') }
                    }
                }.GetNewClosure()
                $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f.Provider }
                $e.ExitCode | Should Be 2
                $e.Message | Should Match '다시 확인하지 못해'
                @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
                @($f.Calls | Where-Object { $_ -eq 'ReadInput' }).Count | Should Be 2
                @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            }
        }
    }

    It 'a box that is still empty (or was unreadable both times) right before the paste does not get in the way: the send goes through once, and the second read comes after the focus check' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '사람방' -NoDraft $false))
            $f = New-UnlockedSendProvider
            $f.InputState = 'empty'
            $r = Send-KakaoMessage -Caller 'human' -Room '사람방' -Text 'hi' -Yes -Provider $f.Provider
            $r.Status | Should Be 'confirmed'
            $order = @($f.Calls | Where-Object { $_ -eq 'ReadInput' -or $_ -like 'Focus:*' -or $_ -like 'PasteEnter:*' })
            ($order -join '|') | Should Be 'ReadInput|Focus:20:사람방|ReadInput|PasteEnter:20:사람방'
            # 처음에도 못 읽은 환경(unknown)은 기존 약속대로 그 확인만 건너뛴다. draft 만 아니면 보낸다.
            $u = New-UnlockedSendProvider
            $u.Now = $f.Now.AddSeconds(10)
            $u.InputState = 'unknown'
            (Send-KakaoMessage -Caller 'human' -Room '사람방' -Text '다른 글' -Yes -Provider $u.Provider).Sent | Should Be $true
        }
    }

    It 'the recheck is in the source between the focus check and the same-text record, and before the paste (source order)' {
        $text = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\Send.ps1'))
        $iFocus = $text.IndexOf('& $Provider.FocusInput')
        $iRecheck = $text.IndexOf('$recheckStates = ')
        $iRecord = $text.IndexOf('Key = $repeatKey; At = $recordTime')
        $iPaste = $text.IndexOf('& $Provider.PasteEnter')
        $iFocus | Should BeGreaterThan -1
        $iRecheck | Should BeGreaterThan $iFocus
        $iRecord | Should BeGreaterThan $iRecheck
        $iPaste | Should BeGreaterThan $iRecord
    }
}

function Get-SendLogLines { $f = Join-Path (Get-KitPaths).LogsDir 'kakao.log'; if (Test-Path -LiteralPath $f) { return @([System.IO.File]::ReadAllLines($f)) } else { return @() } }

Describe 'Send: 시작할 때 카카오톡 버전을 기록한다 (본문은 기록하지 않는다)' {
    It 'logs one start line with the attempt id and the kakao version before any input, and never the message text' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Provider.KakaoVersion = { '26.10.0.5364' }
            $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '비밀본문XYZ' -Yes -Provider $f.Provider
            $r.Status | Should Be 'confirmed'
            $lines = Get-SendLogLines
            @($lines | Where-Object { $_ -match '\| info \| send \| 테스트방 \| start id=[0-9a-f]{32} kakao=26\.10\.0\.5364$' }).Count | Should Be 1
            (($lines -join "`n") -match '비밀본문XYZ') | Should Be $false
            # 시작 줄이 결과 줄(confirmed)보다 먼저 나온다.
            $startAt = [array]::FindIndex([string[]]$lines, [Predicate[string]]{ param($l) $l -like '*| start id=*' })
            $doneAt = [array]::FindIndex([string[]]$lines, [Predicate[string]]{ param($l) $l -like '*| confirmed id=*' })
            ($startAt -ge 0 -and $doneAt -gt $startAt) | Should Be $true
        }
    }

    It 'records unknown and still sends when the provider has no version reader, returns nothing, or throws' {
        foreach ($variant in 'missing', 'empty', 'throws') {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $f.Verify = $true
                if ($variant -eq 'empty') { $f.Provider.KakaoVersion = { $null } }
                if ($variant -eq 'throws') { $f.Provider.KakaoVersion = { throw 'cannot read' } }
                $r = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider
                $r.Status | Should Be 'confirmed'
                @(Get-SendLogLines | Where-Object { $_ -match '\| start id=[0-9a-f]{32} kakao=unknown$' }).Count | Should Be 1
            }
        }
    }

    It 'writes no start line when it stops before any input (dry run, locked, wrong room)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Provider.KakaoVersion = { '26.10.0.5364' }
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -DryRun -Provider $f.Provider)
            $f.Ready = $false
            [void](Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text 'hi' -Yes -Provider $f.Provider })
            $f.Ready = $true
            [void](Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '없는방' -Text 'hi' -Yes -Provider $f.Provider })
            @(Get-SendLogLines | Where-Object { $_ -like '*| start id=*' }).Count | Should Be 0
            (Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'the default provider has a read-only version reader that always gives a non-empty text' {
        $p = Get-DefaultSendProvider
        $p.ContainsKey('KakaoVersion') | Should Be $true
        [string](& $p.KakaoVersion) | Should Not BeNullOrEmpty
    }
}

# 같은 방에 같은 글을 90초 안에 다시 보내지 않는다. 카카오톡 내보내기의 시각은 분 단위라서, 같은 분에 같은 글이 이미 있으면
# 두 번째 보내기가 실패해도 먼저 보낸 글 하나로 "확인됨"이 되거나, 성공해도 일치가 둘이라 "불명"이 되어 사람이 다시 보내게 된다(중복).
# (2026-11-26 Codex 독립 검증이 지적했고 코드로 재확인함. 시도 사이 최소 간격은 2초뿐이라 막혀 있지 않았다.)
function Write-RawSendState([string]$Json) {
    $path = Get-StateFilePath
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
    [System.IO.File]::WriteAllText($path, $Json, (New-Object System.Text.UTF8Encoding($false)))
}

Describe 'Send: 같은 방에 같은 글을 90초 안에 다시 보내지 않는다 (같은 분 오판 방지, 입력 0)' {
    It 'refuses the same text in the same room within 90 seconds (exit 2, zero input, a clear message) and leaves the record file untouched' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            (Invoke-SendAt 0 '같은글').Result.Status | Should Be 'confirmed'
            $before = [System.IO.File]::ReadAllText((Get-StateFilePath))
            $r = Invoke-SendAt 30 '같은글'
            $r.Error.ExitCode | Should Be 2
            $r.Error.Message | Should Match '90초'
            (Get-SendInputCalls $r.F).Count | Should Be 0
            [System.IO.File]::ReadAllText((Get-StateFilePath)) | Should Be $before
        }
    }

    It 'is exactly 90 seconds: 89 seconds is still refused, 90 seconds is allowed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            [void](Invoke-SendAt 0 '같은글')
            Assert-RefusedAsRepeat (Invoke-SendAt 89 '같은글').Error
            $ok = Invoke-SendAt 90 '같은글'
            $ok.Error | Should BeNullOrEmpty
            $ok.Result.Status | Should Be 'confirmed'
        }
    }

    It 'allows the same text to another room, and another text to the same room, right after the 2 second gap' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'), (New-TestRoom '다른방'))
            [void](Invoke-SendAt 0 '같은글')
            (Invoke-SendAt 3 '같은글' -Room '다른방').Result.Status | Should Be 'confirmed'
            (Invoke-SendAt 6 '다른글').Result.Status | Should Be 'confirmed'
        }
    }

    It 'remembers more than the last attempt: text A, then text B, then A again within 90 seconds is refused' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            [void](Invoke-SendAt 0 'A글')
            [void](Invoke-SendAt 5 'B글')
            $r = Invoke-SendAt 30 'A글'
            Assert-RefusedAsRepeat $r.Error
            (Get-SendInputCalls $r.F).Count | Should Be 0
        }
    }

    It 'treats a different line ending or trailing spaces as the same text, the way the check does' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            [void](Invoke-SendAt 0 "첫줄`r`n둘째줄")
            Assert-RefusedAsRepeat (Invoke-SendAt 10 "첫줄`n둘째줄  ").Error
            (Invoke-SendAt 20 "첫줄`n셋째줄").Result.Status | Should Be 'confirmed'
        }
    }

    It 'reads an old record file (attempts without key and time) and refuses nothing because of it' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            Write-RawSendState '{"lastAttemptUtc":"2026-11-13T08:00:00.0000000Z","attempts":[{"id":"old-1"}]}'
            (Invoke-SendAt 0 '같은글').Result.Status | Should Be 'confirmed'
        }
    }

    It 'writes no message text and no room name into the record file (only a one-way fingerprint)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            [void](Invoke-SendAt 0 '비밀본문XYZ')
            $raw = [System.IO.File]::ReadAllText((Get-StateFilePath))
            $raw.Contains('비밀본문XYZ') | Should Be $false
            $raw.Contains('테스트방') | Should Be $false
            ($raw -match '"key":\s*"[0-9a-f]{64}"') | Should Be $true
        }
    }

    It 'stops with exit 2 and zero input when an attempt record has a damaged key or time (fail closed)' {
        $variants = @(
            '{"lastAttemptUtc":"2026-11-13T08:59:00.0000000Z","attempts":[{"id":"x","key":5,"at":"2026-11-13T08:59:00.0000000Z"}]}',
            '{"lastAttemptUtc":"2026-11-13T08:59:00.0000000Z","attempts":[{"id":"x","key":"abc","at":"not-a-date"}]}',
            '{"lastAttemptUtc":"2026-11-13T08:59:00.0000000Z","attempts":[{"id":"x","key":"abc"}]}'
        )
        foreach ($json in $variants) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                Write-RawSendState $json
                $r = Invoke-SendAt 0 '같은글'
                $r.Error.ExitCode | Should Be 2
                (Get-SendInputCalls $r.F).Count | Should Be 0
            }
        }
    }

    It 'the command line loads Verify.ps1 before Send.ps1 (Send needs its text normalization before any input)' {
        $src = [System.IO.File]::ReadAllText((Join-Path (Split-Path -Parent $kitLibDir) 'kakao.ps1'))
        $m = [regex]::Match($src, "foreach \(\`$name in ((?:'[A-Za-z0-9]+',\s*)+'SendCommand')\)")
        $m.Success | Should Be $true
        $names = @([regex]::Matches($m.Groups[1].Value, "'([A-Za-z0-9]+)'") | ForEach-Object { $_.Groups[1].Value })
        ($names -contains 'Verify') | Should Be $true
        ([array]::IndexOf($names, 'Verify') -lt [array]::IndexOf($names, 'Send')) | Should Be $true
    }

    It 'measures the 90 seconds from the moment the keys go out, not from the start of the attempt (a slow human confirmation must not shorten it)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Now = $repeatBase
            # 방을 연 뒤 입력란 확인을 기다리는 동안 80초가 흐른 것처럼 한다(키는 그 뒤에 나간다).
            $f.Provider.FocusInput = { param($hwnd, $title) $f.Now = $f.Now.AddSeconds(80) }.GetNewClosure()
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '느린확인' -Yes -Provider $f.Provider).Status | Should Be 'confirmed'
            # 시작 시각 기준이면 95초는 통과하지만, 키가 나간 시각(80초) 기준으로는 15초뿐이다.
            $r = Invoke-SendAt 95 '느린확인'
            Assert-RefusedAsRepeat $r.Error
            (Get-SendInputCalls $r.F).Count | Should Be 0
            (Invoke-SendAt 170 '느린확인').Result.Status | Should Be 'confirmed'
        }
    }

    It 'does not block the same text after an attempt that stopped before any key (room not opened, input not found, human did not confirm)' {
        $stops = @(
            { param($f) $f.OpenThrows = 'open failed' },
            { param($f) $f.FocusThrows = $true },
            { param($f) $f.EmptyAnswer = $false }
        )
        foreach ($stop in $stops) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방' -NoDraft $true))
                $f1 = New-FakeSendProvider
                $f1.Now = $repeatBase
                & $stop $f1
                $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '키전실패' -Yes -Provider $f1.Provider }
                ($null -ne $e) | Should Be $true
                @($f1.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
                ([System.IO.File]::ReadAllText((Get-StateFilePath))).Contains('"key"') | Should Be $false
                $r = Invoke-SendAt 5 '키전실패'
                $r.Error | Should BeNullOrEmpty
                $r.Result.Status | Should Be 'confirmed'
            }
        }
    }

    It 'stops before any key when the fingerprint cannot be recorded just before the keys (fail closed)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Now = $repeatBase
            # 입력란 확인 중에 기록 파일 자리를 폴더로 바꿔 두 번째 기록이 실패하게 한다.
            $path = Get-StateFilePath
            $f.Provider.FocusInput = { param($hwnd, $title) Remove-Item -LiteralPath $path -Force; New-Item -ItemType Directory -Path $path | Out-Null }.GetNewClosure()
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '기록실패' -Yes -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
        }
    }

    It 'treats an attempt record with a changed-case name, an unknown name or a loose time format as damaged (exit 2, zero input)' {
        $key = ('a' * 64)
        $variants = @(
            ('{{"lastAttemptUtc":"2026-11-13T08:59:00.0000000Z","attempts":[{{"id":"x","Key":"{0}","At":"2026-11-13T08:59:00.0000000Z"}}]}}' -f $key),
            ('{{"lastAttemptUtc":"2026-11-13T08:59:00.0000000Z","attempts":[{{"id":"x","key":"{0}","at":"2026-11-13T08:59:00.0000000Z","extra":1}}]}}' -f $key),
            ('{{"lastAttemptUtc":"2026-11-13T08:59:00.0000000Z","attempts":[{{"id":"x","key":"{0}","at":"11/13/2026 8:59 AM"}}]}}' -f $key),
            ('{{"lastAttemptUtc":"2026-11-13T08:59:00.0000000Z","attempts":[{{"id":"x","key":"{0}","at":"2026-11-13"}}]}}' -f $key)
        )
        foreach ($json in $variants) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                Write-RawSendState $json
                $r = Invoke-SendAt 0 '같은글'
                $r.Error.ExitCode | Should Be 2
                (Get-SendInputCalls $r.F).Count | Should Be 0
            }
        }
    }

    It 'does not block the same text when the paste step stopped before it even started (for example the clipboard holds an image), and still reports that error' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Now = $repeatBase
            $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) $progress.ActionStarted = $false; throw 'clipboard holds an image' }
            { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '붙이기전' -Yes -AttemptId 'img-0001' -Provider $f.Provider } | Should Throw 'clipboard holds an image'
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            $raw = [System.IO.File]::ReadAllText((Get-StateFilePath))
            $raw.Contains('"key"') | Should Be $false
            $raw.Contains('img-0001') | Should Be $true
            $r = Invoke-SendAt 5 '붙이기전'
            $r.Error | Should BeNullOrEmpty
            $r.Result.Status | Should Be 'confirmed'
        }
    }

    It 'keeps blocking when the paste step had started (keys may have gone in partly) or the provider does not clearly say it never started' {
        $pastes = @(
            { param($hwnd, $text, $title, $progress) $progress.ActionStarted = $true; throw 'refused or partial input' },
            { param($hwnd, $text, $title, $progress) throw 'provider did not say' },
            { param($hwnd, $text, $title, $progress) $progress.ActionStarted = 'False'; throw 'not a real boolean' }
        )
        foreach ($paste in $pastes) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $f.Now = $repeatBase
                $f.Provider.PasteEnter = $paste
                [void](Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '불확실' -Yes -Provider $f.Provider })
                $r = Invoke-SendAt 5 '불확실'
                Assert-RefusedAsRepeat $r.Error
                (Get-SendInputCalls $r.F).Count | Should Be 0
            }
        }
    }

    It 'keeps the original error and keeps blocking when the record cannot be taken back after an unstarted paste (safe side)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Now = $repeatBase
            $tmp = (Get-StateFilePath) + '.tmp'
            $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) New-Item -ItemType Directory -Path $tmp | Out-Null; $progress.ActionStarted = $false; throw 'clipboard holds an image' }.GetNewClosure()
            { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '되돌리기실패' -Yes -Provider $f.Provider } | Should Throw 'clipboard holds an image'
            Remove-Item -LiteralPath $tmp -Force
            Assert-RefusedAsRepeat (Invoke-SendAt 5 '되돌리기실패').Error
        }
    }

    It 'moves the recorded time to after the keys went out (a slow paste must not shorten the 90 seconds), also when interrupted' {
        foreach ($interrupt in @($false, $true)) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $f.Verify = $true
                $f.Now = $repeatBase
                # GetNewClosure 는 이 블록의 지역 변수만 가져가므로 바깥 반복 변수를 옮겨 담는다.
                $boom = $interrupt
                $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) $progress.ActionStarted = $true; $progress.KeysSent = $true; $f.Now = $f.Now.AddSeconds(40); if ($boom) { throw 'paste interrupted' } }.GetNewClosure()
                $res = Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '느린붙이기' -Yes -Provider $f.Provider
                $res.Status | Should Be $(if ($interrupt) { 'unknown' } else { 'confirmed' })
                # 키 직전 시각(0초) 기준이면 95초는 통과하지만, 키가 나간 뒤(40초) 기준으로는 55초뿐이다.
                Assert-RefusedAsRepeat (Invoke-SendAt 95 '느린붙이기').Error
                (Invoke-SendAt 130 '느린붙이기').Result.Status | Should Be 'confirmed'
            }
        }
    }

    It 'still returns the result and logs it when the later time cannot be written after the keys; the earlier record keeps blocking' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Now = $repeatBase
            $tmp = (Get-StateFilePath) + '.tmp'
            $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) $progress.ActionStarted = $true; $progress.KeysSent = $true; New-Item -ItemType Directory -Path $tmp | Out-Null }.GetNewClosure()
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '뒤기록실패' -Yes -Provider $f.Provider).Status | Should Be 'confirmed'
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            $logs = @(Get-ChildItem -LiteralPath (Get-KitPaths).LogsDir -File | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n"
            $logs | Should Match 'repeatTimeNotUpdated'
            Remove-Item -LiteralPath $tmp -Force
            Assert-RefusedAsRepeat (Invoke-SendAt 30 '뒤기록실패').Error
        }
    }

    It 'never moves the recorded times backwards when the clock jumps back during an attempt' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Now = $repeatBase
            $f.Provider.FocusInput = { param($hwnd, $title) $f.Now = $f.Now.AddHours(-1) }.GetNewClosure()
            (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '시계역행' -Yes -Provider $f.Provider).Status | Should Be 'confirmed'
            $json = [System.IO.File]::ReadAllText((Get-StateFilePath)) | ConvertFrom-Json
            $json.lastAttemptUtc | Should Be '2026-11-13T09:00:00.0000000Z'
            @($json.attempts)[0].at | Should Be '2026-11-13T09:00:00.0000000Z'
        }
    }

    It 'does not block another text when the clock is briefly ahead while sending and is corrected afterwards (the 2 second gap keeps using the attempt start time)' {
        foreach ($when in @('beforeKeys', 'afterKeys')) {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $f.Verify = $true
                $f.Now = $repeatBase
                $jumpAt = $when
                $f.Provider.FocusInput = { param($hwnd, $title) if ($jumpAt -eq 'beforeKeys') { $f.Now = $f.Now.AddHours(1) } }.GetNewClosure()
                $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) $progress.ActionStarted = $true; $progress.KeysSent = $true; if ($jumpAt -eq 'afterKeys') { $f.Now = $f.Now.AddHours(1) } }.GetNewClosure()
                (Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '시계앞섬' -Yes -Provider $f.Provider).Status | Should Be 'confirmed'
                # 보정된 시계(10초)에서 다른 글은 보낼 수 있고, 같은 글은 안전 쪽으로 계속 막힌다.
                Assert-RefusedAsRepeat (Invoke-SendAt 10 '시계앞섬').Error
                $other = Invoke-SendAt 10 '다른글'
                $other.Error | Should BeNullOrEmpty
                $other.Result.Status | Should Be 'confirmed'
            }
        }
    }

    It 'keeps the time from just before the keys when the clock reads earlier right after the keys' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Verify = $true
            $f.Now = $repeatBase
            $f.Provider.FocusInput = { param($hwnd, $title) $f.Now = $f.Now.AddSeconds(20) }.GetNewClosure()
            $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress) $progress.ActionStarted = $true; $progress.KeysSent = $true; $f.Now = $f.Now.AddHours(-1) }.GetNewClosure()
            [void](Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '키뒤역행' -Yes -Provider $f.Provider)
            $json = [System.IO.File]::ReadAllText((Get-StateFilePath)) | ConvertFrom-Json
            @($json.attempts)[0].at | Should Be '2026-11-13T09:00:20.0000000Z'
            $json.lastAttemptUtc | Should Be '2026-11-13T09:00:00.0000000Z'
        }
    }

    It 'after the second record fails: no key, the window is closed, the attempt number stays used, and the same text is not blocked' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            $f.Now = $repeatBase
            $tmp = (Get-StateFilePath) + '.tmp'
            $f.Provider.FocusInput = { param($hwnd, $title) New-Item -ItemType Directory -Path $tmp | Out-Null }.GetNewClosure()
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '둘째기록' -Yes -AttemptId 'two-0001' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            Remove-Item -LiteralPath $tmp -Force
            $f2 = New-FakeSendProvider
            $f2.Now = $repeatBase.AddSeconds(5)
            # 종료 코드만 보지 않고, "같은 시도 번호" 때문에 멈췄는지 확인한다.
            $dup = Get-ThrownError { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '다른글' -Yes -AttemptId 'two-0001' -Provider $f2.Provider }
            $dup.ExitCode | Should Be 2
            $dup.Message | Should Be ((New-KitError -Key 'send.attemptRepeated' -ExitCode 2).Message)
            (Get-SendInputCalls $f2).Count | Should Be 0
            (Invoke-SendAt 10 '둘째기록').Error | Should BeNullOrEmpty
        }
    }

    It 'a refused repeat does not use up the attempt number (the AI can use the same number for another text)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '켜짐' -AiSend $true))
            (Invoke-SendAt 0 'X글' -Room '켜짐' -Caller 'ai' -AttemptId 'ai-first-1').Result.Status | Should Be 'confirmed'
            $refused = Invoke-SendAt 10 'X글' -Room '켜짐' -Caller 'ai' -AttemptId 'ai-keep-2'
            Assert-RefusedAsRepeat $refused.Error
            (Get-SendInputCalls $refused.F).Count | Should Be 0
            (Invoke-SendAt 20 'Y글' -Room '켜짐' -Caller 'ai' -AttemptId 'ai-keep-2').Result.Status | Should Be 'confirmed'
        }
    }
}

# 권한 확인 전에 받은 방 이름은 허용한 방인지 모르는 글자다. 기록(로그)에 남기지 않는다(K-003 검토 4).
Describe 'Send: 권한 확인 전에 멈추면 입력받은 방 이름을 기록하지 않는다' {
    It 'logs "-" instead of the typed room name when the stop happens before the room permission check passes' {
        foreach ($variant in 'caller', 'text', 'notReady', 'mode', 'notAllowed') {
            Use-TempHome {
                Set-TestRooms @((New-TestRoom '테스트방'))
                $f = New-FakeSendProvider
                $caller = 'human'; $text = '글'; $room = '확인전이름XYZ'
                if ($variant -eq 'caller') { $caller = 'someone' }
                if ($variant -eq 'text') { $text = '' }
                if ($variant -eq 'notReady') { $f.Provider.Ready = { $false } }
                if ($variant -eq 'mode') { $f.Provider.Mode = { 'blocked' } }
                { Send-KakaoMessage -Caller $caller -Room $room -Text $text -Yes -Provider $f.Provider } | Should Throw
                $lines = Get-SendLogLines
                @($lines | Where-Object { $_ -match '\| warn \| send \| - \| stopped exit=' }).Count | Should Be 1
                (($lines -join "`n") -match '확인전이름XYZ') | Should Be $false
            }
        }
    }

    It 'still logs the stored room name when the stop happens after the permission check' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeSendProvider
            { Send-KakaoMessage -Caller 'human' -Room '테스트방' -Text '글' -Provider $f.Provider } | Should Throw
            @(Get-SendLogLines | Where-Object { $_ -match '\| warn \| send \| 테스트방 \| stopped exit=' }).Count | Should Be 1
        }
    }
}

Describe 'Send: 비대화 포커스 멈춤 (번호를 저장한 뒤)' {
    It 'drops the OpenWith note once the attempt number is saved: the send key (exit 8) with its fixed text only' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $f = New-FakeSendProvider
            $f.OpenThrows = New-Object KakaoKitException -ArgumentList @(((New-KitError -Key 'focus.required' -ExitCode 8).Message + ' ' + (Get-Msg -Key 'focus.openWithNote')), 8)
            $f.OpenThrows.Data['kitReason'] = 'focus.required'
            $f.OpenThrows.Message.Contains((Get-Msg -Key 'focus.openWithNote')) | Should Be $true
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room '테스트방' -Text '비대화본문' -Yes $true -AttemptId 'quiet-ow' -Provider $f.Provider }
            $e.ExitCode | Should Be 8
            $e.Data['kitReason'] | Should BeExactly 'send.focusRequired'
            $e.Message | Should BeExactly (Get-Msg -Key 'send.focusRequired')
            $e.Message.Contains((Get-Msg -Key 'focus.openWithNote')) | Should Be $false
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
        }
    }

    It 'turns the focus stop into the send key (exit 8, after the attempt number, logged) and the room stays blocked for a new attempt' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $f = New-FakeSendProvider
            $f.OpenThrows = New-KitError -Key 'focus.required' -ExitCode 8
            $e = Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room '테스트방' -Text '비대화본문' -Yes $true -AttemptId 'quiet-1' -Provider $f.Provider }
            $e.ExitCode | Should Be 8
            $e.Data['kitReason'] | Should BeExactly 'send.focusRequired'
            $e.Data['kitAfterAttempt'] | Should Be $true
            $e.Data['kitAttemptId'] | Should BeExactly 'quiet-1'
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            ((Get-TestLogLines) -join "`n") | Should Match 'stopped exit=8 reason=send\.focusRequired'
            $g = New-FakeSendProvider
            $g.Now = $f.Now.AddSeconds(200)
            $again = Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room '테스트방' -Text '다른본문' -Yes $true -AttemptId 'quiet-2' -Provider $g.Provider }
            $again.Data['kitReason'] | Should BeExactly 'send.unresolvedAttempt'
            @(Get-SendInputCalls $g).Count | Should Be 0
        }
    }
}

Describe 'SendCommand: 번호 저장 뒤 원인·경고 키별 허용 목록 (K-077 A)' {
    . (Join-Path $kitRoot 'src\kakao.ps1')
    . (Join-Path $kitLibDir 'ErrorCodes.ps1')
    . (Join-Path $kitLibDir 'InfoCommands.ps1')
    . (Join-Path $kitLibDir 'SendCommand.ps1')

    function Invoke-K077Send([string[]]$Argv, [hashtable]$Provider, [bool]$JsonMode) {
        if (-not $JsonMode) {
            $all = @(Invoke-SendCommand -Argv $Argv -Provider $Provider 6>&1)
            $lines = @($all | Select-Object -First ($all.Count - 1) | ForEach-Object { [string]$_ })
            return [pscustomobject]@{ Code = [int]$all[-1]; Lines = $lines; Json = $null }
        }
        $oldOut = [Console]::Out
        $sw = New-Object System.IO.StringWriter
        try {
            [Console]::SetOut($sw)
            $all = @(Invoke-SendCommand -Argv $Argv -Provider $Provider -Json)
        }
        finally {
            [Console]::SetOut($oldOut)
        }
        $raw = $sw.ToString().Trim()
        return [pscustomobject]@{ Code = [int]$all[-1]; Lines = @($raw); Json = ($raw | ConvertFrom-Json) }
    }

    It '허용 목록의 모든 원인·경고 키는 Messages 에 있고, 노출 문구에 재시도·파일 삭제 권고가 없다' {
        $script:SendAfterAttemptCauseMap.Count | Should BeGreaterThan 0
        @($script:SendAfterAttemptAllowedWarningKeys).Count | Should BeGreaterThan 0
        # '다시 보내지 마세요' 같은 금지 안내는 허용하고, '다시' 없는 실행·시도·삭제 권고('실행해 주세요' 등)까지 모두 잡는다.
        $prohibition = '다시\s*보내지\s*마세요|다시\s*실행하지\s*마세요|실행하지\s*마세요|시도하지\s*마세요|지우지\s*마세요|verify\s*폴더에서\s*직접\s*지워\s*주세요'
        $forbidden = '다시\s*(해|하세요|실행|시도|하려면)|실행해\s*주세요|실행하세요|시도해\s*주세요|시도하세요|재실행|재시도|파일을\s*지우고|지워\s*주세요|지우세요|삭제해\s*주세요|삭제하세요'
        foreach ($k in $script:SendAfterAttemptCauseMap.Keys) {
            $script:KitMessages.ContainsKey($k) | Should Be $true
            $mapped = [string]$script:SendAfterAttemptCauseMap[$k]
            $shown = if ($mapped -ceq 'raw') { Get-Msg -Key $k -FormatArgs @('비공개', '비공개', '비공개', '비공개', '비공개') } else { $mapped }
            [string]::IsNullOrWhiteSpace($shown) | Should Be $false
            (($shown -replace $prohibition, '') -match $forbidden) | Should Be $false
        }
        foreach ($k in $script:SendAfterAttemptAllowedWarningKeys) {
            $script:KitMessages.ContainsKey($k) | Should Be $true
            $shown = Get-Msg -Key $k
            [string]::IsNullOrWhiteSpace($shown) | Should Be $false
            (($shown -replace $prohibition, '') -match $forbidden) | Should Be $false
        }
        $fallback = Get-Msg -Key 'send.afterAttempt.unknownWarning'
        [string]::IsNullOrWhiteSpace($fallback) | Should Be $false
        (($fallback -replace $prohibition, '') -match $forbidden) | Should Be $false
    }

    It '번호 저장 뒤 guard.userBusy·send.stateUnusable 등 재시도·삭제 권고가 든 원인은 사람 화면과 JSON 모두 전용 안전 문구로 바뀐다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'k077a-msg.txt'
            [System.IO.File]::WriteAllText($msgFile, '허용목록시험', (New-Object System.Text.UTF8Encoding($false)))
            $cases = @(
                @{ Key = 'guard.userBusy'; Args = @(); Expect = '키보드나 마우스를 쓰는 중이라 시작하지 못했습니다.' },
                @{ Key = 'send.stateUnusable'; Args = @('C:\secret\send-state.json'); Expect = '보내기 간격·시도 기록을 읽거나 쓸 수 없어 보내지 않았습니다.' },
                @{ Key = 'send.draftRecheck'; Args = @(); Expect = '붙여넣기 직전에 입력란이 비어 있는지 다시 확인하지 못해 보내지 않았습니다. 아무것도 보내지 않았습니다.' },
                @{ Key = 'send.keyTooLate'; Args = @(); Expect = '키를 보내기 전 준비가 25초를 넘겨 보내지 않았습니다(늦게 보내면 같은 글이 중복될 수 있어서). 아무것도 보내지 않았습니다.' },
                @{ Key = 'clip.nonText'; Args = @(); Expect = '클립보드에 이미지나 파일이 들어 있어 작업하지 않았습니다.' },
                @{ Key = 'clip.busy'; Args = @(); Expect = '클립보드를 다른 프로그램이 쓰고 있어 작업하지 못했습니다.' },
                @{ Key = 'clip.notSta'; Args = @(); Expect = '클립보드를 사용할 수 없는 실행 환경(비-STA)이라 작업을 진행하지 못했습니다.' },
                @{ Key = 'room.notAllowed'; Args = @('비밀방이름'); Expect = '허용 목록에 없는 방이라 진행하지 않았습니다.' },
                @{ Key = 'error.configCorrupt'; Args = @('C:\secret\config.json'); Expect = '설정 파일을 읽을 수 없어 작업을 진행하지 못했습니다.' }
            )
            $n = 0
            foreach ($c in $cases) {
                $n++
                foreach ($jsonMode in @($false, $true)) {
                    $f = New-FakeSendProvider
                    $f.Now = $f.Now.AddSeconds($n * 10 + $(if ($jsonMode) { 5 } else { 0 }))
                    $err = if ($c.Args.Count -gt 0) { New-KitError -Key $c.Key -FormatArgs $c.Args -ExitCode 2 } else { New-KitError -Key $c.Key -ExitCode 2 }
                    $f.OpenThrows = $err
                    $attempt = "k077a-map-$n-$jsonMode"
                    $argv = @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', $attempt)
                    $cap = Invoke-K077Send -Argv $argv -Provider $f.Provider -JsonMode $jsonMode
                    $cap.Code | Should Be 2
                    $text = if ($jsonMode) { [string]$cap.Json.error } else { $cap.Lines -join "`n" }
                    $text | Should Match ([regex]::Escape($c.Expect))
                    $text | Should Match ([regex]::Escape((Get-Msg -Key 'send.afterAttempt')))
                    $text | Should Not Match '다시\s*(해|하세요|실행하세요|실행해|시도|하려면)|실행해\s*주세요|실행하세요|파일을\s*지우고|C:\\secret|비밀방이름'
                    Save-SendUnresolved -Entries @()
                }
            }
        }
    }

    It '번호 저장 뒤 미등록 키와 키 없는 원인 예외는 사람 화면과 JSON 모두 원문을 숨기고 send.afterAttempt 만 남긴다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'k077a-unlisted.txt'
            [System.IO.File]::WriteAllText($msgFile, '미등록원인시험', (New-Object System.Text.UTF8Encoding($false)))
            $unlistedErr = New-Object KakaoKitException '미등록 원문: 지금 다시 실행하세요', 2
            $unlistedErr.Data['kitReason'] = 'custom.unlistedCause'
            $keylessErr = New-Object KakaoKitException '키 없는 원문: 바로 다시 시도하세요', 2
            $idx = 0
            foreach ($errObj in @($unlistedErr, $keylessErr)) {
                $idx++
                foreach ($jsonMode in @($false, $true)) {
                    $f = New-FakeSendProvider
                    $f.Now = $f.Now.AddSeconds($idx * 10 + $(if ($jsonMode) { 5 } else { 0 }))
                    $f.OpenThrows = $errObj
                    $argv = @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "k077a-unk-$idx-$jsonMode")
                    $cap = Invoke-K077Send -Argv $argv -Provider $f.Provider -JsonMode $jsonMode
                    $cap.Code | Should Be 2
                    $text = if ($jsonMode) { [string]$cap.Json.error } else { $cap.Lines -join "`n" }
                    $text | Should Match ([regex]::Escape((Get-Msg -Key 'send.afterAttempt')))
                    $text | Should Not Match '미등록 원문|키 없는 원문|다시 실행하세요|다시 시도하세요'
                    Save-SendUnresolved -Entries @()
                }
            }
        }
    }

    It '허용 경고(export.tempFileLeft·export.strayWindow·clip.restoreFailed·send.enterTooLate)는 예외 경로와 결과 불명 반환 경로의 사람 화면·JSON 양쪽에 보존된다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'k077a-warn-ok.txt'
            [System.IO.File]::WriteAllText($msgFile, '허용경고시험', (New-Object System.Text.UTF8Encoding($false)))
            $warnKeys = @('export.tempFileLeft', 'export.strayWindow', 'clip.restoreFailed', 'send.enterTooLate')
            $step = 0
            foreach ($mode in @('throw', 'unknown', 'confirmed')) {
                foreach ($jsonMode in @($false, $true)) {
                    $step++
                    $f = New-FakeSendProvider
                    $f.Now = $f.Now.AddSeconds($step * 120)
                    if ($mode -eq 'throw') {
                        $f.Provider.OpenRoom = {
                            param($r, $c)
                            foreach ($wk in @('export.tempFileLeft', 'export.strayWindow', 'clip.restoreFailed', 'send.enterTooLate')) {
                                Add-KitWarning -Warning (Get-Msg -Key $wk) -Key $wk
                            }
                            throw (New-KitError -Key 'send.alreadyOpen' -ExitCode 2)
                        }
                    }
                    else {
                        $script:k077VerifyRet = ($mode -eq 'confirmed')
                        $f.Provider.VerifySent = {
                            param($r, $t, $a, $s, $b)
                            foreach ($wk in @('export.tempFileLeft', 'export.strayWindow', 'clip.restoreFailed', 'send.enterTooLate')) {
                                Add-KitWarning -Warning (Get-Msg -Key $wk) -Key $wk
                            }
                            return $script:k077VerifyRet
                        }
                    }
                    $argv = @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "k077a-wok-$mode-$jsonMode")
                    $cap = Invoke-K077Send -Argv $argv -Provider $f.Provider -JsonMode $jsonMode
                    $cap.Code | Should Be $(if ($mode -eq 'confirmed') { 0 } else { 2 })
                    $list = if ($jsonMode) { @($cap.Json.warnings) } else { @($cap.Lines) }
                    foreach ($wk in $warnKeys) { ($list -ccontains (Get-Msg -Key $wk)) | Should Be $true }
                    ($list -ccontains (Get-Msg -Key 'send.afterAttempt.unknownWarning')) | Should Be $false
                    Save-SendUnresolved -Entries @()
                }
            }
        }
    }

    It '미등록·키 없는 경고는 버리지 않고 예외 경로와 결과 불명 반환 경로의 사람 화면·JSON 양쪽에 고정 경고를 정확히 1회만 낸다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'k077a-warn-unk.txt'
            [System.IO.File]::WriteAllText($msgFile, '미등록경고시험', (New-Object System.Text.UTF8Encoding($false)))
            $fallback = Get-Msg -Key 'send.afterAttempt.unknownWarning'
            $allowed = Get-Msg -Key 'clip.restoreFailed'
            $step = 0
            foreach ($mode in @('throw', 'unknown', 'confirmed')) {
                foreach ($jsonMode in @($false, $true)) {
                    $step++
                    $f = New-FakeSendProvider
                    $f.Now = $f.Now.AddSeconds($step * 120)
                    if ($mode -eq 'throw') {
                        $f.Provider.OpenRoom = {
                            param($r, $c)
                            Add-KitWarning -Warning (Get-Msg -Key 'clip.restoreFailed') -Key 'clip.restoreFailed'
                            Add-KitWarning -Warning '미등록 경고 A: 다시 실행하세요' -Key 'custom.warnA'
                            Add-KitWarning -Warning '키 없는 경고 B: 다시 시도하세요'
                            throw (New-KitError -Key 'send.alreadyOpen' -ExitCode 2)
                        }
                    }
                    else {
                        $script:k077VerifyRet = ($mode -eq 'confirmed')
                        $f.Provider.VerifySent = {
                            param($r, $t, $a, $s, $b)
                            Add-KitWarning -Warning (Get-Msg -Key 'clip.restoreFailed') -Key 'clip.restoreFailed'
                            Add-KitWarning -Warning '미등록 경고 A: 다시 실행하세요' -Key 'custom.warnA'
                            Add-KitWarning -Warning '키 없는 경고 B: 다시 시도하세요'
                            return $script:k077VerifyRet
                        }
                    }
                    $argv = @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "k077a-wunk-$mode-$jsonMode")
                    $cap = Invoke-K077Send -Argv $argv -Provider $f.Provider -JsonMode $jsonMode
                    $cap.Code | Should Be $(if ($mode -eq 'confirmed') { 0 } else { 2 })
                    $list = if ($jsonMode) { @($cap.Json.warnings) } else { @($cap.Lines) }
                    ($list -ccontains $allowed) | Should Be $true
                    (@($list | Where-Object { $_ -ceq $fallback })).Count | Should Be 1
                    (($list -join "`n") -match '미등록 경고 A|키 없는 경고 B') | Should Be $false
                    Save-SendUnresolved -Entries @()
                }
            }
        }
    }

    It 'Add-KitWarning 은 -Key 생략 하위 호환을 유지하고 같은 글이라도 키·글 쌍을 보존하며 기존 목록은 글 중복만 제거한다' {
        Clear-KitWarnings
        try {
            $sameText = Get-Msg -Key 'clip.restoreFailed'
            Add-KitWarning -Warning $sameText -Key 'custom.unlisted'
            Add-KitWarning -Warning $sameText -Key 'clip.restoreFailed'
            Add-KitWarning -Warning $sameText -Key 'clip.restoreFailed'
            Add-KitWarning -Warning '키 없는 경고'
            @(Get-KitWarnings).Count | Should Be 2
            $entries = @(Get-KitWarningEntries)
            $entries.Count | Should Be 3
            $entries[0].Key | Should Be 'custom.unlisted'
            $entries[1].Key | Should Be 'clip.restoreFailed'
            $entries[2].Key | Should Be ''
            # 번호 저장 뒤 허용 경고는 미등록 키가 먼저 같은 글로 들어왔어도 숨겨지지 않는다.
            $afterList = @(Get-SendAfterAttemptWarnings)
            ($afterList -ccontains $sameText) | Should Be $true
            ($afterList -ccontains (Get-Msg -Key 'send.afterAttempt.unknownWarning')) | Should Be $true
        }
        finally { Clear-KitWarnings }
    }

    It '경고가 0개인 성공(preview·confirmed)과 실패(throw·unknown) JSON 원문에는 warnings 가 빈 배열([])로 직렬화된다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'k077a-nowarn.txt'
            [System.IO.File]::WriteAllText($msgFile, '경고없음시험', (New-Object System.Text.UTF8Encoding($false)))
            $step = 0
            foreach ($case in @('preview', 'confirmed', 'unknown', 'throw')) {
                $step++
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddSeconds($step * 120)
                if ($case -eq 'confirmed') { $f.Verify = $true }
                elseif ($case -eq 'unknown') { $f.Verify = $false }
                elseif ($case -eq 'throw') { $f.OpenThrows = New-KitError -Key 'send.alreadyOpen' -ExitCode 2 }
                $argv = if ($case -eq 'preview') {
                    @('--room', '테스트방', '--file', $msgFile, '--dry-run')
                }
                else {
                    @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "k077a-nw-$case")
                }
                $cap = Invoke-K077Send -Argv $argv -Provider $f.Provider -JsonMode $true
                $cap.Lines[0] | Should Match '"warnings":\[\]'
                Save-SendUnresolved -Entries @()
            }
        }
    }

    It '번호 저장 뒤 저장 창 멈춤(save-dialog-missing 등 Stop-Export 짧은 코드)은 --stdin 여부와 관계없이 사람 화면과 JSON 모두 export.stopped 원인을 유지한다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'k077a-expstop.txt'
            [System.IO.File]::WriteAllText($msgFile, '저장창멈춤시험', (New-Object System.Text.UTF8Encoding($false)))
            $stopMsg = Get-Msg -Key 'export.stopped' -FormatArgs @('save-dialog-missing')
            $step = 0
            foreach ($jsonMode in @($false, $true)) {
                foreach ($useStdin in @($false, $true)) {
                    $step++
                    $f = New-FakeSendProvider
                    $f.Now = $f.Now.AddSeconds($step * 120)
                    $err = New-Object KakaoKitException $stopMsg, 2
                    $err.Data['kitReason'] = 'save-dialog-missing'
                    $f.OpenThrows = $err
                    $attempt = "k077a-exp-$jsonMode-$useStdin"
                    if ($useStdin) {
                        function Test-InputRedirected { return $true }
                        function Open-SendInputStream { return (New-Object System.IO.MemoryStream (,[System.Text.Encoding]::UTF8.GetBytes('저장창멈춤본문'))) }
                        $cap = Invoke-K077Send -Argv @('--room', '테스트방', '--stdin', '--yes', '--attempt-id', $attempt) -Provider $f.Provider -JsonMode $jsonMode
                    }
                    else {
                        $cap = Invoke-K077Send -Argv @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', $attempt) -Provider $f.Provider -JsonMode $jsonMode
                    }
                    $cap.Code | Should Be 2
                    $text = if ($jsonMode) { [string]$cap.Json.error } else { $cap.Lines -join "`n" }
                    $text | Should Match ([regex]::Escape($stopMsg))
                    $text | Should Match ([regex]::Escape((Get-Msg -Key 'send.afterAttempt')))
                    Save-SendUnresolved -Entries @()
                }
            }
        }
    }
}

Describe 'Send 상태 손상 방어와 입력·해제 경계 시험 (K-088)' {
    It 'Read-SendState rejects malformed JSON shapes with send.stateUnusable' {
        $tmpHome = Join-Path $env:TEMP ('kakao-k088-st-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $tmpHome | Out-Null
        $oldHome = $env:KAKAO_KIT_HOME
        try {
            $env:KAKAO_KIT_HOME = $tmpHome
            $statePath = Get-SendStatePath; New-Item -ItemType Directory -Force -Path (Split-Path -Parent $statePath) | Out-Null
            $badPayloads = @(
                '[]',
                '{}',
                '{"lastAttemptUtc":123,"attempts":[]}',
                '{"lastAttemptUtc":null,"attempts":"not-array"}',
                '{"lastAttemptUtc":null,"attempts":[{"id":""}]}',
                '{"lastAttemptUtc":null,"attempts":[{"id":"a1","extra":1}]}',
                '{"lastAttemptUtc":null,"attempts":[{"id":"a1","key":"k"}]}'
            )
            foreach ($payload in $badPayloads) {
                [System.IO.File]::WriteAllText($statePath, $payload, [System.Text.UTF8Encoding]::new($false))
                $caught = $null
                try { [void](Read-SendState) } catch [KakaoKitException] { $caught = $_.Exception }
                $caught | Should Not BeNullOrEmpty
                $caught.ExitCode | Should Be 2
                [string]$caught.Data['kitReason'] | Should BeExactly 'send.stateUnusable'
            }
        }
        finally {
            if ($null -eq $oldHome) { Remove-Item Env:KAKAO_KIT_HOME -ErrorAction SilentlyContinue } else { $env:KAKAO_KIT_HOME = $oldHome }
            Remove-Item -Recurse -Force $tmpHome -ErrorAction SilentlyContinue
        }
    }

    It 'Read-SendUnresolved rejects malformed JSON shapes and duplicate marks with send.stateUnusable' {
        $tmpHome = Join-Path $env:TEMP ('kakao-k088-unr-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Force -Path $tmpHome | Out-Null
        $oldHome = $env:KAKAO_KIT_HOME
        try {
            $env:KAKAO_KIT_HOME = $tmpHome
            $unrPath = Get-SendUnresolvedPath; New-Item -ItemType Directory -Force -Path (Split-Path -Parent $unrPath) | Out-Null
            $roomHex = 'a' * 64
            $mark1 = 'b' * 32
            $at = '2026-12-17T00:00:00.0000000Z'
            $badPayloads = @(
                '[]',
                '{"unresolved":[],"schemaVersion":1}',
                '{"schemaVersion":2,"unresolved":[]}',
                '{"schemaVersion":1,"unresolved":"bad"}',
                '{"schemaVersion":1,"unresolved":["str"]}',
                ('{"schemaVersion":1,"unresolved":[{"id":"a1","room":"' + $roomHex + '","mark":"' + $mark1 + '","at":"' + $at + '"}]}'),
                ('{"schemaVersion":1,"unresolved":[{"id":"bad space","room":"' + $roomHex + '","at":"' + $at + '","mark":"' + $mark1 + '"}]}'),
                ('{"schemaVersion":1,"unresolved":[{"id":"a1","room":"nothex","at":"' + $at + '","mark":"' + $mark1 + '"}]}'),
                ('{"schemaVersion":1,"unresolved":[{"id":"a1","room":"' + $roomHex + '","at":"2026-12-17","mark":"' + $mark1 + '"}]}'),
                ('{"schemaVersion":1,"unresolved":[{"id":"a1","room":"' + $roomHex + '","at":"' + $at + '","mark":"short"}]}'),
                ('{"schemaVersion":1,"unresolved":[{"id":"a1","room":"' + $roomHex + '","at":"' + $at + '","mark":"' + $mark1 + '"},{"id":"a2","room":"' + $roomHex + '","at":"' + $at + '","mark":"' + $mark1 + '"}]}')
            )
            foreach ($payload in $badPayloads) {
                [System.IO.File]::WriteAllText($unrPath, $payload, [System.Text.UTF8Encoding]::new($false))
                $caught = $null
                try { [void](Read-SendUnresolved) } catch [KakaoKitException] { $caught = $_.Exception }
                $caught | Should Not BeNullOrEmpty
                $caught.ExitCode | Should Be 2
                [string]$caught.Data['kitReason'] | Should BeExactly 'send.stateUnusable'
            }
        }
        finally {
            if ($null -eq $oldHome) { Remove-Item Env:KAKAO_KIT_HOME -ErrorAction SilentlyContinue } else { $env:KAKAO_KIT_HOME = $oldHome }
            Remove-Item -Recurse -Force $tmpHome -ErrorAction SilentlyContinue
        }
    }

    It 'Read-SendStdin timeout, Read-SendTextFile over-8KB too big, and ConvertFrom-SendResolveArgv invalid args fail with exit 1' {
        . (Join-Path $PSScriptRoot '..\src\lib\SendCommand.ps1')
        # 1) stdin timeout
        $server = New-Object System.IO.Pipes.AnonymousPipeServerStream ([System.IO.Pipes.PipeDirection]::Out)
        $client = New-Object System.IO.Pipes.AnonymousPipeClientStream ([System.IO.Pipes.PipeDirection]::In, $server.GetClientHandleAsString())
        try {
            $caughtStdin = $null
            try { [void](Read-SendStdin -Stream $client) } catch [KakaoKitException] { $caughtStdin = $_.Exception }
            $caughtStdin | Should Not BeNullOrEmpty
            $caughtStdin.ExitCode | Should Be 1
            [string]$caughtStdin.Data['kitReason'] | Should BeExactly 'send.stdinInvalid'
        }
        finally {
            $client.Dispose()
            $server.Dispose()
        }

        # 2) file too big (> 8KB)
        $bigFile = Join-Path $env:TEMP ('kakao-k088-big-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.txt')
        try {
            [System.IO.File]::WriteAllBytes($bigFile, ([byte[]]::new(8193)))
            $caughtFile = $null
            try { [void](Read-SendTextFile -Path $bigFile) } catch [KakaoKitException] { $caughtFile = $_.Exception }
            $caughtFile | Should Not BeNullOrEmpty
            $caughtFile.ExitCode | Should Be 1
            [string]$caughtFile.Data['kitReason'] | Should BeExactly 'send.fileInvalid'
        }
        finally {
            Remove-Item -LiteralPath $bigFile -ErrorAction SilentlyContinue
        }

        # 3) send.resolveArgInvalid
        foreach ($badArgv in @(@('--bogus'), @('--room'), @('--human'), @('--room', '--human'))) {
            $caughtRes = $null
            try { [void](ConvertFrom-SendResolveArgv -Argv $badArgv) } catch [KakaoKitException] { $caughtRes = $_.Exception }
            $caughtRes | Should Not BeNullOrEmpty
            $caughtRes.ExitCode | Should Be 1
            [string]$caughtRes.Data['kitReason'] | Should BeExactly 'send.resolveArgInvalid'
        }
    }
}


# 방 재순환(기준 내보내기가 남긴 완료 창): 가짜 창 모형. 메인 창 10, 첫 방 창 20, 다시 연 방 창 30, 완료 창 500(방 창 20 소유). 시계는 쉼으로만 흐른다.
# 닫기(CloseRoom)가 통하면 방 창과 그 소유 완료 창이 함께 사라진다(실제 카카오톡에서 눈으로 확인한 동작). 키·클릭 함정은 따로 없고, 키는 PasteEnter 호출 수로 센다.
function New-RecycleFake {
    param([bool]$Popup = $true, [string]$PopupTitle = '', [long]$PopupOwner = 20, [bool]$CloseWorks = $true, [bool]$ReopenByKit = $true, [bool]$SecondOpenThrows = $false, [bool]$PopupBeforeBaseline = $false, [bool]$Readers = $true, [bool]$FirstByKit = $true)
    $f = New-FakeSendProvider
    $f.OpenedByKit = $FirstByKit
    $f.Verify = $true
    $r = @{ Ms = 0; Opens = 0; Wins = (New-Object System.Collections.ArrayList); CloseWorks = $CloseWorks
        # 숨은 창(보이는 목록에는 없지만 전체 목록에는 있음), 전체 목록 읽기 실패, 사람 손, 프로세스 번호·맨 앞 창의 호출 횟수, 닫은 뒤 시계 점프를 시험이 정한다.
        Hidden = (New-Object System.Collections.ArrayList); AllThrows = $false; AllThrowsAfterClose = $false; HideOnClose = $false; Touched = $false
        PidCalls = 0; PidFlipAt = 0; PidFirstThrows = $false; FrontCalls = 0; FrontChangeAt = 0; JumpOnClose = 0; PopupHiddenFromAll = $false; AllCalls = 0; AllThrowsFrom = 0; GoneAtMs = 0; PopNotVisible = $false }
    [void]$r.Wins.Add([long]10)
    $f.R = $r
    $f.Provider.OpenRoom = { param($name, $caller)
        $r.Opens++
        [void]$f.Calls.Add(('Open:{0}:{1}' -f $name, $caller))
        if ($r.Opens -eq 2 -and $SecondOpenThrows) { throw (New-Object KakaoKitException -ArgumentList @('open timeout', 3)) }
        $h = if ($r.Opens -eq 1) { 20 } else { 30 }
        [void]$r.Wins.Add([long]$h)
        if ($r.Opens -eq 1 -and $PopupBeforeBaseline) { [void]$r.Wins.Add([long]500) }
        [pscustomobject]@{ Hwnd = $h; Title = $name; OpenedByKit = $(if ($r.Opens -eq 1) { $FirstByKit } else { $ReopenByKit }) } }.GetNewClosure()
    $f.Provider.CloseRoom = { param($opened)
        [void]$f.Calls.Add(('Close:{0}' -f $opened.Hwnd))
        if ($f.CloseThrows) { throw 'close failed' }
        if ($r.JumpOnClose -gt 0) { $r.Ms += $r.JumpOnClose }
        if ($r.AllThrowsAfterClose) { $r.AllThrows = $true }
        if ($r.HideOnClose) { $r.Wins.Remove([long]$opened.Hwnd); [void]$r.Hidden.Add([long]$opened.Hwnd); return }
        if ($r.CloseWorks) { $r.Wins.Remove([long]$opened.Hwnd); if ([long]$opened.Hwnd -eq 20) { $r.Wins.Remove([long]500) } } }.GetNewClosure()
    $f.OnBaseline = { if ($Popup -and -not $PopupBeforeBaseline) { [void]$r.Wins.Add([long]500) } }.GetNewClosure()
    $f.Provider.NewKeyTimer = { [void]$f.Calls.Add('KeyTimer'); [pscustomobject]@{ Elapsed = [timespan]::Zero } }.GetNewClosure()
    if ($Readers) {
        $f.Provider.Windows = { @($r.Wins | Where-Object { -not ($r.PopNotVisible -and $_ -eq 500) } | ForEach-Object { [pscustomobject]@{ Hwnd = [long]$_; Title = $(if ($_ -eq 20 -or $_ -eq 30) { '테스트방' } else { '' }) } }) }.GetNewClosure()
        $f.Provider.AllWindows = { $r.AllCalls++; if ($r.AllThrows -or ($r.AllThrowsFrom -gt 0 -and $r.AllCalls -ge $r.AllThrowsFrom)) { throw 'enum failed' }; if ($r.GoneAtMs -gt 0 -and $r.Ms -ge $r.GoneAtMs) { $r.Wins.Remove([long]20); $r.Wins.Remove([long]500) }; @(@($r.Wins) + @($r.Hidden) | Where-Object { -not ($r.PopupHiddenFromAll -and $_ -eq 500) } | ForEach-Object { [pscustomobject]@{ Hwnd = [long]$_ } }) }.GetNewClosure()
        $f.Provider.InputUntouched = { [void]$f.Calls.Add('Untouched'); -not $r.Touched }.GetNewClosure()
        $f.Provider.FrontInfo = {
            $r.FrontCalls++
            if ($r.Wins -contains [long]500) { if ($r.FrontChangeAt -gt 0 -and $r.FrontCalls -ge $r.FrontChangeAt) { return [pscustomobject]@{ Hwnd = [long]501; ProcessId = 100; ProcessName = 'KakaoTalk'; Class = 'EVA_Window_Dblclk'; Title = ''; Width = 300; Height = 227; Owner = $PopupOwner } }
                return [pscustomobject]@{ Hwnd = [long]500; ProcessId = 100; ProcessName = 'KakaoTalk'; Class = 'EVA_Window_Dblclk'; Title = $PopupTitle; Width = 300; Height = 227; Owner = $PopupOwner } }
            $room = if ($r.Wins -contains [long]30) { 30 } else { 20 }
            [pscustomobject]@{ Hwnd = [long]$room; ProcessId = 100; ProcessName = 'KakaoTalk'; Class = 'EVA_Window_Dblclk'; Title = '테스트방'; Width = 400; Height = 600; Owner = 0 } }.GetNewClosure()
        $f.Provider.RoomPid = { param($h) $r.PidCalls++; if ($r.PidFirstThrows -and $r.PidCalls -eq 1) { throw 'pid unreadable' }; if ($r.PidFlipAt -gt 0 -and $r.PidCalls -ge $r.PidFlipAt) { 101 } else { 100 } }.GetNewClosure()
        $f.Provider.MainHwnd = { [long]10 }
        $f.Provider.NowMs = { $r.Ms }.GetNewClosure()
        $f.Provider.Sleep = { param($ms) $r.Ms += [int]$ms }.GetNewClosure()
    }
    return $f
}
function Get-RecycleSeq($f) { return (@($f.Calls | Where-Object { $_ -match '^(Open|Baseline|Close|ReadInput|Confirm|Focus|KeyTimer|PasteEnter|Verify)' }) -join ' | ') }
function Get-RecycleLog { return @([System.IO.File]::ReadAllLines((Join-Path (Get-KitPaths).LogsDir 'kakao.log'), [System.Text.Encoding]::UTF8)) }
function Invoke-RecycleSend($f, [string]$Caller = 'human') {
    Set-TestRooms @((New-TestRoom '테스트방' -AiSend $true -NoDraft $true))
    $p = @{ Room = '테스트방'; Text = 'hi'; Yes = $true; Caller = $Caller; Provider = $f.Provider }
    if ($Caller -eq 'ai') { $p.AttemptId = 'ai-recycle-0001' }
    $err = $null; $res = $null
    try { $res = Send-KakaoMessage @p } catch { $err = $_.Exception }
    return [pscustomobject]@{ Error = $err; Result = $res }
}

Describe 'Send: 방 한 번 재순환 (기준 내보내기가 남긴 완료 창, K-100)' {
    It 'a leftover completion window owned by the kit-opened room: closes that room once, reopens it, re-checks the box, then focus, timer and keys, in this order' {
        Use-TempHome {
            $f = New-RecycleFake
            $o = Invoke-RecycleSend $f
            $o.Error | Should BeNullOrEmpty
            $o.Result.Status | Should Be 'unknown'
            Get-RecycleSeq $f | Should Be 'Open:테스트방:human | ReadInput | Confirm:테스트방 | Baseline:테스트방 | Close:20 | Open:테스트방:human | ReadInput | Confirm:테스트방 | Focus:30:테스트방 | ReadInput | KeyTimer | PasteEnter:30:테스트방 | Verify | Close:30'
        }
    }

    It 'the 25 second key timer starts only after the reopened room passed focus and the final box re-read (never before the recycle)' {
        Use-TempHome {
            $f = New-RecycleFake
            [void](Invoke-RecycleSend $f)
            $calls = @($f.Calls)
            $timer = [array]::IndexOf($calls, 'KeyTimer')
            $closeOld = [array]::IndexOf($calls, 'Close:20')
            $focus = [array]::IndexOf($calls, 'Focus:30:테스트방')
            $closeOld | Should BeGreaterThan -1
            $focus | Should BeGreaterThan $closeOld
            $timer | Should BeGreaterThan $focus
            @($calls | Where-Object { $_ -eq 'KeyTimer' }).Count | Should Be 1
        }
    }

    It 'recycles at most once and never closes the same room window twice (the old window is not closed again at the end)' {
        Use-TempHome {
            $f = New-RecycleFake
            [void](Invoke-RecycleSend $f)
            $f.R.Opens | Should Be 2
            @($f.Calls | Where-Object { $_ -eq 'Close:20' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -eq 'Close:30' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
        }
    }

    It 'the baseline list is read once, before the recycle, and the same list is handed to the check (a message that arrived in between makes it unknown, never confirmed)' {
        Use-TempHome {
            $f = New-RecycleFake
            $f.Baseline = @([pscustomobject]@{ Marker = 'old' })
            $f.Verify = $false
            $o = Invoke-RecycleSend $f
            $o.Result.Status | Should Be 'unknown'
            @($f.Calls | Where-Object { $_ -like 'Baseline:*' }).Count | Should Be 1
            @($f.VerifyBaseline).Count | Should Be 1
            @($f.VerifyBaseline)[0].Marker | Should Be 'old'
        }
    }

    It 'a person is asked "is the box empty" again for the reopened room, and a "no" stops with no key' {
        Use-TempHome {
            $f = New-RecycleFake
            [void](Invoke-RecycleSend $f)
            @($f.Calls | Where-Object { $_ -like 'Confirm:*' }).Count | Should Be 2
            $f2 = New-RecycleFake
            $f2.Now = $f.Now.AddSeconds(300)
            $answers = New-Object System.Collections.ArrayList
            $f2.Provider.ConfirmInputEmpty = { param($title) [void]$f2.Calls.Add(('Confirm:{0}' -f $title)); [void]$answers.Add(1); if ($answers.Count -eq 1) { $true } else { $false } }.GetNewClosure()
            $o = Invoke-RecycleSend $f2
            $o.Error.ExitCode | Should Be 2
            [string]$o.Error.Data['kitReason'] | Should Be 'send.draftNotConfirmed'
            @($f2.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            @($f2.Calls | Where-Object { $_ -like 'Focus:*' }).Count | Should Be 0
            @($f2.Calls | Where-Object { $_ -eq 'Close:30' }).Count | Should Be 1
        }
    }

    It 'a draft found in the reopened room stops with no key and the reopened (kit-opened) room is closed' {
        Use-TempHome {
            $f = New-RecycleFake
            $reads = New-Object System.Collections.ArrayList
            $f.Provider.ReadInputState = { param($hwnd, $title) [void]$f.Calls.Add('ReadInput'); [void]$reads.Add(1); if ($reads.Count -eq 2) { 'draft' } else { 'empty' } }.GetNewClosure()
            $o = Invoke-RecycleSend $f
            [string]$o.Error.Data['kitReason'] | Should Be 'send.draftFound'
            $o.Error.ExitCode | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -like 'Focus:*' }).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -eq 'Close:30' }).Count | Should Be 1
        }
    }

    It 'when the room window or its completion window is still there after the close, it stops with exit 8 and sends no message key' {
        Use-TempHome {
            $f = New-RecycleFake -CloseWorks $false
            $o = Invoke-RecycleSend $f
            $o.Error.ExitCode | Should Be 8
            [string]$o.Error.Data['kitFocusSite'] | Should Be 'send-recycle'
            [string]$o.Error.Data['kitPopupEnd'] | Should Be 'stillOpen'
            $f.R.Opens | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Focus:*' -or $_ -eq 'KeyTimer' }).Count | Should Be 0
            $f.R.Ms | Should BeGreaterThan 4999
        }
    }

    It 'a close that throws is the same as a window that did not go away: exit 8, no message key, no second open' {
        Use-TempHome {
            $f = New-RecycleFake -CloseWorks $false
            $f.CloseThrows = $true
            $o = Invoke-RecycleSend $f
            $o.Error.ExitCode | Should Be 8
            $f.R.Opens | Should Be 1
            [string]$o.Error.Data['kitPopupEnd'] | Should Be 'closeFailed'
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
        }
    }

    It 'when opening again fails it stops with exit 8 (openFailed), sends no message key, and does not touch any other window' {
        Use-TempHome {
            $f = New-RecycleFake -SecondOpenThrows $true
            $o = Invoke-RecycleSend $f
            $o.Error.ExitCode | Should Be 8
            [string]$o.Error.Data['kitPopupEnd'] | Should Be 'openFailed'
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Focus:*' }).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
        }
    }

    It 'if the reopened window turns out not to be opened by the kit, it is not closed and no key is sent (already-open stop)' {
        Use-TempHome {
            $f = New-RecycleFake -ReopenByKit $false
            $o = Invoke-RecycleSend $f
            [string]$o.Error.Data['kitReason'] | Should Be 'send.alreadyOpen'
            $o.Error.ExitCode | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Focus:*' }).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -eq 'Close:30' }).Count | Should Be 0
        }
    }

    It 'a room that a person had already opened is never recycled (it is not closed; the send stops with no key as before)' {
        Use-TempHome {
            $f = New-RecycleFake -FirstByKit $false
            $o = Invoke-RecycleSend $f
            [string]$o.Error.Data['kitReason'] | Should Be 'send.alreadyOpen'
            $f.R.Opens | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'Close:*' -or $_ -like 'Baseline:*' -or $_ -like 'PasteEnter:*' }).Count | Should Be 0
        }
    }

    It 'no recycle when there is no completion window in front: the normal path with one open and one final close' {
        Use-TempHome {
            $f = New-RecycleFake -Popup $false
            $o = Invoke-RecycleSend $f
            $o.Result.Status | Should Be 'confirmed'
            $f.R.Opens | Should Be 1
            Get-RecycleSeq $f | Should Be 'Open:테스트방:human | ReadInput | Confirm:테스트방 | Baseline:테스트방 | Focus:20:테스트방 | ReadInput | KeyTimer | PasteEnter:20:테스트방 | Verify | Close:20'
        }
    }

    It 'no recycle for a small window that is not a fresh one owned by this room: other owner, owned by the main window, no owner, a title, already there before the baseline' {
        Use-TempHome {
            foreach ($case in @(
                    @{ Owner = 99 }, @{ Owner = 10 }, @{ Owner = 0 }, @{ Title = '알림' }, @{ Before = $true })) {
                $owner = if ($case.ContainsKey('Owner')) { [long]$case.Owner } else { [long]20 }
                $title = if ($case.ContainsKey('Title')) { [string]$case.Title } else { '' }
                $before = $case.ContainsKey('Before')
                $f = New-RecycleFake -PopupOwner $owner -PopupTitle $title -PopupBeforeBaseline $before
                $script:caseNo++
                $f.Now = ([datetime]::SpecifyKind([datetime]'2026-11-13T09:00:00', [System.DateTimeKind]::Utc)).AddSeconds(300 * $script:caseNo)
                # 앞에 방 창이 없는 이 모형에서 입력란 확인은 popup 이 맨 앞이라 실패할 수 있다: 여기서는 재순환이 없었는지(열기 1번, 키 0)만 본다.
                $f.Provider.FocusInput = { param($hwnd, $t) [void]$f.Calls.Add(('Focus:{0}:{1}' -f $hwnd, $t)) }.GetNewClosure()
                [void](Invoke-RecycleSend $f)
                $f.R.Opens | Should Be 1
                @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            }
        }
    }

    It 'a provider without the window readers keeps the old behaviour (no recycle)' {
        Use-TempHome {
            $f = New-RecycleFake -Readers $false
            $o = Invoke-RecycleSend $f
            $o.Result.Status | Should Be 'confirmed'
            $f.R.Opens | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
        }
    }

    It 'the key calls are unchanged by a recycle: exactly one paste call, the same one a normal send makes, and none before the final check' {
        Use-TempHome {
            $f = New-RecycleFake
            [void](Invoke-RecycleSend $f)
            $keyCalls = @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' })
            $keyCalls.Count | Should Be 1
            @($f.Bodies).Count | Should Be 1
            $f.Bodies[0] | Should Be 'hi'
        }
    }

    It 'the log keeps only the attempt, the result and the milliseconds for the recycle (no room name, no title, no text)' {
        Use-TempHome {
            $f = New-RecycleFake
            [void](Invoke-RecycleSend $f)
            $lines = @(Get-RecycleLog | Where-Object { $_ -match 'recycle' })
            $lines.Count | Should Be 2
            @($lines | Where-Object { $_ -match 'recycle start' }).Count | Should Be 1
            @($lines | Where-Object { $_ -match 'recycle result=ok ms=\d+' }).Count | Should Be 1
            @($lines | Where-Object { $_ -match '테스트방|hi' }).Count | Should Be 0
        }
    }

    It 'the stop log names the result (stillOpen) and the site, still without the room name' {
        Use-TempHome {
            $f = New-RecycleFake -CloseWorks $false
            [void](Invoke-RecycleSend $f)
            $log = Get-RecycleLog
            @($log | Where-Object { $_ -match 'recycle result=stillOpen ms=\d+' }).Count | Should Be 1
            @($log | Where-Object { $_ -match 'stopped exit=8 .*site=send-recycle.*end=stillOpen' }).Count | Should Be 1
            @($log | Where-Object { $_ -match 'recycle' -and (($_ -split ' \| ')[4]) -match '테스트방' }).Count | Should Be 0
            @($log | Where-Object { $_ -match 'recycle result' -and $_ -match '테스트방' }).Count | Should Be 0
        }
    }

    It 'the AI caller recycles the same way (same checks; the box is known to be draft-free)' {
        Use-TempHome {
            $f = New-RecycleFake
            $o = Invoke-RecycleSend $f 'ai'
            $o.Result.Status | Should Be 'unknown'
            $f.R.Opens | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'Confirm:*' }).Count | Should Be 0
        }
    }

    It 'a real input-focus stop through Send (popup stays 30 s) writes site, tries, popup, size, owner, roomEnabled, popupMs, raised and end on the single stop log line, with no room name or title in the reason' {
        Use-TempHome {
            . (Join-Path $kitLibDir 'Foreground.ps1')
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $script:pc = @{ Ms = 0; Raises = 0 }
            $script:popupWin = [pscustomobject]@{ Hwnd = [long]500; ProcessId = 100; ProcessName = 'KakaoTalk'; Class = 'EVA_Window_Dblclk'; Title = ''; Width = 300; Height = 227; Owner = [long]20 }
            $script:focusProv = @{
                Raise          = { param($hwnd, $title) $script:pc.Raises++; $false }
                WaitForeground = { param($hwnd) }
                WaitIdle       = { }
                HasFocus       = { param($hwnd) $false }
                FrontInfo      = { $script:popupWin }
                RoomPid        = { param($hwnd) 100 }
                MainHwnd       = { [long]10 }
                RoomEnabled    = { param($hwnd) $false }
                NowMs          = { [long]$script:pc.Ms }
                Sleep          = { param($ms) $script:pc.Ms += [int]$ms }
            }
            $f = New-FakeSendProvider
            $f.Provider.FocusInput = { param($hwnd, $title) [void](Confirm-InputFocus -Hwnd ([long]$hwnd) -Title $title -Provider $script:focusProv) }
            $script:KitNonInteractive = $true
            try { $e = Get-ThrownError { Send-KakaoMessage -Caller 'ai' -Room '테스트방' -Text 'hi' -Yes $true -AttemptId 'popup-log-1' -Provider $f.Provider } }
            finally { $script:KitNonInteractive = $false }
            $e.ExitCode | Should Be 8
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
            $line = @(Get-RecycleLog | Where-Object { $_ -match 'stopped exit=8' })
            $line.Count | Should Be 1
            $line[0] | Should Match 'reason=send\.focusRequired site=input-focus-popup tries=3 popup=EVA_Window_Dblclk size=300x227 owner=room roomEnabled=0 popupMs=\d+ raised=0 end=timeout'
            ($line[0] -split 'stopped exit=8', 2)[1] | Should Not Match '테스트방'
        }
    }

    It 'before the close, an uncertain old room stops with exit 8, sends no key, and no close request at all goes to it (not from the recycle, not from the final cleanup)' {
        Use-TempHome {
            $cases = @(
                @{ Name = 'pid changed'; Set = { param($r) $r.PidFlipAt = 3 } },
                @{ Name = 'pid unreadable at binding'; Set = { param($r) $r.PidFirstThrows = $true } },
                @{ Name = 'hand on the input'; Set = { param($r) $r.Touched = $true } },
                @{ Name = 'window list unreadable'; Set = { param($r) $r.AllThrowsFrom = 2 } },
                @{ Name = 'completion window not in the full list'; Set = { param($r) $r.PopupHiddenFromAll = $true } }
            )
            $i = 0
            foreach ($c in $cases) {
                $i++
                $f = New-RecycleFake
                $f.Now = $f.Now.AddSeconds(300 * $i)
                & $c.Set $f.R
                $o = Invoke-RecycleSend $f
                $o.Error.ExitCode | Should Be 8
                [string]$o.Error.Data['kitPopupEnd'] | Should Be 'unsafe'
                $f.R.Opens | Should Be 1
                @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Focus:*' -or $_ -eq 'KeyTimer' }).Count | Should Be 0
                # 거절한 경로는 닫기 요청을 한 번도 보내지 않는다(마지막 정리도 같은 방을 닫지 않는다).
                @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 0
            }
        }
    }

    It 'a completion window that changed in front just before the close stops with exit 8 and no key (the recycle never closes on a different picture)' {
        Use-TempHome {
            $unsafe = 0
            foreach ($n in 1..14) {
                $f = New-RecycleFake
                $f.Now = $f.Now.AddSeconds(300 * $n)
                $f.R.FrontChangeAt = $n
                $o = Invoke-RecycleSend $f
                @($f.Calls | Where-Object { $_ -eq 'Close:20' }).Count | Should BeLessThan 2
                @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should BeLessThan 2
                if ($f.R.Opens -eq 1 -and $null -ne $o.Error -and [string]$o.Error.Data['kitPopupEnd'] -eq 'unsafe') {
                    $unsafe++
                    $o.Error.ExitCode | Should Be 8
                    @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 0
                }
            }
            $unsafe | Should BeGreaterThan 0
        }
    }

    It 'a close request that fails is sent once: no polling, no reopen, and the final cleanup does not send a second close to the old window' {
        Use-TempHome {
            $f = New-RecycleFake
            $f.CloseThrows = $true
            $o = Invoke-RecycleSend $f
            $o.Error.ExitCode | Should Be 8
            @($f.Calls | Where-Object { $_ -eq 'Close:20' }).Count | Should Be 1
            $f.R.Opens | Should Be 1
            $f.R.Ms | Should BeLessThan 100
        }
    }

    It 'a window that is only hidden after the close, a failed window enumeration, or a close that finished after the deadline is NOT "both closed": exit 8, no reopen, no second close' {
        Use-TempHome {
            $cases = @(
                @{ Name = 'hidden'; Set = { param($r) $r.HideOnClose = $true } },
                @{ Name = 'enumeration fails'; Set = { param($r) $r.AllThrowsAfterClose = $true } },
                @{ Name = 'late'; Set = { param($r) $r.JumpOnClose = 600000 } }
            )
            $i = 0
            foreach ($c in $cases) {
                $i++
                $f = New-RecycleFake
                $f.Now = $f.Now.AddSeconds(300 * $i)
                & $c.Set $f.R
                $o = Invoke-RecycleSend $f
                $o.Error.ExitCode | Should Be 8
                [string]$o.Error.Data['kitPopupEnd'] | Should Be 'stillOpen'
                $f.R.Opens | Should Be 1
                @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
                @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Focus:*' -or $_ -eq 'KeyTimer' }).Count | Should Be 0
            }
        }
    }

    It 'after a recycle the sent message is never confirmed, even when the real comparison sees exactly one new matching message (a person cannot tell where a new message came from)' {
        Use-TempHome {
            $script:rcOld = [pscustomobject]@{ Timestamp = [datetime]'2026-11-13 08:00:00'; Sender = 'me'; Text = 'old' }
            $i = 0
            foreach ($extra in 0, 1) {
                $i++
                $f = New-RecycleFake
                $f.Now = $f.Now.AddSeconds(300 * $i)
                $f.Baseline = @($script:rcOld)
                $script:rcF = $f
                $script:rcExtra = $extra
                # 가짜 내보내기가 돌려주는 "보낸 뒤 목록": 낡은 글 + 같은 분의 같은 글 1개(extra=1 은 키를 보내지 못했는데 다른 기기의 같은 글이 있는 경우와 겉모습이 같다).
                $f.Provider.VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline)
                    [void]$script:rcF.Calls.Add('Verify')
                    $script:rcAfter = @($script:rcOld, ([pscustomobject]@{ Timestamp = $sentAt; Sender = 'me'; Text = $text }))
                    $exp = { param($r, $s) $script:rcAfter }
                    Confirm-SentMessage -Room $room -Text $text -Since $sentAt -SelfOnly $true -Export $exp -Baseline $baseline
                }
                $o = Invoke-RecycleSend $f
                $o.Error | Should BeNullOrEmpty
                $f.R.Opens | Should Be 2
                @($f.Calls | Where-Object { $_ -eq 'Verify' }).Count | Should Be 1
                $o.Result.Status | Should Be 'unknown'
            }
        }
    }

    It 'an unknown after a recycle says so in the log (reason, reopened, ms, end, comparison state) and in the guidance; the result column has no room name or text and fits in 240 characters; the guidance never says the message was sent' {
        Use-TempHome {
            $i = 0
            foreach ($case in 'true', 'false', 'threw') {
                $i++
                $f = New-RecycleFake
                $f.Now = $f.Now.AddSeconds(300 * $i)
                $script:rcCase = $case
                $f.Provider.VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline) if ($script:rcCase -ceq 'threw') { throw 'verify failed' }; return @([bool]($script:rcCase -ceq 'true')) }
                $o = Invoke-RecycleSend $f
                $o.Error | Should BeNullOrEmpty
                $o.Result.Status | Should Be 'unknown'
                $o.Result.Reason | Should Be $(if ($case -ceq 'true') { 'reopenedUnverifiable' } else { 'notVerified' })
                $o.Result.Message | Should BeExactly (Get-Msg -Key 'send.unknownReopened')
                $o.Result.Message.Contains('다시 열었기 때문에') | Should Be $true
                $o.Result.Message.Contains('직접 확인') | Should Be $true
                $o.Result.Message.Contains('다시 보내지 마세요') | Should Be $true
                $o.Result.Message.Contains('확인하지 못했습니다') | Should Be $true
                $o.Result.Message.Contains('보내졌습니다') | Should Be $false
                $unk = @(Get-RecycleLog | Where-Object { $_ -match ' \| unknown id=' } | Select-Object -Last 1)
                $unk.Count | Should Be 1
                $result = ($unk[0] -split ' \| ')[4]
                $reasonWord = $(if ($case -ceq 'true') { 'reopenedUnverifiable' } else { 'notVerified' })
                $result | Should Match ('^unknown id=\S+ reason=' + $reasonWord + ' reopened=1 reopenMs=\d+ end=ok verify=' + $case + ' input=\S+$')
                $result.Length | Should BeLessThan 240
                $result -match '테스트방|hi' | Should Be $false
            }
        }
    }

    It 'input observation after a recycle: every read combination only fills the input= token; the decision (unknown, reason, keys, guidance) is the same as without it; no room name, text or read content in the line; fits in 240' {
        Use-TempHome {
            $words = @('empty', 'draft', 'unknown', 'throw', 'timeout', 'stuck')
            $i = 0
            foreach ($w2 in 'empty', 'unknown', 'throw') {
                foreach ($w4 in $words) {
                    $i++
                    $f = New-RecycleFake
                    $f.Now = $f.Now.AddSeconds(300 * $i)
                    # 읽기 순서: 재열기 전(S1a)·재열기 뒤(S1b)·붙여넣기 직전(S2)·Enter 뒤(S4, 관찰 읽기). S2 가 empty 가 아니면 앞의 둘도 empty 로 두지 않는다(전후 근거 규칙).
                    $pre = if ($w2 -ceq 'empty') { 'empty' } else { 'unknown' }
                    $q = @{ Q = @($pre, $pre, $w2); At = 0 }
                    $f.Provider.ReadInputState = { param($hwnd, $title)
                        [void]$f.Calls.Add('ReadInput')
                        $v = $q.Q[[Math]::Min($q.At, $q.Q.Count - 1)]
                        $q.At++
                        if ($v -ceq 'throw') { throw 'read failed' }
                        return $v }.GetNewClosure()
                    $f.Provider.ReadInputObserve = { param($hwnd, $ms)
                        [void]$f.Calls.Add('Observe')
                        if ($w4 -ceq 'throw') { throw 'read failed' }
                        return $w4 }.GetNewClosure()
                    $o = Invoke-RecycleSend $f
                    $o.Error | Should BeNullOrEmpty
                    $o.Result.Status | Should Be 'unknown'
                    $o.Result.Reason | Should Be 'reopenedUnverifiable'
                    $o.Result.Message | Should BeExactly (Get-Msg -Key 'send.unknownReopened')
                    @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
                    $unk = @(Get-RecycleLog | Where-Object { $_ -match ' \| unknown id=' } | Select-Object -Last 1)
                    $result = ($unk[0] -split ' \| ')[4]
                    $expect = '{0}/{1}' -f $w2.Replace('throw', 'unknown'), $w4.Replace('throw', 'unknown')
                    $result | Should Match ('^unknown id=\S+ reason=reopenedUnverifiable reopened=1 reopenMs=\d+ end=ok verify=true input=' + [regex]::Escape($expect) + '$')
                    $result.Length | Should BeLessThan 240
                    $result -match '테스트방|hi' | Should Be $false
                }
            }
        }
    }

    It 'input observation: the one read after the send happens only after the paste and the comparison are done and before the room is closed; the paste is never given a reader' {
        Use-TempHome {
            $f = New-RecycleFake
            $f.Provider.ReadInputObserve = { param($hwnd, $ms) [void]$f.Calls.Add('Observe'); 'draft' }.GetNewClosure()
            $f.Provider.PasteEnter = { param($hwnd, $text, $title, $progress)
                [void]$f.Bodies.Add($text); [void]$f.Calls.Add(('PasteEnter:{0}:{1}' -f $hwnd, $title))
                $progress.KeysSent = $true
                $progress.ContainsKey('ReadInput') | Should Be $false }.GetNewClosure()
            $o = Invoke-RecycleSend $f
            $o.Result.Status | Should Be 'unknown'
            $seq = @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -eq 'Verify' -or $_ -eq 'Observe' -or $_ -like 'Close:*' })
            ($seq -join ' | ') | Should Be 'Close:20 | PasteEnter:30:테스트방 | Verify | Observe | Close:30'
        }
    }

    It 'input observation: an interrupted paste after a recycle records S2 and "-" and reads nothing after Enter; without a recycle the token is never written (the line stays as before)' {
        Use-TempHome {
            $f = New-RecycleFake
            $f.PasteThrows = $true
            $q = @{ Q = @('empty', 'empty', 'empty'); At = 0 }
            $f.Provider.ReadInputState = { param($hwnd, $title) [void]$f.Calls.Add('ReadInput'); $v = $q.Q[[Math]::Min($q.At, $q.Q.Count - 1)]; $q.At++; $v }.GetNewClosure()
            $f.Provider.ReadInputObserve = { param($hwnd, $ms) [void]$f.Calls.Add('Observe'); 'draft' }.GetNewClosure()
            $o = Invoke-RecycleSend $f
            $o.Error | Should BeNullOrEmpty
            $o.Result.Reason | Should Be 'inputInterrupted'
            $result = (@(Get-RecycleLog | Where-Object { $_ -match ' \| unknown id=' } | Select-Object -Last 1)[0] -split ' \| ')[4]
            $result | Should Match '^unknown id=\S+ reason=inputInterrupted reopened=1 reopenMs=\d+ end=ok input=empty/-$'
            $f2 = New-RecycleFake -Popup $false
            $f2.Now = $f2.Now.AddSeconds(900)
            $f2.Verify = $false
            [void](Invoke-RecycleSend $f2)
            @($f2.Calls | Where-Object { $_ -eq 'ReadInput' }).Count | Should Be 2
            $line = (@(Get-RecycleLog | Where-Object { $_ -match ' \| unknown id=' } | Select-Object -Last 1)[0] -split ' \| ')[4]
            $line | Should Not Match 'input='
            @($f.Calls | Where-Object { $_ -eq 'Observe' }).Count | Should Be 0
            @($f2.Calls | Where-Object { $_ -eq 'Observe' }).Count | Should Be 0
        }
    }

    It 'input observation: a read that never returns is killed at the limit (only the child the kit started); the send ends as before (unknown, same reason, key sent once, room closed), the log says timeout and no child is left' {
        Use-TempHome {
            $old = $script:SendObserveMs
            $script:SendObserveMs = 1000
            try {
                $f = New-RecycleFake
                $script:rcChildId = 0
                $f.Provider.ReadInputObserve = { param($hwnd, $ms)
                    $r = Invoke-SendObserveChild -ScriptText 'Start-Sleep -Seconds 120' -TimeoutMs $ms
                    $script:rcChildId = $r.ChildId
                    if ($r.State -ceq 'timeout') { 'timeout' } else { 'unknown' } }
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                $o = Invoke-RecycleSend $f
                $sw.Stop()
                $o.Error | Should BeNullOrEmpty
                $o.Result.Status | Should Be 'unknown'
                $o.Result.Reason | Should Be 'reopenedUnverifiable'
                @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' }).Count | Should Be 1
                @($f.Calls | Where-Object { $_ -eq 'Close:30' }).Count | Should Be 1
                $sw.ElapsedMilliseconds | Should BeLessThan 15000
                $result = (@(Get-RecycleLog | Where-Object { $_ -match ' \| unknown id=' } | Select-Object -Last 1)[0] -split ' \| ')[4]
                $result | Should Match 'input=unknown/timeout$'
                $script:rcChildId | Should BeGreaterThan 0
                (Get-Process -Id $script:rcChildId -ErrorAction SilentlyContinue) | Should BeNullOrEmpty
            }
            finally { $script:SendObserveMs = $old }
        }
    }

    It 'an unknown without a recycle keeps the old guidance and adds only the reason and the comparison state (no reopened field); a confirmed line is unchanged' {
        Use-TempHome {
            $script:rcOld = [pscustomobject]@{ Timestamp = [datetime]'2026-11-13 08:00:00'; Sender = 'me'; Text = 'old' }
            $i = 0
            foreach ($ok in $false, $true) {
                $i++
                $f = New-RecycleFake -Popup $false
                $f.Now = $f.Now.AddSeconds(300 * $i)
                $f.Verify = $ok
                $o = Invoke-RecycleSend $f
                $f.R.Opens | Should Be 1
                $line = @(Get-RecycleLog | Select-Object -Last 3 | Where-Object { $_ -match ' \| (unknown|confirmed) id=' } | Select-Object -Last 1)
                $line.Count | Should Be 1
                $result = ($line[0] -split ' \| ')[4]
                if ($ok) {
                    $o.Result.Status | Should Be 'confirmed'
                    $result | Should Match '^confirmed id=\S+$'
                }
                else {
                    $o.Result.Status | Should Be 'unknown'
                    $o.Result.Message | Should BeExactly (Get-Msg -Key 'send.unknownResult')
                    $result | Should Match '^unknown id=\S+ reason=notVerified verify=false$'
                    $result.Contains('reopened') | Should Be $false
                }
            }
        }
    }

    It 'the same real comparison without a recycle still confirms (the stricter rule is only for a recycled send), and one extra same-minute same-text message makes it unknown' {
        Use-TempHome {
            $script:rcOld = [pscustomobject]@{ Timestamp = [datetime]'2026-11-13 08:00:00'; Sender = 'me'; Text = 'old' }
            $i = 0
            foreach ($extra in 0, 1) {
                $i++
                $f = New-RecycleFake -Popup $false
                $f.Now = $f.Now.AddSeconds(300 * $i)
                $f.Baseline = @($script:rcOld)
                $script:rcF = $f
                $script:rcExtra = $extra
                $f.Provider.VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline)
                    [void]$script:rcF.Calls.Add('Verify')
                    $mk = { param($ts, $tx) [pscustomobject]@{ Timestamp = $ts; Sender = 'me'; Text = $tx } }
                    $list = @($script:rcOld, (& $mk $sentAt $text))
                    if ($script:rcExtra -eq 1) { $list = @($script:rcOld, (& $mk $sentAt $text), (& $mk $sentAt $text)) }
                    $script:rcAfter = $list
                    $exp = { param($r, $s) $script:rcAfter }
                    Confirm-SentMessage -Room $room -Text $text -Since $sentAt -SelfOnly $true -Export $exp -Baseline $baseline
                }
                $o = Invoke-RecycleSend $f
                $f.R.Opens | Should Be 1
                $o.Result.Status | Should Be $(if ($extra -eq 0) { 'confirmed' } else { 'unknown' })
            }
        }
    }

    It 'a box that was empty before the recycle but is only "unknown" after the reopen stops with no key (draftRecheck); the reopened room is closed once' {
        Use-TempHome {
            $f = New-RecycleFake
            $reads = New-Object System.Collections.ArrayList
            $f.Provider.ReadInputState = { param($hwnd, $title) [void]$f.Calls.Add('ReadInput'); [void]$reads.Add(1); if ($reads.Count -eq 1) { 'empty' } else { 'unknown' } }.GetNewClosure()
            $o = Invoke-RecycleSend $f
            $o.Error.ExitCode | Should Be 2
            [string]$o.Error.Data['kitReason'] | Should Be 'send.draftRecheck'
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Focus:*' -or $_ -eq 'KeyTimer' }).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -eq 'Close:20' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -eq 'Close:30' }).Count | Should Be 1
        }
    }

    It 'source: the "gone" check reads the full window list (hidden windows included) and treats an enumeration failure as a failure; the real provider uses it' {
        $win = Get-Content -Raw -Encoding UTF8 (Join-Path (Split-Path -Parent $here) 'src\lib\Win32.ps1')
        $win | Should Match 'TopLevelWindowsStrict'
        $win | Should Match 'function Get-KakaoWindowHandlesStrict'
        $win | Should Match 'InvalidOperationException'
        $snd = Get-Content -Raw -Encoding UTF8 (Join-Path (Split-Path -Parent $here) 'src\lib\Send.ps1')
        $snd | Should Match 'AllWindows\s*=\s*\{\s*Get-KakaoWindowHandlesStrict'
        $snd | Should Match 'function Get-SendRecycleCloseBlocker'
    }

    It 'a close request that the system did not accept (PostClose returned false) is closeFailed: no wait, no reopen, no second close' {
        Use-TempHome {
            $f = New-RecycleFake
            $script:rcF = $f
            $f.Provider.CloseRoom = { param($opened)
                [void]$script:rcF.Calls.Add(('Close:{0}' -f $opened.Hwnd))
                $guard = @{ ProcessName = { 'KakaoTalk' }; Title = { '테스트방' }; PostClose = { $false } }
                $room = @{ CloseWindow = { param($h, $ti) Close-KakaoWindow -Hwnd $h -ExpectedTitle $ti -Provider $guard } }
                [void](Close-KitOpenedWindow -Opened $opened -Provider $room)
            }
            $o = Invoke-RecycleSend $f
            $o.Error.ExitCode | Should Be 8
            [string]$o.Error.Data['kitPopupEnd'] | Should Be 'closeFailed'
            $f.R.Opens | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Focus:*' -or $_ -eq 'KeyTimer' }).Count | Should Be 0
            $f.R.Ms | Should BeLessThan 100
        }
    }

    It 'a window still there at the 5 second line: the kit sleeps only the time that is left, looks once more at the deadline, and a window gone exactly then still counts; one moment later it does not' {
        Use-TempHome {
            $f = New-RecycleFake -CloseWorks $false
            $f.R.JumpOnClose = 4900
            $sleeps = New-Object System.Collections.ArrayList
            $script:rcSleeps = $sleeps
            $script:rcR = $f.R
            $f.Provider.Sleep = { param($ms) [void]$script:rcSleeps.Add([int]$ms); $script:rcR.Ms += [int]$ms }
            $f.R.GoneAtMs = 5000
            $o = Invoke-RecycleSend $f
            $o.Error | Should BeNullOrEmpty
            $f.R.Opens | Should Be 2
            @($sleeps | Where-Object { $_ -gt 100 }).Count | Should BeLessThan 99
            ($sleeps | Select-Object -Last 1) | Should Be 100

            $g = New-RecycleFake -CloseWorks $false
            $g.Now = $g.Now.AddSeconds(300)
            $g.R.JumpOnClose = 4900
            $g.R.GoneAtMs = 5001
            $o2 = Invoke-RecycleSend $g
            $o2.Error.ExitCode | Should Be 8
            [string]$o2.Error.Data['kitPopupEnd'] | Should Be 'stillOpen'
            $g.R.Opens | Should Be 1
            $g.R.Ms | Should Be 5000
        }
    }

    It 'the window list taken before the baseline export is the strict full list: a hidden window that was already there is not a new completion window, and a failed list read means no recycle' {
        Use-TempHome {
            $f = New-RecycleFake -PopupBeforeBaseline $true
            $f.R.PopNotVisible = $true
            $o = Invoke-RecycleSend $f
            $f.R.Opens | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should BeLessThan 2

            $g = New-RecycleFake
            $g.Now = $g.Now.AddSeconds(300)
            $g.R.AllThrowsFrom = 1
            $o2 = Invoke-RecycleSend $g
            $g.R.Opens | Should Be 1
            # 재순환 없이 기존 순서 그대로다: 방 한 번 열기, 닫기는 마지막 정리의 한 번뿐.
            @($g.Calls | Where-Object { $_ -like 'Open:*' }).Count | Should Be 1
            (@($g.Calls | Where-Object { $_ -like 'Close:*' }) -join ',') | Should Be 'Close:20'
            (@($g.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Close:*' })[0]) | Should Match '^PasteEnter'
        }
    }

    It 'the last guard runs right before the close request, after the name and title lookups: a hand, a front change or a different process that shows up during those lookups sends no close request (exit 8, unsafe)' {
        Use-TempHome {
            $cases = @(
                @{ Name = 'hand'; Hook = { $script:rcR.Touched = $true } },
                @{ Name = 'front changed'; Hook = { $script:rcR.FrontChangeAt = 1 } },
                @{ Name = 'process changed'; Hook = { $script:rcR.PidFlipAt = 1 } },
                @{ Name = 'none (control)'; Hook = { } }
            )
            $i = 0
            foreach ($c in $cases) {
                $i++
                $f = New-RecycleFake
                $f.Now = $f.Now.AddSeconds(300 * $i)
                $script:rcF = $f; $script:rcR = $f.R
                $script:rcHook = $c.Hook; $script:rcFired = $false
                $script:rcPosts = New-Object System.Collections.ArrayList
                $script:rcGuard = @{
                    ProcessName = { param($h) if (-not $script:rcFired) { $script:rcFired = $true; & $script:rcHook }; 'KakaoTalk' }
                    Title = { param($h) '테스트방' }
                    PostClose = { param($h) [void]$script:rcPosts.Add([long]$h); $script:rcR.Wins.Remove([long]$h); if ([long]$h -eq 20) { $script:rcR.Wins.Remove([long]500) }; $true }
                }
                $script:rcRoom = @{ CloseWindow = { param($h, $ti, $pre)
                    if ($null -ne $pre) { Close-KakaoWindow -Hwnd $h -ExpectedTitle $ti -Provider $script:rcGuard -PreClose $pre }
                    else { Close-KakaoWindow -Hwnd $h -ExpectedTitle $ti -Provider $script:rcGuard } } }
                $f.Provider.CloseRoom = { param($opened, $preClose)
                    if ($null -ne $preClose) { [void](Close-KitOpenedWindow -Opened $opened -Provider $script:rcRoom -PreClose $preClose) }
                    else { [void](Close-KitOpenedWindow -Opened $opened -Provider $script:rcRoom) } }
                $o = Invoke-RecycleSend $f
                if ($c.Name -like 'none*') {
                    $o.Error | Should BeNullOrEmpty
                    $f.R.Opens | Should Be 2
                    @($script:rcPosts | Where-Object { $_ -eq 20 }).Count | Should Be 1
                }
                else {
                    $o.Error.ExitCode | Should Be 8
                    [string]$o.Error.Data['kitPopupEnd'] | Should Be 'unsafe'
                    @($script:rcPosts).Count | Should Be 0
                    $f.R.Opens | Should Be 1
                    @($f.Calls | Where-Object { $_ -like 'PasteEnter:*' -or $_ -like 'Focus:*' -or $_ -eq 'KeyTimer' }).Count | Should Be 0
                }
            }
        }
    }

    It 'source: the recycle adds no key, click, close request or window API of its own (only the existing close and open paths)' {
        $text = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'Send.ps1'))
        $start = $text.IndexOf('function Invoke-KitRoomRecycleOnce')
        $end = $text.IndexOf('# 방 창을 앞으로 올리고 입력란에 키보드 포커스가 있는지', $start)
        $body = $text.Substring($start, $end - $start)
        $body | Should Not Match 'Send-KeyCombo|Close-KakaoWindow|PostClose|SendInput|mouse_event|Invoke-RelClick|Set-KakaoWindowFront'
        $body | Should Match '\$Provider\.CloseRoom'
        # 닫기 호출은 이 함수 안 한 곳뿐이다.
        ([regex]::Matches($body, '\$Provider\.CloseRoom')).Count | Should Be 1
        $body | Should Match '\$Provider\.OpenRoom'
    }
}

Describe 'SendCommand: 사람 손이 필요한 멈춤은 표와 JSON·사람 화면이 같고 저장 전후 다음 할 일이 다르다 (K-117 묶음 6)' {
    . (Join-Path $kitRoot 'src\kakao.ps1')
    . (Join-Path $kitLibDir 'ErrorCodes.ps1')
    . (Join-Path $kitLibDir 'InfoCommands.ps1')
    . (Join-Path $kitLibDir 'SendCommand.ps1')

    function Invoke-B6Send([string[]]$Argv, [hashtable]$Provider, [bool]$JsonMode) {
        if (-not $JsonMode) {
            $all = @(Invoke-SendCommand -Argv $Argv -Provider $Provider 6>&1)
            $lines = @($all | Select-Object -First ($all.Count - 1) | ForEach-Object { [string]$_ })
            return [pscustomobject]@{ Code = [int]$all[-1]; Lines = $lines; Json = $null }
        }
        $oldOut = [Console]::Out
        $sw = New-Object System.IO.StringWriter
        try {
            [Console]::SetOut($sw)
            $all = @(Invoke-SendCommand -Argv $Argv -Provider $Provider -Json)
        }
        finally { [Console]::SetOut($oldOut) }
        $raw = $sw.ToString().Trim()
        return [pscustomobject]@{ Code = [int]$all[-1]; Lines = @($raw); Json = ($raw | ConvertFrom-Json) }
    }

    It 'room.notAllowed: 번호 저장 전은 방 추가·권한 변경 안내, 저장 후는 send resolve 전체 문장이고, 둘 다 사람 몫(needsHuman human)이라 retryable 이 거짓이다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'b6-msg.txt'
            [System.IO.File]::WriteAllText($msgFile, '여섯묶음시험', (New-Object System.Text.UTF8Encoding($false)))
            $resolveNext = (Get-KitErrorInfo -Key 'send.unresolvedAttempt').Next
            # 저장 전 거절의 다음 할 일은 보내기 명령이 표의 값 대신 쓰는 고정 문장이다(전체 문장을 그대로 대조한다).
            $beforeNext = '방 추가와 권한 변경은 사람만 직접 입력합니다: kakao rooms add <방> --type <open|self|normal> --human, 그 뒤 kakao rooms set <방> <권한> <on|off> --human'
            $beforeLine = Get-Msg -Key 'error.next' -FormatArgs @((Convert-KitCallText -Text $beforeNext))
            $afterLine = Get-Msg -Key 'error.next' -FormatArgs @((Convert-KitCallText -Text $resolveNext))
            $n = 0
            foreach ($jsonMode in @($false, $true)) {
                $n++
                # 저장 전: 등록되지 않은 방
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddSeconds($n * 20)
                $cap = Invoke-B6Send -Argv @('--room', '없는방', '--file', $msgFile, '--yes', '--attempt-id', "b6-before-$jsonMode") -Provider $f.Provider -JsonMode $jsonMode
                $cap.Code | Should Be 6
                if ($jsonMode) {
                    $cap.Json.data.stage | Should BeExactly 'beforeAttempt'
                    $cap.Json.retry | Should BeExactly 'same'
                    $cap.Json.needsHuman | Should BeExactly 'human'
                    $cap.Json.retryable | Should Be $false
                    [string]$cap.Json.next | Should BeExactly (Convert-KitCallText -Text $beforeNext)
                }
                else {
                    @($cap.Lines | Where-Object { $_ -ceq $beforeLine }).Count | Should Be 1
                }
                @(Get-SendInputCalls $f).Count | Should Be 0
                # 저장 후: 방을 여는 단계에서 권한이 바뀐 것으로 거절
                $g = New-FakeSendProvider
                $g.Now = $f.Now.AddSeconds(200)
                $g.OpenThrows = (New-KitError -Key 'room.notAllowed' -FormatArgs @('테스트방') -ExitCode 6)
                $cap2 = Invoke-B6Send -Argv @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "b6-after-$jsonMode") -Provider $g.Provider -JsonMode $jsonMode
                $cap2.Code | Should Be 6
                if ($jsonMode) {
                    $cap2.Json.data.stage | Should BeExactly 'attempt'
                    $cap2.Json.retry | Should BeExactly 'never'
                    $cap2.Json.needsHuman | Should BeExactly 'human'
                    $cap2.Json.retryable | Should Be $false
                    [string]$cap2.Json.next | Should BeExactly (Convert-KitCallText -Text $resolveNext)
                }
                else {
                    @($cap2.Lines | Where-Object { $_ -ceq $afterLine }).Count | Should Be 1
                    $cap2.Lines[-1] | Should BeExactly $afterLine
                }
                Save-SendUnresolved -Entries @()
            }
        }
    }

    It 'send.draftUnknown(ai 호출): needsHuman human·retry same·retryable 거짓이고, 사람 화면은 3줄 이하이며 noDraft 는 계속 초안을 남기지 않기로 한 사람만 켜도록 안내한다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true $true $true $false))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'b6-draft.txt'
            [System.IO.File]::WriteAllText($msgFile, '초안모름시험', (New-Object System.Text.UTF8Encoding($false)))
            $n = 0
            foreach ($jsonMode in @($false, $true)) {
                $n++
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddSeconds($n * 20)
                $cap = Invoke-B6Send -Argv @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "b6-draft-$jsonMode") -Provider $f.Provider -JsonMode $jsonMode
                $cap.Code | Should Be 6
                if ($jsonMode) {
                    $cap.Json.data.stage | Should BeExactly 'beforeAttempt'
                    $cap.Json.retry | Should BeExactly 'same'
                    $cap.Json.needsHuman | Should BeExactly 'human'
                    $cap.Json.retryable | Should Be $false
                }
                else {
                    @($cap.Lines | Where-Object { $_ -ne '' }).Count | Should BeLessThan 4
                    $text = $cap.Lines -join "`n"
                    $text | Should Match '아무것도 보내지 않았습니다'
                    $text | Should Match '아직 "초안을 남기지 않는 방"으로 표시되지 않아'
                    $text | Should Match '계속 초안을 남기지 않기로 한 사람만'
                    $text | Should Match '\.\\kakao\.cmd rooms set <방 이름> noDraft on --human'
                    $text | Should Not Match '초안이 없|비어 있'
                    @($cap.Lines | Where-Object { $_ -ceq '다음: .\kakao.cmd rooms list' }).Count | Should Be 1
                    $text | Should Match '--dry-run'
                    $text | Should Not Match 'aiRead|canSend'
                }
                @(Get-SendInputCalls $f).Count | Should Be 0
            }
        }
    }

    It 'send.draftUnknown 사람 화면의 다음 줄은 PATH 에 키트가 있든 없든 .\kakao.cmd rooms list 이고, --json 의 next 는 그대로다(보내기 입력 0, 3줄 이하, 미전송·테스트방 주의 유지)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true $true $true $false))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'b7-draft.txt'
            [System.IO.File]::WriteAllText($msgFile, '초안모름시험', (New-Object System.Text.UTF8Encoding($false)))
            $oldPath = $env:PATH
            $n = 0
            try {
                # 키트 폴더 항목 제거는 제품 판정(Test-KitFolderOnPath)과 같은 정규화: 앞뒤 공백·큰따옴표·끝 역슬래시를 없애고 대소문자 무시로 비교한다.
                $rootNorm = $kitRoot.TrimEnd('\')
                $parts = @($env:PATH -split ';' | Where-Object { $_ -and -not [string]::Equals($_.Trim().Trim('"').TrimEnd('\'), $rootNorm, [System.StringComparison]::OrdinalIgnoreCase) })
                $variants = @(
                    @{ On = $true; Entry = $kitRoot },
                    @{ On = $true; Entry = ('  "' + $kitRoot.ToUpperInvariant() + '\"  ') },
                    @{ On = $false; Entry = $null }
                )
                foreach ($v in $variants) {
                    $onPath = $v.On
                    $env:PATH = if ($onPath) { $v.Entry + ';' + ($parts -join ';') } else { $parts -join ';' }
                    # 기대값을 보기 전에 제품 함수가 이 PATH 를 어떻게 판정하는지 먼저 단언한다.
                    (Test-KitFolderOnPath -PathValue $env:PATH -KitRoot $kitRoot) | Should Be $onPath
                    foreach ($jsonMode in @($false, $true)) {
                        $n++
                        $f = New-FakeSendProvider
                        $f.Now = $f.Now.AddSeconds($n * 20)
                        $cap = Invoke-B6Send -Argv @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "b7-draft-$n") -Provider $f.Provider -JsonMode $jsonMode
                        $cap.Code | Should Be 6
                        @(Get-SendInputCalls $f).Count | Should Be 0
                        if ($jsonMode) {
                            $cap.Json.code | Should BeExactly 'permission.denied'
                            $cap.Json.retry | Should BeExactly 'same'
                            $cap.Json.needsHuman | Should BeExactly 'human'
                            $want = if ($onPath) { 'kakao rooms list' } else { '.\kakao.cmd rooms list' }
                            $cap.Json.next | Should BeExactly $want
                        }
                        else {
                            @($cap.Lines | Where-Object { $_ -ne '' }).Count | Should BeLessThan 4
                            @($cap.Lines | Where-Object { $_ -ceq '다음: .\kakao.cmd rooms list' }).Count | Should Be 1
                            @($cap.Lines | Where-Object { $_ -match '다음: kakao ' }).Count | Should Be 0
                            ($cap.Lines -join "`n") | Should Match '--dry-run'
                            ($cap.Lines -join "`n") | Should Match '테스트방'
                            ($cap.Lines -join "`n") | Should Match '아무것도 보내지 않았습니다'
                        }
                    }
                }
            }
            finally { $env:PATH = $oldPath }
        }
    }

    It 'send.notReady: 사람이 카카오톡 준비를 마쳐야 하므로 needsHuman human 이고, 보낸 입력은 0 이다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'b6-ready.txt'
            [System.IO.File]::WriteAllText($msgFile, '준비안됨시험', (New-Object System.Text.UTF8Encoding($false)))
            $f = New-FakeSendProvider
            $f.Ready = $false
            $cap = Invoke-B6Send -Argv @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', 'b6-ready') -Provider $f.Provider -JsonMode $true
            $cap.Code | Should Be 3
            $cap.Json.code | Should BeExactly 'send.notReady'
            $cap.Json.data.stage | Should BeExactly 'beforeAttempt'
            $cap.Json.needsHuman | Should BeExactly 'human'
            $cap.Json.retryable | Should Be $false
            @(Get-SendInputCalls $f).Count | Should Be 0
        }
    }

    It 'error.sendLocked(읽기 전용 버전): 실제 보내기 명령의 JSON 이 needsHuman human·retry same·retryable 거짓이고 입력은 0 이다 (사람 화면도 3줄 이하)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'b6-locked.txt'
            [System.IO.File]::WriteAllText($msgFile, '잠금시험', (New-Object System.Text.UTF8Encoding($false)))
            $n = 0
            foreach ($jsonMode in @($true, $false)) {
                $n++
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddSeconds($n * 20)
                $f.Mode = 'readonly'
                $cap = Invoke-B6Send -Argv @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "b6-locked-$jsonMode") -Provider $f.Provider -JsonMode $jsonMode
                $cap.Code | Should Be 4
                @(Get-SendInputCalls $f).Count | Should Be 0
                if ($jsonMode) {
                    $cap.Json.code | Should BeExactly 'send.versionLocked'
                    $cap.Json.data.stage | Should BeExactly 'beforeAttempt'
                    $cap.Json.retry | Should BeExactly 'same'
                    $cap.Json.needsHuman | Should BeExactly 'human'
                    $cap.Json.retryable | Should Be $false
                    [string]$cap.Json.next | Should BeExactly (Convert-KitCallText -Text (Get-KitErrorInfo -Key 'error.sendLocked').Next)
                }
                else {
                    @($cap.Lines | Where-Object { $_ -ne '' }).Count | Should BeLessThan 5
                    $want = Get-Msg -Key 'error.next' -FormatArgs @((Convert-KitCallText -Text (Get-KitErrorInfo -Key 'error.sendLocked').Next)); @($cap.Lines | Where-Object { $_ -ceq $want }).Count | Should Be 1
                }
            }
        }
    }

    It '글자 읽기(OCR) 실패가 방을 여는 단계에서 나면 실제 보내기 경로가 번호 저장 뒤 안전 문구로 멈추고 원인·방을 추측하지 않는다' {
        . (Join-Path $kitLibDir 'Ocr.ps1')
        Add-Type -AssemblyName System.Drawing
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $msgFile = Join-Path $env:KAKAO_KIT_HOME 'b6-ocr.txt'
            [System.IO.File]::WriteAllText($msgFile, '글자읽기시험', (New-Object System.Text.UTF8Encoding($false)))
            function Get-OcrEngine { return [pscustomobject]@{} }
            $bmp = New-Object System.Drawing.Bitmap 2, 2
            $bmp.Dispose()
            $ocrErr = $null
            try { [void](Get-OcrLines -Bitmap $bmp) } catch { $ocrErr = $_.Exception }
            [string]$ocrErr.Data['kitReason'] | Should BeExactly 'ocr.failed'
            $n = 0
            foreach ($jsonMode in @($false, $true)) {
                $n++
                $f = New-FakeSendProvider
                $f.Now = $f.Now.AddSeconds($n * 20)
                $f.OpenThrows = $ocrErr
                $cap = Invoke-B6Send -Argv @('--room', '테스트방', '--file', $msgFile, '--yes', '--attempt-id', "b6-ocr-$jsonMode") -Provider $f.Provider -JsonMode $jsonMode
                $cap.Code | Should Be 3
                $text = if ($jsonMode) { [string]$cap.Json.error } else { $cap.Lines -join "`n" }
                $text | Should Match ([regex]::Escape((Get-Msg -Key 'send.afterAttempt')))
                $text | Should Not Match '테스트방|아무것도 (입력|보내)'
                if ($jsonMode) { $cap.Json.data.stage | Should BeExactly 'attempt'; $cap.Json.retry | Should BeExactly 'never' }
                else { $want = Get-Msg -Key 'error.next' -FormatArgs @((Convert-KitCallText -Text (Get-KitErrorInfo -Key 'send.unresolvedAttempt').Next)); @($cap.Lines | Where-Object { $_ -ceq $want }).Count | Should Be 1; $cap.Lines[-1] | Should BeExactly $want }
                Save-SendUnresolved -Entries @()
            }
        }
    }
}
