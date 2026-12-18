$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'InputProbe', 'Room', 'Foreground', 'OpenCommand')
. (Join-Path $here '_Load.ps1')
# 이 시험 파일만 쓰는 실행 잠금 이름: 기본 잠금(Local\KakaoKit.InputLock)은 같은 로그인 세션의 모든 프로세스가 함께 쓰므로,
# 다른 시험 프로세스(동시에 도는 전체 시험 등)가 잠깐 쥐고 있으면 이 시험의 열기 호출이 종료 코드 2 로 간헐 실패했다(WaitOne(0)).
# 잠금 동작 자체(한 번에 하나, 같은 프로세스 두 번째는 거절, 끝나면 풀림)는 그대로이고 이름만 이 파일 전용으로 바꾼다. 기본 이름의 시험은 Guard.Tests.ps1 이 맡는다.
$script:OpenTestLockName = 'Local\KakaoKit.InputLock.OpenTest.' + [guid]::NewGuid().ToString('N')
$script:RealEnterKitLock = ${function:Enter-KitLock}
function Enter-KitLock { param([string]$Name = $script:OpenTestLockName) & $script:RealEnterKitLock -Name $Name }

# kakao open 명령 계층 시험: 가짜 제공자만 쓴다. 실제 카카오톡은 건드리지 않는다.
# 가짜 제공자는 Room.Tests.ps1 과 같은 모양(창 목록·메인 화면 상태·입력 호출 기록)이다.
function New-FakeOpenProvider {
    $s = @{ Calls = (New-Object System.Collections.ArrayList); Queue = (New-Object System.Collections.Queue); Last = @(); Screen = 'chat-list'; Boom = $false }
    $s.Provider = @{
        Windows     = { [void]$s.Calls.Add('Windows'); if ($s.Queue.Count -gt 0) { $s.Last = @($s.Queue.Dequeue()) }; $s.Last }.GetNewClosure()
        WaitIdle    = { [void]$s.Calls.Add('WaitIdle') }.GetNewClosure()
        # 첫 키 직전의 맨 앞 확인: 이 시험들에서는 창이 이미 맨 앞이다(기다림 자체의 시험은 Room 시험이 맡는다).
        Raise       = { param($hwnd, $title) $true }
        WaitForeground = { param($hwnd) }
        PressEnter  = { param($hwnd, $title) [void]$s.Calls.Add(('Enter:{0}:{1}' -f $hwnd, $title)); if ($s.Boom) { throw 'SECRET-RAW-ERROR' } }.GetNewClosure()
        PasteText   = { param($hwnd, $text, $title) [void]$s.Calls.Add(('Paste:{0}:{1}' -f $hwnd, $title)) }.GetNewClosure()
        OpenSearch  = { param($hwnd, $title) [void]$s.Calls.Add(('OpenSearch:{0}' -f $hwnd)); $s.Screen = 'chat-search' }.GetNewClosure()
        MainScreen  = { param($hwnd) [void]$s.Calls.Add('Screen'); $s.Screen }.GetNewClosure()
        InputUntouched = { $true }
        CloseSearch = { param($hwnd, $title) [void]$s.Calls.Add(('Esc:{0}:{1}' -f $hwnd, $title)); $s.Screen = 'chat-list' }.GetNewClosure()
        CloseWindow = { param($hwnd, $title) [void]$s.Calls.Add(('Close:{0}:{1}' -f $hwnd, $title)) }.GetNewClosure()
        Sleep       = { param($ms) }.GetNewClosure()
    }
    return $s
}
function New-OWin([long]$Hwnd, [string]$Title) { [pscustomobject]@{ Hwnd = $Hwnd; Title = $Title } }
function Set-OpenRooms([object[]]$Rooms) { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = $Rooms }) }
function New-OpenRoom([string]$Name, [string]$Type = 'open', [bool]$AiRead = $false) { [pscustomobject]@{ name = $Name; type = $Type; verified = $true; canRead = $true; canSend = $true; selfOnly = $true; aiRead = $AiRead; aiSend = $false } }
function Get-OpenInputCalls($s) { return @($s.Calls | Where-Object { $_ -like 'Enter:*' -or $_ -like 'OpenSearch:*' -or $_ -like 'Paste:*' -or $_ -like 'Close:*' -or $_ -like 'Esc:*' }) }
$MainWin = New-OWin 10 '카카오톡'
# 정상 흐름: 메인 창 하나 -> 검색 -> 새 방 창이 나타남
function New-OpenFlow {
    $f = New-FakeOpenProvider
    # 창 목록 읽기: 처음, 기다린 뒤, Enter 직전(여기까지 메인 창만), 그 뒤 확인 두 번째에 새 방 창.
    foreach ($i in 1..4) { $f.Queue.Enqueue(@($MainWin)) }
    $f.Queue.Enqueue(@($MainWin, (New-OWin 20 '테스트방')))
    return $f
}
function Invoke-Open([string[]]$Argv, [hashtable]$Provider) {
    $all = @(Invoke-OpenCommand -Argv $Argv -Provider $Provider 6>&1)
    $code = @($all | Where-Object { $_ -is [int] })
    $text = (@($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ }) -join "`n")
    @{ Exit = $code[$code.Count - 1]; Out = $text }
}

Describe 'OpenCommand: 인자 검사 (입력 호출 0, 종료 코드 1)' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'prints the usage and exits 1 for no arguments, an unknown option, a missing value, a duplicate option, a missing room, a stray word and different letter case' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방'))
            foreach ($argv in @(
                    @(),
                    @('--room'),
                    @('--room', '테스트방', '--nope'),
                    @('--room', '테스트방', '--room', '테스트방'),
                    @('--human'),
                    @('테스트방'),
                    @('--room', '테스트방', '테스트방'),
                    @('--ROOM', '테스트방'),
                    @('--room', '--human'),
                    @('--room', ''))) {
                $f = New-OpenFlow
                $r = Invoke-Open $argv $f.Provider
                $r.Exit | Should Be 1
                $r.Out | Should Match '사용법'
                $f.Calls.Count | Should Be 0
            }
        }
    }
}

Describe 'OpenCommand: 허용 목록과 호출자 (입력 전에 먼저)' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'refuses a room that is not on the allowed list (exit 6) without reading windows or sending any key' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방'))
            foreach ($name in '다른방', '테스트방 ', '테스트') {
                $f = New-OpenFlow
                $r = Invoke-Open @('--room', $name) $f.Provider
                $r.Exit | Should Be 6
                $f.Calls.Count | Should Be 0
            }
        }
    }

    It 'treats a call without --human as an AI: refused unless the room has AI reading on, allowed when it has' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $false))
            $f = New-OpenFlow
            (Invoke-Open @('--room', '테스트방') $f.Provider).Exit | Should Be 6
            $f.Calls.Count | Should Be 0
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-OpenFlow
            (Invoke-Open @('--room', '테스트방') $f.Provider).Exit | Should Be 0
        }
    }

    It '--human needs a keyboard: with redirected input it exits 7 and makes no call; with a keyboard it works without the AI switch' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방'))
            function Test-InputRedirected { return $true }
            $f = New-OpenFlow
            (Invoke-Open @('--room', '테스트방', '--human') $f.Provider).Exit | Should Be 7
            $f.Calls.Count | Should Be 0
            function Test-InputRedirected { return $false }
            $f = New-OpenFlow
            (Invoke-Open @('--room', '테스트방', '--human') $f.Provider).Exit | Should Be 0
        }
    }
}

Describe 'OpenCommand: 열기 결과' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'opens the room, checks the title, closes only the window the kit opened, and exits 0' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-OpenFlow
            $r = Invoke-Open @('--room', '테스트방') $f.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '확인하고 닫았습니다'
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -ceq 'Close:20:테스트방' }).Count | Should Be 1
            @($f.Calls | Where-Object { $_ -like 'Close:10:*' }).Count | Should Be 0
        }
    }

    It 'leaves a window that was already open as it is (no close) and says so, exit 0' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-FakeOpenProvider
            $f.Queue.Enqueue(@($MainWin, (New-OWin 20 '테스트방')))
            $r = Invoke-Open @('--room', '테스트방') $f.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '그대로 두었습니다'
            (Get-OpenInputCalls $f).Count | Should Be 0
        }
    }

    It 'a different window title after opening closes no window and exits 2; the lock is released so the next run works' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-FakeOpenProvider
            foreach ($i in 1..3) { $f.Queue.Enqueue(@($MainWin)) }
            $f.Queue.Enqueue(@($MainWin, (New-OWin 30 '테스트방 ')))
            $r = Invoke-Open @('--room', '테스트방') $f.Provider
            $r.Exit | Should Be 2
            @($f.Calls | Where-Object { $_ -like 'Close:*' }).Count | Should Be 0
            $null -eq $script:KitLockMutex | Should Be $true
            $f2 = New-OpenFlow
            (Invoke-Open @('--room', '테스트방') $f2.Provider).Exit | Should Be 0
        }
    }

    It 'warns that an ordinary room shows a read mark, and does not warn for other room types' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'normal' $true))
            $f = New-OpenFlow
            (Invoke-Open @('--room', '테스트방') $f.Provider).Out | Should Match '읽음 표시'
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-OpenFlow
            (Invoke-Open @('--room', '테스트방') $f.Provider).Out | Should Not Match '읽음 표시'
        }
    }
}

Describe 'OpenCommand: 라우터가 필요한 부품을 빠짐없이 불러온다' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    # 단위 시험은 부품을 전부 불러 놓고 돌리므로, 라우터의 불러오기 목록에서 빠진 부품은 여기서만 드러난다.
    # 라우터가 'open' 일 때 불러오는 목록만으로 새 PowerShell 을 띄워서, 그 파일들이 부르는 키트 함수가 모두 정의돼 있는지 본다.
    It 'every kit function that the files loaded for the open command call is defined once the router has loaded them' {
        $router = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $branch = [regex]::Match($router, "(?s)'open'\s*\{.*?foreach \(\`$name in ([^)]*)\)")
        $branch.Success | Should Be $true
        $names = @([regex]::Matches($branch.Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
        $names.Count -ge 5 | Should Be $true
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

Describe 'OpenCommand: 실행 잠금과 알 수 없는 오류' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'refuses to run while another run holds the lock: exit 2, no window read, no key' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            Enter-KitLock
            try {
                $f = New-OpenFlow
                $r = Invoke-Open @('--room', '테스트방') $f.Provider
                $r.Exit | Should Be 2
                $f.Calls.Count | Should Be 0
            }
            finally { Exit-KitLock }
        }
    }

    It 'an unexpected error exits 3 with the generic message: the raw error text never reaches the screen, and the lock is released' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-OpenFlow
            $f.Boom = $true
            $r = Invoke-Open @('--room', '테스트방') $f.Provider
            $r.Exit | Should Be 3
            $r.Out | Should Not Match 'SECRET-RAW-ERROR'
            $null -eq $script:KitLockMutex | Should Be $true
        }
    }

    It 'writes one log line with a fixed reason code when it stops, with the room name only after the permission check, and none on success' {
        function Get-OpenLog {
            $file = Join-Path (Get-KitPaths).LogsDir 'kakao.log'
            if (-not (Test-Path -LiteralPath $file)) { return @() }
            return @([System.IO.File]::ReadAllLines($file, [System.Text.Encoding]::UTF8))
        }
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            (Invoke-Open @('--room', '테스트방') (New-OpenFlow).Provider).Exit | Should Be 0
            @(Get-OpenLog).Count | Should Be 0

            # 허용되지 않은 방 이름은 기록에 남기지 않는다.
            (Invoke-Open @('--room', '다른방') (New-OpenFlow).Provider).Exit | Should Be 6
            $lines = @(Get-OpenLog)
            $lines.Count | Should Be 1
            $lines[0] | Should Match '\| warn \| open \| - \| stopped exit=6 reason=room\.notAllowed$'
            $lines[0] | Should Not Match '다른방'

            $f = New-OpenFlow
            $f.Boom = $true
            (Invoke-Open @('--room', '테스트방') $f.Provider).Exit | Should Be 3
            $lines = @(Get-OpenLog)
            $lines.Count | Should Be 2
            $lines[1] | Should Match '\| error \| open \| 테스트방 \| stopped exit=error reason=type-[A-Za-z.]+$'
            $lines[1] | Should Not Match 'SECRET-RAW-ERROR'
        }
    }

    It 'never sends a key outside the allowed set: only Esc (main window), search, paste and Enter reach the provider, and the source has no click or banned key' {
        $src = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'OpenCommand.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $src | Should Not Match '(?i)ClickAt|Invoke-RelClick|SendInput|Remove-Item|0x1B|Ctrl\+A|Delete|Backspace'
    }
}

# --json: 표준 출력·표준 오류를 따로 받는다. Write-InfoJson 은 라우터(kakao.ps1)에 있어 점(.)으로 불러온다.
function Invoke-OpenJson([string[]]$Argv, [hashtable]$Provider) {
    . (Join-Path $kitRoot 'src\kakao.ps1')
    $oldOut = [Console]::Out; $oldErr = [Console]::Error
    $out = New-Object IO.StringWriter; $err = New-Object IO.StringWriter
    try { [Console]::SetOut($out); [Console]::SetError($err); $all = @(Invoke-OpenCommand -Argv $Argv -Provider $Provider -Json 6>&1) }
    finally { [Console]::SetOut($oldOut); [Console]::SetError($oldErr) }
    $lines = @($out.ToString().Trim() -split "`r?`n")
    @{ Exit = $all[-1]; Extra = $all.Count - 1; Lines = $lines.Count; Out = $out.ToString(); Err = $err.ToString(); Json = ($lines[0] | ConvertFrom-Json) }
}

Describe 'OpenCommand: --json 결과' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'prints one JSON line with no room name: opened by the kit, checked, close requested; an ordinary room adds the read-mark warning with the name hidden' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-OpenFlow
            $r = Invoke-OpenJson @('--room', '테스트방') $f.Provider
            $r.Exit | Should Be 0
            $r.Extra | Should Be 0
            $r.Lines | Should Be 1
            $r.Err | Should BeNullOrEmpty
            $r.Out | Should Not Match '테스트방'
            ($r.Json.data.PSObject.Properties.Name -join ',') | Should BeExactly 'openedByKit,titleVerified,closeRequested'
            $r.Json.data.openedByKit | Should Be $true
            $r.Json.data.closeRequested | Should Be $true
            @($r.Json.warnings).Count | Should Be 0
            Set-OpenRooms @((New-OpenRoom '테스트방' 'normal' $true))
            $f2 = New-FakeOpenProvider
            $f2.Queue.Enqueue(@($MainWin, (New-OWin 20 '테스트방')))
            $r2 = Invoke-OpenJson @('--room', '테스트방') $f2.Provider
            $r2.Json.data.openedByKit | Should Be $false
            $r2.Json.data.closeRequested | Should Be $false
            $r2.Json.warnings[0] | Should Be (Get-Msg -Key 'open.readMarkWarning' -FormatArgs @('비공개'))
            $r2.Out | Should Not Match '테스트방'
            # 성공한 열기는 기록하지 않는다.
            @(Get-TestLogLines).Count | Should Be 0
        }
    }

    It 'reports a refusal, a wrong title, bad options and an unexpected error as one JSON line with the exit code, without room names or raw text' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-OpenFlow
            $r = Invoke-OpenJson @('--room', '없는비밀방') $f.Provider
            $r.Exit | Should Be 6
            $r.Json.code | Should BeExactly 'permission.denied'
            $r.Out | Should Not Match '없는비밀방'
            (Get-OpenInputCalls $f).Count | Should Be 0
            $g = New-FakeOpenProvider
            foreach ($i in 1..3) { $g.Queue.Enqueue(@($MainWin)) }
            $g.Queue.Enqueue(@($MainWin, (New-OWin 30 '테스트방 ')))
            $r = Invoke-OpenJson @('--room', '테스트방') $g.Provider
            $r.Exit | Should Be 2
            $r.Json.ok | Should Be $false
            $r.Lines | Should Be 1
            $r.Out | Should Not Match '테스트방'
            $r = Invoke-OpenJson @('--room') (New-OpenFlow).Provider
            $r.Exit | Should Be 1
            $r.Json.code | Should BeExactly 'usage.invalid'
            $b = New-OpenFlow
            $b.Boom = $true
            $r = Invoke-OpenJson @('--room', '테스트방') $b.Provider
            $r.Exit | Should Be 3
            $r.Out | Should Not Match 'SECRET-RAW-ERROR'
            $r.Extra | Should Be 0
            # 기록 파일에도 방 이름이 없다: 멈춘 네 번(6·2·1·3) 모두 방 칸이 '-' 다.
            $lines = @(Get-TestLogLines)
            $lines.Count | Should Be 4
            foreach ($line in $lines) { $line | Should Match '\| (warn|error) \| open \| - \| stopped exit=' }
            ($lines -join "`n") | Should Not Match '테스트방|없는비밀방|SECRET-RAW-ERROR'
        }
    }

    It 'a stop before consent (exit 5) or a human-only stop (exit 7) writes no log and leaves the file list as it was, in text mode and with --json' {
        Use-TempHome {
            # 설정은 있지만 동의가 없다. 방 x 는 목록에 없어서, 동의 검사가 뚫려도 창은 건드리지 않는다.
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $before = Get-TestHomeSnapshot
            foreach ($words in 'open --room x', 'open --room x --json', 'open --room x --human --json') {
                (Invoke-TestRouterProcess $words).Exit | Should Be 5
            }
            Get-TestHomeSnapshot | Should BeExactly $before

            function Test-InputRedirected { return $true }
            $f = New-OpenFlow
            (Invoke-Open @('--room', '테스트방', '--human') $f.Provider).Exit | Should Be 7
            $r = Invoke-OpenJson @('--room', '테스트방', '--human') $f.Provider
            $r.Exit | Should Be 7
            $r.Json.code | Should BeExactly 'human.needsKeyboard'
            $f.Calls.Count | Should Be 0
            Get-TestHomeSnapshot | Should BeExactly $before
            Test-Path -LiteralPath (Get-KitPaths).LogsDir | Should Be $false
        }
    }
}

Describe 'OpenCommand: 비대화 모드 (--non-interactive)' {
    # 셸에 KAKAO_NON_INTERACTIVE 가 켜져 있어도 이 묶음은 비운 채 시작하고, 끝나면 원래 값으로 되돌린다.
    BeforeAll { $script:oldNonInteractive = $env:KAKAO_NON_INTERACTIVE; $env:KAKAO_NON_INTERACTIVE = $null }
    AfterAll { $env:KAKAO_NON_INTERACTIVE = $script:oldNonInteractive }
    It 'with --non-interactive a window that is not in front stops at once with exit 8 (focus.required, focusKakao, retry same) and types nothing; the flag does not stay on' {
        Use-TempHome {
            Set-OpenRooms @((New-OpenRoom '테스트방' 'open' $true))
            $f = New-OpenFlow
            $script:quietMs = 0
            $script:quietFg = @{ NowMs = { $script:quietMs }; Sleep = { param($ms) $script:quietMs += $ms }; IsForeground = { param($h) $false }; Say = { param($t) } }
            $f.Provider.Raise = { param($hwnd, $title) $false }
            $f.Provider.WaitForeground = { param($hwnd) [void](Wait-KakaoForeground -Hwnd ([long]$hwnd) -Provider $script:quietFg) }
            $r = Invoke-OpenJson @('--room', '테스트방', '--non-interactive') $f.Provider
            $r.Exit | Should Be 8
            $r.Json.exitCode | Should Be 8
            $r.Json.code | Should BeExactly 'focus.required'
            $r.Json.needsHuman | Should BeExactly 'focusKakao'
            $r.Json.retry | Should BeExactly 'same'
            $r.Json.retryable | Should Be $false
            $r.Json.next | Should BeExactly '카카오톡 창을 한 번 클릭한 뒤 같은 명령을 다시 실행'
            $script:quietMs | Should Be 0
            @(Get-OpenInputCalls $f).Count | Should Be 0
            (Test-KitNonInteractive) | Should Be $false
        }
    }
}
