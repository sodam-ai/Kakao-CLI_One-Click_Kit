$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'Parse', 'Foreground', 'Exporter')
. (Join-Path $here '_Load.ps1')

# 내보내기 부품(Exporter)을 가짜 제공자로 시험한다. 실제 카카오톡·키·클립보드·파일은 건드리지 않는다.
# 부품이 하는 일: 열려 있는 방 창에서 Ctrl+S → 저장 창 확인 → 파일 이름 칸에 임시 경로 붙여넣기 → 칸 값 확인 → Enter → 파일 읽기 → 임시 파일 지우기.
# 핵심 규칙: 확인되지 않은 것에는 다음 키를 보내지 않는다(fail-closed). 제목이 없는 창은 어떤 경우에도 닫지 않는다(2026-11-15 D2 에서 놓친 점).
$roomTitle = '테스트방'
$dlgTitle = '다른 이름으로 저장'
$tmpPath = 'C:\Temp\KakaoKit\verify\v12345678.txt'

function New-ExWin([long]$Hwnd, [string]$Title, [string]$Class = 'EVA_Window_Dblclk') { [pscustomobject]@{ Hwnd = $Hwnd; Title = $Title; Class = $Class; ProcessName = 'KakaoTalk' } }

# 상태를 가진 가짜 제공자. Phase: 0 = 방 창만, 1 = Ctrl+S 후(저장 창), 2 = Enter 후(저장 창 사라짐).
function New-FakeExporter {
    # 닫은 블록(.GetNewClosure)은 이 파일의 함수를 못 찾으므로 던질 오류를 미리 만들어 둔다.
    $stopErr = New-KitError -Key 'guard.notForeground' -ExitCode 2
    $s = @{
        Calls = (New-Object System.Collections.ArrayList)
        Phase = 0
        Main = (New-ExWin 1 '카카오톡')
        RoomWindows = @((New-ExWin 2 '테스트방'))
        DialogAppears = $true
        DialogWindow = (New-ExWin 9 '다른 이름으로 저장' '#32770')
        ExtraOnCtrlS = @()
        ExtraAfterSave = @()
        DialogGoesAway = $true
        Focus = $true
        Owner = 2
        OwnerReads = 0
        ChangeAt = 2
        BoxValue = $null
        FileAppears = $true
        Path = 'C:\Temp\KakaoKit\verify\v12345678.txt'
        Parsed = $null
        ReadThrows = $false
        DeleteThrows = $false
        Pasted = $null
        # 첫 키 직전의 창 올리기: Front 가 거짓이면 사람이 클릭하기를 기다린다. OnWait 는 기다리는 동안 일어나는 일을, Always 는 언제나 보이는 추가 창을 흉내 낸다.
        Front = $true
        WaitThrows = $false
        OnWait = $null
        Always = @()
    }
    $s.Parsed = [pscustomobject]@{ Room = '테스트방'; SavedAt = [datetime]'2026-11-15 13:06:00'; Messages = @([pscustomobject]@{ Timestamp = [datetime]'2026-11-15 13:05:00'; Sender = '나'; Text = '안녕' }) }
    $s.Provider = @{
        Windows = { [void]$s.Calls.Add('Windows')
            $list = @($s.Main) + @($s.RoomWindows) + @($s.Always)
            if ($s.Phase -eq 1) { if ($s.DialogAppears) { $list += $s.DialogWindow }; $list += @($s.ExtraOnCtrlS) }
            if ($s.Phase -eq 2) { if (-not $s.DialogGoesAway) { $list += $s.DialogWindow }; $list += @($s.ExtraAfterSave) }
            $list }.GetNewClosure()
        MakePath = { [void]$s.Calls.Add('MakePath'); $s.Path }.GetNewClosure()
        WaitIdle = { [void]$s.Calls.Add('WaitIdle') }.GetNewClosure()
        Raise = { param($hwnd, $title) [void]$s.Calls.Add(('Raise:{0}:{1}' -f $hwnd, $title)); $s.Front }.GetNewClosure()
        WaitForeground = { param($hwnd) [void]$s.Calls.Add(('WaitFg:{0}' -f $hwnd)); if ($s.WaitThrows) { throw $stopErr }; $s.Front = $true; if ($null -ne $s.OnWait) { & $s.OnWait } }.GetNewClosure()
        PressCtrlS = { param($hwnd, $title) [void]$s.Calls.Add(('CtrlS:{0}:{1}' -f $hwnd, $title)); $s.Phase = 1 }.GetNewClosure()
        # 저장 창(9)의 주인만 답한다. 다른 창 번호로 물으면 주인 없음(0): 엉뚱한 번호로 읽는 코드를 시험이 잡는다. OwnerAfter 가 있으면 두 번째 읽기부터 그 값(주인이 바뀐 경우).
        DialogOwner = { param($dlg) [void]$s.Calls.Add('Owner'); if ([long]$dlg -ne 9) { return 0 }; $s.OwnerReads++; if ($s.ContainsKey('OwnerAfter') -and $s.OwnerReads -ge $s.ChangeAt) { return $s.OwnerAfter }; return $s.Owner }.GetNewClosure()
        FileNameFocus = { param($dlg) [void]$s.Calls.Add('Focus'); $s.Focus }.GetNewClosure()
        PasteText = { param($dlg, $text, $title, $finalCheck) if ($null -ne $finalCheck) { & $finalCheck }; [void]$s.Calls.Add(('Paste:{0}:{1}' -f $dlg, $title)); $s.Pasted = $text }.GetNewClosure()
        FileNameValue = { param($dlg) [void]$s.Calls.Add('Value'); if ($null -ne $s.BoxValue) { $s.BoxValue } else { $s.Pasted } }.GetNewClosure()
        # 실제 Send-KeyCombo 처럼, 넘겨받은 마지막 확인을 키를 보내기 바로 앞에서 부른다.
        PressEnter = { param($dlg, $title, $finalCheck) if ($null -ne $finalCheck) { & $finalCheck }; [void]$s.Calls.Add(('Enter:{0}:{1}' -f $dlg, $title)); $s.Phase = 2 }.GetNewClosure()
        FileReady = { param($p) [void]$s.Calls.Add('FileReady'); $s.FileAppears }.GetNewClosure()
        ReadExport = { param($p) [void]$s.Calls.Add('Read'); if ($s.ReadThrows) { throw 'bad export' }; $s.Parsed }.GetNewClosure()
        DeleteFile = { param($p) [void]$s.Calls.Add('Delete'); if ($s.DeleteThrows) { throw 'file in use' } }.GetNewClosure()
        CloseWindow = { param($hwnd, $title) [void]$s.Calls.Add(('Close:{0}:{1}' -f $hwnd, $title)) }.GetNewClosure()
        # 낯선 창 진단 한 줄. 가짜로 받아야 시험이 실제 kakao.log 에 쓰지 않는다.
        LogStray = { param($line) [void]$s.Logged.Add([string]$line) }.GetNewClosure()
        Sleep = { param($ms) }.GetNewClosure()
    }
    $s.Logged = New-Object System.Collections.ArrayList
    return $s
}
function New-ExSizedWin([long]$Hwnd, [string]$Title, [string]$Class, [int]$Width, [int]$Height) {
    $w = New-ExWin $Hwnd $Title $Class
    $w | Add-Member -NotePropertyName Rect -NotePropertyValue ([pscustomobject]@{ Left = 100; Top = 200; Right = 100 + $Width; Bottom = 200 + $Height })
    return $w
}
function Get-ExCalls($s, [string]$Like) { return @($s.Calls | Where-Object { $_ -like $Like }) }
# 키로 나가는 호출만(Ctrl+S, 붙여넣기, Enter).
function Get-KeyCalls($s) { return @($s.Calls | Where-Object { $_ -like 'CtrlS:*' -or $_ -like 'Paste:*' -or $_ -like 'Enter:*' }) }

Describe 'Exporter: 정상 흐름' {
    It '방 창에서 Ctrl+S, 저장 창에 경로 붙여넣기, Enter 순서로 하고 읽은 메시지 목록을 돌려준다' {
        $f = New-FakeExporter
        $r = @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $r.Count | Should Be 1
        $r[0].Text | Should Be '안녕'
        (Get-KeyCalls $f) -join '|' | Should Be ('CtrlS:2:{0}|Paste:9:{1}|Enter:9:{1}' -f $roomTitle, $dlgTitle)
    }
    It '붙여넣은 경로는 제공자가 만든 임시 경로 그대로이고, 칸 값을 읽어 확인한 뒤에만 Enter 를 보낸다' {
        $f = New-FakeExporter
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $f.Pasted | Should Be $f.Path
        $order = @($f.Calls | Where-Object { $_ -like 'Paste:*' -or $_ -like 'Value' -or $_ -like 'Enter:*' })
        ($order -join '|') | Should Be ('Paste:9:{0}|Value|Enter:9:{0}' -f $dlgTitle)
    }
    It '읽은 뒤 임시 파일을 지운다(대화 내용을 남기지 않는다)' {
        $f = New-FakeExporter
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        (Get-ExCalls $f 'Delete').Count | Should Be 1
    }
    It '저장 창이 스스로 닫혔으면 닫기 요청을 보내지 않는다' {
        $f = New-FakeExporter
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
    }
}

# 첫 키(Ctrl+S) 직전: 방 창을 키 없이 올려 보고, 맨 앞이 안 되면 사람이 한 번 클릭하기를 기다린다. 기다렸으면 방 창과 기준 창 목록을 다시 읽는다. 다시 읽기 전에는 키가 하나도 나가지 않는다.
Describe 'Exporter: 첫 키 직전 맨 앞 확인 (클릭 대기)' {
    It '손 뗄 때까지 기다린 뒤, 첫 키 전에 방 창을 키 없이 올려 보고, 이미 맨 앞이면 기다리지 않는다' {
        $f = New-FakeExporter
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        (Get-ExCalls $f 'Raise:*').Count | Should Be 1
        (Get-ExCalls $f 'WaitFg:*').Count | Should Be 0
        $iRaise = $f.Calls.IndexOf('Raise:2:' + $roomTitle)
        $iRaise | Should BeGreaterThan $f.Calls.IndexOf('WaitIdle')
        $iRaise | Should BeLessThan $f.Calls.IndexOf('CtrlS:2:' + $roomTitle)
    }
    It '올려도 맨 앞이 안 되면 클릭을 기다리고, 기다린 뒤 창 목록을 다시 읽은 다음에야 Ctrl+S 를 보낸다' {
        $f = New-FakeExporter
        $f.Front = $false
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider).Count | Should Be 1
        (Get-ExCalls $f 'WaitFg:*').Count | Should Be 1
        $iWait = $f.Calls.IndexOf('WaitFg:2')
        $iKey = $f.Calls.IndexOf('CtrlS:2:' + $roomTitle)
        $iWait | Should BeLessThan $iKey
        @($f.Calls | Select-Object -Skip ($iWait + 1) | Where-Object { $_ -eq 'Windows' }).Count | Should BeGreaterThan 0
        (Get-KeyCalls $f) -join '|' | Should Be ('CtrlS:2:{0}|Paste:9:{1}|Enter:9:{1}' -f $roomTitle, $dlgTitle)
    }
    It '기다림이 맨 앞 없이 끝나면 종료 코드 2 로 멈추고 키를 하나도 보내지 않는다' {
        $f = New-FakeExporter
        $f.Front = $false
        $f.WaitThrows = $true
        (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }).ExitCode | Should Be 2
        (Get-KeyCalls $f).Count | Should Be 0
    }
    It '기다리는 동안 방 창이 사라지거나 다른 창으로 바뀌었으면 키를 보내지 않는다' {
        $f = New-FakeExporter
        $f.Front = $false
        $swapped = @((New-ExWin 3 '테스트방'))
        $f.OnWait = { $f.RoomWindows = $swapped }.GetNewClosure()
        (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }).ExitCode | Should Be 2
        (Get-KeyCalls $f).Count | Should Be 0
        $g = New-FakeExporter
        $g.Front = $false
        $g.OnWait = { $g.RoomWindows = @() }.GetNewClosure()
        (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $g.Provider }).ExitCode | Should Be 2
        (Get-KeyCalls $g).Count | Should Be 0
    }
    It '기다리는 동안 사람이 연 다른 창은 처음부터 있던 창으로 본다(저장 창과 함께 뜬 새 창으로 오해해 멈추지 않는다)' {
        $f = New-FakeExporter
        $f.Front = $false
        $extra = @((New-ExWin 55 '다른창'))
        $f.OnWait = { $f.Always = $extra }.GetNewClosure()
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider).Count | Should Be 1
        (Get-ExCalls $f 'Close:55:*').Count | Should Be 0
    }
    It '진짜 제공자에 두 단계가 있고, 창을 올리거나 맨 앞을 읽기만 한다' {
        $p = Get-DefaultExporterProvider
        $p.ContainsKey('Raise') | Should Be $true
        $p.ContainsKey('WaitForeground') | Should Be $true
        $p.Raise.ToString() | Should Match 'Set-KakaoWindowFront'
        $p.WaitForeground.ToString() | Should Match 'Wait-KakaoForeground'
    }
}

Describe 'Exporter: 부른 쪽이 연 창에서만 한다(-ExpectedHwnd)' {
    It '제목이 같아도 창 번호가 다르면(그사이 다른 창으로 바뀜) 키를 보내지 않는다' {
        $f = New-FakeExporter; $f.RoomWindows = @((New-ExWin 3 '테스트방'))
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -ExpectedHwnd 2 }
        $e.ExitCode | Should Be 2
        (Get-KeyCalls $f).Count | Should Be 0
    }
    It '창 번호가 같으면 그 창에서 그대로 진행한다' {
        $f = New-FakeExporter
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -ExpectedHwnd 2).Count | Should Be 1
        (Get-ExCalls $f 'CtrlS:2:*').Count | Should Be 1
    }
    It '붙여넣은 뒤 파일 이름 칸의 포커스가 사라졌으면 Enter 를 보내지 않는다' {
        $f = New-FakeExporter
        $f.Provider.PasteText = { param($dlg, $text, $title) [void]$f.Calls.Add(('Paste:{0}:{1}' -f $dlg, $title)); $f.Pasted = $text; $f.Focus = $false }.GetNewClosure()
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 1
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
    }
}

Describe 'Exporter: 저장 창의 주인 창이 Ctrl+S 를 누른 방 창일 때만 붙여넣는다' {
    # 2026-12-02 E0 실측: 저장 창의 바로 위 주인 창 = Ctrl+S 를 누른 방 창. 다르면 다른 방·메인 창에서 뜬 창일 수 있다.
    It '주인 창이 같으면(2 = 2) 그대로 진행하고, 주인 확인은 붙여넣기보다 먼저이며 붙여넣기 직전과 Enter 직전에 한 번씩 더 한다' {
        $f = New-FakeExporter
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider).Count | Should Be 1
        $order = @($f.Calls | Where-Object { $_ -eq 'Owner' -or $_ -like 'Paste:*' -or $_ -like 'Enter:*' })
        ($order -join '|') | Should Be ('Owner|Owner|Paste:9:{0}|Owner|Enter:9:{0}' -f $dlgTitle)
    }
    It '주인 창이 다른 창(다른 방·메인 창)이면 붙여넣기와 Enter 를 보내지 않고 멈춘다' {
        foreach ($other in @(1, 3, 99)) {
            $f = New-FakeExporter; $f.Owner = $other
            $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            (Get-ExCalls $f 'Paste:*').Count | Should Be 0
            (Get-ExCalls $f 'Enter:*').Count | Should Be 0
            (Get-KeyCalls $f) -join '|' | Should Be ('CtrlS:2:{0}' -f $roomTitle)
        }
    }
    It '주인 창이 없거나(0) 읽을 수 없거나(빈 값·문자) 숫자가 아니면 멈춘다' {
        foreach ($bad in @(0, $null, 'abc', $true, 2.5)) {
            $f = New-FakeExporter; $f.Owner = $bad
            $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            (Get-ExCalls $f 'Paste:*').Count | Should Be 0
            (Get-ExCalls $f 'Enter:*').Count | Should Be 0
        }
    }
    It '방 번호도 0이고 주인도 0(없음)인 경우에도 같다고 보지 않고 멈춘다' {
        $f = New-FakeExporter; $f.RoomWindows = @((New-ExWin 0 '테스트방')); $f.Owner = 0
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
    }
    It '기본 제공자의 주인 읽기는 실제 읽기 함수를 거치고 숫자(long)를 돌려준다(주인 없음 0, 번호 0도 0)' {
        (Get-DefaultExporterProvider).DialogOwner.ToString() | Should Match 'Get-KakaoWindowOwner'
        (Get-KakaoWindowOwner -Hwnd 0) | Should Be 0
        (Get-KakaoWindowOwner -Hwnd 0) -is [long] | Should Be $true
    }
    It '주인 확인이 예외를 내면 붙여넣기 없이 멈추고, 주인이 확인되지 않은 저장 창은 닫지 않고 경고만 남긴다' {
        $f = New-FakeExporter
        $f.Provider.DialogOwner = { param($dlg) throw 'owner read failed' }
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
    }
    It '주인이 다른 창으로 확인된 저장 창(다른 방의 창일 수 있음)은 닫기 요청을 보내지 않고 경고만 남긴다' {
        $f = New-FakeExporter; $f.Owner = 3
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
    }
    It '처음에는 주인이 맞았다가 붙여넣기 직전에 바뀌면 붙여넣기와 Enter 를 보내지 않고, 주인을 잃은 저장 창은 닫지 않고 경고만 남긴다' {
        $f = New-FakeExporter; $f.OwnerAfter = 3; $f.ChangeAt = 2
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
    }
    It '붙여넣은 뒤 Enter 직전에 주인이 바뀌면 Enter 를 보내지 않고, 주인을 잃은 저장 창은 닫지 않고 경고만 남긴다' {
        $f = New-FakeExporter; $f.OwnerAfter = 3; $f.ChangeAt = 3
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 1
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
    }
    It '처음 주인 확인 뒤 다시 읽기가 예외를 내면 닫기 요청을 보내지 않고 경고만 남긴다' {
        $f = New-FakeExporter
        $f.Reads = 0
        $f.Provider.DialogOwner = { param($dlg) $f.Reads++; if ($f.Reads -ge 2) { throw 'owner read failed' }; return 2 }.GetNewClosure()
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
    }
    It '포커스 확인에서 먼저 멈춘 사이에 주인이 바뀌었으면 닫기 직전의 재확인으로 걸러 닫지 않는다' {
        $f = New-FakeExporter; $f.OwnerAfter = 3; $f.ChangeAt = 2
        $f.Reads = 0
        $f.Provider.FileNameFocus = { param($dlg) [void]$f.Calls.Add('Focus'); $f.Reads++; return ($f.Reads -le 1) }.GetNewClosure()
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
    }
    It 'Enter 까지 성공한 뒤 남은 저장 창의 주인이 닫기 직전에 달라졌으면 닫지 않고 경고만 남긴다(결과는 그대로)' {
        $f = New-FakeExporter; $f.DialogGoesAway = $false; $f.OwnerAfter = 3; $f.ChangeAt = 4
        Clear-KitWarnings
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider).Count | Should Be 1
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
    }
    It '주인이 끝까지 맞는 저장 창을 닫았는데도 남아 있으면 조용히 넘기지 않고 경고를 남긴다(결과는 그대로)' {
        $f = New-FakeExporter; $f.DialogGoesAway = $false
        Clear-KitWarnings
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider).Count | Should Be 1
        (Get-ExCalls $f 'Close:*') -join '|' | Should Be ('Close:9:{0}' -f $dlgTitle)
        (Get-KitWarnings).Count | Should Be 1
    }
    It '주인이 끝까지 맞는 저장 창이 닫기 요청으로 사라지면 경고가 없다' {
        $f = New-FakeExporter; $f.DialogGoesAway = $false
        $f.Provider.CloseWindow = { param($hwnd, $title) [void]$f.Calls.Add(('Close:{0}:{1}' -f $hwnd, $title)); $f.DialogGoesAway = $true }.GetNewClosure()
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        (Get-KitWarnings).Count | Should Be 0
    }
    It '붙여넣기 직전에 파일 이름 칸 포커스가 사라지면 붙여넣기와 Enter 를 보내지 않는다(처음 확인 때는 포커스가 있었음)' {
        $f = New-FakeExporter
        $f.Reads = 0
        $f.Provider.FileNameFocus = { param($dlg) [void]$f.Calls.Add('Focus'); $f.Reads++; return ($f.Reads -le 1) }.GetNewClosure()
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
    }
    It '닫기 요청을 보낸 뒤 300 ms 기다렸다가 다시 보고, 저장 창이 스스로 사라진 정상 흐름에서는 기다리지 않는다' {
        $f = New-FakeExporter; $f.DialogGoesAway = $false
        $f.Provider.Sleep = { param($ms) [void]$f.Calls.Add(('Sleep:{0}' -f $ms)) }.GetNewClosure()
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        (Get-ExCalls $f 'Sleep:300').Count | Should Be 1
        $g = New-FakeExporter
        $g.Provider.Sleep = { param($ms) [void]$g.Calls.Add(('Sleep:{0}' -f $ms)) }.GetNewClosure()
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $g.Provider)
        (Get-ExCalls $g 'Sleep:300').Count | Should Be 0
    }
    It '실제 주인 읽기 함수는 이 시험이 만든 창의 주인 번호(0 이 아닌 값)를 돌려준다' {
        Add-Type -AssemblyName System.Windows.Forms
        $a = New-Object System.Windows.Forms.Form
        $b = New-Object System.Windows.Forms.Form
        try {
            $ha = [long]$a.Handle
            $b.Owner = $a
            $hb = [long]$b.Handle
            (Get-KakaoWindowOwner -Hwnd $hb) | Should Be $ha
            (Get-KakaoWindowOwner -Hwnd $ha) | Should Be 0
        }
        finally { $b.Dispose(); $a.Dispose() }
    }
    It '기본 제공자의 주인 읽기는 저장 창의 번호를 그대로 넘긴다(방 창이나 0 이 아님)' {
        $script:ownerArg = $null
        function Get-KakaoWindowOwner { param([long]$Hwnd) $script:ownerArg = $Hwnd; return [long]2 }
        $r = & (Get-DefaultExporterProvider).DialogOwner 9
        $script:ownerArg | Should Be 9
        $r | Should Be 2
    }
    It '주인 확인 도구가 아예 없는 제공자는 붙여넣기 없이 멈춘다' {
        $f = New-FakeExporter
        $f.Provider.Remove('DialogOwner')
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
    }
    It '-ExpectedHwnd 가 있어도 주인 창은 실제로 찾은 방 창과 비교한다' {
        $f = New-FakeExporter; $f.Owner = 77
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -ExpectedHwnd 2 }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
    }
}

Describe 'Exporter: Enter 직전 확인은 창을 되찾은 뒤, 키를 보내기 바로 앞에서 한다' {
    # 실제 Send-KeyCombo 는 창을 앞으로 다시 올린 뒤 -FinalCheck 를 부르고 키를 보낸다. 같은 이름의 $Provider 매개변수도 가진다.
    function Invoke-ThroughDefaultEnter($f, [bool]$FocusComesBack) {
        $script:xFake = $f; $script:xComesBack = $FocusComesBack
        $f.Provider.PressEnter = (Get-DefaultExporterProvider).PressEnter
        $f.Provider.PasteText = { param($dlg, $text, $title) [void]$f.Calls.Add(('Paste:{0}:{1}' -f $dlg, $title)); $f.Pasted = $text; $f.Focus = $false }.GetNewClosure()
        function Send-KeyCombo {
            param([long]$Hwnd, [string]$Keys, [string]$ExpectedTitle, [hashtable]$Provider, [scriptblock]$FinalCheck)
            $Provider = @{}
            $dlg = -1
            $script:xFake.Focus = $script:xComesBack
            if ($null -ne $FinalCheck) { [void](& $FinalCheck) }
            [void]$script:xFake.Calls.Add(('Enter:{0}:{1}' -f $Hwnd, $ExpectedTitle)); $script:xFake.Phase = 2
        }
        Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider
    }
    It '터미널이 가져간 포커스를 창을 올려 되찾으면 정상으로 Enter 를 보낸다(미리 확인해 멈추지 않는다)' {
        $f = New-FakeExporter
        @(Invoke-ThroughDefaultEnter $f $true).Count | Should Be 1
        (Get-ExCalls $f 'Enter:9:*').Count | Should Be 1
    }
    It '창을 올린 뒤에도 파일 이름 칸에 포커스가 없으면 Enter 를 보내지 않고 종료 코드 2' {
        $f = New-FakeExporter
        $e = Get-ThrownError { Invoke-ThroughDefaultEnter $f $false }
        $e.ExitCode | Should Be 2
        $e.Message | Should Match 'Enter 직전'
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
    }
}

Describe 'Exporter: 시작 전 확인(하나라도 어긋나면 키 0)' {
    It '방 창이 없으면 멈추고 키를 보내지 않는다' {
        $f = New-FakeExporter; $f.RoomWindows = @()
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-KeyCalls $f).Count | Should Be 0
    }
    It '같은 제목의 방 창이 둘이면 멈추고 키를 보내지 않는다' {
        $f = New-FakeExporter; $f.RoomWindows = @((New-ExWin 2 '테스트방'), (New-ExWin 3 '테스트방'))
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-KeyCalls $f).Count | Should Be 0
    }
    It '방 이름이 비어 있으면 멈추고 아무것도 읽지 않는다' {
        $f = New-FakeExporter
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room '' -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        $f.Calls.Count | Should Be 0
    }
    It '임시 경로가 영문·숫자·기호(ASCII)가 아니면 멈추고 키를 보내지 않는다(한글 경로는 확인하지 못했다)' {
        $f = New-FakeExporter; $f.Path = 'C:\Users\홍길동\v1.txt'
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-KeyCalls $f).Count | Should Be 0
    }
    It '임시 경로가 비어 있거나 문자열이 아니면 멈추고 키를 보내지 않는다' {
        foreach ($bad in @('', $null, 5)) {
            $f = New-FakeExporter; $f.Path = $bad
            $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            (Get-KeyCalls $f).Count | Should Be 0
        }
    }
}

Describe 'Exporter: 저장 창 확인(확인되지 않으면 붙여넣지 않는다)' {
    It '저장 창이 시간 안에 뜨지 않으면 멈추고, 붙여넣기·Enter·닫기를 하지 않는다' {
        $f = New-FakeExporter; $f.DialogAppears = $false
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
    }
    It '새 창의 제목이나 종류가 저장 창이 아니면 붙여넣지 않고 어떤 창도 닫지 않는다' {
        foreach ($w in @((New-ExWin 9 '다른 창' '#32770'), (New-ExWin 9 '다른 이름으로 저장' 'EVA_Window_Dblclk'))) {
            $f = New-FakeExporter; $f.DialogWindow = $w
            $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
            $e.ExitCode | Should Be 2
            (Get-ExCalls $f 'Paste:*').Count | Should Be 0
            (Get-ExCalls $f 'Close:*').Count | Should Be 0
        }
    }
    It '저장 창 말고 다른 새 창이 같이 뜨면 붙여넣지 않고, 저장 창만 자기 제목으로 닫고 멈춘다' {
        $f = New-FakeExporter; $f.ExtraOnCtrlS = @((New-ExWin 10 '' 'EVA_Window_Dblclk'))
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Close:*') -join '|' | Should Be ('Close:9:{0}' -f $dlgTitle)
    }
    It '파일 이름 칸에 키보드 포커스가 확인되지 않으면 붙여넣지 않고 저장 창을 자기 제목으로 닫고 멈춘다' {
        $f = New-FakeExporter; $f.Focus = $false
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Close:*') -join '|' | Should Be ('Close:9:{0}' -f $dlgTitle)
    }
    It '붙여넣은 뒤 칸의 값이 우리 경로와 다르면 Enter 를 보내지 않고 저장 창을 닫고 멈춘다' {
        $f = New-FakeExporter; $f.BoxValue = 'C:\Temp\other.txt'
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
        (Get-ExCalls $f 'Close:*') -join '|' | Should Be ('Close:9:{0}' -f $dlgTitle)
    }
}

Describe 'Exporter: 저장 뒤 확인과 정리' {
    It '파일이 시간 안에 생기지 않으면 멈춘다. 남은 저장 창은 자기 제목으로 닫는다' {
        $f = New-FakeExporter; $f.FileAppears = $false; $f.DialogGoesAway = $false
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Read').Count | Should Be 0
        (Get-ExCalls $f 'Close:*') -join '|' | Should Be ('Close:9:{0}' -f $dlgTitle)
        (Get-ExCalls $f 'Delete').Count | Should Be 1
        (Get-KitWarnings).Count | Should Be 1
    }
    It '파일을 읽지 못해도(형식 오류) 멈추고 임시 파일은 지운다' {
        $f = New-FakeExporter; $f.ReadThrows = $true
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Delete').Count | Should Be 1
    }
    It '내보낸 파일의 방 이름이 요청한 방과 다르면 메시지를 주지 않고 멈춘다' {
        $f = New-FakeExporter; $f.Parsed = [pscustomobject]@{ Room = '다른방'; SavedAt = $null; Messages = @([pscustomobject]@{ Timestamp = [datetime]'2026-11-15 13:05:00'; Sender = '나'; Text = '안녕' }) }
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-ExCalls $f 'Delete').Count | Should Be 1
    }
    It '저장 뒤 제목 없는 새 창이 생겨도 닫지 않고 경고만 남기며 결과는 그대로 돌려준다(D2 에서 놓친 점)' {
        $f = New-FakeExporter; $f.ExtraAfterSave = @((New-ExWin 10 '' 'EVA_Window_Dblclk'))
        Clear-KitWarnings
        $r = @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $r.Count | Should Be 1
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
        # 방 창을 닫기 전에 본 것이므로 문구는 창이 지금도 있다고 단정하지 않는다.
        @(Get-KitWarnings)[0] | Should Match '새 카카오톡 창이나 남은 저장창이 보였습니다\. .*지금도 남아 있으면'
    }
    It '저장 뒤 제목 있는 낯선 새 창도 닫지 않고 경고만 남긴다' {
        $f = New-FakeExporter; $f.ExtraAfterSave = @((New-ExWin 10 '알림' 'EVA_Window_Dblclk'))
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 1
    }
    It '저장 창이 Enter 뒤에도 남아 있으면 자기 제목으로 닫는다(결과는 파일이 읽히면 그대로)' {
        $f = New-FakeExporter; $f.DialogGoesAway = $false
        Clear-KitWarnings
        $r = @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $r.Count | Should Be 1
        (Get-ExCalls $f 'Close:*') -join '|' | Should Be ('Close:9:{0}' -f $dlgTitle)
        # 낯선 새 창 없이 저장창만 남아도 경고는 한 번 나오고, 닫기를 요청했으므로 문구는 그 창을 닫지 않았다고 말하지 않는다.
        $f.Logged[0] | Should Be 'stray-window count=0 dialog-left=1'
        (Get-KitWarnings).Count | Should Be 1
        @(Get-KitWarnings)[0] | Should Match '남은 저장창이 보였습니다'
        @(Get-KitWarnings)[0] | Should Not Match '그 창을 닫지 않았습니다'
    }
}

# 낯선 창의 정체가 아직 미확인이라(2026-12-14 K-002), 경고 때 다음 조사에 쓸 값만 기록에 한 줄 남긴다. 창 제목·방 이름은 남기지 않는다.
Describe 'Exporter: 낯선 창 경고의 진단 기록 한 줄' {
    It '개수·창 종류·제목이 있는지·크기만 한 줄로 남긴다(창 제목은 넣지 않는다)' {
        $f = New-FakeExporter; $f.ExtraAfterSave = @((New-ExSizedWin 10 '비밀방제목' 'EVA_Window_Dblclk' 390 100))
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $f.Logged.Count | Should Be 1
        $f.Logged[0] | Should Be 'stray-window count=1 dialog-left=0 [EVA_Window_Dblclk,t=1,390x100]'
    }
    It '창 종류의 영문·숫자·기호 밖 글자는 ? 로 바꾸고, 창은 두 개까지만 적어 120자를 넘지 않는다' {
        $long = 'A' * 60
        $f = New-FakeExporter
        $f.ExtraAfterSave = @((New-ExSizedWin 10 '' $long 1920 1080), (New-ExSizedWin 11 '' '비밀 방|종류' 1920 1080), (New-ExSizedWin 12 '' 'Third' 5 5))
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $f.Logged[0] | Should Be ('stray-window count=3 dialog-left=0 [{0},t=0,1920x1080] [???????,t=0,1920x1080]' -f ('A' * 24))
        $f.Logged[0].Length -le 120 | Should Be $true
    }
    It '저장 창이 닫기 요청 뒤에도 남아 있으면 dialog-left=1 로 구분한다' {
        $f = New-FakeExporter; $f.DialogGoesAway = $false
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $f.Logged.Count | Should Be 1
        $f.Logged[0] | Should Be 'stray-window count=0 dialog-left=1'
    }
    It '경고가 없으면 기록하지 않는다' {
        $f = New-FakeExporter
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $f.Logged.Count | Should Be 0
    }
    It '기록 단계가 실패해도 경고와 결과는 그대로이고 임시 파일은 지운다' {
        $f = New-FakeExporter; $f.ExtraAfterSave = @((New-ExWin 10 '' 'EVA_Window_Dblclk'))
        $f.Provider.LogStray = { param($line) throw 'log broke' }
        Clear-KitWarnings
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider).Count | Should Be 1
        (Get-KitWarnings).Count | Should Be 1
        (Get-ExCalls $f 'Delete').Count | Should Be 1
    }
    It '기본 제공자는 방 이름 칸을 비운 warn 줄로 kakao.log 에 적는다' {
        Use-TempHome {
            & (Get-DefaultExporterProvider).LogStray 'stray-window count=0 dialog-left=1'
            $text = [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log'), [System.Text.Encoding]::UTF8)
            $text | Should Match '\| warn \| export \| - \| stray-window count=0 dialog-left=1\r\n$'
        }
    }
}

Describe 'Exporter: 임시 파일을 못 지우면 조용히 넘기지 않고 알린다 (대화 내용이 담긴 파일이 남을 수 있다)' {
    It '지우기가 실패해도 읽은 메시지 목록은 그대로 돌려주고, 경고를 정확히 1건 남긴다' {
        $f = New-FakeExporter; $f.DeleteThrows = $true
        Clear-KitWarnings
        $r = @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $r.Count | Should Be 1
        $r[0].Text | Should Be '안녕'
        (Get-ExCalls $f 'Delete').Count | Should Be 1
        (Get-KitWarnings).Count | Should Be 1
        ((Get-KitWarnings) -join "`n") | Should Match '임시 파일'
    }
    It '경고에는 대화 내용과 임시 파일의 전체 경로를 넣지 않는다' {
        $f = New-FakeExporter; $f.DeleteThrows = $true
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        $w = ((Get-KitWarnings) -join "`n")
        $w.Contains('안녕') | Should Be $false
        $w.Contains($f.Path) | Should Be $false
        $w.Contains('v12345678') | Should Be $false
    }
    It '지우기가 성공하면 이 경고는 없다' {
        $f = New-FakeExporter
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider)
        (Get-KitWarnings).Count | Should Be 0
    }
    It '읽기가 실패해 멈추는 경우에도 지우기가 실패하면 경고를 남기고, 원래 오류(종료 코드 2)는 그대로다' {
        $f = New-FakeExporter; $f.ReadThrows = $true; $f.DeleteThrows = $true
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-KitWarnings).Count | Should Be 1
    }
    It '저장 창이 안 떠서 멈추면 파일이 만들어지지 않았으니 지우기 실패 경고를 만들지 않는다(지우기를 시도하지 않거나 실패하지 않음)' {
        $f = New-FakeExporter; $f.DialogAppears = $false
        Clear-KitWarnings
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.ExitCode | Should Be 2
        (Get-KitWarnings).Count | Should Be 0
    }
}

Describe 'Exporter: 지우기 전에 파일을 넘기는 단계(-OnExportFile, kakao export 의 보관용)' {
    It '방 이름이 확인된 뒤, 지우기 전에 임시 파일 경로로 한 번만 부르고, 돌려주는 목록은 그대로다(블록의 출력은 섞이지 않는다)' {
        $f = New-FakeExporter
        $script:seenPath = @(); $script:callsAtHook = $null
        $r = @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -OnExportFile { param($p) $script:seenPath += $p; $script:callsAtHook = @($f.Calls) ; 'NOISE' })
        $r.Count | Should Be 1
        $r[0].Text | Should Be '안녕'
        $script:seenPath.Count | Should Be 1
        $script:seenPath[0] | Should Be $f.Path
        @($script:callsAtHook | Where-Object { $_ -like 'Read' }).Count | Should Be 1
        @($script:callsAtHook | Where-Object { $_ -like 'Delete' }).Count | Should Be 0
        (Get-ExCalls $f 'Delete').Count | Should Be 1
    }
    It '방 이름이 다르면 부르지 않는다' {
        $f = New-FakeExporter; $f.Parsed = [pscustomobject]@{ Room = '다른방'; SavedAt = $null; Messages = @() }
        $script:hookCount = 0
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -OnExportFile { param($p) $script:hookCount++ } }
        $e.ExitCode | Should Be 2
        $script:hookCount | Should Be 0
    }
    It '블록이 키트 예외를 던지면 그 오류가 그대로 나가고 임시 파일은 지운다' {
        $f = New-FakeExporter
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -OnExportFile { param($p) throw (New-KitError -Key 'export.storeFailed' -ExitCode 3) } }
        $e.ExitCode | Should Be 3
        $e.Message | Should Be (Get-Msg -Key 'export.storeFailed')
        (Get-ExCalls $f 'Delete').Count | Should Be 1
    }
    It '블록이 알 수 없는 오류를 던져도 멈추고(종료 코드 2) 원문은 문구에 넣지 않으며 임시 파일은 지운다' {
        $f = New-FakeExporter
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -OnExportFile { param($p) throw 'SECRET-HOOK' } }
        $e.ExitCode | Should Be 2
        $e.Message.Contains('SECRET-HOOK') | Should Be $false
        (Get-ExCalls $f 'Delete').Count | Should Be 1
    }
}

Describe 'Exporter: 안전 규칙을 소스에서 강제한다' {
    $src = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'Exporter.ps1'))
    It '키는 Ctrl+S, Ctrl+V(붙여넣기), Enter 만 쓴다(Ctrl+A·Esc·Delete·Backspace·클릭 없음)' {
        foreach ($bad in @('Ctrl+A', "'Esc'", "'Delete'", "'Del'", 'Backspace', 'Invoke-RelClick', 'Click', 'SendKeys')) {
            ($src -match [regex]::Escape($bad)) | Should Be $false
        }
        ($src -match "'Ctrl\+S'") | Should Be $true
        ($src -match "'Enter'") | Should Be $true
        ($src -match "'Ctrl\+V'") | Should Be $true
        ($src -match '-FinalCheck \$pasteFinalCheck') | Should Be $true
    }
    It '창 닫기는 저장 창을 자기 제목으로 닫는 한 곳뿐이고, 제목 없는 창을 닫는 길은 없다' {
        ([regex]::Matches($src, 'CloseWindow')).Count | Should BeLessThan 4
        ($src -match 'Remove-Item') | Should Be $false
    }
    It '기본 제공자가 필요한 부품을 모두 갖추고, 보내기용 내보내기 훅은 스크립트 블록이다' {
        $p = Get-DefaultExporterProvider
        foreach ($k in 'Windows', 'MakePath', 'WaitIdle', 'PressCtrlS', 'DialogOwner', 'FileNameFocus', 'PasteText', 'FileNameValue', 'PressEnter', 'FileReady', 'ReadExport', 'DeleteFile', 'CloseWindow', 'Sleep') {
            ($p.ContainsKey($k) -and $p[$k] -is [scriptblock]) | Should Be $true
        }
        (Get-DefaultSendExporter) -is [scriptblock] | Should Be $true
    }
}

# 멈출 때마다 고정된 이유 코드를 단다. 12-09 밤에 첫 시도가 멈춘 이유를 끝내 알 수 없었던 일을 막는다(2026-12-12 W7).
Describe 'Exporter: 멈추면 이유 코드를 함께 던진다' {
    It '저장 창이 안 뜨면 save-dialog-missing' {
        $f = New-FakeExporter; $f.DialogAppears = $false
        (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }).Data['kitReason'] | Should Be 'save-dialog-missing'
    }
    It '주인 창이 다르면 save-dialog-owner' {
        $f = New-FakeExporter; $f.Owner = 99
        (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }).Data['kitReason'] | Should Be 'save-dialog-owner'
    }
    It '파일 이름 칸에 포커스가 없으면 filename-focus' {
        $f = New-FakeExporter; $f.Focus = $false
        (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }).Data['kitReason'] | Should Be 'filename-focus'
    }
    It '저장된 파일이 안 생기면 file-timeout' {
        $f = New-FakeExporter; $f.FileAppears = $false
        (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }).Data['kitReason'] | Should Be 'file-timeout'
    }
    It '다른 방의 파일이면 file-room-mismatch' {
        $f = New-FakeExporter; $f.Parsed.Room = '다른방'
        (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }).Data['kitReason'] | Should Be 'file-room-mismatch'
    }
    It '예상 못 한 오류는 오류 종류 이름만 코드에 담고 원래 오류 글은 담지 않는다' {
        $f = New-FakeExporter; $f.ReadThrows = $true
        $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
        $e.Data['kitReason'] | Should Match '^unexpected:[A-Za-z]+$'
        $e.Data['kitReason'] | Should Not Match 'bad export'
    }
    It 'Stop-Export 를 부르는 곳마다 코드가 있고, 같은 코드를 두 곳이 쓰지 않는다 (코드 없이 멈추는 곳이 새로 생기면 여기서 잡힌다)' {
        $src = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'Exporter.ps1'), [System.Text.Encoding]::UTF8)
        $calls = @([regex]::Matches($src, '(?m)^(?!\s*function\s).*\bStop-Export\s+[^\r\n]*$'))
        $calls.Count | Should BeGreaterThan 10
        $withCode = @($calls | Where-Object { $_.Value -match '\s-Code\s' })
        $withCode.Count | Should Be $calls.Count
        $fixed = @($calls | ForEach-Object { if ($_.Value -match "-Code\s+'([^']+)'") { $Matches[1] } })
        $fixed.Count | Should BeGreaterThan 10
        @($fixed | Where-Object { $_ -cnotmatch '^[a-z][a-z0-9-]*$' }).Count | Should Be 0
        @($fixed | Select-Object -Unique).Count | Should Be $fixed.Count
    }
}
