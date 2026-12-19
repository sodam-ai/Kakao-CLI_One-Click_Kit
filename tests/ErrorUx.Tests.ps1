# 오류 안내의 쉬운 문구와 AI 일관성 (K-117 묶음 6). 표 전체 봉투 대조 + 실제 kakao.cmd 새 프로세스 대조 + OCR 실패 문구.
# 임시 데이터 폴더(KAKAO_KIT_HOME)만 쓴다. 카카오톡·실제 사용자 폴더·PATH 에 닿지 않는다(자식 프로세스의 PATH 만 바꾼다).
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'Config', 'Log', 'Consent')
. (Join-Path $here '_Load.ps1')

# 시험이 알고 있는 예외 목록: 표의 next 와 다르게 나오는 곳(보내기 명령이 저장 전·후에 따라 바꾼다). 여기 말고는 표와 같아야 한다.
#   room.notAllowed: 저장 전은 방 추가·권한 변경 안내, 저장 후는 send.unresolvedAttempt 의 다음(Send.Tests.ps1 에서 실제 경로로 대조한다).
$script:NextExceptions = @('room.notAllowed')

# 실제 kakao.cmd 를 새 프로세스로 돌린다. $KitOnPath 가 거짓이면 이 자식 프로세스의 PATH 에서 키트 폴더를 뺀다.
function Invoke-RealKakao {
    param([string]$Words, [bool]$KitOnPath, [string]$Home2)
    $parts = @($env:PATH -split ';' | Where-Object { $_ -and ($_.TrimEnd('\') -ne $kitRoot.TrimEnd('\')) })
    $path = if ($KitOnPath) { $kitRoot + ';' + ($parts -join ';') } else { $parts -join ';' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $env:ComSpec
    $psi.Arguments = '/d /c ""' + (Join-Path $kitRoot 'kakao.cmd') + '" ' + $Words + '"'
    $psi.WorkingDirectory = $kitRoot
    $psi.UseShellExecute = $false
    $psi.EnvironmentVariables['PATH'] = $path
    $psi.EnvironmentVariables['KAKAO_KIT_HOME'] = $Home2
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $proc = [Diagnostics.Process]::Start($psi)
    try {
        $out = $proc.StandardOutput.ReadToEndAsync()
        $err = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        return @{ Code = $proc.ExitCode; Out = $out.Result.Trim(); Err = $err }
    }
    finally { $proc.Dispose() }
}

$script:EnvelopeFields = 'schemaVersion', 'ok', 'exitCode', 'code', 'data', 'error', 'next', 'needsHuman', 'retry', 'retryable', 'warnings'

function Assert-OneLineEnvelope($Result) {
    $Result.Err | Should BeNullOrEmpty
    $Result.Out.Contains("`n") | Should Be $false
    $o = $Result.Out | ConvertFrom-Json
    (@($o.PSObject.Properties.Name) -join ',') | Should BeExactly ($script:EnvelopeFields -join ',')
    [int]$o.exitCode | Should Be $Result.Code
    return $o
}

Describe 'ErrorUx: 표 전체 봉투 대조 (모든 오류 열쇠)' {
    . (Join-Path $kitRoot 'src\kakao.ps1')

    function Get-StageEnvelope([scriptblock]$Inner) {
        $sw = New-Object System.IO.StringWriter
        $old = [Console]::Out
        [Console]::SetOut($sw)
        try { [void](& $Inner) }
        finally { [Console]::SetOut($old) }
        return ($sw.ToString().Trim() | ConvertFrom-Json)
    }

    function Get-KeyEnvelope([string]$Key, [bool]$After) {
        $sw = New-Object System.IO.StringWriter
        $old = [Console]::Out
        [Console]::SetOut($sw)
        try {
            if ($After) { [void](Write-KitFailure -Key $Key -Message '시험' -Json -AfterAttempt) }
            else { [void](Write-KitFailure -Key $Key -Message '시험' -Json) }
        }
        finally { [Console]::SetOut($old) }
        return ($sw.ToString().Trim() | ConvertFrom-Json)
    }

    It '모든 열쇠의 봉투가 표와 같다: code·exit·retry·needsHuman·next·retryable, 저장 뒤 표시는 retry never' {
        $script:KitErrorTable.Count | Should BeGreaterThan 100
        foreach ($row in $script:KitErrorTable.Values) {
            $key = $row.Key
            $e = Get-KeyEnvelope $key $false
            $e.code | Should BeExactly $row.Code
            [int]$e.exitCode | Should Be $row.Exit
            $e.retry | Should BeExactly $row.Retry
            $humanWant = if ($row.Human -ceq '-') { $null } else { $row.Human }
            $e.needsHuman | Should Be $humanWant
            if ($script:NextExceptions -cnotcontains $key) {
                $nextWant = if ([string]::IsNullOrEmpty($row.Next)) { $null } else { Convert-KitCallText -Text $row.Next }
                $e.next | Should Be $nextWant
            }
            $e.retryable | Should Be (($e.retry -ceq 'same') -and ($null -eq $e.needsHuman))
            (@($e.PSObject.Properties.Name) -join ',') | Should BeExactly ($script:EnvelopeFields -join ',')
            $a = Get-KeyEnvelope $key $true
            $a.retry | Should BeExactly 'never'
            $a.retryable | Should Be $false
            $a.code | Should BeExactly $row.Code
            [int]$a.exitCode | Should Be $row.Exit
        }
    }

    It '동의 뒤 명령 안에서 나는 사용법 오류(cmd.argInvalid)도 error 와 next 가 같은 .\kakao.cmd help <이름> 이다(read·search·rooms), 모르는 이름은 공통 help' {
        Use-TempHome {
            foreach ($name in 'read', 'search', 'rooms') {
                $e = New-KitError -Key 'cmd.argInvalid' -FormatArgs @('비밀입력') -ExitCode 1
                $o = Get-StageEnvelope { Write-InfoJsonError -Name $name -Exception $e }
                $o.next | Should BeExactly ('.\kakao.cmd help ' + $name)
                $o.error | Should BeExactly ('명령 사용법이 올바르지 않습니다. 사용법: .\kakao.cmd help ' + $name + ' (키트 폴더에서 실행)')
                $o.error.Contains('비밀입력') | Should Be $false
            }
            $e = New-KitError -Key 'cmd.argInvalid' -FormatArgs @('x') -ExitCode 1
            $o = Get-StageEnvelope { Write-InfoJsonError -Name 'nosuchcmd' -Exception $e }
            [string]$o.next | Should Match 'help$'
        }
    }

    It '문구에 "사람이" 가 들어 있는 열쇠는 needsHuman 이 비어 있지 않다(문구와 봉투가 어긋나지 않는다)' {
        foreach ($row in $script:KitErrorTable.Values) {
            $m = $script:KitMessages[$row.Key]
            if ($null -ne $m -and $m.Contains('사람이')) { $row.Human | Should Not BeExactly '-' }
        }
    }

    It '사람이 해야 하는 5개 열쇠(권한 방·초안 모름·보내기 잠금·준비 안 됨·미검증 AI 내보내기)는 needsHuman human 이고 retry 값은 그대로다' {
        $want = @{
            'room.notAllowed' = 'same'; 'send.draftUnknown' = 'same'; 'error.sendLocked' = 'same'; 'send.notReady' = 'same'; 'export.unverifiedAi' = 'never'
        }
        foreach ($k in $want.Keys) {
            $e = Get-KeyEnvelope $k $false
            $e.needsHuman | Should BeExactly 'human'
            $e.retry | Should BeExactly $want[$k]
            $e.retryable | Should Be $false
        }
    }

    It '바뀐 오류의 사람 화면은 마지막 두 줄 안에 다음에 할 일이 있다' {
        foreach ($k in 'menu.console', 'menu.invalid', 'ocr.failed', 'send.draftUnknown', 'room.notAllowed', 'send.notReady', 'error.sendLocked', 'export.unverifiedAi') {
            $lines = @(& { Write-KitFailure -Key $k -Message (Get-Msg -Key $k -FormatArgs @('x', 'x', 'x')) } 6>&1 | ForEach-Object { [string]$_ } | Where-Object { $_ -ne '' -and $_ -notmatch '^[0-9]+$' })
            $lines.Count | Should BeGreaterThan 1
            (@($lines | Select-Object -Last 2) -join "`n") | Should Match '다음: |kakao|\.\\kakao\.cmd'
        }
    }

    It 'menu.console·menu.invalid·ocr.failed 문구: 만드는 법이 있고 입력값·원인·방을 추측하지 않는다' {
        $c = Get-Msg -Key 'menu.console'
        $c.Contains('2_메뉴열기.bat') | Should Be $true
        $c.Contains('.\kakao.cmd menu') | Should Be $true
        (Get-KitErrorInfo -Key 'menu.console').Exit | Should Be 7
        $i = Get-Msg -Key 'menu.invalid'
        foreach ($w in 'open·self·normal', 'aiRead·aiSend·canSend·noDraft', 'on·off', '등록된 이름') { $i.Contains($w) | Should Be $true }
        $o = Get-Msg -Key 'ocr.failed'
        $o | Should Match 'OCR'
        $o | Should Match '알 수 없'
        $o | Should Match '직접 확인'
        $o | Should Not Match '아무것도 (입력|보내)'
        (Get-KitErrorInfo -Key 'ocr.failed').Next | Should BeExactly 'kakao status'
    }

    It '글자 읽기(OCR)가 실패하면 실제 경로(Get-OcrLines)가 ocr.failed 로 멈추고 새 문구만 낸다' {
        . (Join-Path $kitLibDir 'Win32.ps1')
        . (Join-Path $kitLibDir 'Ocr.ps1')
        Add-Type -AssemblyName System.Drawing
        # 엔진이 있는 것처럼 두고(실제 OCR 은 쓰지 않는다), 이미 닫힌 그림을 넘겨 읽기 도중 실패를 만든다.
        function Get-OcrEngine { return [pscustomobject]@{} }
        $bmp = New-Object System.Drawing.Bitmap 2, 2
        $bmp.Dispose()
        $e = $null
        try { [void](Get-OcrLines -Bitmap $bmp) } catch { $e = $_.Exception }
        $e | Should Not BeNullOrEmpty
        [string]$e.Data['kitReason'] | Should BeExactly 'ocr.failed'
        [int]$e.ExitCode | Should Be 3
        $e.Message | Should BeExactly (Get-Msg -Key 'ocr.failed')
    }

    It 'send.draftUnknown 문구는 한 문장 안에 noDraft 조건·미전송이 있고, 꼬리는 보내기 주의 한 줄뿐이다' {
        $m = Get-Msg -Key 'send.draftUnknown'
        $m | Should Match 'noDraft'
        $m | Should Match '--human'
        $m | Should Match '아무것도 보내지 않았습니다'
        @(Get-KitHintLines -Key 'send.draftUnknown' -Message $m).Count | Should Be 2
        @(Get-KitTailKeys -Key 'send.draftUnknown') -join ',' | Should BeExactly 'tail.sendDryRun'
    }
}

Describe 'ErrorUx: 실제 kakao.cmd 새 프로세스 (PATH 에 키트가 있을 때와 없을 때 둘 다)' {
    $cases = @(
        @{ Words = 'read --json'; Help = 'read' },
        @{ Words = 'read --bogus x --json'; Help = 'read' },
        @{ Words = 'search --json'; Help = 'search' },
        @{ Words = 'search --limit --json'; Help = 'search' },
        @{ Words = 'rooms --json'; Help = 'rooms' },
        @{ Words = 'rooms bogus --json'; Help = 'rooms' },
        @{ Words = 'rooms list x --json'; Help = 'rooms' }
    )

    It 'read·search·rooms 의 사용법 오류(--json)는 오류 문구와 next 가 모두 .\kakao.cmd help <이름> 이고 입력은 되풀이하지 않는다' {
        Use-TempHome {
            foreach ($onPath in @($true, $false)) {
                foreach ($c in $cases) {
                    $r = Invoke-RealKakao -Words $c.Words -KitOnPath $onPath -Home2 $env:KAKAO_KIT_HOME
                    $o = Assert-OneLineEnvelope $r
                    $r.Code | Should Be 1
                    $o.code | Should BeExactly 'usage.invalid'
                    $o.next | Should BeExactly ('.\kakao.cmd help ' + $c.Help)
                    $o.error | Should BeExactly ('명령 사용법이 올바르지 않습니다. 사용법: .\kakao.cmd help ' + $c.Help + ' (키트 폴더에서 실행)')
                    $o.needsHuman | Should BeNullOrEmpty
                    $o.retryable | Should Be $false
                    $r.Out.Contains('bogus') | Should Be $false
                }
            }
        }
    }

    It '모르는 명령은 공통 help 안내를 그대로 둔다(읽기·검색의 전용 안내로 바뀌지 않는다)' {
        Use-TempHome {
            foreach ($onPath in @($true, $false)) {
                $r = Invoke-RealKakao -Words 'foo --json' -KitOnPath $onPath -Home2 $env:KAKAO_KIT_HOME
                $o = Assert-OneLineEnvelope $r
                $r.Code | Should Be 1
                [string]$o.next | Should Match 'help$'
                [string]$o.next | Should Not Match 'help (read|search|rooms)'
            }
        }
    }

    It 'home·menu·rooms 의 모양이 틀린 --json 호출도 JSON 사용법 오류(종료 1)로 나오고, 방 변경(add·remove·set)은 그대로 종료 7 이다' {
        Use-TempHome {
            foreach ($w in 'home --json', 'home bogus --json', 'menu --json', 'menu x --json', 'path --json', 'path bogus --json') {
                $r = Invoke-RealKakao -Words $w -KitOnPath $true -Home2 $env:KAKAO_KIT_HOME
                $o = Assert-OneLineEnvelope $r
                $r.Code | Should Be 1
                $o.code | Should BeExactly 'usage.invalid'
                $o.ok | Should Be $false
            }
            foreach ($w in 'rooms add x --json', 'rooms remove x --json', 'rooms set x aiRead on --json') {
                $r = Invoke-RealKakao -Words $w -KitOnPath $true -Home2 $env:KAKAO_KIT_HOME
                $o = Assert-OneLineEnvelope $r
                $r.Code | Should Be 7
                $o.code | Should BeExactly 'human.required'
            }
        }
    }

    It '한글·공백·& ^ ! % 가 든 데이터 폴더에서도 --json 오류가 UTF-8 한 줄 JSON 이고 stderr 는 비어 있다' {
        $parent = New-TestHomeParent -Roots @($env:TMP, $env:TEMP)
        try {
            $odd = Join-Path $parent '한글 폴더 & ^ ! %x%'
            [void](New-Item -ItemType Directory -Path $odd -Force)
            foreach ($w in 'read --json', 'rooms --json', 'foo --json') {
                $r = Invoke-RealKakao -Words $w -KitOnPath $true -Home2 $odd
                $o = Assert-OneLineEnvelope $r
                $r.Code | Should Be 1
                $o.ok | Should Be $false
            }
        }
        finally { if (Test-Path -LiteralPath $parent) { Remove-Item -LiteralPath $parent -Recurse -Force } }
    }

    It '같은 오류의 사람용 안내(--json 없음)는 공통 help 이고, 표기는 PATH 설정을 따른다(키트가 PATH 에 있으면 kakao, 없으면 .\kakao.cmd)' {
        Use-TempHome {
            $r = Invoke-RealKakao -Words 'read' -KitOnPath $true -Home2 $env:KAKAO_KIT_HOME
            $r.Code | Should Be 1
            $r.Err | Should BeNullOrEmpty
            $r.Out | Should Match '다음: kakao help$'
            $r = Invoke-RealKakao -Words 'read' -KitOnPath $false -Home2 $env:KAKAO_KIT_HOME
            $r.Code | Should Be 1
            $r.Out.Contains('다음: .\kakao.cmd help') | Should Be $true
        }
    }
}
