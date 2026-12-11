# kakao export 명령 계층: 인자 해석, 호출자(사람/AI) 판정, 실행 잠금, 버전 확인, 방 열기 -> 내보내기 -> 보관 -> 키트가 연 창 닫기.
# 입력은 Room.ps1(방 열기)과 Exporter.ps1(내보내기)이 만든다. 이 파일은 새 입력을 만들지 않는다(시험이 소스를 검사해 강제한다). 글을 쓰거나 보내지 않는다.
# 규칙: 호출자는 --human 이 있고 키보드 입력이 막혀 있지 않을 때만 사람이다. 그 밖에는 모두 AI 로 본다(AI 는 방의 AI 읽기 허용이 켜져 있어야 한다).
# 시험해 본 적 없는 카카오톡 버전: AI 는 막고, 사람은 경고를 보고 y 라고 답했을 때만 계속한다.
# 이미 열려 있던 방 창에서는 내보내지 않는다(실물로 확인한 순서가 "키트가 연 창에서 내보내기"뿐이다).
# 필요한 부품: Errors, Win32, Guard, Config, Log, Clip, Status, Room, InputProbe, Parse, Export, Exporter.

$script:UsageExport = 'kakao export <방> [--human]'

# 인자를 해석한다. 방 이름 하나와 --human 만 받는다. 그 밖의 옵션(--out 포함)과 중복은 사용법 오류(종료 코드 1)다.
function ConvertFrom-ExportArgv {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $o = @{ Room = $null; Human = $false }
    $positional = @()
    foreach ($item in @($Argv)) {
        $a = [string]$item
        # 옵션 이름은 대소문자를 구분한다(-ceq)
        if ($a -ceq '--human' -and -not $o.Human) { $o.Human = $true; continue }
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

# 대화를 저장할 데이터 폴더는 내 PC 드라이브의 영문·숫자·기호 경로여야 한다. 네트워크 폴더(\\서버\..., 네트워크 드라이브 문자),
# 상대 경로, 드라이브 종류를 알 수 없는 경로는 거절한다(다른 사람의 대화가 PC 밖에 저장되지 않게, 저장 창에는 영문 경로만 확인했다).
function Test-ExportDataDirLocal {
    param(
        [AllowEmptyString()][string]$Path,
        [scriptblock]$DriveType = { param($root) (New-Object System.IO.DriveInfo($root)).DriveType }
    )
    if ($Path -cnotmatch '\A[A-Za-z]:[\\/][\x20-\x7E]*\z') { return $false }
    try { $type = [System.IO.DriveType](& $DriveType $Path.Substring(0, 3)) }
    catch { return $false }
    return ($type -eq [System.IO.DriveType]::Fixed -or $type -eq [System.IO.DriveType]::Removable -or $type -eq [System.IO.DriveType]::Ram)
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
            $answer = Read-Host (Get-Msg -Key 'export.unverifiedAsk')
            return ([string]$answer -ceq 'y' -or [string]$answer -ceq 'Y') }
    }
}

# kakao export 를 실행하고 종료 코드를 돌려준다. -Provider 는 시험이 가짜를 넣는 자리이고, 넣을 때는 네 항목을 모두 넣어야 한다
# (하나라도 빠지면 실제 부품으로 대신하지 않고 멈춘다: 시험이 실수로 진짜 키를 보내지 않게).
function Invoke-ExportCommand {
    param(
        [string[]]$Argv = @(),
        [AllowNull()][hashtable]$Provider
    )
    $ErrorActionPreference = 'Stop'
    Clear-KitWarnings
    $locked = $false
    $logRoom = '-'
    # 데이터 폴더를 거절하면 기록도 쓰지 않는다(기록 폴더가 그 폴더 아래에 있다).
    $logAllowed = $true
    try {
        $o = ConvertFrom-ExportArgv -Argv $Argv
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

        # 저장 위치부터 본다: 내보내기 부품은 영문 경로만 쓰고, 네트워크 폴더라면 설정을 읽기도 전에 멈춘다.
        # (방을 연 뒤에야 거절되면 읽음 표시만 남으므로 키를 보내기 전이어야 한다.)
        if (-not (Test-ExportDataDirLocal -Path ([string](Get-KitPaths).DataDir))) {
            $logAllowed = $false
            throw (New-KitError -Key 'export.pathNotAscii' -ExitCode 3)
        }

        # 방 허용 확인이 먼저다(허용되지 않은 방에는 버전 질문도 하지 않는다).
        if (-not (Test-RoomAllowed -Name $o.Room -Action 'read' -Caller $caller)) { throw (New-KitError -Key 'export.notAllowed' -FormatArgs @($o.Room) -ExitCode 1) }
        $room = Find-Room -Config (Get-KitConfig) -Name $o.Room
        $logRoom = [string]$room.name

        if ([string](& $Provider.Mode) -cne 'full') {
            if ($caller -cne 'human') { throw (New-KitError -Key 'export.unverifiedAi' -ExitCode 4) }
            Write-Host (Get-Msg -Key 'export.unverifiedWarn')
            $answer = & $Provider.ConfirmUnverified
            if (-not ($answer -is [bool] -and $answer)) { throw (New-KitError -Key 'export.declined' -ExitCode 1) }
        }

        if ([string]$room.type -ceq 'normal') { Write-Host (Get-Msg -Key 'open.readMarkWarning' -FormatArgs @($logRoom)) }
        Write-Host (Get-Msg -Key 'export.handsOff')

        # 지난 실행이 남긴 임시 파일(대화 내용)을 먼저 치운다. 실행 잠금을 잡은 상태다.
        Remove-LeftoverExportTemps

        $openParams = @{ Name = $o.Room; Caller = $caller; Action = 'read' }
        if ($null -ne $Provider.Room) { $openParams.Provider = $Provider.Room }
        $opened = Open-KakaoRoom @openParams
        if (-not $opened.OpenedByKit) { throw (New-KitError -Key 'export.alreadyOpen' -ExitCode 2) }

        try {
            # 아래 블록은 닫지 않는다(클로저 금지: 닫힌 블록은 전역 함수만 보여 실제 실행에서 함수를 못 찾는다).
            $exportStoreRoom = [string]$opened.Title
            $exportParams = @{ Room = $exportStoreRoom; ExpectedHwnd = [long]$opened.Hwnd; OnExportFile = { param($file) [void](Update-ExportStore -Room $exportStoreRoom -SourcePath $file) } }
            if ($null -ne $Provider.Exporter) { $exportParams.Provider = $Provider.Exporter }
            $messages = @(Export-KakaoRoomMessages @exportParams)
        }
        catch {
            # 저장이 늦으면 부품이 지우기를 마친 뒤에 파일이 생길 수 있다.
            [void](Add-KitWarning -Warning (Get-Msg -Key 'export.tempMayRemain'))
            throw
        }
        finally {
            # 성공하든 멈추든 키트가 연 창은 닫는다(그 창 자신의 제목일 때만 닫힌다). 실패해도 원래 결과를 바꾸지 않는다.
            $closeParams = @{ Opened = $opened }
            if ($null -ne $Provider.Room) { $closeParams.Provider = $Provider.Room }
            try {
                [void](Close-KitOpenedWindow @closeParams)
                $roomProvider = $Provider.Room
                if ($null -eq $roomProvider) { $roomProvider = Get-DefaultRoomProvider }
                if (-not (Test-ExportRoomWindowGone -Hwnd ([long]$opened.Hwnd) -RoomProvider $roomProvider)) { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.closeFailed')) }
            }
            catch { [void](Add-KitWarning -Warning (Get-Msg -Key 'export.closeFailed')) }
            Remove-LeftoverExportTemps
        }

        Write-KitLog -Level 'info' -Command 'export' -Room $logRoom -Result ('stored count=' + $messages.Count)
        Write-ExportWarnings
        Write-Host (Get-Msg -Key 'export.done' -FormatArgs @($logRoom, $messages.Count))
        Write-Host (Get-Msg -Key 'export.storedNotice')
        return 0
    }
    catch [KakaoKitException] {
        if ($logAllowed) { Write-KitLog -Level 'warn' -Command 'export' -Room $logRoom -Result ('stopped exit=' + $_.Exception.ExitCode + ' ' + (Get-KitStopReason $_.Exception)) }
        Write-ExportWarnings
        Write-Host $_.Exception.Message
        return [int]$_.Exception.ExitCode
    }
    catch {
        # 알 수 없는 오류: 원문(대화 내용이 섞였을 수 있음)을 화면에 내지 않는다.
        Write-KitLog -Level 'error' -Command 'export' -Room $logRoom -Result ('stopped exit=error ' + (Get-KitStopReason $_.Exception))
        Write-ExportWarnings
        Write-Host (Get-Msg -Key 'error.unexpectedInfo')
        return 3
    }
    finally {
        if ($locked) { Exit-KitLock }
    }
}
