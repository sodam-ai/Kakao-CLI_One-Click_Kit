$libs = @()
. (Join-Path $PSScriptRoot '_Load.ps1')

# update 는 새 버전으로 바꾸는 방법만 보여 준다. 내려받기·실행·파일 교체가 없고, 임시 KAKAO_KIT_HOME 만 쓴다.
function Invoke-UpdateCli([string]$Words, [string]$Router = (Join-Path $kitRoot 'src\kakao.ps1')) {
    $out = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "[Console]::OutputEncoding = New-Object Text.UTF8Encoding(`$false); & '$($Router.Replace("'", "''"))' $Words; exit `$LASTEXITCODE")
    return @{ Exit = $LASTEXITCODE; Lines = $out; Text = ($out -join "`n") }
}

Describe 'Update: 안내만 하는 update 명령' {
    It '동의 없이 안내 네 줄만 보여 주고 종료 0이며 데이터 폴더를 만들지 않는다' {
        Use-TempHome {
            $old = [Console]::OutputEncoding
            try {
                [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
                $r = Invoke-UpdateCli 'update'
            }
            finally { [Console]::OutputEncoding = $old }
            $r.Exit | Should Be 0
            $expected = @('update.guide', 'update.git', 'update.keep', 'update.notice' | ForEach-Object { Get-Msg -Key $_ })
            ($r.Lines -join '|') | Should BeExactly ($expected -join '|')
            $r.Text | Should Match '시작\.bat'
            $r.Text | Should Match 'git pull'
            $r.Text | Should Match '내려받거나 실행하지 않'
            $r.Text | Should Match '기본 설정에서는'
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It '뒤에 글자를 붙이면 사용법 오류이고 안내를 보여 주지 않으며 아무것도 만들지 않는다' {
        Use-TempHome {
            . (Join-Path $kitRoot 'src\kakao.ps1')
            foreach ($extra in 'status', '--json', '--human', '--from', '') {
                $r = @(Invoke-KakaoCommand -Argv @('update', $extra) 6>&1)
                $r[-1] | Should Be 1
                ($r -join "`n") | Should Match '사용법: kakao update'
                ($r -join "`n") | Should Not Match 'git pull'
            }
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It '내려받기·프로그램 실행·파일 복사·입력이 없다' {
        Use-TempHome {
            . (Join-Path $kitRoot 'src\kakao.ps1')
            function Start-Process { throw 'update 가 프로그램을 실행했습니다' }
            function Invoke-Item { throw 'update 가 항목을 열었습니다' }
            function Invoke-WebRequest { throw 'update 가 내려받았습니다' }
            function Invoke-RestMethod { throw 'update 가 네트워크를 썼습니다' }
            function Copy-Item { throw 'update 가 파일을 복사했습니다' }
            function Read-Host { throw 'update 가 입력을 받았습니다' }
            @(Invoke-KakaoCommand -Argv @('update') 6>&1)[-1] | Should Be 0
            # 함수 가짜로 잡히지 않는 직접 실행(.NET·호출 연산자)은 update 분기의 원문으로 확인한다.
            $router = [IO.File]::ReadAllText((Join-Path $kitRoot 'src\kakao.ps1'), [Text.Encoding]::UTF8)
            $branch = [regex]::Match($router, "(?s)\n        'update' \{(.*?)\n        \}").Groups[1].Value
            $branch | Should Match 'update\.guide'
            $branch | Should Not Match 'Process|Invoke-|Read-|Copy-|Web|Net\.|Download|&|\. \('
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }

    It '문구 사전을 불러오지 못해도 update 는 기록 파일을 만들지 않고 종료 3으로 끝난다' {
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
                $r = Invoke-UpdateCli 'update' (Join-Path $dir 'kakao.ps1')
            }
            finally { [Console]::OutputEncoding = $old }
            $r.Exit | Should Be 3
            $r.Text | Should Be '예상하지 못한 오류로 멈췄습니다.'
            Test-Path -LiteralPath (Get-KitPaths).DataDir | Should Be $false
        }
    }
}
