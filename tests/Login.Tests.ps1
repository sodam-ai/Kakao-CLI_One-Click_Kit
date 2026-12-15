$libs = @()
. (Join-Path $PSScriptRoot '_Load.ps1')

# login 은 안내 문구만 보여 준다. 카카오톡·실행 잠금·클립보드를 쓰지 않고, 임시 KAKAO_KIT_HOME 만 쓴다.
function Invoke-LoginCli([string]$Words, [string]$Router = (Join-Path $kitRoot 'src\kakao.ps1')) {
    $out = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "[Console]::OutputEncoding = New-Object Text.UTF8Encoding(`$false); & '$($Router.Replace("'", "''"))' $Words; exit `$LASTEXITCODE")
    return @{ Exit = $LASTEXITCODE; Lines = $out; Text = ($out -join "`n") }
}

Describe 'Login: 안내만 하는 login 명령' {
    It '동의 없이 안내 두 줄만 보여 주고 종료 0이며 데이터 폴더를 만들지 않는다' {
        Use-TempHome {
            $old = [Console]::OutputEncoding
            try {
                [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
                $r = Invoke-LoginCli 'login'
            }
            finally { [Console]::OutputEncoding = $old }
            $r.Exit | Should Be 0
            ($r.Lines -join '|') | Should BeExactly ((Get-Msg -Key 'login.guide') + '|' + (Get-Msg -Key 'login.notice'))
            $r.Text | Should Match '직접 켜고 직접 로그인'
            $r.Text | Should Not Match '로그인됨|로그인되어 있습니다'
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It '뒤에 글자를 붙이면 사용법 오류이고 안내를 보여 주지 않으며 아무것도 만들지 않는다' {
        Use-TempHome {
            . (Join-Path $kitRoot 'src\kakao.ps1')
            foreach ($extra in 'status', '--json', '--human', '') {
                $r = @(Invoke-KakaoCommand -Argv @('login', $extra) 6>&1)
                $r[-1] | Should Be 1
                ($r -join "`n") | Should Match '사용법: kakao login'
                ($r -join "`n") | Should Not Match '직접 켜고'
            }
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It '프로그램을 실행하지 않고 아무것도 입력받지 않는다' {
        Use-TempHome {
            . (Join-Path $kitRoot 'src\kakao.ps1')
            function Start-Process { throw 'login 이 프로그램을 실행했습니다' }
            function Invoke-Item { throw 'login 이 항목을 열었습니다' }
            function Read-Host { throw 'login 이 입력을 받았습니다' }
            @(Invoke-KakaoCommand -Argv @('login') 6>&1)[-1] | Should Be 0
            # 함수 가짜로 잡히지 않는 직접 실행(.NET·호출 연산자)은 login 분기의 원문으로 확인한다.
            $router = [IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), [Text.Encoding]::UTF8)
            $branch = [regex]::Match($router, "(?s)\n        'login' \{(.*?)\n        \}").Groups[1].Value
            $branch | Should Match 'login\.guide'
            $branch | Should Not Match 'Process|Invoke-|Read-|SecureString|Credential|&|\. \('
        }
    }

    It '문구 사전을 불러오지 못해도 login 은 기록 파일을 만들지 않고 종료 3으로 끝난다' {
        Use-TempHome {
            $dir = Join-Path (Split-Path -Parent $env:KAKAO_KIT_HOME) 'fixture'
            $lib = New-Item -ItemType Directory -Path (Join-Path $dir 'lib') -Force
            Copy-Item -LiteralPath (Join-Path $kitRoot 'src\kakao.ps1') -Destination $dir
            foreach ($name in 'Paths', 'Consent', 'Log', 'Manifest') {
                Copy-Item -LiteralPath (Join-Path $kitLibDir ($name + '.ps1')) -Destination $lib.FullName
            }
            $old = [Console]::OutputEncoding
            try {
                [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
                $r = Invoke-LoginCli 'login' (Join-Path $dir 'kakao.ps1')
            }
            finally { [Console]::OutputEncoding = $old }
            $r.Exit | Should Be 3
            $r.Text | Should Be '예상하지 못한 오류로 멈췄습니다.'
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }
}
