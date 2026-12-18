# 전역 kakao 등록(PATH). 실제 PATH(HKCU\Environment)와 실제 기록 위치(HKCU\Software\KakaoKit)는 읽지도 쓰지도 않는다.
# 모든 시험은 시험 전용 하위 키(HKCU:\Software\KakaoKitTest-<무작위>)와 가짜 알림(스크립트 블록)만 쓰고, 끝나면 그 하위 키를 통째로 지운다.
# 반복문 대신 It 를 하나씩 쓴다: Readme.Tests 가 소스의 "It '" 줄 수로 시험 개수를 세므로 반복문으로 만든 시험은 개수에서 빠진다.
$libs = @('Win32', 'PathRegistry')
. (Join-Path $PSScriptRoot '_Load.ps1')

# 시험 전용 키가 정말 지워졌는지 확인한다. 남아 있으면 던져서 시험을 실패시킨다(지우기 오류를 삼키지 않는다).
function Assert-FakeKeyGone([string]$Tag) {
    if (-not $Tag.StartsWith('KakaoKitTest-')) { throw ('시험 전용 키 이름이 아닙니다: ' + $Tag) }
    $handle = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Software\$Tag")
    if ($null -ne $handle) {
        $handle.Dispose()
        throw ('시험 전용 레지스트리 키가 지워지지 않고 남았습니다: ' + $Tag)
    }
}

# 시험 전용 키 두 개(Env = 가짜 PATH 가 든 곳, Record = 키트 기록)와 kakao.cmd 가 있는 임시 폴더를 만들고, 본문 뒤에 모두 지운다.
function Use-FakePathRegistry {
    param([scriptblock]$Body)
    $tag = 'KakaoKitTest-' + [guid]::NewGuid().ToString('N')
    $folder = Join-Path ([System.IO.Path]::GetTempPath().TrimEnd('\')) ('kakaokit-pathtest-' + [guid]::NewGuid().ToString('N'))
    [void][System.IO.Directory]::CreateDirectory($folder)
    [System.IO.File]::WriteAllText((Join-Path $folder 'kakao.cmd'), '@echo off')
    $counter = @{ Count = 0 }
    $settings = @{
        EnvironmentKey = "HKCU:\Software\$tag\Env"
        RecordKey      = "HKCU:\Software\$tag\Record"
        Folder         = $folder
        LockName       = 'Local\KakaoKitTest-' + [guid]::NewGuid().ToString('N')
        Broadcast      = { $counter.Count++ }.GetNewClosure()
    }
    try { & $Body $settings $counter }
    finally {
        # 지우기 오류를 삼키지 않는다: 지운 뒤에도 키가 남아 있으면 시험을 실패시킨다.
        $cleanupError = $null
        if ($tag.StartsWith('KakaoKitTest-')) {
            try { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree("Software\$tag", $false) } catch { $cleanupError = $_ }
            try { Assert-FakeKeyGone $tag } catch { $cleanupError = $_ }
        }
        if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
        if ($null -ne $cleanupError) { throw $cleanupError }
    }
}

# 가짜 PATH 에 값을 넣는다(종류 지정 가능).
function Set-FakePath($Settings, [string]$Value, [string]$Kind = 'ExpandString') {
    Write-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path' -Value $Value -Kind $Kind
}
function Get-FakePath($Settings) { return (Read-KitRegistryValue -Key $Settings.EnvironmentKey -Name 'Path') }
function Get-FakeRecord($Settings, [string]$Name) { return (Read-KitRegistryValue -Key $Settings.RecordKey -Name $Name) }

# 시험 전용 기록 키에 종류를 정해 값을 직접 넣는다(손상된 기록 만들기용). 시험 전용 키가 아니면 거절한다.
function Set-FakeRawValue($Settings, [string]$Name, $Value, [string]$Kind) {
    if ($Settings.RecordKey -notmatch '\AHKCU:\\Software\\KakaoKitTest-[0-9a-f]{32}\\Record\z') { throw '시험 전용 키가 아닙니다' }
    $handle = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey((Get-KitRegistrySubKey -Path $Settings.RecordKey))
    try { $handle.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind) }
    finally { $handle.Dispose() }
}

# 가짜 PATH 에 감싼 함수를 거치지 않고 직접 쓴다("다른 프로그램이 바꿨다"를 흉내 낼 때 쓴다). 시험 전용 키가 아니면 거절한다.
function Set-FakePathRaw($Settings, [string]$Value, [string]$Kind = 'ExpandString') {
    if ($Settings.EnvironmentKey -notmatch '\AHKCU:\\Software\\KakaoKitTest-[0-9a-f]{32}\\Env\z') { throw '시험 전용 키가 아닙니다' }
    $handle = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey((Get-KitRegistrySubKey -Path $Settings.EnvironmentKey))
    try { $handle.SetValue('Path', $Value, [Microsoft.Win32.RegistryValueKind]$Kind) }
    finally { $handle.Dispose() }
}

# 가짜 PATH 값을 감싼 함수를 거치지 않고 직접 지운다("다른 프로그램이 지웠다"). 시험 전용 키가 아니면 거절한다.
function Remove-FakePathRaw($Settings) {
    if ($Settings.EnvironmentKey -notmatch '\AHKCU:\\Software\\KakaoKitTest-[0-9a-f]{32}\\Env\z') { throw '시험 전용 키가 아닙니다' }
    $handle = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey((Get-KitRegistrySubKey -Path $Settings.EnvironmentKey), $true)
    if ($null -eq $handle) { return }
    try { $handle.DeleteValue('Path', $false) }
    finally { $handle.Dispose() }
}

# 시험 전용 키(또는 그 위쪽 시험 키)가 지금 레지스트리에 있는지 본다(열기만 한다). 시험 전용 이름이 아니면 거절한다. Which: Env | Record | Parent.
function Test-FakeKeyPresent($Settings, [string]$Which) {
    $sub = Get-KitRegistrySubKey -Path $(if ($Which -eq 'Env') { $Settings.EnvironmentKey } else { $Settings.RecordKey })
    if ($Which -eq 'Parent') { $sub = $sub.Substring(0, $sub.LastIndexOf('\')) }
    if ($sub -notmatch '\ASoftware\\KakaoKitTest-[0-9a-f]{32}(\\(Env|Record))?\z') { throw '시험 전용 키가 아닙니다' }
    $handle = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub, $false)
    if ($null -eq $handle) { return $false }
    $handle.Dispose()
    return $true
}

# 실패 주입: 'Write:이름' 또는 'Remove:이름'(그 이름의 쓰기·지우기를 모두 실패시킴), 'Write:이름@2'(그 이름의 두 번째 호출만 실패)를 준다.
# 'WriteThen:이름'(@N 도 가능)은 실제로 쓴 뒤에 실패시킨다("쓰기는 됐는데 오류가 났다"). 실패가 일어나는 순간 Hook(있으면)을 부른다("그 사이에 다른 프로그램이 바꿨다").
# 'After:이름'(@N 도 가능)은 실제로 쓰고 오류 없이 Hook 만 부른다("쓰기 직후 다른 프로그램이 끼어들었다"). 'AfterRead:이름'(@N 도 가능)은 그 이름을 N 번째로 읽은 직후 Hook 을 부른다(읽은 값은 그대로 돌려준다: "읽은 뒤 바뀌었다").
# 실제 쓰기·지우기 함수를 이 호출 동안만 감싼다(시험 전용 키에만 쓰이는 시험에서만 쓴다). 준비와 확인은 이 호출 밖에서 한다.
function Invoke-WithRegistryFaults([string[]]$Specs, [scriptblock]$Run, [scriptblock]$Hook = $null) {
    $script:faultHook = $Hook
    $script:faultSpecs = $Specs
    $script:faultCalls = @{}
    $script:faultOrigWrite = ${function:Write-KitRegistryValue}
    $script:faultOrigRemove = ${function:Remove-KitRegistryValue}
    $script:faultOrigRead = ${function:Read-KitRegistryValue}
    function Test-FaultNow([string]$Op, [string]$Name) {
        $k = $Op + ':' + $Name
        $n = 1 + [int]$script:faultCalls[$k]
        $script:faultCalls[$k] = $n
        return (($script:faultSpecs -contains $k) -or ($script:faultSpecs -contains ($k + '@' + $n)))
    }
    function Write-KitRegistryValue {
        param([string]$Key, [string]$Name, [AllowEmptyString()][string]$Value, [string]$Kind = 'String')
        if (Test-FaultNow 'Write' $Name) {
            if ($null -ne $script:faultHook) { & $script:faultHook }
            throw 'injected write fault'
        }
        if (Test-FaultNow 'WriteThen' $Name) {
            & $script:faultOrigWrite -Key $Key -Name $Name -Value $Value -Kind $Kind
            if ($null -ne $script:faultHook) { & $script:faultHook }
            throw 'injected write-then fault'
        }
        & $script:faultOrigWrite -Key $Key -Name $Name -Value $Value -Kind $Kind
        if (Test-FaultNow 'After' $Name) { if ($null -ne $script:faultHook) { & $script:faultHook } }
    }
    function Read-KitRegistryValue {
        param([string]$Key, [string]$Name)
        $value = & $script:faultOrigRead -Key $Key -Name $Name
        if (Test-FaultNow 'AfterRead' $Name) { if ($null -ne $script:faultHook) { & $script:faultHook } }
        return $value
    }
    function Remove-KitRegistryValue {
        param([string]$Key, [string]$Name)
        if (Test-FaultNow 'Remove' $Name) {
            if ($null -ne $script:faultHook) { & $script:faultHook }
            throw 'injected remove fault'
        }
        & $script:faultOrigRemove -Key $Key -Name $Name
    }
    & $Run
}

# Invoke-PathCommand 를 키보드 앞의 사람이 있는 것처럼(또는 없는 것처럼) 돌리고 { Exit, Text, Prompts } 를 돌려준다.
function Invoke-TestPathCommand([string[]]$Argv, [hashtable]$Settings, [string[]]$Answers = @(), [bool]$Console = $true, [scriptblock]$OnPrompt = $null) {
    function Test-KitPathConsole { return $Console }
    function Read-Host {
        $script:prompts += 1
        if ($null -ne $script:onPrompt) { & $script:onPrompt }
        if ($script:replies.Count -eq 0) { return $null }
        $script:replies.Dequeue()
    }
    $script:prompts = 0
    $script:onPrompt = $OnPrompt
    $script:replies = New-Object System.Collections.Queue
    foreach ($a in $Answers) { $script:replies.Enqueue($a) }
    $result = @(Invoke-PathCommand -Argv $Argv -Settings $Settings 6>&1)
    $codes = @($result | Where-Object { $_ -is [int] })
    $codes.Count | Should Be 1
    return @{ Exit = $codes[0]; Text = (($result | Where-Object { $_ -isnot [int] }) -join "`n"); Prompts = $script:prompts }
}

Describe '전역 등록(PATH): 실제 위치와 안전 규칙' {
    It '실제 레지스트리 위치(HKCU Environment, HKCU Software KakaoKit)는 Get-KitPathRegistryDefaults 한 곳에만 적혀 있다' {
        $hits = @()
        foreach ($file in Get-ChildItem -LiteralPath $kitLibDir -Filter '*.ps1') {
            $lines = [System.IO.File]::ReadAllLines($file.FullName)
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -match 'HKCU:\\(Environment|Software\\KakaoKit)\b') { $hits += ($file.Name + ':' + ($i + 1)) }
            }
        }
        $routerText = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'))
        ($routerText -match 'HKCU') | Should Be $false
        $hits.Count | Should Be 2
        $lines = [System.IO.File]::ReadAllLines((Join-Path $kitLibDir 'PathRegistry.ps1'))
        $start = [array]::FindIndex($lines, [Predicate[string]] { param($l) $l -match '^function Get-KitPathRegistryDefaults\b' }) + 1
        $end = $start
        while ($end -lt $lines.Count -and $lines[$end - 1] -notmatch '^}') { $end++ }
        foreach ($hit in $hits) {
            $hit.StartsWith('PathRegistry.ps1:') | Should Be $true
            $n = [int]($hit.Split(':')[1])
            ($n -ge $start -and $n -le $end) | Should Be $true
        }
    }

    It 'src 는 setx, SetEnvironmentVariable, 컴퓨터 전체(Machine) 환경 변수를 쓰지 않는다' {
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $kitRoot 'src') -Recurse -Filter '*.ps1') {
            $text = [System.IO.File]::ReadAllText($file.FullName)
            ($text -match '(?i)\bsetx\b|SetEnvironmentVariable|EnvironmentVariableTarget') | Should Be $false
        }
    }

    It 'PathRegistry.ps1 에는 레지스트리 키를 지우는 호출이 하나도 없다(값만 지운다): DeleteSubKey·DeleteSubKeyTree·Remove-Item·Clear-Item·reg delete·Win32 키 삭제·옛 정리 함수' {
        $lines = [System.IO.File]::ReadAllLines((Join-Path $kitLibDir 'PathRegistry.ps1'))
        $code = @($lines | Where-Object { $_ -notmatch '^\s*#' })
        $code.Count | Should BeGreaterThan 100
        $joined = $code -join "`n"
        ($joined -match 'DeleteValue') | Should Be $true
        $banned = '(?i)DeleteSubKey|DeleteSubKeyTree|Remove-Item|Clear-Item|\breg(\.exe)?\s+delete|RegDeleteKey|RegDeleteTree|SHDeleteKey|Remove-KitCreatedEmptyKeys|\.Delete\s*\('
        $hits = @($code | Where-Object { $_ -match $banned })
        $hits.Count | Should Be 0
    }

    It '1_처음한번_등록.bat 과 3_등록취소.bat 은 레지스트리·setx 를 직접 건드리지 않고 kakao path 만 부른다' {
        $install = [System.IO.File]::ReadAllText((Join-Path $kitRoot '1_처음한번_등록.bat'))
        $revert = [System.IO.File]::ReadAllText((Join-Path $kitRoot '3_등록취소.bat'))
        foreach ($text in $install, $revert) {
            ($text -match '(?i)\breg(\.exe)?\s|\bsetx\b|HKCU|HKLM|Environment') | Should Be $false
            ($text -match '(?im)^\s*call \.\\kakao\.cmd path (add|remove) --human\s*$') | Should Be $true
            ($text -match '(?i)powershell|Set-ItemProperty') | Should Be $false
        }
        ($install -match 'path add --human') | Should Be $true
        ($install -match 'path remove') | Should Be $false
        ($revert -match 'path remove --human') | Should Be $true
        ($revert -match 'path add') | Should Be $false
    }

    It 'HKCU 가 아닌 위치(컴퓨터 전체·다른 형식·빈 하위 키)는 모두 path.failed 로 거절한다' {
        foreach ($bad in 'HKLM:\Software\X', 'Registry::HKEY_LOCAL_MACHINE\Software\X', 'HKCU:\', 'Software\X', 'HKCU:Software\X') {
            $e = Get-ThrownError { Get-KitRegistrySubKey -Path $bad }
            $e | Should Not BeNullOrEmpty
            [string]$e.Data['kitReason'] | Should Be 'path.failed'
        }
        (Get-KitRegistrySubKey -Path 'HKCU:\Software\KakaoKitTest-x\Env\') | Should Be 'Software\KakaoKitTest-x\Env'
    }

    It '기본 설정의 등록 폴더는 이 키트 폴더이고 kakao.cmd 가 있어 등록할 수 있는 폴더로 판정된다(읽기 전용 확인, 레지스트리는 열지 않는다)' {
        $s = Get-KitPathSettings
        $s.Folder | Should Be ($kitRoot.TrimEnd('\'))
        (Test-KitPathFolder -Folder $s.Folder) | Should Be $true
        $s.Broadcast -is [scriptblock] | Should Be $true
        $s.EnvironmentKey | Should Be 'HKCU:\Environment'
        $s.RecordKey | Should Be 'HKCU:\Software\KakaoKit'
    }

    It '시험 전용 키가 지워졌는지 확인하는 장치는 남아 있는 키와 시험 전용이 아닌 이름을 실패로 알린다' {
        $tag = 'KakaoKitTest-' + [guid]::NewGuid().ToString('N')
        $handle = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("Software\$tag")
        $handle.Dispose()
        try {
            { Assert-FakeKeyGone $tag } | Should Throw
        }
        finally { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree("Software\$tag", $false) }
        { Assert-FakeKeyGone $tag } | Should Not Throw
        { Assert-FakeKeyGone 'Environment' } | Should Throw
    }

    It 'Test-KitPathFolder 는 ; % " 가 든 이름, 상대 경로, 네트워크 경로, kakao.cmd 없는 폴더를 거절한다' {
        Use-FakePathRegistry {
            param($s)
            (Test-KitPathFolder -Folder $s.Folder) | Should Be $true
            (Test-KitPathFolder -Folder ($s.Folder + ';x')) | Should Be $false
            (Test-KitPathFolder -Folder ($s.Folder + '%TEMP%')) | Should Be $false
            (Test-KitPathFolder -Folder ($s.Folder + '"')) | Should Be $false
            (Test-KitPathFolder -Folder 'kit') | Should Be $false
            (Test-KitPathFolder -Folder '\\server\share\kit') | Should Be $false
            (Test-KitPathFolder -Folder $null) | Should Be $false
            $empty = Join-Path $s.Folder 'empty'
            [void][System.IO.Directory]::CreateDirectory($empty)
            (Test-KitPathFolder -Folder $empty) | Should Be $false
        }
    }

    It 'Send-KitEnvironmentChange 와 알림 형식은 컴파일되어 있고 이 시험은 호출하지 않는다(실제 창에 알리지 않는다)' {
        ('KakaoKitEnvBroadcast' -as [type]) | Should Not BeNullOrEmpty
        ([KakaoKitEnvBroadcast].GetMethod('Notify').IsStatic) | Should Be $true
        (Get-Command Send-KitEnvironmentChange -CommandType Function) | Should Not BeNullOrEmpty
        $users = @(Get-ChildItem -LiteralPath $kitLibDir -Filter '*.ps1' | Where-Object { [System.IO.File]::ReadAllText($_.FullName) -match 'Send-KitEnvironmentChange' } | ForEach-Object Name | Sort-Object)
        ($users -join ',') | Should Be 'PathRegistry.ps1,Win32.ps1'
    }
}

Describe '전역 등록(PATH): 상태' {
    It '아무것도 없으면 notRegistered 이고 상태 값은 경로 없이 state 와 registered 둘뿐이다' {
        Use-FakePathRegistry {
            param($s)
            (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
            $data = Get-KitPathStatusData -Settings $s
            ($data.Keys -join ',') | Should Be 'state,registered'
            $data.registered | Should Be $false
            (ConvertTo-Json -InputObject $data -Compress) | Should Be '{"state":"notRegistered","registered":false}'
        }
    }

    It 'PATH 값이 문자열 종류가 아니면 읽지 못한 것으로 보고 path.failed 로 멈춘다' {
        Use-FakePathRegistry {
            param($s)
            $handle = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey((Get-KitRegistrySubKey -Path $s.EnvironmentKey))
            try { $handle.SetValue('Path', 7, [Microsoft.Win32.RegistryValueKind]::DWord) } finally { $handle.Dispose() }
            $e = Get-ThrownError { Get-KitPathState -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.failed'
            $e = Get-ThrownError { Add-KitPathEntry -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.failed'
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
        }
    }

    It '같은 폴더가 이미 PATH 에 있고 키트 기록이 없으면 unrecorded 로 보고 등록·해제 모두 건드리지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s ('C:\a;' + $s.Folder.ToLowerInvariant() + '\;C:\b')
            (Get-KitPathState -Settings $s).State | Should Be 'unrecorded'
            (Add-KitPathEntry -Settings $s) | Should Be 'already'
            (Remove-KitPathEntry -Settings $s) | Should Be 'none'
            (Get-FakePath $s).Value | Should Be ('C:\a;' + $s.Folder.ToLowerInvariant() + '\;C:\b')
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            $c.Count | Should Be 0
        }
    }

    It '키트가 더한 줄이 다른 폴더를 가리키면 stale 로 보고 등록하지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            $other = Join-Path $s.Folder 'moved'
            Set-FakePath $s ('C:\a;' + $other)
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value $other
            (Get-KitPathState -Settings $s).State | Should Be 'stale'
            (Add-KitPathEntry -Settings $s) | Should Be 'stale'
            (Get-FakePath $s).Value | Should Be ('C:\a;' + $other)
            $c.Count | Should Be 0
        }
    }
}

Describe '전역 등록(PATH): 등록과 해제' {
    It 'PATH 값이 없을 때 등록하면 폴더만 든 PATH 를 만들고 원래 값 없음을 기록하며 알림을 한 번 보낸다' {
        Use-FakePathRegistry {
            param($s, $c)
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            $p = Get-FakePath $s
            $p.Value | Should Be $s.Folder
            $p.Kind | Should Be 'ExpandString'
            (Get-FakeRecord $s 'PathEntry').Value | Should Be $s.Folder
            (Get-FakeRecord $s 'PathOriginalKind').Value | Should Be 'absent'
            (Get-FakeRecord $s 'PathOriginalValue').Value | Should Be ''
            (Get-FakeRecord $s 'KitVersion').Value | Should Be (Get-KitVersion)
            (Get-FakeRecord $s 'RegisteredAt').Value | Should Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
            $c.Count | Should Be 1
        }
    }

    It '등록은 기존 PATH 를 한 글자도 바꾸지 않고 뒤에 한 줄만 더하며 %변수% 와 값 종류(ExpandString)를 그대로 둔다' {
        Use-FakePathRegistry {
            param($s)
            $original = 'C:\Tools;%SystemRoot%\system32;%USERPROFILE%\bin'
            Set-FakePath $s $original 'ExpandString'
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            $p = Get-FakePath $s
            $p.Value | Should Be ($original + ';' + $s.Folder)
            $p.Kind | Should Be 'ExpandString'
            (Get-FakeRecord $s 'PathOriginalValue').Value | Should Be $original
            (Get-FakeRecord $s 'PathOriginalKind').Value | Should Be 'ExpandString'
        }
    }

    It '등록은 일반 문자열(String) 종류의 PATH 도 그 종류 그대로 둔다' {
        Use-FakePathRegistry {
            param($s)
            Set-FakePath $s 'C:\Tools' 'String'
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            $p = Get-FakePath $s
            $p.Kind | Should Be 'String'
            $p.Value | Should Be ('C:\Tools;' + $s.Folder)
        }
    }

    It '끝에 세미콜론이 있는 PATH 에 더해도 세미콜론이 겹치지 않는다' {
        Use-FakePathRegistry {
            param($s)
            Set-FakePath $s 'C:\Tools;'
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            (Get-FakePath $s).Value | Should Be ('C:\Tools;' + $s.Folder)
        }
    }

    It '이미 등록되어 있으면 두 번째 등록은 아무것도 바꾸지 않고 알림도 보내지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            $before = (Get-FakePath $s).Value
            (Add-KitPathEntry -Settings $s) | Should Be 'already'
            (Get-FakePath $s).Value | Should Be $before
            $c.Count | Should Be 1
        }
    }

    It '등록할 수 없는 폴더는 path.unsafe 로 멈추고 PATH 도 기록도 만들지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            $s.Folder = $s.Folder + ';x'
            $e = Get-ThrownError { Add-KitPathEntry -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.unsafe'
            (Get-FakePath $s).Exists | Should Be $false
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            $c.Count | Should Be 0
        }
    }

    It '합친 값이 32767 글자를 넘으면 path.tooLong 으로 멈추고 아무것도 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            $long = 'C:\' + ('x' * 32760)
            Set-FakePath $s $long 'String'
            $e = Get-ThrownError { Add-KitPathEntry -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.tooLong'
            (Get-FakePath $s).Value | Should Be $long
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            $c.Count | Should Be 0
        }
    }

    It '알림이 실패해도 등록은 그대로 성공한다' {
        Use-FakePathRegistry {
            param($s)
            $s.Broadcast = { throw 'broadcast failed' }
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
        }
    }

    It '해제는 키트가 더한 한 줄만 빼고 다른 항목·%변수%·종류를 그대로 두며 원래 값 보관은 남긴다' {
        Use-FakePathRegistry {
            param($s, $c)
            $original = 'C:\Tools;%SystemRoot%\system32'
            Set-FakePath $s $original 'ExpandString'
            [void](Add-KitPathEntry -Settings $s)
            Set-FakePath $s ((Get-FakePath $s).Value + ';C:\After') 'ExpandString'
            (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
            $p = Get-FakePath $s
            $p.Value | Should Be ($original + ';C:\After')
            $p.Kind | Should Be 'ExpandString'
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            (Get-FakeRecord $s 'PathOriginalValue').Value | Should Be $original
            (Get-FakeRecord $s 'PathRemovedAt').Value | Should Match '^\d{4}-\d{2}-\d{2} '
            (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
            $c.Count | Should Be 2
        }
    }

    It '등록 때 PATH 값이 없었고 해제하면 비게 되는 경우에는 PATH 값 자체를 지워 원래대로 돌린다' {
        Use-FakePathRegistry {
            param($s)
            [void](Add-KitPathEntry -Settings $s)
            (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
            (Get-FakePath $s).Exists | Should Be $false
        }
    }

    It '해제는 등록 때 적은 글자와 똑같은 한 줄 한 건만 빼고, 같은 폴더의 다른 표기(대소문자·끝 역슬래시·%변수%)와 나중에 사람이 넣은 줄·닮은 다른 폴더는 그대로 둔다' {
        Use-FakePathRegistry {
            param($s)
            $env:KAKAOKITTEST_PATHDIR = $s.Folder
            try {
                Set-FakePath $s 'C:\Tools'
                [void](Add-KitPathEntry -Settings $s)
                $similar = $s.Folder + '2'
                $upper = $s.Folder.ToUpperInvariant() + '\'
                Set-FakePath $s ('C:\Tools;' + $upper + ';%KAKAOKITTEST_PATHDIR%;' + $s.Folder + ';' + $similar) 'ExpandString'
                (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
                $p = Get-FakePath $s
                $p.Value | Should BeExactly ('C:\Tools;' + $upper + ';%KAKAOKITTEST_PATHDIR%;' + $similar)
                $p.Kind | Should Be 'ExpandString'
                (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
                (Get-FakeRecord $s 'PathRegistrationId').Exists | Should Be $false
            }
            finally { Remove-Item -LiteralPath 'Env:\KAKAOKITTEST_PATHDIR' -ErrorAction SilentlyContinue }
        }
    }

    It '등록 때 적은 글자와 똑같은 줄이 둘 이상이면 어느 것이 키트 것인지 알 수 없어 아무것도 바꾸지 않고 path.remove.changed 로 멈춘다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            $id = (Get-FakeRecord $s 'PathRegistrationId').Value
            Set-FakePath $s ('C:\Tools;' + $s.Folder + ';C:\Mine;' + $s.Folder)
            $before = (Get-FakePath $s).Value
            $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.remove.changed'
            (Get-FakePath $s).Value | Should BeExactly $before
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
            (Get-FakeRecord $s 'PathRegistrationId').Value | Should Be $id
            (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
            $c.Count | Should Be 1
        }
    }

    It '등록 때 적은 글자와 똑같은 줄은 없고 같은 폴더의 닮은 표기만 있으면 어느 것이 키트 것인지 알 수 없어 아무것도 바꾸지 않고 멈춘다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            Set-FakePath $s ('C:\Tools;' + $s.Folder.ToUpperInvariant() + '\')
            $before = (Get-FakePath $s).Value
            $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.remove.changed'
            (Get-FakePath $s).Value | Should BeExactly $before
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
            $c.Count | Should Be 1
        }
    }

    It '키트 기록이 손상됐으면(종류·형식·식별자·원래 값 이상) 믿지 않고 아무것도 바꾸지 않은 채 path.remove.changed 로 멈춘다' {
        Use-FakePathRegistry {
            param($s, $c)
            $breakers = @(
                { param($x) Set-FakeRawValue $x 'PathEntry' 5 'DWord' },
                { param($x) Set-FakeRawValue $x 'PathEntry' 'relative\dir' 'String' },
                { param($x) Set-FakeRawValue $x 'PathEntry' 'C:\a;C:\b' 'String' },
                { param($x) Set-FakeRawValue $x 'PathEntry' 'C:\%TEMP%\x' 'String' },
                { param($x) Set-FakeRawValue $x 'PathEntry' $x.Folder 'ExpandString' },
                { param($x) Remove-KitRegistryValue -Key $x.RecordKey -Name 'PathRegistrationId' },
                { param($x) Set-FakeRawValue $x 'PathRegistrationId' 'not-a-guid' 'String' },
                { param($x) Set-FakeRawValue $x 'PathRegistrationId' ([guid]::NewGuid().ToString('D').ToUpperInvariant()) 'String' },
                { param($x) Set-FakeRawValue $x 'PathOriginalKind' 'Binary' 'String' },
                { param($x) Remove-KitRegistryValue -Key $x.RecordKey -Name 'PathOriginalKind' },
                { param($x) Set-FakeRawValue $x 'PathOriginalValue' 7 'DWord' },
                { param($x) Remove-KitRegistryValue -Key $x.RecordKey -Name 'PathOriginalValue' }
            )
            $done = 0
            foreach ($break in $breakers) {
                foreach ($n in 'PathEntry', 'PathRegistrationId', 'PathOriginalKind', 'PathOriginalValue', 'RegisteredAt', 'KitVersion', 'PathRemovedAt') { Remove-KitRegistryValue -Key $s.RecordKey -Name $n }
                Set-FakePath $s 'C:\Tools'
                [void](Add-KitPathEntry -Settings $s)
                & $break $s
                $before = Get-FakePath $s
                $broadcasts = $c.Count
                $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
                [string]$e.Data['kitReason'] | Should Be 'path.remove.changed'
                (Get-FakePath $s).Value | Should BeExactly $before.Value
                (Get-FakePath $s).Kind | Should Be $before.Kind
                (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
                $c.Count | Should Be $broadcasts
                $done++
            }
            $done | Should Be 12
        }
    }

    It '기록은 확인용일 뿐이다: 식별자가 그대로여도 기록의 PathEntry 가 키트가 지금 계산한 폴더와 다르거나 원래 값 보관에 그 폴더가 이미 들어 있으면 그 줄을 지우지 않고 path.remove.changed 로 멈춘다' {
        Use-FakePathRegistry {
            param($s, $c)
            $breakers = @(
                { param($x) Write-KitRegistryValue -Key $x.RecordKey -Name 'PathEntry' -Value 'C:\Tools' },
                { param($x) Write-KitRegistryValue -Key $x.RecordKey -Name 'PathEntry' -Value ($x.Folder + '\sub') },
                { param($x) Write-KitRegistryValue -Key $x.RecordKey -Name 'PathEntry' -Value $x.Folder.ToUpperInvariant() },
                { param($x) Write-KitRegistryValue -Key $x.RecordKey -Name 'PathOriginalValue' -Value ('C:\Tools;' + $x.Folder) }
            )
            $done = 0
            foreach ($break in $breakers) {
                Set-FakePath $s 'C:\Tools'
                [void](Add-KitPathEntry -Settings $s)
                $id = (Get-FakeRecord $s 'PathRegistrationId').Value
                & $break $s
                $before = Get-FakePath $s
                $recordBefore = (Get-FakeRecord $s 'PathEntry').Value
                $broadcasts = $c.Count
                $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
                [string]$e.Data['kitReason'] | Should Be 'path.remove.changed'
                (Get-FakePath $s).Value | Should BeExactly $before.Value
                (Get-FakePath $s).Kind | Should Be $before.Kind
                (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $recordBefore
                (Get-FakeRecord $s 'PathRegistrationId').Value | Should Be $id
                (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
                $c.Count | Should Be $broadcasts
                Remove-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry'
                $done++
            }
            $done | Should Be 4
        }
    }

    It '원래 값 보관에 같은 폴더가 대소문자·끝 역슬래시·따옴표·%변수% 표기만 달라도 등록할 때와 같은 정규화로 같은 폴더로 보고 아무것도 바꾸지 않은 채 path.remove.changed 로 멈추며, 명령은 묻지 않고 종료 코드 3 이다' {
        Use-FakePathRegistry {
            param($s, $c)
            $varName = 'KKTEST_' + [guid]::NewGuid().ToString('N')
            [Environment]::SetEnvironmentVariable($varName, $s.Folder, 'Process')
            try {
                $variants = @(
                    ('C:\Tools;' + $s.Folder.ToUpperInvariant()),
                    ('C:\Tools;' + $s.Folder.ToLowerInvariant()),
                    ('C:\Tools;' + $s.Folder + '\'),
                    ('C:\Tools;"' + $s.Folder + '"'),
                    ('C:\Tools;%' + $varName + '%')
                )
                $done = 0
                foreach ($variant in $variants) {
                    foreach ($n in 'PathEntry', 'PathRegistrationId', 'PathOriginalKind', 'PathOriginalValue', 'RegisteredAt', 'KitVersion', 'PathRemovedAt') { Remove-KitRegistryValue -Key $s.RecordKey -Name $n }
                    Set-FakePath $s 'C:\Tools'
                    [void](Add-KitPathEntry -Settings $s)
                    Set-FakeRawValue $s 'PathOriginalValue' $variant 'String'
                    $before = Get-FakePath $s
                    $broadcasts = $c.Count
                    $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
                    [string]$e.Data['kitReason'] | Should Be 'path.remove.changed'
                    (Get-FakePath $s).Value | Should BeExactly $before.Value
                    (Get-FakePath $s).Kind | Should Be $before.Kind
                    (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
                    (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
                    $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
                    $r.Exit | Should Be 3
                    $r.Text | Should Be (Get-Msg -Key 'path.remove.changed')
                    $r.Prompts | Should Be 0
                    $c.Count | Should Be $broadcasts
                    $done++
                }
                $done | Should Be 5
                Set-FakeRawValue $s 'PathOriginalValue' ('C:\Tools;' + $s.Folder + '\sub') 'String'
                (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
            }
            finally { [Environment]::SetEnvironmentVariable($varName, $null, 'Process') }
        }
    }

    It 'PATH 에 사람이 넣은 C:\Tools 가 있고 기록의 PathEntry 가 C:\Tools 로 바뀌어도(식별자는 그대로) 키트는 그 줄을 지우지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools;C:\Mine'
            [void](Add-KitPathEntry -Settings $s)
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value 'C:\Tools'
            $before = (Get-FakePath $s).Value
            $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.remove.changed'
            (Get-FakePath $s).Value | Should BeExactly $before
            $before | Should BeExactly ('C:\Tools;C:\Mine;' + $s.Folder)
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 3
            $r.Text | Should Be (Get-Msg -Key 'path.remove.changed')
            $r.Prompts | Should Be 0
            (Get-FakePath $s).Value | Should BeExactly $before
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly 'C:\Tools'
        }
    }

    It '원래 PATH 가 없었다고 기록돼 있는데 보관한 원래 값이 비어 있지 않은 모순된 기록은 믿지 않고 아무것도 바꾸지 않은 채 path.remove.changed 로 멈추며, 명령은 묻지 않고 종료 코드 3 이다' {
        Use-FakePathRegistry {
            param($s, $c)
            $done = 0
            foreach ($leftover in 'C:\Leftover', ' ') {
                Remove-FakePathRaw $s
                foreach ($n in 'PathEntry', 'PathRegistrationId', 'PathOriginalKind', 'PathOriginalValue', 'RegisteredAt', 'KitVersion', 'PathRemovedAt') { Remove-KitRegistryValue -Key $s.RecordKey -Name $n }
                (Add-KitPathEntry -Settings $s) | Should Be 'added'
                (Get-FakeRecord $s 'PathOriginalKind').Value | Should BeExactly 'absent'
                Set-FakeRawValue $s 'PathOriginalValue' $leftover 'String'
                $before = Get-FakePath $s
                $broadcasts = $c.Count
                $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
                [string]$e.Data['kitReason'] | Should Be 'path.remove.changed'
                (Get-FakePath $s).Value | Should BeExactly $before.Value
                (Get-FakePath $s).Kind | Should Be $before.Kind
                (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
                (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
                $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
                $r.Exit | Should Be 3
                $r.Text | Should Be (Get-Msg -Key 'path.remove.changed')
                $r.Prompts | Should Be 0
                (Get-FakePath $s).Value | Should BeExactly $before.Value
                $c.Count | Should Be $broadcasts
                $done++
            }
            $done | Should Be 2
            Set-FakeRawValue $s 'PathOriginalValue' '' 'String'
            (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
            (Get-FakePath $s).Exists | Should Be $false
        }
    }

    It '기록 필드 조합: 더한 폴더(PathEntry)만 없으면 다른 필드가 남아 있어도 해제할 기록이 없는 것으로 보고 PATH 를 건드리지 않으며, RegisteredAt·KitVersion 은 참고용이라 없어도 해제를 막지 않고, 문자열이 아닌 값이 남아 있으면 쓰기 전에 path.failed 로 멈춘다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            $before = Get-FakePath $s
            $broadcasts = $c.Count
            Remove-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry'
            (Remove-KitPathEntry -Settings $s) | Should Be 'none'
            (Get-FakePath $s).Value | Should BeExactly $before.Value
            (Get-FakeRecord $s 'PathRegistrationId').Exists | Should Be $true
            (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
            $c.Count | Should Be $broadcasts

            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value $s.Folder
            Remove-KitRegistryValue -Key $s.RecordKey -Name 'RegisteredAt'
            Remove-KitRegistryValue -Key $s.RecordKey -Name 'KitVersion'
            Set-FakeRawValue $s 'PathRemovedAt' 5 'DWord'
            $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.failed'
            (Get-FakePath $s).Value | Should BeExactly $before.Value
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
            $c.Count | Should Be $broadcasts
            Remove-KitRegistryValue -Key $s.RecordKey -Name 'PathRemovedAt'
            (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
            (Get-FakePath $s).Value | Should BeExactly 'C:\Tools'
            $c.Count | Should Be ($broadcasts + 1)

            Set-FakeRawValue $s 'KitVersion' 5 'DWord'
            Set-FakePath $s 'C:\Tools'
            $e = Get-ThrownError { Add-KitPathEntry -Settings $s }
            [string]$e.Data['kitReason'] | Should Be 'path.failed'
            (Get-FakePath $s).Value | Should BeExactly 'C:\Tools'
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            (Get-FakeRecord $s 'PathRegistrationId').Exists | Should Be $false
            $c.Count | Should Be ($broadcasts + 1)
        }
    }

    It '등록할 때마다 새 등록 식별자(GUID)를 적고, 해제하면 식별자와 더한 폴더 기록을 지운다' {
        Use-FakePathRegistry {
            param($s)
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            $first = (Get-FakeRecord $s 'PathRegistrationId').Value
            $first | Should MatchExactly '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
            (Get-FakeRecord $s 'PathRegistrationId').Exists | Should Be $false
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            $second = (Get-FakeRecord $s 'PathRegistrationId').Value
            $second | Should MatchExactly '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            $second | Should Not Be $first
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
        }
    }

    It '잠금을 다른 쪽이 쥐고 있으면 등록도 해제도 기다린 뒤 아무것도 바꾸지 않고 path.failed 로 멈추고, 놓은 뒤에는 다시 된다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            $before = (Get-FakePath $s).Value
            $gate = New-Object System.Threading.ManualResetEventSlim($false)
            $holder = [powershell]::Create()
            [void]$holder.AddScript({
                    param($lockName, $gate)
                    $m = [System.Threading.Mutex]::new($false, $lockName)
                    [void]$m.WaitOne()
                    $gate.Set()
                    Start-Sleep -Milliseconds 2500
                    $m.ReleaseMutex()
                    $m.Dispose()
                }).AddArgument($s.LockName).AddArgument($gate)
            $async = $holder.BeginInvoke()
            try {
                $gate.Wait(5000) | Should Be $true
                $s.LockWaitMs = 150
                $e = Get-ThrownError { Add-KitPathEntry -Settings $s }
                [string]$e.Data['kitReason'] | Should Be 'path.failed'
                $e = Get-ThrownError { Remove-KitPathEntry -Settings $s }
                [string]$e.Data['kitReason'] | Should Be 'path.failed'
                (Get-FakePath $s).Value | Should BeExactly $before
                (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            }
            finally {
                [void]$holder.EndInvoke($async)
                $holder.Dispose()
                $gate.Dispose()
            }
            $s.LockWaitMs = 5000
            (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
        }
    }

    It '등록 중 기록 쓰기나 PATH 쓰기가 실패하면 적어 둔 기록을 이전 모습으로 되돌리고 PATH 는 그대로 두며 알림도 보내지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools' 'ExpandString'
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathOriginalValue' -Value 'C:\old'
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathOriginalKind' -Value 'String'
            foreach ($fault in 'Write:Path@1', 'Write:KitVersion@1', 'Write:PathEntry@1', 'Write:PathOriginalValue@1') {
                $e = Invoke-WithRegistryFaults @($fault) { Get-ThrownError { Add-KitPathEntry -Settings $s } }
                [string]$e.Data['kitReason'] | Should Be 'path.failed'
                (Get-FakePath $s).Value | Should BeExactly 'C:\Tools'
                (Get-FakePath $s).Kind | Should Be 'ExpandString'
                (Get-FakeRecord $s 'PathOriginalValue').Value | Should BeExactly 'C:\old'
                (Get-FakeRecord $s 'PathOriginalKind').Value | Should BeExactly 'String'
                foreach ($n in 'PathEntry', 'PathRegistrationId', 'RegisteredAt', 'KitVersion') { (Get-FakeRecord $s $n).Exists | Should Be $false }
                (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
            }
            $c.Count | Should Be 0
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
        }
    }

    It '등록 중 실패하고 기록을 되돌리는 일까지 실패하면 path.partial 로 알리고, PATH 는 그대로이며 기록이 남아도 상태는 등록 안 됨이라 다시 등록할 수 있다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            $e = Invoke-WithRegistryFaults @('Write:Path@1', 'Remove:PathEntry') { Get-ThrownError { Add-KitPathEntry -Settings $s } }
            [string]$e.Data['kitReason'] | Should Be 'path.partial'
            (Get-FakePath $s).Value | Should BeExactly 'C:\Tools'
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
            $c.Count | Should Be 0
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
        }
    }

    It '등록 중 PATH 쓰기가 반영된 뒤 오류가 나면 PATH 를 처음 값·종류로 되돌리고 기록도 되돌리며 path.failed 로 멈춘다(PATH 에 키트 줄이 남지 않는다)' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools;%SystemRoot%\system32' 'ExpandString'
            $e = Invoke-WithRegistryFaults @('WriteThen:Path@1') { Get-ThrownError { Add-KitPathEntry -Settings $s } }
            [string]$e.Data['kitReason'] | Should Be 'path.failed'
            (Get-FakePath $s).Value | Should BeExactly 'C:\Tools;%SystemRoot%\system32'
            (Get-FakePath $s).Kind | Should Be 'ExpandString'
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            (Get-FakeRecord $s 'PathRegistrationId').Exists | Should Be $false
            (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
            $c.Count | Should Be 0
            Remove-KitRegistryValue -Key $s.EnvironmentKey -Name 'Path'
            $e = Invoke-WithRegistryFaults @('WriteThen:Path@1') { Get-ThrownError { Add-KitPathEntry -Settings $s } }
            [string]$e.Data['kitReason'] | Should Be 'path.failed'
            (Get-FakePath $s).Exists | Should Be $false
        }
    }

    It '등록 중 실패했을 때 그 사이에 다른 프로그램이 PATH 의 값이나 종류를 바꿨다면 PATH 를 건드리지 않고 path.partial 로 멈추며 기록은 그대로 둔다' {
        Use-FakePathRegistry {
            param($s, $c)
            $others = @(
                @{ Value = 'C:\Other;C:\Tools'; Kind = 'ExpandString' },
                @{ Value = 'C:\Tools;' + 'X'; Kind = 'String' }
            )
            foreach ($other in $others) {
                foreach ($n in 'PathEntry', 'PathRegistrationId', 'PathOriginalKind', 'PathOriginalValue', 'RegisteredAt', 'KitVersion') { Remove-KitRegistryValue -Key $s.RecordKey -Name $n }
                Set-FakePath $s 'C:\Tools' 'ExpandString'
                $script:otherChange = $other
                $e = Invoke-WithRegistryFaults @('WriteThen:Path@1') { Get-ThrownError { Add-KitPathEntry -Settings $s } } -Hook { Set-FakePathRaw $s $script:otherChange.Value $script:otherChange.Kind }
                [string]$e.Data['kitReason'] | Should Be 'path.partial'
                (Get-FakePath $s).Value | Should BeExactly $other.Value
                (Get-FakePath $s).Kind | Should Be $other.Kind
                (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
                $c.Count | Should Be 0
            }
            $e = Invoke-WithRegistryFaults @('Write:Path@1') { Get-ThrownError { Add-KitPathEntry -Settings $s } } -Hook { Set-FakePathRaw $s 'C:\Changed' 'ExpandString' }
            [string]$e.Data['kitReason'] | Should Be 'path.partial'
            (Get-FakePath $s).Value | Should BeExactly 'C:\Changed'
        }
    }

    It '해제 중 PATH 쓰기가 반영된 뒤 오류가 나면 PATH 를 처음 값·종류로 되돌리고 기록도 되돌리며 path.failed 로 멈춘다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools;%SystemRoot%\system32' 'ExpandString'
            [void](Add-KitPathEntry -Settings $s)
            Set-FakePath $s ((Get-FakePath $s).Value + ';C:\After') 'ExpandString'
            $before = Get-FakePath $s
            $broadcasts = $c.Count
            $e = Invoke-WithRegistryFaults @('WriteThen:Path@1') { Get-ThrownError { Remove-KitPathEntry -Settings $s } }
            [string]$e.Data['kitReason'] | Should Be 'path.failed'
            (Get-FakePath $s).Value | Should BeExactly $before.Value
            (Get-FakePath $s).Kind | Should Be 'ExpandString'
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
            (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
            $c.Count | Should Be $broadcasts
            (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
        }
    }

    It '해제 중 실패했을 때 그 사이에 다른 프로그램이 PATH 의 값이나 종류를 바꿨다면 PATH 를 건드리지 않고 path.partial 로 멈추고 기록은 처음 모습으로 두어 다시 해제할 수 있다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            $id = (Get-FakeRecord $s 'PathRegistrationId').Value
            $broadcasts = $c.Count
            $others = @(
                @{ Value = 'C:\Tools;C:\Theirs'; Kind = 'ExpandString' },
                @{ Value = 'C:\Tools'; Kind = 'String' }
            )
            foreach ($other in $others) {
                $script:otherChange = $other
                $e = Invoke-WithRegistryFaults @('Remove:PathEntry@1') { Get-ThrownError { Remove-KitPathEntry -Settings $s } } -Hook { Set-FakePathRaw $s $script:otherChange.Value $script:otherChange.Kind }
                [string]$e.Data['kitReason'] | Should Be 'path.partial'
                (Get-FakePath $s).Value | Should BeExactly $other.Value
                (Get-FakePath $s).Kind | Should Be $other.Kind
                (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
                (Get-FakeRecord $s 'PathRegistrationId').Value | Should BeExactly $id
                (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
                $c.Count | Should Be $broadcasts
                Set-FakePath $s ('C:\Tools;' + $s.Folder) 'ExpandString'
            }
        }
    }

    It '등록 중 기록을 쓰는 사이(PATH 를 쓰기 직전)에 다른 프로그램이 PATH 의 값·종류·대소문자를 바꾸거나 지우거나 새로 만들면 PATH 는 건드리지 않고 기록만 처음 모습으로 되돌린 뒤 path.add.changed 로 멈추며 알림도 보내지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            $cases = @(
                @{ Start = 'C:\Tools'; StartKind = 'ExpandString'; Value = 'C:\Tools;C:\Theirs'; Kind = 'ExpandString' },
                @{ Start = 'C:\Tools'; StartKind = 'ExpandString'; Value = 'C:\Tools'; Kind = 'String' },
                @{ Start = 'C:\Tools'; StartKind = 'ExpandString'; Value = 'C:\TOOLS'; Kind = 'ExpandString' },
                @{ Start = 'C:\Tools'; StartKind = 'ExpandString'; Value = $null; Kind = '' },
                @{ Start = $null; StartKind = ''; Value = 'C:\New'; Kind = 'ExpandString' }
            )
            $done = 0
            foreach ($case in $cases) {
                Write-KitRegistryValue -Key $s.RecordKey -Name 'PathOriginalValue' -Value 'C:\old'
                Write-KitRegistryValue -Key $s.RecordKey -Name 'PathOriginalKind' -Value 'String'
                foreach ($n in 'PathEntry', 'PathRegistrationId', 'RegisteredAt', 'KitVersion') { Remove-KitRegistryValue -Key $s.RecordKey -Name $n }
                if ($null -eq $case.Start) { Remove-FakePathRaw $s } else { Set-FakePath $s $case.Start $case.StartKind }
                $script:otherChange = $case
                $e = Invoke-WithRegistryFaults @('After:PathEntry@1') { Get-ThrownError { Add-KitPathEntry -Settings $s } } -Hook {
                    if ($null -eq $script:otherChange.Value) { Remove-FakePathRaw $s } else { Set-FakePathRaw $s $script:otherChange.Value $script:otherChange.Kind }
                }
                [string]$e.Data['kitReason'] | Should Be 'path.add.changed'
                $now = Get-FakePath $s
                $now.Exists | Should Be ($null -ne $case.Value)
                if ($null -ne $case.Value) {
                    $now.Value | Should BeExactly $case.Value
                    $now.Kind | Should BeExactly $case.Kind
                    $now.Value.Contains($s.Folder) | Should Be $false
                }
                (Get-FakeRecord $s 'PathOriginalValue').Value | Should BeExactly 'C:\old'
                (Get-FakeRecord $s 'PathOriginalKind').Value | Should BeExactly 'String'
                foreach ($n in 'PathEntry', 'PathRegistrationId', 'RegisteredAt', 'KitVersion') { (Get-FakeRecord $s $n).Exists | Should Be $false }
                $c.Count | Should Be 0
                $done++
            }
            $done | Should Be 5
            Set-FakePath $s 'C:\Tools'
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
        }
    }

    It '등록 중 PATH 가 그 사이에 바뀌어 멈추는데 기록을 되돌리는 일까지 실패하면 path.partial 이고 PATH 는 다른 프로그램이 바꾼 그대로이며 알림은 없다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            $e = Invoke-WithRegistryFaults @('After:PathEntry@1', 'Remove:PathEntry') { Get-ThrownError { Add-KitPathEntry -Settings $s } } -Hook { Set-FakePathRaw $s 'C:\Other' 'ExpandString' }
            [string]$e.Data['kitReason'] | Should Be 'path.partial'
            (Get-FakePath $s).Value | Should BeExactly 'C:\Other'
            (Get-FakePath $s).Kind | Should Be 'ExpandString'
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
            $c.Count | Should Be 0
        }
    }

    It '처음 등록이 실패해 깨끗하게 되돌려도 레지스트리 키는 지우지 않아 빈 키가 남을 수 있고, 값만 처음 모습으로 돌아오며 이전부터 있던 키와 사람이 만든 값은 그대로다' {
        # 기대값: 키트가 쓰다 만 기록 키는 값이 비어도 남고, PATH 키는 쓰기 시도까지 갔을 때만 만들어져 남는다.
        $cases = @(
            @{ Fault = 'Write:KitVersion@1'; Hook = $null; Record = $true; Env = $false },
            @{ Fault = 'Write:PathEntry@1'; Hook = $null; Record = $true; Env = $false },
            @{ Fault = 'Write:Path@1'; Hook = $null; Record = $true; Env = $false },
            @{ Fault = 'WriteThen:Path@1'; Hook = $null; Record = $true; Env = $true },
            @{ Fault = 'After:PathEntry@1'; Hook = 'create-path'; Record = $true; Env = $true; TheirPath = $true },
            @{ Fault = 'Write:Path@1'; Hook = $null; PreRecord = $true; Record = $true; Env = $false },
            @{ Fault = 'Write:Path@1'; Hook = $null; PreEnv = $true; Record = $true; Env = $true },
            @{ Fault = 'Write:Path@1'; Hook = $null; PreEmptyRecord = $true; Record = $true; Env = $false },
            @{ Fault = 'Write:Path@1'; Hook = $null; PreEmptyEnv = $true; Record = $true; Env = $true }
        )
        $done = 0
        foreach ($case in $cases) {
            $script:keyCase = $case
            Use-FakePathRegistry {
                param($s, $c)
                $x = $script:keyCase
                if ($x.PreRecord) { Write-KitRegistryValue -Key $s.RecordKey -Name 'Other' -Value 'keep' }
                if ($x.PreEnv) { Set-FakePath $s 'C:\Tools' }
                # 이전부터 있던 빈 키(값을 쓰고 지워 키만 남긴다)도 그대로여야 한다.
                if ($x.PreEmptyRecord) { Write-KitRegistryValue -Key $s.RecordKey -Name 'Tmp' -Value 'x'; Remove-KitRegistryValue -Key $s.RecordKey -Name 'Tmp' }
                if ($x.PreEmptyEnv) { Write-KitRegistryValue -Key $s.EnvironmentKey -Name 'Tmp' -Value 'x'; Remove-KitRegistryValue -Key $s.EnvironmentKey -Name 'Tmp' }
                $e = if ($x.Hook -eq 'create-path') { Invoke-WithRegistryFaults @($x.Fault) { Get-ThrownError { Add-KitPathEntry -Settings $s } } -Hook { Set-FakePathRaw $s 'C:\Theirs' 'ExpandString' } }
                     else { Invoke-WithRegistryFaults @($x.Fault) { Get-ThrownError { Add-KitPathEntry -Settings $s } } }
                [string]$e.Data['kitReason'] | Should Be $(if ($x.Hook -eq 'create-path') { 'path.add.changed' } else { 'path.failed' })
                # 시험 키를 통째로 지우기 전에 남은 키를 확인한다. 키트는 키를 지우지 않으므로 기록 키(와 위쪽 키)는 항상 남는다.
                Test-FakeKeyPresent $s 'Record' | Should Be $x.Record
                Test-FakeKeyPresent $s 'Env' | Should Be $x.Env
                Test-FakeKeyPresent $s 'Parent' | Should Be $true
                # 값은 처음 모습: 키트 기록 값은 모두 없고(사람이 넣은 값 'Other' 는 그대로), PATH 는 처음 상태다.
                foreach ($n in 'PathOriginalValue', 'PathOriginalKind', 'RegisteredAt', 'KitVersion', 'PathRegistrationId', 'PathEntry') { (Get-FakeRecord $s $n).Exists | Should Be $false }
                if ($x.PreRecord) { (Get-FakeRecord $s 'Other').Value | Should BeExactly 'keep' }
                if ($x.PreEnv) { (Get-FakePath $s).Value | Should BeExactly 'C:\Tools' }
                elseif ($x.TheirPath) { (Get-FakePath $s).Value | Should BeExactly 'C:\Theirs' }
                else { (Get-FakePath $s).Exists | Should Be $false }
                $c.Count | Should Be 0
                (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
            }
            $done++
        }
        $done | Should Be 9
    }

    It '등록 실패 뒤 기록을 되돌리지 못하면 path.partial 이고 기록이 남으며 키는 그대로이고, 성공한 등록도 키를 그대로 둔다' {
        Use-FakePathRegistry {
            param($s, $c)
            $e = Invoke-WithRegistryFaults @('Write:Path@1', 'Remove:PathEntry') { Get-ThrownError { Add-KitPathEntry -Settings $s } }
            [string]$e.Data['kitReason'] | Should Be 'path.partial'
            Test-FakeKeyPresent $s 'Record' | Should Be $true
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            Test-FakeKeyPresent $s 'Record' | Should Be $true
            Test-FakeKeyPresent $s 'Env' | Should Be $true
        }
    }

    It 'PATH 를 쓴 뒤 실패하고 기록을 되돌리지 못해 path.partial 이 되어도 재등록 전에 빈 Env 키가 그대로 남고, 다시 등록할 수 있다' {
        Use-FakePathRegistry {
            param($s, $c)
            $e = Invoke-WithRegistryFaults @('WriteThen:Path@1', 'Remove:PathEntry') { Get-ThrownError { Add-KitPathEntry -Settings $s } }
            [string]$e.Data['kitReason'] | Should Be 'path.partial'
            # 재등록 전에 확인: PATH 값은 지워졌지만 키트가 Env 키 자체를 지우지 않아 빈 Env 키가 그대로 남는다.
            Test-FakeKeyPresent $s 'Env' | Should Be $true
            (Get-FakePath $s).Exists | Should Be $false
            $envHandle = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey((Get-KitRegistrySubKey -Path $s.EnvironmentKey))
            try {
                $envHandle | Should Not Be $null
                @($envHandle.GetValueNames()).Count | Should Be 0
                @($envHandle.GetSubKeyNames()).Count | Should Be 0
            }
            finally { if ($null -ne $envHandle) { $envHandle.Dispose() } }
            Test-FakeKeyPresent $s 'Record' | Should Be $true
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
            (Add-KitPathEntry -Settings $s) | Should Be 'added'
            Test-FakeKeyPresent $s 'Record' | Should Be $true
            Test-FakeKeyPresent $s 'Env' | Should Be $true
            (Get-FakePath $s).Value | Should BeExactly $s.Folder
        }
    }

    It '해제 중 PATH 를 읽은 뒤 쓰기 직전에 다른 프로그램이 PATH 를 바꾸거나 지우거나 키트 기록의 식별자·더한 폴더를 바꾸면 아무것도 쓰지 않고 path.remove.changed 로 멈춘다(알림 없음)' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools;%SystemRoot%\system32' 'ExpandString'
            [void](Add-KitPathEntry -Settings $s)
            $original = Get-FakePath $s
            $id = (Get-FakeRecord $s 'PathRegistrationId').Value
            $broadcasts = $c.Count
            $cases = @(
                @{ What = 'path'; Value = ($original.Value + ';C:\Theirs'); Kind = 'ExpandString' },
                @{ What = 'path'; Value = $original.Value; Kind = 'String' },
                @{ What = 'path'; Value = $original.Value.ToUpperInvariant(); Kind = 'ExpandString' },
                @{ What = 'path'; Value = $null; Kind = '' },
                @{ What = 'id'; Value = [guid]::NewGuid().ToString('D'); Kind = 'String' },
                @{ What = 'entry'; Value = 'C:\Tools'; Kind = 'String' },
                @{ What = 'gone'; Value = $null; Kind = '' }
            )
            $done = 0
            foreach ($case in $cases) {
                Set-FakePathRaw $s $original.Value 'ExpandString'
                Set-FakeRawValue $s 'PathRegistrationId' $id 'String'
                Set-FakeRawValue $s 'PathEntry' $s.Folder 'String'
                $script:otherChange = $case
                $e = Invoke-WithRegistryFaults @('AfterRead:Path@1') { Get-ThrownError { Remove-KitPathEntry -Settings $s } } -Hook {
                    $x = $script:otherChange
                    if ($x.What -eq 'path') { if ($null -eq $x.Value) { Remove-FakePathRaw $s } else { Set-FakePathRaw $s $x.Value $x.Kind } }
                    elseif ($x.What -eq 'id') { Set-FakeRawValue $s 'PathRegistrationId' $x.Value 'String' }
                    elseif ($x.What -eq 'entry') { Set-FakeRawValue $s 'PathEntry' $x.Value 'String' }
                    else { $h = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey((Get-KitRegistrySubKey -Path $s.RecordKey), $true); try { $h.DeleteValue('PathEntry', $false) } finally { $h.Dispose() } }
                }
                [string]$e.Data['kitReason'] | Should Be 'path.remove.changed'
                $now = Get-FakePath $s
                if ($case.What -eq 'path') {
                    $now.Exists | Should Be ($null -ne $case.Value)
                    if ($null -ne $case.Value) { $now.Value | Should BeExactly $case.Value; $now.Kind | Should BeExactly $case.Kind }
                }
                else {
                    $now.Value | Should BeExactly $original.Value
                    $now.Kind | Should BeExactly 'ExpandString'
                }
                (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
                if ($case.What -eq 'id') { (Get-FakeRecord $s 'PathRegistrationId').Value | Should BeExactly $case.Value } else { (Get-FakeRecord $s 'PathRegistrationId').Value | Should BeExactly $id }
                if ($case.What -eq 'entry') { (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly 'C:\Tools' }
                elseif ($case.What -eq 'gone') { (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false }
                else { (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder }
                $c.Count | Should Be $broadcasts
                $done++
            }
            $done | Should Be 7
        }
    }

    It '해제 중 PATH 쓰기·기록 쓰기·기록 지우기가 실패하면 PATH(값·종류)와 기록을 처음 모습으로 되돌리고 알림도 보내지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools;%SystemRoot%\system32' 'ExpandString'
            [void](Add-KitPathEntry -Settings $s)
            Set-FakePath $s ((Get-FakePath $s).Value + ';C:\After') 'ExpandString'
            $before = Get-FakePath $s
            $id = (Get-FakeRecord $s 'PathRegistrationId').Value
            $broadcasts = $c.Count
            foreach ($fault in 'Write:Path@1', 'Write:PathRemovedAt@1', 'Remove:PathRegistrationId@1', 'Remove:PathEntry@1') {
                $e = Invoke-WithRegistryFaults @($fault) { Get-ThrownError { Remove-KitPathEntry -Settings $s } }
                [string]$e.Data['kitReason'] | Should Be 'path.failed'
                (Get-FakePath $s).Value | Should BeExactly $before.Value
                (Get-FakePath $s).Kind | Should Be 'ExpandString'
                (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
                (Get-FakeRecord $s 'PathRegistrationId').Value | Should BeExactly $id
                (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
                $c.Count | Should Be $broadcasts
            }
            (Remove-KitPathEntry -Settings $s) | Should Be 'removed'
        }
    }

    It '기록이 없으면 해제는 PATH 를 건드리지 않고 none 을 돌려주며 알림도 보내지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s ('C:\Tools;' + $s.Folder)
            (Remove-KitPathEntry -Settings $s) | Should Be 'none'
            (Get-FakePath $s).Value | Should Be ('C:\Tools;' + $s.Folder)
            $c.Count | Should Be 0
        }
    }

    It '해제할 때 사람이 그 사이에 줄을 지웠다면 PATH 는 그대로 두고 기록만 정리한다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            Set-FakePath $s 'C:\Tools;C:\Other'
            (Remove-KitPathEntry -Settings $s) | Should Be 'none'
            (Get-FakePath $s).Value | Should Be 'C:\Tools;C:\Other'
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            $c.Count | Should Be 1
        }
    }
}

Describe '전역 등록(PATH): kakao path 명령 (사람만, 확인 낱말)' {
    It 'status 는 상태 문구를 보이고 종료 코드 0 이며 어떤 입력도 묻지 않고 아무것도 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $r = Invoke-TestPathCommand @('status') $s
            $r.Exit | Should Be 0
            $r.Text | Should Be (Get-Msg -Key 'path.state.notRegistered')
            $r.Prompts | Should Be 0
            [void](Add-KitPathEntry -Settings $s)
            $r = Invoke-TestPathCommand @('status') $s
            $r.Text | Should Be (Get-Msg -Key 'path.state.registered')
            $r.Text.Contains($s.Folder) | Should Be $false
        }
    }

    It '인자가 없거나 모르는 하위 명령이거나 status 뒤에 글자가 더 있으면 사용법 오류(1)이고 아무것도 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            foreach ($argv in @(), @('list'), @('status', 'x'), @('STATUS'), @('add', '--human', 'x'), @('add', '--HUMAN'), @('remove', 'x', 'y')) {
                $r = Invoke-TestPathCommand $argv $s
                $r.Exit | Should Be 1
                $r.Text | Should Match '사용법'
                $r.Prompts | Should Be 0
            }
            (Get-FakePath $s).Exists | Should Be $false
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
        }
    }

    It '--human 없이 add·remove 는 사람만 할 수 있다는 안내와 종료 코드 7 이고 입력을 묻지도 바꾸지도 않는다' {
        Use-FakePathRegistry {
            param($s)
            foreach ($sub in 'add', 'remove') {
                $r = Invoke-TestPathCommand @($sub) $s -Answers @('등록', '해제')
                $r.Exit | Should Be 7
                $r.Text | Should Be (Get-Msg -Key 'error.humanOnly')
                $r.Prompts | Should Be 0
            }
            (Get-FakePath $s).Exists | Should Be $false
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
        }
    }

    It '입력이나 출력이 다른 곳으로 연결된 자동 실행이면 --human 이어도 거절(7)하고 입력을 묻지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록') -Console $false
            $r.Exit | Should Be 7
            $r.Text | Should Be (Get-Msg -Key 'error.humanNeedsConsole')
            $r.Prompts | Should Be 0
            (Get-FakePath $s).Exists | Should Be $false
        }
    }

    It 'add --human 에 등록 이라고 직접 입력하면 등록하고 0, 완료 문구에 경로가 없다' {
        Use-FakePathRegistry {
            param($s)
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            $r.Text | Should Be (Get-Msg -Key 'path.add.done')
            $r.Prompts | Should Be 1
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
            $r.Text.Contains($s.Folder) | Should Be $false
        }
    }

    It '등록 확인에서 다른 낱말·빈 입력·EOF·눈에 보이지 않는 글자가 낀 낱말은 모두 취소(1)이고 아무것도 쓰지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $wrong = @('y', 'Y', '네', '예', '등 록', '등록 해제', '', ' ', '해제') + @(Get-HiddenCharAnswers '등록')
            foreach ($answer in $wrong) {
                $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @($answer)
                $r.Exit | Should Be 1
                $r.Text | Should Be (Get-Msg -Key 'path.add.cancelled')
            }
            $r = Invoke-TestPathCommand @('add', '--human') $s
            $r.Exit | Should Be 1
            (Get-FakePath $s).Exists | Should Be $false
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            (Get-FakeRecord $s 'PathOriginalValue').Exists | Should Be $false
        }
    }

    It '등록은 정확히 등록 이라는 낱말로만 PATH·기록을 바꾸고, 다른 일의 낱말·대소문자·공백 변형·빈 입력·EOF 는 PATH 와 기록을 그대로 둔다' {
        Use-FakePathRegistry {
            param($s)
            $before = (Get-FakePath $s).Value
            foreach ($answer in @('해제', '동의합니다', '제거', '변경', ' 등록', '등록 ', '등록 등록', '', $null)) {
                $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @($answer)
                $r.Exit | Should Be 1
                (Get-FakePath $s).Value | Should Be $before
                (Get-FakePath $s).Exists | Should Be $false
                (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
                (Get-FakeRecord $s 'PathOriginalValue').Exists | Should Be $false
            }
            $r = Invoke-TestPathCommand @('add', '--human') $s
            $r.Exit | Should Be 1
            (Get-FakePath $s).Exists | Should Be $false
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
        }
    }

    It '해제는 정확히 해제 라는 낱말로만 PATH·기록을 바꾸고, 등록·동의 낱말과 변형 입력은 등록 상태를 그대로 둔다' {
        Use-FakePathRegistry {
            param($s)
            [void](Add-KitPathEntry -Settings $s)
            $before = (Get-FakePath $s).Value
            $recBefore = (Get-FakeRecord $s 'PathEntry').Value
            foreach ($answer in @('등록', '동의합니다', '제거', ' 해제', '해제 ', '해제 해제', '', $null)) {
                $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @($answer)
                $r.Exit | Should Be 1
                (Get-FakePath $s).Value | Should Be $before
                (Get-FakeRecord $s 'PathEntry').Value | Should Be $recBefore
                (Get-KitPathState -Settings $s).State | Should Be 'registered'
            }
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 0
            (Get-KitPathState -Settings $s).State | Should Be 'notRegistered'
        }
    }

    It '등록·해제 취소 화면은 그 일의 이유와 그 일의 다음 명령만 담고 다른 일의 명령을 섞지 않으며 전체 상태를 단정하지 않는다' {
        Use-FakePathRegistry {
            param($s)
            . (Join-Path $kitLibDir 'ErrorCodes.ps1')
            $add = (Invoke-TestPathCommand @('add', '--human') $s -Answers @('해제')).Text
            $add | Should Match '등록하지 않았습니다'
            $add | Should Match ([regex]::Escape('kakao path add --human'))
            $add | Should Match ([regex]::Escape('1_처음한번_등록.bat'))
            $add | Should Not Match 'path remove'
            $add | Should Not Match '되돌리기'
            $add | Should Not Match 'consent'
            [void](Add-KitPathEntry -Settings $s)
            $rem = (Invoke-TestPathCommand @('remove', '--human') $s -Answers @('등록')).Text
            $rem | Should Match '해제하지 않았습니다'
            $rem | Should Match ([regex]::Escape('kakao path remove --human'))
            $rem | Should Match ([regex]::Escape('3_등록취소.bat'))
            $rem | Should Not Match 'path add'
            $rem | Should Not Match '설치'
            $rem | Should Not Match 'consent'
        }
        foreach ($k in 'path.add.cancelled', 'path.remove.cancelled', 'path.add.confirm', 'path.remove.confirm', 'consent.declined', 'consent.prompt', 'input.help', 'batch.terminateNote') {
            (Get-Msg -Key $k) | Should Not Match '아무것도 바뀌지 않'
            (Get-Msg -Key $k) | Should Not Match '아무것도 바꾸지 않'
        }
        $note = Get-Msg -Key 'batch.terminateNote'
        $note | Should Match 'Terminate batch job'
        $note | Should Match '현재 단계와 결과를 확인'
    }

    It '등록·해제 확인 질문은 입력 방법·사람 확인 이유·Terminate 안내를 그 일의 낱말과 함께 한 번에 보여 준다 (실제 cmd 질문·키보드·IME 는 이 시험이 확인하지 못한다)' {
        Use-FakePathRegistry {
            param($s)
            function Test-KitPathConsole { return $true }
            $script:seenPrompt = @()
            function Read-Host { param([string]$Prompt) $script:seenPrompt += $Prompt; return '' }
            [void](@(Invoke-PathCommand -Argv @('add', '--human') -Settings $s 6>&1))
            $addPrompt = $script:seenPrompt[0]
            $addPrompt | Should Match '입력 방법'
            $addPrompt | Should Match '붙여넣기'
            $addPrompt | Should Match 'Terminate batch job'
            $addPrompt | Should Match '내 계정의 PATH 를 바꾸기'
            $addPrompt | Should Match '등록 이라고 입력'
            $addPrompt | Should Not Match '해제 라고'
            [void](Add-KitPathEntry -Settings $s)
            $script:seenPrompt = @()
            [void](@(Invoke-PathCommand -Argv @('remove', '--human') -Settings $s 6>&1))
            $remPrompt = $script:seenPrompt[0]
            $remPrompt | Should Match '입력 방법'
            $remPrompt | Should Match 'Terminate batch job'
            $remPrompt | Should Match 'PATH 한 줄을 빼기'
            $remPrompt | Should Match '해제 라고 입력'
            $remPrompt | Should Not Match '등록 이라고'
        }
    }

    It '이미 등록되어 있으면 add --human 은 묻지 않고 바꾼 것이 없다고 알리며 0, 다른 폴더로 등록되어 있으면 풀라고 안내하고 1' {
        Use-FakePathRegistry {
            param($s)
            [void](Add-KitPathEntry -Settings $s)
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            $r.Text | Should Be (Get-Msg -Key 'path.add.already')
            $r.Prompts | Should Be 0
            $other = Join-Path $s.Folder 'moved'
            Set-FakePath $s ('C:\a;' + $other)
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value $other
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 1
            $r.Text | Should Be (Get-Msg -Key 'path.state.stale')
            $r.Prompts | Should Be 0
        }
    }

    It 'remove --human 에 해제 라고 직접 입력하면 키트가 더한 줄만 빼고 0 이며, 기록이 없으면 묻지 않고 바꾼 것이 없다고 알린다' {
        Use-FakePathRegistry {
            param($s)
            Set-FakePath $s 'C:\Tools'
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 0
            $r.Text | Should Be (Get-Msg -Key 'path.remove.none')
            $r.Prompts | Should Be 0
            [void](Add-KitPathEntry -Settings $s)
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 0
            $r.Text | Should Be (Get-Msg -Key 'path.remove.done')
            $r.Prompts | Should Be 1
            (Get-FakePath $s).Value | Should Be 'C:\Tools'
        }
    }

    It '해제 확인에서 등록 낱말·빈 입력·눈에 보이지 않는 글자가 낀 낱말은 취소(1)이고 등록은 그대로 남는다' {
        Use-FakePathRegistry {
            param($s)
            [void](Add-KitPathEntry -Settings $s)
            $before = (Get-FakePath $s).Value
            foreach ($answer in (@('등록', 'y', '', '네') + @(Get-HiddenCharAnswers '해제'))) {
                $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @($answer)
                $r.Exit | Should Be 1
                $r.Text | Should Be (Get-Msg -Key 'path.remove.cancelled')
            }
            (Get-FakePath $s).Value | Should Be $before
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
        }
    }

    It '등록할 수 없는 폴더·HKCU 밖 위치는 고정 문구와 종료 코드 3 이고 화면에 경로가 나오지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $unsafe = $s.Clone()
            $unsafe.Folder = $s.Folder + ';x'
            $r = Invoke-TestPathCommand @('add', '--human') $unsafe -Answers @('등록')
            $r.Exit | Should Be 3
            $r.Text | Should Be (Get-Msg -Key 'path.unsafe')
            $outside = $s.Clone()
            $outside.EnvironmentKey = 'HKLM:\Software\KakaoKitTest-never-written'
            $r = Invoke-TestPathCommand @('status') $outside
            $r.Exit | Should Be 3
            $r.Text | Should Be (Get-Msg -Key 'path.failed')
            $r.Text.Contains('HKLM') | Should Be $false
            $r.Text.Contains($s.Folder) | Should Be $false
        }
    }

    It '해제 확인 질문 사이에 등록 식별자가 바뀌거나 기록이 사라지면 아무것도 바꾸지 않고 path.remove.changed 와 종료 코드 3 으로 멈춘다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            $before = (Get-FakePath $s).Value
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제') -OnPrompt { Write-KitRegistryValue -Key $s.RecordKey -Name 'PathRegistrationId' -Value ([guid]::NewGuid().ToString('D')) }
            $r.Exit | Should Be 3
            $r.Text | Should Be (Get-Msg -Key 'path.remove.changed')
            $r.Prompts | Should Be 1
            (Get-FakePath $s).Value | Should BeExactly $before
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제') -OnPrompt { Remove-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' }
            $r.Exit | Should Be 3
            $r.Text | Should Be (Get-Msg -Key 'path.remove.changed')
            (Get-FakePath $s).Value | Should BeExactly $before
            $c.Count | Should Be 1
        }
    }

    It '해제 확인 질문 사이에 PATH 의 값이 바뀌거나 종류가 바뀌거나 지워지면 아무것도 바꾸지 않고 path.remove.changed 와 종료 코드 3 으로 멈춘다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools' 'ExpandString'
            [void](Add-KitPathEntry -Settings $s)
            $original = (Get-FakePath $s).Value
            $changes = @(
                { Set-FakePath $s ($original + ';C:\Added') 'ExpandString' },
                { Set-FakePath $s $original 'String' },
                { Remove-KitRegistryValue -Key $s.EnvironmentKey -Name 'Path' },
                { Set-FakePath $s $original.ToUpperInvariant() 'ExpandString' }
            )
            foreach ($change in $changes) {
                Set-FakePath $s $original 'ExpandString'
                $script:midChange = $change
                $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제') -OnPrompt { & $script:midChange }
                $r.Exit | Should Be 3
                $r.Text | Should Be (Get-Msg -Key 'path.remove.changed')
                (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
                (Get-FakeRecord $s 'PathRemovedAt').Exists | Should Be $false
            }
            $c.Count | Should Be 1
        }
    }

    It '기록이 손상돼 있으면 remove --human 은 묻지 않고 path.remove.changed 와 종료 코드 3 이며 PATH 를 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            Remove-KitRegistryValue -Key $s.RecordKey -Name 'PathRegistrationId'
            $before = (Get-FakePath $s).Value
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 3
            $r.Text | Should Be (Get-Msg -Key 'path.remove.changed')
            $r.Prompts | Should Be 0
            (Get-FakePath $s).Value | Should BeExactly $before
        }
    }

    It '등록하는 사이에 PATH 가 바뀌면 add --human 은 path.add.changed 고정 문구와 종료 코드 3 으로 멈추고 PATH 는 다른 프로그램이 바꾼 그대로이며 화면에 경로가 나오지 않는다' {
        Use-FakePathRegistry {
            param($s, $c)
            Set-FakePath $s 'C:\Tools'
            $r = Invoke-WithRegistryFaults @('After:PathEntry@1') { Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록') } -Hook { Set-FakePathRaw $s 'C:\Theirs' 'ExpandString' }
            $r.Exit | Should Be 3
            $r.Text | Should Be (Get-Msg -Key 'path.add.changed')
            $r.Text.Contains($s.Folder) | Should Be $false
            $r.Prompts | Should Be 1
            (Get-FakePath $s).Value | Should BeExactly 'C:\Theirs'
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            $c.Count | Should Be 0
        }
    }

    It '해제 중 실패하고 되돌리는 일까지 실패하면 path.partial 고정 문구와 종료 코드 3 이며 화면에 경로가 나오지 않는다' {
        Use-FakePathRegistry {
            param($s)
            Set-FakePath $s 'C:\Tools'
            [void](Add-KitPathEntry -Settings $s)
            $r = Invoke-WithRegistryFaults @('Remove:PathEntry@1', 'Write:Path@2') { Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제') }
            $r.Exit | Should Be 3
            $r.Text | Should Be (Get-Msg -Key 'path.partial')
            $r.Text.Contains($s.Folder) | Should Be $false
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            (Get-FakePath $s).Value | Should BeExactly 'C:\Tools'
        }
    }
}
