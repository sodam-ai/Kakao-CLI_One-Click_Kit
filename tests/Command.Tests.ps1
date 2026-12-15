$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'Verify', 'Parse', 'Exporter', 'Send', 'SendCommand')
. (Join-Path $here '_Load.ps1')

# 가짜 제공자: 방 열기·입력·확인을 시험이 정하고 호출을 기록한다. 실제 카카오톡은 건드리지 않는다.
function New-FakeCmdProvider {
    $s = @{
        Calls    = (New-Object System.Collections.ArrayList)
        Bodies   = (New-Object System.Collections.ArrayList)
        Verify   = $true
        LockSeen = $null
        Now      = ([datetime]::SpecifyKind([datetime]'2026-11-13T09:00:00', [System.DateTimeKind]::Utc))
    }
    $s.Provider = @{
        Ready      = { $true }.GetNewClosure()
        Mode       = { 'full' }.GetNewClosure()
        Now        = { $s.Now }.GetNewClosure()
        # GetNewClosure 로 만든 블록은 $script: 가 모듈 쪽을 가리켜 실행 잠금을 볼 수 없다. 그래서 일부러 닫지 않은 블록으로 만든다.
        LockHeld   = [scriptblock]::Create('$held = ($null -ne $script:KitLockMutex); $global:KitCmdTestLockSeen = $held; $held')
        OpenRoom   = { param($name, $caller) [void]$s.Calls.Add(('Open:{0}:{1}' -f $name, $caller)); [pscustomobject]@{ Hwnd = 20; Title = $name; OpenedByKit = $true } }.GetNewClosure()
        # 사람이 보낼 때 묻는 "입력란이 비었습니까?"에는 예로 답한다(이 파일의 시험은 명령 계층만 본다. 묻는 동작 자체는 Send.Tests 가 본다).
        ConfirmInputEmpty = { param($title) $true }.GetNewClosure()
        WaitIdle   = { }.GetNewClosure()
        FocusInput = { param($hwnd, $title) [void]$s.Calls.Add('Focus') }.GetNewClosure()
        PasteEnter = { param($hwnd, $text, $title, $progress) [void]$s.Bodies.Add($text); [void]$s.Calls.Add('PasteEnter'); $progress.KeysSent = $true }.GetNewClosure()
        # 보내기 전 대화 목록 읽기(비교 기준). 이 파일의 시험은 명령 계층만 보므로 빈 목록을 돌려준다.
        ReadBaseline = { param($room) @() }.GetNewClosure()
        VerifySent = { param($room, $text, $attemptId, $sentAt, $baseline) $s.Verify }.GetNewClosure()
        CloseRoom  = { param($opened) [void]$s.Calls.Add('Close') }.GetNewClosure()
    }
    return $s
}

function Set-CmdRooms([object[]]$Rooms) { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = $Rooms }) }
function New-CmdRoom([string]$Name, [bool]$AiSend = $true) {
    [pscustomobject]@{ name = $Name; type = 'open'; verified = $true; canRead = $true; canSend = $true; selfOnly = $true; aiRead = $false; aiSend = $AiSend; noDraft = $true }
}
function Get-InputCalls($s) { return @($s.Calls | Where-Object { $_ -like 'Open:*' -or $_ -eq 'Focus' -or $_ -eq 'PasteEnter' -or $_ -eq 'Close' }) }

# 명령을 실행해 종료 코드와 화면 글자를 돌려준다(인자를 그대로 넘긴다).
function Invoke-SendRaw([string[]]$Argv, [hashtable]$Provider) {
    $all = if ($null -eq $Provider) { @(Invoke-SendCommand -Argv $Argv 6>&1) } else { @(Invoke-SendCommand -Argv $Argv -Provider $Provider 6>&1) }
    $code = @($all | Where-Object { $_ -is [int] })
    $text = (@($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ }) -join "`n")
    @{ Exit = $code[$code.Count - 1]; Out = $text }
}

# --text 는 없어졌다(D-07). 글 내용이 필요한 시험은 이 도우미가 `--text 글` 을 임시 파일에 써서 `--file 경로` 로 바꿔 넘긴다.
# 값이 없거나 --로 시작하는 `--text` 는 바꾸지 않고 그대로 넘긴다(그대로 거절되는지 보려는 시험용).
function Invoke-Send([string[]]$Argv, [hashtable]$Provider) {
    $made = New-Object System.Collections.ArrayList
    $conv = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $Argv.Count; $i++) {
        if ($Argv[$i] -ceq '--text' -and ($i + 1) -lt $Argv.Count -and -not ([string]$Argv[$i + 1]).StartsWith('--')) {
            $p = Join-Path ([System.IO.Path]::GetTempPath()) ('kk-cmdtest-' + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($p, [string]$Argv[$i + 1], (New-Object System.Text.UTF8Encoding($false)))
            [void]$made.Add($p); [void]$conv.Add('--file'); [void]$conv.Add($p); $i++
        }
        else { [void]$conv.Add($Argv[$i]) }
    }
    try { return (Invoke-SendRaw ([string[]]@($conv)) $Provider) }
    finally { foreach ($p in $made) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue } }
}
Describe 'SendCommand: 인자 검사 (입력 호출 0, 종료 코드 1)' {
    It 'prints the usage and exits 1 for no arguments, an unknown option, a missing value, a duplicate option and a missing room' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            foreach ($argv in @(
                    @(),
                    @('--room', '테스트방', '--text', 'hi', '--nope'),
                    @('--room', '테스트방', '--file'),
                    @('--room', '테스트방', '--room', '테스트방', '--text', 'hi'),
                    @('--text', 'hi'),
                    @('테스트방', 'hi'))) {
                $f = New-FakeCmdProvider
                $r = Invoke-Send $argv $f.Provider
                $r.Exit | Should Be 1
                $r.Out | Should Match '사용법'
                (Get-InputCalls $f).Count | Should Be 0
            }
        }
    }

    It 'rejects a repeated --file, a missing --file, and an option value that starts with --' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            foreach ($argv in @(
                    @('--room', '테스트방', '--text', 'hi', '--file', 'x.txt'),
                    @('--room', '테스트방', '--yes'),
                    @('--room', '테스트방', '--file', '--yes'))) {
                $f = New-FakeCmdProvider
                (Invoke-Send $argv $f.Provider).Exit | Should Be 1
                (Get-InputCalls $f).Count | Should Be 0
            }
        }
    }

    It 'is case sensitive for options: --ROOM and --Yes are unknown' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $f = New-FakeCmdProvider
            (Invoke-Send @('--ROOM', '테스트방', '--text', 'hi', '--dry-run') $f.Provider).Exit | Should Be 1
            (Invoke-Send @('--room', '테스트방', '--text', 'hi', '--Yes') $f.Provider).Exit | Should Be 1
            (Get-InputCalls $f).Count | Should Be 0
        }
    }
}

Describe 'SendCommand: 글 파일 (--file)' {
    function New-TextFile([byte[]]$Bytes) {
        $p = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-sendfile-' + [guid]::NewGuid().ToString('N') + '.txt')
        [System.IO.File]::WriteAllBytes($p, $Bytes)
        return $p
    }
    $utf8 = New-Object System.Text.UTF8Encoding($false)

    It 'reads a UTF-8 file (with or without BOM) and drops only the trailing line break' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $plain = New-TextFile ($utf8.GetBytes("안녕`r`n둘째 줄`r`n"))
            $bom = New-TextFile (@(0xEF, 0xBB, 0xBF) + [byte[]]$utf8.GetBytes('BOM글'))
            try {
                $f = New-FakeCmdProvider
                $r = Invoke-Send @('--room', '테스트방', '--file', $plain, '--attempt-id', 'a1', '--yes') $f.Provider
                $r.Exit | Should Be 0
                $f.Bodies[0] | Should Be "안녕`r`n둘째 줄"
                $f2 = New-FakeCmdProvider
                $f2.Now = $f2.Now.AddMinutes(5)
                (Invoke-Send @('--room', '테스트방', '--file', $bom, '--attempt-id', 'a2', '--yes') $f2.Provider).Exit | Should Be 0
                $f2.Bodies[0] | Should Be 'BOM글'
            }
            finally { Remove-Item -LiteralPath $plain, $bom -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'exits 1 with no input for a missing file, an oversized file, invalid UTF-8 and an empty file' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $big = New-TextFile ($utf8.GetBytes('a' * 9000))
            $bad = New-TextFile ([byte[]](0x61, 0xFF, 0xFE, 0x62))
            $empty = New-TextFile ([byte[]]@())
            try {
                foreach ($path in @((Join-Path ([System.IO.Path]::GetTempPath()) 'kakaokit-no-such-file.txt'), $big, $bad, $empty)) {
                    $f = New-FakeCmdProvider
                    (Invoke-Send @('--room', '테스트방', '--file', $path, '--attempt-id', 'x1', '--yes') $f.Provider).Exit | Should Be 1
                    (Get-InputCalls $f).Count | Should Be 0
                }
            }
            finally { Remove-Item -LiteralPath $big, $bad, $empty -Force -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'SendCommand: 표준입력 본문' {
    function Invoke-PipedFixture([byte[]]$Bytes, [string[]]$Words, [switch]$Console) {
        $f = New-FakeCmdProvider
        $probe = @{ Reads = 0; Locked = $null }
        function Test-InputRedirected { return (-not $Console) }
        function Open-SendInputStream {
            $probe.Reads++
            $probe.Locked = ($null -ne $script:KitLockMutex)
            return [IO.MemoryStream]::new($Bytes)
        }
        $r = Invoke-SendRaw $Words $f.Provider
        $r.Probe = $probe
        $r.Fake = $f
        return $r
    }

    It '단독 하이픈은 옵션 순서와 무관하며 일반 파일 이름과 구별한다' {
        (ConvertFrom-SendArgv @('-', '--room','K36_room','--dry-run')).Stdin | Should Be $true
        (ConvertFrom-SendArgv @('--room','K36_room','--file','.\-')).Stdin | Should Be $false
    }
    It '파일과 표준입력의 충돌·중복·누락과 --file - 는 읽기 전에 거절한다' {
        Use-TempHome {
            foreach ($words in @(@('-','--file','x'),@('--file','x','-'),@('-','-'),@('--stdin','--stdin'),@('-','--stdin'),@('--stdin','--file','x'),@('--file','-'),@('--yes'),@('--text','K36_body','-'))) {
                $r = Invoke-PipedFixture @(65) (@('--room','K36_room') + $words)
                $r.Exit | Should Be 1
                $r.Probe.Reads | Should Be 0
                $r.Out | Should Not Match 'K36_'
            }
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }
    It '사람 전용 옵션과 파이프를 함께 받지 않는다' {
        foreach ($source in '-', '--stdin') {
            $r = Invoke-PipedFixture @(65) @('--room','K36_room',$source,'--human')
            $r.Exit | Should Be 1
            $r.Probe.Reads | Should Be 0
        }
    }
    It '대화형 터미널은 키보드에서 본문을 기다리지 않는다' {
        $r = Invoke-PipedFixture @(65) @('--room','K36_room','-') -Console
        $r.Exit | Should Be 1
        $r.Probe.Reads | Should Be 0
        $r.Out | Should Match '표준입력'
    }
    It '한글·특수문자·여러 줄·이모지를 바꾸지 않고 잠금 전에 한 번 읽는다' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom 'K36_room'))
            $body = "K36_body 한글 %NAME% & | `r`n😀`n"
            $r = Invoke-PipedFixture ([Text.Encoding]::UTF8.GetBytes($body + "`r`n")) @('--room','K36_room','-','--yes','--attempt-id','k36')
            $r.Exit | Should Be 0
            $r.Probe.Reads | Should Be 1
            $r.Probe.Locked | Should Be $false
            $r.Fake.Bodies.Count | Should Be 1
            $r.Fake.Bodies[0] | Should BeExactly $body
            $r.Out | Should Not Match 'K36_body|K36_room|[A-Za-z]:\\'
            [IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log')) | Should Not Match 'K36_body|K36_room'
            ($null -eq $script:KitLockMutex) | Should Be $true
        }
    }
    It '선택적 BOM과 맨 끝의 CR·LF·CRLF 한 번만 제거한다' {
        foreach ($tail in "`r","`n","`r`n") {
            $bytes = [byte[]](@(239,187,191) + [Text.Encoding]::UTF8.GetBytes(" x `n" + $tail))
            Read-SendStdin -Stream ([IO.MemoryStream]::new($bytes)) | Should BeExactly " x `n"
        }
    }
    It '잘린 UTF-8이나 잘못된 바이트는 잠금·기록 전에 거절한다' {
        Use-TempHome {
            foreach ($bytes in @(@(65,255),@(240,159,152))) {
                $r = Invoke-PipedFixture $bytes @('--room','K36_room','-')
                $r.Exit | Should Be 1
                $r.Out | Should Match 'UTF-8'
                $r.Fake.Calls.Count | Should Be 0
            }
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }
    It '빈 본문·공백·제어 문자는 기존 본문 검사를 거친다' {
        Use-TempHome {
            foreach ($body in ''," `n","x`0") {
                $r = Invoke-PipedFixture ([Text.Encoding]::UTF8.GetBytes($body)) @('--room','K36_room','-')
                $r.Exit | Should Be 1
                $r.Out | Should Match '보낼 글이 올바르지'
                $r.Fake.Calls.Count | Should Be 0
            }
            Test-Path (Join-Path (Get-KitPaths).LogsDir 'kakao.log') | Should Be $true
        }
    }
    It '8192바이트는 끝까지 디코딩한다' {
        $stream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('a' * 8192))
        (Read-SendStdin -Stream $stream).Length | Should Be 8192
    }
    It '8192바이트를 넘으면 8193번째 바이트에서 읽기를 멈춘다' {
        $stream = [IO.MemoryStream]::new([byte[]]::new(9000))
        $ex = Get-ThrownError { Read-SendStdin -Stream $stream }
        $ex.ExitCode | Should Be 1
        $stream.Position | Should Be 8193
    }
    It '이모지는 UTF-16 두 단위로 계산해 1000까지 허용한다' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom 'K36_room'))
            $body = '😀' * 500
            $words = @('--room','K36_room','-','--dry-run')
            $r = Invoke-PipedFixture ([Text.Encoding]::UTF8.GetBytes($body)) $words
            $r.Exit | Should Be 0
            $r.Out | Should Not Match 'K36_room|😀'
            (Invoke-PipedFixture ([Text.Encoding]::UTF8.GetBytes($body + 'a')) $words).Exit | Should Be 1
        }
    }
    It '허용되지 않은 방의 이름을 거절 안내에 넣지 않는다' {
        Use-TempHome {
            Set-CmdRooms @()
            $r = Invoke-PipedFixture @(65) @('--room','K36_room','-','--dry-run')
            $r.Exit | Should Be 6
            $r.Out | Should Match '허용 목록에 없는 방.*비공개'
            $r.Out | Should Not Match 'K36_room'
            $r.Fake.Calls.Count | Should Be 0
        }
    }
    It 'AI 확인과 시도 번호가 빠지면 입력하지 않는다' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom 'K36_room'))
            foreach ($extra in @(@('--yes'),@('--attempt-id','t'))) {
                $r = Invoke-PipedFixture @(65) (@('--room','K36_room','-') + $extra)
                $r.Exit | Should Be 1
                $r.Probe.Reads | Should Be 1
                $r.Fake.Calls.Count | Should Be 0
            }
        }
    }
    It '다른 실행이 잠금을 잡았으면 본문을 읽은 뒤 종료 2로 멈춘다' {
        Use-TempHome {
            Enter-KitLock
            try {
                $r = Invoke-PipedFixture @(65) @('--room','K36_room','-','--dry-run')
                $r.Exit | Should Be 2
                $r.Probe.Reads | Should Be 1
                $r.Fake.Calls.Count | Should Be 0
                ($null -ne $script:KitLockMutex) | Should Be $true
            } finally { Exit-KitLock }
        }
    }
}

Describe 'SendCommand: 호출자 구분 (사람/AI)' {
    It 'treats a call without --human as ai: sending needs --attempt-id and the room must allow ai sending' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom 'AI허용방' $true), (New-CmdRoom 'AI금지방' $false))
            $f = New-FakeCmdProvider
            (Invoke-Send @('--room', 'AI허용방', '--text', 'hi', '--yes') $f.Provider).Exit | Should Be 1
            (Get-InputCalls $f).Count | Should Be 0
            (Invoke-Send @('--room', 'AI금지방', '--text', 'hi', '--attempt-id', 'a1', '--yes') $f.Provider).Exit | Should Be 6
            (Get-InputCalls $f).Count | Should Be 0
            $r = Invoke-Send @('--room', 'AI허용방', '--text', 'hi', '--attempt-id', 'a1', '--yes') $f.Provider
            $r.Exit | Should Be 0
            $f.Calls -contains 'Open:AI허용방:ai' | Should Be $true
        }
    }

    It 'refuses --human when the keyboard input is redirected (not a person at a console): exit 7, no input' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            function Test-InputRedirected { return $true }
            $f = New-FakeCmdProvider
            $r = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--human', '--dry-run') $f.Provider
            $r.Exit | Should Be 7
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'passes the caller human to the sender when --human is given at a real console' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방' $false))
            function Test-InputRedirected { return $false }
            $f = New-FakeCmdProvider
            $r = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--human', '--yes') $f.Provider
            $r.Exit | Should Be 0
            $f.Calls -contains 'Open:테스트방:human' | Should Be $true
        }
    }
}

Describe 'SendCommand: 실행 잠금과 결과 표시' {
    It 'holds the run lock while sending and releases it afterwards (also after a stop)' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $f = New-FakeCmdProvider
            $global:KitCmdTestLockSeen = $null
            (Invoke-Send @('--room', '테스트방', '--text', 'hi', '--attempt-id', 'l1', '--yes') $f.Provider).Exit | Should Be 0
            $global:KitCmdTestLockSeen | Should Be $true
            Remove-Variable -Name KitCmdTestLockSeen -Scope Global -ErrorAction SilentlyContinue
            $null -eq $script:KitLockMutex | Should Be $true
            # 멈춘 뒤에도 놓는다: 같은 시도 번호를 다시 쓰면 멈춘다
            $f.Now = $f.Now.AddMinutes(5)
            (Invoke-Send @('--room', '테스트방', '--text', 'hi', '--attempt-id', 'l1', '--yes') $f.Provider).Exit | Should Be 2
            $null -eq $script:KitLockMutex | Should Be $true
        }
    }

    It 'exits 2 with no input when another run already holds the lock' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            Enter-KitLock
            try {
                $f = New-FakeCmdProvider
                $r = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--attempt-id', 'k1', '--yes') $f.Provider
                $r.Exit | Should Be 2
                (Get-InputCalls $f).Count | Should Be 0
            }
            finally { Exit-KitLock }
        }
    }

    It 'confirmed exits 0 and unknown exits 2 with the check-by-hand message; the screen never shows the message body' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $f = New-FakeCmdProvider
            $r = Invoke-Send @('--room', '테스트방', '--text', '비밀본문XYZ', '--attempt-id', 'c1', '--yes') $f.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '확인했습니다'
            $r.Out | Should Not Match '비밀본문XYZ'
            $f.Verify = $null
            $f.Now = $f.Now.AddMinutes(5)
            $r = Invoke-Send @('--room', '테스트방', '--text', '비밀본문XYZ', '--attempt-id', 'c2', '--yes') $f.Provider
            $r.Exit | Should Be 2
            $r.Out | Should Match '확인하지 못했습니다'
            $r.Out | Should Not Match '비밀본문XYZ'
        }
    }

    It 'dry run prints the preview, exits 0 and does no input' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $f = New-FakeCmdProvider
            $r = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--dry-run') $f.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '미리보기'
            (Get-InputCalls $f).Count | Should Be 0
        }
    }

    It 'shows an unexpected error as a generic Korean message with exit 3, without the raw error text' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $f = New-FakeCmdProvider
            $f.Provider.OpenRoom = { param($n, $c) throw 'RAW-INTERNAL-ERROR-TEXT' }
            $r = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--yes', '--attempt-id', 'e2') $f.Provider
            $r.Exit | Should Be 3
            $r.Out | Should Match '예상하지 못한 오류'
            $r.Out | Should Not Match 'RAW-INTERNAL-ERROR-TEXT'
        }
    }
}

# D-07/T2: cmd 는 명령줄 안의 %이름% 을 환경 변수 값으로 바꾼 뒤 프로그램에 넘긴다. kakao.cmd 를 거치든, cmd/.bat 이 powershell -File src\kakao.ps1 을 직접 부르든 마찬가지다(2026-12-08 재현).
# 키트 안에서는 원래 글자를 되살릴 수 없으므로, 글이 명령줄을 타는 --text 를 없애고 글은 --file 로만 받는다.
Describe 'SendCommand: --text 는 없다 (D-07: cmd 가 글 안의 %이름% 을 바꾼다)' {
    It 'refuses --text in every form: exit 1, points to --file, no input at all, no lock left, no state file, the body never shown' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            foreach ($argv in @(
                    @('--room', '테스트방', '--text', '비밀본문XYZ', '--dry-run'),
                    @('--room', '테스트방', '--text', '비밀본문XYZ', '--attempt-id', 'm1', '--yes'),
                    @('--room', '테스트방', '--text', '', '--dry-run'),
                    @('--room', '테스트방', '--text'),
                    @('--room', '테스트방', '--text', '--yes'),
                    @('--room', '테스트방', '--file', 'x.txt', '--text', '비밀본문XYZ'),
                    @('--text', '비밀본문XYZ'))) {
                $f = New-FakeCmdProvider
                $r = Invoke-SendRaw $argv $f.Provider
                $r.Exit | Should Be 1
                $r.Out | Should Match '--file'
                $r.Out | Should Not Match '비밀본문XYZ'
                $f.Calls.Count | Should Be 0
                $null -eq $script:KitLockMutex | Should Be $true
            }
            Test-Path -LiteralPath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state')) | Should Be $false
        }
    }

    It 'the usage line no longer offers --text, and --file alone is enough (dry run: exit 0, preview)' {
        (Get-Msg -Key 'send.argInvalid') | Should Not Match '--text'
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $file = Join-Path ([System.IO.Path]::GetTempPath()) ('kk-t2-' + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($file, 'hi', (New-Object System.Text.UTF8Encoding($false)))
            try {
                $f = New-FakeCmdProvider
                $r = Invoke-SendRaw @('--room', '테스트방', '--file', $file, '--dry-run') $f.Provider
                $r.Exit | Should Be 0
                $r.Out | Should Match '미리보기'
            }
            finally { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'the option list in the source has no --text left (so no caller can reintroduce the command-line path by accident)' {
        $src = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\lib\SendCommand.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $m = [regex]::Match($src, '\$valueOptions = @\(([^)]*)\)')
        $m.Success | Should Be $true
        $m.Groups[1].Value | Should Not Match '--text'
    }
}

Describe 'SendCommand: kakao.cmd 로 실제 실행 (새 프로세스)' {
    function Invoke-RealCli([string]$CliArgs) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.Arguments = '/c ""' + (Join-Path $kitRoot 'kakao.cmd') + '" ' + $CliArgs + '"'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.RedirectStandardInput = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc.StandardInput.Close()
        $out = $proc.StandardOutput.ReadToEnd()
        [void]$proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        @{ ExitCode = $proc.ExitCode; Out = $out }
    }

    It 'kakao send with no options prints the usage and exits 1' {
        Use-TempHome {
            Set-TestConsent   # 동의 게이트(Consent.Tests 가 따로 봄)를 지나가게 한다
            $r = Invoke-RealCli 'send'
            $r.ExitCode | Should Be 1
            $r.Out | Should Match '사용법'
        }
    }

    # 승인 뒤(2026-12-15)에는 잠금(종료 코드 3)이 아니라 뒤따르는 가드가 막는다: 목록에 없는 방이면 6, 시험 안 한 카카오톡 버전이면 4. 미리보기라 카카오톡에는 입력하지 않는다.
    It 'kakao send with valid options (--file) for a room that is not on the list is stopped by the guards, not by a lock: exit 6 (or 4 on an untested version), nothing sent, no state file' {
        Use-TempHome {
            Set-TestConsent
            $file = Join-Path ([System.IO.Path]::GetTempPath()) ('kk-t2-' + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($file, 'hello', (New-Object System.Text.UTF8Encoding($false)))
            try {
                $r = Invoke-RealCli ('send --room 없는방 --file "' + $file + '" --dry-run')
                (@(4, 6) -contains $r.ExitCode) | Should Be $true
                $r.Out | Should Not Match '아직 열리지 않았습니다'
                Test-Path -LiteralPath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state')) | Should Be $false
            }
            finally { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
        }
    }

    # D-07/T2 실물: cmd 가 %이름% 을 바꿔 버리므로 --text 는 아예 받지 않는다(입력 0, 종료 코드 1). 바뀐 값(비밀)이 화면에 나오면 안 된다.
    It 'kakao send --text through kakao.cmd is refused (exit 1, use --file), nothing sent, no state file, and the %NAME% value never appears' {
        Use-TempHome {
            Set-TestConsent
            $oldSecret = $env:KK_T2_SECRET
            try {
                $env:KK_T2_SECRET = 'SECRET-VALUE-Q7'
                $r = Invoke-RealCli 'send --room 없는방 --text "%KK_T2_SECRET%" --dry-run'
                $r.ExitCode | Should Be 1
                $r.Out | Should Match '--file'
                $r.Out | Should Not Match 'SECRET-VALUE-Q7'
                Test-Path -LiteralPath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state')) | Should Be $false
            }
            finally { $env:KK_T2_SECRET = $oldSecret }
        }
    }

    # kakao.cmd 를 거치지 않고 cmd 가 powershell -File src\kakao.ps1 을 직접 불러도 같다(2026-12-08 재현: 이 경로도 cmd 가 먼저 %이름% 을 바꾼다).
    It 'cmd calling powershell -File src\kakao.ps1 directly is refused the same way: exit 1, nothing sent, the %NAME% value never appears' {
        Use-TempHome {
            Set-TestConsent
            $oldSecret = $env:KK_T2_SECRET
            try {
                $env:KK_T2_SECRET = 'SECRET-VALUE-Q7'
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $env:ComSpec
                $psi.Arguments = '/c ""powershell" -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $kitRoot 'src\kakao.ps1') + '" send --room 없는방 --text "%KK_T2_SECRET%" --dry-run"'
                $psi.UseShellExecute = $false
                $psi.RedirectStandardOutput = $true
                $psi.RedirectStandardError = $true
                $psi.RedirectStandardInput = $true
                $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
                $psi.CreateNoWindow = $true
                $proc = [System.Diagnostics.Process]::Start($psi)
                $proc.StandardInput.Close()
                $out = $proc.StandardOutput.ReadToEnd()
                [void]$proc.StandardError.ReadToEnd()
                $proc.WaitForExit()
                $proc.ExitCode | Should Be 1
                $out | Should Match '--file'
                $out | Should Not Match 'SECRET-VALUE-Q7'
                Test-Path -LiteralPath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state')) | Should Be $false
            }
            finally { $env:KK_T2_SECRET = $oldSecret }
        }
    }

    It 'kakao version still works and the help overview names send without the old lock note (a bare kakao is the intro, exit 0)' {
        (Invoke-RealCli 'version').ExitCode | Should Be 0
        $r = Invoke-RealCli ''
        $r.ExitCode | Should Be 0
        $r.Out | Should Match 'kakao help'
        $r = Invoke-RealCli 'help'
        $r.ExitCode | Should Be 0
        $r.Out | Should Match '(?m)^  send\s+메시지 보내기'
        $r.Out | Should Not Match '잠겨 있음'
    }
}

Describe 'SendCommand: 승인 뒤의 제품 Ready (실제 제공자의 입력은 부르지 않는다)' {
    It 'with the product Ready value (true after the 2026-12-15 approval) a dry run previews, a call without --yes is refused with exit 1, and no input call is made' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            [bool](& (Get-DefaultSendProvider).Ready) | Should Be $true
            $f = New-FakeCmdProvider
            $f.Provider.Ready = (Get-DefaultSendProvider).Ready
            $r = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--dry-run') $f.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Not Match '아직 열리지 않았습니다'
            $r2 = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--attempt-id', 'r1') $f.Provider
            $r2.Exit | Should Be 1
            (Get-InputCalls $f).Count | Should Be 0
            Test-Path -LiteralPath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state', 'send-state.json')) | Should Be $false
        }
    }
}

Describe 'SendCommand: 보낸 글 확인용 내보내기 연결 (Z3, 승인 뒤에도 미리보기만 시험)' {
    It 'a real run (no test provider, dry run only) wires the real exporter into the verification hook and sends nothing: exit 0 preview (or 4 on an untested version), no state file' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $script:SendExporter = $null
            try {
                $r = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--dry-run') $null
                (@(0, 4) -contains $r.Exit) | Should Be $true
                $r.Out | Should Not Match '아직 열리지 않았습니다'
                ($script:SendExporter -is [scriptblock]) | Should Be $true
                Test-Path -LiteralPath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'state', 'send-state.json')) | Should Be $false
            }
            finally { $script:SendExporter = $null }
        }
    }

    It 'a test provider keeps the hook untouched (the fake decides what verification does)' {
        Use-TempHome {
            Set-CmdRooms @((New-CmdRoom '테스트방'))
            $sentinel = { 'sentinel' }
            $script:SendExporter = $sentinel
            try {
                $f = New-FakeCmdProvider
                $r = Invoke-Send @('--room', '테스트방', '--text', 'hi', '--dry-run') $f.Provider
                $r.Exit | Should Be 0
                [object]::ReferenceEquals($script:SendExporter, $sentinel) | Should Be $true
            }
            finally { $script:SendExporter = $null }
        }
    }

    It 'the router loads the parser and the exporter for the send command' {
        $router = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $branch = [regex]::Match($router, "(?s)'send'\s*\{.*?foreach \(\`$name in ([^)]*)\)")
        $branch.Success | Should Be $true
        $names = @([regex]::Matches($branch.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        ($names -contains 'Parse') | Should Be $true
        ($names -contains 'Exporter') | Should Be $true
    }

    It 'every kit function that the files loaded for the send command call is defined once the router has loaded them' {
        $router = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $branch = [regex]::Match($router, "(?s)'send'\s*\{.*?foreach \(\`$name in ([^)]*)\)")
        $branch.Success | Should Be $true
        $names = @([regex]::Matches($branch.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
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
}
