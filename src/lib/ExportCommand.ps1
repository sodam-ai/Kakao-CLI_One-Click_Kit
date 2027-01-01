# kakao export 명령 계층: 인자 해석, 호출자(사람/AI) 판정, 실행 잠금, 버전 확인, 방 열기 -> 내보내기 -> 보관 -> 키트가 연 창 닫기.
# 입력은 Room.ps1(방 열기)과 Exporter.ps1(내보내기)이 만든다. 이 파일은 새 입력을 만들지 않는다(시험이 소스를 검사해 강제한다). 글을 쓰거나 보내지 않는다.
# 규칙: 호출자는 --human 이 있고 키보드 입력이 막혀 있지 않을 때만 사람이다. 그 밖에는 모두 AI 로 본다(AI 는 방의 AI 읽기 허용이 켜져 있어야 한다).
# 시험해 본 적 없는 카카오톡 버전: AI 는 막고, 사람은 경고를 보고 y 라고 답했을 때만 계속한다.
# 이미 열려 있던 방 창에서는 내보내지 않는다(실물로 확인한 순서가 "키트가 연 창에서 내보내기"뿐이다).
# 필요한 부품: Errors, Win32, Guard, Config, Log, Clip, Status, Room, InputProbe, Parse, Export, Exporter.

$script:UsageExport = 'kakao export (<방> | --room <방>) [--human] [--non-interactive] [--json]'

# 인자를 해석한다. 방 이름 하나와 --human·--non-interactive 만 받는다. 그 밖의 옵션(--out 포함)과 중복은 사용법 오류(종료 코드 1)다.
function ConvertFrom-ExportArgv {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $o = @{ Room = $null; Human = $false; NonInteractive = $false }
    $positional = @()
    $list = @($Argv)
    for ($i = 0; $i -lt $list.Count; $i++) {
        $a = [string]$list[$i]
        # 옵션 이름은 대소문자를 구분한다(-ceq)
        if ($a -ceq '--human' -and -not $o.Human) { $o.Human = $true; continue }
        if ($a -ceq '--non-interactive' -and -not $o.NonInteractive) { $o.NonInteractive = $true; continue }
        # --room <방> 은 자리 인자 <방> 과 같은 뜻이다. 둘 다 주면 아래의 개수 검사에서 거절한다.
        if ($a -ceq '--room' -and ($i + 1 -lt $list.Count) -and -not ([string]$list[$i + 1]).StartsWith('--', [System.StringComparison]::Ordinal)) { $i++; $positional += [string]$list[$i]; continue }
        if ($a.StartsWith('--', [System.StringComparison]::Ordinal)) { throw (New-KitError -Key 'cmd.argInvalid' -FormatArgs @($script:UsageExport) -ExitCode 1) }
        $positional += $a
    }
    if ($positional.Count -ne 1 -or [string]::IsNullOrEmpty($positional[0])) { throw (New-KitError -Key 'cmd.argInvalid' -FormatArgs @($script:UsageExport) -ExitCode 1) }
    $o.Room = $positional[0]
    return $o
}

function Write-ExportWarnings {
    foreach ($w in @(Get-KitWarnings)) { Write-Host $w }
    Clear-KitWarnings
}

# 닫기 요청은 거절돼도 알려 주지 않으므로, 연 창이 실제로 사라졌는지 잠깐 지켜본다(읽기만). 남아 있으면 $false.
function Test-ExportRoomWindowGone {
    param([long]$Hwnd, [hashtable]$RoomProvider)
    for ($i = 0; $i -lt 15; $i++) {
        if (@(@(& $RoomProvider.Windows) | Where-Object { [long]$_.Hwnd -eq $Hwnd }).Count -eq 0) { return $true }
        & $RoomProvider.Sleep 200
    }
    return $false
}

# 실제 부품 묶음. Room 과 Exporter 는 $null 이면 각 부품의 실제 제공자를 쓴다.
function Get-DefaultExportCommandProvider {
    return @{
        Room              = $null
        Exporter          = $null
        Mode              = { Get-KitMode }
        ConfirmUnverified = {
            Assert-HumanPath -Human
            if ($script:KitNoticeToStderr) {
                # --json: 물음도 표준 출력에 섞이지 않게 표준 오류로 낸 뒤 답만 읽는다.
                Write-KitNotice -Text (Get-Msg -Key 'export.unverifiedAsk')
                $answer = Read-Host
            }
            else { $answer = Read-Host (Get-Msg -Key 'export.unverifiedAsk') }
            return (Test-KitTypedWord $answer 'y', 'Y') }
    }
}

# 멈춘 까닭(kitReason)별 "까닭 + 할 일" 문구. 표에 없는 까닭은 export.guide.other.
$script:ExportGuideKeys = @{
    'focus.required'         = 'export.guide.focusRequired'
    'guard.clickWaitTimeout' = 'export.guide.clickWaitTimeout'
    'room.openTimeout'       = 'export.guide.openTimeout'
    'export.alreadyOpen'     = 'export.guide.alreadyOpen'
}

# 멈춤 안내 한 줄: 어느 시점에 멈췄는지(키가 나갔는지) + 사람이 할 일. 방 이름은 넣지 않는다. --json 이면 표준 오류로만 나간다.
function Write-ExportStopGuide {
    param([string]$Reason = '', [int]$ExitCode)
    # 사용법·동의·허락으로 막힌 것(1·4·5·6·7)은 키도 안 나갔고 카카오톡에서 할 일도 없다.
    if ($script:KitKeyState -ceq 'none' -and $ExitCode -notin 2, 3, 8) { return }
    $phase = switch ($script:KitKeyState) {
        'sent' { 'export.guide.afterKeys' }
        'maybe' { 'export.guide.keysUnknown' }
        default { 'export.guide.beforeKeys' }
    }
    $action = if ($script:ExportGuideKeys.ContainsKey($Reason)) { $script:ExportGuideKeys[$Reason] } else { 'export.guide.other' }
    Write-KitNotice -Text ((Get-Msg -Key $phase) + ' ' + (Get-Msg -Key $action))
}

# kakao export 를 실행하고 종료 코드를 돌려준다. -Provider 는 시험이 가짜를 넣는 자리이고, 넣을 때는 네 항목을 모두 넣어야 한다
# (하나라도 빠지면 실제 부품으로 대신하지 않고 멈춘다: 시험이 실수로 진짜 키를 보내지 않게).
function Invoke-ExportCommand {
    param(
        [string[]]$Argv = @(),
        [AllowNull()][hashtable]$Provider,
        [switch]$Json
    )
    $ErrorActionPreference = 'Stop'
    Clear-KitWarnings
    $locked = $false
    $logRoom = '-'
    # 데이터 폴더가 확인되기 전에는 기록을 쓰지 않는다(기록 폴더가 그 폴더 아래에 있다).
    $logAllowed = $false
    # -Json: 결과는 JSON 한 줄만. 사람이 그 자리에서 봐야 하는 안내는 표준 오류로, 나머지는 warnings 로 보낸다(방 이름 없음).
    $notes = @()
    $script:KitNoticeToStderr = [bool]$Json
    $script:KitKeyState = 'none'
    try {
        # 저장 위치부터 본다: 내보내기 부품은 영문 경로만 쓰고, 네트워크 폴더라면 인수·사람 확인·잠금보다 먼저,
        # 설정을 읽거나 기록을 쓰기 전에 멈춘다. (방을 연 뒤에야 거절되면 읽음 표시만 남는다.)
        if (-not (Test-ExportDataDirLocal -Path ([string](Get-KitPaths).DataDir))) {
            throw (New-KitError -Key 'export.pathNotAscii' -ExitCode 3)
        }
        # 데이터 폴더까지의 길에 링크가 있거나 확인하지 못해도 기록을 쓰기 전에 멈춘다(기록 폴더가 링크 너머에 생긴다).
        Assert-KitExportNoLink -Path ([string](Get-KitPaths).DataDir)
        $logAllowed = $true

        $o = ConvertFrom-ExportArgv -Argv $Argv
        $script:KitNonInteractive = [bool]$o.NonInteractive
        if ($null -ne $Provider) {
            foreach ($member in 'Room', 'Exporter', 'Mode', 'ConfirmUnverified') {
                if ($null -eq $Provider[$member]) { throw 'incomplete provider' }
            }
        }
        else { $Provider = Get-DefaultExportCommandProvider }
        $caller = 'ai'
        if ($o.Human) {
            Assert-HumanPath -Human
            $caller = 'human'
        }
        # 작업 전체를 감싸는 실행 잠금: 한 번에 하나만. 못 잡으면 입력 0 으로 멈춘다.
        Enter-KitLock
        $locked = $true

        # 임시 저장 폴더(verify)가 링크이거나 확인하지 못하면 카카오톡을 건드리거나 남은 임시 파일을 지우기 전에 멈춘다.
        # 방을 확인하기 전이라 이 거절의 기록에는 방 이름이 남지 않는다.
        Assert-KitExportNoLink -Path ([System.IO.Path]::Combine([string](Get-KitPaths).DataDir, 'verify'))

        # 방 허용 확인이 먼저다(허용되지 않은 방에는 버전 질문도 하지 않는다).
        if (-not (Test-RoomAllowed -Name $o.Room -Action 'read' -Caller $caller)) { throw (New-KitError -Key 'export.notAllowed' -FormatArgs @($o.Room) -ExitCode 6) }
        $room = Find-Room -Config (Get-KitConfig) -Name $o.Room
        # -Json 실행은 방 이름을 기록하지 않는다(늘 '-').
        if (-not $Json) { $logRoom = [string]$room.name }
        # 카카오톡을 건드리기 전에 이 방의 보관 위치를 본다(방을 연 뒤에 거절하면 읽음 표시만 남는다). 저장할 때 다시 본다.
        Assert-KitExportStoreNoLink -Dir (Get-ExportRoomDir -Room ([string]$room.name))

        if ([string](& $Provider.Mode) -cne 'full') {
            if ($caller -cne 'human') { throw (New-KitError -Key 'export.unverifiedAi' -ExitCode 4) }
            Write-KitNotice -Text (Get-Msg -Key 'export.unverifiedWarn')
            $answer = & $Provider.ConfirmUnverified
            if (-not ($answer -is [bool] -and $answer)) { throw (New-KitError -Key 'export.declined' -ExitCode 1) }
        }

        if ([string]$room.type -ceq 'normal') {
            if ($Json) { $notes += Get-Msg -Key 'open.readMarkWarning' -FormatArgs @('비공개') }
            else { Write-Host (Get-Msg -Key 'open.readMarkWarning' -FormatArgs @($logRoom)) }
        }
        Write-KitNotice -Text (Get-Msg -Key 'export.handsOff')

        # 지난 실행이 남긴 임시 파일(대화 내용)을 먼저 치운다. 실행 잠금을 잡은 상태다.
        Remove-LeftoverExportTemps

        $openParams = @{ Name = $o.Room; Caller = $caller; Action = 'read'; LongWindowWait = $true }
        if ($null -ne $Provider.Room) { $openParams.Provider = $Provider.Room }
        $opened = Open-KakaoRoom @openParams
        if (-not $opened.OpenedByKit) { throw (New-KitError -Key 'export.alreadyOpen' -ExitCode 2) }

        # 저장 Enter 를 보낸 경우에만 내보내기 부품이 그 임시 파일 경로를 여기에 적는다.
        $sentTemp = @{ Path = $null }
        try {
            # 아래 블록은 닫지 않는다(클로저 금지: 닫힌 블록은 전역 함수만 보여 실제 실행에서 함수를 못 찾는다).
            $exportStoreRoom = [string]$opened.Title
            $exportParams = @{ Room = $exportStoreRoom; ExpectedHwnd = [long]$opened.Hwnd; OnExportFile = { param($file) [void](Update-ExportStore -Room $exportStoreRoom -SourcePath $file) } }
            if ($null -ne $Provider.Exporter) { $exportParams.Provider = $Provider.Exporter }
            $exportParams.WaitNotice = $true   # 저장 창과 함께 뜬 작은 창은 입력 없이 사라지기를 기다린다(kakao export 만)
            $exportParams.SentTemp = $sentTemp
            $messages = @(Export-KakaoRoomMessages @exportParams)
        }
        catch {
            # 저장이 늦으면 부품이 지우기를 마친 뒤에 파일이 생길 수 있다.
            [void](Add-KitWarning -Warning (Get-Msg -Key 'export.tempMayRemain') -Key 'export.tempMayRemain')
            throw
        }
        finally {
            # 진단 기록(KK-MAINHIDE, 읽기와 기록만): 내보내기 직후, 방 닫기 전의 메인 창 보임. 실패해도 아래 정리는 그대로다.
            Write-KitMainShownLog -At 'afterExport' -Opened $opened -Provider $Provider.Room
            # 성공하든 멈추든 키트가 연 창은 닫는다(그 창 자신의 제목일 때만 닫힌다). 실패해도 원래 결과를 바꾸지 않는다.
            $closeParams = @{ Opened = $opened }
            if ($null -ne $Provider.Room) { $closeParams.Provider = $Provider.Room }
            try {
                [void](Close-KitOpenedWindow @closeParams)
                $roomProvider = $Provider.Room
                if ($null -eq $roomProvider) { $roomProvider = Get-DefaultRoomProvider }
                if (-not (Test-ExportRoomWindowGone -Hwnd ([long]$opened.Hwnd) -RoomProvider $roomProvider)) { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.closeFailed') -Key 'export.closeFailed') }
            }
            catch { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.closeFailed') -Key 'export.closeFailed') }
            # 같은 메인 창을 방 닫기(요청과 사라짐 확인) 뒤에 한 번 더 읽는다. 닫기가 실패해도 남긴다.
            Write-KitMainShownLog -At 'afterRoomClose' -Opened $opened -Provider $Provider.Room
            # 늦게 생긴 파일은 이번에 Enter 를 보낸 그 경로만 치운다(이름 모양으로 다시 훑지 않는다).
            Remove-KitExportSentTemp -Path $sentTemp.Path
        }

        Write-KitLog -Level 'info' -Command 'export' -Room $logRoom -Result ('stored count=' + $messages.Count)
        if ($Json) {
            $data = [ordered]@{ stored = $true; messageCount = [int]$messages.Count }
            return (Write-InfoJson -Code 0 -Data $data -Warnings (@($notes) + @(Get-KitWarnings) + @(Get-Msg -Key 'export.storedNotice')))
        }
        Write-ExportWarnings
        Write-Host (Get-Msg -Key 'export.done' -FormatArgs @($logRoom, $messages.Count))
        Write-Host (Get-Msg -Key 'export.storedNotice')
        return 0
    }
    catch [KakaoKitException] {
        # 사용 동의 전(5)·사람 전용(7)으로 막힌 것은 기록도 폴더도 만들지 않는다(W15/A7).
        # 링크 때문에 멈춘 기록에는 방 이름을 남기지 않는다(기록 폴더 자체가 링크일 수 있다).
        $stopRoom = if ([string]$_.Exception.Data['kitReason'] -cin 'export.storeLinked', 'export.storeUnverified') { '-' } else { $logRoom }
        if ($logAllowed -and $_.Exception.ExitCode -notin 5, 7) { Write-KitLog -Level 'warn' -Command 'export' -Room $stopRoom -Result ('stopped exit=' + $_.Exception.ExitCode + ' ' + (Get-KitStopReason $_.Exception)) }
        if ($Json) {
            Write-ExportStopGuide -Reason ([string]$_.Exception.Data['kitReason']) -ExitCode ([int]$_.Exception.ExitCode)
            $safe = Get-KitSafeNotice -Exception $_.Exception
            return (Write-KitFailure -Key $safe.Key -Json -Message $safe.Text -Exit ([int]$_.Exception.ExitCode) -Warnings (@($notes) + @(Get-KitWarnings)) -AfterAttempt:([bool]$_.Exception.Data['kitAfterAttempt']))
        }
        Write-ExportWarnings
        Write-Host $_.Exception.Message
        Write-KitNextHint -Key ([string]$_.Exception.Data['kitReason']) -Message $_.Exception.Message
        Write-ExportStopGuide -Reason ([string]$_.Exception.Data['kitReason']) -ExitCode ([int]$_.Exception.ExitCode)
        return [int]$_.Exception.ExitCode
    }
    catch {
        # 알 수 없는 오류: 원문(대화 내용이 섞였을 수 있음)을 화면에 내지 않는다.
        if ($logAllowed) { Write-KitLog -Level 'error' -Command 'export' -Room $logRoom -Result ('stopped exit=error ' + (Get-KitStopReason $_.Exception)) }
        if ($Json) { Write-ExportStopGuide -ExitCode 3; return (Write-KitFailure -Key 'error.unexpectedInfo' -Json -Exit 3 -Warnings (@($notes) + @(Get-KitWarnings))) }
        Write-ExportWarnings
        Write-Host (Get-Msg -Key 'error.unexpectedInfo')
        Write-KitNextHint -Key 'error.unexpectedInfo'
        Write-ExportStopGuide -ExitCode 3
        return 3
    }
    finally {
        $script:KitNoticeToStderr = $false
        $script:KitNonInteractive = $false
        if ($locked) { Exit-KitLock }
    }
}
