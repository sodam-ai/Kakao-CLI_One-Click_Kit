# 오류 코드 한 표: 키트가 멈출 때 쓰는 문구 키마다 점 코드·종료 코드·다시 시도 가능 여부·다음에 할 일을 한곳에 둔다(K-075 PR 03).
# 이 표는 읽기만 하는 정보다: 카카오톡·설정·기록·파일을 건드리지 않는다. 시험(ErrorCodes.Tests.ps1)이 소스의 모든 멈춤 키가 여기 있는지, 종료 코드가 같은지 훑어 본다.
#
# 한 줄 = 키|점 코드(영문)|종료 코드|retry|사람 필요(needsHuman)|다음에 할 일(next)    '-' 는 없음(null)
#  - 종료 코드: 0 성공, 1 사용법, 2 안전장치 중단·보내기 불명, 3 환경 문제, 4 미검증 버전 잠금, 5 사용 동의 필요, 6 권한 없음, 7 사람만 할 수 있는 일,
#    8 비대화 모드 포커스 필요(--non-interactive 또는 KAKAO_NON_INTERACTIVE=1 에서 카카오톡이 맨 앞이 아님).
#  - retry: same(원인을 없앤 뒤 같은 명령을 다시 해도 된다. 보낼 시도 번호를 저장하기 전의 거절만) | never(그 밖 전부, 표에 없는 키도 never).
#    같은 키라도 단계로 갈린다: 시도 번호를 저장한 뒤(AfterAttempt)에 난 멈춤은 표가 same 이어도 never 다(예: 저장 뒤 방 권한이 바뀌어 room.notAllowed).
#    Get-KitErrorInfo -AfterAttempt 가 그 규칙을 한 곳에서 적용하고, Send.ps1 이 저장 직전에 예외에 표시(Data['kitAfterAttempt'])를 붙인다.
#  - 사람 필요: consent | human | focusKakao | approval | -
#  - next: 한 줄. 명령(kakao 로 시작)이거나, 보냈는지 알 수 없을 때의 고정 안내 한 줄('카카오톡에서 직접 확인'), 비대화 포커스 멈춤의 고정 안내 한 줄('카카오톡 창을 한 번 클릭한 뒤 같은 명령을 다시 실행'). 보내기 명령(kakao send)과 --yes 는 절대 담지 않는다(같은 글을 다시 보내게 하지 않는다). 방 이름·경로·대화 글은 담지 않는다.
#    next 가 '-' 인 키는 아래 면제 목록($script:KitNoNextReasons)에 이유를 적는다. 시험이 표와 목록을 전부 맞춰 본다(새 키는 next 나 이유 중 하나가 꼭 있어야 한다).
$script:KitErrorRows = @(
    'cmd.argInvalid|usage.invalid|1|never|-|kakao help'
    'open.argInvalid|usage.invalid|1|never|-|kakao help'
    'send.argInvalid|usage.invalid|1|never|-|kakao help'
    'send.stdinInvalid|usage.invalid|1|never|-|kakao help'
    'send.fileInvalid|usage.invalid|1|never|-|kakao help'
    'send.textRemoved|usage.invalid|1|never|-|kakao help'
    'error.unknownCommand|usage.unknownCommand|1|never|-|kakao help'
    'help.extraArgs|usage.invalid|1|never|-|kakao help'
    'help.unknownTopic|usage.unknownCommand|1|never|-|kakao help'
    'help.unknownSub|usage.invalid|1|never|-|kakao help'
    'login.usage|usage.invalid|1|never|-|kakao help'
    'update.usage|usage.invalid|1|never|-|kakao help'
    'menu.usage|usage.invalid|1|never|-|kakao help'
    'menu.invalid|usage.invalid|1|never|-|kakao help'
    'menu.console|human.needsKeyboard|7|never|human|kakao help'
    'export.optionInvalid|usage.invalid|1|never|-|kakao help'
    'search.keywordEmpty|usage.invalid|1|never|-|kakao help'
    'search.limitInvalid|usage.invalid|1|never|-|kakao help'
    'export.declined|export.declined|1|never|-|-'
    'consent.argInvalid|usage.invalid|1|never|-|kakao help'
    'consent.declined|consent.declined|1|never|-|kakao consent --human'
    'menu.cancelled|menu.cancelled|1|never|-|-'
    'menu.import.noRooms|menu.importNoRoom|1|never|-|kakao menu'
    'menu.import.noReadable|menu.importNoRoom|1|never|-|kakao menu'
    'path.add.cancelled|path.cancelled|1|never|-|kakao path add --human'
    'path.remove.cancelled|path.cancelled|1|never|-|kakao path remove --human'
    'path.state.stale|path.stale|1|never|-|kakao path status'
    'path.state.stale.manual|path.stale|1|never|-|kakao path status'
    'path.state.pending|path.pending|1|never|-|kakao path status'
    'path.pending.stuck|path.pending|1|never|-|kakao path status'
    'path.pending.other|path.pending|1|never|-|kakao path status'
    'path.pending.removeBlocked|path.pending|1|never|-|kakao path status'
    'path.pending.clear.done|path.pending|1|never|-|kakao path status'
    'path.pending.clear.cancelled|path.cancelled|1|never|-|kakao path remove --human'
    'uninstall.cancelled|uninstall.cancelled|1|never|-|-'
    'error.roomNameInvalid|room.nameInvalid|1|never|-|kakao rooms list'
    'error.roomTypeInvalid|room.typeInvalid|1|never|-|kakao rooms list'
    'error.roomExists|room.exists|1|never|-|kakao rooms list'
    'error.roomNotFound|room.notFound|1|same|-|kakao rooms list'
    'error.permissionInvalid|permission.invalid|1|never|-|kakao rooms list'
    'send.callerRequired|send.callerRequired|1|never|-|kakao help'
    'send.attemptInvalid|send.attemptInvalid|1|never|-|kakao help'
    'send.textInvalid|send.textInvalid|1|never|-|kakao help'
    'send.confirmRequired|send.confirmRequired|1|same|approval|kakao help send'
    'send.draftUnknown|permission.denied|6|same|human|kakao rooms list'
    'room.notAllowed|permission.denied|6|same|human|kakao rooms list'
    'export.notAllowed|permission.denied|6|never|-|kakao rooms list'
    'error.consentRequired|consent.required|5|same|consent|kakao consent --human'
    'error.humanOnly|human.required|7|never|human|kakao help'
    'error.humanNeedsConsole|human.needsKeyboard|7|never|human|kakao help'
    'error.sendLocked|send.versionLocked|4|same|human|kakao status'
    'export.unverifiedAi|export.unverifiedAi|4|never|human|kakao status'
    'send.notReady|send.notReady|3|same|human|kakao status'
    'error.configBusy|config.busy|3|never|-|-'
    'error.configCorrupt|config.corrupt|3|never|-|kakao status'
    'error.configSaveFailed|config.saveFailed|3|never|-|kakao status'
    'export.pathNotAscii|export.pathNotAscii|3|never|-|kakao home check'
    'export.noExport|export.none|3|never|-|kakao status'
    'menu.noExport|export.none|3|never|-|kakao status'
    'menu.error|menu.failed|3|never|-|kakao status'
    'menu.failed|menu.failed|3|never|-|kakao menu'
    'uninstall.failed|uninstall.failed|3|never|-|kakao uninstall'
    'uninstall.runFailed|uninstall.failed|3|never|-|kakao uninstall'
    'uninstall.restored|uninstall.restored|3|never|-|kakao uninstall'
    'uninstall.changed|uninstall.changed|2|never|-|kakao uninstall'
    'uninstall.partial|uninstall.partial|2|never|-|kakao uninstall'
    'uninstall.leftover|uninstall.leftover|2|never|-|kakao uninstall'
    'export.roomMismatch|export.roomMismatch|3|never|-|kakao rooms list'
    'export.storeFailed|export.storeFailed|3|never|-|kakao status'
    'export.storeLinked|export.storeLinked|3|never|-|-'
    'export.storeUnverified|export.storeUnverified|3|never|-|-'
    'room.mainNotFound|room.mainNotFound|3|never|-|kakao status'
    'room.openTimeout|room.openTimeout|3|never|-|kakao status'
    'import.cancelled|import.cancelled|1|never|-|-'
    'import.pathInvalid|import.pathInvalid|3|never|-|kakao help import'
    'import.fileNotFound|import.fileNotFound|3|never|-|kakao help import'
    'import.fileUnreadable|import.fileUnreadable|3|never|-|kakao help import'
    'import.tooLarge|import.tooLarge|3|never|-|kakao help import'
    'import.notExport|import.notExport|3|never|-|kakao help import'
    'import.empty|import.empty|3|never|-|kakao help import'
    'import.roomMismatch|import.roomMismatch|3|never|-|kakao rooms list'
    'import.futureDate|import.futureDate|3|never|-|kakao help import'
    'import.existingUnknown|import.existingUnknown|3|never|-|kakao home check'
    'import.olderRefused|import.olderRefused|3|never|-|kakao help import'
    'import.storeFailed|import.storeFailed|3|never|-|kakao status'
    'parse.fileNotFound|parse.fileNotFound|3|never|-|kakao help export'
    'parse.notExport|parse.notExport|3|never|-|kakao help export'
    'path.failed|path.failed|3|never|-|kakao path status'
    'path.partial|path.partial|3|never|-|kakao path status'
    'path.add.changed|path.changed|3|never|-|kakao path status'
    'path.remove.changed|path.changed|3|never|-|kakao path status'
    'path.tooLong|path.tooLong|3|never|-|kakao path status'
    'path.unsafe|path.unsafe|3|never|-|kakao path status'
    'uninstall.aliasPath|uninstall.aliasPath|3|never|-|kakao uninstall'
    'uninstall.kakaoUnverified|uninstall.kakaoUnverified|3|never|-|kakao uninstall'
    'uninstall.notOwned|uninstall.notOwned|3|never|-|kakao uninstall'
    'uninstall.unsafeFolder|uninstall.unsafeFolder|3|never|-|kakao home check'
    'uninstall.unverified|uninstall.unverified|3|never|-|kakao uninstall'
    'error.unexpected|internal.unexpected|3|never|-|kakao status'
    'error.unexpectedInfo|internal.unexpected|3|never|-|kakao status'
    'export.alreadyOpen|export.alreadyOpen|2|never|-|-'
    'export.stopped|export.stopped|2|never|-|-'
    'room.ambiguousWindows|room.ambiguousWindows|2|never|-|-'
    'room.originUnclear|room.originUnclear|2|never|-|-'
    'room.searchNotClosed|room.searchNotClosed|2|never|-|-'
    'room.searchNotOpened|room.searchNotOpened|2|never|-|-'
    'room.unknownScreen|room.unknownScreen|2|never|-|-'
    'send.alreadyOpen|send.alreadyOpen|2|never|-|-'
    'send.attemptRepeated|send.attemptRepeated|2|never|human|카카오톡에서 직접 확인'
    'send.unresolvedAttempt|send.unresolvedAttempt|2|never|human|카카오톡에서 그 방을 직접 확인한 뒤 사람이 kakao send resolve --room <방 이름> --human'
    'send.resolveArgInvalid|usage.invalid|1|never|-|kakao help send'
    'send.resolve.canceled|send.resolveCanceled|7|never|human|-'
    'send.resolve.changed|send.resolveChanged|2|never|human|-'
    'send.baselineFailed|send.baselineFailed|2|never|-|-'
    'send.draftFound|send.draftFound|2|never|-|-'
    'send.draftNotConfirmed|send.draftNotConfirmed|2|never|-|-'
    'send.draftRecheck|send.draftRecheck|2|never|-|-'
    'send.enterTooLate|send.enterTooLate|2|never|human|카카오톡에서 직접 확인'
    'send.keyTooLate|send.keyTooLate|2|never|-|-'
    'send.lockNotHeld|send.lockNotHeld|2|same|-|kakao help send'
    'send.noInputFocus|send.noInputFocus|2|never|-|-'
    'send.sameTextRecent|send.sameTextRecent|2|never|human|카카오톡에서 직접 확인'
    'send.unknownResult|send.unknownResult|2|never|human|카카오톡에서 직접 확인'
    'send.unknownReopened|send.unknownResult|2|never|human|카카오톡에서 직접 확인'
    'send.stateUnusable|send.stateUnusable|2|never|-|kakao status'
    'send.storeLinked|send.storeLinked|3|never|-|-'
    'send.storeUnverified|send.storeUnverified|3|never|-|-'
    'send.tooSoon|send.tooSoon|2|same|-|-'
    'guard.clickCovered|guard.blocked|2|never|-|-'
    'guard.clickRange|guard.blocked|2|never|-|-'
    'guard.clickWaitTimeout|guard.blocked|2|never|-|-'
    'focus.required|focus.required|8|same|focusKakao|카카오톡 창을 한 번 클릭한 뒤 같은 명령을 다시 실행'
    'send.focusRequired|focus.required|8|never|focusKakao|카카오톡에서 직접 확인'
    'guard.closeNotKakao|guard.blocked|2|never|-|-'
    'guard.closeFailed|guard.blocked|2|never|-|-'
    'guard.cursorMoved|guard.blocked|2|never|-|-'
    'guard.keyNotAllowed|guard.blocked|2|never|-|-'
    'guard.keyNotAllowedNative|guard.blocked|2|never|-|-'
    'guard.keysHeld|guard.blocked|2|never|-|-'
    'guard.locked|guard.locked|2|same|-|-'
    'guard.noBaseline|guard.blocked|2|never|-|-'
    'guard.noExpectedTitle|guard.blocked|2|never|-|-'
    'guard.notForeground|guard.blocked|2|never|-|-'
    'guard.processMismatch|guard.blocked|2|never|-|-'
    'guard.sendFailed|guard.blocked|2|never|human|카카오톡에서 직접 확인'
    'guard.titleMismatch|guard.blocked|2|never|-|-'
    'guard.userBusy|guard.userBusy|2|never|-|-'
    'guard.userInterference|guard.userInterference|2|never|-|-'
    'clip.busy|clipboard.failed|3|never|-|-'
    'clip.nonText|clipboard.failed|3|never|-|-'
    'clip.notSta|clipboard.failed|3|never|-|-'
    'clip.restoreFailed|clipboard.failed|3|never|-|-'
    'clip.setFailed|clipboard.failed|3|never|-|-'
)

# next 면제 목록(키 = 이유). 여기 있는 키는 "다음에 칠 명령"이 없다: 해야 할 일이 명령이 아니라 사람의 행동이거나, 같은 명령을 바로 다시 치라고 말하면 안 되는 멈춤이다.
$script:KitNoNextReasons = @{}
foreach ($k in 'export.declined', 'import.cancelled', 'menu.cancelled', 'uninstall.cancelled', 'send.resolve.canceled') {
    $script:KitNoNextReasons[$k] = '사람이 스스로 그만둔 것이라 다음에 할 일이 없다.'
}
foreach ($k in 'export.alreadyOpen', 'send.alreadyOpen', 'room.ambiguousWindows', 'room.originUnclear', 'room.searchNotClosed') {
    $script:KitNoNextReasons[$k] = '사람이 카카오톡 창을 직접 닫거나 정리해야 한다(문구에 적혀 있다).'
}
foreach ($k in 'send.draftFound', 'send.draftNotConfirmed', 'send.draftRecheck', 'send.noInputFocus') {
    $script:KitNoNextReasons[$k] = '사람이 카카오톡 방 창의 입력란을 직접 확인해야 한다(문구에 적혀 있다).'
}
foreach ($k in 'send.baselineFailed', 'send.keyTooLate', 'send.tooSoon', 'error.configBusy') {
    $script:KitNoNextReasons[$k] = '잠시 뒤 다시 하는 것이 전부이고, 보내기 명령은 next 에 넣지 않는다.'
}
foreach ($k in 'export.storeLinked', 'export.storeUnverified') {
    $script:KitNoNextReasons[$k] = '사람이 폴더의 연결(링크)이나 권한을 직접 확인해야 하고(문구에 적혀 있다), 방 폴더 쪽 연결까지 알려 주는 kakao 명령은 없다.'
}
foreach ($k in 'send.storeLinked', 'send.storeUnverified') {
    $script:KitNoNextReasons[$k] = '사람이 데이터 폴더의 연결(링크)이나 권한을 직접 확인해야 하고(문구에 적혀 있다), 같은 보내기를 바로 다시 치라고 말하면 안 된다.'
}
$script:KitNoNextReasons['room.unknownScreen'] = '사람이 카카오톡 메인 창을 채팅·오픈채팅 탭으로 바꿔야 한다(문구에 적혀 있다).'
$script:KitNoNextReasons['room.searchNotOpened'] = '사람이 카카오톡 화면을 정리한 뒤 다시 해야 한다(공용 꼬리로 안내).'
$script:KitNoNextReasons['export.stopped'] = '멈춘 원인이 화면 상태라 사람이 정리한 뒤 다시 해야 한다(공용 꼬리로 안내).'
$script:KitNoNextReasons['send.resolve.changed'] = '사람이 방을 다시 확인해야 하며, 확인 뒤의 명령은 문구가 말한 그 명령 그대로다.'
foreach ($k in 'guard.clickCovered', 'guard.clickRange', 'guard.clickWaitTimeout', 'guard.closeNotKakao', 'guard.closeFailed', 'guard.cursorMoved', 'guard.keyNotAllowed', 'guard.keyNotAllowedNative', 'guard.keysHeld', 'guard.noBaseline', 'guard.noExpectedTitle', 'guard.notForeground', 'guard.processMismatch', 'guard.titleMismatch', 'guard.userBusy', 'guard.userInterference') {
    $script:KitNoNextReasons[$k] = '안전장치 멈춤은 사람이 손을 떼고 창을 정리하는 것이 먼저다(공용 꼬리로 안내).'
}
foreach ($k in 'clip.busy', 'clip.nonText', 'clip.restoreFailed', 'clip.setFailed') {
    $script:KitNoNextReasons[$k] = '클립보드는 사람이 비우거나 확인해야 한다.'
}
$script:KitNoNextReasons['guard.locked'] = '다른 키트 작업이 끝난 뒤 다시 하면 된다(문구에 적혀 있다).'
$script:KitNoNextReasons['clip.notSta'] = '문구에 부르는 방법(kakao.cmd)이 이미 있다.'

# 점 코드와 종료 코드로 쓰이는 이름. 예약해 둔 번호는 지금 없다.
$script:KitExitCodeNames = @{ 0 = 'ok'; 1 = 'usage'; 2 = 'guard'; 3 = 'environment'; 4 = 'versionLock'; 5 = 'consent'; 6 = 'permission'; 7 = 'human'; 8 = 'focus' }
$script:KitReservedExitCodes = @()

$script:KitErrorTable = @{}
foreach ($row in $script:KitErrorRows) {
    $p = $row.Split('|')
    $script:KitErrorTable[$p[0]] = [pscustomobject]@{
        Key = $p[0]
        Code = $p[1]
        Exit = [int]$p[2]
        Retry = $p[3]
        Human = if ($p[4] -ceq '-') { $null } else { $p[4] }
        Next = if ($p[5] -ceq '-') { $null } else { $p[5] }
    }
}

# 키의 오류 정보. 표에 없으면 $null(부르는 쪽이 종료 코드만으로 처리하고 retry 는 never 다).
# -AfterAttempt: 보낼 시도 번호를 저장한 뒤에 난 멈춤이다. 이때는 retry 가 언제나 never 다(같은 명령을 되풀이하면 같은 글이 두 번 나갈 수 있다).
function Get-KitErrorInfo {
    param([AllowNull()][AllowEmptyString()][string]$Key, [switch]$AfterAttempt)
    if ([string]::IsNullOrEmpty($Key) -or -not $script:KitErrorTable.ContainsKey($Key)) { return $null }
    $info = $script:KitErrorTable[$Key]
    if ($AfterAttempt -and $info.Retry -cne 'never') {
        return [pscustomobject]@{ Key = $info.Key; Code = $info.Code; Exit = $info.Exit; Retry = 'never'; Human = $info.Human; Next = $info.Next }
    }
    return $info
}

# 사람 화면에 덧붙이는 "다음: …" 한 줄(없으면 $null). 문구에 이미 같은 안내가 들어 있으면 되풀이하지 않는다. 방 이름·경로는 담지 않는다(표의 고정 글자뿐).
# 명령은 지금 부르는 이름(kakao 또는 .\kakao.cmd)으로 바꿔 보인다.
function Get-KitNextLine {
    param([AllowNull()][AllowEmptyString()][string]$Key, [AllowNull()][string]$Message)
    $info = Get-KitErrorInfo -Key $Key
    if ($null -eq $info -or [string]::IsNullOrEmpty($info.Next)) { return $null }
    $shown = $info.Next
    if (Test-Path -Path Function:\Convert-KitCallText) { $shown = Convert-KitCallText -Text $info.Next }
    if (-not [string]::IsNullOrEmpty($Message) -and ($Message.Contains($info.Next) -or $Message.Contains($shown))) { return $null }
    return (Get-Msg -Key 'error.next' -FormatArgs @($shown))
}

# 여러 오류에 똑같이 붙는 공용 꼬리의 문구 키(없으면 빈 목록). 사람 화면에만 붙고 --json 에는 넣지 않는다.
#  - 권한 낱말 풀이: 방 권한 때문에 멈춘 것.
#  - 보내기 주의(먼저 --dry-run, 테스트방에서만): 보내기 관련 멈춤. 단 결과를 알 수 없어 "직접 확인"만 해야 하는 것과 send resolve 는 뺀다(다시 보내기를 떠올리게 하지 않는다).
#  - 다시 하는 법: 안전장치 멈춤처럼 화면을 정리한 뒤 다시 해야 하는 것. 입력이 나갔을 수 있는 guard.sendFailed 와, 화면이 원인이 아닌 guard.locked(다른 작업 실행 중)는 뺀다.
function Get-KitTailKeys {
    param([AllowNull()][AllowEmptyString()][string]$Key)
    $info = Get-KitErrorInfo -Key $Key
    if ($null -eq $info) { return @() }
    $tails = @()
    if ($Key -cin 'room.notAllowed', 'export.notAllowed', 'error.permissionInvalid') { $tails += 'tail.permission' }
    $isSend = $Key.StartsWith('send.', [System.StringComparison]::Ordinal) -or $Key -ceq 'error.sendLocked'
    $checkOnly = $info.Next -ceq $script:KitErrorTable['send.unknownResult'].Next -or $info.Next -ceq $script:KitErrorTable['send.unresolvedAttempt'].Next
    if ($isSend -and -not $checkOnly -and -not $Key.StartsWith('send.resolve', [System.StringComparison]::Ordinal)) { $tails += 'tail.sendDryRun' }
    $isGuard = $Key.StartsWith('guard.', [System.StringComparison]::Ordinal) -and $Key -cne 'guard.sendFailed' -and $Key -cne 'guard.locked'
    if ($isGuard -or $Key -cin 'room.searchNotOpened', 'export.stopped', 'clip.busy', 'clip.setFailed') { $tails += 'tail.retry' }
    return $tails
}

# 사람 화면에서 오류 문구 뒤에 붙는 줄들: "다음: …"(있으면) + 공용 꼬리.
function Get-KitHintLines {
    param([AllowNull()][AllowEmptyString()][string]$Key, [AllowNull()][string]$Message)
    $lines = @()
    $next = Get-KitNextLine -Key $Key -Message $Message
    if ($null -ne $next) { $lines += $next }
    foreach ($tail in @(Get-KitTailKeys -Key $Key)) { $lines += (Get-Msg -Key $tail) }
    return $lines
}
