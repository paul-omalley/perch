using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using Perch.Pointer.Core;
using Geometry = System.Windows.Media.Geometry;

namespace Perch.Pointer.Overlay;

/// <summary>
/// Draws the key caps into any canvas (an overlay window's surface, or the preview on the settings page): a row of keys in the chosen style,
/// placed where the settings say, that arrive and leave with the chosen transition. It follows a <see cref="KeystrokeDisplay"/> (what the model
/// says is showing) and animates only what changed: a key that was already up stays still, a new one arrives, and the same key pressed again bounces.
/// </summary>
internal sealed class KeyCapsLayer
{
    private readonly Canvas host;
    private readonly Canvas container = new() { IsHitTestVisible = false, Opacity = 0 };
    private readonly List<(KeyCap Cap, FrameworkElement Visual)> caps = new();
    private KeystrokeSettings settings = new();
    private Color accent = Colors.CornflowerBlue;
    private Func<Rect> area = () => Rect.Empty;
    private int lastGeneration = -1;
    private bool visible;

    public KeyCapsLayer(Canvas host)
    {
        this.host = host;
        host.Children.Add(container);
    }

    public void Configure(KeystrokeSettings s, Color accentColour, Func<Rect> placeIn)
    {
        settings = s;
        accent = accentColour;
        area = placeIn;
    }

    // ---- showing

    /// <summary>Show what the model says, or fade everything away for null.</summary>
    public void Show(KeystrokeDisplay? display)
    {
        if (display == null) { Hide(); return; }
        var newPress = display.Generation != lastGeneration;
        lastGeneration = display.Generation;
        var old = caps.ToList();
        var sameKeys = old.Select(c => c.Cap.Id).SequenceEqual(display.Caps.Select(c => c.Id));
        if (sameKeys && !newPress && visible) return;

        var unit = settings.Size.KeyWidth();
        var spacing = settings.Spacing;
        var pad = settings.Style == KeyCapStyle.Retro ? unit * 0.14 : settings.Style == KeyCapStyle.Glass ? unit * 0.10 : 0;
        var depth = settings.Style == KeyCapStyle.Retro ? unit * 0.07 : 0;
        var widths = display.Caps.Select(c => unit * c.Width).ToList();
        var rowWidth = widths.Sum() + spacing * Math.Max(display.Caps.Count - 1, 0);
        var size = new Size(rowWidth + pad * 2, unit + depth + pad * 2);

        container.BeginAnimation(UIElement.OpacityProperty, null);
        container.Children.Clear();
        caps.Clear();
        var tray = Tray(size, unit);
        if (tray != null) container.Children.Add(tray);
        var x = pad;
        for (var i = 0; i < display.Caps.Count; i++)
        {
            var visual = MakeCap(display.Caps[i], widths[i], unit, depth);
            Canvas.SetLeft(visual, x);
            Canvas.SetTop(visual, pad);
            container.Children.Add(visual);
            caps.Add((display.Caps[i], visual));
            x += widths[i] + spacing;
        }
        container.Width = size.Width; container.Height = size.Height;
        var where = Place(size);
        Canvas.SetLeft(container, where.X); Canvas.SetTop(container, where.Y);
        container.Opacity = settings.Opacity;

        var arrivals = caps.Where(entry => !old.Any(o => o.Cap.Id == entry.Cap.Id) || !visible).ToList();
        foreach (var entry in arrivals) Arrive(entry.Visual);
        if (arrivals.Count == 0 && newPress) foreach (var entry in caps) Bounce(entry.Visual);
        if (!visible)
        {
            visible = true;
            var fade = new DoubleAnimation(0, settings.Opacity, TimeSpan.FromSeconds(settings.Transition == KeyTransition.None ? 0.001 : 0.12));
            container.BeginAnimation(UIElement.OpacityProperty, fade);
        }
    }

    public void Hide()
    {
        if (!visible) return;
        visible = false;
        lastGeneration = -1;
        var from = container.Opacity;
        var fade = new DoubleAnimation(from, 0, TimeSpan.FromSeconds(0.25));
        fade.Completed += (_, _) => { if (!visible) { container.BeginAnimation(UIElement.OpacityProperty, null); container.Opacity = 0; } };
        container.BeginAnimation(UIElement.OpacityProperty, fade);
    }

    /// <summary>Drop everything at once (Keystrokes was turned off).</summary>
    public void Clear()
    {
        visible = false; lastGeneration = -1;
        container.BeginAnimation(UIElement.OpacityProperty, null);
        container.Opacity = 0;
        container.Children.Clear();
        caps.Clear();
    }

    public void Detach() { Clear(); host.Children.Remove(container); }

    // ---- placing

    private Point Place(Size size)
    {
        var a = area();
        if (a.IsEmpty) a = new Rect(0, 0, host.ActualWidth > 0 ? host.ActualWidth : host.Width, host.ActualHeight > 0 ? host.ActualHeight : host.Height);
        var p = settings.Position;
        var x = p.Horizontal() switch { -1 => a.Left, 1 => a.Right - size.Width, _ => a.Left + (a.Width - size.Width) / 2 };
        var y = p.Vertical() switch { 1 => a.Top, -1 => a.Bottom - size.Height, _ => a.Top + (a.Height - size.Height) / 2 };
        return new Point(Math.Round(x), Math.Round(y));
    }

    // ---- drawing a key

    private Color ColourFor(KeyCap cap)
    {
        static Color Of(RGBA c) => Color.FromRgb((byte)Math.Round(Math.Clamp(c.R, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.G, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.B, 0, 1) * 255));
        return cap.Kind switch
        {
            KeyCapKind.Modifier => settings.ModifierUsesAccent ? accent : Of(settings.ModifierColor),
            KeyCapKind.Escape => settings.EscapeUsesAccent ? accent : Of(settings.EscapeColor),
            _ => Of(settings.KeyColor),
        };
    }

    private static Color Mix(Color a, Color b, double t) => Color.FromRgb(
        (byte)Math.Round(a.R + (b.R - a.R) * t), (byte)Math.Round(a.G + (b.G - a.G) * t), (byte)Math.Round(a.B + (b.B - a.B) * t));

    private static double Luminance(Color c) => 0.299 * c.R / 255 + 0.587 * c.G / 255 + 0.114 * c.B / 255;

    private FrameworkElement? Tray(Size size, double unit)
    {
        switch (settings.Style)
        {
            case KeyCapStyle.Retro:
            {
                var b = settings.BorderColor;
                return new Border
                {
                    Width = size.Width, Height = size.Height, CornerRadius = new CornerRadius(unit * 0.30), IsHitTestVisible = false,
                    Background = new SolidColorBrush(Color.FromArgb(224, (byte)Math.Round(b.R * 255), (byte)Math.Round(b.G * 255), (byte)Math.Round(b.B * 255))),
                    BorderBrush = new SolidColorBrush(Color.FromArgb(140, 255, 255, 255)), BorderThickness = new Thickness(1),
                    Effect = new DropShadowEffect { BlurRadius = unit * 0.28, ShadowDepth = unit * 0.05, Direction = 270, Opacity = 0.35, Color = Colors.Black },
                };
            }
            case KeyCapStyle.Glass:
                return new Border
                {
                    Width = size.Width, Height = size.Height, CornerRadius = new CornerRadius(unit * 0.28), IsHitTestVisible = false,
                    Background = new SolidColorBrush(Color.FromArgb(115, 20, 20, 20)),
                    BorderBrush = new SolidColorBrush(Color.FromArgb(46, 255, 255, 255)), BorderThickness = new Thickness(1),
                };
            default:
                return null;
        }
    }

    private static readonly FontFamily Font = new("Segoe UI Variable Display, Segoe UI, Segoe UI Symbol");

    private static TextBlock Text(string s, double size, Brush ink, TextAlignment align, double width)
    {
        var t = new TextBlock
        {
            Text = s, FontSize = size, FontWeight = FontWeights.Bold, FontFamily = Font, Foreground = ink, TextAlignment = align,
            Width = width, IsHitTestVisible = false, TextTrimming = TextTrimming.None,
        };
        TextOptions.SetTextFormattingMode(t, TextFormattingMode.Ideal);
        return t;
    }

    private FrameworkElement MakeCap(KeyCap cap, double width, double unit, double depth)
    {
        var baseColour = ColourFor(cap);
        var radius = unit * 0.22;
        var root = new Canvas { Width = width, Height = unit + depth, IsHitTestVisible = false, RenderTransformOrigin = new Point(0.5, 0.5) };
        root.RenderTransform = new TransformGroup { Children = { new ScaleTransform(1, 1), new TranslateTransform(0, 0) } };

        // The face sits on top of the depth edge: raised in retro, flat otherwise.
        var face = new Border { Width = width, Height = unit, CornerRadius = new CornerRadius(radius), BorderThickness = new Thickness(1), IsHitTestVisible = false };
        var ink = new SolidColorBrush(Colors.White);
        switch (settings.Style)
        {
            case KeyCapStyle.Retro:
            {
                var edge = new Border { Width = width, Height = unit, CornerRadius = new CornerRadius(radius), Background = new SolidColorBrush(Mix(baseColour, Colors.Black, 0.42)), IsHitTestVisible = false };
                Canvas.SetLeft(edge, 0); Canvas.SetTop(edge, depth);
                root.Children.Add(edge);
                face.Background = new LinearGradientBrush(Mix(baseColour, Colors.White, 0.22), baseColour, 90);
                face.BorderBrush = new SolidColorBrush(Mix(baseColour, Colors.White, 0.45));
                break;
            }
            case KeyCapStyle.Flat:
                face.Background = new SolidColorBrush(baseColour);
                face.BorderBrush = new SolidColorBrush(Mix(baseColour, Colors.Black, 0.2));
                break;
            default:
                face.Background = new SolidColorBrush(Color.FromArgb(184, 31, 31, 31));
                face.BorderBrush = new SolidColorBrush(Color.FromArgb(71, 255, 255, 255));
                ink = new SolidColorBrush(Color.FromArgb(245, 255, 255, 255));
                break;
        }
        if (settings.Style != KeyCapStyle.Glass && Luminance(baseColour) > 0.72) ink = new SolidColorBrush(Color.FromRgb(31, 31, 31));
        Canvas.SetLeft(face, 0); Canvas.SetTop(face, 0);
        root.Children.Add(face);

        // The lettering.
        void Place(TextBlock t, double top) { Canvas.SetLeft(t, (width - t.Width) / 2); Canvas.SetTop(t, top); root.Children.Add(t); }
        if (cap.Title.Length == 0)
        {
            var s = unit * 0.5;
            Place(Text(cap.Symbol ?? "", s, ink, TextAlignment.Center, width), (unit - s * 1.35) / 2);
        }
        else if (cap.Title.Length == 1 && cap.Symbol == null)
        {
            var s = unit * 0.5;
            Place(Text(cap.Title, s, ink, TextAlignment.Center, width), (unit - s * 1.35) / 2);
        }
        else
        {
            var inset = unit * 0.2;
            if (cap.Symbol != null)
            {
                var s = unit * 0.27;
                var align = cap.Kind == KeyCapKind.Regular && width < unit * 1.2 ? TextAlignment.Center : TextAlignment.Right;
                Place(Text(cap.Symbol, s, ink, align, width - inset * 2), unit * 0.08);
            }
            var fs = Math.Min(unit * 0.25, width / Math.Max(cap.Title.Length, 4) * 1.5);
            Place(Text(cap.Title, fs, ink, TextAlignment.Center, width), unit - fs * 1.35 - unit * 0.1);
        }
        return root;
    }

    // ---- animations

    private static ScaleTransform ScaleOf(FrameworkElement e) => (ScaleTransform)((TransformGroup)e.RenderTransform).Children[0];
    private static TranslateTransform MoveOf(FrameworkElement e) => (TranslateTransform)((TransformGroup)e.RenderTransform).Children[1];

    private void Arrive(FrameworkElement visual)
    {
        var scale = ScaleOf(visual);
        switch (settings.Transition)
        {
            case KeyTransition.None:
                break;
            case KeyTransition.Fade:
                visual.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromSeconds(0.18)));
                break;
            case KeyTransition.Pop:
            {
                var a = new DoubleAnimation(1.22, 1, TimeSpan.FromSeconds(0.14)) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
                scale.BeginAnimation(ScaleTransform.ScaleXProperty, a); scale.BeginAnimation(ScaleTransform.ScaleYProperty, a);
                visual.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromSeconds(0.08)));
                break;
            }
            case KeyTransition.Slide:
            {
                var dir = settings.Position.Vertical() == 1 ? -1 : 1;          // from the edge they sit against
                var a = new DoubleAnimation(dir * visual.Height * 0.9, 0, TimeSpan.FromSeconds(0.22)) { EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
                MoveOf(visual).BeginAnimation(TranslateTransform.YProperty, a);
                visual.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromSeconds(0.16)));
                break;
            }
            default:     // blob: a squishy pop that overshoots, then settles
            {
                var a = new DoubleAnimation(0.55, 1, TimeSpan.FromSeconds(0.42)) { EasingFunction = new ElasticEase { Oscillations = 1, Springiness = 4, EasingMode = EasingMode.EaseOut } };
                scale.BeginAnimation(ScaleTransform.ScaleXProperty, a); scale.BeginAnimation(ScaleTransform.ScaleYProperty, a);
                visual.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromSeconds(0.08)));
                break;
            }
        }
    }

    /// <summary>The same key pressed again: it dips and comes back, like a key does.</summary>
    private static void Bounce(FrameworkElement visual)
    {
        var scale = ScaleOf(visual);
        var a = new DoubleAnimationUsingKeyFrames { Duration = TimeSpan.FromSeconds(0.2) };
        a.KeyFrames.Add(new LinearDoubleKeyFrame(0.9, KeyTime.FromPercent(0.3)));
        a.KeyFrames.Add(new LinearDoubleKeyFrame(1.03, KeyTime.FromPercent(0.7)));
        a.KeyFrames.Add(new LinearDoubleKeyFrame(1, KeyTime.FromPercent(1)));
        scale.BeginAnimation(ScaleTransform.ScaleXProperty, a); scale.BeginAnimation(ScaleTransform.ScaleYProperty, a);
    }
}
