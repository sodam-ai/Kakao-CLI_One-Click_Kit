# 저장 창의 "주인 창"이 어느 창인지 읽기만 하는 확인 도구. 키·마우스 입력, 창 조작, 파일 쓰기를 하지 않는다.
# 쓰는 법(사람이 직접): 1) 카카오톡에서 시험방 창을 열고 그 창에서 Ctrl+S 를 눌러 "다른 이름으로 저장" 창을 띄운 채 둔다.
#   2) 이 폴더에서  powershell -NoProfile -ExecutionPolicy Bypass -File tools\Probe-SaveDialog.ps1 -Room "<시험방 이름>"  를 실행한다.
#   3) 저장 창은 저장하지 말고 "취소"로 닫는다.
# 출력에는 방 이름, 창 제목, 대화 내용이 없다(참/거짓, 개수, 창 종류 이름만).
param([string]$Room)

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
# 맨 위 주인: 주인을 한 단계씩 따라 올라간다(윈도우의 GA_ROOTOWNER 조회는 팝업형이 아닌 창에서 주인을 따라가지 않는 것을 시험으로 확인했다).
# 주인이 없으면 0. 고리가 생겨도 멈추도록 횟수를 제한한다.
function Get-WindowRootOwnerHandle {
    param([long]$Hwnd)
    $top = [long]0
    $next = [long][KakaoKitProbe]::Owner($Hwnd)
    for ($i = 0; $i -lt 20 -and $next -ne 0; $i++) {
        $top = $next
        $next = [long][KakaoKitProbe]::Owner($top)
    }
    return $top
}

# 방 창과 저장 창이 각각 정확히 하나일 때만 주인을 판정한다. 아니면 판정 값은 $null 이다.
function Get-SaveDialogFacts {
    param(
        [object[]]$Windows = @(),
        [Parameter(Mandatory)][string]$Room,
        [Parameter(Mandatory)][scriptblock]$Owner,
        [Parameter(Mandatory)][scriptblock]$RootOwner,
        [scriptblock]$ClassOf = { param($h) $null }
    )
    $ordinal = [System.StringComparison]::Ordinal
    $rooms = @($Windows | Where-Object { [string]::Equals([string]$_.Title, $Room, $ordinal) })
    $mains = @($Windows | Where-Object { [string]::Equals([string]$_.Title, '카카오톡', $ordinal) })
    $dialogs = @($Windows | Where-Object { [string]$_.Title -ceq '다른 이름으로 저장' -and [string]$_.Class -ceq '#32770' })
    $facts = [ordered]@{
        roomWindows = $rooms.Count; mainWindows = $mains.Count; saveDialogs = $dialogs.Count
        ownerIsRoom = $null; rootOwnerIsRoom = $null; ownerIsMain = $null; ownerIsNone = $null; ownerIsVisibleKakaoWindow = $null; ownerClass = $null
    }
    if ($rooms.Count -ne 1 -or $dialogs.Count -ne 1) { return [pscustomobject]$facts }
    $own = [long](& $Owner ([long]$dialogs[0].Hwnd))
    $top = [long](& $RootOwner ([long]$dialogs[0].Hwnd))
    $facts.ownerIsRoom = ($own -eq [long]$rooms[0].Hwnd)
    $facts.rootOwnerIsRoom = ($top -eq [long]$rooms[0].Hwnd)
    $facts.ownerIsMain = (@($mains | Where-Object { [long]$_.Hwnd -eq $own }).Count -gt 0)
    $facts.ownerIsNone = ($own -eq 0)
    $facts.ownerIsVisibleKakaoWindow = (@($Windows | Where-Object { [long]$_.Hwnd -eq $own }).Count -gt 0)
    if ($own -ne 0) { $facts.ownerClass = & $ClassOf $own }
    return [pscustomobject]$facts
}

function Format-SaveDialogFacts {
    param([Parameter(Mandatory)]$Facts)
    return @($Facts.PSObject.Properties | ForEach-Object { '{0}={1}' -f $_.Name, $_.Value })
}

# 점(.)으로 불러오면(시험) 함수만 정의하고 끝난다.
if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    if ([string]::IsNullOrEmpty($Room)) { Write-Host '-Room "<시험방 이름>" 이 필요합니다.'; exit 1 }
    try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'src\lib\Win32.ps1')
    $facts = Get-SaveDialogFacts -Windows @(Get-KakaoWindows) -Room $Room -Owner { param($h) Get-WindowOwnerHandle -Hwnd $h } -RootOwner { param($h) Get-WindowRootOwnerHandle -Hwnd $h } -ClassOf { param($h) [KakaoWin32]::ClassName([long]$h) }
    Format-SaveDialogFacts -Facts $facts | ForEach-Object { Write-Host $_ }
    if ($null -eq $facts.ownerIsRoom) { Write-Host '판정하지 않았습니다: 시험방 창 1개와 저장 창 1개가 떠 있어야 합니다.'; exit 2 }
    exit 0
}
