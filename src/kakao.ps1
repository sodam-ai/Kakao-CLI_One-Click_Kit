# 카카오톡 키트 CLI 라우터. kakao.cmd / 시작.bat 이 호출한다.
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

foreach ($name in 'Messages.ko.ps1', 'Paths.ps1', 'Log.ps1') {
    . (Join-Path $PSScriptRoot ('lib\' + $name))
}

# 명령이 끝난 뒤, 동작 중 모인 경고(예: 클립보드를 원래대로 되돌리지 못함)를 결과 끝에 한 줄씩 보여 준다. 종료 코드는 바꾸지 않는다(D-18).
function Invoke-KakaoCommand {
    param([string[]]$Argv = @())
    $code = Invoke-KakaoRoute -Argv $Argv
    foreach ($w in (Get-KitWarnings)) { Write-Host (Get-Msg -Key 'warn.line' -FormatArgs @($w)) }
    return $code
}

function Invoke-KakaoRoute {
    param([string[]]$Argv = @())

    if ($Argv.Count -eq 0) {
        Write-Host (Get-Msg -Key 'error.noCommand')
        return 1
    }
    switch ($Argv[0]) {
        'version' {
            Write-Host (Get-Msg -Key 'version.banner' -FormatArgs @(Get-KitVersion))
            return 0
        }
        default {
            Write-Host (Get-Msg -Key 'error.unknownCommand' -FormatArgs @($Argv[0]))
            return 1
        }
    }
}

# 다른 스크립트가 점(.)으로 불러올 때(시험)는 실행하지 않는다.
if ($MyInvocation.InvocationName -ne '.') {
    exit ([int](Invoke-KakaoCommand -Argv $args))
}
