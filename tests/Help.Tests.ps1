# 계층 도움말과 명령 표(K-075 PR 04, src\lib\Help.ps1). 카카오톡을 건드리지 않는다: 임시 데이터 폴더(KAKAO_KIT_HOME)만 쓰고, 새 프로세스로 도는 명령은 도움말·입문 안내뿐이라 파일을 만들지 않는다.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'Config', 'Log', 'Consent', 'Parse', 'Export', 'Search', 'Status', 'Verify', 'Send', 'InfoCommands', 'OpenCommand', 'ExportCommand', 'ImportCommand', 'SendCommand', 'Help')
. (Join-Path $here '_Load.ps1')

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$script:RouterText = [System.IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), $script:Utf8)
# 라우터의 Test-InfoJsonRequest 만 꺼내 쓴다(kakao.ps1 을 통째로 불러오면 명령이 실행된다).
$script:InfoJsonSource = [regex]::Match($script:RouterText, '(?s)function Test-InfoJsonRequest \{.*?\r?\n\}\r?\n').Value
. ([scriptblock]::Create($script:InfoJsonSource))
# path·uninstall·consent 의 낱말 모양 판정도 라우터의 것을 그대로 꺼내 쓴다(실제 해석 함수가 없는 명령의 "받는 옵션"을 라우터에서 읽는다).
foreach ($fn in 'Get-PathArgShape', 'Test-HumanFlagShape') {
    $src = [regex]::Match($script:RouterText, '(?s)function ' + [regex]::Escape($fn) + ' \{.*?\r?\n\}\r?\n').Value
    if ($src -eq '') { throw ('router function not found: ' + $fn) }
    . ([scriptblock]::Create($src))
}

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

    # 이름이 가리키는 잎(명령 또는 하위 명령) 하나가 주어진 낱말(명령·하위 명령 이름 뒤)을 실제 해석에서 받아들이는가. 실제 해석 함수·라우터의 모양 판정만 쓴다.
    # 해석 함수가 따로 없는 명령(version·status·menu·login·update)은 실제 새 프로세스로 부른다(받아들이는 쪽은 부르지 않는다: status·menu 는 안 건드리는 쪽만 본다).
    function Test-LeafAccepts {
        param([string]$Path, [string[]]$Words = @())
        $w = @($Words)
        try {
            switch ($Path) {
                'open' { $null = ConvertFrom-OpenArgv -Argv $w; return $true }
                'export' { $null = ConvertFrom-ExportArgv -Argv $w; return $true }
                'import' { $null = ConvertFrom-ImportArgv -Argv $w; return $true }
                'send' { $null = ConvertFrom-SendArgv -Argv $w; return $true }
                'read' { $null = ConvertFrom-ReadArgv -Argv $w; return $true }
                'search' { $null = ConvertFrom-SearchArgv -Argv $w; return $true }
                'rooms list' { $null = ConvertFrom-RoomsArgv -Argv (@('list') + $w) -Json $false; return $true }
                'rooms add' { $null = ConvertFrom-RoomsArgv -Argv (@('add') + $w) -Json $false; return $true }
                'rooms remove' { $null = ConvertFrom-RoomsArgv -Argv (@('remove') + $w) -Json $false; return $true }
                'rooms set' { $null = ConvertFrom-RoomsArgv -Argv (@('set') + $w) -Json $false; return $true }
                'path status' { $s = Get-PathArgShape -Argv (@('path', 'status') + $w); return [bool]($s.Valid -and $s.Status) }
                'path add' { $s = Get-PathArgShape -Argv (@('path', 'add') + $w); return [bool]($s.Valid -and $s.Change) }
                'path remove' { $s = Get-PathArgShape -Argv (@('path', 'remove') + $w); return [bool]($s.Valid -and $s.Change) }
                'consent' { return [bool](Test-HumanFlagShape -Argv (@('consent') + $w)) }
                'uninstall' { return [bool](Test-HumanFlagShape -Argv (@('uninstall') + $w)) }
                'help' { return (-not [bool](Get-HelpRequest -Argv (@('help') + $w)).Bad) }
                default { return ((Invoke-HelpCli (@($Path) + $w)).Exit -eq 0) }
            }
        }
        catch { return $false }
    }

    It 'for every command and every subcommand on its own (path, consent, uninstall and rooms remove included, nothing pooled), the table options are exactly the options its real parser accepts, and every other option is refused' {
        $value = @{ '--type' = 'normal'; '--since' = '7d'; '--last' = '5'; '--room' = '방'; '--file' = 'a.txt'; '--attempt-id' = 'a1'; '--limit' = '5'; '--sender' = '이름' }
        # --json 은 라우터가 떼는 낱말이라 이 시험에서는 빼고(Test-InfoJsonRequest 시험이 따로 본다), 나머지 옵션 전부를 후보로 둔다.
        $universe = @('--human', '--type', '--self-only', '--room', '--since', '--last', '--file', '--stdin', '--dry-run', '--yes', '--attempt-id', '--limit', '--non-interactive', '--sender')
        $specs = @(
            @{ Path = 'version'; Process = $true; Variants = @(, @()) },
            @{ Path = 'status'; Process = $true; Variants = @(, @()) },
            @{ Path = 'menu'; Process = $true; Variants = @(, @()) },
            @{ Path = 'login'; Process = $true; Variants = @(, @()) },
            @{ Path = 'update'; Process = $true; Variants = @(, @()) },
            @{ Path = 'help'; Process = $false; Variants = @(, @('--brief')) },
            @{ Path = 'open'; Process = $false; Variants = @(, @('--room', '방', '--human', '--non-interactive')) },
            @{ Path = 'export'; Process = $false; Variants = @(@('방', '--human', '--non-interactive'), @('--room', '방', '--human')) },
            @{ Path = 'import'; Process = $false; Variants = @(@('방', '--file', 'a.txt', '--human'), @('--room', '방', '--file', 'a.txt', '--human')) },
            @{ Path = 'read'; Process = $false; Variants = @(@('방', '--since', '7d', '--last', '5', '--human'), @('--room', '방', '--since', '7d', '--last', '5', '--human')) },
            @{ Path = 'search'; Process = $false; Variants = @(, @('낱말', '--room', '방', '--sender', '이름', '--since', '7d', '--limit', '5', '--human')) },
            @{ Path = 'send'; Process = $false; Variants = @(@('--room', '방', '--file', 'a.txt', '--dry-run', '--yes', '--attempt-id', 'a1', '--human', '--non-interactive'), @('--room', '방', '--stdin', '--dry-run')) },
            @{ Path = 'consent'; Process = $false; Variants = @(, @('--human')) },
            @{ Path = 'uninstall'; Process = $false; Variants = @(, @('--human')) },
            @{ Path = 'home check'; Process = $true; Variants = @(, @()) },
            @{ Path = 'rooms list'; Process = $false; Variants = @(, @()) },
            @{ Path = 'rooms add'; Process = $false; Variants = @(, @('방', '--type', 'normal', '--self-only', '--human')) },
            @{ Path = 'rooms remove'; Process = $false; Variants = @(, @('방', '--human')) },
            @{ Path = 'rooms set'; Process = $false; Variants = @(, @('방', 'aiRead', 'on', '--human')) },
            @{ Path = 'path status'; Process = $false; Variants = @(, @()) },
            @{ Path = 'path add'; Process = $false; Variants = @(, @('--human')) },
            @{ Path = 'path remove'; Process = $false; Variants = @(, @('--human')) }
        )
        # 시험표가 표의 모든 잎을 덮는다(잎이 늘면 여기도 늘려야 한다).
        (@($specs | ForEach-Object { $_.Path } | Sort-Object) -join ',') | Should Be (@((Get-HelpLeaves) | ForEach-Object { $_.Path } | Sort-Object) -join ',')
        Use-TempHome {
            foreach ($spec in $specs) {
                $leaf = @((Get-HelpLeaves) | Where-Object { $_.Path -ceq $spec.Path })[0]
                $table = @($leaf.Leaf.Options | ForEach-Object { [string]$_.Name } | Where-Object { $_ -ne '--json' } | Sort-Object)
                $used = @($spec.Variants | ForEach-Object { $_ } | Where-Object { ([string]$_).StartsWith('--') } | Sort-Object -Unique)
                # 표의 옵션 = 이 잎을 쓰는 올바른 호출들이 쓰는 옵션
                ($spec.Path + ' uses: ' + ($used -join ',')) | Should Be ($spec.Path + ' uses: ' + ($table -join ','))
                $maximal = @()
                foreach ($v in $spec.Variants) {
                    if (@($v).Count -ge $maximal.Count) { $maximal = @($v) }
                    if (-not $spec.Process) { ($spec.Path + ' ' + (@($v) -join ' ') + ' => ' + (Test-LeafAccepts -Path $spec.Path -Words @($v))) | Should Be ($spec.Path + ' ' + (@($v) -join ' ') + ' => True') }
                }
                # 표에 없는 옵션은 실제 해석이 모두 거절한다(받는 옵션이 표보다 많으면 여기서 걸린다).
                foreach ($o in $universe) {
                    if ($o -in $table) { continue }
                    $extra = @($o)
                    if ($value.ContainsKey($o)) { $extra += [string]$value[$o] }
                    ($spec.Path + ' + ' + $o + ' => ' + (Test-LeafAccepts -Path $spec.Path -Words (@($maximal) + $extra))) | Should Be ($spec.Path + ' + ' + $o + ' => False')
                }
            }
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

    It 'the usage lines and examples of every command and subcommand use only the options of that very leaf (and --json or --help), the command level of rooms and path may use the options of its subcommands' {
        $check = {
            param($Name, $Allowed, $Texts)
            foreach ($t in $Texts) {
                $t | Should Match '\Akakao '
                foreach ($tok in ($t -split '[\s\[\]()|]+')) {
                    if ($tok -match '\A--[a-z]') {
                        $ok = ($tok -in $Allowed) -or ($tok -in '--help', '--version', '--stdin')
                        if (-not $ok) { throw ($Name + ': unlisted option ' + $tok + ' in: ' + $t) }
                    }
                }
                # 예시가 알려진 명령으로 시작한다.
                $first = ($t -split ' ')[1]
                if ($first -notmatch '\A[<-]') { (Find-KitHelpCommand -Name $first) | Should Not Be $null }
            }
        }
        foreach ($leaf in (Get-HelpLeaves)) {
            $allowed = @($leaf.Leaf.Options | ForEach-Object { [string]$_.Name })
            & $check $leaf.Path $allowed (@($leaf.Leaf.Usage) + @($leaf.Leaf.Examples))
        }
        foreach ($c in (Get-KitHelpTable)) {
            $allowed = @(@($c.Options) + @($c.Subs | ForEach-Object { $_.Options }) | ForEach-Object { [string]$_.Name })
            & $check $c.Name $allowed (@($c.Usage) + @($c.Examples))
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

    It 'Test-InfoJsonRequest reads the command name with the router letter case rule (path, version, help and uninstall in any case; rooms, read, search and status lowercase only), and sub-command words stay lowercase only' {
        foreach ($c in 'path', 'Path', 'PATH', 'pAtH') { (Test-InfoJsonRequest -Argv @($c, 'status', '--json')) | Should Be $true }
        foreach ($c in 'version', 'Version', 'VERSION') { (Test-InfoJsonRequest -Argv @($c, '--json')) | Should Be $true }
        foreach ($c in 'help', 'Help', 'HELP') { (Test-InfoJsonRequest -Argv @($c, '--json')) | Should Be $true }
        foreach ($c in 'uninstall', 'Uninstall', 'UNINSTALL') { (Test-InfoJsonRequest -Argv @($c, '--json')) | Should Be $true }
        foreach ($c in 'open', 'Open', 'export', 'Export', 'consent', 'Consent', 'login', 'Login', 'update', 'Update') { (Test-InfoJsonRequest -Argv @($c, '--json')) | Should Be $true }
        foreach ($c in 'Status', 'STATUS', 'Read', 'Search') { (Test-InfoJsonRequest -Argv @($c, '--json')) | Should Be $false }
        (Test-InfoJsonRequest -Argv @('Rooms', 'list', '--json')) | Should Be $false
        (Test-InfoJsonRequest -Argv @('rooms', 'LIST', '--json')) | Should Be $false
        (Test-InfoJsonRequest -Argv @('path', 'STATUS', '--json')) | Should Be $false
        (Test-InfoJsonRequest -Argv @('Path', 'Status', '--json')) | Should Be $false
        (Test-InfoJsonRequest -Argv @('--VERSION', '--json')) | Should Be $false
    }

    It 'a capitalised command name with --json is still one line of JSON on stdout (Version, HELP and UNINSTALL read only; path is in Cli.Tests with a fake registry part)' {
        Use-TempHome {
            foreach ($line in 'Version --json', 'VERSION --json', 'HELP --json', 'Help rooms --json', 'Uninstall --json', 'UNINSTALL --json') {
                $r = Invoke-HelpCli @($line -split ' ')
                $line + ' => ' + $r.Exit | Should Be ($line + ' => 0')
                $r.Err | Should BeNullOrEmpty
                $r.Out | Should Match '\A\{[^\r\n]+\}\z'
                ($r.Out | ConvertFrom-Json).ok | Should Be $true
            }
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'consent and human-only notes come from the Consent.ps1 decisions, and exactly import, rooms add|remove|set and path add|remove are human-only' {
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
        ($humanOnly -join ',') | Should Be 'rooms add,rooms remove,rooms set,import,path add,path remove'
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
            @{ Argv = @('help', '--brief'); Kind = 'help'; Topic = ''; Json = $true; Bad = $false },
            @{ Argv = @('help', '--brief', '--json'); Kind = 'help'; Topic = ''; Json = $true; Bad = $false },
            @{ Argv = @('help', '--json', '--brief'); Kind = 'help'; Topic = ''; Json = $true; Bad = $false },
            @{ Argv = @('help', 'rooms', '--brief'); Kind = 'help'; Topic = 'rooms'; Json = $true; Bad = $true },
            @{ Argv = @('help', '--brief', '--brief'); Kind = 'help'; Topic = ''; Json = $true; Bad = $true },
            @{ Argv = @('help', '--bogus'); Kind = 'help'; Topic = ''; Json = $false; Bad = $true },
            @{ Argv = @('help', 'a', 'b', 'c'); Kind = 'help'; Topic = 'a b c'; Json = $false; Bad = $true },
            @{ Argv = @('send', '--help'); Kind = 'flag'; Topic = 'send'; Json = $false; Bad = $false },
            @{ Argv = @('rooms', 'add', '방', '--help', '--json'); Kind = 'flag'; Topic = 'rooms add'; Json = $true; Bad = $false },
            @{ Argv = @('rooms', 'nosuch', '-h'); Kind = 'flag'; Topic = 'rooms'; Json = $false; Bad = $true; Reason = 'sub' },
            @{ Argv = @('path', 'nosuch', '--help'); Kind = 'flag'; Topic = 'path'; Json = $false; Bad = $true; Reason = 'sub' },
            @{ Argv = @('send', '--bogus', '--help'); Kind = 'flag'; Topic = 'send'; Json = $false; Bad = $true; Reason = 'option' },
            @{ Argv = @('rooms', 'list', '--bogus', '-h'); Kind = 'flag'; Topic = 'rooms list'; Json = $false; Bad = $true; Reason = 'option' },
            @{ Argv = @('rooms', '--bogus', '-h'); Kind = 'flag'; Topic = 'rooms'; Json = $false; Bad = $true; Reason = 'option' },
            @{ Argv = @('status', '--human', '--help'); Kind = 'flag'; Topic = 'status'; Json = $false; Bad = $true; Reason = 'option' },
            @{ Argv = @('version', '--version', '-h'); Kind = 'flag'; Topic = 'version'; Json = $false; Bad = $true; Reason = 'option' },
            @{ Argv = @('read', '방', '--last', '5', '--since', '7d', '--help'); Kind = 'flag'; Topic = 'read'; Json = $false; Bad = $false },
            @{ Argv = @('rooms', 'add', '방', '--type', '--help'); Kind = 'flag'; Topic = 'rooms add'; Json = $false; Bad = $false },
            @{ Argv = @('send', '--json', '-h'); Kind = 'flag'; Topic = 'send'; Json = $true; Bad = $false },
            @{ Argv = @('Path', 'status', '-h'); Kind = 'flag'; Topic = 'path status'; Json = $false; Bad = $false },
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
            if ($c.ContainsKey('Reason')) { [string]$r.BadReason | Should Be $c.Reason }
        }
    }

    It 'Resolve-HelpTopic is strict for kakao help (unknown command, unknown subcommand, extra word) and forgiving for <command> --help' {
        (Resolve-HelpTopic -Topic @() -Strict).Ok | Should Be $true
        (Resolve-HelpTopic -Topic @('rooms', 'add') -Strict).Sub.Name | Should BeExactly 'add'
        (Resolve-HelpTopic -Topic @('nosuch') -Strict).Error | Should Be 'unknownTopic'
        $s = Resolve-HelpTopic -Topic @('rooms', 'nosuch') -Strict
        $s.Error | Should Be 'unknownSub'
        $s.SubNames | Should Be 'list, add, remove, set'
        # 모르는 하위 명령을 친 글자는 결과에 아예 없다(표의 이름만 있다).
        (@($s.Values | ForEach-Object { [string]$_ }) -join '|').Contains('nosuch') | Should Be $false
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

    It 'only the send topic page says that the one-matching-message note is not a confirmation' {
        $note = Get-Msg -Key 'help.send.evidence'
        $note | Should Match 'data\.unconfirmedEvidence'
        @(Get-HelpTopicLines -Command (Find-KitHelpCommand -Name 'send')) -ccontains $note | Should Be $true
        foreach ($c in @(Get-KitHelpTable | Where-Object { $_.Name -cne 'send' })) {
            @(Get-HelpTopicLines -Command $c) -ccontains $note | Should Be $false
        }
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
            # 입문 안내 제목은 맨 위이거나, 상태 블록(6줄, K-117 묶음 4)이 있으면 그 바로 아래다.
            $titleIdx = [array]::IndexOf($lines, (Get-Msg -Key 'intro.title' -FormatArgs @(Get-KitVersion)))
            ($titleIdx -eq 0 -or $titleIdx -eq 6) | Should Be $true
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
            # 친 글자(stauts)는 화면에 되풀이하지 않는다. 고정 후보(비슷한 명령 status)만 보인다.
            $r.Out.Contains('stauts') | Should Be $false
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
            $s.Out.Contains('nosuch') | Should Be $false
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

    It 'typed words are never printed: unknown command, help topic, help subcommand and the flag forms show only fixed names, on screen and in JSON, with no file and no log' {
        Use-TempHome {
            foreach ($word in 'zq7Secret', '비밀방이름', 'stauts') {
                $rows = @(
                    @($word), @($word, '--help'), @($word, '-h', '--json'), @('help', $word), @('help', $word, '--json'), @('help', 'rooms', $word), @('help', 'rooms', $word, '--json'),
                    @('rooms', $word, '-h'), @('rooms', $word, '-h', '--json'), @('path', $word, '--help'), @('send', '--room', $word, '--bogus', '--help'), @('send', '--room', $word, '--bogus', '--help', '--json')
                )
                foreach ($row in $rows) {
                    $r = Invoke-HelpCli $row
                    ($row -join ' ') + ' => ' + $r.Exit | Should Be (($row -join ' ') + ' => 1')
                    $r.Err | Should BeNullOrEmpty
                    ($row -join ' ') + ' => ' + $r.Out.Contains($word) | Should Be (($row -join ' ') + ' => False')
                    if ($row -contains '--json' -and $row[0] -ceq 'help') {
                        $env1 = $r.Out | ConvertFrom-Json
                        $env1.ok | Should Be $false
                        $env1.data | Should Be $null
                        ([string]$env1.error).Contains($word) | Should Be $false
                    }
                }
            }
            # 고정 후보는 그대로 보인다(비슷한 명령과 하위 명령 목록).
            (Invoke-HelpCli @('stauts')).Out | Should Match ([regex]::Escape((Get-Msg -Key 'error.didYouMean' -FormatArgs @('status'))))
            (Invoke-HelpCli @('rooms', 'zq7Secret', '-h')).Out | Should Match 'list, add, remove, set'
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'a call with --help or -h still stops with exit 1 first when it also has an unknown subcommand or option (command shape comes first), and shows the help when everything is known' {
        Use-TempHome {
            $bad = @(
                'send --bogus --help', 'rooms nosuch -h', 'rooms list --bogus -h', 'rooms add --type normal --bogus --help', 'read 방 --nope -h', 'export --bogus -h',
                'open --room 방 --stdin --help', 'search 낱말 --last 7 -h', 'status --human --help', 'version --version -h', 'path nosuch --help', 'path status --human -h',
                'uninstall --bogus --help', 'consent --yes -h', 'login --x -h', 'update --x -h', 'menu --x -h', 'help --bogus --help'
            )
            foreach ($line in $bad) {
                $r = Invoke-HelpCli @($line -split ' ')
                $line + ' => ' + $r.Exit | Should Be ($line + ' => 1')
                $r.Err | Should BeNullOrEmpty
                $r.Out | Should Not Match '(?m)^kakao [a-z]+( [a-z]+)?: '
            }
            $j = Invoke-HelpCli @('send', '--bogus', '--help', '--json')
            $j.Exit | Should Be 1
            $jenv = $j.Out | ConvertFrom-Json
            $jenv.ok | Should Be $false
            $jenv.code | Should Be 'usage.invalid'
            $good = @('send --room 방 --file a.txt --attempt-id a1 --help', 'rooms add 방 --type normal --self-only --human -h', 'rooms --json -h', 'read 방 --last 5 --since 7d --help', 'status --json --help', 'uninstall --human --help', 'path remove --human -h', 'send --json -h', 'rooms list --help --json', 'search 낱말 --sender 이름 --since 7d --help')
            foreach ($line in $good) {
                $r = Invoke-HelpCli @($line -split ' ')
                $line + ' => ' + $r.Exit | Should Be ($line + ' => 0')
            }
            Test-HomeAbsent | Should Be $true
        }
    }

    It 'path is read like the other commands: any letter case works (only rooms, read, search and status are lowercase only, exactly the router list), and the shape check is unchanged' {
        $m = [regex]::Match($script:RouterText, "\{ \`$_ -cin ((?:'\w+'(?:,\s*)?)+)\s*\}")
        $m.Success | Should Be $true
        $router = @([regex]::Matches($m.Groups[1].Value, "'(\w+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $table = @((Get-KitHelpTable) | Where-Object { $_.CaseSensitive } | ForEach-Object { [string]$_.Name } | Sort-Object)
        ($table -join ',') | Should Be ($router -join ',')
        (Find-KitHelpCommand -Name 'path').Name | Should BeExactly 'path'
        foreach ($n in 'Path', 'PATH', 'pAtH') { (Find-KitHelpCommand -Name $n).Name | Should BeExactly 'path' }
        $q = Get-HelpRequest -Argv @('Path', 'status', '-h')
        $q.Kind | Should Be 'flag'
        $q.Bad | Should Be $false
        (@($q.Topic) -join ' ') | Should BeExactly 'path status'
        # path 의 하위 명령 이름은 처음부터 소문자만이다(라우터의 Get-PathArgShape 와 같다).
        (Get-HelpRequest -Argv @('path', 'Status', '-h')).BadReason | Should Be 'sub'
        Use-TempHome {
            foreach ($line in 'Path status -h', 'PATH add --human --help') {
                $r = Invoke-HelpCli @($line -split ' ')
                $line + ' => ' + $r.Exit | Should Be ($line + ' => 0')
                $r.Out | Should Match '(?m)^kakao path (status|add): '
            }
            $r = Invoke-HelpCli @('Rooms', 'list', '-h')
            $r.Exit | Should Be 1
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

    It 'help --brief gives only names and one-line summaries (a small part of the full output); the full help --json and help <command> --json keep their shape and fields' {
        $full = ConvertTo-Json -InputObject (Get-HelpJsonData) -Depth 10 -Compress
        $brief = Get-HelpBriefData
        $bj = ConvertTo-Json -InputObject $brief -Depth 10 -Compress
        ($brief.Keys -join ',') | Should Be 'kitVersion,brief,commands'
        $brief.brief | Should Be $true
        @($brief.commands).Count | Should Be (Get-KitHelpTable).Count
        foreach ($c in @($brief.commands)) {
            ($c.Keys -join ',') | Should Be 'path,name,aliases,summary,subcommands'
            foreach ($s in @($c.subcommands)) { ($s.Keys -join ',') | Should Be 'path,name,aliases,summary' }
        }
        $rooms = @($brief.commands | Where-Object { $_.name -eq 'rooms' })[0]
        @($rooms.subcommands).Count | Should Be 4
        $rooms.summary | Should BeExactly (Get-Msg -Key 'help.cmd.rooms')
        $bj.Length * 3 | Should BeLessThan $full.Length
        # 기존 출력은 그대로: 맨 위 필드와 명령 한 개의 필드가 전과 같다.
        ((Get-HelpJsonData).Keys -join ',') | Should Be 'kitVersion,commands,globalOptions,glossary,permissions'
        ((Get-HelpJsonData).commands[0].Keys -join ',') | Should Be 'path,name,aliases,summary,usage,options,examples,consentRequired,consentRequiredWith,humanOnly,subcommands'
    }

    It 'kakao help --brief (with or without --json) prints one JSON line, exit 0, no file or folder; with a topic or twice it is a usage error (exit 1); the other help forms are as before' {
        Use-TempHome {
            foreach ($row in @(@('help', '--brief'), @('help', '--brief', '--json'), @('help', '--json', '--brief'))) {
                $r = Invoke-HelpCli $row
                $r.Exit | Should Be 0
                $r.Out | Should Not Match '\n'
                $e = $r.Out | ConvertFrom-Json
                $e.ok | Should Be $true
                $e.data.brief | Should Be $true
                @($e.data.commands | Where-Object { $_.name -eq 'send' }).Count | Should Be 1
                @($e.data.commands)[0].PSObject.Properties.Name -contains 'usage' | Should Be $false
            }
            foreach ($bad in @(@('help', 'rooms', '--brief'), @('help', '--brief', '--brief'), @('help', '--json', '--brief', '--brief'))) {
                $r = Invoke-HelpCli $bad
                $r.Exit | Should Be 1
                $r.Out | Should Not Match '\n'
                $e = $r.Out | ConvertFrom-Json
                $e.ok | Should Be $false
                $e.code | Should Be 'usage.invalid'
            }
            # 기준판(1.10.11 의 help --json 출력)과 값까지 비교한다(실행 위치에 따라 달라지는 명령 앞부분 .\kakao.cmd 는 kakao 로 맞춘다). 예외는 버전값과 help 항목의 사용법·옵션·예시, 그 뒤에 새로 더한 import 명령, search 의 --sender·--since, 사실에 맞게 고친 read 의 --since 설명 한 줄뿐이다.
            $baseline = ([System.IO.File]::ReadAllText((Join-Path $here 'fixtures\help-json-1.10.11.json'), $script:Utf8).Replace('.\\kakao.cmd', 'kakao') | ConvertFrom-Json).data
            $full = Invoke-HelpCli @('help', '--json')
            $full.Exit | Should Be 0
            $cur = ($full.Out.Replace('.\\kakao.cmd', 'kakao') | ConvertFrom-Json).data
            function Get-HelpComparable($d) {
                $d.kitVersion = ''
                foreach ($c in @($d.commands | Where-Object { $_.name -eq 'help' })) { $c.usage = $null; $c.options = $null; $c.examples = $null }
                ConvertTo-Json -InputObject $d -Depth 20 -Compress
            }
            $baseHelp = @($baseline.commands | Where-Object { $_.name -eq 'help' })[0]
            $curHelp = @($cur.commands | Where-Object { $_.name -eq 'help' })[0]
            foreach ($u in @($baseHelp.usage)) { @($curHelp.usage) -contains $u | Should Be $true }
            foreach ($u in @($baseHelp.examples)) { @($curHelp.examples) -contains $u | Should Be $true }
            @($curHelp.options | Where-Object { $_.name -eq '--json' }).Count | Should Be 1
            @($curHelp.options | ForEach-Object { $_.name }) -join ',' | Should Be '--json,--brief'
            @($cur.commands | Where-Object { $_.name -ceq 'import' }).Count | Should Be 1
            $cur.commands = @($cur.commands | Where-Object { $_.name -cne 'import' })
            # search 에 더한 것은 옵션 둘과 사용법의 그 자리뿐이다: 정확히 그것만 떼고 나머지는 기준판과 같아야 한다.
            $curSearch = @($cur.commands | Where-Object { $_.name -ceq 'search' })[0]
            (@($curSearch.options | ForEach-Object { $_.name }) -join ',') | Should Be '--room,--sender,--since,--limit,--human,--json'
            $curSearch.options = @($curSearch.options | Where-Object { @('--sender', '--since') -cnotcontains $_.name })
            (@($curSearch.usage) -join "`n") | Should Match ([regex]::Escape(' [--sender <이름>] [--since 7d|12h]'))
            $curSearch.usage = @($curSearch.usage | ForEach-Object { $_.Replace(' [--sender <이름>] [--since 7d|12h]', '') })
            # read 의 --since 설명은 위쪽 끝이 없다는 것을 밝히도록 고쳤다: 새 문구를 글자 그대로 확인한 뒤 그 한 줄만 기준판 값으로 놓고 견준다.
            $curSince = @(@($cur.commands | Where-Object { $_.name -ceq 'read' })[0].options | Where-Object { $_.name -ceq '--since' })[0]
            $curSince.summary | Should BeExactly '지금에서 이 기간만큼 거슬러 올라간 때부터의 대화만 읽습니다(시각이 지금보다 뒤인 것도 포함). 7d(7일), 12h(12시간) 꼴입니다.'
            $curSince.summary = '이 기간 안의 대화만 읽습니다. 7d(7일), 12h(12시간) 꼴입니다.'
            $curText = Get-HelpComparable $cur
            $baseText = Get-HelpComparable $baseline
            $curText | Should BeExactly $baseText
            $part = Invoke-HelpCli @('help', 'send', '--json')
            $partData = ($part.Out.Replace('.\\kakao.cmd', 'kakao') | ConvertFrom-Json).data
            @($partData.commands).Count | Should Be 1
            (ConvertTo-Json -InputObject $partData.commands[0] -Depth 20 -Compress) | Should BeExactly (ConvertTo-Json -InputObject @($baseline.commands | Where-Object { $_.name -eq 'send' })[0] -Depth 20 -Compress)
            Test-HomeAbsent | Should Be $true
        }
    }
}
