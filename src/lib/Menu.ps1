# 표시와 선택에 같은 키 순서를 쓴다. 숫자 0은 두 화면 모두 마지막 키다.
$script:MenuKeys = @{ main = '12345670'; more = '123450' }

function Format-MenuScreen([string]$Page) {
    $lines = @(
        Get-Msg -Key "menu.$Page"
        foreach ($key in $script:MenuKeys[$Page].ToCharArray()) {
            "$key. " + (Get-Msg -Key "menu.$Page.$key")
        }
        Get-Msg -Key 'menu.prompt'
    )
    return ($lines -join [Environment]::NewLine)
}

function Show-MainMenu { return (Format-MenuScreen 'main') }
function Show-MoreMenu { return (Format-MenuScreen 'more') }

function Invoke-MenuCommand {
    param([scriptblock]$ReadChoice = {
        param($Keys)
        $choice = Join-Path ([Environment]::SystemDirectory) 'choice.exe'
        & $choice /c $Keys /n > $null 2> $null
        return $LASTEXITCODE
    })
    $page = 'main'
    while ($true) {
        if ($page -eq 'main') { Write-Host (Show-MainMenu) }
        else { Write-Host (Show-MoreMenu) }
        $keys = $script:MenuKeys[$page]
        # choice는 숫자 자체가 아니라 1부터 센 위치를 반환한다. 취소(0)·오류(255)는 인덱싱 전에 거른다.
        try { $position = & $ReadChoice $keys } catch { $position = $null }
        if ($position -isnot [int] -or $position -lt 1 -or $position -gt $keys.Length) {
            Write-Host (Get-Msg -Key 'menu.failed')
            return 3
        }
        $key = $keys.Substring($position - 1, 1)
        if ($key -eq '0') {
            if ($page -eq 'main') { return 0 }
            $page = 'main'
            continue
        }
        if ($key -eq '7') {
            $page = 'more'
            continue
        }
        $label = Get-Msg -Key "menu.$page.$key"
        Write-Host (Get-Msg -Key 'menu.selected' -FormatArgs @($label))
        return 0
    }
}
