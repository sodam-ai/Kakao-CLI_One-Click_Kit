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

# KK-STRAY(2026-12-30): 저장에 성공하면 카카오톡의 "대화 내보내기 … 완료되었습니다" 창(EVA_Window_Dblclk, 제목 없음, 300x227, 방 창 소유)이 남는다.
# 이 정상 창 하나만 있을 때는 낯선 창 경고를 내지 않는다(kakao export 만). 창은 누르지도 닫지도 않는다. 하나라도 다르면 지금처럼 알린다.
# 저장 뒤 그 창이 하나 뜨는 가짜를 만든다. $Change 의 값(Owner, ProcessId, Title, Class, Width, Height)으로 읽히는 사실을 바꾼다.
function Use-ExDoneWindow {
    param($Fake, [hashtable]$Change = @{}, [string]$ListClass = 'EVA_Window_Dblclk', [double]$Scale = 1.0)
    $facts = @{ Hwnd = [long]10; ProcessId = 500; Class = 'EVA_Window_Dblclk'; Title = ''; Owner = [long]2; Left = 100; Top = 200; Width = 300; Height = 227 }
    foreach ($key in $Change.Keys) { $facts[$key] = $Change[$key] }
    $Fake.ExtraAfterSave = @((New-ExSizedWin 10 '' $ListClass $facts.Width $facts.Height))
    $info = [pscustomobject]$facts
    $calls = $Fake.Calls
    $logged = $Fake.Logged
    $Fake.Provider.ProcessId = { param($hwnd) 500 }
    $Fake.Provider.Facts = { param($hwnd, $readTitle) [void]$calls.Add(('Facts:{0}' -f $hwnd)); $info }.GetNewClosure()
    $seen = [pscustomobject]@{ Width = $facts.Width; Height = $facts.Height; Scale = $Scale }
    $Fake.Provider.SizeAndScale = { param($hwnd) $seen }.GetNewClosure()
    $Fake.Provider.LogNotice = { param($line) [void]$logged.Add([string]$line) }.GetNewClosure()
    # 생략 직전의 새 목록. 가짜의 현재 창 목록을 그대로 주고, 떴다는 표시만 남긴다.
    $list = $Fake.Provider.Windows
    $Fake.Provider.StrictWindows = { [void]$calls.Add('Strict'); & $list }.GetNewClosure()
}
function Get-ExStrayWarnings { return @(Get-KitWarnings | Where-Object { $_ -like '*새 카카오톡 창이나 남은 저장창*' }) }

Describe 'Exporter: 내보내기 완료 창은 낯선 창으로 알리지 않는다 (KK-STRAY)' {
    It '저장에 성공하고 새 창이 완료 창 하나뿐이면 경고가 없고, 창은 건드리지 않으며, 기록에 알아본 표시를 남긴다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f
        Clear-KitWarnings
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice).Count | Should Be 1
        @(Get-KitWarnings).Count | Should Be 0
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KeyCalls $f) -join '|' | Should Be ('CtrlS:2:{0}|Paste:9:{1}|Enter:9:{1}' -f $roomTitle, $dlgTitle)
        $f.Logged.Count | Should Be 1
        $f.Logged[0] | Should Be 'stray-window count=1 dialog-left=0 [EVA_Window_Dblclk,t=0,300x227] known=done-window'
    }
    It '보내기의 확인용 저장(-WaitNotice 없음)은 지금 그대로다: 같은 창이어도 알리고, 창 정보를 더 읽지 않는다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f
        Clear-KitWarnings
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider).Count | Should Be 1
        @(Get-ExStrayWarnings).Count | Should Be 1
        (Get-ExCalls $f 'Facts:*').Count | Should Be 0
        $f.Logged[0] | Should Be 'stray-window count=1 dialog-left=0 [EVA_Window_Dblclk,t=0,300x227]'
    }
    It '주인·프로세스·제목·종류·크기 가운데 하나라도 다르면 지금처럼 알리고 닫지 않는다' {
        $cases = @(
            @{ Why = 'owner'; Change = @{ Owner = [long]0 } }
            @{ Why = 'owner'; Change = @{ Owner = [long]1 } }
            @{ Why = 'owner'; Change = @{ Owner = [long]77 } }
            @{ Why = 'process'; Change = @{ ProcessId = 501 } }
            @{ Why = 'title'; Change = @{ Title = '알림' } }
            @{ Why = 'title'; Change = @{ Title = $null } }
            @{ Why = 'class'; Change = @{ Class = 'KakaoTalkShadowWndClass' } }
            @{ Why = 'size'; Change = @{ Width = 390; Height = 100 } }
            @{ Why = 'size'; Change = @{ Width = 307 } }
            @{ Why = 'size'; Change = @{ Width = 293 } }
            @{ Why = 'size'; Change = @{ Height = 234 } }
            @{ Why = 'size'; Change = @{ Height = 220 } }
        )
        foreach ($case in $cases) {
            $f = New-FakeExporter; Use-ExDoneWindow $f -Change $case.Change
            Clear-KitWarnings
            @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice).Count | Should Be 1
            @(Get-ExStrayWarnings).Count | Should Be 1
            (Get-ExCalls $f 'Close:*').Count | Should Be 0
            @($f.Logged | Where-Object { $_ -ceq ('done-window-skip why=' + $case.Why) }).Count | Should Be 1
            @($f.Logged | Where-Object { $_ -like '*known=done-window*' }).Count | Should Be 0
        }
    }
    It '배율이 시스템 값이라 창의 실제 크기와 어긋나면(1.0 에 1.5 배 크기, 1.5 에 1.0 배 크기) 크기 조건에서 알린다' {
        # 화면마다 배율이 다른 PC 에서 시스템 배율이 돌아온 경우를 가짜 값으로 고정한다.
        $cases = @(
            @{ Scale = 1.0; Change = @{ Width = 450; Height = 341 } }
            @{ Scale = 1.5; Change = @{ Width = 300; Height = 227 } }
        )
        foreach ($case in $cases) {
            $f = New-FakeExporter; Use-ExDoneWindow $f -Change $case.Change -Scale $case.Scale
            Clear-KitWarnings
            @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice).Count | Should Be 1
            @(Get-ExStrayWarnings).Count | Should Be 1
            (Get-ExCalls $f 'Close:*').Count | Should Be 0
            @($f.Logged | Where-Object { $_ -ceq 'done-window-skip why=size' }).Count | Should Be 1
        }
    }
    It '배율을 읽은 뒤 스레드 상태를 되돌리지 못하면 크기가 맞아도 알리고 복원 실패를 기록한다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f
        $api = @{
            SetContext   = { param($context) if ($context -eq 77) { 0 } else { 77 } }
            Rect         = { param($x) @(100, 200, 400, 427) }
            Scale        = { param($x) 1.0 }
            Monitor      = { param($x) 9 }
            MonitorWidth = { param($m) 1920 }
        }
        $f.Provider.SizeAndScale = { param($hwnd) Get-KakaoWindowSizeAndScale -Hwnd ([long]$hwnd) -Api $api }   # GetNewClosure 를 쓰면 시험 범위의 함수가 안 보인다
        Clear-KitWarnings
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice).Count | Should Be 1
        @(Get-ExStrayWarnings).Count | Should Be 1
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        @($f.Logged | Where-Object { $_ -ceq 'done-window-skip why=restore' }).Count | Should Be 1
        @($f.Logged | Where-Object { $_ -like '*known=done-window*' }).Count | Should Be 0
    }
    It '두 방법의 배율이 다르면(API 1.0, 비율 1.5) 크기 300x227 이 1.0 에 맞아도 알린다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f
        $state = @{ Context = 0 }
        $api = @{
            SetContext   = { param($context) $state.Context = $context; 77 }
            Rect         = { param($x) @(100, 200, 400, 427) }
            Scale        = { param($x) 1.0 }
            Monitor      = { param($x) 9 }
            MonitorWidth = { param($m) if ($state.Context -eq -1) { 1280 } else { 1920 } }
        }
        $f.Provider.SizeAndScale = { param($hwnd) Get-KakaoWindowSizeAndScale -Hwnd ([long]$hwnd) -Api $api }
        Clear-KitWarnings
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice).Count | Should Be 1
        @(Get-ExStrayWarnings).Count | Should Be 1
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        @($f.Logged | Where-Object { $_ -ceq 'done-window-skip why=scale-mismatch' }).Count | Should Be 1
        @($f.Logged | Where-Object { $_ -like '*known=done-window*' }).Count | Should Be 0
    }
    It '두 방법이 같은 배율이면 크기로 판정하고, 비율을 읽지 못하면 크기가 맞아도 알린다' {
        $cases = @(
            @{ Scale = 1.0; Logical = 1920; Right = 400; Bottom = 427; Warn = 0; Line = '*known=done-window' }
            @{ Scale = 1.5; Logical = 1280; Right = 550; Bottom = 541; Warn = 0; Line = '*known=done-window' }
            @{ Scale = 1.5; Logical = 1280; Right = 400; Bottom = 427; Warn = 1; Line = 'done-window-skip why=size' }
            @{ Scale = 1.0; Logical = 0; Right = 400; Bottom = 427; Warn = 1; Line = 'done-window-skip why=scale-ratio' }
        )
        foreach ($case in $cases) {
            $f = New-FakeExporter; Use-ExDoneWindow $f
            $state = @{ Context = 0 }
            $api = @{
                SetContext   = { param($context) $state.Context = $context; 77 }
                Rect         = { param($x) @(100, 200, $case.Right, $case.Bottom) }
                Scale        = { param($x) $case.Scale }
                Monitor      = { param($x) 9 }
                MonitorWidth = { param($m) if ($state.Context -eq -1) { $case.Logical } else { 1920 } }
            }
            $f.Provider.SizeAndScale = { param($hwnd) Get-KakaoWindowSizeAndScale -Hwnd ([long]$hwnd) -Api $api }
            Clear-KitWarnings
            [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
            @(Get-ExStrayWarnings).Count | Should Be $case.Warn
            @($f.Logged | Where-Object { $_ -like $case.Line }).Count | Should Be 1
        }
    }
    It '크기 허용 폭(6) 안이면 알아본다' {
        foreach ($change in @(@{ Width = 306; Height = 233 }, @{ Width = 294; Height = 221 })) {
            $f = New-FakeExporter; Use-ExDoneWindow $f -Change $change
            Clear-KitWarnings
            [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
            @(Get-KitWarnings).Count | Should Be 0
        }
    }
    It '크기는 모니터 배율을 곱해 본다(150%: 450x341 은 알아보고, 300x227 은 알린다)' {
        $f = New-FakeExporter; Use-ExDoneWindow $f -Change @{ Width = 450; Height = 341 } -Scale 1.5
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        @(Get-KitWarnings).Count | Should Be 0
        $f = New-FakeExporter; Use-ExDoneWindow $f -Scale 1.5
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        @(Get-ExStrayWarnings).Count | Should Be 1
    }
    It '크기는 배율과 함께 읽은 값으로 본다(따로 읽은 창 정보의 크기는 크기 판정에 쓰지 않는다)' {
        # 시스템 DPI 인식 상태에서 읽은 창 정보의 크기는 가상화된 값일 수 있다(KK-SCALE).
        foreach ($case in @(
                @{ Facts = @{ Width = 300; Height = 227 }; Seen = @{ Width = 450; Height = 341; Scale = 1.5 }; Warn = 0 }
                @{ Facts = @{ Width = 450; Height = 341 }; Seen = @{ Width = 300; Height = 227; Scale = 1.5 }; Warn = 1 })) {
            $f = New-FakeExporter; Use-ExDoneWindow $f -Change $case.Facts
            $seen = [pscustomobject]$case.Seen
            $f.Provider.SizeAndScale = { param($hwnd) $seen }.GetNewClosure()
            Clear-KitWarnings
            [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
            @(Get-ExStrayWarnings).Count | Should Be $case.Warn
            (Get-ExCalls $f 'Close:*').Count | Should Be 0
        }
    }
    It '창 목록의 종류가 다르면 창 정보를 읽지도 않고 알린다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f -ListClass '#32770'
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        @(Get-ExStrayWarnings).Count | Should Be 1
        (Get-ExCalls $f 'Facts:*').Count | Should Be 0
    }
    It '창 정보·프로세스 번호·배율을 읽지 못하면 알린다' {
        foreach ($broken in @(
                @{ Name = 'Facts'; Block = { param($hwnd, $readTitle) throw 'gone' } }
                @{ Name = 'ProcessId'; Block = { param($hwnd) 0 } }
                @{ Name = 'ProcessId'; Block = { param($hwnd) throw 'no' } }
                @{ Name = 'SizeAndScale'; Block = { param($hwnd) [pscustomobject]@{ Width = 300; Height = 227; Scale = 0.0 } } }
                @{ Name = 'SizeAndScale'; Block = { param($hwnd) throw 'no' } })) {
            $f = New-FakeExporter; Use-ExDoneWindow $f
            $f.Provider[$broken.Name] = $broken.Block
            Clear-KitWarnings
            @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice).Count | Should Be 1
            @(Get-ExStrayWarnings).Count | Should Be 1
        }
    }
    It '완료 창과 함께 다른 새 창이 하나라도 있으면 알리고 아무것도 닫지 않는다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f
        $f.ExtraAfterSave += (New-ExSizedWin 11 '' 'EVA_Window_Dblclk' 390 100)
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        @(Get-ExStrayWarnings).Count | Should Be 1
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        $f.Logged[0] | Should Match '^stray-window count=2 '
        $f.Logged[0] | Should Not Match 'known='
    }
    It '저장이 끝까지 성공하지 않으면 같은 모양의 창이 있어도 알린다(파일 없음·읽기 실패·방 이름 다름·보관 실패)' {
        foreach ($mode in 'nofile', 'read', 'room', 'store') {
            $f = New-FakeExporter; Use-ExDoneWindow $f
            $extra = @{}
            if ($mode -eq 'nofile') { $f.FileAppears = $false }
            if ($mode -eq 'read') { $f.ReadThrows = $true }
            if ($mode -eq 'room') { $f.Parsed = [pscustomobject]@{ Room = '다른방'; SavedAt = $null; Messages = @() } }
            if ($mode -eq 'store') { $extra.OnExportFile = { param($p) throw 'disk full' } }
            Clear-KitWarnings
            (Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice @extra }).ExitCode | Should Be 2
            @(Get-ExStrayWarnings).Count | Should Be 1
            (Get-ExCalls $f 'Close:*').Count | Should Be 0
        }
    }
    It '저장 창이 닫기 요청 뒤에도 남아 있으면 완료 창이 있어도 알린다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f; $f.DialogGoesAway = $false
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        @(Get-ExStrayWarnings).Count | Should Be 1
        (Get-ExCalls $f 'Close:*') -join '|' | Should Be ('Close:9:{0}' -f $dlgTitle)
        @($f.Logged | Where-Object { $_ -like '*known=done-window*' }).Count | Should Be 0
    }
    It '저장에 성공한 정상 경로는 생략 직전에 새 목록을 정확히 한 번 뜬다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        (Get-ExCalls $f 'Strict').Count | Should Be 1
        @(Get-KitWarnings).Count | Should Be 0
    }
    It '저장 창에 닫기를 요청했으면 닫은 뒤 완료 창만 남아도, 다른 창이 생겨도 알린다(새 목록을 뜨지 않는다)' {
        foreach ($extra in 'none', 'new') {
            $f = New-FakeExporter; Use-ExDoneWindow $f
            $done = $f.ExtraAfterSave[0]
            $after = @($done)
            if ($extra -eq 'new') { $after += (New-ExSizedWin 11 '' 'EVA_Window_Dblclk' 390 100) }
            # 저장 창이 정리 때까지 남아 있다가 닫기 요청 뒤에 사라진다.
            $f.Provider.Windows = {
                $base = @($f.Main) + @($f.RoomWindows)
                if ($f.Phase -eq 0) { return $base }
                if ($f.Phase -eq 1) { return $base + @($f.DialogWindow) }
                if (@($f.Calls | Where-Object { $_ -like 'Close:*' }).Count -eq 0) { return $base + @($f.DialogWindow, $done) }
                return $base + $after }.GetNewClosure()
            Clear-KitWarnings
            [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
            (Get-ExCalls $f 'Close:*') -join '|' | Should Be ('Close:9:{0}' -f $dlgTitle)
            (Get-ExCalls $f 'Strict').Count | Should Be 0
            @(Get-ExStrayWarnings).Count | Should Be 1
            @($f.Logged | Where-Object { $_ -like '*known=done-window*' }).Count | Should Be 0
        }
    }
    It '생략 직전의 새 목록이 던지거나 비었거나 어긋나면 알리고 아무것도 닫지 않는다' {
        foreach ($mode in 'throw', 'empty', 'gone', 'another', 'replaced', 'dialog') {
            $f = New-FakeExporter; Use-ExDoneWindow $f
            $base = @($f.Main) + @($f.RoomWindows)
            $done = $f.ExtraAfterSave[0]
            $other = New-ExSizedWin 11 '' 'EVA_Window_Dblclk' 300 227
            $dialog = $f.DialogWindow
            $f.Provider.StrictWindows = {
                if ($mode -eq 'throw') { throw 'EnumWindows failed' }
                if ($mode -eq 'empty') { return @() }
                if ($mode -eq 'gone') { return $base }
                if ($mode -eq 'another') { return $base + @($done, $other) }
                if ($mode -eq 'replaced') { return $base + @($other) }
                return $base + @($done, $dialog) }.GetNewClosure()
            Clear-KitWarnings
            @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice).Count | Should Be 1
            @(Get-ExStrayWarnings).Count | Should Be 1
            (Get-ExCalls $f 'Close:*').Count | Should Be 0
            @($f.Logged | Where-Object { $_ -ceq 'done-window-skip why=list' }).Count | Should Be 1
            @($f.Logged | Where-Object { $_ -like '*known=done-window*' }).Count | Should Be 0
        }
    }
    It '새 목록을 뜨는 부품이 없으면 알린다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f
        $f.Provider.Remove('StrictWindows')
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        @(Get-ExStrayWarnings).Count | Should Be 1
        @($f.Logged | Where-Object { $_ -ceq 'done-window-skip why=provider' }).Count | Should Be 1
    }
    It '실제 부품 묶음의 새 목록은 창 열거 실패를 알림까지 전한다' {
        # 열거 한 단계만 가짜로 바꾼다. 카카오톡이 있는 것처럼 보이게 해 열거까지 가게 한다(실제 창은 읽지 않는다).
        Mock Get-Process { [pscustomobject]@{ Id = 4242 } } -ParameterFilter { $Name -contains 'KakaoTalk' }
        Mock Get-KakaoWindowHandlesStrict { throw 'EnumWindows failed' }
        $f = New-FakeExporter; Use-ExDoneWindow $f
        $f.Provider.StrictWindows = (Get-DefaultExporterProvider).StrictWindows
        Clear-KitWarnings
        @(Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice).Count | Should Be 1
        @(Get-ExStrayWarnings).Count | Should Be 1
        @($f.Logged | Where-Object { $_ -ceq 'done-window-skip why=list' }).Count | Should Be 1
        Assert-MockCalled Get-KakaoWindowHandlesStrict -Exactly 1
    }
    It '실제 배율 함수가 모니터 값을 얻지 못하면(1.0 대체 경로) 300x227 이어도 알린다' {
        $f = New-FakeExporter; Use-ExDoneWindow $f
        $f.Provider.SizeAndScale = { param($hwnd) Get-KakaoWindowSizeAndScale -Hwnd 0 }
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        @(Get-ExStrayWarnings).Count | Should Be 1
        @($f.Logged | Where-Object { $_ -ceq 'done-window-skip why=scale' }).Count | Should Be 1
    }
    It '실제 부품 묶음의 완료 창 배율은 모니터 값을 요구한다(1.0 대체값을 받지 않는다)' {
        Mock Get-KitWindowScale { if ($RequireMonitor) { return 0.0 }; return 1.0 }
        $f = New-FakeExporter; Use-ExDoneWindow $f
        $f.Provider.SizeAndScale = (Get-DefaultExporterProvider).SizeAndScale
        Clear-KitWarnings
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider -WaitNotice)
        @(Get-ExStrayWarnings).Count | Should Be 1
        Assert-MockCalled Get-KitWindowScale -Exactly 1 -ParameterFilter { $RequireMonitor }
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

# 저장 창과 함께 작은 창(+그림자 창)이 뜬 경우. 2026-12-25 실측: [EVA_Window_Dblclk, 제목 없음, 310x130] [KakaoTalkShadowWndClass, 제목 있음, 318x138].
# 가짜 창 목록·가짜 시계만 쓴다(실제 카카오톡·키 입력 0). 시각은 가짜 Sleep 이 흘려보낸다: 저장 창을 100ms 뒤에 처음 보고, 그 뒤 250ms 마다 확인한다.
function New-NxWin($Hwnd, $Title, $Class, $Left, $Top, $Width, $Height) {
    [pscustomobject]@{ Hwnd = [long]$Hwnd; Title = $Title; Class = $Class; ProcessId = 500; Owner = [long]0; Left = $Left; Top = $Top; Width = $Width; Height = $Height; ShownAt = [long]0; GoneAt = [long]::MaxValue }
}
function New-NoticeFake {
    $f = New-FakeExporter
    $f.Now = [long]0; $f.Polls = 0; $f.Absent = 0; $f.OnAbsent = $null; $f.FactsHook = $null
    $f.Popup = New-NxWin 30 '' 'EVA_Window_Dblclk' 2200 1200 310 130
    $f.Shadow = New-NxWin 31 '그림자-제목-표식' 'KakaoTalkShadowWndClass' 2196 1196 318 138
    $f.Extra = @($f.Popup, $f.Shadow)
    $f.Events = @()
    $f.Notes = New-Object System.Collections.ArrayList
    $f.FactsCalls = New-Object System.Collections.ArrayList
    $f.Fg = [pscustomobject]@{ Hwnd = [long]9; Class = '#32770' }
    $f.Screen = [pscustomobject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1392; Primary = $true }
    $f.Scale = 1.0
    $base = $f.Provider.Windows
    $f.Provider.Windows = {
        $shown = @()
        if ($f.Phase -ge 1) {
            $shown = @($f.Extra | Where-Object { $f.Now -ge $_.ShownAt -and $f.Now -lt $_.GoneAt })
            if ($shown.Count -eq 0 -and $f.Phase -eq 1) {
                $f.Absent++
                if ($null -ne $f.OnAbsent) { & $f.OnAbsent $f $f.Absent; $shown = @($f.Extra | Where-Object { $f.Now -ge $_.ShownAt -and $f.Now -lt $_.GoneAt }) }
            }
        }
        $list = @(& $base)
        foreach ($x in $shown) { $list += [pscustomobject]@{ Hwnd = $x.Hwnd; Title = $x.Title; Class = $x.Class; ProcessName = 'KakaoTalk'; Rect = [pscustomobject]@{ Left = $x.Left; Top = $x.Top; Right = $x.Left + $x.Width; Bottom = $x.Top + $x.Height } } }
        $list
    }.GetNewClosure()
    $f.Provider.Sleep = {
        param($ms)
        $f.Now += $ms
        if ($ms -eq 250) { $f.Polls++ }
        foreach ($ev in @($f.Events)) { if (-not $ev.Done -and $f.Now -ge $ev.At) { $ev.Done = $true; & $ev.Do $f } }
    }.GetNewClosure()
    $f.Provider.NowMs = { $f.Now }.GetNewClosure()
    $f.Provider.Front = { $f.Fg }.GetNewClosure()
    $f.Provider.ProcessId = { param($h) 500 }
    $f.Provider.Screen = { param($h) $f.Screen }.GetNewClosure()
    $f.Provider.Scale = { param($h) $f.Scale }.GetNewClosure()
    $f.Provider.Facts = {
        param($h, $readTitle)
        [void]$f.FactsCalls.Add(('{0}:{1}' -f $h, [int][bool]$readTitle))
        if ($null -ne $f.FactsHook) { & $f.FactsHook $f $h }
        $x = @($f.Extra | Where-Object { $_.Hwnd -eq $h -and $f.Now -lt $_.GoneAt })
        if ($x.Count -ne 1) { throw 'window gone while reading' }
        $x = $x[0]
        $title = $null
        if ($readTitle) { $title = $x.Title }
        [pscustomobject]@{ Hwnd = $x.Hwnd; ProcessId = $x.ProcessId; Class = $x.Class; Title = $title; Owner = $x.Owner; Left = $x.Left; Top = $x.Top; Width = $x.Width; Height = $x.Height }
    }.GetNewClosure()
    $f.Provider.LogNotice = { param($line) [void]$f.Notes.Add($line) }.GetNewClosure()
    return $f
}
function Add-NxEvent($f, [long]$At, [scriptblock]$Do) { $f.Events += @{ At = $At; Do = $Do; Done = $false } }
function Set-NxBoth($f, [long]$GoneAt) { $f.Popup.GoneAt = $GoneAt; $f.Shadow.GoneAt = $GoneAt }
# 작은 창의 크기·자리를 바꾸면 그림자도 따라 감싸게 한다.
function Set-NxPopup($f, $Left, $Top, $Width, $Height, $Margin = 4) {
    $f.Popup.Left = $Left; $f.Popup.Top = $Top; $f.Popup.Width = $Width; $f.Popup.Height = $Height
    $f.Shadow.Left = $Left - $Margin; $f.Shadow.Top = $Top - $Margin; $f.Shadow.Width = $Width + 2 * $Margin; $f.Shadow.Height = $Height + 2 * $Margin
}
function Invoke-Nx($f, [switch]$NoSwitch) {
    $p = @{ Room = $roomTitle; Provider = $f.Provider }
    if (-not $NoSwitch) { $p.WaitNotice = $true }
    Clear-KitWarnings
    $err = $null; $result = @(); $info = @()
    try { Export-KakaoRoomMessages @p 6>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.InformationRecord]) { $info += [string]$_ } else { $result += $_ } } }
    catch { $err = $_.Exception }
    $reason = $null
    if ($null -ne $err) { $reason = [string]$err.Data['kitReason'] }
    return @{ Error = $err; Reason = $reason; Result = $result; Info = ($info -join "`n") }
}
function Get-NxNoticeShown($r) { return ([regex]::Matches($r.Info, [regex]::Escape((Get-Msg -Key 'export.noticeWait')))).Count }

Describe 'Exporter: 저장 창과 함께 뜬 작은 창이 사라지면 다시 확인하고 저장한다' {
    It '잠깐 뒤 사라지면 저장에 성공하고, 키는 Ctrl+S -> 붙여넣기 -> Enter 뿐이며 아무 창도 닫지 않는다' {
        $f = New-NoticeFake; Set-NxBoth $f 2000
        $r = Invoke-Nx $f
        $r.Error | Should BeNullOrEmpty
        @($r.Result).Count | Should Be 1
        ((Get-KeyCalls $f) -join '|') | Should Be ('CtrlS:2:테스트방|Paste:9:{0}|Enter:9:{0}' -f $dlgTitle)
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
        (Get-KitWarnings).Count | Should Be 0
        (Get-NxNoticeShown $r) | Should Be 1
        $f.Notes.Count | Should Be 1
        $f.Notes[0] | Should Match '^notice-wait ms=\d+ end=gone$'
        $f.Logged.Count | Should Be 0
    }
    It '29초 뒤에 사라져도 저장에 성공한다' {
        $f = New-NoticeFake; Set-NxBoth $f 29100
        $r = Invoke-Nx $f
        $r.Error | Should BeNullOrEmpty
        @($r.Result).Count | Should Be 1
    }
    It '한쪽이 먼저 사라져도 둘 다 없어진 것을 2번 이어 볼 때까지 기다린다: <name>' -TestCases @(
        @{ name = '그림자 먼저'; first = 'Shadow'; last = 'Popup' }
        @{ name = '작은 창 먼저'; first = 'Popup'; last = 'Shadow' }
    ) {
        param($name, $first, $last)
        $f = New-NoticeFake; $f[$first].GoneAt = 600; $f[$last].GoneAt = 3000
        $r = Invoke-Nx $f
        $r.Error | Should BeNullOrEmpty
        ($f.Now -ge 3250) | Should Be $true
    }
    It '한 번 안 보였다가 같은 창이 다시 보이면 사라짐 횟수를 다시 센다' {
        $f = New-NoticeFake; Set-NxBoth $f 600
        Add-NxEvent $f 850 { param($s) Set-NxBoth $s 2000 }
        $r = Invoke-Nx $f
        $r.Error | Should BeNullOrEmpty
        ($f.Now -ge 2250) | Should Be $true
    }
    It '30초 안에 2번 확인까지 끝나면 성공한다' {
        $f = New-NoticeFake; Set-NxBoth $f 29850
        (Invoke-Nx $f).Error | Should BeNullOrEmpty
    }
    It '30초 안에 1번만 안 보였으면 확인이 끝나지 않은 것이라 notice-timeout 이다' {
        $f = New-NoticeFake; Set-NxBoth $f 30100
        $r = Invoke-Nx $f
        $r.Reason | Should Be 'notice-timeout'
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
    }
    It '끝까지 안 사라지면 30초에 notice-timeout: 붙여넣기·Enter 0, 저장 창만 닫고 작은 창은 닫지 않는다' {
        $f = New-NoticeFake
        $r = Invoke-Nx $f
        $r.Error.ExitCode | Should Be 2
        $r.Reason | Should Be 'notice-timeout'
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
        ((Get-ExCalls $f 'Close:*') -join '|') | Should Be ('Close:9:{0}' -f $dlgTitle)
        ($f.Now -le 30500) | Should Be $true
        $f.Polls | Should Be 120
        $f.Notes[0] | Should Be 'notice-wait ms=30000 end=timeout'
        (Get-KitWarnings).Count | Should Be 1
    }
    It '확인 한 번이 오래 걸려 30초를 넘기면 확인 횟수가 남아 있어도 멈춘다' {
        $f = New-NoticeFake
        Add-NxEvent $f 350 { param($s) $s.Now += 40000 }
        $r = Invoke-Nx $f
        $r.Reason | Should Be 'notice-timeout'
        ($f.Polls -lt 5) | Should Be $true
    }
    It '그림자만 남으면 기다리다 notice-timeout' {
        $f = New-NoticeFake; $f.Popup.GoneAt = 600
        (Invoke-Nx $f).Reason | Should Be 'notice-timeout'
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
    }
}

Describe 'Exporter: 조건이 하나라도 다르면 기다리지 않고 지금처럼 extra-new-window' {
    It '멈춘다(대기 0, 붙여넣기 0, 안내 없음, 저장 창만 닫음): <name>' -TestCases @(
        @{ name = '작은 창의 종류가 다름'; why = 'class'; change = { param($s) $s.Popup.Class = 'EVA_Window' } }
        @{ name = '그림자 종류가 뒤에 더 붙음'; why = 'class'; change = { param($s) $s.Shadow.Class = 'KakaoTalkShadowWndClass2' } }
        @{ name = '그림자 종류의 대소문자가 다름'; why = 'class'; change = { param($s) $s.Shadow.Class = 'kakaotalkshadowwndclass' } }
        @{ name = '그림자 대신 작은 창이 하나 더'; why = 'class'; change = { param($s) $s.Shadow.Class = 'EVA_Window_Dblclk' } }
        @{ name = '그림자가 없음'; why = 'count'; change = { param($s) $s.Extra = @($s.Popup) } }
        @{ name = '처음부터 그림자만'; why = 'count'; change = { param($s) $s.Extra = @($s.Shadow) } }
        @{ name = '창이 셋'; why = 'count'; change = { param($s) $s.Extra += [pscustomobject]@{ Hwnd = [long]32; Title = ''; Class = 'EVA_Window_Dblclk'; ProcessId = 500; Owner = [long]0; Left = 0; Top = 0; Width = 10; Height = 10; ShownAt = [long]0; GoneAt = [long]::MaxValue } } }
        @{ name = '작은 창에 제목이 있음'; why = 'title'; change = { param($s) $s.Popup.Title = '알림-제목-표식' } }
        @{ name = '작은 창 제목을 못 읽어 글자가 아님'; why = 'title'; change = { param($s) $s.Popup.Title = $null } }
        @{ name = '작은 창에 주인 창이 있음'; why = 'owner'; change = { param($s) $s.Popup.Owner = [long]2 } }
        @{ name = '작은 창 주인 값이 숫자가 아님'; why = 'owner'; change = { param($s) $s.Popup.Owner = $null } }
        @{ name = '작은 창이 다른 프로세스'; why = 'process'; change = { param($s) $s.Popup.ProcessId = 501 } }
        @{ name = '그림자가 다른 프로세스'; why = 'process'; change = { param($s) $s.Shadow.ProcessId = 501 } }
        @{ name = '300x227 완료 창 크기'; why = 'size'; change = { param($s) $s.Popup.Width = 300; $s.Popup.Height = 227; $s.Popup.Top = 1100; $s.Shadow.Width = 308; $s.Shadow.Height = 235; $s.Shadow.Top = 1096 } }
        @{ name = '왼쪽 위'; why = 'position'; change = { param($s) $s.Popup.Left = 100; $s.Shadow.Left = 96; $s.Popup.Top = 100; $s.Shadow.Top = 96 } }
        @{ name = '왼쪽 아래'; why = 'position'; change = { param($s) $s.Popup.Left = 100; $s.Shadow.Left = 96 } }
        @{ name = '오른쪽 위'; why = 'position'; change = { param($s) $s.Popup.Top = 100; $s.Shadow.Top = 96 } }
        @{ name = '작업 영역 밖으로 나감'; why = 'position'; change = { param($s) $s.Popup.Top = 1300; $s.Shadow.Top = 1296 } }
        @{ name = '주 모니터가 아님'; why = 'position'; change = { param($s) $s.Screen.Primary = $false } }
        @{ name = '그림자가 감싸지 않음'; why = 'shadow'; change = { param($s) $s.Shadow.Left = 2201 } }
        @{ name = '그림자 여백이 8 을 넘음'; why = 'shadow'; change = { param($s) $s.Shadow.Top = 1191; $s.Shadow.Height = 139 } }
        @{ name = '맨 앞이 저장 창이 아님'; why = 'front'; change = { param($s) $s.Fg = [pscustomobject]@{ Hwnd = [long]2; Class = 'EVA_Window_Dblclk' } } }
        @{ name = '맨 앞 창이 없음'; why = 'front'; change = { param($s) $s.Fg = $null } }
        @{ name = '맨 앞 읽기 예외'; why = 'read'; change = { param($s) $s.Provider.Front = { throw 'front' } } }
        @{ name = '화면 읽기 예외'; why = 'read'; change = { param($s) $s.Provider.Screen = { throw 'screen' } } }
        @{ name = '배율을 알 수 없음'; why = 'read'; change = { param($s) $s.Scale = 0 } }
        @{ name = '작은 창 제목 읽기 예외'; why = 'read'; change = { param($s) $s.FactsHook = { param($st, $h) if ($h -eq 30) { throw 'title read failed' } } } }
        @{ name = '읽는 중에 작은 창이 사라짐'; why = 'read'; change = { param($s) $s.FactsHook = { param($st, $h) if ($h -eq 30) { $st.Popup.GoneAt = 0 } } } }
        @{ name = '읽기 부품이 없음'; why = 'provider'; change = { param($s) $s.Provider.Remove('Facts') } }
    ) {
        param($name, $why, $change)
        $f = New-NoticeFake
        & $change $f
        $r = Invoke-Nx $f
        $r.Error.ExitCode | Should Be 2
        $r.Reason | Should Be 'extra-new-window'
        $f.Polls | Should Be 0
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        ((Get-ExCalls $f 'Close:*') -join '|') | Should Be ('Close:9:{0}' -f $dlgTitle)
        (Get-NxNoticeShown $r) | Should Be 0
        $f.Notes.Count | Should Be 1
        $f.Notes[0] | Should Match ('^notice-skip why=' + $why + '( front=[A-Za-z0-9_#.:?-]+)?$')
        (($f.Notes -join "`n") + ($f.Logged -join "`n")) | Should Not Match '표식|테스트방'
    }
    It '크기와 여백의 경계(배율 100%): <name>' -TestCases @(
        @{ name = '작은 창 -6 x'; w = 304; h = 130; ok = $true }
        @{ name = '작은 창 +6 x'; w = 316; h = 130; ok = $true }
        @{ name = '작은 창 -6 y'; w = 310; h = 124; ok = $true }
        @{ name = '작은 창 +6 y'; w = 310; h = 136; ok = $true }
        @{ name = '작은 창 -7 x'; w = 303; h = 130; ok = $false }
        @{ name = '작은 창 +7 x'; w = 317; h = 130; ok = $false }
        @{ name = '작은 창 -7 y'; w = 310; h = 123; ok = $false }
        @{ name = '작은 창 +7 y'; w = 310; h = 137; ok = $false }
    ) {
        param($name, $w, $h, $ok)
        $f = New-NoticeFake; Set-NxPopup $f 2200 1200 $w $h; Set-NxBoth $f 600
        $r = Invoke-Nx $f
        if ($ok) { $r.Error | Should BeNullOrEmpty } else { $r.Reason | Should Be 'extra-new-window' }
    }
    It '그림자 크기·여백의 경계: <name>' -TestCases @(
        @{ name = '작은 창 +4'; l = 2198; t = 1198; w = 314; h = 134; ok = $true }
        @{ name = '작은 창 +12'; l = 2194; t = 1194; w = 322; h = 142; ok = $true }
        @{ name = '왼쪽·위 여백 8, 오른쪽·아래 0'; l = 2192; t = 1192; w = 318; h = 138; ok = $true }
        @{ name = '작은 창 +3'; l = 2199; t = 1196; w = 313; h = 138; ok = $false }
        @{ name = '작은 창 +13'; l = 2194; t = 1196; w = 323; h = 138; ok = $false }
        @{ name = '세로 +3'; l = 2196; t = 1199; w = 318; h = 133; ok = $false }
        @{ name = '세로 +13'; l = 2196; t = 1194; w = 318; h = 143; ok = $false }
    ) {
        param($name, $l, $t, $w, $h, $ok)
        $f = New-NoticeFake; Set-NxBoth $f 600
        $f.Shadow.Left = $l; $f.Shadow.Top = $t; $f.Shadow.Width = $w; $f.Shadow.Height = $h
        $r = Invoke-Nx $f
        if ($ok) { $r.Error | Should BeNullOrEmpty } else { $r.Reason | Should Be 'extra-new-window' }
    }
    It '배율 150% 에서는 크기·허용 폭을 1.5배로 본다: <name>' -TestCases @(
        @{ name = '465x195'; w = 465; h = 195; ok = $true }
        @{ name = '-9'; w = 456; h = 186; ok = $true }
        @{ name = '+9'; w = 474; h = 204; ok = $true }
        @{ name = '-10'; w = 455; h = 195; ok = $false }
        @{ name = '+10'; w = 475; h = 195; ok = $false }
        @{ name = '100% 크기 그대로'; w = 310; h = 130; ok = $false }
    ) {
        param($name, $w, $h, $ok)
        $f = New-NoticeFake; $f.Scale = 1.5; Set-NxPopup $f 2000 1100 $w $h 6; Set-NxBoth $f 600
        $r = Invoke-Nx $f
        if ($ok) { $r.Error | Should BeNullOrEmpty } else { $r.Reason | Should Be 'extra-new-window' }
    }
}

Describe 'Exporter: 기다리는 동안과 사라진 뒤에 달라진 것이 있으면 멈춘다' {
    It '처음 본 두 창이 아니거나 달라졌으면 notice-changed: <name>' -TestCases @(
        @{ name = '작은 창 크기가 바뀜'; change = { param($s) $s.Popup.Width = 312 } }
        @{ name = '작은 창에 제목이 생김'; change = { param($s) $s.Popup.Title = '알림-제목-표식' } }
        @{ name = '작은 창에 주인이 생김'; change = { param($s) $s.Popup.Owner = [long]2 } }
        @{ name = '작은 창 종류가 바뀜'; change = { param($s) $s.Popup.Class = 'EVA_Window' } }
        @{ name = '작은 창 프로세스가 바뀜'; change = { param($s) $s.Popup.ProcessId = 501 } }
        @{ name = '그림자 크기가 바뀜'; change = { param($s) $s.Shadow.Height = 139 } }
        @{ name = '그림자 종류가 바뀜'; change = { param($s) $s.Shadow.Class = 'EVA_Window_Dblclk' } }
        @{ name = '새 창이 하나 더'; change = { param($s) $s.Extra += [pscustomobject]@{ Hwnd = [long]32; Title = ''; Class = 'EVA_Window_Dblclk'; ProcessId = 500; Owner = [long]0; Left = 0; Top = 0; Width = 10; Height = 10; ShownAt = [long]0; GoneAt = [long]::MaxValue } } }
        @{ name = '늦게 생긴 다른 번호의 그림자'; change = { param($s) $s.Shadow.Hwnd = [long]33 } }
        @{ name = '읽기 예외(창은 그대로 있음)'; change = { param($s) $s.FactsHook = { param($st, $h) if ($h -eq 30) { throw 'title read failed' } } } }
        @{ name = '창 목록 읽기 예외'; change = { param($s) $s.Provider.Windows = { throw 'enum' } } }
        @{ name = '저장 창이 사라짐'; change = { param($s) $s.Phase = 3 } }
    ) {
        param($name, $change)
        $f = New-NoticeFake
        Add-NxEvent $f 600 $change
        $r = Invoke-Nx $f
        $r.Error.ExitCode | Should Be 2
        $r.Reason | Should Be 'notice-changed'
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-ExCalls $f 'Enter:*').Count | Should Be 0
        @(Get-ExCalls $f 'Close:*' | Where-Object { $_ -notlike 'Close:9:*' }).Count | Should Be 0
        $f.Notes[0] | Should Match '^notice-wait ms=\d+ end=changed$'
        (($f.Notes -join "`n") + ($f.Logged -join "`n")) | Should Not Match '표식|테스트방'
    }
    It '저장 창의 주인이 바뀌면 notice-changed 이고 그 저장 창은 닫지 않는다' {
        $f = New-NoticeFake
        Add-NxEvent $f 600 { param($s) $s.Owner = 99 }
        $r = Invoke-Nx $f
        $r.Reason | Should Be 'notice-changed'
        (Get-ExCalls $f 'Close:*').Count | Should Be 0
    }
    It '읽는 사이에 작은 창이 사라진 확인은 실패로도 사라짐으로도 치지 않고, 다음 확인에서 다시 센다' {
        $f = New-NoticeFake
        Add-NxEvent $f 600 { param($s) $s.FactsHook = { param($st, $h) $st.Popup.GoneAt = 0; $st.Shadow.GoneAt = 0 } }
        $r = Invoke-Nx $f
        $r.Error | Should BeNullOrEmpty
        ($f.Now -ge 1100) | Should Be $true
    }
    It '맨 앞이 저장 창이 아니게 되면 notice-front-changed: 기록에는 맨 앞 창의 종류만(영문·숫자·기호 밖은 ?)' {
        $f = New-NoticeFake
        Add-NxEvent $f 600 { param($s) $s.Fg = [pscustomobject]@{ Hwnd = [long]77; Class = 'Chrome_Widget 창'; Title = '앞창-제목-표식' } }
        $r = Invoke-Nx $f
        $r.Reason | Should Be 'notice-front-changed'
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        $f.Notes[0] | Should Match '^notice-wait ms=\d+ end=front front=Chrome_Widget\?\?$'
    }
    It '기다리는 중 맨 앞 창을 못 읽으면 notice-front-changed' {
        $f = New-NoticeFake
        Add-NxEvent $f 600 { param($s) $s.Provider.Front = { throw 'front' } }
        $r = Invoke-Nx $f
        $r.Reason | Should Be 'notice-front-changed'
        $f.Notes[0] | Should Match 'end=front front=unreadable$'
    }
    It '사라진 뒤의 다시 확인에서 달라졌으면 notice-recheck 이고 다시 기다리지 않는다: <name>' -TestCases @(
        @{ name = '작은 창이 다시 나타남'; change = { param($s) $s.Popup.GoneAt = [long]::MaxValue; $s.Shadow.GoneAt = [long]::MaxValue }; closes = 1 }
        @{ name = '방 창이 바뀜'; change = { param($s) $s.RoomWindows = @($s.OtherRoom) }; closes = 1 }
        @{ name = '저장 창 주인이 바뀜'; change = { param($s) $s.Owner = 99 }; closes = 0 }
        @{ name = '맨 앞이 바뀜'; change = { param($s) $s.Fg = [pscustomobject]@{ Hwnd = [long]2; Class = 'EVA_Window_Dblclk' } }; closes = 1 }
        @{ name = '저장 창이 사라짐'; change = { param($s) $s.Phase = 3 }; closes = 0 }
    ) {
        param($name, $change, $closes)
        $f = New-NoticeFake; Set-NxBoth $f 600
        $f.OtherRoom = New-ExWin 3 '테스트방'
        $f.Change = $change
        $f.OnAbsent = { param($s, $n) if ($n -eq 3) { & $s.Change $s } }
        $r = Invoke-Nx $f
        $r.Reason | Should Be 'notice-recheck'
        (Get-ExCalls $f 'Paste:*').Count | Should Be 0
        (Get-NxNoticeShown $r) | Should Be 1
        $f.Notes.Count | Should Be 1
        $f.Notes[0] | Should Match '^notice-wait ms=\d+ end=recheck$'
        (Get-ExCalls $f 'Close:*').Count | Should Be $closes
        @(Get-ExCalls $f 'Close:*' | Where-Object { $_ -notlike 'Close:9:*' }).Count | Should Be 0
        ($f.Polls -le 4) | Should Be $true
    }
}

Describe 'Exporter: 작은 창 대기는 kakao export 에서만 켠다' {
    It '스위치 없이 부르면(보내기의 확인용 저장) 같은 창이 떠도 지금처럼 extra-new-window 이고 새 부품을 부르지 않는다' {
        $f = New-NoticeFake; Set-NxBoth $f 2000
        $r = Invoke-Nx $f -NoSwitch
        $r.Reason | Should Be 'extra-new-window'
        $f.Polls | Should Be 0
        $f.FactsCalls.Count | Should Be 0
        $f.Notes.Count | Should Be 0
        (Get-NxNoticeShown $r) | Should Be 0
    }
    It '보내기용 내보내기 훅은 스위치를 주지 않는다' {
        (Get-DefaultSendExporter).ToString() | Should Not Match 'WaitNotice'
    }
    It '함께 뜬 창이 없으면 스위치를 켜도 부품 호출 순서·횟수가 같고 새 부품을 부르지 않는다' {
        $a = New-FakeExporter
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $a.Provider)
        $b = New-FakeExporter
        foreach ($k in 'Front', 'ProcessId', 'Facts', 'Screen', 'Scale', 'NowMs', 'LogNotice') { $b.Provider[$k] = { throw 'must not be called' } }
        [void](Export-KakaoRoomMessages -Room $roomTitle -Provider $b.Provider -WaitNotice)
        ($b.Calls -join '|') | Should Be ($a.Calls -join '|')
    }
    It '기록 단계가 실패해도 결과는 그대로다' {
        $f = New-NoticeFake; Set-NxBoth $f 600
        $f.Provider.LogNotice = { throw 'log broke' }
        (Invoke-Nx $f).Error | Should BeNullOrEmpty
    }
    It '작은 창의 제목만 읽고 그림자의 제목은 읽지 않는다' {
        $f = New-NoticeFake; Set-NxBoth $f 1000
        [void](Invoke-Nx $f)
        @($f.FactsCalls | Where-Object { $_ -eq '31:1' }).Count | Should Be 0
        @($f.FactsCalls | Where-Object { $_ -eq '30:1' }).Count | Should Not Be 0
    }
    It '기본 제공자에 대기용 부품이 있고, 기록은 방 이름 칸을 비운 info 줄이다' {
        $p = Get-DefaultExporterProvider
        foreach ($k in 'Front', 'ProcessId', 'Facts', 'Screen', 'Scale', 'NowMs', 'LogNotice') {
            ($p.ContainsKey($k) -and $p[$k] -is [scriptblock]) | Should Be $true
        }
        Use-TempHome {
            & (Get-DefaultExporterProvider).LogNotice 'notice-wait ms=250 end=gone'
            $text = [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log'), [System.Text.Encoding]::UTF8)
            $text | Should Match '\| info \| export \| - \| notice-wait ms=250 end=gone\r\n$'
        }
    }
}

# 판정에 쓰는 엄격한 읽기. 읽기 실패가 빈 제목·주인 0 으로 통과되면 안 된다.
Describe 'Win32: 새 창 판정용 읽기(읽기 실패는 예외)' {
    function New-FactsApi {
        return @{
            ClassName = { param($h) 'EVA_Window_Dblclk' }
            ProcessId = { param($h) 500 }
            Title     = { param($h) '' }
            Owner     = { param($h) [long]0 }
            Rect      = { param($h) @(10, 20, 320, 150) }
            Present   = { param($h) $true }
        }
    }
    function Test-FactsThrows($Api, [switch]$ReadTitle) {
        try { [void](Get-KakaoWindowFacts -Hwnd 30 -ReadTitle:$ReadTitle -Api $Api); return $false } catch { return $true }
    }
    It '정상이면 종류·프로세스·제목·주인·자리·크기를 돌려주고, 제목은 요청할 때만 읽는다' {
        $x = Get-KakaoWindowFacts -Hwnd 30 -ReadTitle -Api (New-FactsApi)
        ('{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}' -f $x.Class, $x.ProcessId, $x.Title, $x.Owner, $x.Left, $x.Top, $x.Width, $x.Height) | Should Be 'EVA_Window_Dblclk|500||0|10|20|310|130'
        $api = New-FactsApi; $api.Title = { param($h) throw 'must not read' }
        (Get-KakaoWindowFacts -Hwnd 30 -Api $api).Title | Should BeNullOrEmpty
    }
    It '제목 읽기 예외는 빈 제목이 아니라 예외다' {
        $api = New-FactsApi; $api.Title = { param($h) throw 'title' }
        Test-FactsThrows $api -ReadTitle | Should Be $true
    }
    It '읽는 사이에 창이 사라지면 주인 0 을 인정하지 않고 예외다' {
        $api = New-FactsApi; $api.Present = { param($h) $false }
        Test-FactsThrows $api | Should Be $true
    }
    It '읽는 사이에 종류나 프로세스가 달라지면 예외다' {
        foreach ($member in 'ClassName', 'ProcessId') {
            $n = @{ c = 0 }
            $api = New-FactsApi
            $api[$member] = { param($h) $n.c++; if ($n.c -ge 2) { 999 } else { 500 } }.GetNewClosure()
            Test-FactsThrows $api | Should Be $true
        }
    }
    It '프로세스 번호나 크기를 못 읽으면 예외다' {
        $api = New-FactsApi; $api.ProcessId = { param($h) 0 }
        Test-FactsThrows $api | Should Be $true
        $api = New-FactsApi; $api.Rect = { param($h) @(0, 0, 0, 0) }
        Test-FactsThrows $api | Should Be $true
    }
    It '실제 읽기: 화면 밖에 만든 시험 창은 읽히고, 숨은 창과 없는 창 번호는 예외다' {
        if (-not ('ExporterFactsTestWin' -as [type])) {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class ExporterFactsTestWin {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowExW(int ex, string cls, string title, int style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll", SetLastError = true)] static extern bool DestroyWindow(IntPtr h);
    // WS_EX_TOOLWINDOW|WS_EX_NOACTIVATE, WS_POPUP(|WS_VISIBLE): 작업 표시줄에 없고 앞으로 나오지 않으며 화면 밖에 있다.
    public static long Create(bool visible) { return CreateWindowExW(0x08000080, "STATIC", "facts-test", unchecked((int)(visible ? 0x90000000u : 0x80000000u)), -32000, -32000, 40, 30, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero).ToInt64(); }
    public static void Destroy(long h) { DestroyWindow(new IntPtr(h)); }
}
"@
        }
        $shown = [ExporterFactsTestWin]::Create($true); $hidden = [ExporterFactsTestWin]::Create($false)
        try {
            $x = Get-KakaoWindowFacts -Hwnd $shown -ReadTitle
            $x.Title | Should BeExactly 'facts-test'
            $x.ProcessId | Should Be $PID
            $x.Owner | Should Be 0
            ('{0}x{1}' -f $x.Width, $x.Height) | Should Be '40x30'
            $threw = $false
            try { [void](Get-KakaoWindowFacts -Hwnd $hidden) } catch { $threw = $true }
            $threw | Should Be $true
            $threw = $false
            try { [void](Get-KakaoWindowFacts -Hwnd 305419896) } catch { $threw = $true }
            $threw | Should Be $true
        }
        finally { [ExporterFactsTestWin]::Destroy($shown); [ExporterFactsTestWin]::Destroy($hidden) }
    }
    It '실제 모니터 읽기: 숨은 시험 창의 작업 영역과 주 모니터 여부를 돌려주고, 없는 창 번호는 예외다' {
        Add-Type -AssemblyName System.Windows.Forms
        $form = New-Object System.Windows.Forms.Form
        try {
            $form.StartPosition = 'Manual'; $form.Location = New-Object System.Drawing.Point(0, 0)
            $m = Get-KakaoMonitorWork -Hwnd ([long]$form.Handle)
            ($m.Right -gt $m.Left -and $m.Bottom -gt $m.Top) | Should Be $true
            $m.Primary | Should Be $true
        }
        finally { $form.Dispose() }
        $threw = $false
        try { [void](Get-KakaoMonitorWork -Hwnd 305419896) } catch { $threw = $true }
        $threw | Should Be $true
    }
}

# 연결 지점을 만든다(대상은 같은 임시 홈 부모의 outside). 지울 때는 연결만 지운다(대상은 그대로).
function New-ExLink([string]$Link) {
    $outside = [System.IO.Path]::Combine((Split-Path -Parent $env:KAKAO_KIT_HOME), 'outside')
    [void][System.IO.Directory]::CreateDirectory($outside)
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $Link))
    if ([System.IO.Directory]::Exists($Link)) { [System.IO.Directory]::Delete($Link) }
    New-Item -ItemType Junction -Path $Link -Value $outside | Out-Null
    return $outside
}
function Remove-ExLink([string]$Link) {
    if ([System.IO.Directory]::Exists($Link) -and ([System.IO.File]::GetAttributes($Link) -band [System.IO.FileAttributes]::ReparsePoint)) { [System.IO.Directory]::Delete($Link) }
}
# 진행 중에 verify 를 링크로 바꿔치기한다. 링크 너머에는 같은 이름의 남의 파일을 둔다.
function Switch-ExLink {
    $script:exOutside = New-ExLink ([System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify'))
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($script:exOutside, 'v0123456789ab.txt'), 'keep')
}
function Get-ExLeftWarnings { return @(Get-KitWarningEntries | Where-Object { $_.Key -ceq 'export.tempFileLeft' }).Count }

Describe 'Exporter: 임시 저장 자리의 링크·기존 항목' {
    It '저장 폴더나 데이터 폴더가 링크면 폴더를 만들기 전에 멈추고 키를 하나도 보내지 않는다' {
        foreach ($at in 'verify', 'data') {
            Use-TempHome {
                $link = if ($at -ceq 'verify') { [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify') } else { $env:KAKAO_KIT_HOME }
                $outside = New-ExLink $link
                try {
                    $f = New-FakeExporter
                    $f.Provider.MakePath = (Get-DefaultExporterProvider).MakePath
                    $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
                    ($at + ' ' + $e.Data['kitReason'] + ' ' + $e.ExitCode) | Should BeExactly ($at + ' export.storeLinked 3')
                    (Get-KeyCalls $f).Count | Should Be 0
                    @(Get-ChildItem -LiteralPath $outside -Force).Count | Should Be 0
                }
                finally { Remove-ExLink $link }
            }
        }
    }

    It '링크인지 확인하지 못하면 폴더를 만들지 않고 키를 보내지 않는다' {
        Use-TempHome {
            function Get-KitPathLinkState { param([string]$FullPath) return 'unknown' }
            $f = New-FakeExporter
            $f.Provider.MakePath = (Get-DefaultExporterProvider).MakePath
            $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
            $e.Data['kitReason'] | Should BeExactly 'export.storeUnverified'
            $e.ExitCode | Should Be 3
            (Get-KeyCalls $f).Count | Should Be 0
            [System.IO.Directory]::Exists($env:KAKAO_KIT_HOME) | Should Be $false
        }
    }

    It '새 임시 이름 자리에 이미 항목이 있으면 키를 보내지 않고 지우지도 않는다' {
        Use-TempHome {
            [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify'))
            function Test-ExporterTempOccupied { param([string]$Path) return $true }
            $f = New-FakeExporter
            $f.Provider.MakePath = (Get-DefaultExporterProvider).MakePath
            $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $f.Provider }
            $e.Data['kitReason'] | Should BeExactly 'temp-path-occupied'
            (Get-KeyCalls $f).Count | Should Be 0
            (Get-ExCalls $f 'Delete').Count | Should Be 0
        }
    }

    It 'Enter 직전에 저장 폴더가 링크로 바뀌었으면 Enter 를 보내지 않고, 링크 너머의 파일을 지우지 않고 알린다' {
        Use-TempHome {
            $verify = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify')
            [void][System.IO.Directory]::CreateDirectory($verify)
            $script:exFake = New-FakeExporter
            $script:exFake.Path = [System.IO.Path]::Combine($verify, 'v0123456789ab.txt')
            $script:exFake.Provider.FileNameValue = { param($dlg) Switch-ExLink; return $script:exFake.Pasted }
            try {
                Clear-KitWarnings
                $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $script:exFake.Provider }
                $e.Data['kitReason'] | Should BeExactly 'export.storeLinked'
                (Get-ExCalls $script:exFake 'Enter:*').Count | Should Be 0
                (Get-ExCalls $script:exFake 'Delete').Count | Should Be 0
                [System.IO.File]::ReadAllText([System.IO.Path]::Combine($script:exOutside, 'v0123456789ab.txt')) | Should BeExactly 'keep'
                Get-ExLeftWarnings | Should Be 1
            }
            finally { Remove-ExLink $verify; Clear-KitWarnings }
        }
    }

    It 'Enter 직전에 임시 저장 자리에 항목이 생겼으면 Enter 를 보내지 않고 덮어쓰지도 지우지도 않는다' {
        Use-TempHome {
            $verify = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify')
            [void][System.IO.Directory]::CreateDirectory($verify)
            $script:exFake = New-FakeExporter
            $script:exFake.Path = [System.IO.Path]::Combine($verify, 'v0123456789ab.txt')
            $script:exFake.Provider.FileNameValue = { param($dlg) [System.IO.File]::WriteAllText($script:exFake.Path, 'keep'); return $script:exFake.Pasted }
            try {
                Clear-KitWarnings
                $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $script:exFake.Provider }
                $e.Data['kitReason'] | Should BeExactly 'enter-occupied'
                $e.ExitCode | Should Be 2
                (Get-ExCalls $script:exFake 'Enter:*').Count | Should Be 0
                (Get-ExCalls $script:exFake 'Delete').Count | Should Be 0
                [System.IO.File]::ReadAllText($script:exFake.Path) | Should BeExactly 'keep'
                Get-ExLeftWarnings | Should Be 1
            }
            finally { Clear-KitWarnings }
        }
    }

    It '저장 Enter 를 보내기 전에 멈추면 그 자리에 생긴 파일을 지우지 않고 알리며, 늦게 지울 경로도 넘기지 않는다' {
        Use-TempHome {
            $verify = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify')
            [void][System.IO.Directory]::CreateDirectory($verify)
            $script:exFake = New-FakeExporter
            $script:exFake.Path = [System.IO.Path]::Combine($verify, 'v0123456789ab.txt')
            $script:exFake.DialogAppears = $false
            $script:exFake.Provider.PressCtrlS = { param($hwnd, $title) [System.IO.File]::WriteAllText($script:exFake.Path, 'keep'); $script:exFake.Phase = 1 }
            $sent = @{ Path = $null }
            try {
                Clear-KitWarnings
                $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $script:exFake.Provider -SentTemp $sent }
                $e.Data['kitReason'] | Should BeExactly 'save-dialog-missing'
                (Get-ExCalls $script:exFake 'Delete').Count | Should Be 0
                [System.IO.File]::ReadAllText($script:exFake.Path) | Should BeExactly 'keep'
                $sent.Path | Should BeNullOrEmpty
                Get-ExLeftWarnings | Should Be 1
            }
            finally { Clear-KitWarnings }
        }
    }

    It 'Enter 뒤에 저장 폴더가 링크로 바뀌면 파일을 읽지도 넘기지도 지우지도 않고 알린다' {
        foreach ($at in 'PressEnter', 'FileReady', 'ReadExport') {
            Use-TempHome {
                $verify = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'verify')
                [void][System.IO.Directory]::CreateDirectory($verify)
                $script:exFake = New-FakeExporter
                $script:exFake.Path = [System.IO.Path]::Combine($verify, 'v0123456789ab.txt')
                $script:exRead = 0
                $script:exHanded = 0
                $script:exFake.Provider.ReadExport = { param($p) $script:exRead++; return $script:exFake.Parsed }
                if ($at -ceq 'PressEnter') { $script:exFake.Provider.PressEnter = { param($dlg, $title, $finalCheck) & $finalCheck; $script:exFake.Phase = 2; Switch-ExLink } }
                if ($at -ceq 'FileReady') { $script:exFake.Provider.FileReady = { param($p) Switch-ExLink; return $true } }
                if ($at -ceq 'ReadExport') { $script:exFake.Provider.ReadExport = { param($p) $script:exRead++; Switch-ExLink; return $script:exFake.Parsed } }
                try {
                    Clear-KitWarnings
                    $e = Get-ThrownError { Export-KakaoRoomMessages -Room $roomTitle -Provider $script:exFake.Provider -OnExportFile { param($p) $script:exHanded++ } }
                    ($at + ' ' + $e.Data['kitReason']) | Should BeExactly ($at + ' export.storeLinked')
                    ($at + ' ' + $script:exRead) | Should BeExactly ($at + $(if ($at -ceq 'ReadExport') { ' 1' } else { ' 0' }))
                    $script:exHanded | Should Be 0
                    (Get-ExCalls $script:exFake 'Delete').Count | Should Be 0
                    [System.IO.File]::ReadAllText([System.IO.Path]::Combine($script:exOutside, 'v0123456789ab.txt')) | Should BeExactly 'keep'
                    Get-ExLeftWarnings | Should Be 1
                }
                finally { Remove-ExLink $verify; Clear-KitWarnings }
            }
        }
    }
}
