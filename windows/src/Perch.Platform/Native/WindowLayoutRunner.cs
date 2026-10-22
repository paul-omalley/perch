using System.Runtime.InteropServices;
using Perch.Core.Actions;

namespace Perch.Platform.Native;

/// <summary>
/// Puts the foreground window where a layout says (thirds, quarters, nudges, resizing, the previous display, restore). The places are worked out by
/// <see cref="WindowLayouts"/> (the same as the Mac's); this does the Windows part: the usable area of the display the window is mostly on, its
/// invisible resize borders, maximised windows, per-monitor DPI, and remembering where a window was before a run of layout actions.
/// </summary>
public static class WindowLayoutRunner
{
    private sealed class Saved { public IntPtr Window; public LayoutRect Original; public LayoutRect Last; }
    private static readonly List<Saved> saved = new();
    private static readonly object gate = new();

    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int command);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hwnd, System.Text.StringBuilder name, int max);
    [DllImport("user32.dll")] private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc callback, IntPtr data);
    [DllImport("dwmapi.dll")] private static extern int DwmGetWindowAttribute(IntPtr hwnd, int attribute, out RECT value, int size);
    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr hdc, ref RECT rect, IntPtr data);

    private const int SW_RESTORE = 9, DWMWA_EXTENDED_FRAME_BOUNDS = 9;
    private const uint SWP_NOSIZE = 0x0001, SWP_NOZORDER = 0x0004, SWP_NOACTIVATE = 0x0010;

    /// <summary>Do the layout action with this catalogue id. False when the id is not one of the layouts.</summary>
    public static bool Run(string actionId)
    {
        if (!WindowLayouts.ByActionId.TryGetValue(actionId, out var layout)) return false;
        var previous = SetThreadDpiAwarenessContext(new IntPtr(-4));       // per-monitor v2: coordinates are real pixels on every display
        try { lock (gate) Apply(layout); }
        catch (Exception e) { Log.Warn($"Window layout {actionId} failed: {e.Message}"); }
        finally { if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous); }
        return true;
    }

    private static LayoutRect ToRect(RECT r) => new(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top);

    private static bool IsShell(IntPtr hwnd)
    {
        var name = new System.Text.StringBuilder(64);
        GetClassName(hwnd, name, name.Capacity);
        return name.ToString() is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd";
    }

    /// <summary>The window's outer frame and the frame you can see (without the invisible resize borders).</summary>
    private static bool Frames(IntPtr hwnd, out LayoutRect outer, out LayoutRect visible)
    {
        outer = visible = default;
        if (!Win32.GetWindowRect(hwnd, out var r)) return false;
        outer = ToRect(r);
        visible = DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, out var v, Marshal.SizeOf<RECT>()) == 0 ? ToRect(v) : outer;
        return true;
    }

    /// <summary>The usable area (without the taskbar) of every display, left to right then top to bottom, and the index of the one this window is mostly on.</summary>
    private static List<(IntPtr Handle, LayoutRect Work)> Displays()
    {
        var list = new List<(IntPtr, LayoutRect)>();
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr m, IntPtr dc, ref RECT rc, IntPtr data) =>
        {
            var info = new MONITORINFO { Size = Marshal.SizeOf<MONITORINFO>() };
            if (Win32.GetMonitorInfo(m, ref info)) list.Add((m, ToRect(info.Work)));
            return true;
        }, IntPtr.Zero);
        return list.OrderBy(d => d.Item2.MinX).ThenBy(d => d.Item2.MinY).ToList();
    }

    private static void Apply(WindowLayout layout)
    {
        var hwnd = Win32.GetForegroundWindow();
        if (hwnd == IntPtr.Zero || IsShell(hwnd) || IsIconic(hwnd)) return;
        saved.RemoveAll(s => !IsWindow(s.Window));

        // A maximised window is put back to its normal size first (that size is what the layout works from and what Restore goes back to).
        if (Win32.IsZoomed(hwnd))
        {
            ShowWindow(hwnd, SW_RESTORE);
            for (var i = 0; i < 20 && Win32.IsZoomed(hwnd); i++) Thread.Sleep(10);
            if (layout == WindowLayout.RestoreWindow && !saved.Any(s => s.Window == hwnd)) return;       // restoring a maximised window is just this
        }
        if (!Frames(hwnd, out var outer, out var visible)) return;

        var displays = Displays();
        var monitor = Win32.MonitorFromWindow(hwnd, 2);                    // MONITOR_DEFAULTTONEAREST: the display most of the window is on
        var index = displays.FindIndex(d => d.Handle == monitor);
        if (index < 0) return;
        var area = displays[index].Work;

        var entry = saved.FirstOrDefault(s => s.Window == hwnd);
        LayoutRect target;
        if (layout == WindowLayout.RestoreWindow)
        {
            if (entry == null) { Log.Info("Window layout: no earlier size to restore"); return; }
            target = entry.Original;
        }
        else if (layout is WindowLayout.NextDisplay or WindowLayout.PreviousDisplay)
        {
            if (displays.Count < 2) return;
            var next = displays[WindowLayouts.NextDisplayIndex(index, displays.Count, layout == WindowLayout.NextDisplay)].Work;
            target = WindowLayouts.MoveToArea(visible, area, next);
            var w = Math.Min(target.Width, next.Width); var h = Math.Min(target.Height, next.Height);
            target = new LayoutRect(Math.Max(next.MinX, Math.Min(target.MinX, next.MaxX - w)), Math.Max(next.MinY, Math.Min(target.MinY, next.MaxY - h)), w, h);
        }
        else
        {
            if (WindowLayouts.Target(layout, area, visible) is not { } calculated) return;
            target = calculated;
        }

        // Keep the first frame across a run of layout actions (so Restore goes back to it). Moving the window by hand starts a new run.
        if (layout != WindowLayout.RestoreWindow)
        {
            if (entry != null && WindowLayouts.ApproximatelyEqual(visible, entry.Last)) entry.Last = target;
            else
            {
                if (entry != null) saved.Remove(entry);
                entry = new Saved { Window = hwnd, Original = visible, Last = target };
                saved.Add(entry);
                if (saved.Count > 50) saved.RemoveAt(0);
            }
        }

        var moveOnly = layout is WindowLayout.MoveLeft or WindowLayout.MoveRight or WindowLayout.MoveUp or WindowLayout.MoveDown;
        Place(hwnd, target, outer, visible, moveOnly);
        if (layout is WindowLayout.NextDisplay or WindowLayout.PreviousDisplay)
        {
            // A window that changes display is resized by Windows for the new display's scale: say it again so it ends where it should.
            if (Frames(hwnd, out var outer2, out var visible2)) Place(hwnd, target, outer2, visible2, false);
        }

        if (entry != null)
        {
            if (layout == WindowLayout.RestoreWindow) saved.Remove(entry);
            else if (Frames(hwnd, out _, out var after)) entry.Last = after;
        }
    }

    private static void Place(IntPtr hwnd, LayoutRect target, LayoutRect outer, LayoutRect visible, bool moveOnly)
    {
        var o = WindowLayouts.OuterFor(target, outer, visible);
        var flags = SWP_NOZORDER | SWP_NOACTIVATE | (moveOnly ? SWP_NOSIZE : 0u);
        Win32.SetWindowPos(hwnd, IntPtr.Zero, (int)Math.Round(o.X), (int)Math.Round(o.Y), (int)Math.Round(o.Width), (int)Math.Round(o.Height), flags);
    }
}
