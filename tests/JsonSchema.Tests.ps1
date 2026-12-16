# --json 출력 모양과 docs\ai\json-schema.md 가 같은지 본다. 카카오톡·실제 PATH·레지스트리를 건드리지 않는다(가짜 제공자, 임시 KAKAO_KIT_HOME, 없는 시험 전용 키).
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Manifest', 'Clip', 'InputProbe', 'Status', 'Room', 'Foreground', 'Verify', 'Parse', 'Export', 'Search', 'Exporter', 'Send', 'InfoCommands', 'Consent', 'ErrorCodes', 'Help', 'Uninstall', 'PathRegistry', 'ExportCommand', 'OpenCommand', 'SendCommand', 'HomeCheck')
. (Join-Path $here '_Load.ps1')

# open·export 의 가짜 카카오톡은 그 명령 시험의 것을 그대로 쓴다(함수 정의와 값만 가져오고 시험은 돌리지 않는다).
foreach ($source in 'OpenCommand.Tests.ps1', 'ExportCommand.Tests.ps1') {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $here $source), [ref]$null, [ref]$null)
    $text = @($ast.EndBlock.Statements | Where-Object {
            $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -or
            ($_ -is [System.Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -notin '$here', '$libs')
        } | ForEach-Object { $_.Extent.Text }) -join "`n"
    . ([scriptblock]::Create($text))
}

# send 의 가짜 카카오톡은 보내기 시험의 제공자 함수 하나만 가져온다.
$sendAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $here 'Send.Tests.ps1'), [ref]$null, [ref]$null)
. ([scriptblock]::Create((@($sendAst.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq 'New-FakeSendProvider' })[0].Extent.Text)))

$SchemaFile = Join-Path $kitRoot 'docs\ai\json-schema.md'
# 문서의 "### <이름>" 절 아래 표 행(| `필드` | 형 | 설명 |)을 읽는다. 순서를 지킨다.
function Read-SchemaDoc {
    $sections = [ordered]@{}
    $name = $null
    foreach ($line in [System.IO.File]::ReadAllLines($SchemaFile, [System.Text.Encoding]::UTF8)) {
        if ($line -cmatch '\A###\s+(.+?)\s*\z') { $name = $Matches[1]; $sections[$name] = [ordered]@{}; continue }
        if ($line -cmatch '\A##\s') { $name = $null; continue }
        if ($null -ne $name -and $line -cmatch '\A\|\s*`([^`]+)`\s*\|\s*([^|]+?)\s*\|') { $sections[$name][$Matches[1]] = @($Matches[2] -split '\s*/\s*') }
    }
    return $sections
}

function Get-JsonTypeName($Value) {
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [bool]) { return 'boolean' }
    if ($Value -is [string]) { return 'string' }
    if ($Value -is [array]) { return 'array' }
    if ($Value -is [System.Management.Automation.PSCustomObject]) { return 'object' }
    return 'number'
}
# 실제 출력의 필드 목록: 처음 나온 순서대로 "필드 -> 본 형들". 객체 배열의 안쪽은 "필드[].이름".
function Add-JsonShape($Object, [string]$Prefix, $Into) {
    foreach ($p in $Object.PSObject.Properties) {
        $path = $Prefix + $p.Name
        if (-not $Into.Contains($path)) { $Into[$path] = New-Object System.Collections.ArrayList }
        $value = $p.Value
        $type = Get-JsonTypeName $value
        if (-not $Into[$path].Contains($type)) { [void]$Into[$path].Add($type) }
        if ($type -eq 'object') { Add-JsonShape $value ($path + '.') $Into }
        elseif ($type -eq 'array') { foreach ($e in $value) { if ((Get-JsonTypeName $e) -eq 'object') { Add-JsonShape $e ($path + '[].') $Into } } }
    }
}

# 본문을 실행하며 표준 출력·표준 오류를 따로 받는다.
function Invoke-Captured([scriptblock]$Body) {
    $oldOut = [Console]::Out; $oldErr = [Console]::Error
    $out = New-Object IO.StringWriter; $err = New-Object IO.StringWriter
    try { [Console]::SetOut($out); [Console]::SetError($err); $all = @(& $Body 6>$null) }
    finally { [Console]::SetOut($oldOut); [Console]::SetError($oldErr) }
    $lines = @($out.ToString().Trim() -split "`r?`n")
    @{ Exit = $all[-1]; Lines = $lines.Count; Out = $out.ToString(); Err = $err.ToString(); Json = ($lines[0] | ConvertFrom-Json) }
}
function Invoke-Router([string[]]$Argv) {
    . (Join-Path $kitRoot 'src\kakao.ps1')
    Invoke-Captured { Invoke-KakaoCommand -Argv $Argv }
}

$SecretRoom = '극비방표식'
$SecretBody = '본문표식본문'
function New-SchemaRoom([string]$Name, [bool]$AiRead = $true) { [pscustomobject]@{ name = $Name; type = 'open'; verified = $true; canRead = $true; canSend = $true; selfOnly = $true; aiRead = $AiRead; aiSend = $false } }
# 동의, 방 하나(이름에 표식), 그 방의 보관 내용(본문에 표식)과 만든 것 목록.
function Set-SchemaHome {
    Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $SecretRoom; rooms = @((New-SchemaRoom $SecretRoom)) })
    $p = Join-Path $env:KAKAO_KIT_HOME 'sample.txt'
    [System.IO.File]::WriteAllText($p, ((@(($SecretRoom + ' 님과 카카오톡 대화'), '저장한 날짜 : 2026-10-27 04:10:00', '', '--------------- 2026년 10월 21일 수요일 ---------------', ('[나] [오전 9:05] ' + $SecretBody)) -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($true)))
    Update-ExportStore -Room $SecretRoom -SourcePath $p -Now ([datetime]'2026-10-27T04:10:00') | Out-Null
    Remove-Item -LiteralPath $p -Force
}

# read·search 함수를 바로 부른다(봉투를 쓰는 Write-InfoJson 은 kakao.ps1 에 있다).
function Invoke-Info([scriptblock]$Body) {
    . (Join-Path $kitRoot 'src\kakao.ps1')
    Invoke-Captured $Body
}

function Get-StatusSample {
    $install = @{ RegistryVersion = { '1.2.3.4' }; Processes = { @() } }
    $send = @{ Ready = { $false } }
    . (Join-Path $kitRoot 'src\kakao.ps1')
    Invoke-Captured { Write-InfoJson -Code 0 -Data (Get-StatusJsonData -InstallProvider $install -SendProvider $send -PathValue '' -KitRoot $kitRoot) }
}
function Get-PathStatusSample {
    # 없는 시험 전용 키를 읽기만 한다. 실제 PATH 와 키트 기록 위치는 읽지 않는다.
    $tag = 'KakaoKitTest-' + [guid]::NewGuid().ToString('N')
    $settings = @{ EnvironmentKey = "HKCU:\Software\$tag\Env"; RecordKey = "HKCU:\Software\$tag\Record"; Folder = $kitRoot; LockName = 'Local\' + $tag; Broadcast = { } }
    . (Join-Path $kitRoot 'src\kakao.ps1')
    Invoke-Captured { Write-InfoJson -Code 0 -Data (Get-KitPathStatusData -Settings $settings) }
}
function Get-HomeCheckSample {
    # 지금 위치와 기본 위치를 모두 임시 폴더로 넣는다(실제 %LOCALAPPDATA%\KakaoKit 를 보지 않는다).
    $current = $env:KAKAO_KIT_HOME
    $default = Join-Path $current 'default-location'
    . (Join-Path $kitRoot 'src\kakao.ps1')
    Invoke-Captured { Write-InfoJson -Code 0 -Data (Get-HomeCheckData -CurrentDir $current -DefaultDir $default -Custom $true) }
}
function Get-OpenSample {
    Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @((New-OpenRoom '테스트방' 'open' $true)) })
    $f = New-OpenFlow
    Invoke-OpenJson @('--room', '테스트방') $f.Provider
}
function Get-ExportSample {
    Set-XRooms @((New-XRoom 'normal' $true))
    $f = New-FakeExportFlow
    Invoke-XJson @('테스트방') $f.Provider
}

function Get-SendSample {
    Set-SchemaHome
    Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @([pscustomobject]@{ name = $SecretRoom; type = 'open'; verified = $true; canRead = $true; canSend = $true; selfOnly = $true; aiRead = $false; aiSend = $true; noDraft = $true }) })
    $file = Join-Path $TestDrive 'send.txt'
    [System.IO.File]::WriteAllText($file, $SecretBody, (New-Object System.Text.UTF8Encoding($false)))
    $f = New-FakeSendProvider
    $f.Verify = $true
    . (Join-Path $kitRoot 'src\kakao.ps1')
    Invoke-Captured { Invoke-SendCommand -Argv @('--room', $SecretRoom, '--file', $file, '--attempt-id', 'schema-1', '--yes') -Provider $f.Provider -Json }
}

# 명령 이름(문서의 절 이름) -> 표본을 만드는 방법. 각 표본은 새 임시 폴더에서 돌린다.
$SampleMakers = [ordered]@{
    'version'        = { Invoke-Router @('version', '--json') }
    'status'         = { Set-SchemaHome; Get-StatusSample }
    'rooms list'     = { Set-SchemaHome; Invoke-Router @('rooms', 'list', '--json') }
    'consent status' = { Set-SchemaHome; Invoke-Router @('consent', 'status', '--json') }
    'read'           = { Set-SchemaHome; Invoke-Info { Invoke-ReadCommand -Argv @($SecretRoom) -Json } }
    'search'         = { Set-SchemaHome; Invoke-Info { Invoke-SearchCommand -Argv @($SecretBody) -Json } }
    'help'           = { Invoke-Router @('help', '--json') }
    'uninstall'      = { Set-SchemaHome; Invoke-Router @('uninstall', '--json') }
    'path status'    = { Get-PathStatusSample }
    'home check'     = { Get-HomeCheckSample }
    'open'           = { Get-OpenSample }
    'export'         = { Get-ExportSample }
    'login'          = { Invoke-Router @('login', '--json') }
    'update'         = { Invoke-Router @('update', '--json') }
    'send'           = { Get-SendSample }
}
function Test-DataMatchesDoc([string]$Name) {
    $doc = Read-SchemaDoc
    Use-TempHome {
        function Test-InputRedirected { return $false }
        $r = & $SampleMakers[$Name]
        $r.Exit | Should Be 0
        $r.Lines | Should Be 1
        ($r.Json.PSObject.Properties.Name -join ',') | Should BeExactly (@($doc['envelope'].Keys) -join ',')
        $shape = [ordered]@{}
        Add-JsonShape $r.Json.data '' $shape
        (@($shape.Keys) -join "`n") | Should BeExactly (@($doc[$Name].Keys) -join "`n")
        $wrong = @(foreach ($path in $shape.Keys) { foreach ($t in $shape[$path]) { if ($doc[$Name][$path] -notcontains $t) { $path + ':' + $t } } })
        ($wrong -join ',') | Should BeNullOrEmpty
    }
}

Describe 'json-schema: 문서의 필드 목록·순서·형이 실제 출력과 같다' {
    It '문서의 절은 --json 을 받는 명령 전부와 봉투다' {
        $doc = Read-SchemaDoc
        (@($doc.Keys) -join ',') | Should BeExactly ((@('envelope') + @($SampleMakers.Keys)) -join ',')
        $withJson = @(foreach ($c in $script:KitHelpCommands) {
                foreach ($leaf in @(@{ Path = $c.Name; Leaf = $c }) + @($c.Subs | ForEach-Object { @{ Path = ($c.Name + ' ' + $_.Name); Leaf = $_ } })) {
                    if (@($leaf.Leaf.Options | Where-Object { $_.Name -ceq '--json' }).Count -gt 0) { $leaf.Path }
                }
            })
        foreach ($path in $withJson) {
            $section = if ($path -ceq 'consent') { 'consent status' } else { $path }
            @($doc.Keys) -ccontains $section | Should Be $true
        }
    }
    It 'version' { Test-DataMatchesDoc 'version' }
    It 'status' { Test-DataMatchesDoc 'status' }
    It 'rooms list' { Test-DataMatchesDoc 'rooms list' }
    It 'consent status' { Test-DataMatchesDoc 'consent status' }
    It 'read' { Test-DataMatchesDoc 'read' }
    It 'search' { Test-DataMatchesDoc 'search' }
    It 'help' { Test-DataMatchesDoc 'help' }
    It 'uninstall' { Test-DataMatchesDoc 'uninstall' }
    It 'path status' { Test-DataMatchesDoc 'path status' }
    It 'home check' { Test-DataMatchesDoc 'home check' }
    It 'open' { Test-DataMatchesDoc 'open' }
    It 'export' { Test-DataMatchesDoc 'export' }
    It 'login' { Test-DataMatchesDoc 'login' }
    It 'update' { Test-DataMatchesDoc 'update' }
    It 'send' { Test-DataMatchesDoc 'send' }

    It '멈춤 봉투도 같은 최상위 키 순서이고 data 는 null 이다' {
        $doc = Read-SchemaDoc
        Use-TempHome {
            foreach ($words in @('read,x,--json', 'login,x,--json', 'search,x,--limit,0,--json', 'consent,--human,--json')) {
                $r = Invoke-Router ($words -split ',')
                $r.Exit | Should Not Be 0
                $r.Lines | Should Be 1
                ($r.Json.PSObject.Properties.Name -join ',') | Should BeExactly (@($doc['envelope'].Keys) -join ',')
                foreach ($p in $r.Json.PSObject.Properties) { ($doc['envelope'][$p.Name] -contains (Get-JsonTypeName $p.Value)) | Should Be $true }
            }
        }
    }

    It '날짜는 ISO-8601 이고 문서가 그 형식을 적는다' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-SchemaHome
            (& $SampleMakers['read']).Json.data.messages[0].timestamp | Should BeExactly '2026-10-21T09:05'
            (Invoke-Info { Invoke-SearchCommand -Argv @($SecretBody) -Json }).Json.data.messages[0].timestamp | Should BeExactly '2026-10-21T09:05'
            (Invoke-Router @('consent', 'status', '--json')).Json.data.acceptedAt | Should BeExactly '2026-11-20T09:00:00'
        }
        $text = [System.IO.File]::ReadAllText($SchemaFile, [System.Text.Encoding]::UTF8)
        $text | Should Match 'yyyy-MM-ddTHH:mm'
        $text | Should Match 'yyyy-MM-ddTHH:mm:ss'
        $text | Should Match '기본 20'
        $text | Should Match '최대 100'
    }
}

Describe 'json-schema: 방 이름·본문은 read·search·rooms list 밖에 나오지 않는다' {
    It '나머지 조회와 멈춤 봉투에는 방 이름과 본문이 없다' {
        Use-TempHome {
            function Test-InputRedirected { return $false }
            Set-SchemaHome
            $results = @(
                (Invoke-Router @('version', '--json')), (Get-StatusSample), (Invoke-Router @('consent', 'status', '--json')), (Invoke-Router @('help', '--json')),
                (Invoke-Router @('uninstall', '--json')), (Get-PathStatusSample), (Invoke-Router @('login', '--json')), (Invoke-Router @('update', '--json')),
                (Invoke-Info { Invoke-ReadCommand -Argv @($SecretRoom, '--last', '0') -Json }),
                (Invoke-Router @('rooms', 'add', $SecretRoom, '--human', '--json')),
                (Invoke-Info { Invoke-SearchCommand -Argv @($SecretBody, '--limit', '101') -Json })
            )
            foreach ($r in $results) { ($r.Out + $r.Err).Contains($SecretRoom) | Should Be $false; ($r.Out + $r.Err).Contains($SecretBody) | Should Be $false }
            (Invoke-Router @('rooms', 'list', '--json')).Out.Contains($SecretBody) | Should Be $false
        }
    }
}

# 사람 전용 명령 + --json 은 새 프로세스로 돌린다. 시험용 복사본의 PathRegistry 는 불려 오면 표식 파일을 남긴다(실제 레지스트리를 읽을 일이 없음을 보인다).
function Get-HomeSnapshot {
    if (-not (Test-Path -LiteralPath $env:KAKAO_KIT_HOME)) { return '(데이터 폴더 없음)' }
    @(Get-ChildItem -LiteralPath $env:KAKAO_KIT_HOME -Recurse -Force | Sort-Object FullName | ForEach-Object {
            if ($_.PSIsContainer) { $_.FullName } else { $_.FullName + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
        }) -join "`n"
}
function Invoke-HumanJsonRefusals {
    $dir = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'copy'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $kitRoot 'src') -Destination $dir -Recurse -Force
    $marker = Join-Path $dir 'registry-loaded'
    [System.IO.File]::WriteAllText((Join-Path $dir 'src\lib\PathRegistry.ps1'), "[System.IO.File]::WriteAllText('$marker', 'x')", (New-Object System.Text.UTF8Encoding($true)))
    foreach ($words in @(
            "rooms add $SecretRoom --type open --human --json", "rooms remove $SecretRoom --human --json", "rooms set $SecretRoom --ai-read on --json",
            'consent --human --json', 'uninstall --human --json', 'path add --human --json', 'path remove --human --json')) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'powershell.exe'
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $dir 'src\kakao.ps1') + '" ' + $words
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
        $p = [System.Diagnostics.Process]::Start($psi)
        $p.StandardInput.Close()
        $out = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd()
        $p.WaitForExit()
        $p.ExitCode | Should Be 7
        $o = $out.Trim() | ConvertFrom-Json
        $o.code | Should BeExactly 'human.required'
        $o.needsHuman | Should BeExactly 'human'
        ($out + $err).Contains($SecretRoom) | Should Be $false
    }
    Test-Path -LiteralPath $marker | Should Be $false
}

Describe 'json-schema: 사람 전용 변경 명령의 --json 은 항상 거절한다' {
    It '동의 전: 7 human.required, 파일·폴더·로그 변화 0, 레지스트리 부품을 부르지 않음' {
        Use-TempHome {
            $before = Get-HomeSnapshot
            Invoke-HumanJsonRefusals
            Get-HomeSnapshot | Should BeExactly $before
        }
    }
    It '동의 후: 설정·보관 파일 해시 불변, 로그 0줄' {
        Use-TempHome {
            Set-SchemaHome
            $before = Get-HomeSnapshot
            Invoke-HumanJsonRefusals
            Get-HomeSnapshot | Should BeExactly $before
            Test-Path -LiteralPath (Join-Path (Get-KitPaths).LogsDir 'kakao.log') | Should Be $false
        }
    }
}
