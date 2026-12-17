# 키트 전용 예외. ExitCode 는 CLI 종료 코드: 1 사용법/권한, 2 가드 중단, 3 환경 문제, 4 미검증 버전 잠금.
# 동적 C# 컴파일은 Windows PowerShell 5.1 에서 %TEMP% 에 임시 파일을 쓰므로,
# 쓰기가 막힌 샌드박스에서도 동작하도록 PowerShell 네이티브 class 를 메모리에서만 1회 정의한다.
if (-not ('KakaoKitException' -as [type])) {
    $kitExceptionDef = @'
class KakaoKitException : System.Exception {
    [int]$ExitCode
    KakaoKitException([string]$message, [int]$exitCode) : base($message) { $this.ExitCode = $exitCode }
}
class KakaoGuardException : KakaoKitException {
    KakaoGuardException([string]$message) : base($message, 2) { }
}
class KakaoClipboardException : KakaoKitException {
    KakaoClipboardException([string]$message) : base($message, 3) { }
}
'@
    . ([scriptblock]::Create($kitExceptionDef))
}

# 한글 문구 사전의 키로 예외를 만든다. 사용: throw (New-KitError -Key 'error.xxx' -FormatArgs @(...) -ExitCode 1)
function New-KitError {
    param(
        [Parameter(Mandatory)][string]$Key,
        [object[]]$FormatArgs = @(),
        [int]$ExitCode = 1
    )
    $e = New-Object KakaoKitException -ArgumentList @((Get-Msg -Key $Key -FormatArgs $FormatArgs), $ExitCode)
    # 기록(kakao.log)에 남길 멈춘 이유 코드: 문구 사전의 키. 고정 글자라 본문·경로가 들어갈 수 없다. 더 자세한 코드를 줄 곳은 덮어쓴다.
    $e.Data['kitReason'] = $Key
    return $e
}

# 안내 한 줄. open·export 의 --json 실행(KitNoticeToStderr 를 켠 동안)에서는 표준 출력에 JSON 한 줄만 남아야 하므로 표준 오류로 낸다.
$script:KitNoticeToStderr = $false
function Write-KitNotice {
    param([AllowEmptyString()][string]$Text)
    if ($script:KitNoticeToStderr) { [Console]::Error.WriteLine($Text) }
    else { Write-Host $Text }
}

# --json 오류 문구: 예외 문구에는 방 이름·창 제목·경로가 들어갈 수 있어 그대로 쓰지 않고 문구 키로 다시 만든다(빈칸은 모두 '비공개').
# 돌려주는 값: Key(ErrorCodes 열쇠), Text(문구).
function Get-KitSafeNotice {
    param($Exception)
    $reason = [string]$Exception.Data['kitReason']
    if ($reason -and $script:KitMessages.ContainsKey($reason)) {
        return @{ Key = $reason; Text = (Get-Msg -Key $reason -FormatArgs @('비공개', '비공개', '비공개', '비공개', '비공개')) }
    }
    # 내보내기 멈춤은 문구 키 대신 짧은 코드를 남긴다. 그 문구는 고정 글자만으로 만들어진다(Exporter.ps1 의 Stop-Export).
    $prefix = (Get-Msg -Key 'export.stopped').Split('{')[0]
    if ($reason -and ([string]$Exception.Message).StartsWith($prefix, [System.StringComparison]::Ordinal)) {
        return @{ Key = 'export.stopped'; Text = [string]$Exception.Message }
    }
    return @{ Key = 'error.unexpectedInfo'; Text = (Get-Msg -Key 'error.unexpectedInfo') }
}

# 사람 화면: 멈춘 이유(예외의 고정 키)에 맞는 "다음: …" 한 줄을 덧붙여 낸다(없으면 아무것도 내지 않는다). 오류 코드 표(ErrorCodes.ps1)가 불러와져 있을 때만 낸다.
function Write-KitNextHint {
    param([AllowNull()][AllowEmptyString()][string]$Key, [AllowNull()][string]$Message, [AllowNull()][string]$Next)
    if ($PSBoundParameters.ContainsKey('Next') -and -not [string]::IsNullOrEmpty($Next)) {
        $shown = if (Test-Path -Path Function:\Convert-KitCallText) { Convert-KitCallText -Text $Next } else { $Next }
        Write-Host (Get-Msg -Key 'error.next' -FormatArgs @($shown))
        if (Get-Command -Name 'Get-KitTailKeys' -CommandType Function -ErrorAction SilentlyContinue) {
            foreach ($tail in @(Get-KitTailKeys -Key $Key)) { Write-Host (Get-Msg -Key $tail) }
        }
        return
    }
    if (-not (Get-Command -Name 'Get-KitHintLines' -CommandType Function -ErrorAction SilentlyContinue)) { return }
    foreach ($line in @(Get-KitHintLines -Key $Key -Message $Message)) { Write-Host $line }
}
