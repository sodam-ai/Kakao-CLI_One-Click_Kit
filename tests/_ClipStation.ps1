# Clip.Tests.ps1 의 네이티브 시험이 쓰는 도우미. 새 창 스테이션(클립보드가 따로 있다)에 자식 powershell 을 띄우고 끝나기를 기다린다.
# 창 스테이션을 못 만들거나 WinSta0 이면 자식을 띄우지 않는다. 반환: 'exit=<종료 코드>' 또는 실패한 단계.
if (-not ('KakaoKitTestStation' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class KakaoKitTestStation {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO { public int cb; public string reserved, desktop, title; public int x, y, xSize, ySize, xChars, yChars, fill, flags; public short show, reserved2; public IntPtr reserved3, input, output, error; }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr process, thread; public int processId, threadId; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowStationW(string name, uint flags, uint access, IntPtr security);
    [DllImport("user32.dll", SetLastError = true)] static extern bool SetProcessWindowStation(IntPtr station);
    [DllImport("user32.dll")] static extern IntPtr GetProcessWindowStation();
    [DllImport("user32.dll")] static extern bool CloseWindowStation(IntPtr station);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateDesktopW(string name, IntPtr device, IntPtr mode, uint flags, uint access, IntPtr security);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetUserObjectInformationW(IntPtr handle, int index, StringBuilder value, int length, out int needed);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CreateProcessW(string app, StringBuilder command, IntPtr processSecurity, IntPtr threadSecurity, bool inherit, uint flags, IntPtr environment, string directory, ref STARTUPINFO startup, out PROCESS_INFORMATION information);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
    [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr process, uint code);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr process, out uint code);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);

    public static string CurrentName() { return Name(GetProcessWindowStation()); }
    static string Name(IntPtr station) {
        StringBuilder value = new StringBuilder(256);
        int needed;
        GetUserObjectInformationW(station, 2, value, 512, out needed);
        return value.ToString();
    }

    public static string Run(string command, uint milliseconds) {
        IntPtr original = GetProcessWindowStation();
        IntPtr station = CreateWindowStationW(null, 0, 0x37F, IntPtr.Zero);
        if (station == IntPtr.Zero) return "no-station " + Marshal.GetLastWin32Error();
        IntPtr desktop = IntPtr.Zero;
        try {
            string name = Name(station);
            if (name.Length == 0 || String.Equals(name, "WinSta0", StringComparison.OrdinalIgnoreCase)) return "not-isolated";
            if (!SetProcessWindowStation(station)) return "no-switch " + Marshal.GetLastWin32Error();
            int error;
            try {
                desktop = CreateDesktopW("kakaokit-test", IntPtr.Zero, IntPtr.Zero, 0, 0x1FF, IntPtr.Zero);
                error = Marshal.GetLastWin32Error();
            }
            finally { SetProcessWindowStation(original); }
            if (desktop == IntPtr.Zero) return "no-desktop " + error;
            STARTUPINFO startup = new STARTUPINFO();
            startup.cb = Marshal.SizeOf(typeof(STARTUPINFO));
            startup.desktop = name + "\\kakaokit-test";
            PROCESS_INFORMATION information;
            if (!CreateProcessW(null, new StringBuilder(command), IntPtr.Zero, IntPtr.Zero, false, 0x08000000, IntPtr.Zero, null, ref startup, out information)) return "no-process " + Marshal.GetLastWin32Error();
            try {
                if (WaitForSingleObject(information.process, milliseconds) != 0) { TerminateProcess(information.process, 99); return "timeout"; }
                uint code;
                GetExitCodeProcess(information.process, out code);
                return "exit=" + code;
            }
            finally { CloseHandle(information.process); CloseHandle(information.thread); }
        }
        finally {
            if (desktop != IntPtr.Zero) CloseDesktop(desktop);
            CloseWindowStation(station);
        }
    }
}
"@
}

function Invoke-KitClipStation {
    param([Parameter(Mandatory)][string]$Child, [Parameter(Mandatory)][string]$LibDir, [Parameter(Mandatory)][string]$OutFile)
    $command = 'powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File "{0}" -LibDir "{1}" -OutFile "{2}"' -f $Child, $LibDir, $OutFile
    return [KakaoKitTestStation]::Run($command, 120000)
}
