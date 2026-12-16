# kakao open 명령 계층: 인자 해석, 호출자(사람/AI) 판정, 실행 잠금, 결과 표시.
# 허용 목록에 있는 방을 열어 창 제목이 방 이름과 정확히 같은지 확인하고, 키트가 연 창이면 닫는다(글을 쓰거나 보내지 않는다).
# 입력은 Room.ps1 의 Open-KakaoRoom 이 만든다(허용 키 안에서만). 여기서는 새 입력을 만들지 않는다.
# 규칙: 호출자는 --human 이 있고 키보드 입력이 막혀 있지 않을 때만 사람이다. 그 밖에는 모두 AI 로 본다(AI 는 방의 AI 읽기 허용이 켜져 있어야 한다).

# 인자를 해석한다. 모르는 옵션, 같은 옵션 두 번, 값 없음, 값이 --로 시작, 방 없음·빈 이름, 옵션 아닌 글자는 모두 사용법 오류(종료 코드 1).
function ConvertFrom-OpenArgv {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $o = @{ Room = $null; Human = $false; NonInteractive = $false }
    $seen = @()
    $i = 0
    while ($i -lt $Argv.Count) {
        $a = [string]$Argv[$i]
        # 옵션 이름은 대소문자를 구분한다(-ccontains / -ceq)
        if ($seen -ccontains $a) { throw (New-KitError -Key 'open.argInvalid' -ExitCode 1) }
        if ($a -ceq '--human') {
            $seen += $a
            $o.Human = $true
            $i += 1
            continue
        }
        if ($a -ceq '--non-interactive') {
            $seen += $a
            $o.NonInteractive = $true
            $i += 1
            continue
        }
        if ($a -ceq '--room') {
            if ($i + 1 -ge $Argv.Count) { throw (New-KitError -Key 'open.argInvalid' -ExitCode 1) }
            $v = [string]$Argv[$i + 1]
            if ($v.StartsWith('--', [System.StringComparison]::Ordinal)) { throw (New-KitError -Key 'open.argInvalid' -ExitCode 1) }
            $seen += $a
            $o.Room = $v
            $i += 2
            continue
        }
        throw (New-KitError -Key 'open.argInvalid' -ExitCode 1)
    }
    if ([string]::IsNullOrEmpty($o.Room)) { throw (New-KitError -Key 'open.argInvalid' -ExitCode 1) }
    return $o
}

function Write-OpenWarnings {
    foreach ($w in @(Get-KitWarnings)) { Write-Host $w }
    Clear-KitWarnings
}

# kakao open 을 실행하고 종료 코드를 돌려준다. -Provider 는 시험이 가짜 방 열기 제공자를 넣는 자리이고, 없으면 실제 제공자를 쓴다.
# -Json 이면 결과를 JSON 한 줄(Write-InfoJson)로만 내고 안내는 warnings 나 표준 오류로 보낸다. 방 이름·창 제목은 넣지 않는다.
function Invoke-OpenCommand {
    param(
        [string[]]$Argv = @(),
        [AllowNull()][hashtable]$Provider,
        [switch]$Json
    )
    $ErrorActionPreference = 'Stop'
    Clear-KitWarnings
    $locked = $false
    # 기록의 방 이름 칸은 허용 확인을 통과한 뒤에만 채운다. 그 전에 멈추면 '-' 다. -Json 실행은 방 이름을 기록하지 않는다(늘 '-').
    $logRoom = '-'
    $notes = @()
    $script:KitNoticeToStderr = [bool]$Json
    try {
        $o = ConvertFrom-OpenArgv -Argv $Argv
        $script:KitNonInteractive = [bool]$o.NonInteractive
        $caller = 'ai'
        if ($o.Human) {
            Assert-HumanPath -Human
            $caller = 'human'
        }
        # 작업 전체를 감싸는 실행 잠금: 한 번에 하나만. 못 잡으면 입력 0 으로 멈춘다.
        Enter-KitLock
        $locked = $true
        $params = @{ Name = $o.Room; Caller = $caller; Action = 'read' }
        if ($null -ne $Provider) { $params.Provider = $Provider }

        # 일반 방을 열면 상대에게 읽음 표시가 뜰 수 있다(설계서 7장 9번). 허용된 방일 때만 미리 알린다(허용되지 않으면 아래 열기가 거절한다).
        $room = Find-Room -Config (Get-KitConfig) -Name $o.Room
        if ($room -and (Test-RoomAllowed -Name $o.Room -Action 'read' -Caller $caller)) {
            if (-not $Json) { $logRoom = [string]$room.name }
            if ([string]$room.type -ceq 'normal') {
                if ($Json) { $notes += Get-Msg -Key 'open.readMarkWarning' -FormatArgs @('비공개') }
                else { Write-Host (Get-Msg -Key 'open.readMarkWarning' -FormatArgs @($o.Room)) }
            }
        }

        $opened = Open-KakaoRoom @params
        $closeParams = @{ Opened = $opened }
        if ($null -ne $Provider) { $closeParams.Provider = $Provider }
        if (-not $Json) { Write-OpenWarnings }
        # 키트가 연 창만 닫는다(닫기 요청 하나). 원래 열려 있던 창은 건드리지 않는다.
        if ($opened.OpenedByKit) { [void](Close-KitOpenedWindow @closeParams) }
        if ($Json) {
            $data = [ordered]@{ openedByKit = [bool]$opened.OpenedByKit; titleVerified = $true; closeRequested = [bool]$opened.OpenedByKit }
            return (Write-InfoJson -Code 0 -Data $data -Warnings (@($notes) + @(Get-KitWarnings)))
        }
        if ($opened.OpenedByKit) { Write-Host (Get-Msg -Key 'open.done' -FormatArgs @($opened.Title)) }
        else { Write-Host (Get-Msg -Key 'open.alreadyOpen' -FormatArgs @($opened.Title)) }
        return 0
    }
    catch [KakaoKitException] {
        # 멈춘 이유는 고정 코드만 기록한다(오류 글·본문·창 제목은 넣지 않는다). 성공한 실행은 기록하지 않는다.
        # 사용 동의 전(5)·사람 전용(7)으로 막힌 것은 기록도 폴더도 만들지 않는다(W15/A7).
        if ($_.Exception.ExitCode -notin 5, 7) { Write-KitLog -Level 'warn' -Command 'open' -Room $logRoom -Result ('stopped exit=' + $_.Exception.ExitCode + ' ' + (Get-KitStopReason $_.Exception)) }
        if ($Json) {
            $safe = Get-KitSafeNotice -Exception $_.Exception
            return (Write-KitFailure -Key $safe.Key -Json -Message $safe.Text -Exit ([int]$_.Exception.ExitCode) -Warnings (@($notes) + @(Get-KitWarnings)) -AfterAttempt:([bool]$_.Exception.Data['kitAfterAttempt']))
        }
        Write-OpenWarnings
        Write-Host $_.Exception.Message
        Write-KitNextHint -Key ([string]$_.Exception.Data['kitReason']) -Message $_.Exception.Message
        return [int]$_.Exception.ExitCode
    }
    catch {
        # 알 수 없는 오류: 원문을 화면에 내지 않는다.
        Write-KitLog -Level 'error' -Command 'open' -Room $logRoom -Result ('stopped exit=error ' + (Get-KitStopReason $_.Exception))
        if ($Json) { return (Write-KitFailure -Key 'error.unexpectedInfo' -Json -Message (Get-Msg -Key 'error.unexpected') -Exit 3 -Warnings (@($notes) + @(Get-KitWarnings))) }
        Write-OpenWarnings
        Write-Host (Get-Msg -Key 'error.unexpected')
        Write-KitNextHint -Key 'error.unexpected'
        return 3
    }
    finally {
        $script:KitNoticeToStderr = $false
        $script:KitNonInteractive = $false
        if ($locked) { Exit-KitLock }
    }
}
