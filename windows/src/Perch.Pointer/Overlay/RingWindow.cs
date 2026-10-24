using System.Windows;
using System.Windows.Controls;
using System.Windows.Media.Effects;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

using Geometry = System.Windows.Media.Geometry;
using Path = System.Windows.Shapes.Path;

namespace Perch.Pointer.Overlay;

/// <summary>
/// The cursor ring: one small transparent, click-through window that follows the pointer, with the ring drawn in it. It is small on
/// purpose (a full screen layered window is expensive to keep redrawing): it is moved with SetWindowPos in physical pixels, and the
/// ring is redrawn only while it animates. The outline is worked out by <see cref="RingMath"/> and drawn as a polygon, so the 3D tilt
/// of a click is a real perspective turn rather than a squash.
/// </summary>
internal sealed class RingWindow : Window
{
    private readonly Canvas surface = new() { IsHitTestVisible = false };
    private readonly Path halo = new() { IsHitTestVisible = false };
    private readonly Path line = new() { IsHitTestVisible = false };
    private readonly List<Path> ripples = new();
    private readonly IntPtr hwnd;
    private RingSettings settings = new();
    private double inv = 1;
    private int pxWidth, pxHeight;

    public RingWindow()
    {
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
        Content = surface;
        surface.Children.Add(halo);
        surface.Children.Add(line);
        hwnd = new WindowInteropHelper(this).EnsureHandle();
        PointerNative.MakeOverlay(hwnd);
        // The live lens must never film the ring it was opened from. Excluding a window from capture needs Windows 10 version 2004 (build 19041)
        // or newer. On an older build the ring cannot be hidden from the capture, so the live lens may show it for the moment the ring takes to fade out (a note is logged).
        try
        {
            if (Environment.OSVersion.Version.Build >= 19041) PointerNative.SetWindowDisplayAffinity(hwnd, PointerNative.WDA_EXCLUDEFROMCAPTURE);
            else Log.Warn($"Windows build {Environment.OSVersion.Version.Build} cannot leave the cursor ring out of screen capture (needs 19041, Windows 10 version 2004): the live magnifier may show the ring inside the lens. The lens still works.");
        }
        catch (Exception e) { Log.Warn("Could not leave the ring out of screen capture: " + e.Message); }
    }

    /// <summary>The room the ring needs around its centre, in device independent units: the biggest it gets, plus its glow and ripple.</summary>
    private static double HalfBox(RingSettings s) => s.Diameter / 2 * 1.9 + s.Glow * 1.3 + s.Thickness + 10;

    public void Apply(RingSettings s)
    {
        settings = s.Clamped();
        RingArtwork.ConfigureHalo(halo, settings);
    }

    private bool dpiChanged;

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        dpiChanged = true;
    }

    /// <summary>True once after the window moved to a screen with another scale: the ring must be placed and drawn again even if the pointer has stopped.</summary>
    public bool TakeDpiChange() { var d = dpiChanged; dpiChanged = false; return d; }

    /// <summary>Put the window back above other topmost windows without moving or resizing it.</summary>
    public void Raise() => PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, 0, 0, 0, 0, PointerNative.SWP_NOACTIVATE | PointerNative.SWP_NOMOVE | PointerNative.SWP_NOSIZE);

    /// <summary>Show the window (transparent until its opacity is raised).</summary>
    public void Present() { Show(); PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, 0, 0, 1, 1, PointerNative.SWP_NOACTIVATE | PointerNative.SWP_SHOWWINDOW); }

    public void Dismiss()
    {
        try { Hide(); Close(); }
        catch (Exception e) { Log.Warn("Could not close the ring: " + e.Message); }
    }

    /// <summary>Put the window's centre on a pixel of the virtual desktop, sized for the monitor it is on (<paramref name="scale"/> is that monitor's scale).</summary>
    public void PlaceAt(int centreX, int centreY, double scale)
    {
        var half = HalfBox(settings);
        var wpx = (int)Math.Ceiling(half * 2 * scale);
        var hpx = wpx;
        var dpi = VisualTreeHelper.GetDpi(this);
        inv = dpi.DpiScaleX > 0 ? 1.0 / dpi.DpiScaleX : 1.0 / Math.Max(scale, 0.5);
        if (wpx != pxWidth || hpx != pxHeight) { pxWidth = wpx; pxHeight = hpx; }
        surface.Width = pxWidth * inv;
        surface.Height = pxHeight * inv;
        PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, centreX - pxWidth / 2, centreY - pxHeight / 2, pxWidth, pxHeight, PointerNative.SWP_NOACTIVATE);
    }

    /// <summary>Draw the ring at the given scale and tilt (degrees), in the given colour.</summary>
    public void Draw(double scale, double tilt, Color colour, double pulse) =>
        RingArtwork.Draw(line, halo, settings, surface.Width / 2, surface.Height / 2, scale, tilt, colour, pulse);

    /// <summary>One ripple of a ring spreading out and fading. <paramref name="progress"/> runs from 0 to 1.</summary>
    public void DrawRipple(int index, double progress, Color colour, double startScale)
    {
        while (ripples.Count <= index)
        {
            var p = new Path { IsHitTestVisible = false, Fill = null };
            ripples.Add(p);
            surface.Children.Insert(0, p);
        }
        RingArtwork.DrawRipple(ripples[index], settings, surface.Width / 2, surface.Height / 2, progress, colour, startScale);
    }
}
