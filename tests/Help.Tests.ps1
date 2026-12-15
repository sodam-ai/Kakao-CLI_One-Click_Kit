# 계층 도움말과 명령 표(K-075 PR 04, src\lib\Help.ps1). 카카오톡을 건드리지 않는다: 임시 데이터 폴더(KAKAO_KIT_HOME)만 쓰고, 새 프로세스로 도는 명령은 도움말·입문 안내뿐이라 파일을 만들지 않는다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'Config', 'Log', 'Consent', 'Parse', 'Export', 'Search', 'Status', 'Verify', 'Send', 'InfoCommands', 'OpenCommand', 'ExportCommand', 'SendCommand', 'Help')
. (Join-Path $here '_Load.ps1')

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$script:RouterText = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), $script:Utf8)
# 라우터의 Test-InfoJsonRequest 만 꺼내 쓴다(kakao.ps1 을 통째로 불러오면 명령이 실행된다).
$script:InfoJsonSource = [regex]::Match($script:RouterText, '(?s)function Test-InfoJsonRequest \{.*?\r?\n\}\r?\n').Value
. ([scriptblock]::Create($script:InfoJsonSource))

function Invoke-HelpCli {
    param([string[]]$CliArgs)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $kitRoot 'src\kakao.ps1') + '" ' + ($CliArgs -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        $proc.StandardInput.Close()
        $stderr = $proc.StandardError.ReadToEndAsync()
        $out = $proc.StandardOutput.ReadToEnd()
        $proc.WaitForExit()
        return @{ Exit = $proc.ExitCode; Out = $out.Trim(); Err = $stderr.Result }
    }
    finally { $proc.Dispose() }
}

# 데이터 폴더가 아예 없으면 true(도움말은 폴더도 파일도 만들지 않는다).
function Test-HomeAbsent { return (-not (Test-Path -LiteralPath $env:KAKAO_KIT_HOME)) }

# 명령 표의 잎(하위 명령이 없는 명령, 그리고 하위 명령 하나하나)을 {Path, Leaf, Command, Sub} 로 펼친다.
function Get-HelpLeaves {
    $items = @()
    foreach ($c in (Get-KitHelpTable)) {
        if ($c.Subs.Count -eq 0) { $items += , @{ Path = [string]$c.Name; Leaf = $c; Command = $c; Sub = $null } }
        else { foreach ($s in $c.Subs) { $items += , @{ Path = ($c.Name + ' ' + $s.Name); Leaf = $s; Command = $c; Sub = $s } } }
    }
    return $items
}

# 옵션 칸(옵션: 줄부터 예시: 줄 앞까지)에서 줄머리 옵션 이름을 읽는다.
function Get-RenderedOptionNames {
    param([string[]]$Lines)
    $names = @()
    $inside = $false
    foreach ($l in $Lines) {
        if ($l -ceq (Get-Msg -Key 'help.topic.options')) { $inside = $true; continue }
        if ($l -ceq (Get-Msg -Key 'help.topic.examples')) { $inside = $false }
        if ($inside -and $l -match '^  (--[a-z][a-z-]*)') { $names += $Matches[1] }
    }
    return @($names)
}

function Get-FunctionBody {
    param([string]$FileName, [string]$Function)
    $text = [System.IO.File]::ReadAllText((Join-Path $kitLibDir $FileName), $script:Utf8)
    $m = [regex]::Match($text, '(?s)function ' + [regex]::Escape($Function) + ' \{.*?\r?\n\}')
    if (-not $m.Success) { throw ('function not found: ' + $Function) }
    return $m.Value
}

function Test-ParserThrows {
    param([scriptblock]$Body)
    try { $null = & $Body; return $false } catch { return $true }
}

Describe 'Help: 명령 표가 명령 이름의 단 하나의 출처다' {
    It 'every command, subcommand and option has a non-empty one-line summary in Messages, and the table has no other problem' {
        (Get-HelpTableProblems) -join '; ' | Should BeNullOrEmpty
        foreach ($leaf in (Get-HelpLeaves)) {
            (Get-Msg -Key $leaf.Leaf.Key) | Should Not Match '\r|\n'
            foreach ($o in $leaf.Leaf.Options) { (Get-Msg -Key $o.Key) | Should Not Match '\r|\n' }
        }
    }

    It 'an option or command with an empty, blank or missing description makes the table check fail' {
        $msgs = @{ 'help.cmd.demo' = '데모 명령입니다.'; 'help.opt.ok' = '설명이 있습니다.'; 'help.opt.blank' = '   ' }
        $good = @(New-HelpCmd -Name 'demo' -Key 'help.cmd.demo' -Usage @('kakao demo [--ok]') -Options @((New-HelpOpt -Name '--ok' -Key 'help.opt.ok')) -Examples @('kakao demo'))
        @(Get-HelpTableProblems -Table $good -Messages $msgs).Count | Should Be 0
        $blank = @(New-HelpCmd -Name 'demo' -Key 'help.cmd.demo' -Usage @('kakao demo') -Options @((New-HelpOpt -Name '--x' -Key 'help.opt.blank')) -Examples @('kakao demo'))
        $p = @(Get-HelpTableProblems -Table $blank -Messages $msgs)
        $p.Count | Should Be 1
        $p[0] | Should Match '--x'
        $missing = @(New-HelpCmd -Name 'demo' -Key 'help.cmd.demo' -Usage @('kakao demo') -Options @((New-HelpOpt -Name '--y' -Key 'help.opt.nope')) -Examples @('kakao demo'))
        @(Get-HelpTableProblems -Table $missing -Messages $msgs).Count | Should Be 1
        $noCmdText = @(New-HelpCmd -Name 'demo' -Key 'help.cmd.nope' -Usage @('kakao demo') -Examples @('kakao demo'))
        @(Get-HelpTableProblems -Table $noCmdText -Messages $msgs).Count | Should Be 1
        $badName = @(New-HelpCmd -Name 'demo' -Key 'help.cmd.demo' -Usage @('kakao demo') -Options @((New-HelpOpt -Name 'ok' -Key 'help.opt.ok')) -Examples @('kakao demo'))
        @(Get-HelpTableProblems -Table $badName -Messages $msgs).Count | Should Be 1
        $dup = @(New-HelpCmd -Name 'demo' -Key 'help.cmd.demo' -Usage @('kakao demo') -Options @((New-HelpOpt -Name '--ok' -Key 'help.opt.ok'), (New-HelpOpt -Name '--ok' -Key 'help.opt.ok')) -Examples @('kakao demo'))
        @(Get-HelpTableProblems -Table $dup -Messages $msgs).Count | Should Be 1
    }

    It 'the command table and the router are the same list: the table names equal the router switch cases, and every Messages help.cmd key belongs to the table' {
        $cases = @([regex]::Matches($script:RouterText, "(?m)^\s+'(\w+)'\s*\{") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $names = @(Get-KitHelpCommandNames | Sort-Object)
        ($names -join ',') | Should Be ((@($cases) | Sort-Object) -join ',')
        # 라우터는 이름 목록을 직접 적지 않고 표를 쓴다(적어 두면 표와 어긋날 수 있다).
        $script:RouterText | Should Match 'Find-KitHelpCommand'
        $script:RouterText | Should Not Match "\`$c -in 'version', 'help'"
        $keys = @($script:KitMessages.Keys | Where-Object { $_ -match '\Ahelp\.cmd\.' } | ForEach-Object { $_.Substring(9) } | Sort-Object)
        ($keys -join ',') | Should Be ($names -join ',')
    }

    It 'every command name is known by Find-KitHelpCommand with the router case rules (rooms, read, search, status lowercase only; other names in any case; aliases exact)' {
        foreach ($n in Get-KitHelpCommandNames) {
            (Find-KitHelpCommand -Name $n).Name | Should BeExactly $n
            (Find-KitHelpCommand -Name $n.ToUpperInvariant()) -ne $null | Should Be (-not (Find-KitHelpCommand -Name $n).CaseSensitive)
        }
        foreach ($a in '--version', '--help', '-h') { (Find-KitHelpCommand -Name $a) | Should Not Be $null }
        foreach ($bad in '--VERSION', '--HELP', '-H', 'Rooms', 'STATUS', 'nosuch', '', '--json') { (Find-KitHelpCommand -Name $bad) | Should Be $null }
        (Find-KitHelpCommand -Name '--version').Name | Should BeExactly 'version'
        (Find-KitHelpCommand -Name '-h').Name | Should BeExactly 'help'
        (Find-KitHelpCommand -Name 'HeLp').Name | Should BeExactly 'help'
        (Find-KitHelpSub -Command (Find-KitHelpCommand -Name 'rooms') -Name 'LIST') | Should Be $null
        (Find-KitHelpSub -Command (Find-KitHelpCommand -Name 'rooms') -Name 'list').Name | Should BeExactly 'list'
    }

    It 'the consent lists cover every table name and the aliases --help, -h and --version are exempt (a look, never a change)' {
        foreach ($leaf in (Get-HelpLeaves)) {
            $one = @($leaf.Leaf.Probe)
            $listed = (@($script:ConsentRequiredCommands + $script:ConsentExemptCommands) -contains ($one -join ' ')) -or (@($script:ConsentRequiredCommands + $script:ConsentExemptCommands) -contains $one[0])
            $listed | Should Be $true
        }
        foreach ($a in '--help', '-h', '--version') {
            ($a -in $script:ConsentExemptCommands) | Should Be $true
            (Test-ConsentRequiredFor -Argv @($a)) | Should Be $false
            ($a -in $script:ConsentRequiredCommands) | Should Be $false
        }
    }
}

Describe 'Help: 도움말 ↔ 실제 인자 해석 ↔ help --json 은 한 표에서 나온다' {
    It 'the options printed by kakao help <command> are exactly the table options, and kakao help --json lists the same names, for every command and subcommand' {
        $all = (Get-HelpJsonData)
        foreach ($leaf in (Get-HelpLeaves)) {
            $table = @($leaf.Leaf.Options | ForEach-Object { [string]$_.Name })
            $lines = @(Get-HelpTopicLines -Command $leaf.Command -Sub $leaf.Sub)
            (@(Get-RenderedOptionNames -Lines $lines) -join ',') | Should Be ($table -join ',')
            $jc = @($all.commands | Where-Object { $_.name -ceq $leaf.Command.Name })[0]
            $jl = $jc
            if ($null -ne $leaf.Sub) { $jl = @($jc.subcommands | Where-Object { $_.name -ceq $leaf.Sub.Name })[0] }
            (@($jl.options | ForEach-Object { $_.name }) -join ',') | Should Be ($table -join ',')
            foreach ($o in $jl.options) { ([string]$o.summary).Trim().Length | Should BeGreaterThan 0 }
            # 한 줄 설명은 화면과 JSON 이 같은 글이다(공용 풀이 한 곳).
            foreach ($o in $leaf.Leaf.Options) {
                ($lines -join "`n").Contains((Get-Msg -Key $o.Key)) | Should Be $true
                (@($jl.options | Where-Object { $_.name -ceq $o.Name })[0].summary) | Should BeExactly (Get-Msg -Key $o.Key)
            }
        }
    }

    It 'the options in the table are the options the real argument parsers know (--json is the router and --text is a removed option, so both are left out)' {
        $map = @(
            @{ Command = 'open'; File = 'OpenCommand.ps1'; Function = 'ConvertFrom-OpenArgv' },
            @{ Command = 'export'; File = 'ExportCommand.ps1'; Function = 'ConvertFrom-ExportArgv' },
            @{ Command = 'send'; File = 'SendCommand.ps1'; Function = 'ConvertFrom-SendArgv' },
            @{ Command = 'rooms'; File = 'InfoCommands.ps1'; Function = 'ConvertFrom-RoomsArgv' },
            @{ Command = 'read'; File = 'InfoCommands.ps1'; Function = 'ConvertFrom-ReadArgv' },
            @{ Command = 'search'; File = 'InfoCommands.ps1'; Function = 'ConvertFrom-SearchArgv' }
        )
        foreach ($m in $map) {
            $body = Get-FunctionBody -FileName $m.File -Function $m.Function
            $inParser = @([regex]::Matches($body, "'(--[a-z][a-z-]*)'") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -ne '--text' } | Sort-Object -Unique)
            $cmd = Find-KitHelpCommand -Name $m.Command
            $inTable = @((@($cmd.Options) + @($cmd.Subs | ForEach-Object { $_.Options })) | ForEach-Object { [string]$_.Name } | Where-Object { $_ -ne '--json' } | Sort-Object -Unique)
            ($inTable -join ',') | Should Be ($inParser -join ',')
        }
    }

    It 'every option in the table is accepted by its real parser and an unknown option is a usage error (exit 1); the removed --text still is' {
        $ok = @(
            @{ Fn = { ConvertFrom-OpenArgv -Argv @('--room', '방', '--human') } },
            @{ Fn = { ConvertFrom-ExportArgv -Argv @('방', '--human') } },
            @{ Fn = { ConvertFrom-SendArgv -Argv @('--room', '방', '--file', 'a.txt', '--dry-run', '--yes', '--attempt-id', 'a1', '--human') } },
            @{ Fn = { ConvertFrom-SendArgv -Argv @('--room', '방', '--stdin', '--dry-run') } },
            @{ Fn = { ConvertFrom-ReadArgv -Argv @('방', '--since', '7d', '--last', '5', '--human') } },
            @{ Fn = { ConvertFrom-SearchArgv -Argv @('낱말', '--room', '방', '--human') } },
            @{ Fn = { ConvertFrom-RoomsArgv -Argv @('add', '방', '--type', 'normal', '--self-only', '--human') -Json $false } },
            @{ Fn = { ConvertFrom-RoomsArgv -Argv @('remove', '방', '--human') -Json $false } },
            @{ Fn = { ConvertFrom-RoomsArgv -Argv @('set', '방', 'aiRead', 'on', '--human') -Json $false } }
        )
        foreach ($c in $ok) { (Test-ParserThrows $c.Fn) | Should Be $false }
        $bad = @(
            @{ Fn = { ConvertFrom-OpenArgv -Argv @('--room', '방', '--bogus') } },
            @{ Fn = { ConvertFrom-ExportArgv -Argv @('방', '--bogus') } },
            @{ Fn = { ConvertFrom-SendArgv -Argv @('--room', '방', '--file', 'a.txt', '--bogus') } },
            @{ Fn = { ConvertFrom-SendArgv -Argv @('--room', '방', '--text', '글') } },
            @{ Fn = { ConvertFrom-ReadArgv -Argv @('방', '--bogus') } },
            @{ Fn = { ConvertFrom-SearchArgv -Argv @('낱말', '--bogus') } },
            @{ Fn = { ConvertFrom-RoomsArgv -Argv @('add', '방', '--type', 'normal', '--bogus', '--human') -Json $false } }
        )
        foreach ($c in $bad) {
            $code = $null
            try { $null = & $c.Fn } catch { $code = $_.Exception.ExitCode }
            $code | Should Be 1
        }
    }

    It 'the usage lines and examples use only options of their own command (and --json or --help)' {
        foreach ($c in (Get-KitHelpTable)) {
            $allowed = @(@($c.Options) + @($c.Subs | ForEach-Object { $_.Options }) | ForEach-Object { [string]$_.Name })
            $texts = @($c.Usage) + @($c.Examples) + @($c.Subs | ForEach-Object { @($_.Usage) + @($_.Examples) })
            foreach ($t in $texts) {
                $t | Should Match '\Akakao '
                foreach ($tok in ($t -split '[\s\[\]()|]+')) {
                    if ($tok -match '\A--[a-z]') {
                        $ok = ($tok -in $allowed) -or ($tok -in '--help', '--version', '--stdin')
                        if (-not $ok) { throw ($c.Name + ': unlisted option ' + $tok + ' in: ' + $t) }
                    }
                }
                # 예시가 알려진 명령으로 시작한다.
                $first = ($t -split ' ')[1]
                if ($first -notmatch '\A[<-]') { (Find-KitHelpCommand -Name $first) | Should Not Be $null }
            }
        }
    }

    It 'Test-InfoJsonRequest is true exactly for the commands whose table options list --json (and for help and --version)' {
        foreach ($leaf in (Get-HelpLeaves)) {
            $has = (@($leaf.Leaf.Options | ForEach-Object { $_.Name }) -ccontains '--json')
            (Test-InfoJsonRequest -Argv (@($leaf.Leaf.Probe) + '--json')) | Should Be $has
        }
        (Test-InfoJsonRequest -Argv @('--version', '--json')) | Should Be $true
        (Test-InfoJsonRequest -Argv @('help', 'rooms', '--json')) | Should Be $true
    }

    It 'consent and human-only notes come from the Consent.ps1 decisions, and exactly rooms add|remove|set and path add|remove are human-only' {
        $all = Get-HelpJsonData
        $humanOnly = @()
        foreach ($leaf in (Get-HelpLeaves)) {
            $jc = @($all.commands | Where-Object { $_.name -ceq $leaf.Command.Name })[0]
            $jl = $jc
            if ($null -ne $leaf.Sub) { $jl = @($jc.subcommands | Where-Object { $_.name -ceq $leaf.Sub.Name })[0] }
            $probe = @($leaf.Leaf.Probe)
            $jl.consentRequired | Should Be (Test-ConsentRequiredFor -Argv $probe)
            ([bool]$jl.humanOnly) | Should Be ($null -ne (Get-HumanOnlyNext -Argv $probe))
            if ($jl.humanOnly) { $humanOnly += $leaf.Path }
            $text = (@(Get-HelpTopicLines -Command $leaf.Command -Sub $leaf.Sub) -join "`n")
            $text.Contains((Get-Msg -Key 'help.topic.humanOnly')) | Should Be ([bool]$jl.humanOnly)
            $text.Contains((Get-Msg -Key 'help.topic.consentNeeded')) | Should Be ([bool]$jl.consentRequired)
        }
        ($humanOnly -join ',') | Should Be 'rooms add,rooms remove,rooms set,path add,path remove'
        # 컨테이너(하위 명령이 있는 rooms·path)는 명령 자체의 동의 값이 없다(하위 명령마다 다르다).
        foreach ($n in 'rooms', 'path') { $null -eq (@($all.commands | Where-Object { $_.name -ceq $n })[0].consentRequired) | Should Be $true }
        # uninstall 은 미리보기는 면제, --human 은 동의 필요: JSON 이 그 조건을 알려 준다.
        $u = @($all.commands | Where-Object { $_.name -ceq 'uninstall' })[0]
        $u.consentRequired | Should Be $false
        (@($u.consentRequiredWith) -join ',') | Should Be '--human'
    }
}

Describe 'Help: 요청 해석과 비슷한 명령 제안' {
    It 'Get-HelpRequest tells help forms, flag forms and non-help calls apart without reading anything' {
        $cases = @(
            @{ Argv = @('help'); Kind = 'help'; Topic = ''; Json = $false; Bad = $false },
            @{ Argv = @('HELP', 'rooms', 'add'); Kind = 'help'; Topic = 'rooms add'; Json = $false; Bad = $false },
            @{ Argv = @('--help'); Kind = 'help'; Topic = ''; Json = $false; Bad = $false },
            @{ Argv = @('-h', 'send'); Kind = 'help'; Topic = 'send'; Json = $false; Bad = $false },
            @{ Argv = @('help', '--json'); Kind = 'help'; Topic = ''; Json = $true; Bad = $false },
            @{ Argv = @('help', 'status', '--json'); Kind = 'help'; Topic = 'status'; Json = $true; Bad = $false },
            @{ Argv = @('help', '--json', '--json'); Kind = 'help'; Topic = ''; Json = $true; Bad = $true },
            @{ Argv = @('help', '--bogus'); Kind = 'help'; Topic = ''; Json = $false; Bad = $true },
            @{ Argv = @('help', 'a', 'b', 'c'); Kind = 'help'; Topic = 'a b c'; Json = $false; Bad = $true },
            @{ Argv = @('send', '--help'); Kind = 'flag'; Topic = 'send'; Json = $false; Bad = $false },
            @{ Argv = @('rooms', 'add', '방', '--help', '--json'); Kind = 'flag'; Topic = 'rooms add'; Json = $true; Bad = $false },
            @{ Argv = @('rooms', 'nosuch', '-h'); Kind = 'flag'; Topic = 'rooms'; Json = $false; Bad = $false },
            @{ Argv = @('--version', '--help'); Kind = 'flag'; Topic = 'version'; Json = $false; Bad = $false },
            @{ Argv = @('status'); Kind = 'none'; Topic = ''; Json = $false; Bad = $false },
            @{ Argv = @('nosuch', '--help'); Kind = 'none'; Topic = ''; Json = $false; Bad = $false },
            @{ Argv = @('Rooms', '--help'); Kind = 'none'; Topic = ''; Json = $false; Bad = $false },
            @{ Argv = @(); Kind = 'none'; Topic = ''; Json = $false; Bad = $false }
        )
        foreach ($c in $cases) {
            $r = Get-HelpRequest -Argv $c.Argv
            ($c.Argv -join ' ') + ' => ' + $r.Kind | Should Be (($c.Argv -join ' ') + ' => ' + $c.Kind)
            (@($r.Topic) -join ' ') | Should BeExactly $c.Topic
            [bool]$r.Json | Should Be $c.Json
            [bool]$r.Bad | Should Be $c.Bad
        }
    }

    It 'Resolve-HelpTopic is strict for kakao help (unknown command, unknown subcommand, extra word) and forgiving for <command> --help' {
        (Resolve-HelpTopic -Topic @() -Strict).Ok | Should Be $true
        (Resolve-HelpTopic -Topic @('rooms', 'add') -Strict).Sub.Name | Should BeExactly 'add'
        (Resolve-HelpTopic -Topic @('nosuch') -Strict).Error | Should Be 'unknownTopic'
        $s = Resolve-HelpTopic -Topic @('rooms', 'nosuch') -Strict
        $s.Error | Should Be 'unknownSub'
        $s.SubNames | Should Be 'list, add, remove, set'
        (Resolve-HelpTopic -Topic @('status', 'x') -Strict).Error | Should Be 'extra'
        $f = Resolve-HelpTopic -Topic @('rooms', 'nosuch')
        $f.Ok | Should Be $true
        $f.Sub | Should Be $null
    }

    It 'similar commands: typos, a wrong letter case and a prefix are suggested closest first (at most 3); unrelated words get none' {
        @(Get-KitSimilarCommands -Name 'stauts')[0] | Should Be 'status'
        @(Get-KitSimilarCommands -Name 'Rooms')[0] | Should Be 'rooms'
        @(Get-KitSimilarCommands -Name 'ROOMS')[0] | Should Be 'rooms'
        @(Get-KitSimilarCommands -Name 'hlep')[0] | Should Be 'help'
        @(Get-KitSimilarCommands -Name 'sned')[0] | Should Be 'send'
        @(Get-KitSimilarCommands -Name 'ver')[0] | Should Be 'version'
        @(Get-KitSimilarCommands -Name 'unistall')[0] | Should Be 'uninstall'
        @(Get-KitSimilarCommands -Name '--halp')[0] | Should Be '--help'
        @(Get-KitSimilarCommands -Name 'zzzzzzzz').Count | Should Be 0
        @(Get-KitSimilarCommands -Name '').Count | Should Be 0
        @(Get-KitSimilarCommands -Name 'se').Count | Should BeLessThan 4
        (Get-HelpEditDistance -A 'kitten' -B 'sitting') | Should Be 3
    }

    It 'a typed word is echoed without control characters and shortened to 40 characters' {
        (Get-HelpSafeText -Text ("a`tb" + [char]0x200B + "c`r`nd")) | Should Be 'abcd'
        (Get-HelpSafeText -Text ('x' * 100)).Length | Should Be 43
        (Get-HelpSafeText -Text '짧은말') | Should Be '짧은말'
    }
}

Describe 'Help: 화면 문구는 Messages 원문과 같다' {
    It 'the overview prints the title, one line per table command with the Messages summary, the footers, and the glossary and permissions from the shared keys' {
        $lines = @(Get-HelpOverviewLines)
        $lines[0] | Should BeExactly (Get-Msg -Key 'help.title')
        $i = 1
        foreach ($c in (Get-KitHelpTable)) {
            $lines[$i] | Should BeExactly ('  ' + ([string]$c.Name).PadRight(11) + (Get-Msg -Key $c.Key))
            $lines[$i] | Should Match '^\s{2}(\w+)\s{2,}\S'
            $i++
        }
        $text = $lines -join "`n"
        foreach ($k in 'help.footer.detail', 'help.footer.json', 'help.glossary.title', 'help.perm.title', 'help.opt.human', 'help.opt.dryRun', 'help.opt.attemptId', 'help.opt.json', 'help.perm.aiRead', 'help.perm.aiSend', 'help.perm.canSend', 'help.perm.noDraft') {
            $text.Contains((Get-Msg -Key $k)) | Should Be $true
        }
        # 명령 줄이 아닌 줄(공통 낱말·권한)은 명령 줄 모양(두 칸 들여쓰기)과 겹치지 않는다.
        @($lines | Where-Object { $_ -match '^\s{2}(\w+)\s{2,}\S' }).Count | Should Be (Get-KitHelpTable).Count
    }

    It 'the intro names the version and the first steps, every kakao command in it is a real command, and it sends nothing' {
        $lines = @(Get-HelpIntroLines)
        $lines[0] | Should BeExactly (Get-Msg -Key 'intro.title' -FormatArgs @(Get-KitVersion))
        $lines[0] | Should Match (Get-KitVersionPattern)
        foreach ($k in 'intro.step.status', 'intro.step.consent', 'intro.step.rooms', 'intro.step.export', 'intro.step.read', 'intro.note', 'intro.more') {
            ($lines -contains (Get-Msg -Key $k)) | Should Be $true
        }
        foreach ($m in [regex]::Matches(($lines -join "`n"), 'kakao (\w+)')) { (Find-KitHelpCommand -Name $m.Groups[1].Value) | Should Not Be $null }
        ($lines -join "`n") | Should Match 'kakao consent --human'
        ($lines -join "`n") | Should Not Match 'kakao send'
    }

    It 'the topic page has the title, usage, options, examples and a consent line in the Messages words' {
        $lines = @(Get-HelpTopicLines -Command (Find-KitHelpCommand -Name 'send'))
        $lines[0] | Should BeExactly (Get-Msg -Key 'help.topic.title' -FormatArgs @('send', (Get-Msg -Key 'help.cmd.send')))
        $lines -contains (Get-Msg -Key 'help.topic.usage') | Should Be $true
        $lines -contains (Get-Msg -Key 'help.topic.options') | Should Be $true
        $lines -contains (Get-Msg -Key 'help.topic.examples') | Should Be $true
        $lines -contains (Get-Msg -Key 'help.topic.consentNeeded') | Should Be $true
        $rooms = @(Get-HelpTopicLines -Command (Find-KitHelpCommand -Name 'rooms'))
        $rooms -contains (Get-Msg -Key 'help.topic.subs') | Should Be $true
        $rooms -contains (Get-Msg -Key 'help.topic.subHint' -FormatArgs @('rooms')) | Should Be $true
        $uninstall = @(Get-HelpTopicLines -Command (Find-KitHelpCommand -Name 'uninstall'))
        $uninstall -contains (Get-Msg -Key 'help.topic.consentUninstall') | Should Be $true
        $ver = @(Get-HelpTopicLines -Command (Find-KitHelpCommand -Name 'version'))
        $ver -contains (Get-Msg -Key 'help.topic.alias' -FormatArgs @('--version')) | Should Be $true
        $menu = @(Get-HelpTopicLines -Command (Find-KitHelpCommand -Name 'menu'))
        $menu -contains (Get-Msg -Key 'help.topic.noOptions') | Should Be $true
    }

    It 'the help --json data is plain JSON data with the same texts as the screen, nested deeper than the default depth' {
        $data = Get-HelpJsonData
        $json = ConvertTo-Json -InputObject $data -Depth 10 -Compress
        $json | Should Not Match '\n'
        $back = $json | ConvertFrom-Json
        $back.kitVersion | Should Be (Get-KitVersion)
        @($back.commands).Count | Should Be (Get-KitHelpTable).Count
        $rooms = @($back.commands | Where-Object { $_.name -eq 'rooms' })[0]
        @($rooms.subcommands).Count | Should Be 4
        @(@($rooms.subcommands | Where-Object { $_.name -eq 'add' })[0].options).Count | Should Be 3
        $rooms.summary | Should BeExactly (Get-Msg -Key 'help.cmd.rooms')
        @($back.glossary | ForEach-Object { $_.name }) -join ',' | Should Be '--human,--dry-run,--attempt-id,--json'
        @($back.permissions | ForEach-Object { $_.name }) -join ',' | Should Be 'aiRead,aiSend,canSend,noDraft'
        @($back.globalOptions)[0].name | Should Be '--help'
        $one = Get-HelpJsonData -Command (Find-KitHelpCommand -Name 'rooms') -Sub (Find-KitHelpSub -Command (Find-KitHelpCommand -Name 'rooms') -Name 'set')
        @($one.commands).Count | Should Be 1
        @($one.commands[0].subcommands).Count | Should Be 1
    }
}

Describe 'Help: 실제 CLI (새 프로세스, 임시 데이터 폴더, 동의 없음)' {
    It 'every command answers --help and -h with exit 0, makes no file or folder, needs no consent, and prints its own title (also after a subcommand and other words)' {
        Use-TempHome {
            foreach ($c in (Get-KitHelpTable)) {
                foreach ($flag in '--help', '-h') {
                    $r = Invoke-HelpCli @($c.Name, $flag)
                    $r.Exit | Should Be 0
                    $r.Err | Should BeNullOrEmpty
                    # help 자신은 주제 없이 부르면 전체 목록(help.title)이고, 나머지는 그 명령의 제목 줄이다.
                    if ($c.Name -ceq 'help') { $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'help.title'))) }
                    else { $r.Out | Should Match ('(?m)^kakao ' + [regex]::Escape($c.Name) + ': ') }
                    $r.Out | Should Not Match ([regex]::Escape((Get-Msg -Key 'error.consentRequired')))
                }
            }
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'subcommand help, help with words, and the flag after other words make no change and need no consent (rooms add --help --json is exit 0, not the human-only exit 7)' {
        Use-TempHome {
            foreach ($row in @(@('rooms', 'add', '--help'), @('rooms', 'set', '방', 'aiRead', 'on', '-h'), @('path', 'remove', '--help'), @('send', '--room', '방', '--file', 'x', '--help'), @('uninstall', '--human', '--help'), @('read', '방', '--last', 'zz', '-h'), @('help', 'rooms', 'add'), @('help', 'path', 'status'), @('help', 'help'))) {
                $r = Invoke-HelpCli $row
                $r.Exit | Should Be 0
            }
            $j = Invoke-HelpCli @('rooms', 'add', '--help', '--json')
            $j.Exit | Should Be 0
            $envl = $j.Out | ConvertFrom-Json
            $envl.ok | Should Be $true
            $envl.code | Should Be 'ok'
            @($envl.data.commands)[0].subcommands[0].name | Should Be 'add'
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'kakao alone prints the intro: exit 0, no consent, no file or folder, no log' {
        Use-TempHome {
            $r = Invoke-HelpCli @()
            $r.Exit | Should Be 0
            $r.Err | Should BeNullOrEmpty
            $lines = @($r.Out -split "`r?`n")
            $lines[0] | Should BeExactly (Get-Msg -Key 'intro.title' -FormatArgs @(Get-KitVersion))
            foreach ($k in 'intro.step.status', 'intro.step.consent', 'intro.step.rooms', 'intro.step.export', 'intro.step.read', 'intro.note', 'intro.more') {
                ($lines -contains (Get-Msg -Key $k)) | Should Be $true
            }
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'kakao --version is kakao version: same output, same exit, no file, and --json gives the same JSON with updateCheck manual' {
        Use-TempHome {
            $a = Invoke-HelpCli @('--version')
            $b = Invoke-HelpCli @('version')
            $a.Exit | Should Be 0
            $a.Exit | Should Be $b.Exit
            $a.Out | Should BeExactly $b.Out
            $lines = @($a.Out -split "`r?`n")
            $lines[0] | Should Be (Get-Msg -Key 'version.banner' -FormatArgs @(Get-KitVersion))
            $lines[1] | Should Be (Get-Msg -Key 'version.updateCheck')
            $ja = Invoke-HelpCli @('--version', '--json')
            $jb = Invoke-HelpCli @('version', '--json')
            $ja.Out | Should BeExactly $jb.Out
            $envl = $ja.Out | ConvertFrom-Json
            $envl.data.updateCheck | Should Be 'manual'
            $envl.data.kitVersion | Should Be (Get-KitVersion)
            $x = Invoke-HelpCli @('--version', 'extra')
            $x.Exit | Should Be 1
            (Invoke-HelpCli @('--VERSION')).Exit | Should Be 1
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'an unknown command is exit 1 with similar commands and kakao help, with no file and no log; the help topic errors are exit 1 too' {
        Use-TempHome {
            $r = Invoke-HelpCli @('stauts')
            $r.Exit | Should Be 1
            $r.Out | Should Match 'stauts'
            $r.Out | Should Match 'kakao help'
            $r.Out | Should Match ([regex]::Escape((Get-Msg -Key 'error.didYouMean' -FormatArgs @('status'))))
            foreach ($n in Get-KitHelpCommandNames) { $r.Out | Should Match ([regex]::Escape($n)) }
            $far = Invoke-HelpCli @('zzzzzzzz')
            $far.Exit | Should Be 1
            $far.Out | Should Not Match '비슷한 명령'
            (Invoke-HelpCli @('Rooms')).Out | Should Match ([regex]::Escape((Get-Msg -Key 'error.didYouMean' -FormatArgs @('rooms'))))
            $t = Invoke-HelpCli @('help', 'stauts')
            $t.Exit | Should Be 1
            $t.Out | Should Match ([regex]::Escape((Get-Msg -Key 'error.didYouMean' -FormatArgs @('status'))))
            $s = Invoke-HelpCli @('help', 'rooms', 'nosuch')
            $s.Exit | Should Be 1
            $s.Out | Should Match 'list, add, remove, set'
            $e = Invoke-HelpCli @('help', 'rooms', 'add', 'x')
            $e.Exit | Should Be 1
            $e.Out | Should Be (Get-Msg -Key 'help.extraArgs')
            $jr = Invoke-HelpCli @('help', 'nosuch', '--json')
            $jr.Exit | Should Be 1
            $jenv = $jr.Out | ConvertFrom-Json
            $jenv.ok | Should Be $false
            $jenv.code | Should Be 'usage.unknownCommand'
            $jenv.next | Should Be 'kakao help'
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'help --json is one line of JSON on stdout that lists every command and every option of the table' {
        Use-TempHome {
            $r = Invoke-HelpCli @('help', '--json')
            $r.Exit | Should Be 0
            @($r.Out -split "`r?`n").Count | Should Be 1
            $envl = $r.Out | ConvertFrom-Json
            $envl.schemaVersion | Should Be 1
            $envl.ok | Should Be $true
            (@($envl.data.commands | ForEach-Object { $_.name }) -join ',') | Should Be ((Get-KitHelpCommandNames) -join ',')
            foreach ($leaf in (Get-HelpLeaves)) {
                $jc = @($envl.data.commands | Where-Object { $_.name -ceq $leaf.Command.Name })[0]
                $jl = $jc
                if ($null -ne $leaf.Sub) { $jl = @($jc.subcommands | Where-Object { $_.name -ceq $leaf.Sub.Name })[0] }
                (@($jl.options | ForEach-Object { $_.name }) -join ',') | Should Be (@($leaf.Leaf.Options | ForEach-Object { $_.Name }) -join ',')
            }
            $one = Invoke-HelpCli @('help', 'send', '--json')
            $one.Exit | Should Be 0
            @(($one.Out | ConvertFrom-Json).data.commands).Count | Should Be 1
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'the printed overview equals the Messages text: title, every command line and the footers' {
        Use-TempHome {
            $r = Invoke-HelpCli @('help')
            $r.Exit | Should Be 0
            ($r.Out -replace "`r`n", "`n") | Should BeExactly ((@(Get-HelpOverviewLines) -join "`n").Trim())
            $same = Invoke-HelpCli @('--help')
            $same.Out | Should BeExactly $r.Out
            (Invoke-HelpCli @('-h')).Out | Should BeExactly $r.Out
            Test-HomeAbsent | Should Be $true
        }
    }
}
