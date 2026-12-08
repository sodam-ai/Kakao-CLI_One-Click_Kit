$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Config', 'Log')
. (Join-Path $here '_Load.ps1')
$precheckPath = Join-Path $kitRoot 'tools\Precheck-Export.ps1'
. $precheckPath

# export 를 사람이 처음 실행하기 전의 읽기 전용 사전 점검 도구. 가짜 창 목록·사실 묶음으로만 시험한다(카카오톡을 읽지 않는다).
$secretRoom = '비밀시험방'
function New-CWin([long]$Hwnd, [string]$Title, [string]$Class = 'EVA_Window_Dblclk') { [pscustomobject]@{ Hwnd = $Hwnd; Title = $Title; Class = $Class; ProcessName = 'KakaoTalk' } }
function New-CFacts([hashtable]$Override = @{}) {
    $f = @{ Windows = @((New-CWin 1 '카카오톡')); DataDirOk = $true; ConsentOk = $true; RoomAllowed = $true; Mode = 'readonly'; ReceivedCount = 42 }
    foreach ($k in $Override.Keys) { $f[$k] = $Override[$k] }
    return $f
}
function Get-CBlocked($items) { return @($items | Where-Object { $_.Kind -ceq 'must' -and -not $_.Ok }).Count }

Describe 'Precheck-Export: 통과와 중단 판정' {
    It '조건이 모두 맞으면 막힌 항목이 없고, 결과 줄이 "모두 통과"를 알린다' {
        $items = Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts)
        Get-CBlocked $items | Should Be 0
        $lines = @(Format-ExportPrecheck -Items $items)
        $lines[$lines.Count - 1] | Should Match '모두 통과'
        (@($items | Where-Object { $_.Kind -ceq 'must' }).Count) | Should Be 6
    }
    It '카카오톡 메인 창이 없거나(0) 둘 이상(2)이면 막는다' {
        Get-CBlocked (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ Windows = @() })) | Should Be 1
        Get-CBlocked (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ Windows = @((New-CWin 1 '카카오톡'), (New-CWin 5 '카카오톡')) })) | Should Be 1
    }
    It '점검할 방의 창이 이미 열려 있으면 막는다(제목이 같은 창이 하나라도 있으면)' {
        $w = @((New-CWin 1 '카카오톡'), (New-CWin 2 $secretRoom))
        Get-CBlocked (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ Windows = $w })) | Should Be 1
    }
    It '다른 방의 창이 열려 있는 것은 막지 않는다' {
        $w = @((New-CWin 1 '카카오톡'), (New-CWin 3 '다른방'))
        Get-CBlocked (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ Windows = $w })) | Should Be 0
    }
    It '"다른 이름으로 저장" 창이 떠 있으면 막는다' {
        $w = @((New-CWin 1 '카카오톡'), (New-CWin 9 '다른 이름으로 저장' '#32770'))
        Get-CBlocked (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ Windows = $w })) | Should Be 1
    }
    It '데이터 폴더·사용 동의·방 허용이 하나라도 거짓이면 각각 막는다' {
        foreach ($k in 'DataDirOk', 'ConsentOk', 'RoomAllowed') {
            Get-CBlocked (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ $k = $false })) | Should Be 1
        }
        Get-CBlocked (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ DataDirOk = $false; ConsentOk = $false; RoomAllowed = $false; Windows = @() })) | Should Be 4
    }
    It '막히면 결과 줄이 "아직 실행하지 마세요"와 막힌 개수를 알리고, 중단 줄에 해결 방법이 붙는다' {
        $lines = @(Format-ExportPrecheck -Items (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ RoomAllowed = $false })))
        $lines[$lines.Count - 1] | Should Match '아직 실행하지 마세요.*1개'
        (@($lines | Where-Object { $_ -like '[[]중단[]]*->*' }).Count) | Should Be 1
    }
    It '시험 완료 버전이 아니면 y 질문이 정상이라고 알리고, 완료 버전이면 그렇게 알린다(둘 다 막지 않는다)' {
        $a = @(Format-ExportPrecheck -Items (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ Mode = 'readonly' })))
        (@($a | Where-Object { $_ -match '목록에 없습니다.*y' }).Count) | Should Be 1
        $b = @(Format-ExportPrecheck -Items (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ Mode = 'full' })))
        (@($b | Where-Object { $_ -match '목록에 있습니다' }).Count) | Should Be 1
    }
    It '받은 파일 수는 알 수 있을 때만 알리고(모르면 -1 이라 줄 없음), 사람 확인 줄은 항상 있다' {
        $x = @(Format-ExportPrecheck -Items (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ ReceivedCount = -1 })))
        (@($x | Where-Object { $_ -match '받은 파일' }).Count) | Should Be 0
        (@($x | Where-Object { $_ -like '[[]사람 확인[]]*' }).Count) | Should Be 1
        $y = @(Format-ExportPrecheck -Items (Get-ExportPrecheck -Room $secretRoom -Facts (New-CFacts @{ ReceivedCount = 7 })))
        (@($y | Where-Object { $_ -match '받은 파일.*7개' }).Count) | Should Be 1
    }
}

Describe 'Precheck-Export: 이름을 내지 않고, 읽기만 한다' {
    It '출력 어디에도 방 이름과 창 제목이 나오지 않는다(막힌 경우 포함)' {
        $w = @((New-CWin 1 '카카오톡'), (New-CWin 2 $secretRoom), (New-CWin 3 '다른비밀창'), (New-CWin 9 '다른 이름으로 저장' '#32770'))
        foreach ($facts in @((New-CFacts), (New-CFacts @{ Windows = $w; RoomAllowed = $false }))) {
            $text = (@(Format-ExportPrecheck -Items (Get-ExportPrecheck -Room $secretRoom -Facts $facts)) -join "`n")
            $text | Should Not Match $secretRoom
            $text | Should Not Match '다른비밀창'
        }
    }
    It '소스에 키·클릭·창 조작·클립보드·설정이나 파일 쓰기·방 등록 호출이 없고, 방 이름은 물음으로 받는다' {
        $s = [System.IO.File]::ReadAllText($precheckPath, (New-Object System.Text.UTF8Encoding($false)))
        $s | Should Not Match '(?i)Send-KeyCombo|SendCombo|SendInput|SendKeys|ClickAt|RelClick|SetForeground|PostClose|PostMessage|SendMessage|Close-KakaoWindow|Close-KitOpenedWindow|Open-KakaoRoom|Invoke-ExportCommand|Export-KakaoRoomMessages|Clipboard|WriteAll|AppendAll|Set-Content|Out-File|Add-Content|Remove-Item|Start-Process|Save-KitConfig|Add-AllowedRoom|Set-KitConsent|Enter-KitLock|Write-KitLog'
        $s | Should Match 'Read-Host'
        $s | Should Not Match '(?i)param\(\s*\[string\]\$Room'
    }
}