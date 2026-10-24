using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;
using Perch.Pointer.Presenting;
using Geometry = System.Windows.Media.Geometry;
using Path = System.Windows.Shapes.Path;

namespace Perch.Pointer.Pages;

// Live previews (the Mac's Previews.swift): the thing a page's settings change, drawn small, changing as they change. No camera, permission or overlay is
// needed, so each is only a drawing. They sit in a dock at the foot of the page (PreviewDock). The ring is drawn by the real ring renderer
// (RingArtwork + RingMath + RingMotion); the key caps by the real KeyCapsLayer; the Mirror's picture goes through the real PictureAdjust.

internal static class PreviewParts
{
    public static Color Colour(RGBA c) => Color.FromRgb(Byte(c.R), Byte(c.G), Byte(c.B));
    public static byte Byte(double v) => (byte)Math.Round(Math.Clamp(v, 0, 1) * 255);

    /// <summary>A sample screen: a window with a title bar and a few lines of text, on a quiet background. It stands for "whatever is on your display".</summary>
    public static Canvas SampleScreen(double width, double height)
    {
        var screen = new Canvas { Width = width, Height = height, ClipToBounds = true, IsHitTestVisible = false };
        screen.Background = new LinearGradientBrush(Color.FromRgb(0x2E, 0x5E, 0x8E), Color.FromRgb(0x1B, 0x2F, 0x4D), 90);
        void Box(double x, double y, double w, double h, Color fill, double radius = 3)
        {
            var r = new Rectangle { Width = w, Height = h, RadiusX = radius, RadiusY = radius, Fill = new SolidColorBrush(fill) };
            Canvas.SetLeft(r, x); Canvas.SetTop(r, y); screen.Children.Add(r);
        }
        var u = height / 100.0;
        Box(width * 0.08, u * 12, width * 0.84, u * 78, Color.FromRgb(0xF4, 0xF4, 0xF6), u * 3);
        Box(width * 0.08, u * 12, width * 0.84, u * 10, Color.FromRgb(0xDD, 0xDD, 0xE3), u * 3);
        for (var i = 0; i < 5; i++) Box(width * 0.13, u * (30 + i * 11), width * (0.55 - (i % 3) * 0.1), u * 4.5, Color.FromRgb(0xB9, 0xBB, 0xC4), u * 2);
        Box(width * 0.74, u * 30, width * 0.14, u * 45, Color.FromRgb(0xC9, 0xD6, 0xEC), u * 3);
        return screen;
    }

    /// <summary>A pointer arrow with its tip at (x, y).</summary>
    public static Path Pointer(double x, double y, double scale = 1)
    {
        var g = Geometry.Parse("M0,0 L0,16 L4,12 L7,19 L10,18 L7,11 L12,11 Z");
        var path = new Path { Data = g, Fill = Brushes.White, Stroke = Brushes.Black, StrokeThickness = 1, StrokeLineJoin = PenLineJoin.Round, IsHitTestVisible = false };
        path.RenderTransform = new TransformGroup { Children = { new ScaleTransform(scale, scale), new TranslateTransform(x, y) } };
        return path;
    }
}

// ---- The cursor ring

/// <summary>
/// The cursor ring over a sample screen, drawn by the same code as the real ring and moved by the same springs. Every few seconds it presses by itself (the left
/// button, then the right), so the click behaviour, the tilt and the ripple can be seen while the settings are changed, and nobody has to point at it.
/// </summary>
internal sealed class RingPreview : Grid
{
    private const double Cycle = 5.0;
    private readonly Canvas stage = PreviewParts.SampleScreen(360, 130);
    private readonly Canvas ringLayer = new() { Width = 360, Height = 130, IsHitTestVisible = false };
    private readonly Path halo = new() { IsHitTestVisible = false };
    private readonly Path line = new() { IsHitTestVisible = false };
    private readonly Path ripple = new() { IsHitTestVisible = false, Fill = null, Visibility = Visibility.Collapsed };
    private readonly RingMotion motion = new();
    private readonly DispatcherTimer timer = new(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(16) };
    private RingSettings settings = new();
    private DateTime started = DateTime.UtcNow, last = DateTime.UtcNow;
    private bool wasDown;
    private double rippleStart = -10;
    private bool leftNow, rightNow;

    public RingPreview()
    {
        Width = 360; Height = 130;
        ClipToBounds = true;
        stage.Children.Add(PreviewParts.Pointer(172, 60));
        Children.Add(stage);
        ringLayer.Children.Add(ripple); ringLayer.Children.Add(halo); ringLayer.Children.Add(line);
        Children.Add(ringLayer);
        System.Windows.Automation.AutomationProperties.SetName(this, "A sample screen with the cursor ring on it, pressing by itself");
        Loaded += (_, _) => { started = last = DateTime.UtcNow; timer.Start(); };
        Unloaded += (_, _) => timer.Stop();
        timer.Tick += (_, _) => Frame();
    }

    public void Configure(RingSettings s)
    {
        settings = s.Clamped();
        RingArtwork.ConfigureHalo(halo, settings);
        ringLayer.Opacity = settings.Opacity;
        Frame();
    }

    private Color BaseColour() => settings.UseAccent ? SystemParameters.WindowGlassColor : PreviewParts.Colour(settings.Color);

    private Color ColourFor()
    {
        if (leftNow && settings.LeftClickColorEnabled) return PreviewParts.Colour(settings.LeftClickColor);
        if (rightNow && settings.RightClickColorEnabled) return PreviewParts.Colour(settings.RightClickColor);
        return BaseColour();
    }

    private void Frame()
    {
        try
        {
            var now = DateTime.UtcNow;
            var dt = Math.Min((now - last).TotalSeconds, 0.05);
            last = now;
            var t = (now - started).TotalSeconds;
            var phase = t % Cycle;
            leftNow = phase >= 1.2 && phase < 1.8;
            rightNow = phase >= 3.0 && phase < 3.6;
            var down = leftNow || rightNow;
            if (wasDown && !down && settings.Ripple) rippleStart = t;
            wasDown = down;
            motion.Aim(settings, leftNow, rightNow);
            motion.Step(dt);
            var colour = ColourFor();
            const double cx = 172, cy = 60;
            // The ring is clipped to what fits; a big one still shows its shape.
            RingArtwork.Draw(line, halo, settings, cx, cy, motion.Scale.Value, motion.Tilt.Value, colour, 1);
            var progress = (t - rippleStart) / 0.6;
            RingArtwork.DrawRipple(ripple, settings, cx, cy, progress, colour, motion.Scale.Value);
        }
        catch (Exception e) { Perch.Platform.Log.Warn("Ring preview: " + e.Message); }
    }
}

// ---- Find my pointer

/// <summary>
/// A sample screen with the Find my pointer circle on it: the screen dims except a circle round the pointer. The circle's size is its radius as it would be
/// on a screen about 900 points tall, scaled to the sample, and the dimming is the chosen darkness.
/// </summary>
internal sealed class FindMyPointerPreview : Grid
{
    private const double ScreenHeight = 900;
    private readonly Canvas stage = PreviewParts.SampleScreen(320, 180);
    private readonly Path shade = new() { Fill = Brushes.Black, IsHitTestVisible = false };
    private readonly Path rim = new() { IsHitTestVisible = false, Stroke = new SolidColorBrush(Color.FromArgb(0x60, 0xFF, 0xFF, 0xFF)), StrokeThickness = 1 };

    public FindMyPointerPreview()
    {
        Width = 320; Height = 180; ClipToBounds = true;
        Children.Add(stage);
        stage.Children.Add(shade);
        stage.Children.Add(rim);
        stage.Children.Add(PreviewParts.Pointer(150, 92));
        System.Windows.Automation.AutomationProperties.SetName(this, "A sample screen dimmed except for a circle round the pointer");
    }

    public void Configure(PointerToolsSettings s)
    {
        var radius = Math.Clamp(s.SpotlightRadius, 60, 400) * 180.0 / ScreenHeight;
        var dim = Math.Clamp(s.SpotlightDim, 0.1, 0.95);
        const double x = 150, y = 92;
        var hole = new EllipseGeometry(new Point(x, y), radius, radius);
        var all = new RectangleGeometry(new Rect(0, 0, 320, 180));
        var g = new CombinedGeometry(GeometryCombineMode.Exclude, all, hole);
        g.Freeze();
        shade.Data = g;
        shade.Opacity = dim;
        rim.Data = hole;
    }
}

// ---- The Mirror

/// <summary>
/// The Mirror's window with a sample picture in it (a person and a lamp, so a flip can be seen) in the chosen shape, proportions, border, shadow, opacity, flip,
/// brightness, contrast and colour. No camera is used. The picture goes through the same <see cref="PictureAdjust"/> as the camera's frames do.
/// </summary>
internal sealed class MirrorPreview : Grid
{
    private const int PW = 320, PH = 240;
    private static byte[]? sample;
    private readonly System.Windows.Controls.Image picture = new() { Stretch = Stretch.UniformToFill, IsHitTestVisible = false };
    private readonly Grid host = new() { IsHitTestVisible = false };
    private readonly Path rim = new() { IsHitTestVisible = false, Fill = null };
    private readonly Grid frame = new();

    public MirrorPreview()
    {
        Width = 260; Height = 140;
        host.Children.Add(picture);
        frame.Children.Add(host); frame.Children.Add(rim);
        Children.Add(frame);
        frame.HorizontalAlignment = HorizontalAlignment.Center; frame.VerticalAlignment = VerticalAlignment.Center;
        System.Windows.Automation.AutomationProperties.SetName(this, "The Mirror's window with a sample picture");
    }

    public void Configure(MirrorSettings s)
    {
        var (w, h) = s.WindowSize();
        var k = Math.Min(1.0, Math.Min(150.0 / h, 250.0 / w));
        w *= k; h *= k;
        frame.Width = w; frame.Height = h;
        host.Width = w; host.Height = h;
        host.Clip = MirrorWindow.Geometry(s.Shape, w, h);
        rim.Data = MirrorWindow.Geometry(s.Shape, w, h);
        rim.Stroke = s.BorderWidth > 0 ? new SolidColorBrush(PreviewParts.Colour(s.BorderColor)) : null;
        rim.StrokeThickness = s.BorderWidth * k;
        rim.StrokeLineJoin = PenLineJoin.Round;
        frame.Effect = s.Shadow ? new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 12, ShadowDepth = 3, Opacity = 0.45, Color = Colors.Black } : null;
        frame.Opacity = Math.Clamp(s.Opacity, 0.2, 1);
        picture.RenderTransformOrigin = new Point(0.5, 0.5);
        picture.RenderTransform = new ScaleTransform(s.Flipped ? -1 : 1, 1);
        picture.Source = Picture(s);
    }

    private static BitmapSource Picture(MirrorSettings s)
    {
        sample ??= Render();
        var bytes = (byte[])sample.Clone();
        PictureAdjust.Apply(bytes, bytes.Length, s.Brightness, s.Contrast, s.Saturation);
        var bmp = BitmapSource.Create(PW, PH, 96, 96, PixelFormats.Bgra32, null, bytes, PW * 4);
        bmp.Freeze();
        return bmp;
    }

    /// <summary>The sample picture, once: a wall, a lamp on the left, and a person on the right.</summary>
    private static byte[] Render()
    {
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            dc.DrawRectangle(new LinearGradientBrush(Color.FromRgb(0xC9, 0xB8, 0x9C), Color.FromRgb(0x8E, 0x7B, 0x62), 90), null, new Rect(0, 0, PW, PH));
            dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(0x5A, 0x4A, 0x3A)), null, new Rect(0, 190, PW, 50));
            // The lamp: a stand and a shade, on the left, so a flip is easy to see.
            dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(0x3C, 0x3C, 0x44)), null, new Rect(50, 110, 6, 80));
            dc.DrawEllipse(new SolidColorBrush(Color.FromRgb(0x3C, 0x3C, 0x44)), null, new Point(53, 192), 16, 5);
            var shade = new StreamGeometry();
            using (var c = shade.Open()) { c.BeginFigure(new Point(30, 112), true, true); c.LineTo(new Point(76, 112), true, false); c.LineTo(new Point(66, 76), true, false); c.LineTo(new Point(40, 76), true, false); }
            shade.Freeze();
            dc.DrawGeometry(new SolidColorBrush(Color.FromRgb(0xF3, 0xD2, 0x4A)), null, shade);
            // The person: shoulders and a head, a little right of the middle.
            dc.DrawEllipse(new SolidColorBrush(Color.FromRgb(0x2F, 0x4F, 0x7A)), null, new Point(210, 250), 82, 78);
            dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(0xE0, 0xB5, 0x92)), null, new Rect(198, 130, 24, 28));
            dc.DrawEllipse(new SolidColorBrush(Color.FromRgb(0xE8, 0xBE, 0x9A)), null, new Point(210, 108), 34, 40);
            dc.DrawEllipse(new SolidColorBrush(Color.FromRgb(0x4A, 0x32, 0x22)), null, new Point(210, 92), 35, 26);
        }
        var target = new RenderTargetBitmap(PW, PH, 96, 96, PixelFormats.Pbgra32);
        target.Render(visual);
        var bytes = new byte[PW * PH * 4];
        target.CopyPixels(bytes, PW * 4, 0);
        for (var i = 3; i < bytes.Length; i += 4) bytes[i] = 255;
        return bytes;
    }
}

// ---- The Draw pen

/// <summary>A pen stroke at its real width and colour, and a highlighter stroke at its strength, on a sample background.</summary>
internal sealed class PenPreview : Grid
{
    private readonly Path pen = new() { IsHitTestVisible = false, StrokeLineJoin = PenLineJoin.Round, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round };
    private readonly Path marker = new() { IsHitTestVisible = false, StrokeLineJoin = PenLineJoin.Round, StrokeStartLineCap = PenLineCap.Flat, StrokeEndLineCap = PenLineCap.Flat };
    private readonly Canvas stage = new() { Width = 360, Height = 130, ClipToBounds = true, IsHitTestVisible = false, Background = new SolidColorBrush(Color.FromRgb(0xF7, 0xF7, 0xF4)) };

    public PenPreview()
    {
        Width = 360; Height = 130; ClipToBounds = true;
        // A few ruled lines of sample text under the strokes.
        for (var i = 0; i < 4; i++)
        {
            var bar = new Rectangle { Width = 150 + (i % 2) * 70, Height = 5, RadiusX = 2, RadiusY = 2, Fill = new SolidColorBrush(Color.FromRgb(0xC9, 0xCB, 0xD3)) };
            Canvas.SetLeft(bar, 24); Canvas.SetTop(bar, 22 + i * 26); stage.Children.Add(bar);
        }
        pen.Data = Geometry.Parse("M24,98 C70,30 110,120 160,64 S250,50 336,92");
        marker.Data = Geometry.Parse("M24,48 L330,48");
        stage.Children.Add(marker); stage.Children.Add(pen);
        Children.Add(stage);
        System.Windows.Automation.AutomationProperties.SetName(this, "A sample pen stroke and a highlighter stroke");
    }

    public void Configure(ZoomToolsSettings s)
    {
        var width = Math.Clamp(s.PenWidth, 1, 40);
        pen.Stroke = new SolidColorBrush(PreviewParts.Colour(s.PenColor));
        pen.StrokeThickness = width;
        var highlight = Color.FromRgb(0xFF, 0xE0, 0x1A);
        var strength = Math.Clamp(s.HighlighterOpacity, 0.1, 0.8);
        marker.Stroke = new SolidColorBrush(highlight) { Opacity = strength };
        marker.StrokeThickness = Math.Max(width * 3, 14);
    }
}
