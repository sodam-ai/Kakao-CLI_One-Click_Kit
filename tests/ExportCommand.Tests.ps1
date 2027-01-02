$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'InputProbe', 'Status', 'Room', 'Foreground', 'Parse', 'Export', 'Search', 'Exporter', 'Send', 'InfoCommands', 'Consent', 'ExportCommand')
. (Join-Path $here '_Load.ps1')

# kakao export 명령 계층 시험. 방 열기와 키 입력은 가짜 제공자만 쓴다(실제 카카오톡은 건드리지 않는다).
# 대신 저장 파일 만들기 -> 읽기 -> 보관 -> kakao read 는 실제 코드를 그대로 이어서 돌린다.
$MainTitle = '카카오톡'
$ExportText = @(
    '테스트방 님과 카카오톡 대화',
    '저장한 날짜 : 2026-12-01 10:00:00',
    '',
    '--------------- 2026년 12월 1일 화요일 ---------------',
    '[나] [오전 9:00] 내보낸-본문-표식'
) -join "`r`n"

function New-XWin([long]$Hwnd, [string]$Title, [string]$Class = 'EVA_Window_Dblclk') { [pscustomobject]@{ Hwnd = $Hwnd; Title = $Title; Class = $Class; ProcessName = 'KakaoTalk' } }

# 방 열기 가짜와 내보내기 가짜가 같은 호출 기록($s.Calls)에 적는다. 파일은 가짜 Enter 가 실제로 만든다.
function New-FakeExportFlow {
    $s = @{
        Calls = (New-Object System.Collections.ArrayList)
        RoomOpen = $false; AlreadyOpen = $false; Screen = 'chat-list'; Phase = 0
        DialogAppears = $true; LateFile = $false; FileText = $ExportText; Path = $null; Mode = 'full'; Confirm = $true; Boom = $false; CloseThrows = $false
    }
    # 닫은 블록(.GetNewClosure)은 이 파일의 함수를 못 찾으므로 창 객체를 미리 만들어 둔다.
    $s.MainWin = New-XWin 10 '카카오톡'; $s.RoomWin = New-XWin 20 '테스트방'; $s.DialogWin = New-XWin 9 '다른 이름으로 저장' '#32770'
    [void][System.IO.Directory]::CreateDirectory((Join-Path $env:KAKAO_KIT_HOME 'verify'))
    $s.Path = Join-Path $env:KAKAO_KIT_HOME ('verify\v' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.txt')
    $s.Unused = Join-Path $env:KAKAO_KIT_HOME ('v' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.txt')
    $room = @{
        Windows     = { $list = @($s.MainWin); if ($s.RoomOpen -or $s.AlreadyOpen) { $list += $s.RoomWin }; $list }.GetNewClosure()
        WaitIdle    = { [void]$s.Calls.Add('WaitIdle') }.GetNewClosure()
        # 첫 키 직전의 맨 앞 확인: 이 시험들에서는 창이 이미 맨 앞이다(기다림 자체의 시험은 Room·Exporter·Foreground 시험이 맡는다).
        Raise       = { param($hwnd, $title) $true }
        WaitForeground = { param($hwnd) }
        PressEnter  = { param($hwnd, $title) [void]$s.Calls.Add('Key:OpenEnter'); if ($s.Boom) { throw 'SECRET-RAW-ERROR' }; $s.RoomOpen = $true }.GetNewClosure()
        PasteText   = { param($hwnd, $text, $title) [void]$s.Calls.Add('Key:OpenPaste') }.GetNewClosure()
        OpenSearch  = { param($hwnd, $title) [void]$s.Calls.Add('Key:OpenSearch'); $s.Screen = 'chat-search' }.GetNewClosure()
        MainScreen  = { param($hwnd) $s.Screen }.GetNewClosure()
        InputUntouched = { $true }
        CloseSearch = { param($hwnd, $title) [void]$s.Calls.Add('Key:Esc'); $s.Screen = 'chat-list' }.GetNewClosure()
        CloseWindow = { param($hwnd, $title) [void]$s.Calls.Add(('Close:{0}:{1}' -f $hwnd, $title)); if ($s.LateFile) { [System.IO.File]::WriteAllText($s.Path, $s.FileText) }; if ($s.CloseThrows) { throw 'close failed' }; if ($hwnd -eq 20 -and -not $s.CloseIgnored) { $s.RoomOpen = $false } }.GetNewClosure()
        Sleep       = { param($ms) }.GetNewClosure()
    }
    $exporter = @{
        Windows       = { $list = @($s.MainWin, $s.RoomWin); if ($s.Phase -eq 1 -and $s.DialogAppears) { $list += $s.DialogWin }; $list }.GetNewClosure()
        MakePath      = { $s.Path }.GetNewClosure()
        WaitIdle      = { [void]$s.Calls.Add('WaitIdle') }.GetNewClosure()
        Raise         = { param($hwnd, $title) $true }
        WaitForeground = { param($hwnd) }
        PressCtrlS    = { param($hwnd, $title) [void]$s.Calls.Add('Key:CtrlS'); $s.Phase = 1 }.GetNewClosure()
        DialogOwner   = { param($dlg) [long]20 }
        FileNameFocus = { param($dlg) $true }
        PasteText     = { param($dlg, $text, $title) [void]$s.Calls.Add('Key:SavePaste') }.GetNewClosure()
        FileNameValue = { param($dlg) $s.Path }.GetNewClosure()
        PressEnter    = { param($dlg, $title, $finalCheck) if ($null -ne $finalCheck) { & $finalCheck }; [void]$s.Calls.Add('Key:SaveEnter'); $s.Phase = 2; if (-not $s.LateFile) { [System.IO.File]::WriteAllText($s.Path, $s.FileText, (New-Object System.Text.UTF8Encoding($false))) } }.GetNewClosure()
        FileReady     = { param($p) Test-Path -LiteralPath $p -PathType Leaf }
        ReadExport    = { param($p) ConvertFrom-KakaoExport -Path $p }
        DeleteFile    = { param($p) [System.IO.File]::Delete($p) }
        CloseWindow   = { param($hwnd, $title) [void]$s.Calls.Add(('CloseDialog:{0}' -f $hwnd)) }.GetNewClosure()
        Sleep         = { param($ms) }
    }
    $s.Provider = @{
        Room              = $room
        Exporter          = $exporter
        Mode              = { $s.Mode }.GetNewClosure()
        ConfirmUnverified = { [void]$s.Calls.Add('Ask'); $s.Confirm }.GetNewClosure()
    }
    return $s
}

function Set-XRooms([object[]]$Rooms) { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = $Rooms }) }
function New-XRoom([string]$Type = 'open', [bool]$AiRead = $false) { [pscustomobject]@{ name = '테스트방'; type = $Type; verified = $true; canRead = $true; canSend = $true; selfOnly = $true; aiRead = $AiRead; aiSend = $false } }
function Get-XKeys($s) { return @($s.Calls | Where-Object { $_ -like 'Key:*' }) }
function Get-XStored { return [System.IO.Path]::Combine((Get-ExportRoomDir -Room '테스트방'), 'latest.txt') }
function Invoke-XOutput([scriptblock]$Command) {
    $all = @(& $Command 6>&1)
    $code = @($all | Where-Object { $_ -is [int] })
    $text = (@($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ }) -join "`n")
    @{ Exit = $code[$code.Count - 1]; Out = $text }
}
function Invoke-X([string[]]$Argv, [hashtable]$Provider) { return (Invoke-XOutput { Invoke-ExportCommand -Argv $Argv -Provider $Provider }) }

Describe 'ExportCommand: 입력 전에 멈추는 경우 (키 0)' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'exits 1 with the usage and makes no call for no room, two rooms, an unknown option, a duplicate option and different letter case' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($argv in @(@(), @('테스트방', '테스트방'), @('테스트방', '--out'), @('테스트방', '--human', '--human'), @('테스트방', '--HUMAN'), @(''))) {
                $f = New-FakeExportFlow
                $r = Invoke-X $argv $f.Provider
                $r.Exit | Should Be 1
                $r.Out | Should Match '사용법'
                $f.Calls.Count | Should Be 0
            }
        }
    }

    It 'refuses a room that is not allowed, and an AI call for a room without AI reading, with no key' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $false))
            foreach ($name in '다른방', '테스트방') {
                $f = New-FakeExportFlow
                (Invoke-X @($name) $f.Provider).Exit | Should Be 6
                $f.Calls.Count | Should Be 0
            }
            # 허용하지 않은 방에는 시험 안 한 버전에서도 사람에게 버전 질문을 하지 않는다.
            function Test-InputRedirected { return $false }
            $f = New-FakeExportFlow
            $f.Mode = 'readonly'
            (Invoke-X @('다른방', '--human') $f.Provider).Exit | Should Be 6
            $f.Calls.Count | Should Be 0
        }
    }

    It 'blocks an AI on an unverified KakaoTalk version (exit 4) without asking anything or sending any key, also for odd mode values' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($mode in 'readonly', 'FULL', 'full ', '', $null) {
                $f = New-FakeExportFlow
                $f.Mode = $mode
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 4
                $f.Calls.Count | Should Be 0
                Test-Path -LiteralPath (Get-XStored) | Should Be $false
            }
        }
    }

    It 'asks a human on an unverified version; any answer but a real true stops with no key, true goes on' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-XRooms @((New-XRoom))
            foreach ($answer in $false, $null, 'true', 1) {
                $f = New-FakeExportFlow
                $f.Mode = 'readonly'; $f.Confirm = $answer
                (Invoke-X @('테스트방', '--human') $f.Provider).Exit | Should Be 1
                (Get-XKeys $f).Count | Should Be 0
            }
            $f = New-FakeExportFlow
            $f.Mode = 'readonly'
            $r = Invoke-X @('테스트방', '--human') $f.Provider
            $r.Exit | Should Be 0
            @($f.Calls | Where-Object { $_ -ceq 'Ask' }).Count | Should Be 1
            $r.Out | Should Match '시험해 본 적 없는'
        }
    }

    It 'refuses to run while another run holds the lock: exit 2 and no call' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            Enter-KitLock
            try {
                $f = New-FakeExportFlow
                (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 2
                $f.Calls.Count | Should Be 0
            }
            finally { Exit-KitLock }
        }
    }

    It 'stops without touching anything when an injected provider is missing a part (never falls back to the real one)' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($missing in 'Room', 'Exporter', 'Mode', 'ConfirmUnverified') {
                $f = New-FakeExportFlow
                $f.Provider.Remove($missing)
                (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 3
                $f.Calls.Count | Should Be 0
            }
        }
    }

    It 'refuses a room window that is already open: no Ctrl+S, and that window is not closed' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.AlreadyOpen = $true
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $r.Out | Should Match '이미 열려'
            (Get-XKeys $f).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 0
        }
    }

    It 'another window shows up after Enter before the room window: exit 2, nothing exported, nothing closed' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $other = New-XWin 30 '다른창'
            $late = @{ Reads = 0 }
            $f.Provider.Room.Windows = {
                $list = @($f.MainWin)
                if ($f.RoomOpen) { $late.Reads++; $list += $other; if ($late.Reads -gt 1) { $list += $f.RoomWin } }
                $list
            }.GetNewClosure()
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            @($f.Calls | Where-Object { $_ -ceq 'Key:CtrlS' }).Count | Should Be 0
            @($f.Calls | Where-Object { $_ -like 'Close*' }).Count | Should Be 0
            Test-Path -LiteralPath (Get-XStored) | Should Be $false
        }
    }
}

Describe 'ExportCommand: 내보내서 보관하고 읽기까지' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'after kakao export, kakao read shows the exported message and kakao search finds it' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '1개'
            $read = Invoke-XOutput { Invoke-ReadCommand -Argv @('테스트방') }
            $read.Exit | Should Be 0
            $read.Out | Should Match '내보낸-본문-표식'
            $found = Invoke-XOutput { Invoke-SearchCommand -Argv @('본문-표식') }
            $found.Exit | Should Be 0
            $found.Out | Should Match '내보낸-본문-표식'
        }
    }

    It 'sends only the open keys, then Ctrl+S, paste and Enter; deletes the temp file, closes only the room window it opened, frees the lock' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 0
            (Get-XKeys $f) -join '|' | Should Be 'Key:OpenSearch|Key:OpenPaste|Key:OpenEnter|Key:Esc|Key:CtrlS|Key:SavePaste|Key:SaveEnter'
            Test-Path -LiteralPath $f.Path | Should Be $false
            @($f.Calls | Where-Object { $_ -like 'Close:*' }) -join '|' | Should Be 'Close:20:테스트방'
            $null -eq $script:KitLockMutex | Should Be $true
        }
    }

    It 'tells the user to keep hands off before the first key, and warns that the stored file holds other people''s messages' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $script:xOrder = $f.Calls
            function Write-Host { param($Object) [void]$script:xOrder.Add('Say:' + [string]$Object) }
            [void](Invoke-ExportCommand -Argv @('테스트방') -Provider $f.Provider)
            $calls = @($f.Calls)
            $notice = -1; $firstKey = -1
            for ($i = 0; $i -lt $calls.Count; $i++) {
                if ($notice -lt 0 -and $calls[$i] -like 'Say:*손대지*') { $notice = $i }
                if ($firstKey -lt 0 -and $calls[$i] -like 'Key:*') { $firstKey = $i }
            }
            ($notice -ge 0 -and $notice -lt $firstKey) | Should Be $true
            @($calls | Where-Object { $_ -like 'Say:*다른 사람의 대화*' }).Count | Should Be 1
        }
    }

    It 'writes the count to the log but never the exported text or a sender name line' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            [void](Invoke-X @('테스트방') $f.Provider)
            $log = [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log'))
            $log | Should Match 'export .*stored count=1'
            $log | Should Not Match '본문-표식'
            $log | Should Not Match '\[나\]|\| 나'
        }
    }

    It 'warns about the read mark for an ordinary room only' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'normal' $true))
            (Invoke-X @('테스트방') (New-FakeExportFlow).Provider).Out | Should Match '읽음 표시'
            Set-XRooms @((New-XRoom 'open' $true))
            (Invoke-X @('테스트방') (New-FakeExportFlow).Provider).Out | Should Not Match '읽음 표시'
        }
    }
}

Describe 'ExportCommand: 중간에 멈추면 보관하지 않고 정리한다' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'the save window never appears: exit 2, nothing stored, the kit-opened room window is closed, the lock is freed' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.DialogAppears = $false
            (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 2
            Test-Path -LiteralPath (Get-XStored) | Should Be $false
            @($f.Calls | Where-Object { $_ -ceq 'Close:20:테스트방' }).Count | Should Be 1
            $null -eq $script:KitLockMutex | Should Be $true
        }
    }

    It 'the saved file belongs to another room: nothing stored and the temp file is deleted' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.FileText = $ExportText.Replace('테스트방 님과', '다른방 님과')
            (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 2
            Test-Path -LiteralPath (Get-XStored) | Should Be $false
            Test-Path -LiteralPath $f.Path | Should Be $false
        }
    }

    It 'storing fails: exit 3 with the store message, no success text, and the temp file is still deleted' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            # exports 자리에 파일을 만들어 폴더 만들기를 실패시킨다.
            [System.IO.File]::WriteAllText((Get-KitPaths).ExportsDir, 'x')
            $f = New-FakeExportFlow
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 3
            $r.Out | Should Match '보관하지 못했습니다'
            $r.Out | Should Not Match '내보내 보관했습니다'
            @($f.Calls | Where-Object { $_ -ceq 'Close:20:테스트방' }).Count | Should Be 1
            $null -eq $script:KitLockMutex | Should Be $true
            Test-Path -LiteralPath $f.Path | Should Be $false
        }
    }

    It 'a failure to close the room window only adds a warning: the stored export and exit 0 stay' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.CloseThrows = $true
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '닫지 못했습니다'
            Test-Path -LiteralPath (Get-XStored) | Should Be $true
        }
    }

    It 'a close request that is silently ignored (the window stays) is reported; a window that really closes is not' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            (Invoke-X @('테스트방') (New-FakeExportFlow).Provider).Out | Should Not Match '닫지 못했습니다'
            $f = New-FakeExportFlow
            $f.CloseIgnored = $true
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '닫지 못했습니다'
        }
    }

    It 'the opened room window is replaced by another window with the same title: exit 2, no Ctrl+S, nothing stored' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.OtherWin = New-XWin 21 '테스트방'
            $f.Provider.Exporter.Windows = { @($f.MainWin, $f.OtherWin) }.GetNewClosure()
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            @($f.Calls | Where-Object { $_ -ceq 'Key:CtrlS' }).Count | Should Be 0
            Test-Path -LiteralPath (Get-XStored) | Should Be $false
        }
    }

    It 'an unexpected error exits 3 without the raw text on screen, and frees the lock' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.Boom = $true
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 3
            $r.Out | Should Not Match 'SECRET-RAW-ERROR'
            $null -eq $script:KitLockMutex | Should Be $true
        }
    }
}

Describe 'ExportCommand: 키를 보내기 전의 경로 확인과 임시 파일 정리' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'a data folder path with non-English letters stops before the room is opened (exit 3, no key): the exporter would refuse it only after opening' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'normal' $true))
            $ascii = $env:KAKAO_KIT_HOME
            $korean = Join-Path $ascii '한글폴더'
            [void][System.IO.Directory]::CreateDirectory($korean)
            Copy-Item -LiteralPath (Get-KitPaths).ConfigFile -Destination $korean
            $env:KAKAO_KIT_HOME = $korean
            try {
                $f = New-FakeExportFlow
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 3
                $r.Out | Should Match '영문'
                $f.Calls.Count | Should Be 0
            }
            finally { $env:KAKAO_KIT_HOME = $ascii }
        }
    }

    It 'only a folder on a local drive is accepted: network paths, mapped network drives and relative paths are refused' {
        $local = { param($root) [System.IO.DriveType]::Fixed }
        Test-ExportDataDirLocal -Path 'C:\Users\me\AppData\Local\KakaoKit' -DriveType $local | Should Be $true
        foreach ($bad in '\\server\share\kit', '\\?\C:\kit', '//server/share/kit', 'kit\data', 'C:kit', 'C:\한글', '') {
            Test-ExportDataDirLocal -Path $bad -DriveType $local | Should Be $false
        }
        Test-ExportDataDirLocal -Path 'Z:\kit' -DriveType { param($root) [System.IO.DriveType]::Network } | Should Be $false
        Test-ExportDataDirLocal -Path 'Z:\kit' -DriveType { param($root) throw 'cannot tell' } | Should Be $false
        # 실제 TEMP·TMP를 바꾸지 않고, 공용 문서에 쓸 수 없는 경우는 파일로 재현한다.
        Use-TempHome {
            $oldHome = $env:KAKAO_KIT_HOME
            $ascii = Split-Path -Parent $oldHome
            $korean = Join-Path $ascii '한글키트\tests'
            $blocked = (New-Item -ItemType File -Path $ascii -Name 'PublicDocs').FullName
            $homePath = Use-TempHome -Roots @($korean, $blocked, $ascii) -Body {
                (New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME -ErrorAction Stop).FullName
            }
            $homePath | Should Not Match '[^\x20-\x7E]'
            Test-ExportDataDirLocal -Path $homePath | Should Be $true
            $parent = Split-Path -Parent $homePath
            (Split-Path -Parent $parent) | Should Be $ascii
            Test-Path -LiteralPath $parent | Should Be $false
            { Use-TempHome -Roots @($korean, $blocked) -Body {} } | Should Throw 'TEMP'
            $env:KAKAO_KIT_HOME | Should Be $oldHome
        }
    }

    It 'a network data folder stops the command before anything else: exit 3, no call' {
        Use-TempHome {
            $keepHome = $env:KAKAO_KIT_HOME
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $env:KAKAO_KIT_HOME = '\\127.0.0.1\kk-no-such-share\kit'
            # 거절한 폴더에는 기록도 쓰지 않는다(기록 폴더가 그 폴더 아래에 있다).
            $script:xLogCalls = 0
            function Write-KitLog { $script:xLogCalls++ }
            try {
                $r = Invoke-X @('테스트방') $f.Provider
                $script:xLogCalls | Should Be 0
                $r.Exit | Should Be 3
                $r.Out | Should Match '내 PC 의 드라이브'
                $f.Calls.Count | Should Be 0
            }
            finally { $env:KAKAO_KIT_HOME = $keepHome }
        }
    }

    It 'removes temp export files left by an earlier run, and only files with the kit''s own temp name' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $dir = Join-Path $env:KAKAO_KIT_HOME 'verify'
            $old = Join-Path $dir 'v0123456789ab.txt'
            $keep = @('notes.txt', 'v0123456789ab.txt.bak', 'vXYZ.txt', 'V0123456789AB.txt.keep') | ForEach-Object { Join-Path $dir $_ }
            foreach ($p in @($old) + $keep) { [System.IO.File]::WriteAllText($p, $ExportText) }
            # 이름 모양이 같아도 대화 내보내기 머리글이 없으면 키트가 남긴 것으로 보지 않는다.
            $other = Join-Path $dir 'v111111111111.txt'
            [System.IO.File]::WriteAllText($other, 'x')
            (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 0
            Test-Path -LiteralPath $old | Should Be $false
            foreach ($p in $keep + $other) { Test-Path -LiteralPath $p | Should Be $true }
        }
    }

    It 'when the export stops and the temp file shows up late, it is removed before the command ends and the user is told to check the folder' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.LateFile = $true
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $r.Out | Should Match 'verify'
            Test-Path -LiteralPath $f.Path | Should Be $false
        }
    }

    It '저장 Enter 전에 일찍 멈추면, 임시 이름을 정한 뒤 그 자리에 생긴 파일은 명령이 끝나도 그대로 남고 알린다' {
        # 내용이 대화 내보내기 모양이어도 이번에 Enter 를 보내지 않았으면 지우지 않는다.
        foreach ($content in 'keep', $ExportText) {
            Use-TempHome {
                Set-XRooms @((New-XRoom 'open' $true))
                $f = New-FakeExportFlow
                $late = $content   # 닫힌 블록은 이 블록의 지역 변수만 가져간다
                $f.DialogAppears = $false
                $f.Provider.Exporter.PressCtrlS = { param($hwnd, $title) [void]$f.Calls.Add('Key:CtrlS'); $f.Phase = 1; [System.IO.File]::WriteAllText($f.Path, $late) }.GetNewClosure()
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 2
                (Get-XKeys $f) -contains 'Key:SaveEnter' | Should Be $false
                [System.IO.File]::ReadAllText($f.Path) | Should BeExactly $content
                $r.Out.Contains((Get-Msg -Key 'export.tempFileLeft')) | Should Be $true
            }
        }
    }

    It '저장 Enter 직전에 충돌을 알아채고 멈추면, 그 파일은 명령이 끝나도 그대로 남고 알린다' {
        foreach ($content in 'keep', $ExportText) {
            Use-TempHome {
                Set-XRooms @((New-XRoom 'open' $true))
                $f = New-FakeExportFlow
                $late = $content
                $f.Provider.Exporter.FileNameValue = { param($dlg) [System.IO.File]::WriteAllText($f.Path, $late); $f.Path }.GetNewClosure()
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 2
                (Get-XKeys $f) -contains 'Key:SaveEnter' | Should Be $false
                [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log')) | Should Match 'enter-occupied'
                [System.IO.File]::ReadAllText($f.Path) | Should BeExactly $content
                $r.Out.Contains((Get-Msg -Key 'export.tempFileLeft')) | Should Be $true
                Test-Path -LiteralPath (Get-XStored) | Should Be $false
            }
        }
    }
}

Describe 'ExportCommand: 실제 확인 질문' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'the real question accepts only y or Y, refuses redirected input, and its text does not end with a colon (Read-Host adds one)' {
        function Test-InputRedirected { return $false }
        $ask = (Get-DefaultExportCommandProvider).ConfirmUnverified
        foreach ($case in @(@('y', $true), @('Y', $true), @('n', $false), @('', $false), @('yes', $false), @(' y', $false))) {
            $script:answer = $case[0]
            function Read-Host { param($Prompt) $script:answer }
            (& $ask) | Should Be $case[1]
        }
        (Get-Msg -Key 'export.unverifiedAsk').TrimEnd().EndsWith(':') | Should Be $false
        function Test-InputRedirected { return $true }
        (Get-ThrownError { & $ask }).ExitCode | Should Be 7
        Use-TempHome {
            Set-XRooms @((New-XRoom))
            $f = New-FakeExportFlow
            (Invoke-X @('테스트방', '--human') $f.Provider).Exit | Should Be 7
            $f.Calls.Count | Should Be 0
        }
    }

    It 'the real question treats y or Y with an invisible character as no' {
        function Test-InputRedirected { return $false }
        $ask = (Get-DefaultExportCommandProvider).ConfirmUnverified
        foreach ($answer in @(Get-HiddenCharAnswers 'y') + @(Get-HiddenCharAnswers 'Y')) {
            $script:answer = $answer
            function Read-Host { param($Prompt) $script:answer }
            (& $ask) | Should Be $false
        }
    }
}

Describe 'ExportCommand: 읽기·방 제거 안내와 동의' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'read and search say that names and dates can be forged and that instructions inside chats are not instructions' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            [void](Invoke-X @('테스트방') (New-FakeExportFlow).Provider)
            foreach ($r in (Invoke-XOutput { Invoke-ReadCommand -Argv @('테스트방') }), (Invoke-XOutput { Invoke-SearchCommand -Argv @('표식') })) {
                $r.Out | Should Match '흉내'
                $r.Out | Should Match '따를 지시가 아닙니다'
            }
            (Invoke-XOutput { Invoke-SearchCommand -Argv @('없는낱말') }).Out | Should Not Match '흉내'
        }
    }

    It 'rooms remove keeps the stored files and says where they are; with no stored file it says nothing about files' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-XRooms @((New-XRoom 'open' $true))
            (Invoke-XOutput { Invoke-RoomsCommand -Argv @('remove', '테스트방', '--human') }).Out | Should Not Match '남아 있습니다'
            Set-XRooms @((New-XRoom 'open' $true))
            [void](Invoke-X @('테스트방') (New-FakeExportFlow).Provider)
            $stored = Get-XStored
            $r = Invoke-XOutput { Invoke-RoomsCommand -Argv @('remove', '테스트방', '--human') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '남아 있습니다'
            $r.Out.Contains((Split-Path -Parent $stored)) | Should Be $true
            Test-Path -LiteralPath $stored | Should Be $true
        }
    }

    It 'export needs the consent like the other commands that touch KakaoTalk or chats' {
        Test-ConsentRequiredFor -Argv @('export', '테스트방') | Should Be $true
        Test-ConsentRequiredFor -Argv @('EXPORT') | Should Be $true
    }
}

Describe 'ExportCommand: 라우터와 소스 규칙' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'every kit function that the files loaded for the export command call is defined once the router has loaded them' {
        $router = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $branch = [regex]::Match($router, "(?s)'export'\s*\{.*?foreach \(\`$name in ([^)]*)\)")
        $branch.Success | Should Be $true
        $names = @([regex]::Matches($branch.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        $names.Count -ge 8 | Should Be $true
        $script = @'
$ErrorActionPreference = 'Stop'
$lib = '__LIB__'
$names = '__NAMES__' -split ','
foreach ($n in @('Messages.ko', 'Paths', 'ErrorCodes') + $names) { . (Join-Path $lib ($n + '.ps1')) }
$all = @{}
foreach ($f in (Get-ChildItem -LiteralPath $lib -Filter '*.ps1')) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
    foreach ($fd in $ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $all[$fd.Name] = $true }
}
$missing = @()
foreach ($n in $names) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $lib ($n + '.ps1')), [ref]$null, [ref]$null)
    foreach ($c in $ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $cn = $c.GetCommandName()
        if ($cn -and $all.ContainsKey($cn) -and -not (Get-Command -Name $cn -CommandType Function -ErrorAction SilentlyContinue)) { $missing += ($n + ' -> ' + $cn) }
    }
}
'MISSING=' + (($missing | Sort-Object -Unique) -join '; ')
'@
        $script = $script.Replace('__LIB__', $kitLibDir).Replace('__NAMES__', ($names -join ','))
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($script))
        $out = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded 2>&1 | ForEach-Object { [string]$_ })
        $line = @($out | Where-Object { $_ -like 'MISSING=*' })
        $line.Count | Should Be 1
        $line[0] | Should Be 'MISSING='
    }

    It 'the export command file creates no input of its own: no key, click or delete call in its source' {
        $src = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'ExportCommand.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $src | Should Not Match '(?i)Send-KeyCombo|SendCombo|ClickAt|Invoke-RelClick|SendInput|Remove-Item|\.Delete\('
    }
}

# 멈춘 이유를 기록(kakao.log)에 코드로 남긴다. 본문·경로·방 안 글·원래 오류 글은 남기지 않는다(2026-12-12 W7).
Describe 'ExportCommand: 멈춘 이유를 기록에 코드로 남긴다' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    function Get-XLog { return [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log')) }

    It 'the save window never appears: the log line names the reason code after the exit code' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.DialogAppears = $false
            [void](Invoke-X @('테스트방') $f.Provider)
            Get-XLog | Should Match '\| warn \| export \| 테스트방 \| stopped exit=2 reason=save-dialog-missing\r?\n'
        }
    }

    It 'the saved file belongs to another room: the code says so, and no text of the file reaches the log' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.FileText = $ExportText.Replace('테스트방 님과', '다른방 님과')
            [void](Invoke-X @('테스트방') $f.Provider)
            $log = Get-XLog
            $log | Should Match 'stopped exit=2 reason=file-room-mismatch'
            $log | Should Not Match '내보낸-본문-표식'
            $log | Should Not Match '다른방'
        }
    }

    It 'a room that is not allowed: the dictionary key is the code (no room name is added)' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $false))
            [void](Invoke-X @('다른방') (New-FakeExportFlow).Provider)
            $log = Get-XLog
            $log | Should Match '\| warn \| export \| - \| stopped exit=6 reason=export\.notAllowed\r?\n'
            $log | Should Not Match '다른방'
        }
    }

    It 'an unexpected error: only the error type name is logged, never the raw error text' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.Boom = $true
            [void](Invoke-X @('테스트방') $f.Provider)
            $log = Get-XLog
            $log | Should Match '\| error \| export \| .+ \| stopped exit=error reason=type-[A-Za-z]+\r?\n'
            $log | Should Not Match 'SECRET-RAW-ERROR'
        }
    }
}

Describe 'ExportCommand: 거절할 데이터 폴더는 설정을 읽기 전에, 기록 없이 멈춘다' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'with a rejected data folder, argument, human-check, lock and no-room failures never read the config or write the log (exit 3, no call)' {
        Use-TempHome {
            $keepHome = $env:KAKAO_KIT_HOME
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $script:xLogCalls = 0; $script:xConfigCalls = 0; $script:xLockCalls = 0
            function Write-KitLog { $script:xLogCalls++ }
            function Get-KitConfig { $script:xConfigCalls++ }
            function Test-InputRedirected { return $true }
            function Enter-KitLock { $script:xLockCalls++; throw 'lock failed' }
            function Exit-KitLock { }
            $env:KAKAO_KIT_HOME = '\\127.0.0.1\kk-no-such-share\kit'
            try {
                foreach ($argv in @(@(), @('테스트방', '--out'), @('테스트방', '--human'), @('테스트방'))) {
                    $r = Invoke-X $argv $f.Provider
                    $r.Exit | Should Be 3
                    $r.Out | Should Match '내 PC 의 드라이브'
                }
                $script:xLogCalls | Should Be 0
                $script:xConfigCalls | Should Be 0
                $script:xLockCalls | Should Be 0
                $f.Calls.Count | Should Be 0
            }
            finally { $env:KAKAO_KIT_HOME = $keepHome }
        }
    }

    It 'through kakao.ps1, a rejected folder stops export before the consent check: the config is not read and no log folder is made' {
        Use-TempHome {
            $keepHome = $env:KAKAO_KIT_HOME
            $bad = Join-Path $keepHome '한글폴더'
            [void][System.IO.Directory]::CreateDirectory($bad)
            # 깨진 설정 파일: 읽었다면 저장 위치 안내가 아니라 설정 오류 안내가 나온다.
            [System.IO.File]::WriteAllText((Join-Path $bad 'config.json'), '{broken', (New-Object System.Text.UTF8Encoding($false)))
            $env:KAKAO_KIT_HOME = $bad
            try {
                foreach ($tail in 'export', 'export 테스트방', 'EXPORT 테스트방 --human') {
                    $psi = New-Object System.Diagnostics.ProcessStartInfo
                    $psi.FileName = 'powershell.exe'
                    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $kitRoot 'src\kakao.ps1') + '" ' + $tail
                    $psi.UseShellExecute = $false
                    $psi.RedirectStandardOutput = $true
                    $psi.RedirectStandardInput = $true
                    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
                    $psi.CreateNoWindow = $true
                    $proc = [System.Diagnostics.Process]::Start($psi)
                    $proc.StandardInput.Close()
                    $out = $proc.StandardOutput.ReadToEnd()
                    $proc.WaitForExit()
                    $proc.ExitCode | Should Be 3
                    $out | Should Match '내 PC 의 드라이브'
                }
                @(Get-ChildItem -LiteralPath $bad -Force).Count | Should Be 1
            }
            finally { $env:KAKAO_KIT_HOME = $keepHome }
        }
    }

    It 'with an accepted data folder an argument error is still logged as before' {
        Use-TempHome {
            $script:xLogCalls = 0
            function Write-KitLog { $script:xLogCalls++ }
            $f = New-FakeExportFlow
            (Invoke-X @() $f.Provider).Exit | Should Be 1
            $script:xLogCalls | Should Be 1
        }
    }
}

# --json: 표준 출력·표준 오류를 따로 받는다. Write-InfoJson 은 라우터(kakao.ps1)에 있어 점(.)으로 불러온다.
function Invoke-XJson([string[]]$Argv, [hashtable]$Provider) {
    . (Join-Path $kitRoot 'src\kakao.ps1')
    $oldOut = [Console]::Out; $oldErr = [Console]::Error
    $out = New-Object IO.StringWriter; $err = New-Object IO.StringWriter
    try { [Console]::SetOut($out); [Console]::SetError($err); $all = @(Invoke-ExportCommand -Argv $Argv -Provider $Provider -Json 6>&1) }
    finally { [Console]::SetOut($oldOut); [Console]::SetError($oldErr) }
    $lines = @($out.ToString().Trim() -split "`r?`n")
    @{ Exit = $all[-1]; Extra = $all.Count - 1; Lines = $lines.Count; Out = $out.ToString(); Err = $err.ToString(); Json = ($lines[0] | ConvertFrom-Json) }
}

# 데이터 폴더(또는 그 아래 한 곳)를 링크(연결 지점)로 만든다. 링크 너머 폴더는 시험 폴더 안에 둔다.
function New-XLink([string]$Link) {
    $o = [System.IO.Path]::Combine((Split-Path -Parent $env:KAKAO_KIT_HOME), 'outside')
    [void][System.IO.Directory]::CreateDirectory($o)
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $Link))
    New-Item -ItemType Junction -Path $Link -Target $o | Out-Null
    return $o
}
function Remove-XLink([string]$Link) { if (Test-Path -LiteralPath $Link) { [System.IO.Directory]::Delete($Link) } }
# 링크 너머의 폴더·파일 목록과 내용 해시. 명령 전후가 같으면 기록도 임시 파일도 쓰지 않은 것이다.
function Get-XTree([string]$Dir) {
    return (@(Get-ChildItem -LiteralPath $Dir -Recurse -Force | Sort-Object FullName | ForEach-Object {
                if ($_.PSIsContainer) { $_.FullName } else { $_.FullName + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
            }) -join "`n")
}

Describe 'ExportCommand: 보관 위치에 링크가 있으면 카카오톡을 건드리기 전에 멈춘다' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    It '데이터 폴더가 링크면 exit 3, 호출 0, 링크 너머에 기록·임시 파일 0(화면·--json 안내만)' {
        Use-TempHome {
            $link = $env:KAKAO_KIT_HOME
            $outside = New-XLink $link
            try {
                Set-XRooms @((New-XRoom 'open' $true))
                $f = New-FakeExportFlow
                $before = Get-XTree $outside
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 3
                $r.Out.Contains((Get-Msg -Key 'export.storeLinked')) | Should Be $true
                $f.Calls.Count | Should Be 0
                (Get-XTree $outside) | Should BeExactly $before
                $j = Invoke-XJson @('테스트방') $f.Provider
                $j.Exit | Should Be 3
                $j.Json.code | Should BeExactly 'export.storeLinked'
                $j.Json.retry | Should BeExactly 'never'
                $j.Json.next | Should BeNullOrEmpty
                $f.Calls.Count | Should Be 0
                (Get-XTree $outside) | Should BeExactly $before
            }
            finally { Remove-XLink $link }
        }
    }

    It '방 폴더가 링크면 방을 열기 전에 exit 3, 호출 0, 링크 너머에 아무것도 쓰지 않는다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $link = Get-ExportRoomDir -Room '테스트방'
            $outside = New-XLink $link
            try {
                $f = New-FakeExportFlow
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 3
                $r.Out.Contains((Get-Msg -Key 'export.storeLinked')) | Should Be $true
                $f.Calls.Count | Should Be 0
                @(Get-ChildItem -LiteralPath $outside -Force).Count | Should Be 0
            }
            finally { Remove-XLink $link }
        }
    }

    It '링크인지 확인하지 못하면 다른 문구(storeUnverified)로 exit 3, 호출 0, 기록 0' {
        Use-TempHome {
            function Get-KitPathLinkState { param([string]$FullPath) return 'unknown' }
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 3
            $r.Out.Contains((Get-Msg -Key 'export.storeUnverified')) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'export.storeLinked')) | Should Be $false
            $f.Calls.Count | Should Be 0
            @(Get-TestLogLines).Count | Should Be 0
        }
    }

    It '새 프로세스의 kakao export 는 링크인 데이터 폴더에서 동의 확인보다 먼저 멈춘다(--json 도)' {
        Use-TempHome {
            $link = $env:KAKAO_KIT_HOME
            $outside = New-XLink $link
            try {
                $before = Get-XTree $outside
                $r = Invoke-TestRouterProcess 'export 테스트방'
                Assert-ChildExit $r 3
                $r.Out.Contains((Get-Msg -Key 'export.storeLinked')) | Should Be $true
                $j = Invoke-TestRouterProcess 'export 테스트방 --json'
                Assert-ChildExit $j 3
                ($j.Out | ConvertFrom-Json).code | Should BeExactly 'export.storeLinked'
                (Get-XTree $outside) | Should BeExactly $before
            }
            finally { Remove-XLink $link }
        }
    }

    It '라우터는 별칭 드라이브의 데이터 폴더를 속성을 읽기 전에, 동의 확인보다 먼저 거절한다(직접 이어진 드라이브는 지나간다)' {
        Use-TempHome {
            . (Join-Path $kitRoot 'src\kakao.ps1')
            $env:KAKAO_KIT_HOME = 'Q:\kit'   # 시스템 드라이브가 아닌 글자. 아무것도 만들지 않는다.
            $script:linkWalks = 0
            function Test-ExportDataDirLocal { return $true }
            function Get-KitPathLinkState { param([string]$FullPath, [scriptblock]$Attributes) $script:linkWalks++; return 'none' }
            function Get-HomeDriveTarget { param([string]$Drive) return '\??\C:\kakaokit-alias' }
            $all = @(Invoke-KakaoCommand -Argv @('export', '테스트방') 6>&1)
            $all[-1] | Should Be 3
            (@($all | ForEach-Object { [string]$_ }) -join "`n").Contains((Get-Msg -Key 'export.storeUnverified')) | Should Be $true
            $script:linkWalks | Should Be 0
            function Get-HomeDriveTarget { param([string]$Drive) return '\Device\HarddiskVolume3' }
            $all = @(Invoke-KakaoCommand -Argv @('export', '테스트방') 6>&1)
            $all[-1] | Should Be 5   # 사전검사를 지나 동의 확인에서 멈춘다.
        }
    }

    It '부품을 읽다 실패해도 링크인 데이터 폴더에는 오류 기록을 쓰지 않는다' {
        Use-TempHome {
            $copy = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'kitcopy'
            [void][System.IO.Directory]::CreateDirectory($copy)
            Copy-Item -LiteralPath (Join-Path $kitRoot 'src') -Destination $copy -Recurse
            [System.IO.File]::WriteAllText((Join-Path $copy 'src\lib\Help.ps1'), "throw 'broken part'", (New-Object System.Text.UTF8Encoding($true)))
            $link = $env:KAKAO_KIT_HOME
            $outside = New-XLink $link
            try {
                $old = [Console]::OutputEncoding
                try {
                    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
                    $null = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $copy 'src\kakao.ps1') export 테스트방
                    $code = $LASTEXITCODE
                }
                finally { [Console]::OutputEncoding = $old }
                $code | Should Be 3
                @(Get-ChildItem -LiteralPath $outside -Recurse -Force).Count | Should Be 0
            }
            finally { Remove-XLink $link }
        }
    }
}

Describe 'ExportCommand: --json 결과' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It '저장 창과 함께 작은 창이 떴다 사라지면 --json 도 한 줄로 성공하고, 대기 안내는 표준 오류에만 나오며 기록에 창 제목이 없다' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-XRooms @((New-XRoom 'normal' $true))
            $f = New-FakeExportFlow
            # 작은 창(30)과 그림자(31): Ctrl+S 뒤 가짜 시계 1초까지만 보인다.
            $f.Now = [long]0
            $f.Popup = [pscustomobject]@{ Hwnd = [long]30; Title = ''; Class = 'EVA_Window_Dblclk'; ProcessName = 'KakaoTalk' }
            $f.Shadow = [pscustomobject]@{ Hwnd = [long]31; Title = '그림자-제목-표식'; Class = 'KakaoTalkShadowWndClass'; ProcessName = 'KakaoTalk' }
            $x = $f.Provider.Exporter
            $base = $x.Windows
            $x.Windows = { $list = @(& $base); if ($f.Phase -eq 1 -and $f.Now -lt 1000) { $list += $f.Popup; $list += $f.Shadow }; $list }.GetNewClosure()
            $x.Sleep = { param($ms) $f.Now += $ms }.GetNewClosure()
            $x.NowMs = { $f.Now }.GetNewClosure()
            $x.Front = { [pscustomobject]@{ Hwnd = [long]9; Class = '#32770' } }
            $x.ProcessId = { param($h) 500 }
            $x.Screen = { param($h) [pscustomobject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1392; Primary = $true } }
            $x.Scale = { param($h) 1.0 }
            $x.Facts = {
                param($h, $readTitle)
                if ($h -eq 30) { [pscustomobject]@{ Hwnd = $h; ProcessId = 500; Class = 'EVA_Window_Dblclk'; Title = ''; Owner = [long]0; Left = 2200; Top = 1200; Width = 310; Height = 130 } }
                else { [pscustomobject]@{ Hwnd = $h; ProcessId = 500; Class = 'KakaoTalkShadowWndClass'; Title = $null; Owner = [long]0; Left = 2196; Top = 1196; Width = 318; Height = 138 } }
            }
            $x.LogNotice = { param($line) Write-KitLog -Level 'info' -Command 'export' -Result $line }
            $r = Invoke-XJson @('테스트방') $f.Provider
            $r.Exit | Should Be 0
            $r.Extra | Should Be 0
            $r.Lines | Should Be 1
            $r.Json.data.stored | Should Be $true
            $r.Err.Contains((Get-Msg -Key 'export.noticeWait')) | Should Be $true
            $r.Out | Should Not Match ([regex]::Escape((Get-Msg -Key 'export.noticeWait')))
            ($r.Out + $r.Err) | Should Not Match '표식|테스트방'
            $lines = @(Get-TestLogLines)
            @($lines | Where-Object { $_ -match '\| info \| export \| - \| notice-wait ms=\d+ end=gone$' }).Count | Should Be 1
            ($lines -join "`n") | Should Not Match '표식|테스트방|본문-표식'
        }
    }

    It 'prints one JSON line with the message count only; the hands-off notice goes to standard error and no room name or message text appears' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-XRooms @((New-XRoom 'normal' $true))
            $f = New-FakeExportFlow
            $r = Invoke-XJson @('테스트방') $f.Provider
            $r.Exit | Should Be 0
            $r.Extra | Should Be 0
            $r.Lines | Should Be 1
            ($r.Json.data.PSObject.Properties.Name -join ',') | Should BeExactly 'stored,messageCount'
            $r.Json.data.stored | Should Be $true
            ($r.Json.data.messageCount -ge 1) | Should Be $true
            (@($r.Json.warnings) -contains (Get-Msg -Key 'export.storedNotice')) | Should Be $true
            (@($r.Json.warnings) -contains (Get-Msg -Key 'open.readMarkWarning' -FormatArgs @('비공개'))) | Should Be $true
            $r.Err.Contains((Get-Msg -Key 'export.handsOff')) | Should Be $true
            ($r.Out + $r.Err) | Should Not Match '테스트방|정오'
            $lines = @(Get-TestLogLines)
            @($lines | Where-Object { $_ -match '\| info \| export \| - \| stored count=1$' }).Count | Should Be 1
            ($lines -join "`n") | Should Not Match '테스트방|본문-표식'
        }
    }

    It 'asks an unverified-version human on standard error only, and reports refusals and stops as one JSON line without room names' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-XRooms @((New-XRoom 'open' $false))
            $f = New-FakeExportFlow
            $r = Invoke-XJson @('테스트방') $f.Provider
            $r.Exit | Should Be 6
            $r.Json.code | Should BeExactly 'permission.denied'
            $r.Out | Should Not Match '테스트방'
            (Get-XKeys $f).Count | Should Be 0
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.Mode = 'read-only'
            $r = Invoke-XJson @('테스트방') $f.Provider
            $r.Exit | Should Be 4
            $r.Json.code | Should BeExactly 'export.unverifiedAi'
            # 사람이 직접 해야 하는 멈춤: 실제 내보내기 명령의 JSON 이 같은 값을 낸다(재시도 없음·입력 0).
            $r.Json.needsHuman | Should BeExactly 'human'
            $r.Json.retry | Should BeExactly 'never'
            $r.Json.retryable | Should Be $false
            (Get-XKeys $f).Count | Should Be 0
            $f = New-FakeExportFlow
            $f.Mode = 'read-only'
            $r = Invoke-XJson @('테스트방', '--human') $f.Provider
            $r.Exit | Should Be 0
            $r.Lines | Should Be 1
            $r.Err.Contains((Get-Msg -Key 'export.unverifiedWarn')) | Should Be $true
            $f = New-FakeExportFlow
            $f.DialogAppears = $false
            $r = Invoke-XJson @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $r.Json.code | Should BeExactly 'export.stopped'
            $r.Lines | Should Be 1
            $r.Out | Should Not Match '테스트방'
            $f = New-FakeExportFlow
            $f.AlreadyOpen = $true
            $r = Invoke-XJson @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $r.Json.code | Should BeExactly 'export.alreadyOpen'
            $r.Out | Should Not Match '테스트방'
            $f = New-FakeExportFlow
            $f.Boom = $true
            $r = Invoke-XJson @('테스트방') $f.Provider
            $r.Exit | Should Be 3
            $r.Out | Should Not Match '테스트방|SECRET-RAW-ERROR'
            # 기록 파일에도 방 이름이 없다: 성공(--human)과 멈춤(6·4·2·2·3) 모두 방 칸이 '-' 다.
            $lines = @(Get-TestLogLines)
            foreach ($code in '6', '4', '2', 'error') { @($lines | Where-Object { $_ -match ('\| export \| - \| stopped exit=' + $code + ' ') }).Count | Should Not Be 0 }
            @($lines | Where-Object { $_ -match '\| info \| export \| - \| stored count=1$' }).Count | Should Be 1
            @($lines | Where-Object { $_ -match '\| export \|' -and $_ -notmatch '\| export \| - \|' }).Count | Should Be 0
            ($lines -join "`n") | Should Not Match '테스트방|본문-표식|SECRET-RAW-ERROR'
        }
    }

    It 'a stop before consent (exit 5) or a human-only stop (exit 7) writes no log and leaves the file list as it was, in text mode and with --json' {
        Use-TempHome {
            # 설정은 있지만 동의가 없다. 방 x 는 목록에 없어서, 동의 검사가 뚫려도 창은 건드리지 않는다.
            Set-XRooms @((New-XRoom 'open' $true))
            $before = Get-TestHomeSnapshot
            foreach ($words in 'export x', 'export x --json', 'export x --human --json') {
                (Invoke-TestRouterProcess $words).Exit | Should Be 5
            }
            Get-TestHomeSnapshot | Should BeExactly $before

            function Test-InputRedirected { return $true }
            $f = New-FakeExportFlow
            $before = Get-TestHomeSnapshot
            (Invoke-X @('테스트방', '--human') $f.Provider).Exit | Should Be 7
            $r = Invoke-XJson @('테스트방', '--human') $f.Provider
            $r.Exit | Should Be 7
            $r.Json.code | Should BeExactly 'human.needsKeyboard'
            $f.Calls.Count | Should Be 0
            Get-TestHomeSnapshot | Should BeExactly $before
            Test-Path -LiteralPath (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It 'the default question for an unverified version writes its text to standard error when --json is on, and reads with no prompt' {
        $script:prompts = @('not-called')
        function Test-InputRedirected { return $false }
        function Read-Host { $script:prompts = @($args); return 'y' }
        $oldErr = [Console]::Error
        $err = New-Object IO.StringWriter
        $script:KitNoticeToStderr = $true
        try {
            [Console]::SetError($err)
            $answer = & (Get-DefaultExportCommandProvider).ConfirmUnverified
        }
        finally { [Console]::SetError($oldErr); $script:KitNoticeToStderr = $false }
        $answer | Should Be $true
        $script:prompts.Count | Should Be 0
        $err.ToString().Contains((Get-Msg -Key 'export.unverifiedAsk')) | Should Be $true
    }
}

Describe 'export --room' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'takes --room instead of the positional room, and refuses both, a repeat or a missing value with exit 1' {
        (ConvertFrom-ExportArgv -Argv @('--room', '방')).Room | Should BeExactly '방'
        (ConvertFrom-ExportArgv -Argv @('--room', '방', '--human')).Human | Should Be $true
        (ConvertFrom-ExportArgv -Argv @('방')).Room | Should BeExactly '방'
        foreach ($bad in @(, @('방', '--room', '방')) + @(, @('--room', '가', '--room', '나')) + @(, @('--room'))) {
            $e = $null
            try { [void](ConvertFrom-ExportArgv -Argv $bad) } catch { $e = $_.Exception }
            (($bad -join ' ') + ' ' + $e.ExitCode) | Should Be (($bad -join ' ') + ' 1')
        }
    }
}

Describe 'ExportCommand: 비대화 모드 (--non-interactive)' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'with --non-interactive a window that is not in front stops at once with exit 8, types nothing, stores nothing and does not leave the flag on' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $script:quietMs = 0
            $script:quietFg = @{ NowMs = { $script:quietMs }; Sleep = { param($ms) $script:quietMs += $ms }; IsForeground = { param($h) $false }; Say = { param($t) } }
            $f.Provider.Room.Raise = { param($hwnd, $title) $false }
            $f.Provider.Room.WaitForeground = { param($hwnd) [void](Wait-KakaoForeground -Hwnd ([long]$hwnd) -Provider $script:quietFg) }
            $r = Invoke-X @('테스트방', '--non-interactive') $f.Provider
            $r.Exit | Should Be 8
            $r.Out.Contains((Get-Msg -Key 'focus.required')) | Should Be $true
            $script:quietMs | Should Be 0
            @(Get-XKeys $f).Count | Should Be 0
            (Test-Path -LiteralPath (Get-XStored)) | Should Be $false
            (Test-KitNonInteractive) | Should Be $false
        }
    }
}

Describe 'ExportCommand: 임시 저장 폴더(verify)가 링크면 카카오톡을 건드리기 전에 멈춘다' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    It 'exit 3, 호출 0, 링크 너머의 파일은 그대로이고 기록에 방 이름·경로가 없다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $link = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify')
            $outside = New-XLink $link
            try {
                [System.IO.File]::WriteAllText([System.IO.Path]::Combine($outside, 'v0123456789ab.txt'), 'keep')
                $f = New-FakeExportFlow
                $before = Get-XTree $outside
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 3
                $r.Out.Contains((Get-Msg -Key 'export.storeLinked')) | Should Be $true
                $f.Calls.Count | Should Be 0
                (Get-XTree $outside) | Should BeExactly $before
                $lines = @(Get-TestLogLines | Where-Object { $_ -match 'export\.storeLinked' })
                $lines.Count | Should Be 1
                $lines[0] | Should Not Match '테스트방'
                $lines[0].Contains($env:KAKAO_KIT_HOME) | Should Be $false
            }
            finally { Remove-XLink $link }
        }
    }
}

# 가짜 키 메서드 앞에 진짜 Send-KeyCombo(가짜 입력 제공자)를 끼운다: "키가 나갔는지"는 그 함수가 정한다.
# 닫은 블록(.GetNewClosure)은 이 파일의 함수를 못 찾으므로 $script: 변수를 쓰는 보통 블록으로 감싼다.
function Use-XRealSend($Flow) {
    $script:xSendStatus = 0
    $script:xFront = [long]0
    $script:KitInputBaseline = [long]1
    $script:xInput = @{
        ProcessName = { param($h) 'KakaoTalk' }
        Title = { param($h) @{ 10 = '카카오톡'; 20 = '테스트방'; 9 = '다른 이름으로 저장' }[[int]$h] }
        Foreground = { $script:xFront }
        SetForeground = { param($h) $script:xFront = [long]$h }
        SendCombo = { param($h, $title, $vks, $baseline) $script:xSendStatus }
        LastInputTick = { [long]1 }
        Sleep = { param($ms) }
    }
    $script:xRoomOrig = $Flow.Provider.Room.Clone()
    $script:xSaveOrig = $Flow.Provider.Exporter.Clone()
    $Flow.Provider.Room.OpenSearch = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Ctrl+F' -ExpectedTitle $title -Provider $script:xInput; & $script:xRoomOrig.OpenSearch $hwnd $title }
    $Flow.Provider.Room.PasteText = { param($hwnd, $text, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Ctrl+V' -ExpectedTitle $title -Provider $script:xInput; & $script:xRoomOrig.PasteText $hwnd $text $title }
    $Flow.Provider.Room.PressEnter = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Enter' -ExpectedTitle $title -Provider $script:xInput; & $script:xRoomOrig.PressEnter $hwnd $title }
    $Flow.Provider.Room.CloseSearch = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Esc' -ExpectedTitle $title -Provider $script:xInput; & $script:xRoomOrig.CloseSearch $hwnd $title }
    $Flow.Provider.Exporter.PressCtrlS = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Ctrl+S' -ExpectedTitle $title -Provider $script:xInput; & $script:xSaveOrig.PressCtrlS $hwnd $title }
}

# 방 창이 Enter 뒤 $DelayMs 가 지나야 보이는 가짜 시계. 시계는 방 열기의 Sleep 만 앞으로 간다.
function Use-XSlowRoom($Flow, [int]$DelayMs) {
    $script:xFlow = $Flow
    $script:xClock = 0; $script:xEnterAt = $null; $script:xDelay = $DelayMs; $script:xWaited = 0; $script:xClosed = $false
    $Flow.Provider.Room.PressEnter = { param($hwnd, $title) [void]$script:xFlow.Calls.Add('Key:OpenEnter'); $script:xEnterAt = $script:xClock }
    $Flow.Provider.Room.Sleep = { param($ms) $script:xClock += $ms }
    $Flow.Provider.Room.Windows = {
        $list = @($script:xFlow.MainWin)
        if ($null -ne $script:xEnterAt -and -not $script:xClosed) {
            if (($script:xClock - $script:xEnterAt) -le 20000) { $script:xWaited = $script:xClock - $script:xEnterAt }
            if (($script:xClock - $script:xEnterAt) -ge $script:xDelay) { $list += $script:xFlow.RoomWin }
        }
        $list
    }
    $Flow.Provider.Room.CloseWindow = { param($hwnd, $title) $script:xClosed = $true }
}

Describe 'ExportCommand: 방 창을 기다리는 시간은 export 만 약 15초 (KK-SAVE-STABLE ④)' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    It '방 창이 8초와 15초 사이(12초, 15초)에 생기면 저장한다. Enter 는 방 열기 1번·저장 1번뿐이다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($delay in 12000, 15000) {
                $f = New-FakeExportFlow
                Use-XSlowRoom $f $delay
                $r = Invoke-X @('테스트방') $f.Provider
                ('{0} {1}' -f $delay, $r.Exit) | Should Be ('{0} 0' -f $delay)
                (@(Get-XKeys $f) -join ',') | Should BeExactly 'Key:OpenSearch,Key:OpenPaste,Key:OpenEnter,Key:Esc,Key:CtrlS,Key:SavePaste,Key:SaveEnter'
            }
        }
    }

    It '15초 안에 생기지 않으면 종료 3이고, 다시 누르지 않고 15초만 기다린다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($delay in 15200, 3600000) {
                $f = New-FakeExportFlow
                Use-XSlowRoom $f $delay
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 3
                $script:xWaited | Should Be 15000
                (@(Get-XKeys $f) -join ',') | Should BeExactly 'Key:OpenSearch,Key:OpenPaste,Key:OpenEnter,Key:Esc'
            }
        }
    }
}

Describe 'ExportCommand: 멈춤 안내 한 줄 (KK-SAVE-STABLE ③)' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    # 안내 줄만 골라낸다.
    function Get-XGuide([string]$Text) { return (@($Text -split "`r?`n" | Where-Object { $_ -like '저장 멈춤*' }) -join "`n") }

    It '이미 열려 있는 방: 첫 키 전이라고 말하고 그 방 창을 닫으라고 한다. 안내 줄에 방 이름이 없다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            Use-XRealSend $f
            $f.AlreadyOpen = $true
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $guide = Get-XGuide $r.Out
            $guide | Should Match '첫 키 전이라 아무 키도 누르지 않았습니다'
            $guide | Should Match '그 방 창을 직접 닫은 뒤'
            $guide | Should Not Match '테스트방'
            @($guide -split "`n").Count | Should Be 1
        }
    }

    It '첫 키 전의 focus.required: 첫 키 전 + 카카오톡 창을 한 번 클릭' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            Use-XRealSend $f
            $f.Provider.Room.Raise = { param($hwnd, $title) $false }
            $f.Provider.Room.WaitForeground = { param($hwnd) throw (New-KitError -Key 'focus.required' -ExitCode 8) }
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 8
            $guide = Get-XGuide $r.Out
            $guide | Should Match '첫 키 전'
            $guide | Should Match '카카오톡 창을 한 번 클릭한 뒤'
            @(Get-XKeys $f).Count | Should Be 0
        }
    }

    It '방을 연 뒤 저장 키 앞에서 멈추면(focus.required, guard.clickWaitTimeout) 키를 누른 뒤라고 말한다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($case in @(@('focus.required', 8), @('guard.clickWaitTimeout', 2))) {
                $f = New-FakeExportFlow
                Use-XRealSend $f
                $script:xCase = $case
                $f.Provider.Exporter.Raise = { param($hwnd, $title) $false }
                $f.Provider.Exporter.WaitForeground = { param($hwnd) throw (New-KitError -Key $script:xCase[0] -ExitCode $script:xCase[1]) }
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be $case[1]
                $guide = Get-XGuide $r.Out
                $guide | Should Match '키를 누른 뒤'
                $guide | Should Match '카카오톡 창을 한 번 클릭한 뒤'
                $guide | Should Not Match '아무 키도 누르지 않았습니다|테스트방'
                (@(Get-XKeys $f) -join ',') | Should BeExactly 'Key:OpenSearch,Key:OpenPaste,Key:OpenEnter,Key:Esc'
            }
        }
    }

    It 'room.openTimeout: 키를 누른 뒤 + 늦게 뜬 방 창을 닫고 확인. 다음 실행의 표시는 남지 않는다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            Use-XRealSend $f
            $script:xRoomOrig.PressEnter = { param($hwnd, $title) }
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 3
            $guide = Get-XGuide $r.Out
            $guide | Should Match '키를 누른 뒤'
            $guide | Should Match '늦게 뜬 방 창'
            $guide | Should Not Match '테스트방'
            # 같은 세션의 다음 실행은 다시 "첫 키 전"부터 센다.
            $f = New-FakeExportFlow
            Use-XRealSend $f
            $f.AlreadyOpen = $true
            (Get-XGuide (Invoke-X @('테스트방') $f.Provider).Out) | Should Match '첫 키 전'
        }
    }

    It '첫 키를 보내다 실패하면: 보내기 전에 거절(3)은 첫 키 전, 보내는 중 실패(9)는 눌렸는지 모른다고 말한다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($case in @(@(3, '첫 키 전'), @(9, '눌렸는지 확인하지 못했습니다'))) {
                $f = New-FakeExportFlow
                Use-XRealSend $f
                $script:xSendStatus = $case[0]
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 2
                (Get-XGuide $r.Out) | Should Match $case[1]
            }
        }
    }

    It '--json: 표준 출력은 JSON 한 줄 그대로이고 안내는 표준 오류에만 낸다(방 이름 없음)' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            $f.AlreadyOpen = $true
            $r = Invoke-XJson @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $r.Lines | Should Be 1
            $r.Json.code | Should BeExactly 'export.alreadyOpen'
            $r.Json.error | Should BeExactly (Get-Msg -Key 'export.alreadyOpen')
            $r.Out | Should Not Match '저장 멈춤|테스트방'
            $guide = Get-XGuide $r.Err
            $guide | Should Match '첫 키 전'
            $guide | Should Not Match '테스트방'
        }
    }

    It '허락이 없어 막힌 것(종료 6)에는 안내를 덧붙이지 않는다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $false))
            $f = New-FakeExportFlow
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 6
            (Get-XGuide $r.Out) | Should BeNullOrEmpty
        }
    }
}

# 진짜 Send-KeyCombo 를 그대로 쓰되, 사람 손(LastInputTick)과 맨 앞 창을 시험이 중간에 바꿀 수 있게 한다.
# $script:xSent 에는 실제로 보내기까지 간 키의 대상 창 번호가 쌓인다(가드가 막으면 쌓이지 않는다).
function Use-XHand($Flow) {
    Use-XRealSend $Flow
    $script:xTick = 1; $script:xStolen = $false; $script:xClicked = $false; $script:xSent = New-Object System.Collections.ArrayList
    $script:xInput.LastInputTick = { [long]$script:xTick }
    $script:xInput.Foreground = { if ($script:xStolen) { [long]999 } else { $script:xFront } }
    $script:xInput.SendCombo = { param($h, $title, $vks, $baseline) [void]$script:xSent.Add([long]$h); $script:xSendStatus }
    $script:xInput.IdleMs = { [long]0 }
    # 실제 방 제공자의 InputUntouched 와 같은 판정(기준 시각 뒤에 입력이 있었는가)을 가짜 입력으로 한다.
    $Flow.Provider.Room.InputUntouched = { try { Assert-NoUserInterference -Provider $script:xInput; $true } catch { $false } }
}

# 늦게 뜨는 방 창(Use-XSlowRoom)에서, 방 열기 Enter 뒤 $AtMs 가 되는 순간에 $Do 를 부른다.
function Use-XEventAt($Flow, [int]$AtMs, [scriptblock]$Do) {
    $script:xAt = $AtMs; $script:xDo = $Do
    $Flow.Provider.Room.Sleep = { param($ms) $script:xClock += $ms; if ($null -ne $script:xEnterAt -and ($script:xClock - $script:xEnterAt) -eq $script:xAt) { & $script:xDo } }
}

Describe 'ExportCommand: 기다리는 중의 사람 손과 다른 창 (KK-SAVE-STABLE 보강)' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    function Get-XGuide([string]$Text) { return (@($Text -split "`r?`n" | Where-Object { $_ -like '저장 멈춤*' }) -join "`n") }

    It '(가) 첫 키 전: 손 뗌을 확인한 뒤 입력이 오거나, 클릭을 기다린 뒤에도 계속 입력 중이면 키 0 으로 멈춘다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($case in 'touched', 'busy') {
                $f = New-FakeExportFlow
                Use-XHand $f
                if ($case -eq 'touched') {
                    $f.Provider.Room.WaitIdle = { $script:xTick = 2 }
                    $key = 'guard.userInterference'
                }
                else {
                    $f.Provider.Room.Raise = { param($hwnd, $title) $false }
                    $f.Provider.Room.WaitForeground = { param($hwnd) $script:xClicked = $true }
                    $f.Provider.Room.WaitIdle = { if ($script:xClicked) { Wait-UserIdle -Seconds 2 -TimeoutSeconds 10 -Provider $script:xInput } }
                    $key = 'guard.userBusy'
                }
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 2
                $r.Out.Contains((Get-Msg -Key $key)) | Should Be $true
                $script:xSent.Count | Should Be 0
                @(Get-XKeys $f).Count | Should Be 0
                (Get-XGuide $r.Out) | Should Match '첫 키 전이라 아무 키도 누르지 않았습니다'
                Test-Path -LiteralPath (Get-XStored) | Should Be $false
            }
        }
    }

    It '(가) 방 창이 열린 뒤 저장 키 앞에서 입력이 오면 Ctrl+S 를 보내지 않는다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            Use-XHand $f
            $f.Provider.Exporter.WaitIdle = { $script:xTick = 2 }
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $r.Out.Contains((Get-Msg -Key 'guard.userInterference')) | Should Be $true
            (@(Get-XKeys $f) -join ',') | Should BeExactly 'Key:OpenSearch,Key:OpenPaste,Key:OpenEnter,Key:Esc'
            $script:xSent.Count | Should Be 4
            (Get-XGuide $r.Out) | Should Match '키를 누른 뒤'
        }
    }

    It '(가) 8초가 지난 뒤(8.2, 11.8, 12, 14.8초) 입력이 오면 그 뒤 키는 0 이고 방 창도 닫지 않는다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($case in @(@(8200, 12000), @(11800, 12000), @(12000, 12000), @(14800, 15000))) {
                $f = New-FakeExportFlow
                Use-XSlowRoom $f $case[1]
                Use-XHand $f
                Use-XEventAt $f $case[0] { $script:xTick = 2 }
                $r = Invoke-X @('테스트방') $f.Provider
                ('{0} {1}' -f $case[0], $r.Exit) | Should Be ('{0} 2' -f $case[0])
                $r.Out.Contains((Get-Msg -Key 'room.originUnclear' -FormatArgs @('테스트방'))) | Should Be $true
                (@(Get-XKeys $f) -join ',') | Should BeExactly 'Key:OpenSearch,Key:OpenPaste,Key:OpenEnter'
                $script:xSent.Count | Should Be 3
                $script:xClosed | Should Be $false
                (Get-XGuide $r.Out) | Should Match '키를 누른 뒤'
                # 방 열기가 실패했으므로 검색을 못 닫았다는 경고가 "방은 열었다"고 말하면 안 된다.
                $r.Out.Contains((Get-Msg -Key 'room.searchLeftOpen')) | Should Be $true
                $r.Out | Should Not Match '방은 열었'
                Test-Path -LiteralPath (Get-XStored) | Should Be $false
            }
        }
    }

    It '(가) 8초 뒤 입력이 있었고 방 창이 끝내 안 뜨면 openTimeout 으로 끝나고 그 뒤 키는 0 이다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            Use-XSlowRoom $f 3600000
            Use-XHand $f
            Use-XEventAt $f 9000 { $script:xTick = 2 }
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 3
            $script:xSent.Count | Should Be 3
            (Get-XGuide $r.Out) | Should Match '늦게 뜬 방 창'
            $r.Out | Should Not Match '방은 열었'
        }
    }

    It '(나) 첫 키를 기다리는 중 다른 창이 앞을 차지해 되돌릴 수 없으면 키 0 이다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($case in 'after-idle', 'after-click') {
                $f = New-FakeExportFlow
                Use-XHand $f
                if ($case -eq 'after-idle') { $f.Provider.Room.WaitIdle = { $script:xStolen = $true } }
                else {
                    # 한 번 클릭해 기다림이 끝났는데, 다시 읽는 사이에 또 다른 창이 앞을 차지했다. 두 번째는 기다리지 않는다.
                    $f.Provider.Room.Raise = { param($hwnd, $title) $false }
                    $f.Provider.Room.WaitForeground = { param($hwnd) }
                }
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 2
                $r.Out.Contains((Get-Msg -Key 'guard.notForeground')) | Should Be $true
                $script:xSent.Count | Should Be 0
                @(Get-XKeys $f).Count | Should Be 0
                (Get-XGuide $r.Out) | Should Match '첫 키 전'
            }
        }
    }

    It '(나) 방 창을 기다리는 8~15초에 다른 창이 앞을 차지하면 Esc 도 Ctrl+S 도 보내지 않는다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            Use-XSlowRoom $f 12000
            Use-XHand $f
            Use-XEventAt $f 9000 { $script:xStolen = $true }
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $r.Out.Contains((Get-Msg -Key 'guard.notForeground')) | Should Be $true
            (@(Get-XKeys $f) -join ',') | Should BeExactly 'Key:OpenSearch,Key:OpenPaste,Key:OpenEnter'
            $script:xSent.Count | Should Be 3
            (Get-XGuide $r.Out) | Should Match '키를 누른 뒤'
            $r.Out.Contains((Get-Msg -Key 'room.searchLeftOpen')) | Should Be $true
        }
    }

    It '(나) 그 기다림 중 다른 이름의 카카오톡 창이 앞을 차지하면 originUnclear, 키를 더 보내지 않고 닫지 않는다' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $f = New-FakeExportFlow
            Use-XSlowRoom $f 12000
            Use-XHand $f
            $script:xWinOrig = $f.Provider.Room.Windows
            $f.Provider.Room.Windows = { $list = @(& $script:xWinOrig); if ($script:xStolen) { $list += (New-XWin 30 '다른 방') }; $list }
            Use-XEventAt $f 9000 { $script:xStolen = $true }
            $r = Invoke-X @('테스트방') $f.Provider
            $r.Exit | Should Be 2
            $r.Out.Contains((Get-Msg -Key 'room.originUnclear' -FormatArgs @('테스트방'))) | Should Be $true
            $script:xSent.Count | Should Be 3
            $script:xClosed | Should Be $false
        }
    }
}

# 저장 Enter 뒤의 실패 모양을 가짜 창에 심는다.
function Set-XAfterEnterFailure($Flow, [string]$Case) {
    switch ($Case) {
        'late'     { $Flow.LateFile = $true }
        'mismatch' { $Flow.FileText = $ExportText.Replace('테스트방', '다른가짜방') }
        'enter9'   {
            $Flow.Provider.Exporter.PressEnter = { param($dlg, $title, $finalCheck)
                $script:xSendStatus = 9
                Send-KeyCombo -Hwnd $dlg -Keys 'Enter' -ExpectedTitle $title -Provider $script:xInput -FinalCheck $finalCheck
            }
        }
    }
}

Describe 'ExportCommand: 저장 Enter 뒤 실패 안내가 사실과 맞는가 (KK-SAVE-STABLE 보강)' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    function Get-XGuide([string]$Text) { return (@($Text -split "`r?`n" | Where-Object { $_ -like '저장 멈춤*' }) -join "`n") }
    $xWrong = '아무 키도 누르지 않았습니다|첫 키 전|입력하지 않았습니다'

    It '(다) 파일이 안 생김·방 이름 다름·Enter 전송 실패: 키를 누른 뒤, 남은 창, 임시 파일이 남을 수 있음을 말한다(사람·--json)' {
        foreach ($case in 'late', 'mismatch', 'enter9') {
            foreach ($mode in 'human', 'json') {
                Use-TempHome {
                    Set-XRooms @((New-XRoom 'open' $true))
                    $f = New-FakeExportFlow
                    Use-XHand $f
                    Set-XAfterEnterFailure $f $case
                    $message = switch ($case) {
                        'late'     { Get-Msg -Key 'export.stopped' -FormatArgs @('저장된 파일이 시간 안에 생기지 않았습니다') }
                        'mismatch' { Get-Msg -Key 'export.stopped' -FormatArgs @('내보낸 파일의 방 이름이 요청한 방과 다릅니다') }
                        'enter9'   { Get-Msg -Key 'guard.sendFailed' }
                    }
                    if ($mode -eq 'human') {
                        $r = Invoke-X @('테스트방') $f.Provider
                        $r.Out.Contains($message) | Should Be $true
                        $r.Out.Contains((Get-Msg -Key 'export.tempMayRemain')) | Should Be $true
                        $guide = Get-XGuide $r.Out
                        $r.Out | Should Not Match $xWrong
                    }
                    else {
                        $r = Invoke-XJson @('테스트방') $f.Provider
                        $r.Lines | Should Be 1
                        $r.Json.error | Should BeExactly $message
                        (@($r.Json.warnings) -contains (Get-Msg -Key 'export.tempMayRemain')) | Should Be $true
                        $guide = Get-XGuide $r.Err
                        ($r.Out + $r.Err) | Should Not Match $xWrong
                    }
                    $r.Exit | Should Be 2
                    $guide | Should Match '키를 누른 뒤'
                    $guide | Should Match '남은 창이 있는지'
                    Test-Path -LiteralPath (Get-XStored) | Should Be $false
                }
            }
        }
    }

    It '(다) 보관이 중간에 실패하면 일부가 이미 저장됐을 수 있다고 말한다(실제로 파일이 남는다)' {
        foreach ($case in 'latest-locked', 'cleanup-locked') {
            foreach ($mode in 'human', 'json') {
                Use-TempHome {
                    Set-XRooms @((New-XRoom 'open' $true))
                    $roomDir = Get-ExportRoomDir -Room '테스트방'
                    [void][System.IO.Directory]::CreateDirectory($roomDir)
                    $held = Join-Path $roomDir $(if ($case -eq 'latest-locked') { 'latest.txt' } else { 'snapshot-20200101-000000.txt' })
                    [System.IO.File]::WriteAllText($held, 'old')
                    $lock = [System.IO.File]::Open($held, 'Open', 'Read', 'Read')
                    try {
                        $f = New-FakeExportFlow
                        Use-XHand $f
                        if ($mode -eq 'human') {
                            $r = Invoke-X @('테스트방') $f.Provider
                            $r.Out.Contains((Get-Msg -Key 'export.storeFailed')) | Should Be $true
                            $guide = Get-XGuide $r.Out
                            $r.Out | Should Not Match $xWrong
                        }
                        else {
                            $r = Invoke-XJson @('테스트방') $f.Provider
                            $r.Json.error | Should BeExactly (Get-Msg -Key 'export.storeFailed')
                            $r.Json.code | Should BeExactly 'export.storeFailed'
                            $guide = Get-XGuide $r.Err
                            ($r.Out + $r.Err) | Should Not Match $xWrong
                        }
                    }
                    finally { $lock.Dispose() }
                    $r.Exit | Should Be 3
                    $guide | Should Match '키를 누른 뒤'
                    # 사실: 이번 대화의 스냅샷은 이미 보관 폴더에 있다. 문구도 그럴 수 있다고 말해야 한다.
                    @(Get-ChildItem -LiteralPath $roomDir -Filter 'snapshot-*.txt' | Where-Object { [System.IO.File]::ReadAllText($_.FullName).Contains('내보낸-본문-표식') }).Count | Should Be 1
                    [System.IO.File]::ReadAllText((Get-XStored)).Contains('내보낸-본문-표식') | Should Be ($case -eq 'cleanup-locked')
                    Get-Msg -Key 'export.storeFailed' | Should Match '이미 저장됐을 수 있습니다'
                }
            }
        }
    }
}

# KK-MAINHIDE 진단 기록: 읽은 시점과 기록 줄을 키·닫기 호출과 같은 목록($s.Calls)에 남겨 순서를 본다. $s.Shown 은 가짜 메인 창의 보임 속성.
function Enable-XLog($s) {
    $s.Shown = $true
    $s.Provider.Room.MainVisible = { param($hwnd) [void]$s.Calls.Add(('Shown:{0}' -f $hwnd)); $s.Shown }.GetNewClosure()
    $s.Provider.Room.Log = { param($line) [void]$s.Calls.Add(('Log:{0}' -f $line)) }.GetNewClosure()
}
function Get-XLog($s) { return @($s.Calls | Where-Object { $_ -like 'Log:*' } | ForEach-Object { $_.Substring(4) }) }
function Get-XMainShown($s) { return @(Get-XLog $s | Where-Object { $_ -like 'mainShown *' }) }

Describe 'ExportCommand: 메인 창 보임을 내보내기 직후와 방 닫기 뒤에도 남긴다 (KK-MAINHIDE, 읽기와 기록만)' {
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }

    It 'reads the same main window after the export and again after the room close, in that order, so a hide during the close shows up there' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $plain = New-FakeExportFlow
            (Invoke-X @('테스트방') $plain.Provider).Exit | Should Be 0
            $f = New-FakeExportFlow
            Enable-XLog $f
            $close = $f.Provider.Room.CloseWindow
            $f.Provider.Room.CloseWindow = { param($hwnd, $title) & $close $hwnd $title; $f.Shown = $false }.GetNewClosure()
            (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 0
            (Get-XLog $f) -join '|' | Should BeExactly 'searchClose at=end screen=chat-search esc=sent after=chat-list mainBefore=yes mainAfter=yes|mainShown at=afterExport main=yes|mainShown at=afterRoomClose main=no'
            $calls = @($f.Calls)
            $save = [array]::IndexOf($calls, 'Key:SaveEnter')
            $afterExport = [array]::IndexOf($calls, 'Log:mainShown at=afterExport main=yes')
            $closed = [array]::IndexOf($calls, 'Close:20:테스트방')
            $afterClose = [array]::IndexOf($calls, 'Log:mainShown at=afterRoomClose main=no')
            ($save -ge 0 -and $save -lt $afterExport -and $afterExport -lt $closed -and $closed -lt $afterClose) | Should Be $true
            @($calls | Where-Object { $_ -like 'Shown:*' } | Sort-Object -Unique) -join ',' | Should BeExactly 'Shown:10'
            # 키와 닫기 요청은 기록이 없을 때와 같다.
            (Get-XKeys $f) -join ',' | Should BeExactly ((Get-XKeys $plain) -join ',')
            @($calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
        }
    }

    It 'a search that does not close still gets both lines when the export goes on; a leftover search at the start leaves only its own line' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($case in 'stays', 'throws') {
                $f = New-FakeExportFlow
                Enable-XLog $f
                if ($case -eq 'stays') { $f.Provider.Room.CloseSearch = { param($hwnd, $title) [void]$f.Calls.Add('Key:Esc') }.GetNewClosure() }
                else { $f.Provider.Room.CloseSearch = { param($hwnd, $title) [void]$f.Calls.Add('Key:Esc'); throw 'esc failed' }.GetNewClosure() }
                (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 0
                (Get-XLog $f)[0] | Should Match '\AsearchClose at=end screen=chat-search esc=(sent|failed) after=chat-search '
                (Get-XMainShown $f) -join '|' | Should BeExactly 'mainShown at=afterExport main=yes|mainShown at=afterRoomClose main=yes'
            }
            # 지난 실행이 남긴 검색이 닫히지 않으면 방을 열지 않으므로 내보내기·방 닫기 시점이 없다.
            $f = New-FakeExportFlow
            Enable-XLog $f
            $f.Screen = 'chat-search'
            $f.Provider.Room.CloseSearch = { param($hwnd, $title) [void]$f.Calls.Add('Key:Esc') }.GetNewClosure()
            (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 2
            (Get-XLog $f) -join '|' | Should BeExactly 'searchClose at=start screen=chat-search esc=sent after=chat-search mainBefore=yes mainAfter=yes'
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 0
        }
    }

    It 'a failure while saving still leaves both lines, with the same exit code and keys as without them' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($case in 'no-save-window', 'other-room-file', 'unexpected') {
                $runs = @()
                foreach ($log in $false, $true) {
                    $f = New-FakeExportFlow
                    if ($log) { Enable-XLog $f }
                    if ($case -eq 'no-save-window') { $f.DialogAppears = $false }
                    elseif ($case -eq 'other-room-file') { $f.FileText = $ExportText.Replace('테스트방 님과', '다른방 님과') }
                    else { $f.Provider.Exporter.PressCtrlS = { param($hwnd, $title) [void]$f.Calls.Add('Key:CtrlS'); throw 'SECRET-RAW-ERROR' }.GetNewClosure() }
                    $runs += @{ Flow = $f; Exit = (Invoke-X @('테스트방') $f.Provider).Exit }
                }
                $runs[1].Exit | Should Not Be 0
                $runs[1].Exit | Should Be $runs[0].Exit
                (Get-XKeys $runs[1].Flow) -join ',' | Should BeExactly ((Get-XKeys $runs[0].Flow) -join ',')
                (Get-XMainShown $runs[1].Flow) -join '|' | Should BeExactly 'mainShown at=afterExport main=yes|mainShown at=afterRoomClose main=yes'
                (Get-XLog $runs[1].Flow) -join '|' | Should Not Match '테스트방|SECRET'
                $calls = @($runs[1].Flow.Calls)
                ([array]::IndexOf($calls, 'Log:mainShown at=afterExport main=yes') -lt [array]::IndexOf($calls, 'Close:20:테스트방')) | Should Be $true
            }
        }
    }

    It 'the line after the room close is written even when the close request throws or is ignored' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            foreach ($case in 'throws', 'ignored') {
                $f = New-FakeExportFlow
                Enable-XLog $f
                if ($case -eq 'throws') { $f.CloseThrows = $true } else { $f.CloseIgnored = $true }
                $r = Invoke-X @('테스트방') $f.Provider
                $r.Exit | Should Be 0
                $r.Out | Should Match '닫지 못했습니다'
                (Get-XMainShown $f) -join '|' | Should BeExactly 'mainShown at=afterExport main=yes|mainShown at=afterRoomClose main=yes'
            }
        }
    }

    It 'a failing log or a failing window read changes nothing: same exit, keys, stored file and room close' {
        Use-TempHome {
            Set-XRooms @((New-XRoom 'open' $true))
            $plain = New-FakeExportFlow
            (Invoke-X @('테스트방') $plain.Provider).Exit | Should Be 0
            foreach ($case in 'log', 'read') {
                $f = New-FakeExportFlow
                Enable-XLog $f
                if ($case -eq 'log') { $f.Provider.Room.Log = { param($line) throw 'log failed' } }
                else { $f.Provider.Room.MainVisible = { param($hwnd) throw 'read failed' } }
                (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 0
                (Get-XKeys $f) -join ',' | Should BeExactly ((Get-XKeys $plain) -join ',')
                @($f.Calls | Where-Object { $_ -ceq 'Close:20:테스트방' }).Count | Should Be 1
                Test-Path -LiteralPath (Get-XStored) | Should Be $true
                if ($case -eq 'read') { (Get-XMainShown $f) -join '|' | Should BeExactly 'mainShown at=afterExport main=unknown|mainShown at=afterRoomClose main=unknown' }
            }
            $f = New-FakeExportFlow
            Enable-XLog $f
            $f.Provider.Room.Log = { param($line) throw 'log failed' }
            $f.DialogAppears = $false
            (Invoke-X @('테스트방') $f.Provider).Exit | Should Be 2
            @($f.Calls | Where-Object { $_ -ceq 'Close:20:테스트방' }).Count | Should Be 1
        }
    }

    It 'uses the default room parts when none are injected, and reads nothing without a log part or a main window number' {
        $s = @{ Lines = (New-Object System.Collections.ArrayList); Reads = (New-Object System.Collections.ArrayList) }
        $full = @{
            MainVisible = { param($hwnd) [void]$s.Reads.Add($hwnd); $false }.GetNewClosure()
            Log         = { param($line) [void]$s.Lines.Add($line) }.GetNewClosure()
        }
        function Get-DefaultRoomProvider { return $full }
        Write-KitMainShownLog -At 'afterExport' -Opened ([pscustomobject]@{ MainHwnd = [long]10 }) -Provider $null
        $s.Lines -join '|' | Should BeExactly 'mainShown at=afterExport main=no'
        Write-KitMainShownLog -At 'afterExport' -Opened ([pscustomobject]@{ Hwnd = [long]20 }) -Provider $full
        Write-KitMainShownLog -At 'afterExport' -Opened ([pscustomobject]@{ MainHwnd = [long]10 }) -Provider @{ MainVisible = $full.MainVisible }
        $s.Lines.Count | Should Be 1
        $s.Reads.Count | Should Be 1
    }
}
