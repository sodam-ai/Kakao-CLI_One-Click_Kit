# 카카오톡 키트 CLI 라우터. kakao.cmd / 시작.bat 이 호출한다.
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

function Test-InfoJsonRequest {
    param([string[]]$Argv)
    if ($Argv -cnotcontains '--json') { return $false }
    return $Argv[0] -in 'version', 'uninstall' -or $Argv[0] -cin 'status', 'read', 'search' -or
        ($Argv[0] -ceq 'rooms' -and $Argv[1] -ceq 'list') -or ($Argv[0] -ceq 'path' -and $Argv[1] -ceq 'status')
}

# 호출자에게는 종료 코드만 돌려준다. 오류 원문이나 설정 객체는 직렬화하지 않는다.
function Write-InfoJson {
    param([int]$Code, $Data, [string]$Notice, [string[]]$Warnings = @())
    $result = [ordered]@{
        ok = ($Code -eq 0)
        exitCode = $Code
        data = $Data
        error = if ($Code -ne 0) { $Notice } else { $null }
        warnings = $Warnings
    }
    [Console]::Out.WriteLine((ConvertTo-Json -InputObject $result -Depth 5 -Compress))
    return $Code
}

# 예외 문구에는 경로와 방 이름이 들어갈 수 있어 고정 문구만 다시 만든다.
function Write-InfoJsonError {
    param([string]$Name, $Exception)
    $code = [int]$Exception.ExitCode
    Write-KitLog -Level 'warn' -Command $Name -Result ('stopped exit=' + $code)
    $reason = [string]$Exception.Data['kitReason']
    $notice = switch ($reason) {
        'cmd.argInvalid' { Get-Msg -Key $reason -FormatArgs @('kakao help') }
        { $_ -in 'error.humanNeedsConsole', 'error.consentRequired', 'search.keywordEmpty' } { Get-Msg -Key $reason }
        { $_ -in 'export.notAllowed', 'export.noExport', 'error.configCorrupt', 'parse.fileNotFound', 'parse.notExport' } {
            Get-Msg -Key $reason -FormatArgs @('비공개')
        }
        default { Get-Msg -Key 'error.unexpectedInfo' }
    }
    return (Write-InfoJson -Code $code -Notice $notice -Warnings @(Get-KitWarnings))
}

function Invoke-KakaoCommand {
    param([string[]]$Argv = @())

    if ($Argv.Count -eq 0) {
        Write-Host (Get-Msg -Key 'error.noCommand')
        return 1
    }
    # 내보내기는 저장 위치부터 본다: 거절할 폴더라면 동의 확인(설정 읽기·기록 쓰기)보다 먼저 멈춘다. 확인하지 못해도 멈춘다.
    if ($Argv[0] -eq 'export') {
        $dataDirOk = $false
        try { $dataDirOk = Test-ExportDataDirLocal -Path ([string](Get-KitPaths).DataDir) } catch { }
        if (-not $dataDirOk) {
            Write-Host (Get-Msg -Key 'export.pathNotAscii')
            return 3
        }
    }
    # 사용 동의 게이트: 카카오톡을 건드리거나 대화를 읽는 명령은 동의가 없으면 여기서 멈춘다(동의 확인 자체는 읽기만 한다).
    $json = Test-InfoJsonRequest -Argv $Argv
    if (Test-ConsentRequiredFor -Argv $Argv) {
        foreach ($name in 'Errors', 'Config', 'Log') {
            . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
        }
        $gate = Invoke-ConsentGate -ForMenu:($Argv[0] -eq 'menu') -Json:$json
        if ($null -ne $gate) { return [int]$gate }
    }
    # 다른 명령의 인자를 바꾸지 않는다. 조회 형식은 명령 뒤에 소문자 --json 하나만 받는다.
    if ($json) {
        $simple = $Argv[0] -in 'version', 'status', 'uninstall'
        $pathJson = $Argv[0] -ceq 'path'
        if (-not '--json'.Equals($Argv[-1]) -or @($Argv -ceq '--json').Count -ne 1 -or ($simple -and $Argv.Count -ne 2) -or ($pathJson -and $Argv.Count -ne 3)) {
            $usage = if ($Argv[0] -eq 'uninstall') { 'kakao uninstall [--json] | kakao uninstall --human' } elseif ($pathJson) { 'kakao path status [--json]' } elseif ($simple) { 'kakao version --json / kakao status --json' } else { 'kakao <명령> <인자> --json' }
            return (Write-InfoJson -Code 1 -Notice (Get-Msg -Key 'cmd.argInvalid' -FormatArgs @($usage)))
        }
        $Argv = $Argv[0..($Argv.Count - 2)]
    }
    switch ($Argv[0]) {
        'version' {
            if ($json) { return (Write-InfoJson -Code 0 -Data @{ kitVersion = Get-KitVersion }) }
            if ($Argv.Count -gt 1) {
                Write-Host (Get-Msg -Key 'cmd.argInvalid' -FormatArgs @('kakao version [--json]'))
                return 1
            }
            Write-Host (Get-Msg -Key 'version.banner' -FormatArgs @(Get-KitVersion))
            return 0
        }
        'help' {
            # 문구만 보여 준다(카카오톡·설정 파일·기록을 건드리지 않는다). 뒤에 글자가 있으면 사용법 오류다.
            if ($Argv.Count -gt 1) {
                Write-Host (Get-Msg -Key 'help.extraArgs')
                return 1
            }
            foreach ($key in 'help.title', 'help.version', 'help.status', 'help.rooms', 'help.open', 'help.export', 'help.read', 'help.search', 'help.send', 'help.consent', 'help.menu', 'help.uninstall', 'help.path', 'help.login', 'help.update', 'help.help') {
                Write-Host (Get-Msg -Key $key)
            }
            return 0
        }
        'login' {
            # 안내 문구만 보여 준다. 카카오톡을 실행하지 않고, 비밀번호를 묻거나 받지 않고, 로그인 상태를 확인하지 않는다(파일·기록도 만들지 않는다).
            if ($Argv.Count -gt 1) {
                Write-Host (Get-Msg -Key 'login.usage')
                return 1
            }
            Write-Host (Get-Msg -Key 'login.guide')
            Write-Host (Get-Msg -Key 'login.notice')
            return 0
        }
        'update' {
            # 새 버전으로 바꾸는 방법만 보여 준다. 아무것도 내려받거나 실행하지 않고, 파일을 바꾸지 않고, 최신인지 확인하지 않는다(파일·기록도 만들지 않는다).
            if ($Argv.Count -gt 1) {
                Write-Host (Get-Msg -Key 'update.usage')
                return 1
            }
            foreach ($key in 'update.guide', 'update.git', 'update.keep', 'update.notice') {
                Write-Host (Get-Msg -Key $key)
            }
            return 0
        }
        'menu' {
            if ($Argv.Count -ne 1) {
                Write-Host (Get-Msg -Key 'menu.usage')
                return 1
            }
            if (Test-InputRedirected) {
                Write-Host (Get-Msg -Key 'error.humanNeedsConsole')
                return 1
            }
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
            return (Invoke-ConsentCommand -Argv @($Argv | Select-Object -Skip 1))
        }
        'open' {
            # 방 열기에 필요한 부품은 이 명령일 때만 불러온다. 허용 목록에 있는 방을 열어 창 제목을 확인하고 닫는다(글을 쓰거나 보내지 않는다).
            foreach ($name in 'Errors', 'Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'InputProbe', 'Foreground', 'OpenCommand') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-OpenCommand -Argv @($Argv | Select-Object -Skip 1))
        }
        'export' {
            # 대화 내보내기에 필요한 부품은 이 명령일 때만 불러온다. 허용한 방을 열어 공식 대화 내보내기를 하고 보관한 뒤 닫는다(글을 쓰거나 보내지 않는다).
            foreach ($name in 'Errors', 'Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'InputProbe', 'Foreground', 'Parse', 'Export', 'Exporter', 'ExportCommand') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-ExportCommand -Argv @($Argv | Select-Object -Skip 1))
        }
        'send' {
            # 보내기에 필요한 부품은 이 명령일 때만 불러온다(version 등 다른 명령은 카카오톡 관련 부품을 건드리지 않는다).
            foreach ($name in 'Errors', 'Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'InputProbe', 'Foreground', 'Verify', 'Parse', 'Exporter', 'Send', 'SendCommand') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-SendCommand -Argv @($Argv | Select-Object -Skip 1))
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
            # 전역 kakao 등록(PATH). status 는 읽기만 한다. add·remove 는 사람이 --human 과 확인 낱말로만 하고, 기록을 남기지 않고 설정 파일을 읽지 않는다.
            $sub = if ($Argv.Count -ge 2) { [string]$Argv[1] } else { '' }
            $status = $sub -ceq 'status' -and $Argv.Count -eq 2
            $change = $sub -cin 'add', 'remove'
            $human = $change -and $Argv.Count -eq 3 -and ([string]$Argv[2]) -ceq '--human'
            if (-not ($status -or $human -or ($change -and $Argv.Count -eq 2))) {
                Write-Host (Get-Msg -Key 'cmd.argInvalid' -FormatArgs @('kakao path status [--json] | kakao path add --human | kakao path remove --human'))
                return 1
            }
            if ($change -and -not $human) {
                Write-Host (Get-Msg -Key 'error.humanOnly')
                return 1
            }
            $names = if ($status) { @('Errors', 'PathRegistry') } else { @('Errors', 'Win32', 'PathRegistry') }
            foreach ($name in $names) {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            if ($json) {
                try { return (Write-InfoJson -Code 0 -Data (Get-KitPathStatusData -Settings (Get-KitPathSettings))) }
                catch { return (Write-InfoJson -Code 3 -Notice (Get-Msg -Key 'path.failed')) }
            }
            return (Invoke-PathCommand -Argv @($Argv | Select-Object -Skip 1))
        }
        'uninstall' {
            # 기본은 미리보기(읽기만). --human 은 사람이 키보드로 확인한 뒤에만 지운다. 둘 다 기록을 남기지 않고 설정 파일을 읽지 않는다.
            $run = $Argv.Count -eq 2 -and ([string]$Argv[1]) -ceq '--human'
            if ($Argv.Count -ne 1 -and -not $run) {
                Write-Host (Get-Msg -Key 'cmd.argInvalid' -FormatArgs @('kakao uninstall [--json] | kakao uninstall --human'))
                return 1
            }
            foreach ($name in 'Errors', 'Manifest', 'Uninstall') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            if (-not $run) { return (Invoke-UninstallCommand -Json:$json) }
            foreach ($name in 'Guard', 'UninstallRun') {
                . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
            }
            return (Invoke-UninstallRunCommand)
        }
        default {
            Write-Host (Get-Msg -Key 'error.unknownCommand' -FormatArgs @($Argv[0]))
            return 1
        }
    }
}

# 점(.)으로 불러온 쪽은 오류를 직접 처리한다. 직접 실행할 때만 부품 로드와 명령 실행을 함께 보호한다.
try {
    foreach ($name in 'Paths.ps1', 'Messages.ko.ps1', 'Consent.ps1') {
        . (Join-Path $PSScriptRoot ('lib\' + $name))
    }
    if ($MyInvocation.InvocationName -ne '.') { exit ([int](Invoke-KakaoCommand -Argv $args)) }
}
catch {
    if ($MyInvocation.InvocationName -eq '.') { throw }
    $errorType = $_.Exception.GetType().Name
    # 문구 사전이나 기록 부품 자체가 고장 나도 원래 오류·인자·경로는 출력하지 않는다.
    $notice = '예상하지 못한 오류로 멈췄습니다.'
    # 도움말·메뉴·로그인 안내·업데이트 안내는 초기 로드에 실패해도 기록을 만들거나 교체하지 않고, 기록 확인도 안내하지 않는다.
    if ($args[0] -in 'help', 'menu', 'login', 'update') {
        Write-Host $notice
        exit 3
    }
    # 제거 미리보기와 전역 등록(path)도 기록을 남기지 않는다(데이터 폴더를 바꾸지 않는다).
    if ($args[0] -in 'uninstall', 'path') {
        if (Test-InfoJsonRequest -Argv $args) { [void](Write-InfoJson -Code 3 -Notice $notice) }
        else { Write-Host $notice }
        exit 3
    }
    try {
        if ($args[0] -eq 'send') { $notice = Get-Msg -Key 'error.unexpected' }
        else { $notice = Get-Msg -Key 'error.unexpectedInfo' }
    } catch { }
    if (Test-InfoJsonRequest -Argv $args) { [void](Write-InfoJson -Code 3 -Notice $notice) }
    else { Write-Host $notice }
    try {
        # 내보내기 경로가 거절되거나 확인되지 않으면 초기 로드 오류도 그곳에 쓰지 않는다.
        if ($args[0] -ne 'export' -or (Test-ExportDataDirLocal -Path (Get-KitPaths).DataDir)) {
            . (Join-Path $PSScriptRoot 'lib\Log.ps1')
            Write-KitLog -Level 'error' -Command 'cli' -Result ('type=' + $errorType)
        }
    } catch { }
    exit 3
}
