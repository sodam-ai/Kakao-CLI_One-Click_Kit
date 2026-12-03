# export 를 사람이 직접 처음 실행하기 전의 "읽기 전용 사전 점검". 키·마우스 입력, 창 조작, 설정·자료 파일 쓰기를 하지 않는다.
# 하는 일: 카카오톡 창 상태, 데이터 폴더, 사용 동의, 방 허용, 동작 모드(버전)를 읽어 "지금 실행해도 되는지" 한 줄씩 알려 준다.
# 쓰는 법(사람이 직접): 이 폴더에서  powershell -NoProfile -ExecutionPolicy Bypass -File tools\Precheck-Export.ps1  를 실행하고, 물어보면 방 이름을 입력한다.
# 출력에는 방 이름, 창 제목, 대화 내용이 없다(개수와 통과/중단 표시만). 방 이름은 명령줄이 아니라 물음에 입력받는다(명령줄은 실행 기록에 남을 수 있다).
# 이 도구가 알 수 없는 것(같은 이름의 방이 목록에 하나뿐인지)은 "사람 확인"으로 따로 알린다.

$script:PrecheckMainTitle = '카카오톡'
$script:PrecheckDialogTitle = '다른 이름으로 저장'

# $Facts: Windows(창 목록), DataDirOk, ConsentOk, RoomAllowed(bool), Mode('full'|'readonly'), ReceivedCount(int, 모르면 -1)
# 돌려주는 것: 항목 목록. 각 항목 = Kind('must'|'info'|'manual'), Ok(bool), Text, Hint
function Get-ExportPrecheck {
    param([Parameter(Mandatory)][string]$Room, [Parameter(Mandatory)][hashtable]$Facts)
    $windows = @($Facts.Windows)
    $isDialog = { [string]$_.Title -ceq $script:PrecheckDialogTitle -and [string]$_.Class -ceq '#32770' }
    $mainCount = @($windows | Where-Object { [string]$_.Title -ceq $script:PrecheckMainTitle -and [string]$_.Class -cne '#32770' }).Count
    $roomCount = @($windows | Where-Object { [string]$_.Class -cne '#32770' -and [string]$_.Title -cne $script:PrecheckMainTitle -and (Test-SameRoomName ([string]$_.Title) $Room) }).Count
    $dialogCount = @($windows | Where-Object $isDialog).Count
    $items = New-Object System.Collections.Generic.List[object]
    function Add-Item($kind, $ok, $text, $hint) { $items.Add([pscustomobject]@{ Kind = $kind; Ok = [bool]$ok; Text = $text; Hint = $hint }) }
    Add-Item 'must' ($mainCount -eq 1) '카카오톡 메인 창(채팅 목록)이 하나 보입니다' ('지금 ' + $mainCount + '개입니다. 카카오톡을 켜고 로그인한 뒤 채팅 목록 창이 화면에 보이게 하세요(작업 표시줄 아래쪽 트레이에 숨어 있으면 창이 보이지 않습니다).')
    Add-Item 'must' ($roomCount -eq 0) '점검할 방의 창이 열려 있지 않습니다(export 가 직접 엽니다)' ('지금 ' + $roomCount + '개 열려 있습니다. 그 방 창을 닫고 다시 점검하세요.')
    Add-Item 'must' ($dialogCount -eq 0) '"다른 이름으로 저장" 창이 떠 있지 않습니다' ('지금 ' + $dialogCount + '개 떠 있습니다. "취소"를 눌러 닫고 다시 점검하세요.')
    Add-Item 'must' ([bool]$Facts.DataDirOk) '키트 데이터 폴더가 내 PC 드라이브의 영문 경로입니다' '데이터 폴더가 네트워크 폴더이거나 영문이 아닌 경로입니다. 이 상태로는 export 가 입력 전에 멈춥니다.'
    Add-Item 'must' ([bool]$Facts.ConsentOk) '사용 동의가 기록되어 있습니다' '먼저 kakao consent --human 으로 사람이 동의해야 합니다.'
    Add-Item 'must' ([bool]$Facts.RoomAllowed) '그 방이 허용 목록에 있고 사람이 읽을 수 있습니다' '허용 목록에 없습니다. 사람이 직접 등록해야 합니다(kakao rooms add <방> --type ... --self-only --human, 안내서 참고). 이대로 export 하면 입력 전에 멈춥니다.'
    if ([string]$Facts.Mode -ceq 'full') { Add-Item 'info' $true '카카오톡 버전이 시험 완료 목록에 있습니다' '' }
    else { Add-Item 'info' $true '카카오톡 버전이 시험 완료 목록에 없습니다: 실행 중 "그래도 계속하려면 y" 질문이 나오는 것이 정상입니다(AI 는 이 상태에서 export 할 수 없습니다)' '' }
    $recv = [int]$Facts.ReceivedCount
    if ($recv -ge 0) { Add-Item 'info' $true ('"카카오톡 받은 파일" 폴더의 파일 수: ' + $recv + '개(실행 전후 비교용)') '' }
    Add-Item 'manual' $true '사람 확인: 카카오톡 채팅 목록에 이 이름의 방이 하나뿐이고, 나만 있는 방입니다' '이 도구는 같은 이름의 다른 방을 알아낼 수 없습니다. 같은 이름의 방이 둘 이상이면 실행하지 마세요(엉뚱한 방이 열릴 수 있습니다).'
    return , @($items.ToArray())
}

function Format-ExportPrecheck {
    param([Parameter(Mandatory)][object[]]$Items)
    $lines = @()
    foreach ($i in $Items) {
        if ($i.Kind -ceq 'must') { if ($i.Ok) { $lines += ('[통과] ' + $i.Text) } else { $lines += ('[중단] ' + $i.Text + ' -> ' + $i.Hint) } }
        elseif ($i.Kind -ceq 'info') { $lines += ('[참고] ' + $i.Text) }
        else { $lines += ('[사람 확인] ' + $i.Text + ' -> ' + $i.Hint) }
    }
    $blocked = @($Items | Where-Object { $_.Kind -ceq 'must' -and -not $_.Ok }).Count
    if ($blocked -eq 0) { $lines += '결과: 자동으로 볼 수 있는 조건은 모두 통과했습니다. "사람 확인"을 마쳤으면 실행해도 됩니다.' }
    else { $lines += ('결과: 아직 실행하지 마세요(막힌 항목 ' + $blocked + '개).') }
    return @($lines)
}

# 점(.)으로 불러오면(시험) 함수만 정의하고 끝난다.
if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
    $room = Read-Host '점검할 방의 이름'
    if ([string]::IsNullOrEmpty($room)) { Write-Host '방 이름이 비어 있어 아무것도 하지 않았습니다.'; exit 1 }
    $libDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'src\lib'
    foreach ($n in 'Messages.ko', 'Paths', 'Errors', 'Config', 'Log', 'Clip', 'Win32', 'Guard', 'Status', 'Room', 'InputProbe', 'Parse', 'Export', 'Exporter', 'ExportCommand') { . (Join-Path $libDir ($n + '.ps1')) }
    $facts = @{ Windows = @(); DataDirOk = $false; ConsentOk = $false; RoomAllowed = $false; Mode = 'readonly'; ReceivedCount = -1 }
    try { $facts.Windows = @(Get-KakaoWindows) } catch { }
    try { $facts.DataDirOk = [bool](Test-ExportDataDirLocal -Path ([string](Get-KitPaths).DataDir)) } catch { }
    try { $facts.ConsentOk = -not [string]::IsNullOrEmpty([string](Get-KitConfig).consentAcceptedAt) } catch { }
    try { $facts.RoomAllowed = [bool](Test-RoomAllowed -Name $room -Action 'read' -Caller 'human') } catch { }
    try { $facts.Mode = [string](Get-KitMode) } catch { }
    try {
        $recvDir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) '카카오톡 받은 파일'
        if (Test-Path -LiteralPath $recvDir) { $facts.ReceivedCount = @(Get-ChildItem -LiteralPath $recvDir -File).Count }
    } catch { }
    $items = Get-ExportPrecheck -Room $room -Facts $facts
    Format-ExportPrecheck -Items $items | ForEach-Object { Write-Host $_ }
    if (@($items | Where-Object { $_.Kind -ceq 'must' -and -not $_.Ok }).Count -gt 0) { exit 2 }
    exit 0
}