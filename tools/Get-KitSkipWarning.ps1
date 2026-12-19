# Test-All 이 "건너뜀"이 있을 때만 붙이는 경고 한 줄을 만든다. 건너뜀이 0 이면 아무것도 돌려주지 않아 출력이 이전과 한 글자도 다르지 않다.
# 건너뜀은 통과가 아니다: 종료 코드는 건너뜀 때문에 바뀌지 않으므로(실패 0 이면 0), 이 경고 줄과 "건너뜀 0" 기준선 확인은 사람이 계속 본다. CI 가 종료 코드만 보면 건너뜀을 통과로 오해할 수 있다.
# 종류(Clip)는 건너뛴 시험의 Describe 이름으로 실제 확인될 때만 덧붙이고, 확인이 안 되면 기본 한 줄만 낸다.
function Get-KitSkipWarning {
    param([int]$SkippedCount, [object[]]$SkippedTests = @())
    if ($SkippedCount -le 0) { return $null }
    $line = '경고: 건너뜀 {0}: 통과로 세지 않음' -f $SkippedCount
    $tests = @($SkippedTests)
    if ($tests.Count -eq $SkippedCount) {
        $notClip = @($tests | Where-Object { $_.Describe -cne 'Clip: Use-TextClipboard' })
        if ($notClip.Count -eq 0) { $line += ' (Clip {0}: 클립보드에 이미지·파일·오디오가 있어 건너뜀)' -f $SkippedCount }
    }
    return $line
}
