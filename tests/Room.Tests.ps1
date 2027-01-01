$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'InputProbe', 'Foreground', 'Room')
. (Join-Path $here '_Load.ps1')

# 가짜 제공자: 창 목록을 정해 둔 순서대로 돌려주고, 입력·닫기·확인 호출을 모두 기록한다. 실제 카카오톡은 건드리지 않는다.
# 메인 창 화면(Screen)은 상태를 가진다: 검색을 열면 'chat-search', Esc 로 닫으면 'chat-list' (실제 카카오톡처럼 Enter 로 방을 열어도 검색은 남는다).
function New-FakeRoomProvider {
    # 닫은 블록(.GetNewClosure)은 이 파일의 함수를 못 찾으므로 던질 오류를 미리 만들어 둔다.
    $stopErr = New-KitError -Key 'guard.notForeground' -ExitCode 2
    $s = @{
        Calls         = (New-Object System.Collections.ArrayList)
        WindowsQueue  = (New-Object System.Collections.Queue)
        Last          = @()
        Screen        = 'chat-list'
        SearchOpens   = $true
        EscWorks      = $true
        EscThrows     = $false
        EnterThrows   = $false
        # 첫 키 직전의 창 올리기: Front 가 거짓이면 올려도 맨 앞이 안 되어 사람이 클릭하기를 기다린다(WaitForeground). OnWait 는 기다리는 동안 일어나는 일(화면·창 변화)을 흉내 낸다.
        Front         = $true
        WaitThrows    = $false
        OnWait        = $null
        # 손 뗄 때까지 기다리는 동안 일어나는 일(예: 사람이 다른 탭을 누름)을 흉내 낸다.
        OnIdle        = $null
        # 붙여넣는 동안·Enter 직후에 일어나는 일(예: 사람이 창을 직접 연다)을 흉내 낸다.
        OnPaste       = $null
        OnEnter       = $null
        # 마지막 키 뒤로 사람이 키보드·마우스에 손대지 않았으면 참.
        Untouched     = $true
    }
    $s.Provider = @{
        Raise          = { param($hwnd, $title) [void]$s.Calls.Add(('Raise:{0}:{1}' -f $hwnd, $title)); $s.Front }.GetNewClosure()
        WaitForeground = { param($hwnd) [void]$s.Calls.Add(('WaitFg:{0}' -f $hwnd)); if ($s.WaitThrows) { throw $stopErr }; $s.Front = $true; if ($null -ne $s.OnWait) { & $s.OnWait } }.GetNewClosure()
        Windows        = { [void]$s.Calls.Add('Windows'); if ($s.WindowsQueue.Count -gt 0) { $s.Last = @($s.WindowsQueue.Dequeue()) }; $s.Last }.GetNewClosure()
        WaitIdle       = { [void]$s.Calls.Add('WaitIdle'); if ($null -ne $s.OnIdle) { & $s.OnIdle } }.GetNewClosure()
        # 첫 결과를 여는 Enter 하나(2026-11-15 확인: 클릭 없이 Enter 로 열린다). 마우스 클릭 자리는 없다.
        PressEnter     = { param($hwnd, $title) [void]$s.Calls.Add(('Enter:{0}:{1}' -f $hwnd, $title)); if ($s.EnterThrows) { throw 'enter broke' }; if ($null -ne $s.OnEnter) { & $s.OnEnter } }.GetNewClosure()
        PasteText      = { param($hwnd, $text, $title) [void]$s.Calls.Add(('Paste:{0}:{1}:{2}' -f $hwnd, $text, $title)); if ($null -ne $s.OnPaste) { & $s.OnPaste } }.GetNewClosure()
        InputUntouched = { [void]$s.Calls.Add('Untouched'); $s.Untouched }.GetNewClosure()
        OpenSearch     = { param($hwnd, $title) [void]$s.Calls.Add(('OpenSearch:{0}:{1}' -f $hwnd, $title)); if ($s.SearchOpens) { $s.Screen = 'chat-search' } }.GetNewClosure()
        # 메인 창 화면을 구조 이름으로 읽는다(읽기만): 'chat-list' / 'chat-search' / 'other' / 'unknown'.
        MainScreen     = { param($hwnd) [void]$s.Calls.Add('Screen'); $s.Screen }.GetNewClosure()
        # 검색 닫기: Esc 한 번(메인 창 제목일 때만 가드가 보낸다).
        CloseSearch    = { param($hwnd, $title) [void]$s.Calls.Add(('Esc:{0}:{1}' -f $hwnd, $title)); if ($s.EscThrows) { throw 'esc broke' }; if ($s.EscWorks) { $s.Screen = 'chat-list' } }.GetNewClosure()
        CloseWindow    = { param($hwnd, $title) [void]$s.Calls.Add(('Close:{0}:{1}' -f $hwnd, $title)) }.GetNewClosure()
        Sleep          = { param($ms) [void]$s.Calls.Add('Sleep') }.GetNewClosure()
    }
    return $s
}

function New-Win([long]$Hwnd, [string]$Title) { [pscustomobject]@{ Hwnd = $Hwnd; Title = $Title } }
function Set-TestRooms([object[]]$Rooms) { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = $Rooms }) }
function New-TestRoom([string]$Name, [bool]$AiRead = $false) { [pscustomobject]@{ name = $Name; type = 'open'; verified = $true; canRead = $true; canSend = $true; selfOnly = $true; aiRead = $AiRead; aiSend = $false } }
# 키·마우스·창 닫기처럼 "실제로 입력되는" 호출만 센다.
function Get-InputCalls($s) { return @($s.Calls | Where-Object { $_ -like 'Enter:*' -or $_ -like 'OpenSearch:*' -or $_ -like 'Paste:*' -or $_ -like 'Close:*' -or $_ -like 'Esc:*' }) }
function Get-Calls($s, [string]$Like) { return @($s.Calls | Where-Object { $_ -like $Like }) }

$MainWin = New-Win 10 '카카오톡'

# 정상 흐름: 메인 창 하나 -> 검색·붙여넣기·검색 열림 확인 -> 새 방 창이 두 번째 확인 때 나타난다.
function New-OpenScenario {
    $f = New-FakeRoomProvider
    # 창 목록 읽기: 처음, 기다린 뒤, Enter 직전(여기까지 메인 창만), 그 뒤 확인 두 번째에 새 방 창.
    foreach ($i in 1..4) { $f.WindowsQueue.Enqueue(@($MainWin)) }
    $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 20 '테스트방')))
    return $f
}

Describe 'Room: Open-KakaoRoom 허용 목록 (입력 전에 먼저)' {
    It 'rejects a room that is not on the allowed list with exit 6 and makes no call at all' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $e = Get-ThrownError { Open-KakaoRoom -Name '다른방' -Provider $f.Provider }
            $e.ExitCode | Should Be 6
            $f.Calls.Count | Should Be 0
        }
    }

    It 'rejects near-miss names (trailing space, prefix, extra digit) without any call' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($name in '테스트방 ', '테스트', '테스트방1', ' 테스트방', '') {
                $f = New-FakeRoomProvider
                $e = Get-ThrownError { Open-KakaoRoom -Name $name -Provider $f.Provider }
                $e.ExitCode | Should Be 6
                $f.Calls.Count | Should Be 0
            }
        }
    }

    It 'rejects everything when there is no config at all' {
        Use-TempHome {
            $f = New-FakeRoomProvider
            (Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }).ExitCode | Should Be 6
            $f.Calls.Count | Should Be 0
        }
    }

    It 'rejects an AI caller when the room has no AI read switch, without any call' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $false))
            $f = New-FakeRoomProvider
            (Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Caller ai -Provider $f.Provider }).ExitCode | Should Be 6
            $f.Calls.Count | Should Be 0
        }
    }

    It 'lets an AI caller past the list check when the AI read switch is on (then stops at the missing main window)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방' $true))
            $f = New-FakeRoomProvider
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Caller ai -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            ($f.Calls -contains 'Windows') | Should Be $true
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'has no "open without checking" override any more (the check is a structure read, so there is nothing to skip)' {
        (Get-Command Open-KakaoRoom).Parameters.ContainsKey('AllowUnverifiedResult') | Should Be $false
    }
}

Describe 'Room: 이미 열린 창과 메인 창' {
    It 'reuses a window whose title is exactly the room name: no input, no screen read, not opened by the kit' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 77 '테스트방')))
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $false
            $r.Hwnd | Should Be 77
            $r.Title | Should Be '테스트방'
            (Get-InputCalls $f).Count | Should Be 0
            ($f.Calls -contains 'Screen') | Should Be $false
        }
    }

    It 'refuses when two windows have exactly the room name (exit 2, no input)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 77 '테스트방'), (New-Win 78 '테스트방')))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'does not treat a window with a merely similar title as the room (trailing space) and stops at the missing main window' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@((New-Win 77 '테스트방 ')))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'stops with exit 3 and no input when the main window is missing or there are two' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $none = New-FakeRoomProvider
            (Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $none.Provider }).ExitCode | Should Be 3
            (Get-InputCalls $none).Count | Should Be 0
            $two = New-FakeRoomProvider
            $two.WindowsQueue.Enqueue(@($MainWin, (New-Win 11 '카카오톡')))
            (Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $two.Provider }).ExitCode | Should Be 3
            (Get-InputCalls $two).Count | Should Be 0
        }
    }
}

Describe 'Room: 열기 전 화면 확인 (구조로 읽음, fail-closed)' {
    It 'does not touch anything when the main window is not on the chat list (friends tab etc.): exit 2, no input, no wait' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($screen in 'other', 'unknown') {
                $f = New-FakeRoomProvider
                $f.Screen = $screen
                $f.WindowsQueue.Enqueue(@($MainWin))
                $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
                $e.ExitCode | Should Be 2
                $e.Message | Should Match '채팅'
                (Get-InputCalls $f).Count | Should Be 0
                ($f.Calls -contains 'WaitIdle') | Should Be $false
            }
        }
    }

    It 'opens as usual when the chat list is showing (the screen is read before the first input)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            $iScreen = $f.Calls.IndexOf('Screen')
            $iOpen = $f.Calls.IndexOf('OpenSearch:10:카카오톡')
            $iScreen | Should BeGreaterThan -1
            $iScreen | Should BeLessThan $iOpen
        }
    }

    It 'closes a search left open by an earlier job (one Esc) before it starts, and only then opens the search again' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $f.Screen = 'chat-search'
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            $esc = @(Get-Calls $f 'Esc:*')
            $esc.Count | Should Be 2   # 시작 때 하나, 끝에서 하나
            $esc[0] | Should Be 'Esc:10:카카오톡'
            $iWait = $f.Calls.IndexOf('WaitIdle')
            $iEsc = $f.Calls.IndexOf($esc[0])
            $iOpen = $f.Calls.IndexOf('OpenSearch:10:카카오톡')
            $iWait | Should BeLessThan $iEsc
            $iEsc | Should BeLessThan $iOpen
        }
    }

    It 'stops with exit 2 and types nothing more when the old search cannot be closed' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.Screen = 'chat-search'
            $f.EscWorks = $false
            $f.WindowsQueue.Enqueue(@($MainWin))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '검색'
            (Get-Calls $f 'Esc:*').Count | Should Be 1
            (Get-Calls $f 'OpenSearch:*').Count | Should Be 0
            (Get-Calls $f 'Paste:*').Count | Should Be 0
            (Get-Calls $f 'Enter:*').Count | Should Be 0
        }
    }

    It 'never sends Esc unless the screen reads as an open search (not on the chat list, not on other screens)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($screen in 'other', 'unknown') {
                $f = New-FakeRoomProvider
                $f.Screen = $screen
                $f.WindowsQueue.Enqueue(@($MainWin))
                $null = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
                (Get-Calls $f 'Esc:*').Count | Should Be 0
            }
        }
    }

    It 'never presses Enter when the search did not open (nothing is pasted into the void and then confirmed), and sends no Esc either' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.SearchOpens = $false
            $f.WindowsQueue.Enqueue(@($MainWin))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '검색'
            (Get-Calls $f 'Enter:*').Count | Should Be 0
            (Get-Calls $f 'OpenSearch:*').Count | Should Be 1
            (Get-Calls $f 'Esc:*').Count | Should Be 0
            (Get-Calls $f 'Close:*').Count | Should Be 0
        }
    }

    It 'pastes right after opening the search (Ctrl+F) and sends no select-all: Ctrl+A is the add-friend shortcut in the KakaoTalk main window' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $null = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            @($f.Calls | Where-Object { $_ -like 'SelectAll*' }).Count | Should Be 0
            $iOpen = $f.Calls.IndexOf('OpenSearch:10:카카오톡')
            $iPaste = $f.Calls.IndexOf('Paste:10:테스트방:카카오톡')
            $iOpen | Should BeLessThan $iPaste
            $iOpen | Should BeGreaterThan -1
        }
    }

    It 'opens a room in the documented order: read screen, wait for idle hands, Ctrl+F, paste the stored name, check the search is open, one Enter, then one Esc (no mouse click at all)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            $r.Hwnd | Should Be 20
            $r.Title | Should Be '테스트방'
            $enter = @(Get-Calls $f 'Enter:*')
            $enter.Count | Should Be 1
            $enter[0] | Should Be 'Enter:10:카카오톡'
            @(Get-Calls $f 'OpenSearch:*').Count | Should Be 1
            $paste = @(Get-Calls $f 'Paste:*')
            $paste.Count | Should Be 1
            $paste[0] | Should Be 'Paste:10:테스트방:카카오톡'
            $esc = @(Get-Calls $f 'Esc:*')
            $esc.Count | Should Be 1
            $esc[0] | Should Be 'Esc:10:카카오톡'
            $iPaste = $f.Calls.IndexOf($paste[0])
            $iEnter = $f.Calls.IndexOf($enter[0])
            $iEsc = $f.Calls.IndexOf($esc[0])
            # 붙여넣은 뒤, Enter 전에 검색이 열렸는지 읽는다.
            $screensBetween = 0
            for ($i = $iPaste + 1; $i -lt $iEnter; $i++) { if ($f.Calls[$i] -eq 'Screen') { $screensBetween++ } }
            ($screensBetween -ge 1) | Should Be $true
            $iEnter | Should BeLessThan $iEsc
            @(Get-Calls $f 'Close:*').Count | Should Be 0
            $f.Screen | Should Be 'chat-list'
        }
    }
}

# 첫 키 직전: 메인 창을 키 없이 올려 보고, 맨 앞이 안 되면 사람이 한 번 클릭하기를 기다린다(2026-12-05 E1 에서 4번 중 2번 "대상 창이 맨 앞에 있지 않습니다"로 멈춘 일).
# 기다리는 동안 사람이 화면을 바꾸거나 창을 열 수 있으므로, 기다렸으면 허용·창 목록·메인 창·화면을 처음부터 다시 읽는다. 다시 읽기 전에는 키가 하나도 나가지 않는다.
Describe 'Room: 첫 키 직전 맨 앞 확인 (클릭 대기)' {
    It 'raises the main window without a key after the idle wait and before the first key, and does not wait when it is already in front' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            @(Get-Calls $f 'Raise:*').Count | Should Be 1
            @(Get-Calls $f 'WaitFg:*').Count | Should Be 0
            $iRaise = $f.Calls.IndexOf('Raise:10:카카오톡')
            $iRaise | Should BeGreaterThan $f.Calls.IndexOf('WaitIdle')
            $iRaise | Should BeLessThan $f.Calls.IndexOf('OpenSearch:10:카카오톡')
        }
    }

    It 'waits for a click when raising did not help, then re-reads everything before the first key and opens as usual' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $f.Front = $false
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            @(Get-Calls $f 'WaitFg:*').Count | Should Be 1
            $iWait = $f.Calls.IndexOf('WaitFg:10')
            $iOpen = $f.Calls.IndexOf('OpenSearch:10:카카오톡')
            $iWait | Should BeLessThan $iOpen
            # 기다린 뒤에 창 목록과 화면을 다시 읽고 손 뗄 때까지 다시 기다린다.
            @($f.Calls | Select-Object -Skip ($iWait + 1) | Where-Object { $_ -eq 'Windows' }).Count | Should BeGreaterThan 0
            @($f.Calls | Select-Object -Skip ($iWait + 1) | Where-Object { $_ -eq 'WaitIdle' }).Count | Should BeGreaterThan 0
            $iScreenAfter = $f.Calls.IndexOf('Screen', $iWait)
            $iScreenAfter | Should BeGreaterThan $iWait
            $iScreenAfter | Should BeLessThan $iOpen
        }
    }

    It 'stops with exit 2 and sends no key when the wait ends without the window in front' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $f.Front = $false
            $f.WaitThrows = $true
            (Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }).ExitCode | Should Be 2
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'stops with exit 2 and sends no key when the window is still not in front after the wait (it waits only once)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $f.Front = $false
            $f.OnWait = { $f.Front = $false }.GetNewClosure()
            (Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }).ExitCode | Should Be 2
            @(Get-Calls $f 'WaitFg:*').Count | Should Be 1
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'stops with exit 2 and sends no key when the person switched the main window to another tab while it waited' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $f.WindowsQueue.Enqueue(@($MainWin))
            $f.Front = $false
            $f.OnWait = { $f.Screen = 'other' }.GetNewClosure()
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '채팅'
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'reads the screen once more right before the first key (after the idle wait and the raise), not only at the start' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            $iRaise = $f.Calls.IndexOf('Raise:10:카카오톡')
            $iOpen = $f.Calls.IndexOf('OpenSearch:10:카카오톡')
            $screensBetween = 0
            for ($i = $iRaise + 1; $i -lt $iOpen; $i++) { if ($f.Calls[$i] -eq 'Screen') { $screensBetween++ } }
            $screensBetween | Should Be 1
        }
    }

    It 'stops with exit 2 and sends no key when the person switched the main window to another tab during the idle wait (the first screen read is already stale then)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-OpenScenario
            $f.OnIdle = { $f.Screen = 'other' }.GetNewClosure()
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Match '채팅'
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'stops with exit 3 and sends no key when the main window disappeared while it waited' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $f.WindowsQueue.Enqueue(@())
            $f.Front = $false
            (Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }).ExitCode | Should Be 3
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'reuses the room window the person opened while it waited, without any key (not opened by the kit)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 77 '테스트방')))
            $f.Front = $false
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $false
            $r.Hwnd | Should Be 77
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'does not close a window the person opened while it waited (it counts as already there, not as a new window of the kit)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $other = New-Win 55 '다른창'
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            foreach ($i in 1..3) { $f.WindowsQueue.Enqueue(@($MainWin, $other)) }
            $f.WindowsQueue.Enqueue(@($MainWin, $other, (New-Win 20 '테스트방')))
            $f.Front = $false
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            $r.Hwnd | Should Be 20
            @(Get-Calls $f 'Close:55:*').Count | Should Be 0
        }
    }

    It 'the real provider has both steps, and they only raise the window or read the foreground (no key, no click)' {
        $p = Get-DefaultRoomProvider
        $p.ContainsKey('Raise') | Should Be $true
        $p.ContainsKey('WaitForeground') | Should Be $true
        $p.Raise.ToString() | Should Match 'Set-KakaoWindowFront'
        $p.WaitForeground.ToString() | Should Match 'Wait-KakaoForeground'
    }
}

Describe 'Room: 연 뒤 확인' {
    It 'closes no window when the one new window has a different title (the kit cannot confirm it opened it): search closed, exit 2' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $other = New-Win 30 '다른 채팅'
            foreach ($i in 1..3) { $f.WindowsQueue.Enqueue(@($MainWin, $other)) }
            $f.WindowsQueue.Enqueue(@($MainWin, $other, (New-Win 40 '엉뚱한방')))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            $e.Message | Should Be (Get-Msg -Key 'room.originUnclear' -FormatArgs @('테스트방'))
            @(Get-Calls $f 'Close:*').Count | Should Be 0
            (Get-Calls $f 'Esc:*').Count | Should Be 1
            $f.Screen | Should Be 'chat-list'
        }
    }

    It 'closes nothing when another window shows up first and the room window only later (with or without an untitled window)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($extra in @($null), @((New-Win 41 ''))) {
                $f = New-FakeRoomProvider
                foreach ($i in 1..3) { $f.WindowsQueue.Enqueue(@($MainWin)) }
                $f.WindowsQueue.Enqueue(@(@($MainWin, (New-Win 40 '다른창')) + @($extra | Where-Object { $null -ne $_ })))
                $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 40 '다른창'), (New-Win 20 '테스트방')))
                $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
                $e.ExitCode | Should Be 2
                @(Get-Calls $f 'Close:*').Count | Should Be 0
            }
        }
    }

    It 'waits through a new window that has no title yet and never closes it' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            foreach ($i in 1..3) { $f.WindowsQueue.Enqueue(@($MainWin)) }
            $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 41 '')))
            $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 41 ''), (New-Win 20 '테스트방')))
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.Hwnd | Should Be 20
            @(Get-Calls $f 'Close:*').Count | Should Be 0
        }
    }

    It 'times out with exit 3 when no room window appears, closes no window, and still closes the search' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            @(Get-Calls $f 'Close:*').Count | Should Be 0
            @(Get-Calls $f 'Enter:*').Count | Should Be 1
            @(Get-Calls $f 'Esc:*').Count | Should Be 1
        }
    }

    # 방 창의 제목은 글자 그대로 같을 때만 그 방이다. 비슷한 이름의 창이 이미 열려 있고 검색 첫 결과가 그 방이면 Enter 는 그 창으로 가서 새 창이 생기지 않는다.
    It 'does not take an already open window with a similar title for the room: times out, closes nothing, and says to check the tab' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($similar in '테스트방 2', '테스트방 ', ' 테스트방', '테스트', '(2) 테스트방') {
                $f = New-FakeRoomProvider
                $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 30 $similar)))
                $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
                $e.ExitCode | Should Be 3
                $e.Data['kitReason'] | Should Be 'room.openTimeout'
                $e.Message | Should Be (Get-Msg -Key 'room.openTimeout' -FormatArgs @('테스트방'))
                $e.Message | Should Match '오픈채팅 탭으로'
                @(Get-Calls $f 'Enter:*').Count | Should Be 1
                @(Get-Calls $f 'Close:*').Count | Should Be 0
                (Get-Calls $f 'Esc:*').Count | Should Be 1
            }
        }
    }

    It 'refuses (exit 2) and closes no window when two new windows both have the room name, but still closes the search' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            foreach ($i in 1..3) { $f.WindowsQueue.Enqueue(@($MainWin)) }
            $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 20 '테스트방'), (New-Win 21 '테스트방')))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            @(Get-Calls $f 'Close:*').Count | Should Be 0
            @(Get-Calls $f 'Esc:*').Count | Should Be 1
        }
    }

    It 'closes the search even when Enter fails, and keeps the original error' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.EnterThrows = $true
            $f.WindowsQueue.Enqueue(@($MainWin))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.Message | Should Be 'enter broke'
            @(Get-Calls $f 'Esc:*').Count | Should Be 1
        }
    }

    It 'still returns the opened window and records a warning when the search cannot be closed afterwards (Esc fails or does not work)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($mode in 'throws', 'noeffect') {
                Clear-KitWarnings
                $f = New-OpenScenario
                if ($mode -eq 'throws') { $f.EscThrows = $true } else { $f.EscWorks = $false }
                $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
                $r.OpenedByKit | Should Be $true
                $r.Hwnd | Should Be 20
                @(Get-KitWarnings).Count | Should Be 1
                Clear-KitWarnings
            }
        }
    }

    It 'does not add a warning when everything went fine' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            Clear-KitWarnings
            $f = New-OpenScenario
            $null = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            @(Get-KitWarnings).Count | Should Be 0
        }
    }
}

Describe 'Room: 누가 연 창인지 알 수 없으면 닫지 않고 멈춘다' {
    It 'treats a same-name window that appeared during the idle wait as opened by the person: no key, not opened by the kit (the raise succeeds at once)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $during = @($MainWin, (New-Win 77 '테스트방'))
            $f.OnIdle = { $f.Last = $during }.GetNewClosure()
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $false
            $r.Hwnd | Should Be 77
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'never closes another window the person opened during the idle wait, and still opens the room' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $during = @($MainWin, (New-Win 55 '다른창'))
            $after = @($MainWin, (New-Win 55 '다른창'), (New-Win 20 '테스트방'))
            $f.OnIdle = { $f.Last = $during }.GetNewClosure()
            $f.OnEnter = { $f.Last = $after }.GetNewClosure()
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            $r.Hwnd | Should Be 20
            @(Get-Calls $f 'Close:*').Count | Should Be 0
        }
    }

    It 'does not press Enter (exit 2, closes nothing) when a titled window appeared between the first key and Enter, whatever its name' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($name in '테스트방', '다른창') {
                $f = New-FakeRoomProvider
                $f.WindowsQueue.Enqueue(@($MainWin))
                $during = @($MainWin, (New-Win 77 $name))
                $f.OnPaste = { $f.Last = $during }.GetNewClosure()
                $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
                $e.ExitCode | Should Be 2
                $e.Message | Should Be (Get-Msg -Key 'room.originUnclear' -FormatArgs @('테스트방'))
                @(Get-Calls $f 'Enter:*').Count | Should Be 0
                @(Get-Calls $f 'Close:*').Count | Should Be 0
            }
        }
    }

    It 'never claims or closes an untitled window that appeared before Enter and got the room name afterwards' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $untitled = @($MainWin, (New-Win 41 ''))
            $titled = @($MainWin, (New-Win 41 '테스트방'))
            $f.OnPaste = { $f.Last = $untitled }.GetNewClosure()
            $f.OnEnter = { $f.Last = $titled }.GetNewClosure()
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            @(Get-Calls $f 'Close:*').Count | Should Be 0
        }
    }

    It 'closes nothing and does not claim a window when the person touched the keyboard or mouse after Enter (room name or not)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($name in '테스트방', '다른창') {
                $f = New-FakeRoomProvider
                $f.WindowsQueue.Enqueue(@($MainWin))
                $after = @($MainWin, (New-Win 20 $name))
                $f.OnEnter = { $f.Last = $after; $f.Untouched = $false }.GetNewClosure()
                $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
                $e.ExitCode | Should Be 2
                $e.Message | Should Be (Get-Msg -Key 'room.originUnclear' -FormatArgs @('테스트방'))
                @(Get-Calls $f 'Close:*').Count | Should Be 0
            }
        }
    }

    It 'accepts only a real $true as untouched (anything else closes nothing)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($answer in $null, 'True', 1) {
                $f = New-FakeRoomProvider
                $f.Untouched = $answer
                $f.WindowsQueue.Enqueue(@($MainWin))
                $after = @($MainWin, (New-Win 40 '엉뚱한방'))
                $f.OnEnter = { $f.Last = $after }.GetNewClosure()
                (Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }).ExitCode | Should Be 2
                @(Get-Calls $f 'Close:*').Count | Should Be 0
            }
        }
    }

    It 'closes neither window when two new windows with different titles appear (only one of them can be the one the kit opened)' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($second in '테스트방', '또다른방') {
                $f = New-FakeRoomProvider
                $f.WindowsQueue.Enqueue(@($MainWin))
                $after = @($MainWin, (New-Win 20 $second), (New-Win 40 '엉뚱한방'))
                $f.OnEnter = { $f.Last = $after }.GetNewClosure()
                $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
                $e.ExitCode | Should Be 2
                @(Get-Calls $f 'Close:*').Count | Should Be 0
            }
        }
    }

    It 'the real provider answers "not untouched" when there is no input baseline' {
        Reset-InputBaseline
        $p = Get-DefaultRoomProvider
        $p.ContainsKey('InputUntouched') | Should Be $true
        (& $p.InputUntouched) | Should Be $false
    }
}

Describe 'Room: Close-KitOpenedWindow' {
    It 'does nothing for a window the kit did not open' {
        $f = New-FakeRoomProvider
        $opened = [pscustomobject]@{ Hwnd = 77; Title = '테스트방'; OpenedByKit = $false }
        Close-KitOpenedWindow -Opened $opened -Provider $f.Provider | Should Be $false
        $f.Calls.Count | Should Be 0
    }

    It 'closes only the window the kit opened, once, with its own handle and title' {
        $f = New-FakeRoomProvider
        $opened = [pscustomobject]@{ Hwnd = 20; Title = '테스트방'; OpenedByKit = $true }
        Close-KitOpenedWindow -Opened $opened -Provider $f.Provider | Should Be $true
        $f.Calls.Count | Should Be 1
        $f.Calls[0] | Should Be 'Close:20:테스트방'
    }
}

Describe 'Room: 기본 제공자는 라이브러리를 스크립트 범위로 불러온 환경에서도 동작한다' {
    It 'PasteText and CloseSearch find Send-KeyCombo when the libraries are dot-sourced inside a script file (a closure cannot see script-scope functions)' {
        # 실제 사고: 스크립트 파일 안에서 라이브러리를 불러오면 함수가 스크립트 범위에 생긴다. .GetNewClosure() 로 만든 블록은 전역만 보여서
        # Send-KeyCombo 를 못 찾는다(S5 에서 Ctrl+F·Ctrl+A 뒤 붙여넣기에서 멈춤). 시험은 키 전송과 클립보드를 가짜로 바꿔 입력 없이 확인한다.
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('room-scope-' + [guid]::NewGuid().ToString('N') + '.ps1')
        $body = @"
`$ErrorActionPreference = 'Stop'
foreach (`$n in 'Messages.ko', 'Paths', 'Errors', 'Config', 'Log', 'Win32', 'Guard', 'Clip', 'InputProbe', 'Room') { . (Join-Path '$kitLibDir' "`$n.ps1") }
`$script:seen = @()
function Send-KeyCombo { param(`$Hwnd, `$Keys, `$ExpectedTitle) `$script:seen += (`$Keys + '@' + `$ExpectedTitle) }
function Use-TextClipboard { param(`$Text, [scriptblock]`$Action) & `$Action }
`$p = Get-DefaultRoomProvider
& `$p.PasteText 1 'abc' 'title'
& `$p.CloseSearch 1 '카카오톡'
'SEEN=' + (`$script:seen -join ',')
"@
        try {
            [System.IO.File]::WriteAllText($tmp, $body, (New-Object System.Text.UTF8Encoding($true)))
            # -File 은 스크립트가 전역 범위에서 돌아 함수가 전역이 된다(사고를 못 잡는다). 실제 실행처럼 호출 연산자(&)로 부른다.
            $out = (& powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -Command "& '$tmp'" 2>&1 | Out-String)
            $out | Should Match 'SEEN=Ctrl\+V@title,Esc@카카오톡'
        }
        finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Room: 방 창이 안 열렸을 때의 기록 단서 (이미 가진 값만, 방 이름·본문 없음)' {
    It 'adds the screen, the untitled window count and the front wait to the timeout stop without any extra reading or key' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            $e.Data['kitReason'] | Should Be 'room.openTimeout'
            Get-KitStopReason $e | Should Be 'reason=room.openTimeout screen=chat-list untitled=0 frontWait=no'
            # 단서 때문에 사람 손 확인 같은 읽기를 더 하지 않는다.
            @(Get-Calls $f 'Untouched').Count | Should Be 0
            (Get-InputCalls $f) -join ',' | Should Be 'OpenSearch:10:카카오톡,Paste:10:테스트방:카카오톡,Enter:10:카카오톡,Esc:10:카카오톡'
        }
    }

    It 'says the timeout came after waiting for the person to click the main window' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $f.Front = $false
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            @(Get-Calls $f 'WaitFg:*').Count | Should Be 1
            Get-KitStopReason $e | Should Be 'reason=room.openTimeout screen=chat-list untitled=0 frontWait=yes'
        }
    }

    It 'counts the new windows that still have no title and closes none of them' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            foreach ($i in 1..3) { $f.WindowsQueue.Enqueue(@($MainWin)) }
            $f.WindowsQueue.Enqueue(@($MainWin, (New-Win 41 '')))
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $e.ExitCode | Should Be 3
            $e.Data['kitRoomUntitled'] | Should Be '1'
            @(Get-Calls $f 'Close:*').Count | Should Be 0
        }
    }

    It 'lets only the fixed words and numbers into the log reason, even when the values are plain English' {
        $e = New-Object System.Exception('x')
        $e.Data['kitReason'] = 'room.openTimeout'
        foreach ($bad in 'MySecretRoom', 'Chat-List', 'chat-list MySecretRoom', "chat-list`nMySecretRoom", '') {
            foreach ($k in 'kitRoomScreen', 'kitRoomUntitled', 'kitRoomFrontWait') { $e.Data[$k] = $bad }
            Get-KitStopReason $e | Should BeExactly 'reason=room.openTimeout screen=unknown untitled=unknown frontWait=unknown'
        }
        $e.Data['kitRoomScreen'] = 'chat-search'; $e.Data['kitRoomUntitled'] = '12'; $e.Data['kitRoomFrontWait'] = 'yes'
        Get-KitStopReason $e | Should BeExactly 'reason=room.openTimeout screen=chat-search untitled=12 frontWait=yes'
    }

    It 'a provider that answers the screen reading with other English text stops before any key and leaves that text out of the log' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-FakeRoomProvider
            $f.WindowsQueue.Enqueue(@($MainWin))
            $f.Provider.MainScreen = { param($hwnd) 'MySecretRoom' }
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            Get-KitStopReason $e | Should Not Match 'MySecretRoom'
            @(Get-InputCalls $f).Count | Should Be 0
        }
    }
}

Describe 'Room: 소스 규칙' {
    It 'Room.ps1 sends only Ctrl+F, Ctrl+V, Enter and Esc as keys (never Ctrl+A, the add-friend shortcut), closes windows only through Close-KakaoWindow, and does not call Win32 directly' {
        $src = Get-Content -LiteralPath (Join-Path $kitLibDir 'Room.ps1') -Raw -Encoding UTF8
        $keys = @([regex]::Matches($src, "-Keys '([^']*)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        ($keys -join ',') | Should Be 'Ctrl+F,Ctrl+V,Enter,Esc'
        # Enter 는 검색이 열렸음을 확인한 뒤 딱 한 곳에서만, Esc 도 딱 한 곳(검색 닫기 제공자)에서만 보낸다. Delete·Backspace·Ctrl+A 는 방 열기에서 절대 보내지 않는다.
        @([regex]::Matches($src, "-Keys 'Enter'")).Count | Should Be 1
        @([regex]::Matches($src, "-Keys 'Esc'")).Count | Should Be 1
        $src | Should Not Match "-Keys '(Delete|Backspace|Ctrl\+A)"
        $src | Should Not Match '\[KakaoWin32\]::'
        $src | Should Not Match 'PostClose|SendInput|mouse_event'
    }

    It 'Esc is sent only from the search-closing helper after it read that a search is open, and the helper is the only caller of the provider step' {
        $src = Get-Content -LiteralPath (Join-Path $kitLibDir 'Room.ps1') -Raw -Encoding UTF8
        $code = (($src -split "`r?`n") | Where-Object { $_.TrimStart() -notmatch '^#' }) -join "`n"
        @([regex]::Matches($code, '& \$Provider\.CloseSearch')).Count | Should Be 1
        $start = $code.IndexOf('function Close-KakaoMainSearch')
        $start | Should BeGreaterThan -1
        $helper = $code.Substring($start)
        $helperEnd = $helper.IndexOf("`nfunction ", 10)
        if ($helperEnd -gt 0) { $helper = $helper.Substring(0, $helperEnd) }
        $helper.IndexOf('& $Provider.CloseSearch') | Should BeGreaterThan $helper.IndexOf('chat-search')
        $helper | Should Match "-cne 'chat-search'"
    }

    It 'no longer uses the screen text reader (OCR) or fixed pixel positions to decide anything' {
        $src = Get-Content -LiteralPath (Join-Path $kitLibDir 'Room.ps1') -Raw -Encoding UTF8
        $code = (($src -split "`r?`n") | Where-Object { $_.TrimStart() -notmatch '^#' }) -join "`n"
        $code | Should Not Match 'Test-OpenChatTab|Test-SearchResultSingle|Test-OcrAvailable|Get-RoomFailureHint|OcrAvailable|ResultIsSingle|TabIsOpenChat|FirstResultRow|RoomAnchors'
    }

    It 'opens the search with Ctrl+F and has no click on a search-icon spot (the same spot is a different button on other tabs)' {
        $src = Get-Content -LiteralPath (Join-Path $kitLibDir 'Room.ps1') -Raw -Encoding UTF8
        $src | Should Match "-Keys 'Ctrl\+F'"
        $src | Should Not Match 'SearchIcon'
        $src | Should Not Match '0\.714'
    }

    It 'has no mouse click anywhere in room opening (the first result is opened with Enter, so no click position is needed)' {
        $src = Get-Content -LiteralPath (Join-Path $kitLibDir 'Room.ps1') -Raw -Encoding UTF8
        $code = (($src -split "`r?`n") | Where-Object { $_.TrimStart() -notmatch '^#' }) -join "`n"
        $code | Should Not Match 'Invoke-RelClick|ClickAt|DoubleClick|mouse_event|SendInput|\bClick\s*='
        $code | Should Not Match '& \$Provider\.Click'
    }

    It 'the real provider presses keys only with the guarded key sender, reads the screen with the structure reader, and has no click or OCR member' {
        $p = Get-DefaultRoomProvider
        $p.ContainsKey('PressEnter') | Should Be $true
        $p.ContainsKey('Click') | Should Be $false
        foreach ($gone in 'OcrAvailable', 'ResultIsSingle', 'TabIsOpenChat', 'Explain') { $p.ContainsKey($gone) | Should Be $false }
        ($p.PressEnter.ToString()).Contains("'Enter'") | Should Be $true
        ($p.CloseSearch.ToString()).Contains("'Esc'") | Should Be $true
        ($p.MainScreen.ToString()).Contains('Get-KakaoMainScreen') | Should Be $true
    }
}

# 방 창이 Enter 뒤 $DelayMs 가 지나야 보이는 가짜 시계(기다린 시간은 $script:waited).
function New-SlowScenario([int]$DelayMs) {
    $f = New-FakeRoomProvider
    $script:slow = $f
    $script:clock = 0; $script:enterAt = $null; $script:delay = $DelayMs; $script:waited = 0
    $f.Provider.PressEnter = { param($hwnd, $title) [void]$script:slow.Calls.Add(('Enter:{0}:{1}' -f $hwnd, $title)); $script:enterAt = $script:clock }
    $f.Provider.Sleep = { param($ms) $script:clock += $ms }
    $f.Provider.Windows = {
        $list = @($MainWin)
        if ($null -ne $script:enterAt) {
            $passed = $script:clock - $script:enterAt
            if ($passed -le 20000) { $script:waited = $passed }
            if ($passed -ge $script:delay) { $list += (New-Win 20 '테스트방') }
        }
        $list
    }
    return $f
}

Describe 'Room: 긴 창 대기(-LongWindowWait)는 켠 때만 (KK-SAVE-STABLE ④)' {
    It '켜지 않으면(open·send) 전처럼 8초에서 멈춘다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = New-SlowScenario 12000
            $err = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $f.Provider }
            $err.Data['kitReason'] | Should BeExactly 'room.openTimeout'
            $script:waited | Should Be 8000
            @(Get-Calls $f 'Enter:*').Count | Should Be 1
        }
    }

    It '켜면 12초에 생긴 창을 열고, 맨 앞 클릭을 기다린 두 번째 실행에도 이어진다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            foreach ($front in $true, $false) {
                $f = New-SlowScenario 12000
                $f.Front = $front
                $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider -LongWindowWait
                $r.OpenedByKit | Should Be $true
                $r.Hwnd | Should Be 20
                @(Get-Calls $f 'Enter:*').Count | Should Be 1
                @(Get-Calls $f 'WaitFg:*').Count | Should Be $(if ($front) { 0 } else { 1 })
            }
        }
    }

    It '이 스위치를 쓰는 곳은 export 명령 하나뿐이다' {
        $users = @(Get-ChildItem -LiteralPath $kitLibDir -Filter *.ps1 | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw -Encoding UTF8) -match 'LongWindowWait' } | ForEach-Object { $_.Name } | Sort-Object)
        ($users -join ',') | Should BeExactly 'ExportCommand.ps1,Room.ps1'
    }
}

# 진단 기록을 켠 가짜: 기록 줄은 $f.Lines, 메인 창 보임은 $f.Shown. 실제 기록 파일·창은 쓰지 않는다.
function Enable-FakeRoomLog($f) {
    $script:diag = $f
    $f.Lines = (New-Object System.Collections.ArrayList)
    $f.Shown = $true
    $f.Provider.MainVisible = { param($hwnd) $script:diag.Shown }
    $f.Provider.Log = { param($line) [void]$script:diag.Lines.Add([string]$line) }
    return $f
}
function Get-RoomWarningKeys { return (@(Get-KitWarningEntries | ForEach-Object { $_.Key }) -join ',') }

Describe 'Room: 검색 닫기 진단 기록 (KK-MAINHIDE, 읽기와 기록만)' {
    It '정상 흐름은 끝 닫기 한 줄을 남기고, 키·화면 읽기 순서는 기록이 없을 때와 같다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $plain = New-OpenScenario
            [void](Open-KakaoRoom -Name '테스트방' -Provider $plain.Provider)
            $f = Enable-FakeRoomLog (New-OpenScenario)
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.OpenedByKit | Should Be $true
            ($f.Calls -join ',') | Should BeExactly ($plain.Calls -join ',')
            $f.Lines.Count | Should Be 1
            $f.Lines[0] | Should BeExactly 'searchClose at=end screen=chat-search esc=sent after=chat-list mainBefore=yes mainAfter=yes'
        }
    }

    It 'Esc 뒤에 메인 창이 안 보이면 그대로 적고, 결과와 안내는 전과 같다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            Clear-KitWarnings
            $f = Enable-FakeRoomLog (New-OpenScenario)
            $f.Provider.CloseSearch = { param($hwnd, $title) [void]$script:diag.Calls.Add(('Esc:{0}:{1}' -f $hwnd, $title)); $script:diag.Shown = $false }
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.Hwnd | Should Be 20
            $f.Lines[0] | Should BeExactly 'searchClose at=end screen=chat-search esc=sent after=chat-search mainBefore=yes mainAfter=no'
            Get-RoomWarningKeys | Should BeExactly 'room.searchLeftOpen'
            @(Get-Calls $f 'Esc:*').Count | Should Be 1
        }
    }

    It '가드가 거절하면 refused 와 이유 코드, 나갔는지 모르면 failed 로 적고 다시 보내지 않는다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $cases = @(
                @{ Error = (New-GuardError -Key 'guard.notForeground'); Esc = 'refused'; Reason = 'guard.notForeground' }
                @{ Error = (New-GuardError -Key 'guard.userInterference'); Esc = 'refused'; Reason = 'guard.userInterference' }
                @{ Error = (New-GuardError -Key 'guard.sendFailed'); Esc = 'failed'; Reason = 'guard.sendFailed' }
                @{ Error = (New-Object System.Management.Automation.RuntimeException -ArgumentList @('C:\secret\테스트방')); Esc = 'failed'; Reason = 'type-RuntimeException' }
            )
            foreach ($case in $cases) {
                Clear-KitWarnings
                $f = Enable-FakeRoomLog (New-OpenScenario)
                $script:diagError = $case.Error
                $f.Provider.CloseSearch = { param($hwnd, $title) [void]$script:diag.Calls.Add(('Esc:{0}:{1}' -f $hwnd, $title)); throw $script:diagError }
                $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
                $r.OpenedByKit | Should Be $true
                $f.Lines.Count | Should Be 1
                $f.Lines[0] | Should BeExactly ('searchClose at=end screen=chat-search esc={0} after=chat-search mainBefore=yes mainAfter=yes reason={1}' -f $case.Esc, $case.Reason)
                Get-RoomWarningKeys | Should BeExactly 'room.searchLeftOpen'
                @(Get-Calls $f 'Esc:*').Count | Should Be 1
            }
        }
    }

    It '검색 화면이 아니면 키 없이 esc=none 이고, 모르는 화면 낱말은 옮겨 적지 않는다' {
        foreach ($case in @(@{ Screen = 'chat-list'; Word = 'chat-list'; Closed = $true }, @{ Screen = '비밀방'; Word = 'unknown'; Closed = $false })) {
            $f = Enable-FakeRoomLog (New-FakeRoomProvider)
            $f.Screen = $case.Screen
            $answer = @(Close-KakaoMainSearch -Main 10 -Provider $f.Provider)
            $answer.Count | Should Be 1
            $answer[0] | Should Be $case.Closed
            (Get-InputCalls $f).Count | Should Be 0
            $f.Lines[0] | Should BeExactly ('searchClose at=end screen={0} esc=none after=- mainBefore=yes mainAfter=yes' -f $case.Word)
        }
    }

    It '남아 있던 검색을 먼저 닫을 때는 at=start 로 적고, 거절되면 같은 오류로 멈춘다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $f = Enable-FakeRoomLog (New-OpenScenario)
            $f.Screen = 'chat-search'
            [void](Open-KakaoRoom -Name '테스트방' -Provider $f.Provider)
            (@($f.Lines | ForEach-Object { ($_ -split ' ')[1] }) -join ',') | Should BeExactly 'at=start,at=end'

            $g = Enable-FakeRoomLog (New-OpenScenario)
            $g.Screen = 'chat-search'
            $script:diagError = New-GuardError -Key 'guard.notForeground'
            $g.Provider.CloseSearch = { param($hwnd, $title) [void]$script:diag.Calls.Add(('Esc:{0}:{1}' -f $hwnd, $title)); throw $script:diagError }
            $e = Get-ThrownError { Open-KakaoRoom -Name '테스트방' -Provider $g.Provider }
            [object]::ReferenceEquals($e, $script:diagError) | Should Be $true
            (Get-InputCalls $g) -join ',' | Should BeExactly 'Esc:10:카카오톡'
            $g.Lines[0] | Should BeExactly 'searchClose at=start screen=chat-search esc=refused after=chat-search mainBefore=yes mainAfter=yes reason=guard.notForeground'
        }
    }

    It '기록이나 창 보임 읽기가 실패하거나 값을 흘려도 결과와 키는 그대로다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $plain = New-OpenScenario
            [void](Open-KakaoRoom -Name '테스트방' -Provider $plain.Provider)
            foreach ($log in { param($line) throw 'log broke' }, { param($line) 'junk' }) {
                $f = Enable-FakeRoomLog (New-OpenScenario)
                $f.Provider.Log = $log
                $f.Provider.MainVisible = { param($hwnd) throw 'visible broke' }
                $r = @(Open-KakaoRoom -Name '테스트방' -Provider $f.Provider)
                $r.Count | Should Be 1
                $r[0].Hwnd | Should Be 20
                ($f.Calls -join ',') | Should BeExactly ($plain.Calls -join ',')
            }
            foreach ($visible in { param($hwnd) throw 'visible broke' }, { param($hwnd) 'yes' }, { param($hwnd) }) {
                $f = Enable-FakeRoomLog (New-FakeRoomProvider)
                $f.Provider.MainVisible = $visible
                (Close-KakaoMainSearch -Main 10 -Provider $f.Provider) | Should Be $true
                $f.Lines[0] | Should BeExactly 'searchClose at=end screen=chat-list esc=none after=- mainBefore=unknown mainAfter=unknown'
            }
        }
    }

    It '기록 파일을 쓸 수 없어도 방 열기 결과는 같고 기록 실패 안내만 남는다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            [System.IO.File]::WriteAllText((Get-KitPaths).LogsDir, 'not a folder')
            Clear-KitWarnings
            $f = New-OpenScenario
            $real = Get-DefaultRoomProvider
            $f.Provider.Log = $real.Log
            $f.Provider.MainVisible = { param($hwnd) $true }
            $r = Open-KakaoRoom -Name '테스트방' -Provider $f.Provider
            $r.Hwnd | Should Be 20
            Get-RoomWarningKeys | Should BeExactly 'warn.logFailed'
        }
    }

    It '실제 제공자는 보임 여부를 읽기만 하고, 기록 줄에는 방 이름이 없다' {
        Use-TempHome {
            Set-TestRooms @((New-TestRoom '테스트방'))
            $real = Get-DefaultRoomProvider
            $real.MainVisible.ToString().Trim() | Should BeExactly 'param($hwnd) Test-KakaoWindowShown -Hwnd ([long]$hwnd)'
            # 없는 창 번호로 실제 읽기를 한 번 부른다(읽기만): 참·거짓 하나가 나온다.
            $shown = @(& $real.MainVisible 0)
            $shown.Count | Should Be 1
            $shown[0] | Should Be $false
            $f = New-OpenScenario
            $f.Provider.Log = $real.Log
            $f.Provider.MainVisible = { param($hwnd) $true }
            [void](Open-KakaoRoom -Name '테스트방' -Provider $f.Provider)
            $lines = @(Get-TestLogLines)
            $lines.Count | Should Be 1
            $lines[0] | Should Match '\A\d{4}-\d\d-\d\d \d\d:\d\d:\d\d \| info \| room \| - \| searchClose at=end screen=chat-search esc=sent after=chat-list mainBefore=yes mainAfter=yes\z'
            $lines[0] | Should Not Match '테스트방|카카오톡'
        }
    }
}