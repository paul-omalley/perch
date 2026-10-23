using System.Runtime.InteropServices;
using System.Text;
using Perch.Platform.Native;

namespace Perch.Pointer.Presenting;

/// <summary>The Win32 calls the presenting tools need (power, the battery, the desktop window, the window list and the wallpaper).</summary>
internal static class PresentingNative
{
    public const uint ES_CONTINUOUS = 0x80000000, ES_SYSTEM_REQUIRED = 0x1, ES_DISPLAY_REQUIRED = 0x2;

    [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);

    [StructLayout(LayoutKind.Sequential)]
    private struct SystemPowerStatus { public byte ACLineStatus, BatteryFlag, BatteryLifePercent, SystemStatusFlag; public int BatteryLifeTime, BatteryFullLifeTime; }
    [DllImport("kernel32.dll")] private static extern bool GetSystemPowerStatus(out SystemPowerStatus status);

    /// <summary>The battery level (null for a PC with no battery, or when Windows will not say) and whether the PC is on the charger.</summary>
    public static (int? Percent, bool Charging) Battery()
    {
        try
        {
            if (!GetSystemPowerStatus(out var s)) return (null, true);
            var onCharger = s.ACLineStatus == 1 || (s.BatteryFlag & 8) != 0;
            if ((s.BatteryFlag & 128) != 0 || s.BatteryFlag == 255 || s.BatteryLifePercent > 100) return (null, true);
            return (s.BatteryLifePercent, onCharger);
        }
        catch { return (null, true); }
    }

    // ---- windows

    public delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassNameW(IntPtr hwnd, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string? className, string? title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string? className, string? title);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] public static extern int GetWindowLong(IntPtr hwnd, int index);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out RECT rect, int size);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);

    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hwnd, uint command);

    public const uint GW_OWNER = 4;
    public const int WS_EX_APPWINDOW = 0x40000;
    public const int GWL_EXSTYLE = -20;
    public const int WS_EX_TOOLWINDOW = 0x80, WS_EX_NOACTIVATE = 0x08000000;
    public const uint SWP_NOSIZE = 0x1, SWP_NOMOVE = 0x2, SWP_NOACTIVATE = 0x10, SWP_SHOWWINDOW = 0x40;

    public static string ClassOf(IntPtr hwnd)
    {
        var sb = new StringBuilder(256);
        return GetClassNameW(hwnd, sb, sb.Capacity) > 0 ? sb.ToString() : "";
    }

    /// <summary>True for the desktop, the taskbars and the other windows that belong to the shell (never kept bright by Focus Dim).</summary>
    public static bool IsShellClass(string cls) => cls is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd" or "NotifyIconOverflowWindow" or "TopLevelWindowForOverflowXamlIsland";

    public static bool IsCloaked(IntPtr hwnd) => DwmGetWindowAttribute(hwnd, 14, out int cloaked, sizeof(int)) == 0 && cloaked != 0;

    /// <summary>The visible bounds of a window in screen pixels (without the invisible resize border Windows 10 and 11 add), or null.</summary>
    public static RECT? VisibleBounds(IntPtr hwnd)
    {
        if (DwmGetWindowAttribute(hwnd, 9, out RECT r, Marshal.SizeOf<RECT>()) == 0 && r.Right > r.Left) return r;
        return GetWindowRect(hwnd, out r) && r.Right > r.Left ? r : null;
    }

    private static readonly Dictionary<int, string> processNames = new();

    /// <summary>The program's name (no .exe), cached by process id; "" if it cannot be read.</summary>
    public static string ProcessNameOf(int pid)
    {
        lock (processNames)
        {
            if (processNames.TryGetValue(pid, out var cached)) return cached;
            string name;
            try { using var p = System.Diagnostics.Process.GetProcessById(pid); name = p.ProcessName; } catch { name = ""; }
            if (processNames.Count > 512) processNames.Clear();
            processNames[pid] = name;
            return name;
        }
    }

    /// <summary>A tool window (no taskbar button) that nothing owns: a launcher, a flyout or a helper rather than somewhere you work.</summary>
    public static bool IsOwnerlessToolWindow(IntPtr hwnd) =>
        (GetWindowLong(hwnd, GWL_EXSTYLE) & (WS_EX_TOOLWINDOW | WS_EX_APPWINDOW)) == WS_EX_TOOLWINDOW && GetWindow(hwnd, GW_OWNER) == IntPtr.Zero;

    public static int PidOf(IntPtr hwnd) { GetWindowThreadProcessId(hwnd, out var pid); return (int)pid; }

    /// <summary>The top-level window that holds the desktop icons: the one Hide Desktop's cover goes just above.</summary>
    public static IntPtr IconWindow()
    {
        var found = IntPtr.Zero;
        EnumWindows((h, _) =>
        {
            if (FindWindowExW(h, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found != IntPtr.Zero ? found : FindWindowW("Progman", null);
    }

    [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr hwnd, int command);
    private const int SW_HIDE = 0, SW_SHOWNA = 8;

    /// <summary>The desktop's icon layer (the SysListView32 inside SHELLDLL_DefView), wherever Explorer keeps it: inside Progman, or inside a WorkerW once the wallpaper has been moved behind it. Zero if there is none.</summary>
    public static IntPtr IconLayer()
    {
        static IntPtr LayerIn(IntPtr host)
        {
            if (host == IntPtr.Zero) return IntPtr.Zero;
            var view = FindWindowExW(host, IntPtr.Zero, "SHELLDLL_DefView", null);
            return view == IntPtr.Zero ? IntPtr.Zero : FindWindowExW(view, IntPtr.Zero, "SysListView32", null);
        }
        var layer = LayerIn(FindWindowW("Progman", null));
        if (layer != IntPtr.Zero) return layer;
        var found = IntPtr.Zero;
        EnumWindows((h, _) => { var l = LayerIn(h); if (l != IntPtr.Zero) { found = l; return false; } return true; }, IntPtr.Zero);
        return found;
    }

    /// <summary>Show or hide a window that belongs to another program. The request is posted, so a stuck Explorer cannot freeze Perch.</summary>
    public static void SetShownAsync(IntPtr hwnd, bool shown) => ShowWindowAsync(hwnd, shown ? SW_SHOWNA : SW_HIDE);

    /// <summary>The rectangles of the taskbars, in screen pixels.</summary>
    public static List<RECT> Taskbars()
    {
        var list = new List<RECT>();
        foreach (var cls in new[] { "Shell_TrayWnd", "Shell_SecondaryTrayWnd" })
        {
            var h = IntPtr.Zero;
            while ((h = FindWindowExW(IntPtr.Zero, h, cls, null)) != IntPtr.Zero)
                if (IsWindowVisible(h) && GetWindowRect(h, out var r) && r.Right > r.Left && r.Bottom > r.Top) list.Add(r);
        }
        return list;
    }

    // ---- the wallpaper

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool SystemParametersInfoW(uint action, uint param, StringBuilder text, uint winIni);

    /// <summary>The file Windows says is the wallpaper, or "" for a solid colour (or a slideshow it will not name).</summary>
    public static string WallpaperPath()
    {
        try
        {
            var sb = new StringBuilder(520);
            return SystemParametersInfoW(0x73, (uint)sb.Capacity, sb, 0) ? sb.ToString() : "";
        }
        catch { return ""; }
    }
}
