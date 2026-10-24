using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using Perch.Core.Design;

namespace Perch.Platform.Ui;

/// <summary>
/// One line of text with its letters set closer together or further apart (WPF's TextBlock has no letter spacing). The type scale tightens large text
/// (-0.02 em on titles) so it does not look loose, and opens small text a hair; this draws the large styles that way. It is for a single line (a
/// page title, a section heading): it never wraps, and one that does not fit ends in an ellipsis. Everything else uses a plain TextBlock, where
/// +0.01 em is not worth the cost. It reads its font, size, weight and colour the way a TextBlock does (they inherit), and its text is its
/// accessible name.
/// </summary>
public sealed class TrackedText : FrameworkElement
{
    public static readonly DependencyProperty TextProperty = DependencyProperty.Register(nameof(Text), typeof(string), typeof(TrackedText),
        new FrameworkPropertyMetadata("", FrameworkPropertyMetadataOptions.AffectsMeasure | FrameworkPropertyMetadataOptions.AffectsRender, OnTextChanged));

    public static readonly DependencyProperty TrackingProperty = DependencyProperty.Register(nameof(Tracking), typeof(double), typeof(TrackedText),
        new FrameworkPropertyMetadata(0.0, FrameworkPropertyMetadataOptions.AffectsMeasure | FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty FontFamilyProperty = TextElement.FontFamilyProperty.AddOwner(typeof(TrackedText),
        new FrameworkPropertyMetadata(SystemFonts.MessageFontFamily, FrameworkPropertyMetadataOptions.Inherits | FrameworkPropertyMetadataOptions.AffectsMeasure | FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty FontSizeProperty = TextElement.FontSizeProperty.AddOwner(typeof(TrackedText),
        new FrameworkPropertyMetadata(14.0, FrameworkPropertyMetadataOptions.Inherits | FrameworkPropertyMetadataOptions.AffectsMeasure | FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty FontWeightProperty = TextElement.FontWeightProperty.AddOwner(typeof(TrackedText),
        new FrameworkPropertyMetadata(FontWeights.Normal, FrameworkPropertyMetadataOptions.Inherits | FrameworkPropertyMetadataOptions.AffectsMeasure | FrameworkPropertyMetadataOptions.AffectsRender));

    public static readonly DependencyProperty ForegroundProperty = TextElement.ForegroundProperty.AddOwner(typeof(TrackedText),
        new FrameworkPropertyMetadata(Brushes.Black, FrameworkPropertyMetadataOptions.Inherits | FrameworkPropertyMetadataOptions.AffectsRender));

    public string Text { get => (string)GetValue(TextProperty); set => SetValue(TextProperty, value); }
    /// <summary>The extra space after each letter, in device independent pixels (negative tightens).</summary>
    public double Tracking { get => (double)GetValue(TrackingProperty); set => SetValue(TrackingProperty, value); }
    public FontFamily FontFamily { get => (FontFamily)GetValue(FontFamilyProperty); set => SetValue(FontFamilyProperty, value); }
    public double FontSize { get => (double)GetValue(FontSizeProperty); set => SetValue(FontSizeProperty, value); }
    public FontWeight FontWeight { get => (FontWeight)GetValue(FontWeightProperty); set => SetValue(FontWeightProperty, value); }
    public Brush Foreground { get => (Brush)GetValue(ForegroundProperty); set => SetValue(ForegroundProperty, value); }

    private static void OnTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e) =>
        AutomationProperties.SetName(d, (string?)e.NewValue ?? "");

    public TrackedText() { SnapsToDevicePixels = false; ClipToBounds = true; }

    private double Pixels => VisualTreeHelper.GetDpi(this).PixelsPerDip;

    private FormattedText Format(string text, Brush? brush = null) =>
        new(text, CultureInfo.CurrentUICulture, FlowDirection, new Typeface(FontFamily, FontStyles.Normal, FontWeight, FontStretches.Normal), FontSize, brush ?? Foreground, Pixels);

    /// <summary>The width of each letter with its tracking, and the line height.</summary>
    private (double[] Advances, double Height) Measure(string text)
    {
        var advances = new double[text.Length];
        var height = 0.0;
        for (var i = 0; i < text.Length; i++)
        {
            var f = Format(text[i].ToString());
            advances[i] = f.WidthIncludingTrailingWhitespace + Tracking;
            height = Math.Max(height, f.Height);
        }
        if (text.Length == 0) height = Format("M").Height;
        return (advances, height);
    }

    protected override Size MeasureOverride(Size available)
    {
        var (advances, height) = Measure(Text ?? "");
        var width = advances.Sum();
        return new Size(Math.Min(width, double.IsInfinity(available.Width) ? width : available.Width), height);
    }

    protected override void OnRender(DrawingContext dc)
    {
        var text = Text ?? "";
        if (text.Length == 0) return;
        var (advances, _) = Measure(text);
        var room = ActualWidth;
        var total = advances.Sum();
        var shown = text.Length;
        var ellipsis = false;
        if (total > room + 0.5)
        {
            // End in an ellipsis: drop letters until the rest and the three dots fit.
            var dots = Format("…").WidthIncludingTrailingWhitespace;
            var used = 0.0; shown = 0;
            while (shown < text.Length && used + advances[shown] + dots <= room) { used += advances[shown]; shown++; }
            ellipsis = true;
        }
        var x = 0.0;
        for (var i = 0; i < shown; i++)
        {
            if (!char.IsWhiteSpace(text[i])) dc.DrawText(Format(text[i].ToString()), new Point(x, 0));
            x += advances[i];
        }
        if (ellipsis) dc.DrawText(Format("…"), new Point(x, 0));
    }
}

/// <summary>Text in one of the scale's styles: a TextBlock, or a <see cref="TrackedText"/> for the large styles where the tightening can be seen.</summary>
public static class PerchText
{
    /// <summary>Tracking smaller than this many pixels cannot be seen, so a plain TextBlock does.</summary>
    private const double VisibleTracking = 0.2;

    /// <summary>A single line of text in a style, as a heading when it is a title. Colour is a theme key (secondary and tertiary are the contrast-checked ones).</summary>
    public static FrameworkElement Line(PerchTextStyle style, string text, FontWeight? weight = null, string colourKey = "TextFillColorPrimaryBrush", bool heading = false)
    {
        FrameworkElement element;
        if (Math.Abs(style.Tracking) >= VisibleTracking)
        {
            var t = new TrackedText { Text = text, FontSize = style.Size, FontWeight = weight ?? FontWeights.Normal, Tracking = style.Tracking, HorizontalAlignment = HorizontalAlignment.Left };
            t.SetResourceReference(TrackedText.ForegroundProperty, colourKey);
            element = t;
        }
        else
        {
            var t = new TextBlock { Text = text, FontSize = style.Size, FontWeight = weight ?? FontWeights.Normal, TextWrapping = TextWrapping.NoWrap, TextTrimming = TextTrimming.CharacterEllipsis };
            t.SetResourceReference(TextBlock.ForegroundProperty, colourKey);
            element = t;
        }
        if (heading) AutomationProperties.SetHeadingLevel(element, AutomationHeadingLevel.Level1);
        return element;
    }
}
