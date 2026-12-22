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

# 시험용 폴더를 "새로 만들 때만" 성공하게 만들고, 지우는 동안 바꿔치기하지 못하게 잡는 데 쓰는 Windows 호출 두 개.
if (-not ('KakaoKitTestNative.Folder' -as [type])) {
    Add-Type -Namespace KakaoKitTestNative -Name Folder -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
public static extern bool CreateDirectoryW(string path, System.IntPtr security);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
public static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string path, uint access, uint share, System.IntPtr security, uint disposition, uint flags, System.IntPtr template);
'@
}

# 이미 있으면 실패한다(Directory.CreateDirectory 는 있는 폴더에도 성공하므로 쓰지 않는다).
function New-ExclusiveFolder([string]$Path) {
    if (-not [KakaoKitTestNative.Folder]::CreateDirectoryW($Path, [IntPtr]::Zero)) { throw '시험 폴더를 새로 만들지 못했습니다(이미 있거나 만들 수 없음)' }
}

# 폴더(링크면 링크 자체)를 잡는다. 잡고 있는 동안에는 그 폴더의 이름을 바꾸거나 지울 수 없다. 다 쓰면 Dispose.
function Open-FolderHold([string]$Path) {
    # 접근 1 = 목록 읽기, 나눔 3 = 읽기·쓰기만(지우기·이름 바꾸기는 막는다), 열기 3 = 있는 것만, 0x02200000 = 폴더 열기 + 링크를 따라가지 않기
    $handle = [KakaoKitTestNative.Folder]::CreateFileW($Path, [uint32]1, [uint32]3, [IntPtr]::Zero, [uint32]3, [uint32]0x02200000, [IntPtr]::Zero)
    if ($handle.IsInvalid) { $handle.Dispose(); throw '시험 폴더를 잡지 못했습니다' }
    return $handle
}

# 링크·정션인가. 대상이 있는지와 상관없이 링크 자체의 속성을 본다(끊어진 링크 포함).
function Test-LinkEntry([string]$Path) {
    return (([System.IO.File]::GetAttributes($Path) -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
}

function Write-FakeKitCmd([string]$Folder) {
    [System.IO.File]::WriteAllText((Join-Path $Folder 'kakao.cmd'), '@echo off')
}

# Use-FakePathRegistry 가 새로 만든 루트 하나를 지운다. 안에는 kit 과 kakaokit-oldtest-* 폴더만, 그 안에는 kakao.cmd 만 있어야 한다.
# 먼저 전부 확인하고, 예상 밖 항목이 하나라도 있으면 아무것도 지우지 않고 던진다. 링크는 끊어진 것까지 링크만 지운다(따라가지 않는다).
function Remove-FakeRoot([string]$Root, $Hold = $null) {
    $holds = New-Object System.Collections.ArrayList
    if ($null -ne $Hold) { [void]$holds.Add($Hold) }
    $files = @()
    $folders = @()
    try {
        $temp = [System.IO.Path]::GetTempPath().TrimEnd('\')
        $name = [System.IO.Path]::GetFileName($Root)
        if ($name -cnotmatch '\Akakaokit-pathtest-[0-9a-f]{32}\z' -or $Root -cne ($temp + '\' + $name)) { throw '시험이 만든 루트 경로가 아닙니다' }
        if ($null -eq $Hold) { [void]$holds.Add((Open-FolderHold $Root)) }
        if (Test-LinkEntry $Root) { throw '시험 루트가 링크라서 남깁니다' }
        foreach ($entry in (New-Object System.IO.DirectoryInfo $Root).GetFileSystemInfos()) {
            if ($entry.Name -cnotmatch '\A(kit|kakaokit-oldtest-[0-9a-f]{32})\z' -or $entry -isnot [System.IO.DirectoryInfo]) { throw '시험 폴더에 예상 밖 항목이 있어 남깁니다' }
            # 먼저 잡고 나서 링크인지 본다: 본 뒤에 바꿔치기할 틈이 없다.
            $held = Open-FolderHold $entry.FullName
            [void]$holds.Add($held)
            if (-not (Test-LinkEntry $entry.FullName)) {
                foreach ($inner in $entry.GetFileSystemInfos()) {
                    if ($inner.Name -cne 'kakao.cmd' -or $inner -is [System.IO.DirectoryInfo]) { throw '시험 폴더에 예상 밖 항목이 있어 남깁니다' }
                    $files += $inner.FullName
                }
            }
            $folders += $entry.FullName
        }
        foreach ($file in $files) { [System.IO.File]::Delete($file) }
    }
    finally {
        foreach ($h in $holds) { $h.Dispose() }
    }
    # 하위 항목까지 지우지 않는 방식이라 빈 폴더나 링크 자체만 지워진다.
    foreach ($made in $folders) { [System.IO.Directory]::Delete($made, $false) }
    [System.IO.Directory]::Delete($Root, $false)
}

# 시험 전용 키 두 개(Env = 가짜 PATH 가 든 곳, Record = 키트 기록)와 kakao.cmd 가 있는 임시 폴더를 만들고, 본문 뒤에 모두 지운다.
# 폴더는 모두 이번에 새로 만든 루트 하나 안에 두고, 정리는 그 루트만 한다.
function Use-FakePathRegistry {
    param([scriptblock]$Body)
    $tag = 'KakaoKitTest-' + [guid]::NewGuid().ToString('N')
    $fakeRoot = Join-Path ([System.IO.Path]::GetTempPath().TrimEnd('\')) ('kakaokit-pathtest-' + [guid]::NewGuid().ToString('N'))
    $folder = Join-Path $fakeRoot 'kit'
    $counter = @{ Count = 0 }
    $settings = @{
        EnvironmentKey = "HKCU:\Software\$tag\Env"
        RecordKey      = "HKCU:\Software\$tag\Record"
        Root           = $fakeRoot
        Folder         = $folder
        LockName       = 'Local\KakaoKitTest-' + [guid]::NewGuid().ToString('N')
        Broadcast      = { $counter.Count++ }.GetNewClosure()
    }
    $fakeMade = $false
    $fakeHold = $null
    try {
        New-ExclusiveFolder $fakeRoot
        $fakeMade = $true   # 새로 만든 것만 지운다.
        $fakeHold = Open-FolderHold $fakeRoot
        New-ExclusiveFolder $folder
        Write-FakeKitCmd $folder
        & $Body $settings $counter
    }
    finally {
        # 지우기 오류를 삼키지 않는다: 지운 뒤에도 키가 남아 있으면 시험을 실패시킨다.
        $cleanupError = $null
        if ($tag.StartsWith('KakaoKitTest-')) {
            try { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree("Software\$tag", $false) } catch { $cleanupError = $_ }
            try { Assert-FakeKeyGone $tag } catch { $cleanupError = $_ }
        }
        if ($fakeMade) { try { Remove-FakeRoot $fakeRoot $fakeHold } catch { $cleanupError = $_ } }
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

# 등장 횟수를 센다(안내가 화면에 정확히 몇 번 나오는지 확인할 때).
function Get-ManualGuideCount([string]$Text) { return ([regex]::Matches($Text, [regex]::Escape((Get-Msg -Key 'path.shortcut.manual')))).Count }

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
            try { (Test-KitPathFolder -Folder $empty) | Should Be $false }
            finally { [System.IO.Directory]::Delete($empty) }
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
            $r.Text | Should Be ((Get-Msg -Key 'path.add.done') + "`n" + (Get-Msg -Key 'path.shortcut.manual'))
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
            Set-FakePath $s ('C:\a;' + $other + ';' + $other.ToUpperInvariant())
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value $other
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 1
            $r.Text | Should Be (Get-Msg -Key 'path.state.stale.manual')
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

# ---- 업데이트 때 PATH 등록 이어 주기 ----
# 옛 폴더(kakao.cmd 있음)로 먼저 등록한 뒤, 지금 폴더($s.Folder)로 이어 줄 수 있는 "다른 폴더로 등록됨" 상태를 만든다. 옛 폴더 경로를 돌려준다.
function New-FakeStaleSetup($s, [string]$PathText, [string]$Kind = 'ExpandString') {
    # 옛 폴더도 이번 시험의 루트 안에 만든다: 루트 정리 한 번으로 함께 지워진다. Use-FakePathRegistry 밖에서는 여기서 실패한다.
    $old = Join-Path $s.Root ('kakaokit-oldtest-' + [guid]::NewGuid().ToString('N'))
    New-ExclusiveFolder $old
    Write-FakeKitCmd $old
    $os = @{} + $s
    $os.Folder = $old
    # 옛 폴더를 처음부터 PATH 에 넣어 두면 기록 없는 상태(unrecorded)가 되므로, 옛 줄 없이 등록한 뒤 최종 PATH 값을 직접 넣는다.
    $base = ($PathText -split ';' | Where-Object { $_ -ne '<OLD>' }) -join ';'
    Set-FakePath $s $base $Kind
    [void](Add-KitPathEntry -Settings $os)
    Set-FakePath $s ($PathText.Replace('<OLD>', $old)) $Kind
    return $old
}
# 값 전체(PATH 와 기록의 모든 값)를 한 글자열로 모은다. 바뀐 것이 없는지 대조할 때 쓴다(경로 글자는 화면에 내지 않는다).
function Get-FakeAll($s) {
    $names = @('PathEntry', 'PathRegistrationId', 'PathOriginalValue', 'PathOriginalKind', 'RegisteredAt', 'KitVersion', 'PathRemovedAt') + (Get-KitPendingNames)
    $p = Get-FakePath $s
    $parts = @('PATH=' + $p.Exists + '|' + $p.Kind + '|' + $p.Value)
    foreach ($n in $names) { $r = Get-FakeRecord $s $n; $parts += ($n + '=' + $r.Exists + '|' + $r.Kind + '|' + $r.Value) }
    return ($parts -join "`n")
}
function Set-FakePending($s, [string]$Old, [string]$New, [string]$Before, [string]$After, [string]$Stage = 'ready', [string]$Kind = 'ExpandString') {
    Write-KitRegistryValue -Key $s.RecordKey -Name 'PathPendingOld' -Value $Old
    Write-KitRegistryValue -Key $s.RecordKey -Name 'PathPendingNew' -Value $New
    Write-KitRegistryValue -Key $s.RecordKey -Name 'PathPendingBefore' -Value $Before
    Write-KitRegistryValue -Key $s.RecordKey -Name 'PathPendingAfter' -Value $After
    Write-KitRegistryValue -Key $s.RecordKey -Name 'PathPendingKind' -Value $Kind
    Write-KitRegistryValue -Key $s.RecordKey -Name 'PathPendingId' -Value ([guid]::NewGuid().ToString('D'))
    if ($Stage -ne '') { Write-KitRegistryValue -Key $s.RecordKey -Name 'PathPendingStage' -Value $Stage }
}
# 명령을 돌리고 던졌는지도 알려 준다(path.unsafe 같은 오류는 던진다).
function Invoke-TestPathCommandSafe([string[]]$Argv, [hashtable]$Settings, [string[]]$Answers = @(), [scriptblock]$OnPrompt = $null) {
    $got = $null
    $err = ''
    try { $got = @(Invoke-TestPathCommand $Argv $Settings -Answers $Answers -OnPrompt $OnPrompt | Where-Object { $_ -is [hashtable] })[-1] }
    catch { $err = [string]$_.Exception.Message }
    if ($null -ne $got) { return @{ Threw = $false; Exit = $got.Exit; Text = $got.Text; Prompts = $got.Prompts; Err = '' } }
    return @{ Threw = $true; Exit = -1; Text = ''; Prompts = $script:prompts; Err = $err }
}

Describe '전역 등록(PATH): 다른 폴더로 등록된 줄 이어 주기' {
    It '낱말 등록 을 입력하면 옛 줄 자리만 새 폴더로 바꾸고 순서와 종류를 지키며 0 으로 끝난다' {
        Use-FakePathRegistry {
            param($s, $counter)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = Get-FakeRecord $s 'PathOriginalValue'
            $idBefore = (Get-FakeRecord $s 'PathRegistrationId').Value
            $counter.Count = 0
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            $r.Prompts | Should Be 1
            $r.Text | Should Match ([regex]::Escape((Get-Msg -Key 'path.continue.done')))
            (Get-FakePath $s).Value | Should BeExactly ('C:\a;' + $s.Folder + ';C:\b')
            (Get-FakePath $s).Kind | Should Be 'ExpandString'
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
            (Get-FakeRecord $s 'PathRegistrationId').Value | Should Not Be $idBefore
            (Get-FakeRecord $s 'PathOriginalValue').Value | Should BeExactly $before.Value
            foreach ($n in (Get-KitPendingNames)) { (Get-FakeRecord $s $n).Exists | Should Be $false }
            $counter.Count | Should Be 1
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
        }
    }

    It 'PATH 종류가 문자열(String)이면 그대로 String 으로 쓴다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>' 'String')
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            (Get-FakePath $s).Kind | Should Be 'String'
            (Get-FakePath $s).Value | Should BeExactly ('C:\a;' + $s.Folder)
        }
    }

    It '엔터·다른 낱말·입력 끊김이면 아무것도 바꾸지 않고 1' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b')
            $snap = Get-FakeAll $s
            foreach ($a in @(@(''), @('y'), @('yes'), @('해제'), @())) {
                $r = Invoke-TestPathCommand @('add', '--human') $s -Answers $a
                $r.Exit | Should Be 1
                Get-FakeAll $s | Should BeExactly $snap
            }
        }
    }

    It '사람이 없는 창(콘솔 아님)이면 묻지 않고 막으며 아무것도 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            $snap = Get-FakeAll $s
            $r = $null
            try { $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록') -Console $false } catch { $r = @{ Exit = 3 } }
            $r.Exit | Should Not Be 0
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '옛 줄이 PATH 에 두 번 있으면 이어 주지 않고 수동 안내(1)이며 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            Set-FakePath $s ('C:\a;' + $old + ';' + $old)
            $snap = Get-FakeAll $s
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 1
            $r.Prompts | Should Be 0
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '옛 줄과 대소문자·끝 역슬래시만 다른 비슷한 줄이 PATH 에 더 있으면 이어 주지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            Set-FakePath $s ('C:\a;' + $old + ';' + $old.ToUpperInvariant() + '\')
            $snap = Get-FakeAll $s
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 1
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '새 폴더가 이미 PATH 에 있으면 이어 주지 않는다(중복 방지)' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            Set-FakePath $s ('C:\a;' + $old + ';' + $s.Folder.ToUpperInvariant())
            $snap = Get-FakeAll $s
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 1
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '새 폴더에 kakao.cmd 가 없으면 이어 주지 않고 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            Remove-Item -LiteralPath (Join-Path $s.Folder 'kakao.cmd') -Force
            $snap = Get-FakeAll $s
            (Get-KitPathContinuePlan -Settings $s).Ok | Should Be $false
            $r = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Not Be 0
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '새 폴더 이름에 세미콜론·퍼센트·따옴표가 있으면 이어 주지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            $snap = Get-FakeAll $s
            foreach ($bad in 'x;y', 'x%y', 'x"y') {
                $s2 = @{} + $s
                $s2.Folder = $s.Folder + $bad
                (Get-KitPathContinuePlan -Settings $s2).Ok | Should Be $false
            }
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '옛 줄에 퍼센트 변수 글자가 있으면 이어 주지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value 'C:\%USERPROFILE%\kit'
            Set-FakePath $s 'C:\a;C:\%USERPROFILE%\kit'
            (Get-KitPathContinuePlan -Settings $s).Ok | Should Be $false
        }
    }

    It '옛 줄에 제어 문자(ESC 포함)가 있으면 이어 주지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            $bad = 'C:\kit' + [char]27 + '[31m'
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value $bad
            Set-FakePath $s ('C:\a;' + $bad)
            (Get-KitPathContinuePlan -Settings $s).Ok | Should Be $false
        }
    }

    It '보관한 원래 PATH 값에 새 폴더가 들어 있으면 이어 주지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathOriginalValue' -Value ('C:\a;' + $s.Folder)
            (Get-KitPathContinuePlan -Settings $s).Ok | Should Be $false
        }
    }

    It '등록 기록이 망가졌으면(식별자 모양이 아님) 이어 주지 않고 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            Set-FakeRawValue $s 'PathRegistrationId' 'not-a-guid' 'String'
            $snap = Get-FakeAll $s
            (Get-KitPathContinuePlan -Settings $s).Ok | Should Be $false
            $r = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Not Be 0
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '고친 PATH 가 32767 글자면 이어 주고 32768 글자면 이어 주지 않는다(경계)' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $head = 'C:\p'
            $fixed = ($head + ';' + $s.Folder).Length
            $pad = 'q' * (32767 - $fixed)
            Set-FakePath $s ($head + $pad + ';' + $old)
            $plan = Get-KitPathContinuePlan -Settings $s
            $plan.Ok | Should Be $true
            $plan.After.Length | Should Be 32767
            Set-FakePath $s ($head + $pad + 'q;' + $old)
            $plan2 = Get-KitPathContinuePlan -Settings $s
            $plan2.Ok | Should Be $false
            $plan2.Reason | Should Be 'tooLong'
        }
    }

    It '질문과 쓰기 사이에 PATH 가 바뀌면 쓰지 않고 바뀐 값을 그대로 둔다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $script:changedPath = 'C:\a;' + $old + ';C:\newtool'
            $entryBefore = (Get-FakeRecord $s 'PathEntry').Value
            $r = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') -OnPrompt { Set-FakePathRaw $s $script:changedPath }
            $r.Exit | Should Not Be 0
            (Get-FakePath $s).Value | Should BeExactly $script:changedPath
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $entryBefore
            foreach ($n in (Get-KitPendingNames)) { (Get-FakeRecord $s $n).Exists | Should Be $false }
        }
    }

    It '질문과 쓰기 사이에 등록 식별자가 바뀌면 쓰지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            $pathBefore = (Get-FakePath $s).Value
            $r = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') -OnPrompt { Write-KitRegistryValue -Key $s.RecordKey -Name 'PathRegistrationId' -Value ([guid]::NewGuid().ToString('D')) }
            $r.Exit | Should Not Be 0
            (Get-FakePath $s).Value | Should BeExactly $pathBefore
        }
    }

    It 'PATH 쓰기가 실패하면 PATH 와 기록을 처음 값으로 되돌리고 성공 문구를 내지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b')
            $snap = Get-FakeAll $s
            $script:fr = $null
            Invoke-WithRegistryFaults @('Write:Path') { $script:fr = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') }
            $script:fr.Exit | Should Not Be 0
            $script:fr.Text | Should Not Match ([regex]::Escape((Get-Msg -Key 'path.continue.done')))
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '기록 쓰기(PathEntry)가 실패하면 이미 쓴 PATH 도 되돌린다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b')
            $snap = Get-FakeAll $s
            $script:fr = $null
            Invoke-WithRegistryFaults @('Write:PathEntry') { $script:fr = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') }
            $script:fr.Exit | Should Not Be 0
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It 'PATH 를 쓴 직후 다시 읽은 값이 다르면 성공이라고 말하지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b')
            $script:fr = $null
            Invoke-WithRegistryFaults @('After:Path') { $script:fr = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') } { Set-FakePathRaw $s 'C:\other-program' }
            $script:fr.Exit | Should Not Be 0
            $script:fr.Text | Should Not Match ([regex]::Escape((Get-Msg -Key 'path.continue.done')))
        }
    }

    It '잠금을 얻지 못하면(같은 이름의 잠금이 쥐어져 있음) 아무것도 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            $snap = Get-FakeAll $s
            $mutex = New-Object System.Threading.Mutex($false, $s.LockName)
            $held = $mutex.WaitOne(0)
            try {
                $held | Should Be $true
                $plan = $null
                $r = $null
                $job = [powershell]::Create()
                [void]$job.AddScript({ param($m) $x = New-Object System.Threading.Mutex($false, $m); $got = $x.WaitOne(0); if ($got) { $x.ReleaseMutex() }; $x.Dispose(); $got }).AddArgument($s.LockName)
                $other = @($job.Invoke())[0]
                $job.Dispose()
                $other | Should Be $false
            }
            finally { if ($held) { $mutex.ReleaseMutex() }; $mutex.Dispose() }
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It 'status 는 읽기만 하며 변경 예정 표식이 있으면 registered 라고 말하지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $script:writeCount = 0
            $script:fr = $null
            Invoke-WithRegistryFaults @('After:Path', 'After:PathEntry', 'After:PathPendingStage') { $script:fr = Invoke-TestPathCommand @('status') $s } { $script:writeCount++ }
            $script:fr.Exit | Should Be 0
            $script:writeCount | Should Be 0
            Set-FakePath $s ('C:\a;' + $s.Folder)
            Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value $s.Folder
            Set-FakePending $s $old $s.Folder 'x' 'y'
            (Get-KitPathState -Settings $s).State | Should Be 'stale'
            (Get-KitPathState -Settings $s -Raw).State | Should Be 'registered'
            ((Get-KitPathStatusData -Settings $s).registered) | Should Be $false
        }
    }

    It '상태 JSON 에 PATH 글자나 폴더 경로가 들어가지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            $json = (Get-KitPathStatusData -Settings $s) | ConvertTo-Json -Compress
            $json | Should Not Match 'kakaokit-'
            $json | Should Not Match 'C:\\a'
        }
    }
}

Describe '전역 등록(PATH): 이어 주기가 중간에 멈춘 표식' {
    It '⒜ PATH 가 바꾸기 전 값 그대로면 표식을 지우고 처음부터 다시 이어 준다(0)' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            Set-FakePending $s $old $s.Folder $before ('C:\a;' + $s.Folder + ';C:\b')
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'a'
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            (Get-FakePath $s).Value | Should BeExactly ('C:\a;' + $s.Folder + ';C:\b')
            foreach ($n in (Get-KitPendingNames)) { (Get-FakeRecord $s $n).Exists | Should Be $false }
        }
    }

    It '⒝ PATH 가 이미 바뀐 값이고 새 폴더가 지금 폴더면 PATH 는 쓰지 않고 기록만 마무리한다(0, 묻지 않음)' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            $after = 'C:\a;' + $s.Folder + ';C:\b'
            Set-FakePending $s $old $s.Folder $before $after
            Set-FakePathRaw $s $after
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'b'
            $script:writeCount = 0
            $script:fr = $null
            Invoke-WithRegistryFaults @('After:Path') { $script:fr = Invoke-TestPathCommand @('add', '--human') $s } { $script:writeCount++ }
            $script:fr.Exit | Should Be 0
            $script:fr.Prompts | Should Be 0
            (Get-ManualGuideCount $script:fr.Text) | Should Be 1
            $script:writeCount | Should Be 0
            (Get-FakePath $s).Value | Should BeExactly $after
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $s.Folder
            foreach ($n in (Get-KitPendingNames)) { (Get-FakeRecord $s $n).Exists | Should Be $false }
        }
    }

    It '⒞ PATH 가 바꾸기 전도 후도 아니면 아무것도 바꾸지 않고 멈춘다(1)' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            Set-FakePending $s $old $s.Folder $before ('C:\a;' + $s.Folder + ';C:\b')
            Set-FakePathRaw $s 'C:\someone-else'
            $snap = Get-FakeAll $s
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'c'
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 1
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '⒝ 인데 새 폴더가 지금 폴더가 아니면 마무리하지 않고 멈춘다(1)' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $before = (Get-FakePath $s).Value
            $elsewhere = Join-Path ([System.IO.Path]::GetTempPath().TrimEnd('\')) 'kakaokit-elsewhere'
            $after = 'C:\a;' + $elsewhere
            Set-FakePending $s $old $elsewhere $before $after
            Set-FakePathRaw $s $after
            $snap = Get-FakeAll $s
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'other'
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 1
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It '표식은 있는데 내용 값이 하나 빠졌으면(6개 중 어느 것이든) 망가진 표식으로 보고 아무것도 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $before = (Get-FakePath $s).Value
            foreach ($drop in @('PathPendingOld', 'PathPendingNew', 'PathPendingBefore', 'PathPendingAfter', 'PathPendingKind', 'PathPendingId')) {
                Set-FakePending $s $old $s.Folder $before ('C:\a;' + $s.Folder)
                Remove-KitRegistryValue -Key $s.RecordKey -Name $drop
                $snap = Get-FakeAll $s
                (Get-KitPathPendingCase -Settings $s).Case | Should Be 'broken'
                $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
                $r.Exit | Should Be 1
                Get-FakeAll $s | Should BeExactly $snap
                Clear-KitPathPendingValues -Settings $s
            }
        }
    }

    It '표식(Stage)이 없고 내용 값만 남은 것은 중간 찌꺼기(partial)로 보고 지운 뒤 이어 준다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            Set-FakePending $s $old $s.Folder $before ('C:\a;' + $s.Folder + ';C:\b') ''
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'partial'
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            (Get-FakePath $s).Value | Should BeExactly ('C:\a;' + $s.Folder + ';C:\b')
            foreach ($n in (Get-KitPendingNames)) { (Get-FakeRecord $s $n).Exists | Should Be $false }
        }
    }

    It '위조된 표식(PATH 후값이 바꾸기 전 값에서 옛 줄만 바꾼 것이 아님)은 ⒝ 로 마무리하지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            $forged = 'C:\a;' + $s.Folder + ';C:\evil'
            Set-FakePending $s $old $s.Folder $before $forged
            Set-FakePathRaw $s $forged
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'broken'
            $snap = Get-FakeAll $s
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 1
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It 'remove: ⒜ 표식만 지우고 PATH 는 쓰지 않으며 해제 성공이 아니라 1 로 끝난다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            Set-FakePending $s $old $s.Folder $before ('C:\a;' + $s.Folder + ';C:\b')
            $script:writeCount = 0
            $script:fr = $null
            Invoke-WithRegistryFaults @('After:Path') { $script:fr = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제') } { $script:writeCount++ }
            $script:fr.Exit | Should Be 1
            $script:fr.Prompts | Should Be 1
            $script:writeCount | Should Be 0
            $script:fr.Text | Should Not Match ([regex]::Escape((Get-Msg -Key 'path.remove.done')))
            (Get-FakePath $s).Value | Should BeExactly $before
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $old
            foreach ($n in (Get-KitPendingNames)) { (Get-FakeRecord $s $n).Exists | Should Be $false }
        }
    }

    It 'remove: 표식 지우기 질문은 등록 해제 질문(path.remove.confirm)과 다른 문구이고 해제 낱말·입력 안내를 함께 보여 준다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            Set-FakePending $s $old $s.Folder (Get-FakePath $s).Value ('C:\a;' + $s.Folder)
            function Test-KitPathConsole { return $true }
            $script:seenPrompt = @()
            function Read-Host { param([string]$Prompt) $script:seenPrompt += $Prompt; return '' }
            [void](@(Invoke-PathCommand -Argv @('remove', '--human') -Settings $s 6>&1))
            $script:seenPrompt.Count | Should Be 1
            $script:seenPrompt[0] | Should Match ([regex]::Escape((Get-Msg -Key 'path.pending.clear.confirm')))
            $script:seenPrompt[0] | Should Not Match ([regex]::Escape((Get-Msg -Key 'path.remove.confirm')))
            $script:seenPrompt[0] | Should Match '해제 라고 입력'
            $script:seenPrompt[0] | Should Match 'Terminate batch job'
        }
    }

    It 'add: 이어 주기 질문은 옛 폴더·새 폴더·등록 낱말·입력 안내를 보여 주고 서식 자리표시 글자가 남지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            function Test-KitPathConsole { return $true }
            $script:seenPrompt = @()
            function Read-Host { param([string]$Prompt) $script:seenPrompt += $Prompt; return '' }
            [void](@(Invoke-PathCommand -Argv @('add', '--human') -Settings $s 6>&1))
            $script:seenPrompt.Count | Should Be 1
            $script:seenPrompt[0] | Should Match ([regex]::Escape($old))
            $script:seenPrompt[0] | Should Match ([regex]::Escape($s.Folder))
            $script:seenPrompt[0] | Should Match '등록 이라고 입력'
            $script:seenPrompt[0] | Should Not Match '\{\d\}'
        }
    }

    It 'remove: 틀린 낱말·엔터·입력 끊김이면 표식도 PATH 도 그대로(0 쓰기)' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            Set-FakePending $s $old $s.Folder (Get-FakePath $s).Value ('C:\a;' + $s.Folder)
            $snap = Get-FakeAll $s
            foreach ($a in @(@(''), @('등록'), @('yes'), @())) {
                $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers $a
                $r.Exit | Should Be 1
                Get-FakeAll $s | Should BeExactly $snap
            }
        }
    }

    It 'remove: ⒝(PATH 가 이미 후값)이면 표식을 지우지 않고 새 폴더에서 마무리하라고 막는다(묻지 않음, 1)' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $before = (Get-FakePath $s).Value
            $after = 'C:\a;' + $s.Folder
            Set-FakePending $s $old $s.Folder $before $after
            Set-FakePathRaw $s $after
            $snap = Get-FakeAll $s
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 1
            $r.Prompts | Should Be 0
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It 'remove: 새 폴더가 다른 폴더인 ⒝ 형태(other)도 표식을 지우지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $elsewhere = Join-Path ([System.IO.Path]::GetTempPath().TrimEnd('\')) 'kakaokit-elsewhere'
            $after = 'C:\a;' + $elsewhere
            Set-FakePending $s $old $elsewhere (Get-FakePath $s).Value $after
            Set-FakePathRaw $s $after
            $snap = Get-FakeAll $s
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 1
            Get-FakeAll $s | Should BeExactly $snap
        }
    }

    It 'remove: 질문 뒤에 PATH 가 바뀌면 표식을 지우지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            Set-FakePending $s $old $s.Folder (Get-FakePath $s).Value ('C:\a;' + $s.Folder)
            $r = Invoke-TestPathCommandSafe @('remove', '--human') $s -Answers @('해제') -OnPrompt { Set-FakePathRaw $s 'C:\a;<changed>' }
            $r.Exit | Should Not Be 0
            (Get-FakeRecord $s 'PathPendingStage').Exists | Should Be $true
            (Get-FakePath $s).Value | Should BeExactly 'C:\a;<changed>'
        }
    }

    It 'remove: 질문 뒤에 표식 값이 바뀌면 표식을 지우지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            Set-FakePending $s $old $s.Folder (Get-FakePath $s).Value ('C:\a;' + $s.Folder)
            $pathBefore = (Get-FakePath $s).Value
            $r = Invoke-TestPathCommandSafe @('remove', '--human') $s -Answers @('해제') -OnPrompt { Write-KitRegistryValue -Key $s.RecordKey -Name 'PathPendingId' -Value ([guid]::NewGuid().ToString('D')) }
            $r.Exit | Should Not Be 0
            (Get-FakeRecord $s 'PathPendingStage').Exists | Should Be $true
            (Get-FakePath $s).Value | Should BeExactly $pathBefore
        }
    }

    It 'remove: 질문 뒤에 PATH 가 후값(⒝)으로 바뀌면 표식을 지우지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $script:afterText = 'C:\a;' + $s.Folder
            Set-FakePending $s $old $s.Folder (Get-FakePath $s).Value $script:afterText
            $r = Invoke-TestPathCommandSafe @('remove', '--human') $s -Answers @('해제') -OnPrompt { Set-FakePathRaw $s $script:afterText }
            $r.Exit | Should Not Be 0
            (Get-FakeRecord $s 'PathPendingStage').Exists | Should Be $true
            (Get-FakePath $s).Value | Should BeExactly $script:afterText
        }
    }

    It 'remove: 표식과 정상 등록 기록이 함께 있으면 첫 해제는 표식만 지우고 PATH 줄은 두 번째 해제에서만 뺀다' {
        Use-FakePathRegistry {
            param($s)
            [void](Add-KitPathEntry -Settings $s)
            $before = (Get-FakePath $s).Value
            $elsewhere = Join-Path ([System.IO.Path]::GetTempPath().TrimEnd('\')) 'kakaokit-elsewhere'
            $after = $before.Replace($s.Folder, $elsewhere)
            Set-FakePending $s $s.Folder $elsewhere $before $after
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 1
            (Get-FakePath $s).Value | Should BeExactly $before
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $true
            (Get-FakeRecord $s 'PathPendingStage').Exists | Should Be $false
            $r2 = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r2.Exit | Should Be 0
            (Get-FakePath $s).Value | Should Not Match ([regex]::Escape($s.Folder))
        }
    }

    It 'remove: 표식이 없으면 변경 예정 값을 한 번도 쓰지 않는다(원래 해제 흐름 그대로)' {
        Use-FakePathRegistry {
            param($s)
            [void](Add-KitPathEntry -Settings $s)
            $script:fr = $null
            Invoke-WithRegistryFaults @('Write:PathPendingOld', 'Write:PathPendingNew', 'Write:PathPendingBefore', 'Write:PathPendingAfter', 'Write:PathPendingKind', 'Write:PathPendingId', 'Write:PathPendingStage', 'Remove:PathPendingStage') { $script:fr = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제') }
            $script:fr.Exit | Should Be 0
            $script:fr.Text | Should Match ([regex]::Escape((Get-Msg -Key 'path.remove.done')))
        }
    }

    It 'Remove-KitPathEntry 는 변경 예정 표식이 있으면 PATH 에 손대지 않고 막는다' {
        Use-FakePathRegistry {
            param($s)
            [void](Add-KitPathEntry -Settings $s)
            $before = (Get-FakePath $s).Value
            Set-FakePending $s $s.Folder 'C:\other' $before ($before.Replace($s.Folder, 'C:\other'))
            $threw = $false
            try { [void](Remove-KitPathEntry -Settings $s) } catch { $threw = $true }
            $threw | Should Be $true
            (Get-FakePath $s).Value | Should BeExactly $before
        }
    }
}

Describe '전역 등록(PATH): 이어 주기 바꿔치기 부품' {
    It 'Set-KitPathItem 은 ; 로 나눈 항목 하나만 바꾸고 앞부분이 같은 다른 항목(C:\kit 과 C:\kit2)은 건드리지 않는다' {
        (Set-KitPathItem -Value 'C:\kit;C:\kit2' -Old 'C:\kit' -New 'D:\x') | Should BeExactly 'D:\x;C:\kit2'
        (Set-KitPathItem -Value 'C:\kit2;C:\kit' -Old 'C:\kit' -New 'D:\x') | Should BeExactly 'C:\kit2;D:\x'
        (Set-KitPathItem -Value 'C:\kit2' -Old 'C:\kit' -New 'D:\x') | Should BeNullOrEmpty
    }
    It 'Set-KitPathItem 은 빈 항목과 끝의 ; 를 그대로 둔다' {
        (Set-KitPathItem -Value 'C:\a;;C:\kit;' -Old 'C:\kit' -New 'D:\x') | Should BeExactly 'C:\a;;D:\x;'
    }
    It 'Set-KitPathItem 은 같은 줄이 두 번 있으면 바꾸지 않는다' {
        (Set-KitPathItem -Value 'C:\kit;C:\kit' -Old 'C:\kit' -New 'D:\x') | Should BeNullOrEmpty
    }
    It 'Find-KitPathItem 은 글자 그대로 같은 줄(Exact)과 대소문자·끝 역슬래시만 다른 줄(Similar)을 따로 센다' {
        $f = Find-KitPathItem -Parts @('C:\kit', 'c:\KIT\', 'C:\other') -Item 'C:\kit'
        @($f.Exact).Count | Should Be 1
        $f.Similar | Should Be 1
    }
    It '종류만 다른 같은 값은 같은 값이 아니다(Test-KitSameRegistryValue)' {
        $a = @{ Exists = $true; Kind = 'String'; Value = 'C:\a' }
        $b = @{ Exists = $true; Kind = 'ExpandString'; Value = 'C:\a' }
        (Test-KitSameRegistryValue -A $a -B $b) | Should Be $false
        (Test-KitSameRegistryValue -A $a -B $a) | Should Be $true
    }
    It 'Test-KitPathDisplayText 는 제어 문자·세미콜론·퍼센트·따옴표가 든 글자를 거절한다' {
        (Test-KitPathDisplayText -Text 'C:\kit') | Should Be $true
        (Test-KitPathDisplayText -Text 'C:\키트 폴더\kit') | Should Be $true
        (Test-KitPathDisplayText -Text ('C:\k' + [char]27 + 'it')) | Should Be $false
        (Test-KitPathDisplayText -Text 'C:\k;it') | Should Be $false
        (Test-KitPathDisplayText -Text 'C:\k%it') | Should Be $false
        (Test-KitPathDisplayText -Text 'C:\k"it') | Should Be $false
    }
}

Describe '전역 등록(PATH): 이어 주기 소스 점검' {
    It '이어 주는 함수는 PathRegistry.ps1 밖의 소스에서 부르지 않는다' {
        $hits = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..\src') -Recurse -Filter *.ps1 | Where-Object { $_.Name -ne 'PathRegistry.ps1' } | Select-String -Pattern 'Invoke-KitPathContinueInLock|Complete-KitPathContinue|Clear-KitPathPendingMarker')
        $hits.Count | Should Be 0
    }
    It '이어졌다는 문구는 판정 함수가 있는 소스에서만 쓰고 판정 함수가 둘 이상의 자리에서 불린다' {
        $src = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\src\lib\PathRegistry.ps1'), [System.Text.Encoding]::UTF8)
        ([regex]::Matches($src, 'Test-KitPathContinued')).Count | Should BeGreaterThan 2
    }
    It '시험 파일에서 실제 PATH 위치 글자는 기본값 확인 한 곳에만 있다' {
        $self = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'PathRegistry.Tests.ps1'), [System.Text.Encoding]::UTF8)
        ([regex]::Matches($self, ('HKCU:' + '\\Environment'))).Count | Should Be 1
    }
}

# 새 시험은 실제 임시 폴더를 쓰지 않는다: 공용 문서 폴더(안 되면 tests 폴더) 아래 시험 폴더를 TEMP/TMP 로 바꿔 놓고 돌린다.
function Invoke-InIsolatedTemp([scriptblock]$Inner) {
    Use-TempHome -Roots @([Environment]::GetFolderPath('CommonDocuments'), $PSScriptRoot) -Body {
        $temp = Split-Path -Parent $env:KAKAO_KIT_HOME
        $tempBefore = $env:TEMP; $tmpBefore = $env:TMP
        try { $env:TEMP = $temp; $env:TMP = $temp; & $Inner $temp }
        finally { $env:TEMP = $tempBefore; $env:TMP = $tmpBefore }
    }
}

# 정리 시험용: 시험 루트 모양(kit 폴더와 옛 폴더 하나)을 만든다.
function New-FakeRootSample([string]$Temp) {
    $root = Join-Path $Temp ('kakaokit-pathtest-' + [guid]::NewGuid().ToString('N'))
    $kit = Join-Path $root 'kit'
    $old = Join-Path $root ('kakaokit-oldtest-' + [guid]::NewGuid().ToString('N'))
    foreach ($dir in @($root, $kit, $old)) { New-ExclusiveFolder $dir }
    Write-FakeKitCmd $kit
    Write-FakeKitCmd $old
    return @{ Root = $root; Kit = $kit; Old = $old }
}

Describe '전역 등록(PATH): 시험이 만든 임시 폴더 정리' {
    It '본문이 실패해도 시험이 만든 옛 폴더와 키트 폴더가 남지 않는다' {
        Invoke-InIsolatedTemp {
            param($temp)
            $seen = @{}
            $e = Get-ThrownError {
                Use-FakePathRegistry {
                    param($s)
                    $seen.Root = $s.Root
                    $seen.Old = New-FakeStaleSetup $s 'C:\a;<OLD>'
                    $seen.Top = @(Get-ChildItem -LiteralPath $temp -Force -Filter 'kakaokit-*').Count
                    $seen.Inside = @(Get-ChildItem -LiteralPath $s.Root -Force).Count
                    throw 'intentional-body-failure'
                }
            }
            $e.Message | Should Match 'intentional-body-failure'
            $seen.Root.StartsWith($temp + '\') | Should Be $true
            $seen.Old.StartsWith($seen.Root + '\') | Should Be $true
            $seen.Top | Should Be 1
            $seen.Inside | Should Be 2
            @(Get-ChildItem -LiteralPath $temp -Force -Filter 'kakaokit-*').Count | Should Be 0
        }
    }

    Context '본문에 들어가기 전 준비 단계가 실패할 때' {
        Mock Write-FakeKitCmd { throw 'intentional-setup-failure' }
        It '이미 만든 루트와 키트 폴더가 남지 않고 본문은 돌지 않는다' {
            Invoke-InIsolatedTemp {
                param($temp)
                $seen = @{ Ran = $false }
                $e = Get-ThrownError { Use-FakePathRegistry { $seen.Ran = $true } }
                $e.Message | Should Match 'intentional-setup-failure'
                $seen.Ran | Should Be $false
                @(Get-ChildItem -LiteralPath $temp -Force -Filter 'kakaokit-*').Count | Should Be 0
            }
        }
    }

    It '루트 안의 링크는 끊어진 것까지 링크만 지우고 대상은 그대로 둔다' {
        Invoke-InIsolatedTemp {
            param($temp)
            $sample = New-FakeRootSample $temp
            $target = Join-Path $temp 'keep'
            $gone = Join-Path $temp 'gone'
            New-ExclusiveFolder $target
            New-ExclusiveFolder $gone
            [System.IO.File]::WriteAllText((Join-Path $target 'kakao.cmd'), 'keep')
            $live = Join-Path $sample.Root ('kakaokit-oldtest-' + [guid]::NewGuid().ToString('N'))
            $broken = Join-Path $sample.Root ('kakaokit-oldtest-' + [guid]::NewGuid().ToString('N'))
            [void](New-Item -ItemType Junction -Path $live -Target $target)
            [void](New-Item -ItemType Junction -Path $broken -Target $gone)
            [System.IO.Directory]::Delete($gone)
            [System.IO.Directory]::Exists($gone) | Should Be $false   # 전제: 대상이 없어 끊어진 링크다
            (Test-LinkEntry $broken) | Should Be $true
            Remove-FakeRoot $sample.Root
            [System.IO.Directory]::Exists($sample.Root) | Should Be $false
            [System.IO.File]::ReadAllText((Join-Path $target 'kakao.cmd')) | Should BeExactly 'keep'
        }
    }

    It '예상 밖 항목이 있으면 kakao.cmd 를 포함해 아무것도 지우지 않고 실패한다' {
        Invoke-InIsolatedTemp {
            param($temp)
            # kit 은 옛 폴더보다 뒤에 확인된다: 앞에서 확인한 옛 폴더의 kakao.cmd 도 남아야 한다.
            $sample = New-FakeRootSample $temp
            [System.IO.File]::WriteAllText((Join-Path $sample.Kit 'extra.txt'), 'x')
            (Get-ThrownError { Remove-FakeRoot $sample.Root }).Message | Should Match '예상 밖'
            [System.IO.File]::Exists((Join-Path $sample.Old 'kakao.cmd')) | Should Be $true
            [System.IO.File]::Exists((Join-Path $sample.Kit 'kakao.cmd')) | Should Be $true
            [System.IO.File]::Exists((Join-Path $sample.Kit 'extra.txt')) | Should Be $true

            # 루트 바로 아래의 예상 밖 항목: 시험 실행기(Use-FakePathRegistry)가 실패를 알린다.
            $seen = @{}
            $e = Get-ThrownError {
                Use-FakePathRegistry {
                    param($s)
                    $seen.Root = $s.Root
                    [System.IO.File]::WriteAllText((Join-Path $s.Root 'extra.txt'), 'x')
                }
            }
            $e.Message | Should Match '예상 밖'
            [System.IO.File]::Exists((Join-Path $seen.Root 'kit\kakao.cmd')) | Should Be $true
            [System.IO.File]::Exists((Join-Path $seen.Root 'extra.txt')) | Should Be $true
        }
    }

    It '이미 있는 폴더는 새 루트로 받지 않고 루트 이름이 아닌 폴더는 지우지 않는다' {
        Invoke-InIsolatedTemp {
            param($temp)
            $sample = New-FakeRootSample $temp
            Get-ThrownError { New-ExclusiveFolder $sample.Root } | Should Not BeNullOrEmpty
            (Get-ThrownError { Remove-FakeRoot $sample.Kit }).Message | Should Match '시험이 만든'
            [System.IO.File]::Exists((Join-Path $sample.Kit 'kakao.cmd')) | Should Be $true
        }
    }

    It '잡고 있는 폴더는 이름을 바꾸거나 지울 수 없고 시험 루트는 본문 동안 잡혀 있다' {
        Invoke-InIsolatedTemp {
            param($temp)
            $dir = Join-Path $temp 'held'
            New-ExclusiveFolder $dir
            $hold = Open-FolderHold $dir
            try {
                Get-ThrownError { [System.IO.Directory]::Move($dir, ($dir + '-moved')) } | Should Not BeNullOrEmpty
                Get-ThrownError { [System.IO.Directory]::Delete($dir, $false) } | Should Not BeNullOrEmpty
                [System.IO.Directory]::Exists($dir) | Should Be $true
            }
            finally { $hold.Dispose() }
            [System.IO.Directory]::Delete($dir, $false)

            Use-FakePathRegistry {
                param($s)
                Get-ThrownError { [System.IO.Directory]::Move($s.Root, ($s.Root + '-moved')) } | Should Not BeNullOrEmpty
                [System.IO.Directory]::Exists($s.Root) | Should Be $true
            }
        }
    }
}

Describe '전역 등록(PATH): 이어 주기 각 층을 따로 확인' {
    It 'Set-KitPathItem 은 대소문자·끝 역슬래시만 다른 비슷한 줄이 있으면 바꾸지 않는다(정확히 1개 검사와 별개 층)' {
        (Set-KitPathItem -Value 'C:\kit;c:\KIT\' -Old 'C:\kit' -New 'D:\x') | Should BeNullOrEmpty
    }
    It '계획 단계에서 옛 줄이 두 번 있는 경우의 이유는 path 다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            Set-FakePath $s ('C:\a;' + $old + ';' + $old)
            (Get-KitPathContinuePlan -Settings $s).Reason | Should Be 'path'
            Set-FakePath $s ('C:\a;' + $old + ';' + $old.ToUpperInvariant())
            (Get-KitPathContinuePlan -Settings $s).Reason | Should Be 'path'
        }
    }
    It '변경 예정 값을 쓰는 순서: 단계 표식(Stage)은 내용 값을 다 쓴 뒤 맨 마지막에 쓴다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            $script:stageSeen = $null
            Invoke-WithRegistryFaults @('Write:PathPendingId') { [void](Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록')) } { $script:stageSeen = (Get-FakeRecord $s 'PathPendingStage').Exists }
            $script:stageSeen | Should Be $false
        }
    }
    It '표식을 쓴 뒤 PATH 쓰기 직전에 PATH 가 바뀌면 PATH 는 쓰지 않고 변경 예정만 되돌린다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $script:changedPath = 'C:\a;' + $old + ';C:\b;C:\late'
            $entryBefore = (Get-FakeRecord $s 'PathEntry').Value
            $script:fr = $null
            Invoke-WithRegistryFaults @('After:PathPendingStage') { $script:fr = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') } { Set-FakePathRaw $s $script:changedPath }
            $script:fr.Exit | Should Not Be 0
            (Get-FakePath $s).Value | Should BeExactly $script:changedPath
            (Get-FakeRecord $s 'PathEntry').Value | Should BeExactly $entryBefore
            foreach ($n in (Get-KitPendingNames)) { (Get-FakeRecord $s $n).Exists | Should Be $false }
        }
    }
    It '다 쓴 뒤 다시 읽어 판정한 값이 어긋나면 이어졌다고 말하지 않는다(판정 함수)' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b')
            $script:fr = $null
            Invoke-WithRegistryFaults @('After:PathRegistrationId') { $script:fr = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') } { Set-FakePathRaw $s 'C:\other-program' }
            $script:fr.Exit | Should Not Be 0
            $script:fr.Text | Should Not Match ([regex]::Escape((Get-Msg -Key 'path.continue.done')))
        }
    }
    It 'Add-KitPathEntry 는 표식이 망가졌거나(⒞) 이미 바뀐 값(⒝)이면 마무리·이어 주기를 하지 않고 pending 으로 돌려준다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            $plan = Get-KitPathContinuePlan -Settings $s
            $exp = @{ Old = $plan.Old; New = $plan.New; Id = $plan.Id; Path = $plan.Current }
            $after = 'C:\a;' + $s.Folder + ';C:\b'
            Set-FakePending $s $old $s.Folder $before $after
            Set-FakePathRaw $s 'C:\someone-else'
            $snap = Get-FakeAll $s
            (Add-KitPathEntry -Settings $s -Expected $exp) | Should Be 'pending'
            Get-FakeAll $s | Should BeExactly $snap
            Set-FakePathRaw $s $after
            $snap = Get-FakeAll $s
            (Add-KitPathEntry -Settings $s -Expected $exp) | Should Be 'pending'
            Get-FakeAll $s | Should BeExactly $snap
        }
    }
    It 'Complete-KitPathContinue 는 ⒝ 가 아니면(⒜·⒞) 던지고 아무것도 바꾸지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            Set-FakePending $s $old $s.Folder $before ('C:\a;' + $s.Folder + ';C:\b')
            $snap = Get-FakeAll $s
            $threw = $false
            try { Complete-KitPathContinue -Settings $s } catch { $threw = $true }
            $threw | Should Be $true
            Get-FakeAll $s | Should BeExactly $snap
            Set-FakePathRaw $s 'C:\someone-else'
            $snap = Get-FakeAll $s
            $threw = $false
            try { Complete-KitPathContinue -Settings $s } catch { $threw = $true }
            $threw | Should Be $true
            Get-FakeAll $s | Should BeExactly $snap
        }
    }
    It 'Clear-KitPathPendingMarker 는 ⒝(PATH 가 후값)·표식 없음이면 던지고 아무것도 지우지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>'
            $threw = $false
            $none = @{ Raw = @{}; Path = (Get-FakePath $s) }
            try { [void](Clear-KitPathPendingMarker -Settings $s -Expected $none) } catch { $threw = $true }
            $threw | Should Be $true
            $before = (Get-FakePath $s).Value
            $after = 'C:\a;' + $s.Folder
            Set-FakePending $s $old $s.Folder $before $after
            Set-FakePathRaw $s $after
            $pc = Get-KitPathPendingCase -Settings $s
            $exp = @{ Raw = $pc.Pending.Raw; Path = (Get-FakePath $s) }
            $snap = Get-FakeAll $s
            $threw = $false
            try { [void](Clear-KitPathPendingMarker -Settings $s -Expected $exp) } catch { $threw = $true }
            $threw | Should Be $true
            Get-FakeAll $s | Should BeExactly $snap
        }
    }
}

Describe '전역 등록(PATH): 변경 예정 값을 지울 때 단계 표식을 가장 먼저 지운다' {
    # 지우는 도중(두 번째 값을 지우는 순간) 실패를 일으키고, 그 순간 단계 표식(PathPendingStage)이 이미 없는지 본다.
    # 표식을 마지막에 지우도록 바뀌면 그 순간 표식이 남아 있어 이 시험들이 실패한다(R2-5).
    It '확정(이어 주기 끝, ⑨): 지우는 도중 실패하는 순간 단계 표식은 이미 없다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b')
            $script:stageSeen = 'unset'
            $script:fr = $null
            Invoke-WithRegistryFaults @('Remove:PathPendingBefore@1') { $script:fr = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') } { $script:stageSeen = (Get-FakeRecord $s 'PathPendingStage').Exists }
            $script:stageSeen | Should Be $false
            $script:fr.Exit | Should Not Be 0
        }
    }
    It '마무리(⒝, PATH 는 쓰지 않고 기록만 확정): 지우는 도중 실패하는 순간 단계 표식은 이미 없다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            $after = 'C:\a;' + $s.Folder + ';C:\b'
            Set-FakePending $s $old $s.Folder $before $after
            Set-FakePathRaw $s $after
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'b'
            $script:stageSeen = 'unset'
            $script:threw = $false
            Invoke-WithRegistryFaults @('Remove:PathPendingBefore@1') { try { Complete-KitPathContinue -Settings $s } catch { $script:threw = $true } } { $script:stageSeen = (Get-FakeRecord $s 'PathPendingStage').Exists }
            $script:stageSeen | Should Be $false
            $script:threw | Should Be $true
        }
    }
    It '정리 ⒜(PATH 가 바꾸기 전 값인 표식을 치우고 이어 주기): 지우는 도중 실패하는 순간 단계 표식은 이미 없다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            Set-FakePending $s $old $s.Folder $before ('C:\a;' + $s.Folder + ';C:\b')
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'a'
            $script:stageSeen = 'unset'
            $script:fr = $null
            Invoke-WithRegistryFaults @('Remove:PathPendingBefore@1') { $script:fr = Invoke-TestPathCommandSafe @('add', '--human') $s -Answers @('등록') } { $script:stageSeen = (Get-FakeRecord $s 'PathPendingStage').Exists }
            $script:stageSeen | Should Be $false
            $script:fr.Exit | Should Not Be 0
        }
    }
    It '정리 ⒜(처음 등록하는 흐름에 남은 표식): 지우는 도중 실패하는 순간 단계 표식은 이미 없다' {
        Use-FakePathRegistry {
            param($s)
            Set-FakePath $s 'C:\a;C:\gone;C:\b' 'ExpandString'
            $before = (Get-FakePath $s).Value
            Set-FakePending $s 'C:\gone' $s.Folder $before ('C:\a;' + $s.Folder + ';C:\b')
            (Get-KitPathPendingCase -Settings $s).Case | Should Be 'a'
            $script:stageSeen = 'unset'
            $script:threw = $false
            Invoke-WithRegistryFaults @('Remove:PathPendingBefore@1') { try { [void](Add-KitPathEntry -Settings $s) } catch { $script:threw = $true } } { $script:stageSeen = (Get-FakeRecord $s 'PathPendingStage').Exists }
            $script:stageSeen | Should Be $false
            $script:threw | Should Be $true
        }
    }
    It 'remove 정리(표식만 지우기, Clear-KitPathPendingMarker): 지우는 도중 실패하는 순간 단계 표식은 이미 없다' {
        Use-FakePathRegistry {
            param($s)
            $old = New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b'
            $before = (Get-FakePath $s).Value
            Set-FakePending $s $old $s.Folder $before ('C:\a;' + $s.Folder + ';C:\b')
            $pc = Get-KitPathPendingCase -Settings $s
            $pc.Case | Should Be 'a'
            $exp = @{ Raw = $pc.Pending.Raw; Path = (Get-FakePath $s) }
            $script:stageSeen = 'unset'
            $script:threw = $false
            Invoke-WithRegistryFaults @('Remove:PathPendingBefore@1') { try { [void](Clear-KitPathPendingMarker -Settings $s -Expected $exp) } catch { $script:threw = $true } } { $script:stageSeen = (Get-FakeRecord $s 'PathPendingStage').Exists }
            $script:stageSeen | Should Be $false
            $script:threw | Should Be $true
        }
    }
    It 'remove 정리(키보드 명령 remove --human): 지우는 도중 실패하는 순간 단계 표식은 이미 없다' {
        Use-FakePathRegistry {
            param($s)
            [void](Add-KitPathEntry -Settings $s)
            $before = (Get-FakePath $s).Value
            $elsewhere = Join-Path ([System.IO.Path]::GetTempPath().TrimEnd('\')) 'kakaokit-elsewhere'
            Set-FakePending $s $s.Folder $elsewhere $before ($before.Replace($s.Folder, $elsewhere))
            $script:stageSeen = 'unset'
            $script:fr = $null
            Invoke-WithRegistryFaults @('Remove:PathPendingBefore@1') { $script:fr = Invoke-TestPathCommandSafe @('remove', '--human') $s -Answers @('해제') } { $script:stageSeen = (Get-FakeRecord $s 'PathPendingStage').Exists }
            $script:stageSeen | Should Be $false
            $script:fr.Exit | Should Not Be 0
        }
    }
}

# 바탕화면 바로가기는 키트가 만들지 않는다. 등록이 성공했을 때만 직접 만드는 방법을 한 단락 알려 준다(경로·사용자 이름 없음).
Describe '전역 등록(PATH): 바로가기는 직접 만들도록 안내만 한다' {
    It '새로 등록이 성공하면 등록 완료 문구 뒤에 고정 수동 안내가 보이고 안내에 경로·사용자 이름이 없다' {
        Use-FakePathRegistry {
            param($s)
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            $r.Prompts | Should Be 1
            $r.Text.EndsWith((Get-Msg -Key 'path.shortcut.manual')) | Should Be $true
            (Get-ManualGuideCount $r.Text) | Should Be 1
            $manual = Get-Msg -Key 'path.shortcut.manual'
            $manual | Should Match '2_메뉴열기\.bat'
            $manual.Contains($s.Folder) | Should Be $false
            $manual.Contains($env:USERNAME) | Should Be $false
            $manual.Contains($env:USERPROFILE) | Should Be $false
        }
    }

    It '수동 안내는 정해 둔 한 문장 그대로 성공 출력에 정확히 한 줄만 나오고 성공이 아닐 때는 나오지 않는다' {
        # 기대 문장은 Get-Msg 가 아니라 여기에 따로 적는다(문구가 바뀌면 의도한 변경인지 눈에 띄게).
        $expected = '바탕화면에 바로가기가 필요하면 이 키트 폴더의 2_메뉴열기.bat 을 마우스 오른쪽 단추로 누른 뒤, 보내기 메뉴에서 ''바탕 화면(바로 가기 만들기)''를 고르세요. 키트가 대신 만들지는 않습니다.'
        Use-FakePathRegistry {
            param($s)
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            $lines = @($r.Text -split "`r?`n")
            @($lines | Where-Object { $_ -ceq $expected }).Count | Should Be 1
            $lines[-1] | Should BeExactly $expected
            $r.Text.Contains($expected) | Should Be $true
        }
        # 성공이 아닌 경우(취소)는 새 가짜 설정에서 따로 본다. 이미 등록된 뒤에는 취소 경로가 되지 않는다.
        Use-FakePathRegistry {
            param($s)
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('y')
            $r.Exit | Should Be 1
            @($r.Text -split "`r?`n" | Where-Object { $_ -ceq $expected }).Count | Should Be 0
        }
    }

    It '다른 폴더 등록을 이어 주는 데 성공해도 같은 안내가 보이고 입력 횟수는 1 이다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b')
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Exit | Should Be 0
            $r.Prompts | Should Be 1
            $r.Text.EndsWith((Get-Msg -Key 'path.shortcut.manual')) | Should Be $true
            (Get-ManualGuideCount $r.Text) | Should Be 1
        }
    }

    It '등록 취소·이미 등록됨·해제 화면에는 수동 안내가 나오지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $manual = Get-Msg -Key 'path.shortcut.manual'
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('y')
            $r.Exit | Should Be 1
            $r.Text.Contains($manual) | Should Be $false
            [void](Add-KitPathEntry -Settings $s)
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록')
            $r.Text | Should Be (Get-Msg -Key 'path.add.already')
            $r.Text.Contains($manual) | Should Be $false
            $r = Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제')
            $r.Exit | Should Be 0
            $r.Text.Contains($manual) | Should Be $false
        }
    }

    It '묻는 사이에 다른 창이 먼저 등록해 바꾼 것이 없을 때도 수동 안내는 나오지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록') -OnPrompt { [void](Add-KitPathEntry -Settings $s) }
            $r.Exit | Should Be 0
            $r.Text | Should Be (Get-Msg -Key 'path.add.already')
            $r.Text.Contains((Get-Msg -Key 'path.shortcut.manual')) | Should Be $false
        }
    }

    It '묻는 사이에 다른 창이 다른 폴더로 등록해 stale 이 되면 stale 안내만 나오고 수동 안내는 나오지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $other = Join-Path $s.Folder 'moved'
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록') -OnPrompt {
                Set-FakePath $s ('C:\a;' + $other)
                Write-KitRegistryValue -Key $s.RecordKey -Name 'PathEntry' -Value $other
            }
            $r.Exit | Should Be 1
            $r.Text.Contains((Get-Msg -Key 'path.state.stale')) | Should Be $true
            (Get-ManualGuideCount $r.Text) | Should Be 0
            (Get-FakePath $s).Value | Should Be ('C:\a;' + $other)
        }
    }

    It '이어 주기를 확인한 뒤 결과가 이어짐이 아니면(묻는 사이 다른 창이 먼저 이어 줌) 수동 안내는 나오지 않는다' {
        Use-FakePathRegistry {
            param($s)
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>;C:\b')
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록') -OnPrompt { $p = Get-KitPathContinuePlan -Settings $s; [void](Add-KitPathEntry -Settings $s -Expected @{ Old = [string]$p.Old; New = [string]$p.New; Id = [string]$p.Id; Path = $p.Current }) }
            $r.Exit | Should Be 1
            $r.Text.Contains((Get-Msg -Key 'path.state.stale.manual')) | Should Be $true
            (Get-ManualGuideCount $r.Text) | Should Be 0
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
        }
    }

    It '이어 주기 취소·사람이 없는 창·상태만 보기에서도 수동 안내가 나오지 않는다' {
        Use-FakePathRegistry {
            param($s)
            $manual = Get-Msg -Key 'path.shortcut.manual'
            [void](New-FakeStaleSetup $s 'C:\a;<OLD>')
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('')
            $r.Exit | Should Be 1
            $r.Text.Contains($manual) | Should Be $false
            $r = Invoke-TestPathCommand @('status') $s
            $r.Text.Contains($manual) | Should Be $false
            $r = Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록') -Console $false
            $r.Exit | Should Be 7
            $r.Prompts | Should Be 0
            $r.Text.Contains((Get-Msg -Key 'error.humanNeedsConsole')) | Should Be $true
            $r.Text.Contains($manual) | Should Be $false
        }
    }

    It '등록·해제를 거쳐도 시험 폴더(임시)에는 파일이 하나도 늘지 않고 등록·해제 결과만 바뀐다 (진짜 바탕화면·시작 메뉴는 조회하지 않는다)' {
        Use-FakePathRegistry {
            param($s)
            $files = @(Get-ChildItem -LiteralPath $s.Folder -Force | ForEach-Object Name) -join '|'
            [void](Invoke-TestPathCommand @('add', '--human') $s -Answers @('등록'))
            (Get-KitPathState -Settings $s).State | Should Be 'registered'
            (@(Get-ChildItem -LiteralPath $s.Folder -Force | ForEach-Object Name) -join '|') | Should Be $files
            [void](Invoke-TestPathCommand @('remove', '--human') $s -Answers @('해제'))
            (@(Get-ChildItem -LiteralPath $s.Folder -Force | ForEach-Object Name) -join '|') | Should Be $files
            (Get-FakeRecord $s 'PathEntry').Exists | Should Be $false
            $s.Folder.StartsWith([System.IO.Path]::GetTempPath().TrimEnd('\')) | Should Be $true
        }
    }

    It '코드 어디에도 바로가기 자동 생성·삭제 부품(COM 개체·CreateShortcut·.lnk·바탕화면/시작 메뉴 폴더 조회)이 없다' {
        $files = @(Get-ChildItem -LiteralPath $kitLibDir -Filter '*.ps1') + @(Get-Item -LiteralPath (Join-Path $kitRoot 'src\kakao.ps1')) + @(Get-ChildItem -LiteralPath $kitRoot -File | Where-Object { $_.Extension -in '.bat', '.cmd' })
        $files.Count | Should BeGreaterThan 5
        $hits = @()
        foreach ($f in $files) {
            $text = [System.IO.File]::ReadAllText($f.FullName)
            foreach ($needle in 'WScript.Shell', 'CreateShortcut', '-ComObject', 'New-Object -Com', '.lnk', 'DesktopDirectory', 'SpecialFolder', 'Get-KitShortcut', 'Invoke-KitShortcut') {
                if ($text.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hits += ($f.Name + ' ' + $needle) }
            }
        }
        ($hits -join ';') | Should Be ''
    }

    It '수동 안내 문구는 오류표·이어 주기 확인 질문에 끼어들지 않고 등록 확인 질문 글자도 바뀌지 않았다' {
        (Get-Msg -Key 'path.add.confirm') | Should Match '등록하려면 등록 이라고 입력하세요'
        (Get-Msg -Key 'path.add.confirm').Contains('바탕화면') | Should Be $false
        (Get-Msg -Key 'path.continue.confirm' -FormatArgs @('a', 'b', "`n")).Contains('바탕화면') | Should Be $false
        (Get-Msg -Key 'path.remove.confirm').Contains('바로가기') | Should Be $false
        $table = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'ErrorCodes.ps1'))
        $table.Contains('path.shortcut') | Should Be $false
    }
}
