# Clip.Tests.ps1 의 네이티브 시험 본체. _ClipStation.ps1 이 새 창 스테이션에서 띄운다. 결과는 '이름=값' 줄로 OutFile 에 적는다.
# 자기 창 스테이션이 WinSta0(사용자 화면)이면 클립보드에 손대지 않고 끝난다. 여기의 글·자료는 모두 지어낸 것이다.
param([Parameter(Mandatory)][string]$LibDir, [Parameter(Mandatory)][string]$OutFile)
$ErrorActionPreference = 'Stop'
$lines = New-Object 'System.Collections.Generic.List[string]'
function Save-Result([string]$Name, $Value) {
    $lines.Add($Name + '=' + [string]$Value)
    [System.IO.File]::WriteAllLines($OutFile, $lines, [System.Text.Encoding]::UTF8)
}
try {
    . (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) '_ClipStation.ps1')
    $station = [KakaoKitTestStation]::CurrentName()
    if ([string]::IsNullOrEmpty($station) -or $station -ieq 'WinSta0') { Save-Result 'error' 'not isolated'; exit 3 }
    Save-Result 'isolated' $true
    foreach ($n in 'Messages.ko', 'Paths', 'Errors', 'Log', 'Clip') { . (Join-Path $LibDir ($n + '.ps1')) }

    function New-Item13([string]$Text) { New-Object 'KakaoKitClip+Item' -Property @{ Id = [uint32]13; Data = [System.Text.Encoding]::Unicode.GetBytes($Text + "`0"); Required = $true } }
    function New-Named([string]$Name, [byte[]]$Data, [switch]$Required) { New-Object 'KakaoKitClip+Item' -Property @{ Name = $Name; Data = $Data; Required = [bool]$Required } }
    function New-Numbered([uint32]$Id, [switch]$Required) { New-Object 'KakaoKitClip+Item' -Property @{ Id = $Id; Data = [byte[]](1, 2, 3, 4); Required = [bool]$Required } }
    # CF_ENHMETAFILE 에 메모리 핸들을 주면 윈도우가 받지 않는다: 형식 하나가 실제로 안 들어가는 상황을 만든다.
    function New-Refused([switch]$Required) { New-Numbered 14 -Required:$Required }
    function Get-Now { [KakaoKitClip]::Capture(64MB) }
    # 지금 번호를 확인하고 덮어쓴다(시험 준비용).
    function Set-Clip([object[]]$Items) {
        $r = [KakaoKitClip]::Write($null, (Get-Now).Sequence, [KakaoKitClip+Item[]]$Items, $null)
        if ($r.Status -ne 0) { throw ('setup write status ' + $r.Status) }
    }
    function Get-Bytes($Capture) { (@($Capture.Formats | ForEach-Object { '{0}:{1}' -f $_.Id, ([Convert]::ToBase64String($_.Data)) }) | Sort-Object) -join ';' }
    function Get-Text { [System.Windows.Forms.Clipboard]::GetText() }
    function Get-Warned { (@(Get-KitWarningEntries) | ForEach-Object Key) -join ',' }

    $marks = 'CanIncludeInClipboardHistory', 'CanUploadToCloudClipboard', 'ExcludeClipboardContentFromMonitorProcessing', 'Clipboard Viewer Ignore'
    $custom = New-Object byte[] 4096
    (New-Object Random 7).NextBytes($custom)
    $original = @(
        (New-Named 'HTML Format' ([System.Text.Encoding]::UTF8.GetBytes("Version:0.9`r`n<b>가짜</b>"))),
        (New-Named 'Rich Text Format' ([System.Text.Encoding]::ASCII.GetBytes('{\rtf1 {\b fake}}'))),
        (New-Named 'KakaoKit Test Private' $custom)
    ) + @($marks | ForEach-Object { New-Named $_ ([byte[]](1, 0, 0, 0)) -Required }) + @((New-Item13 'ORIGINAL'))

    # 그대로 되돌리기
    Set-Clip $original
    $before = Get-Bytes (Get-Now)
    $during = Use-TextClipboard -Text 'PASTE-ME' -Action { (Get-Text) -ceq 'PASTE-ME' }
    Save-Result 'roundtrip.during' $during
    Save-Result 'roundtrip.same' ((Get-Bytes (Get-Now)) -ceq $before)
    Save-Result 'roundtrip.warnings' @(Get-KitWarnings).Count

    # 작업 중에 비움
    Clear-KitWarnings
    Set-Clip $original
    Use-TextClipboard -Text 'PASTE-ME' -Action { [System.Windows.Forms.Clipboard]::Clear() }
    Save-Result 'cleared.empty' (@((Get-Now).Formats).Count -eq 0 -and (Get-Text) -ceq '')
    Save-Result 'cleared.warn' (Get-Warned)
    Clear-KitWarnings
    # 비운 클립보드(.NET 은 장부 형식을 남긴다)에서 다음 작업이 거부되지 않는다
    [System.Windows.Forms.Clipboard]::Clear()
    Use-TextClipboard -Text 'PASTE-ME' -Action { }
    Save-Result 'cleared.nextRun' ('{0},{1}' -f (Get-Text).Length, @(Get-KitWarnings).Count)

    # 확인할 수 없거나 달라진 번호
    Set-Clip $original
    $snap = Get-ClipboardSnapshot
    Save-Result 'guard.zero' (Set-KitClipboardText -Text 'PASTE-ME' -ExpectSequence 0).Status
    Save-Result 'guard.stale' (Set-KitClipboardText -Text 'PASTE-ME' -ExpectSequence ($snap.Sequence - 1)).Status
    $token = [guid]::NewGuid().ToByteArray()
    $w = Set-KitClipboardText -Text 'PASTE-ME' -Token $token -ExpectSequence $snap.Sequence
    Save-Result 'guard.restoreOtherNumber' (Restore-ClipboardSnapshot -Snapshot $snap -Token $token -ExpectSequence ($w.Sequence + 1))
    Save-Result 'guard.restoreSameNumber' (Restore-ClipboardSnapshot -Snapshot $snap -Token $token -ExpectSequence $w.Sequence)
    $snap = Get-ClipboardSnapshot
    $w = Set-KitClipboardText -Text 'PASTE-ME' -Token $token -ExpectSequence $snap.Sequence
    [System.Windows.Forms.Clipboard]::Clear()
    Save-Result 'guard.restoreAfterClear' (Restore-ClipboardSnapshot -Snapshot $snap -Token $token -ExpectSequence $w.Sequence)
    Save-Result 'guard.stillEmpty' (@((Get-Now).Formats).Count -eq 0)
    # 형식이 하나도 없게 비운 경우(다른 프로그램의 EmptyClipboard)
    Set-Clip $original
    $snap = Get-ClipboardSnapshot
    $w = Set-KitClipboardText -Text 'PASTE-ME' -Token $token -ExpectSequence $snap.Sequence
    Set-Clip @()
    Save-Result 'guard.restoreAfterEmpty' (Restore-ClipboardSnapshot -Snapshot $snap -Token $token -ExpectSequence $w.Sequence)
    Save-Result 'guard.restoreAfterEmptyNoNumber' (Restore-ClipboardSnapshot -Snapshot $snap -Token $token)
    Save-Result 'guard.emptyStays' (@((Get-Now).Formats).Count -eq 0)

    # 필수 형식 실패: 글을 올리지 않고 같은 잠금 안에서 원본을 쓴다
    Set-Clip $original
    $saved = Get-Now
    $r = [KakaoKitClip]::Write($null, $saved.Sequence, [KakaoKitClip+Item[]]@((New-Refused -Required), (New-Item13 'PASTE-ME')), $saved.Formats)
    Save-Result 'partial.status' $r.Status
    Save-Result 'partial.original' ((Get-Bytes (Get-Now)) -ceq (Get-Bytes $saved))

    $r = [KakaoKitClip]::Write($null, (Get-Now).Sequence, [KakaoKitClip+Item[]]@((New-Refused -Required)), [KakaoKitClip+Item[]]@((New-Refused -Required)))
    Save-Result 'partial.both' $r.Status
    Save-Result 'partial.bothEmpty' (@((Get-Now).Formats).Count -eq 0)
    $r = [KakaoKitClip]::Write($null, (Get-Now).Sequence, [KakaoKitClip+Item[]]@((New-Refused), (New-Item13 'KEPT')), $null)
    Save-Result 'partial.optional' (('{0},{1},{2}' -f $r.Status, $r.Dropped, ((Get-Text) -ceq 'KEPT')))

    # 제외 표시: 상한이 아무리 작아도 남는다
    Set-Clip $original
    $small = [KakaoKitClip]::Capture(1)
    $head = @($small.Formats | Select-Object -First $marks.Count)
    $markIds = @($marks | ForEach-Object { [System.Windows.Forms.DataFormats]::GetFormat($_).Id })
    Save-Result 'marks.first' ((@($head | ForEach-Object { [int]$_.Id } | Sort-Object) -join ',') -ceq (@($markIds | Sort-Object) -join ','))
    Save-Result 'marks.required' (@($head | Where-Object { $_.Required }).Count -eq $marks.Count)
    Save-Result 'marks.same' (@($head | Where-Object { (@($_.Data) -join ' ') -ceq '1 0 0 0' }).Count -eq $marks.Count)
    Save-Result 'marks.customDropped' (@($small.Formats | Where-Object { $_.Data.Length -eq 4096 }).Count -eq 0 -and $small.Skipped -gt 0)
    Set-Clip @((New-Named 'CanIncludeInClipboardHistory' (New-Object byte[] 70000)), (New-Item13 'ORIGINAL'))
    Save-Result 'marks.unreadable' (@((Get-Now).Formats[0].Data) -join ' ')

    # 분류: 잠금 안에서 거부하고 내용은 읽지 않는다
    function Save-Kind([string]$Name, [object[]]$Items) {
        Set-Clip $Items
        $c = Get-Now
        Save-Result $Name ('{0},{1}' -f $c.NonText, @($c.Formats).Count)
    }
    Save-Kind 'kind.tiffWithText' @((New-Numbered 6), (New-Item13 'ORIGINAL'))
    Save-Kind 'kind.riffWithText' @((New-Numbered 11), (New-Item13 'ORIGINAL'))
    Save-Kind 'kind.privateOnly' @((New-Named 'KakaoKit Test Private' ([byte[]](1, 2, 3))))
    Save-Kind 'kind.marksOnly' @((New-Named 'CanIncludeInClipboardHistory' ([byte[]](0, 0, 0, 0))))
    Set-Clip @((New-Object 'KakaoKitClip+Item' -Property @{ Id = [uint32]1; Data = [byte[]](65, 66, 0) }))
    Save-Result 'kind.ansiText' (Get-Now).NonText
    Save-Kind 'kind.empty' @()

    Save-Result 'done' $true
    exit 0
}
catch {
    Save-Result 'error' ('{0} at line {1}: {2}' -f $_.Exception.GetType().Name, $_.InvocationInfo.ScriptLineNumber, $_.Exception.Message)
    exit 1
}
