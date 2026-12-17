# "내보내기" 부품(kakao export 와 보낸 글 확인이 함께 쓴다). 열려 있는 방 창에서 카카오톡 공식 대화 내보내기(Ctrl+S)를 한 번 하고, 저장된 파일을 읽어 메시지 목록을 돌려준다.
# 실제 확인(2026-11-15 D1·D2, 카카오톡 26.9.2.5342, 100%, 채팅 탭, 한국어)에 맞춰 만들었다:
#   Ctrl+S → "다른 이름으로 저장" 창(#32770)이 0.8초쯤 뒤 뜸 → 파일 이름 칸(Edit, id 1001)에 처음부터 키보드 포커스가 있음 →
#   임시 경로를 붙여넣고(클립보드는 저장→복원) → 칸의 값을 읽어 같은지 확인 → Enter → 파일이 0.8초쯤 뒤 생김 → ConvertFrom-KakaoExport 로 읽음.
# 규칙(모두 fail-closed: 확인되지 않은 것에는 다음 키를 보내지 않고 멈춘다):
#   - 방을 열지 않는다. 이미 열려 있는 방 창이 정확히 하나일 때만 쓴다(방 열기는 Open-KakaoRoom 의 일).
#   - 쓰는 키는 Ctrl+S, Ctrl+V(붙여넣기), Enter 뿐이다. 클릭, 전체 선택, Esc, 지우기 키는 쓰지 않는다.
#   - 저장 경로는 키트 데이터 폴더 아래 영문·숫자·기호(ASCII) 임시 경로만 쓴다(한글 경로는 확인하지 못했다).
#   - 저장 창은 "제목과 종류가 정확히 맞고, 그것 하나만 새로 뜬" 경우에만 다룬다. 남은 저장 창은 그 창 자신의 제목으로만 닫는다.
#   - 저장 창의 바로 위 주인 창이 Ctrl+S 를 누른 방 창과 같을 때만 경로를 붙여넣는다(2026-12-02 E0 실측: 3회 모두 일치, 다른 방과는 불일치. 한 PC·방 2개·수동으로 연 방 기준).
#   - 제목이 비었거나 낯선 새 창은 어떤 경우에도 닫지 않는다(D2 에서 제목 확인 없이 닫기 요청을 보낸 일이 있었다). 경고만 남긴다.
#   - 읽은 뒤 임시 파일은 지운다(대화 내용을 디스크에 남기지 않는다).
# 이 파일은 작업 전체를 감싸는 잠금(Enter-KitLock)을 잡지 않는다. 부르는 쪽(명령 계층)이 잡는다.
# 필요한 부품: Errors, Messages, Paths(Get-KitPaths), Config(Test-SameRoomName), Log(Add-KitWarning), Guard, Win32, Clip, Parse, Foreground(Wait-KakaoFrontBeforeKey).

. (Join-Path $PSScriptRoot 'Manifest.ps1')   # 새로 만든 것의 목록

$script:ExporterDialogTitle = '다른 이름으로 저장'
$script:ExporterDialogClass = '#32770'
$script:ExporterDialogPollCount = 30      # 저장 창이 뜨기를 기다리는 횟수
$script:ExporterDialogPollSleepMs = 100   # 30 x 100ms = 최대 3초
$script:ExporterFilePollCount = 100       # 파일이 생기기를 기다리는 횟수
$script:ExporterFilePollSleepMs = 100     # 100 x 100ms = 최대 10초

# 저장 창의 파일 이름 칸(Edit, id 1001)을 구조로 읽는다(읽기만). 정확히 하나일 때만 돌려준다.
function Get-ExporterFileNameBox {
    param([Parameter(Mandatory)][long]$Dialog)
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    $root = [System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]$Dialog)
    $idCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::AutomationIdProperty, '1001')
    $clsCond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ClassNameProperty, 'Edit')
    $cond = New-Object System.Windows.Automation.AndCondition($idCond, $clsCond)
    $found = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, $cond)
    if ($found.Count -ne 1) { return $null }
    return $found[0]
}

# 실제 부품 묶음. 시험은 이 묶음을 가짜로 바꿔 끼운다(Room.ps1 의 제공자와 같은 방식).
function Get-DefaultExporterProvider {
    return @{
        Windows       = { Get-KakaoWindows }
        MakePath      = {
            $data = (Get-KitPaths).DataDir
            $dir = [System.IO.Path]::Combine($data, 'verify')
            $newDataDir = -not [System.IO.Directory]::Exists($data)
            $newVerify = -not [System.IO.Directory]::Exists($dir)
            [void][System.IO.Directory]::CreateDirectory($dir)
            if ($newVerify) { Add-KitManifestItem -Item 'verify' -CreatedDataDir $newDataDir }
            [System.IO.Path]::Combine($dir, ('v' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.txt')) }
        WaitIdle      = { Wait-UserIdle -Seconds 2 -TimeoutSeconds 10 }
        # 첫 키 직전의 맨 앞 확인(Wait-KakaoFrontBeforeKey): 창을 키 없이 올려 보고, 안 되면 사람이 한 번 클릭하기를 입력 0 으로 기다린다.
        Raise         = { param($hwnd, $title) Set-KakaoWindowFront -Hwnd ([long]$hwnd) -ExpectedTitle $title }
        WaitForeground = { param($hwnd) [void](Wait-KakaoForeground -Hwnd ([long]$hwnd)) }
        # 키 하나도 가드를 거친다(대상 창·제목·맨 앞·사람 손 확인).
        PressCtrlS    = { param($hwnd, $title) Send-KeyCombo -Hwnd $hwnd -Keys 'Ctrl+S' -ExpectedTitle $title }
        # 저장 창의 바로 위 주인 창 번호(읽기만). 정상이면 Ctrl+S 를 누른 방 창이다(2026-12-02 실측).
        DialogOwner   = { param($dlg) Get-KakaoWindowOwner -Hwnd ([long]$dlg) }
        FileNameFocus = { param($dlg) $box = Get-ExporterFileNameBox -Dialog ([long]$dlg); return ($null -ne $box -and $box.Current.HasKeyboardFocus -eq $true) }
        # 닫지 않은 블록(.GetNewClosure() 없음): 라이브러리를 스크립트 안에서 불러온 실제 실행에서 함수를 찾아야 한다(Room.ps1 와 같은 이유).
        # 마지막 확인($pasteFinalCheck)은 Send-KeyCombo 가 저장 창을 다시 올린 뒤, 키를 보내기 바로 앞에서 부른다(Enter 와 같은 방식).
        PasteText     = { param($dlg, $text, $title, $pasteFinalCheck) Use-TextClipboard -Text $text -Action { Send-KeyCombo -Hwnd $dlg -Keys 'Ctrl+V' -ExpectedTitle $title -FinalCheck $pasteFinalCheck } }
        # 칸의 UIA 이름이 현재 값(붙여넣은 전체 경로)을 그대로 보여 준다(2026-11-15 D2 확인).
        FileNameValue = { param($dlg) $box = Get-ExporterFileNameBox -Dialog ([long]$dlg); if ($null -eq $box) { return $null }; return [string]$box.Current.Name }
        PressEnter    = { param($dlg, $title, $finalCheck) Send-KeyCombo -Hwnd $dlg -Keys 'Enter' -ExpectedTitle $title -FinalCheck $finalCheck }
        # 파일이 있고, 비어 있지 않고, 잠깐 사이에 크기가 변하지 않으면(쓰기가 끝났으면) 참.
        FileReady     = { param($p)
            if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $false }
            $a = (Get-Item -LiteralPath $p).Length
            if ($a -le 0) { return $false }
            Start-Sleep -Milliseconds 150
            return ((Get-Item -LiteralPath $p).Length -eq $a) }
        ReadExport    = { param($p) ConvertFrom-KakaoExport -Path $p }
        DeleteFile    = { param($p) [System.IO.File]::Delete($p) }
        CloseWindow   = { param($hwnd, $title) Close-KakaoWindow -Hwnd $hwnd -ExpectedTitle $title }
        Sleep         = { param($ms) Start-Sleep -Milliseconds $ms }
        LogStray      = { param($line) Write-KitLog -Level 'warn' -Command 'export' -Result $line }
    }
}

# 저장 창의 주인 창 번호가 Ctrl+S 를 누른 방 창과 같은지 본다. 숫자(long·int)가 아니거나 0(주인 없음)이거나 다르면 거짓.
function Test-ExporterDialogOwner {
    param($Owner, [long]$RoomHwnd)
    if ($Owner -isnot [long] -and $Owner -isnot [int]) { return $false }
    if ([long]$Owner -eq 0) { return $false }
    return ([long]$Owner -eq $RoomHwnd)
}

# 낯선 창 경고의 기록용 한 줄. 창 제목·방 이름은 절대 넣지 않는다: 개수, 저장 창이 남았는지(1/0), 앞의 두 창의 종류 이름(영문·숫자·기호만), 제목이 있는지(1/0), 크기.
function Get-ExporterStrayLogLine {
    param([object[]]$Strays = @(), [bool]$DialogLeft)
    $line = 'stray-window count={0} dialog-left={1}' -f $Strays.Count, [int]$DialogLeft
    foreach ($w in @($Strays | Select-Object -First 2)) {
        $class = [regex]::Replace([string]$w.Class, '[^A-Za-z0-9_#.:-]', '?')
        if ($class.Length -gt 24) { $class = $class.Substring(0, 24) }
        $titled = [int](-not [string]::IsNullOrEmpty([string]$w.Title))
        $width = [int]$w.Rect.Right - [int]$w.Rect.Left
        $height = [int]$w.Rect.Bottom - [int]$w.Rect.Top
        $line += ' [{0},t={1},{2}x{3}]' -f $class, $titled, $width, $height
    }
    return $line
}

# 확인되지 않아 멈춘다. -Reason 은 화면에 보이는 한글 설명, -Code 는 기록(kakao.log)에 남는 고정 영문 코드다(본문·경로를 넣지 않는다).
function Stop-Export {
    param([Parameter(Mandatory)][string]$Reason, [Parameter(Mandatory)][string]$Code)
    $ErrorActionPreference = 'Stop'
    $e = New-KitError -Key 'export.stopped' -FormatArgs @($Reason) -ExitCode 2
    $e.Data['kitReason'] = $Code
    throw $e
}

# 방 창 하나에서 내보내기를 해 메시지 목록을 돌려준다. 어느 단계든 확인되지 않으면 던진다(종료 코드 2). 잠금은 부르는 쪽이 잡는다.
# -OnExportFile 은 방 이름까지 확인된 저장 파일의 경로를 받는 선택 단계다(kakao export 의 보관). 임시 파일을 지우기 전에 한 번 부르고, 그 출력은 버린다.
function Export-KakaoRoomMessages {
    # -ExpectedHwnd 는 부른 쪽이 직접 연 방 창의 번호다. 주면 그 창일 때만 진행한다(제목이 같은 다른 창으로 바뀐 경우를 막는다).
    param([string]$Room, [hashtable]$Provider, [scriptblock]$OnExportFile, [long]$ExpectedHwnd)
    $ErrorActionPreference = 'Stop'
    if ([string]::IsNullOrEmpty($Room)) { Stop-Export '방 이름이 비어 있습니다' -Code 'room-empty' }
    if (-not $Provider) { $Provider = Get-DefaultExporterProvider }

    $windows = @(& $Provider.Windows)
    $roomWins = @($windows | Where-Object { Test-SameRoomName $_.Title $Room })
    if ($roomWins.Count -ne 1) { Stop-Export '열려 있는 방 창을 정확히 하나만 찾지 못했습니다' -Code 'room-window-count' }
    $roomHwnd = [long]$roomWins[0].Hwnd
    if ($PSBoundParameters.ContainsKey('ExpectedHwnd') -and $roomHwnd -ne $ExpectedHwnd) { Stop-Export '방 창이 처음에 연 창과 다릅니다' -Code 'room-window-changed' }
    $path =& $Provider.MakePath
    if ($path -isnot [string] -or $path -cnotmatch '^[\x20-\x7E]+\.txt$') { Stop-Export '임시 저장 경로가 영문·숫자·기호만으로 된 .txt 경로가 아닙니다' -Code 'temp-path-invalid' }
    $before = @($windows | ForEach-Object { [long]$_.Hwnd })
    $dlgTitle = $script:ExporterDialogTitle
    $dlg = $null
    # 키 직전 확인에서 저장 창의 주인을 잃은 것으로 보이면 참이 된다(확인 블록이 Send-KeyCombo 안에서 바꾸므로 해시 테이블로 둔다). 그 창은 정리 단계에서 닫지 않는다.
    $exportState = @{ OwnerLost = $false }

    & $Provider.WaitIdle
    # 첫 키(Ctrl+S) 직전: 방 창이 맨 앞이 아니면 키를 보내도 가드가 거절하므로, 사람이 한 번 클릭하기를 입력 0 으로 기다린다.
    # 기다리는 동안 방 창이 바뀌거나 다른 창이 열렸을 수 있으므로, 기다렸으면 방 창이 처음 그 창 하나뿐인지 다시 보고 기준 창 목록을 다시 잡는다(그 사이 생긴 창을 저장 창과 함께 뜬 새 창으로 오해하지 않게).
    if (Wait-KakaoFrontBeforeKey -Hwnd $roomHwnd -Title $Room -Provider $Provider -Site 'room-window') {
        $windows = @(& $Provider.Windows)
        $roomAgain = @($windows | Where-Object { Test-SameRoomName $_.Title $Room })
        if ($roomAgain.Count -ne 1 -or [long]$roomAgain[0].Hwnd -ne $roomHwnd) { Stop-Export '기다리는 동안 방 창이 바뀌었거나 사라졌습니다' -Code 'room-window-changed-wait' }
        $before = @($windows | ForEach-Object { [long]$_.Hwnd })
    }
    try {
        & $Provider.PressCtrlS $roomHwnd $Room
        # 새로 생긴 창만 본다. 저장 창은 1초 안에 뜬다.
        $new = @(); $dialogs = @()
        for ($i = 0; $i -lt $script:ExporterDialogPollCount; $i++) {
            & $Provider.Sleep $script:ExporterDialogPollSleepMs
            $new = @(@(& $Provider.Windows) | Where-Object { $before -notcontains [long]$_.Hwnd })
            $dialogs = @($new | Where-Object { [string]$_.Title -ceq $dlgTitle -and [string]$_.Class -ceq $script:ExporterDialogClass -and [string]$_.ProcessName -ieq 'KakaoTalk' })
            if ($dialogs.Count -gt 0) { break }
        }
        if ($dialogs.Count -ne 1) { Stop-Export '저장 창이 확인되지 않았습니다' -Code 'save-dialog-missing' }
        # 이 저장 창이 Ctrl+S 를 누른 그 방 창에 딸린 창인지 확인한다(다른 방·메인 창에서 뜬 저장 창에 경로를 붙이는 사고를 막는다).
        # 읽을 수 없거나 숫자가 아니거나 0(주인 없음)이거나 다르면 키를 더 보내지 않는다.
        # 주인이 확인되지 않은 창은 $dlg 에 넣지 않는다: 정리 단계가 닫지 않고(다른 방의 창일 수 있음) 낯선 새 창으로 경고만 남긴다.
        $dlgCandidate = [long]$dialogs[0].Hwnd
        if (-not (Test-ExporterDialogOwner -Owner (& $Provider.DialogOwner $dlgCandidate) -RoomHwnd $roomHwnd)) { Stop-Export '저장 창이 Ctrl+S 를 누른 방 창에 딸린 창으로 확인되지 않았습니다' -Code 'save-dialog-owner' }
        $dlg = $dlgCandidate
        if ($new.Count -ne 1) { Stop-Export '저장 창 말고 다른 새 창이 함께 떴습니다' -Code 'extra-new-window' }

        $focus = & $Provider.FileNameFocus $dlg
        if ($focus -isnot [bool] -or -not $focus) { Stop-Export '파일 이름 칸에 키보드 포커스가 확인되지 않았습니다' -Code 'filename-focus' }
        # 붙여넣기와 Enter 는 키를 보내기 바로 앞(저장 창을 다시 올린 뒤)에 포커스와 주인 창을 한 번 더 본다.
        # 터미널이 포커스를 가져간 경우는 저장 창을 다시 올린 뒤에 봐야 하므로, 여기서 바로 보지 않고 키 보내기의 마지막 확인으로 넘긴다.
        # 변수 이름은 Send-KeyCombo 의 매개변수($Provider, $Hwnd 등)와 겹치면 안 된다(블록은 그 함수 안에서 실행된다).
        $exportFocusProbe = $Provider.FileNameFocus
        $exportDialogHandle = $dlg
        $exportOwnerProbe = $Provider.DialogOwner
        $exportRoomHandle = $roomHwnd
        $beforePaste = {
            $stillThere = & $exportFocusProbe $exportDialogHandle
            if ($stillThere -isnot [bool] -or -not $stillThere) { Stop-Export '붙여넣기 직전에 파일 이름 칸의 키보드 포커스가 확인되지 않았습니다' -Code 'paste-focus' }
            if (-not (Test-ExporterDialogOwner -Owner (& $exportOwnerProbe $exportDialogHandle) -RoomHwnd $exportRoomHandle)) { $exportState.OwnerLost = $true; Stop-Export '붙여넣기 직전에 저장 창이 Ctrl+S 를 누른 방 창에 딸린 창으로 확인되지 않았습니다' -Code 'paste-owner' }
        }
        & $Provider.PasteText $dlg $path $dlgTitle $beforePaste
        $shown = & $Provider.FileNameValue $dlg
        if ($shown -isnot [string] -or -not [string]::Equals($shown, $path, [System.StringComparison]::Ordinal)) { Stop-Export '파일 이름 칸의 값이 붙여넣은 경로와 다릅니다' -Code 'filename-mismatch' }
        # Enter 직전에 다시 본다: 값이 맞아도 포커스가 다른 곳(다른 단추 등)으로 옮겨 갔으면 Enter 가 그곳을 누른다. 주인 창도 다시 읽는다.
        $beforeEnter = {
            $stillThere = & $exportFocusProbe $exportDialogHandle
            if ($stillThere -isnot [bool] -or -not $stillThere) { Stop-Export 'Enter 직전에 파일 이름 칸의 키보드 포커스가 확인되지 않았습니다' -Code 'enter-focus' }
            if (-not (Test-ExporterDialogOwner -Owner (& $exportOwnerProbe $exportDialogHandle) -RoomHwnd $exportRoomHandle)) { $exportState.OwnerLost = $true; Stop-Export 'Enter 직전에 저장 창이 Ctrl+S 를 누른 방 창에 딸린 창으로 확인되지 않았습니다' -Code 'enter-owner' }
        }
        & $Provider.PressEnter $dlg $dlgTitle $beforeEnter

        $ready = $false
        for ($i = 0; $i -lt $script:ExporterFilePollCount; $i++) {
            $r = & $Provider.FileReady $path
            if ($r -is [bool] -and $r) { $ready = $true; break }
            & $Provider.Sleep $script:ExporterFilePollSleepMs
        }
        if (-not $ready) { Stop-Export '저장된 파일이 시간 안에 생기지 않았습니다' -Code 'file-timeout' }
        $parsed = & $Provider.ReadExport $path
        if ($null -eq $parsed -or -not (Test-SameRoomName $parsed.Room $Room)) { Stop-Export '내보낸 파일의 방 이름이 요청한 방과 다릅니다' -Code 'file-room-mismatch' }
        if ($null -ne $OnExportFile) { [void](& $OnExportFile $path) }
        return @($parsed.Messages)
    }
    catch {
        if ($_.Exception -is [KakaoKitException]) { throw }
        Stop-Export ('예상하지 못한 오류(' + $_.Exception.GetType().Name + ')') -Code ('unexpected:' + $_.Exception.GetType().Name)
    }
    finally {
        # 정리: 남은 저장 창은 그 창 자신의 제목으로만 닫는다(주인이 확인된 창만. 주인을 잃은 창은 다른 방의 것일 수 있어 닫지 않는다).
        # 그 밖의 새 창과 닫히지 않은 창은 닫지 않고 경고만 남긴다(제목이 비어 있어도 마찬가지). 경고는 한 번만 남긴다.
        try {
            $closable = ($null -ne $dlg -and -not $exportState.OwnerLost)
            $now = @(& $Provider.Windows)
            # 닫기 직전에 주인 창을 한 번 더 읽는다. 앞 단계가 어디서 멈췄든, 지금 이 방 창의 것으로 확인되지 않으면(읽기 실패 포함) 닫지 않고 아래에서 경고만 남긴다.
            if ($closable -and @($now | Where-Object { [long]$_.Hwnd -eq $dlg }).Count -gt 0) {
                try { $closable = [bool](Test-ExporterDialogOwner -Owner (& $Provider.DialogOwner $dlg) -RoomHwnd $roomHwnd) }
                catch { $closable = $false }
            }
            $warnStray = $false
            $dialogLeft = $false
            if ($closable -and @($now | Where-Object { [long]$_.Hwnd -eq $dlg }).Count -gt 0) {
                & $Provider.CloseWindow $dlg $dlgTitle
                # 닫기 요청은 결과를 돌려주지 않으므로 잠깐 뒤에 다시 보고, 남아 있으면 알린다.
                & $Provider.Sleep 300
                if (@(@(& $Provider.Windows) | Where-Object { [long]$_.Hwnd -eq $dlg }).Count -gt 0) { $warnStray = $true; $dialogLeft = $true }
            }
            $strays = @($now | Where-Object { $before -notcontains [long]$_.Hwnd -and (-not $closable -or [long]$_.Hwnd -ne $dlg) })
            if ($strays.Count -gt 0) { $warnStray = $true }
            if ($warnStray) {
                [void](Add-KitWarning -Warning (Get-Msg -Key 'export.strayWindow') -Key 'export.strayWindow')
                if ($Provider.ContainsKey('LogStray')) {
                    try { [void](& $Provider.LogStray (Get-ExporterStrayLogLine -Strays $strays -DialogLeft $dialogLeft)) }
                    catch { }
                }
            }
        }
        catch { }
        # 임시 파일에는 대화 내용이 들어 있다. 지우기가 실패하면 조용히 넘기지 않고 알린다(경고에는 본문과 전체 경로를 넣지 않는다).
        # 파일이 아직 없으면 지우기는 예외 없이 끝나므로, 예외가 났다는 것은 실제로 지우지 못했다는 뜻이다. 결과와 종료 코드는 바꾸지 않는다.
        $deleteFailed = $false
        try { & $Provider.DeleteFile $path } catch { $deleteFailed = $true }
        if ($deleteFailed) { try { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.tempFileLeft') -Key 'export.tempFileLeft') } catch { } }
    }
}

# 보내기(Send)의 내보내기 훅($script:SendExporter)에 넣을 스크립트 블록: 방 이름과 보낸 분을 받아 그 방의 메시지 목록을 돌려준다.
# kakao send 명령이 실제 실행일 때 연결한다(SendCommand.ps1). 보내기 전·후에 보낸 글을 확인할 때 불린다(사용자 승인으로 보내기가 열린 뒤 2026-12-15).
function Get-DefaultSendExporter {
    return { param($room, $since) Export-KakaoRoomMessages -Room ([string]$room) }
}
