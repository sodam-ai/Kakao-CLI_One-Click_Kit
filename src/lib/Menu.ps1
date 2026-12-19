# 표시와 선택에 같은 키 순서를 쓴다. 숫자 0은 모든 화면에서 마지막 키다.
$script:MenuKeys = @{ main = '12345670'; more = '1234560'; rooms = '12340' }

# 화면에 보이는 순서(묶음)만 정한다. 번호와 기능의 연결은 위의 $script:MenuKeys 와 Invoke-MenuAction 이 정하고, 여기서는 바꾸지 않는다.
$script:MenuLayout = @{
    main  = @(@{ Title = 'menu.group.common'; Keys = '234' }, @{ Title = 'menu.group.setup'; Keys = '56' }, @{ Title = 'menu.group.careful'; Keys = '1' }, @{ Title = 'menu.group.other'; Keys = '70' })
    more  = @(@{ Title = 'menu.group.learn'; Keys = '123' }, @{ Title = 'menu.group.link'; Keys = '46' }, @{ Title = 'menu.group.careful'; Keys = '5' }, @{ Title = 'menu.group.other'; Keys = '0' })
    rooms = @(@{ Title = 'menu.group.view'; Keys = '1' }, @{ Title = 'menu.group.change'; Keys = '234' }, @{ Title = 'menu.group.other'; Keys = '0' })
}

# 설명이 시작하는 칸을 화면마다 같게 맞추는 고정 표: 이름 뒤에 넣을 공백 수(이름 폭은 한글 2칸·영문 1칸으로 미리 셈). 실행 중에는 폭을 재지 않는다.
$script:MenuPad = @{
    main  = @{ '1' = 5; '2' = 9; '3' = 9; '4' = 0; '5' = 8; '6' = 14; '7' = 11 }
    more  = @{ '1' = 11; '2' = 7; '3' = 14; '4' = 0; '5' = 16; '6' = 11 }
    rooms = @{ '1' = 4; '2' = 11; '3' = 0; '4' = 6 }
}

function Format-MenuScreen([string]$Page) {
    $bar = '=' * 62
    $lines = @($bar, (Get-Msg -Key "menu.screen.$Page"), $bar)
    foreach ($group in $script:MenuLayout[$Page]) {
        $lines += (Get-Msg -Key $group.Title)
        foreach ($key in $group.Keys.ToCharArray()) {
            $text = "   $key. " + (Get-Msg -Key "menu.$Page.$key")
            if ($key -ne '0') { $text += (' ' * [int]$script:MenuPad[$Page][[string]$key]) + ' : ' + (Get-Msg -Key "menu.$Page.$key.d") }
            $lines += $text
        }
    }
    $lines += (Get-Msg -Key 'menu.prompt')
    return ($lines -join [Environment]::NewLine)
}

function Show-MainMenu { return (Format-MenuScreen 'main') }
function Show-MoreMenu { return (Format-MenuScreen 'more') }

function Test-MenuOutputRedirected { return [Console]::IsOutputRedirected }

# 메뉴 입력 단계별 거절: 어느 단계(room·word·type·permission·state)인지만 예외에 담는다. 입력한 값은 담지 않는다.
function New-MenuInvalidError([string]$Step) {
    $e = New-KitError -Key 'menu.invalid'
    $e.Data['kitMenuStep'] = $Step
    return $e
}

function Read-MenuValue([string]$Field) {
    $ErrorActionPreference = 'Stop'
    $value = Read-Host (Get-Msg -Key "menu.$Field")
    if ([string]::IsNullOrWhiteSpace($value) -or $value.StartsWith('--') -or $value -match '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]') {
        throw (New-MenuInvalidError -Step $Field)
    }
    return $value
}

function Invoke-MenuAction([string]$Action) {
    $ErrorActionPreference = 'Stop'
    try {
        Assert-HumanPath -Human
        if (Test-MenuOutputRedirected) {
            Write-Host (Get-Msg -Key 'menu.console')
            Write-KitNextHint -Key 'menu.console' -Next (Get-KitLocalCall -Words 'help')
            return 7
        }
        Assert-KitReady
        switch ($Action) {
            'main.1' {
                Write-Host (Get-Msg -Key 'tail.sendDryRun')
                Write-Host (Get-Msg -Key 'menu.sendHint')
                Write-Host (Get-Msg -Key 'menu.sendHint2')
                Write-Host (Get-Msg -Key 'menu.sendPreview')
                Write-Host (Get-Msg -Key 'menu.sendActual')
                return 0
            }
            'more.1'  { return (Invoke-KakaoCommand -Argv @('version')) }
            'more.2'  { return (Invoke-KakaoCommand -Argv @('update')) }
            'more.3'  { return (Invoke-KakaoCommand -Argv @('help')) }
            'more.4'  { return (Invoke-KakaoCommand -Argv @('login')) }
            'more.5'  { return (Invoke-KakaoCommand -Argv @('uninstall','--human')) }
            'more.6'  { return (Invoke-KakaoCommand -Argv @('path','status')) }
            'main.6'  { return (Invoke-StatusCommand -ForMenu) }
            'rooms.1' { return (Invoke-RoomsCommand -Argv @('list') -ForMenu) }
        }

        # choice의 출력은 숨겨 두므로 방을 입력하기 전에 선택한 작업을 다시 표시한다.
        Write-Host (Get-Msg -Key "menu.$Action")
        $room = Read-MenuValue 'room'
        Assert-RoomNameValid -Name $room
        switch ($Action) {
            'main.2' { return (Invoke-ReadCommand -Argv @($room,'--human') -ForMenu) }
            'main.3' {
                $word = Read-MenuValue 'word'
                return (Invoke-SearchCommand -Argv @($word,'--room',$room,'--human') -ForMenu)
            }
            'main.4' {
                if ($room -ceq '-h') { throw (New-MenuInvalidError -Step 'room') }
                return (Invoke-KakaoCommand -Argv @('export','--room',$room,'--human'))
            }
            'rooms.2' {
                $type = Read-MenuValue 'type'
                if ($type -cnotin 'open','self','normal') { throw (New-MenuInvalidError -Step 'type') }
                $changes = @('add',$room,'--type',$type,'--human')
            }
            'rooms.3' { $changes = @('remove',$room,'--human') }
            'rooms.4' {
                $permission = Read-MenuValue 'permission'
                $state = Read-MenuValue 'state'
                if ($permission -cnotin 'aiRead','aiSend','canSend','noDraft') { throw (New-MenuInvalidError -Step 'permission') }
                if ($state -cnotin 'on','off') { throw (New-MenuInvalidError -Step 'state') }
                $changes = @('set',$room,$permission,$state,'--human')
            }
            default { throw (New-KitError -Key 'menu.invalid') }
        }
        if (-not (Test-KitTypedWord (Read-Host (Get-Msg -Key 'menu.confirm')) '변경')) {
            Write-Host (Get-Msg -Key 'menu.cancelled')
            return 1
        }
        return (Invoke-RoomsCommand -Argv $changes -ForMenu)
    }
    catch [KakaoKitException] {
        $code = [int]$_.Exception.ExitCode
        $key = switch ($_.Exception.Data['kitReason']) {
            'error.consentRequired' { 'error.consentRequired' }
            'error.humanNeedsConsole' { 'error.humanNeedsConsole' }
            'export.noExport' { 'menu.noExport' }
            default { if ($code -eq 1) { 'menu.invalid' } else { 'menu.error' } }
        }
        $shown = $key
        $step = [string]$_.Exception.Data['kitMenuStep']
        if ($key -ceq 'menu.invalid' -and $step -cin 'room', 'word', 'type', 'permission', 'state') { $shown = 'menu.invalid.' + $step }
        Write-Host (Get-Msg -Key $shown)
        Write-KitNextHint -Key $key
        return $code
    }
    catch {
        Write-Host (Get-Msg -Key 'menu.error')
        Write-KitNextHint -Key 'menu.error'
        return 3
    }
}

function Invoke-MenuCommand {
    param([scriptblock]$ReadChoice = {
        param($Keys)
        $choice = Join-Path ([Environment]::SystemDirectory) 'choice.exe'
        & $choice /c $Keys /n > $null 2> $null
        return $LASTEXITCODE
    })
    # 화면이 보이지 않으면 choice가 키를 기다리기 전에 멈춘다. 작업 직전에도 다시 확인한다.
    if (Test-MenuOutputRedirected) {
        Write-Host (Get-Msg -Key 'menu.console')
        Write-KitNextHint -Key 'menu.console' -Next (Get-KitLocalCall -Words 'help')
        return 7
    }
    $page = 'main'
    while ($true) {
        if ($page -eq 'main') { Write-Host (Show-MainMenu) }
        elseif ($page -eq 'more') { Write-Host (Show-MoreMenu) }
        else { Write-Host (Format-MenuScreen 'rooms') }
        $keys = $script:MenuKeys[$page]
        # choice는 숫자 자체가 아니라 1부터 센 위치를 반환한다. 취소(0)·오류(255)는 인덱싱 전에 거른다.
        try { $position = & $ReadChoice $keys } catch { $position = $null }
        if ($position -isnot [int] -or $position -lt 1 -or $position -gt $keys.Length) {
            Write-Host (Get-Msg -Key 'menu.failed')
            Write-KitNextHint -Key 'menu.failed'
            return 3
        }
        $key = $keys.Substring($position - 1, 1)
        if ($key -eq '0') {
            if ($page -eq 'main') { return 0 }
            $page = 'main'
            continue
        }
        if ($page -eq 'main' -and $key -in '5','7') {
            $page = if ($key -eq '5') { 'rooms' } else { 'more' }
            continue
        }
        return (Invoke-MenuAction "$page.$key")
    }
}
