$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Clip')
. (Join-Path $here '_Load.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# 시험은 사용자의 실제 클립보드를 잠깐 빌려 쓴다. 이미지·파일이 들어 있으면 잃지 않도록 시험을 건너뛴다.
# 복원은 메모리에 담긴 형식(HTML·RTF 등)까지 되돌린다. 메타파일 같은 그림 핸들 형식과 합계 상한을 넘는 자료는 돌아오지 않는다.
$skipClip = ([System.Windows.Forms.Clipboard]::ContainsImage() -or [System.Windows.Forms.Clipboard]::ContainsFileDropList() -or [System.Windows.Forms.Clipboard]::ContainsAudio())

# 이 PC에서는 윈도우 클립보드 기록·캡처 도구가 변경 직후 클립보드를 잠깐 붙잡아 읽기가 일시적으로 빈 값이 된다.
# 그래서 시험의 읽기도 기대한 값이 나올 때까지 잠깐 기다린다.
# 실제 클립보드 원문은 비교 함수 안에서만 다루고 일치 여부(참/거짓)만 돌려줘 단언 실패 메시지에 다른 앱의 글이 노출되지 않게 한다.
function Test-ClipTextSettled([string]$Expected) {
    for ($i = 0; $i -lt 40; $i++) {
        $last = ''
        try { $last = [System.Windows.Forms.Clipboard]::GetText() } catch { $last = '' }
        if ($last -ceq $Expected) { return $true }
        Start-Sleep -Milliseconds 50
    }
    return $false
}
function Test-ClipHasTextSettled([bool]$Expected) {
    $last = $null
    for ($i = 0; $i -lt 40; $i++) {
        try { $last = [System.Windows.Forms.Clipboard]::ContainsText() } catch { $last = $null }
        if ($last -eq $Expected) { return $last }
        Start-Sleep -Milliseconds 50
    }
    return $last
}
function Set-ClipText([string]$Text) {
    for ($i = 0; $i -lt 5; $i++) {
        try { [System.Windows.Forms.Clipboard]::SetDataObject($Text, $true, 10, 100); return } catch { Start-Sleep -Milliseconds 100 }
    }
    throw 'test helper could not set the clipboard'
}

# 본문을 실행하고, 끝나면 원래 글이면 되돌린 뒤 되읽어 확인하고 비어 있었으면 비운다.
function Use-ClipboardSandbox([scriptblock]$Body) {
    $snapshot = Get-ClipboardSnapshot
    $bodyError = $null
    try { & $Body }
    catch {
        $bodyError = $_
        throw
    }
    finally {
        try {
            # 키트의 쓰기는 번호를 확인해야만 되므로, 지금 번호를 읽고 그 사이에 안 바뀐 때만 되돌린다.
            $now = (& $script:KitClipApi.Capture 0).Sequence
            if ((Restore-ClipboardSnapshot -Snapshot $snapshot -ExpectSequence $now) -ceq 'changed') { throw 'clipboard changed while the test was putting it back' }
        }
        catch {
            if ($null -ne $bodyError) {
                $bodyType = $bodyError.Exception.GetType().Name
                $bodyLine = $bodyError.InvocationInfo.ScriptLineNumber
                $restoreType = $_.Exception.GetType().Name
                $restoreLine = $_.InvocationInfo.ScriptLineNumber
                throw ("body failed ({0} at line {1}) | clipboard restore failed ({2} at line {3})" -f $bodyType, $bodyLine, $restoreType, $restoreLine)
            }
            throw
        }
    }
}

# 제품의 접점 기본값을 불러온 직후에 붙잡아 둔다. 아래 실제 시험은 시작·끝마다 접점이 이 기본값인지(= 클립보드를 진짜로 쓰는지) 확인한다.
$realClipApi = $script:KitClipApi
function Assert-KitClipApiIsReal {
    if (-not [object]::ReferenceEquals($script:KitClipApi, $realClipApi)) { throw 'clipboard seam is not the real one (a fake was left behind)' }
}

Describe 'Clip: Use-TextClipboard' {
    BeforeEach { Assert-KitClipApiIsReal }
    AfterEach { Assert-KitClipApiIsReal }

    It 'puts the text on the clipboard during the action, returns its output, and restores the old text' -Skip:$skipClip {
        Use-ClipboardSandbox {
            Set-ClipText 'ORIGINAL-TEXT'
            $during = Use-TextClipboard -Text 'PASTE-ME' -Action {
                @{ matched = (Test-ClipTextSettled 'PASTE-ME'); result = 'ACTION-OK' }
            }
            $during.matched | Should Be $true
            $during.result | Should BeExactly 'ACTION-OK'
            Test-ClipTextSettled 'ORIGINAL-TEXT' | Should Be $true
        }
    }

    It 'restores the old text even if the action throws' -Skip:$skipClip {
        Use-ClipboardSandbox {
            Set-ClipText 'ORIGINAL-TEXT'
            { Use-TextClipboard -Text 'PASTE-ME' -Action { throw 'boom' } } | Should Throw 'boom'
            Test-ClipTextSettled 'ORIGINAL-TEXT' | Should Be $true
        }
    }

    It 'restores an empty clipboard to empty' -Skip:$skipClip {
        Use-ClipboardSandbox {
            Invoke-ClipboardRetry { [System.Windows.Forms.Clipboard]::Clear() } | Out-Null
            Use-TextClipboard -Text 'PASTE-ME' -Action { }
            Test-ClipHasTextSettled $false | Should Be $false
        }
    }

    It 'keeps Korean, line breaks and emoji exactly, both ways' -Skip:$skipClip {
        Use-ClipboardSandbox {
            $emoji = [char]::ConvertFromUtf32(0x1F600)
            $original = "원본 글`r`n둘째 줄 " + $emoji
            $pasted = "붙여넣을 글 한글`r`n두 번째 줄 `"따옴표`" & % ^ ! | " + $emoji
            Set-ClipText $original
            $during = Use-TextClipboard -Text $pasted -Action { Test-ClipTextSettled $pasted }
            $during | Should Be $true
            Test-ClipTextSettled $original | Should Be $true
        }
    }

    It 'keeps the pasted text out of the Windows clipboard history and cloud sync while it is on the clipboard' -Skip:$skipClip {
        Use-ClipboardSandbox {
            Set-ClipText 'ORIGINAL-TEXT'
            $formats = Use-TextClipboard -Text 'PASTE-ME' -Action {
                [void](Test-ClipTextSettled 'PASTE-ME')
                @([System.Windows.Forms.Clipboard]::GetDataObject().GetFormats())
            }
            ($formats -contains 'CanIncludeInClipboardHistory') | Should Be $true
            ($formats -contains 'CanUploadToCloudClipboard') | Should Be $true
            ($formats -contains 'ExcludeClipboardContentFromMonitorProcessing') | Should Be $true
        }
    }

    It 'never leaves an empty string behind when the original text reads back as empty for a moment' -Skip:$skipClip {
        Use-ClipboardSandbox {
            Set-ClipText 'ORIGINAL-TEXT'
            # 바로 이어서 여러 번 반복해도(윈도우 클립보드 기록이 막 읽는 순간과 겹쳐도) 원래 글이 항상 돌아와야 한다.
            for ($i = 0; $i -lt 6; $i++) {
                Use-TextClipboard -Text ('PASTE-' + $i) -Action { }
                Test-ClipTextSettled 'ORIGINAL-TEXT' | Should Be $true
            }
        }
    }

    It 'refuses an image on the clipboard before changing anything, and never runs the action' -Skip:$skipClip {
        Use-ClipboardSandbox {
            $bmp = New-Object System.Drawing.Bitmap 4, 4
            try {
                [System.Windows.Forms.Clipboard]::SetImage($bmp)
                $flag = @{ ran = $false }
                $e = Get-ThrownError { Use-TextClipboard -Text 'X' -Action { $flag.ran = $true } }
                $e.GetType().Name | Should Be 'KakaoClipboardException'
                $e.ExitCode | Should Be 3
                $e.Message | Should Match '이미지나 파일'
                $flag.ran | Should Be $false
                [System.Windows.Forms.Clipboard]::ContainsImage() | Should Be $true
            }
            finally { $bmp.Dispose() }
        }
    }

    It 'refuses a copied file list before changing anything' -Skip:$skipClip {
        Use-ClipboardSandbox {
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-clip-' + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($tmp, 'x')
            try {
                $files = New-Object System.Collections.Specialized.StringCollection
                [void]$files.Add($tmp)
                [System.Windows.Forms.Clipboard]::SetFileDropList($files)
                $e = Get-ThrownError { Use-TextClipboard -Text 'X' -Action { } }
                $e.GetType().Name | Should Be 'KakaoClipboardException'
                [System.Windows.Forms.Clipboard]::ContainsFileDropList() | Should Be $true
            }
            finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'Clip: STA 확인' {
    It 'refuses to run on a non-STA thread instead of failing in a confusing way' {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = [System.Threading.ApartmentState]::MTA
        $rs.Open()
        try {
            $ps = [powershell]::Create()
            $ps.Runspace = $rs
            [void]$ps.AddScript({
                    param($lib)
                    foreach ($n in 'Messages.ko', 'Paths', 'Errors', 'Clip') { . (Join-Path $lib ($n + '.ps1')) }
                    try { Use-TextClipboard -Text 'x' -Action { }; 'no-throw' } catch { $_.Exception.GetType().Name }
                }).AddArgument($kitLibDir)
            $out = @($ps.Invoke())
            $out[0] | Should Be 'KakaoClipboardException'
        }
        finally { $rs.Dispose() }
    }

    It 'tells the person to run via kakao.cmd and does not point to 2_메뉴열기.bat (a temporary screen that cannot take commands)' {
        $m = Get-Msg -Key 'clip.notSta'
        $m | Should Match 'kakao\.cmd'
        $m | Should Not Match '2_메뉴열기\.bat'
    }
}

# ===== 접점(seam) 가짜로 하는 보존 흐름 시험 =====
# 아래 시험은 실제 클립보드를 한 번도 건드리지 않는다. 제품이 클립보드에 닿는 호출은 Clip.ps1 의 New-KitRealClipboardApi 한 곳뿐이고,
# 이 파일은 그 접점($script:KitClipApi)을 시험 동안만 가짜로 바꾼다. 위의 실제 시험 8건은 그대로 두고 따로 돈다(이 시험이 대신하지 않는다).
# 가짜의 반환 모양은 실제와 같다: 글이 없으면 GetText() 는 ''(null 아님), 데이터가 없으면 GetDataObject() 는 $null.
function New-FakeClipState {
    param([hashtable]$Override = @{})
    $st = @{
        Image = $false; Files = $false; Audio = $false
        HasText = $false; Text = ''
        TextSeq = (New-Object 'System.Collections.Generic.List[string]')
        GetFail = 0; HideText = $null
        Formats = $null
        Extra = @(); Skipped = 0; CaptureNonText = $false; Token = $null; Seq = 10
        SetFail = 0; SetKitError = $null; SetCount = 0; LostFrom = 0; FailFrom = 0
        Refuse = @(); NoSequence = $false
        BeforeWrite = $null
        LastFormats = @(); LastKitItems = @()
        Published = (New-Object 'System.Collections.Generic.List[object]')
        Calls = (New-Object 'System.Collections.Generic.List[string]')
    }
    foreach ($k in $Override.Keys) {
        if ($k -eq 'TextSeq') { foreach ($v in $Override[$k]) { [void]$st.TextSeq.Add([string]$v) } }
        else { $st[$k] = $Override[$k] }
    }
    return $st
}

function New-FakeClipItem {
    param([uint32]$Id = 0, [string]$Name, [byte[]]$Data, [switch]$Required)
    return (New-Object 'KakaoKitClip+Item' -Property @{ Id = $Id; Name = $Name; Data = $Data; Required = [bool]$Required })
}

# 다른 프로그램(사용자)이 새로 복사한 상황: 내 표식과 이전 형식이 모두 사라지고 번호가 오른다.
function Set-FakeUserCopy {
    param([hashtable]$State, [string]$Text)
    $State.Text = $Text
    $State.HasText = $true
    $State.Extra = @()
    $State.Formats = $null
    $State.Token = $null
    $State.Seq = $State.Seq + 1
}

function New-FakeClipApi {
    param([hashtable]$St)
    $st = $St
    return @{
        ContainsImage        = { [void]$st.Calls.Add('ContainsImage'); [bool]$st.Image }.GetNewClosure()
        ContainsFileDropList = { [void]$st.Calls.Add('ContainsFileDropList'); [bool]$st.Files }.GetNewClosure()
        ContainsAudio        = { [void]$st.Calls.Add('ContainsAudio'); [bool]$st.Audio }.GetNewClosure()
        ContainsText         = { [void]$st.Calls.Add('ContainsText'); [bool]$st.HasText }.GetNewClosure()
        GetText              = {
            [void]$st.Calls.Add('GetText')
            if ($st.GetFail -gt 0) { $st.GetFail = $st.GetFail - 1; throw 'fake clipboard busy' }
            if ($st.TextSeq.Count -gt 0) { $v = $st.TextSeq[0]; $st.TextSeq.RemoveAt(0); return $v }
            if ($null -ne $st.HideText -and $st.Text -ceq $st.HideText) { return '' }
            if ($st.HasText) { return $st.Text }
            return ''
        }.GetNewClosure()
        GetDataObject        = {
            [void]$st.Calls.Add('GetDataObject')
            if ($null -eq $st.Formats) { return $null }
            $f = @($st.Formats)
            $o = New-Object psobject
            Add-Member -InputObject $o -MemberType ScriptMethod -Name GetFormats -Value { $f }.GetNewClosure()
            return $o
        }.GetNewClosure()
        Capture              = {
            param($MaxOtherBytes)
            [void]$st.Calls.Add('Capture')
            $items = @()
            if ($st.HasText) { $items += (New-Object 'KakaoKitClip+Item' -Property @{ Id = [uint32]13; Data = [System.Text.Encoding]::Unicode.GetBytes([string]$st.Text + "`0"); Required = $true }) }
            $items += @($st.Extra)
            return [pscustomobject]@{ NonText = [bool]$st.CaptureNonText; Skipped = [int]$st.Skipped; Sequence = [uint32]$st.Seq; Formats = $items }
        }.GetNewClosure()
        Write                = {
            param($Token, $ExpectSequence, $Formats, $Recovery)
            [void]$st.Calls.Add('Write')
            if ($null -ne $st.SetKitError) { throw $st.SetKitError }
            if ($st.SetFail -gt 0) { $st.SetFail = $st.SetFail - 1; throw 'fake clipboard busy' }
            if ($st.FailFrom -gt 0 -and $st.SetCount -ge ($st.FailFrom - 1)) { throw 'fake clipboard busy' }
            if ($null -ne $st.BeforeWrite) { & $st.BeforeWrite $st }
            $result = [pscustomobject]@{ Status = 0; Dropped = 0; Sequence = [uint32]0 }
            # 진짜 접점과 같은 규칙: 복원(Token 있음)은 내 표식이 남아 있고 번호가 넣은 직후와 같을 때만(0 은 표식만), 그 밖의 쓰기는 번호가 확인될 때만.
            if ($null -ne $Token) {
                $owned = ($null -ne $st.Token) -and ((@($st.Token) -join ',') -ceq (@($Token) -join ','))
                if (-not ($owned -and ($ExpectSequence -eq 0 -or $st.Seq -eq $ExpectSequence))) { $result.Status = 1; return $result }
            }
            elseif ($ExpectSequence -eq 0 -or $st.Seq -ne $ExpectSequence) { $result.Status = 1; return $result }
            $st.SetCount = $st.SetCount + 1
            if ($st.LostFrom -gt 0 -and $st.SetCount -ge $st.LostFrom) { return $result }
            if ($null -eq $Token) { $st.LastKitItems = @($Formats) }
            # 순서대로 넣는다. Refuse('몇 번째 쓰기:시도:형식')에 든 형식은 안 들어간다. 필수 형식이면 지우고 recovery 를 쓰고, 그것도 안 되면 비운다.
            $attempts = @(, @($Formats))
            if ($null -ne $Recovery) { $attempts += , @($Recovery) }
            $done = $false
            for ($pass = 1; $pass -le $attempts.Count -and -not $done; $pass++) {
                $used = $pass; $names = @(); $extra = @(); $text = $null; $mine = $null; $dropped = 0; $done = $true
                foreach ($item in $attempts[$pass - 1]) {
                    $name = $(if ($item.Id -eq 13) { 'UnicodeText' } elseif ($item.Name) { $item.Name } else { 'id' + $item.Id })
                    if (@($st.Refuse) -contains ('{0}:{1}:{2}' -f $st.SetCount, $pass, $name)) {
                        if ($item.Required) { $done = $false; break }
                        $dropped++; continue
                    }
                    $names += $name
                    if ($item.Id -eq 13) { $text = ([System.Text.Encoding]::Unicode.GetString($item.Data) -split "`0")[0] }
                    elseif ($item.Name -ceq 'KakaoKitClipboardOwner') { $mine = $item.Data }
                    else { $extra += $item }
                }
                [void]$st.Published.Add([object[]]$names)
            }
            if (-not $done) { $names = @(); $extra = @(); $text = $null; $mine = $null; $result.Status = 3 }
            else {
                if ($used -eq 2) { $result.Status = 2 }
                $result.Dropped = $dropped
            }
            $st.LastFormats = $names
            $st.Extra = $extra
            $st.Token = $mine
            $st.HasText = ($null -ne $text)
            $st.Text = [string]$text
            $st.Formats = $null
            $st.Seq = $st.Seq + 1
            if ($result.Status -eq 0 -and $null -eq $Token) {
                # 진짜처럼 닫을 때 번호가 한 번 더 오르고, 그 뒤의 번호를 알려 준다.
                $st.Seq = $st.Seq + 1
                if (-not $st.NoSequence) { $result.Sequence = [uint32]$st.Seq }
            }
            return $result
        }.GetNewClosure()
    }
}

# 가짜를 끼우고 본문을 돌린 뒤 반드시(예외여도) 원래 접점으로 되돌린다.
function Use-FakeClipboard {
    param([Parameter(Mandatory)][hashtable]$State, [Parameter(Mandatory)][scriptblock]$Body)
    $saved = $script:KitClipApi
    try {
        $script:KitClipApi = New-FakeClipApi -St $State
        & $Body
    }
    finally { $script:KitClipApi = $saved }
}

function Get-FakeCallCount {
    param([hashtable]$State, [string]$Name)
    return @($State.Calls | Where-Object { $_ -ceq $Name }).Count
}

Describe 'Clip: 가짜 접점으로 보존 흐름 확인 (실제 클립보드 접촉 0)' {
    It 'swaps the seam only for the body and puts the real one back, even when the body throws' {
        Assert-KitClipApiIsReal
        $st = New-FakeClipState
        Use-FakeClipboard -State $st -Body { [object]::ReferenceEquals($script:KitClipApi, $realClipApi) | Should Be $false }
        Assert-KitClipApiIsReal
        $e = Get-ThrownError { Use-FakeClipboard -State $st -Body { throw 'boom' } }
        $e.Message | Should Match 'boom'
        Assert-KitClipApiIsReal
    }

    It 'restores the original text when its first reads come back empty for a moment, without clearing' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; TextSeq = @('', '', '', '', '') }
        Use-FakeClipboard -State $st -Body {
            $r = Use-TextClipboard -Text 'PASTE-ME' -Action { 'ACTION-OK' }
            $r | Should BeExactly 'ACTION-OK'
        }
        ($st.Text -ceq 'ORIGINAL') | Should Be $true
        $st.HasText | Should Be $true
        ($st.LastFormats -contains 'UnicodeText') | Should Be $true
        (Get-FakeCallCount $st 'Write') | Should Be 2
    }

    It 'treats text that stays empty for 20 reads as an empty clipboard: nothing to keep, so it is cleared afterwards' {
        $st = New-FakeClipState @{ HasText = $true; Text = '' }
        Use-FakeClipboard -State $st -Body {
            [void](Use-TextClipboard -Text 'PASTE-ME' -Action { })
        }
        $st.HasText | Should Be $false
        @($st.LastFormats).Count | Should Be 0
        (Get-FakeCallCount $st 'Write') | Should Be 2
        # 빈 글 20번 읽기 + 붙여넣은 글이 읽히는지 확인하는 1번.
        (Get-FakeCallCount $st 'GetText') | Should Be 21
    }

    It 'treats two empty data reads as an empty clipboard (null data, and data with no formats)' {
        foreach ($formats in @($null, @())) {
            $st = New-FakeClipState @{ HasText = $false; Formats = $formats }
            Use-FakeClipboard -State $st -Body {
                $snap = Get-ClipboardSnapshot
                $snap.HasText | Should Be $false
            }
            (Get-FakeCallCount $st 'GetDataObject') | Should Be 2
        }
    }

    It 'gives up with clip.busy when the text never reads (40 tries)' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; GetFail = 1000 }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Get-ClipboardSnapshot }
            $e.GetType().Name | Should Be 'KakaoClipboardException'
            $e.Data['kitReason'] | Should Be 'clip.busy'
        }
        (Get-FakeCallCount $st 'GetText') | Should Be 40
    }

    It 'retries a busy write 5 times and then stops with clip.busy' {
        $st = New-FakeClipState @{ SetFail = 1000 }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Set-KitClipboardText -Text 'PASTE-ME' }
            $e.GetType().Name | Should Be 'KakaoClipboardException'
            $e.Data['kitReason'] | Should Be 'clip.busy'
        }
        (Get-FakeCallCount $st 'Write') | Should Be 5
    }

    It 'does not retry when the kit itself refused (exception of the kit passes through at once)' {
        $st = New-FakeClipState
        $st.SetKitError = (New-ClipboardError -Key 'clip.nonText')
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Set-KitClipboardText -Text 'PASTE-ME' }
            $e.GetType().Name | Should Be 'KakaoClipboardException'
            $e.Data['kitReason'] | Should Be 'clip.nonText'
        }
        (Get-FakeCallCount $st 'Write') | Should Be 1
    }

    foreach ($case in @(
            @{ Name = 'an image'; State = @{ Image = $true } },
            @{ Name = 'a copied file list'; State = @{ Files = $true } },
            @{ Name = 'audio'; State = @{ Audio = $true } },
            @{ Name = 'other non-text data'; State = @{ HasText = $false; Formats = @('Bitmap') } }
        )) {
        It ('refuses ' + $case.Name + ' on the clipboard before changing anything, and never runs the action') {
            $st = New-FakeClipState $case.State
            $flag = @{ ran = $false }
            Use-FakeClipboard -State $st -Body {
                $e = Get-ThrownError { Use-TextClipboard -Text 'X' -Action { $flag.ran = $true } }
                $e.GetType().Name | Should Be 'KakaoClipboardException'
                $e.ExitCode | Should Be 3
                $e.Data['kitReason'] | Should Be 'clip.nonText'
            }
            $flag.ran | Should Be $false
            (Get-FakeCallCount $st 'Write') | Should Be 0
        }
    }

    It 'marks the pasted text as excluded from the clipboard history and cloud sync, but not the restored original' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL' }
        Use-FakeClipboard -State $st -Body {
            $during = Use-TextClipboard -Text 'PASTE-ME' -Action { , @($st.LastFormats) }
            ($during -contains 'CanIncludeInClipboardHistory') | Should Be $true
            ($during -contains 'CanUploadToCloudClipboard') | Should Be $true
            ($during -contains 'ExcludeClipboardContentFromMonitorProcessing') | Should Be $true
        }
        ($st.Text -ceq 'ORIGINAL') | Should Be $true
        ($st.LastFormats -contains 'CanIncludeInClipboardHistory') | Should Be $false
    }

    It 'stops with clip.setFailed when the pasted text never reads back, and never runs the action' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; HideText = 'PASTE-ME' }
        $flag = @{ ran = $false }
        $warn = New-Object 'System.Collections.Generic.List[string]'
        function Add-KitWarning { param($Warning, $Key) [void]$warn.Add($Key) }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Use-TextClipboard -Text 'PASTE-ME' -Action { $flag.ran = $true } }
            $e.Data['kitReason'] | Should Be 'clip.setFailed'
        }
        $flag.ran | Should Be $false
        # 넣은 글이 읽히지 않을 뿐 내 표식은 남아 있으므로 복원은 성공하고 경고는 없다.
        ($st.Text -ceq 'ORIGINAL') | Should Be $true
        $warn.Count | Should Be 0
    }

    It 'warns with clip.restoreFailed when the original text cannot be put back, and still returns the action result' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; LostFrom = 2 }
        $warn = New-Object 'System.Collections.Generic.List[string]'
        function Add-KitWarning { param($Warning, $Key) [void]$warn.Add($Key) }
        Use-FakeClipboard -State $st -Body {
            $r = Use-TextClipboard -Text 'PASTE-ME' -Action { 'ACTION-OK' }
            $r | Should BeExactly 'ACTION-OK'
        }
        @($warn | Where-Object { $_ -ceq 'clip.restoreFailed' }).Count | Should Be 1
    }

    It 'refuses a non-STA thread before the seam is called even once' {
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = [System.Threading.ApartmentState]::MTA
        $rs.Open()
        try {
            $ps = [powershell]::Create()
            $ps.Runspace = $rs
            [void]$ps.AddScript({
                    param($lib)
                    foreach ($n in 'Messages.ko', 'Paths', 'Errors', 'Clip') { . (Join-Path $lib ($n + '.ps1')) }
                    $calls = New-Object 'System.Collections.Generic.List[string]'
                    $fake = @{}
                    foreach ($name in 'ContainsImage', 'ContainsFileDropList', 'ContainsAudio', 'ContainsText', 'GetText', 'GetDataObject', 'Capture', 'Write') {
                        $fake[$name] = { [void]$calls.Add('touched'); $false }.GetNewClosure()
                    }
                    $script:KitClipApi = $fake
                    try { Use-TextClipboard -Text 'x' -Action { }; 'no-throw' } catch { $_.Exception.GetType().Name + '|' + $_.Exception.Data['kitReason'] }
                    $calls.Count
                }).AddArgument($kitLibDir)
            $out = @($ps.Invoke())
            $out[0] | Should BeExactly 'KakaoClipboardException|clip.notSta'
            $out[1] | Should Be 0
        }
        finally { $rs.Dispose() }
    }
}

Describe 'Clip: 서식 보존과 새 복사 보호 (가짜 접점, 실제 클립보드 접촉 0)' {
    $script:html = [System.Text.Encoding]::UTF8.GetBytes('<b>굵게</b>')
    $script:rtf = [System.Text.Encoding]::ASCII.GetBytes('{\rtf1 x}')
    function New-RichState {
        param([hashtable]$Override = @{})
        $base = @{ HasText = $true; Text = 'ORIGINAL'; Extra = @((New-FakeClipItem -Name 'HTML Format' -Data $script:html), (New-FakeClipItem -Name 'Rich Text Format' -Data $script:rtf)) }
        foreach ($k in $Override.Keys) { $base[$k] = $Override[$k] }
        return (New-FakeClipState $base)
    }
    function Get-ExtraText([hashtable]$State) { return (@($State.Extra | ForEach-Object { $_.Name + '=' + (@($_.Data) -join ' ') }) -join '|') }
    $script:richExtra = 'HTML Format=' + (@($script:html) -join ' ') + '|Rich Text Format=' + (@($script:rtf) -join ' ')

    BeforeEach {
        $script:warn = New-Object 'System.Collections.Generic.List[string]'
        function global:Add-KitWarning { param($Warning, $Key) [void]$script:warn.Add($Key) }
    }
    AfterEach { Remove-Item -LiteralPath 'function:\Add-KitWarning' -ErrorAction SilentlyContinue }

    It 'puts every saved format back byte for byte after the paste, with no warning' {
        $st = New-RichState
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
        $st.Text | Should BeExactly 'ORIGINAL'
        (Get-ExtraText $st) | Should BeExactly $script:richExtra
        $script:warn.Count | Should Be 0
    }

    It 'puts every saved format back when the action throws' {
        $st = New-RichState
        Use-FakeClipboard -State $st -Body { { Use-TextClipboard -Text 'PASTE-ME' -Action { throw 'boom' } } | Should Throw 'boom' }
        $st.Text | Should BeExactly 'ORIGINAL'
        (Get-ExtraText $st) | Should BeExactly $script:richExtra
    }

    It 'never overwrites something newly copied while the kit was working, says so once, and still returns the action result' {
        $st = New-RichState
        Use-FakeClipboard -State $st -Body {
            $r = Use-TextClipboard -Text 'PASTE-ME' -Action { Set-FakeUserCopy -State $st -Text 'USER-NEW'; 'ACTION-OK' }
            $r | Should BeExactly 'ACTION-OK'
        }
        $st.Text | Should BeExactly 'USER-NEW'
        @($st.Extra).Count | Should Be 0
        ($script:warn -join ',') | Should BeExactly 'clip.keptNew'
    }

    It 'never overwrites a new copy when the action throws either' {
        $st = New-RichState
        Use-FakeClipboard -State $st -Body { { Use-TextClipboard -Text 'PASTE-ME' -Action { Set-FakeUserCopy -State $st -Text 'USER-NEW'; throw 'boom' } } | Should Throw 'boom' }
        $st.Text | Should BeExactly 'USER-NEW'
        ($script:warn -join ',') | Should BeExactly 'clip.keptNew'
    }

    It 'does not put the old content back when the clipboard was emptied during the action' {
        $st = New-RichState
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { $st.HasText = $false; $st.Text = ''; $st.Extra = @(); $st.Token = $null }) }
        $st.HasText | Should Be $false
        ($script:warn -join ',') | Should BeExactly 'clip.keptNew'
    }

    It 'takes the saved copy again when something new is copied between saving and writing, and restores that newer one' {
        $st = New-RichState @{ BeforeWrite = { param($s) $s.BeforeWrite = $null; Set-FakeUserCopy -State $s -Text 'BETWEEN' } }
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
        $st.Text | Should BeExactly 'BETWEEN'
        (Get-FakeCallCount $st 'Capture') | Should Be 2
        $script:warn.Count | Should Be 0
    }

    It 'stops before typing, and writes nothing, when the content keeps changing (3 tries)' {
        $st = New-RichState @{ BeforeWrite = { param($s) Set-FakeUserCopy -State $s -Text 'BUSY-COPY' } }
        $flag = @{ ran = $false }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Use-TextClipboard -Text 'PASTE-ME' -Action { $flag.ran = $true } }
            $e.Data['kitReason'] | Should Be 'clip.setFailed'
        }
        $flag.ran | Should Be $false
        $st.Text | Should BeExactly 'BUSY-COPY'
        $st.SetCount | Should Be 0
        (Get-FakeCallCount $st 'Write') | Should Be 3
    }

    It 'refuses when a picture or file appears between the first check and the saving read' {
        $st = New-RichState @{ CaptureNonText = $true }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Use-TextClipboard -Text 'X' -Action { } }
            $e.Data['kitReason'] | Should Be 'clip.nonText'
        }
        (Get-FakeCallCount $st 'Write') | Should Be 0
    }

    It 'warns when some format could not be saved, or could not be written back' {
        foreach ($case in @(@{ Skipped = 1 }, @{ Refuse = @('2:1:HTML Format') })) {
            $script:warn.Clear()
            $st = New-RichState $case
            Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
            $st.Text | Should BeExactly 'ORIGINAL'
            ($script:warn -join ',') | Should BeExactly 'clip.formatsLost'
        }
    }

    It 'stops and puts the original back in the same write when the pasted text did not go in, and writes nothing afterwards' {
        $st = New-RichState @{ Refuse = @('1:1:UnicodeText') }
        $flag = @{ ran = $false }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Use-TextClipboard -Text 'PASTE-ME' -Action { $flag.ran = $true } }
            $e.Data['kitReason'] | Should Be 'clip.setFailed'
        }
        $flag.ran | Should Be $false
        (Get-FakeCallCount $st 'Write') | Should Be 1
        $st.Text | Should BeExactly 'ORIGINAL'
        (Get-ExtraText $st) | Should BeExactly $script:richExtra
        $script:warn.Count | Should Be 0
    }

    It 'does not write again after a failed paste write even when the original could not go back either: empty stays empty, and it says so' {
        $st = New-RichState @{ Refuse = @('1:1:UnicodeText', '1:2:UnicodeText') }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Use-TextClipboard -Text 'PASTE-ME' -Action { } }
            $e.Data['kitReason'] | Should Be 'clip.setFailed'
        }
        (Get-FakeCallCount $st 'Write') | Should Be 1
        $st.HasText | Should Be $false
        @($st.Extra).Count | Should Be 0
        ($script:warn -join ',') | Should BeExactly 'clip.restoreFailed'
    }

    It 'never publishes the text when an exclusion mark or the kit mark does not go in' {
        foreach ($mark in 'CanIncludeInClipboardHistory', 'CanUploadToCloudClipboard', 'ExcludeClipboardContentFromMonitorProcessing', 'KakaoKitClipboardOwner') {
            $st = New-RichState @{ Refuse = @('1:1:' + $mark) }
            Use-FakeClipboard -State $st -Body {
                $e = Get-ThrownError { Use-TextClipboard -Text 'PASTE-ME' -Action { } }
                $e.Data['kitReason'] | Should Be 'clip.setFailed'
            }
            ($st.Published[0] -contains 'UnicodeText') | Should Be $false
            $st.Text | Should BeExactly 'ORIGINAL'
            (Get-ExtraText $st) | Should BeExactly $script:richExtra
        }
    }

    It 'hands the writer the three exclusion marks and the kit mark before the text, all of them required' {
        $st = New-RichState
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
        (@($st.LastKitItems | ForEach-Object { $(if ($_.Id -eq 13) { 'UnicodeText' } else { $_.Name }) }) -join ',') | Should BeExactly 'CanIncludeInClipboardHistory,CanUploadToCloudClipboard,ExcludeClipboardContentFromMonitorProcessing,KakaoKitClipboardOwner,UnicodeText'
        @($st.LastKitItems | Where-Object { -not $_.Required }).Count | Should Be 0
    }

    It 'writes the original a second time in the same call when its text does not go in at restore' {
        $st = New-RichState @{ Refuse = @('2:1:UnicodeText') }
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
        $st.Text | Should BeExactly 'ORIGINAL'
        (Get-ExtraText $st) | Should BeExactly $script:richExtra
        $script:warn.Count | Should Be 0
    }

    It 'never puts the original text back without its exclusion mark: it leaves the clipboard empty and says so' {
        $mark = New-FakeClipItem -Name 'CanIncludeInClipboardHistory' -Data ([byte[]](0, 0, 0, 0)) -Required
        $st = New-RichState @{ Extra = @($mark); Refuse = @('2:1:CanIncludeInClipboardHistory', '2:2:CanIncludeInClipboardHistory') }
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
        $st.HasText | Should Be $false
        ($script:warn -join ',') | Should BeExactly 'clip.restoreFailed'
    }

    It 'does not restore when the clipboard changed although the kit mark is still there' {
        $st = New-RichState
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { $st.Seq = $st.Seq + 1 }) }
        $st.Text | Should BeExactly 'PASTE-ME'
        ($script:warn -join ',') | Should BeExactly 'clip.keptNew'
    }

    It 'writes nothing at all when the change number cannot be read for the first write' {
        $st = New-RichState @{ Seq = 0 }
        $flag = @{ ran = $false }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Use-TextClipboard -Text 'PASTE-ME' -Action { $flag.ran = $true } }
            $e.Data['kitReason'] | Should Be 'clip.setFailed'
        }
        $flag.ran | Should Be $false
        $st.SetCount | Should Be 0
        $st.Text | Should BeExactly 'ORIGINAL'
    }

    It 'falls back to the kit mark alone when the number after the write could not be noted: restores, but never over a cleared clipboard' {
        $st = New-RichState @{ NoSequence = $true }
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
        $st.Text | Should BeExactly 'ORIGINAL'
        $script:warn.Count | Should Be 0
        $st = New-RichState @{ NoSequence = $true }
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { $st.HasText = $false; $st.Text = ''; $st.Extra = @(); $st.Token = $null; $st.Seq = $st.Seq + 1 }) }
        $st.HasText | Should Be $false
        ($script:warn -join ',') | Should BeExactly 'clip.keptNew'
    }

    It 'warns with clip.restoreFailed when the clipboard stays busy at restore time' {
        $st = New-RichState @{ FailFrom = 2 }
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
        ($script:warn -join ',') | Should BeExactly 'clip.restoreFailed'
        (Get-FakeCallCount $st 'Write') | Should Be 6
    }

    It 'keeps the other formats but writes no empty text back when the text is empty' {
        $st = New-RichState @{ Text = '' }
        Use-FakeClipboard -State $st -Body { [void](Use-TextClipboard -Text 'PASTE-ME' -Action { }) }
        $st.HasText | Should Be $false
        (Get-ExtraText $st) | Should BeExactly $script:richExtra
    }
}

# ===== 정적 검사: 제품이 클립보드에 닿는 곳은 접점 정의 함수 한 곳뿐 =====
# 글자 검색이 아니라 구문 트리(AST)로 본다: 주석·문자열 속 글은 걸리지 않고, 형식 표현식·명령 이름·정적 호출만 본다.
# 한계: 문자열로 이름을 만들어 부르는 우회(iex, 문자열 형식 이름 등)는 정적으로 못 잡는다. 코드 검토로 막는다.
function Find-KitClipboardContact {
    param([Parameter(Mandatory)]$Ast)
    $L = 'System.Management.Automation.Language'
    $typeRx = '(?i)(^|\.)(Clipboard|KakaoKitClip)$'
    $typeStrRx = '(?i)^(System\.)?Windows\.(Forms\.)?Clipboard$'
    $apiRx = '(?i)\b(OpenClipboard|GetClipboardData|SetClipboardData|EmptyClipboard|AddClipboardFormatListener)\b'
    $cmdRx = '(?i)^((Get|Set|Clear|Out)-Clipboard|clip(\.exe)?|.*[\\/]clip(\.exe)?)$'
    $methods = @('ContainsImage', 'ContainsFileDropList', 'ContainsAudio', 'ContainsText', 'ContainsData', 'GetText', 'GetImage', 'GetFileDropList', 'GetAudioStream', 'GetData', 'GetDataObject', 'SetText', 'SetImage', 'SetFileDropList', 'SetAudio', 'SetData', 'SetDataObject', 'Clear', 'Capture', 'Write')
    $found = New-Object 'System.Collections.Generic.List[object]'
    foreach ($n in @($Ast.FindAll({ param($x) $true }, $true))) {
        $kind = $null
        if ($n -is [type]"$L.TypeExpressionAst" -or $n -is [type]"$L.TypeConstraintAst") {
            if ($n.TypeName.FullName -match $typeRx) { $kind = 'type' }
        }
        elseif ($n -is [type]"$L.StringConstantExpressionAst") {
            if ($n.Value -match $typeStrRx -or $n.Value -match $apiRx) { $kind = 'string-name' }
        }
        elseif ($n -is [type]"$L.CommandAst") {
            $name = $n.GetCommandName()
            if ($name -and $name -match $cmdRx) { $kind = 'command' }
        }
        elseif ($n -is [type]"$L.InvokeMemberExpressionAst") {
            if ($n.Static -and ($n.Member -is [type]"$L.StringConstantExpressionAst") -and ($methods -contains $n.Member.Value) -and -not ($n.Expression -is [type]"$L.TypeExpressionAst")) { $kind = 'static-call' }
        }
        if ($kind) { [void]$found.Add([pscustomobject]@{ Kind = $kind; Line = $n.Extent.StartLineNumber; Start = $n.Extent.StartOffset; End = $n.Extent.EndOffset; Node = $n }) }
    }
    return $found.ToArray()
}

# 접점 정의 함수 안에 있으면 안 되는 것: 분기·반복·예외 처리·연산·명령(Start-Sleep 포함)·파이프라인 가공. 호출 인자는 원래 그대로여야 한다.
function Get-KitSeamViolation {
    param([Parameter(Mandatory)]$FunctionAst)
    $L = 'System.Management.Automation.Language'
    $bad = New-Object 'System.Collections.Generic.List[string]'
    $banned = 'TryStatementAst', 'CatchClauseAst', 'IfStatementAst', 'SwitchStatementAst', 'WhileStatementAst', 'ForStatementAst', 'ForEachStatementAst', 'DoWhileStatementAst', 'DoUntilStatementAst', 'TrapStatementAst', 'BinaryExpressionAst', 'UnaryExpressionAst', 'CommandAst', 'ThrowStatementAst'
    $expectedArgs = @{ Capture = '$MaxOtherBytes'; Write = '$Token|$ExpectSequence|$Formats|$Recovery' }
    foreach ($n in @($FunctionAst.Body.FindAll({ param($x) $true }, $true))) {
        $short = $n.GetType().Name
        if ($banned -contains $short) { [void]$bad.Add($short + ' line ' + $n.Extent.StartLineNumber) }
        if ($n -is [type]"$L.PipelineAst" -and $n.PipelineElements.Count -gt 1) { [void]$bad.Add('Pipeline line ' + $n.Extent.StartLineNumber) }
        if ($n -is [type]"$L.InvokeMemberExpressionAst") {
            $expect = ''
            if ($expectedArgs.ContainsKey($n.Member.Value)) { $expect = $expectedArgs[$n.Member.Value] }
            $actual = (@($n.Arguments | ForEach-Object { $_.Extent.Text }) -join '|')
            if ($actual -cne $expect) { [void]$bad.Add('args of ' + $n.Member.Value + ' line ' + $n.Extent.StartLineNumber) }
        }
        if ($n -is [type]"$L.ScriptBlockExpressionAst") {
            if (@($n.ScriptBlock.EndBlock.Statements).Count -ne 1) { [void]$bad.Add('method block with more than one statement, line ' + $n.Extent.StartLineNumber) }
        }
    }
    return $bad.ToArray()
}

function Get-KitParsedAst {
    param([string]$Path)
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if (@($errors).Count -gt 0) { throw ('parse error in ' + [System.IO.Path]::GetFileName($Path)) }
    return $ast
}

Describe 'Clip: 접점 정적 검사 (제품이 클립보드에 닿는 곳은 한 곳뿐)' {
    $seamNames = 'ContainsImage', 'ContainsFileDropList', 'ContainsAudio', 'ContainsText', 'GetText', 'GetDataObject', 'Capture', 'Write'

    It 'the detector sees every way of touching the clipboard (spaces, case, variable receivers, commands, Win32 names)' {
        $samples = @(
            '[System.Windows.Forms.Clipboard]::GetText()',
            '[ System.Windows.Forms.Clipboard ]::GetText()',
            '[system.windows.forms.CLIPBOARD]::GetText()',
            '[Windows.Clipboard]::GetText()',
            '$c = [System.Windows.Forms.Clipboard]; $c::GetText()',
            '$c::SetDataObject($d, $true, 10, 100)',
            'Get-Clipboard',
            'set-clipboard -Value x',
            'Clear-Clipboard',
            'clip.exe',
            '& clip',
            'C:\Windows\System32\clip.exe',
            '''x'' | clip',
            '[type]''System.Windows.Forms.Clipboard''',
            '[KakaoKitClip]::Write($null, 0, $false, $x)',
            '$k::Capture(1)',
            'Add-Type -TypeDefinition ''public class X { [DllImport("user32")] static extern bool OpenClipboard(IntPtr h); }'''
        )
        foreach ($code in $samples) {
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$null, [ref]$null)
            (@(Find-KitClipboardContact -Ast $ast).Count -gt 0) | Should Be $true
        }
    }

    It 'the detector does not trip on comments, ordinary strings, message keys, or other classes that have a Clear method' {
        $samples = @(
            '# [System.Windows.Forms.Clipboard]::GetText()  Get-Clipboard  clip.exe',
            '"Set-Clipboard is not used; clip.busy and a clip file name"',
            "'clip.busy'",
            'Get-Msg -Key clip.notSta',
            '[System.Collections.ArrayList]::new().Clear()',
            '[Array]::Clear($a, 0, 1)',
            '$data.SetText($Text, $format)',
            '$data.GetFormats()',
            '$list.Clear()',
            'function Test-Clip { 1 }'
        )
        foreach ($code in $samples) {
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$null, [ref]$null)
            @(Find-KitClipboardContact -Ast $ast).Count | Should Be 0
        }
    }

    It 'in all of src, every clipboard touch lies inside New-KitRealClipboardApi in Clip.ps1 (or the one native type definition there), and that function calls all 8 methods' {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $kitRoot 'src') -Recurse -File -Include '*.ps1', '*.psm1')
        $files.Count | Should BeGreaterThan 20
        $clipPath = (Join-Path $kitRoot 'src\lib\Clip.ps1')
        $outside = New-Object 'System.Collections.Generic.List[string]'
        $inside = New-Object 'System.Collections.Generic.List[string]'
        $definitions = 0
        foreach ($f in $files) {
            $ast = Get-KitParsedAst -Path $f.FullName
            $fn = $null
            $native = @()
            if ($f.FullName -ieq $clipPath) {
                $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -ceq 'New-KitRealClipboardApi' }, $true)
                # Win32 형식 정의(C# 원문)는 컴파일 도우미 호출 한 곳에만 있다. 원문 속 이름만 허용하고, 부르는 곳은 접점 안이어야 한다.
                $native = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.CommandAst] -and $x.GetCommandName() -ceq 'Add-KitCompiledType' }, $true))
                $definitions += $native.Count
            }
            foreach ($h in @(Find-KitClipboardContact -Ast $ast)) {
                if ($null -ne $fn -and $h.Start -ge $fn.Extent.StartOffset -and $h.End -le $fn.Extent.EndOffset) {
                    if ($h.Node.Parent -is [System.Management.Automation.Language.InvokeMemberExpressionAst]) { [void]$inside.Add($h.Node.Parent.Member.Value) }
                }
                elseif ($native.Count -eq 1 -and $h.Kind -ceq 'string-name' -and $h.Start -ge $native[0].Extent.StartOffset -and $h.End -le $native[0].Extent.EndOffset) { }
                else { [void]$outside.Add($f.Name + ':' + $h.Line + ' ' + $h.Kind) }
            }
        }
        ($outside -join ', ') | Should BeExactly ''
        $definitions | Should Be 1
        foreach ($name in $seamNames) { ($inside -contains $name) | Should Be $true }
    }

    It 'the seam function body has no branches, loops, try, commands (Start-Sleep too), operators or pipelines, and passes arguments through as they are' {
        $ast = Get-KitParsedAst -Path (Join-Path $kitRoot 'src\lib\Clip.ps1')
        $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -ceq 'New-KitRealClipboardApi' }, $true)
        ($null -ne $fn) | Should Be $true
        (@(Get-KitSeamViolation -FunctionAst $fn) -join ', ') | Should BeExactly ''
        @($fn.Body.EndBlock.Statements).Count | Should Be 1
    }

    It 'the seam checker itself catches a branch, a sleep, a pipeline, changed arguments and a second statement' {
        $bads = @(
            'function New-KitRealClipboardApi { return @{ A = { if ($true) { [System.Windows.Forms.Clipboard]::Clear() } } } }',
            'function New-KitRealClipboardApi { return @{ A = { Start-Sleep -Milliseconds 1; [System.Windows.Forms.Clipboard]::Clear() } } }',
            'function New-KitRealClipboardApi { return @{ A = { [System.Windows.Forms.Clipboard]::GetText() | Out-Null } } }',
            'function New-KitRealClipboardApi { return @{ A = { param($Data) [System.Windows.Forms.Clipboard]::SetDataObject($Data, $false, 10, 100) } } }',
            'function New-KitRealClipboardApi { return @{ A = { param($Token, $ExpectSequence, $Formats, $Recovery) [KakaoKitClip]::Write($null, $ExpectSequence, $Formats, $Recovery) } } }',
            'function New-KitRealClipboardApi { return @{ A = { try { [System.Windows.Forms.Clipboard]::Clear() } catch { } } } }',
            'function New-KitRealClipboardApi { return @{ A = { $x = 1; [System.Windows.Forms.Clipboard]::Clear() } } }'
        )
        foreach ($code in $bads) {
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$null, [ref]$null)
            $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
            (@(Get-KitSeamViolation -FunctionAst $fn).Count -gt 0) | Should Be $true
        }
    }

    It 'the seam variable is set only once, at load time in Clip.ps1 from the real function, and no other file in src or tests uses it' {
        $sets = New-Object 'System.Collections.Generic.List[string]'
        $uses = New-Object 'System.Collections.Generic.List[string]'
        foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $kitRoot 'src') -Recurse -File)) {
            $text = [System.IO.File]::ReadAllText($f.FullName)
            if ($f.Name -cne 'Clip.ps1' -and $text.IndexOf('KitClipApi', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { [void]$uses.Add($f.Name) }
        }
        foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $kitRoot 'tests') -Recurse -File)) {
            if ($f.Name -ceq 'Clip.Tests.ps1') { continue }
            $text = [System.IO.File]::ReadAllText($f.FullName)
            if ($text.IndexOf('KitClipApi', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { [void]$uses.Add('tests/' + $f.Name) }
        }
        ($uses -join ', ') | Should BeExactly ''
        $ast = Get-KitParsedAst -Path (Join-Path $kitRoot 'src\lib\Clip.ps1')
        $assigns = @($ast.FindAll({ param($x) $x -is [System.Management.Automation.Language.AssignmentStatementAst] -and $x.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $x.Left.VariablePath.UserPath -match 'KitClipApi$' }, $true))
        $assigns.Count | Should Be 1
        $assigns[0].Left.VariablePath.UserPath | Should BeExactly 'script:KitClipApi'
        $inFunction = $assigns[0].Parent
        $isNested = $false
        while ($null -ne $inFunction) { if ($inFunction -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $isNested = $true }; $inFunction = $inFunction.Parent }
        $isNested | Should Be $false
        $assigns[0].Right.Extent.Text | Should BeExactly 'New-KitRealClipboardApi'
    }
}

# ===== 네이티브 동작: 따로 만든 창 스테이션의 클립보드에서 실제 Win32 호출로 확인 =====
# 분류·필수 표시·부분 실패·되돌리기 조건은 C# 안에 있어 가짜 접점으로는 확인되지 않는다. 자식 프로세스를 새 창 스테이션에 띄워
# 거기의 클립보드(사용자 것과 따로다)에서 돌린다. 자식은 자기 스테이션이 WinSta0 이면 아무것도 하지 않고 끝난다.
. (Join-Path $here '_ClipStation.ps1')

Describe 'Clip: 네이티브 동작 (따로 만든 창 스테이션의 클립보드, 사용자 클립보드 접촉 0)' {
    $outFile = Join-Path $TestDrive 'clip-station.txt'
    $run = Invoke-KitClipStation -Child (Join-Path $here '_ClipStationChild.ps1') -LibDir $kitLibDir -OutFile $outFile
    $results = @{}
    if (Test-Path -LiteralPath $outFile) {
        foreach ($line in [System.IO.File]::ReadAllLines($outFile, [System.Text.Encoding]::UTF8)) {
            $at = $line.IndexOf('=')
            if ($at -gt 0) { $results[$line.Substring(0, $at)] = $line.Substring($at + 1) }
        }
    }
    function Get-Result([string]$Name) { if ($results.ContainsKey($Name)) { return $results[$Name] } return ('missing; ' + $run + '; ' + $results['error']) }

    It 'ran on its own window station and finished' {
        $run | Should Match '^exit=0$'
        (Get-Result 'isolated') | Should BeExactly 'True'
        (Get-Result 'done') | Should BeExactly 'True'
    }

    It 'puts saved text, HTML, RTF, a private format and the exclusion marks back byte for byte' {
        (Get-Result 'roundtrip.during') | Should BeExactly 'True'
        (Get-Result 'roundtrip.same') | Should BeExactly 'True'
        (Get-Result 'roundtrip.warnings') | Should BeExactly '0'
    }

    It 'leaves a clipboard that was cleared while the kit was working empty' {
        (Get-Result 'cleared.empty') | Should BeExactly 'True'
        (Get-Result 'cleared.warn') | Should BeExactly 'clip.keptNew'
        (Get-Result 'cleared.nextRun') | Should BeExactly '0,0'
    }

    It 'refuses a first write without a change number, and a restore with another number or after clearing' {
        (Get-Result 'guard.zero') | Should BeExactly '1'
        (Get-Result 'guard.stale') | Should BeExactly '1'
        (Get-Result 'guard.restoreOtherNumber') | Should BeExactly 'changed'
        (Get-Result 'guard.restoreSameNumber') | Should BeExactly 'restored'
        (Get-Result 'guard.restoreAfterClear') | Should BeExactly 'changed'
        (Get-Result 'guard.stillEmpty') | Should BeExactly 'True'
        (Get-Result 'guard.restoreAfterEmpty') | Should BeExactly 'changed'
        (Get-Result 'guard.restoreAfterEmptyNoNumber') | Should BeExactly 'changed'
        (Get-Result 'guard.emptyStays') | Should BeExactly 'True'
    }

    It 'does not publish the text when a required format before it fails, and puts the original back under the same lock' {
        (Get-Result 'partial.status') | Should BeExactly '2'
        (Get-Result 'partial.original') | Should BeExactly 'True'
    }

    It 'empties the clipboard when the original cannot be written either, and counts an optional format that did not go in' {
        (Get-Result 'partial.both') | Should BeExactly '3'
        (Get-Result 'partial.bothEmpty') | Should BeExactly 'True'
        (Get-Result 'partial.optional') | Should BeExactly '0,1,True'
    }

    It 'keeps the exclusion marks first and required whatever the size limit, using the narrowest value for one it cannot read' {
        (Get-Result 'marks.first') | Should BeExactly 'True'
        (Get-Result 'marks.required') | Should BeExactly 'True'
        (Get-Result 'marks.same') | Should BeExactly 'True'
        (Get-Result 'marks.customDropped') | Should BeExactly 'True'
        (Get-Result 'marks.unreadable') | Should BeExactly '0 0 0 0'
    }

    It 'classifies under the same lock: TIFF, RIFF, a private format alone or marks alone are refused without being read' {
        (Get-Result 'kind.tiffWithText') | Should BeExactly 'True,0'
        (Get-Result 'kind.riffWithText') | Should BeExactly 'True,0'
        (Get-Result 'kind.privateOnly') | Should BeExactly 'True,0'
        (Get-Result 'kind.marksOnly') | Should BeExactly 'True,0'
        (Get-Result 'kind.ansiText') | Should BeExactly 'False'
        (Get-Result 'kind.empty') | Should BeExactly 'False,0'
    }
}
