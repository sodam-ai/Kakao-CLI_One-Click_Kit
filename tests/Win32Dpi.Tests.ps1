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

# KK-SCALE(2027-01-02): UIAutomation 을 쓴 프로세스는 시스템 DPI 인식이 되어 배율을 확인하지 못했다. 크기와 배율을 읽는 동안만 스레드를 바꾸고 되돌린다.
Describe 'Win32: 창 크기와 배율을 같은 스레드 상태에서 읽기 (읽기만)' {
    # 가짜 부품: 부른 순서를 $log 에 남긴다. -Old 는 전환이 돌려주는 이전 상태(0 = 전환 실패).
    # 모니터 폭은 마지막으로 바꾼 상태를 따른다: -1(비인식)이면 $Logical, 아니면 $Physical.
    function New-SizeApi {
        param($Log, [long]$Old = 77, [object[]]$Rect = @(10, 20, 460, 361), [double]$Scale = 1.5, [int]$Physical = 1920, [int]$Logical = 1280)
        $state = @{ Context = 0 }
        return @{
            SetContext   = { param($context) [void]$Log.Add(('set:{0}' -f $context)); $state.Context = $context; $Old }.GetNewClosure()
            Rect         = { param($x) [void]$Log.Add(('rect:{0}' -f $x)); $Rect }.GetNewClosure()
            Scale        = { param($x) [void]$Log.Add(('scale:{0}' -f $x)); $Scale }.GetNewClosure()
            Monitor      = { param($x) [void]$Log.Add(('monitor:{0}' -f $x)); 9 }.GetNewClosure()
            MonitorWidth = { param($m) [void]$Log.Add(('width:{0}' -f $m)); if ($state.Context -eq -1) { $Logical } else { $Physical } }.GetNewClosure()
        }
    }
    $script:SizeReadLog = 'set:-4|rect:5|scale:5|monitor:5|width:9|set:-1|width:9|set:77'

    It '모니터별 인식으로 바꾼 상태에서 크기와 배율을 읽고 이전 상태로 되돌린다' {
        $log = New-Object System.Collections.ArrayList
        $got = Get-KakaoWindowSizeAndScale -Hwnd 5 -Api (New-SizeApi $log)
        $got.Width | Should Be 450
        $got.Height | Should Be 341
        $got.Scale | Should Be 1.5
        $got.RestoreFailed | Should Be $false
        $log -join '|' | Should Be $script:SizeReadLog
    }

    It '전환에 실패하면 읽지 않고 모두 0 이다' {
        $log = New-Object System.Collections.ArrayList
        $got = Get-KakaoWindowSizeAndScale -Hwnd 5 -Api (New-SizeApi $log -Old 0)
        ('{0},{1},{2}' -f $got.Width, $got.Height, $got.Scale) | Should Be '0,0,0'
        $log -join '|' | Should Be 'set:-4'
        $api = New-SizeApi $log
        $api.SetContext = { param($context) throw 'no' }
        (Get-KakaoWindowSizeAndScale -Hwnd 5 -Api $api).Scale | Should Be 0
    }

    It '크기나 배율을 읽지 못하면 모두 0 이고, 그래도 이전 상태로 되돌린다' {
        foreach ($case in 'rect-throw', 'scale-throw', 'rect-empty', 'scale-zero') {
            $log = New-Object System.Collections.ArrayList
            $api = New-SizeApi $log
            if ($case -eq 'rect-throw') { $api.Rect = { param($x) throw 'gone' } }
            if ($case -eq 'scale-throw') { $api.Scale = { param($x) throw 'no' } }
            if ($case -eq 'rect-empty') { $api = New-SizeApi $log -Rect @(0, 0, 0, 0) }
            if ($case -eq 'scale-zero') { $api = New-SizeApi $log -Scale 0 }
            $got = Get-KakaoWindowSizeAndScale -Hwnd 5 -Api $api
            ('{0},{1},{2}' -f $got.Width, $got.Height, $got.Scale) | Should Be '0,0,0'
            $log[$log.Count - 1] | Should Be 'set:77'
        }
    }

    It '이전 상태로 되돌리기가 0 을 돌려주면 읽은 값을 버리고 모두 0 이며 복원 실패를 알린다' {
        $log = New-Object System.Collections.ArrayList
        $api = New-SizeApi $log -Scale 1.0 -Logical 1920
        $api.SetContext = { param($context) [void]$log.Add(('set:{0}' -f $context)); if ($context -eq 77) { 0 } else { 77 } }.GetNewClosure()
        $got = Get-KakaoWindowSizeAndScale -Hwnd 5 -Api $api
        ('{0},{1},{2},{3}' -f $got.Width, $got.Height, $got.Scale, $got.RestoreFailed) | Should Be '0,0,0,True'
        $log -join '|' | Should Be $script:SizeReadLog
    }

    It '이전 상태로 되돌리기가 예외를 던져도 던지지 않고 모두 0 이며 복원 실패를 알린다' {
        $log = New-Object System.Collections.ArrayList
        $api = New-SizeApi $log -Scale 1.0 -Logical 1920
        $api.SetContext = { param($context) [void]$log.Add(('set:{0}' -f $context)); if ($context -eq 77) { throw 'restore' } else { 77 } }.GetNewClosure()
        $got = Get-KakaoWindowSizeAndScale -Hwnd 5 -Api $api
        ('{0},{1},{2},{3}' -f $got.Width, $got.Height, $got.Scale, $got.RestoreFailed) | Should Be '0,0,0,True'
        $log -join '|' | Should Be $script:SizeReadLog
    }

    It '두 방법의 배율이 다르면 0 이고 Why 는 mismatch 이며 되돌린다(시스템 값 1.0, 실제 비율 1.5 와 그 반대)' {
        foreach ($case in @(@{ Scale = 1.0; Logical = 1280 }, @{ Scale = 1.5; Logical = 1920 }, @{ Scale = 1.25; Logical = 1280 })) {
            $log = New-Object System.Collections.ArrayList
            $got = Get-KakaoWindowSizeAndScale -Hwnd 5 -Api (New-SizeApi $log -Scale $case.Scale -Logical $case.Logical)
            ('{0},{1},{2},{3}' -f $got.Width, $got.Height, $got.Scale, $got.Why) | Should Be '0,0,0,mismatch'
            $log -join '|' | Should Be $script:SizeReadLog
        }
    }

    It '두 방법의 배율이 0.02 안에서 같으면 첫 번째 값을 돌려준다(반올림된 폭 포함)' {
        foreach ($case in @(@{ Scale = 1.0; Physical = 1920; Logical = 1920 }, @{ Scale = 1.5; Physical = 1920; Logical = 1280 }, @{ Scale = 1.5; Physical = 2560; Logical = 1707 }, @{ Scale = 1.75; Physical = 1920; Logical = 1097 })) {
            $log = New-Object System.Collections.ArrayList
            $got = Get-KakaoWindowSizeAndScale -Hwnd 5 -Api (New-SizeApi $log -Scale $case.Scale -Physical $case.Physical -Logical $case.Logical)
            ('{0},{1},[{2}]' -f $got.Width, $got.Scale, $got.Why) | Should Be ('450,{0},[]' -f $case.Scale)
        }
    }

    It '비율을 읽지 못하면 0 이고 Why 는 ratio 이며 되돌린다(모니터 없음·폭 0·폭 예외·비인식 전환 실패)' {
        foreach ($case in 'no-monitor', 'monitor-throw', 'width-zero', 'width-throw', 'logical-zero', 'unaware-fail') {
            $log = New-Object System.Collections.ArrayList
            $api = New-SizeApi $log
            if ($case -eq 'no-monitor') { $api.Monitor = { param($x) 0 } }
            if ($case -eq 'monitor-throw') { $api.Monitor = { param($x) throw 'gone' } }
            if ($case -eq 'width-zero') { $api = New-SizeApi $log -Physical 0 }
            if ($case -eq 'width-throw') { $api.MonitorWidth = { param($m) throw 'no' } }
            if ($case -eq 'logical-zero') { $api = New-SizeApi $log -Logical 0 }
            if ($case -eq 'unaware-fail') { $api.SetContext = { param($context) [void]$log.Add(('set:{0}' -f $context)); if ($context -eq -1) { 0 } else { 77 } }.GetNewClosure() }
            $got = Get-KakaoWindowSizeAndScale -Hwnd 5 -Api $api
            ('{0},{1},{2},{3},{4}' -f $got.Width, $got.Height, $got.Scale, $got.Why, $got.RestoreFailed) | Should Be '0,0,0,ratio,False'
            $log[$log.Count - 1] | Should Be 'set:77'
        }
    }

    It 'UIAutomation 을 먼저 쓴 새 프로세스에서도 배율을 확인하고, 그 프로세스의 인식 상태는 그대로 둔다' {
        $win32 = Join-Path $kitLibDir 'Win32.ps1'
        $paths = Join-Path $kitLibDir 'Paths.ps1'
        Use-TempHome -Roots @([Environment]::GetFolderPath('CommonDocuments'), $here) -Body {
            $work = Split-Path -Parent $env:KAKAO_KIT_HOME
            # 창을 만들지 않는다. 읽는 대상은 데스크톱 창 하나(UIAutomation 의 뿌리 요소)다.
            $child = @"
`$ErrorActionPreference = 'Stop'
. '$paths'
. '$win32'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
`$desk = [long][System.Windows.Automation.AutomationElement]::RootElement.Current.NativeWindowHandle
Enable-KitDpiAwareness
`$before = [KakaoWin32]::ThreadDpiAwareness()
`$oldScale = Get-KitWindowScale -Hwnd `$desk -RequireMonitor
`$got = Get-KakaoWindowSizeAndScale -Hwnd `$desk
`$after = [KakaoWin32]::ThreadDpiAwareness()
`$none = Get-KakaoWindowSizeAndScale -Hwnd 0
'{0};{1};{2};{3};{4};{5}' -f `$before, `$oldScale, (`$got.Scale -ge 1 -and `$got.Scale -le 3 -and `$got.Width -gt 0 -and `$got.Height -gt 0), `$after, `$none.Scale, [KakaoWin32]::ThreadDpiAwareness()
"@
            $file = Join-Path $work 'size-child.ps1'
            [System.IO.File]::WriteAllText($file, $child, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $file + '"'
            $psi.UseShellExecute = $false
            $psi.CreateNoWindow = $true
            $psi.RedirectStandardOutput = $true
            $psi.EnvironmentVariables['TEMP'] = $work
            $psi.EnvironmentVariables['TMP'] = $work
            $proc = [Diagnostics.Process]::Start($psi)
            try {
                $read = $proc.StandardOutput.ReadToEndAsync()
                if (-not $proc.WaitForExit(60000)) { $proc.Kill(); throw 'child process timed out' }
                $text = $read.Result
            }
            finally { $proc.Dispose() }
            # 전환 전 상태 1(시스템 인식)과 옛 방식의 배율 0 이 재현 조건이다.
            ([string](@($text -split "\r?\n" | Where-Object { $_ -ne '' }) | Select-Object -Last 1)).Trim() | Should Be '1;0;True;1;0;1'
        }
    }
}
