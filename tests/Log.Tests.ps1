$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Log')
. (Join-Path $here '_Load.ps1')

# Task 8/10 에서 진짜가 생기기 전까지, 보고서가 카카오톡 버전을 묻는 함수를 이 시험 안에서만 흉내 낸다.
function Get-KakaoInstallInfo { [pscustomobject]@{ Version = '26.9.0.5337' } }

Describe 'Log: 본문은 기록하지 않는다' {
    It 'Write-KitLog has no parameter that could carry a message body' {
        $names = @((Get-Command Write-KitLog).Parameters.Keys)
        ($names -match '^(Text|Body|Message|Content)') | Should BeNullOrEmpty
    }

    It 'cuts long fields so a pasted body cannot be logged in full' {
        Use-TempHome {
            Write-KitLog -Level info -Command 'send' -Room 'r' -Result ('A' * 1000)
            $line = [System.IO.File]::ReadAllText((Join-Path (Get-KitPaths).LogsDir 'kakao.log'))
            $line.Length | Should BeLessThan 400
            $line | Should Not Match ('A' * 300)
        }
    }

    It 'keeps a stop line of up to 240 characters whole (the popup trace fields at its end were cut at 120) and still cuts the result field at 240' {
        Use-TempHome {
            $tail = 'popupMs=30000 raised=0 end=timeout'
            Write-KitLog -Level warn -Command 'send' -Room 'r' -Result (('x' * 150) + ' ' + $tail)
            Write-KitLog -Level warn -Command 'send' -Room 'r' -Result ('B' * 1000)
            $lines = @([System.IO.File]::ReadAllLines((Join-Path (Get-KitPaths).LogsDir 'kakao.log')))
            $lines[0].EndsWith($tail) | Should Be $true
            ($lines[1] -split ' \| ')[4].Length | Should Be 240
        }
    }
}

Describe 'Log: 한 줄 형식' {
    It 'writes "time | level | command | room | result"' {
        Use-TempHome {
            Write-KitLog -Level info -Command 'send' -Room '비밀방' -Result 'ok'
            $lines = @([System.IO.File]::ReadAllLines((Join-Path (Get-KitPaths).LogsDir 'kakao.log')))
            $lines.Count | Should Be 1
            $lines[0] | Should Match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} \| info \| send \| 비밀방 \| ok$'
        }
    }

    It 'keeps one line and five fields even if fields contain newlines or pipes' {
        Use-TempHome {
            Write-KitLog -Level warn -Command 'a|b' -Room "x`ny" -Result "r1`r`nr2"
            $lines = @([System.IO.File]::ReadAllLines((Join-Path (Get-KitPaths).LogsDir 'kakao.log')))
            $lines.Count | Should Be 1
            @($lines[0] -split ' \| ').Count | Should Be 5
        }
    }

    It 'rejects an unknown level' {
        Use-TempHome {
            { Write-KitLog -Level debug -Command 'x' -Room 'r' -Result 'ok' } | Should Throw 'Unknown log level'
        }
    }

    It 'the log file is UTF-8 without BOM' {
        Use-TempHome {
            Write-KitLog -Level info -Command 'send' -Room '비밀방' -Result 'ok'
            $b = [System.IO.File]::ReadAllBytes((Join-Path (Get-KitPaths).LogsDir 'kakao.log'))
            ('{0:X2}{1:X2}' -f $b[0], $b[1]) | Should Not Be 'EFBB'
        }
    }
}

Describe 'Log: 회전' {
    It 'does not rotate a small log' {
        Use-TempHome {
            1..3 | ForEach-Object { Write-KitLog -Level info -Command 'send' -Room 'r' -Result 'ok' }
            $main = Join-Path (Get-KitPaths).LogsDir 'kakao.log'
            @([System.IO.File]::ReadAllLines($main)).Count | Should Be 3
            Test-Path ($main + '.1') | Should Be $false
        }
    }

    It 'rotates past 1 MB into .1 .. .3 and drops older ones' {
        Use-TempHome {
            $logs = (Get-KitPaths).LogsDir
            New-Item -ItemType Directory -Path $logs -Force | Out-Null
            $main = Join-Path $logs 'kakao.log'
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            for ($i = 1; $i -le 5; $i++) {
                [System.IO.File]::WriteAllText($main, ('x' * 1048577), $utf8)
                Write-KitLog -Level info -Command 'test' -Room 'r' -Result ('run' + $i)
            }
            Test-Path ($main + '.1') | Should Be $true
            Test-Path ($main + '.2') | Should Be $true
            Test-Path ($main + '.3') | Should Be $true
            Test-Path ($main + '.4') | Should Be $false
            @([System.IO.File]::ReadAllLines($main)).Count | Should Be 1
            [System.IO.File]::ReadAllText($main) | Should Match 'run5'
        }
    }
}

Describe 'Log: 오류 보고서' {
    It 'has the kit/Kakao/OS versions and only the last 50 log lines' {
        Use-TempHome {
            1..60 | ForEach-Object { Write-KitLog -Level info -Command 'send' -Room 'r' -Result ('entry-{0:000}' -f $_) }
            $body = 'ZZZ-BODY'
            $rep = New-KitErrorReport
            $rep | Should Match '26\.9\.0\.5337'
            $rep | Should Match (Get-KitVersionPattern)
            $rep | Should Match 'Windows'
            $rep | Should Match 'entry-060'
            $rep | Should Match 'entry-011'
            $rep | Should Not Match 'entry-010'
            $rep | Should Not Match $body
        }
    }

    It 'hides the room name column of every line, keeps "-" and leaves the log file as it was' {
        Use-TempHome {
            Write-KitLog -Level warn -Command 'send' -Room '상대이름XYZ' -Result 'stopped exit=3'
            Write-KitLog -Level info -Command 'export' -Room 'a|비밀모임QRS' -Result 'stored count=9'
            Write-KitLog -Level info -Command 'search' -Result 'count=2'
            $file = Join-Path (Get-KitPaths).LogsDir 'kakao.log'
            $before = [System.IO.File]::ReadAllText($file)
            $rep = New-KitErrorReport
            $rep | Should Not Match '상대이름XYZ'
            $rep | Should Not Match '비밀모임QRS'
            $rep | Should Match '\| warn \| send \| \(방 이름 가림\) \| stopped exit=3'
            $rep | Should Match '\| info \| export \| \(방 이름 가림\) \| stored count=9'
            $rep | Should Match '\| info \| search \| - \| count=2'
            [System.IO.File]::ReadAllText($file) | Should Be $before
        }
    }

    It 'does not copy a line that is not in the five-column shape (it could carry a name)' {
        Use-TempHome {
            Write-KitLog -Level info -Command 'send' -Result 'ok'
            $file = Join-Path (Get-KitPaths).LogsDir 'kakao.log'
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::AppendAllText($file, "모양다른줄XYZ`r`nt | warn | send | 상대이름XYZ`r`nt | warn | send | 상대 | 이름QRS | x`r`n", $utf8)
            $rep = New-KitErrorReport
            $rep | Should Not Match 'XYZ'
            $rep | Should Not Match '이름QRS'
            $rep | Should Match '\| info \| send \| - \| ok'
        }
    }

    It 'works before anything was logged' {
        Use-TempHome {
            $rep = New-KitErrorReport
            $rep | Should Match '카카오톡 키트'
        }
    }
}

Describe 'Log: 경고 모음' {
    It 'collects distinct warnings and can be cleared' {
        Clear-KitWarnings
        Add-KitWarning -Warning '글자 확인(OCR) 없음'
        Add-KitWarning -Warning '글자 확인(OCR) 없음'
        Add-KitWarning -Warning '미검증 버전'
        @(Get-KitWarnings).Count | Should Be 2
        Clear-KitWarnings
        @(Get-KitWarnings).Count | Should Be 0
    }
}

# 멈춘 이유는 정해진 코드로만 기록한다. 자유 글(본문·경로·방 이름)이 들어갈 길이 없어야 한다(2026-12-12 W7).
Describe 'Log: 멈춘 이유 코드 (본문·경로 없음)' {
    It 'gives the fixed code that the stop carries' {
        $e = New-Object System.InvalidOperationException 'SECRET-BODY'
        $e.Data['kitReason'] = 'save-dialog-missing'
        Get-KitStopReason $e | Should Be 'reason=save-dialog-missing'
    }

    It 'falls back to the error type name (never the message) when the stop carries no code' {
        $r = Get-KitStopReason (New-Object System.InvalidOperationException 'SECRET-BODY')
        $r | Should Be 'reason=type-InvalidOperationException'
        $r | Should Not Match 'SECRET-BODY'
    }

    It 'cannot carry free text: characters outside a short safe alphabet are replaced and the length is capped' {
        $e = New-Object System.InvalidOperationException 'x'
        $e.Data['kitReason'] = 'D:\예시폴더\대화 본문|줄바꿈' + "`n" + ('A' * 200)
        $r = Get-KitStopReason $e
        $r | Should Match '^reason=[A-Za-z0-9_.:?-]{1,60}$'
        $r | Should Not Match '[가-힣\\| \r\n]'
    }

    It 'a stop made with New-KitError carries its dictionary key as the code' {
        $e = New-KitError -Key 'error.humanNeedsConsole' -ExitCode 1
        Get-KitStopReason $e | Should Be 'reason=error.humanNeedsConsole'
    }

    It 'an empty or missing exception still gives a one-word answer, never an error' {
        Get-KitStopReason $null | Should Be 'reason=unknown'
    }
}
