using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Perch.Input;
using Perch.Platform.Native;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>
/// The Mirror's floating window: borderless, topmost, never takes the keyboard, dragged by its picture. It has the cursor ring's shapes, a border and a
/// shadow, and fades while the pointer is over it. (The Mac's MirrorPanel.)
/// </summary>
internal sealed class MirrorWindow : Window
{
    /// <summary>Room around the picture for its shadow, in the window's units.</summary>
    private const double Margin = 26;

    private readonly Grid root = new() { Background = Brushes.Transparent };
    private readonly System.Windows.Controls.Image picture = new() { Stretch = Stretch.UniformToFill, IsHitTestVisible = false };
    private readonly Border pictureHost = new() { IsHitTestVisible = false, Background = Brushes.Black };
    private readonly System.Windows.Shapes.Path rim = new() { IsHitTestVisible = false, Fill = null };
    private readonly Grid frame = new();
    private MirrorSettings settings = new();
    private bool hovering;
    private WriteableBitmap? bitmap;
    public IntPtr Hwnd { get; }

    public MirrorWindow()
    {
        WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize; AllowsTransparency = true; Background = Brushes.Transparent;
        ShowInTaskbar = false; ShowActivated = false; Topmost = true; Focusable = false; WindowStartupLocation = WindowStartupLocation.Manual;
        Left = 0; Top = 0; Width = 10; Height = 10;
        pictureHost.Child = picture;
        frame.Children.Add(pictureHost);
        frame.Children.Add(rim);
        root.Children.Add(frame);
        Content = root;
        Hwnd = new WindowInteropHelper(this).EnsureHandle();
        var ex = PresentingNative.GetWindowLong(Hwnd, PresentingNative.GWL_EXSTYLE);
        PointerNative.SetWindowLong(Hwnd, PresentingNative.GWL_EXSTYLE, ex | PresentingNative.WS_EX_NOACTIVATE | PresentingNative.WS_EX_TOOLWINDOW);
        MouseLeftButtonDown += (_, e) => { try { DragMove(); } catch { /* the button went up before the move began */ } e.Handled = true; };
        MouseEnter += (_, _) => { hovering = true; FadeTo(); };
        MouseLeave += (_, _) => { hovering = false; FadeTo(); };
    }

    /// <summary>The window's place on screen in pixels, or null before it is shown.</summary>
    public RectD? ScreenBounds => PresentingNative.GetWindowRect(Hwnd, out var r) ? new RectD(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top) : null;

    /// <summary>Show the pictures from the camera: packed 4-byte BGRA, drawn as opaque (Bgr32 ignores the alpha byte, so a camera that leaves it at 0 cannot make the picture see-through or tint it).</summary>
    public void Show(CameraFrame f)
    {
        if (bitmap == null || bitmap.PixelWidth != f.Width || bitmap.PixelHeight != f.Height)
        {
            bitmap = new WriteableBitmap(f.Width, f.Height, 96, 96, PixelFormats.Bgr32, null);
            picture.Source = bitmap;
        }
        bitmap.WritePixels(new Int32Rect(0, 0, f.Width, f.Height), f.Pixels, f.Stride, 0);
    }

    public void ClearPicture() { bitmap = null; picture.Source = null; }

    /// <summary>Apply the look. <paramref name="place"/> also puts the window back at its resting place (the position, screen or size changed).</summary>
    public void Configure(MirrorSettings s, bool place, MonitorInfo monitor)
    {
        settings = s;
        var (w, h) = s.WindowSize();
        var shape = Geometry(s.Shape, w, h);
        pictureHost.Width = w; pictureHost.Height = h;
        pictureHost.Clip = shape;
        frame.Width = w; frame.Height = h; frame.Margin = new Thickness(Margin);
        picture.RenderTransformOrigin = new Point(0.5, 0.5);
        picture.RenderTransform = new ScaleTransform(s.Flipped ? -1 : 1, 1);
        rim.Data = Geometry(s.Shape, w, h);
        rim.Stroke = s.BorderWidth > 0 ? new SolidColorBrush(Color.FromRgb(B(s.BorderColor.R), B(s.BorderColor.G), B(s.BorderColor.B))) : null;
        rim.StrokeThickness = s.BorderWidth;
        rim.StrokeLineJoin = PenLineJoin.Round;
        frame.Effect = s.Shadow ? new DropShadowEffect { BlurRadius = 18, ShadowDepth = 4, Opacity = 0.45, Color = Colors.Black } : null;
        // The shadow is cast by the shape, so the shape (not its rectangle) is what is filled.
        pictureHost.CornerRadius = new CornerRadius(0);
        FadeTo();
        if (place) Place(s, monitor);
    }

    private static byte B(double v) => (byte)Math.Round(Math.Clamp(v, 0, 1) * 255);

    internal static System.Windows.Media.Geometry Geometry(RingShape shape, double w, double h)
    {
        if (shape == RingShape.Circle) return new EllipseGeometry(new Rect(0, 0, w, h));
        if (shape == RingShape.Square)
        {
            var radius = Math.Min(w, h) * 0.06;
            return new RectangleGeometry(new Rect(0, 0, w, h), radius, radius);
        }
        // Squircle and diamond: the ring's outline, stretched to the window's proportions.
        var pts = RingMath.Outline(shape, 0.5, 120);
        var figure = new PathFigure { StartPoint = new Point((pts[0].X + 0.5) * w, (pts[0].Y + 0.5) * h), IsClosed = true, IsFilled = true };
        figure.Segments.Add(new PolyLineSegment(pts.Skip(1).Select(p => new Point((p.X + 0.5) * w, (p.Y + 0.5) * h)), true) { IsSmoothJoin = true });
        var g = new PathGeometry();
        g.Figures.Add(figure);
        g.Freeze();
        return g;
    }

    private void FadeTo()
    {
        var target = hovering && settings.FadesOnHover ? settings.HoverOpacity : settings.Opacity;
        BeginAnimation(OpacityProperty, new DoubleAnimation(target, TimeSpan.FromSeconds(0.18)));
    }

    /// <summary>Put the window at its resting place on the monitor: the position chosen, inside a margin, and clear of the taskbar.</summary>
    private void Place(MirrorSettings s, MonitorInfo m)
    {
        var (w, h) = s.WindowSize();
        var scale = Math.Max(m.Scale, 0.5);
        var widthPx = (int)Math.Round((w + Margin * 2) * scale); var heightPx = (int)Math.Round((h + Margin * 2) * scale);
        const double edge = 12, taskbar = 52;
        double left, top;
        var horizontal = s.Position.Horizontal(); var vertical = s.Position.Vertical();
        left = horizontal < 0 ? m.X + edge * scale : horizontal > 0 ? m.X + m.Width - widthPx - edge * scale : m.X + (m.Width - widthPx) / 2.0;
        top = vertical > 0 ? m.Y + edge * scale : vertical < 0 ? m.Y + m.Height - heightPx - (edge + taskbar) * scale : m.Y + (m.Height - heightPx) / 2.0;
        Show();
        PointerNative.SetWindowPos(Hwnd, PointerNative.HWND_TOPMOST, (int)Math.Round(left), (int)Math.Round(top), widthPx, heightPx,
            PresentingNative.SWP_NOACTIVATE | PresentingNative.SWP_SHOWWINDOW);
        var dpi = VisualTreeHelper.GetDpi(this).DpiScaleX;
        if (dpi > 0 && Math.Abs(dpi - scale) > 0.01)
            PointerNative.SetWindowPos(Hwnd, PointerNative.HWND_TOPMOST, (int)Math.Round(left), (int)Math.Round(top), (int)Math.Round((w + Margin * 2) * dpi), (int)Math.Round((h + Margin * 2) * dpi),
                PresentingNative.SWP_NOACTIVATE | PresentingNative.SWP_SHOWWINDOW);
    }

    /// <summary>Make sure it is showing and above other topmost windows (Windows lets another topmost window slip over it otherwise).</summary>
    public void Raise() => PointerNative.SetWindowPos(Hwnd, PointerNative.HWND_TOPMOST, 0, 0, 0, 0,
        PresentingNative.SWP_NOMOVE | PresentingNative.SWP_NOSIZE | PresentingNative.SWP_NOACTIVATE);
}
