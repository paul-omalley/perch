using System.Diagnostics;
using System.Globalization;
using System.Runtime.CompilerServices;
using System.Text;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;

using Geometry = System.Windows.Media.Geometry;

namespace Perch.Pointer.ZoomTools;

/// <summary>The surface that draws the zoomed picture and the drawing on it (the window owns the state and gives this a painter).</summary>
internal sealed class ZoomCanvas : FrameworkElement
{
    public Action<DrawingContext>? Painter { get; set; }

    public ZoomCanvas()
    {
        ClipToBounds = true;
        SnapsToDevicePixels = false;
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.Linear);
    }

    protected override void OnRender(DrawingContext dc) => Painter?.Invoke(dc);
}

/// <summary>
/// Still zoom and Draw in one window: a snapshot of the display the pointer is on, shown over the whole display, zoomed around the pointer, panning with the
/// mouse, with the drawing, text, whiteboard and blackboard drawn over it. It is a still picture, so the apps underneath keep running but are hidden. All the
/// maths (zoom view, shapes, the drawing, the keys) is in Perch.Pointer.Core and tested; this class paints it and turns WPF events into those calls. Mouse and
/// keys come only from this window (local events), never a global hook.
/// </summary>
internal sealed partial class ZoomOverlayWindow : FullDisplayWindow
{
    public enum Mode { Zoom, Draw }

    private static readonly ConditionalWeakTable<DrawStroke, Geometry> geometries = new();

    private readonly ZoomCanvas canvas = new();
    private readonly System.Windows.Media.Imaging.BitmapSource picture;
    private readonly ZoomToolsSettings settings;
    private readonly PenState pen;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly DispatcherTimer frame;
    private DrawingModel model = new();
    private ZoomView view;
    private ZoomAnimation anim;
    private double targetLevel;
    private PointD pointer;
    private bool startedInZoom, dragging, tabHeld;
    private bool textTool;
    private PointD? textAt;
    private readonly StringBuilder typed = new();
    private string? toast;
    private double toastUntil;

    public Mode Current { get; private set; }

    /// <param name="startZoomed">True for the zoom (the picture opens at the start level); false for Draw straight from the hot key (1x).</param>
    public ZoomOverlayWindow(MonitorInfo display, System.Windows.Media.Imaging.BitmapSource picture, ZoomToolsSettings settings, bool startZoomed)
        : base(display, Brushes.Black)
    {
        this.picture = picture;
        this.settings = settings.Clamped();
        pen = new PenState(this.settings);
        pointer = PointerOn(display);
        startedInZoom = startZoomed;
        Current = startZoomed ? Mode.Zoom : Mode.Draw;
        System.Windows.Automation.AutomationProperties.SetName(this, startZoomed ? "Zoom" : "Draw");

        canvas.Painter = dc =>
        {
            var inv = Inv;
            dc.PushTransform(new ScaleTransform(inv, inv));
            Paint(dc, VisualTreeHelper.GetDpi(this).PixelsPerDip, export: false);
            dc.Pop();
        };
        Content = canvas;
        Cursor = startZoomed ? Cursors.Arrow : Cursors.Cross;

        var w = display.Width; var h = display.Height;
        if (startZoomed)
        {
            targetLevel = ZoomView.ClampLevel(this.settings.ZoomStartLevel);
            anim = ZoomAnimation.Begin(1, targetLevel, clock.Elapsed.TotalSeconds, this.settings.ZoomAnimates);
            view = ZoomView.ForPointer(w, h, anim.Value(clock.Elapsed.TotalSeconds), pointer);
        }
        else
        {
            targetLevel = 1;
            anim = ZoomAnimation.None(1);
            view = ZoomView.Whole(w, h);
        }

        frame = new DispatcherTimer(DispatcherPriority.Render, Dispatcher) { Interval = TimeSpan.FromMilliseconds(15) };
        frame.Tick += (_, _) => OnFrame();
        WireInput();
        Loaded += (_, _) => { if (!anim.Done(clock.Elapsed.TotalSeconds)) frame.Start(); canvas.InvalidateVisual(); };
        Closed += (_, _) => frame.Stop();
    }

    protected override void Relayout() => canvas.InvalidateVisual();

    /// <summary>Copy the screen into a picture (a plain GDI copy, no permission needed). Null when Windows would not.</summary>
    public static System.Windows.Media.Imaging.BitmapSource? Snapshot(MonitorInfo display)
    {
        try
        {
            using var grabber = new ScreenGrabber();
            if (!grabber.Grab(display.X, display.Y, display.Width, display.Height) || grabber.Bitmap == null) return null;
            var copy = grabber.Bitmap.Clone();
            copy.Freeze();
            return copy;
        }
        catch (Exception e) { Log.Warn("Could not copy the screen for Zoom: " + e.Message); return null; }
    }

    // ---- time, animation and the view

    private double Now => clock.Elapsed.TotalSeconds;

    private void OnFrame()
    {
        var now = Now;
        if (Current == Mode.Zoom) view = ZoomView.ForPointer(PixelWidth, PixelHeight, anim.Value(now), pointer);
        canvas.InvalidateVisual();
        if (anim.Done(now) && (toast == null || now >= toastUntil))
        {
            toast = null;
            frame.Stop();
        }
    }

    private void Wake() { if (!frame.IsEnabled) frame.Start(); }

    private void ZoomBy(int notches)
    {
        if (Current != Mode.Zoom || notches == 0) return;
        var from = view.Level;
        targetLevel = ZoomView.StepLevel(targetLevel, notches);
        anim = ZoomAnimation.Begin(from, targetLevel, Now, settings.ZoomAnimates);
        view = ZoomView.ForPointer(PixelWidth, PixelHeight, anim.Value(Now), pointer);
        canvas.InvalidateVisual();
        if (!anim.Done(Now)) Wake();
    }

    /// <summary>The picture stops following the pointer and drawing begins (a left click while zoomed, or the Draw hot key while zoomed).</summary>
    public void SwitchToDraw()
    {
        if (Current == Mode.Draw) return;
        anim = ZoomAnimation.None(targetLevel);
        view = ZoomView.ForPointer(PixelWidth, PixelHeight, targetLevel, pointer);
        Current = Mode.Draw;
        Cursor = Cursors.Cross;
        canvas.InvalidateVisual();
    }

    /// <summary>Esc or a right click while drawing: back to the zoom if it started there (the drawing is dropped), else out.</summary>
    private void LeaveDrawing()
    {
        FinishText(commit: false);
        model.Cancel();
        dragging = false;
        if (startedInZoom)
        {
            model = new DrawingModel();
            textTool = false;
            Current = Mode.Zoom;
            Cursor = Cursors.Arrow;
            targetLevel = view.Level;
            anim = ZoomAnimation.None(targetLevel);
            view = ZoomView.ForPointer(PixelWidth, PixelHeight, targetLevel, pointer);
            canvas.InvalidateVisual();
        }
        else CloseQuietly();
    }

    private void Say(string text, double seconds = 1.6)
    {
        toast = text; toastUntil = Now + seconds;
        canvas.InvalidateVisual();
        Wake();
    }

    // ---- painting

    private static Color ColourOf(RGBA c, double alpha = 1) =>
        Color.FromArgb((byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.R, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.G, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.B, 0, 1) * 255));

    internal static Brush BrushOf(RGBA c, double alpha = 1) { var b = new SolidColorBrush(ColourOf(c, alpha)); b.Freeze(); return b; }

    private static Geometry GeometryOf(DrawStroke stroke) => geometries.GetValue(stroke, s =>
    {
        var g = new StreamGeometry();
        using (var ctx = g.Open())
        {
            foreach (var line in s.Lines)
            {
                if (line.Count < 2) continue;
                ctx.BeginFigure(new Point(line[0].X, line[0].Y), false, false);
                ctx.PolyLineTo(line.Skip(1).Select(p => new Point(p.X, p.Y)).ToList(), true, true);
            }
        }
        g.Freeze();
        return g;
    });

    private static bool IsDot(DrawStroke s) => s.Kind == StrokeKind.Freehand && s.Lines.Count == 1 && s.Lines[0].All(p => p == s.Lines[0][0]);

    private static readonly Typeface TextFace = new("Segoe UI");

    private static FormattedText Format(string text, double size, Brush brush, double pixelsPerDip) =>
        new(text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, TextFace, Math.Max(size, 1), brush, pixelsPerDip);

    /// <summary>Everything on the screen, in physical pixels from the display's top left. The export for copy and save draws this same thing, without the toast.</summary>
    private void Paint(DrawingContext dc, double pixelsPerDip, bool export)
    {
        double w = PixelWidth, h = PixelHeight;
        dc.DrawRectangle(Brushes.Black, null, new Rect(0, 0, w, h));
        if (model.Board == BoardKind.Picture)
        {
            dc.PushClip(new RectangleGeometry(new Rect(0, 0, w, h)));
            dc.DrawImage(picture, new Rect(-view.OriginX * view.Level, -view.OriginY * view.Level, w * view.Level, h * view.Level));
            dc.Pop();
        }
        else dc.DrawRectangle(model.Board == BoardKind.White ? Brushes.White : Brushes.Black, null, new Rect(0, 0, w, h));

        dc.PushClip(new RectangleGeometry(new Rect(0, 0, w, h)));
        dc.PushTransform(new MatrixTransform(view.Level, 0, 0, view.Level, -view.OriginX * view.Level, -view.OriginY * view.Level));
        foreach (var item in model.Items)
        {
            if (item is DrawStroke s) PaintStroke(dc, s);
            else if (item is DrawText t) dc.DrawText(Format(t.Text, t.Size, BrushOf(t.Colour), pixelsPerDip), new Point(t.At.X, t.At.Y));
        }
        if (model.Preview() is { } live) PaintStroke(dc, live);
        if (textAt is { } at && !export)
        {
            var size = pen.TextSize / view.Level;
            var brush = BrushOf(pen.Colour);
            var ft = Format(typed.ToString(), size, brush, pixelsPerDip);
            if (typed.Length > 0) dc.DrawText(ft, new Point(at.X, at.Y));
            var caretX = at.X + (typed.Length > 0 ? ft.WidthIncludingTrailingWhitespace : 0);
            dc.DrawRectangle(brush, null, new Rect(caretX, at.Y, Math.Max(2 / view.Level, size / 14), Math.Max(size * 1.25, 4)));
        }
        dc.Pop();
        dc.Pop();

        if (!export && toast != null && Now < toastUntil)
        {
            var ft = Format(toast, 22 * Math.Max(1, h / 1080.0), Brushes.White, pixelsPerDip);
            var padX = ft.Height * 0.9; var padY = ft.Height * 0.45;
            var box = new Rect((w - ft.Width) / 2 - padX, h - ft.Height - padY * 2 - h * 0.06, ft.Width + padX * 2, ft.Height + padY * 2);
            dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromArgb(230, 28, 28, 30)), null, box, box.Height / 2, box.Height / 2);
            dc.DrawText(ft, new Point(box.X + padX, box.Y + padY));
        }
    }

    internal static void PaintStroke(DrawingContext dc, DrawStroke s)
    {
        var brush = BrushOf(s.Colour, s.Alpha);
        if (IsDot(s))
        {
            var p = s.Lines[0][0];
            dc.DrawEllipse(brush, null, new Point(p.X, p.Y), s.Width / 2, s.Width / 2);
            return;
        }
        var pen = new Pen(brush, Math.Max(s.Width, 0.01)) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
        pen.Freeze();
        dc.DrawGeometry(null, pen, GeometryOf(s));
    }
}
