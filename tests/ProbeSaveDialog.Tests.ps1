$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32')
. (Join-Path $here '_Load.ps1')
$probePath = Join-Path $kitRoot 'tools\Probe-SaveDialog.ps1'
. $probePath

# 저장 창의 주인 창을 읽기만 하는 확인 도구(사람이 직접 연 저장 창을 본다). 가짜 창 목록과, 이 시험이 만든 보이지 않는 창으로 확인한다.
function New-PWin([long]$Hwnd, [string]$Title, [string]$Class = 'EVA_Window_Dblclk') { [pscustomobject]@{ Hwnd = $Hwnd; Title = $Title; Class = $Class; ProcessName = 'KakaoTalk' } }
function Get-PWindows { @((New-PWin 1 '카카오톡'), (New-PWin 2 '비밀시험방'), (New-PWin 3 '다른비밀방'), (New-PWin 9 '다른 이름으로 저장' '#32770')) }
# $Map: 창 번호 -> 주인 번호(없으면 0)
function Get-PFacts([hashtable]$Map, $Windows = (Get-PWindows), $After = $null, [string]$ClassName = 'EVA_Window_Dblclk') {
    if ($null -eq $After) { $After = $Windows }
    return Get-SaveDialogFacts -Windows $Windows -Room '비밀시험방' `
        -Owner { param($h) if ($Map.ContainsKey([int]$h)) { $Map[[int]$h] } else { 0 } }.GetNewClosure() `
        -Recheck { $After }.GetNewClosure() -ClassOf { param($h) $ClassName }.GetNewClosure()
}

Describe 'ProbeSaveDialog: 주인 창 판정' {
    It 'says the room window owns the dialog only when the direct owner is that room window' {
        $f = Get-PFacts @{ 9 = 2 }
        $f.roomWindows | Should Be 1
        $f.saveDialogs | Should Be 1
        $f.dialogStable | Should Be $true
        $f.ownerIsRoom | Should Be $true
        $f.chainContainsRoom | Should Be $true
        $f.topOwnerIsRoom | Should Be $true
        $f.chainLength | Should Be 1
        $f.ownerIsMain | Should Be $false
        $f.ownerIsNone | Should Be $false
    }
    It 'tells apart the main window, another room, a hidden middle window and no owner' {
        (Get-PFacts @{ 9 = 1 }).ownerIsMain | Should Be $true
        (Get-PFacts @{ 9 = 1 }).chainContainsRoom | Should Be $false
        $other = Get-PFacts @{ 9 = 3 }
        $other.ownerIsRoom | Should Be $false
        $other.ownerIsVisibleKakaoWindow | Should Be $true
        $hidden = Get-PFacts @{ 9 = 77; 77 = 2; 2 = 1 }
        $hidden.ownerIsRoom | Should Be $false
        $hidden.ownerIsVisibleKakaoWindow | Should Be $false
        $hidden.chainContainsRoom | Should Be $true
        $hidden.topOwnerIsRoom | Should Be $false
        $hidden.chainLength | Should Be 3
        (Get-PFacts @{}).ownerIsNone | Should Be $true
        (Get-PFacts @{}).chainLength | Should Be 0
    }
    It 'stops on an owner loop' {
        (Get-PFacts @{ 9 = 5; 5 = 6; 6 = 5 }).chainLength | Should BeLessThan 21
    }
    It 'judges nothing when the save window is gone (or became something else) by the time the owner was read' {
        $cases = New-Object System.Collections.ArrayList
        [void]$cases.Add(@((New-PWin 1 '카카오톡'), (New-PWin 2 '비밀시험방')))
        [void]$cases.Add(@((New-PWin 2 '비밀시험방'), (New-PWin 9 '다른 창' '#32770')))
        foreach ($after in $cases) {
            $after[0].Hwnd -is [long] | Should Be $true
            $f = Get-PFacts @{} (Get-PWindows) $after
            $f.dialogStable | Should Be $false
            $null -eq $f.ownerIsNone | Should Be $true
            $null -eq $f.ownerIsRoom | Should Be $true
            $null -eq $f.chainContainsRoom | Should Be $true
        }
    }
    It 'judges nothing unless there is exactly one room window and exactly one save dialog; a dialog with the room title is not a room window' {
        # 기준: 같은 주인 지도에서 정상 창 목록은 판정이 나온다(아래 경우들이 "원래 판정 안 되는 자료"가 아님을 보인다).
        (Get-PFacts @{ 9 = 2 }).ownerIsRoom | Should Be $true
        $cases = New-Object System.Collections.ArrayList
        [void]$cases.Add(@((New-PWin 1 '카카오톡'), (New-PWin 2 '비밀시험방')))
        [void]$cases.Add(@((New-PWin 1 '카카오톡'), (New-PWin 9 '다른 이름으로 저장' '#32770')))
        [void]$cases.Add(@((New-PWin 2 '비밀시험방'), (New-PWin 4 '비밀시험방'), (New-PWin 9 '다른 이름으로 저장' '#32770')))
        [void]$cases.Add(@((New-PWin 2 '비밀시험방'), (New-PWin 9 '다른 이름으로 저장' '#32770'), (New-PWin 8 '다른 이름으로 저장' '#32770')))
        [void]$cases.Add(@((New-PWin 2 '비밀시험방' '#32770'), (New-PWin 9 '다른 이름으로 저장' '#32770')))
        [void]$cases.Add(@((New-PWin 2 '비밀시험방'), (New-PWin 9 '다른 이름으로 저장' 'EVA_Window_Dblclk')))
        $cases.Count | Should Be 6
        foreach ($windows in $cases) {
            $windows[0].Hwnd -is [long] | Should Be $true
            $f = Get-PFacts @{ 9 = 2 } $windows
            $null -eq $f.ownerIsRoom | Should Be $true
            $null -eq $f.chainContainsRoom | Should Be $true
        }
    }
    It 'prints only names it knows, numbers, True/False and a plain class name: no title, room name or odd class text' {
        foreach ($className in 'EVA_Window_Dblclk', '비밀시험방', 'has space', ('A' * 100)) {
            $lines = @(Format-SaveDialogFacts -Facts (Get-PFacts @{ 9 = 2 } (Get-PWindows) $null $className))
            foreach ($line in $lines) { $line | Should Match '^(roomWindows|mainWindows|saveDialogs|dialogStable|ownerIsRoom|chainContainsRoom|topOwnerIsRoom|chainLength|ownerIsMain|ownerIsNone|ownerIsVisibleKakaoWindow|ownerClass)=(True|False|\d+|EVA_Window_Dblclk|other)?$' }
            $lines.Count | Should Be 12
        }
    }
}

Describe 'ProbeSaveDialog: 실제 윈도우 조회와 소스 규칙' {
    It 'the real owner lookup follows the owners of windows made by this test, and gives 0 for a window without one' {
        Add-Type -AssemblyName System.Windows.Forms
        $a = New-Object System.Windows.Forms.Form
        $b = New-Object System.Windows.Forms.Form
        $c = New-Object System.Windows.Forms.Form
        try {
            $ha = [long]$a.Handle
            $b.Owner = $a
            $hb = [long]$b.Handle
            $c.Owner = $b
            $hc = [long]$c.Handle
            Get-WindowOwnerHandle -Hwnd $hc | Should Be $hb
            Get-WindowOwnerHandle -Hwnd $ha | Should Be 0
            (@(Get-OwnerChain -Hwnd $hc -Owner { param($h) Get-WindowOwnerHandle -Hwnd $h }) -join ',') | Should Be "$hb,$ha"
        }
        finally { $c.Dispose(); $b.Dispose(); $a.Dispose() }
    }
    It 'asks for the room name at a prompt, so the name is not on the command line' {
        $src = [System.IO.File]::ReadAllText($probePath, (New-Object System.Text.UTF8Encoding($false)))
        $src | Should Match 'Read-Host'
        $src | Should Not Match '(?i)param\(\s*\[string\]\$Room\s*\)\s*\r?\n\s*\r?\nif'
        $src | Should Not Match '-Room\s+"<'
    }
    It 'the tool only reads: no key, click, focus, close, clipboard or file-writing call in its source' {
        $src = [System.IO.File]::ReadAllText($probePath, (New-Object System.Text.UTF8Encoding($false)))
        $src | Should Not Match '(?i)Send-KeyCombo|SendCombo|SendInput|SendKeys|ClickAt|RelClick|SetForeground|PostClose|PostMessage|SendMessage|Close-KakaoWindow|ShowWindow|Clipboard|WriteAll|AppendAll|Set-Content|Out-File|Add-Content|Remove-Item|Start-Process'
    }
}
