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
        halo.Effect = settings.Glow > 0 ? new BlurEffect { Radius = Math.Max(settings.Glow * 0.55, 1), RenderingBias = RenderingBias.Performance } : null;
        halo.Visibility = settings.Glow > 0 ? Visibility.Visible : Visibility.Collapsed;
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

    private static Color Mix(Color c, double alpha) => Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), c.R, c.G, c.B);

    /// <summary>Draw the ring at the given scale and tilt (degrees), in the given colour.</summary>
    public void Draw(double scale, double tilt, Color colour, double pulse)
    {
        var s = settings;
        var cx = surface.Width / 2; var cy = surface.Height / 2;
        var radius = s.Diameter / 2 * Math.Max(scale, 0.05) * Math.Max(pulse, 0.05);
        var outline = RingMath.Tilt(RingMath.Outline(s.Shape, radius), tilt, RingMath.PerspectiveDistance(radius));
        var geometry = Polygon(outline, cx, cy);
        line.Data = geometry;
        line.Stroke = new SolidColorBrush(colour);
        line.StrokeThickness = s.Thickness;
        line.StrokeLineJoin = PenLineJoin.Round;
        line.StrokeDashArray = s.Style == RingStyle.Dashed ? new DoubleCollection { RingMath.DashLength, RingMath.DashGap } : null;
        line.StrokeDashCap = PenLineCap.Round;
        line.Fill = s.Fill > 0 ? new SolidColorBrush(Mix(colour, s.Fill)) : null;
        if (s.Glow > 0)
        {
            halo.Data = geometry;
            halo.Stroke = new SolidColorBrush(Mix(colour, 0.9));
            halo.StrokeThickness = s.Thickness + s.Glow * 0.5;
            halo.StrokeLineJoin = PenLineJoin.Round;
        }
    }

    private static Geometry Polygon(PointD[] pts, double cx, double cy)
    {
        var figure = new PathFigure { StartPoint = new Point(cx + pts[0].X, cy + pts[0].Y), IsClosed = true, IsFilled = true };
        figure.Segments.Add(new PolyLineSegment(pts.Skip(1).Select(p => new Point(cx + p.X, cy + p.Y)), true) { IsSmoothJoin = true });
        var g = new PathGeometry();
        g.Figures.Add(figure);
        g.Freeze();
        return g;
    }

    /// <summary>One ripple of a ring spreading out and fading. <paramref name="progress"/> runs from 0 to 1.</summary>
    public void DrawRipple(int index, double progress, Color colour, double startScale)
    {
        while (ripples.Count <= index)
        {
            var p = new Path { IsHitTestVisible = false, Fill = null };
            ripples.Add(p);
            surface.Children.Insert(0, p);
        }
        var r = ripples[index];
        if (progress >= 1) { r.Visibility = Visibility.Collapsed; return; }
        r.Visibility = Visibility.Visible;
        var radius = settings.Diameter / 2 * (startScale + (1.8 - startScale) * (1 - Math.Pow(1 - progress, 3)));
        r.Data = Polygon(RingMath.Outline(settings.Shape, radius), surface.Width / 2, surface.Height / 2);
        r.Stroke = new SolidColorBrush(Mix(colour, 0.7 * (1 - progress)));
        r.StrokeThickness = Math.Max(settings.Thickness * (1 - progress * 0.6), 0.5);
    }
}
