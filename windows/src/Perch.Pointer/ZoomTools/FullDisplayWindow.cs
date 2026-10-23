using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.ZoomTools;

/// <summary>
/// A borderless, topmost, opaque window that covers one whole display, for the still zoom, drawing and the break timer. It is placed in physical pixels with
/// SetWindowPos (so mixed scaling cannot move or resize it), takes the keyboard focus so the in-mode keys arrive as ordinary WPF key events (no global hook of
/// any kind), and leaves by itself when it loses the focus, unless it is showing a dialog of its own. Use it on the UI thread.
/// </summary>
internal abstract class FullDisplayWindow : Window
{
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);

    private bool placed, closing, everActive;

    public MonitorInfo Display { get; }
    public IntPtr Hwnd { get; }

    /// <summary>True while a dialog opened by this window is up, so losing the focus to it does not close the window.</summary>
    protected bool Suspended { get; set; }

    protected FullDisplayWindow(MonitorInfo display, Brush background)
    {
        Display = display;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        Topmost = true;
        Focusable = true;
        Background = background;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = 0; Top = 0; Width = 1; Height = 1;
        UseLayoutRounding = true;
        Hwnd = new WindowInteropHelper(this).EnsureHandle();
        Deactivated += (_, _) => { if (everActive && !Suspended && !closing) CloseQuietly(); };
        Activated += (_, _) => everActive = true;
    }

    /// <summary>The display's width and height in physical pixels.</summary>
    public int PixelWidth => Display.Width;
    public int PixelHeight => Display.Height;

    /// <summary>Device independent units per physical pixel on the display the window is on now.</summary>
    public double Inv
    {
        get { var d = VisualTreeHelper.GetDpi(this).DpiScaleX; return d > 0 ? 1.0 / d : 1.0 / Math.Max(Display.Scale, 0.5); }
    }

    private void Place()
    {
        PointerNative.SetWindowPos(Hwnd, PointerNative.HWND_TOPMOST, Display.X, Display.Y, Display.Width, Display.Height, 0);
        Relayout();
    }

    /// <summary>Called after the window is placed or the display's scale changed.</summary>
    protected virtual void Relayout() { }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        if (placed && !closing) Place();
    }

    /// <summary>Show it over its display and take the keyboard focus.</summary>
    public void Present()
    {
        Show();
        Place();
        placed = true;
        PointerNative.SetWindowPos(Hwnd, PointerNative.HWND_TOPMOST, Display.X, Display.Y, Display.Width, Display.Height, PointerNative.SWP_SHOWWINDOW);
        Activate();
        try { SetForegroundWindow(Hwnd); } catch { }
        Focus();
    }

    public void CloseQuietly()
    {
        if (closing) return;
        closing = true;
        try { Close(); }
        catch (Exception e) { Log.Warn("Could not close a Zoom and Draw window: " + e.Message); }
    }

    /// <summary>The display the pointer is on (the first one when Windows will not say).</summary>
    public static MonitorInfo? DisplayUnderPointer()
    {
        var monitors = Overlay.OverlayWindow.Monitors();
        if (monitors.Count == 0) return null;
        var (cx, cy) = PointerNative.Cursor();
        foreach (var m in monitors) if (cx >= m.X && cx < m.X + m.Width && cy >= m.Y && cy < m.Y + m.Height) return m;
        return monitors[0];
    }

    /// <summary>The pointer's place on the display, in physical pixels from its top left corner.</summary>
    public static PointD PointerOn(MonitorInfo m)
    {
        var (cx, cy) = PointerNative.Cursor();
        return new PointD(Math.Clamp(cx - m.X, 0, m.Width - 1), Math.Clamp(cy - m.Y, 0, m.Height - 1));
    }
}
