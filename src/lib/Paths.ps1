# 키트 버전, 관리자 권한 여부, 데이터 폴더 위치, 확인 낱말 비교(어느 명령에서나 먼저 불러오는 파일이라 여기 둔다).

function Get-KitVersion { '1.0.0' }

# 사람이 확인하려고 친 답이 정해진 낱말과 글자 번호까지 같은가. 확인 낱말은 모두 이 함수로 본다:
# -ceq 는 소프트 하이픈·0폭 비연결자(U+200C)처럼 안 보이는 글자를 무시한다. 글자가 아닌 값($null 등)은 아니오다.
function Test-KitTypedWord {
    param([AllowNull()]$Answer, [string[]]$Word)
    if ($Answer -isnot [string]) { return $false }
    foreach ($expected in $Word) {
        if ([string]::Equals($Answer, $expected, [System.StringComparison]::Ordinal)) { return $true }
    }
    return $false
}

function Test-KitElevated {
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object System.Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

# 폴더는 만들지 않는다(순수 계산). 시험은 KAKAO_KIT_HOME 으로 다른 위치를 쓴다.
# 경로 이음에는 Join-Path 가 아니라 [System.IO.Path]::Combine 을 쓴다: Join-Path 는 드라이브가 실제로 있는지 확인해서
# 없는 드라이브(예: Z:\...)이면 영어 시스템 오류로 멈추지만, 이 함수는 존재 여부를 따지지 않는 계산이어야 한다.
function Get-KitPaths {
    if ($env:KAKAO_KIT_HOME) { $data = $env:KAKAO_KIT_HOME }
    else { $data = [System.IO.Path]::Combine($env:LOCALAPPDATA, 'KakaoKit') }
    return @{
        DataDir      = $data
        ConfigFile   = [System.IO.Path]::Combine($data, 'config.json')
        ExportsDir   = [System.IO.Path]::Combine($data, 'exports')
        LogsDir      = [System.IO.Path]::Combine($data, 'logs')
        ManifestFile = [System.IO.Path]::Combine($data, 'manifest.json')
        LockName     = 'Local\KakaoKit.InputLock'
    }
}

# 대화를 저장할 데이터 폴더는 내 PC 드라이브의 영문·숫자·기호 경로여야 한다. 네트워크 폴더(\\서버\..., 네트워크 드라이브 문자),
# 상대 경로, 드라이브 종류를 알 수 없는 경로는 거절한다(다른 사람의 대화가 PC 밖에 저장되지 않게, 저장 창에는 영문 경로만 확인했다).
function Test-ExportDataDirLocal {
    param(
        [AllowEmptyString()][string]$Path,
        [scriptblock]$DriveType = { param($root) (New-Object System.IO.DriveInfo($root)).DriveType }
    )
    if ($Path -cnotmatch '\A[A-Za-z]:[\\/][\x20-\x7E]*\z') { return $false }
    try { $type = [System.IO.DriveType](& $DriveType $Path.Substring(0, 3)) }
    catch { return $false }
    return ($type -eq [System.IO.DriveType]::Fixed -or $type -eq [System.IO.DriveType]::Removable -or $type -eq [System.IO.DriveType]::Ram)
}
