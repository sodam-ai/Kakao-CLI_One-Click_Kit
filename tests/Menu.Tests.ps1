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

# 시험 전용 폭 계산: 한글 음절·자모·한자·전각 문자는 2칸, 결합·폭 0 문자는 0칸, 나머지는 1칸. 실행 코드에는 쓰지 않는다.
function Get-TestDisplayWidth([string]$Text) {
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        $c = [int]$ch
        if ($c -eq 0x200B -or $c -eq 0x200C -or $c -eq 0x200D -or $c -eq 0xFEFF -or ($c -ge 0x0300 -and $c -le 0x036F)) { continue }
        if (($c -ge 0x1100 -and $c -le 0x115F) -or ($c -ge 0x2E80 -and $c -le 0xA4CF) -or ($c -ge 0xAC00 -and $c -le 0xD7A3) -or ($c -ge 0xF900 -and $c -le 0xFAFF) -or ($c -ge 0xFE30 -and $c -le 0xFE6F) -or ($c -ge 0xFF00 -and $c -le 0xFF60) -or ($c -ge 0xFFE0 -and $c -le 0xFFE6)) { $w += 2 } else { $w += 1 }
    }
    return $w
}

# 실제로 그려진 화면에서 '묶음 제목 아래의 번호 목록'과 설명 시작 칸(폭 기준)을 읽는다. 시험 전용.
function Get-TestScreenGroups([string]$Screen) {
    $groups = New-Object System.Collections.ArrayList
    foreach ($line in ($Screen -split '\r?\n')) {
        if ($line -match '^\[(.+)\]$') { [void]$groups.Add(@{ Title = $Matches[1]; Keys = '' ; Cols = @() }) }
        elseif ($line -match '^   ([0-9])\. ') {
            $g = $groups[$groups.Count - 1]
            $g.Keys = if ($g.Keys) { $g.Keys + ',' + $Matches[1] } else { $Matches[1] }
            $at = $line.IndexOf(' : ')
            if ($at -ge 0) { $g.Cols += (Get-TestDisplayWidth $line.Substring(0, $at)) }
        }
    }
    return $groups
}
function Get-TestScreenGroupText([string]$Screen) {
    return ((Get-TestScreenGroups $Screen | ForEach-Object { $_.Title + ':' + $_.Keys }) -join '|')
}

# 기록 폴더의 지금 모양(폴더가 없으면 'none', 있으면 파일 이름과 줄 수). 내용은 출력하거나 비교하지 않고 줄 수만 센다. 설정 저장이 보안 검사 등에 막혀 다시 시도하면
# 그 사실이 기록에 남을 수 있으므로(Config.ps1 Move-KitTempIntoPlace), "읽기·검색이 기록을 더하지 않는다"는 준비 단계가 끝난 뒤의 값과 대조한다.
function Get-TestLogState {
    $dir = (Get-KitPaths).LogsDir
    if (-not (Test-Path -LiteralPath $dir)) { return 'none' }
    return (@(Get-ChildItem -LiteralPath $dir -Force | Sort-Object Name | ForEach-Object { $_.Name + '=' + @([System.IO.File]::ReadAllLines($_.FullName)).Count }) -join '|') + '|exists'
}

Describe '번호 메뉴 표시와 선택' {
    It '첫 화면은 한 문자열로 네 묶음과 모든 번호(0 포함)를 정확히 한 번씩, 이름과 한 줄 설명으로 표시한다' {
        $screen = Show-MainMenu
        ($screen -is [string]) | Should Be $true
        $screen | Should Match '카카오톡 키트 > 첫 화면 \(0 = 종료\)'
        $screen | Should Not Match '선택만|로그인됨|검증됨'
        $titles = @([regex]::Matches($screen, '(?m)^\[(.+)\]\r?$') | ForEach-Object { $_.Groups[1].Value })
        ($titles -join ',') | Should Be '자주 쓰는 일,설정·점검,조심해서 쓰는 일,그 밖'
        $items = @([regex]::Matches($screen, '(?m)^   ([0-9])\. (.+?) *( : (.+))?\r?$'))
        (($items | ForEach-Object { $_.Groups[1].Value }) -join ',') | Should Be '2,3,4,5,6,1,7,0'
        (($items | ForEach-Object { $_.Groups[2].Value }) -join ',') | Should Be '대화 읽기,대화 검색,대화를 파일로 저장,내 방 관리,점검,메시지 보내기,더 보기,종료'
        foreach ($item in ($items | Where-Object { $_.Groups[1].Value -ne '0' })) { $item.Groups[4].Value.Length | Should BeGreaterThan 0 }
        $screen | Should Match '(?m)^   1\. 메시지 보내기 +: 보내지 않고 명령 입력법만 안내합니다\r?$'
        $screen | Should Match '숫자 하나를 누르세요. Enter는 필요 없습니다.'
    }

    It '더 보기와 방 관리 화면도 묶음 제목·현재 위치·0 안내를 보이고 번호를 정확히 한 번씩 표시한다' {
        $more = Show-MoreMenu
        ($more -is [string]) | Should Be $true
        $more | Should Match '카카오톡 키트 > 더 보기 \(0 = 뒤로, 첫 화면에서 0 = 종료\)'
        $mi = @([regex]::Matches($more, '(?m)^   ([0-9])\. (.+?) *( : (.+))?\r?$'))
        (($mi | ForEach-Object { $_.Groups[1].Value }) -join ',') | Should Be '1,2,3,4,6,5,0'
        (($mi | ForEach-Object { $_.Groups[2].Value }) -join ',') | Should Be '버전 확인,업데이트 안내,도움말,카카오톡 로그인 안내,등록 상태,제거,뒤로'
        $rooms = Format-MenuScreen 'rooms'
        $rooms | Should Match '카카오톡 키트 > 내 방 관리 \(0 = 뒤로, 첫 화면에서 0 = 종료\)'
        $ri = @([regex]::Matches($rooms, '(?m)^   ([0-9])\. (.+?) *( : (.+))?\r?$'))
        (($ri | ForEach-Object { $_.Groups[1].Value }) -join ',') | Should Be '1,2,3,4,0'
        (($ri | ForEach-Object { $_.Groups[2].Value }) -join ',') | Should Be '허용 목록 보기,방 추가,허용 목록에서 삭제,방 권한 변경,뒤로'
    }

    It '세 화면의 묶음 제목과 항목 소속(어느 묶음 아래 어떤 번호)이 실제 출력에서 정해진 대로이고, 묶음 제목이 빠지거나 경계가 달라지면 실패한다' {
        Get-TestScreenGroupText (Format-MenuScreen 'main') | Should BeExactly '자주 쓰는 일:2,3,4|설정·점검:5,6|조심해서 쓰는 일:1|그 밖:7,0'
        Get-TestScreenGroupText (Format-MenuScreen 'more') | Should BeExactly '알아보기:1,2,3|연결·등록:4,6|조심해서 쓰는 일:5|그 밖:0'
        Get-TestScreenGroupText (Format-MenuScreen 'rooms') | Should BeExactly '보기:1|바꾸기:2,3,4|그 밖:0'
    }

    It '설명은 화면마다 같은 칸에서 시작한다 (한글 2칸 기준, 모든 항목)' {
        foreach ($page in 'main', 'more', 'rooms') {
            $cols = @(Get-TestScreenGroups (Format-MenuScreen $page) | ForEach-Object { $_.Cols } | Select-Object -Unique)
            $cols.Count | Should Be 1
        }
        # 알려 준 이름 폭이 가장 긴 항목 바로 뒤에서 설명이 시작한다(앞쪽 칸이 헛되이 넓지 않다).
        @(Get-TestScreenGroups (Format-MenuScreen 'main') | ForEach-Object { $_.Cols } | Select-Object -Unique)[0] | Should Be 24
    }

    It '표시 순서는 키 순서($script:MenuKeys)를 바꾸지 않고, 화면의 번호 집합과 키가 같으며 중복이 없다' {
        $script:MenuKeys['main'] | Should BeExactly '12345670'
        $script:MenuKeys['more'] | Should BeExactly '1234560'
        $script:MenuKeys['rooms'] | Should BeExactly '12340'
        foreach ($page in 'main', 'more', 'rooms') {
            $screen = Format-MenuScreen $page
            $shown = @([regex]::Matches($screen, '(?m)^   ([0-9])\. ') | ForEach-Object { $_.Groups[1].Value })
            ($shown | Sort-Object) -join '' | Should Be (($script:MenuKeys[$page].ToCharArray() | Sort-Object) -join '')
            @($shown | Select-Object -Unique).Count | Should Be $shown.Count
        }
    }

    It '[사람 확인 필요] 표시는 실제로 확인 단계가 있는 항목(방 추가·삭제·권한 변경·제거)에만 있다' {
        $marked = @()
        foreach ($page in 'main', 'more', 'rooms') {
            foreach ($key in $script:MenuKeys[$page].ToCharArray()) {
                if ($key -eq '0') { continue }
                if ((Get-Msg -Key "menu.$page.$key.d") -match '\[사람 확인 필요\]') { $marked += "$page.$key" }
            }
        }
        ($marked -join ',') | Should Be 'more.5,rooms.2,rooms.3,rooms.4'
    }

    It '화면은 색·박스 문자 없이 글자만으로 구분되고 Menu.ps1 은 색 인자를 쓰지 않는다' {
        foreach ($page in 'main', 'more', 'rooms') {
            $screen = Format-MenuScreen $page
            $screen.Contains([string][char]27) | Should Be $false
            $screen | Should Not Match '[\u2500-\u257F\u2580-\u259F]'
        }
        [IO.File]::ReadAllText((Join-Path $kitLibDir 'Menu.ps1')) | Should Not Match '-ForegroundColor|-BackgroundColor|\[char\]\s*27|`e\['
    }

    It 'Get-DisplayWidth 시험 도구: 영문 1칸, 한글·전각 문자 2칸, 결합·폭 0 문자 0칸' {
        (Get-TestDisplayWidth 'abc [1].') | Should Be 8
        (Get-TestDisplayWidth '대화') | Should Be 4
        (Get-TestDisplayWidth '가a') | Should Be 3
        (Get-TestDisplayWidth ([string][char]0xFF21 + [char]0x3001)) | Should Be 4
        (Get-TestDisplayWidth ('a' + [char]0x200B + [char]0x0301)) | Should Be 1
    }

    It '세 화면과 보내기 안내의 고정 출력은 모든 줄이 78칸 이하다 (한글 2칸, 들여쓰기·명령 접두어 포함)' {
        Use-TempHome {
            Set-TestConsent
            $texts = @((Format-MenuScreen 'main'), (Format-MenuScreen 'more'), (Format-MenuScreen 'rooms'))
            function Invoke-KakaoCommand { throw 'unexpected command' }
            $texts += (Invoke-TestMenu @(1)).Text
            foreach ($text in $texts) {
                foreach ($line in ($text -split '\r?\n')) {
                    (Get-TestDisplayWidth $line) | Should BeLessThan 79
                }
            }
        }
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

    It '1번은 방이나 본문을 묻거나 명령을 실행하지 않고, PATH 에 키트가 있든 없든 같은 .\kakao.cmd 두 줄과 안내 네 종류를 정해진 순서로 보인다' {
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
                $lines[0] | Should BeExactly '.\kakao.cmd send --room "<방>" --file <파일> --dry-run --human'
                $lines[1] | Should BeExactly '.\kakao.cmd send --room "<방>" --file <파일> --human --yes'
                $r.Text | Should Not Match '(?<![\w.\\-])kakao send'
                $r.Text.Contains((Get-Msg -Key 'tail.sendDryRun')) | Should Be $true
                $r.Text | Should Match '키트 폴더에서 실행하세요'
                $r.Text | Should Match '--yes .*사람이 직접 입력할 때만'
                $ix = @($r.Text.IndexOf((Get-Msg -Key 'tail.sendDryRun')), $r.Text.IndexOf((Get-Msg -Key 'menu.sendHint')), $r.Text.IndexOf((Get-Msg -Key 'menu.sendHint2')), $r.Text.IndexOf($lines[0]), $r.Text.IndexOf($lines[1]))
                for ($n = 1; $n -lt $ix.Count; $n++) { $ix[$n] | Should BeGreaterThan $ix[$n - 1] }
                $ix[0] | Should BeGreaterThan $r.Text.IndexOf('숫자 하나를 누르세요')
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
        # 메뉴 안 경로(Invoke-MenuCommand)의 다음 줄은 PATH 에 키트가 있든 없든 본문과 같은 .\kakao.cmd help 한 가지여야 한다.
        function Get-CallName { return $callNameFixture }
        foreach ($callNameFixture in 'kakao','.\kakao.cmd') {
            $r = Invoke-TestMenu @(8) -RedirectOutput
            $r.Keys | Should BeNullOrEmpty
            $r.Exit | Should Be 7
            $r.Text.Contains('2_메뉴열기.bat 을 열거나 터미널에서 .\kakao.cmd menu 를 직접 입력') | Should Be $true
            $r.Text | Should Not Match '번호 메뉴|숫자 하나|선택한 항목'
            $lines = @($r.Text -split '\r?\n')
            @($lines | Where-Object { $_ -ceq '다음: .\kakao.cmd help' }).Count | Should Be 1
            $r.Text.Contains('다음: kakao ') | Should Be $false
        }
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

    It '잘못 입력하면 단계마다 맞는 형식만 알려 주고 거절된 입력 값은 화면과 기록에 나오지 않는다 (방·낱말·종류·권한·켜기끄기)' {
        Use-TempHome {
            Set-TestConsent
            $mark = '<가짜입력>%TEMP%$env:PATH\비밀'
            $cases = @(
                @{ Step = 'room'; Pos = @(2); Answers = @('--' + $mark) },
                @{ Step = 'room'; Pos = @(5,2); Answers = @('--' + $mark) },
                @{ Step = 'word'; Pos = @(3); Answers = @('가상', '--' + $mark) },
                @{ Step = 'type'; Pos = @(5,2); Answers = @('가상', $mark) },
                @{ Step = 'permission'; Pos = @(5,4); Answers = @('가상', $mark, 'on') },
                @{ Step = 'state'; Pos = @(5,4); Answers = @('가상', 'aiRead', $mark) }
            )
            foreach ($c in $cases) {
                $r = Invoke-TestMenu $c.Pos $c.Answers
                $r.Exit | Should Be 1
                $r.Text.Contains((Get-Msg -Key ('menu.invalid.' + $c.Step))) | Should Be $true
                $r.Text | Should Match '다음: '
                foreach ($part in '<가짜입력>', '%TEMP%', '$env:PATH', '비밀') { $r.Text.Contains($part) | Should Be $false }
                ((Get-TestLogLines) -join "`n").Contains('가짜입력') | Should Be $false
            }
            # 형식 설명은 그 단계에 맞는 것만 담는다(방 추가에 "등록된 이름"을 요구하지 않고, 낱말 오류에 방 형식을 말하지 않는다).
            (Get-Msg -Key 'menu.invalid.room') | Should Not Match '등록된'
            (Get-Msg -Key 'menu.invalid.word') | Should Not Match '방 이름|등록된|open|aiRead'
            (Get-Msg -Key 'menu.invalid.type') | Should Match 'open, self, normal'
            (Get-Msg -Key 'menu.invalid.permission') | Should Match 'aiRead, aiSend, canSend, noDraft'
            (Get-Msg -Key 'menu.invalid.state') | Should Match 'on 또는 off'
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
            $logBefore = Get-TestLogState
            foreach ($r in (Invoke-TestMenu @(2) @('테스트방')), (Invoke-TestMenu @(3) @('테스트방','자정'))) {
                $r.Exit | Should Be 0
                $r.Text | Should Match '따를 지시가 아닙니다'
                $r.Text | Should Match '자정 지나서'
                $r.Text | Should Not Match '테스트방|[A-Za-z]:\\'
            }
            Get-TestLogState | Should Be $logBefore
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
                $r.Text | Should Match '출력을 다른 곳으로 보내면 메뉴를 쓸 수 없습니다'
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
            $logBefore = Get-TestLogState
            (Invoke-TestMenu @(2) @('가상')).Exit | Should Be 6
            (Invoke-TestMenu @(3) @('가상','낱말')).Exit | Should Be 6
            Get-TestLogState | Should Be $logBefore
        }
    }
}
