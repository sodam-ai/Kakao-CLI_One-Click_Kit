# 만든 것 목록(manifest.json). 모두 임시 폴더(KAKAO_KIT_HOME)와 합성 자료로만 시험한다(카카오톡을 건드리지 않는다).
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32', 'Guard', 'Config', 'Log', 'Clip', 'Status', 'Room', 'Verify', 'Parse', 'Export', 'Exporter', 'Send')
. (Join-Path $here '_Load.ps1')

$sample = Join-Path $here 'fixtures\export-sample.txt'   # 방 "테스트방"

function Read-TestManifest {
    return ([System.IO.File]::ReadAllText((Get-KitPaths).ManifestFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
}
function Save-TestConfig {
    Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @() })
}
function New-TestDataDir { New-Item -ItemType Directory -Path (Get-KitPaths).DataDir -Force | Out-Null }

Describe 'Manifest: 새로 만든 것만 기록' {
    It 'records config and that the kit made the data folder' {
        Use-TempHome {
            Save-TestConfig
            $m = Read-TestManifest
            $m.version | Should Be 1
            $m.createdDataDir | Should Be $true
            (@($m.items) -join ',') | Should Be 'config'
        }
    }

    It 'does not adopt a config file or log folder that was there before' {
        Use-TempHome {
            New-TestDataDir
            [System.IO.File]::WriteAllText((Get-KitPaths).ConfigFile, '{}')
            New-Item -ItemType Directory -Path (Get-KitPaths).LogsDir | Out-Null
            Save-TestConfig
            Write-KitLog -Level 'info' -Command 'test' -Result 'ok'
            Test-Path -LiteralPath (Get-KitPaths).ManifestFile | Should Be $false
        }
    }

    It 'records a new log folder and says an existing data folder was not made by the kit' {
        Use-TempHome {
            New-TestDataDir
            Write-KitLog -Level 'info' -Command 'test' -Result 'ok'
            $m = Read-TestManifest
            $m.createdDataDir | Should Be $false
            (@($m.items) -join ',') | Should Be 'logs'
        }
    }

    It 'records a new send-state file but not one that was there before' {
        $entries = @([pscustomobject]@{ Id = 'a1'; Key = $null; At = $null })
        Use-TempHome {
            Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries $entries
            (@((Read-TestManifest).items) -join ',') | Should Be 'send-state'
        }
        Use-TempHome {
            New-Item -ItemType Directory -Path (Split-Path -Parent (Get-SendStatePath)) -Force | Out-Null
            [System.IO.File]::WriteAllText((Get-SendStatePath), '{}')
            Save-SendState -LastAttemptUtc ([datetime]::UtcNow) -Entries $entries
            Test-Path -LiteralPath (Get-KitPaths).ManifestFile | Should Be $false
        }
    }

    It 'records a new export room folder by its hash only, never the room name or a path' {
        Use-TempHome {
            [void](Update-ExportStore -Room '테스트방' -SourcePath $sample)
            $dir = Get-ExportRoomDir -Room '테스트방'
            $text = [System.IO.File]::ReadAllText((Get-KitPaths).ManifestFile, [System.Text.Encoding]::UTF8)
            (@((Read-TestManifest).items) -join ',') | Should Be ('export:' + $dir.Substring($dir.Length - 12))
            $text.Contains('테스트방') | Should Be $false
            $text.Contains('\') | Should Be $false
        }
    }

    It 'does not record an export room folder that was there before' {
        Use-TempHome {
            New-Item -ItemType Directory -Path (Get-ExportRoomDir -Room '테스트방') -Force | Out-Null
            [void](Update-ExportStore -Room '테스트방' -SourcePath $sample)
            Test-Path -LiteralPath (Get-KitPaths).ManifestFile | Should Be $false
        }
    }

    It 'records the verify folder only when the kit makes it' {
        $provider = Get-DefaultExporterProvider
        Use-TempHome {
            [void](& $provider.MakePath)
            (@((Read-TestManifest).items) -join ',') | Should Be 'verify'
        }
        Use-TempHome {
            New-Item -ItemType Directory -Path (Join-Path (Get-KitPaths).DataDir 'verify') -Force | Out-Null
            [void](& $provider.MakePath)
            Test-Path -LiteralPath (Get-KitPaths).ManifestFile | Should Be $false
        }
    }

    It 'version and help make no data folder and no manifest' {
        Use-TempHome {
            $router = Join-Path $kitRoot 'src\kakao.ps1'
            foreach ($word in 'version', 'help') {
                [void](& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $router $word)
                $LASTEXITCODE | Should Be 0
            }
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }
}

Describe 'Manifest: 기록 파일 다루기' {
    It 'keeps one entry when the same item is recorded twice' {
        Use-TempHome {
            New-TestDataDir
            Add-KitManifestItem -Item 'config' -CreatedDataDir $true
            $first = [System.IO.File]::ReadAllText((Get-KitPaths).ManifestFile)
            Add-KitManifestItem -Item 'config' -CreatedDataDir $false
            [System.IO.File]::ReadAllText((Get-KitPaths).ManifestFile) | Should Be $first
            Add-KitManifestItem -Item 'logs'
            $m = Read-TestManifest
            (@($m.items) -join ',') | Should Be 'config,logs'
            $m.createdDataDir | Should Be $true
        }
    }

    It 'leaves a damaged or foreign manifest as it is and only warns' {
        Use-TempHome {
            New-TestDataDir
            foreach ($bad in 'not json', '{"version":2,"createdDataDir":false,"items":[]}', '{"version":1,"createdDataDir":false,"items":["C:\\x"]}') {
                Clear-KitWarnings
                [System.IO.File]::WriteAllText((Get-KitPaths).ManifestFile, $bad)
                Add-KitManifestItem -Item 'config'
                [System.IO.File]::ReadAllText((Get-KitPaths).ManifestFile) | Should Be $bad
                (@(Get-KitWarnings) -ccontains (Get-Msg -Key 'warn.manifestFailed')) | Should Be $true
            }
            Clear-KitWarnings
        }
    }

    It 'a manifest that cannot be written does not fail the save or the log line' {
        Use-TempHome {
            New-Item -ItemType Directory -Path (Get-KitPaths).ManifestFile -Force | Out-Null
            Clear-KitWarnings
            { Save-TestConfig } | Should Not Throw
            { Write-KitLog -Level 'info' -Command 'test' -Result 'ok' } | Should Not Throw
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $true
            Test-Path -LiteralPath (Join-Path (Get-KitPaths).LogsDir 'kakao.log') | Should Be $true
            (@(Get-KitWarnings) -join '|') | Should Be (Get-Msg -Key 'warn.manifestFailed')
            Clear-KitWarnings
        }
    }

    It 'keeps every item when several processes record at the same time' {
        Use-TempHome {
            New-TestDataDir
            $script = @'
$ErrorActionPreference = 'Stop'
foreach ($n in 'Messages.ko', 'Paths', 'Log') { . (Join-Path '__LIB__' ($n + '.ps1')) }
foreach ($i in 0..4) { Add-KitManifestItem -Item ('export:00000000__P__{0}' -f ('{0:x3}' -f $i)) }
exit @(Get-KitWarnings).Count
'@
            $procs = @(1..4 | ForEach-Object {
                $code = $script.Replace('__LIB__', $kitLibDir).Replace('__P__', [string]$_)
                $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($code))
                $p = Start-Process -FilePath 'powershell.exe' -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -EncodedCommand ' + $encoded) -PassThru -WindowStyle Hidden
                $null = $p.Handle
                $p
            })
            foreach ($p in $procs) {
                $p.WaitForExit(60000) | Should Be $true
                $p.ExitCode | Should Be 0
            }
            @((Read-TestManifest).items).Count | Should Be 20
        }
    }
}
