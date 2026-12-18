# 제거 실행(kakao uninstall --human). 모두 임시 폴더(KAKAO_KIT_HOME)와 합성 자료, 가짜 카카오톡 폴더로만 시험한다.
# 실제 사용자 폴더·카카오톡·%LOCALAPPDATA%\KakaoKit 은 지우지도 만들지도 않는다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Manifest', 'Guard', 'Uninstall', 'UninstallRun')
. (Join-Path $here '_Load.ps1')

$router = Join-Path $kitRoot 'src\kakao.ps1'
$hex = '0123456789ab'
$room = '시험방'

# 시험 폴더는 키트 밖에 만든다. 글자 경로가 아니라 실제 경로로 비교한다(연결 지점·별칭 드라이브가 키트를 가리키는 후보도 뺀다).
function Use-OutsideTempHome {
    param([scriptblock]$Body)
    $kit = Resolve-KitRealPath $kitRoot
    $outside = @($env:TMP, $env:TEMP, [Environment]::GetFolderPath('CommonDocuments') |
            Where-Object { $real = Resolve-KitRealPath $_; $real -and -not $real.StartsWith($kit, [System.StringComparison]::OrdinalIgnoreCase) })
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
$kitFiles = @('config.json', 'logs\kakao.log', 'state\send-state.json', 'verify\v0123456789ab.txt')
$exportFiles = @("exports\$room-$hex\latest.txt", "exports\$room-$hex\snapshot-20261215-101010.txt")
function New-TestData([switch]$WithUnknown, [bool]$CreatedDataDir = $true) {
    foreach ($name in $kitFiles + $exportFiles) { New-TestFile $name }
    if ($WithUnknown) { foreach ($name in 'memo.txt', 'logs\note.log', "exports\$room-$hex\memo.txt") { New-TestFile $name } }
    Save-TestManifest @('config', 'logs', 'send-state', 'verify', "export:$hex") $CreatedDataDir
}
function Test-DataFile([string]$Relative) { return Test-Path -LiteralPath ([System.IO.Path]::Combine((Get-KitPaths).DataDir, $Relative)) }
function Get-TestSnapshot {
    $root = (Get-KitPaths).DataDir
    $rows = @(Get-ChildItem -LiteralPath $root -Recurse -Force | Sort-Object FullName | ForEach-Object {
            if ($_.PSIsContainer) { 'D ' + $_.FullName }
            else { 'F ' + $_.FullName + ' ' + (Get-FileHash -LiteralPath $_.FullName).Hash }
        })
    return ($rows -join "`n")
}

# 실행 흐름을 이 프로세스에서 돌린다: 키보드 확인과 답, 실제 경로 검사 값을 가짜로 넣는다.
function Invoke-TestRun {
    param([object[]]$Answers = @(), [string[]]$KakaoFolders = @(), [string[]]$Protected = @(), [string]$DefaultParent = 'Q:\no-such-parent', [string]$KitRoot = '', [scriptblock]$OnAsk)
    function Test-KitUninstallConsole { return $true }
    function Get-KitUninstallRunRules {
        return @{
            Protected     = [string[]]$Protected
            Exact         = [string[]]@()
            DefaultParent = $DefaultParent
            KakaoFolders  = { $KakaoFolders }
            KitRoot       = $KitRoot
        }
    }
    $queue = New-Object System.Collections.Queue
    foreach ($answer in $Answers) { $queue.Enqueue($answer) }
    $asked = New-Object System.Collections.ArrayList
    function Read-Host {
        param($Prompt)
        [void]$asked.Add([string]$Prompt)
        if ($OnAsk) { & $OnAsk $asked.Count }
        if ($queue.Count -gt 0) { return $queue.Dequeue() }
        return $null
    }
    $result = @(Invoke-UninstallRunCommand 6>&1)
    $codes = @($result | Where-Object { $_ -is [int] })
    $codes.Count | Should Be 1
    return @{ Code = $codes[0]; Text = ($result -join "`n"); Asked = $asked.Count }
}
function Test-Says($Run, [string]$Key, [object[]]$FormatArgs = @()) { return $Run.Text.Contains((Get-Msg -Key $Key -FormatArgs $FormatArgs)) }

Describe 'UninstallRun: 확인과 삭제' {
    It 'deletes nothing for a wrong, blank or ended confirmation' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            foreach ($answer in '', '제거 ', ' 제거', '삭제', 'yes', $null) {
                $r = Invoke-TestRun -Answers @($answer)
                $r.Code | Should Be 1
                $r.Asked | Should Be 1
                (Test-Says $r 'uninstall.cancelled') | Should Be $true
            }
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It 'treats an answer with an invisible character as a different word' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            foreach ($answer in (Get-HiddenCharAnswers '제거')) {
                $r = Invoke-TestRun -Answers @($answer, '삭제')
                $r.Code | Should Be 1
                $r.Asked | Should Be 1
            }
            (Get-TestSnapshot) | Should BeExactly $before
            # 삭제 낱말: 앞·가운데·뒤 어디에 섞여도 보관 대화는 남고, 일반 키트 파일은 제거 확인대로 지운다.
            foreach ($answer in (Get-HiddenCharAnswers '삭제')) {
                New-TestData
                (Invoke-TestRun -Answers @('제거', $answer)).Code | Should Be 0
                foreach ($name in $exportFiles) { Test-DataFile $name | Should Be $true }
                foreach ($name in $kitFiles) { Test-DataFile $name | Should Be $false }
            }
        }
    }

    It 'shows the PATH note before the questions and leaves the PATH registration to 3_등록취소.bat' {
        Use-OutsideTempHome {
            New-TestData
            $r = Invoke-TestRun -Answers @('제거', '')
            (Test-Says $r 'uninstall.pathNote') | Should Be $true
            $r.Text | Should Match '3_등록취소\.bat'
            $r.Text | Should Not Match 'HKCU|Environment'
        }
    }

    It 'keeps the saved conversations by default, removes the other kit files and empty folders, and keeps unknown files' {
        Use-OutsideTempHome {
            New-TestData -WithUnknown
            $r = Invoke-TestRun -Answers @('제거', '')
            $r.Code | Should Be 0
            $r.Asked | Should Be 2
            foreach ($name in $kitFiles) { Test-DataFile $name | Should Be $false }
            foreach ($name in $exportFiles + 'memo.txt', 'logs\note.log', "exports\$room-$hex\memo.txt", 'manifest.json') { Test-DataFile $name | Should Be $true }
            Test-DataFile 'state' | Should Be $false
            Test-DataFile 'verify' | Should Be $false
            (Test-Says $r 'uninstall.deleted' @(4)) | Should Be $true
            (Test-Says $r 'uninstall.exportsKept') | Should Be $true
            (Test-Says $r 'uninstall.programFolder') | Should Be $true
            @(Get-ChildItem -LiteralPath (Get-KitPaths).DataDir -Force -Filter '.uninstall-*').Count | Should Be 0
            $r.Text | Should Not Match "$room|$hex|[A-Za-z]:\\"
        }
    }

    It 'removes the send-unresolved file only when the list names it' {
        Use-OutsideTempHome {
            New-TestData
            New-TestFile 'state\send-unresolved.json' '{"schemaVersion":1,"unresolved":[]}'
            Save-TestManifest @('config', 'logs', 'send-state', 'send-unresolved', 'verify', "export:$hex")
            $r = Invoke-TestRun -Answers @('제거', '')
            $r.Code | Should Be 0
            Test-DataFile 'state\send-unresolved.json' | Should Be $false
            (Test-Says $r 'uninstall.deleted' @(5)) | Should Be $true
        }
        Use-OutsideTempHome {
            New-TestData
            New-TestFile 'state\send-unresolved.json' '{"schemaVersion":1,"unresolved":[]}'
            $r = Invoke-TestRun -Answers @('제거', '')
            $r.Code | Should Be 0
            Test-DataFile 'state\send-unresolved.json' | Should Be $true
        }
    }

    It 'removes the saved conversations only when asked with the exact word, and drops the manifest then' {
        Use-OutsideTempHome {
            New-TestData -WithUnknown
            [void][System.IO.Directory]::CreateDirectory((Join-Path (Get-KitPaths).DataDir "exports\empty-$hex-not"))
            $r = Invoke-TestRun -Answers @('제거', '삭제')
            $r.Code | Should Be 0
            foreach ($name in $exportFiles + $kitFiles + 'manifest.json') { Test-DataFile $name | Should Be $false }
            foreach ($name in 'memo.txt', 'logs\note.log', "exports\$room-$hex\memo.txt", "exports\empty-$hex-not") { Test-DataFile $name | Should Be $true }
            (Test-Says $r 'uninstall.deleted' @(6)) | Should Be $true
            (Test-Says $r 'uninstall.exportsKept') | Should Be $false
        }
    }

    It 'keeps every room folder that shares a hash, even when the original one is empty' {
        Use-OutsideTempHome {
            foreach ($copied in 'latest.txt.tmp', 'latest.txt') {
                New-TestData
                foreach ($name in $exportFiles) { [System.IO.File]::Delete((Join-Path (Get-KitPaths).DataDir $name)) }
                New-TestFile "exports\copy_$room-$hex\$copied"
                $p = Get-KitUninstallPreview
                (@($p.items | Where-Object { $_.item -ceq 'exports' })[0]).files | Should Be 0
                (Invoke-TestRun -Answers @('제거', '삭제')).Code | Should Be 0
                Test-DataFile "exports\copy_$room-$hex\$copied" | Should Be $true
                Test-DataFile "exports\$room-$hex" | Should Be $true
                [System.IO.File]::Delete((Join-Path (Get-KitPaths).DataDir "exports\copy_$room-$hex\$copied"))
            }
        }
    }

    It 'deletes no temporary file, because the manifest does not record single files' {
        Use-OutsideTempHome {
            New-TestData
            $temps = 'config.json.tmp', 'state\send-state.json.tmp', "exports\$room-$hex\latest.txt.tmp", "exports\$room-$hex\snapshot-20261215-101011.txt.tmp"
            foreach ($name in $temps) { New-TestFile $name 'not ours' }
            $r = Invoke-TestRun -Answers @('제거', '삭제')
            $r.Code | Should Be 0
            (Test-Says $r 'uninstall.deleted' @(6)) | Should Be $true
            foreach ($name in $temps) { [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).DataDir $name)) | Should BeExactly 'not ours' }
        }
    }

    It 'cancels everything when the question about saved conversations gets no answer at all' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $r = Invoke-TestRun -Answers @('제거')
            $r.Code | Should Be 1
            $r.Asked | Should Be 2
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It 'removes the data folder it created when nothing else is left, and a second run finds nothing and writes no log' {
        Use-OutsideTempHome {
            New-TestData
            Save-TestManifest @('config', 'logs', 'send-state', 'verify', "export:$hex", 'export:abcdefabcdef')
            [void][System.IO.Directory]::CreateDirectory((Join-Path (Get-KitPaths).DataDir 'exports\빈방-abcdefabcdef'))
            (Invoke-TestRun -Answers @('제거', '삭제')).Code | Should Be 0
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
            $again = Invoke-TestRun
            $again.Code | Should Be 0
            $again.Asked | Should Be 0
            (Test-Says $again 'uninstall.noFolder') | Should Be $true
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It 'keeps a data folder it did not create, and asks nothing when the manifest lists no file' {
        Use-OutsideTempHome {
            $parent = Split-Path -Parent $env:KAKAO_KIT_HOME
            $env:KAKAO_KIT_HOME = Join-Path $parent 'KakaoKit'
            New-TestData -CreatedDataDir $false
            (Invoke-TestRun -Answers @('제거', '삭제') -DefaultParent $parent).Code | Should Be 0
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $true
            @(Get-ChildItem -LiteralPath (Get-KitPaths).DataDir -Recurse -Force).Count | Should Be 0
            New-TestFile 'config.json'
            $r = Invoke-TestRun -DefaultParent $parent
            $r.Code | Should Be 0
            $r.Asked | Should Be 0
            (Test-Says $r 'uninstall.nothing') | Should Be $true
            Test-DataFile 'config.json' | Should Be $true
        }
    }
}

Describe 'UninstallRun: 실패하면 지우지 않는다' {
    It 'puts every file back when one of them is locked' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $hold = [System.IO.File]::Open((Join-Path (Get-KitPaths).DataDir 'verify\v0123456789ab.txt'), 'Open', 'Read', 'Read')
            try { $r = Invoke-TestRun -Answers @('제거', '삭제') }
            finally { $hold.Dispose() }
            $r.Code | Should Be 3
            (Test-Says $r 'uninstall.restored') | Should Be $true
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It 'reports an unfinished removal as a failure and shows the leftover files in the next preview' {
        Use-OutsideTempHome {
            New-TestData
            function Remove-KitUninstallFile([string]$Path) {
                if ($Path -like '*config.json') { throw 'test: cannot delete' }
                [System.IO.File]::Delete($Path)
            }
            $r = Invoke-TestRun -Answers @('제거', '')
            $r.Code | Should Be 2
            (Test-Says $r 'uninstall.partial') | Should Be $true
            (Test-Says $r 'uninstall.programFolder') | Should Be $false
            Test-DataFile 'manifest.json' | Should Be $true
            $p = Get-KitUninstallPreview
            $p.leftoverFiles | Should Be 1
            $p.keptFiles | Should Be 0
            $next = Invoke-TestRun -Answers @('제거', '')
            $next.Code | Should Be 2
            (Test-Says $next 'uninstall.leftover' @(1)) | Should Be $true
        }
    }

    It 'stops when the list changes while the questions are being asked' {
        Use-OutsideTempHome {
            New-TestData
            $r = Invoke-TestRun -Answers @('제거', '삭제') -OnAsk { param($n) if ($n -eq 2) { New-TestFile 'logs\kakao.log.1' } }
            $r.Code | Should Be 2
            (Test-Says $r 'uninstall.changed') | Should Be $true
            foreach ($name in $kitFiles + $exportFiles + 'logs\kakao.log.1') { Test-DataFile $name | Should Be $true }
        }
    }

    It 'puts every file back when the manifest is locked' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $hold = [System.IO.File]::Open((Join-Path (Get-KitPaths).DataDir 'manifest.json'), 'Open', 'Read', 'Read')
            try { $r = Invoke-TestRun -Answers @('제거', '삭제') }
            finally { $hold.Dispose() }
            $r.Code | Should Be 3
            (Test-Says $r 'uninstall.restored') | Should Be $true
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It 'keeps the manifest when a file cannot be deleted after moving' {
        Use-OutsideTempHome {
            New-TestData
            function Remove-KitUninstallFile([string]$Path) {
                if ($Path -like '*config.json') { throw 'test: cannot delete' }
                [System.IO.File]::Delete($Path)
            }
            $r = Invoke-TestRun -Answers @('제거', '삭제')
            $r.Code | Should Be 2
            (Test-Says $r 'uninstall.partial') | Should Be $true
            Test-DataFile 'manifest.json' | Should Be $true
            (Get-KitUninstallPreview).leftoverFiles | Should Be 1
        }
    }

    It 'keeps temporary files it cannot prove the kit made' {
        Use-OutsideTempHome {
            New-TestData
            $temps = 'manifest.json.tmp', 'manifest.json.0123456789abcdef0123456789abcdef.tmp'
            foreach ($name in $temps) { New-TestFile $name 'not ours' }
            (Get-KitUninstallPreview).keptFiles | Should Be 2
            $r = Invoke-TestRun -Answers @('제거', '삭제')
            $r.Code | Should Be 0
            Test-DataFile 'manifest.json' | Should Be $false
            foreach ($name in $temps) { [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).DataDir $name)) | Should BeExactly 'not ours' }
        }
    }

    It 'stops when an empty room folder or a manifest item appears while the questions are being asked' {
        Use-OutsideTempHome {
            New-TestData
            $items = 'config', 'logs', 'send-state', 'verify', "export:$hex", 'export:abcdefabcdef'
            Save-TestManifest $items
            $empty = 'exports\빈방-abcdefabcdef'
            $r = Invoke-TestRun -Answers @('제거', '삭제') -OnAsk { param($n) if ($n -eq 2) { [void][System.IO.Directory]::CreateDirectory((Join-Path (Get-KitPaths).DataDir $empty)) } }
            $r.Code | Should Be 2
            (Test-Says $r 'uninstall.changed') | Should Be $true
            Test-DataFile $empty | Should Be $true
            $r = Invoke-TestRun -Answers @('제거', '삭제') -OnAsk { param($n) if ($n -eq 2) { Save-TestManifest ($items + 'export:fedcbafedcba') } }
            $r.Code | Should Be 2
            (Test-Says $r 'uninstall.changed') | Should Be $true
            foreach ($name in $kitFiles + $exportFiles + 'manifest.json', $empty) { Test-DataFile $name | Should Be $true }
        }
    }

    It 'does not start while another kit task holds the input lock' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            Enter-KitLock
            try { $r = Invoke-TestRun -Answers @('제거', '삭제') }
            finally { Exit-KitLock }
            $r.Code | Should Be 2
            $r.Asked | Should Be 0
            (Test-Says $r 'guard.locked') | Should Be $true
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It 'the real command refuses redirected input or output and --json together with --human' {
        Use-OutsideTempHome {
            New-TestData
            # 제거 실행은 변경이라 동의가 먼저 필요하다(§2-7): 동의가 있는 설정을 놓아 두고 그 뒤의 사람 확인 거절(7)을 본다.
            Set-TestConsent
            $before = Get-TestSnapshot
            foreach ($case in @(@('--human', 'error.humanNeedsConsole'), @('--human --json', ''), @('--json --human', ''))) {
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = 'powershell.exe'
                $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $router + '" uninstall ' + $case[0]
                $psi.UseShellExecute = $false
                $psi.RedirectStandardInput = $psi.RedirectStandardOutput = $true
                $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
                $proc = [Diagnostics.Process]::Start($psi)
                try {
                    $proc.StandardInput.WriteLine('제거')
                    $proc.StandardInput.Close()
                    $out = $proc.StandardOutput.ReadToEnd().Trim()
                    $proc.WaitForExit()
                    $proc.ExitCode | Should Be 7
                }
                finally { $proc.Dispose() }
                if ($case[1]) { $out | Should Be ((Get-Msg -Key $case[1]) + "`n다음: kakao help") }
                else { $out | Should Match 'kakao uninstall --human' }
            }
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }
}

Describe 'UninstallRun: 실제 경로와 카카오톡 폴더' {
    It 'resolves junctions and missing tails to one real path, and gives nothing for a missing drive' {
        Use-OutsideTempHome {
            $base = Split-Path -Parent $env:KAKAO_KIT_HOME
            $real = (New-Item -ItemType Directory -Path (Join-Path $base 'real')).FullName
            $link = Join-Path $base 'link'
            New-Item -ItemType Junction -Path $link -Value $real | Out-Null
            try {
                (Resolve-KitRealPath $link) | Should Be (Resolve-KitRealPath $real)
                (Resolve-KitRealPath (Join-Path $link 'not\yet')) | Should Be ((Resolve-KitRealPath $real) + 'not\yet\')
                $used = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
                $free = @('Z', 'Y', 'X', 'W', 'V', 'U', 'T') | Where-Object { $used -notcontains $_ } | Select-Object -First 1
                (Resolve-KitRealPath ($free + ':\nothing')) | Should BeNullOrEmpty
            }
            finally { [System.IO.Directory]::Delete($link) }
        }
    }

    It 'refuses when a KakaoTalk or protected folder reaches the data folder through a junction' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $base = Split-Path -Parent $env:KAKAO_KIT_HOME
            $link = Join-Path $base 'kakao-alias'
            New-Item -ItemType Junction -Path $link -Value (Get-KitPaths).DataDir | Out-Null
            try {
                foreach ($run in (Invoke-TestRun -Answers @('제거', '삭제') -KakaoFolders @($link)),
                    (Invoke-TestRun -Answers @('제거', '삭제') -KakaoFolders @(Join-Path $link 'received')),
                    (Invoke-TestRun -Answers @('제거', '삭제') -Protected @($link))) {
                    $run.Code | Should Be 3
                    $run.Asked | Should Be 0
                    (Test-Says $run 'uninstall.unsafeFolder') | Should Be $true
                }
                (Get-TestSnapshot) | Should BeExactly $before
            }
            finally { [System.IO.Directory]::Delete($link) }
        }
    }

    It 'refuses when a subst alias drive hides the overlap' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $base = Split-Path -Parent $env:KAKAO_KIT_HOME
            $used = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
            $free = @('Z', 'Y', 'X', 'W', 'V', 'U', 'T') | Where-Object { $used -notcontains $_ } | Select-Object -First 1
            $free | Should Not BeNullOrEmpty
            & subst.exe ($free + ':') $base
            try {
                $LASTEXITCODE | Should Be 0
                $r = Invoke-TestRun -Answers @('제거', '삭제') -KakaoFolders @($free + ':\home')
                $r.Code | Should Be 3
                (Test-Says $r 'uninstall.unsafeFolder') | Should Be $true
                (Get-TestSnapshot) | Should BeExactly $before
            }
            finally { & subst.exe ($free + ':') /d }
        }
    }

    It 'refuses when a folder cannot be checked or the KakaoTalk folder is unknown' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $used = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
            $free = @('Q', 'R', 'S') | Where-Object { $used -notcontains $_ } | Select-Object -First 1
            $r = Invoke-TestRun -Answers @('제거', '삭제') -KakaoFolders @($free + ':\KakaoTalk')
            $r.Code | Should Be 3
            (Test-Says $r 'uninstall.unverified') | Should Be $true
            { Get-KitKakaoInstallFolders -ReadEntries { [pscustomobject]@{ UninstallString = 'MsiExec.exe /X{0}' } } -ReadProcessPaths { } } | Should Throw
            { Get-KitKakaoInstallFolders -ReadEntries { } -ReadProcessPaths { '' } } | Should Throw
            { Get-KitKakaoInstallFolders -ReadEntries { throw 'registry' } -ReadProcessPaths { } } | Should Throw
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It 'refuses when a folder cannot be read, instead of treating it as missing' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $locked = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'locked'
            $child = (New-Item -ItemType Directory -Path (Join-Path $locked 'child')).FullName
            $me = '*' + [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            try {
                & icacls.exe $child /deny ($me + ':(RA)') | Out-Null
                & icacls.exe $locked /deny ($me + ':(RD)') | Out-Null
                [System.IO.Directory]::Exists($child) | Should Be $false
                (Resolve-KitRealPath $child) | Should BeNullOrEmpty
                $r = Invoke-TestRun -Answers @('제거', '삭제') -Protected @($child)
                $r.Code | Should Be 3
                $r.Asked | Should Be 0
                (Test-Says $r 'uninstall.unverified') | Should Be $true
                (Get-TestSnapshot) | Should BeExactly $before
            }
            finally {
                & icacls.exe $locked /remove:d $me | Out-Null
                & icacls.exe $child /remove:d $me | Out-Null
            }
            (Resolve-KitRealPath $child) | Should Not BeNullOrEmpty
        }
    }

    It 'stops with exit 3 when the data folder itself cannot be read, and with 0 only when it is really missing' {
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $data = $env:KAKAO_KIT_HOME
            $parent = Split-Path -Parent $data
            $me = '*' + [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
            try {
                & icacls.exe $data /deny ($me + ':(RA)') | Out-Null
                & icacls.exe $parent /deny ($me + ':(RD)') | Out-Null
                [System.IO.Directory]::Exists($data) | Should Be $false
                $run = Invoke-TestRun -Answers @('제거', '삭제')
                $run.Code | Should Be 3
                $run.Asked | Should Be 0
                (Test-Says $run 'uninstall.runFailed') | Should Be $true
                $preview = @(Invoke-UninstallCommand 6>&1)
                @($preview | Where-Object { $_ -is [int] })[0] | Should Be 3
                ($preview -join "`n").Contains((Get-Msg -Key 'uninstall.failed')) | Should Be $true
            }
            finally {
                & icacls.exe $parent /remove:d $me | Out-Null
                & icacls.exe $data /remove:d $me | Out-Null
            }
            (Get-TestSnapshot) | Should BeExactly $before
            try {
                $env:KAKAO_KIT_HOME = Join-Path $parent 'no\such\home'
                $run = Invoke-TestRun
                $run.Code | Should Be 0
                (Test-Says $run 'uninstall.noFolder') | Should Be $true
            }
            finally { $env:KAKAO_KIT_HOME = $data }
        }
    }

    It 'refuses a data folder or kit folder named through a subst alias, even when it is an ordinary folder' {
        (Get-KitUninstallRunRules).KitRoot | Should Be $kitRoot
        Use-OutsideTempHome {
            New-TestData
            $before = Get-TestSnapshot
            $realHome = $env:KAKAO_KIT_HOME
            $base = Split-Path -Parent $realHome
            [void][System.IO.Directory]::CreateDirectory((Join-Path $base 'kit'))
            $used = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
            $free = @('Z', 'Y', 'X', 'W', 'V', 'U', 'T') | Where-Object { $used -notcontains $_ } | Select-Object -First 1
            $free | Should Not BeNullOrEmpty
            & subst.exe ($free + ':') $base
            try {
                $LASTEXITCODE | Should Be 0
                $byKit = Invoke-TestRun -Answers @('제거', '삭제') -KitRoot ($free + ':\kit')
                $env:KAKAO_KIT_HOME = $free + ':\' + (Split-Path -Leaf $realHome)
                $byData = Invoke-TestRun -Answers @('제거', '삭제')
                foreach ($r in $byKit, $byData) {
                    $r.Code | Should Be 3
                    $r.Asked | Should Be 0
                    (Test-Says $r 'uninstall.aliasPath') | Should Be $true
                }
            }
            finally {
                $env:KAKAO_KIT_HOME = $realHome
                & subst.exe ($free + ':') /d
            }
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }

    It 'reads the install folder from any KakaoTalk location, including a non-default one' {
        $folders = @(Get-KitKakaoInstallFolders -ReadEntries {
                [pscustomobject]@{ InstallLocation = '"E:\Apps\Talk"'; DisplayIcon = 'E:\Apps\Talk\KakaoTalk.exe,0'; UninstallString = '"E:\Other Place\uninstall.exe" /x' }
            } -ReadProcessPaths { 'F:\Portable\KakaoTalk.exe' })
        ($folders -join '|') | Should Be 'E:\Apps\Talk|E:\Apps\Talk|E:\Other Place|F:\Portable'
        @(Get-KitKakaoInstallFolders -ReadEntries { } -ReadProcessPaths { }).Count | Should Be 0
    }

    It 'refuses a folder the kit did not create, unless it is the default data folder' {
        Use-OutsideTempHome {
            New-TestData -CreatedDataDir $false
            $before = Get-TestSnapshot
            $parent = Split-Path -Parent $env:KAKAO_KIT_HOME
            $r = Invoke-TestRun -Answers @('제거', '삭제') -DefaultParent $parent
            $r.Code | Should Be 3
            $r.Asked | Should Be 0
            (Test-Says $r 'uninstall.notOwned') | Should Be $true
            (Get-TestSnapshot) | Should BeExactly $before
        }
    }
}

Describe 'UninstallRun: Assert-KitUninstallRealFolder/File 의 uninstall.unverified 분기 (K-088)' {
    It 'throws uninstall.unverified when Resolve-KitRealPath fails on data, exact/protected rules, or target file mismatch' {
        $origResolve = Get-Item Function:\Resolve-KitRealPath
        try {
            $rules = @{ Exact = @('C:\ExactDir'); Protected = @('C:\ProtDir'); KakaoFolders = { @() }; KitRoot = $null; DefaultParent = 'C:\Parent' }

            # 1) DataDir unresolvable
            function Resolve-KitRealPath { param([string]$Path) return $null }
            $e1 = $null
            try { [void](Assert-KitUninstallRealFolder -DataDir 'C:\Data' -Rules $rules -CreatedDataDir $true) } catch [KakaoKitException] { $e1 = $_.Exception }
            $e1 | Should Not BeNullOrEmpty
            $e1.ExitCode | Should Be 3
            [string]$e1.Data['kitReason'] | Should BeExactly 'uninstall.unverified'

            # 2) Rules.Exact unresolvable
            function Resolve-KitRealPath { param([string]$Path) if ($Path -eq 'C:\Data') { return '\\?\C:\Data\' }; return $null }
            $e2 = $null
            try { [void](Assert-KitUninstallRealFolder -DataDir 'C:\Data' -Rules $rules -CreatedDataDir $true) } catch [KakaoKitException] { $e2 = $_.Exception }
            $e2 | Should Not BeNullOrEmpty
            [string]$e2.Data['kitReason'] | Should BeExactly 'uninstall.unverified'

            # 3) Rules.Protected unresolvable
            function Resolve-KitRealPath { param([string]$Path) if ($Path -eq 'C:\Data') { return '\\?\C:\Data\' }; if ($Path -eq 'C:\ExactDir') { return '\\?\C:\ExactDir\' }; return $null }
            $e3 = $null
            try { [void](Assert-KitUninstallRealFolder -DataDir 'C:\Data' -Rules $rules -CreatedDataDir $true) } catch [KakaoKitException] { $e3 = $_.Exception }
            $e3 | Should Not BeNullOrEmpty
            [string]$e3.Data['kitReason'] | Should BeExactly 'uninstall.unverified'

            # 4) Assert-KitUninstallRealFile null or mismatched real path
            function Resolve-KitRealPath { param([string]$Path) return $null }
            $e4 = $null
            try { Assert-KitUninstallRealFile -Root 'C:\Data' -RealRoot '\\?\C:\Data\' -Relative 'config.json' } catch [KakaoKitException] { $e4 = $_.Exception }
            $e4 | Should Not BeNullOrEmpty
            [string]$e4.Data['kitReason'] | Should BeExactly 'uninstall.unverified'

            function Resolve-KitRealPath { param([string]$Path) return '\\?\C:\Other\config.json\' }
            $e5 = $null
            try { Assert-KitUninstallRealFile -Root 'C:\Data' -RealRoot '\\?\C:\Data\' -Relative 'config.json' } catch [KakaoKitException] { $e5 = $_.Exception }
            $e5 | Should Not BeNullOrEmpty
            [string]$e5.Data['kitReason'] | Should BeExactly 'uninstall.unverified'
        }
        finally {
            Set-Item Function:\Resolve-KitRealPath -Value $origResolve.ScriptBlock
        }
    }
}
