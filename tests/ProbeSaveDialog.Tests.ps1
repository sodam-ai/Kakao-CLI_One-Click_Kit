$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32')
. (Join-Path $here '_Load.ps1')
$probePath = Join-Path $kitRoot 'tools\Probe-SaveDialog.ps1'
. $probePath

# 저장 창의 주인 창을 읽기만 하는 확인 도구(사람이 직접 연 저장 창을 본다). 가짜 창 목록과, 이 시험이 만든 보이지 않는 창으로 확인한다.
function New-PWin([long]$Hwnd, [string]$Title, [string]$Class = 'EVA_Window_Dblclk') { [pscustomobject]@{ Hwnd = $Hwnd; Title = $Title; Class = $Class; ProcessName = 'KakaoTalk' } }
function Get-PWindows { @((New-PWin 1 '카카오톡'), (New-PWin 2 '비밀시험방'), (New-PWin 3 '다른비밀방'), (New-PWin 9 '다른 이름으로 저장' '#32770')) }
function Get-PFacts([long]$Owner, [long]$RootOwner, $Windows = (Get-PWindows)) {
    return Get-SaveDialogFacts -Windows $Windows -Room '비밀시험방' -Owner { param($h) $Owner }.GetNewClosure() -RootOwner { param($h) $RootOwner }.GetNewClosure()
}

Describe 'ProbeSaveDialog: 주인 창 판정' {
    It 'says the room window owns the dialog only when the owner handle is that room window' {
        $f = Get-PFacts 2 2
        $f.roomWindows | Should Be 1
        $f.saveDialogs | Should Be 1
        $f.ownerIsRoom | Should Be $true
        $f.rootOwnerIsRoom | Should Be $true
        $f.ownerIsMain | Should Be $false
        $f.ownerIsNone | Should Be $false
    }
    It 'tells apart the main window, another room, a hidden window and no owner' {
        (Get-PFacts 1 1).ownerIsMain | Should Be $true
        (Get-PFacts 1 1).ownerIsRoom | Should Be $false
        $other = Get-PFacts 3 3
        $other.ownerIsRoom | Should Be $false
        $other.ownerIsVisibleKakaoWindow | Should Be $true
        (Get-PFacts 77 2).ownerIsVisibleKakaoWindow | Should Be $false
        (Get-PFacts 77 2).rootOwnerIsRoom | Should Be $true
        (Get-PFacts 0 0).ownerIsNone | Should Be $true
    }
    It 'judges nothing unless there is exactly one room window and exactly one save dialog' {
        foreach ($windows in @(
                , @((New-PWin 1 '카카오톡'), (New-PWin 2 '비밀시험방')),
                , @((New-PWin 1 '카카오톡'), (New-PWin 9 '다른 이름으로 저장' '#32770')),
                , @((New-PWin 2 '비밀시험방'), (New-PWin 4 '비밀시험방'), (New-PWin 9 '다른 이름으로 저장' '#32770')),
                , @((New-PWin 2 '비밀시험방'), (New-PWin 9 '다른 이름으로 저장' '#32770'), (New-PWin 8 '다른 이름으로 저장' '#32770')),
                , @((New-PWin 2 '비밀시험방'), (New-PWin 9 '다른 이름으로 저장' 'EVA_Window_Dblclk')))) {
            $f = Get-PFacts 2 2 $windows
            $null -eq $f.ownerIsRoom | Should Be $true
            $null -eq $f.rootOwnerIsRoom | Should Be $true
        }
    }
    It 'prints no window title, room name or handle' {
        $text = (@(Format-SaveDialogFacts -Facts (Get-PFacts 2 2)) -join "`n")
        $text | Should Match 'ownerIsRoom=True'
        $text | Should Not Match '비밀|카카오톡|저장'
    }
}

Describe 'ProbeSaveDialog: 실제 윈도우 조회와 소스 규칙' {
    It 'the real owner lookup returns the owner of a window made by this test, and 0 for a window without one' {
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
            Get-WindowOwnerHandle -Hwnd $hb | Should Be $ha
            Get-WindowOwnerHandle -Hwnd $hc | Should Be $hb
            Get-WindowRootOwnerHandle -Hwnd $hc | Should Be $ha
            Get-WindowOwnerHandle -Hwnd $ha | Should Be 0
            Get-WindowRootOwnerHandle -Hwnd $ha | Should Be 0
        }
        finally { $c.Dispose(); $b.Dispose(); $a.Dispose() }
    }
    It 'the tool only reads: no key, click, focus, close, clipboard or file-writing call in its source' {
        $src = [System.IO.File]::ReadAllText($probePath, (New-Object System.Text.UTF8Encoding($false)))
        $src | Should Not Match '(?i)Send-KeyCombo|SendCombo|SendInput|SendKeys|ClickAt|RelClick|SetForeground|PostClose|PostMessage|SendMessage|Close-KakaoWindow|ShowWindow|Clipboard|WriteAll|AppendAll|Set-Content|Out-File|Add-Content|Remove-Item|Start-Process'
    }
}
