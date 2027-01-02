# kakao import: 사람이 직접 저장한 대화 파일 가져오기. 카카오톡을 건드리지 않는다: 임시 폴더(KAKAO_KIT_HOME)와 합성 자료만 쓴다.
# 실행 잠금은 함수를 바꿔 넣는다(시험이 실제 입력 잠금을 잡지 않게).
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'Consent', 'Guard', 'Config', 'Log', 'Parse', 'Export', 'Search', 'Status', 'Send', 'InfoCommands', 'ImportCommand', 'Help', 'Uninstall', 'Manifest')
. (Join-Path $here '_Load.ps1')

$script:ImportNow = [datetime]'2026-10-27T12:00:00'

function New-ImportRoom([string]$Name, [bool]$AiRead = $false, [bool]$CanRead = $true) {
    [pscustomobject]@{ name = $Name; type = 'open'; verified = $true; canRead = $CanRead; canSend = $true; selfOnly = $true; aiRead = $AiRead; aiSend = $false }
}
function Set-ImportRooms([object[]]$Rooms) { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-10-01T09:00:00'; lastRoom = $null; rooms = @($Rooms) }) }

# 데이터 폴더 밖(그 부모 폴더)의 원본 자리.
function Get-SourcePath([string]$Name = 'chat.txt') { return [System.IO.Path]::Combine((Split-Path -Parent $env:KAKAO_KIT_HOME), $Name) }
function Get-ExportText([string]$Room = '테스트방', [string]$SavedAt = '2026-10-27 04:10:00', [string]$Body = '가져온 낱말') {
    return (@("$Room 님과 카카오톡 대화", "저장한 날짜 : $SavedAt", '', '--------------- 2026년 10월 21일 수요일 ---------------', "[나] [오전 1:00] $Body", "[벗] [오전 1:01] 둘째 $Body") -join "`r`n") + "`r`n"
}
function New-SourceFile([string]$Text, [string]$Name = 'chat.txt') {
    $p = Get-SourcePath $Name
    [System.IO.File]::WriteAllText($p, $Text, (New-Object System.Text.UTF8Encoding($true)))
    return $p
}
function Run-Import([string[]]$Argv, [string]$Answer = '가져오기') {
    $provider = @{ ReadAnswer = { $Answer }.GetNewClosure() }
    $all = @(Invoke-ImportCommand -Argv $Argv -Now $script:ImportNow -Provider $provider 6>&1)
    $codes = @($all | Where-Object { $_ -is [int] })
    @{ Exit = $codes[$codes.Count - 1]; Out = (@($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ }) -join "`n") }
}
function Run-Capture([scriptblock]$Body) {
    $all = @(& $Body 6>&1)
    $codes = @($all | Where-Object { $_ -is [int] })
    @{ Exit = $codes[$codes.Count - 1]; Out = (@($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ }) -join "`n") }
}
function Get-Imported([string]$Room = '테스트방') { return [System.IO.Path]::Combine((Get-ExportRoomDir -Room $Room), 'imported.txt') }
function Get-Latest([string]$Room = '테스트방') { return [System.IO.Path]::Combine((Get-ExportRoomDir -Room $Room), 'latest.txt') }
function Store-Auto([string]$SavedAt, [string]$Room = '테스트방') {
    $p = New-SourceFile (Get-ExportText -Room $Room -SavedAt $SavedAt -Body '자동 낱말') 'auto-src.txt'
    Update-ExportStore -Room $Room -SourcePath $p -Now ([datetime]$SavedAt) | Out-Null
}
function Get-Hash([string]$Path) { return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
# 거절 한 건: 종료 코드와 문구, 그리고 가져온 파일·임시 파일이 생기지 않았는지.
function Assert-Refused($Result, [int]$Exit, [string]$Key, [object[]]$FormatArgs = @()) {
    $Result.Exit | Should Be $Exit
    $Result.Out.Contains((Get-Msg -Key $Key -FormatArgs $FormatArgs)) | Should Be $true
    (Test-Path -LiteralPath (Get-Imported)) | Should Be $false
}

Describe 'import: 사람만, 허용한 방만' {
    It '인자 모양이 틀리면 사용법 오류(1)' {
        foreach ($argv in @(@(), @('테스트방'), @('--file', 'a.txt'), @('테스트방', '둘째방', '--file', 'a.txt'), @('테스트방', '--room', '테스트방', '--file', 'a.txt'),
                @('테스트방', '--file', 'a.txt', '--file', 'b.txt'), @('테스트방', '--file'), @('테스트방', '--file', 'a.txt', '--force'), @('테스트방', '--file', 'a.txt', '--json'))) {
            $e = Get-ThrownError { ConvertFrom-ImportArgv -Argv $argv }
            $e.ExitCode | Should Be 1
        }
        (ConvertFrom-ImportArgv -Argv @('--room', '테스트방', '--file', 'a.txt', '--human')).Human | Should Be $true
    }

    It '--human 이 없거나 키보드 입력이 아니면 7 이고 아무것도 만들지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            $src = New-SourceFile (Get-ExportText)
            function Enter-KitLock { throw 'lock' }
            function Test-InputRedirected { return $false }
            $r = Run-Import @('테스트방', '--file', $src)
            Assert-Refused $r 7 'error.humanOnly'
            $r.Out | Should Match 'kakao(\.cmd)? import <방 이름> --file <파일> --human'
            function Test-InputRedirected { return $true }
            Assert-Refused (Run-Import @('테스트방', '--file', $src, '--human')) 7 'error.humanNeedsConsole'
            (Test-Path -LiteralPath (Get-KitPaths).ExportsDir) | Should Be $false
        }
    }

    It '허용하지 않은 방·읽기를 끈 방은 6 이고 원본을 보기 전에 멈춘다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '꺼진방' $true $false))
            function Test-InputRedirected { return $false }
            foreach ($room in '테스트방', '꺼진방') {
                $r = Run-Import @($room, '--file', (Get-SourcePath 'none.txt'), '--human')
                $r.Exit | Should Be 6
                $r.Out.Contains((Get-Msg -Key 'export.notAllowed' -FormatArgs @($room))) | Should Be $true
            }
            (Test-Path -LiteralPath (Get-KitPaths).ExportsDir) | Should Be $false
        }
    }

    It '--json 은 사람 전용 목록에 있고 동의가 필요한 명령이다' {
        Get-HumanOnlyNext -Argv @('import', '테스트방', '--file', 'a.txt', '--json') | Should Be 'kakao import <방 이름> --file <파일> --human'
        Test-ConsentRequiredFor -Argv @('import', '테스트방') | Should Be $true
    }

    It '라우터: --json 7, 틀린 모양 1, 동의 전 5, 입력이 막힌 실행 7' {
        Use-TempHome {
            $r = Invoke-TestRouterProcess 'import 테스트방 --file x.txt --json'
            $r.Exit | Should Be 7
            ($r.Out | ConvertFrom-Json).code | Should Be 'human.required'
            (Invoke-TestRouterProcess 'import 테스트방 --human').Exit | Should Be 1
            (Invoke-TestRouterProcess 'import 테스트방 --file x.txt --human').Exit | Should Be 5
            Set-TestConsent
            (Invoke-TestRouterProcess 'import 테스트방 --file x.txt --human').Exit | Should Be 7
        }
    }
}

Describe 'import: 원본 경로' {
    It '네트워크·장치·파일 스트림·드라이브 상대 경로는 받지 않는다' {
        foreach ($bad in '', ' ', '\\server\share\a.txt', '//server/share/a.txt', '\\?\C:\a.txt', '\\.\pipe\a', 'C:a.txt', '\a.txt', '/a.txt', 'C:\a.txt:stream', 'a.txt:stream', 'NUL', 'HKLM:\a', 'C:\a<b>.txt') {
            Resolve-ImportSourcePath -Path $bad -BaseDir 'C:\base' | Should BeNullOrEmpty
        }
        Resolve-ImportSourcePath -Path 'Z:\a.txt' -DriveType { [System.IO.DriveType]::Network } | Should BeNullOrEmpty
    }

    It '상대 경로는 지금 폴더 기준의 전체 경로가 된다' {
        Resolve-ImportSourcePath -Path 'sub\..\a.txt' -BaseDir 'C:\base' | Should Be 'C:\base\a.txt'
        Resolve-ImportSourcePath -Path 'C:/base/a.txt' -BaseDir 'C:\other' | Should Be 'C:\base\a.txt'
    }

    It '링크(정션)를 거치는 경로·폴더·키트 데이터 폴더 안·없는 파일·다른 프로그램이 잠근 파일' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { throw 'lock' }
            $root = Split-Path -Parent $env:KAKAO_KIT_HOME
            $real = [System.IO.Path]::Combine($root, 'real')
            [void][System.IO.Directory]::CreateDirectory($real)
            [System.IO.File]::WriteAllText([System.IO.Path]::Combine($real, 'chat.txt'), (Get-ExportText))
            $junction = [System.IO.Path]::Combine($root, 'jump')
            New-Item -ItemType Junction -Path $junction -Target $real | Out-Null
            try {
                Assert-Refused (Run-Import @('테스트방', '--file', [System.IO.Path]::Combine($junction, 'chat.txt'), '--human')) 3 'import.pathInvalid'
            }
            finally { [System.IO.Directory]::Delete($junction) }   # 링크만 지운다(대상은 그대로)
            Assert-Refused (Run-Import @('테스트방', '--file', $real, '--human')) 3 'import.pathInvalid'
            Assert-Refused (Run-Import @('테스트방', '--file', (Get-KitPaths).ConfigFile, '--human')) 3 'import.pathInvalid'
            Assert-Refused (Run-Import @('테스트방', '--file', (Get-SourcePath 'none.txt'), '--human')) 3 'import.fileNotFound'
            Assert-Refused (Run-Import @('테스트방', '--file', (Get-SourcePath 'nodir\none.txt'), '--human')) 3 'import.fileNotFound'
            $locked = New-SourceFile (Get-ExportText)
            $hold = [System.IO.File]::Open($locked, 'Open', 'Read', 'None')
            try { Assert-Refused (Run-Import @('테스트방', '--file', $locked, '--human')) 3 'import.fileUnreadable' }
            finally { $hold.Dispose() }
        }
    }

    It '크기 상한은 20MB 이고, 상한까지는 읽고 1바이트 넘으면 멈춘다' {
        $script:ImportMaxBytes | Should Be 20971520
        Use-TempHome {
            $p = Get-SourcePath 'size.bin'
            [System.IO.File]::WriteAllBytes($p, (New-Object 'byte[]' 100))
            (Read-ImportBytes -Path $p -MaxBytes 100).Length | Should Be 100
            $e = Get-ThrownError { Read-ImportBytes -Path $p -MaxBytes 99 }
            $e.Data['kitReason'] | Should Be 'import.tooLarge'
        }
    }
}

Describe 'import: 파일 모양' {
    function Get-Reason([byte[]]$Bytes) {
        $e = Get-ThrownError { $null = ConvertFrom-ImportBytes -Bytes $Bytes -Now $script:ImportNow }
        if ($null -eq $e) { return 'ok' }
        return [string]$e.Data['kitReason']
    }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $head = "테스트방 님과 카카오톡 대화`n저장한 날짜 : 2026-10-27 04:10:00`n`n"
    $day = "--------------- 2026년 10월 21일 수요일 ---------------`n"

    It '바른 파일: BOM 있음·없음, LF·CRLF' {
        $text = $head + $day + "[나] [오전 1:00] 하나`n"
        Get-Reason $utf8.GetBytes($text) | Should Be 'ok'
        Get-Reason $utf8.GetBytes([string][char]0xFEFF + ($text -replace "`n", "`r`n")) | Should Be 'ok'
    }

    It '다른 모양은 거절한다' {
        $ok = $head + $day + "[나] [오전 1:00] 하나`n"
        foreach ($text in '', 'x', "아무 글`n둘째 줄`n",
            "테스트방 님과 카카오톡 대화`n`n$day[나] [오전 1:00] 하나`n",
            "테스트방 님과 카카오톡 대화`n`n저장한 날짜 : 2026-10-27 04:10:00`n$day[나] [오전 1:00] 하나`n",
            "테스트방 님과 카카오톡 대화`n저장한 날짜 : 2026-13-40 04:10:00`n$day[나] [오전 1:00] 하나`n",
            ($head + "[나] [오전 1:00] 날짜 줄 없음`n"),
            ($head + "설명 한 줄`n" + $day + "[나] [오전 1:00] 하나`n"),
            ($head + "--------------- 2026년 2월 30일 월요일 ---------------`n[나] [오전 1:00] 하나`n"),
            ($ok + [char]0)) {
            Get-Reason $utf8.GetBytes($text) | Should Be 'import.notExport'
        }
        Get-Reason ([System.Text.Encoding]::Unicode.GetPreamble() + [System.Text.Encoding]::Unicode.GetBytes($ok)) | Should Be 'import.notExport'
        Get-Reason ($utf8.GetBytes($ok) + [byte[]](0xC3, 0x28)) | Should Be 'import.notExport'
    }

    It '첫 메시지 앞의 모르는 본문·잘못된 날짜 경계·잘못된 메시지 머리글은 거절한다' {
        foreach ($text in ($head + $day + "앞에 있던 글`n[나] [오전 1:00] 하나`n"),
            ($head + $day + "--------------- 2026년 2월 30일 월요일 ---------------`n[나] [오전 1:00] 하나`n"),
            ($head + $day + "[나] [오전 13:00] 앞 글`n[나] [오전 1:00] 하나`n"),
            ($head + $day + "앞에 있던 글`n$day[나] [오전 1:00] 하나`n")) {
            Get-Reason $utf8.GetBytes($text) | Should Be 'import.notExport'
        }
    }

    It '첫 메시지 앞의 들어옴·나감·초대 알림은 받는다' {
        $text = $head + $day + "벗님이 들어왔습니다.`n벗님이 나갔습니다.`n`n벗님이 새벗님과 끝벗님을 초대했습니다.`n$day[나] [오전 1:00] 하나`n"
        Get-Reason $utf8.GetBytes($text) | Should Be 'ok'
    }

    It '메시지가 없는 저장본은 따로 알린다' {
        foreach ($text in $head, "테스트방 님과 카카오톡 대화`n저장한 날짜 : 2026-10-27 04:10:00", ($head + $day), ($head + $day + "벗님이 들어왔습니다.`n")) {
            Get-Reason $utf8.GetBytes($text) | Should Be 'import.empty'
        }
    }

    It '저장 시각이 지금보다 10분 넘게 뒤면 거절한다' {
        $rest = "`n`n$day[나] [오전 1:00] 하나`n"
        Get-Reason $utf8.GetBytes("테스트방 님과 카카오톡 대화`n저장한 날짜 : 2026-10-27 12:10:00" + $rest) | Should Be 'ok'
        Get-Reason $utf8.GetBytes("테스트방 님과 카카오톡 대화`n저장한 날짜 : 2026-10-27 12:10:01" + $rest) | Should Be 'import.futureDate'
    }
}

Describe 'import: 확인과 보관' {
    It '확인하면 같은 바이트를 imported.txt 로 보관하고 원본·자동 저장본은 그대로다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            $script:locks = 0
            function Enter-KitLock { $script:locks++ }
            Store-Auto '2026-10-26 04:10:00'
            $latestHash = Get-Hash (Get-Latest)
            $src = New-SourceFile (Get-ExportText -Body '비밀본문')
            $srcHash = Get-Hash $src
            $r = Run-Import @('테스트방', '--file', $src, '--human')
            $r.Exit | Should Be 0
            $script:locks | Should Be 1
            Get-Hash (Get-Imported) | Should Be $srcHash
            Get-Hash $src | Should Be $srcHash
            Get-Hash (Get-Latest) | Should Be $latestHash
            $dir = Get-ExportRoomDir -Room '테스트방'
            @(Get-ChildItem -LiteralPath $dir -Filter '*.tmp').Count | Should Be 0
            ((Read-KitManifest -Path (Get-KitPaths).ManifestFile).Items -ccontains ('export:' + $dir.Substring($dir.Length - 12))) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.summary.useImported')) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.summary.aiOff')) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.done' -FormatArgs @(2))) | Should Be $true
            $r.Out | Should Not Match '비밀본문'
            $log = @(Get-TestLogLines) -join "`n"
            $log | Should Match 'import'
            $log | Should Not Match '테스트방|비밀본문|chat\.txt'
        }
    }

    It '확인 낱말이 다르면 1 이고 아무것도 바꾸지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { throw 'lock' }
            $src = New-SourceFile (Get-ExportText)
            foreach ($answer in @('', 'y', '가져오', '가져오기!') + @(Get-HiddenCharAnswers '가져오기')) {
                Assert-Refused (Run-Import @('테스트방', '--file', $src, '--human') $answer) 1 'import.cancelled'
            }
            (Test-Path -LiteralPath (Get-KitPaths).ExportsDir) | Should Be $false
        }
    }

    It '파일의 방 이름이 다르면 보관하지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { throw 'lock' }
            foreach ($other in '다른방', '테스트방 2') {
                $src = New-SourceFile (Get-ExportText -Room $other)
                Assert-Refused (Run-Import @('테스트방', '--file', $src, '--human')) 3 'import.roomMismatch' @('테스트방')
            }
        }
    }

    It '답을 기다리는 동안 허용이 빠지면 보관하지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { throw 'lock' }
            $src = New-SourceFile (Get-ExportText)
            $provider = @{ ReadAnswer = { Set-ImportRooms @((New-ImportRoom '테스트방' $false $false)); '가져오기' } }
            $all = @(Invoke-ImportCommand -Argv @('테스트방', '--file', $src, '--human') -Now $script:ImportNow -Provider $provider 6>&1)
            @($all | Where-Object { $_ -is [int] })[-1] | Should Be 6
            (Test-Path -LiteralPath (Get-Imported)) | Should Be $false
        }
    }

    It '같은 파일은 다시 묻지 않고, 더 새 파일은 알린 뒤 바꾼다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방' $true))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            $first = New-SourceFile (Get-ExportText -SavedAt '2026-10-25 01:00:00') 'one.txt'
            (Run-Import @('테스트방', '--file', $first, '--human')).Exit | Should Be 0
            $same = Run-Import @('테스트방', '--file', $first, '--human') '아니오'
            $same.Exit | Should Be 0
            $same.Out | Should Be (Get-Msg -Key 'import.same')
            $newer = New-SourceFile (Get-ExportText -SavedAt '2026-10-26 01:00:00') 'two.txt'
            $r = Run-Import @('테스트방', '--file', $newer, '--human')
            $r.Exit | Should Be 0
            $r.Out.Contains((Get-Msg -Key 'import.summary.replace' -FormatArgs @('2026-10-25 01:00', 2))) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.summary.aiOn')) | Should Be $true
            Get-Hash (Get-Imported) | Should Be (Get-Hash $newer)
        }
    }

    It '지우기 기록에 적지 못하면 대화를 남기지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            if (Test-Path -LiteralPath (Get-KitPaths).ManifestFile) { Remove-Item -LiteralPath (Get-KitPaths).ManifestFile -Force }
            [void][System.IO.Directory]::CreateDirectory((Get-KitPaths).ManifestFile)
            $src = New-SourceFile (Get-ExportText)
            Assert-Refused (Run-Import @('테스트방', '--file', $src, '--human')) 3 'import.storeFailed'
            $dir = Get-ExportRoomDir -Room '테스트방'
            @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue).Count | Should Be 0
        }
    }

    It '다른 키트 작업이 실행 중이면 2 이고 보관하지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { throw (New-GuardError -Key 'guard.locked') }
            $src = New-SourceFile (Get-ExportText)
            Assert-Refused (Run-Import @('테스트방', '--file', $src, '--human')) 2 'guard.locked'
        }
    }
}

Describe 'import: read·search 가 읽는 저장본과 출처' {
    function Set-Imported([string]$SavedAt, [string]$Room = '테스트방') {
        $dir = Get-ExportRoomDir -Room $Room
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Get-Imported $Room), (Get-ExportText -Room $Room -SavedAt $SavedAt))
    }
    function Get-Source { return (Get-KakaoRoomSource -Dir (Get-ExportRoomDir -Room '테스트방')).Source }

    It '파일에 적힌 저장 시각이 나중인 쪽. 같으면 자동 저장본' {
        Use-TempHome {
            (Get-KakaoRoomSource -Dir (Get-ExportRoomDir -Room '테스트방')) | Should BeNullOrEmpty
            Set-Imported '2026-10-26 04:10:00'
            Get-Source | Should Be 'imported'
            Store-Auto '2026-10-26 04:10:00'
            Get-Source | Should Be 'auto'
            Set-Imported '2026-10-26 04:10:01'
            Get-Source | Should Be 'imported'
            Store-Auto '2026-10-26 04:10:02'
            Get-Source | Should Be 'auto'
        }
    }

    It '어느 한쪽이라도 저장 시각을 모르면 자동 저장본. 파일이 쓰인 시각으로 짐작하지 않는다' {
        Use-TempHome {
            Set-Imported '2026-10-26 04:10:00'
            [System.IO.File]::WriteAllText((Get-Latest), "테스트방 님과 카카오톡 대화`r`n")
            [System.IO.File]::SetLastWriteTime((Get-Latest), [datetime]'2026-10-26T05:00:00')
            Get-Source | Should Be 'auto'
            [System.IO.File]::SetLastWriteTime((Get-Latest), [datetime]'2026-10-26T03:00:00')
            Get-Source | Should Be 'auto'
            Store-Auto '2026-10-26 03:00:00'
            Get-Source | Should Be 'imported'
            [System.IO.File]::WriteAllText((Get-Imported), "테스트방 님과 카카오톡 대화`r`n")
            Get-Source | Should Be 'auto'
        }
    }

    It 'read·search: JSON 에 source 가 더해지고 화면에 출처 줄이 나온다. 개수·오래됨은 고른 파일 기준' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방' $true))
            function Test-InputRedirected { return $false }
            Store-Auto '2026-10-20 04:10:00'
            Set-Imported '2026-10-27 04:10:00'
            function Write-InfoJson { param($Code, $Data, $Warnings) $script:json = $Data; return $Code }
            (Run-Capture { Invoke-ReadCommand -Argv @('테스트방', '--last', '1') -Json -Now $script:ImportNow }).Exit | Should Be 0
            $script:json.source | Should Be 'imported'
            $script:json.savedAt | Should Be '2026-10-27T04:10:00'
            $script:json.storedCount | Should Be 2
            $script:json.truncated | Should Be $true
            $script:json.stale | Should Be $false
            (Run-Capture { Invoke-SearchCommand -Argv @('가져온') -Json -Now $script:ImportNow }).Exit | Should Be 0
            @($script:json.messages)[0].source | Should Be 'imported'
            @($script:json.snapshots)[0].source | Should Be 'imported'
            $r = Run-Capture { Invoke-ReadCommand -Argv @('테스트방', '--human') -Now $script:ImportNow }
            $r.Out.Contains((Get-Msg -Key 'snapshot.source.imported')) | Should Be $true
            Store-Auto '2026-10-27 05:00:00'
            $r = Run-Capture { Invoke-SearchCommand -Argv @('낱말', '--human') -Now $script:ImportNow }
            $r.Out.Contains((Get-Msg -Key 'snapshot.source.auto')) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'snapshot.source.imported')) | Should Be $false
        }
    }

    It '가져온 저장본에도 보낸 사람·기간 조건과 방별 AI 읽기 허용이 그대로 걸린다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방' $true), (New-ImportRoom '숨은방'))
            Set-Imported '2026-10-27 04:10:00'
            Set-Imported '2026-10-27 04:10:00' '숨은방'
            function Write-InfoJson { param($Code, $Data, $Warnings) $script:json = $Data; return $Code }
            (Run-Capture { Invoke-SearchCommand -Argv @('가져온') -Json -Now $script:ImportNow }).Exit | Should Be 0
            $all = @($script:json.messages)
            $all.Count | Should Be 2
            @($all | Where-Object { $_.room -cne '테스트방' }).Count | Should Be 0
            $who = [string]$all[0].sender
            $at = [datetime]$all[0].timestamp
            $now = $at.AddHours(2)
            (Run-Capture { Invoke-SearchCommand -Argv @('가져온', '--sender', $who, '--since', '3h') -Json -Now $now }).Exit | Should Be 0
            @($script:json.messages).Count | Should Be 1
            @($script:json.messages)[0].sender | Should Be $who
            @($script:json.messages)[0].source | Should Be 'imported'
            @($script:json.snapshots).Count | Should Be 1
            foreach ($miss in @(@('--sender', ($who + '아닌')), @('--since', '1h'))) {
                (Run-Capture { Invoke-SearchCommand -Argv (@('가져온') + $miss) -Json -Now $now }).Exit | Should Be 0
                @($script:json.messages).Count | Should Be 0
                $script:json.total | Should Be 0
            }
            (Run-Capture { Invoke-SearchCommand -Argv @('가져온', '--room', '숨은방', '--sender', $who, '--since', '3h') -Now $now }).Exit | Should Be 6
        }
    }

    It '가져왔어도 AI 읽기 허용이 꺼진 방은 AI 가 읽지 못한다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            Set-Imported '2026-10-27 04:10:00'
            (Run-Capture { Invoke-ReadCommand -Argv @('테스트방') }).Exit | Should Be 6
            (Run-Capture { Invoke-SearchCommand -Argv @('가져온', '--room', '테스트방') }).Exit | Should Be 6
        }
    }

    It '제거 목록은 imported.txt 를 알고 임시 파일은 남긴다' {
        'exports\테스트방-0123456789ab\imported.txt' -cmatch $script:KitUninstallExportRule | Should Be $true
        'exports\테스트방-0123456789ab\imported.txt.0123.tmp' -cmatch $script:KitUninstallExportRule | Should Be $false
    }
}

Describe 'import: 재검토에서 지적된 것' {
    function New-Imported([string]$Text) {
        $dir = Get-ExportRoomDir -Room '테스트방'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Get-Imported), $Text)
    }

    It '가져오기 기록에는 성공·취소·실패 모두 방 이름·파일 경로·본문이 없다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '비밀방이름'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            $one = New-SourceFile (Get-ExportText -Room '비밀방이름' -Body '비밀본문') 'secret-one.txt'
            $two = New-SourceFile (Get-ExportText -Room '비밀방이름' -Body '비밀본문둘') 'secret-two.txt'
            (Run-Import @('비밀방이름', '--file', $one, '--human')).Exit | Should Be 0
            (Run-Import @('비밀방이름', '--file', $two, '--human') '아니오').Exit | Should Be 1
            (Run-Import @('비밀방이름', '--file', (Get-SourcePath 'secret-none.txt'), '--human')).Exit | Should Be 3
            $lines = @(Get-TestLogLines)
            @($lines | Where-Object { $_ -match '\| import \|' }).Count | Should Be 3
            ($lines -join "`n") | Should Not Match '비밀방이름|비밀본문|secret'
        }
    }

    function Run-Changed([string]$OtherSavedAt) {
        $script:otherText = Get-ExportText -SavedAt $OtherSavedAt -Body '먼저온것'
        $script:asked = 0
        $provider = @{ ReadAnswer = {
                $script:asked++
                if ($script:asked -eq 1) { New-Imported $script:otherText; return '가져오기' }
                return '아니오'
            } }
        $mine = New-SourceFile (Get-ExportText -SavedAt '2026-10-26 01:00:00' -Body '나중승인') 'mine.txt'
        $all = @(Invoke-ImportCommand -Argv @('테스트방', '--file', $mine, '--human') -Now $script:ImportNow -Provider $provider 6>&1)
        @{ Exit = @($all | Where-Object { $_ -is [int] })[-1]; Out = (@($all | Where-Object { $_ -isnot [int] }) | ForEach-Object { [string]$_ }) -join "`n" }
    }

    It '확인하는 사이에 가져온 파일이 바뀌면 덮지 않고 새 상태를 보여 주며 다시 확인받는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            $r = Run-Changed '2026-10-25 01:00:00'
            $r.Exit | Should Be 1
            $script:asked | Should Be 2
            [System.IO.File]::ReadAllText((Get-Imported)) | Should Be $script:otherText
            $r.Out.Contains((Get-Msg -Key 'import.changed')) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.summary.replace' -FormatArgs @('2026-10-25 01:00', 2))) | Should Be $true
        }
    }

    It '확인하는 사이에 더 새 파일이 들어왔으면 다시 묻지 않고 거절한다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            $r = Run-Changed '2026-10-27 03:00:00'
            $r.Exit | Should Be 3
            $script:asked | Should Be 1
            [System.IO.File]::ReadAllText((Get-Imported)) | Should Be $script:otherText
            $r.Out.Contains((Get-Msg -Key 'import.changed')) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.olderRefused' -FormatArgs @('2026-10-27 03:00', '2026-10-26 01:00'))) | Should Be $true
        }
    }

    It '더 먼저 저장한 파일은 묻지 않고 거절하고, 저장 시각이 같거나 나중이면 확인 뒤 바꾼다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            New-Imported (Get-ExportText -SavedAt '2026-10-26 01:00:00')
            $kept = Get-Hash (Get-Imported)
            $older = New-SourceFile (Get-ExportText -SavedAt '2026-10-26 00:59:59') 'older.txt'
            $r = Run-Import @('테스트방', '--file', $older, '--human')
            $r.Exit | Should Be 3
            $r.Out.Contains((Get-Msg -Key 'import.olderRefused' -FormatArgs @('2026-10-26 01:00', '2026-10-26 00:59'))) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.confirm')) | Should Be $false
            Get-Hash (Get-Imported) | Should Be $kept
            foreach ($at in '2026-10-26 01:00:00', '2026-10-27 01:00:00') {
                $next = New-SourceFile (Get-ExportText -SavedAt $at -Body "바뀐 $at") 'next.txt'
                (Run-Import @('테스트방', '--file', $next, '--human')).Exit | Should Be 0
                Get-Hash (Get-Imported) | Should Be (Get-Hash $next)
            }
        }
    }

    It '저장 시각을 비교할 수 없는 기존 가져온 파일(상한 초과·다른 모양·시각 없음·읽기 실패)은 덮지 않고 거절한다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { throw 'lock' }
            $new = New-SourceFile (Get-ExportText)
            function Assert-Kept([string]$Hold) {
                $kept = Get-Hash (Get-Imported)
                $lock = $null
                if ($Hold) { $lock = [System.IO.File]::Open((Get-Imported), 'Open', 'Read', 'None') }
                try { $r = Run-Import @('테스트방', '--file', $new, '--human') }
                finally { if ($null -ne $lock) { $lock.Dispose() } }
                $r.Exit | Should Be 3
                $r.Out.Contains((Get-Msg -Key 'import.existingUnknown')) | Should Be $true
                $r.Out.Contains((Get-Msg -Key 'import.confirm')) | Should Be $false
                Get-Hash (Get-Imported) | Should Be $kept
            }
            $max = $script:ImportMaxBytes
            $script:ImportMaxBytes = 1000
            try {
                foreach ($old in (Get-ExportText -Body ('긴' * 1000)), '카카오톡 모양이 아닌 글', "테스트방 님과 카카오톡 대화`r`n") {
                    New-Imported $old
                    Assert-Kept ''
                }
                New-Imported (Get-ExportText -SavedAt '2026-10-26 01:00:00')
                Assert-Kept 'locked'
            }
            finally { $script:ImportMaxBytes = $max }
        }
    }

    It '기존 가져온 파일에도 새 파일과 같은 형식 검사를 해, 머리글만 남았거나 모르는 본문이 있으면 덮지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            $head = "테스트방 님과 카카오톡 대화`r`n저장한 날짜 : 2026-10-25 01:00:00`r`n`r`n"
            $day = "--------------- 2026년 10월 21일 수요일 ---------------`r`n"
            $talk = "[나] [오전 1:00] 보관한 글`r`n"
            $new = New-SourceFile (Get-ExportText)
            $broken = @(
                $head,
                ($head + $day),
                ($head + '알 수 없는 본문' + "`r`n" + $day + $talk),
                ($head + $day + '알 수 없는 본문' + "`r`n" + $talk),
                ($head + $talk),
                ($head + $day + $talk + [char]0))
            foreach ($old in $broken) {
                New-Imported $old
                $kept = Get-Hash (Get-Imported)
                $r = Run-Import @('테스트방', '--file', $new, '--human')
                $r.Exit | Should Be 3
                $r.Out.Contains((Get-Msg -Key 'import.existingUnknown')) | Should Be $true
                $r.Out.Contains((Get-Msg -Key 'import.confirm')) | Should Be $false
                Get-Hash (Get-Imported) | Should Be $kept
            }
            # 뒤쪽에 깨진 글자(UTF-8 아님)가 있는 기존본.
            New-Imported ($head + $day + $talk)
            $bytes = [byte[]]([System.IO.File]::ReadAllBytes((Get-Imported)) + [byte[]](0xFF, 0x0D, 0x0A))
            [System.IO.File]::WriteAllBytes((Get-Imported), $bytes)
            $kept = Get-Hash (Get-Imported)
            (Run-Import @('테스트방', '--file', $new, '--human')).Exit | Should Be 3
            Get-Hash (Get-Imported) | Should Be $kept
            # 새 파일로 받아 주는 모양(BOM, 첫 메시지 앞 알림 줄)은 기존본으로도 비교해 바꾼다.
            [System.IO.File]::WriteAllText((Get-Imported), ($head + $day + "벗님이 들어왔습니다.`r`n" + $talk), (New-Object System.Text.UTF8Encoding($true)))
            $r = Run-Import @('테스트방', '--file', $new, '--human')
            $r.Exit | Should Be 0
            $r.Out.Contains((Get-Msg -Key 'import.summary.replace' -FormatArgs @('2026-10-25 01:00', 1))) | Should Be $true
            Get-Hash (Get-Imported) | Should Be (Get-Hash $new)
        }
    }

    It '남의 파일은 verify 폴더와 방 폴더 어디에 있든 그대로 두고, 제거 대상으로 세지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            $dir = Get-ExportRoomDir -Room '테스트방'
            $verify = [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify')
            [void][System.IO.Directory]::CreateDirectory($dir)
            [void][System.IO.Directory]::CreateDirectory($verify)
            $others = @(
                [System.IO.Path]::Combine($verify, 'v0123456789ab.txt'),
                [System.IO.Path]::Combine($verify, 'memo.txt'),
                [System.IO.Path]::Combine($dir, 'imported.txt.' + ('a' * 12) + '.tmp'))
            foreach ($p in $others) { [System.IO.File]::WriteAllText($p, '남의 글') }
            (Run-Import @('테스트방', '--file', (New-SourceFile (Get-ExportText)), '--human')).Exit | Should Be 0
            foreach ($p in $others) { [System.IO.File]::ReadAllText($p) | Should Be '남의 글' }
            @(Get-ChildItem -LiteralPath $verify -File).Count | Should Be 2
            @(Get-ChildItem -LiteralPath $dir -File).Count | Should Be 2
            ((Read-KitManifest -Path (Get-KitPaths).ManifestFile).Items -ccontains 'verify') | Should Be $false
            $inventory = Get-KitUninstallInventory
            $targets = (@($inventory.Targets) + @($inventory.ExportTargets)) -join '|'
            $targets | Should Match 'imported\.txt'
            $targets | Should Not Match 'verify|\.tmp'
        }
    }

    It '보관에 실패하면 이번에 만든 임시 파일 하나만 지우고, verify 폴더는 만들지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            New-Imported (Get-ExportText -SavedAt '2026-10-26 01:00:00')
            $dir = Get-ExportRoomDir -Room '테스트방'
            $old = [System.IO.Path]::Combine($dir, 'imported.txt.' + ('b' * 12) + '.tmp')
            [System.IO.File]::WriteAllText($old, '전에 남은 것')
            $kept = Get-Hash (Get-Imported)
            # 읽기는 되지만 바꿔 넣기는 안 되게 잡는다.
            $lock = [System.IO.File]::Open((Get-Imported), 'Open', 'Read', 'Read')
            try { $r = Run-Import @('테스트방', '--file', (New-SourceFile (Get-ExportText)), '--human') }
            finally { $lock.Dispose() }
            $r.Exit | Should Be 3
            $r.Out.Contains((Get-Msg -Key 'import.storeFailed')) | Should Be $true
            Get-Hash (Get-Imported) | Should Be $kept
            (@(Get-ChildItem -LiteralPath $dir -File | ForEach-Object { $_.Name } | Sort-Object) -join ',') | Should Be ('imported.txt,' + (Split-Path -Leaf $old))
            (Test-Path -LiteralPath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify'))) | Should Be $false
        }
    }

    It '가져오기의 임시 파일도 내보내기와 같은 새 이름 규칙을 쓰고, 그 이름이 이미 있으면 덮지 않는다' {
        Use-TempHome {
            function Enter-KitLock { }
            $dir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($dir)
            $taken = [System.IO.Path]::Combine($dir, 'kitexport-' + ('c' * 32) + '.tmp')
            [System.IO.File]::WriteAllText($taken, '남의 글')
            function New-KitExportTempPath { param([string]$Dir) return [System.IO.Path]::Combine($Dir, 'kitexport-' + ('c' * 32) + '.tmp') }
            $e = Get-ThrownError { $null = Save-ImportedExport -Dir $dir -Bytes ([byte[]](1, 2, 3)) -ExpectedId '' }
            $e.Data['kitReason'] | Should Be 'import.storeFailed'
            [System.IO.File]::ReadAllText($taken) | Should Be '남의 글'
            @(Get-ChildItem -LiteralPath $dir -File).Count | Should Be 1
        }
    }

    It '자동 저장본의 저장 시각을 모르면 더 새것이라고 말하지 않는다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { throw 'lock' }
            [void][System.IO.Directory]::CreateDirectory((Get-ExportRoomDir -Room '테스트방'))
            $src = New-SourceFile (Get-ExportText -SavedAt '2026-10-26 01:00:00')
            [System.IO.File]::WriteAllText((Get-Latest), "테스트방 님과 카카오톡 대화`r`n")
            $r = Run-Import @('테스트방', '--file', $src, '--human') '아니오'
            $r.Out.Contains((Get-Msg -Key 'import.summary.useAutoUnknown')) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.summary.useAuto')) | Should Be $false
            [System.IO.File]::WriteAllText((Get-Latest), (Get-ExportText -SavedAt '2026-10-26 02:00:00'))
            $r = Run-Import @('테스트방', '--file', $src, '--human') '아니오'
            $r.Out.Contains((Get-Msg -Key 'import.summary.useAuto')) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.summary.useAutoUnknown')) | Should Be $false
        }
    }

    It '저장 폴더 길에 링크가 있으면 링크 너머에 아무것도 만들지 않는다' {
        Use-TempHome {
            function Enter-KitLock { }
            $real = [System.IO.Path]::Combine((Split-Path -Parent $env:KAKAO_KIT_HOME), 'elsewhere')
            [void][System.IO.Directory]::CreateDirectory($real)
            [void][System.IO.Directory]::CreateDirectory((Get-KitPaths).DataDir)
            New-Item -ItemType Junction -Path (Get-KitPaths).ExportsDir -Target $real | Out-Null
            try {
                $e = Get-ThrownError { $null = Save-ImportedExport -Dir (Get-ExportRoomDir -Room '테스트방') -Bytes ([byte[]](1, 2, 3)) -ExpectedId '' }
                $e.Data['kitReason'] | Should Be 'import.storeFailed'
                @(Get-ChildItem -LiteralPath $real -Force).Count | Should Be 0
            }
            finally { [System.IO.Directory]::Delete((Get-KitPaths).ExportsDir) }   # 링크만 지운다
        }
    }

    It '저장 폴더를 확인할 수 없으면(별칭 드라이브 등) 저장 전 검사와 저장 단계 모두 아무것도 만들지 않는다 (KK-LINK3)' {
        Use-TempHome {
            function Enter-KitLock { }
            function Test-InputRedirected { return $false }
            Set-ImportRooms @((New-ImportRoom '테스트방'))
            $src = New-SourceFile (Get-ExportText)
            function Get-KitStoreLinkState { param([string]$Path) return 'unknown' }
            Assert-Refused (Run-Import @('테스트방', '--file', $src, '--human')) 3 'import.storeFailed'
            $e = Get-ThrownError { $null = Save-ImportedExport -Dir (Get-ExportRoomDir -Room '테스트방') -Bytes ([byte[]](1, 2, 3)) -ExpectedId '' }
            $e.Data['kitReason'] | Should Be 'import.storeFailed'
            Test-Path -LiteralPath (Get-KitPaths).ExportsDir | Should Be $false
        }
    }

    It '저장 시각은 일반 해석기와 같은 머리글 범위에서만 읽는다' {
        Use-TempHome {
            $p = Get-SourcePath 'at.txt'
            $day = '--------------- 2026년 10월 21일 수요일 ---------------'
            foreach ($text in "저장한 날짜 : 2026-10-26 04:10:00`n",
                "테스트방 님과 카카오톡 대화`n$day`n저장한 날짜 : 2026-10-26 04:10:00`n",
                "테스트방 님과 카카오톡 대화`n[나] [오전 1:00] 글`n저장한 날짜 : 2026-10-26 04:10:00`n") {
                [System.IO.File]::WriteAllText($p, $text)
                (Get-KakaoExportSavedAt -Path $p) | Should BeNullOrEmpty
            }
        }
    }
}
