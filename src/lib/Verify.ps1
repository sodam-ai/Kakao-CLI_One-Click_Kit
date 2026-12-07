# 보낸 글 확인(VerifySent)의 "판정" 부분. 카카오톡 공식 내보내기에서 읽은 메시지 목록에서 방금 보낸 글을 찾는 순수 함수다.
# 카카오톡·클립보드·키·파일을 건드리지 않고 아무것도 기록하지 않는다(시험이 소스를 검사해 강제한다).
# 내보내기를 실제로 하는 부분(Ctrl+S, 저장 창)은 Exporter.ps1 이 하고, Send.ps1 이 보내기 "전"과 "후"에 한 번씩 불러 두 목록을 이 파일의 판정에 넘긴다.
#
# 판정은 보수적이다: 확실히 찾았을 때만 'confirmed', 그 밖에는 모두 'unknown'(= 입력은 나갔지만 확인 못 함. 자동 재시도 없음).
#  - 최종 판정(Confirm-SentMessage)은 보내기 전 목록과 보낸 뒤 목록을 비교한다. 한 번의 내보내기만으로는 확인됨이 나오지 않는다
#    (같은 분에 같은 글이 이미 있거나 옛 글 속 가짜 머리글 줄이 있어도 보내기 전 목록에 이미 있으므로 새 글로 세지 않는다).
#  - 내보낸 시각은 "분" 단위라서, 보낸 시각을 분으로 내림한 시각 이후의 메시지만 센다(예전에 같은 글이 있었다는 것은 증거가 아니다).
#  - 보낸 사람 구분이 없는 방(selfOnly 가 아님)에서는 남이 같은 글을 쓴 것과 구별할 수 없으므로 항상 'unknown' 이다.
#  - 글은 줄바꿈 방식(CRLF/LF)과 줄 끝 공백만 무시하고, 그 밖에는 글자 그대로(대소문자·기호·이모지) 같아야 한다.
#  - Find-SentMessageInExport 는 "이 목록 안에 같은 글이 있는가"만 본다(보내기 전 목록과 비교하지 않는다). 그래서 이것만으로는 확인됨의 근거가 되지 않으며,
#    Confirm-SentMessage 가 "맨 끝에 새로 덧붙은 1개"에만 이 규칙을 쓴다. 일치 개수(Matches)는 그대로 돌려준다.
#  - 남는 한계: 보내기 전 목록과 보낸 뒤 목록 사이에 다른 기기에서 정확히 같은 글이 정확히 1개 올라오면(보내기가 실패했어도) 확인됨으로 보인다. 자기만 있는 방에서 같은 분에 같은 글을 직접 보낸 경우다.

function ConvertTo-ComparableMessageText {
    param($Text)
    if ($Text -isnot [string]) { return $null }
    $t = $Text.Replace("`r`n", "`n").Replace("`r", "`n")
    $lines = @($t -split "`n" | ForEach-Object { $_.TrimEnd() })
    return ($lines -join "`n").TrimEnd()
}

# 반환: State = 'confirmed' | 'unknown', Matches = 보낸 분 이후에 같은 글이 몇 개 있는가. 어떤 입력에서도 던지지 않는다.
function Find-SentMessageInExport {
    param($Messages, $Text, $Since, $SelfOnly)
    $unknown = [pscustomobject]@{ State = 'unknown'; Matches = 0 }
    try {
        if ($SelfOnly -isnot [bool] -or $SelfOnly -ne $true) { return $unknown }
        $want = ConvertTo-ComparableMessageText -Text $Text
        if ([string]::IsNullOrWhiteSpace($want)) { return $unknown }
        if ($Since -isnot [datetime]) { return $unknown }
        $floor = [datetime]::new($Since.Year, $Since.Month, $Since.Day, $Since.Hour, $Since.Minute, 0)
        $count = 0
        foreach ($m in @($Messages)) {
            if ($null -eq $m -or $m -is [string] -or $m -is [ValueType]) { continue }
            $stamp = $m.Timestamp
            if ($stamp -isnot [datetime] -or $stamp -lt $floor) { continue }
            $got = ConvertTo-ComparableMessageText -Text $m.Text
            if ($null -ne $got -and [string]::Equals($got, $want, [System.StringComparison]::Ordinal)) { $count++ }
        }
        if ($count -ge 1) { return [pscustomobject]@{ State = 'confirmed'; Matches = $count } }
        return $unknown
    }
    catch { return $unknown }
}

# 내보낸 메시지 두 개가 같은 메시지인가(보내기 전 목록과 보낸 뒤 목록의 같은 자리끼리 비교). 어떤 입력에서도 던지지 않는다.
# 시각·보낸 사람·글이 모두 같아야 한다. 글은 줄바꿈 방식과 줄 끝 공백만 무시한다. 시각을 모르는 글(null)끼리는 같다고 보고, 한쪽만 null 이면 다르다.
# 객체가 아닌 항목(null, 글자, 숫자)은 비교할 수 없으므로 같다고 보지 않는다.
function Test-SameExportedMessage {
    param($A, $B)
    try {
        foreach ($x in $A, $B) { if ($null -eq $x -or $x -is [string] -or $x -is [ValueType]) { return $false } }
        $ta = $A.Timestamp; $tb = $B.Timestamp
        if ($null -eq $ta -or $null -eq $tb) { if (-not ($null -eq $ta -and $null -eq $tb)) { return $false } }
        elseif ($ta -isnot [datetime] -or $tb -isnot [datetime] -or $ta -ne $tb) { return $false }
        if ($A.Sender -isnot [string] -or $B.Sender -isnot [string] -or -not [string]::Equals($A.Sender, $B.Sender, [System.StringComparison]::Ordinal)) { return $false }
        $xa = ConvertTo-ComparableMessageText -Text $A.Text
        $xb = ConvertTo-ComparableMessageText -Text $B.Text
        return ($null -ne $xa -and $null -ne $xb -and [string]::Equals($xa, $xb, [System.StringComparison]::Ordinal))
    }
    catch { return $false }
}

# 보내기 "전"에 읽어 둔 메시지 목록(-Baseline)과 내보내기 제공자(-Export)로 읽은 "후" 목록을 비교해 판정한다. 진짜 불리언 하나만 돌려준다.
# $true(확인됨)는 다음이 모두 맞을 때뿐이다: ① 후 목록이 전 목록보다 정확히 1개 길다 ② 앞부분이 전 목록과 하나하나 같다(순서 포함)
# ③ 맨 끝의 새 1개가 보낸 글이다(Find-SentMessageInExport 의 규칙: 자기만 있는 방, 보낸 분 이후 시각, 글이 정확히 같음).
# 한 번의 내보내기로는 확인되지 않는다. 전 목록이 없으면($null, 목록이 아님) 항상 $false 다: 같은 분에 같은 글이 이미 있었거나(보내기가 실패해도 1건으로 보임),
# 옛 글 속 가짜 머리글 줄이 새 메시지로 읽혀도(파서가 구별하지 못함) 보내기 전 목록에도 있으므로 새 글로 세지 않는다.
# 전 목록이 빈 목록(@())이면 방에 글이 없던 것이다: 후 목록이 정확히 1개일 때만 맞다. 목록 앞부분이 잘리거나 글이 지워지면 앞부분이 달라져 $false 다.
# 제공자가 없거나 던지거나 아무것도 못 주면 $false(= 불명, 자동 재시도 없음)이다.
function Confirm-SentMessage {
    param($Room, $Text, $Since, $SelfOnly, $Export, $Baseline)
    try {
        if ($Export -isnot [scriptblock]) { return $false }
        if ($Baseline -isnot [array]) { return $false }
        $before = @($Baseline)
        $after = @(& $Export $Room $Since)
        if ($after.Count -ne ($before.Count + 1)) { return $false }
        for ($i = 0; $i -lt $before.Count; $i++) {
            if (-not (Test-SameExportedMessage -A $before[$i] -B $after[$i])) { return $false }
        }
        $r = Find-SentMessageInExport -Messages @($after[$after.Count - 1]) -Text $Text -Since $Since -SelfOnly $SelfOnly
        return ($r.State -ceq 'confirmed' -and $r.Matches -eq 1)
    }
    catch { return $false }
}