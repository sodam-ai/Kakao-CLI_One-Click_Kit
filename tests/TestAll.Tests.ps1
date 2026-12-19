$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @()
. (Join-Path $here '_Load.ps1')
. (Join-Path $kitRoot 'tools\Get-KitSkipWarning.ps1')

# Test-All 의 건너뜀 경고: 건너뜀이 0 이면 출력이 이전과 같고(경고 없음), N 이면 정확히 한 줄이 붙는다. 실패 판정·종료 코드는 건너뜀과 무관하다.
function New-SkippedItem([string]$Describe) { [pscustomobject]@{ Describe = $Describe; Name = 'x'; Result = 'Skipped' } }

Describe 'Test-All: 건너뜀 경고 문구' {
    It 'prints nothing when nothing was skipped (the output stays exactly as before)' {
        $null -eq (Get-KitSkipWarning -SkippedCount 0) | Should Be $true
        $null -eq (Get-KitSkipWarning -SkippedCount 0 -SkippedTests @(New-SkippedItem 'Clip: Use-TextClipboard')) | Should Be $true
    }

    It 'prints exactly one fixed line when tests were skipped and the kind is not confirmed' {
        (Get-KitSkipWarning -SkippedCount 3) | Should BeExactly '경고: 건너뜀 3: 통과로 세지 않음'
        (Get-KitSkipWarning -SkippedCount 2 -SkippedTests @((New-SkippedItem 'Other'), (New-SkippedItem 'Clip: Use-TextClipboard'))) | Should BeExactly '경고: 건너뜀 2: 통과로 세지 않음'
        # 건너뛴 시험 이름 수가 건너뜀 수와 다르면 종류를 확인할 수 없으므로 기본 한 줄만 낸다.
        (Get-KitSkipWarning -SkippedCount 8 -SkippedTests @((New-SkippedItem 'Clip: Use-TextClipboard'))) | Should BeExactly '경고: 건너뜀 8: 통과로 세지 않음'
    }

    It 'adds the Clip kind only when every skipped test is confirmed to be one of the real Clip tests' {
        $eight = @(1..8 | ForEach-Object { New-SkippedItem 'Clip: Use-TextClipboard' })
        (Get-KitSkipWarning -SkippedCount 8 -SkippedTests $eight) | Should BeExactly '경고: 건너뜀 8: 통과로 세지 않음 (Clip 8: 클립보드에 이미지·파일·오디오가 있어 건너뜀)'
    }

    It 'still names the Describe that the kind check relies on, and only that Describe is skipped by the clipboard' {
        $text = [System.IO.File]::ReadAllText((Join-Path $here 'Clip.Tests.ps1'))
        ([regex]::Matches($text, "Describe 'Clip: Use-TextClipboard'")).Count | Should Be 1
        $skipLines = @(($text -split "`n") | Where-Object { $_ -match '-Skip:\$skipClip' })
        $skipLines.Count | Should Be 8
    }
}

Describe 'Test-All: 실제 실행기의 출력과 종료 코드' {
    function Invoke-TinyTestAll([string]$TestsBody, [string]$Name = 'Tiny') {
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ('kakaokit-testall-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $dir 'tools') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $dir 'tests') -Force | Out-Null
        try {
            Copy-Item -LiteralPath (Join-Path $kitRoot 'tools\Test-All.ps1') -Destination (Join-Path $dir 'tools')
            Copy-Item -LiteralPath (Join-Path $kitRoot 'tools\Get-KitSkipWarning.ps1') -Destination (Join-Path $dir 'tools')
            [System.IO.File]::WriteAllText((Join-Path $dir ($Name + '.Tests.ps1')), $TestsBody, (New-Object System.Text.UTF8Encoding($false)))
            Move-Item -LiteralPath (Join-Path $dir ($Name + '.Tests.ps1')) -Destination (Join-Path $dir 'tests')
            $runner = Join-Path $dir 'run.ps1'
            $out = Join-Path $dir 'out.txt'
            [System.IO.File]::WriteAllText($runner, "param(`$TestAll, `$Out)`n`$ErrorActionPreference = 'Continue'`n& `$TestAll -Name '$Name' *>&1 | Out-File -LiteralPath `$Out -Encoding utf8`nexit `$LASTEXITCODE`n", (New-Object System.Text.UTF8Encoding($false)))
            & powershell -NoProfile -ExecutionPolicy Bypass -File $runner -TestAll (Join-Path $dir 'tools\Test-All.ps1') -Out $out | Out-Null
            $code = $LASTEXITCODE
            return @{ Code = $code; Lines = @([System.IO.File]::ReadAllLines($out, [System.Text.Encoding]::UTF8)) }
        }
        finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'with no skipped test: the summary line is there, no warning line, exit code 0' {
        $r = Invoke-TinyTestAll "Describe 'Tiny' { It 'ok' { 1 | Should Be 1 } }"
        $r.Code | Should Be 0
        @($r.Lines | Where-Object { $_ -ceq '통과 1 / 실패 0 / 건너뜀 0' }).Count | Should Be 1
        @($r.Lines | Where-Object { $_ -like '경고:*' }).Count | Should Be 0
    }

    It 'with skipped tests: exactly one warning line follows the summary, and the exit code stays 0' {
        $r = Invoke-TinyTestAll "Describe 'Tiny' { It 'ok' { 1 | Should Be 1 }; It 'skipped' -Skip { } }"
        $r.Code | Should Be 0
        $i = [array]::IndexOf($r.Lines, '통과 1 / 실패 0 / 건너뜀 1')
        ($i -ge 0) | Should Be $true
        $r.Lines[$i + 1] | Should BeExactly '경고: 건너뜀 1: 통과로 세지 않음'
        @($r.Lines | Where-Object { $_ -like '경고:*' }).Count | Should Be 1
    }

    It 'names the Clip kind end to end when the skipped test is one of the real Clip tests' {
        $r = Invoke-TinyTestAll "Describe 'Clip: Use-TextClipboard' { It 'a' { 1 | Should Be 1 }; It 'b' -Skip { } }"
        $r.Code | Should Be 0
        @($r.Lines | Where-Object { $_ -ceq '경고: 건너뜀 1: 통과로 세지 않음 (Clip 1: 클립보드에 이미지·파일·오디오가 있어 건너뜀)' }).Count | Should Be 1
    }

    It 'a failure still exits 1, with or without skipped tests' {
        $r = Invoke-TinyTestAll "Describe 'Tiny' { It 'bad' { 1 | Should Be 2 }; It 'skipped' -Skip { } }"
        $r.Code | Should Be 1
        @($r.Lines | Where-Object { $_ -ceq '경고: 건너뜀 1: 통과로 세지 않음' }).Count | Should Be 1
    }
}
