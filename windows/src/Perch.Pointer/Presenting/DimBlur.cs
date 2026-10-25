using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>
/// The frosted layer under Focus Dim's colour layer: one ordinary (not layered) transparent window per monitor, with Windows's own blur-behind switched on
/// for it through <c>SetWindowCompositionAttribute</c> (acrylic where Windows has it, the plain blur-behind otherwise), and its shape cut with a window
/// region so the bright windows are never frosted. It is click-through and never takes the focus. Nothing here was run on a PC: if Windows refuses the blur,
/// <see cref="Works"/> says so, the window is closed, and Focus Dim carries on with the dimming alone.
/// </summary>
internal sealed class DimBlur : IDisposable
{
    // ---- Windows

    [StructLayout(LayoutKind.Sequential)]
    private struct AccentPolicy { public int AccentState, AccentFlags; public uint GradientColor; public int AnimationId; }

    [StructLayout(LayoutKind.Sequential)]
    private struct CompositionAttributeData { public int Attribute; public IntPtr Data; public int SizeOfData; }

    [StructLayout(LayoutKind.Sequential)]
    private struct Margins { public int Left, Right, Top, Bottom; }

    [DllImport("user32.dll")] private static extern int SetWindowCompositionAttribute(IntPtr hwnd, ref CompositionAttributeData data);
    [DllImport("user32.dll")] private static extern int SetWindowRgn(IntPtr hwnd, IntPtr region, bool redraw);
    [DllImport("user32.dll")] private static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint colour, byte alpha, uint flags);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] private static extern IntPtr GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] private static extern IntPtr SetWindowLong(IntPtr hwnd, int index, IntPtr value);
    [DllImport("gdi32.dll")] private static extern IntPtr CreateRectRgn(int left, int top, int right, int bottom);
    [DllImport("gdi32.dll")] private static extern int CombineRgn(IntPtr destination, IntPtr source1, IntPtr source2, int mode);
    [DllImport("gdi32.dll")] private static extern bool DeleteObject(IntPtr handle);
    [DllImport("dwmapi.dll")] private static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref Margins margins);

    private const int WcaAccentPolicy = 19, AccentBlurBehind = 3, AccentAcrylicBlurBehind = 4, RgnDiff = 4;
    private const int GwlExStyle = -20;
    private const long WsExLayered = 0x80000;
    private const uint LwaAlpha = 2;
    private const int AcrylicBuild = 17134;           // Windows 10 version 1803

    private readonly Window window;
    private readonly MonitorInfo monitor;
    private readonly IntPtr hwnd;
    private byte alpha = 255;

    /// <summary>True once Windows has accepted the blur for this window.</summary>
    public bool Works { get; private set; }

    public DimBlur(MonitorInfo monitor)
    {
        this.monitor = monitor;
        window = new Window
        {
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, AllowsTransparency = false, Background = Brushes.Transparent,
            ShowInTaskbar = false, ShowActivated = false, Topmost = true, Focusable = false, IsHitTestVisible = false,
            WindowStartupLocation = WindowStartupLocation.Manual, Left = 0, Top = 0, Width = 1, Height = 1,
        };
        hwnd = new WindowInteropHelper(window).EnsureHandle();
        PointerNative.MakeOverlay(hwnd);
        // A window that is not layered shows black where WPF draws nothing, unless the glass is extended over all of it and the drawing surface is clear.
        if (HwndSource.FromHwnd(hwnd)?.CompositionTarget is { } target) target.BackgroundColor = Colors.Transparent;
        var all = new Margins { Left = -1, Right = -1, Top = -1, Bottom = -1 };
        try { DwmExtendFrameIntoClientArea(hwnd, ref all); } catch (Exception e) { Log.Warn("Focus Dim blur: could not extend the glass: " + e.Message); }
        Works = TurnOnBlur();
    }

    private bool TurnOnBlur()
    {
        try
        {
            // Acrylic first (a nearly clear tint, so the dimming colour above is the only colour), then the plain blur-behind.
            var tries = Environment.OSVersion.Version.Build >= AcrylicBuild ? new[] { AccentAcrylicBlurBehind, AccentBlurBehind } : new[] { AccentBlurBehind };
            foreach (var state in tries)
                if (SetAccent(state)) return true;
        }
        catch (Exception e) { Log.Warn("Focus Dim blur is not available: " + e.Message); }
        return false;
    }

    private bool SetAccent(int state)
    {
        var accent = new AccentPolicy { AccentState = state, AccentFlags = 0, GradientColor = 0x01000000, AnimationId = 0 };
        var size = Marshal.SizeOf<AccentPolicy>();
        var memory = Marshal.AllocHGlobal(size);
        try
        {
            Marshal.StructureToPtr(accent, memory, false);
            var data = new CompositionAttributeData { Attribute = WcaAccentPolicy, Data = memory, SizeOfData = size };
            return SetWindowCompositionAttribute(hwnd, ref data) != 0;
        }
        finally { Marshal.FreeHGlobal(memory); }
    }

    /// <summary>Put the window over its monitor, behind the dimming windows (which are created after it), and show it.</summary>
    public void Show()
    {
        window.Show();
        PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, monitor.X, monitor.Y, monitor.Width, monitor.Height, PointerNative.SWP_NOACTIVATE | PointerNative.SWP_SHOWWINDOW);
    }

    /// <summary>Cut the frosted layer so it leaves the bright rectangles (pixels on the virtual desktop) clear. Null shows nothing frosted at all.</summary>
    public void Cut(IEnumerable<(double X, double Y, double W, double H)>? holes)
    {
        var region = holes == null ? CreateRectRgn(0, 0, 0, 0) : CreateRectRgn(0, 0, monitor.Width, monitor.Height);
        if (region == IntPtr.Zero) return;
        foreach (var (l, t, r, b) in holes == null ? new List<(int, int, int, int)>() : FocusDimLook.HolesIn(holes, monitor.X, monitor.Y, monitor.Width, monitor.Height))
        {
            var hole = CreateRectRgn(l, t, r, b);
            if (hole == IntPtr.Zero) continue;
            CombineRgn(region, region, hole, RgnDiff);
            DeleteObject(hole);
        }
        // Windows owns the region once it is set; it is only freed here if setting it failed.
        if (SetWindowRgn(hwnd, region, true) == 0) DeleteObject(region);
    }

    /// <summary>How much of the frosted layer shows, 0 to 1. Uses the window's own alpha; if Windows ignores that for a blurred window the layer simply shows in full.</summary>
    public void SetShown(double fraction)
    {
        var a = (byte)Math.Round(Math.Clamp(fraction, 0, 1) * 255);
        if (a == alpha) return;
        alpha = a;
        try
        {
            var style = GetWindowLong(hwnd, GwlExStyle).ToInt64();
            if ((style & WsExLayered) == 0) SetWindowLong(hwnd, GwlExStyle, new IntPtr(style | WsExLayered));
            SetLayeredWindowAttributes(hwnd, 0, a, LwaAlpha);
        }
        catch (Exception e) { Log.Warn("Focus Dim blur: could not set how much shows: " + e.Message); }
    }

    public void Dispose()
    {
        try { window.Close(); }
        catch (Exception e) { Log.Warn("Could not close the Focus Dim blur window: " + e.Message); }
    }
}
