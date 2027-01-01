# Win32 호출을 한 곳(KakaoWin32 클래스)에 모은다. 창 정보 읽기, 확인과 입력을 한 번에 하는 키·클릭, 창 닫기 요청만 있다.
# 입력(SendCombo, ClickAt)은 C# 안에서 "대상 창 확인 -> 입력"을 한 번의 호출로 끝낸다. PowerShell에서 확인하고 따로 입력하면 그 사이에 창·마우스가 바뀔 수 있기 때문이다.
# 가드(Guard.ps1)를 거치지 않고 이 함수들을 직접 부르지 않는다.
if (-not ('KakaoWin32' -as [type])) {
    Add-KitCompiledType -Stage 'Win32' -Definition @{ TypeDefinition = @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public static class KakaoWin32 {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [StructLayout(LayoutKind.Sequential)] struct MOUSEINPUT { public int dx, dy; public uint mouseData, dwFlags, time; public UIntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort wVk, wScan; public uint dwFlags, time; public UIntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Explicit)] struct INPUTUNION { [FieldOffset(0)] public MOUSEINPUT mi; [FieldOffset(0)] public KEYBDINPUT ki; }
    [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint type; public INPUTUNION u; }
    delegate bool EnumProc(IntPtr h, IntPtr l);

    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern int GetWindowTextW(IntPtr h, StringBuilder s, int max);
    [DllImport("kernel32.dll")] static extern void SetLastError(uint code);
    [DllImport("user32.dll", SetLastError = true)] static extern int GetWindowTextLengthW(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int max);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(POINT p);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, INPUT[] inputs, int size);
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO info);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
    [DllImport("user32.dll")] static extern IntPtr GetThreadDpiAwarenessContext();
    [DllImport("user32.dll")] static extern int GetAwarenessFromDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint dpiX, out uint dpiY);
    [StructLayout(LayoutKind.Sequential)] struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfoW(IntPtr monitor, ref MONITORINFO info);

    // 입력 결과 코드: 0 성공, 1 카카오톡 창 아님, 2 제목 다름, 3 맨 앞 아님, 4 사람 손 감지(또는 기준 없음), 5 다른 키 눌림,
    // 6 허용되지 않은 키 조합, 7 클릭 자리가 다른 창에 가림, 8 마우스 위치가 바뀜, 9 입력 전달 실패, 10 잘못된 인자
    static readonly byte[][] AllowedCombos = new byte[][] {
        new byte[] { 0x11, 0x53 }, new byte[] { 0x11, 0x56 }, new byte[] { 0x11, 0x43 }, new byte[] { 0x11, 0x46 }, new byte[] { 0x0D }, new byte[] { 0x1B }
    };

    public static long[] TopLevelWindows() {
        List<long> list = new List<long>();
        EnumWindows(delegate (IntPtr h, IntPtr l) { list.Add(h.ToInt64()); return true; }, IntPtr.Zero);
        return list.ToArray();
    }
    // 숨은 창까지 센 전체 목록. 열거 자체가 실패하면 던진다(실패를 "창이 없다"로 오해하지 않게). 읽기만 한다.
    public static long[] TopLevelWindowsStrict() {
        List<long> list = new List<long>();
        bool ok = EnumWindows(delegate (IntPtr h, IntPtr l) { list.Add(h.ToInt64()); return true; }, IntPtr.Zero);
        if (!ok) { throw new InvalidOperationException("EnumWindows failed"); }
        return list.ToArray();
    }
    public static bool IsVisible(long h) { return IsWindowVisible(new IntPtr(h)); }
    // 창이 입력을 받을 수 있는 상태인가(WS_DISABLED 가 아님). 읽기만 한다.
    public static bool IsEnabled(long h) { return IsWindowEnabled(new IntPtr(h)); }
    public static string Title(long h) {
        IntPtr p = new IntPtr(h);
        int n = GetWindowTextLengthW(p);
        if (n <= 0) return "";
        StringBuilder sb = new StringBuilder(n + 1);
        GetWindowTextW(p, sb, sb.Capacity);
        return sb.ToString();
    }
    // 제목을 읽는다. 글자가 있다고 했는데 못 읽으면 빈 제목으로 착각하지 않고 예외를 낸다(맨 앞 창 판별을 fail-closed 로 하려는 용도). 읽기만 한다.
    public static string TitleStrict(long h) {
        IntPtr p = new IntPtr(h);
        // .NET Framework 는 부르기 직전에 오류 번호를 지우지 않는다: 앞선 호출이 남긴 값을 실패로 오해하지 않도록 직접 0 으로 비운다.
        SetLastError(0);
        int n = GetWindowTextLengthW(p);
        // 0 은 빈 제목일 수도, 조회 실패일 수도 있다: 오류 번호가 남았으면 실패로 보고 예외를 낸다(빈 제목으로 단정하지 않는다).
        if (n == 0) { if (Marshal.GetLastWin32Error() != 0) throw new InvalidOperationException("title length"); return ""; }
        if (n < 0) throw new InvalidOperationException("title length");
        StringBuilder sb = new StringBuilder(n + 1);
        SetLastError(0);
        int got = GetWindowTextW(p, sb, sb.Capacity);
        if (got <= 0) throw new InvalidOperationException("title");
        return sb.ToString();
    }
    // 시험용: 마지막 오류 번호를 일부러 남긴다(앞선 호출이 남긴 값이 있는 상태를 만든다). 읽기·창 조작 없음.
    public static void PrimeLastError(uint code) { SetLastError(code); }
    public static string ClassName(long h) {
        StringBuilder sb = new StringBuilder(256);
        GetClassNameW(new IntPtr(h), sb, sb.Capacity);
        return sb.ToString();
    }
    public static int ProcessId(long h) {
        uint pid;
        GetWindowThreadProcessId(new IntPtr(h), out pid);
        return (int)pid;
    }
    public static string ProcessName(long h) {
        try { return Process.GetProcessById(ProcessId(h)).ProcessName; } catch { return ""; }
    }
    // 이미 읽은 프로세스 번호로 이름을 읽는다(창 번호를 다시 조회하지 않는다). 못 읽으면 "".
    public static string ProcessNameByPid(int pid) {
        if (pid <= 0) return "";
        try { return Process.GetProcessById(pid).ProcessName; } catch { return ""; }
    }
    public static int[] Rect(long h) {
        RECT r = new RECT();
        if (!GetWindowRect(new IntPtr(h), out r)) return new int[] { 0, 0, 0, 0 };
        return new int[] { r.Left, r.Top, r.Right, r.Bottom };
    }
    public static long Foreground() { return GetForegroundWindow().ToInt64(); }
    // 창 자신이 따르는 DPI(96 = 100%, 144 = 150%). 카카오톡 창은 "시스템 DPI 인식"이라 150% 모니터에서도 96 이 나온다. 모르면 0. 읽기만 한다.
    public static int WindowDpi(long h) {
        if (h == 0) return 0;
        try { return (int)GetDpiForWindow(new IntPtr(h)); } catch (EntryPointNotFoundException) { return 0; }
    }
    // 창이 놓인 모니터의 실제 DPI. 화면에 보이는 창 크기는 이 값을 따른다. 창이 어느 모니터에도 없거나 읽지 못하면 0. 읽기만 한다.
    // 호출하는 쪽 스레드가 모니터별 DPI 인식이어야 실제 값이 나온다(EnableDpiAwareness, ThreadDpiAwareness 로 확인).
    public static int MonitorDpi(long h) {
        if (h == 0) return 0;
        try {
            IntPtr m = MonitorFromWindow(new IntPtr(h), 0); // 0 = 어느 모니터에도 없으면 NULL (가장 가까운 모니터로 짐작하지 않는다)
            if (m == IntPtr.Zero) return 0;
            uint x, y;
            if (GetDpiForMonitor(m, 0, out x, out y) != 0) return 0; // 0 = MDT_EFFECTIVE_DPI, 반환 0 = S_OK
            return (int)x;
        } catch (EntryPointNotFoundException) { return 0; } catch (DllNotFoundException) { return 0; }
    }
    // 창이 놓인 모니터의 핸들. 창 번호가 0 이거나 어느 모니터에도 없으면 0. 읽기만 한다.
    public static long WindowMonitor(long h) {
        if (h == 0) return 0;
        return MonitorFromWindow(new IntPtr(h), 0).ToInt64();
    }
    // 그 모니터의 가로 폭. 지금 스레드가 모니터별 인식이면 실제 픽셀, 비인식이면 배율만큼 줄어든 값이다. 실패하면 0. 읽기만 한다.
    public static int MonitorWidth(long m) {
        if (m == 0) return 0;
        MONITORINFO i = new MONITORINFO();
        i.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (!GetMonitorInfoW(new IntPtr(m), ref i)) return 0;
        return i.rcMonitor.Right - i.rcMonitor.Left;
    }
    // 창이 놓인 모니터의 작업 영역(왼쪽, 위, 오른쪽, 아래)과 주 모니터 여부(1/0). 창이 어느 모니터에도 없거나 못 읽으면 null. 읽기만 한다.
    public static int[] MonitorWork(long h) {
        IntPtr m = MonitorFromWindow(new IntPtr(h), 0);
        if (m == IntPtr.Zero) return null;
        MONITORINFO i = new MONITORINFO();
        i.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (!GetMonitorInfoW(m, ref i)) return null;
        return new int[] { i.rcWork.Left, i.rcWork.Top, i.rcWork.Right, i.rcWork.Bottom, (int)(i.dwFlags & 1u) };
    }
    public static long Root(long h) {
        if (h == 0) return 0;
        return GetAncestor(new IntPtr(h), 2).ToInt64();
    }
    // 창의 바로 위 주인 창(GW_OWNER = 4). 없으면 0. 읽기만 한다(2026-12-02 E0: 저장 창의 주인 = Ctrl+S 를 누른 방 창).
    public static long Owner(long h) {
        if (h == 0) return 0;
        return GetWindow(new IntPtr(h), 4).ToInt64();
    }
    public static long RootAtPoint(int x, int y) {
        POINT p = new POINT();
        p.X = x; p.Y = y;
        IntPtr h = WindowFromPoint(p);
        if (h == IntPtr.Zero) return 0;
        return GetAncestor(h, 2).ToInt64();
    }
    public static void SetForeground(long h) {
        IntPtr p = new IntPtr(h);
        if (IsIconic(p)) ShowWindow(p, 9);
        SetForegroundWindow(p);
    }
    public static long LastInputTick() {
        LASTINPUTINFO li = new LASTINPUTINFO();
        li.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
        GetLastInputInfo(ref li);
        return li.dwTime;
    }
    public static long IdleMs() {
        LASTINPUTINFO li = new LASTINPUTINFO();
        li.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
        GetLastInputInfo(ref li);
        return unchecked((uint)Environment.TickCount - li.dwTime);
    }
    // 눌려 있어도 "사람이 키를 눌렀다"로 세지 않는 키. 한/영 키(VK_HANGUL 0x15)와 한자 키(VK_HANJA 0x19)만 해당한다.
    // 키보드·입력기에 따라 이 키는 손을 떼도 계속 눌린 것으로 읽힌다(실측: 마지막 입력 후 30초가 지나도 20번 중 20번). 이 두 키를 막으면 그런 PC에서는 키트가 입력을 한 번도 못 보낸다. 한자 키(0x19)는 손을 뗀 뒤 5번 읽어 5번 모두 0x15와 함께 눌린 것으로 관측했다(한/영 키의 20번과 별개).
    // 한/영 키는 눌린 채 Ctrl+V·클릭이 가도 문제없던 것을 실제로 확인했다(2026-10-30). 한자 키는 같은 확인을 하지 못했고 모드·변환 키라는 성격에 근거한 판단이다. 검사 범위 0x08~0xDF 의 다른 키는 여기에 넣지 않는다(시험이 정확히 0x15·0x19 2개인지 확인한다).
    public static int[] IgnoredHeldKeys() { return new int[] { 0x15, 0x19 }; }
    // isDown(vk) 로 키 상태를 물어 눌린 키 하나를 돌려준다(없으면 0). 시험이 가짜 isDown 을 끼워 넣을 수 있게 따로 뺐다.
    public static int HeldKeyFrom(Func<int, bool> isDown) {
        int[] ignored = IgnoredHeldKeys();
        for (int vk = 0x08; vk <= 0xDF; vk++) {
            if (Array.IndexOf(ignored, vk) >= 0) continue;
            if (isDown(vk)) return vk;
        }
        return 0;
    }
    // 지금 눌려 있는 키 하나(없으면 0). 사람이 키를 누른 채 키트가 Ctrl 조합을 보내면 엉뚱한 단축키가 되기 때문이다.
    public static int HeldKey() {
        return HeldKeyFrom(delegate (int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; });
    }
    public static bool PostClose(long h) { return PostMessageW(new IntPtr(h), 0x0010, IntPtr.Zero, IntPtr.Zero); }
    // 지금 이 스레드의 DPI 인식 상태: 2 = 모니터별(MonitorDpi 를 믿을 수 있음), 1 = 시스템, 0 = 인식 안 함, -1 = 모름. 읽기만 한다.
    // GetDpiForMonitor 의 결과는 호출한 스레드의 DPI 인식을 따르므로 프로세스가 아니라 스레드 값을 읽는다.
    // 한계: Microsoft 문서는 모니터별 인식 스레드에서 GetDpiForMonitor 대신 GetDpiForWindow 를 권한다. 그러나 카카오톡 창은 시스템 인식이라
    // GetDpiForWindow 가 96 으로 나오는 것이 결함(D-24)의 원인이고, 이 PC 에서 실측(창 96, 모니터 144)으로 모니터 값이 맞음을 확인해 썼다.
    // 혼합 인식 호스트나 다른 Windows 버전에서의 동작은 확인하지 못했다.
    // EnableDpiAwareness 는 실패를 알리지 않으므로(안 되면 시스템 인식으로 떨어질 수 있음) 배율을 믿기 전에 이 값을 확인한다.
    public static int ThreadDpiAwareness() {
        try { return GetAwarenessFromDpiAwarenessContext(GetThreadDpiAwarenessContext()); } catch (EntryPointNotFoundException) { return -1; }
    }
    // 지금 이 스레드의 DPI 인식만 바꾸고 이전 값을 돌려준다(프로세스 설정은 그대로). 실패하면 0. 부른 쪽이 이전 값으로 되돌려야 한다.
    public static long SetThreadDpiContext(long context) {
        try { return SetThreadDpiAwarenessContext(new IntPtr(context)).ToInt64(); } catch (EntryPointNotFoundException) { return 0; }
    }
    // 가장 좋은 DPI 설정(모니터마다 배율이 달라도 실제 픽셀 좌표)을 시도하고, 안 되면 기본 설정으로 되돌아간다.
    public static void EnableDpiAwareness() {
        try { if (SetProcessDpiAwarenessContext(new IntPtr(-4))) return; } catch (EntryPointNotFoundException) { }
        SetProcessDPIAware();
    }

    static bool ComboAllowed(byte[] vks) {
        if (vks == null) return false;
        foreach (byte[] allowed in AllowedCombos) {
            if (allowed.Length != vks.Length) continue;
            bool same = true;
            for (int i = 0; i < allowed.Length; i++) { if (allowed[i] != vks[i]) { same = false; break; } }
            if (same) return true;
        }
        return false;
    }

    // 입력 직전 확인: 카카오톡 창, 제목 정확 일치, 맨 앞, 사람 손 없음(기준 시각과 같음), 눌린 키 없음.
    static int CheckTarget(long hwnd, string expectedTitle, long baselineTick) {
        if (!string.Equals(ProcessName(hwnd), "KakaoTalk", StringComparison.OrdinalIgnoreCase)) return 1;
        if (string.IsNullOrEmpty(expectedTitle) || !string.Equals(Title(hwnd), expectedTitle, StringComparison.Ordinal)) return 2;
        if (Root(Foreground()) != hwnd) return 3;
        if (baselineTick < 0 || LastInputTick() != baselineTick) return 4;
        if (HeldKey() != 0) return 5;
        return 0;
    }

    static INPUT KeyInput(byte vk, bool up) {
        INPUT i = new INPUT();
        i.type = 1;
        i.u.ki.wVk = vk;
        i.u.ki.dwFlags = up ? 2u : 0u;
        return i;
    }
    static INPUT MouseInput(uint flags) {
        INPUT i = new INPUT();
        i.type = 0;
        i.u.mi.dwFlags = flags;
        return i;
    }

    // 확인과 키 입력을 한 번에. 눌렀다 떼는 전체를 SendInput 배열 하나로 보내므로 다른 입력이 끼어들 수 없고 Ctrl이 눌린 채 남지 않는다.
    public static int SendCombo(long hwnd, string expectedTitle, byte[] vks, long baselineTick) {
        if (!ComboAllowed(vks)) return 6;
        // Esc 는 방 창을 닫으므로 메인 창(제목이 정확히 "카카오톡")에만 보낼 수 있다(2026-11-15 사용자 승인, 검색을 닫는 용도). 다른 제목이면 어떤 확인보다 먼저 거절한다.
        if (vks.Length == 1 && vks[0] == 0x1B && !string.Equals(expectedTitle, "카카오톡", StringComparison.Ordinal)) return 6;
        int status = CheckTarget(hwnd, expectedTitle, baselineTick);
        if (status != 0) return status;
        List<INPUT> list = new List<INPUT>();
        for (int i = 0; i < vks.Length; i++) list.Add(KeyInput(vks[i], false));
        for (int i = vks.Length - 1; i >= 0; i--) list.Add(KeyInput(vks[i], true));
        uint sent = SendInput((uint)list.Count, list.ToArray(), Marshal.SizeOf(typeof(INPUT)));
        return sent == (uint)list.Count ? 0 : 9;
    }

    // 확인과 클릭을 한 번에. 커서를 옮긴 뒤 위치·가림·맨 앞·사람 손을 다시 확인하고, 누름/뗌 전체를 배열 하나로 보낸다.
    public static int ClickAt(long hwnd, string expectedTitle, int x, int y, int clicks, long baselineTick) {
        if (clicks < 1 || clicks > 2) return 10;
        int status = CheckTarget(hwnd, expectedTitle, baselineTick);
        if (status != 0) return status;
        SetCursorPos(x, y);
        POINT p = new POINT();
        GetCursorPos(out p);
        if (p.X != x || p.Y != y) return 8;
        if (RootAtPoint(x, y) != hwnd) return 7;
        status = CheckTarget(hwnd, expectedTitle, baselineTick);
        if (status != 0) return status;
        List<INPUT> list = new List<INPUT>();
        for (int i = 0; i < clicks; i++) { list.Add(MouseInput(0x0002)); list.Add(MouseInput(0x0004)); }
        uint sent = SendInput((uint)list.Count, list.ToArray(), Marshal.SizeOf(typeof(INPUT)));
        return sent == (uint)list.Count ? 0 : 9;
    }
}
"@ }
}

# 가드가 쓰는 "제공자": 창 정보·입력·대기를 함수 묶음 하나로 모은다. 시험은 이 묶음을 가짜로 바꿔 끼운다.
function Get-DefaultInputProvider {
    [KakaoWin32]::EnableDpiAwareness()
    return @{
        ProcessName   = { param($h) [KakaoWin32]::ProcessName($h) }
        Title         = { param($h) [KakaoWin32]::Title($h) }
        Foreground    = { [KakaoWin32]::Root([KakaoWin32]::Foreground()) }
        SetForeground = { param($h) [KakaoWin32]::SetForeground($h) }
        SendCombo     = { param($h, $title, $vks, $baseline) [KakaoWin32]::SendCombo([long]$h, [string]$title, [byte[]]$vks, [long]$baseline) }
        ClickAt       = { param($h, $title, $x, $y, $clicks, $baseline) [KakaoWin32]::ClickAt([long]$h, [string]$title, [int]$x, [int]$y, [int]$clicks, [long]$baseline) }
        Rect          = { param($h) $r = [KakaoWin32]::Rect($h); @{ Left = $r[0]; Top = $r[1]; Right = $r[2]; Bottom = $r[3] } }
        RootAtPoint   = { param($x, $y) [KakaoWin32]::RootAtPoint([int]$x, [int]$y) }
        LastInputTick = { [KakaoWin32]::LastInputTick() }
        IdleMs        = { [KakaoWin32]::IdleMs() }
        Sleep         = { param($ms) Start-Sleep -Milliseconds $ms }
        PostClose     = { param($h) [bool][KakaoWin32]::PostClose($h) }
    }
}

# 창 좌표를 실제 화면 픽셀로 읽어야 하는 곳(화면 캡처 등)이 DPI 설정을 켤 때 쓴다(지금 제품 코드에서 부르는 곳은 없다). [KakaoWin32]:: 호출은 이 파일에만 둔다.
function Enable-KitDpiAwareness { [KakaoWin32]::EnableDpiAwareness() }

# 창의 바로 위 주인 창 번호를 읽는다(읽기만, 입력·창 조작 없음). 주인이 없으면 0. 네이티브 클래스는 이 파일만 직접 부른다(Guard 시험).
function Get-KakaoWindowOwner {
    param([Parameter(Mandatory)][long]$Hwnd)
    return [long][KakaoWin32]::Owner($Hwnd)
}

# 지금 맨 앞인 창(최상위)의 읽기 전용 요약(맨 앞 확인이 실패했을 때 "무엇이 앞에 있는지" 보려는 용도). 읽기만 하며 창·키·클릭을 건드리지 않는다.
# 제목은 "비었는가"만 판단하려고 담고, 기록에는 쓰지 않는다(호출한 쪽이 제목을 어디에도 남기지 않는다). 맨 앞 창이 없으면 $null.
function Get-KakaoFrontInfo {
    param([hashtable]$Api = $null)
    $ErrorActionPreference = 'Stop'
    if ($null -eq $Api) {
        $Api = @{
            Foreground = { [long][KakaoWin32]::Foreground() }
            Root       = { param($x) [long][KakaoWin32]::Root($x) }
            ProcessId  = { param($x) [int][KakaoWin32]::ProcessId($x) }
            NameByPid  = { param($p) [string][KakaoWin32]::ProcessNameByPid($p) }
            Rect       = { param($x) [KakaoWin32]::Rect($x) }
            ClassName  = { param($x) [string][KakaoWin32]::ClassName($x) }
            Title      = { param($x) [string][KakaoWin32]::TitleStrict($x) }
            Owner      = { param($x) [long][KakaoWin32]::Owner($x) }
        }
    }
    $fg = [long](& $Api.Foreground)
    $h = [long](& $Api.Root $fg)
    # 맨 앞 창 자체가 없으면 $null(올리기를 다시 해도 된다). 맨 앞 창은 있는데 최상위 창을 못 구하면 조회 실패이므로 예외(거절, 종료 8 경로).
    if ($h -eq 0) {
        if ($fg -ne 0) { throw 'front root window unreadable' }
        return $null
    }
    # 읽기에 실패하면(프로세스 번호·이름·크기·제목) 빈 값으로 얼버무리지 않고 예외를 낸다. 부르는 쪽(Read-KitFront)은 예외를 fail 로 보고 기다리지 않는다.
    # 프로세스 번호는 창 번호로 한 번만 읽고, 이름은 그 번호로 읽는다(창 번호를 두 번 조회하지 않는다).
    $procId = [int](& $Api.ProcessId $h)
    $name = [string](& $Api.NameByPid $procId)
    $r = @(& $Api.Rect $h)
    $width = [int]($r[2] - $r[0]); $height = [int]($r[3] - $r[1])
    if ($procId -le 0 -or [string]::IsNullOrEmpty($name) -or $width -lt 1 -or $height -lt 1) { throw 'front window info unreadable' }
    $class = [string](& $Api.ClassName $h)
    $title = [string](& $Api.Title $h)
    $owner = [long](& $Api.Owner $h)
    # 표본 끝에 창 번호·프로세스 번호·맨 앞 창을 다시 확인한다: 읽는 사이에 달라졌으면 섞인 표본이므로 거절(예외)한다.
    $fg2 = [long](& $Api.Foreground)
    $h2 = [long](& $Api.Root $fg2)
    $pid2 = [int](& $Api.ProcessId $h)
    if ($fg2 -ne $fg -or $h2 -ne $h -or $pid2 -ne $procId) { throw 'front window changed while reading' }
    return [pscustomobject]@{
        Hwnd        = $h
        ProcessId   = $procId
        ProcessName = $name
        Class       = $class
        Title       = $title
        Width       = $width
        Height      = $height
        Owner       = $owner
    }
}

# 새로 뜬 창이 무엇인지 판정할 때 쓰는 값(읽기만). 하나라도 확실히 읽지 못하면 예외다: 읽기 실패가 빈 제목·주인 0 으로 통과되지 않게 한다.
# 다 읽은 뒤에도 종류·프로세스 번호가 그대로이고 창이 보이는 창 목록에 남아 있어야 인정한다. 제목은 -ReadTitle 을 줄 때만 읽는다(아니면 $null).
function Get-KakaoWindowFacts {
    param([Parameter(Mandatory)][long]$Hwnd, [switch]$ReadTitle, [hashtable]$Api = $null)
    $ErrorActionPreference = 'Stop'
    if ($null -eq $Api) {
        $Api = @{
            ClassName = { param($x) [string][KakaoWin32]::ClassName($x) }
            ProcessId = { param($x) [int][KakaoWin32]::ProcessId($x) }
            Title     = { param($x) [string][KakaoWin32]::TitleStrict($x) }
            Owner     = { param($x) [long][KakaoWin32]::Owner($x) }
            Rect      = { param($x) [KakaoWin32]::Rect($x) }
            Present   = { param($x) ([KakaoWin32]::TopLevelWindowsStrict() -contains [long]$x) -and [KakaoWin32]::IsVisible($x) }
        }
    }
    $procId = [int](& $Api.ProcessId $Hwnd)
    $class = [string](& $Api.ClassName $Hwnd)
    $title = $null
    if ($ReadTitle) { $title = [string](& $Api.Title $Hwnd) }
    $owner = [long](& $Api.Owner $Hwnd)
    $r = @(& $Api.Rect $Hwnd)
    $width = [int]($r[2] - $r[0]); $height = [int]($r[3] - $r[1])
    if ($procId -le 0 -or [string]::IsNullOrEmpty($class) -or $width -lt 1 -or $height -lt 1) { throw 'window info unreadable' }
    if ([string](& $Api.ClassName $Hwnd) -cne $class -or [int](& $Api.ProcessId $Hwnd) -ne $procId -or -not (& $Api.Present $Hwnd)) { throw 'window changed while reading' }
    return [pscustomobject]@{
        Hwnd      = $Hwnd
        ProcessId = $procId
        Class     = $class
        Title     = $title
        Owner     = $owner
        Left      = [int]$r[0]
        Top       = [int]$r[1]
        Width     = $width
        Height    = $height
    }
}

# 창이 놓인 모니터의 작업 영역(작업 표시줄을 뺀 자리)과 주 모니터인지(읽기만). 창이 어느 모니터에도 없거나 못 읽으면 예외다.
function Get-KakaoMonitorWork {
    param([Parameter(Mandatory)][long]$Hwnd)
    $ErrorActionPreference = 'Stop'
    $m = [KakaoWin32]::MonitorWork($Hwnd)
    if ($null -eq $m) { throw 'monitor unreadable' }
    return [pscustomobject]@{ Left = $m[0]; Top = $m[1]; Right = $m[2]; Bottom = $m[3]; Primary = ($m[4] -eq 1) }
}

# 창의 프로세스 번호(읽기만). 읽지 못하면 0.
function Get-KakaoWindowProcessId {
    param([Parameter(Mandatory)][long]$Hwnd)
    return [int][KakaoWin32]::ProcessId($Hwnd)
}

# 창이 입력을 받을 수 있는 상태인지 읽는다(읽기만). 읽지 못하면 $false 가 아니라 예외가 나므로 부르는 쪽이 감싼다.
function Test-KakaoWindowEnabled {
    param([Parameter(Mandatory)][long]$Hwnd)
    return [bool][KakaoWin32]::IsEnabled($Hwnd)
}

# 창 DPI 와 모니터 DPI 중 쓸 값을 고른다. 모니터 값이 우선이다: 카카오톡 창은 "시스템 DPI 인식"이라 150% 모니터에서도 창 DPI 가 96 으로 나오지만 화면에는 150% 크기로 보인다(D-24).
# 모니터 값은 호출한 스레드가 모니터별 DPI 인식(-Awareness 2)일 때만 믿는다: 아니면 모니터 값도 시스템 값으로 나와 같은 결함이 조용히 되살아난다(Codex 검증 지적).
# 그때는 창 값을 쓴다(= 고치기 전 동작). 이 경로가 항상 안전하게 거절된다는 보장은 없다(DPI 가상화 상황은 미검증). 모니터 값을 모르면(0 이하) 창 값, 그것도 모르면 96(100%).
function Select-KitDpi {
    # -RequireMonitor: 믿을 수 있는 모니터 값이 없으면 대체값 대신 0(모름)을 준다.
    param([int]$WindowDpi, [int]$MonitorDpi, [int]$Awareness = 2, [switch]$RequireMonitor)
    if ($MonitorDpi -gt 0 -and $Awareness -eq 2) { return $MonitorDpi }
    if ($RequireMonitor) { return 0 }
    if ($WindowDpi -gt 0) { return $WindowDpi }
    return 96
}

# 창이 놓인 모니터의 배율(1.0 = 100%, 1.5 = 150%). 알 수 없으면 1.0(-RequireMonitor 를 주면 0). DPI 설정을 켠 뒤에 불러야 실제 값이 나온다.
function Get-KitWindowScale {
    param([long]$Hwnd, [switch]$RequireMonitor)
    $dpi = Select-KitDpi -WindowDpi ([KakaoWin32]::WindowDpi($Hwnd)) -MonitorDpi ([KakaoWin32]::MonitorDpi($Hwnd)) -Awareness ([KakaoWin32]::ThreadDpiAwareness()) -RequireMonitor:$RequireMonitor
    return ($dpi / 96.0)
}

# 창 크기와 화면 배율을 같은 "모니터별 DPI 인식" 스레드 상태에서 함께 읽는다(읽기만).
# UIAutomation 을 한 번 쓴 프로세스는 시스템 DPI 인식이 되어 EnableDpiAwareness 가 효과가 없다. 그래서 이 스레드만 잠깐 바꿔 읽고 반드시 되돌린다.
# 배율은 서로 다른 두 방법이 같은 값(차이 0.02 이하)을 낼 때만 인정한다: ① GetDpiForMonitor/96(시스템 인식 프로세스에서는 시스템 값이 나올 수 있다고
# 문서에 있다) ② 같은 모니터 핸들의 가로 폭을 모니터별 인식(-4, 실제 픽셀)과 비인식(-1)에서 각각 읽은 비율.
# Scale 이 0 이면 확인하지 못한 것이고 Width·Height 도 0 이다. Why: '' = 전환·크기·① 실패, 'ratio' = ② 를 읽지 못함, 'mismatch' = ① 과 ② 가 다름.
# 이전 상태로 되돌리지 못해도(0 또는 예외) 읽은 값을 버리고 RestoreFailed 를 켠다(부른 쪽이 기록한다). -Api 는 시험이 가짜를 끼우는 자리다.
function Get-KakaoWindowSizeAndScale {
    param([Parameter(Mandatory)][long]$Hwnd, [hashtable]$Api = $null)
    $ErrorActionPreference = 'Stop'
    if ($null -eq $Api) {
        $Api = @{
            SetContext   = { param($context) [KakaoWin32]::SetThreadDpiContext([long]$context) }
            Rect         = { param($x) [KakaoWin32]::Rect($x) }
            Scale        = { param($x) Get-KitWindowScale -Hwnd ([long]$x) -RequireMonitor }
            Monitor      = { param($x) [KakaoWin32]::WindowMonitor([long]$x) }
            MonitorWidth = { param($m) [KakaoWin32]::MonitorWidth([long]$m) }
        }
    }
    $unknown = [pscustomobject]@{ Width = 0; Height = 0; Scale = 0.0; RestoreFailed = $false; Why = '' }
    $result = $unknown
    $old = [long]0
    try { $old = [long](& $Api.SetContext -4) } catch { return $unknown }   # -4 = PER_MONITOR_AWARE_V2
    if ($old -eq 0) { return $unknown }
    $step = ''
    try {
        $r = @(& $Api.Rect $Hwnd)
        $width = [int]($r[2] - $r[0]); $height = [int]($r[3] - $r[1])
        $scale = [double](& $Api.Scale $Hwnd)
        if ($width -ge 1 -and $height -ge 1 -and $scale -gt 0) {
            $step = 'ratio'
            $monitor = [long](& $Api.Monitor $Hwnd)
            $physical = 0; $logical = 0
            if ($monitor -ne 0) {
                $physical = [int](& $Api.MonitorWidth $monitor)
                if ([long](& $Api.SetContext -1) -ne 0) { $logical = [int](& $Api.MonitorWidth $monitor) }   # -1 = UNAWARE
            }
            if ($physical -lt 1 -or $logical -lt 1) { $step = 'ratio' }
            elseif ([math]::Abs($scale - ($physical / [double]$logical)) -gt 0.02) { $step = 'mismatch' }
            else { $step = ''; $result = [pscustomobject]@{ Width = $width; Height = $height; Scale = $scale; RestoreFailed = $false; Why = '' } }
        }
    }
    catch { }   # 읽기 실패: $result 는 모두 0 그대로다
    finally {
        if ($step -ne '') { $result = [pscustomobject]@{ Width = 0; Height = 0; Scale = 0.0; RestoreFailed = $false; Why = $step } }
        $restored = [long]0
        try { $restored = [long](& $Api.SetContext $old) } catch { }
        if ($restored -eq 0) { $result = [pscustomobject]@{ Width = 0; Height = 0; Scale = 0.0; RestoreFailed = $true; Why = '' } }
    }
    return $result
}

# 카카오톡 프로세스가 가진 보이는 최상위 창(저장 대화상자 같은 모달 창 포함). 읽기 전용.
# -Strict 를 주면 창 열거가 실패할 때 던진다(실패를 빈 목록으로 돌려주지 않는다). 주지 않으면 그대로다.
# 그 창이 지금 보이는지 읽기만 한다(없어진 창도 거짓). 검색 닫기 진단 기록(Room.ps1)이 쓴다. 창을 올리거나 바꾸지 않는다.
function Test-KakaoWindowShown {
    param([Parameter(Mandatory)][long]$Hwnd)
    return [KakaoWin32]::IsVisible($Hwnd)
}

function Get-KakaoWindows {
    param([switch]$Strict)
    if ($Strict) { $ErrorActionPreference = 'Stop' }
    $kakaoPids = @(Get-Process -Name KakaoTalk -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
    if ($kakaoPids.Count -eq 0) { return @() }
    $found = @()
    if ($Strict) { $handles = @(Get-KakaoWindowHandlesStrict | ForEach-Object { $_.Hwnd }) }
    else { $handles = [KakaoWin32]::TopLevelWindows() }
    foreach ($h in $handles) {
        if ($kakaoPids -notcontains [KakaoWin32]::ProcessId($h)) { continue }
        if (-not [KakaoWin32]::IsVisible($h)) { continue }
        $r = [KakaoWin32]::Rect($h)
        $found += [pscustomobject]@{
            Hwnd        = [long]$h
            Class       = [KakaoWin32]::ClassName($h)
            Title       = [KakaoWin32]::Title($h)
            ProcessName = [KakaoWin32]::ProcessName($h)
            Rect        = [pscustomobject]@{ Left = $r[0]; Top = $r[1]; Right = $r[2]; Bottom = $r[3] }
        }
    }
    return $found
}

# 화면의 모든 최상위 창 번호(숨은 창 포함, 프로세스로 걸러내지 않음). 창이 정말 사라졌는지 확인하는 데만 쓴다. 읽기 전용.
# 열거나 프로세스 목록 읽기가 실패하면 던진다(빈 목록을 돌려주지 않는다). 카카오톡 프로세스가 하나도 없는 것은 실패가 아니다.
function Get-KakaoWindowHandlesStrict {
    $ErrorActionPreference = 'Stop'
    # 프로세스 이름으로 걸러내지 않는다: 닫힘 판정은 대상 창 번호 두 개가 목록에 있는지를 직접 보는 것이므로, 프로세스 목록 스냅샷에 기대지 않는다.
    $found = @()
    foreach ($h in [KakaoWin32]::TopLevelWindowsStrict()) { $found += [pscustomobject]@{ Hwnd = [long]$h } }
    return $found
}

# 전역 등록(PATH)을 바꾼 뒤 "환경 변수가 바뀌었다"고 열려 있는 창(탐색기 등)에 한 번 알린다. 키·클릭·입력은 보내지 않는다.
# PathRegistry.ps1 의 등록·해제 한 곳에서만 부른다. 알림이 실패해도 등록은 되돌리지 않는다(새 명령 창부터는 바뀐 값을 읽는다).
if (-not ('KakaoKitEnvBroadcast' -as [type])) {
    Add-KitCompiledType -Stage 'Win32' -Definition @{ TypeDefinition = @"
using System;
using System.Runtime.InteropServices;

public static class KakaoKitEnvBroadcast {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr SendMessageTimeoutW(IntPtr window, uint message, UIntPtr wParam, string lParam, uint flags, uint timeoutMs, out UIntPtr result);
    // 모든 최상위 창에 WM_SETTINGCHANGE("Environment")를 보낸다. 응답하지 않는 창은 창마다 최대 2초만 기다리고 넘어간다.
    public static bool Notify() {
        UIntPtr result;
        return SendMessageTimeoutW(new IntPtr(0xFFFF), 0x001A, UIntPtr.Zero, "Environment", 2, 2000, out result) != IntPtr.Zero;
    }
}
"@ }
}

function Send-KitEnvironmentChange { return [KakaoKitEnvBroadcast]::Notify() }
