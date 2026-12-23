# 제거 미리보기(kakao uninstall). 아무것도 지우지 않는다. 모두 임시 폴더(KAKAO_KIT_HOME)와 합성 자료로만 시험한다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Manifest', 'Log', 'Uninstall', 'UninstallRun')
. (Join-Path $here '_Load.ps1')

$router = Join-Path $kitRoot 'src\kakao.ps1'

# 새 프로세스로 명령을 돌린다(KAKAO_KIT_HOME 은 Use-TempHome 이 정한 값을 물려받는다).
function Invoke-UninstallCli {
    param([string]$Words = '', [string]$Script = $router)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $Script + '" uninstall ' + $Words
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $proc = [Diagnostics.Process]::Start($psi)
    try {
        $stdout = $proc.StandardOutput.ReadToEndAsync()
        $stderr = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        return @{ Code = $proc.ExitCode; Out = $stdout.Result.Trim(); Err = $stderr }
    }
    finally { $proc.Dispose() }
}

# 제거 시험의 임시 폴더는 키트 안에 만들지 않는다(키트 안은 보호 폴더라 미리보기가 거절한다). 그래서 tests 폴더를 후보에 넣지 않는다.
# 남은 후보를 모두 못 쓰면 Use-TempHome 이 "시험 폴더를 만들 수 없습니다"로 멈춘다.
function Use-OutsideTempHome {
    param(
        [scriptblock]$Body,
        [string[]]$Roots = @($env:TMP, $env:TEMP, [Environment]::GetFolderPath('CommonDocuments')),
        [string]$Kit = $kitRoot
    )
    # 글자 경로가 아니라 실제 경로로 비교한다: 연결 지점·별칭 드라이브로 키트 안을 가리키는 후보도 뺀다. 확인할 수 없는 후보도 뺀다.
    $realKit = Resolve-KitRealPath $Kit
    $outside = @($Roots | Where-Object {
            $real = if ($_) { Resolve-KitRealPath $_ }
            $real -and -not $real.StartsWith($realKit, [System.StringComparison]::OrdinalIgnoreCase)
        })
    Use-TempHome -Body $Body -Roots $outside
}

function New-TestFile([string]$Relative, [string]$Text = 'x') {
    $path = [System.IO.Path]::Combine((Get-KitPaths).DataDir, $Relative)
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $path))
    [System.IO.File]::WriteAllText($path, $Text)
}
function Save-TestManifest([string[]]$Items, [bool]$CreatedDataDir = $true) {
    $doc = [ordered]@{ version = 1; createdDataDir = $CreatedDataDir; items = [string[]]$Items }
    New-TestFile 'manifest.json' (ConvertTo-Json -InputObject $doc)
}
# 데이터 폴더의 모든 폴더 이름, 파일 내용 해시와 고친 시각. 미리보기 전후가 같아야 한다.
function Get-TestSnapshot {
    $root = (Get-KitPaths).DataDir
    $rows = @(Get-ChildItem -LiteralPath $root -Recurse -Force | Sort-Object FullName | ForEach-Object {
            if ($_.PSIsContainer) { 'D ' + $_.FullName }
            else { 'F ' + $_.FullName + ' ' + (Get-FileHash -LiteralPath $_.FullName).Hash + ' ' + $_.LastWriteTimeUtc.Ticks }
        })
    return ($rows -join "`n")
}
function Get-TestItem($Preview, [string]$Name) { return @($Preview.items | Where-Object { $_.item -ceq $Name })[0] }

$hex = '0123456789ab'
$otherHex = 'ba9876543210'
$room = '시험방'

# 다섯 분류의 키트 파일과, 키트 이름이 아닌 파일·목록에 없는 방 폴더를 함께 만든다.
function New-TestData {
    foreach ($name in 'config.json', 'config.json.tmp', 'logs\kakao.log', 'logs\kakao.log.3', 'state\send-state.json', 'state\send-state.json.tmp',
        'verify\v0123456789ab.txt', "exports\$room-$hex\latest.txt", "exports\$room-$hex\latest.txt.tmp", "exports\$room-$hex\snapshot-20261215-101010.txt",
        "exports\$room-$hex\snapshot-20261215-101011.txt.tmp") { New-TestFile $name }
    # 목록을 바꿔 넣다 끊겨 남은 임시 파일: 누가 만들었는지 확인할 수 없어 남길 파일로 센다.
    New-TestFile 'manifest.json.0123456789abcdef0123456789abcdef.tmp'
    foreach ($name in 'memo.txt', 'logs\kakao.log.4', 'logs\note.log', 'state\other.json', 'verify\mine.txt', "exports\$room-$hex\memo.txt",
        "exports\$room-$otherHex\latest.txt", "exports\$room-$hex\sub\latest.txt", 'Config.json.bak') { New-TestFile $name }
}
$targetCount = 7
# 목록에 파일 단위 기록이 없는 임시 파일(.tmp) 4개도 남길 파일이다.
$keptCount = 14

Describe 'Uninstall: 미리보기가 세는 것' {
    It 'says there is no data folder and does not make one' {
        Use-OutsideTempHome {
            $p = Get-KitUninstallPreview
            $p.dataDirExists | Should Be $false
            $p.manifest | Should Be 'missing'
            @($p.items).Count | Should Be 0
            $p.keptFiles | Should Be 0
            $r = Invoke-UninstallCli
            $r.Code | Should Be 0
            $r.Out.Contains((Get-Msg -Key 'uninstall.noFolder')) | Should Be $true
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It 'keeps every file when there is no manifest' {
        Use-OutsideTempHome {
            New-TestFile 'config.json'
            New-TestFile 'logs\kakao.log'
            $p = Get-KitUninstallPreview
            $p.manifest | Should Be 'missing'
            @($p.items).Count | Should Be 0
            $p.keptFiles | Should Be 2
            (Invoke-UninstallCli).Out.Contains((Get-Msg -Key 'uninstall.manifestMissing')) | Should Be $true
        }
    }

    It 'keeps every file when the manifest is damaged or not the kit shape' {
        Use-OutsideTempHome {
            New-TestFile 'config.json'
            foreach ($bad in 'not json', '{"version":"1","createdDataDir":true,"items":["config"]}', '{"version":1,"createdDataDir":true,"items":["C:\\x"]}') {
                New-TestFile 'manifest.json' $bad
                $p = Get-KitUninstallPreview
                $p.manifest | Should Be 'damaged'
                @($p.items).Count | Should Be 0
                $p.keptFiles | Should Be 1
            }
            $r = Invoke-UninstallCli
            $r.Code | Should Be 0
            $r.Out.Contains((Get-Msg -Key 'uninstall.manifestDamaged')) | Should Be $true
        }
    }

    It 'reads data that a later version wrote (send-unresolved in the list and its state file) and lists that file' {
        Use-OutsideTempHome {
            New-TestData
            New-TestFile 'state\send-unresolved.json' ('{"schemaVersion":1,"unresolved":[{"id":"try-001","room":"' + ('a' * 64) + '","at":"2026-12-16T00:00:00Z","mark":"' + ('0' * 32) + '"}]}')
            Save-TestManifest @('config', 'logs', 'send-state', 'send-unresolved', 'verify', "export:$hex")
            $p = Get-KitUninstallPreview
            $p.manifest | Should Be 'ok'
            (@($p.items | ForEach-Object { $_.item + '=' + $_.files }) -join ',') | Should Be 'config=1,logs=2,send-state=1,send-unresolved=1,verify=1,exports=2'
            $p.keptFiles | Should Be $keptCount
            Save-TestManifest @('config', 'logs', 'send-state', 'verify', "export:$hex")
            $q = Get-KitUninstallPreview
            @($q.items | Where-Object { $_.item -ceq 'send-unresolved' }).Count | Should Be 0
            $q.keptFiles | Should Be ($keptCount + 1)
        }
    }

    It 'counts every recorded category by the kit file names only' {
        Use-OutsideTempHome {
            New-TestData
            Save-TestManifest @('config', 'logs', 'send-state', 'verify', "export:$hex")
            $p = Get-KitUninstallPreview
            $p.manifest | Should Be 'ok'
            $p.dataDirCreatedByKit | Should Be $true
            (@($p.items | ForEach-Object { $_.item + '=' + $_.files }) -join ',') | Should Be 'config=1,logs=2,send-state=1,verify=1,exports=2'
            (Get-TestItem $p 'exports').folders | Should Be 1
            $p.keptFiles | Should Be $keptCount
        }
    }

    It 'shows only what the manifest lists, even when kit files of other categories exist' {
        Use-OutsideTempHome {
            New-TestData
            Save-TestManifest @('logs') $false
            $p = Get-KitUninstallPreview
            $p.dataDirCreatedByKit | Should Be $false
            (@($p.items | ForEach-Object { $_.item + '=' + $_.files }) -join ',') | Should Be 'logs=2'
            $p.keptFiles | Should Be ($targetCount + $keptCount - 2)
        }
    }

    It 'counts an item listed twice only once, so the kept count never goes below zero' {
        Use-OutsideTempHome {
            New-TestFile "exports\$room-$hex\latest.txt"
            New-TestFile 'logs\kakao.log'
            Save-TestManifest @("export:$hex", "export:$hex", 'logs', 'logs')
            $p = Get-KitUninstallPreview
            (@($p.items | ForEach-Object { $_.item + '=' + $_.files }) -join ',') | Should Be 'logs=1,exports=1'
            (Get-TestItem $p 'exports').folders | Should Be 1
            $p.keptFiles | Should Be 0
        }
    }

    It 'keeps both export folders when two of them end with the same hash' {
        Use-OutsideTempHome {
            New-TestFile "exports\$room-$hex\latest.txt"
            New-TestFile "exports\copy_$room-$hex\latest.txt"
            Save-TestManifest @("export:$hex")
            $p = Get-KitUninstallPreview
            (Get-TestItem $p 'exports').files | Should Be 0
            (Get-TestItem $p 'exports').folders | Should Be 0
            $p.keptFiles | Should Be 2
        }
    }
}

Describe 'Uninstall: 내보내기 임시 파일은 세어 알려 주기만 한다' {
    $tmpA = 'kitexport-' + ('a' * 32) + '.tmp'
    $tmpB = 'kitexport-' + ('0f' * 16) + '.tmp'

    It '목록과 맞는 방 폴더 바로 안의 kitexport-<32자리>.tmp 만 세고, 지울 대상과 남길 파일 수는 그대로다' {
        Use-OutsideTempHome {
            New-TestData
            foreach ($name in "exports\$room-$hex\$tmpA", "exports\$room-$hex\$tmpB",
                "exports\$room-$hex\kitexport-$('a' * 31).tmp", "exports\$room-$hex\kitexport-$('C' * 32).tmp",
                "exports\$room-$hex\$tmpA.bak", "exports\$room-$hex\sub\$tmpA", "exports\$room-$otherHex\$tmpA") { New-TestFile $name }
            Save-TestManifest @('config', 'logs', 'send-state', 'verify', "export:$hex")
            $inventory = Get-KitUninstallInventory
            $inventory.Preview.exportTempFiles | Should Be 2
            $inventory.Preview.keptFiles | Should Be ($keptCount + 7)
            (Get-TestItem $inventory.Preview 'exports').files | Should Be 2
            (@($inventory.Targets) + @($inventory.ExportTargets)) -join '|' | Should Not Match '\.tmp'
        }
    }

    It '같은 해시의 방 폴더가 둘이거나 목록에 내보내기가 없으면 0 이다' {
        Use-OutsideTempHome {
            New-TestFile "exports\$room-$hex\$tmpA"
            New-TestFile "exports\copy_$room-$hex\$tmpA"
            Save-TestManifest @("export:$hex")
            (Get-KitUninstallPreview).exportTempFiles | Should Be 0
            Save-TestManifest @('logs')
            (Get-KitUninstallPreview).exportTempFiles | Should Be 0
        }
    }

    It '화면과 --json 에 개수만 알리고(경로·방 이름 없음), 없으면 말하지 않으며 아무것도 지우지 않는다' {
        Use-OutsideTempHome {
            New-TestData
            Save-TestManifest @("export:$hex")
            $none = Invoke-UninstallCli
            $none.Code | Should Be 0
            $none.Out | Should Not Match 'kitexport'
            New-TestFile "exports\$room-$hex\$tmpA"
            $before = Get-TestSnapshot
            $r = Invoke-UninstallCli
            $r.Code | Should Be 0
            $r.Out.Contains((Get-Msg -Key 'uninstall.exportTemp' -FormatArgs @(1))) | Should Be $true
            $r.Out | Should Not Match "$room|$hex|[A-Za-z]:\\"
            $j = Invoke-UninstallCli '--json'
            ($j.Out | ConvertFrom-Json).data.exportTempFiles | Should Be 1
            $j.Out | Should Not Match "$room|$hex"
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It '--human 실행이 쓰는 미리보기에도 같은 안내가 나온다' {
        Use-OutsideTempHome {
            New-TestFile "exports\$room-$hex\$tmpA"
            Save-TestManifest @("export:$hex")
            $out = (@(Write-KitUninstallPreview (Get-KitUninstallPreview) 6>&1) | ForEach-Object { [string]$_ }) -join "`n"
            $out.Contains((Get-Msg -Key 'uninstall.exportTemp' -FormatArgs @(1))) | Should Be $true
        }
    }
}

Describe 'Uninstall: 명령' {
    It 'changes nothing: the same files, contents and times before and after, and no log' {
        Use-OutsideTempHome {
            New-TestData
            Save-TestManifest @('config', 'logs', 'send-state', 'verify', "export:$hex")
            $before = Get-TestSnapshot
            (Invoke-UninstallCli).Code | Should Be 0
            (Invoke-UninstallCli '--json').Code | Should Be 0
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It 'tells that this command does not touch the PATH registration, with and without a data folder, and never reads the registry' {
        Use-OutsideTempHome {
            $none = Invoke-UninstallCli
            $none.Code | Should Be 0
            $none.Out.Contains((Get-Msg -Key 'uninstall.pathNote')) | Should Be $true
            New-TestData
            $some = Invoke-UninstallCli
            $some.Code | Should Be 0
            $some.Out.Contains((Get-Msg -Key 'uninstall.pathNote')) | Should Be $true
            $json = Invoke-UninstallCli '--json'
            $json.Out | Should Not Match 'pathNote|PATH'
        }
        foreach ($file in 'Uninstall.ps1', 'UninstallRun.ps1') {
            ([System.IO.File]::ReadAllText((Join-Path $kitLibDir $file)) -match 'HKCU:\\Environment|HKCU:\\Software\\KakaoKit|PathRegistry|Get-KitPath(Status|Settings|State)|Read-KitRegistry') | Should Be $false
        }
    }

    It 'prints counts with relative places only: no full path, room name or folder name' {
        Use-OutsideTempHome {
            New-TestData
            Save-TestManifest @('config', 'logs', 'send-state', 'verify', "export:$hex")
            $r = Invoke-UninstallCli
            $r.Code | Should Be 0
            foreach ($key in 'uninstall.title', 'uninstall.manifestOk', 'uninstall.targets', 'uninstall.next') { $r.Out.Contains((Get-Msg -Key $key)) | Should Be $true }
            $r.Out.Contains((Get-Msg -Key 'uninstall.item.exports' -FormatArgs @(1, 2))) | Should Be $true
            $r.Out.Contains((Get-Msg -Key 'uninstall.kept' -FormatArgs @($keptCount))) | Should Be $true
            $r.Out | Should Not Match ([regex]::Escape((Get-KitPaths).DataDir))
            $r.Out | Should Not Match "$room|$hex|[A-Za-z]:\\"
            $r.Err | Should BeNullOrEmpty
        }
    }

    It 'with --json writes one object whose exit code matches and has no path or room name' {
        Use-OutsideTempHome {
            New-TestData
            Save-TestManifest @('config', "export:$hex")
            $r = Invoke-UninstallCli '--json'
            $r.Code | Should Be 0
            @($r.Out -split '\r?\n').Count | Should Be 1
            $doc = $r.Out | ConvertFrom-Json
            $doc.ok | Should Be $true
            $doc.exitCode | Should Be 0
            $doc.error | Should BeNullOrEmpty
            $doc.data.preview | Should Be $true
            $doc.data.manifest | Should Be 'ok'
            (@($doc.data.items | ForEach-Object { $_.item + '@' + $_.path }) -join ',') | Should Be 'config@config.json,exports@exports'
            $r.Out | Should Not Match "$room|$hex|[A-Za-z]:\\"
        }
    }

    It 'needs no consent and does not read a damaged config file' {
        Use-OutsideTempHome {
            New-TestFile 'config.json' '{ broken'
            Save-TestManifest @('config')
            foreach ($words in '', '--json') {
                $r = Invoke-UninstallCli $words
                $r.Code | Should Be 0
                $r.Out | Should Not Match '[A-Za-z]:\\'
            }
            Test-Path -LiteralPath (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It 'rejects any other word or option and makes nothing' {
        Use-OutsideTempHome {
            foreach ($words in 'now', '--Human', '--human extra', '--JSON', '--json extra', '--json --json', 'extra --json') {
                $r = Invoke-UninstallCli $words
                $r.Code | Should Be 1
                $r.Out.Contains('kakao uninstall [--json]') | Should Be $true
            }
            # K-075 PR 03: 사람 전용 작업(--human)에 --json 을 함께 쓰면 동의 확인보다 먼저 7(human.required)로 멈춘다(사용법 줄이 아니라 JSON 한 줄).
            foreach ($words in '--human --json', '--json --human') {
                $r = Invoke-UninstallCli $words
                $r.Code | Should Be 7
                $r.Out | Should Match '"code":"human\.required"'
            }
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It 'a missing part stops with a fixed message and writes no log' {
        Use-OutsideTempHome {
            $copy = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'fixture'
            Copy-Item -LiteralPath (Join-Path $kitRoot 'src') -Destination $copy -Recurse
            Remove-Item -LiteralPath (Join-Path $copy 'lib\Uninstall.ps1')
            foreach ($words in '', '--json') {
                $r = Invoke-UninstallCli $words (Join-Path $copy 'kakao.ps1')
                $r.Code | Should Be 3
                $r.Out | Should Not Match 'fixture|\.ps1|[A-Za-z]:\\'
                if ($words) { ($r.Out | ConvertFrom-Json).exitCode | Should Be 3 }
                else { (@($r.Out.Trim() -split "`r?`n") -join '|') | Should BeExactly '예상하지 못한 오류로 멈췄습니다.|다음: .\kakao.cmd status' }
            }
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }
}

Describe 'Uninstall: 다루지 않는 폴더' {
    It 'never makes a test folder behind a junction that leads into the kit' {
        Use-OutsideTempHome {
            $base = Split-Path -Parent $env:KAKAO_KIT_HOME
            # 실제 키트가 아니라 임시 폴더 안의 가짜 키트와, 그 키트를 가리키는 연결 지점으로 재현한다.
            $fakeKit = (New-Item -ItemType Directory -Path (Join-Path $base 'fake-kit\tmp')).Parent.FullName
            $good = (New-Item -ItemType Directory -Path (Join-Path $base 'good')).FullName
            $link = Join-Path $base 'alias'
            New-Item -ItemType Junction -Path $link -Value $fakeKit | Out-Null
            try {
                $script:picked = $null
                Use-OutsideTempHome -Kit $fakeKit -Roots @((Join-Path $link 'tmp'), $link, $good) -Body { $script:picked = $env:KAKAO_KIT_HOME }
                $script:picked.StartsWith($good + '\', [System.StringComparison]::OrdinalIgnoreCase) | Should Be $true
                @(Get-ChildItem -LiteralPath (Join-Path $fakeKit 'tmp') -Force).Count | Should Be 0
            }
            finally { [System.IO.Directory]::Delete($link) }
        }
    }

    It 'never makes a test folder inside the kit, even when Public Documents cannot be written' {
        Use-OutsideTempHome {
            $base = Split-Path -Parent $env:KAKAO_KIT_HOME
            # 실제 TEMP·TMP·공용 문서를 건드리지 않고 가짜 경로로 재현한다: 한글 TEMP, 파일이라 폴더를 만들 수 없는 "공용 문서", 키트 안.
            $korean = Join-Path $base '한글 임시'
            $blocked = (New-Item -ItemType File -Path $base -Name 'PublicDocs').FullName
            $inside = @((Join-Path $kitRoot 'tests'), $kitRoot.ToUpperInvariant())
            { Use-OutsideTempHome -Roots (@($korean, $blocked) + $inside) -Body {} } | Should Throw 'TEMP'
            $used = Use-OutsideTempHome -Roots (@($korean, $blocked) + $inside + $base) -Body { $env:KAKAO_KIT_HOME }
            (Split-Path -Parent (Split-Path -Parent $used)) | Should Be $base
        }
    }

    It 'accepts only a local folder that is not a protected place and holds none' {
        $fixed = { param($root) [System.IO.DriveType]::Fixed }
        $network = { param($root) [System.IO.DriveType]::Network }
        $base = 'Q:\no-such-base'
        $rules = @{ Protected = @("$base\Local\Kakao", "$base\kit"); Exact = @("$base\Users\me", "$base\Local"); DriveType = $fixed }
        foreach ($ok in "$base\Local\KakaoKit", "$base\Users\me\kit-data", "$base\한글 사용자\KakaoKit") {
            Test-KitUninstallFolder -Path $ok @rules | Should Be $true
        }
        foreach ($bad in 'Q:\', 'Q:', 'relative\home', '\\server\share\kit', '\\?\Q:\x', "$base\Local", "$base\Users\me\", "$base\Users",
            "$base\local\kakao", "$base\Local\Kakao\inside", "$base\kit", "$base\kit\sub", "$base\Local\KakaoKit\..\Kakao") {
            Test-KitUninstallFolder -Path $bad @rules | Should Be $false
        }
        $rules.DriveType = $network
        Test-KitUninstallFolder -Path "$base\Local\KakaoKit" @rules | Should Be $false
    }

    It 'protects the program folder, the KakaoTalk folders and the user folders by default' {
        $rules = Get-KitUninstallFolderRules
        foreach ($p in $kitRoot, (Join-Path $env:LOCALAPPDATA 'Kakao'), (Join-Path $env:APPDATA 'Kakao'), (Join-Path ([Environment]::GetFolderPath('MyDocuments')) '카카오톡 받은 파일'), $env:SystemRoot) {
            (@($rules.Protected) -contains $p) | Should Be $true
        }
        foreach ($p in $env:USERPROFILE, $env:LOCALAPPDATA, [Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('Desktop')) {
            (@($rules.Exact) -contains $p) | Should Be $true
        }
    }

    It 'refuses a junction in or below the data folder and a file in its place' {
        Use-OutsideTempHome {
            $root = Split-Path -Parent $env:KAKAO_KIT_HOME
            $outside = (New-Item -ItemType Directory -Path (Join-Path $root 'outside')).FullName
            [System.IO.File]::WriteAllText((Join-Path $outside 'keep.txt'), 'x')
            New-TestFile 'config.json'
            $link = Join-Path (Get-KitPaths).DataDir 'exports'
            New-Item -ItemType Junction -Path $link -Value $outside | Out-Null
            $top = Join-Path $root 'linked-home'
            New-Item -ItemType Junction -Path $top -Value $outside | Out-Null
            try {
                (Get-ThrownError { Get-KitUninstallPreview }).ExitCode | Should Be 3
                $env:KAKAO_KIT_HOME = Join-Path $top 'data'
                (Get-ThrownError { Get-KitUninstallPreview }).ExitCode | Should Be 3
                $env:KAKAO_KIT_HOME = Join-Path $outside 'keep.txt'
                (Get-ThrownError { Get-KitUninstallPreview }).ExitCode | Should Be 3
                Test-Path -LiteralPath (Join-Path $outside 'keep.txt') | Should Be $true
            }
            finally {
                # 링크 자체만 없앤다(재귀 삭제는 링크 너머를 지울 수 있다).
                [System.IO.Directory]::Delete($link)
                [System.IO.Directory]::Delete($top)
                $env:KAKAO_KIT_HOME = Join-Path $root 'home'
            }
        }
    }

    It 'the command stops with exit 3 and a fixed message for the program folder, JSON too' {
        Use-OutsideTempHome {
            $env:KAKAO_KIT_HOME = $kitRoot
            $r = Invoke-UninstallCli
            $r.Code | Should Be 3
            $r.Out | Should Be ((Get-Msg -Key 'uninstall.unsafeFolder') + "`n다음: kakao home check")
            $j = Invoke-UninstallCli '--json'
            $j.Code | Should Be 3
            $doc = $j.Out | ConvertFrom-Json
            $doc.ok | Should Be $false
            $doc.error | Should Be (Get-Msg -Key 'uninstall.unsafeFolder')
            $j.Out | Should Not Match '[A-Za-z]:\\'
        }
    }
}

Describe 'Uninstall: Invoke-UninstallCommand 인프로세스 오류·안전 거절 분기 (K-088)' {
    It 'returns exit 3 with fixed unsafeFolder or failed message in plain and json modes' {
        $origPreview = Get-Item Function:\Get-KitUninstallPreview
        $origJson = Get-Command Write-InfoJson -ErrorAction SilentlyContinue
        try {
            $script:CapturedJson = $null
            function Write-InfoJson { param([int]$Code, $Data, [string]$Notice, [string]$Key) $script:CapturedJson = @{ Code = $Code; Notice = $Notice; Key = $Key }; return $Code }

            function Get-KitUninstallPreview { throw (New-KitError -Key 'uninstall.unsafeFolder' -ExitCode 3) }
            (Invoke-UninstallCommand) | Should Be 3
            (Invoke-UninstallCommand -Json) | Should Be 3
            $script:CapturedJson.Key | Should BeExactly 'uninstall.unsafeFolder'
            $script:CapturedJson.Notice | Should BeExactly (Get-Msg -Key 'uninstall.unsafeFolder')

            function Get-KitUninstallPreview { throw (New-Object System.IO.IOException 'disk err') }
            (Invoke-UninstallCommand) | Should Be 3
            (Invoke-UninstallCommand -Json) | Should Be 3
            $script:CapturedJson.Key | Should BeExactly 'uninstall.failed'
            $script:CapturedJson.Notice | Should BeExactly (Get-Msg -Key 'uninstall.failed')
        }
        finally {
            Set-Item Function:\Get-KitUninstallPreview -Value $origPreview.ScriptBlock
            if ($null -eq $origJson) { Remove-Item Function:\Write-InfoJson -ErrorAction SilentlyContinue }
        }
    }
}
