# 내보내기 보관·읽기·검색(카카오톡을 건드리지 않는 부분). 모두 임시 폴더(KAKAO_KIT_HOME)와 합성 자료로만 시험한다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Config', 'Log', 'Parse', 'Export', 'Search')
. (Join-Path $here '_Load.ps1')

$sample = Join-Path $here 'fixtures\export-sample.txt'   # 방 "테스트방", 메시지 4개(2026-10-21 00:05 ~ 2026-10-22 23:59)

function New-TestRoom([string]$Name, [bool]$CanRead = $true, [bool]$AiRead = $false) {
    return [pscustomobject]@{ name = $Name; type = 'open'; verified = $true; canRead = $CanRead; canSend = $false; selfOnly = $true; aiRead = $AiRead; aiSend = $false }
}

function Set-TestRooms([object[]]$Rooms) {
    Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = $null; lastRoom = $null; rooms = @($Rooms) })
}

# 합성 내보내기 파일(UTF-8, BOM 없음, CRLF)을 임시 위치에 만들고 경로를 돌려준다.
function New-TestExport([string]$Room, [string[]]$Body) {
    $text = $Room + " 님과 카카오톡 대화`r`n저장한 날짜 : 2026-10-27 04:10:00`r`n`r`n" + ($Body -join "`r`n") + "`r`n"
    $p = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-export-test-' + [guid]::NewGuid().ToString('N') + '.txt')
    [System.IO.File]::WriteAllText($p, $text, (New-Object System.Text.UTF8Encoding($false)))
    return $p
}

function Remove-TestFile([string]$Path) { if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force } }

function Get-SnapshotNames([string]$Room) {
    $dir = Get-ExportRoomDir -Room $Room
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Name -like 'snapshot-*.txt' } | Sort-Object Name | ForEach-Object { $_.Name })
}

$base = New-Object DateTime 2026, 11, 2, 12, 0, 0

Describe 'Export: 방별 보관 폴더 이름' {
    It 'gives the same folder for the same room, directly under the exports folder' {
        Use-TempHome {
            $a = Get-ExportRoomDir -Room '테스트방'
            $b = Get-ExportRoomDir -Room '테스트방'
            $a | Should Be $b
            (Split-Path -Parent $a) | Should Be (Get-KitPaths).ExportsDir
        }
    }

    It 'gives different folders to rooms whose names look alike after cleaning (a/b and a?b)' {
        Use-TempHome {
            (Get-ExportRoomDir -Room 'a/b') | Should Not Be (Get-ExportRoomDir -Room 'a?b')
        }
    }

    It 'never leaves the exports folder and never uses characters a folder name cannot have, even for hostile names' {
        Use-TempHome {
            $exports = (Get-KitPaths).ExportsDir
            foreach ($name in '..', '..\x', 'C:\x', 'a/../../b', 'CON', 'room.', '😀방') {
                $dir = Get-ExportRoomDir -Room $name
                (Split-Path -Parent $dir) | Should Be $exports
                $leaf = Split-Path -Leaf $dir
                ($leaf.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) | Should Be $false
                $leaf.EndsWith('.') | Should Be $false
                $leaf -ne 'CON' | Should Be $true
            }
        }
    }

    It 'rejects a room name that the allow list would reject (leading space, empty, control character)' {
        Use-TempHome {
            (Get-ThrownError { Get-ExportRoomDir -Room ' 방' }) | Should Not BeNullOrEmpty
            (Get-ThrownError { Get-ExportRoomDir -Room '' }) | Should Not BeNullOrEmpty
            (Get-ThrownError { Get-ExportRoomDir -Room ("방" + [char]0x200B) }) | Should Not BeNullOrEmpty
        }
    }
}

Describe 'Export: Update-ExportStore (보관 3개, 30일)' {
    It 'stores a snapshot and latest.txt that are byte-for-byte the source, and leaves the source in place' {
        Use-TempHome {
            $r = Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base
            (Split-Path -Leaf $r.Snapshot) | Should Be 'snapshot-20261102-120000.txt'
            (Split-Path -Leaf $r.Latest) | Should Be 'latest.txt'
            $src = [System.IO.File]::ReadAllBytes($sample)
            ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($r.Snapshot))) | Should Be ([System.Convert]::ToBase64String($src))
            ([System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($r.Latest))) | Should Be ([System.Convert]::ToBase64String($src))
            (Test-Path -LiteralPath $sample) | Should Be $true
        }
    }

    It 'keeps only the newest 3 snapshots and latest.txt is the newest one' {
        Use-TempHome {
            $stamps = @()
            for ($i = 1; $i -le 4; $i++) {
                $when = $base.AddMinutes($i)
                $stamps += $when.ToString('yyyyMMdd-HHmmss')
                $p = New-TestExport '테스트방' @('--------------- 2026년 10월 21일 수요일 ---------------', "[나] [오전 1:0$i] 글 $i")
                try { Update-ExportStore -Room '테스트방' -SourcePath $p -Now $when | Out-Null } finally { Remove-TestFile $p }
            }
            $names = @(Get-SnapshotNames '테스트방')
            $names.Count | Should Be 3
            $names[0] | Should Be ('snapshot-' + $stamps[1] + '.txt')
            $names[2] | Should Be ('snapshot-' + $stamps[3] + '.txt')
            $latest = Join-Path (Get-ExportRoomDir -Room '테스트방') 'latest.txt'
            ([System.IO.File]::ReadAllText($latest)).Contains('글 4') | Should Be $true
        }
    }

    It 'deletes a snapshot older than 30 days even when fewer than 3 exist, and keeps one that is 29 days old' {
        Use-TempHome {
            $dir = Get-ExportRoomDir -Room '테스트방'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            foreach ($old in $base.AddDays(-31), $base.AddDays(-29)) {
                [System.IO.File]::WriteAllText((Join-Path $dir ('snapshot-' + $old.ToString('yyyyMMdd-HHmmss') + '.txt')), 'old')
            }
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $names = @(Get-SnapshotNames '테스트방')
            $names.Count | Should Be 2
            ($names -contains ('snapshot-' + $base.AddDays(-31).ToString('yyyyMMdd-HHmmss') + '.txt')) | Should Be $false
            ($names -contains ('snapshot-' + $base.AddDays(-29).ToString('yyyyMMdd-HHmmss') + '.txt')) | Should Be $true
        }
    }

    It 'never deletes files that are not kit snapshots (notes, backups, malformed names)' {
        Use-TempHome {
            $dir = Get-ExportRoomDir -Room '테스트방'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            foreach ($n in 'notes.txt', 'snapshot-bad.txt', 'snapshot-20200101-000000.txt.bak') { [System.IO.File]::WriteAllText((Join-Path $dir $n), 'keep me') }
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            foreach ($n in 'notes.txt', 'snapshot-bad.txt', 'snapshot-20200101-000000.txt.bak') { (Test-Path -LiteralPath (Join-Path $dir $n)) | Should Be $true }
        }
    }

    It 'storing twice in the same second replaces the snapshot without an error' {
        Use-TempHome {
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            @(Get-SnapshotNames '테스트방').Count | Should Be 1
        }
    }

    It 'refuses an export whose header names another room, and writes nothing' {
        Use-TempHome {
            $p = New-TestExport '다른방' @('--------------- 2026년 10월 21일 수요일 ---------------', '[나] [오전 1:00] 안녕')
            try {
                $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $p -Now $base }
                $e.Message | Should Be (Get-Msg -Key 'export.roomMismatch' -FormatArgs @('테스트방'))
                $e.ExitCode | Should Be 3
                (Test-Path -LiteralPath (Get-ExportRoomDir -Room '테스트방')) | Should Be $false
            }
            finally { Remove-TestFile $p }
        }
    }

    It 'refuses a file that is not a KakaoTalk export and a file that does not exist, and writes nothing' {
        Use-TempHome {
            $junk = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-junk-' + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($junk, "그냥 글입니다`r`n둘째 줄")
            try {
                $e1 = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $junk -Now $base }
                $e1.Message | Should Be (Get-Msg -Key 'parse.notExport' -FormatArgs @($junk))
                $e2 = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath ($junk + '.missing') -Now $base }
                $e2.Message | Should Be (Get-Msg -Key 'parse.fileNotFound' -FormatArgs @($junk + '.missing'))
                (Test-Path -LiteralPath (Get-ExportRoomDir -Room '테스트방')) | Should Be $false
            }
            finally { Remove-TestFile $junk }
        }
    }

    It 'turns a storage failure into a Korean kit error instead of a raw system error' {
        Use-TempHome {
            New-Item -ItemType Directory -Path (Get-KitPaths).DataDir -Force | Out-Null
            [System.IO.File]::WriteAllText((Get-KitPaths).ExportsDir, 'a file where the folder should be')
            $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
            ($e -is [KakaoKitException]) | Should Be $true
            $e.Message | Should Be (Get-Msg -Key 'export.storeFailed')
            $e.ExitCode | Should Be 3
        }
    }
}

# 링크(연결 지점) 시험용. 링크 너머 폴더는 시험 폴더 안에 두고, 끝나면 링크만 먼저 지운다(Use-TempHome 의 재귀 삭제가 따라가지 않게).
function New-TestOutside {
    $o = [System.IO.Path]::Combine((Split-Path -Parent $env:KAKAO_KIT_HOME), 'outside')
    [void][System.IO.Directory]::CreateDirectory($o)
    return $o
}
function New-TestJunction([string]$Link, [string]$Target) {
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $Link))
    New-Item -ItemType Junction -Path $Link -Target $Target | Out-Null
}
function Remove-TestJunction([string]$Link) { if (Test-Path -LiteralPath $Link) { [System.IO.Directory]::Delete($Link) } }
function Get-TestEntries([string]$Dir) { return @(Get-ChildItem -LiteralPath $Dir -Recurse -Force) }

Describe 'Export: 보관 위치에 링크가 있으면 쓰지 않는다' {
    It '방 폴더·exports 폴더·데이터 폴더가 링크면 storeLinked 로 멈추고 링크 너머에 아무것도 만들지 않는다' {
        foreach ($place in 'room', 'exports', 'data') {
            Use-TempHome {
                $outside = New-TestOutside
                $link = switch ($place) { 'room' { Get-ExportRoomDir -Room '테스트방' } 'exports' { (Get-KitPaths).ExportsDir } 'data' { (Get-KitPaths).DataDir } }
                New-TestJunction $link $outside
                try {
                    $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
                    $e.Data['kitReason'] | Should Be 'export.storeLinked'
                    $e.ExitCode | Should Be 3
                    $e.Message | Should Be (Get-Msg -Key 'export.storeLinked')
                    @(Get-TestEntries $outside).Count | Should Be 0
                }
                finally { Remove-TestJunction $link }
            }
        }
    }

    It 'latest.txt·이번 초의 snapshot·정리 대상 이름의 snapshot 자리가 링크면 아무것도 쓰거나 지우지 않는다' {
        foreach ($name in 'latest.txt', 'snapshot-20261102-120000.txt', 'snapshot-20200101-000000.txt') {
            Use-TempHome {
                $outside = New-TestOutside
                $roomDir = Get-ExportRoomDir -Room '테스트방'
                $link = Join-Path $roomDir $name
                New-TestJunction $link $outside
                try {
                    $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
                    $e.Data['kitReason'] | Should Be 'export.storeLinked'
                    @(Get-TestEntries $outside).Count | Should Be 0
                    (@(Get-ChildItem -LiteralPath $roomDir -Force | ForEach-Object { $_.Name }) -join ',') | Should Be $name
                }
                finally { Remove-TestJunction $link }
            }
        }
    }

    It '링크인지 확인하지 못하면 storeUnverified 로 멈추고 폴더도 만들지 않는다' {
        Use-TempHome {
            function Get-KitPathLinkState { param([string]$FullPath) return 'unknown' }
            $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
            $e.Data['kitReason'] | Should Be 'export.storeUnverified'
            $e.ExitCode | Should Be 3
            $e.Message | Should Be (Get-Msg -Key 'export.storeUnverified')
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It '폴더를 만든 뒤에도 다시 본다: 만든 뒤에 링크로 확인되면 파일도 목록도 쓰지 않는다' {
        Use-TempHome {
            function Get-KitPathLinkState {
                param([string]$FullPath)
                if (Test-Path -LiteralPath (Get-ExportRoomDir -Room '테스트방')) { return 'link' }
                return 'none'
            }
            $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
            $e.Data['kitReason'] | Should Be 'export.storeLinked'
            @(Get-ChildItem -LiteralPath (Get-ExportRoomDir -Room '테스트방') -Force).Count | Should Be 0
            Test-Path -LiteralPath (Get-KitPaths).ManifestFile | Should Be $false
        }
    }

    It '정리할 때 지우기 직전에 다시 보고, 링크이거나 확인하지 못하는 snapshot 은 지우지 않는다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($roomDir)
            foreach ($n in 'snapshot-20200101-000000.txt', 'snapshot-20200102-000000.txt') { [System.IO.File]::WriteAllText((Join-Path $roomDir $n), 'old') }
            function Get-KitPathLinkState {
                param([string]$FullPath)
                if ($FullPath.EndsWith('snapshot-20200101-000000.txt')) { return 'link' }
                if ($FullPath.EndsWith('snapshot-20200102-000000.txt')) { return 'unknown' }
                return 'none'
            }
            (Remove-ExpiredExportSnapshots -Dir $roomDir -Keep '' -Now $base) | Should Be 0
            @(Get-ChildItem -LiteralPath $roomDir -File).Count | Should Be 2
        }
    }

    It '링크가 없으면 판정은 none, 있으면 link 다' {
        Use-TempHome {
            $outside = New-TestOutside
            $link = Join-Path (Get-KitPaths).DataDir 'linked'
            (Get-KitPathLinkState -FullPath $outside) | Should BeExactly 'none'
            (Get-KitPathLinkState -FullPath (Join-Path $outside 'missing\file.txt')) | Should BeExactly 'none'
            New-TestJunction $link $outside
            try {
                (Get-KitPathLinkState -FullPath $link) | Should BeExactly 'link'
                (Get-KitPathLinkState -FullPath (Join-Path $link 'file.txt')) | Should BeExactly 'link'
            }
            finally { Remove-TestJunction $link }
        }
    }
}

Describe 'Export: 임시 파일과 보관 목록 순서' {
    It '임시 파일 이름은 호출마다 새로 만드는 kitexport-<32자리 16진수>.tmp 다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            $a = New-KitExportTempPath -Dir $roomDir
            $b = New-KitExportTempPath -Dir $roomDir
            (Split-Path -Parent $a) | Should Be $roomDir
            (Split-Path -Leaf $a) | Should MatchExactly '\Akitexport-[0-9a-f]{32}\.tmp\z'
            $a | Should Not Be $b
        }
    }

    It '예전 고정 이름(.txt.tmp)의 파일은 덮어쓰지도 지우지도 않는다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($roomDir)
            $old = @((Join-Path $roomDir 'latest.txt.tmp'), (Join-Path $roomDir 'snapshot-20261102-120000.txt.tmp'))
            foreach ($p in $old) { [System.IO.File]::WriteAllText($p, 'mine') }
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            foreach ($p in $old) { [System.IO.File]::ReadAllText($p) | Should Be 'mine' }
        }
    }

    It '임시 파일 이름이 이미 있으면 덮어쓰지 않고 실패하며 그 파일을 지우지 않는다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($roomDir)
            $taken = Join-Path $roomDir ('kitexport-' + ('c' * 32) + '.tmp')
            [System.IO.File]::WriteAllText($taken, 'mine')
            function New-KitExportTempPath { param([string]$Dir) return (Join-Path $Dir ('kitexport-' + ('c' * 32) + '.tmp')) }
            $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
            $e.Data['kitReason'] | Should Be 'export.storeFailed'
            [System.IO.File]::ReadAllText($taken) | Should Be 'mine'
            @(Get-ChildItem -LiteralPath $roomDir -File).Count | Should Be 1
        }
    }

    It '바꿔 넣기에 실패하면 이번에 만든 임시 파일만 지운다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($roomDir)
            $latest = Join-Path $roomDir 'latest.txt'
            $other = 'kitexport-' + ('a' * 32) + '.tmp'
            [System.IO.File]::WriteAllText($latest, 'old')
            [System.IO.File]::WriteAllText((Join-Path $roomDir $other), 'keep')
            $lock = [System.IO.File]::Open($latest, 'Open', 'Read', 'Read')
            try { $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base } }
            finally { $lock.Dispose() }
            $e.Data['kitReason'] | Should Be 'export.storeFailed'
            [System.IO.File]::ReadAllText($latest) | Should Be 'old'
            (@(Get-ChildItem -LiteralPath $roomDir -Filter '*.tmp' | ForEach-Object { $_.Name }) -join ',') | Should Be $other
        }
    }

    It 'latest.txt 가 밖의 파일과 하드 링크여도 그 파일 내용에는 쓰지 않는다' {
        Use-TempHome {
            $outside = New-TestOutside
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($roomDir)
            $other = Join-Path $outside 'other.txt'
            [System.IO.File]::WriteAllText($other, 'mine')
            New-Item -ItemType HardLink -Path (Join-Path $roomDir 'latest.txt') -Target $other | Out-Null
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            [System.IO.File]::ReadAllText($other) | Should Be 'mine'
            [System.IO.File]::ReadAllText((Join-Path $roomDir 'latest.txt')).Contains('테스트방') | Should Be $true
        }
    }

    It '새 방 폴더는 보관 목록에 적힌 것을 확인하기 전에는 복사하지 않는다(목록이 깨진 경우)' {
        Use-TempHome {
            [void][System.IO.Directory]::CreateDirectory((Get-KitPaths).DataDir)
            [System.IO.File]::WriteAllText((Get-KitPaths).ManifestFile, 'not json')
            # 다시 실행해도 같다: 첫 실행이 방 폴더를 남기면 다음에는 이미 있던 폴더로 보여 목록 없이 복사하게 된다.
            foreach ($attempt in 1, 2) {
                $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
                $e.Data['kitReason'] | Should Be 'export.storeFailed'
                Test-Path -LiteralPath (Get-ExportRoomDir -Room '테스트방') | Should Be $false
            }
            [System.IO.File]::ReadAllText((Get-KitPaths).ManifestFile) | Should Be 'not json'
        }
    }

    It '보관 목록이 읽기 전용이라 쓸 수 없으면 방 폴더를 만들기 전에 멈추고 다시 해도 멈춘다' {
        Use-TempHome {
            [void][System.IO.Directory]::CreateDirectory((Get-KitPaths).DataDir)
            Add-KitManifestItem -Item 'config' -CreatedDataDir $true
            $list = (Get-KitPaths).ManifestFile
            $before = [System.IO.File]::ReadAllText($list)
            [System.IO.File]::SetAttributes($list, [System.IO.FileAttributes]::ReadOnly)
            try {
                foreach ($attempt in 1, 2) {
                    $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
                    $e.Data['kitReason'] | Should Be 'export.storeFailed'
                    Test-Path -LiteralPath (Get-ExportRoomDir -Room '테스트방') | Should Be $false
                }
                [System.IO.File]::ReadAllText($list) | Should Be $before
            }
            finally { [System.IO.File]::SetAttributes($list, [System.IO.FileAttributes]::Normal) }
        }
    }

    It '새 방 폴더는 보관 목록에 적힌 것을 확인하기 전에는 복사하지 않는다(적기가 조용히 실패한 경우)' {
        Use-TempHome {
            function Add-KitManifestItem { param([string]$Item, [bool]$CreatedDataDir) }
            $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
            $e.Data['kitReason'] | Should Be 'export.storeFailed'
            # 만든 빈 폴더는 지우지 않는다(경로로 지우면 그 사이 남의 것이 됐을 수 있다). 대화는 복사하지 않는다.
            Test-Path -LiteralPath (Get-ExportRoomDir -Room '테스트방') | Should Be $true
            @(Get-ChildItem -LiteralPath (Get-ExportRoomDir -Room '테스트방') -Force).Count | Should Be 0
        }
    }

    It '없다고 본 뒤에 남이 방 폴더를 만들면 내가 만든 것으로 목록에 적지 않는다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            function New-KitExportStagingPath {
                param([string]$Dir)
                [void][System.IO.Directory]::CreateDirectory($Dir)
                [System.IO.File]::WriteAllText((Join-Path $Dir 'theirs.txt'), 'theirs')
                return (Join-Path (Split-Path -Parent $Dir) 'staging-for-test.new')
            }
            $r = Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base
            Test-Path -LiteralPath $r.Latest | Should Be $true
            Test-Path -LiteralPath (Get-KitPaths).ManifestFile | Should Be $false
            [System.IO.File]::ReadAllText((Join-Path $roomDir 'theirs.txt')) | Should Be 'theirs'
            @(Get-ChildItem -LiteralPath (Get-KitPaths).ExportsDir -Force).Count | Should Be 1
        }
    }

    It '방 폴더를 만들 때 쓰는 임시 이름은 방 폴더 모양(-12자리)으로 끝나지 않고 성공하면 남지 않는다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            $staging = New-KitExportStagingPath -Dir $roomDir
            (Split-Path -Parent $staging) | Should Be (Split-Path -Parent $roomDir)
            (Split-Path -Leaf $staging) | Should Not Match '-[0-9a-f]{12}\z'
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            (@(Get-ChildItem -LiteralPath (Get-KitPaths).ExportsDir -Force | ForEach-Object { $_.Name }) -join ',') | Should Be (Split-Path -Leaf $roomDir)
        }
    }

    It '보관 복사는 파일 전체를 메모리에 올리지 않고 스트림으로 하며 바이트가 그대로다' {
        Use-TempHome {
            $code = (Get-Command Copy-ExportFileAtomic).Definition
            $code | Should Not Match 'ReadAllBytes'
            $code | Should Match 'CopyTo'
            $dir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($dir)
            $bytes = New-Object byte[] (3MB + 7)
            (New-Object System.Random 7).NextBytes($bytes)
            $from = Join-Path $dir 'from.bin'
            $to = Join-Path $dir 'to.bin'
            [System.IO.File]::WriteAllBytes($from, $bytes)
            Copy-ExportFileAtomic -From $from -To $to
            (Get-FileHash -LiteralPath $to).Hash | Should Be (Get-FileHash -LiteralPath $from).Hash
        }
    }

    It 'latest.txt 가 읽기 전용이어도 새 내용으로 바꾼다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($roomDir)
            $latest = Join-Path $roomDir 'latest.txt'
            [System.IO.File]::WriteAllText($latest, 'old')
            [System.IO.File]::SetAttributes($latest, [System.IO.FileAttributes]::ReadOnly)
            try {
                Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
                [System.IO.File]::ReadAllText($latest).Contains('테스트방') | Should Be $true
                (Get-Item -LiteralPath $latest).IsReadOnly | Should Be $false
                @(Get-ChildItem -LiteralPath $roomDir -Filter '*.tmp').Count | Should Be 0
            }
            finally { [System.IO.File]::SetAttributes($latest, [System.IO.FileAttributes]::Normal) }
        }
    }

    It '읽기 전용 latest.txt 를 바꾸지 못하면 읽기 전용 속성을 되돌린다' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            [void][System.IO.Directory]::CreateDirectory($roomDir)
            $latest = Join-Path $roomDir 'latest.txt'
            [System.IO.File]::WriteAllText($latest, 'old')
            [System.IO.File]::SetAttributes($latest, [System.IO.FileAttributes]::ReadOnly)
            $lock = [System.IO.File]::Open($latest, 'Open', 'Read', 'Read')
            try {
                $e = Get-ThrownError { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base }
                $e.Data['kitReason'] | Should Be 'export.storeFailed'
                [System.IO.File]::ReadAllText($latest) | Should Be 'old'
                (Get-Item -LiteralPath $latest).IsReadOnly | Should Be $true
            }
            finally {
                $lock.Dispose()
                [System.IO.File]::SetAttributes($latest, [System.IO.FileAttributes]::Normal)
            }
        }
    }

    It '목록에 없이 이미 있던 방 폴더는 새로 적지 않고 지금처럼 보관한다' {
        Use-TempHome {
            [void][System.IO.Directory]::CreateDirectory((Get-ExportRoomDir -Room '테스트방'))
            $r = Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base
            Test-Path -LiteralPath $r.Latest | Should Be $true
            Test-Path -LiteralPath (Get-KitPaths).ManifestFile | Should Be $false
        }
    }

    It '새 방 폴더는 방 이름 없이 해시만 보관 목록에 적는다' {
        Use-TempHome {
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $dir1 = Get-ExportRoomDir -Room '테스트방'
            $m = Read-KitManifest -Path (Get-KitPaths).ManifestFile
            ($m.Items -ccontains ('export:' + $dir1.Substring($dir1.Length - 12))) | Should Be $true
            $m.CreatedDataDir | Should Be $true
        }
    }
}

Describe 'Export: Read-KakaoRoom' {
    It 'says in Korean that nothing is stored yet when there is no export' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            $e = Get-ThrownError { Read-KakaoRoom -Room '테스트방' }
            $e.Message | Should Be (Get-Msg -Key 'export.noExport' -FormatArgs @('테스트방'))
            $e.ExitCode | Should Be 3
        }
    }

    It 'returns all messages of the stored export in order' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $m = @(Read-KakaoRoom -Room '테스트방')
            $m.Count | Should Be 4
            $m[0].Text | Should Be '자정 지나서 보낸 글'
            $m[3].Timestamp | Should Be (New-Object DateTime 2026, 10, 22, 23, 59, 0)
        }
    }

    It '-Last returns only the newest N messages, still in order' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $m = @(Read-KakaoRoom -Room '테스트방' -Last 2)
            $m.Count | Should Be 2
            $m[1].Timestamp | Should Be (New-Object DateTime 2026, 10, 22, 23, 59, 0)
            @(Read-KakaoRoom -Room '테스트방' -Last 99).Count | Should Be 4
        }
    }

    It '-Since keeps only messages inside the time window counted back from now' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $now = New-Object DateTime 2026, 10, 23, 12, 0, 0
            @(Read-KakaoRoom -Room '테스트방' -Since ([timespan]::FromDays(1)) -Now $now).Count | Should Be 1
            @(Read-KakaoRoom -Room '테스트방' -Since ([timespan]::FromDays(3)) -Now $now).Count | Should Be 4
        }
    }

    It '-Since leaves out a message that has no known time (it cannot be shown to be recent), while no -Since keeps it' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            $p = New-TestExport '테스트방' @('[나] [오전 1:00] 날짜 줄보다 앞선 글', '--------------- 2026년 10월 21일 수요일 ---------------', '[나] [오전 2:00] 날짜 있는 글')
            try { Update-ExportStore -Room '테스트방' -SourcePath $p -Now $base | Out-Null } finally { Remove-TestFile $p }
            $now = New-Object DateTime 2026, 10, 21, 12, 0, 0
            @(Read-KakaoRoom -Room '테스트방').Count | Should Be 2
            $m = @(Read-KakaoRoom -Room '테스트방' -Since ([timespan]::FromDays(1)) -Now $now)
            $m.Count | Should Be 1
            $m[0].Text | Should Be '날짜 있는 글'
        }
    }

    It 'rejects a count or a window that is not positive, with a Korean message' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            (Get-ThrownError { Read-KakaoRoom -Room '테스트방' -Last 0 }).Message | Should Be (Get-Msg -Key 'export.optionInvalid')
            (Get-ThrownError { Read-KakaoRoom -Room '테스트방' -Last -3 }).Message | Should Be (Get-Msg -Key 'export.optionInvalid')
            (Get-ThrownError { Read-KakaoRoom -Room '테스트방' -Since ([timespan]::Zero) }).Message | Should Be (Get-Msg -Key 'export.optionInvalid')
        }
    }

    It 'reads only latest.txt, so a newer export replaces the older view' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $p = New-TestExport '테스트방' @('--------------- 2026년 11월 1일 일요일 ---------------', '[나] [오전 1:00] 새 내보내기')
            try { Update-ExportStore -Room '테스트방' -SourcePath $p -Now $base.AddMinutes(5) | Out-Null } finally { Remove-TestFile $p }
            $m = @(Read-KakaoRoom -Room '테스트방')
            $m.Count | Should Be 1
            $m[0].Text | Should Be '새 내보내기'
        }
    }

    It 'refuses a room that is not on the allow list, or whose reading is switched off, before touching any file' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방'; New-TestRoom '막힌방' -CanRead $false)
            $p = New-TestExport '막힌방' @('[나] [오전 1:00] x')
            try { Update-ExportStore -Room '막힌방' -SourcePath $p -Now $base | Out-Null } finally { Remove-TestFile $p }
            $e1 = Get-ThrownError { Read-KakaoRoom -Room '미등록방' }
            $e1.Message | Should Be (Get-Msg -Key 'export.notAllowed' -FormatArgs @('미등록방'))
            $e2 = Get-ThrownError { Read-KakaoRoom -Room '막힌방' }
            $e2.Message | Should Be (Get-Msg -Key 'export.notAllowed' -FormatArgs @('막힌방'))
            $e2.ExitCode | Should Be 6
        }
    }

    It 'lets an AI caller read only rooms whose AI reading is on; a human is not held to that switch; an unknown caller is refused' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방'; New-TestRoom 'AI방' -AiRead $true)
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $p = New-TestExport 'AI방' @('--------------- 2026년 10월 21일 수요일 ---------------', '[나] [오전 1:00] 열린 글')
            try { Update-ExportStore -Room 'AI방' -SourcePath $p -Now $base | Out-Null } finally { Remove-TestFile $p }
            (Get-ThrownError { Read-KakaoRoom -Room '테스트방' -Caller ai }).Message | Should Be (Get-Msg -Key 'export.notAllowed' -FormatArgs @('테스트방'))
            @(Read-KakaoRoom -Room 'AI방' -Caller ai).Count | Should Be 1
            @(Read-KakaoRoom -Room '테스트방' -Caller human).Count | Should Be 4
            (Get-ThrownError { Read-KakaoRoom -Room 'AI방' -Caller robot }) | Should Not BeNullOrEmpty
        }
    }
}

Describe 'Export: 저장본 정보' {
    It 'Read-KakaoRoomSnapshot 은 저장 시각과, 조건과 상관없는 저장본 전체 개수를 함께 돌려준다' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now ([datetime]'2026-10-27T04:10:00') | Out-Null
            $s = Read-KakaoRoomSnapshot -Room '테스트방' -Last 1
            $s.SavedAt | Should Be ([datetime]'2026-10-27T04:10:00')
            $s.StoredCount | Should Be 4
            @($s.Messages).Count | Should Be 1
        }
    }

    It '검색의 -Snapshots 는 찾은 것이 없는 저장본도 담는다' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now ([datetime]'2026-10-27T04:10:00') | Out-Null
            $list = New-Object 'System.Collections.Generic.List[object]'
            @(Search-KakaoExports -Keyword '없는낱말' -Snapshots $list).Count | Should Be 0
            $list.Count | Should Be 1
            ($list[0].PSObject.Properties.Name -join ',') | Should BeExactly 'SavedAt,StoredCount,Source'
            $list[0].StoredCount | Should Be 4
        }
    }
}

Describe 'Search: Search-KakaoExports' {
    It 'finds a keyword ignoring upper/lower case and returns room, time, sender and text' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $hits = @(Search-KakaoExports -Keyword 'SEND CHECK')
            $hits.Count | Should Be 1
            $hits[0].Room | Should Be '테스트방'
            $hits[0].Sender | Should Be '나'
            $hits[0].Text | Should Be '[kakao-kit test] send check'
            $hits[0].Timestamp | Should Be (New-Object DateTime 2026, 10, 21, 2, 59, 0)
        }
    }

    It 'treats the keyword as plain text, not as a pattern' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            @(Search-KakaoExports -Keyword '.*').Count | Should Be 0
            @(Search-KakaoExports -Keyword '[kakao-kit test]').Count | Should Be 1
        }
    }

    It 'gives each message once even when several snapshots hold it (only latest.txt is searched)' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            for ($i = 1; $i -le 3; $i++) { Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base.AddMinutes($i) | Out-Null }
            @(Get-SnapshotNames '테스트방').Count | Should Be 3
            @(Search-KakaoExports -Keyword 'send check').Count | Should Be 1
        }
    }

    It 'searches all readable rooms, skips rooms without an export, and -Room narrows to one room' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방'; New-TestRoom 'AI방' -AiRead $true; New-TestRoom '빈방')
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $p = New-TestExport 'AI방' @('--------------- 2026년 10월 21일 수요일 ---------------', '[나] [오전 1:00] send check 두 번째 방')
            try { Update-ExportStore -Room 'AI방' -SourcePath $p -Now $base | Out-Null } finally { Remove-TestFile $p }
            @(Search-KakaoExports -Keyword 'send check').Count | Should Be 2
            $one = @(Search-KakaoExports -Keyword 'send check' -Room 'AI방')
            $one.Count | Should Be 1
            $one[0].Room | Should Be 'AI방'
        }
    }

    It 'gives an AI caller only rooms whose AI reading is on, and refuses an explicit room that is not allowed' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방'; New-TestRoom 'AI방' -AiRead $true)
            Update-ExportStore -Room '테스트방' -SourcePath $sample -Now $base | Out-Null
            $p = New-TestExport 'AI방' @('--------------- 2026년 10월 21일 수요일 ---------------', '[나] [오전 1:00] send check 열린 방')
            try { Update-ExportStore -Room 'AI방' -SourcePath $p -Now $base | Out-Null } finally { Remove-TestFile $p }
            $hits = @(Search-KakaoExports -Keyword 'send check' -Caller ai)
            $hits.Count | Should Be 1
            $hits[0].Room | Should Be 'AI방'
            (Get-ThrownError { Search-KakaoExports -Keyword 'send check' -Room '테스트방' -Caller ai }).Message | Should Be (Get-Msg -Key 'export.notAllowed' -FormatArgs @('테스트방'))
        }
    }

    It 'refuses an empty or blank keyword with a Korean message' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            (Get-ThrownError { Search-KakaoExports -Keyword '' }).Message | Should Be (Get-Msg -Key 'search.keywordEmpty')
            (Get-ThrownError { Search-KakaoExports -Keyword '   ' }).Message | Should Be (Get-Msg -Key 'search.keywordEmpty')
        }
    }

    It 'returns nothing (not an error) when no room has a stored export, but says so when the one room asked for has none' {
        Use-TempHome {
            Set-TestRooms @(New-TestRoom '테스트방')
            @(Search-KakaoExports -Keyword 'send check').Count | Should Be 0
            (Get-ThrownError { Search-KakaoExports -Keyword 'send check' -Room '테스트방' }).Message | Should Be (Get-Msg -Key 'export.noExport' -FormatArgs @('테스트방'))
        }
    }
}

Describe 'Export: 남은 임시 파일 정리와 링크' {
    It 'verify 폴더가 링크면 링크 너머의 파일을 지우지 않고 알린다' {
        Use-TempHome {
            $outside = New-TestOutside
            $kept = [System.IO.Path]::Combine($outside, 'v0123456789ab.txt')
            [System.IO.File]::WriteAllText($kept, 'keep')
            $verify = [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify')
            New-TestJunction $verify $outside
            try {
                Clear-KitWarnings
                Remove-LeftoverExportTemps
                [System.IO.File]::ReadAllText($kept) | Should BeExactly 'keep'
                @(Get-KitWarningEntries | Where-Object { $_.Key -ceq 'export.tempFileLeft' }).Count | Should Be 1
            }
            finally { Remove-TestJunction $verify; Clear-KitWarnings }
        }
    }

    It '임시 파일 이름의 항목이 링크면 건너뛰어 알리고, 나머지 남은 임시 파일은 지운다' {
        Use-TempHome {
            $outside = New-TestOutside
            $kept = [System.IO.Path]::Combine($outside, 'keep.txt')
            [System.IO.File]::WriteAllText($kept, 'keep')
            $verify = [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify')
            [void][System.IO.Directory]::CreateDirectory($verify)
            $linked = [System.IO.Path]::Combine($verify, 'vaaaaaaaaaaaa.txt')
            $left = [System.IO.Path]::Combine($verify, 'vbbbbbbbbbbbb.txt')
            [System.IO.File]::WriteAllText($left, "테스트방 님과 카카오톡 대화`r`n저장한 날짜 : 2026-11-15 13:06:00`r`n")
            New-TestJunction $linked $outside
            try {
                Clear-KitWarnings
                Remove-LeftoverExportTemps
                [System.IO.File]::Exists($left) | Should Be $false
                [System.IO.Directory]::Exists($linked) | Should Be $true
                [System.IO.File]::ReadAllText($kept) | Should BeExactly 'keep'
                @(Get-KitWarningEntries | Where-Object { $_.Key -ceq 'export.tempFileLeft' }).Count | Should Be 1
            }
            finally { Remove-TestJunction $linked; Clear-KitWarnings }
        }
    }

    It '이름만 같고 대화 내보내기 머리글이 없거나 읽지 못하는 파일은 남기고 알린다' {
        Use-TempHome {
            $verify = [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify')
            [void][System.IO.Directory]::CreateDirectory($verify)
            $plain = [System.IO.Path]::Combine($verify, 'vaaaaaaaaaaaa.txt')
            $empty = [System.IO.Path]::Combine($verify, 'vbbbbbbbbbbbb.txt')
            $titleOnly = [System.IO.Path]::Combine($verify, 'vcccccccccccc.txt')
            $busy = [System.IO.Path]::Combine($verify, 'vdddddddddddd.txt')
            [System.IO.File]::WriteAllText($plain, 'keep')
            [System.IO.File]::WriteAllText($empty, '')
            [System.IO.File]::WriteAllText($titleOnly, "테스트방 님과 카카오톡 대화`r`n")
            [System.IO.File]::WriteAllText($busy, "테스트방 님과 카카오톡 대화`r`n저장한 날짜 : 2026-11-15 13:06:00`r`n")
            $hold = New-Object System.IO.FileStream($busy, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
            try {
                Clear-KitWarnings
                Remove-LeftoverExportTemps
                foreach ($p in $plain, $empty, $titleOnly, $busy) { [System.IO.File]::Exists($p) | Should Be $true }
                @(Get-KitWarningEntries | Where-Object { $_.Key -ceq 'export.tempFileLeft' }).Count | Should Be 1
            }
            finally { $hold.Dispose(); Clear-KitWarnings }
        }
    }
}

Describe 'Export: 별칭 드라이브 뒤의 연결 (KK-LINK3)' {
    # 실제 subst 는 만들지 않는다: 드라이브 이름표를 읽는 함수만 바꿔 넣는다. Q: 는 시스템 드라이브가 아닌 글자다.
    It '디스크 볼륨에 바로 이어진 글자만 통과하고, 별칭·네트워크·그 밖의 장치·없는 드라이브·조회 실패는 속성을 읽지 않고 storeUnverified 다' {
        $script:linkWalks = 0
        function Get-KitPathLinkState { param([string]$FullPath, [scriptblock]$Attributes) $script:linkWalks++; return 'none' }
        $targets = '\??\C:\kakaokit-alias', '\Device\LanmanRedirector\;Q:0\server\share', '\Device\HarddiskVolume3\sub', '\Device\ImDisk0', $null, 'THROW'
        foreach ($target in $targets) {
            function Get-HomeDriveTarget { param([string]$Drive) if ($target -ceq 'THROW') { throw 'query failed' } return $target }
            $e = Get-ThrownError { Assert-KitExportNoLink -Path 'Q:\kit\exports' }
            $e.Data['kitReason'] | Should Be 'export.storeUnverified'
            $e.ExitCode | Should Be 3
        }
        $script:linkWalks | Should Be 0
        function Get-HomeDriveTarget { param([string]$Drive) return '\Device\HarddiskVolume3' }
        (Get-ThrownError { Assert-KitExportNoLink -Path 'Q:\kit\exports' }) | Should BeNullOrEmpty
        $script:linkWalks | Should Be 1
    }

    It '보관 중 정리는 확인하지 못하는 자리의 파일을 지우지 않는다(옛 스냅샷·남은 임시 파일·늦은 임시 파일)' {
        Use-TempHome {
            $roomDir = Get-ExportRoomDir -Room '테스트방'
            $verify = [System.IO.Path]::Combine((Get-KitPaths).DataDir, 'verify')
            foreach ($d in $roomDir, $verify) { [void][System.IO.Directory]::CreateDirectory($d) }
            $old = Join-Path $roomDir 'snapshot-20200101-000000.txt'
            [System.IO.File]::WriteAllText($old, 'old')
            $left = Join-Path $verify 'vbbbbbbbbbbbb.txt'
            [System.IO.File]::WriteAllText($left, "테스트방 님과 카카오톡 대화`r`n저장한 날짜 : 2026-11-15 13:06:00`r`n")
            # 폴더는 확인되고 파일 하나하나는 확인되지 않는 상황: 지우기 직전의 검사를 본다.
            function Get-KitStoreLinkState { param([string]$Path) if ($Path.EndsWith('.txt')) { return 'unknown' } return 'none' }
            try {
                Clear-KitWarnings
                (Remove-ExpiredExportSnapshots -Dir $roomDir -Keep '' -Now $base) | Should Be 0
                Remove-LeftoverExportTemps
                Remove-KitExportSentTemp -Path $left
                [System.IO.File]::Exists($old) | Should Be $true
                [System.IO.File]::Exists($left) | Should Be $true
                @(Get-KitWarningEntries | Where-Object { $_.Key -ceq 'export.tempFileLeft' }).Count | Should Be 1
            }
            finally { Clear-KitWarnings }
        }
    }
}
