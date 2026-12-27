using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

using Geometry = System.Windows.Media.Geometry;

namespace Perch.Pointer.Overlay;

/// <summary>
/// The magnifier: a circular lens that shows the screen magnified about the pointer (the pixel under the pointer stays put),
/// with a two band rim (your colour inside, black outside). Per monitor, like the Mac's, so a lens that straddles two monitors
/// is drawn on both. Two ways to fill it, as on the Mac:
///  - snapshot (live off): the whole desktop is copied once, before the lens appears, and the lens moves over that frozen picture;
///  - live: <see cref="ShareableLens"/> draws the screen under the pointer as it changes, and the windows here draw only the rim.
///    If Windows cannot make one, the patch under the lens is copied instead, which needs the windows here to be left out of screen
///    capture (so the lens never films itself) and so keeps the lens out of screen shares; failing that too, it is a snapshot.
/// Only that copying fallback is hidden from screen shares.
/// The lens follows the pointer on every rendered frame, whatever the capture rate.
/// </summary>
internal sealed class MagnifierSession : OverlaySession
{
    private const double BandUnits = 3.75;       // each rim band, in device independent units, as on the Mac
    private const int MarginPixels = 64;

    private sealed class Lens
    {
        public required OverlayWindow Window;
        public required Canvas Clip;
        public required Image Picture;
        public required Shape BlackRing, ColourRing;
        public required Geometry Mask;
    }

    private readonly List<Lens> lenses = new();
    private readonly ScreenGrabber grabber = new();
    private readonly ShareableLens? shareable;
    private readonly double diameterPercent;
    private double magnification;
    private readonly LensShape shape;
    private readonly bool live;
    /// <summary>Draw the pointer into the magnified picture (live lenses only, as on the Mac).</summary>
    private readonly bool showsPointer;
    private readonly double frameSeconds;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly IReadOnlyList<MonitorInfo> monitors;
    private double lastGrab = double.NegativeInfinity;
    private bool subscribed;
    private Func<PointD>? followPointer;
    private PointD position, drawnAt;

    /// <summary>Set up the lens, copy the screen (before any window is shown, so the copy is clean), and report whether it can run.</summary>
    public MagnifierSession(EffectSettings settings, PointD start, IReadOnlyList<MonitorInfo> monitors, Func<PointD>? followPointer)
        : base(1, settings.FadeDuration)
    {
        this.monitors = monitors;
        this.followPointer = followPointer;
        diameterPercent = settings.MagnifierDiameterPercent;
        magnification = Math.Clamp(settings.Magnification, 1, Perch.Pointer.Core.RingSettings.MaxMagnification);
        shape = settings.MagnifierShape;
        position = start;
        var rim = settings.MagnifierColor;
        var rimBrush = new SolidColorBrush(Color.FromRgb((byte)Math.Round(Math.Clamp(rim.R, 0, 1) * 255), (byte)Math.Round(Math.Clamp(rim.G, 0, 1) * 255), (byte)Math.Round(Math.Clamp(rim.B, 0, 1) * 255)));
        if (settings.MagnifierLive) shareable = ShareableLens.TryCreate(shape, CornerShare, settings.LensShowsCursor);
        // A frozen picture is copied before any window shows, so only the copying live lens has to hide from captures.
        var hide = settings.MagnifierLive && shareable == null;
        foreach (var m in monitors)
        {
            var window = new OverlayWindow(m, excludeFromCapture: hide);
            var picture = new Image { Stretch = Stretch.Fill, IsHitTestVisible = false };
            RenderOptions.SetBitmapScalingMode(picture, settings.MagnifierCrisp ? BitmapScalingMode.NearestNeighbor : BitmapScalingMode.Linear);
            Geometry mask = shape == LensShape.Circle ? new EllipseGeometry() : shape.Outline() != null ? new PathGeometry() : new RectangleGeometry();
            var clip = new Canvas { IsHitTestVisible = false, Clip = mask };
            clip.Children.Add(picture);
            Shape black = NewRim(); Shape colour = NewRim();
            black.Stroke = Brushes.Black; black.StrokeThickness = BandUnits; black.Fill = null; black.IsHitTestVisible = false;
            colour.Stroke = rimBrush; colour.StrokeThickness = BandUnits; colour.Fill = null; colour.IsHitTestVisible = false;
            window.Surface.Children.Add(clip);
            window.Surface.Children.Add(colour);
            window.Surface.Children.Add(black);
            window.Relayout += Layout;
            Windows.Add(window);
            lenses.Add(new Lens { Window = window, Clip = clip, Picture = picture, BlackRing = black, ColourRing = colour, Mask = mask });
        }
        live = hide && Windows.All(w => w.ExcludedFromCapture);
        showsPointer = live && settings.LensShowsCursor;
        frameSeconds = 1.0 / Math.Clamp(settings.LiveFrameRate, 1, 120);
        if (hide && !live) Log.Info("Windows could not make a live magnifier; showing a snapshot instead");
        if (live) GrabAround(start);
        else if (shareable == null) GrabDesktop();
        Layout();
    }

    /// <summary>The level the lens is zooming to now.</summary>
    public double Zoom => magnification;

    /// <summary>False if there was no picture to show (the screen could not be copied).</summary>
    public bool HasPicture => shareable != null || grabber.Bitmap != null;

    protected override void Shown()
    {
        if (!subscribed) { CompositionTarget.Rendering += OnFrame; subscribed = true; }
        shareable?.Show(Windows.Select(w => w.Hwnd).ToList());
    }

    protected override void Closing()
    {
        if (subscribed) { CompositionTarget.Rendering -= OnFrame; subscribed = false; }
        grabber.Dispose();
        FadeOutShareable();
    }

    /// <summary>Keep the picture fading with the rim, and take it away when the rim's window closes.</summary>
    private void FadeOutShareable()
    {
        if (shareable is not { } lens) return;
        var rim = Windows[0];
        void Follow(object? s, EventArgs e) => lens.Fade(rim.Opacity);
        CompositionTarget.Rendering += Follow;
        rim.Closed += (_, _) => { CompositionTarget.Rendering -= Follow; lens.Dispose(); };
    }

    public override void Move(PointD p)
    {
        position = p;
        if (!subscribed) Layout();     // before it is on screen there is no frame callback to draw it
    }

    private double Radius()
    {
        var m = monitors.FirstOrDefault(m => position.X >= m.X && position.X < m.X + m.Width && position.Y >= m.Y && position.Y < m.Y + m.Height);
        var h = m.Height > 0 ? m.Height : (monitors.Count > 0 ? monitors[0].Height : 1080);
        return Perch.Pointer.Core.Geometry.Radius(diameterPercent, h);
    }

    private void GrabDesktop()
    {
        var x0 = monitors.Min(m => m.X); var y0 = monitors.Min(m => m.Y);
        var x1 = monitors.Max(m => m.X + m.Width); var y1 = monitors.Max(m => m.Y + m.Height);
        grabber.Grab(x0, y0, x1 - x0, y1 - y0);
    }

    /// <summary>Copy the patch of screen the lens shows around a point, with a margin so a moving pointer does not outrun it.</summary>
    private void GrabAround(PointD p)
    {
        var half = (int)Math.Ceiling(Radius() / magnification) + MarginPixels;
        grabber.Grab((int)Math.Round(p.X) - half, (int)Math.Round(p.Y) - half, half * 2, half * 2, showsPointer);
        lastGrab = clock.Elapsed.TotalSeconds;
    }

    private void OnFrame(object? sender, EventArgs e)
    {
        try
        {
            if (followPointer != null) position = followPointer();
            if (live)
            {
                var now = clock.Elapsed.TotalSeconds;
                if (now - lastGrab >= frameSeconds || !Covers()) GrabAround(position);
            }
            Layout();
            UpdateShareable();
        }
        catch (Exception ex) { Log.Warn("Magnifier frame failed: " + ex.Message); }
    }

    private void UpdateShareable()
    {
        if (shareable == null) return;
        // The rim windows do the fading; the lens follows them.
        var now = clock.Elapsed.TotalSeconds;
        var redraw = position.X != drawnAt.X || position.Y != drawnAt.Y || now - lastGrab >= frameSeconds;
        if (redraw) { lastGrab = now; drawnAt = position; }
        shareable.Update(position, (int)Math.Round(Radius() * 2) - 2, magnification, Windows[0].Opacity, Windows.Select(w => w.Hwnd).ToList(), redraw);
    }

    /// <summary>Whether the last copy still covers everything the lens would show at the pointer now.</summary>
    private bool Covers()
    {
        if (grabber.Bitmap == null) return false;
        var need = Radius() / magnification;
        return position.X - need >= grabber.SourceX && position.X + need <= grabber.SourceX + grabber.Width &&
               position.Y - need >= grabber.SourceY && position.Y + need <= grabber.SourceY + grabber.Height;
    }

    private void Layout()
    {
        var r = Radius();
        foreach (var l in lenses)
        {
            var w = l.Window;
            var inv = w.Inv;
            var p = w.ToSurface(position);
            var rUnits = r * inv;
            var local = new PointD(position.X - w.Monitor.X, position.Y - w.Monitor.Y);
            // Skip the work when the lens is wholly on other monitors.
            var nearestX = Math.Clamp(local.X, 0, w.Monitor.Width); var nearestY = Math.Clamp(local.Y, 0, w.Monitor.Height);
            var visible = Math.Sqrt((local.X - nearestX) * (local.X - nearestX) + (local.Y - nearestY) * (local.Y - nearestY)) < r && HasPicture;
            var vis = visible ? Visibility.Visible : Visibility.Collapsed;
            l.Clip.Visibility = shareable == null ? vis : Visibility.Collapsed; l.BlackRing.Visibility = vis; l.ColourRing.Visibility = vis;
            if (!visible) continue;

            if (l.Mask is EllipseGeometry ellipse) { ellipse.Center = p; ellipse.RadiusX = ellipse.RadiusY = rUnits; }
            else if (l.Mask is PathGeometry path) { path.Figures.Clear(); path.Figures.Add(OutlineFigure(p, rUnits)); }
            else if (l.Mask is RectangleGeometry rect) { rect.Rect = new Rect(p.X - rUnits, p.Y - rUnits, rUnits * 2, rUnits * 2); rect.RadiusX = rect.RadiusY = rUnits * CornerShare; }
            if (shareable != null) { PlaceRing(l.BlackRing, p, rUnits - BandUnits / 2); PlaceRing(l.ColourRing, p, rUnits - BandUnits * 1.5); continue; }
            // The picture, scaled about the pointer: a source point s lands at pointer + (s - pointer) * magnification.
            l.Picture.Source = grabber.Bitmap;
            var sx = grabber.SourceX - w.Monitor.X; var sy = grabber.SourceY - w.Monitor.Y;
            Canvas.SetLeft(l.Picture, (local.X + (sx - local.X) * magnification) * inv);
            Canvas.SetTop(l.Picture, (local.Y + (sy - local.Y) * magnification) * inv);
            l.Picture.Width = grabber.Width * magnification * inv;
            l.Picture.Height = grabber.Height * magnification * inv;

            PlaceRing(l.BlackRing, p, rUnits - BandUnits / 2);
            PlaceRing(l.ColourRing, p, rUnits - BandUnits * 1.5);
        }
    }

    /// <summary>How round the corners of a rounded-square lens are, as a share of its half width.</summary>
    private const double CornerShare = 0.28;

    /// <summary>A rim for the lens: an ellipse, a rectangle, or (for a squircle or diamond) a path that is redrawn as the lens moves.</summary>
    private Shape NewRim() => shape == LensShape.Circle ? new Ellipse() : shape.Outline() != null ? new System.Windows.Shapes.Path() : new Rectangle();

    /// <summary>The squircle or diamond as a closed figure around a centre, the same outline the cursor ring draws.</summary>
    private PathFigure OutlineFigure(Point centre, double radius)
    {
        var points = RingMath.Outline(shape.Outline()!.Value, Math.Max(radius, 1), 96);
        var figure = new PathFigure { StartPoint = new Point(centre.X + points[0].X, centre.Y + points[0].Y), IsClosed = true, IsFilled = true };
        figure.Segments.Add(new PolyLineSegment(points.Skip(1).Select(q => new Point(centre.X + q.X, centre.Y + q.Y)), true) { IsSmoothJoin = true });
        return figure;
    }

    private void PlaceRing(Shape e, Point centre, double radius)
    {
        radius = Math.Max(radius, 1);
        if (e is System.Windows.Shapes.Path path)
        {
            var g = new PathGeometry();
            g.Figures.Add(OutlineFigure(centre, radius));
            path.Data = g;
            return;
        }
        e.Width = e.Height = radius * 2;
        if (e is Rectangle r) r.RadiusX = r.RadiusY = radius * CornerShare;
        Canvas.SetLeft(e, centre.X - radius);
        Canvas.SetTop(e, centre.Y - radius);
    }

    /// <summary>The wheel changed the zoom: each notch is 12 percent, kept between 1.25x and the largest the ring allows.</summary>
    public void ZoomBy(double steps)
    {
        if (steps == 0) return;
        magnification = Math.Clamp(magnification * Math.Pow(1.12, steps), 1.25, Perch.Pointer.Core.RingSettings.MaxMagnification);
        if (!subscribed) Layout();
    }
}
