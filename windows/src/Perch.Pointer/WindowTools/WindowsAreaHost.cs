using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Threading;
using Perch.Core.Actions;
using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.WindowTools;

/// <summary>
/// The Windows side of the API v2 windows area (<see cref="IWindowsAreaHost"/>): displays, windows and what can be done to a window by handle. All the
/// rules are in Perch.Pointer.Core (targeting, layouts, ids); this only asks the system and does what it was told. Frames are physical pixels with
/// per-monitor DPI awareness. Nothing here closes or quits anything. It is read from request threads; pinning hops to the UI thread (the pin service owns WPF windows).
/// </summary>
public sealed class WindowsAreaHost : IWindowsAreaHost
{
    private readonly Func<bool> perchElevated;

    public WindowsAreaHost(Func<bool> perchElevated) { this.perchElevated = perchElevated; }

    public string PinMode => "topmost";
    public bool TitlesAvailable => true;
    public bool? ElevatedWindowMove => perchElevated();

    // ---- native

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MonitorInfoEx { public int Size; public RECT Monitor, Work; public uint Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DisplayDevice
    {
        public int Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string String;
        public int StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key;
    }
    [StructLayout(LayoutKind.Sequential)] private struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)]
    private struct WindowPlacement { public int Length, Flags, ShowCmd; public Point MinPosition, MaxPosition; public RECT NormalPosition; }

    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);
    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc proc, IntPtr data);
    [DllImport("user32.dll", EntryPoint = "GetMonitorInfoW", CharSet = CharSet.Unicode)] private static extern bool GetMonitorInfoEx(IntPtr monitor, ref MonitorInfoEx info);
    [DllImport("user32.dll", EntryPoint = "EnumDisplayDevicesW", CharSet = CharSet.Unicode)] private static extern bool EnumDisplayDevices(string? device, uint index, ref DisplayDevice info, uint flags);
    [DllImport("shcore.dll")] private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int command);
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint from, uint to, bool attach);
    [DllImport("user32.dll")] private static extern bool GetWindowPlacement(IntPtr hwnd, ref WindowPlacement placement);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool GetTokenInformation(IntPtr token, int infoClass, out int info, int length, out int returned);

    private const int SW_MINIMIZE = 6, SW_RESTORE = 9;

    // ---- displays

    public IReadOnlyList<DisplayRecord> Displays()
    {
        var previous = SetThreadDpiAwarenessContext(new IntPtr(-4));            // per-monitor v2: real pixels on every display
        try
        {
            var list = new List<DisplayRecord>();
            var number = 0;
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (monitor, _, _, _) =>
            {
                number++;
                var info = new MonitorInfoEx { Size = Marshal.SizeOf<MonitorInfoEx>(), Device = "" };
                if (!GetMonitorInfoEx(monitor, ref info)) return true;
                var scale = 1.0;
                try { if (GetDpiForMonitor(monitor, 0, out var dx, out _) == 0 && dx > 0) scale = dx / 96.0; } catch (Exception) { /* an older Windows: one scale */ }
                var (path, name) = MonitorIdentity(info.Device ?? "");
                var id = DisplayIds.Windows(string.IsNullOrEmpty(path) ? (info.Device ?? "display" + number) : path);
                var m = info.Monitor; var w = info.Work;
                var frame = new WRect(m.Left, m.Top, m.Right - m.Left, m.Bottom - m.Top);
                var usable = new WRect(w.Left, w.Top, w.Right - w.Left, w.Bottom - w.Top);
                list.Add(DisplayRecord.Make(id, string.IsNullOrWhiteSpace(name) ? "Display " + number : name, (info.Flags & 1) != 0, frame, usable, Math.Round(scale, 2), (int)frame.W, (int)frame.H));
                return true;
            }, IntPtr.Zero);
            return list;
        }
        finally { if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous); }
    }

    /// <summary>The monitor's interface path (stable across reboots: it names the monitor's EDID and the port) and its friendly name, for a device such as \\.\DISPLAY2.</summary>
    private static (string Path, string Name) MonitorIdentity(string device)
    {
        try
        {
            var d = new DisplayDevice { Size = Marshal.SizeOf<DisplayDevice>(), Name = "", String = "", Id = "", Key = "" };
            if (EnumDisplayDevices(device, 0, ref d, 1 /* EDD_GET_DEVICE_INTERFACE_NAME */)) return (d.Id ?? "", d.String ?? "");
        }
        catch (Exception) { /* fall back to the device name */ }
        return ("", "");
    }

    // ---- windows

    private static string Hwnd(long handle) => "w" + handle;
    private static IntPtr Handle(string id) => new(long.Parse(id.TrimStart('w')));

    private static RectD? NormalFrame(IntPtr hwnd)
    {
        var wp = new WindowPlacement { Length = Marshal.SizeOf<WindowPlacement>() };
        if (!GetWindowPlacement(hwnd, ref wp)) return null;
        var r = wp.NormalPosition;
        return new RectD(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top);
    }

    private static bool IsElevatedProcess(uint pid)
    {
        var process = OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, pid);
        if (process == IntPtr.Zero) return true;                                // cannot even be opened: it is more privileged than Perch
        try
        {
            if (!OpenProcessToken(process, 0x8 /* TOKEN_QUERY */, out var token)) return true;
            try { return GetTokenInformation(token, 20 /* TokenElevation */, out var elevated, sizeof(int), out _) && elevated != 0; }
            finally { CloseHandle(token); }
        }
        finally { CloseHandle(process); }
    }

    public IReadOnlyList<WindowRecord> Windows(bool all)
    {
        var previous = SetThreadDpiAwarenessContext(new IntPtr(-4));
        try
        {
            var monitors = Displays();
            var me = perchElevated();
            var elevatedByPid = new Dictionary<int, bool>();
            var list = new List<WindowRecord>();
            foreach (var w in WindowNative.OpenWindows())
            {
                var f = w.Facts;
                var frame = f.IsMinimised ? NormalFrame(new IntPtr(f.Handle)) ?? w.Frame : w.Frame;
                var ordinary = WorkspaceCapture.Matchable(f, frame);
                if (!all && !ordinary) continue;
                if (!elevatedByPid.TryGetValue(f.ProcessId, out var elevated)) elevatedByPid[f.ProcessId] = elevated = IsElevatedProcess((uint)f.ProcessId);
                var exe = f.ExePath == null ? null : Path.GetFileName(f.ExePath.Replace('\\', '/')).ToLowerInvariant();
                var name = (f.ExePath != null ? WindowNative.AppNameOf(f.ExePath) : null) ?? WorkspaceCapture.NameFromExe(f.ExePath);
                var rect = new WRect(frame.X, frame.Y, frame.Width, frame.Height);
                var fullscreen = !f.IsMinimised && monitors.Any(m => rect.W >= m.Frame.W && rect.H >= m.Frame.H && Math.Abs(rect.X - m.Frame.X) <= 1 && Math.Abs(rect.Y - m.Frame.Y) <= 1);
                list.Add(new WindowRecord
                {
                    Id = Hwnd(f.Handle), AppName = name, Exe = exe, Pid = f.ProcessId, Title = f.Title, Frame = rect, Minimised = f.IsMinimised, Fullscreen = fullscreen,
                    Ordinary = ordinary, Layer = ordinary ? 0 : f.IsTopmost ? 8 : 3, CanMove = !elevated || me, CanResize = !elevated || me, Elevated = elevated,
                });
            }
            return list;
        }
        finally { if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous); }
    }

    public string? FrontWindowId()
    {
        var list = Windows(false);
        var fore = Win32.GetForegroundWindow();
        if (fore != IntPtr.Zero && list.FirstOrDefault(w => w.Id == Hwnd(fore.ToInt64())) is { } front && !front.Minimised) return front.Id;
        // Perch or the shell is in front (a terminal that is not an ordinary window, a switch on Home): the topmost ordinary window instead.
        return list.FirstOrDefault(w => !w.Minimised)?.Id;
    }

    public IReadOnlyList<string> PinnedWindowIds() => PointerFeature.PinnedWindows.Select(p => Hwnd(p.Handle)).ToList();

    private WindowRecord Read(string id)
    {
        var w = Windows(true).FirstOrDefault(x => x.Id == id);
        return w ?? throw Failure.NotFound("window", id).Throw();
    }

    private IntPtr Existing(string id)
    {
        var hwnd = Handle(id);
        if (!WindowNative.IsWindow(hwnd)) throw new Failure(ErrorCode.NotFound, $"There is no window {id}.", new System.Text.Json.Nodes.JsonObject { ["kind"] = "window", ["ref"] = id }).Throw();
        return hwnd;
    }

    private static Failure Elevated() =>
        new(ErrorCode.PermissionDenied, "Perch cannot move that window.", new System.Text.Json.Nodes.JsonObject { ["permission"] = "unelevated-window" }, "It is an elevated window. Run Perch as administrator to move it.");

    private static LayoutRect ToLayout(WRect r) => new(r.X, r.Y, r.W, r.H);

    // ---- doing things to a window

    public WindowRecord ApplyLayout(string layout, string windowId)
    {
        var hwnd = Existing(windowId);
        if (!LayoutNames.TryLayout(layout, out var l)) throw Failure.Invalid($"Unknown layout \"{layout}\".", "unknown-layout", member: "layout").Throw();
        if (!perchElevated() && WindowNative.Facts(hwnd) is { } facts && IsElevatedProcess((uint)facts.ProcessId)) throw Elevated().Throw();
        var result = WindowLayoutRunner.Apply(l, hwnd);
        if (result == null)
        {
            if (l == WindowLayout.RestoreWindow) throw new Failure(ErrorCode.InvalidArgument, "No previous window size to restore.", new System.Text.Json.Nodes.JsonObject { ["reason"] = "nothing-to-restore" }).Throw();
            if (l is WindowLayout.NextDisplay or WindowLayout.PreviousDisplay) throw new Failure(ErrorCode.InvalidArgument, "Only one display.", new System.Text.Json.Nodes.JsonObject { ["reason"] = "one-display" }).Throw();
            throw new Failure(ErrorCode.Internal, "Windows would not let Perch place that window.").Throw();
        }
        return Read(windowId);
    }

    public WindowRecord Place(WRect frame, string windowId)
    {
        var hwnd = Existing(windowId);
        if (!perchElevated() && WindowNative.Facts(hwnd) is { } facts && IsElevatedProcess((uint)facts.ProcessId)) throw Elevated().Throw();
        if (WindowLayoutRunner.PlaceFrame(hwnd, ToLayout(frame)) == null) throw new Failure(ErrorCode.Internal, "Windows would not let Perch place that window.").Throw();
        return Read(windowId);
    }

    public WindowRecord Minimise(string windowId)
    {
        var hwnd = Existing(windowId);
        ShowWindow(hwnd, SW_MINIMIZE);
        return Read(windowId);
    }

    public WindowRecord Focus(string windowId)
    {
        var hwnd = Existing(windowId);
        if (WindowNative.IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
        if (!SetForegroundWindow(hwnd))
        {
            // Windows only lets the foreground thread hand focus on: borrow its input queue for a moment.
            var fore = Win32.GetForegroundWindow();
            var foreThread = fore == IntPtr.Zero ? 0 : Win32.GetWindowThreadProcessId(fore, out _);
            var mine = Win32.GetCurrentThreadId();
            var attached = foreThread != 0 && foreThread != mine && AttachThreadInput(mine, foreThread, true);
            try { BringWindowToTop(hwnd); SetForegroundWindow(hwnd); }
            finally { if (attached) AttachThreadInput(mine, foreThread, false); }
        }
        return Read(windowId);
    }

    private static T OnUi<T>(Func<T> work)
    {
        var dispatcher = Application.Current?.Dispatcher ?? throw new Failure(ErrorCode.NotRunning, "Perch is not ready yet.").Throw();
        if (dispatcher.CheckAccess()) return work();
        return dispatcher.Invoke(work, DispatcherPriority.Normal, CancellationToken.None, TimeSpan.FromSeconds(10));
    }

    public PinOutcome Pin(string windowId)
    {
        var hwnd = Existing(windowId);
        var facts = WindowNative.Facts(hwnd);
        var result = OnUi(() => PointerFeature.Current?.Pins.PinWindow(facts) ?? new PinResult(false, "Perch is not ready yet."));
        if (!result.Ok)
        {
            var elevated = !perchElevated() && IsElevatedProcess((uint)facts.ProcessId);
            if (elevated) throw new Failure(ErrorCode.PermissionDenied, result.Message, new System.Text.Json.Nodes.JsonObject { ["permission"] = "unelevated-window" }, "Run Perch as administrator to pin an elevated window.").Throw();
            throw Failure.Invalid(result.Message, "cannot-pin", member: "window").Throw();
        }
        return new PinOutcome(!result.Message.StartsWith("Already pinned", StringComparison.Ordinal));
    }

    public PinOutcome Unpin(string windowId)
    {
        var handle = long.Parse(windowId.TrimStart('w'));
        return OnUi(() =>
        {
            var pins = PointerFeature.Current?.Pins;
            if (pins == null || !pins.IsPinned(handle)) return new PinOutcome(false);
            pins.Unpin(handle);
            return new PinOutcome(true);
        });
    }
}
