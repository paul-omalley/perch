using System.Runtime.InteropServices;
using System.Text;
using Perch.Core.Actions;
using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;
using Perch.Pointer.PointerTools;

namespace Perch.Pointer.WindowTools;

/// <summary>
/// The Windows calls behind Always On Top and Workspaces: listing the top-level windows as <see cref="WindowFacts"/> (with their visible frame in
/// physical pixels), raising and lowering a window, and putting a window where a workspace says. All the decisions are in Perch.Pointer.Core; this only
/// asks the system and does what it was told. Nothing here closes, quits or kills anything.
/// </summary>
internal static class WindowNative
{
    public const int GWL_EXSTYLE = -20;
    public const long WS_EX_TOPMOST = 0x8, WS_EX_TRANSPARENT = 0x20, WS_EX_TOOLWINDOW = 0x80, WS_EX_LAYERED = 0x80000, WS_EX_APPWINDOW = 0x40000;
    public const uint SWP_NOSIZE = 0x1, SWP_NOMOVE = 0x2, SWP_NOZORDER = 0x4, SWP_NOACTIVATE = 0x10, SWP_SHOWWINDOW = 0x40;
    public const uint LWA_ALPHA = 0x2;
    public const int SW_MINIMIZE = 6, SW_SHOWMINNOACTIVE = 7, SW_RESTORE = 9;
    public const uint GW_HWNDPREV = 3, GW_OWNER = 4;
    public const int ERROR_ACCESS_DENIED = 5;
    public static readonly IntPtr HWND_TOPMOST = new(-1), HWND_NOTOPMOST = new(-2), HWND_TOP = IntPtr.Zero;
    private const int DWMWA_EXTENDED_FRAME_BOUNDS = 9, DWMWA_CLOAKED = 14;

    private delegate bool EnumProc(IntPtr hwnd, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc proc, IntPtr data);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr hwnd, uint command);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] private static extern IntPtr GetWindowLongPtr64(IntPtr hwnd, int index);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] private static extern IntPtr SetWindowLongPtr64(IntPtr hwnd, int index, IntPtr value);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] private static extern int GetWindowLong32(IntPtr hwnd, int index);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] private static extern int SetWindowLong32(IntPtr hwnd, int index, int value);
    [DllImport("user32.dll")] private static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint colour, byte alpha, uint flags);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int command);
    [DllImport("user32.dll")] private static extern bool RedrawWindow(IntPtr hwnd, IntPtr rect, IntPtr region, uint flags);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out RECT value, int size);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out int value, int size);

    // ---- window styles

    public static long ExStyle(IntPtr hwnd) => Environment.Is64BitProcess ? GetWindowLongPtr64(hwnd, GWL_EXSTYLE).ToInt64() : GetWindowLong32(hwnd, GWL_EXSTYLE);

    public static void SetExStyle(IntPtr hwnd, long value)
    {
        if (Environment.Is64BitProcess) SetWindowLongPtr64(hwnd, GWL_EXSTYLE, new IntPtr(value));
        else SetWindowLong32(hwnd, GWL_EXSTYLE, (int)value);
    }

    public static bool IsTopmost(IntPtr hwnd) => (ExStyle(hwnd) & WS_EX_TOPMOST) != 0;

    // ---- listing windows

    private static readonly Dictionary<uint, string?> exeCache = new();
    private static readonly object exeGate = new();

    private static string? ExeOf(uint pid)
    {
        lock (exeGate)
        {
            if (exeCache.TryGetValue(pid, out var cached) && cached != null) return cached;
            string? found = null;
            var handle = Win32.OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, pid);
            if (handle != IntPtr.Zero)
            {
                try
                {
                    var sb = new StringBuilder(1024);
                    var size = (uint)sb.Capacity;
                    if (Win32.QueryFullProcessImageName(handle, 0, sb, ref size)) found = sb.ToString();
                }
                finally { Win32.CloseHandle(handle); }
            }
            if (exeCache.Count > 400) exeCache.Clear();
            exeCache[pid] = found;
            return found;
        }
    }

    private static string Text(IntPtr hwnd)
    {
        var sb = new StringBuilder(256);
        GetWindowText(hwnd, sb, sb.Capacity);
        return sb.ToString();
    }

    private static string ClassOf(IntPtr hwnd)
    {
        var sb = new StringBuilder(128);
        GetClassName(hwnd, sb, sb.Capacity);
        return sb.ToString();
    }

    private static RectD ToRect(RECT r) => new(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top);

    /// <summary>The window as the rules see it. Reads only.</summary>
    public static WindowFacts Facts(IntPtr hwnd)
    {
        GetWindowThreadProcessId(hwnd, out var pid);
        var ex = ExStyle(hwnd);
        var cloaked = DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, out int c, sizeof(int)) == 0 && c != 0;
        var width = 0; var height = 0;
        if (Frame(hwnd) is { } f) { width = (int)f.Width; height = (int)f.Height; }
        return new WindowFacts(hwnd.ToInt64(), Text(hwnd), ClassOf(hwnd), ExeOf(pid), (int)pid,
            IsVisible: IsWindowVisible(hwnd), IsMinimised: IsIconic(hwnd), IsCloaked: cloaked,
            IsToolWindow: (ex & WS_EX_TOOLWINDOW) != 0, IsAppWindow: (ex & WS_EX_APPWINDOW) != 0, HasOwner: GetWindow(hwnd, GW_OWNER) != IntPtr.Zero,
            IsTopmost: (ex & WS_EX_TOPMOST) != 0, Width: width, Height: height, IsOwnProcess: pid == (uint)Environment.ProcessId);
    }

    /// <summary>The window's visible frame (without the invisible resize borders) in physical pixels, or null when it cannot be read. A minimised window has none.</summary>
    public static RectD? Frame(IntPtr hwnd)
    {
        if (IsIconic(hwnd)) return null;
        if (DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, out RECT v, Marshal.SizeOf<RECT>()) == 0) return ToRect(v);
        return Win32.GetWindowRect(hwnd, out var r) ? ToRect(r) : null;
    }

    /// <summary>Every visible top-level window, front first (the order Windows lists them in), with its frame. Windows without a class or that vanish while listing are left out.</summary>
    public static List<OpenWindow> OpenWindows()
    {
        var found = new List<IntPtr>();
        EnumWindows((hwnd, _) => { if (IsWindowVisible(hwnd)) found.Add(hwnd); return true; }, IntPtr.Zero);
        var list = new List<OpenWindow>();
        foreach (var hwnd in found)
        {
            try
            {
                var facts = Facts(hwnd);
                if (facts.ClassName.Length == 0) continue;
                var frame = Frame(hwnd) ?? new RectD(0, 0, 0, 0);
                list.Add(new OpenWindow(facts, frame));
            }
            catch (Exception e) { Log.Warn("Could not read a window: " + e.Message); }
        }
        return list;
    }

    // ---- a program's own name (its description), cached

    private static readonly Dictionary<string, string?> nameCache = new(StringComparer.OrdinalIgnoreCase);

    public static string? AppNameOf(string exe)
    {
        lock (nameCache)
        {
            if (nameCache.TryGetValue(exe, out var cached)) return cached;
            string? name = null;
            try
            {
                var info = System.Diagnostics.FileVersionInfo.GetVersionInfo(exe);
                name = !string.IsNullOrWhiteSpace(info.FileDescription) ? info.FileDescription : info.ProductName;
                name = string.IsNullOrWhiteSpace(name) ? null : name!.Trim();
            }
            catch (Exception) { /* a file that cannot be read has no description */ }
            nameCache[exe] = name;
            return name;
        }
    }

    // ---- displays (usable area in physical pixels)

    /// <summary>The displays with their usable areas, numbered in the order Windows numbers them (the same numbers Mouse Jump shows).</summary>
    public static IReadOnlyList<WorkDisplay> Displays()
    {
        var previous = SetThreadDpiAwarenessContext(new IntPtr(-4));               // per-monitor v2: real pixels on every display
        try { return NativeDisplays.WorkAreas(); }
        finally { if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous); }
    }

    // ---- raising and lowering

    /// <summary>Make the window stay above the others (without activating it). True when Windows did it.</summary>
    public static bool Raise(IntPtr hwnd)
    {
        Win32.SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        return IsTopmost(hwnd);
    }

    /// <summary>Let the window go back among the others. True when it no longer stays on top.</summary>
    public static bool Lower(IntPtr hwnd)
    {
        Win32.SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        return !IsTopmost(hwnd);
    }

    /// <summary>The window just above this one in the stack (so a border can sit right above it), or zero.</summary>
    public static IntPtr Above(IntPtr hwnd) => GetWindow(hwnd, GW_HWNDPREV);

    // ---- a pinned window's look (see-through and click-through), undone when it is unpinned

    /// <summary>What a window's extended style was before Perch touched it.</summary>
    public readonly record struct LookMemory(long OriginalEx, bool Applied);

    /// <summary>Windows that draw themselves in a way an added layered style breaks (Store apps are hosted in a frame window).</summary>
    public static bool LookIsSafe(WindowFacts w) =>
        !string.Equals(w.ClassName, "ApplicationFrameWindow", StringComparison.OrdinalIgnoreCase) && !string.Equals(w.ExeName, "ApplicationFrameHost", StringComparison.OrdinalIgnoreCase);

    /// <summary>Make the window see-through and/or click-through. A window that is already layered (it manages its own transparency) is left alone.</summary>
    public static LookMemory ApplyLook(IntPtr hwnd, WindowToolsSettings s)
    {
        var original = ExStyle(hwnd);
        if (!s.ChangesWindowLook || (original & WS_EX_LAYERED) != 0) return new LookMemory(original, false);
        var ex = original | WS_EX_LAYERED | (s.PinClickThrough ? WS_EX_TRANSPARENT : 0);
        SetExStyle(hwnd, ex);
        var alpha = (byte)Math.Round(255 * Math.Min(Math.Max(s.PinOpacity, WindowToolsSettings.MinOpacity), 1));
        SetLayeredWindowAttributes(hwnd, 0, alpha, LWA_ALPHA);
        RedrawWindow(hwnd, IntPtr.Zero, IntPtr.Zero, 0x485 /* RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_FRAME */);
        return new LookMemory(original, true);
    }

    /// <summary>Put the style back as it was.</summary>
    public static void RestoreLook(IntPtr hwnd, LookMemory m)
    {
        if (!m.Applied || !IsWindow(hwnd)) return;
        SetExStyle(hwnd, m.OriginalEx);
        RedrawWindow(hwnd, IntPtr.Zero, IntPtr.Zero, 0x485);
    }

    // ---- placing a window for a workspace

    public enum PlaceResult { Placed, NeedsAdministrator, Failed }

    /// <summary>
    /// Put the window's visible frame at <paramref name="target"/> (physical pixels). A minimised or maximised window is brought back to its normal size first.
    /// Done twice when the display changed, because Windows rescales a window that crosses to a display of another scale. Leaves the stacking order and the
    /// active window alone. <paramref name="minimiseAfter"/> minimises it again afterwards, without activating anything.
    /// </summary>
    public static PlaceResult Place(IntPtr hwnd, RectD target, bool minimiseAfter)
    {
        var previous = SetThreadDpiAwarenessContext(new IntPtr(-4));
        try
        {
            if (IsIconic(hwnd)) { ShowWindow(hwnd, SW_RESTORE); WaitUntil(() => !IsIconic(hwnd), 600); }
            if (Win32.IsZoomed(hwnd)) { ShowWindow(hwnd, SW_RESTORE); WaitUntil(() => !Win32.IsZoomed(hwnd), 600); }
            for (var pass = 0; pass < 2; pass++)
            {
                if (!Win32.GetWindowRect(hwnd, out var outerNow) || Frame(hwnd) is not { } visibleNow) return PlaceResult.Failed;
                var outer = ToLayout(ToRect(outerNow));
                var o = WindowLayouts.OuterFor(ToLayout(target), outer, ToLayout(visibleNow));
                if (!Win32.SetWindowPos(hwnd, IntPtr.Zero, (int)Math.Round(o.X), (int)Math.Round(o.Y), (int)Math.Round(o.Width), (int)Math.Round(o.Height), SWP_NOZORDER | SWP_NOACTIVATE))
                    return Marshal.GetLastWin32Error() == ERROR_ACCESS_DENIED ? PlaceResult.NeedsAdministrator : PlaceResult.Failed;
                if (pass == 0)
                {
                    Thread.Sleep(60);
                    if (Frame(hwnd) is { } after && Close(after, target)) break;
                }
            }
            if (minimiseAfter) ShowWindow(hwnd, SW_SHOWMINNOACTIVE);
            return PlaceResult.Placed;
        }
        finally { if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous); }
    }

    private static LayoutRect ToLayout(RectD r) => new(r.X, r.Y, r.Width, r.Height);
    private static bool Close(RectD a, RectD b) => Math.Abs(a.X - b.X) <= 2 && Math.Abs(a.Y - b.Y) <= 2 && Math.Abs(a.Width - b.Width) <= 2 && Math.Abs(a.Height - b.Height) <= 2;

    private static void WaitUntil(Func<bool> done, int milliseconds)
    {
        for (var waited = 0; waited < milliseconds && !done(); waited += 20) Thread.Sleep(20);
    }
}
