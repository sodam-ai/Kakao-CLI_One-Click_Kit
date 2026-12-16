# 호환 시험에는 키트의 진입점과 가짜 앞 창만 사용한다. 도구별 실호출은 별도 확인한다.
$libs = @('ErrorCodes', 'Foreground', 'OpenCommand')
. (Join-Path $PSScriptRoot '_Load.ps1')
$guideFiles = @('docs/ai/claude.md', 'docs/ai/codex.md', 'docs/ai/agy.md', 'docs/ai/kakao-kit/SKILL.md')
$agentGuide = [IO.File]::ReadAllText((Join-Path $kitRoot 'AGENTS.md'))
$nodeExe = Get-Command node.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1

# 고정된 시험 인자만 받는다. 다른 프로그램의 PID를 검색하거나 종료하지 않는다.
function Invoke-AiKitChild([string]$Shell, [string]$Command, [int]$Expected) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.WorkingDirectory = $kitRoot
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = New-Object Text.UTF8Encoding($false, $true)
    $psi.EnvironmentVariables['KAKAO_E2E'] = '0'
    $psi.EnvironmentVariables['KAKAO_KIT_HOME'] = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
    switch ($Shell) {
        'cmd' {
            $psi.FileName = $env:ComSpec
            $psi.Arguments = '/d /c kakao.cmd ' + $Command
        }
        'powershell' {
            $psi.FileName = Join-Path $PSHOME 'powershell.exe'
            $psi.Arguments = '-NoProfile -NonInteractive -Command "[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false); & .\kakao.cmd ' + $Command + '; exit $LASTEXITCODE"'
        }
        'node' {
            $psi.FileName = $nodeExe.Source
            $psi.Arguments = '-e "const r=require(''child_process'').spawnSync(process.env.ComSpec,[''/d'',''/c'',''kakao.cmd'',...process.argv.slice(1)],{input:'''',windowsHide:true}); if(r.error) throw r.error; process.stdout.write(r.stdout); process.stderr.write(r.stderr); process.exitCode=r.status" ' + $Command
        }
    }
    $child = [Diagnostics.Process]::Start($psi)
    try {
        $childId = $child.Id
        Write-Host "$Shell 시험 자식 PID $childId"
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        $child.StandardInput.Close()
        if (-not $child.WaitForExit(30000)) { throw "시험 자식 프로세스 $childId 종료 미확인" }
        $child.HasExited | Should Be $true
        $child.ExitCode | Should Be $Expected
        [void]$stderr.GetAwaiter().GetResult()
        $line = $stdout.GetAwaiter().GetResult()
        $line | Should Match '\A\{[^\r\n]+\}\r?\n\z'
        $line.Contains([char]0xfffd) | Should Be $false
        $result = $line | ConvertFrom-Json -ErrorAction Stop
        $result.exitCode | Should Be $Expected
        $result.ok | Should Be ($Expected -eq 0)
        return $result
    }
    finally { $child.Dispose() }
}

function Test-AiKitHelp([string]$Shell) {
    $reply = Invoke-AiKitChild $Shell 'help --json' 0
    $reply.code | Should BeExactly 'ok'
    $reply.data.kitVersion | Should BeExactly (Get-KitVersion)
    $version = @($reply.data.commands | Where-Object { $_.path -ceq 'version' })
    $version.Count | Should Be 1
    $version[0].summary | Should BeExactly (Get-Msg -Key 'help.cmd.version')
    $version[0].summary | Should Match '키트 버전'
    $paths = foreach ($cmd in $reply.data.commands) {
        $cmd.path
        foreach ($sub in $cmd.subcommands) { $sub.path }
    }
    $table = ($agentGuide -split '### 명령 한눈에 보기')[1] -split '(?m)^---' | Select-Object -First 1
    $listed = foreach ($m in [regex]::Matches($table, '(?m)^\| `([^`]+)` \| [^|\r\n]+ \|')) { $m.Groups[1].Value }
    ($listed -join ',') | Should BeExactly ($paths -join ',')
}

Describe 'AI 호출 호환성' {
    It 'cmd에서 입력을 닫아도 한글 JSON 한 줄과 안내서의 모든 명령을 받는다' {
        Test-AiKitHelp 'cmd'
    }

    It 'Windows PowerShell에서 입력을 닫아도 같은 응답을 받는다' {
        Test-AiKitHelp 'powershell'
    }

    It 'Node child_process에서도 입력을 비우면 같은 응답을 받는다' -Skip:($null -eq $nodeExe) {
        Test-AiKitHelp 'node'
    }

    It '잘못된 인자의 종료 1이 PowerShell을 거쳐도 보존된다' {
        (Invoke-AiKitChild 'powershell' 'version extra --json' 1).code | Should BeExactly 'usage.invalid'
    }

    It '동의 전 읽기는 종료 5와 사람의 동의 요청으로 멈춘다' {
        $reply = Invoke-AiKitChild 'cmd' 'read --room 테스트방 --json' 5
        $reply.code | Should BeExactly 'consent.required'
        $reply.needsHuman | Should BeExactly 'consent'
        $reply.retryable | Should Be $false
    }

    It '방 변경 요청은 동의 전에도 사람 전용으로 종료 7이다' {
        $reply = Invoke-AiKitChild 'cmd' 'rooms add 테스트방 --type normal --json' 7
        $reply.code | Should BeExactly 'human.required'
        $reply.needsHuman | Should BeExactly 'human'
        $reply.retry | Should BeExactly 'never'
    }

    It '비대화 옵션은 앞 창이 아니면 클릭 안내나 대기 없이 8을 돌려준다' {
        $gate = Invoke-AiKitChild 'cmd' 'open --room 테스트방 --non-interactive --json' 5
        $gate.code | Should BeExactly 'consent.required'
        $oldMode = $script:KitNonInteractive
        $oldEnv = $env:KAKAO_NON_INTERACTIVE
        try {
            $env:KAKAO_NON_INTERACTIVE = $null
            $options = ConvertFrom-OpenArgv -Argv @('--room', '테스트방', '--non-interactive')
            $script:KitNonInteractive = $options.NonInteractive
            $fake = @{
                NowMs = { 0 }
                IsForeground = { $false }
                Sleep = { throw '대기 호출' }
                Say = { throw '클릭 안내 호출' }
            }
            $failure = $null
            try { [void](Wait-KakaoForeground -Hwnd 1 -Provider $fake) }
            catch [KakaoKitException] { $failure = $_.Exception }
            $failure.ExitCode | Should Be 8
            $failure.Data['kitReason'] | Should BeExactly 'focus.required'
            $info = Get-KitErrorInfo -Key $failure.Data['kitReason']
            $info.Human | Should BeExactly 'focusKakao'
            $info.Retry | Should BeExactly 'same'
            (Get-KitErrorInfo -Key 'send.focusRequired').Retry | Should BeExactly 'never'
        }
        finally {
            $script:KitNonInteractive = $oldMode
            $env:KAKAO_NON_INTERACTIVE = $oldEnv
        }
    }
}

Describe 'AI 안내서와 스킬' {
    It '증상 표에서 모르는 명령·도움말 주제와 잘못된 옵션·인자를 구분한다' {
        $agentGuide.Contains('| 모르는 명령 또는 도움말 주제 | `usage.unknownCommand` |') | Should Be $true
        $agentGuide.Contains('| 잘못된 옵션 또는 인자 | `usage.invalid` |') | Should Be $true
    }

    It '증상 표에서 이번 보내기의 결과 불명과 이전 시도의 잠금을 구분한다' {
        $agentGuide.Contains('| 이번 보내기의 결과를 확인하지 못함 | `send.unknownResult` |') | Should Be $true
        $agentGuide.Contains('| 이전 보내기 시도로 방이 잠겨 있음 | `send.unresolvedAttempt` |') | Should Be $true
    }

    It '세 안내서와 스킬의 머리 정보에 이름·설명·필요 조건과 현재 키트 버전이 있다' {
        foreach ($file in $guideFiles) {
            $doc = [IO.File]::ReadAllText((Join-Path $kitRoot $file))
            $header = [regex]::Match($doc, '(?s)\A---\r?\n(.+?)\r?\n---\r?\n').Groups[1].Value
            $header | Should Match '(?m)^name: [a-z0-9-]+\r?$'
            $header | Should Match '(?m)^description: \S.+'
            $header | Should Match '(?m)^  requirements: \S.+'
            $versions = [regex]::Matches($header, '(?m)^  version: "([^"]+)"\r?$')
            $versions.Count | Should Be 1
            $versions[0].Groups[1].Value | Should BeExactly (Get-KitVersion)
        }
    }

    It '첫 화면의 보내기 전 확인은 키트의 공용 안내와 일치하고 응답 유실 시 재발송을 금한다' {
        foreach ($file in (@('AGENTS.md') + $guideFiles)) {
            $doc = [IO.File]::ReadAllLines((Join-Path $kitRoot $file))
            $top = $doc[0..19] -join "`n"
            $top | Should Match '(?m)^#{2,3} 보내기 전 확인$'
            $top.Contains((Get-Msg -Key 'tail.sendDryRun')) | Should Be $true
            $top | Should Match '--yes.*--human.*사람'
            $top | Should Match '응답을 못 받으면 같은 번호든 새 번호든 다시 보내지 않는다'
            $top | Should Match 'send\.unresolvedAttempt.*사람.*send resolve'
        }
    }

    It '복사용 문구는 세 도구와 공통 스킬에서 동일하다' {
        $common = $null
        foreach ($file in $guideFiles) {
            $doc = [IO.File]::ReadAllText((Join-Path $kitRoot $file))
            $copy = [regex]::Match($doc, '(?s)## 복사용 문구\s+```text\r?\n(.+?)\r?\n```').Groups[1].Value
            $copy | Should Match 'needsHuman'
            if ($null -eq $common) { $common = $copy }
            $copy | Should BeExactly $common
        }
    }

    It 'AGENTS 와 세 도구 안내서 모두 code 원문과 needsHuman 문자열·null 보존 규칙을 적는다' {
        foreach ($file in @('AGENTS.md', 'docs\ai\claude.md', 'docs\ai\codex.md', 'docs\ai\agy.md')) {
            $doc = [IO.File]::ReadAllText((Join-Path $kitRoot $file))
            $doc | Should Match 'code.*점과 대소문자.*원문 그대로'
            $doc | Should Match 'needsHuman.*문자열 또는 .*null.*그대로.*불리언'
        }
    }
}
