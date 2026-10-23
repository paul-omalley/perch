using System.Runtime.InteropServices;

namespace Perch.Input;

[StructLayout(LayoutKind.Sequential)]
public struct POINT { public int X, Y; }

[StructLayout(LayoutKind.Sequential)]
public struct BITMAPINFOHEADER
{
    public uint Size; public int Width, Height; public ushort Planes, BitCount; public uint Compression, SizeImage;
    public int XPelsPerMeter, YPelsPerMeter; public uint ClrUsed, ClrImportant;
}

/// <summary>A monitor: where it is on the virtual desktop (physical pixels) and its scale (1.0 is 96 dpi).</summary>
public readonly record struct MonitorInfo(int X, int Y, int Width, int Height, double Scale, bool Primary);

/// <summary>
/// The extra Win32 calls the pointer feature needs (cursor, monitors, screen capture, window styles). Kept here, in the input
/// project the feature owns, rather than in the shared Win32 class.
/// </summary>
public static class PointerNative
{
    public const int GWL_EXSTYLE = -20;
    public const int WS_EX_TRANSPARENT = 0x20, WS_EX_TOOLWINDOW = 0x80, WS_EX_NOACTIVATE = 0x08000000, WS_EX_LAYERED = 0x80000;
    public const uint WDA_EXCLUDEFROMCAPTURE = 0x11;
    public const uint SRCCOPY = 0x00CC0020, CAPTUREBLT = 0x40000000;
    public static readonly IntPtr HWND_TOPMOST = new(-1);
    public const uint SWP_NOSIZE = 0x1, SWP_NOMOVE = 0x2, SWP_NOACTIVATE = 0x10, SWP_SHOWWINDOW = 0x40;
    public const int VK_SHIFT = 0x10, VK_CONTROL = 0x11, VK_MENU = 0x12, VK_LWIN = 0x5B, VK_RWIN = 0x5C;

    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] public static extern int GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] public static extern int SetWindowLong(IntPtr hwnd, int index, int value);
    [DllImport("user32.dll")] public static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc proc, IntPtr data);
    [DllImport("user32.dll")] private static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfoRaw info);
    [DllImport("shcore.dll")] private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);

    [StructLayout(LayoutKind.Sequential)]
    private struct MonitorInfoRaw { public int Size; public Platform.Native.RECT Monitor, Work; public uint Flags; }

    [DllImport("winmm.dll")] public static extern uint timeBeginPeriod(uint ms);
    [DllImport("winmm.dll")] public static extern uint timeEndPeriod(uint ms);

    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr obj);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateDIBSection(IntPtr dc, ref BITMAPINFOHEADER header, uint usage, out IntPtr bits, IntPtr section, uint offset);
    [DllImport("gdi32.dll")] public static extern bool BitBlt(IntPtr dest, int x, int y, int w, int h, IntPtr src, int sx, int sy, uint rop);

    /// <summary>The real cursor, in virtual desktop pixels.</summary>
    public static (int X, int Y) Cursor() => GetCursorPos(out var p) ? (p.X, p.Y) : (0, 0);

    /// <summary>True if Ctrl, Shift, Alt or the Windows key is held (an app wants the plain wheel then: zoom, horizontal scroll).</summary>
    public static bool AnyModifierDown() =>
        (GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0 || (GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0 ||
        (GetAsyncKeyState(VK_MENU) & 0x8000) != 0 || (GetAsyncKeyState(VK_LWIN) & 0x8000) != 0 || (GetAsyncKeyState(VK_RWIN) & 0x8000) != 0;

    /// <summary>Every monitor, with its place on the virtual desktop and its scale. Empty if Windows would not say.</summary>
    public static IReadOnlyList<MonitorInfo> Monitors()
    {
        var list = new List<MonitorInfo>();
        try
        {
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (monitor, _, _, _) =>
            {
                var info = new MonitorInfoRaw { Size = Marshal.SizeOf<MonitorInfoRaw>() };
                if (!GetMonitorInfo(monitor, ref info)) return true;
                var scale = 1.0;
                try { if (GetDpiForMonitor(monitor, 0, out var dx, out _) == 0 && dx > 0) scale = dx / 96.0; } catch { }
                var r = info.Monitor;
                list.Add(new MonitorInfo(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top, scale, (info.Flags & 1) != 0));
                return true;
            }, IntPtr.Zero);
        }
        catch { }
        return list;
    }

    /// <summary>Make a window click-through, non-activating and absent from the task switcher.</summary>
    public static void MakeOverlay(IntPtr hwnd)
    {
        var ex = GetWindowLong(hwnd, GWL_EXSTYLE);
        SetWindowLong(hwnd, GWL_EXSTYLE, ex | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW);
    }

    // ---- power throttling: a background tray app is otherwise "efficiency" throttled, which delays the hook thread and the timers

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessPowerThrottlingState { public uint Version, ControlMask, StateMask; }

    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool SetProcessInformation(IntPtr process, int infoClass, ref ProcessPowerThrottlingState info, int size);
    [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentProcess();

    private static int throttlingDone;

    /// <summary>
    /// Ask Windows not to throttle this process's execution speed or timer resolution (ProcessPowerThrottling, version 1, control mask
    /// 1 | 4, state 0 = "do not throttle"). Done once. Failure (an older Windows) is harmless and is logged once.
    /// </summary>
    public static void OptOutOfPowerThrottling()
    {
        if (Interlocked.Exchange(ref throttlingDone, 1) != 0) return;
        try
        {
            var state = new ProcessPowerThrottlingState { Version = 1, ControlMask = 5, StateMask = 0 };
            if (!SetProcessInformation(GetCurrentProcess(), 4, ref state, Marshal.SizeOf<ProcessPowerThrottlingState>()))
                Platform.Log.Info("Could not opt out of power throttling (error " + Marshal.GetLastWin32Error() + ")");
        }
        catch (Exception e) { Platform.Log.Info("Could not opt out of power throttling: " + e.Message); }
    }

    // ---- elevated windows: Windows drops input that an unelevated app injects into an elevated window (UIPI)

    [DllImport("user32.dll")] private static extern IntPtr WindowFromPoint(POINT p);
    [DllImport("user32.dll")] private static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr h);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool GetTokenInformation(IntPtr token, int infoClass, out int info, int size, out int returned);

    private static readonly object elevationGate = new();
    private static IntPtr cachedWindow;
    private static bool cachedBlocked;
    private static long cachedAt;
    private static bool? selfElevated;

    private static bool IsProcessElevated(IntPtr process)
    {
        if (!OpenProcessToken(process, 0x0008 /* TOKEN_QUERY */, out var token)) return true;      // cannot look: assume the worst
        try { return GetTokenInformation(token, 20 /* TokenElevation */, out var elevated, 4, out _) && elevated != 0; }
        finally { CloseHandle(token); }
    }

    /// <summary>
    /// True if input Perch injects at the window under the pointer would be dropped by Windows (that window's process is elevated and
    /// Perch is not), so the caller should leave the real event alone. A window that cannot be examined counts as blocked. Cached
    /// for a second per window, so it is cheap enough for a hook.
    /// </summary>
    public static bool InjectionBlockedAtPointer()
    {
        try
        {
            lock (elevationGate)
            {
                selfElevated ??= IsProcessElevated(GetCurrentProcess());
                if (selfElevated == true) return false;
                if (!GetCursorPos(out var pt)) return false;
                var hwnd = WindowFromPoint(pt);
                if (hwnd == IntPtr.Zero) return false;
                hwnd = GetAncestor(hwnd, 2 /* GA_ROOT */) is var root && root != IntPtr.Zero ? root : hwnd;
                var now = Environment.TickCount64;
                if (hwnd == cachedWindow && now - cachedAt < 1000) return cachedBlocked;
                GetWindowThreadProcessId(hwnd, out var pid);
                var blocked = true;
                var h = OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, pid);
                if (h != IntPtr.Zero)
                {
                    try { blocked = IsProcessElevated(h); } finally { CloseHandle(h); }
                }
                cachedWindow = hwnd; cachedBlocked = blocked; cachedAt = now;
                return blocked;
            }
        }
        catch { return false; }
    }
}
