# 카카오톡 키트 CLI 라우터. kakao.cmd / 2_메뉴열기.bat 이 호출한다.
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

function Test-InfoJsonRequest {
    param([string[]]$Argv)
    if ($Argv -cnotcontains '--json') { return $false }
    return $Argv[0] -in 'version', 'uninstall', 'help', 'open', 'export', 'send', 'consent', 'login', 'update' -or $Argv[0] -ceq '--version' -or $Argv[0] -cin 'status', 'read', 'search' -or
        ($Argv[0] -ceq 'rooms' -and $Argv[1] -ceq 'list') -or ($Argv[0] -ieq 'path' -and $Argv[1] -ceq 'status') -or ($Argv[0] -ieq 'home' -and $Argv[1] -ceq 'check')
}

# 결과 JSON 한 줄(봉투, schemaVersion 1). 호출자에게는 종료 코드만 돌려준다. 오류 원문이나 설정 객체는 직렬화하지 않는다.
# 출력 분리 규칙(M1): --json 이면 표준 출력(stdout)에는 이 한 줄만 나온다. 진행·안내·경고는 이 줄의 warnings 에 담고, 따로 찍지 않는다.
# 필드: ok·exitCode·data·error·warnings(원래) + schemaVersion·code(성공은 ok, 오류는 점 코드)·next(다음에 할 한 줄 명령 또는 null)·
#       needsHuman(null|consent|human|focusKakao|approval)·retry(same|never)·retryable(retry 가 same 이고 needsHuman 이 null 일 때만 true).
# 오류 열쇠(-Key)는 src\lib\ErrorCodes.ps1 표에서 찾는다. 표에 없으면 retry 는 never 다. 방 이름·경로·대화 글은 어느 필드에도 넣지 않는다.
function Write-InfoJson {
    param([int]$Code, $Data, [string]$Notice, [string[]]$Warnings = @(), [string]$Key, [string]$Next, [string]$Human, [switch]$AfterAttempt, [string]$Retry)
    $ok = ($Code -eq 0)
    # send 는 라우터 단계(사용법·동의)에서 멈춰도 data.stage 를 담는다.
    if (-not $ok -and $null -eq $Data) { $Data = $script:KitFailureData }
    $info = $null
    if (-not $ok -and $Key -and (Get-Command Get-KitErrorInfo -ErrorAction SilentlyContinue)) { $info = Get-KitErrorInfo -Key $Key -AfterAttempt:$AfterAttempt }
    $codeName = 'ok'
    # 성공 결과는 never 가 기본이다. 아무것도 저장하지 않은 send 미리보기만 -Retry same 을 준다.
    $retryName = if ($ok -and $Retry) { $Retry } else { 'never' }
    $needsHuman = $null
    $nextLine = $null
    if (-not $ok) {
        $codeName = if ($null -ne $info) { $info.Code } else { 'unclassified.exit' + $Code }
        if ($null -ne $info) { $retryName = $info.Retry; $needsHuman = $info.Human; $nextLine = $info.Next }
        if ($PSBoundParameters.ContainsKey('Human')) { $needsHuman = $Human }
        if ($PSBoundParameters.ContainsKey('Next')) { $nextLine = $Next }
        # next 의 명령은 지금 부르는 이름(kakao 또는 .\kakao.cmd)으로 낸다: 복사해 그대로 칠 수 있게.
        if ($nextLine -and (Get-Command Convert-KitCallText -ErrorAction SilentlyContinue)) { $nextLine = Convert-KitCallText -Text $nextLine }
    }
    $result = [ordered]@{
        schemaVersion = 1
        ok = $ok
        exitCode = $Code
        code = $codeName
        data = $Data
        error = if (-not $ok) { $Notice } else { $null }
        next = $nextLine
        needsHuman = $needsHuman
        retry = $retryName
        retryable = ($retryName -ceq 'same' -and $null -eq $needsHuman)
        warnings = $Warnings
    }
    [Console]::Out.WriteLine((ConvertTo-Json -InputObject $result -Depth 10 -Compress))
    return $Code
}

# 멈춤을 알리는 한 곳. 사람 화면이면 문구를 보이고, -Json 이면 봉투로 낸다. 돌려주는 값은 종료 코드다.
# 종료 코드는 -Exit(예외가 가진 값)가 우선이고, 없으면 ErrorCodes 표의 값이다. 사용 동의 전(5)·사람 전용(7)으로 막힌 명령은 기록(로그)을 남기지 않는다:
# 이 함수는 기록을 쓰지 않으므로 기록이 필요한 호출 쪽(Write-InfoJsonError, Invoke-InfoGuarded)이 5·7 에서는 쓰지 않는다.
function Write-KitFailure {
    param(
        [Parameter(Mandatory)][string]$Key,
        [object[]]$FormatArgs = @(),
        [switch]$Json,
        [AllowNull()][string]$Message,
        [int]$Exit = -1,
        [string[]]$Warnings = @(),
        [string]$Next,
        [switch]$AfterAttempt,
        [AllowNull()]$Data
    )
    $info = Get-KitErrorInfo -Key $Key -AfterAttempt:$AfterAttempt
    $code = if ($Exit -ge 0) { $Exit } elseif ($null -ne $info) { $info.Exit } else { 1 }
    $text = if ($PSBoundParameters.ContainsKey('Message')) { $Message } else { Get-Msg -Key $Key -FormatArgs $FormatArgs }
    if ($Json) {
        $p = @{ Code = $code; Notice = $text; Warnings = $Warnings; Key = $Key }
        if ($PSBoundParameters.ContainsKey('Next')) { $p.Next = $Next }
        if ($AfterAttempt) { $p.AfterAttempt = $true }
        if ($null -ne $Data) { $p.Data = $Data }
        return (Write-InfoJson @p)
    }
    Write-Host $text
    # 사람 화면: 표에 다음에 할 일이 있으면 한 줄을 덧붙이고(문구에 이미 들어 있으면 덧붙이지 않는다), 공용 꼬리를 붙인다.
    $hints = if ($PSBoundParameters.ContainsKey('Next')) { @(Get-Msg -Key 'error.next' -FormatArgs @(Convert-KitCallText -Text $Next)) } else { @(Get-KitHintLines -Key $Key -Message $text) }
    foreach ($line in $hints) { Write-Host $line }
    return $code
}

# 예외 문구에는 경로와 방 이름이 들어갈 수 있어 고정 문구만 다시 만든다.
# 사용법 오류에서 알려 줄 "그 명령의 도움말" 호출. 도움말 표(Find-KitHelpCommand)가 아는 정식 이름일 때만 `.\kakao.cmd help <정식 이름>` 을 돌려주고(입력한 글자는 되풀이하지 않는다),
# 모르는 이름이면 $null 이라 부르는 쪽이 지금처럼 공용 help 를 쓴다. PATH 등록과 관계없이 `.\kakao.cmd` 로 고정한다(키트 폴더에서 실행).
function Get-KitUsageHelpCall {
    param([AllowNull()][string]$Name)
    if ([string]::IsNullOrEmpty($Name) -or -not (Get-Command -Name 'Find-KitHelpCommand' -CommandType Function -ErrorAction SilentlyContinue)) { return $null }
    $c = Find-KitHelpCommand -Name $Name
    if ($null -eq $c) { return $null }
    return ('.\kakao.cmd help ' + [string]$c.Name)
}

function Write-InfoJsonError {
    param([string]$Name, $Exception)
    $code = [int]$Exception.ExitCode
    # 사용 동의 전(5)·사람 전용(7)으로 막힌 명령은 기록도 폴더도 만들지 않는다(W15/A7).
    if ($code -notin 5, 7) { Write-KitLog -Level 'warn' -Command $Name -Result ('stopped exit=' + $code) }
    $reason = [string]$Exception.Data['kitReason']
    $helpCall = if ($reason -ceq 'cmd.argInvalid') { Get-KitUsageHelpCall -Name $Name } else { $null }
    $notice = switch ($reason) {
        'cmd.argInvalid' { if ($null -ne $helpCall) { Get-Msg -Key $reason -FormatArgs @($helpCall + ' (키트 폴더에서 실행)') } else { Get-Msg -Key $reason -FormatArgs @('kakao help') } }
        { $_ -in 'error.humanNeedsConsole', 'error.consentRequired', 'search.keywordEmpty', 'search.limitInvalid' } { Get-Msg -Key $reason }
        { $_ -in 'export.notAllowed', 'export.noExport', 'error.configCorrupt', 'parse.fileNotFound', 'parse.notExport' } {
            Get-Msg -Key $reason -FormatArgs @('비공개')
        }
        default { Get-Msg -Key 'error.unexpectedInfo' }
    }
    $failure = @{ Key = $reason; Json = $true; Message = $notice; Exit = $code; Warnings = @(Get-KitWarnings); AfterAttempt = [bool]$Exception.Data['kitAfterAttempt'] }
    if ($null -ne $helpCall) { $failure.Next = $helpCall }
    return (Write-KitFailure @failure)
}

# 라우터가 아는 명령 이름인가(아래 switch 와 같은 대소문자 규칙: rooms·read·search·status 는 소문자만).
function Test-KnownCommandName {
    param([string[]]$Argv = @())
    if ($Argv.Count -eq 0) { return $false }
    # 명령 이름의 단 하나의 출처는 src\lib\Help.ps1 의 명령 표다(대소문자 규칙·다른 이름 포함).
    return ($null -ne (Find-KitHelpCommand -Name ([string]$Argv[0])))
}

# `kakao` 만 부를 때의 입문 안내: 읽기만 하고 종료 0. 설정·기록·파일을 만들거나 읽지 않고, 동의도 묻지 않는다.
# 인자 없는 kakao: 지금 상태 + 다음 할 일(읽기 전용, 읽는 대상·양에 상한, 조회 실패면 통째로 생략) 아래에 입문 안내. 상태 조회는 어떤 실패도 화면·종료 코드에 영향을 주지 않는다.
function Write-KitIntro {
    $block = @()
    try {
        . (Join-Path $PSScriptRoot 'lib\PathRegistry.ps1')
        . (Join-Path $PSScriptRoot 'lib\IntroStatus.ps1')
        $block = @(Get-KitIntroStatusBlock)
    }
    catch { $block = @() }
    foreach ($line in $block) { Write-Host $line }
    foreach ($line in (Get-HelpIntroLines)) { Write-Host $line }
    return 0
}

# 모르는 명령: 종료 1, 비슷한 명령(있으면)을 함께 알려 준다. 입력한 글자는 판정에만 쓰고 화면·JSON·기록 어디에도 되풀이하지 않는다(고정 후보 이름만 보인다).
function Write-KitUnknownCommand {
    param([string]$Name, [switch]$Json)
    $text = Get-Msg -Key 'error.unknownCommand' -FormatArgs @(((Get-KitHelpCommandNames) -join ', '))
    $similar = @(Get-KitSimilarCommands -Name $Name)
    if ($similar.Count -gt 0) { $text += "`n" + (Get-Msg -Key 'error.didYouMean' -FormatArgs @(($similar -join ', '))) }
    return (Write-KitFailure -Key 'error.unknownCommand' -Message $text -Json:$Json)
}

# 도움말 요청(kakao help ..., kakao <명령> --help). 문구와 표만 보여 준다: 카카오톡·설정 파일·기록·레지스트리를 건드리지 않고, 동의 확인과 사람 전용 확인보다 먼저 처리한다.
function Invoke-HelpRequest {
    param($Request)
    $json = [bool]$Request.Json
    if ($Request.Bad) {
        # 명령 --help 형: 그 명령에 없는 하위 명령·옵션이 함께 있으면 판정 1(명령 모양)이라 먼저 1 이다. 문구는 표의 고정 글자만 쓴다.
        $badCmd = Find-KitHelpCommand -Name ([string]$Request.Topic[0])
        if ($Request.Kind -ceq 'flag' -and $null -ne $badCmd) {
            if ($Request.BadReason -ceq 'sub') {
                $text = Get-Msg -Key 'help.unknownSub' -FormatArgs @([string]$badCmd.Name, (@($badCmd.Subs | ForEach-Object { [string]$_.Name }) -join ', '))
                return (Write-KitFailure -Key 'help.unknownSub' -Message $text -Json:$json)
            }
            return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @('kakao help ' + [string]$badCmd.Name) -Json:$json)
        }
        return (Write-KitFailure -Key 'help.extraArgs' -Json:$json)
    }
    $res = Resolve-HelpTopic -Topic @($Request.Topic) -Strict:($Request.Kind -ceq 'help')
    if (-not $res.Ok) {
        if ($res.Error -ceq 'unknownTopic') {
            $text = Get-Msg -Key 'help.unknownTopic'
            $similar = @(Get-KitSimilarCommands -Name $res.Typed)
            if ($similar.Count -gt 0) { $text += "`n" + (Get-Msg -Key 'error.didYouMean' -FormatArgs @(($similar -join ', '))) }
            return (Write-KitFailure -Key 'help.unknownTopic' -Message $text -Json:$json)
        }
        if ($res.Error -ceq 'unknownSub') {
            $text = Get-Msg -Key 'help.unknownSub' -FormatArgs @($res.Name, $res.SubNames)
            return (Write-KitFailure -Key 'help.unknownSub' -Message $text -Json:$json)
        }
        return (Write-KitFailure -Key 'help.extraArgs' -Json:$json)
    }
    if ($json -and [bool]$Request.Brief) { return (Write-InfoJson -Code 0 -Data (Get-HelpBriefData)) }
    if ($json) { return (Write-InfoJson -Code 0 -Data (Get-HelpJsonData -Command $res.Command -Sub $res.Sub)) }
    $lines = if ($null -eq $res.Command) { Get-HelpOverviewLines } else { Get-HelpTopicLines -Command $res.Command -Sub $res.Sub }
    foreach ($line in $lines) { Write-Host $line }
    return 0
}

# path 의 인자 모양(아무것도 읽거나 바꾸지 않는다). Valid 가 거짓이면 사용법 오류다.
function Get-PathArgShape {
    param([string[]]$Argv = @())
    $sub = if ($Argv.Count -ge 2) { [string]$Argv[1] } else { '' }
    $status = $sub -ceq 'status' -and $Argv.Count -eq 2
    $change = $sub -cin 'add', 'remove'
    $human = $change -and $Argv.Count -eq 3 -and ([string]$Argv[2]) -ceq '--human'
    return @{ Status = $status; Change = $change; Human = $human; Valid = ($status -or $human -or ($change -and $Argv.Count -eq 2)) }
}

# uninstall·consent 의 인자 모양: 명령 하나만이거나 --human 하나만 더 붙은 것(--json 은 뗀 뒤).
function Test-HumanFlagShape {
    param([string[]]$Argv = @())
    # consent 는 `consent status`(동의 상태 조회)도 받는다.
    $status = $Argv.Count -eq 2 -and $Argv[0] -ieq 'consent' -and ([string]$Argv[1]) -ceq 'status'
    return ($Argv.Count -eq 1 -or ($Argv.Count -eq 2 -and ([string]$Argv[1]) -ceq '--human') -or $status)
}

# 틀린 사람 전용 호출의 사용법 한 줄(고정 글자만. 입력은 되풀이하지 않는다).
function Get-HumanShapeUsage {
    param([string[]]$Argv = @())
    if ($Argv[0] -ieq 'path') { return 'kakao path status [--json] | kakao path add --human | kakao path remove --human' }
    if ($Argv[0] -ieq 'consent') { return 'kakao consent [status] [--json] | kakao consent --human' }
    return 'kakao uninstall [--json] | kakao uninstall --human'
}

# 판정 1(명령 모양): 동의 확인보다 먼저, 동의가 필요한 명령의 옵션·인자가 틀렸는지 본다. 틀렸으면 사용법 오류(종료 1)의 예외를, 맞으면 $null 을 돌려준다.
# 명령별 해석 함수(ConvertFrom-*Argv)를 그대로 쓰므로 실행할 때와 같은 규칙이다. 아무 파일도 읽거나 만들지 않는다. Argv 는 --json 을 뗀 것이다.
function Get-CommandShapeFailure {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $cmd = [string]$Argv[0]
    $rest = @($Argv | Select-Object -Skip 1)
    try {
        if ($cmd -ieq 'menu') { if ($Argv.Count -ne 1) { throw (New-KitError -Key 'menu.usage') } }
        elseif ($cmd -ieq 'open') { [void](ConvertFrom-OpenArgv -Argv $rest) }
        elseif ($cmd -ieq 'export') { [void](ConvertFrom-ExportArgv -Argv $rest) }
        elseif ($cmd -ieq 'import') { [void](ConvertFrom-ImportArgv -Argv $rest) }
        elseif ($cmd -ieq 'send') {
            if ($rest.Count -gt 0 -and [string]$rest[0] -ceq 'resolve') { [void](ConvertFrom-SendResolveArgv -Argv @($rest | Select-Object -Skip 1)) }
            else { [void](ConvertFrom-SendArgv -Argv $rest) }
        }
        elseif ($cmd -ceq 'rooms') { [void](ConvertFrom-RoomsArgv -Argv $rest -Json $false) }
        elseif ($cmd -ceq 'read') { [void](ConvertFrom-ReadArgv -Argv $rest) }
        elseif ($cmd -ceq 'search') { [void](ConvertFrom-SearchArgv -Argv $rest) }
    }
    catch [KakaoKitException] {
        if ($_.Exception.ExitCode -eq 1) { return $_.Exception }
        throw
    }
    return $null
}

function Invoke-KakaoCommand {
    param([string[]]$Argv = @())

    # 이번 호출의 "send 부품 로드 중" 표시: 시작마다 비운다(낡은 값·다른 호출의 값이 최상위 catch 에 남지 않게). 아래 send 분기에서만 참이 된다.
    $script:KitSendLoading = $null

    # `kakao` 만: 입문 안내(종료 0, 파일·기록 0, 동의 면제). 도움말 요청(help·--help·-h·<명령> --help)은 동의 확인·사람 전용 확인·저장 위치 확인보다 먼저 처리한다(보기만 하므로 면제).
    if ($Argv.Count -eq 0) { return (Write-KitIntro) }
    $helpRequest = Get-HelpRequest -Argv $Argv
    if ($helpRequest.Kind -cne 'none') { return (Invoke-HelpRequest -Request $helpRequest) }
    # kakao --version 은 kakao version 의 다른 이름이다(같은 출력·같은 종료 코드·같은 면제).
    if ($Argv[0] -ceq '--version') { $Argv = @('version') + @($Argv | Select-Object -Skip 1) }
    # 내보내기는 저장 위치부터 본다: 거절할 폴더라면 동의 확인(설정 읽기·기록 쓰기)보다 먼저 멈춘다. 확인하지 못해도 멈춘다.
    if ($Argv[0] -eq 'export') {
        $dataDirOk = $false
        try { $dataDirOk = Test-ExportDataDirLocal -Path ([string](Get-KitPaths).DataDir) } catch { }
        if (-not $dataDirOk) { return (Write-KitFailure -Key 'export.pathNotAscii' -Json:(Test-InfoJsonRequest -Argv $Argv)) }
        # 데이터 폴더까지의 길에 링크가 있거나 확인하지 못해도 같은 때에 멈춘다(동의 확인의 기록이 링크 너머에 생기지 않게).
        $linkState = 'unknown'
        try { $linkState = [string](Get-KitPathLinkState -FullPath ([System.IO.Path]::GetFullPath([string](Get-KitPaths).DataDir))) } catch { }
        if ($linkState -ceq 'link') { return (Write-KitFailure -Key 'export.storeLinked' -Json:(Test-InfoJsonRequest -Argv $Argv)) }
        if ($linkState -cne 'none') { return (Write-KitFailure -Key 'export.storeUnverified' -Json:(Test-InfoJsonRequest -Argv $Argv)) }
    }
    # 판정 순서(첫 번째로 맞는 것이 이긴다): 1 명령 모양(모르는 명령·틀린 옵션은 사용법 오류 1, 동의 확인보다 먼저) → 2 도움말(--help·-h·help <명령>·--version 은 맨 앞에서 처리, 동의 면제) → 3 사람 전용 + --json 은 7(동의 확인보다 먼저, 기록·폴더 0)
    # → 4 동의 없음 5(면제 목록에 없는 명령만. 조회만 하는 명령은 면제, 기록·폴더 0) → 5 방 단위 허용·모드 6 → 6 나머지 안전장치 2·3·4.
    # 3 은 rooms 만 명령 이름과 하위 명령 이름만 보고 7 로 막는다(그 호출의 옵션이 틀렸어도 7 이다: AI 에게 "사람에게 넘기라"고 먼저 말해 주는 쪽이 정직하다). path·uninstall·consent 는 낱말 모양이 틀리면 1 이 먼저다.
    $script:KitFailureData = $null
    $json = Test-InfoJsonRequest -Argv $Argv
    if (-not (Test-KnownCommandName -Argv $Argv)) { return (Write-KitUnknownCommand -Name ([string]$Argv[0]) -Json:($Argv -ccontains '--json')) }
    if ($Argv -ccontains '--json') {
        # 사람 전용 호출도 낱말 모양이 틀리면 사용법 오류 1 이 먼저다(모르는 옵션 검사가 3 보다 앞). rooms 는 이름만 보고 7 이다(계획서: 방 이름이 없는 rooms add --json 도 7).
        $noJson = @($Argv | Where-Object { $_ -cne '--json' })
        $humanShapeBad = $false
        if ($Argv[0] -ieq 'path') { $humanShapeBad = -not (Get-PathArgShape -Argv $noJson).Valid }
        elseif ($Argv[0] -ieq 'uninstall' -or $Argv[0] -ieq 'consent') { $humanShapeBad = -not (Test-HumanFlagShape -Argv $noJson) }
        if ($humanShapeBad) { return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @((Get-HumanShapeUsage -Argv $Argv)) -Json) }
        $humanNext = Get-HumanOnlyNext -Argv $Argv
        if ($null -ne $humanNext) { return (Write-KitFailure -Key 'error.humanOnly' -Json -Next $humanNext) }
        # send --human 은 방 이름을 보여 주며 사람에게 묻는다. --json 과 같이 주면 묻기 전에, 동의 확인보다 먼저 사용법 오류로 멈춘다(send resolve 는 위에서 7).
        if ($Argv[0] -ieq 'send' -and $noJson -ccontains '--human') {
            $script:KitFailureData = [ordered]@{ stage = 'beforeAttempt'; attemptId = $null; status = $null }
            return (Write-KitFailure -Key 'send.argInvalid' -Json)
        }
    }
    if ($json -and $Argv[0] -ieq 'send') { $script:KitFailureData = [ordered]@{ stage = 'beforeAttempt'; attemptId = $null; status = $null } }
    # 다른 명령의 인자를 바꾸지 않는다. 조회 형식은 명령 뒤에 소문자 --json 하나만 받는다(이것도 명령 모양이라 동의 확인보다 먼저 본다).
    # 조회 형식(--json)을 받지 않는 명령(menu)이나 모양이 틀려 조회로 인정되지 않은 호출(home·path·rooms)에도 --json 이 붙어 있으면
    # 사람용 글이 아니라 JSON 사용법 오류(종료 1)로 답한다(AI 가 JSON 만 읽기 때문이다). 방 변경(add·remove·set)은 위에서 이미 사람 전용 7 로 막혔다.
    $usageJson = $json -or ($Argv -ccontains '--json')
    if (-not $json -and $Argv[0] -ieq 'menu' -and $Argv -ccontains '--json') {
        # menu 는 키보드로만 쓰는 화면이라 --json 이 없다: 동의 확인·메뉴 열기보다 먼저 사용법 오류를 낸다.
        return (Write-KitFailure -Key 'menu.usage' -Json)
    }
    if ($json) {
        $simple = $Argv[0] -in 'version', 'status', 'uninstall'
        $pathJson = $Argv[0] -ieq 'path'
        $homeJson = $Argv[0] -ieq 'home'
        $guideJson = $Argv[0] -in 'login', 'update'
        if ($guideJson -and ($Argv.Count -ne 2 -or -not '--json'.Equals($Argv[-1]))) {
            return (Write-KitFailure -Key ($Argv[0].ToLowerInvariant() + '.usage') -Json)
        }
        # consent 는 `consent --json` 과 `consent status --json` 만 조회다.
        if (-not '--json'.Equals($Argv[-1]) -or @($Argv -ceq '--json').Count -ne 1 -or ($simple -and $Argv.Count -ne 2) -or ($pathJson -and $Argv.Count -ne 3) -or ($homeJson -and $Argv.Count -ne 3)) {
            $usage = if ($Argv[0] -eq 'uninstall') { 'kakao uninstall [--json] | kakao uninstall --human' } elseif ($pathJson) { 'kakao path status [--json]' } elseif ($homeJson) { 'kakao home check [--json]' } elseif ($simple) { 'kakao version --json / kakao status --json' } else { 'kakao <명령> <인자> --json' }
            # read·search·rooms 는 순서가 틀린 --json(앞에 놓기)·중복도 명령별 고정 도움말로 안내한다(동의 전 모양 검사와 같은 문구).
            $helpCall = if ($Argv[0] -cin 'read', 'search', 'rooms') { Get-KitUsageHelpCall -Name ([string]$Argv[0]) } else { $null }
            if ($null -ne $helpCall) { return (Write-KitFailure -Key 'cmd.argInvalid' -Json -Message (Get-Msg -Key 'cmd.argInvalid' -FormatArgs @($helpCall + ' (키트 폴더에서 실행)')) -Next $helpCall) }
            return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @($usage) -Json)
        }
        $Argv = $Argv[0..($Argv.Count - 2)]
    }
    # path 의 모양도 동의 확인보다 먼저 본다(없는 하위 명령·남는 인자는 사용법 오류 1. 파일·레지스트리는 열지 않는다).
    if ($Argv[0] -ieq 'path' -and -not (Get-PathArgShape -Argv $Argv).Valid) {
        return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @((Get-HumanShapeUsage -Argv $Argv)) -Json:$usageJson)
    }
    # home 은 `home check` 하나뿐이다(없는 하위 명령·남는 인자는 사용법 오류 1. 아무 파일도 보지 않는다).
    if ($Argv[0] -ieq 'home' -and -not ($Argv.Count -eq 2 -and ([string]$Argv[1]) -ceq 'check')) {
        return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @('kakao home check [--json]') -Json:$usageJson)
    }
    # uninstall 도 같다: --human 이 붙은 제거 실행은 동의가 필요하므로 모양이 틀린 호출(uninstall --human --bogus)은 동의 확인보다 먼저 1 이다.
    if ($Argv[0] -ieq 'uninstall' -and -not (Test-HumanFlagShape -Argv $Argv)) {
        return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @((Get-HumanShapeUsage -Argv $Argv)) -Json:$json)
    }
    # 사용 동의 게이트: 면제 목록에 없는 명령(기본)은 동의가 없으면 여기서 멈춘다(동의 확인 자체는 읽기만 한다).
    # 게이트 앞에서 그 명령의 옵션 모양을 먼저 본다: 틀린 호출은 동의를 묻지 않고 종료 1(기록·폴더 0)이다.
    if (Test-ConsentRequiredFor -Argv $Argv) {
        foreach ($name in 'Errors', 'Config', 'Log') {
            . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
        }
        $shapeLib = switch -Regex ([string]$Argv[0]) {
            '\Aopen\z' { 'OpenCommand'; break }
            '\Aexport\z' { 'ExportCommand'; break }
            '\Aimport\z' { 'InfoCommands', 'ImportCommand'; break }
            '\Asend\z' { 'SendCommand'; break }
            '\A(rooms|read|search)\z' { 'InfoCommands'; break }
        }
        foreach ($name in @($shapeLib)) { if ($name) { . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1')) } }
        $shape = Get-CommandShapeFailure -Argv $Argv
        if ($null -ne $shape) {
            $reason = [string]$shape.Data['kitReason']
            if (-not $usageJson) { return (Write-KitFailure -Key $reason -Message $shape.Message -Exit 1) }
            $helpCall = if ($reason -ceq 'cmd.argInvalid') { Get-KitUsageHelpCall -Name ([string]$Argv[0]) } else { $null }
            $notice = if ($reason -ceq 'cmd.argInvalid') { if ($null -ne $helpCall) { Get-Msg -Key $reason -FormatArgs @($helpCall + ' (키트 폴더에서 실행)') } else { Get-Msg -Key $reason -FormatArgs @('kakao help') } } else { Get-Msg -Key $reason }
            if ($null -ne $helpCall) { return (Write-KitFailure -Key $reason -Json -Message $notice -Exit 1 -Next $helpCall) }
            return (Write-KitFailure -Key $reason -Json -Message $notice -Exit 1)
        }
        $gate = Invoke-ConsentGate -ForMenu:($Argv[0] -eq 'menu') -Json:$json
        if ($null -ne $gate) { return [int]$gate }
    }
    switch ($Argv[0]) {
        'help' {
            # 도움말 요청은 위에서 먼저 처리한다. 여기에 닿으면(방어용) 같은 처리로 보낸다: 라우터가 아는 명령 목록에 help 를 빼먹지 않게 한다.
            return (Invoke-HelpRequest -Request (Get-HelpRequest -Argv $Argv))
        }
        'version' {
            # 새 버전이 나왔는지는 확인하지 않는다(네트워크 0). updateCheck 'manual' 은 "사람이 kakao update 안내대로 직접 확인"이라는 뜻이다.
            if ($json) { return (Write-InfoJson -Code 0 -Data ([ordered]@{ kitVersion = Get-KitVersion; updateCheck = 'manual' })) }
            if ($Argv.Count -gt 1) { return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @('kakao version [--json]')) }
            Write-Host (Get-Msg -Key 'version.banner' -FormatArgs @(Get-KitVersion))
            Write-Host (Get-Msg -Key 'version.updateCheck')
            return 0
        }
        'login' {
            # 안내 문구만 보여 준다. 카카오톡을 실행하지 않고, 비밀번호를 묻거나 받지 않고, 로그인 상태를 확인하지 않는다(파일·기록도 만들지 않는다).
            if ($Argv.Count -gt 1) { return (Write-KitFailure -Key 'login.usage') }
            if ($json) { return (Write-InfoJson -Code 0 -Data ([ordered]@{ guide = Get-Msg -Key 'login.guide'; notice = Get-Msg -Key 'login.notice' })) }
            Write-Host (Get-Msg -Key 'login.guide')
            Write-Host (Get-Msg -Key 'login.notice')
            return 0
        }
        'update' {
            # 새 버전으로 바꾸는 방법만 보여 준다. 아무것도 내려받거나 실행하지 않고, 파일을 바꾸지 않고, 최신인지 확인하지 않는다(파일·기록도 만들지 않는다).
            if ($Argv.Count -gt 1) { return (Write-KitFailure -Key 'update.usage') }
            if ($json) { return (Write-InfoJson -Code 0 -Data ([ordered]@{ guide = Get-Msg -Key 'update.guide'; git = Get-Msg -Key 'update.git'; keep = Get-Msg -Key 'update.keep'; notice = Get-Msg -Key 'update.notice' })) }
            foreach ($key in 'update.guide', 'update.git', 'update.keep', 'update.notice') {
                Write-Host (Get-Msg -Key $key)
            }
            return 0
        }
        'menu' {
            if ($Argv.Count -ne 1) { return (Write-KitFailure -Key 'menu.usage') }
            if (Test-InputRedirected) { return (Write-KitFailure -Key 'error.humanNeedsConsole') }
            foreach ($name in 'Parse', 'Export', 'Search', 'Status', 'Send', 'InfoCommands', 'Menu') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-MenuCommand)
        }
        'consent' {
            # 사용 동의 확인·받기. 카카오톡을 조작하지 않고, 설정 파일의 동의 날짜만 읽거나(사람이 키보드로 직접 동의할 때) 쓴다.
            foreach ($name in 'Errors', 'Config', 'Log') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            # 동의를 받기 전 저장 위치 안내에만 쓴다(상태 보기에는 필요 없다).
            if ($Argv -ccontains '--human') { . (Join-Path $PSScriptRoot 'lib\HomeCheck.ps1') }
            return (Invoke-ConsentCommand -Argv @($Argv | Select-Object -Skip 1) -Json:$json)
        }
        'open' {
            # 방 열기에 필요한 부품은 이 명령일 때만 불러온다. 허용 목록에 있는 방을 열어 창 제목을 확인하고 닫는다(글을 쓰거나 보내지 않는다).
            foreach ($name in 'Errors', 'Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'InputProbe', 'Foreground', 'OpenCommand') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-OpenCommand -Json:$json -Argv @($Argv | Select-Object -Skip 1))
        }
        'export' {
            # 대화 내보내기에 필요한 부품은 이 명령일 때만 불러온다. 허용한 방을 열어 공식 대화 내보내기를 하고 보관한 뒤 닫는다(글을 쓰거나 보내지 않는다).
            foreach ($name in 'Errors', 'Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'InputProbe', 'Foreground', 'Parse', 'Export', 'Exporter', 'ExportCommand') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-ExportCommand -Json:$json -Argv @($Argv | Select-Object -Skip 1))
        }
        'import' {
            # 사람이 직접 저장한 대화 파일 가져오기. 카카오톡을 조작하지 않는다(창·키 부품을 불러오지 않는다). Guard 는 실행 잠금 때문에 불러온다.
            foreach ($name in 'Errors', 'Guard', 'Config', 'Log', 'Parse', 'Export', 'InfoCommands', 'ImportCommand') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-ImportCommand -Argv @($Argv | Select-Object -Skip 1))
        }
        'send' {
            # 보내기에 필요한 부품은 이 명령일 때만 불러온다(version 등 다른 명령은 카카오톡 관련 부품을 건드리지 않는다).
            # 이 반복문이 도는 동안만 "이번 호출의 send 부품 로드 중" 표시를 참으로 둔다(최상위 catch 가 "보내기를 시도하기 전에 멈췄다"고 말해도 되는지 보는 근거).
            # send resolve(이전 시도 결과를 확인하는 호출)는 표시를 두지 않는다: 그 호출의 "아무것도 보내지 않았다"가 과거 시도의 결과로 읽힐 수 있다.
            $script:KitSendLoading = -not ($Argv.Count -gt 1 -and ([string]$Argv[1]) -ieq 'resolve')
            foreach ($name in 'Errors', 'Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'InputProbe', 'Foreground', 'Verify', 'Parse', 'Exporter', 'Send', 'SendCommand') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            # 부품 로드가 끝났다. 여기서부터는 시도 기록·입력이 일어날 수 있으므로 표시를 내린다.
            $script:KitSendLoading = $false
            return (Invoke-SendCommand -Json:$json -Argv @($Argv | Select-Object -Skip 1))
        }
        { $_ -cin 'rooms', 'read', 'search', 'status' } {
            # 읽기·관리 명령: 카카오톡을 조작하지 않는다(키·클릭 없음). 이 명령일 때만 필요한 부품을 불러온다.
            foreach ($name in 'Errors', 'Config', 'Log', 'Parse', 'Export', 'Search', 'Status', 'Send', 'InfoCommands') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            $rest = @($Argv | Select-Object -Skip 1)
            switch -CaseSensitive ($Argv[0]) {
                'rooms' { return (Invoke-RoomsCommand -Argv $rest -Json:$json) }
                'read' { return (Invoke-ReadCommand -Argv $rest -Json:$json) }
                'search' { return (Invoke-SearchCommand -Argv $rest -Json:$json) }
                'status' {
                    if ($json) { return (Write-InfoJson -Code 0 -Data (Get-StatusJsonData)) }
                    return (Invoke-StatusCommand -Argv $rest)
                }
            }
        }
        'path' {
            # 전역 kakao 등록(PATH). status 는 읽기만 하고 동의 면제다. add·remove 는 바꾸는 명령이라 동의 확인(게이트가 설정을 읽음) 뒤에, 사람이 --human 과 확인 낱말로만 한다. 이 명령 자체는 기록을 남기지 않고 설정 파일을 읽지 않는다.
            $shape = Get-PathArgShape -Argv $Argv
            $status = $shape.Status
            $change = $shape.Change
            $human = $shape.Human
            if (-not $shape.Valid) {
                return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @('kakao path status [--json] | kakao path add --human | kakao path remove --human'))
            }
            if ($change -and -not $human) { return (Write-KitFailure -Key 'error.humanOnly') }
            $names = if ($status) { @('Errors', 'PathRegistry') } else { @('Errors', 'Win32', 'PathRegistry') }
            foreach ($name in $names) {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            if ($json) {
                try { return (Write-InfoJson -Code 0 -Data (Get-KitPathStatusData -Settings (Get-KitPathSettings))) }
                catch { return (Write-KitFailure -Key 'path.failed' -Json) }
            }
            return (Invoke-PathCommand -Argv @($Argv | Select-Object -Skip 1))
        }
        'home' {
            # home check: 데이터 폴더의 종류·내보내기 가능 여부·키트 자료 유무만 본다. 동의 면제이고 아무것도 만들거나 바꾸지 않으며 기록도 남기지 않는다.
            foreach ($name in 'Errors', 'HomeCheck') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-HomeCheckCommand -Json:$json)
        }
        'uninstall' {
            # 기본은 미리보기(읽기만, 동의 면제, 설정 파일 미열람). --human 은 바꾸는 호출이라 동의 확인 뒤에, 사람이 키보드로 확인한 뒤에만 지운다. 이 명령 자체는 기록을 남기지 않는다.
            $run = $Argv.Count -eq 2 -and ([string]$Argv[1]) -ceq '--human'
            if ($Argv.Count -ne 1 -and -not $run) { return (Write-KitFailure -Key 'cmd.argInvalid' -FormatArgs @('kakao uninstall [--json] | kakao uninstall --human')) }
            foreach ($name in 'Errors', 'Manifest', 'Uninstall') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            if (-not $run) { return (Invoke-UninstallCommand -Json:$json) }
            foreach ($name in 'Guard', 'UninstallRun') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-UninstallRunCommand)
        }
        default { return (Write-KitUnknownCommand -Name ([string]$Argv[0]) -Json:$json) }
    }
}

# 최상위 catch 의 사람용 중단 문구: 문구 + "다음:" 한 줄(--json 의 next 와 같은 값). 부품이 고장 나 표·사전을 못 쓰면 같은 뜻의 고정 줄을 낸다.
function Write-KitTopStop {
    param([string]$Notice, [AllowNull()][string]$Hint)
    Write-Host $Notice
    $line = $null
    try { $line = Get-KitNextLine -Key 'error.unexpectedInfo' } catch { }
    # 부품 컴파일 실패로 멈춘 것이면 "다음" 줄이 임시 폴더 안내로 바뀐다(--json 의 next 와 같은 글).
    if (-not [string]::IsNullOrEmpty($Hint)) {
        try { $line = Get-Msg -Key 'error.next' -FormatArgs @($Hint) } catch { $line = '다음: ' + $Hint }
    }
    if (-not $line) {
        $call = '.\kakao.cmd'
        try { $call = Get-CallName } catch { }
        $line = '다음: ' + $call + ' status'
    }
    Write-Host $line
}

# 최상위 catch 용: "이번 명령은 보내기를 시도하기 전에 멈췄다"고 말해도 되는지. 다섯 조건이 모두 확실할 때만 $true, 하나라도 어긋나거나 확인 중 오류가 나면 $false(기존 문구 유지).
# ①명령이 send ②부품 컴파일 실패 표시가 있음 ③이번 호출의 send 부품 로드 중 표시가 정확히 [bool]$true ④예외·안쪽 예외·집계 예외 어디에도 kitAfterAttempt 가 없음 ⑤JSON 이면 data.stage 가 beforeAttempt.
function Test-KitBeforeAttemptSure {
    param($Exception, $CompileStage, [string[]]$CliArgs, [bool]$Json)
    try {
        if ($null -eq $Exception -or $null -eq $CompileStage) { return $false }
        if ($null -eq $CliArgs -or $CliArgs.Count -lt 1 -or [string]$CliArgs[0] -ne 'send') { return $false }
        $flag = Get-Variable -Name KitSendLoading -Scope Script -ValueOnly -ErrorAction Stop
        if ($flag -isnot [bool] -or -not $flag) { return $false }
        if ($Json) {
            $d = Get-Variable -Name KitFailureData -Scope Script -ValueOnly -ErrorAction Stop
            if ($d -isnot [System.Collections.IDictionary] -or [string]$d['stage'] -cne 'beforeAttempt') { return $false }
        }
        $queue = New-Object 'System.Collections.Generic.Queue[object]'
        $queue.Enqueue($Exception)
        $seen = 0
        while ($queue.Count -gt 0) {
            $e = $queue.Dequeue()
            if ($null -eq $e) { continue }
            $seen++
            if ($seen -gt 32) { return $false }
            if ($e.Data.Contains('kitAfterAttempt')) { return $false }
            if ($null -ne $e.InnerException) { $queue.Enqueue($e.InnerException) }
            if ($e -is [System.AggregateException]) { foreach ($x in $e.InnerExceptions) { $queue.Enqueue($x) } }
        }
        return $true
    }
    catch { return $false }
}

# 점(.)으로 불러온 쪽은 오류를 직접 처리한다. 직접 실행할 때만 부품 로드와 명령 실행을 함께 보호한다.
try {
    foreach ($name in 'Paths.ps1', 'Messages.ko.ps1', 'ErrorCodes.ps1', 'Consent.ps1', 'Help.ps1') {
        . (Join-Path $PSScriptRoot ('lib\' + $name))
    }
    if ($MyInvocation.InvocationName -ne '.') { exit ([int](Invoke-KakaoCommand -Argv $args)) }
}
catch {
    if ($MyInvocation.InvocationName -eq '.') { throw }
    $errorType = $_.Exception.GetType().Name
    # 부품(C#) 컴파일 실패 표시: 있으면 안내 한 줄을 바꾸고, 기록에는 고정 낱말만 덧붙인다(경로·원문 없음). 없거나 확인할 수 없으면 아래 동작은 그대로다.
    $compileStage = $null
    $compileHint = $null
    try { $compileStage = Get-KitCompileStage -Exception $_.Exception } catch { }
    if ($null -ne $compileStage) { try { $compileHint = Get-Msg -Key 'error.compileHint' } catch { } }
    $beforeAttemptSure = $false
    try { $beforeAttemptSure = Test-KitBeforeAttemptSure -Exception $_.Exception -CompileStage $compileStage -CliArgs @($args | ForEach-Object { [string]$_ }) -Json ([bool](Test-InfoJsonRequest -Argv $args)) } catch { }
    $hintArg = @{}
    $stopArg = @{}
    if ($null -ne $compileHint) { $hintArg.Next = $compileHint; $stopArg.Hint = $compileHint }
    # 문구 사전이나 기록 부품 자체가 고장 나도 원래 오류·인자·경로는 출력하지 않는다.
    $notice = '예상하지 못한 오류로 멈췄습니다.'
    # 도움말·메뉴·로그인 안내·업데이트 안내는 초기 로드에 실패해도 기록을 만들거나 교체하지 않고, 기록 확인도 안내하지 않는다.
    # `<명령> --help` 도 같다(send --help 처럼 부품이 많은 명령도 도움말만 보는 호출이라 기록 0). 도움말·--version 의 --json 은 평문이 아니라 JSON 한 줄 봉투(종료 3)로 낸다.
    $viewOnly = ($args.Count -eq 0 -or $args[0] -in 'help', '--help', '-h', '--version', 'menu', 'login', 'update')
    $helpFlag = $false
    foreach ($a in $args) { if (([string]$a) -ceq '--help' -or ([string]$a) -ceq '-h') { $helpFlag = $true } }
    if ($viewOnly -or $helpFlag) {
        $viewJson = ($args -ccontains '--json') -and ($helpFlag -or $args[0] -in 'help', '--version', 'login', 'update')
        if ($viewJson) { [void](Write-InfoJson -Code 3 -Notice $notice -Key 'error.unexpectedInfo' @hintArg) }
        else { Write-KitTopStop -Notice $notice @stopArg }
        exit 3
    }
    # 제거 미리보기·전역 등록(path)·저장 위치 점검(home)도 기록을 남기지 않는다(데이터 폴더를 바꾸지 않는다).
    if ($args[0] -in 'uninstall', 'path', 'home') {
        if (Test-InfoJsonRequest -Argv $args) { [void](Write-InfoJson -Code 3 -Notice $notice -Key 'error.unexpectedInfo' @hintArg) }
        else { Write-KitTopStop -Notice $notice @stopArg }
        exit 3
    }
    try {
        if ($args[0] -eq 'send') { $notice = Get-Msg -Key $(if ($beforeAttemptSure) { 'error.unexpectedBeforeAttempt' } else { 'error.unexpected' }) }
        else { $notice = Get-Msg -Key 'error.unexpectedInfo' }
    } catch { }
    if (Test-InfoJsonRequest -Argv $args) { [void](Write-InfoJson -Code 3 -Notice $notice -Key 'error.unexpectedInfo' @hintArg) }
    else { Write-KitTopStop -Notice $notice @stopArg }
    $logResult = 'type=' + $errorType
    if ($null -ne $compileStage) { $logResult += ' stage=' + $compileStage + ' kind=compile' }
    try {
        # 내보내기 경로가 거절되거나 확인되지 않으면(링크 포함) 초기 로드 오류도 그곳에 쓰지 않는다.
        if ($args[0] -ne 'export' -or ((Test-ExportDataDirLocal -Path (Get-KitPaths).DataDir) -and (Test-KitNoLinkOnPath -FullPath ([System.IO.Path]::GetFullPath((Get-KitPaths).DataDir))))) {
            . (Join-Path $PSScriptRoot 'lib\Log.ps1')
            Write-KitLog -Level 'error' -Command 'cli' -Result $logResult
        }
    } catch { }
    exit 3
}
