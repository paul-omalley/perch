using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Perch.Core.Colours;
using TextBox = Wpf.Ui.Controls.TextBox;

namespace Perch.Platform.Ui;

/// <summary>
/// A colour control: a swatch button that opens a small popup (a square for saturation and brightness, a strip for hue, and a hex box),
/// with a hex box beside the swatch as well. Everything is "#RRGGBB". <c>changed</c> is raised with the new hex each time the colour
/// really changes, while it is dragged or typed. Clicking into a hex box and out again without changing it raises nothing, so it can
/// never put an old colour back over one that arrived from somewhere else (a sync). The colour maths is in <see cref="HsvColour"/>.
/// </summary>
public sealed class ColourPicker : StackPanel
{
    private const double SquareWidth = 220, SquareHeight = 150, StripHeight = 16;

    private readonly Action<string> changed;
    private readonly Border swatch;
    private readonly TextBox inlineBox = new() { Width = 110 };
    private readonly TextBox popupBox = new() { Width = 110, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly Popup popup;
    private readonly Grid square = new() { Width = SquareWidth, Height = SquareHeight, Background = Brushes.Transparent, Cursor = Cursors.Cross };
    private readonly Rectangle hueFill = new();
    private readonly Ellipse squareThumb;
    private readonly Grid strip = new() { Width = SquareWidth, Height = StripHeight, Background = Brushes.Transparent, Cursor = Cursors.Hand };
    private readonly Border stripThumb;
    private HsvColour hsv;
    private string current;
    private bool squareDrag, stripDrag;

    public ColourPicker(string hex, Action<string> changed)
    {
        this.changed = changed;
        hsv = HsvColour.FromHex(hex) ?? new HsvColour(0, 0, 0);
        current = hsv.ToHex();
        Orientation = Orientation.Horizontal;
        VerticalAlignment = VerticalAlignment.Center;

        swatch = new Border { Width = 24, Height = 24, CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(1) };
        swatch.SetResourceReference(Border.BorderBrushProperty, "ControlStrokeColorDefaultBrush");
        var button = new System.Windows.Controls.Button { Content = swatch, Padding = new Thickness(4), Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Center, Focusable = true };
        System.Windows.Automation.AutomationProperties.SetName(button, "Choose a colour");

        squareThumb = new Ellipse { Width = 14, Height = 14, Stroke = Brushes.White, StrokeThickness = 2, IsHitTestVisible = false, Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 3, ShadowDepth = 0, Opacity = 0.8 } };
        stripThumb = new Border { Width = 6, Height = StripHeight + 4, BorderBrush = Brushes.White, BorderThickness = new Thickness(2), CornerRadius = new CornerRadius(3), IsHitTestVisible = false, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Left,
            Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 3, ShadowDepth = 0, Opacity = 0.8 } };
        BuildSquare();
        BuildStrip();

        var panel = new StackPanel { Margin = new Thickness(12) };
        panel.Children.Add(square);
        strip.Margin = new Thickness(0, 12, 0, 0);
        panel.Children.Add(strip);
        var hexLabel = new TextBlock { Text = "Hex", Margin = new Thickness(0, 12, 0, 4), FontSize = 12 };
        hexLabel.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorSecondaryBrush");
        panel.Children.Add(hexLabel);
        panel.Children.Add(popupBox);
        var frame = new Border { Child = panel, CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1), Margin = new Thickness(8), Background = new SolidColorBrush(PopupBackground()) };
        frame.SetResourceReference(Border.BorderBrushProperty, "ControlStrokeColorDefaultBrush");
        frame.Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 12, ShadowDepth = 2, Opacity = 0.35 };
        popup = new Popup { Child = frame, PlacementTarget = button, Placement = PlacementMode.Bottom, StaysOpen = false, AllowsTransparency = true, PopupAnimation = PopupAnimation.Fade };
        button.Click += (_, _) => { popup.IsOpen = !popup.IsOpen; if (popup.IsOpen) RefreshViews(); };

        inlineBox.LostFocus += (_, _) => CommitHex(inlineBox);
        inlineBox.KeyDown += (_, e) => { if (e.Key == Key.Enter) CommitHex(inlineBox); };
        popupBox.LostFocus += (_, _) => CommitHex(popupBox);
        popupBox.KeyDown += (_, e) => { if (e.Key == Key.Enter) CommitHex(popupBox); };

        Children.Add(button);
        Children.Add(inlineBox);
        RefreshViews();
    }

    /// <summary>The colour now, "#RRGGBB".</summary>
    public string Hex => current;

    private static Color PopupBackground()
    {
        var light = false;
        try { light = Wpf.Ui.Appearance.ApplicationThemeManager.GetAppTheme() == Wpf.Ui.Appearance.ApplicationTheme.Light; } catch { }
        return light ? Color.FromRgb(0xF9, 0xF9, 0xF9) : Color.FromRgb(0x2B, 0x2B, 0x2B);
    }

    // ---- the saturation and brightness square

    private void BuildSquare()
    {
        var white = new Rectangle { Fill = new LinearGradientBrush(Colors.White, Color.FromArgb(0, 255, 255, 255), new Point(0, 0), new Point(1, 0)) };
        var black = new Rectangle { Fill = new LinearGradientBrush(Color.FromArgb(0, 0, 0, 0), Colors.Black, new Point(0, 0), new Point(0, 1)) };
        var clip = new Border { CornerRadius = new CornerRadius(4), ClipToBounds = true, Child = new Grid { Children = { hueFill, white, black } } };
        var thumbLayer = new Canvas { IsHitTestVisible = false };
        thumbLayer.Children.Add(squareThumb);
        square.Children.Add(clip);
        square.Children.Add(thumbLayer);
        square.MouseLeftButtonDown += (_, e) => { squareDrag = true; square.CaptureMouse(); MoveSquare(e); };
        square.MouseMove += (_, e) => { if (squareDrag) MoveSquare(e); };
        square.MouseLeftButtonUp += (_, _) => { squareDrag = false; square.ReleaseMouseCapture(); };
        square.LostMouseCapture += (_, _) => squareDrag = false;
    }

    private void MoveSquare(MouseEventArgs e)
    {
        var p = e.GetPosition(square);
        Set(hsv.AtSquare(p.X / SquareWidth, p.Y / SquareHeight));
    }

    // ---- the hue strip

    private void BuildStrip()
    {
        var stops = new GradientStopCollection();
        for (var i = 0; i <= 6; i++)
        {
            var (r, g, b) = new HsvColour(i * 60, 1, 1).ToBytes();
            stops.Add(new GradientStop(Color.FromRgb(r, g, b), i / 6.0));
        }
        var bar = new Border { CornerRadius = new CornerRadius(StripHeight / 2), Height = StripHeight, Background = new LinearGradientBrush(stops, new Point(0, 0), new Point(1, 0)) };
        var thumbLayer = new Canvas { IsHitTestVisible = false };
        thumbLayer.Children.Add(stripThumb);
        strip.Children.Add(bar);
        strip.Children.Add(thumbLayer);
        strip.MouseLeftButtonDown += (_, e) => { stripDrag = true; strip.CaptureMouse(); MoveStrip(e); };
        strip.MouseMove += (_, e) => { if (stripDrag) MoveStrip(e); };
        strip.MouseLeftButtonUp += (_, _) => { stripDrag = false; strip.ReleaseMouseCapture(); };
        strip.LostMouseCapture += (_, _) => stripDrag = false;
    }

    private void MoveStrip(MouseEventArgs e)
    {
        var x = Math.Clamp(e.GetPosition(strip).X / SquareWidth, 0, 1);
        Set(hsv.WithHue(x * 360));
    }

    // ---- changing the colour

    private void Set(HsvColour next)
    {
        hsv = next;
        var hex = hsv.ToHex();
        RefreshViews();
        if (hex == current) return;
        current = hex;
        changed(current);
    }

    private void CommitHex(TextBox box)
    {
        if (HsvColour.ParseHex(box.Text) is not { } parsed) { box.Text = current; RefreshViews(); return; }      // not a colour: put the old one back
        var typed = $"#{parsed.R:X2}{parsed.G:X2}{parsed.B:X2}";
        box.Text = typed;
        if (typed == current) { RefreshViews(); return; }                                                         // clicking in and out is not an edit
        hsv = HsvColour.FromHex(typed, hsv.H) ?? hsv;
        current = typed;
        RefreshViews();
        changed(current);
    }

    private void RefreshViews()
    {
        var (r, g, b) = hsv.ToBytes();
        swatch.Background = new SolidColorBrush(Color.FromRgb(r, g, b));
        if (!inlineBox.IsKeyboardFocused) inlineBox.Text = current;
        if (!popupBox.IsKeyboardFocused) popupBox.Text = current;
        var (hr, hg, hb) = new HsvColour(hsv.H, 1, 1).ToBytes();
        hueFill.Fill = new SolidColorBrush(Color.FromRgb(hr, hg, hb));
        var (sx, sy) = hsv.SquarePoint();
        Canvas.SetLeft(squareThumb, sx * SquareWidth - squareThumb.Width / 2);
        Canvas.SetTop(squareThumb, sy * SquareHeight - squareThumb.Height / 2);
        Canvas.SetLeft(stripThumb, hsv.H / 360 * SquareWidth - stripThumb.Width / 2);
        Canvas.SetTop(stripThumb, -2);
    }
}
