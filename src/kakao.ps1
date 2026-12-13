# 카카오톡 키트 CLI 라우터. kakao.cmd / 시작.bat 이 호출한다.
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

foreach ($name in 'Messages.ko.ps1', 'Paths.ps1', 'Consent.ps1') {
    . (Join-Path $PSScriptRoot ('lib\' + $name))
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
    if (Test-ConsentRequiredFor -Argv $Argv) {
        foreach ($name in 'Errors', 'Config', 'Log') {
            . (Join-Path $PSScriptRoot ('lib\' + $name + '.ps1'))
        }
        $gate = Invoke-ConsentGate
        if ($null -ne $gate) { return [int]$gate }
    }
    switch ($Argv[0]) {
        'version' {
            Write-Host (Get-Msg -Key 'version.banner' -FormatArgs @(Get-KitVersion))
            return 0
        }
        'help' {
            # 문구만 보여 준다(카카오톡·설정 파일·기록을 건드리지 않는다). 뒤에 글자가 있으면 사용법 오류다.
            if ($Argv.Count -gt 1) {
                Write-Host (Get-Msg -Key 'help.extraArgs')
                return 1
            }
            foreach ($key in 'help.title', 'help.version', 'help.status', 'help.rooms', 'help.open', 'help.export', 'help.read', 'help.search', 'help.send', 'help.consent', 'help.help', 'help.soon') {
                Write-Host (Get-Msg -Key $key)
            }
            return 0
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
                'rooms' { return (Invoke-RoomsCommand -Argv $rest) }
                'read' { return (Invoke-ReadCommand -Argv $rest) }
                'search' { return (Invoke-SearchCommand -Argv $rest) }
                'status' { return (Invoke-StatusCommand -Argv $rest) }
            }
        }
        default {
            Write-Host (Get-Msg -Key 'error.unknownCommand' -FormatArgs @($Argv[0]))
            return 1
        }
    }
}

# 다른 스크립트가 점(.)으로 불러올 때(시험)는 실행하지 않는다.
if ($MyInvocation.InvocationName -ne '.') {
    exit ([int](Invoke-KakaoCommand -Argv $args))
}
