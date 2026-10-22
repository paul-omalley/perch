using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Overlay;

/// <summary>
/// One transparent, click-through, non-activating, topmost window covering one monitor (the counterpart of the Mac's OverlayWindow).
/// Everything is drawn on <see cref="Surface"/> in device independent units; <see cref="Inv"/> converts screen pixels to them.
/// It is placed in physical pixels with SetWindowPos, so mixed scaling across monitors cannot move or resize it.
/// </summary>
internal sealed class OverlayWindow : Window
{
    private readonly MonitorInfo monitor;
    private bool placed;

    public MonitorInfo Monitor => monitor;
    public Canvas Surface { get; } = new() { IsHitTestVisible = false };
    public IntPtr Hwnd { get; }
    /// <summary>True if Windows agreed to leave this window out of screen captures (so a live lens never films itself).</summary>
    public bool ExcludedFromCapture { get; }
    /// <summary>Device independent units per screen pixel on this monitor.</summary>
    public double Inv { get; private set; } = 1;

    /// <param name="excludeFromCapture">Leave the window out of screen captures (a live lens must never film itself); a dimmed screen should show in a recording, so it passes false.</param>
    public OverlayWindow(MonitorInfo monitor, bool excludeFromCapture = true)
    {
        this.monitor = monitor;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        ShowActivated = false;
        Topmost = true;
        Focusable = false;
        IsHitTestVisible = false;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = 0; Top = 0; Width = 1; Height = 1;
        Opacity = 0;
        Content = Surface;
        Hwnd = new WindowInteropHelper(this).EnsureHandle();
        PointerNative.MakeOverlay(Hwnd);
        if (excludeFromCapture)
        {
            try { ExcludedFromCapture = Environment.OSVersion.Version.Build >= 19041 && PointerNative.SetWindowDisplayAffinity(Hwnd, PointerNative.WDA_EXCLUDEFROMCAPTURE); }
            catch (Exception e) { Log.Warn("Could not leave an overlay out of screen capture: " + e.Message); }
        }
    }

    /// <summary>Put the window exactly over its monitor and size the drawing surface to match.</summary>
    private void Place()
    {
        PointerNative.SetWindowPos(Hwnd, PointerNative.HWND_TOPMOST, monitor.X, monitor.Y, monitor.Width, monitor.Height, PointerNative.SWP_NOACTIVATE);
        var dpi = VisualTreeHelper.GetDpi(this);
        Inv = dpi.DpiScaleX > 0 ? 1.0 / dpi.DpiScaleX : 1.0 / Math.Max(monitor.Scale, 0.5);
        Surface.Width = monitor.Width * Inv;
        Surface.Height = monitor.Height * Inv;
        Relayout?.Invoke();
    }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        if (placed) Place();
    }

    /// <summary>Raised after the window is placed or its scale changed, so the drawing can be sized and laid out again.</summary>
    public event Action? Relayout;

    public void Present()
    {
        Show();
        Place();
        placed = true;
        PointerNative.SetWindowPos(Hwnd, PointerNative.HWND_TOPMOST, monitor.X, monitor.Y, monitor.Width, monitor.Height,
            PointerNative.SWP_NOACTIVATE | PointerNative.SWP_SHOWWINDOW);
    }

    /// <summary>Screen pixels (virtual desktop) to this window's surface units.</summary>
    public Point ToSurface(PointD virtualPx) => new((virtualPx.X - monitor.X) * Inv, (virtualPx.Y - monitor.Y) * Inv);

    public bool ContainsPx(PointD virtualPx) =>
        virtualPx.X >= monitor.X && virtualPx.X < monitor.X + monitor.Width && virtualPx.Y >= monitor.Y && virtualPx.Y < monitor.Y + monitor.Height;

    public void FadeTo(double target, double seconds, Action? done = null)
    {
        if (seconds <= 0.002) { BeginAnimation(OpacityProperty, null); Opacity = target; done?.Invoke(); return; }
        var a = new DoubleAnimation(target, TimeSpan.FromSeconds(seconds)) { EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseInOut } };
        if (done != null) a.Completed += (_, _) => done();
        BeginAnimation(OpacityProperty, a);
    }

    public void CloseQuietly()
    {
        try { BeginAnimation(OpacityProperty, null); Close(); }
        catch (Exception e) { Log.Warn("Could not close an overlay: " + e.Message); }
    }

    public static IReadOnlyList<MonitorInfo> Monitors()
    {
        var list = PointerNative.Monitors();
        if (list.Count > 0) return list;
        // Windows would not list the monitors: fall back to the primary one as WPF sees it.
        var s = VisualTreeHelper.GetDpi(Application.Current.MainWindow ?? new Window());
        var w = (int)Math.Round(SystemParameters.PrimaryScreenWidth * s.DpiScaleX);
        var h = (int)Math.Round(SystemParameters.PrimaryScreenHeight * s.DpiScaleY);
        return new[] { new MonitorInfo(0, 0, w, h, s.DpiScaleX, true) };
    }
}
