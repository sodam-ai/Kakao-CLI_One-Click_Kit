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
            $log | Should Not Match '비밀본문|chat\.txt'   # 방 이름은 read·export 처럼 기록에 남는다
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

    It '같은 파일은 다시 묻지 않고, 다른 파일은 알린 뒤 바꾼다. 남은 임시 파일은 정리한다' {
        Use-TempHome {
            Set-ImportRooms @((New-ImportRoom '테스트방' $true))
            function Test-InputRedirected { return $false }
            function Enter-KitLock { }
            $first = New-SourceFile (Get-ExportText -SavedAt '2026-10-26 01:00:00') 'one.txt'
            (Run-Import @('테스트방', '--file', $first, '--human')).Exit | Should Be 0
            $same = Run-Import @('테스트방', '--file', $first, '--human') '아니오'
            $same.Exit | Should Be 0
            $same.Out | Should Be (Get-Msg -Key 'import.same')
            $dir = Get-ExportRoomDir -Room '테스트방'
            $stale = [System.IO.Path]::Combine($dir, 'imported.txt.' + ('a' * 32) + '.tmp')
            $keep = [System.IO.Path]::Combine($dir, 'other.tmp')
            [System.IO.File]::WriteAllText($stale, 'x'); [System.IO.File]::WriteAllText($keep, 'x')
            $older = New-SourceFile (Get-ExportText -SavedAt '2026-10-25 01:00:00') 'two.txt'
            $r = Run-Import @('테스트방', '--file', $older, '--human')
            $r.Exit | Should Be 0
            $r.Out.Contains((Get-Msg -Key 'import.summary.replace' -FormatArgs @('2026-10-26 01:00', 2))) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'import.summary.aiOn')) | Should Be $true
            Get-Hash (Get-Imported) | Should Be (Get-Hash $older)
            (Test-Path -LiteralPath $stale) | Should Be $false
            (Test-Path -LiteralPath $keep) | Should Be $true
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

    It '저장 시각이 없는 자동 저장본은 파일이 쓰인 시각과 견준다. 시각 없는 가져온 파일은 자동 저장본에 진다' {
        Use-TempHome {
            Set-Imported '2026-10-26 04:10:00'
            [System.IO.File]::WriteAllText((Get-Latest), "테스트방 님과 카카오톡 대화`r`n")
            [System.IO.File]::SetLastWriteTime((Get-Latest), [datetime]'2026-10-26T05:00:00')
            Get-Source | Should Be 'auto'
            [System.IO.File]::SetLastWriteTime((Get-Latest), [datetime]'2026-10-26T03:00:00')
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
