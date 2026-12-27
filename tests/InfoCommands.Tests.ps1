# rooms / read / search / status 명령 계층. 카카오톡을 건드리지 않는다: 임시 폴더(KAKAO_KIT_HOME)와 합성 자료, 가짜 설치 정보만 쓴다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Config', 'Log', 'Parse', 'Export', 'Search', 'Status', 'Verify', 'Send', 'InfoCommands', 'Help')
. (Join-Path $here '_Load.ps1')

$sample = Join-Path $here 'fixtures\export-sample.txt'   # 방 "테스트방", 메시지 4개(2026-10-21 00:05 ~ 2026-10-22 23:59)

function New-InfoRoom([string]$Name, [bool]$AiRead = $false, [bool]$CanRead = $true) {
    [pscustomobject]@{ name = $Name; type = 'open'; verified = $true; canRead = $CanRead; canSend = $true; selfOnly = $true; aiRead = $AiRead; aiSend = $false }
}
function Set-InfoRooms([object[]]$Rooms) { Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @($Rooms) }) }
function Get-InfoRooms { return , @(Get-ConfigRooms -Config (Get-KitConfig)) }   # 쉼표: 방이 하나여도 배열로 돌려준다(PS 5.1 은 한 개짜리 배열을 풀어 버린다)

# 명령을 실행해 종료 코드와 화면 글자를 돌려준다(Write-Host 는 정보 스트림 6 으로 잡는다).
function Run-Info([scriptblock]$Body) {
    $all = @(& $Body 6>&1)
    $codes = @($all | Where-Object { $_ -is [int] })
    $text = (@($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ }) -join "`n")
    @{ Exit = $codes[$codes.Count - 1]; Out = $text }
}
function Get-LogText { $f = Join-Path (Get-KitPaths).LogsDir 'kakao.log'; if (Test-Path -LiteralPath $f) { [System.IO.File]::ReadAllText($f) } else { '' } }
# 같은 날 1분 간격의 메시지 $Count 개를 보관한다(본문은 '낱말 001' ..). 검색 결과 상한 시험용.
function Store-Many([int]$Count, [string]$Room = '테스트방') {
    $lines = @(($Room + ' 님과 카카오톡 대화'), '저장한 날짜 : 2026-10-27 04:10:00', '', '--------------- 2026년 10월 21일 수요일 ---------------')
    foreach ($i in 1..$Count) { $lines += '[나] [오전 {0}:{1:D2}] 낱말 {2:D3}' -f (1 + [math]::Floor(($i - 1) / 60)), (($i - 1) % 60), $i }
    $p = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-many-' + [guid]::NewGuid().ToString('N') + '.txt')
    [System.IO.File]::WriteAllText($p, (($lines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
    try { Update-ExportStore -Room $Room -SourcePath $p -Now ([datetime]'2026-10-27T04:10:00') | Out-Null } finally { Remove-Item -LiteralPath $p -Force }
}
# 저장한 날짜 줄이 없는 저장본(메시지 1개).
function Store-NoTime([string]$Room = '테스트방') {
    $p = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-notime-' + [guid]::NewGuid().ToString('N') + '.txt')
    [System.IO.File]::WriteAllText($p, ($Room + " 님과 카카오톡 대화`r`n`r`n--------------- 2026년 10월 21일 수요일 ---------------`r`n[나] [오전 1:00] 낱말 하나`r`n"), (New-Object System.Text.UTF8Encoding($true)))
    try { Update-ExportStore -Room $Room -SourcePath $p -Now ([datetime]'2026-10-27T04:10:00') | Out-Null } finally { Remove-Item -LiteralPath $p -Force }
}
# 2026-10-21 한 날짜 아래에 주어진 메시지 줄들을 보관한다(저장 시각 2026-10-27 04:10).
function Store-Lines([string[]]$Lines, [string]$Room = '테스트방') {
    $all = @(($Room + ' 님과 카카오톡 대화'), '저장한 날짜 : 2026-10-27 04:10:00', '', '--------------- 2026년 10월 21일 수요일 ---------------') + $Lines
    $p = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-lines-' + [guid]::NewGuid().ToString('N') + '.txt')
    [System.IO.File]::WriteAllText($p, (($all -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
    try { Update-ExportStore -Room $Room -SourcePath $p -Now ([datetime]'2026-10-27T04:10:00') | Out-Null } finally { Remove-Item -LiteralPath $p -Force }
}
function Store-Sample([string]$Room = '테스트방') { Update-ExportStore -Room $Room -SourcePath $sample -Now ([datetime]'2026-10-27T04:10:00') | Out-Null }

Describe 'rooms: 목록은 누구나, 바꾸기는 사람만' {
    It '조회 세 명령의 도움말과 오입력 안내는 JSON 위치를 표시한다' {
        foreach ($entry in @(
            @('rooms', $script:UsageRooms, 'rooms list'),
            @('read', $script:UsageRead, 'read'),
            @('search', $script:UsageSearch, 'search')
        )) {
            # 사용법 상수와 명령 표의 사용법(kakao help 가 보이는 것) 둘 다 같은 규칙이다.
            $cmd = Find-KitHelpCommand -Name $entry[0]
            foreach ($text in $entry[1], (@($cmd.Usage) -join "`n")) {
                $text | Should Match ($entry[2] + '.* \[--json\]')
                $text | Should Not Match '(add|remove|set) .*\[--json\]'
            }
            foreach ($sub in $cmd.Subs) {
                $joined = @($sub.Usage) -join ' '
                if ($sub.Name -ceq 'list') { $joined | Should Match '\[--json\]' } else { $joined | Should Not Match '--json' }
            }
        }
    }

    It 'list on an empty config says there are no rooms (exit 0)' {
        Use-TempHome {
            $r = Run-Info { Invoke-RoomsCommand -Argv @('list') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '허용된 방이 없습니다'
        }
    }

    It 'list says first that the named data folder is missing, in plain and JSON form, and creates nothing (MOVE-1227)' {
        Use-TempHome {
            $r = Run-Info { Invoke-RoomsCommand -Argv @('list') }
            $r.Exit | Should Be 0
            @($r.Out -split "`n")[0] | Should BeExactly (Get-Msg -Key 'home.folderMissing')
            $r.Out | Should Match '허용된 방이 없습니다'
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
            # 폴더가 있으면 안내가 없다.
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME | Out-Null
            (Run-Info { Invoke-RoomsCommand -Argv @('list') }).Out | Should Not Match 'KAKAO_KIT_HOME'
        }
    }

    It 'list shows each room with its kind and Yes/No flags, and treats a non-boolean flag as No' {
        Use-TempHome {
            $odd = New-InfoRoom '이상한방' $true
            $odd | Add-Member -NotePropertyName aiRead -NotePropertyValue 'true' -Force
            Set-InfoRooms @((New-InfoRoom '가방' $true), $odd)
            $r = Run-Info { Invoke-RoomsCommand -Argv @('list') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '가방 \| open'
            ($r.Out -split "`n" | Where-Object { $_ -like '이상한방*' }) | Should Match '아니오'
        }
    }

    It 'add, remove and set are refused without --human and change nothing' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '가방'))
            function Test-InputRedirected { return $false }
            foreach ($argv in @(@('add', '새방', '--type', 'open'), @('remove', '가방'), @('set', '가방', 'aiRead', 'on'))) {
                (Run-Info { Invoke-RoomsCommand -Argv $argv }).Exit | Should Be 7
            }
            (Get-InfoRooms).Count | Should Be 1
            (Get-InfoRooms)[0].aiRead | Should Be $false
        }
    }

    It 'add, remove and set are refused with --human when keyboard input is redirected (not a person)' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '가방'))
            function Test-InputRedirected { return $true }
            foreach ($argv in @(@('add', '새방', '--type', 'open', '--human'), @('remove', '가방', '--human'), @('set', '가방', 'aiRead', 'on', '--human'))) {
                (Run-Info { Invoke-RoomsCommand -Argv $argv }).Exit | Should Be 7
            }
            (Get-InfoRooms).Count | Should Be 1
        }
    }

    It 'add with --human creates the room with AI read and send both off, prints the unchecked-room note, and refuses a duplicate' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            $r = Run-Info { Invoke-RoomsCommand -Argv @('add', '새방', '--type', 'open', '--self-only', '--human') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '허용 목록에 넣었습니다: 새방'
            $r.Out | Should Match '직접 확인하세요'
            $room = (Get-InfoRooms)[0]
            $room.name | Should Be '새방'
            $room.type | Should Be 'open'
            $room.selfOnly | Should Be $true
            $room.aiRead | Should Be $false
            $room.aiSend | Should Be $false
            (Run-Info { Invoke-RoomsCommand -Argv @('add', '새방', '--type', 'open', '--human') }).Exit | Should Be 1
            (Get-InfoRooms).Count | Should Be 1
        }
    }

    It 'add rejects a missing or wrong --type, a bad room name and a wrong number of names (exit 1, nothing saved)' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            $long = 'a' * 101
            foreach ($argv in @(
                    @('add', '새방', '--human'),
                    @('add', '새방', '--type', 'x', '--human'),
                    @('add', '새방', '--type', 'OPEN', '--human'),
                    @('add', ' 앞공백', '--type', 'open', '--human'),
                    @('add', "탭`t방", '--type', 'open', '--human'),
                    @('add', $long, '--type', 'open', '--human'),
                    @('add', '--type', 'open', '--human'),
                    @('add', '하나', '둘', '--type', 'open', '--human'))) {
                (Run-Info { Invoke-RoomsCommand -Argv $argv }).Exit | Should Be 1
            }
            (Get-InfoRooms).Count | Should Be 0
        }
    }

    It 'remove deletes a room; an unknown room is exit 1' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-InfoRooms @((New-InfoRoom '가방'), (New-InfoRoom '나방'))
            (Run-Info { Invoke-RoomsCommand -Argv @('remove', '가방', '--human') }).Exit | Should Be 0
            @(Get-InfoRooms | ForEach-Object { $_.name }) -join ',' | Should Be '나방'
            (Run-Info { Invoke-RoomsCommand -Argv @('remove', '없는방', '--human') }).Exit | Should Be 1
        }
    }

    It 'set changes one permission with on/off only (lower case); invalid permission, value and room are exit 1' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-InfoRooms @((New-InfoRoom '가방'))
            (Run-Info { Invoke-RoomsCommand -Argv @('set', '가방', 'aiRead', 'on', '--human') }).Exit | Should Be 0
            (Get-InfoRooms)[0].aiRead | Should Be $true
            (Run-Info { Invoke-RoomsCommand -Argv @('set', '가방', 'aiRead', 'off', '--human') }).Exit | Should Be 0
            (Get-InfoRooms)[0].aiRead | Should Be $false
            foreach ($argv in @(@('set', '가방', 'aiRead', 'yes', '--human'), @('set', '가방', 'aiRead', 'ON', '--human'), @('set', '가방', 'nope', 'on', '--human'), @('set', '없는방', 'aiRead', 'on', '--human'), @('set', '가방', 'aiRead', '--human'))) {
                (Run-Info { Invoke-RoomsCommand -Argv $argv }).Exit | Should Be 1
            }
            (Get-InfoRooms)[0].aiRead | Should Be $false
        }
    }

    It 'a missing, unknown or differently-cased sub-command prints the usage (exit 1)' {
        Use-TempHome {
            foreach ($argv in @(@(), @('nope'), @('LIST'), @('list', 'extra'), @('list', '--nope'))) {
                $r = Run-Info { Invoke-RoomsCommand -Argv $argv }
                $r.Exit | Should Be 1
                $r.Out | Should Match '사용법'
            }
        }
    }
}

Describe 'read: 보관된 내보내기에서 읽기 (카카오톡 조작 없음)' {
    It 'a person reads the last messages: oldest first within the selection, multi-line text and emoji intact' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-InfoRooms @((New-InfoRoom '테스트방'))
            Store-Sample
            $r = Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--last', '2', '--human') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '정오 직후'
            $r.Out | Should Match '여러 줄 메시지의 둘째 줄'
            $r.Out | Should Match '이모지 😀'
            $r.Out | Should Not Match '자정 지나서'
        }
    }

    It 'an AI (no --human) is refused until the room allows AI reading, and nothing leaks while refused' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $false))
            Store-Sample
            $r = Run-Info { Invoke-ReadCommand -Argv @('테스트방') }
            $r.Exit | Should Be 6
            $r.Out | Should Not Match '정오 직후'
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            $r = Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--last', '1') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '이모지'
        }
    }

    It 'read 는 --last 가 없으면 새 메시지 100개만 보이고 전체 보는 방법을 알린다' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Many 130
            $now = [datetime]'2026-10-27T05:00:00'
            $r = Run-Info { Invoke-ReadCommand -Argv @('테스트방') -Now $now }
            $r.Exit | Should Be 0
            $r.Out | Should Match '낱말 031'
            $r.Out | Should Not Match '낱말 030'
            $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'snapshot.summary' -FormatArgs @('2026-10-27 04:10', 130, 100, (Get-Msg -Key 'report.yes')))))
            $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'read.truncated' -FormatArgs @(100, 130))))
            $since = Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--since', '30d') -Now $now }
            $since.Out | Should Not Match '낱말 030'
            $all = Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--last', '130') -Now $now }
            $all.Out | Should Match '낱말 001'
            $all.Out | Should Match ([regex]::Escape((Get-Msg -Key 'snapshot.summary' -FormatArgs @('2026-10-27 04:10', 130, 130, (Get-Msg -Key 'report.no')))))
            $all.Out | Should Not Match '모두 보려면'
        }
    }

    It '메뉴의 읽기는 잘렸을 때 명령 창에서 칠 명령을 알려 준다' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @((New-InfoRoom '테스트방')) })
            Store-Many 101
            $r = Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--human') -ForMenu }
            $r.Exit | Should Be 0
            $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'read.truncatedMenu' -FormatArgs @(100, 101))))
            # 명령 창에서 < > 는 그대로 칠 수 없으므로 방 이름 자리는 큰따옴표 안에 두고 바꾸라고 알린다.
            $r.Out | Should Match ([regex]::Escape('read "<방>" --human --last 101'))
            $r.Out | Should Match '큰따옴표'
        }
    }

    It '저장한 지 24시간까지는 오래되지 않았고, 넘으면 결과가 없어도 알린다' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Sample
            $old = [regex]::Escape((Get-Msg -Key 'snapshot.stale' -FormatArgs @(24)))
            foreach ($case in @(@('2026-10-28T04:10:00', $false), @('2026-10-28T04:10:01', $true))) {
                $now = [datetime]$case[0]
                $read = Run-Info { Invoke-ReadCommand -Argv @('테스트방') -Now $now }
                ($read.Out -match $old) | Should Be $case[1]
                $none = Run-Info { Invoke-SearchCommand -Argv @('없는낱말') -Now $now }
                ($none.Out -match $old) | Should Be $case[1]
                $none.Out | Should Match ([regex]::Escape((Get-Msg -Key 'snapshot.copy' -FormatArgs @('2026-10-27 04:10', 4))))
                $none.Out | Should Not Match '테스트방'
            }
        }
    }

    It '저장 시각이 지금보다 뒤면 시각은 그대로 보이고 오래됨은 판정하지 않은 채 알린다' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            . (Join-Path $kitRoot 'src\kakao.ps1')   # --json 봉투를 쓰는 함수가 여기 있다
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Sample
            $future = [regex]::Escape((Get-Msg -Key 'snapshot.savedFuture'))
            $old = [regex]::Escape((Get-Msg -Key 'snapshot.stale' -FormatArgs @(24)))
            # 저장 시각 04:10:00 과 같으면 미래가 아니고, 1초 앞의 시계로 보면 미래다.
            $same = Run-Info { Invoke-ReadCommand -Argv @('테스트방') -Now ([datetime]'2026-10-27T04:10:00') }
            ($same.Out -match $future) | Should Be $false
            $now = [datetime]'2026-10-27T04:09:59'
            foreach ($r in @((Run-Info { Invoke-ReadCommand -Argv @('테스트방') -Now $now }), (Run-Info { Invoke-SearchCommand -Argv @('없는낱말') -Now $now }))) {
                $r.Exit | Should Be 0
                $r.Out | Should Match '2026-10-27 04:10'
                $r.Out | Should Match $future
                $r.Out | Should Not Match $old
                $r.Out | Should Not Match ([regex]::Escape((Get-Msg -Key 'snapshot.savedUnknown')))
            }
            foreach ($name in 'Invoke-ReadCommand', 'Invoke-SearchCommand') {
                $word = if ($name -eq 'Invoke-ReadCommand') { '테스트방' } else { '정오' }
                $old0 = [Console]::Out
                $sw = New-Object System.IO.StringWriter
                try {
                    [Console]::SetOut($sw)
                    [void](& $name -Argv @($word, '--human') -Now $now -Json)
                }
                finally { [Console]::SetOut($old0) }
                $o = $sw.ToString() | ConvertFrom-Json
                $o.data.savedAt | Should BeExactly '2026-10-27T04:10:00'
                ($null -eq $o.data.stale) | Should Be $true
                ($o.warnings -contains (Get-Msg -Key 'snapshot.savedFuture')) | Should Be $true
                if ($name -eq 'Invoke-SearchCommand') { ($null -eq $o.data.snapshots[0].stale) | Should Be $true }
            }
        }
    }

    It '허용한 방 둘에 저장본이 있어도, 찾은 것이 없는 검색은 방 이름을 화면과 JSON 어디에도 내지 않는다' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            . (Join-Path $kitRoot 'src\kakao.ps1')
            Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @((New-InfoRoom '가짜방하나' $true), (New-InfoRoom '가짜방둘' $true)) })
            foreach ($room in '가짜방하나', '가짜방둘') {
                $dir = Get-ExportRoomDir -Room $room
                [void][IO.Directory]::CreateDirectory($dir)
                Copy-Item -LiteralPath $sample -Destination (Join-Path $dir 'latest.txt')
            }
            foreach ($argv in @(@('없는낱말'), @('없는낱말', '--human'))) {
                $r = Run-Info { Invoke-SearchCommand -Argv $argv }
                $r.Exit | Should Be 0
                @([regex]::Matches($r.Out, [regex]::Escape('저장본 전체 4개'))).Count | Should Be 2
                $r.Out | Should Not Match '가짜방'
                $menu = Run-Info { Invoke-SearchCommand -Argv $argv -ForMenu }
                $menu.Out | Should Not Match '가짜방'
                $oldOut = [Console]::Out
                $sw = New-Object System.IO.StringWriter
                try {
                    [Console]::SetOut($sw)
                    [void](Invoke-SearchCommand -Argv $argv -Json)
                }
                finally { [Console]::SetOut($oldOut) }
                $sw.ToString() | Should Not Match '가짜방'
                $o = $sw.ToString() | ConvertFrom-Json
                $o.data.snapshots.Count | Should Be 2
                ($o.data.snapshots[0].PSObject.Properties.Name -join ',') | Should BeExactly 'savedAt,storedCount,stale,source'
            }
        }
    }

    It '저장 시각이 없으면 알 수 없음으로 보이고 오래됨을 추측하지 않는다' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-NoTime
            $r = Run-Info { Invoke-ReadCommand -Argv @('테스트방') }
            $r.Exit | Should Be 0
            $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'snapshot.summary' -FormatArgs @((Get-Msg -Key 'snapshot.unknownTime'), 1, 1, (Get-Msg -Key 'report.no')))))
            $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'snapshot.savedUnknown')))
            $r.Out | Should Not Match ([regex]::Escape((Get-Msg -Key 'snapshot.stale' -FormatArgs @(24))))
        }
    }

    It '--since keeps only the messages inside the period (fixed clock) and says so when none match' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Sample
            $now = [datetime]'2026-10-23T12:00:00'
            $r = Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--since', '1d') -Now $now }
            $r.Exit | Should Be 0
            $r.Out | Should Match '이모지'
            $r.Out | Should Not Match '정오 직후'
            $none = Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--since', '1h') -Now ([datetime]'2026-12-01T00:00:00') }
            $none.Exit | Should Be 0
            $none.Out | Should Match '조건에 맞는 메시지가 없습니다'
        }
    }

    It 'rejects bad options with the usage (exit 1) and reads nothing' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Sample
            foreach ($argv in @(
                    @(),
                    @('테스트방', '--last', '0'), @('테스트방', '--last', '-1'), @('테스트방', '--last', 'abc'), @('테스트방', '--last', '1000000'),
                    @('테스트방', '--since', '7w'), @('테스트방', '--since', '0d'), @('테스트방', '--since', '7'), @('테스트방', '--since', '7D'),
                    @('테스트방', '--since'), @('테스트방', '--last', '1', '--last', '2'), @('테스트방', '--nope'), @('테스트방', '다른방'))) {
                $r = Run-Info { Invoke-ReadCommand -Argv $argv }
                $r.Exit | Should Be 1
                $r.Out | Should Match '사용법'
                $r.Out | Should Not Match '정오 직후'
            }
        }
    }

    It 'says exit 3 when no export has been stored for the room' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            $r = Run-Info { Invoke-ReadCommand -Argv @('테스트방') }
            $r.Exit | Should Be 3
            $r.Out | Should Match '저장된 내보내기 파일이 아직 없습니다'
        }
    }

    It 'drops terminal control characters (such as ESC) from what it prints' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '제어방' $true))
            $esc = [string][char]27
            $p = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-ctl-' + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($p, ("제어방 님과 카카오톡 대화`r`n저장한 날짜 : 2026-10-27 04:10:00`r`n`r`n--------------- 2026년 10월 21일 수요일 ---------------`r`n[나] [오전 1:00] 빨강" + $esc + "[31m글자`r`n"), (New-Object System.Text.UTF8Encoding($false)))
            try { Update-ExportStore -Room '제어방' -SourcePath $p -Now ([datetime]'2026-10-27T04:10:00') | Out-Null } finally { Remove-Item -LiteralPath $p -Force }
            $r = Run-Info { Invoke-ReadCommand -Argv @('제어방') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '빨강'
            $r.Out.Contains($esc) | Should Be $false
        }
    }

    It 'writes only the room and a count to the log, never the message text' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Sample
            [void](Run-Info { Invoke-ReadCommand -Argv @('테스트방') })
            $log = Get-LogText
            $log | Should Match 'read'
            $log | Should Match 'count=4'
            $log | Should Not Match '정오 직후'
            $log | Should Not Match '이모지'
        }
    }
}

Describe 'search: 보관된 내보내기에서 낱말 찾기' {
    It 'keeps only the newest matches up to --limit (default 20, at most 100), in their original order, and says when it cut' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-InfoRooms @((New-InfoRoom '테스트방'))
            Store-Many 130
            $cut = [regex]::Escape((Get-Msg -Key 'search.truncated' -FormatArgs @(20, 130, 100)))
            $r = Run-Info { Invoke-SearchCommand -Argv @('낱말', '--human') }
            $r.Exit | Should Be 0
            @([regex]::Matches($r.Out, '낱말 \d{3}')).Count | Should Be 20
            $r.Out | Should Match '(?s)낱말 111.*낱말 130'
            $r.Out | Should Not Match '낱말 110'
            $r.Out | Should Match $cut
            $max = Run-Info { Invoke-SearchCommand -Argv @('낱말', '--limit', '100', '--human') }
            @([regex]::Matches($max.Out, '낱말 \d{3}')).Count | Should Be 100
            $max.Out | Should Not Match '낱말 030'
            $one = Run-Info { Invoke-SearchCommand -Argv @('낱말', '--limit', '1', '--human') }
            @([regex]::Matches($one.Out, '낱말 (\d{3})') | ForEach-Object { $_.Groups[1].Value }) -join ',' | Should Be '130'
        }
    }

    It 'refuses a --limit of zero, below zero, above 100 or not a whole number (exit 1, the message names the cap, nothing is read)' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-InfoRooms @((New-InfoRoom '테스트방'))
            Store-Sample
            (Get-Msg -Key 'search.limitInvalid') | Should Match '100'
            foreach ($value in '0', '-1', '101', '1000', '1.5', 'abc', '007') {
                $r = Run-Info { Invoke-SearchCommand -Argv @('정오', '--limit', $value, '--human') }
                $r.Exit | Should Be 1
                $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'search.limitInvalid')))
                $r.Out | Should Not Match '정오 직후'
            }
        }
    }

    It 'finds a word as plain text in every room the caller may read, naming the room' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-InfoRooms @((New-InfoRoom '테스트방'))
            Store-Sample
            $r = Run-Info { Invoke-SearchCommand -Argv @('정오', '--human') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '\[테스트방\]'
            $r.Out | Should Match '정오 직후'
        }
    }

    It 'treats the word literally (no regular expression) and says so when nothing is found' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-InfoRooms @((New-InfoRoom '테스트방'))
            Store-Sample
            $r = Run-Info { Invoke-SearchCommand -Argv @('.*', '--human') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '찾은 메시지가 없습니다'
            $r.Out | Should Not Match '정오 직후'
        }
    }

    It 'an AI only searches rooms that allow AI reading; naming a room that does not is exit 1' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $false))
            Store-Sample
            $r = Run-Info { Invoke-SearchCommand -Argv @('정오') }
            $r.Exit | Should Be 0
            $r.Out | Should Match '찾은 메시지가 없습니다'
            $r.Out | Should Not Match '정오 직후'
            (Run-Info { Invoke-SearchCommand -Argv @('정오', '--room', '테스트방') }).Exit | Should Be 6
        }
    }

    It 'rejects an empty or blank word, a word over 200 characters, a word that looks like an option and a missing word' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Sample
            foreach ($argv in @(@(), @(''), @('   '), @(('가' * 201)), @('--정오'), @('하나', '둘'), @('정오', '--room'), @('정오', '--room', 'a', '--room', 'b'))) {
                (Run-Info { Invoke-SearchCommand -Argv $argv }).Exit | Should Be 1
            }
            (Run-Info { Invoke-SearchCommand -Argv @(('가' * 200)) }).Exit | Should Be 0
        }
    }

    It '--sender keeps only messages whose sender name contains the text (no case difference, literal), before the limit, and keeps the JSON fields' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Lines @('[Alice Kim] [오전 9:00] 낱말 하나', '[김민수] [오전 9:01] 낱말 둘', '[alice lee] [오전 9:02] 낱말 셋', '[김민수] [오전 9:03] 다른 글', '[a.c] [오전 9:04] 낱말 넷', '[abc] [오전 9:05] 낱말 다섯')
            function Write-InfoJson { param($Code, $Data, $Warnings) $script:json = $Data; return $Code }
            foreach ($case in @(
                    @{ Sender = 'ALICE'; Want = '낱말 하나,낱말 셋' }, @{ Sender = ' 민수 '; Want = '낱말 둘' }, @{ Sender = 'a.c'; Want = '낱말 넷' }, @{ Sender = '없는사람'; Want = '' })) {
                (Run-Info { Invoke-SearchCommand -Argv @('낱말', '--sender', $case.Sender) -Json }).Exit | Should Be 0
                (@($script:json.messages | ForEach-Object { $_.text }) -join ',') | Should Be $case.Want
                $script:json.total | Should Be @($script:json.messages).Count
                (@($script:json.Keys) -join ',') | Should Be 'messages,total,truncated,savedAt,storedCount,returnedCount,stale,snapshots'
                $script:json.storedCount | Should Be 6
            }
            (Run-Info { Invoke-SearchCommand -Argv @('낱말', '--sender', 'alice', '--limit', '1') -Json }).Exit | Should Be 0
            $script:json.total | Should Be 2
            $script:json.truncated | Should Be $true
            @($script:json.messages)[0].text | Should Be '낱말 셋'
            (Run-Info { Invoke-SearchCommand -Argv @('낱말', '--sender', ('Ali' + [char]0x202E + 'ce')) -Json }).Exit | Should Be 0
            @($script:json.messages).Count | Should Be 2
        }
    }

    It '--since has the same form and the same cut-off as read: from now, the edge counts, a message without a time is left out' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            $p = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'since.txt'
            [System.IO.File]::WriteAllText($p, (@('테스트방 님과 카카오톡 대화', '저장한 날짜 : 2026-10-27 04:10:00', '', '[가] [오전 8:00] 낱말 날짜없음', '--------------- 2026년 10월 20일 화요일 ---------------', '[가] [오전 11:59] 낱말 밖', '[가] [오후 12:00] 낱말 경계', '--------------- 2026년 10월 27일 화요일 ---------------', '[나] [오전 1:00] 낱말 새벽') -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($true)))
            Update-ExportStore -Room '테스트방' -SourcePath $p -Now ([datetime]'2026-10-27T04:10:00') | Out-Null
            function Write-InfoJson { param($Code, $Data, $Warnings) $script:json = $Data; return $Code }
            $now = [datetime]'2026-10-27T12:00:00'
            foreach ($case in @(@{ Since = '7d'; Want = '낱말 경계,낱말 새벽' }, @{ Since = '168h'; Want = '낱말 경계,낱말 새벽' }, @{ Since = '11h'; Want = '낱말 새벽' }, @{ Since = '10h'; Want = '' })) {
                (Run-Info { Invoke-SearchCommand -Argv @('낱말', '--since', $case.Since) -Now $now -Json }).Exit | Should Be 0
                (@($script:json.messages | ForEach-Object { $_.text }) -join ',') | Should Be $case.Want
                (Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--since', $case.Since) -Now $now -Json }).Exit | Should Be 0
                (@($script:json.messages | ForEach-Object { $_.text }) -join ',') | Should Be $case.Want
            }
            (Run-Info { Invoke-SearchCommand -Argv @('낱말', '--since', '7d', '--sender', '나') -Now $now -Json }).Exit | Should Be 0
            (@($script:json.messages | ForEach-Object { $_.text }) -join ',') | Should Be '낱말 새벽'
        }
    }

    It '--since has no upper end: a message stamped later than now stays in both read and search' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Lines @('[가] [오전 10:59] 낱말 밖', '[가] [오전 11:00] 낱말 경계', '[나] [오후 12:01] 낱말 일분뒤', '--------------- 2026년 10월 22일 목요일 ---------------', '[나] [오전 9:00] 낱말 다음날')
            function Write-InfoJson { param($Code, $Data, $Warnings) $script:json = $Data; return $Code }
            $now = [datetime]'2026-10-21T12:00:00'
            (Run-Info { Invoke-SearchCommand -Argv @('낱말', '--since', '1h') -Now $now -Json }).Exit | Should Be 0
            (@($script:json.messages | ForEach-Object { $_.text }) -join ',') | Should Be '낱말 경계,낱말 일분뒤,낱말 다음날'
            (Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--since', '1h') -Now $now -Json }).Exit | Should Be 0
            (@($script:json.messages | ForEach-Object { $_.text }) -join ',') | Should Be '낱말 경계,낱말 일분뒤,낱말 다음날'
            (Run-Info { Invoke-SearchCommand -Argv @('낱말', '--since', '1h', '--sender', '나') -Now $now -Json }).Exit | Should Be 0
            (@($script:json.messages | ForEach-Object { $_.text }) -join ',') | Should Be '낱말 일분뒤,낱말 다음날'
        }
    }

    It 'refuses a blank, control-only or over-long --sender and a --since that read refuses too (exit 1, the input is not repeated)' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Sample
            foreach ($value in '', '   ', ([string][char]0x202E), (([string][char]7) + ' '), ('비밀' * 101)) {
                (Run-Info { Invoke-SearchCommand -Argv @('정오', '--sender', $value) }).Exit | Should Be 1
            }
            (Run-Info { Invoke-SearchCommand -Argv @('정오', '--sender', ('가' * 200)) }).Exit | Should Be 0
            foreach ($value in '', '7', '0d', '07d', '1w', '7D', '-1d', '10000d', '７d', "7d`n", '2026-10-01') {
                $r = Run-Info { Invoke-SearchCommand -Argv @('정오', '--since', $value) }
                $r.Exit | Should Be 1
                (Run-Info { Invoke-ReadCommand -Argv @('테스트방', '--since', $value) }).Exit | Should Be 1
                $r.Out | Should Not Match '정오'
            }
            foreach ($argv in @(@('정오', '--sender'), @('정오', '--since'), @('정오', '--sender', '--since', '7d'), @('정오', '--sender', 'a', '--sender', 'b'), @('--sender', '가'))) {
                (Run-Info { Invoke-SearchCommand -Argv $argv }).Exit | Should Be 1
            }
        }
    }

    It 'a name that exists only in a room the AI may not read looks exactly like a name that exists nowhere' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true), (New-InfoRoom '숨은방' $false))
            Store-Lines @('[보이는사람] [오전 9:00] 낱말')
            Store-Lines @('[숨은사람] [오전 9:00] 낱말') '숨은방'
            function Write-InfoJson { param($Code, $Data, $Warnings) $script:json = $Data; $script:warn = @($Warnings); return $Code }
            $seen = @()
            foreach ($name in '숨은사람', '없는사람') {
                $r = Run-Info { Invoke-SearchCommand -Argv @('낱말', '--sender', $name) -Now ([datetime]'2026-10-27T05:00:00') -Json }
                $r.Exit | Should Be 0
                $seen += (ConvertTo-Json -InputObject @{ d = $script:json; w = $script:warn } -Depth 8 -Compress)
            }
            $seen.Count | Should Be 2
            $seen[0] | Should Match '"total":0,'
            $seen[0] | Should BeExactly $seen[1]
            $seen[0] | Should Not Match '숨은'
            $screen = Run-Info { Invoke-SearchCommand -Argv @('낱말', '--sender', '숨은사람') }
            $screen.Out | Should Not Match '숨은'
            (Run-Info { Invoke-SearchCommand -Argv @('낱말', '--room', '숨은방', '--sender', '숨은사람', '--since', '7d') }).Exit | Should Be 6
            Get-LogText | Should Not Match '숨은사람|없는사람'
        }
    }

    It 'keeps the searched word out of the log' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom '테스트방' $true))
            Store-Sample
            [void](Run-Info { Invoke-SearchCommand -Argv @('정오') })
            $log = Get-LogText
            $log | Should Match 'search'
            $log | Should Match 'count=1'
            $log | Should Not Match '정오'
        }
    }
}

Describe 'status: 읽기만 하는 점검' {
    function New-FakeInstall([string]$Version, [bool]$Running = $false) {
        @{
            RegistryVersion = { $Version }.GetNewClosure()
            Processes       = { if ($Running) { @(@{ Version = $Version; ExePath = 'C:\fake\KakaoTalk.exe' }) } else { @() } }.GetNewClosure()
        }
    }
    function New-FakeSend([bool]$Ready) { @{ Ready = { $Ready }.GetNewClosure() } }

    It '실행 중인 검증 버전도 로그인 정보나 실행 파일 경로를 반환하지 않는다' {
        Use-TempHome {
            $d = Get-StatusJsonData -InstallProvider (New-FakeInstall '26.9.0.5337' $true)
            $d.running | Should Be $true
            $d.installed | Should Be $true
            $d.kakaoVersion | Should Be '26.9.0.5337'
            $d.mode | Should Be 'full'
            ($d | ConvertTo-Json) | Should Not Match 'login|로그인|fake|exePath'
        }
    }

    It '버전이 불일치하면 버전을 비우고 읽기 전용 모드로 표시한다' {
        Use-TempHome {
            $p = New-FakeInstall '26.9.0.5337' $true
            $p.RegistryVersion = { '1.0.0.0' }
            $d = Get-StatusJsonData -InstallProvider $p
            $d.running | Should Be $true
            $d.kakaoVersion | Should BeNullOrEmpty
            $d.mode | Should Be 'readonly'
        }
    }

    It '설치 조회가 실패하면 설치와 실행을 미확인으로 둔다' {
        Use-TempHome {
            $d = Get-StatusJsonData -InstallProvider @{ RegistryVersion = { throw 'K26_BAD' } }
            ($null -eq $d.installed) | Should Be $true
            ($null -eq $d.running) | Should Be $true
            $d.mode | Should Be 'readonly'
        }
    }

    It 'shows the kit version, the kakao version, full mode for a verified version and the room counts' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom 'a방' $true), (New-InfoRoom 'b방' $false))
            $r = Run-Info { Invoke-StatusCommand -Argv @() -InstallProvider (New-FakeInstall '26.9.0.5337' $true) -VerifiedList @('26.9.0.5337') -SendProvider (New-FakeSend $true) }
            $r.Exit | Should Be 0
            $r.Out | Should Match ('키트 버전: ' + (Get-KitVersionPattern))
            $r.Out | Should Match '카카오톡 버전: 26\.9\.0\.5337'
            $r.Out | Should Match '카카오톡 실행 중: 예'
            $r.Out | Should Match '보내기 모드: 전체'
            $r.Out | Should Match '허용된 방: 2개'
            $r.Out | Should Match 'AI 가 읽을 수 있는 방: 1개'
            $r.Out | Should Match 'AI 가 보낼 수 있는 방: 0개'
            $r.Out | Should Not Match '실제 보내기는 아직 잠겨'
        }
    }

    It 'an untested version is read-only mode, and a locked sender is stated' {
        Use-TempHome {
            $r = Run-Info { Invoke-StatusCommand -Argv @() -InstallProvider (New-FakeInstall '26.9.2.5342') -VerifiedList @('26.9.0.5337') -SendProvider (New-FakeSend $false) }
            $r.Exit | Should Be 0
            $r.Out | Should Match '보내기 모드: 읽기 전용'
            $r.Out | Should Match '카카오톡 실행 중: 아니오'
            $r.Out | Should Match '실제 보내기는 아직 잠겨'
        }
    }

    It 'not installed prints the not-installed line, unknown version and read-only mode' {
        Use-TempHome {
            $r = Run-Info { Invoke-StatusCommand -Argv @() -InstallProvider (New-FakeInstall $null) -VerifiedList @('26.9.0.5337') -SendProvider (New-FakeSend $false) }
            $r.Exit | Should Be 0
            $r.Out | Should Match '설치되어 있지 않거나'
            $r.Out | Should Match '보내기 모드: 읽기 전용'
        }
    }

    It 'not installed names the official download place and does not suggest kakao update (MOVE-1227)' {
        Use-TempHome {
            $r = Run-Info { Invoke-StatusCommand -Argv @() -InstallProvider (New-FakeInstall $null) -VerifiedList @('26.9.0.5337') -SendProvider (New-FakeSend $false) }
            $r.Out.Contains((Get-Msg -Key 'status.download')) | Should Be $true
            $r.Out | Should Match ([regex]::Escape('https://www.kakaocorp.com/page/service/all'))
            $r.Out | Should Not Match 'kakao update'
            # 설치돼 있는데 확인 안 된 버전이면 예전처럼 update 를 안내하고 받는 곳 줄은 없다.
            $r = Run-Info { Invoke-StatusCommand -Argv @() -InstallProvider (New-FakeInstall '1.0.0.1') -VerifiedList @('26.9.0.5337') -SendProvider (New-FakeSend $false) }
            $r.Out | Should Match 'kakao update'
            $r.Out.Contains((Get-Msg -Key 'status.download')) | Should Be $false
        }
    }

    It 'takes no arguments (usage, exit 1) and writes no config file' {
        Use-TempHome {
            $r = Run-Info { Invoke-StatusCommand -Argv @('extra') -InstallProvider (New-FakeInstall '1') -SendProvider (New-FakeSend $false) }
            $r.Exit | Should Be 1
            $r.Out | Should Match '사용법'
            [void](Run-Info { Invoke-StatusCommand -Argv @() -InstallProvider (New-FakeInstall '1') -VerifiedList @() -SendProvider (New-FakeSend $false) })
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $false
        }
    }
}

Describe 'InfoCommands: kakao.cmd 로 실제 실행 (새 프로세스)' {
    function Invoke-RealInfoCli([string]$CliArgs) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.Arguments = '/c ""' + (Join-Path $kitRoot 'kakao.cmd') + '" ' + $CliArgs + '"'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.RedirectStandardInput = $true
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $bytes = New-Object IO.MemoryStream
        try {
            $proc.StandardInput.Close()
            $stderr = $proc.StandardError.ReadToEndAsync()
            $proc.StandardOutput.BaseStream.CopyTo($bytes)
            $proc.WaitForExit()
            $out = [Text.UTF8Encoding]::new($false, $true).GetString($bytes.ToArray())
            @{ ExitCode = $proc.ExitCode; Out = $out; Err = $stderr.Result }
        }
        finally { $bytes.Dispose(); $proc.Dispose() }
    }

    function Read-InfoJson([string]$Words, [int]$Code = 0, [int]$WarningCount = 0) {
        $r = Invoke-RealInfoCli $Words
        $obj = $r.Out | ConvertFrom-Json
        # Pester 3의 Should가 내는 참값이 결과에 섞이면 경고 한 건이 문자열로 풀린다.
        $null = & {
            $r.Err | Should BeNullOrEmpty
            $r.ExitCode | Should Be $Code
            $r.Out | Should Match '\A\{[^\r\n]+\}\r?\n?\z'
            ($obj.PSObject.Properties.Name -join ',') | Should BeExactly 'schemaVersion,ok,exitCode,code,data,error,next,needsHuman,retry,retryable,warnings'
            $obj.schemaVersion | Should Be 1
            ($obj.code -is [string] -and $obj.code -match '\A[a-z][A-Za-z]*(\.[A-Za-z]+)*\z') | Should Be $true
            ($obj.code -ceq 'ok') | Should Be ($Code -eq 0)
            $obj.retry | Should Match '\A(same|never)\z'
            ($obj.retryable -is [bool]) | Should Be $true
            ($obj.ok -is [bool]) | Should Be $true
            $obj.ok | Should Be ($Code -eq 0)
            ($obj.exitCode -is [int] -or $obj.exitCode -is [long]) | Should Be $true
            $obj.exitCode | Should Be $r.ExitCode
            ($obj.warnings -is [array]) | Should Be $true
            $obj.warnings.Count | Should Be $WarningCount
            if ($Code -eq 0) {
                ($null -eq $obj.error) | Should Be $true
            }
            else {
                ($null -eq $obj.data) | Should Be $true
                $obj.error | Should Match '[가-힣]'
                $r.Out | Should Not Match 'K26_|K30_|테스트방|[A-Za-z]:\\|config\.json|latest\.txt|\.ps1'
            }
        }
        return $obj
    }

    It 'version --json은 동의 없이 키트 버전만 반환하고 데이터 폴더를 만들지 않는다' {
        Use-TempHome {
            $d = (Read-InfoJson 'version --json').data
            ($d.PSObject.Properties.Name -join ',') | Should BeExactly 'kitVersion,updateCheck'
            $d.kitVersion | Should Be (Get-KitVersion)
            # 새 버전 확인은 하지 않는다(네트워크 0): 사람이 kakao update 안내대로 직접 확인한다.
            $d.updateCheck | Should BeExactly 'manual'
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'status --json은 동의 전에도 허용된 필드와 보내기 잠금 여부(승인 뒤 거짓)만 반환한다' {
        Use-TempHome {
            $d = (Read-InfoJson 'status --json').data
            ($d.PSObject.Properties.Name -join ',') | Should BeExactly 'kitVersion,kakaoVersion,installed,running,mode,roomCount,consent,sendLocked,sendAllowed,dataDir,dataDirCustom,pathRegistered,callName'
            $d.kitVersion | Should Be (Get-KitVersion)
            $d.roomCount | Should Be 0
            $d.consent | Should Be $false
            $d.mode | Should Match '^(full|readonly)$'
            ($d.sendLocked -is [bool] -and $d.sendAllowed -is [bool]) | Should Be $true
            $d.sendAllowed | Should Be (-not $d.sendLocked)
            if ($d.mode -ceq 'readonly') { $d.sendLocked | Should Be $true }
            $d.dataDirCustom | Should Be $true
            $d.dataDir | Should BeExactly 'KAKAO_KIT_HOME 지정'
            ($d.pathRegistered -is [bool]) | Should Be $true
            $d.callName | Should Be $(if ($d.pathRegistered) { 'kakao' } else { '.\kakao.cmd' })
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $false
        }
    }

    It '허용된 방은 개수만 반환하고 이름과 권한은 노출하지 않는다' {
        Use-TempHome {
            Set-InfoRooms @((New-InfoRoom 'K26_A' $true), (New-InfoRoom 'K26_B'))
            $o = Read-InfoJson 'status --json'
            $o.data.roomCount | Should Be 2
            ($o | ConvertTo-Json) | Should Not Match 'K26_|aiRead|aiSend|consentAcceptedAt'
        }
    }

    It '깨진 설정은 경로와 부분 출력 없이 한글 오류 객체와 종료 3으로 처리한다' {
        Use-TempHome {
            Set-InfoRooms @()
            [IO.File]::WriteAllText((Get-KitPaths).ConfigFile, '{K26_BAD')
            [void](Read-InfoJson 'status --json' 3)
            (Read-InfoJson 'version --json').data.kitVersion | Should Be (Get-KitVersion)
        }
    }

    It '두 명령 모두 중복 --json을 오류 객체와 종료 1로 거절한다' {
        Use-TempHome {
            foreach ($cmd in 'version', 'status') { [void](Read-InfoJson "$cmd --json --json" 1) }
        }
    }

    It '추가 인자가 --json 앞이나 뒤에 있으면 조회 전에 거절한다' {
        Use-TempHome {
            foreach ($cmd in 'version', 'status') {
                [void](Read-InfoJson "$cmd --json K26_BAD" 1)
                [void](Read-InfoJson "$cmd K26_BAD --json" 1)
            }
        }
    }

    It '명령 앞의 --json 및 잘못된 대소문자와 알 수 없는 옵션을 거절한다' {
        Use-TempHome {
            foreach ($cmd in 'version', 'status') {
                foreach ($words in "--json $cmd", "$cmd --JSON", "$cmd --json=x") {
                    (Invoke-RealInfoCli $words).ExitCode | Should Be 1
                }
            }
        }
    }

    It 'rooms list --json은 지정한 폴더가 없으면 경고 한 줄만 더하고 기존 칸은 그대로다 (MOVE-1227)' {
        Use-TempHome {
            $o = Read-InfoJson 'rooms list --json' 0 1
            $o.warnings[0] | Should BeExactly (Get-Msg -Key 'home.folderMissing')
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'read 뒤의 --json은 동의 검사보다 먼저 처리하지 않는다' {
        Use-TempHome {
            $r = Invoke-RealInfoCli 'read K26_A'
            $r.ExitCode | Should Be 5
            # 시험의 임시 데이터 폴더는 아직 없으므로 동의 안내 뒤에 폴더 안내 한 줄이 붙는다(MOVE-1227).
            (@($r.Out.Trim() -split '\r?\n') -join "`n") | Should Be ((Get-Msg -Key 'error.consentRequired') + "`n" + (Get-Msg -Key 'home.folderMissing'))
            foreach ($cmd in 'read K26_A --json', 'search K30_BAD --json') {
                $o = Read-InfoJson $cmd 5 1
                $o.warnings[0] | Should BeExactly (Get-Msg -Key 'home.folderMissing')
                $o.error | Should Be (Get-Msg -Key 'error.consentRequired')
                $o.code | Should BeExactly 'consent.required'
                $o.needsHuman | Should BeExactly 'consent'
                $o.next | Should BeExactly 'kakao consent --human'
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    function Set-JsonSample {
        Save-KitConfig -Config ([pscustomobject]@{
            version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = 'K30_PRIVATE'
            rooms = @((New-InfoRoom '테스트방' $true), (New-InfoRoom 'K30_DENIED'))
        })
        Store-Sample
    }

    It 'search --json 은 표준 출력 한 줄에 새 메시지 20개와 total·truncated 를 담고, --limit 은 100 까지만 받는다' {
        Use-TempHome {
            Set-JsonSample
            Store-Many 130
            $o = Read-InfoJson 'search 낱말 --json' 0 3
            ($o.data.PSObject.Properties.Name -join ',') | Should BeExactly 'messages,total,truncated,savedAt,storedCount,returnedCount,stale,snapshots'
            $o.data.storedCount | Should Be 130
            $o.data.returnedCount | Should Be 20
            $o.warnings[2] | Should Be (Get-Msg -Key 'snapshot.stale' -FormatArgs @(24))
            $o.data.messages.Count | Should Be 20
            $o.data.total | Should Be 130
            $o.data.truncated | Should Be $true
            $o.data.messages[0].text | Should Be '낱말 111'
            $o.data.messages[19].timestamp | Should Be '2026-10-21T03:09'
            $o.warnings[0] | Should Be (Get-Msg -Key 'search.truncated' -FormatArgs @(20, 130, 100))
            (Read-InfoJson 'search 낱말 --limit 100 --json' 0 3).data.messages.Count | Should Be 100
            $all = Read-InfoJson 'search 낱말 --limit 3 --json' 0 3
            (@($all.data.messages | ForEach-Object { $_.text }) -join ',') | Should Be '낱말 128,낱말 129,낱말 130'
            foreach ($value in '0', '101') {
                $bad = Read-InfoJson ('search 낱말 --limit ' + $value + ' --json') 1
                $bad.code | Should BeExactly 'usage.invalid'
                ($null -eq $bad.data) | Should Be $true
                $bad.error | Should Be (Get-Msg -Key 'search.limitInvalid')
            }
            Get-LogText | Should Match 'count=20'
            Get-LogText | Should Not Match '낱말|테스트방'
        }
    }

    It 'rooms list --json은 동의 없이 빈 배열을 반환하고 설정 파일을 만들지 않는다' {
        Use-TempHome {
            # 평소 상태(데이터 폴더가 있음). 폴더가 없을 때의 경고는 아래 MOVE-1227 시험이 본다.
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME | Out-Null
            $d = (Read-InfoJson 'rooms list --json').data
            ($d.rooms -is [array]) | Should Be $true
            $d.rooms.Count | Should Be 0
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $false
        }
    }

    It '목록에는 표시용 여섯 필드만 담고 문자열 true는 권한으로 인정하지 않는다' {
        Use-TempHome {
            $room = New-InfoRoom '가상방'
            $room.aiRead = 'true'
            Set-InfoRooms @($room)
            $d = (Read-InfoJson 'rooms list --json').data
            ($d.PSObject.Properties.Name -join ',') | Should BeExactly 'rooms'
            ($d.rooms -is [array]) | Should Be $true
            ($d.rooms[0].PSObject.Properties.Name -join ',') | Should BeExactly 'name,type,canRead,aiRead,canSend,aiSend'
            $d.rooms[0].name | Should Be '가상방'
            ($d.rooms[0].aiRead -is [bool] -and -not $d.rooms[0].aiRead) | Should Be $true
        }
    }

    It 'read --last 결과에 여러 줄과 따옴표가 보존되고 경고는 한 번만 나온다' {
        Use-TempHome {
            Set-JsonSample
            $o = Read-InfoJson 'read 테스트방 --last 2 --json' 0 3
            $o.warnings[0] | Should Be (Get-Msg -Key 'read.untrustedNotice')
            $o.warnings[1] | Should Be (Get-Msg -Key 'read.truncated' -FormatArgs @(2, 4))
            $o.warnings[2] | Should Be (Get-Msg -Key 'snapshot.stale' -FormatArgs @(24))
            ($o.data.PSObject.Properties.Name -join ',') | Should BeExactly 'messages,savedAt,storedCount,total,returnedCount,truncated,stale,source'
            $o.data.savedAt | Should BeExactly '2026-10-27T04:10:00'
            $o.data.storedCount | Should Be 4
            $o.data.total | Should Be 4
            $o.data.returnedCount | Should Be 2
            ($o.data.truncated -is [bool] -and $o.data.truncated) | Should Be $true
            ($o.data.stale -is [bool] -and $o.data.stale) | Should Be $true
            $o.data.messages.Count | Should Be 2
            ($o.data.messages[0].PSObject.Properties.Name -join ',') | Should BeExactly 'timestamp,sender,text'
            $o.data.messages[0].text | Should Match '정오 직후\r?\n여러 줄'
            $o.data.messages[1].timestamp | Should Be '2026-10-22T23:59'
            $o.data.messages[1].sender | Should Be '나'
            $o.data.messages[1].text | Should Match '😀 와 "따옴표"'
            Get-LogText | Should Not Match '테스트방|정오|따옴표|K30_'
        }
    }

    It '전체 검색은 AI 읽기 권한이 있는 방만 포함하고 한 건도 배열로 유지한다' {
        Use-TempHome {
            Set-JsonSample
            $dir = Get-ExportRoomDir -Room 'K30_DENIED'
            [void][IO.Directory]::CreateDirectory($dir)
            Copy-Item -LiteralPath $sample -Destination (Join-Path $dir 'latest.txt')
            $o = Read-InfoJson 'search 정오 --json' 0 2
            $o.data.snapshots.Count | Should Be 1
            ($o.data.snapshots[0].PSObject.Properties.Name -join ',') | Should BeExactly 'savedAt,storedCount,stale,source'
            $o.warnings[0] | Should Be (Get-Msg -Key 'read.untrustedNotice')
            ($o.data.messages -is [array]) | Should Be $true
            $o.data.messages.Count | Should Be 1
            $o.data.messages[0].room | Should Be '테스트방'
            $o.data.messages[0].text | Should Match '정오'
            Get-LogText | Should Not Match '정오|여러 줄|K30_'
        }
    }

    It '검색 결과가 없으면 빈 배열을 반환하고, 주의 문장 없이 오래된 저장본만 알린다' {
        Use-TempHome {
            Set-JsonSample
            $o = Read-InfoJson 'search K30_EMPTY --room 테스트방 --json' 0 1
            $o.warnings[0] | Should Be (Get-Msg -Key 'snapshot.stale' -FormatArgs @(24))
            $d = $o.data
            ($d.messages -is [array]) | Should Be $true
            $d.messages.Count | Should Be 0
            ($d.snapshots -is [array]) | Should Be $true
            $d.storedCount | Should Be 4
            Get-LogText | Should Not Match 'K30_EMPTY'
        }
    }

    It '저장 시각이 없는 저장본은 savedAt·stale 이 null 이고, 검색에서도 시각을 추측하지 않는다' {
        Use-TempHome {
            Set-JsonSample
            Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @((New-InfoRoom '테스트방' $true), (New-InfoRoom '시각없음방' $true)) })
            Store-NoTime '시각없음방'
            $o = Read-InfoJson 'read 시각없음방 --json' 0 2
            ($null -eq $o.data.savedAt) | Should Be $true
            ($null -eq $o.data.stale) | Should Be $true
            $o.warnings[1] | Should Be (Get-Msg -Key 'snapshot.savedUnknown')
            # 하나라도 오래됐으면 stale 은 참, 하나라도 시각을 모르면 합친 savedAt 은 null. 경고는 둘 다 낸다.
            $all = Read-InfoJson 'search 낱말 --json' 0 3
            ($null -eq $all.data.savedAt) | Should Be $true
            ($all.data.stale -is [bool] -and $all.data.stale) | Should Be $true
            ($all.warnings -contains (Get-Msg -Key 'snapshot.stale' -FormatArgs @(24))) | Should Be $true
            ($all.warnings -contains (Get-Msg -Key 'snapshot.savedUnknown')) | Should Be $true
            $all.data.snapshots.Count | Should Be 2
            $all.data.snapshots[0].savedAt | Should BeExactly '2026-10-27T04:10:00'
            ($all.data.snapshots[0].stale -is [bool] -and $all.data.snapshots[0].stale) | Should Be $true
            ($null -eq $all.data.snapshots[1].savedAt) | Should Be $true
            ($null -eq $all.data.snapshots[1].stale) | Should Be $true
            $all.data.storedCount | Should Be 5
        }
    }

    It '허용하지 않은 방은 읽기와 지정 검색 모두 중단하며 이름과 낱말을 숨긴다' {
        Use-TempHome {
            Set-JsonSample
            [void](Read-InfoJson 'read K30_DENIED --json' 6)
            [void](Read-InfoJson 'search K30_TERM --room K30_DENIED --json' 6)
            Get-LogText | Should Not Match 'K30_'
        }
    }

    It '입력을 돌려 넣은 --human은 JSON에서도 거절한다' {
        Use-TempHome {
            Set-JsonSample
            (Read-InfoJson 'read K30_DENIED --human --json' 7).error | Should Be (Get-Msg -Key 'error.humanNeedsConsole')
        }
    }

    It '설정 손상은 동의 검사와 방 목록 모두에서 경로를 숨긴다' {
        Use-TempHome {
            Set-InfoRooms @()
            [IO.File]::WriteAllText((Get-KitPaths).ConfigFile, '{K30_BAD')
            foreach ($cmd in 'read K30_A', 'search K30_B', 'rooms list') { [void](Read-InfoJson "$cmd --json" 3) }
            Get-LogText | Should Not Match 'K30_|config\.json|[A-Za-z]:\\'
        }
    }

    It '내보내기 파일 손상 시 경로와 원문을 숨기고 종료 3으로 끝난다' {
        Use-TempHome {
            Set-JsonSample
            [IO.File]::WriteAllText((Join-Path (Get-ExportRoomDir -Room '테스트방') 'latest.txt'), 'K30_BODY')
            [void](Read-InfoJson 'read 테스트방 --json' 3)
            Get-LogText | Should Not Match 'K30_|latest\.txt|[A-Za-z]:\\'
        }
    }

    It '기록 실패 안내와 대화 경고는 한 객체의 warnings에 함께 담는다' {
        Use-TempHome {
            Set-JsonSample
            [IO.File]::WriteAllText((Get-KitPaths).LogsDir, 'K30_BLOCK')
            $o = Read-InfoJson 'read 테스트방 --json' 0 3
            ($o.warnings -contains (Get-Msg -Key 'warn.logFailed')) | Should Be $true
            ($o.warnings -contains (Get-Msg -Key 'read.untrustedNotice')) | Should Be $true
        }
    }

    It '중복·중간 위치·값 누락을 거절하고 방 변경에는 JSON 옵션을 적용하지 않는다' {
        Use-TempHome {
            Set-JsonSample
            foreach ($cmd in 'read 테스트방 --json --json', 'search --json K30_BAD', 'rooms list --json K30_BAD', 'read 테스트방 --last --json') {
                [void](Read-InfoJson $cmd 1)
            }
            $r = Invoke-RealInfoCli 'rooms remove 테스트방 --human --json'
            $r.ExitCode | Should Be 7
            ($r.Out | ConvertFrom-Json).code | Should BeExactly 'human.required'
            (Get-InfoRooms).Count | Should Be 2
        }
    }

    It '일반 읽기와 검색은 기존 주의 문장과 대화 표시 형식을 유지한다' {
        Use-TempHome {
            Set-JsonSample
            foreach ($cmd in 'read 테스트방 --last 1', 'search 이모지') {
                $r = Invoke-RealInfoCli $cmd
                $r.ExitCode | Should Be 0
                $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'read.untrustedNotice')))
                $r.Out | Should Match '\[2026-10-22 23:59\] 나: 이모지'
                $r.Out | Should Not Match 'exitCode'
            }
        }
    }

    It '옵션 없는 버전과 상태는 일반 안내로 유지한다' {
        Use-TempHome {
            $v = Invoke-RealInfoCli 'version'
            $v.ExitCode | Should Be 0
            $v.Out.Trim() -split "`r?`n" | Select-Object -First 1 | Should Be (Get-Msg -Key 'version.banner' -FormatArgs @(Get-KitVersion))
            $v.Out | Should Match ([regex]::Escape((Get-Msg -Key 'version.updateCheck')))
            $s = Invoke-RealInfoCli 'status'
            $s.ExitCode | Should Be 0
            $s.Out | Should Match ([regex]::Escape((Get-Msg -Key 'report.kit' -FormatArgs @(Get-KitVersion))))
            $s.Out | Should Not Match 'exitCode'
        }
    }

    It 'rooms list, status, and the usage errors of read, search and rooms run for real' {
        Use-TempHome {
            Set-TestConsent   # 동의 게이트(Consent.Tests 가 따로 봄)를 지나가게 한다
            $r = Invoke-RealInfoCli 'rooms list'
            $r.ExitCode | Should Be 0
            $r.Out | Should Match '허용된 방이 없습니다'
            $s = Invoke-RealInfoCli 'status'
            $s.ExitCode | Should Be 0
            $s.Out | Should Match ('키트 버전: ' + (Get-KitVersionPattern))
            $s.Out | Should Not Match '실제 보내기는 아직 잠겨'
            foreach ($c in 'read', 'search', 'rooms', 'version extra', 'status extra') {
                $x = Invoke-RealInfoCli $c
                $x.ExitCode | Should Be 1
                $x.Out | Should Match '사용법'
                if ($c -eq 'version extra') { $x.Out | Should Match 'kakao version \[--json\]' }
                if ($c -eq 'status extra') { $x.Out | Should Match 'kakao status \[--json\]' }
            }
            (Invoke-RealInfoCli 'rooms add 새방 --type open --human').ExitCode | Should Be 7
        }
    }

    It 'uninstall --json은 stdout 에 한 줄 봉투만 내고 stderr 는 비우며 동의 전에도 데이터 폴더를 만들지 않는다' {
        Use-TempHome {
            $o = Read-InfoJson 'uninstall --json'
            $o.code | Should BeExactly 'ok'
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It '사람 전용 명령에 --json 을 붙이면 stdout 에는 한 줄 오류 봉투(종료 7)만 나오고 stderr 와 데이터 폴더는 비어 있다' {
        Use-TempHome {
            foreach ($cmd in 'rooms add K26_A --type open --json', 'rooms remove K26_A --json', 'consent --human --json', 'uninstall --human --json', 'path add --json', 'path remove --json') {
                $o = Read-InfoJson $cmd 7
                $o.code | Should BeExactly 'human.required'
                $o.needsHuman | Should BeExactly 'human'
                $o.retryable | Should Be $false
                Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
            }
        }
    }
}

Describe 'read --room' {
    It 'takes --room instead of the positional room, and refuses both or a repeat with exit 1' {
        (ConvertFrom-ReadArgv -Argv @('--room', '방', '--last', '3')).Room | Should BeExactly '방'
        (ConvertFrom-ReadArgv -Argv @('방')).Room | Should BeExactly '방'
        foreach ($bad in @(, @('방', '--room', '방')) + @(, @('--room', '가', '--room', '나')) + @(, @('--room'))) {
            $e = $null
            try { [void](ConvertFrom-ReadArgv -Argv $bad) } catch { $e = $_.Exception }
            (($bad -join ' ') + ' ' + $e.ExitCode) | Should Be (($bad -join ' ') + ' 1')
        }
    }
}
