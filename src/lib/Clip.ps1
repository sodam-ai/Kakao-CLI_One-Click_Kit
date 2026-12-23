# 클립보드 보존. 붙여넣기 자동화가 사용자의 기존 복사 내용을 지우지 않게 "저장 -> 사용 -> 복원"을 한 덩어리로 묶는다.
# 윈도우 클립보드 기록(Win+V)이나 캡처 도구가 변경 직후 클립보드를 잠깐 붙잡거나 빈 값으로 읽히게 하는 일이 실제로 있어서,
# 모든 읽기·쓰기는 "읽혔는지 확인하고, 안 읽히면 재시도하고, 끝내 안 되면 중단"한다. (빈 값을 그대로 믿고 복원하면 사용자의 복사 내용이 지워진다)
# 저장·복원은 글뿐 아니라 메모리에 담긴 형식(HTML·RTF 등)을 바이트 그대로 옮긴다. 메타파일 같은 그림 핸들 형식은 옮기지 못하고 알린다.
# 키트의 모든 쓰기는 클립보드를 연 채로 "남이 바꾸지 않았는지" 확인한 뒤에만 한다: 작업 중에 새로 복사된 것은 덮지 않는다.
Add-Type -AssemblyName System.Windows.Forms

# 형식 열거·바이트 복사·확인 후 쓰기는 .NET Clipboard 클래스로 할 수 없어 Win32 로 한다. 부르는 곳은 아래 접점 함수뿐이다.
if (-not ('KakaoKitClip' -as [type])) {
    Add-KitCompiledType -Stage 'Clip' -Definition @{ TypeDefinition = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class KakaoKitClip {
    public sealed class Item { public uint Id; public string Name; public byte[] Data; }
    public sealed class Snapshot { public uint Sequence; public bool NonText; public int Skipped; public Item[] Formats; }

    [DllImport("user32.dll", SetLastError = true)] static extern bool OpenClipboard(IntPtr owner);
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll", SetLastError = true)] static extern bool EmptyClipboard();
    [DllImport("user32.dll", SetLastError = true)] static extern uint EnumClipboardFormats(uint format);
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr GetClipboardData(uint format);
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetClipboardData(uint format, IntPtr data);
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] static extern int CountClipboardFormats();
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern uint RegisterClipboardFormatW(string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClipboardFormatNameW(uint format, StringBuilder name, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowExW(uint exStyle, string cls, string title, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr GlobalAlloc(uint flags, UIntPtr bytes);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalFree(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr GlobalLock(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern UIntPtr GlobalSize(IntPtr h);

    const string OwnerFormat = "KakaoKitClipboardOwner";

    // 보이지 않는 메시지 전용 창을 주인으로 삼아 연다(주인 없이 비우면 쓰기가 실패할 수 있다). 다른 프로그램이 잡고 있으면 잠깐 기다린다.
    static IntPtr Open() {
        IntPtr window = CreateWindowExW(0, "STATIC", null, 0, 0, 0, 0, 0, new IntPtr(-3), IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        if (window == IntPtr.Zero) throw new InvalidOperationException("clipboard window");
        for (int i = 0; i < 10; i++) {
            if (OpenClipboard(window)) return window;
            Thread.Sleep(50);
        }
        DestroyWindow(window);
        throw new InvalidOperationException("clipboard busy");
    }
    static void Close(IntPtr window) { CloseClipboard(); DestroyWindow(window); }

    // max 보다 큰 자료는 복사하지 않는다(크기를 먼저 보고 거른다).
    static byte[] ReadBytes(uint format, long max) {
        IntPtr h = GetClipboardData(format);
        if (h == IntPtr.Zero) return null;
        ulong size = GlobalSize(h).ToUInt64();
        if (size == 0 || size > int.MaxValue || size > (ulong)max) return null;
        IntPtr p = GlobalLock(h);
        if (p == IntPtr.Zero) return null;
        try { byte[] data = new byte[(int)size]; Marshal.Copy(p, data, 0, data.Length); return data; }
        finally { GlobalUnlock(h); }
    }

    // 지금 내용을 메모리로 옮긴다(읽기만). 그림·파일·소리가 있으면 내용을 읽지 않고 NonText 만 알린다.
    // 옮기지 않는 것: 메모리가 아닌 핸들 형식(Skipped 에 센다), OLE 내부 장부(세지 않는다), 글이 아닌 자료가 합계 상한을 넘는 것(센다).
    public static Snapshot Capture(long maxOtherBytes) {
        IntPtr window = Open();
        try {
            List<uint> ids = new List<uint>();
            uint f = 0;
            while (true) {
                f = EnumClipboardFormats(f);
                if (f == 0) {
                    if (Marshal.GetLastWin32Error() != 0) throw new InvalidOperationException("clipboard enum");
                    break;
                }
                ids.Add(f);
            }
            Snapshot snapshot = new Snapshot();
            List<Item> items = new List<Item>();
            foreach (uint id in ids) {
                // CF_BITMAP, CF_DIB, CF_WAVE, CF_HDROP, CF_DIBV5
                if (id == 2 || id == 8 || id == 12 || id == 15 || id == 17) { snapshot.NonText = true; }
            }
            if (!snapshot.NonText) {
                long used = 0;
                foreach (uint id in ids) {
                    if (id >= 0xC000) {
                        StringBuilder name = new StringBuilder(256);
                        GetClipboardFormatNameW(id, name, name.Capacity);
                        string n = name.ToString();
                        if (n == "DataObject" || n == "Ole Private Data" || n == OwnerFormat) continue;
                    }
                    bool isText = id == 1 || id == 7 || id == 13 || id == 16;
                    bool isMemory = isText || id == 4 || id == 5 || id == 6 || id == 10 || id == 11 || id >= 0xC000;
                    if (!isMemory) { snapshot.Skipped++; continue; }
                    byte[] data = ReadBytes(id, isText ? int.MaxValue : maxOtherBytes - used);
                    // 글을 못 읽은 채로 바꾸면 되돌릴 수 없다: 중단한다.
                    if (data == null && id == 13) throw new InvalidOperationException("clipboard text");
                    if (data == null) { snapshot.Skipped++; continue; }
                    if (!isText) used += data.LongLength;
                    Item item = new Item();
                    item.Id = id; item.Data = data;
                    items.Add(item);
                }
            }
            snapshot.Formats = items.ToArray();
            // 늦게 만드는 형식(지연 렌더링)은 읽는 동안 번호를 올리므로, 다 읽은 뒤 잠근 채로 번호를 적는다.
            snapshot.Sequence = GetClipboardSequenceNumber();
            return snapshot;
        }
        finally { Close(window); }
    }

    static bool Owns(byte[] token) {
        byte[] data = ReadBytes(RegisterClipboardFormatW(OwnerFormat), 1024);
        if (data == null || data.Length < token.Length) return false;
        for (int i = 0; i < token.Length; i++) { if (data[i] != token[i]) return false; }
        return true;
    }

    // 확인과 쓰기를 클립보드를 연 채로 한 번에 한다. 반환: 0 다 씀, 1 남이 바꿔서 손대지 않음, 2 일부 형식을 못 씀.
    // ownerToken 이 있으면(복원) 내 표식이 남아 있을 때만, 없고 expectSequence 가 0 이 아니면(키트의 글 쓰기) 저장한 때와 번호가 같을 때만 쓴다.
    public static int Write(byte[] ownerToken, uint expectSequence, bool allowEmpty, Item[] formats) {
        List<uint> ids = new List<uint>();
        List<IntPtr> handles = new List<IntPtr>();
        try {
            // 비운 뒤에 메모리가 모자라 실패하지 않게 먼저 모두 만든다.
            if (formats != null) {
                foreach (Item item in formats) {
                    uint id = item.Id != 0 ? item.Id : RegisterClipboardFormatW(item.Name);
                    if (id == 0) throw new InvalidOperationException("clipboard format");
                    IntPtr h = GlobalAlloc(2, new UIntPtr((ulong)item.Data.Length));
                    if (h == IntPtr.Zero) throw new InvalidOperationException("clipboard memory");
                    ids.Add(id); handles.Add(h);
                    IntPtr p = GlobalLock(h);
                    if (p == IntPtr.Zero) throw new InvalidOperationException("clipboard memory");
                    Marshal.Copy(item.Data, 0, p, item.Data.Length);
                    GlobalUnlock(h);
                }
            }
            IntPtr window = Open();
            try {
                if (ownerToken != null) {
                    if (!Owns(ownerToken) && !(allowEmpty && CountClipboardFormats() == 0)) return 1;
                }
                else if (expectSequence != 0 && GetClipboardSequenceNumber() != expectSequence) return 1;
                if (!EmptyClipboard()) throw new InvalidOperationException("clipboard empty");
                int failed = 0;
                for (int i = 0; i < ids.Count; i++) {
                    if (SetClipboardData(ids[i], handles[i]) != IntPtr.Zero) handles[i] = IntPtr.Zero;
                    else failed++;
                }
                return failed == 0 ? 0 : 2;
            }
            finally { Close(window); }
        }
        finally {
            foreach (IntPtr h in handles) { if (h != IntPtr.Zero) GlobalFree(h); }
        }
    }
}
"@
    }
}

# 글이 아닌 형식을 저장할 합계 상한. 넘는 형식은 옮기지 않고 알린다.
$script:KitClipMaxOtherBytes = 64MB

# 윈도우 클립보드에 닿는 호출은 전부 이 함수 한 곳에 모은다(시험이 이 접점만 가짜로 바꿔 실제 클립보드를 건드리지 않게 하려는 것).
# 각 항목은 호출 한 줄을 인자 그대로 감쌀 뿐이다. 재시도·대기·예외 처리·판정은 아래 제품 함수에 그대로 있고, 여기에는 넣지 않는다.
function New-KitRealClipboardApi {
    return @{
        ContainsImage        = { [System.Windows.Forms.Clipboard]::ContainsImage() }
        ContainsFileDropList = { [System.Windows.Forms.Clipboard]::ContainsFileDropList() }
        ContainsAudio        = { [System.Windows.Forms.Clipboard]::ContainsAudio() }
        ContainsText         = { [System.Windows.Forms.Clipboard]::ContainsText() }
        GetText              = { [System.Windows.Forms.Clipboard]::GetText() }
        GetDataObject        = { [System.Windows.Forms.Clipboard]::GetDataObject() }
        Capture              = { param($MaxOtherBytes) [KakaoKitClip]::Capture($MaxOtherBytes) }
        Write                = { param($Token, $ExpectSequence, $AllowEmpty, $Formats) [KakaoKitClip]::Write($Token, $ExpectSequence, $AllowEmpty, $Formats) }
    }
}

# 제품은 항상 진짜 접점을 쓴다. 불러올 때 무조건 이 값으로 정하고, 환경 변수·명령줄·설정은 읽지 않는다(시험만 같은 범위 변수를 잠깐 바꾼다).
$script:KitClipApi = New-KitRealClipboardApi

function New-ClipboardError {
    param([Parameter(Mandatory)][string]$Key)
    $e = New-Object KakaoClipboardException -ArgumentList @(Get-Msg -Key $Key)
    # New-KitError 와 같이 문구 키를 남긴다(기록의 reason= 과 ErrorCodes 표가 쓴다. 키에는 본문이 없다).
    $e.Data['kitReason'] = $Key
    return $e
}

# 클립보드는 STA 스레드에서만 안정적으로 쓸 수 있다.
function Assert-ClipboardSta {
    $ErrorActionPreference = 'Stop'
    if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
        throw (New-ClipboardError -Key 'clip.notSta')
    }
}

# 다른 프로그램이 클립보드를 잠깐 잡고 있으면 실패하므로 몇 번 다시 시도한다. 키트가 일부러 던진 거부는 재시도하지 않는다.
function Invoke-ClipboardRetry {
    param([Parameter(Mandatory)][scriptblock]$Body)
    $ErrorActionPreference = 'Stop'
    for ($i = 1; $i -le 5; $i++) {
        try { return (& $Body) }
        catch {
            if ($_.Exception -is [KakaoKitException]) { throw }
            if ($i -eq 5) { throw (New-ClipboardError -Key 'clip.busy') }
            Start-Sleep -Milliseconds 100
        }
    }
}

# 클립보드에 기대한 글이 읽힐 때까지(최대 TimeoutMs) 기다린다. 읽기가 일시적으로 비어 보이는 경우를 견딘다.
function Wait-ClipboardText {
    param([string]$Expected, [int]$TimeoutMs = 2000)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    do {
        try { if ([string]::Equals((& $script:KitClipApi.GetText), $Expected, [System.StringComparison]::Ordinal)) { return $true } } catch { }
        Start-Sleep -Milliseconds 50
    } while ([DateTime]::UtcNow -lt $deadline)
    return $false
}

# 저장 내용을 한 번에(클립보드를 연 채로) 읽어 온다. 확인과 읽기 사이에 그림·파일이 복사됐으면 여기서도 똑같이 거부한다.
function Complete-ClipboardSnapshot {
    $ErrorActionPreference = 'Stop'
    $capture = & $script:KitClipApi.Capture $script:KitClipMaxOtherBytes
    if ($capture.NonText) { throw (New-ClipboardError -Key 'clip.nonText') }
    $formats = @($capture.Formats)
    $text = ''
    foreach ($item in $formats) {
        if ($item.Id -eq 13) { $text = ([System.Text.Encoding]::Unicode.GetString($item.Data) -split "`0")[0] }
    }
    $hasText = $text.Length -gt 0
    # 빈 글만 있으면 보존할 글이 없다: 빈 글을 되돌려 놓지 않는다(다른 형식은 그대로 둔다).
    if (-not $hasText) { $formats = @($formats | Where-Object { 1, 7, 13, 16 -notcontains $_.Id }) }
    return @{
        HasText  = $hasText
        Text     = $(if ($hasText) { $text } else { $null })
        Formats  = [KakaoKitClip+Item[]]$formats
        Sequence = [uint32]$capture.Sequence
        Skipped  = [int]$capture.Skipped
    }
}

# 지금 클립보드를 저장한다. 이미지·파일처럼 안전하게 되돌릴 수 없는 내용이면 바꾸기 전에 거부한다.
# 글자가 있다고 나오는데 내용이 비어 읽히면(일시적 현상) 다시 읽고, 끝내 못 읽으면 중단한다: 비어 있다고 착각해 복원하면 원래 내용이 지워진다.
function Get-ClipboardSnapshot {
    $ErrorActionPreference = 'Stop'
    Assert-ClipboardSta
    $emptySeen = 0
    $emptyTextSeen = 0
    for ($i = 1; $i -le 40; $i++) {
        try {
            if ((& $script:KitClipApi.ContainsImage) -or (& $script:KitClipApi.ContainsFileDropList) -or (& $script:KitClipApi.ContainsAudio)) { throw (New-ClipboardError -Key 'clip.nonText') }
            if (& $script:KitClipApi.ContainsText) {
                $emptySeen = 0
                $text = & $script:KitClipApi.GetText
                if ($text.Length -gt 0) { return (Complete-ClipboardSnapshot) }
                # 일시적 빈 값은 곧 글이 읽히지만, 계속 비어 있으면 진짜 빈 글(보존할 글 없음)이다.
                $emptyTextSeen++
                if ($emptyTextSeen -ge 20) { return (Complete-ClipboardSnapshot) }
            }
            else {
                $data = & $script:KitClipApi.GetDataObject
                if ($null -ne $data -and @($data.GetFormats()).Count -gt 0) { throw (New-ClipboardError -Key 'clip.nonText') }
                $emptySeen++
                if ($emptySeen -ge 2) { return (Complete-ClipboardSnapshot) }
            }
        }
        catch {
            if ($_.Exception -is [KakaoKitException]) { throw }
        }
        Start-Sleep -Milliseconds 80
    }
    throw (New-ClipboardError -Key 'clip.busy')
}

# 글을 클립보드에 넣는다. 윈도우 클립보드 기록·클라우드 동기화에서 빼 달라는 표시(대화 내용이 기록에 남지 않게)와, 내가 넣었다는 표식(Token)을 함께 넣는다.
# ExpectSequence 가 0 이 아니면 그때 뒤로 아무도 바꾸지 않았을 때만 넣는다. 반환: 0 넣음, 1 그 사이에 바뀌어 넣지 않음, 2 일부만 들어감.
function Set-KitClipboardText {
    param(
        [Parameter(Mandatory)][string]$Text,
        [byte[]]$Token = [guid]::NewGuid().ToByteArray(),
        [uint32]$ExpectSequence = 0
    )
    $formats = New-Object 'System.Collections.Generic.List[KakaoKitClip+Item]'
    $formats.Add((New-Object 'KakaoKitClip+Item' -Property @{ Name = 'KakaoKitClipboardOwner'; Data = $Token }))
    foreach ($name in 'CanIncludeInClipboardHistory', 'CanUploadToCloudClipboard', 'ExcludeClipboardContentFromMonitorProcessing') {
        $formats.Add((New-Object 'KakaoKitClip+Item' -Property @{ Name = $name; Data = [byte[]](0, 0, 0, 0) }))
    }
    $formats.Add((New-Object 'KakaoKitClip+Item' -Property @{ Id = [uint32]13; Data = [System.Text.Encoding]::Unicode.GetBytes($Text + "`0") }))
    $items = $formats.ToArray()
    return (Invoke-ClipboardRetry { & $script:KitClipApi.Write $null $ExpectSequence $false $items })
}

# 저장해 둔 내용을 되돌린다. Token 을 주면 그 표식이 남아 있을 때만 되돌린다(AllowEmpty: 일부만 넣은 뒤 비어 있는 경우도 허용).
# 반환: 'restored' 되돌림, 'partial' 되돌렸지만 일부 형식이 빠짐, 'changed' 남이 바꿔서 손대지 않음.
function Restore-ClipboardSnapshot {
    param([Parameter(Mandatory)][hashtable]$Snapshot, [byte[]]$Token, [bool]$AllowEmpty = $false)
    $ErrorActionPreference = 'Stop'
    $status = Invoke-ClipboardRetry { & $script:KitClipApi.Write $Token ([uint32]0) $AllowEmpty $Snapshot.Formats }
    if ($status -eq 1) { return 'changed' }
    if ($Snapshot.HasText) {
        if (-not (Wait-ClipboardText -Expected ([string]$Snapshot.Text) -TimeoutMs 2000)) { throw (New-ClipboardError -Key 'clip.restoreFailed') }
    }
    if ($status -eq 2 -or $Snapshot.Skipped -gt 0) { return 'partial' }
    return 'restored'
}

function Add-KitClipboardWarning {
    param([Parameter(Mandatory)][string]$Key)
    if (Get-Command Add-KitWarning -ErrorAction SilentlyContinue) { Add-KitWarning -Warning (Get-Msg -Key $Key) -Key $Key }
}

function Use-TextClipboard {
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][scriptblock]$Action
    )
    $ErrorActionPreference = 'Stop'
    $token = [guid]::NewGuid().ToByteArray()
    # 저장과 넣기 사이에 내용이 바뀌면 넣지 않고 새 내용을 다시 저장한다.
    for ($try = 1; $try -le 3; $try++) {
        $snapshot = Get-ClipboardSnapshot
        $written = Set-KitClipboardText -Text $Text -Token $token -ExpectSequence $snapshot.Sequence
        if ($written -ne 1) { break }
    }
    if ($written -eq 1) { throw (New-ClipboardError -Key 'clip.setFailed') }
    try {
        # 넣은 글이 정말 읽히는지 확인한다. 아니면 Ctrl+V가 엉뚱한 글을 붙여넣게 된다.
        if ($written -ne 0 -or -not (Wait-ClipboardText -Expected $Text)) { throw (New-ClipboardError -Key 'clip.setFailed') }
        return (& $Action)
    }
    finally {
        try {
            $restored = Restore-ClipboardSnapshot -Snapshot $snapshot -Token $token -AllowEmpty ($written -eq 2)
            if ($restored -ceq 'changed') { Add-KitClipboardWarning -Key 'clip.keptNew' }
            elseif ($restored -ceq 'partial') { Add-KitClipboardWarning -Key 'clip.formatsLost' }
        }
        catch { Add-KitClipboardWarning -Key 'clip.restoreFailed' }
    }
}
