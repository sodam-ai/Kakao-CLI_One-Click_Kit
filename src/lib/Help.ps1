# 계층 도움말과 명령 표(K-075 PR 04). 이 파일은 순수 함수만 둔다: 카카오톡·설정·기록·파일을 건드리지 않고, 화면에 직접 쓰지도 않는다(줄 목록을 돌려준다).
# 명령 표($script:KitHelpCommands)가 "명령 이름의 단 하나의 출처"다: 라우터(kakao.ps1)의 모르는 명령 판정, kakao help·도움말 옵션·kakao help --json 이 모두 이 표에서 나온다.
# 옵션·명령의 한 줄 설명은 Messages.ko.ps1 의 열쇠(Key)로만 적는다(공용 풀이 한 곳: --human·--json·--dry-run·시도 번호·권한 4개는 같은 열쇠를 어느 명령에서나 쓴다).
# 새 명령·옵션을 만들면 여기에 적어야 하고, 설명 열쇠가 없거나 비면 시험(Help.Tests.ps1)이 실패한다.
# 동의가 필요한가·사람 전용인가는 표에 값을 따로 적지 않고 Consent.ps1 의 판정(Test-ConsentRequiredFor·Get-HumanOnlyNext)에서 읽는다(시험이 표의 Probe 와 맞는지 본다).

# 옵션 하나. Value 가 비어 있으면 깃발(flag), 있으면 값을 받는 옵션(value)이다. Key 는 한 줄 설명의 Messages 열쇠.
function New-HelpOpt {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Key,
        [string]$Value = '',
        [string[]]$Aliases = @()
    )
    $kind = 'flag'
    if ($Value -ne '') { $kind = 'value' }
    return @{ Name = $Name; Key = $Key; Value = $Value; Aliases = @($Aliases); Kind = $kind }
}

# 하위 명령(또는 하위 명령이 없는 명령 자신)의 모양. Probe 는 동의·사람 전용 판정에 쓰는 대표 인자다.
function New-HelpLeaf {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string[]]$Usage,
        [object[]]$Options = @(),
        [Parameter(Mandatory)][string[]]$Examples,
        [string[]]$Probe = @()
    )
    return @{ Name = $Name; Key = $Key; Usage = @($Usage); Options = @($Options); Examples = @($Examples); Probe = @($Probe); Subs = @(); Aliases = @(); CaseSensitive = $true }
}

function New-HelpCmd {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][string[]]$Usage,
        [object[]]$Options = @(),
        [Parameter(Mandatory)][string[]]$Examples,
        [object[]]$Subs = @(),
        [string[]]$Aliases = @(),
        [switch]$CaseSensitive
    )
    return @{ Name = $Name; Key = $Key; Usage = @($Usage); Options = @($Options); Examples = @($Examples); Probe = @($Name); Subs = @($Subs); Aliases = @($Aliases); CaseSensitive = [bool]$CaseSensitive }
}

$script:HelpOptJson = New-HelpOpt -Name '--json' -Key 'help.opt.json'
$script:HelpOptHuman = New-HelpOpt -Name '--human' -Key 'help.opt.human'
$script:HelpOptDryRun = New-HelpOpt -Name '--dry-run' -Key 'help.opt.dryRun'
$script:HelpOptAttemptId = New-HelpOpt -Name '--attempt-id' -Key 'help.opt.attemptId' -Value '<번호>'
$script:HelpOptNonInteractive = New-HelpOpt -Name '--non-interactive' -Key 'help.opt.nonInteractive'
$script:HelpPermissions = @('aiRead', 'aiSend', 'canSend', 'noDraft')

# 명령 표. 순서가 kakao help 에 보이는 순서다. rooms·read·search·status 는 소문자만 알아듣고 나머지는 대소문자를 가리지 않는다(라우터와 같은 규칙).
$script:KitHelpCommands = @(
    (New-HelpCmd -Name 'version' -Key 'help.cmd.version' -Aliases @('--version') `
            -Usage @('kakao version [--json]') -Options @($script:HelpOptJson) `
            -Examples @('kakao version', 'kakao version --json', 'kakao --version')),
    (New-HelpCmd -Name 'status' -Key 'help.cmd.status' -CaseSensitive `
            -Usage @('kakao status [--json]') -Options @($script:HelpOptJson) `
            -Examples @('kakao status', 'kakao status --json')),
    (New-HelpCmd -Name 'home' -Key 'help.cmd.home' `
            -Usage @('kakao home check [--json]') -Examples @('kakao home check', 'kakao home check --json') `
            -Subs @(
            (New-HelpLeaf -Name 'check' -Key 'help.sub.home.check' -Probe @('home', 'check') `
                    -Usage @('kakao home check [--json]') -Options @($script:HelpOptJson) `
                    -Examples @('kakao home check', 'kakao home check --json'))
        )),
    (New-HelpCmd -Name 'rooms' -Key 'help.cmd.rooms' -CaseSensitive `
            -Usage @('kakao rooms list [--json]') -Examples @('kakao rooms list', 'kakao rooms list --json') `
            -Subs @(
            (New-HelpLeaf -Name 'list' -Key 'help.sub.rooms.list' -Probe @('rooms', 'list') `
                    -Usage @('kakao rooms list [--json]') -Options @($script:HelpOptJson) `
                    -Examples @('kakao rooms list', 'kakao rooms list --json')),
            (New-HelpLeaf -Name 'add' -Key 'help.sub.rooms.add' -Probe @('rooms', 'add') `
                    -Usage @('kakao rooms add <방> --type <open|self|normal> [--self-only] --human') `
                    -Options @((New-HelpOpt -Name '--type' -Key 'help.opt.type' -Value '<open|self|normal>'), (New-HelpOpt -Name '--self-only' -Key 'help.opt.selfOnly'), $script:HelpOptHuman) `
                    -Examples @('kakao rooms add 예시방 --type normal --human')),
            (New-HelpLeaf -Name 'remove' -Key 'help.sub.rooms.remove' -Probe @('rooms', 'remove') `
                    -Usage @('kakao rooms remove <방> --human') -Options @($script:HelpOptHuman) `
                    -Examples @('kakao rooms remove 예시방 --human')),
            (New-HelpLeaf -Name 'set' -Key 'help.sub.rooms.set' -Probe @('rooms', 'set') `
                    -Usage @('kakao rooms set <방> <aiRead|aiSend|canSend|noDraft> <on|off> --human') -Options @($script:HelpOptHuman) `
                    -Examples @('kakao rooms set 예시방 aiRead on --human'))
        )),
    (New-HelpCmd -Name 'open' -Key 'help.cmd.open' `
            -Usage @('kakao open --room <방> [--human] [--non-interactive] [--json]') `
            -Options @((New-HelpOpt -Name '--room' -Key 'help.opt.room.open' -Value '<방>'), $script:HelpOptHuman, $script:HelpOptNonInteractive, $script:HelpOptJson) `
            -Examples @('kakao open --room 예시방', 'kakao open --room 예시방 --json')),
    (New-HelpCmd -Name 'export' -Key 'help.cmd.export' `
            -Usage @('kakao export (<방> | --room <방>) [--human] [--non-interactive] [--json]') -Options @((New-HelpOpt -Name '--room' -Key 'help.opt.room.positional' -Value '<방>'), $script:HelpOptHuman, $script:HelpOptNonInteractive, $script:HelpOptJson) `
            -Examples @('kakao export 예시방 --human', 'kakao export 예시방 --json')),
    (New-HelpCmd -Name 'import' -Key 'help.cmd.import' `
            -Usage @('kakao import (<방> | --room <방>) --file <파일> --human') `
            -Options @((New-HelpOpt -Name '--room' -Key 'help.opt.room.positional' -Value '<방>'), (New-HelpOpt -Name '--file' -Key 'help.opt.importFile' -Value '<파일>'), $script:HelpOptHuman) `
            -Examples @('kakao import 예시방 --file 대화.txt --human')),
    (New-HelpCmd -Name 'read' -Key 'help.cmd.read' -CaseSensitive `
            -Usage @('kakao read (<방> | --room <방>) [--since 7d|12h] [--last N] [--human] [--json]') `
            -Options @((New-HelpOpt -Name '--room' -Key 'help.opt.room.positional' -Value '<방>'), (New-HelpOpt -Name '--since' -Key 'help.opt.since' -Value '<7d|12h>'), (New-HelpOpt -Name '--last' -Key 'help.opt.last' -Value '<N>'), $script:HelpOptHuman, $script:HelpOptJson) `
            -Examples @('kakao read 예시방 --last 20 --human', 'kakao read 예시방 --since 7d --json')),
    (New-HelpCmd -Name 'search' -Key 'help.cmd.search' -CaseSensitive `
            -Usage @('kakao search <낱말> [--room <방>] [--sender <이름>] [--since 7d|12h] [--limit N] [--human] [--json]') `
            -Options @((New-HelpOpt -Name '--room' -Key 'help.opt.room.search' -Value '<방>'), (New-HelpOpt -Name '--sender' -Key 'help.opt.sender' -Value '<이름>'), (New-HelpOpt -Name '--since' -Key 'help.opt.since.search' -Value '<7d|12h>'), (New-HelpOpt -Name '--limit' -Key 'help.opt.limit' -Value '<N>'), $script:HelpOptHuman, $script:HelpOptJson) `
            -Examples @('kakao search 낱말 --room 예시방 --human', 'kakao search 낱말 --limit 50 --json')),
    (New-HelpCmd -Name 'send' -Key 'help.cmd.send' `
            -Usage @('kakao send --room <방> (--file <파일> | --stdin) [--dry-run] [--yes] [--attempt-id <번호>] [--human] [--non-interactive] [--json]', 'kakao send resolve --room <방> --human') `
            -Options @($script:HelpOptJson, (New-HelpOpt -Name '--room' -Key 'help.opt.room.send' -Value '<방>'), (New-HelpOpt -Name '--file' -Key 'help.opt.file' -Value '<파일>'), (New-HelpOpt -Name '--stdin' -Key 'help.opt.stdin'), $script:HelpOptDryRun, (New-HelpOpt -Name '--yes' -Key 'help.opt.yes'), $script:HelpOptAttemptId, $script:HelpOptHuman, $script:HelpOptNonInteractive) `
            -Examples @('kakao send --room 예시방 --file 글.txt --dry-run', 'kakao send --room 예시방 --file 글.txt --attempt-id try-001 --yes --json', 'kakao send resolve --room 예시방 --human')),
    (New-HelpCmd -Name 'consent' -Key 'help.cmd.consent' `
            -Usage @('kakao consent [status] [--json]', 'kakao consent --human') -Options @($script:HelpOptJson, $script:HelpOptHuman) `
            -Examples @('kakao consent', 'kakao consent status --json', 'kakao consent --human')),
    (New-HelpCmd -Name 'menu' -Key 'help.cmd.menu' `
            -Usage @('kakao menu') -Examples @('kakao menu')),
    (New-HelpCmd -Name 'uninstall' -Key 'help.cmd.uninstall' `
            -Usage @('kakao uninstall [--json]', 'kakao uninstall --human') -Options @($script:HelpOptJson, $script:HelpOptHuman) `
            -Examples @('kakao uninstall', 'kakao uninstall --json', 'kakao uninstall --human')),
    (New-HelpCmd -Name 'path' -Key 'help.cmd.path' `
            -Usage @('kakao path status [--json]') -Examples @('kakao path status', 'kakao path add --human') `
            -Subs @(
            (New-HelpLeaf -Name 'status' -Key 'help.sub.path.status' -Probe @('path', 'status') `
                    -Usage @('kakao path status [--json]') -Options @($script:HelpOptJson) `
                    -Examples @('kakao path status', 'kakao path status --json')),
            (New-HelpLeaf -Name 'add' -Key 'help.sub.path.add' -Probe @('path', 'add') `
                    -Usage @('kakao path add --human') -Options @($script:HelpOptHuman) `
                    -Examples @('kakao path add --human')),
            (New-HelpLeaf -Name 'remove' -Key 'help.sub.path.remove' -Probe @('path', 'remove') `
                    -Usage @('kakao path remove --human') -Options @($script:HelpOptHuman) `
                    -Examples @('kakao path remove --human'))
        )),
    (New-HelpCmd -Name 'login' -Key 'help.cmd.login' `
            -Usage @('kakao login [--json]') -Options @($script:HelpOptJson) -Examples @('kakao login', 'kakao login --json')),
    (New-HelpCmd -Name 'update' -Key 'help.cmd.update' `
            -Usage @('kakao update [--json]') -Options @($script:HelpOptJson) -Examples @('kakao update', 'kakao update --json')),
    (New-HelpCmd -Name 'help' -Key 'help.cmd.help' -Aliases @('--help', '-h') `
            -Usage @('kakao help [<명령> [<하위 명령>]] [--json]', 'kakao <명령> --help', 'kakao help --brief [--json]') -Options @($script:HelpOptJson, (New-HelpOpt -Name '--brief' -Key 'help.opt.brief')) `
            -Examples @('kakao help', 'kakao help rooms add', 'kakao help --json', 'kakao send --help', 'kakao help --brief --json', 'kakao help --brief'))
)

# 어느 명령 뒤에든 붙일 수 있는 공통 옵션(명령 표의 옵션과는 따로 둔다: 아무것도 실행하지 않고 도움말만 보인다).
$script:KitHelpGlobalOptions = @((New-HelpOpt -Name '--help' -Key 'help.global.help' -Aliases @('-h')))

function Get-KitHelpTable { return @($script:KitHelpCommands) }

# 이름으로 명령 하나를 찾는다. 이름은 명령마다 정한 대소문자 규칙을 따르고, 다른 이름(--version·--help·-h)은 글자 그대로만 맞는다.
function Find-KitHelpCommand {
    param([AllowNull()][string]$Name, [object[]]$Table = $script:KitHelpCommands)
    if ([string]::IsNullOrEmpty($Name)) { return $null }
    foreach ($c in $Table) {
        if ($c.CaseSensitive) { if ($Name -ceq $c.Name) { return $c } }
        elseif ($Name -ieq $c.Name) { return $c }
        foreach ($a in $c.Aliases) { if ($Name -ceq $a) { return $c } }
    }
    return $null
}

function Find-KitHelpSub {
    param($Command, [AllowNull()][string]$Name)
    if ($null -eq $Command -or [string]::IsNullOrEmpty($Name)) { return $null }
    foreach ($s in $Command.Subs) { if ($Name -ceq $s.Name) { return $s } }
    return $null
}

# 명령 이름 목록(kakao help 에 보이는 순서). 알 수 없는 명령 문구의 "쓸 수 있는 명령"이 이 목록이다.
function Get-KitHelpCommandNames {
    param([object[]]$Table = $script:KitHelpCommands)
    return @($Table | ForEach-Object { [string]$_.Name })
}

# 글자 편집 거리(바꾸기·넣기·빼기 한 번이 1).
function Get-HelpEditDistance {
    param([string]$A, [string]$B)
    $n = $A.Length
    $m = $B.Length
    $prev = New-Object 'int[]' ($m + 1)
    $cur = New-Object 'int[]' ($m + 1)
    for ($j = 0; $j -le $m; $j++) { $prev[$j] = $j }
    for ($i = 1; $i -le $n; $i++) {
        $cur[0] = $i
        for ($j = 1; $j -le $m; $j++) {
            $cost = 1
            if ($A[$i - 1] -ceq $B[$j - 1]) { $cost = 0 }
            $cur[$j] = [Math]::Min([Math]::Min($cur[$j - 1] + 1, $prev[$j] + 1), $prev[$j - 1] + $cost)
        }
        $t = $prev; $prev = $cur; $cur = $t
    }
    return [int]$prev[$m]
}

# "비슷한 명령" 제안: 소문자로 맞춰 편집 거리가 가깝거나(이름이 4글자 이상이면 2, 아니면 1) 앞부분이 같은 이름을 가까운 순서로 최대 Max 개 돌려준다.
# 대소문자만 틀린 경우(예: Rooms)도 거리 0 이라 첫 제안이 된다. 입력한 글자는 판정에만 쓰고, 화면·JSON·파일·기록 어디에도 되풀이하지 않는다(돌려주는 것은 표에 있는 이름뿐이다).
function Get-KitSimilarCommands {
    param([AllowNull()][string]$Name, [int]$Max = 3, [object[]]$Table = $script:KitHelpCommands)
    $typed = ([string]$Name).ToLowerInvariant()
    if ($typed.Length -eq 0) { return @() }
    $found = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $order = 0
    foreach ($c in $Table) {
        foreach ($cand in (@([string]$c.Name) + @($c.Aliases))) {
            $order++
            $lc = $cand.ToLowerInvariant()
            $limit = 1
            if ($lc.Length -ge 4) { $limit = 2 }
            $d = Get-HelpEditDistance -A $typed -B $lc
            $prefix = ($typed.Length -ge 2 -and $lc.StartsWith($typed, [System.StringComparison]::Ordinal))
            if (($d -le $limit -or $prefix) -and -not $seen.ContainsKey($cand)) {
                $seen[$cand] = $true
                $score = $d
                if ($prefix -and $d -gt $limit) { $score = $limit + 1 }
                [void]$found.Add([pscustomobject]@{ Name = $cand; Score = $score; Order = $order })
            }
        }
    }
    return @($found | Sort-Object -Property Score, Order | Select-Object -First $Max | ForEach-Object { [string]$_.Name })
}

# 도움말 요청인가(순수 판정. 아무것도 읽거나 쓰지 않는다).
#  Kind 'help' : kakao help [<명령> [<하위 명령>]] [--json] (--help·-h 로 시작해도 같다). 이 모양이 아니면 Bad(사용법 오류).
#  Kind 'flag' : 알려진 명령 뒤에 --help 또는 -h 가 있는 호출. 도움말만 보이고 실행·동의 확인·사람 전용 확인은 없다. 단 판정 1(명령 모양)이 먼저라서
#                그 명령에 없는 하위 명령(BadReason 'sub')이나 없는 옵션(BadReason 'option')이 함께 있으면 Bad 다(종료 1). 옵션 이름은 `--` 로 시작하는 낱말만 본다(실제 해석 함수와 같다).
#                `--json` 은 도움말 자신의 옵션이라 어느 명령에서나 받는다. 다른 낱말(방 이름·값)은 되풀이하지도 판정하지도 않는다.
#  Kind 'none' : 도움말이 아니다(모르는 명령 포함).
function Get-HelpRequest {
    param([string[]]$Argv = @())
    $none = @{ Kind = 'none'; Topic = @(); Json = $false; Brief = $false; Bad = $false; BadReason = '' }
    if ($Argv.Count -eq 0) { return $none }
    $first = [string]$Argv[0]
    $cmd = Find-KitHelpCommand -Name $first
    if ($null -eq $cmd) { return $none }
    $rest = @($Argv | Select-Object -Skip 1)
    if ($cmd.Name -ceq 'help') {
        $topic = @()
        $json = $false
        $brief = $false
        $bad = $false
        foreach ($t in $rest) {
            $s = [string]$t
            if ($s -ceq '--json') { if ($json) { $bad = $true }; $json = $true }
            elseif ($s -ceq '--brief') { if ($brief) { $bad = $true }; $brief = $true }
            elseif ($s -ceq '--help' -or $s -ceq '-h') { }
            elseif ($s.StartsWith('-', [System.StringComparison]::Ordinal)) { $bad = $true }
            else { $topic += $s }
        }
        if ($topic.Count -gt 2) { $bad = $true }
        # --brief 는 목록만 받는 모양(kakao help --brief [--json])에서만 쓴다: 주제가 있으면 사용법 오류다. --brief 는 JSON 으로만 낸다(--json 을 함께 안 써도 JSON).
        if ($brief -and $topic.Count -gt 0) { $bad = $true }
        if ($brief) { $json = $true }
        return @{ Kind = 'help'; Topic = @($topic); Json = $json; Brief = $brief; Bad = $bad; BadReason = '' }
    }
    $hasHelp = $false
    foreach ($t in $rest) { if (([string]$t) -ceq '--help' -or ([string]$t) -ceq '-h') { $hasHelp = $true } }
    if (-not $hasHelp) { return $none }
    $topic = @([string]$cmd.Name)
    $json = ($rest -ccontains '--json')
    $result = @{ Kind = 'flag'; Topic = @($topic); Json = $json; Brief = $false; Bad = $false; BadReason = '' }
    # 하위 명령이 있는 명령(rooms·path): 첫 낱말이 옵션도 -h 도 아니면 하위 명령 자리다. 표에 없으면 사용법 오류다(그 낱말은 되풀이하지 않는다).
    $skip = -1
    $leaf = $cmd
    $allowed = @(@($cmd.Options) + @($cmd.Subs | ForEach-Object { $_.Options }))
    if ($cmd.Subs.Count -gt 0 -and $rest.Count -gt 0) {
        $w = [string]$rest[0]
        if (-not $w.StartsWith('-', [System.StringComparison]::Ordinal)) {
            $sub = Find-KitHelpSub -Command $cmd -Name $w
            if ($null -eq $sub) { $result.Bad = $true; $result.BadReason = 'sub'; return $result }
            $skip = 0
            $topic += [string]$sub.Name
            $allowed = @($sub.Options)
        }
    }
    elseif ($cmd.Subs.Count -eq 0) { $allowed = @($cmd.Options) }
    $result.Topic = @($topic)
    $i = 0
    while ($i -lt $rest.Count) {
        $s = [string]$rest[$i]
        if ($i -ne $skip -and $s.StartsWith('--', [System.StringComparison]::Ordinal) -and $s -cne '--help' -and $s -cne '--json') {
            $opt = @($allowed | Where-Object { ([string]$_.Name) -ceq $s })
            if ($opt.Count -eq 0) { $result.Bad = $true; $result.BadReason = 'option'; return $result }
            if ($opt[0].Kind -ceq 'value' -and ($i + 1) -lt $rest.Count -and -not ([string]$rest[$i + 1]).StartsWith('--', [System.StringComparison]::Ordinal)) { $i++ }
        }
        $i++
    }
    return $result
}

# 주제(명령, 하위 명령)를 표에서 찾는다. Strict(kakao help 형)이면 모르는 명령·하위 명령을 오류로 돌려주고, 아니면(명령 --help 형) 하위 명령을 못 찾아도 명령 도움말로 본다.
# 돌려주는 오류에는 입력한 글자를 싣지 않는다(Name 은 표의 명령 이름이거나, 모르는 명령일 때만 비슷한 이름을 찾는 판정에 쓰는 값이다).
function Resolve-HelpTopic {
    param([string[]]$Topic = @(), [switch]$Strict)
    $Topic = @($Topic)
    if ($Topic.Count -eq 0) { return @{ Ok = $true; Command = $null; Sub = $null } }
    $cmd = Find-KitHelpCommand -Name $Topic[0]
    if ($null -eq $cmd) { return @{ Ok = $false; Error = 'unknownTopic'; Typed = [string]$Topic[0] } }
    if ($Topic.Count -eq 1) { return @{ Ok = $true; Command = $cmd; Sub = $null } }
    $sub = Find-KitHelpSub -Command $cmd -Name $Topic[1]
    if ($null -ne $sub) { return @{ Ok = $true; Command = $cmd; Sub = $sub } }
    if (-not $Strict) { return @{ Ok = $true; Command = $cmd; Sub = $null } }
    if ($cmd.Subs.Count -eq 0) { return @{ Ok = $false; Error = 'extra'; Name = [string]$cmd.Name } }
    return @{ Ok = $false; Error = 'unknownSub'; Name = [string]$cmd.Name; SubNames = (@($cmd.Subs | ForEach-Object { [string]$_.Name }) -join ', ') }
}

# 동의가 필요한가를 Consent.ps1 의 판정으로 읽는다: Required(그대로 필요), WithHuman(--human 을 붙일 때만 필요, 예: uninstall), None(필요 없음).
function Get-HelpConsentKind {
    param($Leaf)
    $probe = @($Leaf.Probe)
    if (Test-ConsentRequiredFor -Argv $probe) { return 'Required' }
    if (Test-ConsentRequiredFor -Argv ($probe + @('--human'))) { return 'WithHuman' }
    return 'None'
}

function Test-HelpHumanOnly {
    param($Leaf)
    return ($null -ne (Get-HumanOnlyNext -Argv @($Leaf.Probe)))
}

function Get-HelpOptionLabel {
    param($Opt)
    $label = (@([string]$Opt.Name) + @($Opt.Aliases)) -join ', '
    if ($Opt.Value -ne '') { $label += ' ' + $Opt.Value }
    return $label
}

# 아무 명령 없이 `kakao` 만 부를 때 보이는 입문 안내(읽기만, 종료 0, 파일·기록 0, 동의 면제).
function Get-HelpIntroLines {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add((Get-Msg -Key 'intro.title' -FormatArgs @(Get-KitVersion)))
    foreach ($key in 'intro.step.status', 'intro.step.consent', 'intro.step.rooms', 'intro.step.export', 'intro.step.read', 'intro.note', 'intro.more') {
        $lines.Add((Get-Msg -Key $key))
    }
    return @($lines)
}

# kakao help: 모든 명령 한 줄씩 + 공통 낱말(옵션·권한 풀이는 명령별 도움말과 같은 열쇠를 쓴다).
function Get-HelpOverviewLines {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add((Get-Msg -Key 'help.title'))
    foreach ($c in $script:KitHelpCommands) {
        $lines.Add('  ' + ([string]$c.Name).PadRight(11) + (Get-Msg -Key $c.Key))
    }
    $lines.Add('')
    $lines.Add((Get-Msg -Key 'help.footer.detail'))
    $lines.Add((Get-Msg -Key 'help.footer.json'))
    $lines.Add('')
    $lines.Add((Get-Msg -Key 'help.glossary.title'))
    foreach ($o in @($script:HelpOptHuman, $script:HelpOptDryRun, $script:HelpOptAttemptId, $script:HelpOptJson)) {
        $lines.Add('    ' + (Get-HelpOptionLabel -Opt $o).PadRight(18) + (Get-Msg -Key $o.Key))
    }
    $lines.Add('')
    $lines.Add((Get-Msg -Key 'help.perm.title'))
    foreach ($p in $script:HelpPermissions) {
        $lines.Add('    ' + $p.PadRight(10) + (Get-Msg -Key ('help.perm.' + $p)))
    }
    return @($lines)
}

# kakao help <명령> [<하위 명령>] / kakao <명령> --help
function Get-HelpTopicLines {
    param([Parameter(Mandatory)]$Command, $Sub = $null)
    $lines = New-Object System.Collections.Generic.List[string]
    $leaf = $Command
    $path = [string]$Command.Name
    if ($null -ne $Sub) { $leaf = $Sub; $path = $path + ' ' + [string]$Sub.Name }
    $container = ($null -eq $Sub -and $Command.Subs.Count -gt 0)
    $lines.Add((Get-Msg -Key 'help.topic.title' -FormatArgs @($path, (Get-Msg -Key $leaf.Key))))
    if ($null -eq $Sub -and $Command.Aliases.Count -gt 0) { $lines.Add((Get-Msg -Key 'help.topic.alias' -FormatArgs @((@($Command.Aliases) -join ', ')))) }
    $lines.Add((Get-Msg -Key 'help.topic.usage'))
    if ($container) {
        foreach ($s in $Command.Subs) { foreach ($u in $s.Usage) { $lines.Add('  ' + (Convert-KitCallText -Text $u)) } }
        $lines.Add((Get-Msg -Key 'help.topic.subs'))
        $w = ($Command.Subs | ForEach-Object { ([string]$_.Name).Length } | Measure-Object -Maximum).Maximum + 2
        foreach ($s in $Command.Subs) { $lines.Add('  ' + ([string]$s.Name).PadRight($w) + (Get-Msg -Key $s.Key)) }
        $lines.Add((Get-Msg -Key 'help.topic.subHint' -FormatArgs @($Command.Name)))
    }
    else {
        foreach ($u in $leaf.Usage) { $lines.Add('  ' + (Convert-KitCallText -Text $u)) }
        if ($leaf.Options.Count -eq 0) { $lines.Add((Get-Msg -Key 'help.topic.noOptions')) }
        else {
            $lines.Add((Get-Msg -Key 'help.topic.options'))
            $w = ($leaf.Options | ForEach-Object { (Get-HelpOptionLabel -Opt $_).Length } | Measure-Object -Maximum).Maximum + 2
            foreach ($o in $leaf.Options) { $lines.Add('  ' + (Get-HelpOptionLabel -Opt $o).PadRight($w) + (Get-Msg -Key $o.Key)) }
        }
    }
    if ($path -ceq 'send') { $lines.Add((Get-Msg -Key 'help.send.evidence')) }
    if ($path -ceq 'rooms set') { $lines.Add((Get-Msg -Key 'help.note.rooms.set')) }
    $lines.Add((Get-Msg -Key 'help.topic.examples'))
    foreach ($e in $leaf.Examples) { $lines.Add('  ' + (Convert-KitCallText -Text $e)) }
    if (-not $container) {
        switch (Get-HelpConsentKind -Leaf $leaf) {
            'Required' { $lines.Add((Get-Msg -Key 'help.topic.consentNeeded')) }
            'WithHuman' { $lines.Add((Get-Msg -Key 'help.topic.consentUninstall')) }
            default { $lines.Add((Get-Msg -Key 'help.topic.consentNone')) }
        }
        if (Test-HelpHumanOnly -Leaf $leaf) { $lines.Add((Get-Msg -Key 'help.topic.humanOnly')) }
    }
    return @($lines)
}

function Get-HelpOptionData {
    param($Opt)
    $value = $null
    if ($Opt.Value -ne '') { $value = [string]$Opt.Value }
    return [ordered]@{ name = [string]$Opt.Name; aliases = @($Opt.Aliases); kind = [string]$Opt.Kind; value = $value; summary = (Get-Msg -Key $Opt.Key) }
}

function Get-HelpLeafData {
    param($Leaf, [string]$Path, [switch]$Container)
    $consentRequired = $null
    $with = @()
    $humanOnly = $false
    if (-not $Container) {
        $kind = Get-HelpConsentKind -Leaf $Leaf
        $consentRequired = ($kind -ceq 'Required')
        if ($kind -ceq 'WithHuman') { $with = @('--human') }
        $humanOnly = [bool](Test-HelpHumanOnly -Leaf $Leaf)
    }
    $options = @()
    foreach ($o in $Leaf.Options) { $options += , (Get-HelpOptionData -Opt $o) }
    return [ordered]@{
        path = $Path
        name = [string]$Leaf.Name
        aliases = @($Leaf.Aliases)
        summary = (Get-Msg -Key $Leaf.Key)
        usage = @($Leaf.Usage | ForEach-Object { Convert-KitCallText -Text $_ })
        options = $options
        examples = @($Leaf.Examples | ForEach-Object { Convert-KitCallText -Text $_ })
        consentRequired = $consentRequired
        consentRequiredWith = @($with)
        humanOnly = $humanOnly
    }
}

# kakao help --brief --json 의 data(봉투 안): 명령·하위 명령의 이름과 한 줄 설명만(사용법·옵션·예시·용어집은 없다). 자세한 것은 kakao help <명령> --json 으로 받는다.
function Get-HelpBriefData {
    $cmds = @()
    foreach ($c in @($script:KitHelpCommands)) {
        $subs = @()
        foreach ($s in @($c.Subs)) { $subs += , ([ordered]@{ path = ($c.Name + ' ' + $s.Name); name = [string]$s.Name; aliases = @($s.Aliases); summary = (Get-Msg -Key $s.Key) }) }
        $cmds += , ([ordered]@{ path = [string]$c.Name; name = [string]$c.Name; aliases = @($c.Aliases); summary = (Get-Msg -Key $c.Key); subcommands = $subs })
    }
    return [ordered]@{ kitVersion = (Get-KitVersion); brief = $true; commands = $cmds }
}

# kakao help --json 의 data(봉투 안). 주제를 주면 그 명령(과 하위 명령)만 담는다.
function Get-HelpJsonData {
    param($Command = $null, $Sub = $null)
    $cmds = @()
    $selected = @($script:KitHelpCommands)
    if ($null -ne $Command) { $selected = @($Command) }
    foreach ($c in $selected) {
        $container = ($c.Subs.Count -gt 0)
        $d = Get-HelpLeafData -Leaf $c -Path ([string]$c.Name) -Container:$container
        $subs = @()
        $wanted = @($c.Subs)
        if ($null -ne $Sub -and $null -ne $Command) { $wanted = @($Sub) }
        foreach ($s in $wanted) { $subs += , (Get-HelpLeafData -Leaf $s -Path ($c.Name + ' ' + $s.Name)) }
        $d['subcommands'] = $subs
        $cmds += , $d
    }
    $global = @()
    foreach ($o in $script:KitHelpGlobalOptions) { $global += , (Get-HelpOptionData -Opt $o) }
    $gloss = @()
    foreach ($o in @($script:HelpOptHuman, $script:HelpOptDryRun, $script:HelpOptAttemptId, $script:HelpOptJson)) { $gloss += , (Get-HelpOptionData -Opt $o) }
    $perms = @()
    foreach ($p in $script:HelpPermissions) { $perms += , ([ordered]@{ name = $p; summary = (Get-Msg -Key ('help.perm.' + $p)) }) }
    return [ordered]@{ kitVersion = (Get-KitVersion); commands = $cmds; globalOptions = $global; glossary = $gloss; permissions = $perms }
}

# 표 점검(시험용). 설명 열쇠가 Messages 에 없거나 글자가 비면, 사용법·예시가 비면, 옵션 이름이 -- 로 시작하지 않거나 겹치면 문제 한 줄씩을 돌려준다. 문제가 없으면 빈 목록이다.
function Get-HelpTableProblems {
    param([object[]]$Table = $script:KitHelpCommands, [hashtable]$Messages = $script:KitMessages)
    $problems = New-Object System.Collections.Generic.List[string]
    $names = @{}
    $text = {
        param($key)
        if ([string]::IsNullOrWhiteSpace([string]$key) -or -not $Messages.ContainsKey($key)) { return $false }
        return (-not [string]::IsNullOrWhiteSpace([string]$Messages[$key]))
    }
    foreach ($c in $Table) {
        $cn = [string]$c.Name
        if ($names.ContainsKey($cn)) { $problems.Add('명령 이름이 겹침: ' + $cn) }
        $names[$cn] = $true
        $leaves = @(@{ Path = $cn; Leaf = $c })
        foreach ($s in $c.Subs) { $leaves += @{ Path = ($cn + ' ' + [string]$s.Name); Leaf = $s } }
        foreach ($item in $leaves) {
            $l = $item.Leaf
            $p = [string]$item.Path
            if (-not (& $text $l.Key)) { $problems.Add($p + ': 설명이 없거나 비어 있음') }
            if (@($l.Usage).Count -eq 0 -or @($l.Usage | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) { $problems.Add($p + ': 사용법이 비어 있음') }
            if (@($l.Examples).Count -eq 0 -or @($l.Examples | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) { $problems.Add($p + ': 예시가 비어 있음') }
            $optNames = @{}
            foreach ($o in $l.Options) {
                $on = [string]$o.Name
                if (-not $on.StartsWith('--', [System.StringComparison]::Ordinal)) { $problems.Add($p + ': 옵션 이름이 -- 로 시작하지 않음: ' + $on) }
                if ($optNames.ContainsKey($on)) { $problems.Add($p + ': 옵션 이름이 겹침: ' + $on) }
                $optNames[$on] = $true
                if (-not (& $text $o.Key)) { $problems.Add($p + ' ' + $on + ': 옵션 설명이 없거나 비어 있음') }
            }
        }
    }
    return @($problems)
}
