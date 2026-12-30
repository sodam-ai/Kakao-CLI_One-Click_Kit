$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$libs = @('Win32')
. (Join-Path $here '_Load.ps1')

Describe 'Win32: DPI 배율 도우미 (읽기만)' {
    It 'Get-KitWindowScale never throws and answers 1.0 when the window scale is unknown' {
        $e = Get-ThrownError { [void](Get-KitWindowScale -Hwnd 0) }
        $e | Should BeNullOrEmpty
        (Get-KitWindowScale -Hwnd 0) | Should Be 1
    }

    # D-24: 카카오톡 창은 "시스템 DPI 인식"이라 150% 모니터에서도 창 DPI 가 96 으로 나온다(2026-11-10 실측). 화면에 보이는 크기는 모니터 배율을 따르므로 모니터 값을 우선한다.
    It 'Select-KitDpi prefers the monitor DPI, because a system-aware window reports 96 on a 150% monitor (D-24)' {
        Select-KitDpi -WindowDpi 96 -MonitorDpi 144 | Should Be 144
        Select-KitDpi -WindowDpi 144 -MonitorDpi 144 | Should Be 144
        Select-KitDpi -WindowDpi 144 -MonitorDpi 96 | Should Be 96
        Select-KitDpi -WindowDpi 96 -MonitorDpi 96 | Should Be 96
    }

    It 'Select-KitDpi falls back to the window DPI and then to 96 when a value is unknown' {
        Select-KitDpi -WindowDpi 144 -MonitorDpi 0 | Should Be 144
        Select-KitDpi -WindowDpi 0 -MonitorDpi 120 | Should Be 120
        Select-KitDpi -WindowDpi 0 -MonitorDpi 0 | Should Be 96
        Select-KitDpi -WindowDpi -1 -MonitorDpi -1 | Should Be 96
    }

    It 'with -RequireMonitor an unconfirmed scale is 0 instead of a fallback value' {
        Select-KitDpi -WindowDpi 96 -MonitorDpi 144 -Awareness 2 -RequireMonitor | Should Be 144
        Select-KitDpi -WindowDpi 96 -MonitorDpi 0 -Awareness 2 -RequireMonitor | Should Be 0
        Select-KitDpi -WindowDpi 96 -MonitorDpi 144 -Awareness 1 -RequireMonitor | Should Be 0
        Select-KitDpi -WindowDpi 0 -MonitorDpi 0 -Awareness 2 -RequireMonitor | Should Be 0
        (Get-KitWindowScale -Hwnd 0 -RequireMonitor) | Should Be 0
        (Get-KitWindowScale -Hwnd 0) | Should Be 1
    }

    It 'Get-KitWindowScale answers a plausible scale (1.0 to 3.0) for every visible window on this PC' {
        Enable-KitDpiAwareness
        foreach ($h in [KakaoWin32]::TopLevelWindows()) {
            if (-not [KakaoWin32]::IsVisible($h)) { continue }
            $s = Get-KitWindowScale -Hwnd $h
            ($s -ge 1.0 -and $s -le 3.0) | Should Be $true
        }
    }

    # D-24 보강(2026-11-11, Codex 검증 지적): 모니터 DPI 는 호출한 스레드가 모니터별 DPI 인식(2)일 때만 믿을 수 있다.
    # 아니면(시스템 인식 1, 비인식 0, 모름 -1) 모니터 값도 시스템 값으로 나와 같은 결함이 조용히 되살아나므로 믿지 않고 창 값을 쓴다(= 고치기 전 동작).
    It 'Select-KitDpi trusts the monitor DPI only when the calling thread is per-monitor aware (awareness 2)' {
        Select-KitDpi -WindowDpi 96 -MonitorDpi 144 -Awareness 2 | Should Be 144
        Select-KitDpi -WindowDpi 96 -MonitorDpi 144 -Awareness 1 | Should Be 96
        Select-KitDpi -WindowDpi 96 -MonitorDpi 144 -Awareness 0 | Should Be 96
        Select-KitDpi -WindowDpi 96 -MonitorDpi 144 -Awareness -1 | Should Be 96
        Select-KitDpi -WindowDpi 0 -MonitorDpi 144 -Awareness 1 | Should Be 96
        Select-KitDpi -WindowDpi 120 -MonitorDpi 144 -Awareness 1 | Should Be 120
    }

    It 'Enable-KitDpiAwareness makes the main thread of a fresh process per-monitor aware (the DPI fix depends on it)' {
        $win32 = Join-Path $kitLibDir 'Win32.ps1'
        $paths = Join-Path $kitLibDir 'Paths.ps1'
        # 자식은 실제로 C# 부품을 컴파일하므로 임시 파일 자리(TEMP/TMP)를 격리 폴더로 지정한다(부모 환경은 그대로, 자식 시작 설정에만).
        Use-TempHome -Roots @([Environment]::GetFolderPath('CommonDocuments'), $here) -Body {
            $work = Split-Path -Parent $env:KAKAO_KIT_HOME
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -Command "' + (". '$paths'; . '$win32'; Enable-KitDpiAwareness; [KakaoWin32]::ThreadDpiAwareness()").Replace('"', '\"') + '"'
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.EnvironmentVariables['TEMP'] = $work
            $psi.EnvironmentVariables['TMP'] = $work
            $proc = [Diagnostics.Process]::Start($psi)
            try {
                $text = $proc.StandardOutput.ReadToEnd()
                [void]$proc.WaitForExit(60000)
            }
            finally { $proc.Dispose() }
            ([string](@($text -split "\r?\n" | Where-Object { $_ -ne '' }) | Select-Object -Last 1)).Trim() | Should Be '2'
        }
    }

    It 'Get-KitWindowScale hands the real thread awareness to Select-KitDpi' {
        Enable-KitDpiAwareness
        $expected = [KakaoWin32]::ThreadDpiAwareness()
        Mock Select-KitDpi { return 96 }
        [void](Get-KitWindowScale -Hwnd 0)
        Assert-MockCalled Select-KitDpi -Exactly 1 -ParameterFilter ([scriptblock]::Create('$Awareness -eq ' + $expected))
    }
}
