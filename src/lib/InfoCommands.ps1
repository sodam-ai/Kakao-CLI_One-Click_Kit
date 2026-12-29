# rooms / read / search / status 명령 계층. 카카오톡을 조작하지 않는다(키·클릭 없음): 설정 파일, 보관된 내보내기, 설치 정보를 읽거나 설정을 바꿀 뿐이다.
# 규칙: 호출자는 --human 이 있고 키보드 입력이 막혀 있지 않을 때만 사람이고, 그 밖에는 AI 로 본다(기본이 더 엄격한 쪽).
# 허용 목록 변경(rooms add/remove/set)은 사람만 한다(Config.ps1 의 Assert-HumanPath). 대화 본문과 찾은 낱말은 기록(로그)에 남기지 않는다.

$script:UsageRooms = 'kakao rooms list [--json] | add <방> --type open|self|normal [--self-only] --human | remove <방> --human | set <방> <aiRead|aiSend|canSend|noDraft> <on|off> --human'
$script:UsageRead = 'kakao read (<방> | --room <방>) [--since 7d|12h] [--last N] [--human] [--json]'
$script:UsageSearch = 'kakao search <낱말> [--room <방>] [--sender <이름>] [--since 7d|12h] [--limit N] [--human] [--json]'
# search 결과 수 상한(--limit). 기본은 작게(AI 가 읽는 글을 줄인다), 상한을 넘기면 거절한다. 새 메시지부터 남긴다.
$script:SearchLimitDefault = 20
$script:SearchLimitMax = 100
# read 는 --last 가 없으면 새 메시지부터 이만큼만 돌려준다. 저장한 지 이 시간이 넘은 저장본은 오래된 것으로 알린다.
$script:ReadLimitDefault = 100
$script:SnapshotStaleHours = 24
$script:UsageStatus = 'kakao status [--json]'
$script:SearchKeywordMax = 200

function Stop-InfoUsage {
    param([string]$Usage)
    $ErrorActionPreference = 'Stop'
    throw (New-KitError -Key 'cmd.argInvalid' -FormatArgs @($Usage) -ExitCode 1)
}

# 인자를 해석한다. 옵션 이름은 대소문자를 구분하고, 모르는 옵션·같은 옵션 두 번·값 없음·값이 --로 시작하면 사용법 오류(종료 코드 1)다.
# 돌려주는 값: Positional(옵션이 아닌 인자들), Values(값을 받는 옵션), Flags(켠 스위치 이름들).
function ConvertFrom-InfoArgv {
    param([string[]]$Argv = @(), [string[]]$ValueOptions = @(), [string[]]$FlagOptions = @(), [string]$Usage)
    $ErrorActionPreference = 'Stop'
    $positional = @()
    $values = New-Object System.Collections.Hashtable ([System.StringComparer]::Ordinal)
    $flags = @()
    $i = 0
    while ($i -lt $Argv.Count) {
        $a = [string]$Argv[$i]
        if ($a.StartsWith('--', [System.StringComparison]::Ordinal)) {
            if ($a -cin $FlagOptions) {
                if ($flags -ccontains $a) { Stop-InfoUsage -Usage $Usage }
                $flags += $a
                $i += 1
                continue
            }
            if ($a -cin $ValueOptions) {
                if ($values.ContainsKey($a) -or ($i + 1 -ge $Argv.Count)) { Stop-InfoUsage -Usage $Usage }
                $v = [string]$Argv[$i + 1]
                if ($v.StartsWith('--', [System.StringComparison]::Ordinal)) { Stop-InfoUsage -Usage $Usage }
                $values[$a] = $v
                $i += 2
                continue
            }
            Stop-InfoUsage -Usage $Usage
        }
        $positional += $a
        $i += 1
    }
    return @{ Positional = $positional; Values = $values; Flags = $flags }
}

# --human 이고 키보드 입력이 막혀 있지 않을 때만 사람이다. 아니면 사람 전용 작업은 멈춘다(Assert-HumanPath).
function Resolve-InfoCaller {
    param([bool]$Human)
    if ($Human) {
        Assert-HumanPath -Human
        return 'human'
    }
    return 'ai'
}

# 화면에 내기 전에 터미널 제어 문자와 글자 방향 조작 문자를 뺀다(탭·줄바꿈은 둔다).
function ConvertTo-SafeDisplay {
    param([AllowNull()][string]$Text)
    return [regex]::Replace([string]$Text, '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F‪-‮⁦-⁩]', '')
}

function Write-InfoWarnings {
    foreach ($w in @(Get-KitWarnings)) { Write-Host $w }
    Clear-KitWarnings
}

# 명령 본문을 실행하고 종료 코드를 돌려준다. 키트 예외는 그 한글 문구와 종료 코드로, 알 수 없는 오류는 원문 없이 한 문장으로 보인다.
function Invoke-InfoGuarded {
    param([string]$Name, [scriptblock]$Body, [switch]$Json, [switch]$ForMenu, [AllowNull()][string]$HumanNext)
    $ErrorActionPreference = 'Stop'
    Clear-KitWarnings
    try {
        # 사람이 입력하는 동안 동의나 설정이 바뀌었을 수 있다. 메뉴 오류는 메뉴의 고정 문구로만 표시한다.
        if ($ForMenu) { Assert-KitReady }
        $out = @(& $Body)
        if ($Json) { return (Write-InfoJson -Code 0 -Data $out[0] -Warnings @(Get-KitWarnings)) }
        Write-InfoWarnings
        return [int]$out[$out.Count - 1]
    }
    catch [KakaoKitException] {
        if ($ForMenu) { throw }
        if ($Json) { return (Write-InfoJsonError -Name $Name -Exception $_.Exception) }
        Write-InfoWarnings
        Write-Host $_.Exception.Message
        $reason = [string]$_.Exception.Data['kitReason']; if ($reason -ceq 'error.humanOnly' -and -not [string]::IsNullOrEmpty($HumanNext)) { Write-KitNextHint -Key $reason -Message $_.Exception.Message -Next $HumanNext } else { Write-KitNextHint -Key $reason -Message $_.Exception.Message }
        # 사용 동의 전(5)·사람 전용(7)으로 막힌 것은 기록을 남기지 않는다(W15/A7).
        if ($_.Exception.ExitCode -notin 5, 7) { Write-KitLog -Level 'warn' -Command $Name -Result ('stopped exit=' + $_.Exception.ExitCode) }
        return [int]$_.Exception.ExitCode
    }
    catch {
        if ($ForMenu -or $Json) { throw }
        Write-InfoWarnings
        Write-Host (Get-Msg -Key 'error.unexpectedInfo')
        Write-KitNextHint -Key 'error.unexpectedInfo'
        Write-KitLog -Level 'error' -Command $Name -Result 'stopped exit=error'
        return 3
    }
}

# 저장 시각이 지금보다 뒤면 지난 시간을 잴 수 없다(PC 시계가 바뀌었거나 파일 값이 어긋남).
# 파일의 시각에는 시간대가 없어 이 PC 의 현지 시각으로 비교한다.
function Test-SnapshotFuture {
    param([AllowNull()]$SavedAt, [datetime]$Now)
    return ($null -ne $SavedAt -and [datetime]$SavedAt -gt $Now)
}

# 저장한 지 기준 시간이 넘었는지. 저장 시각을 모르거나 지금보다 뒤면 $null(추측하지 않는다).
function Test-SnapshotStale {
    param([AllowNull()]$SavedAt, [datetime]$Now)
    if ($null -eq $SavedAt -or (Test-SnapshotFuture -SavedAt $SavedAt -Now $Now)) { return $null }
    return ($Now - [datetime]$SavedAt).TotalHours -gt $script:SnapshotStaleHours
}

function Format-SavedAtJson {
    param([AllowNull()]$SavedAt)
    if ($null -eq $SavedAt) { return $null }
    return ([datetime]$SavedAt).ToString('yyyy-MM-ddTHH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Format-SavedAtText {
    param([AllowNull()]$SavedAt)
    if ($null -eq $SavedAt) { return (Get-Msg -Key 'snapshot.unknownTime') }
    return ([datetime]$SavedAt).ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture)
}

# 오래됐거나, 저장 시각을 모르거나, 시각이 지금보다 뒤인 저장본을 경고로 남긴다. -SavedAt 은 저장본마다의 저장 시각이다.
function Add-SnapshotWarnings {
    param([object[]]$SavedAt, [datetime]$Now)
    if (@($SavedAt | Where-Object { (Test-SnapshotStale -SavedAt $_ -Now $Now) -eq $true }).Count -gt 0) { [void](Add-KitWarning -Warning (Get-Msg -Key 'snapshot.stale' -FormatArgs @($script:SnapshotStaleHours)) -Key 'snapshot.stale') }
    if (@($SavedAt | Where-Object { $null -eq $_ }).Count -gt 0) { [void](Add-KitWarning -Warning (Get-Msg -Key 'snapshot.savedUnknown') -Key 'snapshot.savedUnknown') }
    if (@($SavedAt | Where-Object { Test-SnapshotFuture -SavedAt $_ -Now $Now }).Count -gt 0) { [void](Add-KitWarning -Warning (Get-Msg -Key 'snapshot.savedFuture') -Key 'snapshot.savedFuture') }
}

# 저장본의 출처를 사람 화면에 적는 한 줄.
function Format-SnapshotSourceText {
    param([AllowNull()][string]$Source)
    if ($Source -ceq 'imported') { return (Get-Msg -Key 'snapshot.source.imported') }
    return (Get-Msg -Key 'snapshot.source.auto')
}

function Get-MessageJsonData {
    param([object[]]$Messages, [string]$Command)
    if ($Messages.Count -gt 0) { Add-KitWarning -Warning (Get-Msg -Key 'read.untrustedNotice') -Key 'read.untrustedNotice' }
    $items = @(foreach ($m in $Messages) {
        $item = [ordered]@{
            timestamp = if ($null -ne $m.Timestamp) { ([datetime]$m.Timestamp).ToString('yyyy-MM-ddTHH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } else { $null }
            sender = ConvertTo-SafeDisplay $m.Sender
            text = ConvertTo-SafeDisplay $m.Text
        }
        if ($Command -eq 'search') { $item.room = ConvertTo-SafeDisplay $m.Room; $item.source = $m.Source }
        $item
    })
    Write-KitLog -Level 'info' -Command $Command -Result ('count=' + $items.Count)
    return @{ messages = $items }
}

# 시각이 새 것부터 $Count 개를 고르되 원래 순서로 돌려준다(시각이 같으면 뒤에 있는 것이 새 것, 시각이 없으면 가장 오래된 것).
function Select-NewestMessages {
    param([object[]]$Messages, [int]$Count)
    $ranked = for ($i = 0; $i -lt $Messages.Count; $i++) {
        $t = $Messages[$i].Timestamp
        [pscustomobject]@{ Index = $i; Ticks = if ($null -ne $t) { ([datetime]$t).Ticks } else { [long]-1 } }
    }
    $keep = @($ranked | Sort-Object -Property @{ Expression = 'Ticks'; Descending = $true }, @{ Expression = 'Index'; Descending = $true } |
            Select-Object -First $Count | ForEach-Object { $_.Index } | Sort-Object)
    return @(foreach ($i in $keep) { $Messages[$i] })
}

function Format-MessageLine {
    param($Message)
    $ts = if ($null -ne $Message.Timestamp) { ([datetime]$Message.Timestamp).ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) } else { '?' }
    return ('[{0}] {1}: {2}' -f $ts, (ConvertTo-SafeDisplay $Message.Sender), (ConvertTo-SafeDisplay $Message.Text))
}

# rooms 의 인자 모양만 본다(아무것도 읽거나 바꾸지 않는다). 틀리면 사용법 오류(종료 1). 라우터가 동의 확인보다 먼저 부르고, 실행도 같은 함수로 해석한다.
# 돌려주는 값: Sub(하위 명령), Options(ConvertFrom-InfoArgv 결과).
function ConvertFrom-RoomsArgv {
    param([string[]]$Argv = @(), [bool]$Json = $false)
    $ErrorActionPreference = 'Stop'
    $usage = $script:UsageRooms
    if ($Argv.Count -eq 0 -or ($Json -and $Argv[0] -cne 'list')) { Stop-InfoUsage -Usage $usage }
    $rest = @($Argv | Select-Object -Skip 1)
    $sub = [string]$Argv[0]
    switch -CaseSensitive ($sub) {
        'list' {
            $o = ConvertFrom-InfoArgv -Argv $rest -Usage $usage
            if ($o.Positional.Count -ne 0) { Stop-InfoUsage -Usage $usage }
        }
        'add' {
            $o = ConvertFrom-InfoArgv -Argv $rest -ValueOptions @('--type') -FlagOptions @('--self-only', '--human') -Usage $usage
            if ($o.Positional.Count -ne 1 -or -not $o.Values.ContainsKey('--type')) { Stop-InfoUsage -Usage $usage }
        }
        'remove' {
            $o = ConvertFrom-InfoArgv -Argv $rest -FlagOptions @('--human') -Usage $usage
            if ($o.Positional.Count -ne 1) { Stop-InfoUsage -Usage $usage }
        }
        'set' {
            $o = ConvertFrom-InfoArgv -Argv $rest -FlagOptions @('--human') -Usage $usage
            if ($o.Positional.Count -ne 3 -or $o.Positional[2] -cnotin 'on', 'off') { Stop-InfoUsage -Usage $usage }
        }
        default { Stop-InfoUsage -Usage $usage }
    }
    return @{ Sub = $sub; Options = $o }
}

# read·search 가 함께 쓰는 --since 값(7d, 12h 꼴)을 기간으로 바꾼다. 꼴이 틀리면 사용법 오류.
function ConvertFrom-InfoSince {
    param([string]$Text, [string]$Usage)
    $ErrorActionPreference = 'Stop'
    $m = [regex]::Match($Text, '\A(?<n>[1-9][0-9]{0,3})(?<u>[dh])\z')
    if (-not $m.Success) { Stop-InfoUsage -Usage $Usage }
    $n = [int]$m.Groups['n'].Value
    if ($m.Groups['u'].Value -ceq 'd') { return [timespan]::FromDays($n) }
    return [timespan]::FromHours($n)
}

# read 의 인자를 해석한다(검사만). 값이 틀리면 사용법 오류(종료 1). 돌려주는 값: Room, Last($null 가능), Since($null 가능), Human.
function ConvertFrom-ReadArgv {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $usage = $script:UsageRead
    $o = ConvertFrom-InfoArgv -Argv $Argv -ValueOptions @('--since', '--last', '--room') -FlagOptions @('--human') -Usage $usage
    # 방은 자리 인자나 --room 중 하나로만 받는다.
    $rooms = @($o.Positional)
    if ($o.Values.ContainsKey('--room')) { $rooms += [string]$o.Values['--room'] }
    if ($rooms.Count -ne 1) { Stop-InfoUsage -Usage $usage }
    $r = @{ Room = [string]$rooms[0]; Last = $null; Since = $null; Human = [bool]($o.Flags -ccontains '--human') }
    if ($o.Values.ContainsKey('--last')) {
        if ($o.Values['--last'] -cnotmatch '\A[1-9][0-9]{0,5}\z') { Stop-InfoUsage -Usage $usage }
        $r.Last = [int]$o.Values['--last']
    }
    if ($o.Values.ContainsKey('--since')) { $r.Since = ConvertFrom-InfoSince -Text $o.Values['--since'] -Usage $usage }
    return $r
}

# search 의 인자를 해석한다(검사만). 돌려주는 값: Keyword, Room·Sender·Since($null 가능), Limit, Human.
function ConvertFrom-SearchArgv {
    param([string[]]$Argv = @())
    $ErrorActionPreference = 'Stop'
    $usage = $script:UsageSearch
    $o = ConvertFrom-InfoArgv -Argv $Argv -ValueOptions @('--room', '--sender', '--since', '--limit') -FlagOptions @('--human') -Usage $usage
    if ($o.Positional.Count -ne 1 -or ([string]$o.Positional[0]).Length -gt $script:SearchKeywordMax) { Stop-InfoUsage -Usage $usage }
    $limit = $script:SearchLimitDefault
    if ($o.Values.ContainsKey('--limit')) {
        $text = [string]$o.Values['--limit']
        if ($text -cnotmatch '\A[1-9][0-9]{0,2}\z' -or [int]$text -gt $script:SearchLimitMax) { throw (New-KitError -Key 'search.limitInvalid' -ExitCode 1) }
        $limit = [int]$text
    }
    $room = $null
    if ($o.Values.ContainsKey('--room')) { $room = [string]$o.Values['--room'] }
    # 보낸 사람 조건은 화면에 보이는 이름과 견주므로 같은 정리를 거친다. 남는 글자가 없으면 모두와 맞아 버리므로 거절한다.
    $sender = $null
    if ($o.Values.ContainsKey('--sender')) {
        $sender = (ConvertTo-SafeDisplay ([string]$o.Values['--sender'])).Trim()
        if ($sender.Length -eq 0 -or $sender.Length -gt $script:SearchKeywordMax) { Stop-InfoUsage -Usage $usage }
    }
    $since = $null
    if ($o.Values.ContainsKey('--since')) { $since = ConvertFrom-InfoSince -Text $o.Values['--since'] -Usage $usage }
    return @{ Keyword = [string]$o.Positional[0]; Room = $room; Sender = $sender; Since = $since; Limit = $limit; Human = [bool]($o.Flags -ccontains '--human') }
}

function Invoke-RoomsCommand {
    param([string[]]$Argv = @(), [switch]$Json, [switch]$ForMenu)
    $ErrorActionPreference = 'Stop'
    $humanNext = if (Test-Path -Path Function:\Get-HumanOnlyNext) { Get-HumanOnlyNext -Argv (@('rooms') + $Argv) } else { $null }
    return (Invoke-InfoGuarded -Name 'rooms' -Json:$Json -ForMenu:$ForMenu -HumanNext $humanNext -Body {
            $parsed = ConvertFrom-RoomsArgv -Argv $Argv -Json ([bool]$Json)
            $o = $parsed.Options
            switch -CaseSensitive ($parsed.Sub) {
                'list' {
                    $rooms = @(Get-ConfigRooms -Config (Get-KitConfig))
                    # 지정한 데이터 폴더가 없거나 파일이면 "방이 없다"만으로 끝내지 않는다. JSON 은 기존 칸 그대로, warnings 에 더한다.
                    $w = Get-KitHomeNotice
                    if ($null -ne $w) {
                        if ($Json) { Add-KitWarning -Warning $w } else { Write-Host $w }
                    }
                    if ($Json) {
                        $items = @(foreach ($r in $rooms) {
                            [ordered]@{
                                name = ConvertTo-SafeDisplay $r.name
                                type = ConvertTo-SafeDisplay $r.type
                                canRead = Test-RoomFlag $r.canRead
                                aiRead = Test-RoomFlag $r.aiRead
                                canSend = Test-RoomFlag $r.canSend
                                aiSend = Test-RoomFlag $r.aiSend
                            }
                        })
                        return @{ rooms = $items }
                    }
                    if ($rooms.Count -eq 0) { Write-Host (Get-Msg -Key 'rooms.empty'); return 0 }
                    Write-Host (Get-Msg -Key 'rooms.listHeader')
                    $yes = Get-Msg -Key 'report.yes'
                    $no = Get-Msg -Key 'report.no'
                    foreach ($r in $rooms) {
                        $cells = @((ConvertTo-SafeDisplay $r.name), (ConvertTo-SafeDisplay $r.type)) + @($r.canRead, $r.aiRead, $r.canSend, $r.aiSend | ForEach-Object { if (Test-RoomFlag $_) { $yes } else { $no } })
                        Write-Host ($cells -join ' | ')
                    }
                    return 0
                }
                'add' {
                    Add-AllowedRoom -Name $o.Positional[0] -Type $o.Values['--type'] -SelfOnly ([bool]($o.Flags -ccontains '--self-only')) -Human:([bool]($o.Flags -ccontains '--human'))
                    if ($ForMenu) { Write-Host (Get-Msg -Key 'menu.changed') }
                    else { Write-Host (Get-Msg -Key 'rooms.added' -FormatArgs @(ConvertTo-SafeDisplay $o.Positional[0])) }
                    Write-Host (Get-Msg -Key 'rooms.addNote')
                    return 0
                }
                'remove' {
                    Remove-AllowedRoom -Name $o.Positional[0] -Human:([bool]($o.Flags -ccontains '--human'))
                    if ($ForMenu) { Write-Host (Get-Msg -Key 'menu.removed'); return 0 }
                    Write-Host (Get-Msg -Key 'rooms.removed' -FormatArgs @(ConvertTo-SafeDisplay $o.Positional[0]))
                    # 보관한 대화 파일은 지우지 않는다. 남아 있으면 어디 있는지 알려 준다(알리지 못해도 방 제거 결과는 그대로다).
                    $left = $null
                    try {
                        $dir = Get-ExportRoomDir -Room $o.Positional[0]
                        if ((Test-Path -LiteralPath $dir -PathType Container) -and @(Get-ChildItem -LiteralPath $dir -File).Count -gt 0) { $left = $dir }
                    }
                    catch { }
                    if ($null -ne $left) { Write-Host (Get-Msg -Key 'rooms.exportsLeft' -FormatArgs @($left)) }
                    return 0
                }
                'set' {
                    $value = $o.Positional[2] -ceq 'on'
                    # 메뉴는 확인 낱말을 묻기 전에 이미 알렸으므로 여기서는 명령으로 직접 켤 때만 알린다.
                    $notice = $null
                    if (-not $ForMenu -and $value -and $o.Positional[1] -ceq 'aiRead') { $notice = { Write-Host (Get-Msg -Key 'rooms.aiReadNotice') } }
                    Set-RoomPermission -Name $o.Positional[0] -Permission $o.Positional[1] -Value $value -Human:([bool]($o.Flags -ccontains '--human')) -BeforeSave $notice
                    if ($ForMenu) { Write-Host (Get-Msg -Key 'menu.changed') }
                    else { Write-Host (Get-Msg -Key 'rooms.permissionSet' -FormatArgs @(ConvertTo-SafeDisplay $o.Positional[0])) }
                    return 0
                }
            }
        })
}

# 찾은 메시지에 보낸 사람·기간 조건을 건다. 이미 읽기가 허용된 방에서 찾은 것만 받는다.
# 보낸 사람은 낱말처럼 글자 그대로(대소문자 구분 없이) 이름의 일부면 맞다. 기간은 read 와 같이 지금에서 거슬러 올라간 아래쪽 끝만 본다(시각이 지금보다 뒤인 메시지도 남는다). 시각을 모르는 메시지는 뺀다.
function Select-SearchMatches {
    param([object[]]$Messages, [AllowNull()][string]$Sender, [AllowNull()]$Since, [datetime]$Now)
    $ErrorActionPreference = 'Stop'
    $cutoff = if ($null -ne $Since) { $Now - [timespan]$Since } else { $null }
    $bySender = New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([System.StringComparer]::Ordinal)
    $kept = New-Object 'System.Collections.Generic.List[object]'
    foreach ($m in $Messages) {
        if ($null -ne $cutoff -and ($null -eq $m.Timestamp -or $m.Timestamp -lt $cutoff)) { continue }
        if (-not [string]::IsNullOrEmpty($Sender)) {
            $name = [string]$m.Sender
            if (-not $bySender.ContainsKey($name)) { $bySender[$name] = (ConvertTo-SafeDisplay $name).IndexOf($Sender, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 }
            if (-not $bySender[$name]) { continue }
        }
        $kept.Add($m)
    }
    return $kept.ToArray()
}

function Invoke-ReadCommand {
    param([string[]]$Argv = @(), [datetime]$Now = (Get-Date), [switch]$Json, [switch]$ForMenu)
    $ErrorActionPreference = 'Stop'
    return (Invoke-InfoGuarded -Name 'read' -Json:$Json -ForMenu:$ForMenu -Body {
            $r = ConvertFrom-ReadArgv -Argv $Argv
            $params = @{ Room = $r.Room; Now = $Now }
            if ($null -ne $r.Since) { $params.Since = $r.Since }
            $params.Caller = Resolve-InfoCaller -Human $r.Human
            $snapshot = Read-KakaoRoomSnapshot @params
            $messages = @($snapshot.Messages)
            $total = $messages.Count
            # 개수 제한은 여기서 건다: 제한하기 전의 수를 함께 알려야 한다.
            $limit = if ($null -ne $r.Last) { $r.Last } else { $script:ReadLimitDefault }
            if ($total -gt $limit) { $messages = @($messages | Select-Object -Last $limit) }
            $truncated = $messages.Count -lt $total
            $stale = Test-SnapshotStale -SavedAt $snapshot.SavedAt -Now $Now
            if ($Json) { $data = Get-MessageJsonData -Messages $messages -Command 'read' }
            if ($truncated) {
                # 메뉴에서는 옵션을 붙일 수 없어 명령 창에서 칠 명령을 통째로 알려 준다.
                $counts = @($messages.Count, $total)
                if ($ForMenu) { [void](Add-KitWarning -Warning (Get-Msg -Key 'read.truncatedMenu' -FormatArgs $counts) -Key 'read.truncatedMenu') }
                else { [void](Add-KitWarning -Warning (Get-Msg -Key 'read.truncated' -FormatArgs $counts) -Key 'read.truncated') }
            }
            Add-SnapshotWarnings -SavedAt @($snapshot.SavedAt) -Now $Now
            if ($Json) {
                return [ordered]@{
                    messages = @($data.messages); savedAt = (Format-SavedAtJson $snapshot.SavedAt); storedCount = [int]$snapshot.StoredCount
                    total = [int]$total; returnedCount = [int]$messages.Count; truncated = [bool]$truncated; stale = $stale; source = $snapshot.Source
                }
            }
            if ($messages.Count -eq 0) { Write-Host (Get-Msg -Key 'read.none') }
            else { Write-Host (Get-Msg -Key 'read.untrustedNotice') }
            $cut = if ($truncated) { Get-Msg -Key 'report.yes' } else { Get-Msg -Key 'report.no' }
            Write-Host (Get-Msg -Key 'snapshot.summary' -FormatArgs @((Format-SavedAtText $snapshot.SavedAt), $snapshot.StoredCount, $messages.Count, $cut))
            Write-Host (Format-SnapshotSourceText $snapshot.Source)
            foreach ($m in $messages) { Write-Host (Format-MessageLine $m) }
            if (-not $ForMenu) { Write-KitLog -Level 'info' -Command 'read' -Room $params.Room -Result ('count=' + $messages.Count) }
            return 0
        })
}

function Invoke-SearchCommand {
    param([string[]]$Argv = @(), [datetime]$Now = (Get-Date), [switch]$Json, [switch]$ForMenu)
    $ErrorActionPreference = 'Stop'
    return (Invoke-InfoGuarded -Name 'search' -Json:$Json -ForMenu:$ForMenu -Body {
            $s = ConvertFrom-SearchArgv -Argv $Argv
            $params = @{ Keyword = $s.Keyword }
            if ($null -ne $s.Room) { $params.Room = $s.Room }
            $params.Caller = Resolve-InfoCaller -Human $s.Human
            $snapshots = New-Object 'System.Collections.Generic.List[object]'
            $found = @(Search-KakaoExports @params -Snapshots $snapshots)
            # 조건을 먼저 걸고 그 뒤에 개수를 세고 상한을 건다.
            if ($null -ne $s.Sender -or $null -ne $s.Since) { $found = @(Select-SearchMatches -Messages $found -Sender $s.Sender -Since $s.Since -Now $Now) }
            $total = $found.Count
            $truncated = $total -gt $s.Limit
            if ($truncated) {
                $found = @(Select-NewestMessages -Messages $found -Count $s.Limit)
                [void](Add-KitWarning -Warning (Get-Msg -Key 'search.truncated' -FormatArgs @($found.Count, $total, $script:SearchLimitMax)) -Key 'search.truncated')
            }
            # 여러 저장본을 합친 값: 저장 시각은 가장 오래된 것(하나라도 모르면 모름), 오래됨은 하나라도 오래되면 참이고
            # 그렇지 않은데 판정할 수 없는 저장본이 있으면 모름. 저장본 정보에는 방 이름을 담지 않는다(찾은 것이 없는 방이 드러난다).
            $copies = @(foreach ($c in $snapshots) {
                [pscustomobject]@{ SavedAt = $c.SavedAt; StoredCount = $c.StoredCount; Stale = (Test-SnapshotStale -SavedAt $c.SavedAt -Now $Now); Source = $c.Source }
            })
            $stales = @(foreach ($c in $copies) { $c.Stale })
            if ($Json) { $data = Get-MessageJsonData -Messages $found -Command 'search' }
            Add-SnapshotWarnings -SavedAt @(foreach ($c in $copies) { $c.SavedAt }) -Now $Now
            $storedCount = 0
            foreach ($c in $copies) { $storedCount += $c.StoredCount }
            if ($Json) {
                $unknown = @($copies | Where-Object { $null -eq $_.SavedAt }).Count -gt 0
                $oldest = $null
                if ($copies.Count -gt 0 -and -not $unknown) { $oldest = @($copies | Sort-Object -Property SavedAt)[0].SavedAt }
                $stale = $null
                if ($stales -contains $true) { $stale = $true }
                elseif ($copies.Count -gt 0 -and -not ($stales -contains $null)) { $stale = $false }
                $items = @(foreach ($c in $copies) {
                    [ordered]@{ savedAt = (Format-SavedAtJson $c.SavedAt); storedCount = [int]$c.StoredCount; stale = $c.Stale; source = $c.Source }
                })
                return [ordered]@{
                    messages = @($data.messages); total = [int]$total; truncated = [bool]$truncated
                    savedAt = (Format-SavedAtJson $oldest); storedCount = [int]$storedCount; returnedCount = [int]$found.Count; stale = $stale; snapshots = $items
                }
            }
            if ($found.Count -eq 0) { Write-Host (Get-Msg -Key 'search.none') }
            else { Write-Host (Get-Msg -Key 'read.untrustedNotice') }
            $cut = if ($truncated) { Get-Msg -Key 'report.yes' } else { Get-Msg -Key 'report.no' }
            foreach ($c in $copies) {
                Write-Host (Get-Msg -Key 'snapshot.copy' -FormatArgs @((Format-SavedAtText $c.SavedAt), $c.StoredCount))
                Write-Host (Format-SnapshotSourceText $c.Source)
            }
            Write-Host (Get-Msg -Key 'snapshot.searchSummary' -FormatArgs @($storedCount, $total, $found.Count, $cut))
            foreach ($f in $found) {
                if ($ForMenu) { Write-Host (Format-MessageLine $f) }
                else { Write-Host ('[' + (ConvertTo-SafeDisplay $f.Room) + '] ' + (Format-MessageLine $f)) }
            }
            # 찾은 낱말은 기록하지 않는다(개수만).
            if (-not $ForMenu) { Write-KitLog -Level 'info' -Command 'search' -Result ('count=' + $found.Count) }
            return 0
        })
}

# 데이터 폴더는 실제 경로를 내지 않는다: 기본 위치인지 KAKAO_KIT_HOME 으로 바꾼 것인지만 알린다.
function Get-StatusDataDirText {
    if ($env:KAKAO_KIT_HOME) { return 'KAKAO_KIT_HOME 지정' }
    return '%LOCALAPPDATA%\KakaoKit'
}

# 설치 정보는 한 번만 읽고 같은 버전으로 모드를 판정한다. 경로와 방 이름은 내보내지 않는다.
# sendLocked: 실제 보내기가 AI 에게 잠겨 있는가(보내기 승인이 없거나 시험해 본 적 없는 카카오톡 버전이라 읽기 전용이면 참). sendAllowed 는 그 반대다.
# consent 는 동의했는지만(날짜는 내지 않는다). pathRegistered·callName 은 이 터미널에서 kakao 를 바로 부를 수 있는지다(레지스트리는 읽지 않는다).
function Get-StatusJsonData {
    param([hashtable]$InstallProvider = (Get-KakaoInstallProvider), [hashtable]$SendProvider, [AllowNull()][string]$PathValue = $env:PATH, [string]$KitRoot)
    $ErrorActionPreference = 'Stop'
    $info = Get-KakaoInstallInfo -Provider $InstallProvider
    $known = $info.Source -ne 'error'
    $version = if ($info.Version -cmatch '\A[0-9]+(?:\.[0-9]+)+\z') { $info.Version }
    $send = if ($null -ne $SendProvider) { $SendProvider } else { Get-DefaultSendProvider }
    $mode = if (Test-KakaoVersionVerified -Version $version) { 'full' } else { 'readonly' }
    $locked = (-not [bool](& $send.Ready)) -or ($mode -cne 'full')
    $onPath = if ($PSBoundParameters.ContainsKey('KitRoot')) { Test-KitFolderOnPath -PathValue $PathValue -KitRoot $KitRoot } else { Test-KitFolderOnPath -PathValue $PathValue }
    return [ordered]@{
        kitVersion = Get-KitVersion
        kakaoVersion = $version
        installed = if ($known) { $info.Installed } else { $null }
        running = if ($known) { $info.Running } else { $null }
        mode = $mode
        roomCount = @(Get-ConfigRooms -Config (Get-KitConfig)).Count
        consent = [bool](Test-KitConsent)
        sendLocked = $locked
        sendAllowed = -not $locked
        dataDir = Get-StatusDataDirText
        dataDirCustom = [bool]$env:KAKAO_KIT_HOME
        pathRegistered = $onPath
        callName = if ($PSBoundParameters.ContainsKey('KitRoot')) { Get-CallName -PathValue $PathValue -KitRoot $KitRoot } else { Get-CallName -PathValue $PathValue }
    }
}

# 환경 점검(최소판): 읽기만 한다. 로그인 확인·모니터/DPI·최근 오류는 10단계에서 덧붙인다.
function Invoke-StatusCommand {
    param([string[]]$Argv = @(), [hashtable]$InstallProvider, [string[]]$VerifiedList, [hashtable]$SendProvider, [switch]$ForMenu)
    $ErrorActionPreference = 'Stop'
    return (Invoke-InfoGuarded -Name 'status' -ForMenu:$ForMenu -Body {
            if ($Argv.Count -ne 0) { Stop-InfoUsage -Usage $script:UsageStatus }
            $infoArgs = @{}
            if ($null -ne $InstallProvider) { $infoArgs.Provider = $InstallProvider }
            $modeArgs = @{} + $infoArgs
            if ($null -ne $VerifiedList) { $modeArgs.VerifiedList = $VerifiedList }
            $info = Get-KakaoInstallInfo @infoArgs
            $mode = Get-KitMode @modeArgs
            $send = if ($null -ne $SendProvider) { $SendProvider } else { Get-DefaultSendProvider }

            Write-Host (Get-Msg -Key 'report.kit' -FormatArgs @(Get-KitVersion))
            if ($info.Installed) {
                $v = if ($null -ne $info.Version -and (-not $ForMenu -or $info.Version -cmatch '\A[0-9]+(?:\.[0-9]+)+\z')) { $info.Version } else { Get-Msg -Key 'report.unknown' }
                Write-Host (Get-Msg -Key 'report.kakao' -FormatArgs @($v))
            }
            else { Write-Host (Get-Msg -Key 'status.notInstalled') }
            Write-Host (Get-Msg -Key 'status.running' -FormatArgs @($(if ($info.Running) { Get-Msg -Key 'report.yes' } else { Get-Msg -Key 'report.no' })))
            Write-Host (Get-Msg -Key $(if ($mode -ceq 'full') { 'status.mode.full' } else { 'status.mode.readonly' }))
            # 카카오톡이 없으면 키트를 새로 받아도 풀리지 않는다: update 대신 카카오톡 받는 곳을 알려 준다.
            if (-not $info.Installed) { Write-Host (Get-Msg -Key 'status.download') }
            elseif ($mode -cne 'full') { Write-Host (Get-Msg -Key 'status.next' -FormatArgs @(Convert-KitCallText -Text 'kakao update')) }

            $names = @(Get-ConfigRooms -Config (Get-KitConfig) | ForEach-Object { [string]$_.name })
            $aiRead = @($names | Where-Object { Test-RoomAllowed -Name $_ -Action 'read' -Caller 'ai' }).Count
            $aiSend = @($names | Where-Object { Test-RoomAllowed -Name $_ -Action 'send' -Caller 'ai' }).Count
            Write-Host (Get-Msg -Key 'status.rooms' -FormatArgs @($names.Count))
            Write-Host (Get-Msg -Key 'status.aiRead' -FormatArgs @($aiRead))
            Write-Host (Get-Msg -Key 'status.aiSend' -FormatArgs @($aiSend))
            if (-not [bool](& $send.Ready)) { Write-Host (Get-Msg -Key 'status.sendLocked') }
            # 같은 정보를 더 보여 주고, 막힌 줄 옆에 다음 명령을 한 줄 적는다(--json 의 consent·dataDir·callName 과 같은 내용).
            $consented = [bool](Test-KitConsent)
            Write-Host (Get-Msg -Key 'status.consent' -FormatArgs @($(if ($consented) { Get-Msg -Key 'report.yes' } else { Get-Msg -Key 'report.no' })))
            if (-not $consented) { Write-Host (Get-Msg -Key 'status.next' -FormatArgs @(Convert-KitCallText -Text 'kakao consent --human')) }
            if ($names.Count -eq 0) { Write-Host (Get-Msg -Key 'status.next' -FormatArgs @(Convert-KitCallText -Text 'kakao rooms add <방 이름> --type normal --human')) }
            Write-Host (Get-Msg -Key 'status.dataDir' -FormatArgs @(Get-StatusDataDirText))
            $onPath = Test-KitFolderOnPath
            Write-Host (Get-Msg -Key 'status.call' -FormatArgs @(Get-CallName))
            if (-not $onPath) { Write-Host (Get-Msg -Key 'status.next' -FormatArgs @(Convert-KitCallText -Text 'kakao path add --human')) }
            return 0
        })
}
