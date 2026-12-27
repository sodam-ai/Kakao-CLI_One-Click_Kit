# 사용 동의 게이트와 kakao consent 명령. 카카오톡을 건드리지 않는다: 임시 폴더(KAKAO_KIT_HOME)만 쓴다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Config', 'Log', 'Consent')
. (Join-Path $here '_Load.ps1')

# 명령을 실행해 종료 코드와 화면 글자를 돌려준다.
function Invoke-Consent([string[]]$Argv, [hashtable]$Provider) {
    $all = if ($null -eq $Provider) { @(Invoke-ConsentCommand -Argv $Argv 6>&1) } else { @(Invoke-ConsentCommand -Argv $Argv -Provider $Provider 6>&1) }
    $code = @($all | Where-Object { $_ -is [int] })
    $text = (@($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ }) -join "`n")
    @{ Exit = $code[$code.Count - 1]; Out = $text }
}

# 답을 정해 주고 몇 번 물었는지 센다.
function New-AnswerProvider($Answer) {
    $s = @{ Asked = 0; Answer = $Answer }
    $s.Provider = @{ ReadAnswer = { param($prompt) $s.Asked++; $s.Answer }.GetNewClosure() }
    return $s
}

Describe 'Consent: 어떤 명령이 동의를 요구하는가 (Test-ConsentRequiredFor)' {
    It 'asks for consent before the commands that touch KakaoTalk or conversations, in any letter case' {
        foreach ($argv in @(
                @('open', '--room', '방'), @('OPEN', '--room', '방'), @('send', '--room', '방'), @('Send'),
                @('read', '방'), @('search', '낱말'), @('read', '방', '--json'), @('search', '낱말', '--json'),
                @('rooms', 'add', '방'), @('rooms', 'remove', '방'), @('rooms', 'set', '방', 'aiRead', 'on'), @('ROOMS', 'ADD', '방'))) {
            (Test-ConsentRequiredFor -Argv $argv) | Should Be $true
        }
    }

    It 'does not ask for consent for the commands on the fixed exempt list: version, help, status, consent itself, login, update, uninstall (preview), rooms list, path status, home check (and an empty call)' {
        foreach ($argv in @(@(), @('version'), @('help'), @('status'), @('consent'), @('consent', '--human'), @('login'), @('update'), @('uninstall'), @('uninstall', '--json'), @('rooms', 'list'), @('rooms', 'list', '--json'), @('rooms', 'LIST'), @('path', 'status'), @('path', 'status', '--json'), @('home', 'check'), @('home', 'check', '--json'), @('HOME', 'check'))) {
            (Test-ConsentRequiredFor -Argv $argv) | Should Be $false
        }
    }

    It 'separates a look from a change: uninstall --human and path add|remove need consent (with or without --human, any letter case), while the uninstall preview and path status stay exempt (plan 2-7)' {
        foreach ($argv in @(@('uninstall', '--human'), @('UNINSTALL', '--human'), @('path', 'add'), @('path', 'add', '--human'), @('path', 'remove'), @('path', 'remove', '--human'), @('PATH', 'ADD', '--human'), @('Path', 'Remove', '--human'))) {
            (Test-ConsentRequiredFor -Argv $argv) | Should Be $true
        }
        foreach ($argv in @(@('uninstall'), @('uninstall', '--json'), @('path', 'status'), @('path', 'status', '--json'))) {
            (Test-ConsentRequiredFor -Argv $argv) | Should Be $false
        }
        # 면제 목록에는 조회만 있다: 변경 이름이 한 줄도 들어 있지 않다.
        foreach ($c in $script:ConsentExemptCommands) { $c | Should Not Match '\b(add|remove|set)\b|--human' }
    }

    It 'asks for consent by default: a command, a bare rooms or path, or a subcommand that is not on the exempt list is required (AI decision V, plan 2-7)' {
        foreach ($argv in @(@('nope'), @('rooms'), @('rooms', 'foo'), @('path'), @('path', 'foo'), @('home'), @('home', 'move'), @('menu'), @('newcommand', 'x'))) {
            (Test-ConsentRequiredFor -Argv $argv) | Should Be $true
        }
    }
}

Describe 'Consent: 게이트 (Invoke-ConsentGate)' {
    It 'stops with exit 5 and the consent message before consent, and lets the command through after consent' {
        Use-TempHome {
            $r = @(Invoke-ConsentGate 6>&1)
            ($r | Where-Object { $_ -is [int] })[0] | Should Be 5
            (@($r | Where-Object { $_ -isnot [int] }) -join "`n") | Should Match '동의'
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $false
            Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @() })
            @(Invoke-ConsentGate 6>&1).Count | Should Be 0
        }
    }

    It 'a damaged or hand-edited config never lets a command through (fail closed)' {
        Use-TempHome {
            $p = Get-KitPaths
            New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
            foreach ($bad in 'not json', '"x"', '[]', '{"version":1,"consentAcceptedAt":false,"rooms":[]}', '{"version":1,"consentAcceptedAt":"yes","rooms":[]}') {
                [System.IO.File]::WriteAllText($p.ConfigFile, $bad, (New-Object System.Text.UTF8Encoding($false)))
                $r = @(Invoke-ConsentGate 6>&1)
                $code = @($r | Where-Object { $_ -is [int] })
                $code.Count | Should Be 1
                ($code[0] -ge 1) | Should Be $true
            }
        }
    }
}

Describe 'Consent: kakao consent (동의 확인과 받기)' {
    Mock Test-InputRedirected { $false }

    It 'without options it only shows the state: nothing is asked and nothing is written' {
        Use-TempHome {
            $a = New-AnswerProvider '동의합니다'
            $r = Invoke-Consent @() $a.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '아직 동의하지 않았습니다'
            $a.Asked | Should Be 0
            Test-KitConsent | Should Be $false
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $false
        }
    }

    It 'any other option or word is a usage error (exit 1) and nothing is written' {
        Use-TempHome {
            foreach ($argv in @(@('--nope'), @('yes'), @('--human', '--human'), @('--human', 'x'))) {
                $a = New-AnswerProvider '동의합니다'
                $r = Invoke-Consent $argv $a.Provider
                $r.Exit | Should Be 1
                $r.Out | Should Match '사용법'
                $a.Asked | Should Be 0
                Test-KitConsent | Should Be $false
            }
        }
    }

    It 'records consent only for the exact answer, after showing the notice' {
        Use-TempHome {
            $a = New-AnswerProvider '동의합니다'
            $r = Invoke-Consent @('--human') $a.Provider
            $r.Exit | Should Be 0
            $a.Asked | Should Be 1
            $r.Out | Should Match '비공식'
            $r.Out | Should Match '동의를 기록했습니다'
            Test-KitConsent | Should Be $true
            $r2 = Invoke-Consent @() $a.Provider
            $r2.Exit | Should Be 0
            $r2.Out | Should Match '동의했습니다'
        }
    }

    It 'any other answer is not consent: exit 1, nothing recorded' {
        Use-TempHome {
            foreach ($answer in @($null, '', '  ', '동의', 'y', 'yes', '네', '동의합니다.', '동의합니다 동의합니다')) {
                $a = New-AnswerProvider $answer
                $r = Invoke-Consent @('--human') $a.Provider
                $r.Exit | Should Be 1
                $r.Out | Should Match '동의하지 않아'
                Test-KitConsent | Should Be $false
            }
        }
    }

    It 'consent declined text carries its own next command, never the PATH commands or a whole-state claim; the prompt shows input help, the reason and the Terminate note' {
        Use-TempHome {
            . (Join-Path $kitLibDir 'ErrorCodes.ps1')
            $m = Get-Msg -Key 'consent.declined'
            $m | Should Not Match '아무것도 바뀌지 않'
            $m | Should Not Match '아무것도 기록하지 않'
            $a = New-AnswerProvider ''
            $r = Invoke-Consent @('--human') $a.Provider
            $r.Exit | Should Be 1
            $r.Out | Should Match ([regex]::Escape('kakao consent --human'))
            $r.Out | Should Not Match 'path add'
            $r.Out | Should Not Match 'path remove'
            $r.Out | Should Not Match '1_처음한번_등록.bat'
            $r.Out | Should Not Match '3_등록취소.bat'
            $r.Out | Should Match '한/영 키'
            $r.Out | Should Match '붙여넣기'
            $r.Out | Should Match '개인 정보 흐름'
            $r.Out | Should Match 'Terminate batch job'
            Test-KitConsent | Should Be $false
        }
    }

    It 'only the exact consent word changes the consent state: other tasks words (등록, 해제) and variants leave it unchanged' {
        Use-TempHome {
            foreach ($answer in @('등록', '해제', '제거', '변경', '동의합니', '동의 합니다', '동의합니다!', "동의합니다`n동의합니다")) {
                $a = New-AnswerProvider $answer
                (Invoke-Consent @('--human') $a.Provider).Exit | Should Be 1
                Test-KitConsent | Should Be $false
            }
            $a = New-AnswerProvider '동의합니다'
            (Invoke-Consent @('--human') $a.Provider).Exit | Should Be 0
            Test-KitConsent | Should Be $true
        }
    }

    It 'an answer with an invisible character is not consent, while surrounding spaces are still allowed' {
        Use-TempHome {
            foreach ($answer in (Get-HiddenCharAnswers '동의합니다')) {
                $a = New-AnswerProvider $answer
                (Invoke-Consent @('--human') $a.Provider).Exit | Should Be 1
                Test-KitConsent | Should Be $false
            }
            $a = New-AnswerProvider '  동의합니다 '
            (Invoke-Consent @('--human') $a.Provider).Exit | Should Be 0
            Test-KitConsent | Should Be $true
        }
    }

    It 'when consent already exists it does not ask again and changes nothing' {
        Use-TempHome {
            Save-KitConfig -Config ([pscustomobject]@{ version = 1; consentAcceptedAt = '2026-11-20T09:00:00'; lastRoom = $null; rooms = @() })
            $a = New-AnswerProvider '동의합니다'
            $r = Invoke-Consent @('--human') $a.Provider
            $r.Exit | Should Be 0
            $r.Out | Should Match '이미 동의'
            $a.Asked | Should Be 0
            (Get-KitConfig).consentAcceptedAt | Should Be '2026-11-20T09:00:00'
        }
    }

    It '설정이 손상된 상태의 consent --human도 경로 대신 비공개만 표시하고 묻지 않는다' {
        Use-TempHome {
            $p = Get-KitPaths
            New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
            [IO.File]::WriteAllText($p.ConfigFile, '{', (New-Object System.Text.UTF8Encoding($false)))
            $a = New-AnswerProvider '동의합니다'
            $r = Invoke-Consent @('--human') $a.Provider
            $r.Exit | Should Be 3
            $r.Out | Should BeExactly (Get-Msg -Key 'error.configCorrupt' -FormatArgs @('비공개'))
            ($r.Out -match 'config\.json|[A-Za-z]:\\') | Should Be $false
            $a.Asked | Should Be 0
            [IO.File]::ReadAllText($p.ConfigFile) | Should Be '{'
        }
    }
}

Describe 'Consent: 사람만 동의할 수 있다 (입력이 막힌 곳에서는 거부)' {
    Mock Test-InputRedirected { $true }

    It 'kakao consent --human is refused when the keyboard is not attached: exit 7, no question, nothing recorded' {
        Use-TempHome {
            $a = New-AnswerProvider '동의합니다'
            $r = Invoke-Consent @('--human') $a.Provider
            $r.Exit | Should Be 7
            $r.Out | Should Match '키보드'
            $a.Asked | Should Be 0
            Test-KitConsent | Should Be $false
        }
    }
}

Describe 'Consent: 소스 안전 점검' {
    It 'the only place that records consent is behind the human path, and the notice never names a room or personal data' {
        $src = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'Consent.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $src | Should Match 'Assert-HumanPath -Human'
        ([regex]::Matches($src, 'Set-KitConsent')).Count | Should Be 1
        $src | Should Not Match '(?i)SendInput|Remove-Item|Send-KeyCombo|Invoke-RelClick'
    }
}

Describe 'Consent: 라우터와 kakao.cmd (새 프로세스)' {
    function Invoke-RealConsentCli([string]$CliArgs) {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.Arguments = '/c ""' + (Join-Path $kitRoot 'kakao.cmd') + '" ' + $CliArgs + '"'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.RedirectStandardInput = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.CreateNoWindow = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc.StandardInput.Close()
        $out = $proc.StandardOutput.ReadToEnd()
        $stderr = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        @{ ExitCode = $proc.ExitCode; Out = $out; Err = $stderr }
    }

    It '설정 손상과 옵션 오타가 겹쳐도 동의 확인에서 경로 없이 종료 3을 돌려준다' {
        Use-TempHome {
            $paths = Get-KitPaths
            New-Item -ItemType Directory -Path $paths.DataDir | Out-Null
            [IO.File]::WriteAllText($paths.ConfigFile, '{')
            $notice = Get-Msg -Key 'error.configCorrupt' -FormatArgs @('비공개')
            # 실패할 때에도 실제 설정 경로 대신 합성 시험 인자만 표시한다.
            # 옵션이 틀린 호출은 동의 확인보다 먼저 사용법 오류(1)로 멈춘다(설정을 읽지 않으므로 손상된 설정과 겹쳐도 같다).
            $failed = foreach ($c in 'send --room x --STDIN', 'Send --room x --StDin', 'read x --JSON',
                    'search x --Json', 'open --ROOM x', 'export x --HUMAN', 'rooms add x --TYPE open',
                    'rooms remove x --HUMAN', 'rooms set x aiRead on --HuMaN') {
                $r = Invoke-RealConsentCli $c
                if ($r.ExitCode -ne 1 -or $r.Err -or $r.Out -match 'config\.json|[A-Za-z]:\\') { $c }
            }
            ($failed -join ', ') | Should BeNullOrEmpty
            Test-Path -LiteralPath $paths.LogsDir | Should Be $false
            # 바르게 쓴 호출은 동의 확인에서 설정 손상을 만나 경로 없이 종료 3 이다.
            $failed = foreach ($c in 'send --room x --stdin', 'read x', 'search x', 'open --room x', 'export x', 'rooms add x --type open --human') {
                $r = Invoke-RealConsentCli $c
                if ($r.ExitCode -ne 3 -or $r.Err -or (($r.Out.Trim() -split '\r?\n')[0].Trim()) -cne $notice) { $c }
            }
            ($failed -join ', ') | Should BeNullOrEmpty
            [IO.File]::ReadAllText($paths.ConfigFile) | Should Be '{'
            $log = [IO.File]::ReadAllText((Join-Path $paths.LogsDir 'kakao.log'))
            $log | Should Match 'consent .+stopped exit=3'
            ($log -match 'config\.json|[A-Za-z]:\\') | Should Be $false
        }
    }

    It '설정이 손상돼도 바르게 쓴 status·rooms list·consent는 경로 대신 비공개만 표시한다' {
        $notice = Get-Msg -Key 'error.configCorrupt' -FormatArgs @('비공개')
        foreach ($shape in 'broken', 'array', 'dir') {
            Use-TempHome {
                $paths = Get-KitPaths
                New-Item -ItemType Directory -Path $paths.DataDir -Force | Out-Null
                if ($shape -eq 'dir') { New-Item -ItemType Directory -Path $paths.ConfigFile -Force | Out-Null }
                else {
                    $raw = if ($shape -eq 'broken') { '{' } else { '[1]' }
                    [IO.File]::WriteAllText($paths.ConfigFile, $raw, (New-Object System.Text.UTF8Encoding($false)))
                }

                foreach ($c in 'consent', 'CONSENT') {
                    $r = Invoke-RealConsentCli $c
                    $r.ExitCode | Should Be 3
                    $r.Err | Should BeNullOrEmpty
                    (($r.Out.Trim() -split '\r?\n')[0].Trim()) | Should BeExactly $notice
                    ($r.Out -match 'config\.json|[A-Za-z]:\\') | Should Be $false
                }
                Test-Path -LiteralPath $paths.LogsDir | Should Be $false

                $rList = Invoke-RealConsentCli 'rooms list'
                $rList.ExitCode | Should Be 3
                $rList.Err | Should BeNullOrEmpty
                (($rList.Out.Trim() -split '\r?\n')[0].Trim()) | Should BeExactly $notice
                ($rList.Out -match 'config\.json|[A-Za-z]:\\') | Should Be $false

                $rStatus = Invoke-RealConsentCli 'status'
                $rStatus.ExitCode | Should Be 3
                $rStatus.Err | Should BeNullOrEmpty
                $lines = @($rStatus.Out -split '\r?\n' | Where-Object { $_.Trim().Length -gt 0 })
                ($lines | ForEach-Object { $_.Trim() }) -contains $notice | Should Be $true
                ($rStatus.Out -match '키트 버전:') | Should Be $true
                ($rStatus.Out -match 'config\.json|[A-Za-z]:\\') | Should Be $false

                $rListJson = Invoke-RealConsentCli 'rooms list --json'
                $rListJson.ExitCode | Should Be 3
                $rListJson.Err | Should BeNullOrEmpty
                $listObj = $rListJson.Out.Trim() | ConvertFrom-Json
                $listObj.ok | Should Be $false
                $listObj.exitCode | Should Be 3
                $listObj.error | Should BeExactly $notice
                ($rListJson.Out -match 'config\.json|[A-Za-z]:\\') | Should Be $false

                $rStatusJson = Invoke-RealConsentCli 'status --json'
                $rStatusJson.ExitCode | Should Be 3
                $rStatusJson.Err | Should BeNullOrEmpty
                $statusObj = $rStatusJson.Out.Trim() | ConvertFrom-Json
                $statusObj.ok | Should Be $false
                $statusObj.exitCode | Should Be 3
                ($rStatusJson.Out -match 'config\.json|[A-Za-z]:\\') | Should Be $false

                if ($shape -eq 'dir') { Test-Path -LiteralPath $paths.ConfigFile -PathType Container | Should Be $true }
                else { [IO.File]::ReadAllText($paths.ConfigFile) | Should Be $raw }

                $log = [IO.File]::ReadAllText((Join-Path $paths.LogsDir 'kakao.log'))
                $log | Should Match 'rooms .+stopped exit=3'
                $log | Should Match 'status .+stopped exit=3'
                ($log -match 'config\.json|[A-Za-z]:\\') | Should Be $false
            }
        }
    }

    It '정상 동의 뒤에도 대소문자를 잘못 쓴 표준입력과 JSON 옵션은 사용법 오류다' {
        Use-TempHome {
            Set-TestConsent
            foreach ($c in 'send --room x --STDIN', 'send --room x --StDin', 'read x --JSON', 'search x --Json') {
                $r = Invoke-RealConsentCli $c
                $r.ExitCode | Should Be 1
                $r.Err | Should BeNullOrEmpty
                $r.Out | Should Match '사용법: kakao'
            }
        }
    }

    It '동의 전에는 대소문자와 관계없이 메뉴를 열지 않는다' {
        Use-TempHome {
            $r = Invoke-RealConsentCli 'MeNu'
            $r.ExitCode | Should Be 5
            $r.Out | Should Match '사용 동의가 필요합니다'
            $r.Out | Should Not Match '더 보기'
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $false
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It '메뉴 동의 확인 중 설정이 깨져도 경로를 내보내거나 기록을 만들지 않는다' {
        Use-TempHome {
            $paths = Get-KitPaths
            New-Item -ItemType Directory -Path $paths.DataDir | Out-Null
            [IO.File]::WriteAllText($paths.ConfigFile, '{')
            $r = Invoke-RealConsentCli 'MENU'
            $r.ExitCode | Should Be 3
            $r.Err | Should BeNullOrEmpty
            (@($r.Out.Trim() -split "`r?`n") -join '|') | Should BeExactly '예상하지 못한 오류로 멈췄습니다.|다음: kakao status'
            [IO.File]::ReadAllText($paths.ConfigFile) | Should Be '{'
            Test-Path -LiteralPath $paths.LogsDir | Should Be $false
        }
    }

    It '동의가 없는 메뉴는 1MB를 넘는 로그와 보관본 세 개를 그대로 둔다' {
        Use-TempHome {
            $dir = New-Item -ItemType Directory -Path (Get-KitPaths).LogsDir -Force
            $log = Join-Path $dir.FullName 'kakao.log'
            [IO.File]::WriteAllBytes($log, (New-Object byte[] 1048577))
            foreach ($n in 1, 2, 3) { [IO.File]::WriteAllText("$log.$n", "sample-$n") }
            $files = @($log, "$log.1", "$log.2", "$log.3")
            $before = (Get-FileHash -LiteralPath $files).Hash
            $r = Invoke-RealConsentCli 'menu'
            $r.ExitCode | Should Be 5
            $r.Out | Should Match '사용 동의가 필요합니다'
            ((Get-FileHash -LiteralPath $files).Hash -join ',') | Should Be ($before -join ',')
        }
    }

    It '방 추가 확인을 입력하는 동안 동의가 사라지면 저장 직전에 다시 차단한다' {
        Use-TempHome {
            . (Join-Path $kitLibDir 'InfoCommands.ps1')
            . (Join-Path $kitLibDir 'Menu.ps1')
            function Test-InputRedirected { return $false }
            function Test-MenuOutputRedirected { return $false }
            Set-TestConsent
            $answers = New-Object System.Collections.Queue
            foreach ($item in '가상','open','변경') { $answers.Enqueue($item) }
            function Read-Host {
                if ($answers.Count -eq 1) {
                    $cfg = Get-KitConfig
                    $cfg.consentAcceptedAt = $null
                    Save-KitConfig $cfg
                }
                $answers.Dequeue()
            }
            $out = @(Invoke-MenuAction 'rooms.2' 6>&1)
            $out[-1] | Should Be 5
            ($out -join '') | Should Match '먼저 사용 동의가 필요합니다'
            @(Get-ConfigRooms (Get-KitConfig)).Count | Should Be 0
            Test-Path (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It '동의 후에도 menu는 추가 인자나 키보드 없는 실행을 거절하고 설정을 보존한다' {
        Use-TempHome {
            Set-TestConsent
            $file = (Get-KitPaths).ConfigFile
            $before = (Get-FileHash -LiteralPath $file).Hash
            foreach ($arg in '--human','--json','1') {
                $r = Invoke-RealConsentCli ('menu ' + $arg)
                $r.ExitCode | Should Be 1
                $r.Out | Should Match '사용법: kakao menu'
            }
            $r = Invoke-RealConsentCli 'menu'
            $r.ExitCode | Should Be 7
            $r.Out | Should Match '키보드'
            $r.Out | Should Not Match '선택한 항목'
            (Get-FileHash -LiteralPath $file).Hash | Should Be $before
        }
    }

    It 'before consent: open, export, send, read, search and rooms add stop with exit 5 and the consent message; version, help, status, rooms list and consent still work' {
        Use-TempHome {
            foreach ($c in 'open --room x', 'export x','send --room x --stdin --dry-run', 'read x', 'search x', 'rooms add x --type open --human') {
                $r = Invoke-RealConsentCli $c
                $r.ExitCode | Should Be 5
                $r.Out | Should Match '사용 동의가 필요합니다'
            }
            foreach ($c in 'version', 'help', 'status', 'rooms list', 'consent') {
                (Invoke-RealConsentCli $c).ExitCode | Should Be 0
            }
            (Invoke-RealConsentCli 'consent').Out | Should Match '아직 동의하지 않았습니다'
            (Invoke-RealConsentCli 'consent --human').ExitCode | Should Be 7
            Test-Path -LiteralPath (Get-KitPaths).ConfigFile | Should Be $false
        }
    }

    It 'after consent the gate lets the command through: send reaches its own guards (exit 6 for a room not on the list, 4 on an untested version) and read reaches its own usage check (exit 1)' {
        Use-TempHome {
            Set-TestConsent
            # kakao.cmd 로는 --text 가 거절되므로(D-07) 글은 --file 로 넘긴다. 이 시험이 보려는 것은 동의 검사 뒤에 보내기가 자기 잠금까지 가는지다.
            $file = Join-Path ([System.IO.Path]::GetTempPath()) ('kk-consent-' + [guid]::NewGuid().ToString('N') + '.txt')
            [System.IO.File]::WriteAllText($file, 'hello', (New-Object System.Text.UTF8Encoding($false)))
            try {
                $r = Invoke-RealConsentCli ('send --room 없는방 --file "' + $file + '" --dry-run')
                (@(4, 6) -contains $r.ExitCode) | Should Be $true
                $r.Out | Should Not Match '아직 열리지 않았습니다'
                $r.Out | Should Not Match '사용 동의가 필요합니다'
            }
            finally { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
            $u = Invoke-RealConsentCli 'read'
            $u.ExitCode | Should Be 1
            $u.Out | Should Match '사용법'
        }
    }
}

# 동의 안내 4번이 실제 허용 키와 어긋나 있던 것(2026-12-12 T3: 안내는 5개, 코드는 6개)을 막는다. 허용 표(Guard.ps1)를 읽어 비교하므로 키가 늘거나 줄면 이 시험이 잡는다.
Describe 'Consent: 안내 4번은 문지기가 허용하는 키를 빠짐없이 적는다' {
    It 'names every key of the allowed table in Guard.ps1 and says that Esc is only for closing the search in the main window' {
        $guard = [System.IO.File]::ReadAllText((Join-Path $kitLibDir 'Guard.ps1'), (New-Object System.Text.UTF8Encoding($false)))
        $block = [regex]::Match($guard, '(?s)\$script:AllowedKeyCodes\s*=\s*@\{(.*?)\r?\n\}').Groups[1].Value
        $keys = @([regex]::Matches($block, "(?m)^\s*'([^']+)'\s*=") | ForEach-Object { $_.Groups[1].Value })
        $keys.Count | Should Be 6
        $notice = Get-Msg -Key 'consent.notice4'
        foreach ($k in $keys) { $notice.Contains($k) | Should Be $true }
        $notice | Should Match '메인 창'
    }
}

Describe 'Consent: consent status --json (조회만)' {
    function Invoke-ConsentJson([string[]]$Argv) {
        . (Join-Path $kitRoot 'src\kakao.ps1')
        $old = [Console]::Out
        $out = New-Object IO.StringWriter
        try { [Console]::SetOut($out); $all = @(Invoke-KakaoCommand -Argv $Argv 6>&1) }
        finally { [Console]::SetOut($old) }
        @{ Exit = $all[-1]; Extra = $all.Count - 1; Out = $out.ToString().Trim(); Json = ($out.ToString() | ConvertFrom-Json) }
    }

    It 'says whether the user agreed and when (ISO-8601), with no room name, no log and no new file' {
        Use-TempHome {
            foreach ($argv in @(@('consent', '--json'), @('consent', 'status', '--json'))) {
                $r = Invoke-ConsentJson $argv
                $r.Exit | Should Be 0
                $r.Extra | Should Be 0
                ($r.Json.data.PSObject.Properties.Name -join ',') | Should BeExactly 'accepted,acceptedAt'
                $r.Json.data.accepted | Should Be $false
                ($null -eq $r.Json.data.acceptedAt) | Should Be $true
                Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
            }
            Set-TestConsent
            $config = [IO.File]::ReadAllText((Get-KitPaths).ConfigFile)
            $r = Invoke-ConsentJson @('consent', 'status', '--json')
            $r.Json.data.accepted | Should Be $true
            $r.Out | Should Match '"acceptedAt":"2026-11-20T09:00:00"'
            [IO.File]::ReadAllText((Get-KitPaths).ConfigFile) | Should BeExactly $config
            Test-Path -LiteralPath (Get-KitPaths).LogsDir | Should Be $false
        }
    }

    It 'refuses a wrong word (exit 1) and the human change (exit 7) as one JSON line, and changes nothing' {
        Use-TempHome {
            foreach ($row in @(@('consent', 'status', '--human', '--json'), @('consent', 'x', '--json'), @('consent', '--json', 'status'))) {
                $r = Invoke-ConsentJson $row
                $r.Exit | Should Be 1
                $r.Json.code | Should BeExactly 'usage.invalid'
            }
            $r = Invoke-ConsentJson @('consent', '--human', '--json')
            $r.Exit | Should Be 7
            $r.Json.code | Should BeExactly 'human.required'
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }
}

Describe 'Consent: 지정한 데이터 폴더가 없거나 파일이면 동의 전에 알린다 (MOVE-1227)' {
    Mock Test-InputRedirected { $false }

    It 'the gate adds the folder notice after the consent message when the folder is missing, in plain and menu mode, and creates nothing' {
        Use-TempHome {
            foreach ($menu in $false, $true) {
                $all = @(Invoke-ConsentGate -ForMenu:$menu 6>&1)
                @($all | Where-Object { $_ -is [int] })[0] | Should Be 5
                $lines = @($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
                $lines[0] | Should BeExactly (Get-Msg -Key 'error.consentRequired')
                $lines[-1] | Should BeExactly (Get-Msg -Key 'home.folderMissing')
            }
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'the gate says it is a file when KAKAO_KIT_HOME points at a file, and leaves the file as it was' {
        Use-TempHome {
            [IO.File]::WriteAllText($env:KAKAO_KIT_HOME, 'x')
            $all = @(Invoke-ConsentGate 6>&1)
            @($all | Where-Object { $_ -is [int] })[0] | Should Be 5
            @($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })[-1] | Should BeExactly (Get-Msg -Key 'home.folderFile')
            [IO.File]::ReadAllText($env:KAKAO_KIT_HOME) | Should BeExactly 'x'
        }
    }

    It 'the gate stays as before when the named folder exists, and there is no notice when no folder was named' {
        Use-TempHome {
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME | Out-Null
            $all = @(Invoke-ConsentGate 6>&1)
            (@($all | Where-Object { $_ -isnot [int] }) -join "`n") | Should BeExactly (Get-Msg -Key 'error.consentRequired')
        }
        Get-KitHomeState -Path '' | Should BeExactly 'unset'
        (Get-KitHomeNotice -State 'unset') | Should BeNullOrEmpty
        (Get-KitHomeNotice -State 'unknown') | Should BeNullOrEmpty
    }

    It 'the gate tells an absent drive apart from an absent folder and does not offer to create one' {
        Use-TempHome {
            $absent = @('Q', 'R', 'S', 'U', 'V', 'W', 'Y', 'Z' | Where-Object { -not (Test-Path -LiteralPath ($_ + ':\')) })[0]
            $env:KAKAO_KIT_HOME = $absent + ':\kit'
            Get-KitHomeState | Should BeExactly 'nodrive'
            $all = @(Invoke-ConsentGate 6>&1)
            @($all | Where-Object { $_ -is [int] })[0] | Should Be 5
            $lines = @($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
            $lines[-1] | Should BeExactly (Get-Msg -Key 'home.driveMissing')
            ($lines -join "`n") | Should Not Match '처음이라면'
            # consent --human 이 묻기 전에 보여 주는 안내도 같다(두 위치 모두 시험이 정한 곳이다).
            . (Join-Path $kitLibDir 'HomeCheck.ps1')
            $source = @{ CurrentDir = $env:KAKAO_KIT_HOME; DefaultDir = ($absent + ':\default'); Custom = $true }
            Get-ConsentHomeNotice -HomeSource $source | Should BeExactly (Get-Msg -Key 'home.driveMissing')
        }
    }

    It 'the gate gives no folder notice for a folder under a linked parent, because it does not look beyond the link' {
        Use-TempHome {
            $root = Split-Path -Parent $env:KAKAO_KIT_HOME
            $target = Join-Path $root 'target'
            $link = Join-Path $root 'link'
            New-Item -ItemType Directory -Path $target | Out-Null
            New-Item -ItemType Junction -Path $link -Value $target | Out-Null
            try {
                $env:KAKAO_KIT_HOME = Join-Path $link 'kit'
                Get-KitHomeState | Should BeExactly 'unknown'
                $all = @(Invoke-ConsentGate 6>&1)
                (@($all | Where-Object { $_ -isnot [int] }) -join "`n") | Should BeExactly (Get-Msg -Key 'error.consentRequired')
            }
            finally { [System.IO.Directory]::Delete($link) }
        }
    }

    It 'consent --human shows the storage notice before the notice text, then asks the same question and records nothing on any other answer' {
        Use-TempHome {
            . (Join-Path $kitLibDir 'HomeCheck.ps1')
            $root = Split-Path -Parent $env:KAKAO_KIT_HOME
            # 실제 기본 데이터 폴더는 묻지 않는다: 두 위치 모두 시험 임시 폴더다.
            $source = @{ CurrentDir = $env:KAKAO_KIT_HOME; DefaultDir = (Join-Path $root 'default'); Custom = $true }
            $a = New-AnswerProvider ''
            $all = @(Invoke-ConsentCommand -Argv @('--human') -Provider $a.Provider -HomeSource $source 6>&1)
            @($all | Where-Object { $_ -is [int] })[0] | Should Be 1
            $lines = @($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })
            $lines[0] | Should BeExactly (Get-Msg -Key 'home.folderMissing')
            $lines[1] | Should BeExactly (Get-Msg -Key 'consent.notice1')
            $a.Asked | Should Be 1
            Test-KitConsent | Should Be $false
            Test-Path -LiteralPath $env:KAKAO_KIT_HOME | Should Be $false
        }
    }

    It 'consent --human says first that exports will not work from this location when there is no data yet, and consent still works the same way' {
        Use-TempHome {
            . (Join-Path $kitLibDir 'HomeCheck.ps1')
            $root = Split-Path -Parent $env:KAKAO_KIT_HOME
            $hangul = Join-Path $root '한글자리'
            $source = @{ CurrentDir = $hangul; DefaultDir = $hangul; Custom = $false }
            $a = New-AnswerProvider '동의합니다'
            $all = @(Invoke-ConsentCommand -Argv @('--human') -Provider $a.Provider -HomeSource $source 6>&1)
            @($all | Where-Object { $_ -is [int] })[0] | Should Be 0
            @($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })[0] | Should BeExactly (Get-Msg -Key 'home.advice.set')
            $a.Asked | Should Be 1
            Test-KitConsent | Should Be $true
        }
    }

    It 'consent --human adds no line in the normal case' {
        Use-TempHome {
            . (Join-Path $kitLibDir 'HomeCheck.ps1')
            $root = Split-Path -Parent $env:KAKAO_KIT_HOME
            New-Item -ItemType Directory -Path $env:KAKAO_KIT_HOME | Out-Null
            $source = @{ CurrentDir = $env:KAKAO_KIT_HOME; DefaultDir = (Join-Path $root 'default'); Custom = $true }
            $a = New-AnswerProvider ''
            $all = @(Invoke-ConsentCommand -Argv @('--human') -Provider $a.Provider -HomeSource $source 6>&1)
            @($all | Where-Object { $_ -isnot [int] } | ForEach-Object { [string]$_ })[0] | Should BeExactly (Get-Msg -Key 'consent.notice1')
        }
    }
}

Describe 'Consent 게이트: 메뉴 모드와 비동의 예외 재전달 (K-088)' {
    It 'Invoke-ConsentGate in menu mode returns exit 5 on error.consentRequired and rethrows other KakaoKitException' {
        Use-TempHome {
            $code = Invoke-ConsentGate -ForMenu
            $code | Should Be 5

            $cfgPath = (Get-KitPaths).ConfigFile
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $cfgPath) | Out-Null
            [System.IO.File]::WriteAllText($cfgPath, '{bad json', [System.Text.UTF8Encoding]::new($false))
            $caught = $null
            try { [void](Invoke-ConsentGate -ForMenu) } catch [KakaoKitException] { $caught = $_.Exception }
            $caught | Should Not BeNullOrEmpty
            $caught.ExitCode | Should Be 3
            [string]$caught.Data['kitReason'] | Should BeExactly 'error.configCorrupt'
        }
    }

    It 'Invoke-ConsentGate handles unexpected non-KakaoKitException with exit 3 in plain mode and rethrows in menu or json mode' {
        Use-TempHome {
            $orig = Get-Item Function:\Assert-KitReady
            try {
                Set-Item Function:\Assert-KitReady -Value { throw (New-Object System.InvalidOperationException 'boom') }
                (Invoke-ConsentGate) | Should Be 3

                $menuThrew = $false
                try { [void](Invoke-ConsentGate -ForMenu) } catch [System.InvalidOperationException] { $menuThrew = $true }
                $menuThrew | Should Be $true

                $jsonThrew = $false
                try { [void](Invoke-ConsentGate -Json) } catch [System.InvalidOperationException] { $jsonThrew = $true }
                $jsonThrew | Should Be $true
            }
            finally {
                Set-Item Function:\Assert-KitReady -Value $orig.ScriptBlock
            }
        }
    }
}
