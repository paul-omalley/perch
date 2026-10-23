using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Overlay;

/// <summary>
/// The set of overlay windows (one per monitor) that make up one running effect, with its fade in and out. Positions are in
/// virtual desktop pixels. A session is made when an effect starts and thrown away when it ends.
/// </summary>
internal abstract class OverlaySession
{
    protected readonly List<OverlayWindow> Windows = new();
    private readonly double targetOpacity;
    private readonly double fadeSeconds;
    private bool closed;
    private bool shown;

    protected OverlaySession(double targetOpacity, double fadeSeconds)
    {
        this.targetOpacity = Math.Clamp(targetOpacity, 0, 1);
        this.fadeSeconds = Math.Max(fadeSeconds, 0);
    }

    public bool IsClosed => closed;

    public void Show(PointD position)
    {
        // Present first, so each window knows its scale when the effect is laid out; they are fully transparent until the fade.
        foreach (var w in Windows) w.Present();
        shown = true;
        Move(position);
        foreach (var w in Windows) w.FadeTo(targetOpacity, fadeSeconds);
        Shown();
    }

    protected virtual void Shown() { }
    public abstract void Move(PointD position);
    protected virtual void Closing() { }

    /// <summary>Take the effect away, fading out or at once, and close its windows.</summary>
    public void Hide(bool fade)
    {
        if (closed) return;
        closed = true;
        try { Closing(); } catch (Exception e) { Log.Warn("Effect did not close cleanly: " + e.Message); }
        foreach (var w in Windows)
        {
            var window = w;
            if (!shown) window.CloseQuietly();      // never on screen: nothing to fade
            else window.FadeTo(0, fade ? fadeSeconds : 0.001, window.CloseQuietly);
        }
    }

    protected static OverlayWindow NewWindow(MonitorInfo m) => new(m);
}

/// <summary>
/// The spotlight: a dim layer over each monitor with a circular hole around the pointer. The dim colour is opaque and its alpha
/// is the opacity the windows fade up to, so the dim strength and the fade share one number, as on the Mac.
/// </summary>
internal sealed class VignetteSession : OverlaySession
{
    private sealed class Layer
    {
        public required OverlayWindow Window;
        public required RadialGradientBrush Brush;
    }

    private const double FeatherUnits = 6;        // the soft edge of the hole, in device independent units
    private readonly List<Layer> layers = new();
    private readonly double diameterPercent;

    /// <summary>When set, the hole's radius in device independent units (so the same size on every monitor, as on the Mac's spotlight), instead of a share of each monitor's height.</summary>
    public double? RadiusUnits { get; set; }

    public VignetteSession(EffectSettings settings, PointD pointer, IReadOnlyList<MonitorInfo> monitors)
        : base(settings.VignetteColor.A, settings.FadeDuration)
    {
        diameterPercent = settings.VignetteDiameterPercent;
        var chosen = monitors.ToList();
        if (settings.OnlyCurrentScreen)
        {
            var on = chosen.FirstOrDefault(m => pointer.X >= m.X && pointer.X < m.X + m.Width && pointer.Y >= m.Y && pointer.Y < m.Y + m.Height);
            chosen = new List<MonitorInfo> { on.Width > 0 ? on : (chosen.FirstOrDefault(m => m.Primary) is { Width: > 0 } p ? p : chosen[0]) };
        }
        var c = settings.VignetteColor;
        var colour = Color.FromRgb((byte)Math.Round(Math.Clamp(c.R, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.G, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.B, 0, 1) * 255));
        foreach (var m in chosen)
        {
            var window = NewWindow(m);
            var brush = new RadialGradientBrush { MappingMode = BrushMappingMode.Absolute, SpreadMethod = GradientSpreadMethod.Pad };
            brush.GradientStops.Add(new GradientStop(Colors.Transparent, 0));
            brush.GradientStops.Add(new GradientStop(Colors.Transparent, 0.9));
            brush.GradientStops.Add(new GradientStop(colour, 1));
            var rect = new Rectangle { Fill = brush, IsHitTestVisible = false };
            window.Relayout += () => { rect.Width = window.Surface.Width; rect.Height = window.Surface.Height; };
            window.Surface.Children.Add(rect);
            Windows.Add(window);
            layers.Add(new Layer { Window = window, Brush = brush });
        }
    }

    public override void Move(PointD position)
    {
        foreach (var l in layers)
        {
            var w = l.Window;
            if (!w.ContainsPx(position))
            {
                // The pointer is on another monitor: this one is dimmed all over.
                l.Brush.Center = l.Brush.GradientOrigin = new Point(-1e6, -1e6);
                l.Brush.RadiusX = l.Brush.RadiusY = 1;
                continue;
            }
            var r = RadiusUnits ?? Perch.Pointer.Core.Geometry.Radius(diameterPercent, w.Monitor.Height) * w.Inv;
            var p = w.ToSurface(position);
            var inner = Math.Clamp((r - FeatherUnits) / Math.Max(r, 1), 0, 0.99);
            l.Brush.GradientStops[1].Offset = inner;
            l.Brush.Center = l.Brush.GradientOrigin = p;
            l.Brush.RadiusX = l.Brush.RadiusY = Math.Max(r, 1);
        }
    }
}
