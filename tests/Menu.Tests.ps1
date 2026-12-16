$libs = @('Config','Log','Parse','Export','Search','InfoCommands','Menu')
$libs += 'Guard','Status','Send','SendCommand','ExportCommand'
. (Join-Path $PSScriptRoot '_Load.ps1')
. (Join-Path $kitRoot 'src\kakao.ps1')

# 키를 보내지 않고 choice가 돌려주는 위치와 요청된 키 순서를 대조한다.
function Invoke-TestMenu([int[]]$Positions, [string[]]$Answers = @(), [switch]$RedirectInput, [switch]$RedirectOutput, [switch]$Eof, [switch]$RedirectAfterChoice) {
    function Test-InputRedirected { return [bool]$RedirectInput }
    function Test-MenuOutputRedirected { return $RedirectOutput -or ($RedirectAfterChoice -and $calls.Count -gt 0) }
    function Read-Host {
        if ($Eof -and $replies.Count -eq 0) { return $null }
        $replies.Dequeue()
    }
    $replies = New-Object System.Collections.Queue
    foreach ($answer in $Answers) { $replies.Enqueue($answer) }
    $steps = New-Object System.Collections.Queue
    foreach ($p in $Positions) { $steps.Enqueue($p) }
    $calls = New-Object System.Collections.ArrayList
    $result = @(Invoke-MenuCommand -ReadChoice {
        param($keys)
        [void]$calls.Add($keys)
        $steps.Dequeue()
    } 6>&1)
    $codes = @($result | Where-Object { $_ -is [int] })
    $codes.Count | Should Be 1
    return @{ Exit = $codes[0]; Keys = $calls -join ','; Text = ($result -join "`n") }
}

Describe '번호 메뉴 표시와 선택' {
    It '첫 화면은 한 문자열로 한글 이름과 명령을 순서대로 표시한다' {
        $screen = Show-MainMenu
        ($screen -is [string]) | Should Be $true
        $screen | Should Match '번호 메뉴'
        $screen | Should Not Match '선택만'
        $items = [regex]::Matches($screen, '(?m)^([0-9])\. [가-힣 ]+ \(([a-z]+)\)')
        (($items | ForEach-Object { $_.Groups[1].Value + $_.Groups[2].Value }) -join ',') | Should Be '1send,2read,3search,4export,5rooms,6status'
        $screen | Should Match '7\. 더 보기'
        $screen | Should Match '0\. 종료'
        $screen | Should Not Match '로그인됨|검증됨'
    }

    It '더 보기 화면은 한 문자열로 여섯 항목과 뒤로를 표시한다' {
        $screen = Show-MoreMenu
        ($screen -is [string]) | Should Be $true
        $items = [regex]::Matches($screen, '(?m)^([0-9])\. [가-힣 ]+ \(([a-z]+)\)')
        (($items | ForEach-Object { $_.Groups[1].Value + $_.Groups[2].Value }) -join ',') | Should Be '1version,2update,3help,4login,5uninstall,6path'
        $screen | Should Match '0\. 뒤로'
    }

    It '첫 화면 여덟 번째 위치는 숫자 0으로 종료한다' {
        $r = Invoke-TestMenu @(8)
        $r.Keys | Should Be '12345670'
        $r.Exit | Should Be 0
        $r.Text | Should Not Match '선택한 항목'
    }

    It '더 보기 일곱 번째 위치는 숫자 0으로 돌아가 다시 첫 화면을 받는다' {
        $r = Invoke-TestMenu @(7,7,8)
        $r.Keys | Should Be '12345670,1234560,12345670'
        $r.Exit | Should Be 0
        $r.Text | Should Not Match '선택한 항목'
    }

    It '뒤로를 거친 뒤 4번은 방 이름 한 개로 사람용 export를 한 번 부르고 종료 코드를 돌려준다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-KakaoCommand { param($Argv) Write-Host ('fixture:' + ($Argv -join '|')); return 6 }
            $r = Invoke-TestMenu @(7,7,7,7,4) @('가상 방')
            $r.Exit | Should Be 6
            $r.Keys | Should Be '12345670,1234560,12345670,1234560,12345670'
            [regex]::Matches($r.Text,'fixture:').Count | Should Be 1
            ($r.Text -split '\r?\n' | Where-Object { $_ -like 'fixture:*' }) | Should BeExactly 'fixture:export|--room|가상 방|--human'
        }
    }

    It '4번도 미검증 버전이면 y 확인을 거치고 거절하면 저장 전에 멈춘다' {
        Use-TempHome {
            Set-TestConsent
            (Invoke-TestMenu @(5,2) @('가상','open','변경')).Exit | Should Be 0
            function Invoke-KakaoCommand {
                param($Argv)
                $fake = Get-DefaultExportCommandProvider
                $fake.Room = @{}
                $fake.Exporter = @{}
                $fake.Mode = { 'readonly' }
                return (Invoke-ExportCommand -Argv $Argv[1..3] -Provider $fake)
            }
            function Enter-KitLock {}
            function Exit-KitLock {}
            $r = Invoke-TestMenu @(4) @('가상','n')
            $r.Exit | Should Be 1
            $r.Text.Contains((Get-Msg -Key 'export.unverifiedWarn')) | Should Be $true
            $r.Text.Contains((Get-Msg -Key 'export.declined')) | Should Be $true
        }
    }

    It '4번에서 옵션이나 빈 방 이름을 받으면 명령을 부르지 않는다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-KakaoCommand { throw 'unexpected command' }
            foreach ($bad in ' ','--yes','-h') { (Invoke-TestMenu @(4) @($bad)).Exit | Should Be 1 }
        }
    }

    It '1번은 방이나 본문을 묻거나 명령을 실행하지 않고 호출 이름에 맞춘 두 줄만 안내한다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-KakaoCommand { throw 'unexpected command' }
            function Invoke-SendCommand { throw 'unexpected send' }
            function Get-CallName { return $callNameFixture }
            $before = Get-TestHomeSnapshot
            foreach ($callNameFixture in 'kakao','.\kakao.cmd') {
                $r = Invoke-TestMenu @(1)
                $r.Keys | Should Be '12345670'
                $r.Exit | Should Be 0
                $r.Text | Should Not Match '방 이름|본문|받는 사람|메뉴 미지원'
                $lines = @($r.Text -split '\r?\n' | Where-Object { $_ -match ' send ' })
                $lines.Count | Should Be 2
                $lines[0] | Should BeExactly ($callNameFixture + ' send --room "<방>" --file <파일> --dry-run --human')
                $lines[1] | Should BeExactly ($callNameFixture + ' send --room "<방>" --file <파일> --human --yes')
                $r.Text.Contains((Get-Msg -Key 'tail.sendDryRun')) | Should Be $true
                $r.Text | Should Match '--yes .*사람이 직접 입력할 때만'
            }
            Get-TestHomeSnapshot | Should BeExactly $before
        }
    }

    It '표시된 명령 두 줄을 send가 해석하며 실제 보내기에서 --yes를 빼면 send.confirmRequired로 멈춘다' {
        Use-TempHome {
            Set-TestConsent
            (Invoke-TestMenu @(5,2) @('가상','open','변경')).Exit | Should Be 0
            function Invoke-KakaoCommand { throw 'unexpected command' }
            $lines = @((Invoke-TestMenu @(1)).Text -split '\r?\n' | Where-Object { $_ -match ' send ' })
            $lines.Count | Should Be 2
            for ($i = 0; $i -lt 2; $i++) {
                # 명령 이름과 셸에서 벗겨지는 큰따옴표만 제외한다.
                $tokens = @(($lines[$i] -split ' ') | Select-Object -Skip 2 | ForEach-Object { $_.Trim('"') })
                $o = ConvertFrom-SendArgv -Argv $tokens
                $o.Room | Should BeExactly '<방>'
                $o.File | Should BeExactly '<파일>'
                $o.Human | Should Be $true
                $o.DryRun | Should Be ($i -eq 0)
                $o.Yes | Should Be ($i -eq 1)
            }
            $o = ConvertFrom-SendArgv -Argv @($tokens | Where-Object { $_ -cne '--yes' })
            $fake = @{ Ready = { $true }; Mode = { 'full' }; LockHeld = { $false } }
            $e = Get-ThrownError { Send-KakaoMessage -Room '가상' -Caller 'human' -Text 'fixture' -DryRun:$o.DryRun -Yes:$o.Yes -Provider $fake }
            $e.Data['kitReason'] | Should BeExactly 'send.confirmRequired'
        }
    }

    It '점검은 한 번 실행하고 명령의 종료 코드를 돌려준다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-StatusCommand { Write-Host 'fixture-status'; return 3 }
            $r = Invoke-TestMenu @(6)
            $r.Exit | Should Be 3
            ([regex]::Matches($r.Text,'fixture-status')).Count | Should Be 1
        }
    }

    It '더 보기의 업데이트는 update 안내를 한 번 실행하고 종료 코드를 돌려준다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-KakaoCommand { param($Argv) Write-Host ('fixture:' + ($Argv -join ' ')); return 3 }
            $r = Invoke-TestMenu @(7,2)
            $r.Keys | Should Be '12345670,1234560'
            $r.Exit | Should Be 3
            ([regex]::Matches($r.Text,'fixture:')).Count | Should Be 1
            $r.Text | Should Match 'fixture:update(\r?\n|$)'
            $r.Text | Should Not Match '선택한 항목'
        }
    }

    It '더 보기의 로그인은 login 안내를 한 번 실행하고 종료 코드를 돌려준다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-KakaoCommand { param($Argv) Write-Host ('fixture:' + ($Argv -join ' ')); return 3 }
            $r = Invoke-TestMenu @(7,4)
            $r.Exit | Should Be 3
            ([regex]::Matches($r.Text,'fixture:')).Count | Should Be 1
            $r.Text | Should Match 'fixture:login(\r?\n|$)'
            $r.Text | Should Not Match '선택한 항목'
        }
    }

    It '더 보기의 제거는 사람 확인용 uninstall --human 을 한 번 실행하고 종료 코드를 돌려준다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-KakaoCommand { param($Argv) Write-Host ('fixture:' + ($Argv -join ' ')); return 3 }
            $r = Invoke-TestMenu @(7,5)
            $r.Exit | Should Be 3
            ([regex]::Matches($r.Text,'fixture:')).Count | Should Be 1
            $r.Text | Should Match 'fixture:uninstall --human(\r?\n|$)'
        }
    }

    It '더 보기의 등록 상태는 읽기만 하는 path status 를 한 번 실행하고 종료 코드를 돌려준다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-KakaoCommand { param($Argv) Write-Host ('fixture:' + ($Argv -join ' ')); return 3 }
            $r = Invoke-TestMenu @(7,6)
            $r.Exit | Should Be 3
            ([regex]::Matches($r.Text,'fixture:')).Count | Should Be 1
            $r.Text | Should Match 'fixture:path status(\r?\n|$)'
            $r.Text | Should Not Match 'path (add|remove)'
        }
    }

    It '취소 0은 두 화면 모두 정상 종료나 뒤로가 아니다' {
        foreach ($r in (Invoke-TestMenu @(0)), (Invoke-TestMenu @(7,0))) {
            $r.Exit | Should Be 3
            $r.Text | Should Not Match '선택한 항목'
        }
    }

    It '오류 255와 범위 밖 위치는 어느 항목에도 대응하지 않는다' {
        foreach ($n in -1,9,255) {
            foreach ($r in (Invoke-TestMenu @($n)), (Invoke-TestMenu @(7,$n))) {
                $r.Exit | Should Be 3
                $r.Text | Should Not Match '선택한 항목'
            }
        }
        (Invoke-TestMenu @(7,8)).Exit | Should Be 3
    }

    It '입력 부품 예외는 원문 없이 중단한다' {
        function Test-MenuOutputRedirected { return $false }
        $r = @(Invoke-MenuCommand -ReadChoice { throw 'K27_fixture' } 6>&1)
        $r[-1] | Should Be 3
        ($r -join '') | Should Not Match 'K27_fixture|선택한 항목'
    }

    It '선택 입력의 EOF·빈 문자열·잘못된 번호는 항목을 실행하지 않고 종료한다' {
        function Test-MenuOutputRedirected { return $false }
        foreach ($choice in @({ return $null }, { return '' }, { return 9 })) {
            $r = @(Invoke-MenuCommand -ReadChoice $choice 6>&1)
            $r[-1] | Should Be 3
            ($r -join '') | Should Match '선택을 취소했거나'
            ($r -join '') | Should Not Match '선택한 항목'
        }
    }

    It '출력이 전환되면 첫 화면을 쓰거나 키를 기다리기 전에 거절한다' {
        $r = Invoke-TestMenu @(8) -RedirectOutput
        $r.Keys | Should BeNullOrEmpty
        $r.Exit | Should Be 7
        $r.Text | Should Match '터미널에서 직접 실행'
        $r.Text | Should Not Match '번호 메뉴|숫자 하나|선택한 항목'
    }

    It '메뉴는 카카오톡 조작이나 직접 설정 쓰기, 배치 문자열 실행 경로를 갖지 않는다' {
        $src = [IO.File]::ReadAllText((Join-Path $kitLibDir 'Menu.ps1'))
        $src | Should Not Match 'Invoke-(Send|Open|Export|Consent)Command|Start-Process|Set-Kit|Save-Kit|Set-RoomPermission|Add-AllowedRoom|Remove-AllowedRoom|SendInput|Invoke-Expression|cmd\.exe|kakao\.cmd'
    }
}

Describe '번호 메뉴 명령 연결' {
    It '더 보기에서 실제 버전과 도움말을 표시한다' {
        Use-TempHome {
            Set-TestConsent
            (Invoke-TestMenu @(7,1)).Text | Should Match ('카카오톡 키트 ' + (Get-KitVersionPattern))
            (Invoke-TestMenu @(7,3)).Text | Should Match '카카오톡 키트 사용법'
        }
    }

    It '방 관리 뒤로와 잘못된 위치는 방 명령을 실행하지 않는다' {
        $r = Invoke-TestMenu @(5,5,8)
        $r.Keys | Should Be '12345670,12340,12345670'
        $r.Exit | Should Be 0
        (Invoke-TestMenu @(5,255)).Exit | Should Be 3
    }

    It '목록은 동의한 뒤에만 조회하며 빈 목록을 구별한다' {
        Use-TempHome {
            (Invoke-TestMenu @(5,1)).Exit | Should Be 5
            Set-TestConsent
            (Invoke-TestMenu @(5,1)).Text | Should Match '허용된 방이 없습니다'
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It '공백과 특수 문자가 있는 이름을 그대로 등록하고 기본 AI 권한은 꺼 둔다' {
        Use-TempHome {
            Set-TestConsent
            $name = '가상 & %TEMP% (가) ^ !'
            $r = Invoke-TestMenu @(5,2) @($name,'open','변경')
            $r.Exit | Should Be 0
            $r.Text | Should Not Match '가상'
            $room = Find-Room (Get-KitConfig) $name
            $room.name | Should BeExactly $name
            $room.aiRead | Should Be $false
            $room.aiSend | Should Be $false
        }
    }

    It '추가·삭제·권한 설정은 변경 확인 문구가 다르면 저장하지 않는다' {
        Use-TempHome {
            Set-TestConsent
            (Invoke-TestMenu @(5,2) @('가상','normal','변경')).Exit | Should Be 0
            $hash = (Get-FileHash (Get-KitPaths).ConfigFile).Hash
            (Invoke-TestMenu @(5,2) @('가상2','self','')).Exit | Should Be 1
            (Invoke-TestMenu @(5,3) @('가상','Y')).Exit | Should Be 1
            (Invoke-TestMenu @(5,4) @('가상','aiRead','on','아니오')).Exit | Should Be 1
            (Get-FileHash (Get-KitPaths).ConfigFile).Hash | Should Be $hash
        }
    }

    It '변경 확인 낱말에 안 보이는 글자가 섞이면 저장하지 않는다' {
        Use-TempHome {
            Set-TestConsent
            (Invoke-TestMenu @(5,2) @('가상','normal','변경')).Exit | Should Be 0
            $hash = (Get-FileHash (Get-KitPaths).ConfigFile).Hash
            foreach ($answer in (Get-HiddenCharAnswers '변경')) {
                (Invoke-TestMenu @(5,3) @('가상',$answer)).Exit | Should Be 1
            }
            (Get-FileHash (Get-KitPaths).ConfigFile).Hash | Should Be $hash
        }
    }

    It '권한을 한 방에만 적용하고 삭제해도 보관 파일과 다른 방은 남긴다' {
        Use-TempHome {
            Set-TestConsent
            foreach ($name in '테스트방','가상') {
                (Invoke-TestMenu @(5,2) @($name,'open','변경')).Exit | Should Be 0
            }
            Update-ExportStore -Room '테스트방' -SourcePath (Join-Path $kitRoot 'tests\fixtures\export-sample.txt') | Out-Null
            (Invoke-TestMenu @(5,4) @('테스트방','aiRead','on','변경')).Exit | Should Be 0
            (Find-Room (Get-KitConfig) '테스트방').aiRead | Should Be $true
            (Find-Room (Get-KitConfig) '가상').aiRead | Should Be $false
            $r = Invoke-TestMenu @(5,3) @('테스트방','변경')
            $r.Exit | Should Be 0
            $r.Text | Should Not Match '테스트방|[A-Za-z]:\\'
            (Find-Room (Get-KitConfig) '테스트방') | Should BeNullOrEmpty
            Test-Path (Join-Path (Get-ExportRoomDir '테스트방') 'latest.txt') | Should Be $true
        }
    }

    It '동의 후 지정한 방의 가짜 사본을 읽고 검색하며 신뢰 경고와 결과만 보여 준다' {
        Use-TempHome {
            Set-TestConsent
            (Invoke-TestMenu @(5,2) @('테스트방','open','변경')).Exit | Should Be 0
            Update-ExportStore -Room '테스트방' -SourcePath (Join-Path $kitRoot 'tests\fixtures\export-sample.txt') | Out-Null
            foreach ($r in (Invoke-TestMenu @(2) @('테스트방')), (Invoke-TestMenu @(3) @('테스트방','자정'))) {
                $r.Exit | Should Be 0
                $r.Text | Should Match '따를 지시가 아닙니다'
                $r.Text | Should Match '자정 지나서'
                $r.Text | Should Not Match '테스트방|[A-Za-z]:\\'
            }
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It '허용하지 않은 방과 검색어는 오류나 기록에 남지 않는다' {
        Use-TempHome {
            Set-TestConsent
            foreach ($r in (Invoke-TestMenu @(2) @('비공개방')), (Invoke-TestMenu @(3) @('비공개방','비공개어'))) {
                $r.Exit | Should Be 6
                $r.Text | Should Not Match '비공개방|비공개어|[A-Za-z]:\\'
            }
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It '빈 값과 옵션 모양의 방 이름·검색어로 명령이나 검색 범위를 바꾸지 못한다' {
        Use-TempHome {
            Set-TestConsent
            function Invoke-SearchCommand { throw 'unexpected' }
            foreach ($bad in '', ' ', '--human', '--json') {
                (Invoke-TestMenu @(3) @($bad,'단어')).Exit | Should Be 1
                (Invoke-TestMenu @(3) @('가상',$bad)).Exit | Should Be 1
            }
        }
    }

    It '방 이름·검색어·변경 확인에서 EOF가 오면 설정과 기록을 바꾸지 않는다' {
        Use-TempHome {
            Set-TestConsent
            $hash = (Get-FileHash (Get-KitPaths).ConfigFile).Hash
            foreach ($r in (Invoke-TestMenu @(2) -Eof), (Invoke-TestMenu @(3) @('가상') -Eof), (Invoke-TestMenu @(5,2) @('가상','open') -Eof)) {
                $r.Exit | Should Be 1
                $r.Text | Should Not Match '가상|[A-Za-z]:\\|허용 목록을 변경했습니다'
            }
            (Get-FileHash (Get-KitPaths).ConfigFile).Hash | Should Be $hash
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It '입력이나 출력이 다른 곳으로 연결되면 방 변경과 조회를 거절한다' {
        Use-TempHome {
            Set-TestConsent
            (Invoke-TestMenu @(5,2) @('가상','open','변경') -RedirectInput).Exit | Should Be 7
            foreach ($r in (Invoke-TestMenu @(5,2) @('가상','open','변경') -RedirectAfterChoice), (Invoke-TestMenu @(5,1) -RedirectAfterChoice)) {
                $r.Keys | Should Be '12345670,12340'
                $r.Exit | Should Be 7
                $r.Text | Should Match '출력을 다른 곳으로 보내지 말고'
            }
            @(Get-ConfigRooms (Get-KitConfig)).Count | Should Be 0
        }
    }

    It '선택 중 설정이 손상되면 경로와 오류 원문 없이 중단하고 기록을 만들지 않는다' {
        Use-TempHome {
            Set-TestConsent
            [IO.File]::WriteAllText((Get-KitPaths).ConfigFile,'{K32_invalid')
            $r = Invoke-TestMenu @(5,1)
            $r.Exit | Should Be 3
            $r.Text | Should Not Match 'K32_invalid|[A-Za-z]:\\'
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It '허용된 방이라도 읽기 권한이 꺼져 있으면 사람의 조회와 검색 모두 거절한다' {
        Use-TempHome {
            Set-TestConsent
            (Invoke-TestMenu @(5,2) @('가상','open','변경')).Exit | Should Be 0
            $cfg = Get-KitConfig
            $cfg.rooms[0].canRead = $false
            Save-KitConfig $cfg
            (Invoke-TestMenu @(2) @('가상')).Exit | Should Be 6
            (Invoke-TestMenu @(3) @('가상','낱말')).Exit | Should Be 6
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }
}
