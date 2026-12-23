$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Clip')
. (Join-Path $here '_Load.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# 시험은 사용자의 실제 클립보드를 잠깐 빌려 쓴다. 이미지·파일이 들어 있으면 잃지 않도록 시험을 건너뛴다.
# 주의: 복원은 글(텍스트)만 되돌리므로, 원래 클립보드에 글과 함께 서식(HTML·RTF 등)이 들어 있었다면 서식은 사라지고 글만 돌아온다.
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
        try { Restore-ClipboardSnapshot -Snapshot $snapshot }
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
        GetFail = 0
        Formats = $null; DataNull = $false; DataFail = 0; OnFormats = $null
        SetFail = 0; SetKitError = $null; SetCount = 0; LostFrom = 0; ClearFail = 0
        LastFormats = @()
        Calls = (New-Object 'System.Collections.Generic.List[string]')
    }
    foreach ($k in $Override.Keys) {
        if ($k -eq 'TextSeq') { foreach ($v in $Override[$k]) { [void]$st.TextSeq.Add([string]$v) } }
        else { $st[$k] = $Override[$k] }
    }
    return $st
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
            if ($st.HasText) { return $st.Text }
            return ''
        }.GetNewClosure()
        GetDataObject        = {
            [void]$st.Calls.Add('GetDataObject')
            if ($st.DataFail -gt 0) { $st.DataFail = $st.DataFail - 1; throw 'fake clipboard busy' }
            if ($st.DataNull) { return $null }
            # Formats 를 정하지 않았으면 실제처럼: 글이 있으면 글 형식들, 없으면 데이터 없음.
            if ($null -eq $st.Formats -and -not $st.HasText) { return $null }
            $f = @(if ($null -eq $st.Formats) { 'UnicodeText'; 'Text' } else { $st.Formats })
            $o = New-Object psobject
            $calls = $st.Calls
            $state = $st
            # OnFormats: 알림용 형식 조회(변환 없음) 중에 사용자가 새로 복사하는 상황을 흉내 낸다.
            Add-Member -InputObject $o -MemberType ScriptMethod -Name GetFormats -Value { param($convert) [void]$calls.Add('GetFormats:' + $convert); if ($false -eq $convert -and $null -ne $state.OnFormats) { & $state.OnFormats $state }; $f }.GetNewClosure()
            # 내용을 읽는 길도 달아 둔다. 제품이 부르면 기록이 남는다(형식 이름만 읽어야 한다).
            foreach ($member in 'GetData', 'GetText') { Add-Member -InputObject $o -MemberType ScriptMethod -Name $member -Value { [void]$calls.Add('DataRead'); 'x' }.GetNewClosure() }
            return $o
        }.GetNewClosure()
        SetDataObject        = {
            param($Data)
            [void]$st.Calls.Add('SetDataObject')
            if ($null -ne $st.SetKitError) { throw $st.SetKitError }
            if ($st.SetFail -gt 0) { $st.SetFail = $st.SetFail - 1; throw 'fake clipboard busy' }
            $st.SetCount = $st.SetCount + 1
            if ($st.LostFrom -gt 0 -and $st.SetCount -ge $st.LostFrom) { return }
            $st.LastFormats = @($Data.GetFormats())
            $st.Text = $Data.GetText()
            $st.HasText = $true
        }.GetNewClosure()
        Clear                = {
            [void]$st.Calls.Add('Clear')
            if ($st.ClearFail -gt 0) { $st.ClearFail = $st.ClearFail - 1; throw 'fake clipboard busy' }
            $st.HasText = $false
            $st.Text = ''
            $st.Formats = $null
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
        (Get-FakeCallCount $st 'Clear') | Should Be 0
        (Get-FakeCallCount $st 'SetDataObject') | Should Be 2
    }

    It 'treats text that stays empty for 20 reads as an empty clipboard: nothing to keep, so it is cleared afterwards' {
        $st = New-FakeClipState @{ HasText = $true; Text = '' }
        Use-FakeClipboard -State $st -Body {
            [void](Use-TextClipboard -Text 'PASTE-ME' -Action { })
        }
        $st.HasText | Should Be $false
        (Get-FakeCallCount $st 'Clear') | Should Be 1
        (Get-FakeCallCount $st 'SetDataObject') | Should Be 1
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
        (Get-FakeCallCount $st 'SetDataObject') | Should Be 5
    }

    It 'does not retry when the kit itself refused (exception of the kit passes through at once)' {
        $st = New-FakeClipState
        $st.SetKitError = (New-ClipboardError -Key 'clip.nonText')
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Set-KitClipboardText -Text 'PASTE-ME' }
            $e.GetType().Name | Should Be 'KakaoClipboardException'
            $e.Data['kitReason'] | Should Be 'clip.nonText'
        }
        (Get-FakeCallCount $st 'SetDataObject') | Should Be 1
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
            (Get-FakeCallCount $st 'SetDataObject') | Should Be 0
            (Get-FakeCallCount $st 'Clear') | Should Be 0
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
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; LostFrom = 1 }
        $flag = @{ ran = $false }
        $warn = New-Object 'System.Collections.Generic.List[string]'
        function Add-KitWarning { param($Warning, $Key) [void]$warn.Add($Key) }
        Use-FakeClipboard -State $st -Body {
            $e = Get-ThrownError { Use-TextClipboard -Text 'PASTE-ME' -Action { $flag.ran = $true } }
            $e.Data['kitReason'] | Should Be 'clip.setFailed'
        }
        $flag.ran | Should Be $false
        # 쓴 글이 사라졌을 뿐 원래 글은 그대로이므로 복원은 성공하고 경고는 없다.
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
                    foreach ($name in 'ContainsImage', 'ContainsFileDropList', 'ContainsAudio', 'ContainsText', 'GetText', 'GetDataObject', 'SetDataObject', 'Clear') {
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

# 실제 클립보드 대신 가짜로 도는 추가 형식 알림 시험. 키트는 그 형식을 되살리지 않고 알리기만 한다.
Describe 'Clip: 글 외 추가 형식 알림 (실제 클립보드 접촉 0)' {
    function Invoke-NoticeCase {
        param([hashtable]$State, [scriptblock]$Action = { 'ACTION-OK' })
        $keys = New-Object 'System.Collections.Generic.List[string]'
        function Add-KitWarning { param($Warning, $Key) [void]$keys.Add($Key) }
        $case = @{ Result = $null; Error = $null; Keys = $keys }
        Use-FakeClipboard -State $State -Body {
            try { $case.Result = Use-TextClipboard -Text 'PASTE-ME' -Action $Action } catch { $case.Error = $_.Exception }
        }
        return $case
    }

    foreach ($name in 'HTML Format', 'Rich Text Format', 'Csv', 'SomeApp Private Format') {
        It ('warns once when the copied text also carries ' + $name + ', and still restores the text only') {
            $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; Formats = @('UnicodeText', 'Text', $name) }
            $case = Invoke-NoticeCase -State $st
            $case.Result | Should BeExactly 'ACTION-OK'
            @($case.Keys).Count | Should Be 1
            $case.Keys[0] | Should BeExactly 'clip.formatLost'
            ($st.Text -ceq 'ORIGINAL') | Should Be $true
            (Get-FakeCallCount $st 'SetDataObject') | Should Be 2
        }
    }

    It 'does not warn for text, the forms Windows makes from text, and clipboard markers' {
        $names = @('UnicodeText', 'Text', 'System.String', 'OEMText', 'Locale', 'DataObject', 'Ole Private Data',
            'CanIncludeInClipboardHistory', 'CanUploadToCloudClipboard', 'ExcludeClipboardContentFromMonitorProcessing', 'Clipboard Viewer Ignore')
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; Formats = $names }
        $case = Invoke-NoticeCase -State $st
        @($case.Keys).Count | Should Be 0
    }

    It 'reads only the format names, without conversion, before the first write and never reads the data' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; Formats = @('UnicodeText', 'HTML Format') }
        [void](Invoke-NoticeCase -State $st)
        (Get-FakeCallCount $st 'DataRead') | Should Be 0
        (Get-FakeCallCount $st 'GetFormats:False') | Should Be 1
        ($st.Calls.IndexOf('GetFormats:False') -lt $st.Calls.IndexOf('SetDataObject')) | Should Be $true
    }

    foreach ($case in @(
            @{ Name = 'the format list cannot be read'; State = @{ DataFail = 1000 } },
            @{ Name = 'no data object comes back'; State = @{ DataNull = $true } },
            @{ Name = 'the format list is empty'; State = @{ Formats = @() } }
        )) {
        It ('says it could not check when ' + $case.Name + ', and the work goes on') {
            $override = @{ HasText = $true; Text = 'ORIGINAL' }
            foreach ($k in $case.State.Keys) { $override[$k] = $case.State[$k] }
            $st = New-FakeClipState $override
            $run = Invoke-NoticeCase -State $st
            $run.Error | Should Be $null
            $run.Result | Should BeExactly 'ACTION-OK'
            @($run.Keys).Count | Should Be 1
            $run.Keys[0] | Should BeExactly 'clip.formatUnknown'
            ($st.Text -ceq 'ORIGINAL') | Should Be $true
        }
    }

    It 'tries a busy format read again and then warns from what it read' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; DataFail = 2; Formats = @('UnicodeText', 'HTML Format') }
        $case = Invoke-NoticeCase -State $st
        @($case.Keys).Count | Should Be 1
        $case.Keys[0] | Should BeExactly 'clip.formatLost'
        (Get-FakeCallCount $st 'GetDataObject') | Should Be 3
    }

    It 'does not warn when there is no copied text' {
        $st = New-FakeClipState
        $case = Invoke-NoticeCase -State $st
        $case.Result | Should BeExactly 'ACTION-OK'
        @($case.Keys).Count | Should Be 0
    }

    It 'reads the formats before the last check, so only that check comes before the first write' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; DataFail = 2; Formats = @('UnicodeText', 'HTML Format') }
        [void](Invoke-NoticeCase -State $st)
        $first = $st.Calls.IndexOf('SetDataObject')
        ((@($st.Calls)[0..($first - 1)]) -join ',') | Should BeExactly 'GetDataObject,GetDataObject,GetDataObject,GetFormats:False,ContainsImage,ContainsFileDropList,ContainsAudio,ContainsText,GetText'
    }

    It 'keeps a text copied while the formats are being read' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; Formats = @('UnicodeText', 'HTML Format'); OnFormats = { param($s) $s.Text = 'NEW-COPY' } }
        $case = Invoke-NoticeCase -State $st
        $case.Result | Should BeExactly 'ACTION-OK'
        $st.Text | Should BeExactly 'NEW-COPY'
    }

    It 'does not overwrite an image copied while the formats are being read' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; Formats = @('UnicodeText', 'HTML Format'); OnFormats = { param($s) $s.Image = $true; $s.HasText = $false } }
        $case = Invoke-NoticeCase -State $st
        $case.Error.Data['kitReason'] | Should Be 'clip.nonText'
        (Get-FakeCallCount $st 'SetDataObject') | Should Be 0
        (Get-FakeCallCount $st 'Clear') | Should Be 0
        @($case.Keys).Count | Should Be 0
    }

    It 'warns when every paste write fails and only the write-back in the cleanup succeeds' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; SetFail = 5; Formats = @('UnicodeText', 'HTML Format') }
        $ran = @{ Action = $false }
        $case = Invoke-NoticeCase -State $st -Action { $ran.Action = $true }
        $case.Error.Data['kitReason'] | Should Be 'clip.busy'
        $ran.Action | Should Be $false
        (Get-FakeCallCount $st 'SetDataObject') | Should Be 6
        $st.SetCount | Should Be 1
        $st.Text | Should BeExactly 'ORIGINAL'
        @($case.Keys).Count | Should Be 1
        $case.Keys[0] | Should BeExactly 'clip.formatLost'
    }

    It 'does not warn when the kit refused and never wrote the clipboard' {
        $st = New-FakeClipState @{ Image = $true; HasText = $true; Text = 'ORIGINAL'; Formats = @('Bitmap', 'HTML Format') }
        $case = Invoke-NoticeCase -State $st
        $case.Error.Data['kitReason'] | Should Be 'clip.nonText'
        @($case.Keys).Count | Should Be 0
        (Get-FakeCallCount $st 'SetDataObject') | Should Be 0
    }

    It 'still warns when the action fails after the clipboard was written' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; Formats = @('UnicodeText', 'HTML Format') }
        $case = Invoke-NoticeCase -State $st -Action { throw 'boom' }
        $case.Error.Message | Should Match 'boom'
        @($case.Keys).Count | Should Be 1
        $case.Keys[0] | Should BeExactly 'clip.formatLost'
    }

    It 'warns when the pasted text did not stick but the plain original was written back' {
        $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; LostFrom = 1; Formats = @('UnicodeText', 'HTML Format') }
        $case = Invoke-NoticeCase -State $st
        $case.Error.Data['kitReason'] | Should Be 'clip.setFailed'
        @($case.Keys).Count | Should Be 1
        $case.Keys[0] | Should BeExactly 'clip.formatLost'
    }

    It 'gives only the restore warning, not "text is left", when the original cannot be written back' {
        foreach ($state in @(@{ LostFrom = 2 }, @{ SetFail = 1000 })) {
            $override = @{ HasText = $true; Text = 'ORIGINAL'; Formats = @('UnicodeText', 'HTML Format') }
            foreach ($k in $state.Keys) { $override[$k] = $state[$k] }
            $st = New-FakeClipState $override
            $case = Invoke-NoticeCase -State $st
            @($case.Keys).Count | Should Be 1
            $case.Keys[0] | Should BeExactly 'clip.restoreFailed'
        }
    }

    It 'keeps one notice in the real warning list after several clipboard uses in one run' {
        . (Join-Path $kitLibDir 'Log.ps1')
        Clear-KitWarnings
        try {
            $st = New-FakeClipState @{ HasText = $true; Text = 'ORIGINAL'; Formats = @('UnicodeText', 'HTML Format') }
            Use-FakeClipboard -State $st -Body {
                Use-TextClipboard -Text 'FIRST' -Action { }
                Use-TextClipboard -Text 'SECOND' -Action { }
            }
            @(Get-KitWarnings).Count | Should Be 1
            (@(Get-KitWarnings)[0] -ceq (Get-Msg -Key 'clip.formatLost')) | Should Be $true
            @(Get-KitWarningEntries)[0].Key | Should BeExactly 'clip.formatLost'
        }
        finally { Clear-KitWarnings }
    }
}

# ===== 정적 검사: 제품이 클립보드에 닿는 곳은 접점 정의 함수 한 곳뿐 =====
# 글자 검색이 아니라 구문 트리(AST)로 본다: 주석·문자열 속 글은 걸리지 않고, 형식 표현식·명령 이름·정적 호출만 본다.
# 한계: 문자열로 이름을 만들어 부르는 우회(iex, 문자열 형식 이름 등)는 정적으로 못 잡는다. 코드 검토로 막는다.
function Find-KitClipboardContact {
    param([Parameter(Mandatory)]$Ast)
    $L = 'System.Management.Automation.Language'
    $typeRx = '(?i)(^|\.)Clipboard$'
    $typeStrRx = '(?i)^(System\.)?Windows\.(Forms\.)?Clipboard$'
    $apiRx = '(?i)\b(OpenClipboard|GetClipboardData|SetClipboardData|EmptyClipboard|AddClipboardFormatListener)\b'
    $cmdRx = '(?i)^((Get|Set|Clear|Out)-Clipboard|clip(\.exe)?|.*[\\/]clip(\.exe)?)$'
    $methods = @('ContainsImage', 'ContainsFileDropList', 'ContainsAudio', 'ContainsText', 'ContainsData', 'GetText', 'GetImage', 'GetFileDropList', 'GetAudioStream', 'GetData', 'GetDataObject', 'SetText', 'SetImage', 'SetFileDropList', 'SetAudio', 'SetData', 'SetDataObject', 'Clear')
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
    $expectedArgs = @{ SetDataObject = '$Data|$true|10|100' }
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
    $seamNames = 'ContainsImage', 'ContainsFileDropList', 'ContainsAudio', 'ContainsText', 'GetText', 'GetDataObject', 'SetDataObject', 'Clear'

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

    It 'in all of src, every clipboard touch lies inside New-KitRealClipboardApi in Clip.ps1, and that function calls all 8 methods' {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $kitRoot 'src') -Recurse -File -Include '*.ps1', '*.psm1')
        $files.Count | Should BeGreaterThan 20
        $clipPath = (Join-Path $kitRoot 'src\lib\Clip.ps1')
        $outside = New-Object 'System.Collections.Generic.List[string]'
        $inside = New-Object 'System.Collections.Generic.List[string]'
        foreach ($f in $files) {
            $ast = Get-KitParsedAst -Path $f.FullName
            $fn = $null
            if ($f.FullName -ieq $clipPath) { $fn = $ast.Find({ param($x) $x -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $x.Name -ceq 'New-KitRealClipboardApi' }, $true) }
            foreach ($h in @(Find-KitClipboardContact -Ast $ast)) {
                if ($null -ne $fn -and $h.Start -ge $fn.Extent.StartOffset -and $h.End -le $fn.Extent.EndOffset) {
                    if ($h.Node.Parent -is [System.Management.Automation.Language.InvokeMemberExpressionAst]) { [void]$inside.Add($h.Node.Parent.Member.Value) }
                }
                else { [void]$outside.Add($f.Name + ':' + $h.Line + ' ' + $h.Kind) }
            }
        }
        ($outside -join ', ') | Should BeExactly ''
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
