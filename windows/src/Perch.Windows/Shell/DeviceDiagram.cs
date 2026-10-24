using Perch.Platform.Ui;
using Trigger = Perch.Core.Config.Trigger;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Perch.Core.Config;
using Wpf.Ui.Controls;
using Image = System.Windows.Controls.Image;
using TextBlock = System.Windows.Controls.TextBlock;
using Border = System.Windows.Controls.Border;

namespace Perch.Windows.Shell;

/// <summary>
/// The device photo with a numbered pin on every control, like the Mac's mouse diagram. The photo is cropped to the part worth
/// showing; a pin that would crowd its neighbours is called out to the side on a thin line. Clicking a pin picks that control.
/// Pins are dark translucent discs with a light rim so they read on any photo in light and dark; the chosen one fills with the accent colour.
/// </summary>
internal sealed class DeviceDiagram : Panel
{
    private readonly DeviceLayout layout;
    private readonly IReadOnlyList<PinSpec> pins;
    private readonly Image image = new();
    private readonly Dictionary<PinSpec, (Border pin, Line? line, Ellipse? dot)> parts = new();
    private readonly double aspect;
    private readonly Action<Trigger> onPick;

    public DeviceDiagram(DeviceLayout layout, IReadOnlyList<PinSpec> pins, BitmapSource? photo, Action<Trigger> onPick)
    {
        this.layout = layout;
        this.pins = pins;
        this.onPick = onPick;
        ClipToBounds = false;

        if (photo != null)
        {
            var rect = new Int32Rect(
                (int)Math.Round(layout.CropX * photo.PixelWidth), (int)Math.Round(layout.CropY * photo.PixelHeight),
                (int)Math.Round(layout.CropW * photo.PixelWidth), (int)Math.Round(layout.CropH * photo.PixelHeight));
            rect.Width = Math.Min(rect.Width, photo.PixelWidth - rect.X);
            rect.Height = Math.Min(rect.Height, photo.PixelHeight - rect.Y);
            var cropped = new CroppedBitmap(photo, rect);
            cropped.Freeze();
            image.Source = cropped;
            image.Stretch = Stretch.Fill;
            image.Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 18, ShadowDepth = 6, Direction = 270, Opacity = 0.25 };
            aspect = (double)rect.Width / rect.Height;
        }
        else aspect = 0.8;
        image.IsHitTestVisible = false;
        Children.Add(image);

        // Lines and dots for called-out pins sit under the pins.
        foreach (var p in pins.Where(p => p.IsCalledOut))
        {
            var line = new Line { Stroke = new SolidColorBrush(Color.FromArgb(0xE6, 0xFF, 0xFF, 0xFF)), StrokeThickness = 1.2, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, IsHitTestVisible = false };
            line.Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 2, ShadowDepth = 0, Opacity = 0.7 };
            var dot = new Ellipse { Width = 6, Height = 6, Fill = Brushes.White, IsHitTestVisible = false };
            dot.Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 3, ShadowDepth = 0, Opacity = 0.7 };
            Children.Add(line); Children.Add(dot);
            parts[p] = (null!, line, dot);
        }

        foreach (var p in pins)
        {
            var size = p.IsWheel ? layout.WheelPin : layout.ButtonPin;
            var content = p.Label != null
                ? (UIElement)new TextBlock { Text = p.Label, FontSize = size * 0.43, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center }
                : new SymbolIcon(SymbolFor(p.Symbol)) { FontSize = size * 0.5, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            var pin = new Border
            {
                Width = size, Height = size, CornerRadius = new CornerRadius(size / 2), Child = content, Cursor = System.Windows.Input.Cursors.Hand,
                BorderThickness = new Thickness(1.2), Focusable = true, FocusVisualStyle = null, ToolTip = p.Name,
                RenderTransformOrigin = new Point(0.5, 0.5),
            };
            System.Windows.Automation.AutomationProperties.SetName(pin, p.Name);
            pin.Attach();                      // dims on the press, and shows the accent ring for the keyboard
            var trigger = p.Trigger;
            pin.MouseLeftButtonUp += (_, _) => this.onPick(trigger);
            pin.KeyDown += (_, e) => { if (e.Key is System.Windows.Input.Key.Enter or System.Windows.Input.Key.Space) { e.Handled = true; this.onPick(trigger); } };
            Children.Add(pin);
            parts[p] = (pin, parts.TryGetValue(p, out var old) ? old.line : null, parts.TryGetValue(p, out var old2) ? old2.dot : null);
        }
        SetState(_ => false, null);
    }

    private static SymbolRegular SymbolFor(string? s) => s switch
    {
        "up" => SymbolRegular.ChevronUp24,
        "down" => SymbolRegular.ChevronDown24,
        "left" => SymbolRegular.ChevronLeft24,
        "right" => SymbolRegular.ChevronRight24,
        _ => SymbolRegular.Circle24,
    };

    /// <summary>Show which controls have been changed from their default and which one is chosen.</summary>
    public void SetState(Func<Trigger, bool> customised, Trigger? selected)
    {
        foreach (var p in pins)
        {
            var pin = parts[p].pin;
            if (pin == null) continue;
            var sel = selected != null && selected == p.Trigger;
            var custom = customised(p.Trigger);
            if (sel)
            {
                pin.SetResourceReference(Border.BackgroundProperty, "AccentFillColorDefaultBrush");
                pin.BorderBrush = Brushes.White;
            }
            else if (custom)
            {
                pin.SetResourceReference(Border.BackgroundProperty, "AccentFillColorSecondaryBrush");
                pin.BorderBrush = new SolidColorBrush(Color.FromArgb(0xE6, 0xFF, 0xFF, 0xFF));
            }
            else
            {
                pin.Background = new SolidColorBrush(Color.FromArgb(0xC8, 0x1C, 0x1C, 0x1E));
                pin.BorderBrush = new SolidColorBrush(Color.FromArgb(0xB0, 0xFF, 0xFF, 0xFF));
            }
            pin.RenderTransform = sel ? new ScaleTransform(1.15, 1.15) : Transform.Identity;
            pin.Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = sel ? 10 : 6, ShadowDepth = 1, Opacity = sel ? 0.55 : 0.4 };
            Panel.SetZIndex(pin, sel ? 10 : 1);
        }
    }

    private Size FrameFor(Size available)
    {
        var w = double.IsInfinity(available.Width) ? 460 : available.Width;
        var h = double.IsInfinity(available.Height) ? 520 : available.Height;
        // Fit the photo's aspect inside the space, but never huge: the photos are small.
        var width = Math.Min(w, h * aspect);
        return new Size(width, width / aspect);
    }

    protected override Size MeasureOverride(Size availableSize)
    {
        var frame = FrameFor(availableSize);
        foreach (UIElement c in Children) c.Measure(c == image ? frame : new Size(double.PositiveInfinity, double.PositiveInfinity));
        return frame;
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var frame = FrameFor(finalSize);
        var left = (finalSize.Width - frame.Width) / 2;
        image.Arrange(new Rect(left, 0, frame.Width, frame.Height));

        Point Place(double fx, double fy) => new(
            left + (fx - layout.CropX) / layout.CropW * frame.Width,
            (fy - layout.CropY) / layout.CropH * frame.Height);

        foreach (var p in pins)
        {
            var (pin, line, dot) = parts[p];
            var at = Place(p.DrawX, p.DrawY);
            if (line != null && dot != null)
            {
                var target = Place(p.X, p.Y);
                line.X1 = at.X; line.Y1 = at.Y; line.X2 = target.X; line.Y2 = target.Y;
                line.Arrange(new Rect(0, 0, finalSize.Width, finalSize.Height));
                dot.Arrange(new Rect(target.X - 3, target.Y - 3, 6, 6));
            }
            pin?.Arrange(new Rect(at.X - pin.Width / 2, at.Y - pin.Height / 2, pin.Width, pin.Height));
        }
        return finalSize;
    }
}
