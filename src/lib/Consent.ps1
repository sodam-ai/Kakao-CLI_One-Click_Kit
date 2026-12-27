# 사용 동의: 동의 게이트(어떤 명령이 동의를 먼저 요구하는가)와 kakao consent 명령.
# 설계서 13.6: 동의 전에는 카카오톡을 건드리거나 대화를 읽는 명령이 실행을 거부한다. 동의는 사람만, 키보드로 직접 한다.
# 이 파일은 카카오톡을 조작하지 않는다(키·클릭·창 닫기 없음). 설정 파일의 동의 날짜만 읽거나 쓴다.

# 동의를 먼저 요구하는 명령과 면제하는 명령의 고정 목록(K-075 §2-7). 새 명령은 기본이 "동의 필요"다: 면제 목록에 적어야만 면제된다.
# 시험(ErrorCodes.Tests.ps1)이 두 목록이 겹치지 않고, 라우터의 모든 명령 이름을 빠짐없이 덮는지 본다.
# 조회는 면제, 변경은 동의 필요(§2-7): rooms add|remove|set, path add|remove, uninstall --human 은 변경이라 동의가 필요하고, rooms list·path status·uninstall(미리보기)는 조회라 면제다.
$script:ConsentRequiredCommands = @('open', 'export', 'import', 'send', 'read', 'search', 'menu', 'rooms add', 'rooms remove', 'rooms set', 'path add', 'path remove', 'uninstall --human')
$script:ConsentExemptCommands = @('version', 'help', 'status', 'consent', 'login', 'update', 'uninstall', 'rooms list', 'path status', 'home check', '--help', '-h', '--version')

# 동의를 먼저 요구하는 명령인가. 기본은 "동의 필요"다(§2-7): 면제 목록에 이름이 있는 것만 면제이고, 등록되지 않은 명령·하위 명령은 모두 동의가 필요하다.
# 명령 이름은 대소문자 구분 없이 본다(라우터가 대소문자를 구분하지 않으므로 더 엄격한 쪽).
# 면제: version, help, status, consent(동의를 받는 명령 자신), login, update, uninstall(미리보기. --human 이 붙은 제거 실행은 변경이라 동의 필요), rooms list, path status, home check. 인자가 아예 없으면 요구하지 않는다(안내가 먼저).
# path add|remove 와 uninstall --human 은 PC 를 바꾸는 변경이라 면제가 아니다(조회와 변경을 나눈다).
# --help·-h·--version 은 help·version 의 다른 이름이라 같은 "보기"로 면제한다(PR 04). 면제를 늘리는 것은 도움말·version 같은 보기뿐이다.
# 명령 모양(없는 명령·옵션 틀림)은 라우터가 이 검사보다 먼저 본다: 모양이 틀린 호출은 동의를 묻지 않고 종료 1 이다.
function Test-ConsentRequiredFor {
    param([string[]]$Argv = @())
    if ($Argv.Count -eq 0) { return $false }
    $cmd = [string]$Argv[0]
    $sub = if ($Argv.Count -ge 2) { [string]$Argv[1] } else { '' }
    if ($cmd -eq 'uninstall') { return ($Argv -ccontains '--human') }
    if ($cmd -in $script:ConsentExemptCommands) { return $false }
    if ($cmd -eq 'rooms' -and $sub -ne '' -and ('rooms ' + $sub) -in $script:ConsentExemptCommands) { return $false }
    if ($cmd -eq 'path' -and $sub -ne '' -and ('path ' + $sub) -in $script:ConsentExemptCommands) { return $false }
    if ($cmd -eq 'home' -and $sub -ne '' -and ('home ' + $sub) -in $script:ConsentExemptCommands) { return $false }
    return $true
}

# 사람만 할 수 있는 변경 명령인가. 그렇고 --json 이 붙었으면 라우터가 동의 확인보다 먼저 종료 7 로 멈춘다(아무것도 바꾸지도, 기록·폴더를 만들지도 않는다).
# 사람 전용: rooms add|remove|set, import, consent --human, uninstall --human, path add|remove. 돌려주는 값은 사람이 직접 칠 명령 한 줄(방 이름 자리는 고정 글자)이고, 아니면 $null 이다.
function Get-HumanOnlyNext {
    param([string[]]$Argv = @())
    if ($Argv.Count -eq 0) { return $null }
    $cmd = [string]$Argv[0]
    $sub = if ($Argv.Count -ge 2) { [string]$Argv[1] } else { '' }
    $hasHuman = $Argv -ccontains '--human'
    if ($cmd -eq 'rooms') {
        if ($sub -eq 'add') { return 'kakao rooms add <방 이름> --type normal --human' }
        if ($sub -eq 'remove') { return 'kakao rooms remove <방 이름> --human' }
        if ($sub -eq 'set') { return 'kakao rooms set <방 이름> <권한> <on|off> --human' }
        return $null
    }
    if ($cmd -eq 'import') { return 'kakao import <방 이름> --file <파일> --human' }
    if ($cmd -eq 'send' -and $sub -ceq 'resolve') { return 'kakao send resolve --room <방 이름> --human' }
    if ($cmd -eq 'consent' -and $hasHuman) { return 'kakao consent --human' }
    if ($cmd -eq 'uninstall' -and $hasHuman) { return 'kakao uninstall --human' }
    if ($cmd -eq 'path' -and $sub -eq 'add') { return 'kakao path add --human' }
    if ($cmd -eq 'path' -and $sub -eq 'remove') { return 'kakao path remove --human' }
    return $null
}

# 동의가 있으면 아무것도 내지 않고 끝난다. 없으면 한글 안내를 보이고 종료 코드(정수)를 돌려준다.
# 설정 파일이 깨졌거나 손으로 고친 값이면 동의로 치지 않는다(막는 쪽으로 닫힘).
function Invoke-ConsentGate {
    param([switch]$ForMenu, [switch]$Json)
    $ErrorActionPreference = 'Stop'
    try {
        Assert-KitReady
        return
    }
    catch [KakaoKitException] {
        # 동의가 없어서 멈출 때, 지정한 데이터 폴더가 없거나 파일이면 동의하기 전에 그것부터 알린다(종료 코드·다음 안내는 그대로).
        $w = if ($_.Exception.Data['kitReason'] -eq 'error.consentRequired') { Get-KitHomeNotice } else { $null }
        # 메뉴는 동의 안내만 직접 표시한다. 설정 경로가 담길 수 있는 오류는 최상위에서 처리한다.
        if ($ForMenu) {
            if ($_.Exception.Data['kitReason'] -ne 'error.consentRequired') { throw }
            Write-Host (Get-Msg -Key 'error.consentRequired')
            Write-KitNextHint -Key 'error.consentRequired' -Message (Get-Msg -Key 'error.consentRequired')
            if ($null -ne $w) { Write-Host $w }
            return [int]$_.Exception.ExitCode
        }
        if ($Json) {
            if ($null -ne $w) { Add-KitWarning -Warning $w }
            return (Write-InfoJsonError -Name 'consent' -Exception $_.Exception)
        }
        Write-Host $_.Exception.Message
        Write-KitNextHint -Key ([string]$_.Exception.Data['kitReason']) -Message $_.Exception.Message
        if ($null -ne $w) { Write-Host $w }
        # 동의가 없어서 멈춘 것(종료 5)은 기록을 남기지 않는다: 동의 전에는 기록 폴더·기록 목록도 만들지 않는다(W15/A7).
        if ($_.Exception.ExitCode -ne 5) { Write-KitLog -Level 'warn' -Command 'consent' -Result ('stopped exit=' + $_.Exception.ExitCode) }
        return [int]$_.Exception.ExitCode
    }
    catch {
        if ($ForMenu -or $Json) { throw }
        Write-Host (Get-Msg -Key 'error.unexpectedInfo')
        Write-KitNextHint -Key 'error.unexpectedInfo'
        return 3
    }
}

# consent --human 이 묻기 전에 보여 줄 저장 위치 안내. 동의하면 곤란해지는 경우(데이터 폴더 없음·파일, 내보낼 수 없는 위치에 자료도 없음)만
# home check 의 안내 문장을 그대로 돌려준다. 그 밖에는 $null. 아무것도 만들지 않는다.
function Get-ConsentHomeNotice {
    param([hashtable]$HomeSource = @{})
    try {
        $next = [string](Get-HomeCheckData @HomeSource).next
        foreach ($key in 'home.advice.set', 'home.folderMissing', 'home.driveMissing', 'home.folderFile') {
            if ($next -ceq (Get-Msg -Key $key)) { return $next }
        }
    }
    catch { }
    return $null
}

function Get-ConsentDateText {
    $value = (Get-KitConfig).consentAcceptedAt
    if ($value -is [datetime]) { return $value.ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture) }
    return ([string]$value).Replace('T', ' ')
}

# kakao consent: 옵션 없이 쓰면 동의 상태만 보여 준다. --human 이면 사람이 안내를 읽고 정해진 문장을 직접 입력할 때만 동의를 기록한다.
# -Provider 는 시험이 입력 대신 답을 넣는 자리이고, 없으면 키보드에서 읽는다.
# -HomeSource 는 저장 위치 점검(Get-HomeCheckData)에 시험이 임시 위치를 넣는 자리다.
function Invoke-ConsentCommand {
    param(
        [string[]]$Argv = @(),
        [AllowNull()][hashtable]$Provider,
        [switch]$Json,
        [hashtable]$HomeSource = @{}
    )
    $ErrorActionPreference = 'Stop'
    try {
        # 동의 상태 조회(`consent`·`consent status`). -Json 이면 상태만 담은 JSON 한 줄이다(기록·파일 0).
        if ($Argv.Count -eq 0 -or ($Argv.Count -eq 1 -and ([string]$Argv[0]) -ceq 'status')) {
            if ($Json) {
                $accepted = [bool](Test-KitConsent)
                $at = $null
                if ($accepted) {
                    $at = (Get-KitConfig).consentAcceptedAt
                    if ($at -is [datetime]) { $at = $at.ToString('yyyy-MM-ddTHH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture) }
                }
                return (Write-InfoJson -Code 0 -Data ([ordered]@{ accepted = $accepted; acceptedAt = $at }))
            }
            if (Test-KitConsent) { Write-Host (Get-Msg -Key 'consent.statusYes' -FormatArgs @(Get-ConsentDateText)) }
            else { Write-Host (Get-Msg -Key 'consent.statusNo') }
            return 0
        }
        if ($Argv.Count -ne 1 -or -not ([string]$Argv[0] -ceq '--human')) {
            Write-Host (Get-Msg -Key 'consent.argInvalid')
            Write-KitNextHint -Key 'consent.argInvalid' -Message (Get-Msg -Key 'consent.argInvalid')
            return 1
        }
        Assert-HumanPath -Human
        if (Test-KitConsent) {
            Write-Host (Get-Msg -Key 'consent.alreadyYes' -FormatArgs @(Get-ConsentDateText))
            return 0
        }
        # 묻기 전에 저장 위치를 읽기만 해서 한 줄 알린다. 이 점검이 안 되면 조용히 넘어가고, 동의 방식·확인 절차는 그대로다.
        $w = Get-ConsentHomeNotice -HomeSource $HomeSource
        if ($null -ne $w) { Write-Host $w }
        foreach ($key in 'consent.notice1', 'consent.notice2', 'consent.notice3', 'consent.notice4', 'consent.notice5') {
            Write-Host (Get-Msg -Key $key)
        }
        Write-Host (Get-Msg -Key 'consent.prompt')
        $answer = if ($null -ne $Provider -and $Provider.ContainsKey('ReadAnswer')) { & $Provider.ReadAnswer } else { Read-Host }
        if ($answer -is [string] -and (Test-KitTypedWord $answer.Trim() '동의합니다')) {
            Set-KitConsent -Human
            Write-Host (Get-Msg -Key 'consent.accepted')
            Write-KitLog -Level 'info' -Command 'consent' -Result 'accepted'
            return 0
        }
        Write-Host (Get-Msg -Key 'consent.declined')
        Write-KitNextHint -Key 'consent.declined'
        return 1
    }
    catch [KakaoKitException] {
        if ($Json) {
            $safe = Get-KitSafeNotice -Exception $_.Exception
            return (Write-KitFailure -Key $safe.Key -Json -Message $safe.Text -Exit ([int]$_.Exception.ExitCode))
        }
        Write-Host $_.Exception.Message
        Write-KitNextHint -Key ([string]$_.Exception.Data['kitReason']) -Message $_.Exception.Message
        return [int]$_.Exception.ExitCode
    }
    catch {
        if ($Json) { return (Write-KitFailure -Key 'error.unexpectedInfo' -Json -Exit 3) }
        Write-Host (Get-Msg -Key 'error.unexpectedInfo')
        Write-KitNextHint -Key 'error.unexpectedInfo'
        return 3
    }
}
