# 오류 안내의 쉬운 문구와 AI 일관성 (K-117 묶음 6). 표 전체 봉투 대조 + 실제 kakao.cmd 새 프로세스 대조 + OCR 실패 문구.
# 임시 데이터 폴더(KAKAO_KIT_HOME)만 쓴다. 카카오톡·실제 사용자 폴더·PATH 에 닿지 않는다(자식 프로세스의 PATH 만 바꾼다).
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('ErrorCodes', 'Config', 'Log', 'Consent', 'Help', 'Parse', 'Export', 'Search', 'InfoCommands')
. (Join-Path $here '_Load.ps1')

# 실제 kakao.cmd 를 새 프로세스로 돌린다. $KitOnPath 가 거짓이면 이 자식 프로세스의 PATH 에서 키트 폴더를 뺀다.
function Invoke-RealKakao {
    param([string]$Words, [bool]$KitOnPath, [string]$Home2)
    # 키트 폴더 항목 판정은 제품 Test-KitFolderOnPath 와 같다(앞뒤 공백·따옴표·끝 \ 제거, 대소문자 무시). 한 항목씩 같은 함수로 본다.
    $parts = @($env:PATH -split ';' | Where-Object { $_ -and -not (Test-KitFolderOnPath -PathValue $_ -KitRoot $kitRoot) })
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
            # 예외 없이 모든 열쇠를 표와 대조한다. 보내기 명령이 저장 전·후에 next 를 바꾸는 것(room.notAllowed)은 Send.Tests.ps1 의 실제 경로 시험이 전체 문장으로 고정한다.
            $nextWant = if ([string]::IsNullOrEmpty($row.Next)) { $null } else { Convert-KitCallText -Text $row.Next }
            $e.next | Should Be $nextWant
            $e.retryable | Should Be (($e.retry -ceq 'same') -and ($null -eq $e.needsHuman))
            (@($e.PSObject.Properties.Name) -join ',') | Should BeExactly ($script:EnvelopeFields -join ',')
            $a = Get-KeyEnvelope $key $true
            $a.retry | Should BeExactly 'never'
            $a.retryable | Should Be $false
            $a.code | Should BeExactly $row.Code
            [int]$a.exitCode | Should Be $row.Exit
        }
    }

    It '동의 뒤 실제 명령(Invoke-ReadCommand·Invoke-SearchCommand·Invoke-RoomsCommand)이 던지는 사용법 오류도 error 와 next 가 같은 .\kakao.cmd help <이름> 이다' {
        Use-TempHome {
            Set-TestConsent
            $calls = @(
                @{ Name = 'read'; Run = { Invoke-ReadCommand -Argv @('--bogus', '비밀입력') -Json } },
                @{ Name = 'search'; Run = { Invoke-SearchCommand -Argv @('--bogus', '비밀입력') -Json } },
                @{ Name = 'rooms'; Run = { Invoke-RoomsCommand -Argv @('bogus', '비밀입력') -Json } }
            )
            foreach ($c in $calls) {
                $o = Get-StageEnvelope $c.Run
                $o.code | Should BeExactly 'usage.invalid'
                [int]$o.exitCode | Should Be 1
                $o.next | Should BeExactly ('.\kakao.cmd help ' + $c.Name)
                $o.error | Should BeExactly ('명령 사용법이 올바르지 않습니다. 사용법: .\kakao.cmd help ' + $c.Name + ' (키트 폴더에서 실행)')
                $o.error.Contains('비밀입력') | Should Be $false
            }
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
        (Get-Msg -Key 'menu.invalid') | Should Not Match '등록된 이름'
        $steps = @{ room = '비우지 말고'; word = '비우지 말고'; type = 'open, self, normal'; permission = 'aiRead, aiSend, canSend, noDraft'; state = 'on 또는 off' }
        foreach ($k in $steps.Keys) { (Get-Msg -Key ('menu.invalid.' + $k)).Contains($steps[$k]) | Should Be $true }
        (Get-Msg -Key 'menu.invalid.room') | Should Not Match '등록된 이름'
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

    It 'send.draftUnknown 문구: "아직 표시되지 않았다"는 사실과 "계속 초안을 남기지 않기로 한 사람만" 조건이 있고, 지금 초안이 없다는 것만으로 켜라고 읽히지 않으며, 꼬리는 보내기 주의 한 줄뿐이다' {
        $m = Get-Msg -Key 'send.draftUnknown'
        $m | Should Match '아직 "초안을 남기지 않는 방"으로 표시되지 않아'
        $m | Should Match '계속 초안을 남기지 않기로 한 사람만'
        $m.Contains('.\kakao.cmd rooms set <방 이름> noDraft on --human') | Should Be $true
        $m | Should Match '아무것도 보내지 않았습니다'
        $m | Should Not Match '초안이 없|비어 있'
        @(Get-KitHintLines -Key 'send.draftUnknown' -Message $m).Count | Should Be 2
        @(Get-KitTailKeys -Key 'send.draftUnknown') -join ',' | Should BeExactly 'tail.sendDryRun'
        (Get-Msg -Key 'tail.sendDryRun') | Should Match '--dry-run'
        (Get-Msg -Key 'tail.sendDryRun') | Should Match '테스트방'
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
        @{ Words = 'rooms list x --json'; Help = 'rooms' },
        @{ Words = 'read --json --bogus'; Help = 'read' },
        @{ Words = 'read x --json y'; Help = 'read' },
        @{ Words = 'search x --json --json'; Help = 'search' },
        @{ Words = 'rooms list --json --json'; Help = 'rooms' }
    )

    It 'read·search·rooms 의 사용법 오류(--json)는 오류 문구와 next 가 모두 .\kakao.cmd help <이름> 이고 입력은 되풀이하지 않는다(동의 전·후, 순서 틀림·중복 포함)' {
        Use-TempHome {
            foreach ($consented in @($false, $true)) {
            if ($consented) { Set-TestConsent }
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
    }

    It 'menu.console: 출력이 실제로 다른 곳으로 연결된 새 프로세스에서 실제 Invoke-MenuAction 이 종료 7 과 새 문구와 `.\kakao.cmd help` 다음 줄을 PATH 에 키트가 있든 없든 똑같이 낸다(사람 확인 창 검사만 건너뜀)' {
        # kakao.cmd 를 창 없는 프로세스로 돌리면 "키보드로 직접 입력" 검사가 먼저 막아 이 분기에 닿지 못한다. 그래서 같은 코드를
        # 새 프로세스에서 부르되, 창 유무를 보는 Assert-HumanPath 하나만 통과시키고 출력 연결 판정(Test-MenuOutputRedirected)은 진짜를 쓴다.
        # PATH 값 세 가지: 평범한 키트 항목 / 공백·따옴표·대문자·끝 \ 가 붙은 키트 항목 / 키트 항목 없음. 키트 항목 제거는 제품 Test-KitFolderOnPath 와 같은 정규화로 한다.
        $others = @($env:PATH -split ';' | Where-Object { $e = ([string]$_).Trim().Trim('"').TrimEnd('\'); $e.Length -gt 0 -and -not [string]::Equals($e, $kitRoot.TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase) })
        $variants = @(
            @{ Name = 'plain';  Path = (($others + $kitRoot) -join ';') },
            @{ Name = 'quoted'; Path = (('  "' + $kitRoot.ToUpperInvariant() + '\"  ') + ';' + ($others -join ';')) },
            @{ Name = 'off';    Path = ($others -join ';') }
        )
        foreach ($variant in $variants) {
        # 사례마다 제품 판정을 먼저 확인한다(시험이 만든 PATH 가 의도한 모양인지).
        (Test-KitFolderOnPath -PathValue $variant.Path -KitRoot $kitRoot) | Should Be ($variant.Name -ne 'off')
        $script = Join-Path $env:TEMP ('kk-menu-' + [guid]::NewGuid().ToString('N') + '.ps1')
        $body = @"
`$ErrorActionPreference = 'Stop'
`$libs = @('Config','Log','Parse','Export','Search','InfoCommands','Menu','Guard','Status','Send','SendCommand','ExportCommand')
. '$($kitRoot)\tests\_Load.ps1'
. '$($kitRoot)\src\kakao.ps1'
`$env:PATH = `$env:KK_TEST_PATH_CASE
function Assert-HumanPath { param([switch]`$Human) }
# 출력 연결 차단이 깨지면 설정·대화를 읽는 쪽으로 넘어가기 전에 여기서 시험이 실패한다(어떤 파일도 읽지 않는다).
function Assert-KitReady { Write-Host 'BLOCK-BROKEN'; exit 99 }
function Read-Host { Write-Host 'BLOCK-BROKEN'; exit 99 }
function Invoke-KakaoCommand { Write-Host 'BLOCK-BROKEN'; exit 99 }
`$code = Invoke-MenuAction -Action 'main.2'
Write-Host ('종료=' + `$code)
"@
        $tmpHome = Join-Path $env:TEMP ('kk-menuhome-' + [guid]::NewGuid().ToString('N'))
        [System.IO.File]::WriteAllText($script, $body, (New-Object System.Text.UTF8Encoding($true)))
        try {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = (Join-Path $PSHOME 'powershell.exe')
            $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $script + '"'
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            # 실제 사용자 폴더·설정을 읽지 않도록 비어 있는 임시 데이터 폴더를 지정한다(만들지 않으므로 아무것도 없다).
            $psi.EnvironmentVariables['KAKAO_KIT_HOME'] = $tmpHome
            $psi.EnvironmentVariables['KK_TEST_PATH_CASE'] = $variant.Path
            $psi.RedirectStandardInput = $true
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
            $proc = [Diagnostics.Process]::Start($psi)
            $proc.StandardInput.Close()
            $out = $proc.StandardOutput.ReadToEndAsync()
            $null = $proc.StandardError.ReadToEnd()
            $proc.WaitForExit()
            $text = $out.Result
            $proc.Dispose()
            $text | Should Not Match 'BLOCK-BROKEN'
            $text.Contains((Get-Msg -Key 'menu.console')) | Should Be $true
            $text | Should Match '종료=7'
            (Test-Path -LiteralPath $tmpHome) | Should Be $false
            # 줄 전체 비교: 본문 한 줄 + 다음 줄 + 종료 줄뿐이고, 어디에도 PATH 를 따르는 `kakao help` 모양이 섞이지 않는다.
            $lines = @($text -split "`r?`n" | Where-Object { $_ -ne '' })
            $lines.Count | Should Be 3
            $lines[0] | Should BeExactly (Get-Msg -Key 'menu.console')
            $lines[1] | Should BeExactly '다음: .\kakao.cmd help'
            $lines[2] | Should BeExactly '종료=7'
            $lines[0].Contains('.\kakao.cmd menu') | Should Be $true
            $text.Contains('다음: kakao ') | Should Be $false
        }
        finally { Remove-Item -LiteralPath $script -Force -ErrorAction SilentlyContinue }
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

    It '키트 폴더가 PATH 에 없으면 사람 화면 안내 어디에도 PATH 를 따르는 `kakao <명령>` 이 남지 않는다(의도된 예외 help.title·path.add.done 만)' {
        $words = $script:KitCallCommandWords
        $rx = '(?<![\w.\\-])kakao (?=(?:' + $words + ')(?![\w-])|<)'
        # 의도된 예외: 두 부르는 법을 함께 설명하는 제목, 등록 뒤 새 창에서는 PATH 에 있으니 kakao 가 맞는 안내.
        $allowed = @('help.title', 'path.add.done')
        $savedPath = $env:PATH
        try {
            # 앞뒤 공백·따옴표·대문자·끝 \ 가 붙은 키트 항목이 섞인 PATH 도 항목마다 제품 판정으로 걸러 낸다.
            $messy = @('  "' + $kitRoot.ToUpperInvariant() + '\"  ') + @($env:PATH -split ';')
            $others = @($messy | Where-Object { $_ -and -not (Test-KitFolderOnPath -PathValue $_ -KitRoot $kitRoot) })
            $others.Count | Should BeGreaterThan 0
            $env:PATH = $others -join ';'
            # 사례마다 제품 판정을 먼저 확인한다(시험이 만든 PATH 에 키트가 정말 없는가).
            (Test-KitFolderOnPath -PathValue $env:PATH -KitRoot $kitRoot) | Should Be $false
            (Get-CallName) | Should BeExactly '.\kakao.cmd'

            # 1) 모든 문구 키: 펼친 글에 변환되지 않은 표기가 남은 키는 예외 목록과 정확히 같다.
            $left = @()
            foreach ($k in @($script:KitMessages.Keys | Sort-Object)) {
                $t = Get-Msg -Key $k -FormatArgs @('x', 'x', 'x', 'x', 'x')
                if ($t -cmatch $rx) { $left += $k }
            }
            ($left -join ',') | Should BeExactly (($allowed | Sort-Object) -join ',')
        }
        finally { $env:PATH = $savedPath }

        # 2) 실제 새 프로세스로 사람 화면(--json 없음, 카카오톡·--human 없음)을 본다. 키트 항목은 자식 PATH 에서 같은 판정으로 뺀다.
        Use-TempHome {
            foreach ($w in 'help', 'help rooms add', 'help send', 'help path add', 'version x', 'status x', 'home x', 'path foo', 'consent x', 'uninstall x', 'rooms foo', 'read', 'search', 'send', 'foo') {
                $r = Invoke-RealKakao -Words $w -KitOnPath $false -Home2 $env:KAKAO_KIT_HOME
                $r.Err | Should BeNullOrEmpty
                $r.Out.Length | Should BeGreaterThan 0
                $shown = @($r.Out -split "`r?`n")
                $bad = @($shown | Where-Object { $_ -cmatch $rx })
                if ($w -ceq 'help') {
                    # 첫 도움말 화면의 제목 한 줄만 예외(제목 줄 전체가 문구와 같아야 한다).
                    $bad.Count | Should Be 1
                    $bad[0] | Should BeExactly (Get-Msg -Key 'help.title')
                }
                else { $bad.Count | Should Be 0 }
            }
        }
    }
}
