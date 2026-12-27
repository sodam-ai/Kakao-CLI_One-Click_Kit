# kakao home check(K-075 R22): 저장 위치를 읽기만 해서 점검한다. 임시 폴더만 쓴다.
# 지금 데이터 폴더와 기본 위치는 모두 임시 폴더를 넣는다: 새 프로세스로 돌릴 때도 LOCALAPPDATA 를 임시 폴더로 바꿔, 실제 %LOCALAPPDATA%\KakaoKit 에 닿지 않는다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'HomeCheck')
. (Join-Path $here '_Load.ps1')

# 새 프로세스로 라우터를 돌린다. LOCALAPPDATA 를 임시 폴더로 바꾼 뒤 돌리고 되돌린다.
function Invoke-HomeCli {
    param([string]$Words, [string]$LocalAppData)
    $old = $env:LOCALAPPDATA
    try {
        $env:LOCALAPPDATA = $LocalAppData
        return (Invoke-TestRouterProcess $Words)
    }
    finally { $env:LOCALAPPDATA = $old }
}

# 시험마다 임시 데이터 폴더(지금 위치)와 임시 LOCALAPPDATA(기본 위치의 부모)를 새로 만든다.
# 이름을 $Body 로 두면 Use-TempHome 의 $Body 와 겹쳐 자기 자신을 부른다.
function Use-HomePair([scriptblock]$PairBody) {
    Use-TempHome {
        $local = [System.IO.Path]::Combine((Split-Path -Parent $env:KAKAO_KIT_HOME), 'local')
        New-Item -ItemType Directory -Path $local -Force | Out-Null
        & $PairBody $local ([System.IO.Path]::Combine($local, 'KakaoKit'))
    }
}

# 폴더 아래 모든 항목과 파일 해시. 점검 앞뒤가 같으면 아무것도 만들거나 바꾸지 않은 것이다.
function Get-TreeSnapshot([string]$Root) {
    if (-not (Test-Path -LiteralPath $Root)) { return 'absent' }
    return ('present:' + (@(Get-ChildItem -LiteralPath $Root -Recurse -Force | Sort-Object FullName | ForEach-Object {
                    if ($_.PSIsContainer) { $_.FullName + '|dir' } else { $_.FullName + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
                }) -join ';'))
}

$script:DataItems = @('config.json', 'config.json.tmp', 'state', 'exports', 'verify')
# 실행 기록뿐인 항목: 이것만 있으면 자료로 치지 않는다(MOVE-1227).
$script:RunOnlyItems = @('logs', 'manifest.json')

# 점검 코드의 원문: HomeCheck.ps1 전체와, Paths.ps1 로 옮긴 드라이브 확인 함수 두 개.
function Get-HomeCheckSource {
    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $kitLibDir 'Paths.ps1'), [ref]$tokens, [ref]$errors)
    $moved = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and @('Get-HomeDriveTarget', 'Test-HomeDriveDirect') -ccontains $n.Name }, $true))
    if (@($errors).Count -ne 0 -or $moved.Count -ne 2) { throw 'drive check functions not found in Paths.ps1' }
    $own = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'HomeCheck.ps1'), [System.Text.Encoding]::UTF8)
    return (@($own) + @($moved | ForEach-Object { $_.Extent.Text })) -join "`n"
}

Describe 'HomeCheck: 판정' {
    It 'export 가 되는 경로인지의 답이 Test-ExportDataDirLocal 과 같다(영문 로컬, 한글 이름 폴더, 네트워크 경로, 상대 경로, 네트워크 드라이브 문자)' {
        Use-HomePair {
            param($local, $default)
            $parent = Split-Path -Parent $local
            $korean = [System.IO.Path]::Combine($parent, '홍길동 자료')
            New-Item -ItemType Directory -Path $korean -Force | Out-Null
            $expected = @{
                $env:KAKAO_KIT_HOME = $true
                $korean = $false
                '\\server\share\kit' = $false
                'relative\kit' = $false
                '' = $false
            }
            foreach ($path in $expected.Keys) {
                $data = Get-HomeCheckData -CurrentDir $path -DefaultDir $default -Custom $true
                $data.exportPathOk | Should Be $expected[$path]
                $data.exportPathOk | Should Be (Test-ExportDataDirLocal -Path $path)
            }
            $net = { param($root) [System.IO.DriveType]::Network }
            (Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true -DriveType $net).exportPathOk | Should Be $false
        }
    }

    It '판정 코드를 복사하지 않고 Test-ExportDataDirLocal 을 그대로 부른다(소스 훑기)' {
        $src = Get-HomeCheckSource
        $src.Contains('Test-ExportDataDirLocal @check') | Should Be $true
        $src | Should Not Match 'DriveInfo|\[A-Za-z\]:|x20-'
    }

    It '자료가 하나도 없고 영문 로컬 경로면 next 는 바꿀 것이 없다는 말이고, KAKAO_KIT_HOME 을 지정하라고 하지 않는다' {
        Use-HomePair {
            param($local, $default)
            $data = Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $false
            $data.currentHasData | Should Be $false
            $data.defaultHasData | Should Be $false
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.fine')
        }
    }

    It '자료가 하나도 없고 내보낼 수 없는 경로면 next 는 첫 사용 전에 사람이 영문 폴더를 지정하라는 안내다' {
        Use-HomePair {
            param($local, $default)
            $korean = [System.IO.Path]::Combine((Split-Path -Parent $local), '홍길동')
            $data = Get-HomeCheckData -CurrentDir $korean -DefaultDir $default -Custom $false
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.set')
            $data.next | Should Match 'KAKAO_KIT_HOME'
            $data.next | Should Match 'C:\\KakaoKitData'
            $data.next | Should Match '사람이'
            $data.next | Should Match '1_처음한번_등록\.bat 을 열기 전에'
        }
    }

    It '자료가 하나라도 있으면(지금 폴더든 기본 위치든, 종류마다) next 는 지정하지 말라는 말과 미지원 안내이고 지정 안내를 하지 않는다' {
        foreach ($item in $script:DataItems) {
            foreach ($where in 'current', 'default') {
                Use-HomePair {
                    param($local, $default)
                    $root = if ($where -ceq 'current') { $env:KAKAO_KIT_HOME } else { $default }
                    $path = [System.IO.Path]::Combine($root, $item)
                    if ($item -like 'config.json*') {
                        New-Item -ItemType Directory -Path $root -Force | Out-Null
                        [System.IO.File]::WriteAllText($path, '{}')
                    }
                    else { New-Item -ItemType Directory -Path $path -Force | Out-Null }
                    $korean = [System.IO.Path]::Combine((Split-Path -Parent $local), '홍길동')
                    foreach ($current in $env:KAKAO_KIT_HOME, $korean) {
                        if ($where -ceq 'current' -and $current -ceq $korean) { continue }
                        $data = Get-HomeCheckData -CurrentDir $current -DefaultDir $default -Custom $false
                        $data.next | Should BeExactly (Get-Msg -Key 'home.advice.keep')
                        $data.currentHasData | Should Be ($where -ceq 'current')
                        $data.defaultHasData | Should Be ($where -ceq 'default')
                    }
                }
            }
        }
        (Get-Msg -Key 'home.advice.keep') | Should Match '지정하거나 바꾸지 마세요'
        (Get-Msg -Key 'home.advice.keep') | Should Match '자료를 옮기는 방법은 아직 없습니다'
    }

    It '데이터 폴더가 없거나 빈 폴더이거나 키트 것이 아닌 파일만 있으면 자료 없음이다' {
        Use-HomePair {
            param($local, $default)
            Test-HomeKitData -Dir $env:KAKAO_KIT_HOME | Should Be $false
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME -Force | Out-Null
            Test-HomeKitData -Dir $env:KAKAO_KIT_HOME | Should Be $false
            [System.IO.File]::WriteAllText([System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'other.txt'), 'x')
            Test-HomeKitData -Dir $env:KAKAO_KIT_HOME | Should Be $false
            # 빈 값은 '없음'이 아니라 확인 불가다.
            ($null -eq (Test-HomeKitData -Dir '')) | Should Be $true
        }
    }
}

Describe 'HomeCheck: 내 PC 드라이브가 아닌 위치는 조회하지 않는다' {
    It '지금·기본 위치가 UNC·네트워크 드라이브·HKCU:·상대 경로·빈 값이면 Test-Path 를 0번 부르고 확인 불가이며 지정 권고를 하지 않는다' {
        $script:looked = 0
        $script:asked = 0
        # 속성 조회는 가짜다: 드라이브 루트와 폴더는 평범한 폴더, 키트 자료 항목은 없음.
        $plain = {
            param($path)
            $script:asked++
            if ((Split-Path -Leaf $path) -in ($script:DataItems + $script:RunOnlyItems)) { throw (New-Object System.IO.FileNotFoundException) }
            return [System.IO.FileAttributes]::Directory
        }
        # 문구 사전이 부품 함수가 있는지 보는 Function:\ 조회는 파일 조회가 아니라서 세지 않는다. 그 밖의 Test-Path 는 모두 센다.
        function Test-Path { param($Path, $LiteralPath) if ([string]$Path -like 'Function:*') { return $true }; $script:looked++; return $false }
        $net = { param($root) [System.IO.DriveType]::Network }
        foreach ($bad in '\\server\share\kit', '//server/share/kit', 'HKCU:\Software\KakaoKit', 'Env:\x', 'relative\kit', 'C:kit', '') {
            $data = Get-HomeCheckData -CurrentDir $bad -DefaultDir $bad -Custom $true -Attributes $plain
            ($bad + ' ' + ($null -eq $data.currentHasData) + ' ' + ($null -eq $data.defaultHasData)) | Should BeExactly ($bad + ' True True')
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
        }
        $data = Get-HomeCheckData -CurrentDir 'Z:\kit' -DefaultDir 'Z:\default' -Custom $true -DriveType $net -Attributes $plain
        ($null -eq $data.currentHasData -and $null -eq $data.defaultHasData) | Should Be $true
        $script:looked | Should Be 0
        $script:asked | Should Be 0
        # 대조: 내 PC 드라이브면 가짜 속성 조회가 실제로 불린다(한글 이름 폴더 포함).
        $fixed = { param($root) [System.IO.DriveType]::Fixed }
        $data = Get-HomeCheckData -CurrentDir 'C:\홍길동\kit' -DefaultDir 'C:\default' -Custom $true -DriveType $fixed -Attributes $plain
        # 지금 위치: 루트+두 단계+항목 5 = 8, 기본 위치: 루트+한 단계+항목 5 = 7. 보내기 기록(지금 위치만): 루트+두 단계+state(없으면 파일은 묻지 않음) = 4.
        $script:asked | Should Be 19
        $script:looked | Should Be 0
        $data.currentHasData | Should Be $false
        $data.next | Should BeExactly (Get-Msg -Key 'home.advice.set')
    }

    It '한쪽만 확인 불가여도 "자료 없음"으로 지정 권고를 하지 않고, 다른 쪽에 자료가 있으면 지정하지 말라는 안내다' {
        Use-HomePair {
            param($local, $default)
            $korean = [System.IO.Path]::Combine((Split-Path -Parent $local), '홍길동')
            # 지금 폴더는 있는 상태(폴더가 없는 경우는 아래 MOVE-1227 시험이 본다).
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME, $korean -Force | Out-Null
            foreach ($pair in @(@($korean, '\\server\share\kit'), @('\\server\share\kit', $default), @($env:KAKAO_KIT_HOME, ''))) {
                $data = Get-HomeCheckData -CurrentDir $pair[0] -DefaultDir $pair[1] -Custom $true
                $data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
                $data.next | Should Not Match 'KakaoKitData|직접 만들고'
            }
            New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($default, 'state')) -Force | Out-Null
            $data = Get-HomeCheckData -CurrentDir '\\server\share\kit' -DefaultDir $default -Custom $true
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.keep')
        }
    }

    It '화면은 "확인 불가"로, --json 은 null 로 낸다("없음"·false 가 아니다)' {
        $source = @{ CurrentDir = '\\server\share\kit'; DefaultDir = 'HKCU:\Software\KakaoKit'; Custom = $true }
        $lines = @(Invoke-HomeCheckCommand -Source $source 6>&1 | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
        $lines[3] | Should BeExactly (Get-Msg -Key 'home.currentData' -FormatArgs @('확인 불가'))
        $lines[4] | Should BeExactly (Get-Msg -Key 'home.defaultData' -FormatArgs @('확인 불가'))
        $lines[6] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @((Get-Msg -Key 'home.advice.unknown')))
        $data = Get-HomeCheckData @source
        (ConvertTo-Json -InputObject $data -Compress) | Should Match '"currentHasData":null,"defaultHasData":null'
    }
}

Describe 'HomeCheck: 연결 지점·심볼릭 링크는 따라가지 않는다' {
    $fixed = { param($root) [System.IO.DriveType]::Fixed }
    $dirAttr = [System.IO.FileAttributes]::Directory
    $linkAttr = [System.IO.FileAttributes]'Directory, ReparsePoint'

    It '거치는 단계가 링크(속성 모의)면 그 아래는 속성도 Test-Path 도 조회하지 않고 확인 불가이며 지정 권고를 하지 않는다' {
        $script:looked = 0
        function Test-Path { param($Path, $LiteralPath) if ([string]$Path -like 'Function:*') { return $true }; $script:looked++; return $false }
        foreach ($at in 'C:\', 'C:\base', 'C:\base\link', 'C:\base\link\kit') {
            $script:seen = New-Object System.Collections.ArrayList
            $attr = { param($path) [void]$script:seen.Add($path); if ($path -ceq $at) { return $linkAttr }; return $dirAttr }
            $data = Get-HomeCheckData -CurrentDir 'C:\base\link\kit' -DefaultDir 'C:\base\link\kit' -Custom $true -DriveType $fixed -Attributes $attr
            ($at + ' ' + ($null -eq $data.currentHasData) + ' ' + ($null -eq $data.defaultHasData)) | Should BeExactly ($at + ' True True')
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
            # 두 번 모두(지금·기본) 링크에서 멈춘다: 마지막 조회가 링크이고 그 아래는 한 번도 없다.
            $script:seen[$script:seen.Count - 1] | Should BeExactly $at
            @($script:seen | Where-Object { $_.Length -gt $at.Length }).Count | Should Be 0
        }
        $script:looked | Should Be 0
    }

    It '속성 조회가 실패하면(접근 거부·장치 오류) 그 아래는 조회하지 않고 확인 불가이며, 되짚는 경로는 아예 조회하지 않는다' {
        foreach ($problem in (New-Object System.UnauthorizedAccessException), (New-Object System.IO.IOException)) {
            $script:seen = New-Object System.Collections.ArrayList
            $attr = { param($path) [void]$script:seen.Add($path); if ($path -ceq 'C:\base\closed') { throw $problem }; return $dirAttr }
            $data = Get-HomeCheckData -CurrentDir 'C:\base\closed\kit' -DefaultDir 'C:\base\closed' -Custom $true -DriveType $fixed -Attributes $attr
            ($null -eq $data.currentHasData -and $null -eq $data.defaultHasData) | Should Be $true
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
            # exportPathOk 의 링크 확인, sendPathOk 의 링크 확인, 지금 위치, 기본 위치 순서로 네 번이고 모두 막힌 단계에서 멈춘다.
            ($script:seen -join '|') | Should BeExactly 'C:\|C:\base|C:\base\closed|C:\|C:\base|C:\base\closed|C:\|C:\base|C:\base\closed|C:\|C:\base|C:\base\closed'
        }
        $script:seen = New-Object System.Collections.ArrayList
        $attr = { param($path) [void]$script:seen.Add($path); return $dirAttr }
        foreach ($bad in 'C:\base\link\..\kit', 'C:\base\.. \kit', 'C:\base\D:\kit') {
            ($bad + ' ' + ($null -eq (Test-HomeKitData -Dir $bad -DriveType $fixed -Attributes $attr))) | Should BeExactly ($bad + ' True')
        }
        $script:seen.Count | Should Be 0
    }

    It '자료 항목이 링크거나 속성을 알 수 없으면 따라가지 않고 확인 불가이고, 다른 실제 자료가 있으면 있음이다' {
        foreach ($item in $script:DataItems) {
            foreach ($kind in 'link', 'error') {
                $script:seen = New-Object System.Collections.ArrayList
                $real = ''
                $attr = {
                    param($path)
                    [void]$script:seen.Add($path)
                    $leaf = Split-Path -Leaf $path
                    if ($leaf -ceq $item) { if ($kind -ceq 'error') { throw (New-Object System.UnauthorizedAccessException) }; return $linkAttr }
                    if ($leaf -in $script:DataItems -and $leaf -cne $real) { throw (New-Object System.IO.FileNotFoundException) }
                    return $dirAttr
                }
                $data = Get-HomeCheckData -CurrentDir 'C:\kit' -DefaultDir 'C:\kit' -Custom $true -DriveType $fixed -Attributes $attr
                ($item + ' ' + $kind + ' ' + ($null -eq $data.currentHasData)) | Should BeExactly ($item + ' ' + $kind + ' True')
                $data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
                @($script:seen | Where-Object { $_.StartsWith('C:\kit\' + $item + '\') }).Count | Should Be 0
                $real = @($script:DataItems | Where-Object { $_ -cne $item })[-1]
                (Test-HomeKitData -Dir 'C:\kit' -DriveType $fixed -Attributes $attr) | Should Be $true
            }
        }
    }
}

# 실제 드라이브 연결과 실제 연결 지점을 보는 시험. Pester 3.4 의 Mock 은 Describe 끝까지 남으므로 이 Describe 에는 Mock 을 두지 않는다.
Describe 'HomeCheck: 실제 드라이브와 실제 연결 지점' {
    It '시스템 드라이브는 내 PC 볼륨으로 판별되고, 실제 연결 지점(임시 폴더 안, 네트워크 아님) 너머의 자료는 보지 않고 확인 불가다' {
        (Get-HomeDriveTarget -Drive $env:SystemDrive) | Should Match '\A\\Device\\HarddiskVolume[0-9]+\z'
        Use-HomePair {
            param($local, $default)
            $parent = Split-Path -Parent $local
            $target = [System.IO.Path]::Combine($parent, 'target')
            New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($target, 'state')) -Force | Out-Null
            $junction = [System.IO.Path]::Combine($parent, 'junction')
            $item = [System.IO.Path]::Combine($parent, 'plain', 'state')
            New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($parent, 'plain')) -Force | Out-Null
            New-Item -ItemType Junction -Path $junction -Value $target | Out-Null
            New-Item -ItemType Junction -Path $item -Value $target | Out-Null
            try {
                Test-HomeKitData -Dir $target | Should Be $true
                ($null -eq (Test-HomeKitData -Dir $junction)) | Should Be $true
                ($null -eq (Test-HomeKitData -Dir ([System.IO.Path]::Combine($junction, 'kit')))) | Should Be $true
                ($null -eq (Test-HomeKitData -Dir (Split-Path -Parent $item))) | Should Be $true
            }
            finally {
                # 연결 지점만 먼저 지운다(대상 폴더는 그대로). 임시 폴더 정리가 링크를 따라가지 않게.
                foreach ($path in $junction, $item) { if ([System.IO.Directory]::Exists($path)) { [System.IO.Directory]::Delete($path) } }
            }
        }
    }
}

Describe 'HomeCheck: 별칭 드라이브는 드라이브 글자의 연결만 보고 조회하지 않는다' {
    It 'subst 별칭·네트워크·그 밖의 장치·판별 실패·예외면 속성·드라이브 종류·Test-Path 조회 0번, 확인 불가, 지정 권고 없음' {
        $script:asked = 0
        $script:looked = 0
        $attr = { param($path) $script:asked++; return [System.IO.FileAttributes]::Directory }
        $type = { param($root) $script:asked++; return [System.IO.DriveType]::Fixed }
        Mock Get-HomeDriveTarget { if ($script:target -ceq 'throw') { throw 'mapping broke' }; return $script:target }
        function Test-Path { param($Path, $LiteralPath) if ([string]$Path -like 'Function:*') { return $true }; $script:looked++; return $false }
        $source = @{ CurrentDir = 'X:\kit'; DefaultDir = 'X:\default'; Custom = $true; DriveType = $type; Attributes = $attr }
        foreach ($case in @(
                @('subst', '\??\C:\base\link'),
                @('network', '\Device\LanmanRedirector\;X:0000000000000000\kk.invalid\share'),
                @('mup', '\Device\Mup\kk.invalid\share'),
                @('folder', '\Device\HarddiskVolume3\base\link'),
                @('device', '\Device\CdRom0'),
                @('none', $null),
                @('empty', ''),
                @('error', 'throw'))) {
            $script:target = $case[1]
            $data = Get-HomeCheckData @source
            ($case[0] + ' ' + ($null -eq $data.currentHasData) + ' ' + ($null -eq $data.defaultHasData) + ' ' + ($null -eq $data.exportPathOk)) | Should BeExactly ($case[0] + ' True True True')
            # 이름표가 아예 없는 글자는 빠진 드라이브다: 드라이브가 보이지 않는다는 안내가 먼저다(조회 0번은 같다).
            $advice = if ($case[0] -ceq 'none') { 'home.driveMissing' } else { 'home.advice.unknown' }
            $data.next | Should BeExactly (Get-Msg -Key $advice)
        }
        $script:target = '\??\C:\base\link'
        $lines = @(Invoke-HomeCheckCommand -Source $source 6>&1 | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
        $lines[2] | Should BeExactly (Get-Msg -Key 'home.exportPath' -FormatArgs @('확인 불가'))
        $lines[3] | Should BeExactly (Get-Msg -Key 'home.currentData' -FormatArgs @('확인 불가'))
        # 글자만으로 거절되는 경로(한글 이름)는 별칭이어도 내보낼 수 없음이다.
        (Get-HomeCheckData -CurrentDir 'X:\홍길동' -DefaultDir 'X:\default' -Custom $true -DriveType $type -Attributes $attr).exportPathOk | Should Be $false
        $script:asked | Should Be 0
        $script:looked | Should Be 0
    }

    It '내 PC 볼륨에 바로 이어진 드라이브만 기존 검사를 하고, 다른 쪽이 별칭이어도 그 자료가 있으면 지정하지 말라는 안내다' {
        Mock Get-HomeDriveTarget { if ($Drive -ceq 'X:') { return '\??\C:\base' }; return '\Device\HarddiskVolume3' }
        $script:seen = New-Object System.Collections.ArrayList
        $attr = { param($path) [void]$script:seen.Add($path); return [System.IO.FileAttributes]::Directory }
        $fixed = { param($root) [System.IO.DriveType]::Fixed }
        $data = Get-HomeCheckData -CurrentDir 'X:\kit' -DefaultDir 'C:\default' -Custom $true -DriveType $fixed -Attributes $attr
        ($null -eq $data.currentHasData) | Should Be $true
        $data.defaultHasData | Should Be $true
        $data.next | Should BeExactly (Get-Msg -Key 'home.advice.keep')
        $script:seen.Count | Should BeGreaterThan 0
        @($script:seen | Where-Object { $_ -like 'X:*' }).Count | Should Be 0
    }

    It '한 점검에서 첫 확인이 실패한 드라이브는 뒤에 정상 볼륨으로 나와도 다시 묻지 않고, 종류·속성 조회 0, 확인 불가, 지정 권고 없음(화면·--json)' {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        # kakao.ps1 이 Paths.ps1 을 다시 읽어 만든 이 블록의 함수 사본을 치워야 아래 Mock 이 불린다.
        Remove-Item -LiteralPath Function:\Get-HomeDriveTarget
        $script:asked = 0
        $attr = { param($path) $script:asked++; return [System.IO.FileAttributes]::Directory }
        $type = { param($root) $script:asked++; return [System.IO.DriveType]::Fixed }
        Mock Get-HomeDriveTarget {
            $script:calls++
            if ($script:calls -gt 1) { return '\Device\HarddiskVolume3' }
            if ($script:first -ceq 'throw') { throw 'mapping broke' }
            return $script:first
        }
        $source = @{ CurrentDir = 'X:\kit'; DefaultDir = 'x:\default'; Custom = $true; DriveType = $type; Attributes = $attr }
        foreach ($first in 'throw', '', '\??\C:\base\link') {
            $script:first = $first
            $script:calls = 0
            $data = Get-HomeCheckData @source
            ($first + ' ' + ($null -eq $data.currentHasData) + ' ' + ($null -eq $data.defaultHasData) + ' ' + ($null -eq $data.exportPathOk)) | Should BeExactly ($first + ' True True True')
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
            $script:calls | Should Be 1
            $script:calls = 0
            $lines = @(Invoke-HomeCheckCommand -Source $source 6>&1 | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
            $lines[6] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @((Get-Msg -Key 'home.advice.unknown')))
            $script:calls = 0
            $old = [Console]::Out
            $out = New-Object IO.StringWriter
            try { [Console]::SetOut($out); $null = Invoke-HomeCheckCommand -Json -Source $source 6>$null }
            finally { [Console]::SetOut($old) }
            $json = $out.ToString() | ConvertFrom-Json
            $out.ToString() | Should Match '"exportPathOk":null,"currentHasData":null,"defaultHasData":null'
            $json.data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
        }
        $script:asked | Should Be 0
    }

    It '내보낼 수 있는지 모르면(exportPathOk null) 두 위치가 비어 있어도 KAKAO_KIT_HOME 지정 권고를 하지 않는다(화면·--json)' {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        # kakao.ps1 이 Paths.ps1 을 다시 읽어 만든 이 블록의 함수 사본을 치워야 아래 Mock 이 불린다.
        Remove-Item -LiteralPath Function:\Get-HomeDriveTarget
        Mock Get-HomeDriveTarget { return '\??\C:\base' }
        Mock Test-HomeKitData { return $false }
        $source = @{ CurrentDir = 'X:\kit'; DefaultDir = 'X:\default'; Custom = $true }
        $data = Get-HomeCheckData @source
        ($null -eq $data.exportPathOk) | Should Be $true
        $data.currentHasData | Should Be $false
        $data.defaultHasData | Should Be $false
        $data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
        $lines = @(Invoke-HomeCheckCommand -Source $source 6>&1 | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
        $lines[6] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @((Get-Msg -Key 'home.advice.unknown')))
        $old = [Console]::Out
        $out = New-Object IO.StringWriter
        try { [Console]::SetOut($out); $null = Invoke-HomeCheckCommand -Json -Source $source 6>$null }
        finally { [Console]::SetOut($old) }
        ($out.ToString() | ConvertFrom-Json).data.next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
        $out.ToString() | Should Not Match 'KakaoKitData'
    }
}

Describe 'HomeCheck: 명령' {
    It '동의가 없는 임시 홈에서 0 으로 끝나고(5 가 아님) 아무 파일·폴더도 만들지 않으며 기록이 0줄이다(글·--json)' {
        Use-HomePair {
            param($local, $default)
            $parent = Split-Path -Parent $local
            $before = Get-TreeSnapshot $parent
            foreach ($words in 'home check', 'home check --json') {
                $r = Invoke-HomeCli -Words $words -LocalAppData $local
                $r.Exit | Should Be 0
                Get-TreeSnapshot $parent | Should BeExactly $before
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
            Test-Path -LiteralPath $default | Should Be $false
            @(Get-TestLogLines).Count | Should Be 0
        }
    }

    It '자료가 있는 임시 홈도 앞뒤 파일·폴더 목록과 해시가 같고, 파일 이름·내용·방 이름·실제 경로를 내지 않는다' {
        Use-HomePair {
            param($local, $default)
            Set-TestConsent
            $p = Get-KitPaths
            [System.IO.File]::WriteAllText($p.ConfigFile, '{"version":1,"consentAcceptedAt":null,"lastRoom":"비밀방이름","rooms":[{"name":"비밀방이름","type":"normal"}]}', (New-Object System.Text.UTF8Encoding($false)))
            New-Item -ItemType Directory -Path $p.ExportsDir -Force | Out-Null
            [System.IO.File]::WriteAllText([System.IO.Path]::Combine($p.ExportsDir, '비밀방이름.txt'), '비밀 대화 본문', (New-Object System.Text.UTF8Encoding($false)))
            $parent = Split-Path -Parent $local
            $before = Get-TreeSnapshot $parent
            foreach ($words in 'home check', 'home check --json') {
                $r = Invoke-HomeCli -Words $words -LocalAppData $local
                $r.Exit | Should Be 0
                $r.Out | Should Not Match '비밀'
                $r.Out.Contains($env:KAKAO_KIT_HOME) | Should Be $false
                $r.Out.Contains($env:KAKAO_KIT_HOME.Replace('\', '\\')) | Should Be $false
                $r.Out.Contains($local) | Should Be $false
                Get-TreeSnapshot $parent | Should BeExactly $before
            }
        }
    }

    It '--json 은 봉투 한 줄이고 data 는 정한 일곱 칸이며 next(봉투)는 null 이다' {
        Use-HomePair {
            param($local, $default)
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME -Force | Out-Null
            $r = Invoke-HomeCli -Words 'home check --json' -LocalAppData $local
            $r.Exit | Should Be 0
            $r.Out.Trim() | Should Match '\A\{[^\r\n]+\}\z'
            $o = $r.Out | ConvertFrom-Json
            $o.ok | Should Be $true
            $o.code | Should BeExactly 'ok'
            $o.next | Should Be $null
            ($o.data.PSObject.Properties.Name -join ',') | Should BeExactly 'dataDir,dataDirCustom,exportPathOk,currentHasData,defaultHasData,sendPathOk,next'
            $o.data.dataDir | Should BeExactly 'KAKAO_KIT_HOME 지정'
            $o.data.dataDirCustom | Should Be $true
            $o.data.exportPathOk | Should Be $true
            $o.data.currentHasData | Should Be $false
            $o.data.defaultHasData | Should Be $false
            $o.data.sendPathOk | Should Be $true
            $o.data.next | Should BeExactly (Get-Msg -Key 'home.advice.fine')
        }
    }

    It '글 출력은 일곱 줄이고 마지막 줄이 다음 안내다' {
        Use-HomePair {
            param($local, $default)
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME -Force | Out-Null
            $r = Invoke-HomeCli -Words 'home check' -LocalAppData $local
            $lines = @($r.Out.Trim() -split "`r?`n")
            $lines.Count | Should Be 7
            $lines[0] | Should BeExactly (Get-Msg -Key 'home.dataDir' -FormatArgs @('KAKAO_KIT_HOME 지정'))
            $lines[2] | Should BeExactly (Get-Msg -Key 'home.exportPath' -FormatArgs @((Get-Msg -Key 'report.yes')))
            $lines[3] | Should BeExactly (Get-Msg -Key 'home.currentData' -FormatArgs @((Get-Msg -Key 'home.data.none')))
            $lines[5] | Should BeExactly (Get-Msg -Key 'home.sendPath' -FormatArgs @((Get-Msg -Key 'report.yes')))
            $lines[6] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @((Get-Msg -Key 'home.advice.fine')))
        }
    }

    It '없는 하위 명령·남는 인자·모르는 옵션·--human 은 사용법 오류 1 이고 아무것도 만들지 않는다' {
        Use-HomePair {
            param($local, $default)
            $parent = Split-Path -Parent $local
            $before = Get-TreeSnapshot $parent
            foreach ($words in 'home', 'home move', 'home check extra', 'home check --human', 'home CHECK', 'home --json', 'home restore --json', 'home check --bogus --json') {
                $r = Invoke-HomeCli -Words $words -LocalAppData $local
                if ($r.Exit -ne 1) { throw ('expected exit 1 for: ' + $words + ' but got ' + $r.Exit) }
                Get-TreeSnapshot $parent | Should BeExactly $before
            }
        }
    }

    It 'help home 과 help home check 가 명령을 알려 준다' {
        Use-HomePair {
            param($local, $default)
            foreach ($words in 'help home', 'help home check', 'home check --help') {
                $r = Invoke-HomeCli -Words $words -LocalAppData $local
                $r.Exit | Should Be 0
                $r.Out | Should Match 'kakao home check \[--json\]'
            }
        }
    }
}

Describe 'HomeCheck: 소스와 안내' {
    It '점검 코드는 파일을 쓰거나 지우거나 레지스트리·환경 변수를 바꾸거나 파일 내용을 읽지 않고, 기록도 쓰지 않는다' {
        $src = Get-HomeCheckSource
        $code = (@($src -split "`n" | Where-Object { -not $_.TrimStart().StartsWith('#') }) -join "`n")
        $code | Should Not Match 'New-Item|Set-Content|Add-Content|Out-File|Remove-Item|Move-Item|Copy-Item|Rename-Item|WriteAll|AppendAll|CreateDirectory|File\]::(Create|Delete|Move|Copy|Open)'
        $code | Should Not Match 'Get-Content|ReadAll|Get-ChildItem|Enumerate|GetFiles|GetDirectories'
        $code | Should Not Match 'HKCU|HKEY|Registry|SetEnvironmentVariable|setx|Write-KitLog|\$env:[A-Za-z_]+\s*='
    }

    It '경로 거절(export.pathNotAscii)의 다음 안내는 kakao home check 이고 그 문구 뒤에 붙는다' {
        (Get-KitErrorInfo -Key 'export.pathNotAscii').Next | Should BeExactly 'kakao home check'
        Get-KitNextLine -Key 'export.pathNotAscii' -Message (Get-Msg -Key 'export.pathNotAscii') | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @('kakao home check'))
        $script:KitNoNextReasons.ContainsKey('export.pathNotAscii') | Should Be $false
    }

    It '동의 면제 목록에 home check 가 있고 동의 필요 목록에는 없다' {
        . (Join-Path $kitLibDir 'Consent.ps1')
        ($script:ConsentExemptCommands -contains 'home check') | Should Be $true
        ($script:ConsentRequiredCommands -contains 'home check') | Should Be $false
        Test-ConsentRequiredFor -Argv @('home', 'check') | Should Be $false
    }
}

Describe 'HomeCheck: export 가 링크 때문에 거절할 폴더면 exportPathOk 는 true 가 아니다' {
    $fixed = { param($root) [System.IO.DriveType]::Fixed }

    It '데이터 폴더까지의 길·exports·verify 중 링크가 있으면 false, 속성을 못 읽었으면 null 이고, 알려진 링크가 있으면 false 다(지정 권고 없음)' {
        foreach ($case in @(
                @{ Name = 'ancestor'; Link = @('C:\base'); Fail = @(); Want = 'False' },
                @{ Name = 'data'; Link = @('C:\base\kit'); Fail = @(); Want = 'False' },
                @{ Name = 'exports'; Link = @('C:\base\kit\exports'); Fail = @(); Want = 'False' },
                @{ Name = 'verify'; Link = @('C:\base\kit\verify'); Fail = @(); Want = 'False' },
                @{ Name = 'fail-step'; Link = @(); Fail = @('C:\base'); Want = 'null' },
                @{ Name = 'fail-exports'; Link = @(); Fail = @('C:\base\kit\exports'); Want = 'null' },
                @{ Name = 'fail-verify'; Link = @(); Fail = @('C:\base\kit\verify'); Want = 'null' },
                @{ Name = 'fail-and-link'; Link = @('C:\base\kit\verify'); Fail = @('C:\base\kit\exports'); Want = 'False' },
                @{ Name = 'link-and-fail'; Link = @('C:\base\kit\exports'); Fail = @('C:\base\kit\verify'); Want = 'False' })) {
            $script:case = $case
            $attr = {
                param($path)
                if ($script:case.Fail -ccontains $path) { throw (New-Object System.UnauthorizedAccessException) }
                if ($script:case.Link -ccontains $path) { return [System.IO.FileAttributes]'Directory, ReparsePoint' }
                if ((Split-Path -Leaf $path) -in 'config.json', 'state', 'logs', 'manifest.json') { throw (New-Object System.IO.FileNotFoundException) }
                return [System.IO.FileAttributes]::Directory
            }
            $data = Get-HomeCheckData -CurrentDir 'C:\base\kit' -DefaultDir 'C:\default' -Custom $true -DriveType $fixed -Attributes $attr
            $got = if ($null -eq $data.exportPathOk) { 'null' } else { [string]$data.exportPathOk }
            ($case.Name + ' ' + $got) | Should BeExactly ($case.Name + ' ' + $case.Want)
            $data.next | Should Not Be (Get-Msg -Key 'home.advice.set')
            $data.next | Should Not Be (Get-Msg -Key 'home.advice.fine')
        }
    }

    It '아직 만들지 않은 데이터 폴더는 링크가 없으므로 true 다' {
        $attr = { param($path) if ($path -ceq 'C:\') { return [System.IO.FileAttributes]::Directory }; throw (New-Object System.IO.DirectoryNotFoundException) }
        (Get-HomeCheckData -CurrentDir 'C:\base\kit' -DefaultDir 'C:\default' -Custom $true -DriveType $fixed -Attributes $attr).exportPathOk | Should Be $true
    }

    It '실제 연결 지점: 데이터 폴더·exports·verify 중 하나가 링크면 false 다' {
        foreach ($place in 'data', 'exports', 'verify') {
            Use-HomePair {
                param($local, $default)
                $target = [System.IO.Path]::Combine((Split-Path -Parent $local), 'target')
                New-Item -ItemType Directory -Path $target -Force | Out-Null
                $link = if ($place -ceq 'data') { $env:KAKAO_KIT_HOME } else { [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, $place) }
                New-Item -ItemType Directory -Path (Split-Path -Parent $link) -Force | Out-Null
                New-Item -ItemType Junction -Path $link -Value $target | Out-Null
                try {
                    $data = Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true
                    ($place + ' ' + [string]$data.exportPathOk) | Should BeExactly ($place + ' False')
                    $data.next | Should Not Be (Get-Msg -Key 'home.advice.set')
                }
                finally { [System.IO.Directory]::Delete($link) }
            }
        }
    }
}

# KK-LINK2: 보내기가 쓰는 state 파일 4개에 연결이 있거나 확인할 수 없으면 sendPathOk 가 true 가 아니다(logs 는 넣지 않는다).
Describe 'HomeCheck: 보내기 기록 위치(sendPathOk)' {
    $fixed = { param($root) [System.IO.DriveType]::Fixed }

    It 'state 파일 4개 중 하나라도 링크면 false, 링크 없이 못 읽었으면 null, 아니면 true 다(logs 의 링크는 상관없다)' {
        $files = 'send-state.json', 'send-state.json.tmp', 'send-unresolved.json', 'send-unresolved.json.tmp'
        $cases = @(foreach ($f in $files) {
                @{ Name = 'link ' + $f; Link = @('C:\base\kit\state\' + $f); Fail = @(); Want = 'False' }
                @{ Name = 'fail ' + $f; Link = @(); Fail = @('C:\base\kit\state\' + $f); Want = 'null' }
            })
        $cases += @{ Name = 'link state'; Link = @('C:\base\kit\state'); Fail = @(); Want = 'False' }
        $cases += @{ Name = 'fail-and-link'; Link = @('C:\base\kit\state\send-unresolved.json'); Fail = @('C:\base\kit\state\send-state.json'); Want = 'False' }
        $cases += @{ Name = 'link logs'; Link = @('C:\base\kit\logs'); Fail = @(); Want = 'True' }
        $cases += @{ Name = 'plain'; Link = @(); Fail = @(); Want = 'True' }
        foreach ($case in $cases) {
            $script:case = $case
            $attr = {
                param($path)
                if ($script:case.Fail -ccontains $path) { throw (New-Object System.UnauthorizedAccessException) }
                if ($script:case.Link -ccontains $path) { return [System.IO.FileAttributes]'Directory, ReparsePoint' }
                if ((Split-Path -Leaf $path) -in 'config.json', 'logs', 'manifest.json') { throw (New-Object System.IO.FileNotFoundException) }
                return [System.IO.FileAttributes]::Directory
            }
            $data = Get-HomeCheckData -CurrentDir 'C:\base\kit' -DefaultDir 'C:\default' -Custom $true -DriveType $fixed -Attributes $attr
            $got = if ($null -eq $data.sendPathOk) { 'null' } else { [string]$data.sendPathOk }
            ($case.Name + ' ' + $got) | Should BeExactly ($case.Name + ' ' + $case.Want)
        }
    }

    It '판정할 수 없는 경로(네트워크·상대 경로·네트워크 드라이브·빈 값)는 null 이고 속성을 묻지 않는다' {
        $script:asked = 0
        $attr = { param($path) $script:asked++; [System.IO.FileAttributes]::Directory }
        foreach ($path in '\\server\share\kit', 'relative\kit', 'C:kit', '\kit', 'uKitHome:\kit', '') {
            $data = Get-HomeCheckData -CurrentDir $path -DefaultDir 'C:\default' -Custom $true -DriveType $fixed -Attributes $attr
            ($path + ' ' + ($null -eq $data.sendPathOk)) | Should BeExactly ($path + ' True')
        }
        $net = { param($root) [System.IO.DriveType]::Network }
        $script:asked = 0
        (Get-HomeCheckData -CurrentDir 'C:\base\kit' -DefaultDir 'C:\default' -Custom $true -DriveType $net -Attributes $attr).sendPathOk | Should Be $null
    }

    It '실제 연결: state 폴더가 링크면 exportPathOk 는 true 인데 sendPathOk 는 false 이고 글 출력도 아니오다' {
        Use-HomePair {
            param($local, $default)
            $target = [System.IO.Path]::Combine((Split-Path -Parent $local), 'target')
            New-Item -ItemType Directory -Path $target -Force | Out-Null
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME -Force | Out-Null
            $link = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'state')
            New-Item -ItemType Junction -Path $link -Value $target | Out-Null
            try {
                $data = Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true
                [string]$data.exportPathOk | Should BeExactly 'True'
                [string]$data.sendPathOk | Should BeExactly 'False'
                $r = Invoke-HomeCli -Words 'home check' -LocalAppData $local
                $lines = @($r.Out.Trim() -split "`r?`n")
                $lines[5] | Should BeExactly (Get-Msg -Key 'home.sendPath' -FormatArgs @((Get-Msg -Key 'home.sendPath.linked')))
                @(Get-ChildItem -LiteralPath $target -Force).Count | Should Be 0
            }
            finally { [System.IO.Directory]::Delete($link) }
        }
    }
}

# MOVE-1227: KAKAO_KIT_HOME 으로 지정한 폴더가 없거나 파일이면 "괜찮음"이라 하지 않고 그것부터 알린다.
Describe 'HomeCheck: 지정한 데이터 폴더가 없거나 파일일 때' {
    It '없다고 확인되지 않은 경우(접근 거절·경로가 너무 김·입출력 오류·드라이브 루트 못 찾음)는 "폴더가 없습니다"라고 말하지 않는다' {
        foreach ($type in 'System.UnauthorizedAccessException', 'System.IO.PathTooLongException', 'System.IO.IOException', 'System.ArgumentException') {
            $state = Get-KitHomeState -Path 'C:\kit' -Attributes { param($path) if ($path -ceq 'C:\') { return [System.IO.FileAttributes]::Directory }; throw (New-Object $type) }
            ($type + ' ' + $state) | Should BeExactly ($type + ' unknown')
            ($null -eq (Get-KitHomeNotice -State $state)) | Should Be $true
        }
        Get-KitHomeState -Path 'C:\kit' -Attributes { param($path) throw (New-Object System.IO.DirectoryNotFoundException) } | Should BeExactly 'unknown'
        # home check 의 자료 확인도 같다: 루트를 못 찾으면 "자료 없음"이 아니라 확인 불가다.
        ($null -eq (Test-HomeKitData -Dir 'C:\kit' -Attributes { param($path) throw (New-Object System.IO.DirectoryNotFoundException) })) | Should Be $true
        foreach ($type in 'System.IO.FileNotFoundException', 'System.IO.DirectoryNotFoundException') {
            Get-KitHomeState -Path 'C:\kit' -Attributes { param($path) if ($path -ceq 'C:\') { return [System.IO.FileAttributes]::Directory }; throw (New-Object $type) } | Should BeExactly 'missing'
        }
    }

    It '폴더 상태 확인은 링크 너머·드라이브 문자가 아닌 경로·별칭 드라이브를 조회하지 않는다' {
        $script:seen = New-Object System.Collections.ArrayList
        $attr = {
            param($path)
            [void]$script:seen.Add($path)
            if ($path -ceq 'C:\up\link') { return ([System.IO.FileAttributes]::Directory -bor [System.IO.FileAttributes]::ReparsePoint) }
            return [System.IO.FileAttributes]::Directory
        }
        Get-KitHomeState -Path 'C:\up\link\kit' -Attributes $attr | Should BeExactly 'unknown'
        ($script:seen -join ',') | Should BeExactly 'C:\,C:\up,C:\up\link'
        $script:seen.Clear()
        # Mock 은 이 Describe 의 뒤 시험에도 남으므로 X: 만 별칭으로 만들고 다른 글자는 볼륨으로 둔다.
        Mock Get-HomeDriveTarget { if ($Drive -ceq 'X:') { return '\??\C:\base' }; return '\Device\HarddiskVolume3' }
        foreach ($bad in '\\server\share\kit', '//server/share/kit', 'relative\kit', 'C:kit', 'HKCU:\Software\KakaoKit', 'X:\kit', 'C:\kit\..\other') {
            ($bad + ' ' + (Get-KitHomeState -Path $bad -Attributes $attr)) | Should BeExactly ($bad + ' unknown')
        }
        $script:seen.Count | Should Be 0
    }

    It '폴더가 없으면 화면·--json 의 안내가 folderMissing 이고, 종료 0 이며, 아무것도 만들지 않는다' {
        Use-HomePair {
            param($local, $default)
            $parent = Split-Path -Parent $local
            $before = Get-TreeSnapshot $parent
            $r = Invoke-HomeCli -Words 'home check' -LocalAppData $local
            $r.Exit | Should Be 0
            $lines = @($r.Out.Trim() -split "`r?`n")
            $lines.Count | Should Be 7
            $lines[6] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @((Get-Msg -Key 'home.folderMissing')))
            $o = (Invoke-HomeCli -Words 'home check --json' -LocalAppData $local).Out | ConvertFrom-Json
            $o.ok | Should Be $true
            $o.data.next | Should BeExactly (Get-Msg -Key 'home.folderMissing')
            ($o.data.PSObject.Properties.Name -join ',') | Should BeExactly 'dataDir,dataDirCustom,exportPathOk,currentHasData,defaultHasData,sendPathOk,next'
            Get-TreeSnapshot $parent | Should BeExactly $before
            (Get-Msg -Key 'home.folderMissing') | Should Match '동의하지 말고'
            (Get-Msg -Key 'home.folderMissing') | Should Match '처음이라면 그대로 진행'
        }
    }

    It '기본 위치에 자료가 있어도 지정한 폴더가 없다는 안내가 먼저다. 기본 위치를 쓰는 경우(지정 안 함)는 이 안내를 내지 않는다' {
        Use-HomePair {
            param($local, $default)
            New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($default, 'state')) -Force | Out-Null
            (Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true).next | Should BeExactly (Get-Msg -Key 'home.folderMissing')
            (Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $false).next | Should BeExactly (Get-Msg -Key 'home.advice.keep')
        }
    }

    It 'KAKAO_KIT_HOME 이 파일이면 내보낼 수 있다·기록 위치 점검 통과라고 하지 않고 파일이라고 알린다(파일은 그대로)' {
        Use-HomePair {
            param($local, $default)
            [System.IO.File]::WriteAllText($env:KAKAO_KIT_HOME, 'x')
            $data = Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $true
            [string]$data.exportPathOk | Should BeExactly 'False'
            [string]$data.sendPathOk | Should BeExactly 'False'
            $data.next | Should BeExactly (Get-Msg -Key 'home.folderFile')
            $r = Invoke-HomeCli -Words 'home check' -LocalAppData $local
            $r.Exit | Should Be 0
            $lines = @($r.Out.Trim() -split "`r?`n")
            $lines[5] | Should BeExactly (Get-Msg -Key 'home.sendPath' -FormatArgs @((Get-Msg -Key 'report.no')))
            $lines[6] | Should BeExactly (Get-Msg -Key 'error.next' -FormatArgs @((Get-Msg -Key 'home.folderFile')))
            [System.IO.File]::ReadAllText($env:KAKAO_KIT_HOME) | Should BeExactly 'x'
        }
    }

    It '빠진 드라이브(이름표 없음)는 폴더 만들기를 권하지 않는 드라이브 안내이고 그 드라이브에는 아무것도 묻지 않는다' {
        $script:asked = 0
        $attr = { param($path) $script:asked++; return [System.IO.FileAttributes]::Directory }
        Mock Get-HomeDriveTarget { if ($Drive -ceq 'X:') { return $null }; return '\Device\HarddiskVolume3' }
        $data = Get-HomeCheckData -CurrentDir 'X:\kit' -DefaultDir 'C:\default' -Custom $true -Attributes $attr -DriveType { param($root) [System.IO.DriveType]::Fixed }
        $data.next | Should BeExactly (Get-Msg -Key 'home.driveMissing')
        ($null -eq $data.currentHasData) | Should Be $true
        $data.next | Should Match '동의하지 말고'
        $data.next | Should Not Match '처음이라면|만듭니다'
        $script:asked = 0
        Get-KitHomeState -Path 'X:\kit' -Attributes $attr | Should BeExactly 'nodrive'
        Get-KitHomeNotice -State 'nodrive' | Should BeExactly (Get-Msg -Key 'home.driveMissing')
        $script:asked | Should Be 0
    }

    It '드라이브 확인에 실패하면 "드라이브가 없다"고 하지 않고 확인 불가다' {
        Mock Get-HomeDriveTarget { if ($Drive -ceq 'X:') { throw (New-Object System.ComponentModel.Win32Exception(5)) }; return '\Device\HarddiskVolume3' }
        $state = Get-KitHomeState -Path 'X:\kit'
        $state | Should BeExactly 'unknown'
        ($null -eq (Get-KitHomeNotice -State $state)) | Should Be $true
        (Get-HomeCheckData -CurrentDir 'X:\kit' -DefaultDir 'X:\default' -Custom $true).next | Should BeExactly (Get-Msg -Key 'home.advice.unknown')
    }

    It '설정 임시본(config.json.tmp)만 남아 있어도 자료 있음이고, 내보낼 수 없는 위치여도 다른 위치를 지정하라고 하지 않는다' {
        Use-HomePair {
            param($local, $default)
            $korean = [System.IO.Path]::Combine((Split-Path -Parent $local), '홍길동')
            New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($korean, 'logs')) -Force | Out-Null
            [System.IO.File]::WriteAllText([System.IO.Path]::Combine($korean, 'manifest.json'), '{}')
            (Get-HomeCheckData -CurrentDir $korean -DefaultDir $default -Custom $false).next | Should BeExactly (Get-Msg -Key 'home.advice.set')
            [System.IO.File]::WriteAllText([System.IO.Path]::Combine($korean, 'config.json.tmp'), '{}')
            $data = Get-HomeCheckData -CurrentDir $korean -DefaultDir $default -Custom $false
            $data.currentHasData | Should Be $true
            $data.next | Should BeExactly (Get-Msg -Key 'home.advice.keep')
        }
    }

    It 'logs·manifest.json 만 있으면 자료 없음이고, 설정·보낸 기록·보관 대화가 하나라도 함께 있으면 있음이다' {
        Use-HomePair {
            param($local, $default)
            New-Item -ItemType Directory -Path ([System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'logs')) -Force | Out-Null
            [System.IO.File]::WriteAllText([System.IO.Path]::Combine($env:KAKAO_KIT_HOME, 'manifest.json'), '{}')
            Test-HomeKitData -Dir $env:KAKAO_KIT_HOME | Should Be $false
            (Get-HomeCheckData -CurrentDir $env:KAKAO_KIT_HOME -DefaultDir $default -Custom $false).next | Should BeExactly (Get-Msg -Key 'home.advice.fine')
            foreach ($item in $script:DataItems) {
                $path = [System.IO.Path]::Combine($env:KAKAO_KIT_HOME, $item)
                New-Item -ItemType Directory -Path $path -Force | Out-Null
                ($item + ' ' + (Test-HomeKitData -Dir $env:KAKAO_KIT_HOME)) | Should BeExactly ($item + ' True')
                [System.IO.Directory]::Delete($path)
            }
        }
    }

    It '보내기 기록 문구는 저장해 보지 않았다고 말하고 "쓸 수 있음"이라 하지 않는다' {
        (Get-Msg -Key 'home.sendPath' -FormatArgs @('예')) | Should Match '저장은 해 보지 않음'
        (Get-Msg -Key 'home.sendPath' -FormatArgs @('예')) | Should Not Match '쓸 수 있음'
        (Get-Msg -Key 'home.advice.fine') | Should Match '저장은 해 보지 않았습니다'
    }
}
