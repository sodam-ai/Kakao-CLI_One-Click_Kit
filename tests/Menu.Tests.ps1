$libs = @('Menu')
. (Join-Path $PSScriptRoot '_Load.ps1')

# 키를 보내지 않고 choice가 돌려주는 위치와 요청된 키 순서를 대조한다.
function Invoke-TestMenu([int[]]$Positions) {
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
        $screen | Should Match '선택만'
        $items = [regex]::Matches($screen, '(?m)^([0-9])\. [가-힣 ]+ \(([a-z]+)\)')
        (($items | ForEach-Object { $_.Groups[1].Value + $_.Groups[2].Value }) -join ',') | Should Be '1send,2read,3search,4export,5rooms,6status'
        $screen | Should Match '7\. 더 보기'
        $screen | Should Match '0\. 종료'
        $screen | Should Not Match '로그인됨|검증됨'
    }

    It '더 보기 화면은 한 문자열로 다섯 항목과 뒤로를 표시한다' {
        $screen = Show-MoreMenu
        ($screen -is [string]) | Should Be $true
        $items = [regex]::Matches($screen, '(?m)^([0-9])\. [가-힣 ]+ \(([a-z]+)\)')
        (($items | ForEach-Object { $_.Groups[1].Value + $_.Groups[2].Value }) -join ',') | Should Be '1version,2update,3help,4login,5uninstall'
        $screen | Should Match '0\. 뒤로'
    }

    It '첫 화면 여덟 번째 위치는 숫자 0으로 종료한다' {
        $r = Invoke-TestMenu @(8)
        $r.Keys | Should Be '12345670'
        $r.Exit | Should Be 0
        $r.Text | Should Not Match '선택한 항목'
    }

    It '더 보기 여섯 번째 위치는 숫자 0으로 돌아가 다시 첫 화면을 받는다' {
        $r = Invoke-TestMenu @(7,6,8)
        $r.Keys | Should Be '12345670,123450,12345670'
        $r.Exit | Should Be 0
        $r.Text | Should Not Match '선택한 항목'
    }

    It '뒤로를 거친 뒤에도 같은 번호는 첫 화면 항목으로 처리한다' {
        $r = Invoke-TestMenu @(7,6,7,6,3)
        $r.Exit | Should Be 0
        $r.Text | Should Match '선택한 항목.*\(search\)'
    }

    It '보내기는 잠금 표시만 하고 방이나 본문을 묻지 않는다' {
        $r = Invoke-TestMenu @(1)
        $r.Keys | Should Be '12345670'
        $r.Exit | Should Be 0
        $r.Text | Should Match '선택한 항목.*\(send\).*잠김'
        $r.Text | Should Not Match '방 이름|본문|받는 사람'
    }

    It '첫 화면 나머지 항목은 선택 결과만 한 번 보여 준다' {
        $names = 'read','search','export','rooms','status'
        foreach ($n in 2..6) {
            $r = Invoke-TestMenu @($n)
            $r.Exit | Should Be 0
            $r.Keys | Should Be '12345670'
            $r.Text | Should Match ('선택한 항목.*\(' + $names[$n-2] + '\)')
            ([regex]::Matches($r.Text,'선택한 항목')).Count | Should Be 1
        }
    }

    It '더 보기 항목은 첫 화면과 구별하고 실행하지 않는다' {
        $names = 'version','update','help','login','uninstall'
        foreach ($n in 1..5) {
            $r = Invoke-TestMenu @(7,$n)
            $r.Keys | Should Be '12345670,123450'
            $r.Exit | Should Be 0
            $r.Text | Should Match ('선택한 항목.*\(' + $names[$n-1] + '\)')
            $r.Text | Should Not Match '카카오톡 키트 사용법|1\.0\.0'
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
        (Invoke-TestMenu @(7,7)).Exit | Should Be 3
    }

    It '입력 부품 예외는 원문 없이 중단한다' {
        $r = @(Invoke-MenuCommand -ReadChoice { throw 'K27_fixture' } 6>&1)
        $r[-1] | Should Be 3
        ($r -join '') | Should Not Match 'K27_fixture|선택한 항목'
    }

    It '메뉴에 명령 실행이나 권한 변경 경로가 없다' {
        $src = [IO.File]::ReadAllText((Join-Path $kitLibDir 'Menu.ps1'))
        $src | Should Not Match 'Invoke-(?!MenuCommand)\w+Command|Start-Process|Read-Host|Set-Kit|SendInput|Invoke-Expression'
    }
}
