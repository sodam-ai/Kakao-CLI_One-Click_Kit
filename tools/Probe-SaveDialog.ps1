# 저장 창의 "주인 창"이 어느 창인지 읽기만 하는 확인 도구. 키·마우스 입력과 창 조작을 하지 않고, 자료 파일을 만들지 않는다.
# (윈도우 PowerShell 은 아래 C# 조각을 컴파일하면서 임시 폴더에 컴파일용 임시 파일을 만든다. 거기에는 창 정보가 들어가지 않는다.)
# 쓰는 법(사람이 직접): 1) 카카오톡에서 시험방 창을 열고 그 창에서 Ctrl+S 를 눌러 "다른 이름으로 저장" 창을 띄운 채 둔다.
#   2) 이 폴더에서  powershell -NoProfile -ExecutionPolicy Bypass -File tools\Probe-SaveDialog.ps1  를 실행하고, 물어보면 방 이름을 입력한다.
#   3) 저장 창은 저장하지 말고 "취소"로 닫는다.
# 결과 한 번만으로는 근거가 부족하다: 방 창 두 개를 열어 두고, Ctrl+S 를 누른 방의 이름을 넣으면 True,
# 누르지 않은 방의 이름을 넣으면 False 가 나오는 것을 여러 번 확인한다.
# 출력에는 방 이름, 창 제목, 대화 내용이 없다(참/거짓, 개수, 창 종류 이름만).

if (-not ('KakaoKitProbe' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class KakaoKitProbe {
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    public static long Owner(long h) { return GetWindow(new IntPtr(h), 4).ToInt64(); }  // 4 = GW_OWNER
}
"@
}

function Get-WindowOwnerHandle { param([long]$Hwnd) return [KakaoKitProbe]::Owner($Hwnd) }

# 주인을 한 단계씩 따라 올라간 목록(바로 위 주인부터). 윈도우의 GA_ROOTOWNER 조회는 팝업형이 아닌 창에서 주인을 따라가지 않는 것을
# 시험으로 확인해 쓰지 않는다. 고리가 생겨도 멈추도록 횟수를 제한한다.
function Get-OwnerChain {
    param([long]$Hwnd, [Parameter(Mandatory)][scriptblock]$Owner)
    $chain = @()
    $next = [long](& $Owner $Hwnd)
    while ($next -ne 0 -and $chain.Count -lt 20 -and $chain -notcontains $next) {
        $chain += $next
        $next = [long](& $Owner $next)
    }
    return $chain
}

# 방 창과 저장 창이 각각 정확히 하나이고, 주인을 읽은 뒤에도 그 저장 창이 그대로 있을 때만 판정한다. 아니면 판정 값은 $null 이다.
function Get-SaveDialogFacts {
    param(
        [object[]]$Windows = @(),
        [Parameter(Mandatory)][string]$Room,
        [Parameter(Mandatory)][scriptblock]$Owner,
        [Parameter(Mandatory)][scriptblock]$Recheck,
        [scriptblock]$ClassOf = { param($h) $null }
    )
    $ordinal = [System.StringComparison]::Ordinal
    $rooms = @($Windows | Where-Object { [string]::Equals([string]$_.Title, $Room, $ordinal) -and [string]$_.Class -cne '#32770' })
    $mains = @($Windows | Where-Object { [string]::Equals([string]$_.Title, '카카오톡', $ordinal) -and [string]$_.Class -cne '#32770' })
    $dialogs = @($Windows | Where-Object { [string]$_.Title -ceq '다른 이름으로 저장' -and [string]$_.Class -ceq '#32770' })
    $facts = [ordered]@{
        roomWindows = $rooms.Count; mainWindows = $mains.Count; saveDialogs = $dialogs.Count; dialogStable = $null
        ownerIsRoom = $null; chainContainsRoom = $null; topOwnerIsRoom = $null; chainLength = $null
        ownerIsMain = $null; ownerIsNone = $null; ownerIsVisibleKakaoWindow = $null; ownerClass = $null
    }
    if ($rooms.Count -ne 1 -or $dialogs.Count -ne 1) { return [pscustomobject]$facts }
    $dialog = [long]$dialogs[0].Hwnd
    $chain = @(Get-OwnerChain -Hwnd $dialog -Owner $Owner)
    $own = [long]0
    if ($chain.Count -gt 0) { $own = [long]$chain[0] }
    $class = $null
    if ($own -ne 0) { $class = [string](& $ClassOf $own) }
    # 읽는 사이에 저장 창이 닫혔으면 "주인 없음" 같은 값이 나올 수 있어, 아직 그대로 있는지 다시 본다.
    $still = @(@(& $Recheck) | Where-Object { [long]$_.Hwnd -eq $dialog -and [string]$_.Title -ceq '다른 이름으로 저장' -and [string]$_.Class -ceq '#32770' })
    $facts.dialogStable = ($still.Count -eq 1)
    if (-not $facts.dialogStable) { return [pscustomobject]$facts }
    $roomHwnd = [long]$rooms[0].Hwnd
    $facts.ownerIsRoom = ($own -eq $roomHwnd)
    $facts.chainContainsRoom = ($chain -contains $roomHwnd)
    $facts.topOwnerIsRoom = ($chain.Count -gt 0 -and [long]$chain[$chain.Count - 1] -eq $roomHwnd)
    $facts.chainLength = $chain.Count
    $facts.ownerIsMain = (@($mains | Where-Object { [long]$_.Hwnd -eq $own }).Count -gt 0)
    $facts.ownerIsNone = ($own -eq 0)
    $facts.ownerIsVisibleKakaoWindow = (@($Windows | Where-Object { [long]$_.Hwnd -eq $own }).Count -gt 0)
    # 창 종류 이름은 영문·숫자·밑줄·# 로 된 짧은 것만 그대로 보여 준다(그 밖은 other).
    if ($own -ne 0) { if ($class -cmatch '\A[A-Za-z0-9_#]{1,64}\z') { $facts.ownerClass = $class } else { $facts.ownerClass = 'other' } }
    return [pscustomobject]$facts
}

function Format-SaveDialogFacts {
    param([Parameter(Mandatory)]$Facts)
    return @($Facts.PSObject.Properties | ForEach-Object { '{0}={1}' -f $_.Name, $_.Value })
}

# 점(.)으로 불러오면(시험) 함수만 정의하고 끝난다.
if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
    # 방 이름은 명령줄이 아니라 물음에 입력받는다(명령줄은 실행 기록에 남을 수 있다).
    $room = Read-Host 'Ctrl+S 를 누른(또는 비교할) 방 창의 이름'
    if ([string]::IsNullOrEmpty($room)) { Write-Host '방 이름이 비어 있어 아무것도 하지 않았습니다.'; exit 1 }
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'src\lib\Win32.ps1')
    $facts = Get-SaveDialogFacts -Windows @(Get-KakaoWindows) -Room $room -Owner { param($h) Get-WindowOwnerHandle -Hwnd $h } -Recheck { @(Get-KakaoWindows) } -ClassOf { param($h) [KakaoWin32]::ClassName([long]$h) }
    Format-SaveDialogFacts -Facts $facts | ForEach-Object { Write-Host $_ }
    if ($null -eq $facts.ownerIsRoom) { Write-Host '판정하지 않았습니다: 그 이름의 방 창 1개와 저장 창 1개가 확인하는 동안 계속 떠 있어야 합니다.'; exit 2 }
    exit 0
}
