# 오류 코드 한 표: 키트가 멈출 때 쓰는 문구 키마다 점 코드·종료 코드·다시 시도 가능 여부·다음에 할 일을 한곳에 둔다(K-075 PR 03).
# 이 표는 읽기만 하는 정보다: 카카오톡·설정·기록·파일을 건드리지 않는다. 시험(ErrorCodes.Tests.ps1)이 소스의 모든 멈춤 키가 여기 있는지, 종료 코드가 같은지 훑어 본다.
#
# 한 줄 = 키|점 코드(영문)|종료 코드|retry|사람 필요(needsHuman)|다음에 할 일(next)    '-' 는 없음(null)
#  - 종료 코드: 0 성공, 1 사용법, 2 안전장치 중단·보내기 불명, 3 환경 문제, 4 미검증 버전 잠금, 5 사용 동의 필요, 6 권한 없음, 7 사람만 할 수 있는 일,
#    8 비대화 모드 포커스 필요(예약: 아직 던지는 곳이 없다. 사용은 K-075 PR 07).
#  - retry: same(원인을 없앤 뒤 같은 명령을 다시 해도 된다. 보낼 시도 번호를 저장하기 전의 거절만) | never(그 밖 전부, 표에 없는 키도 never).
#  - 사람 필요: consent | human | focusKakao | approval | -
#  - next: 한 줄 명령 하나. 보내기 명령(kakao send)과 --yes 는 절대 담지 않는다(같은 글을 다시 보내게 하지 않는다). 방 이름·경로·대화 글은 담지 않는다.
$script:KitErrorRows = @(
    'cmd.argInvalid|usage.invalid|1|never|-|kakao help'
    'open.argInvalid|usage.invalid|1|never|-|kakao help'
    'send.argInvalid|usage.invalid|1|never|-|kakao help'
    'send.stdinInvalid|usage.invalid|1|never|-|kakao help'
    'send.fileInvalid|usage.invalid|1|never|-|kakao help'
    'send.textRemoved|usage.invalid|1|never|-|kakao help'
    'error.noCommand|usage.noCommand|1|never|-|kakao help'
    'error.unknownCommand|usage.unknownCommand|1|never|-|kakao help'
    'help.extraArgs|usage.invalid|1|never|-|kakao help'
    'login.usage|usage.invalid|1|never|-|kakao help'
    'update.usage|usage.invalid|1|never|-|kakao help'
    'menu.usage|usage.invalid|1|never|-|kakao help'
    'menu.invalid|usage.invalid|1|never|-|kakao help'
    'menu.console|human.needsKeyboard|7|never|human|kakao help'
    'export.optionInvalid|usage.invalid|1|never|-|kakao help'
    'search.keywordEmpty|usage.invalid|1|never|-|kakao help'
    'export.declined|export.declined|1|never|-|-'
    'error.roomNameInvalid|room.nameInvalid|1|never|-|kakao rooms list'
    'error.roomTypeInvalid|room.typeInvalid|1|never|-|kakao rooms list'
    'error.roomExists|room.exists|1|never|-|kakao rooms list'
    'error.roomNotFound|room.notFound|1|same|-|kakao rooms list'
    'error.permissionInvalid|permission.invalid|1|never|-|kakao rooms list'
    'send.callerRequired|send.callerRequired|1|never|-|kakao help'
    'send.attemptInvalid|send.attemptInvalid|1|never|-|kakao help'
    'send.textInvalid|send.textInvalid|1|never|-|kakao help'
    'send.confirmRequired|send.confirmRequired|1|same|approval|-'
    'send.draftUnknown|permission.denied|6|same|-|kakao rooms list'
    'room.notAllowed|permission.denied|6|same|-|kakao rooms list'
    'export.notAllowed|permission.denied|6|never|-|kakao rooms list'
    'error.consentRequired|consent.required|5|same|consent|kakao consent --human'
    'error.humanOnly|human.required|7|never|human|kakao help'
    'error.humanNeedsConsole|human.needsKeyboard|7|never|human|kakao help'
    'error.sendLocked|send.versionLocked|4|same|-|kakao status'
    'export.unverifiedAi|export.unverifiedAi|4|never|-|kakao status'
    'send.notReady|send.notReady|3|same|-|kakao status'
    'error.configBusy|config.busy|3|never|-|-'
    'error.configCorrupt|config.corrupt|3|never|-|kakao status'
    'error.configSaveFailed|config.saveFailed|3|never|-|kakao status'
    'export.pathNotAscii|export.pathNotAscii|3|never|-|kakao status'
    'export.noExport|export.none|3|never|-|kakao status'
    'export.roomMismatch|export.roomMismatch|3|never|-|-'
    'export.storeFailed|export.storeFailed|3|never|-|kakao status'
    'ocr.failed|ocr.failed|3|never|-|kakao status'
    'room.ocrUnavailable|ocr.unavailable|3|never|-|kakao status'
    'room.mainNotFound|room.mainNotFound|3|never|-|kakao status'
    'room.openTimeout|room.openTimeout|3|never|-|kakao status'
    'parse.fileNotFound|parse.fileNotFound|3|never|-|-'
    'parse.notExport|parse.notExport|3|never|-|-'
    'path.failed|path.failed|3|never|-|kakao path status'
    'path.partial|path.partial|3|never|-|kakao path status'
    'path.add.changed|path.changed|3|never|-|kakao path status'
    'path.remove.changed|path.changed|3|never|-|kakao path status'
    'path.tooLong|path.tooLong|3|never|-|kakao path status'
    'path.unsafe|path.unsafe|3|never|-|kakao path status'
    'uninstall.aliasPath|uninstall.aliasPath|3|never|-|kakao uninstall'
    'uninstall.kakaoUnverified|uninstall.kakaoUnverified|3|never|-|kakao uninstall'
    'uninstall.notOwned|uninstall.notOwned|3|never|-|kakao uninstall'
    'uninstall.unsafeFolder|uninstall.unsafeFolder|3|never|-|kakao uninstall'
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
    'send.attemptRepeated|send.attemptRepeated|2|never|-|-'
    'send.baselineFailed|send.baselineFailed|2|never|-|-'
    'send.draftFound|send.draftFound|2|never|-|-'
    'send.draftNotConfirmed|send.draftNotConfirmed|2|never|-|-'
    'send.draftRecheck|send.draftRecheck|2|never|-|-'
    'send.enterTooLate|send.enterTooLate|2|never|-|-'
    'send.keyTooLate|send.keyTooLate|2|never|-|-'
    'send.lockNotHeld|send.lockNotHeld|2|same|-|-'
    'send.noInputFocus|send.noInputFocus|2|never|-|-'
    'send.sameTextRecent|send.sameTextRecent|2|never|-|-'
    'send.stateUnusable|send.stateUnusable|2|never|-|-'
    'send.tooSoon|send.tooSoon|2|same|-|-'
    'guard.clickCovered|guard.blocked|2|never|-|-'
    'guard.clickRange|guard.blocked|2|never|-|-'
    'guard.clickWaitTimeout|guard.blocked|2|never|-|-'
    'guard.closeNotKakao|guard.blocked|2|never|-|-'
    'guard.cursorMoved|guard.blocked|2|never|-|-'
    'guard.keyNotAllowed|guard.blocked|2|never|-|-'
    'guard.keyNotAllowedNative|guard.blocked|2|never|-|-'
    'guard.keysHeld|guard.blocked|2|never|-|-'
    'guard.locked|guard.locked|2|never|-|-'
    'guard.noBaseline|guard.blocked|2|never|-|-'
    'guard.noExpectedTitle|guard.blocked|2|never|-|-'
    'guard.notForeground|guard.blocked|2|never|-|-'
    'guard.processMismatch|guard.blocked|2|never|-|-'
    'guard.sendFailed|guard.blocked|2|never|-|-'
    'guard.titleMismatch|guard.blocked|2|never|-|-'
    'guard.userBusy|guard.userBusy|2|never|-|-'
    'guard.userInterference|guard.userInterference|2|never|-|-'
    'clip.busy|clipboard.failed|3|never|-|-'
    'clip.nonText|clipboard.failed|3|never|-|-'
    'clip.notSta|clipboard.failed|3|never|-|-'
    'clip.restoreFailed|clipboard.failed|3|never|-|-'
    'clip.setFailed|clipboard.failed|3|never|-|-'
)

# 점 코드와 종료 코드로 쓰이는 이름. 8 은 예약이다.
$script:KitExitCodeNames = @{ 0 = 'ok'; 1 = 'usage'; 2 = 'guard'; 3 = 'environment'; 4 = 'versionLock'; 5 = 'consent'; 6 = 'permission'; 7 = 'human'; 8 = 'focus' }
$script:KitReservedExitCodes = @(8)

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
function Get-KitErrorInfo {
    param([AllowNull()][AllowEmptyString()][string]$Key)
    if ([string]::IsNullOrEmpty($Key) -or -not $script:KitErrorTable.ContainsKey($Key)) { return $null }
    return $script:KitErrorTable[$Key]
}
