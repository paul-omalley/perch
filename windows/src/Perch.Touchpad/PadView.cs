using System.Globalization;
using System.Windows;
using System.Windows.Media;
using Perch.Touchpad.Core;

namespace Perch.Touchpad;

/// <summary>
/// A drawing of the touchpad: the four corner zones (shaded when a corner tap has an action), and the fingers on it as they are
/// read. Colours come from the theme at draw time, so it follows light and dark. It draws only what it is given.
/// </summary>
internal sealed class PadView : FrameworkElement
{
    private const double PadMaxWidth = 460;
    private readonly TouchpadSnapshot snapshot;
    private IReadOnlySet<TouchpadGesture> bound = new HashSet<TouchpadGesture>();
    private double cornerSize = 0.18;
    private readonly double aspect;

    public PadView(TouchpadSnapshot snapshot, double widthMm, double heightMm)
    {
        this.snapshot = snapshot;
        aspect = widthMm > 0 && heightMm > 0 ? Math.Clamp(widthMm / heightMm, 1.15, 2.2) : 1.6;
        HorizontalAlignment = HorizontalAlignment.Left;
        SnapsToDevicePixels = true;
    }

    public void Update(IReadOnlySet<TouchpadGesture> boundGestures, double corner)
    {
        bound = boundGestures;
        cornerSize = corner;
        InvalidateVisual();
    }

    protected override Size MeasureOverride(Size available)
    {
        var w = Math.Min(PadMaxWidth, double.IsInfinity(available.Width) ? PadMaxWidth : available.Width);
        return new Size(w, w / aspect);
    }

    private Brush Themed(string key, Brush fallback) => TryFindResource(key) as Brush ?? fallback;

    protected override void OnRender(DrawingContext dc)
    {
        var w = ActualWidth; var h = ActualHeight;
        if (w < 20 || h < 20) return;
        var fill = Themed("ControlFillColorDefaultBrush", Brushes.Transparent);
        var edge = Themed("CardStrokeColorDefaultBrush", Brushes.Gray);
        var accent = Themed("AccentFillColorDefaultBrush", Brushes.SteelBlue);
        var text = Themed("TextFillColorSecondaryBrush", Brushes.Gray);
        var primary = Themed("TextFillColorPrimaryBrush", Brushes.Black);
        var dpi = VisualTreeHelper.GetDpi(this).PixelsPerDip;
        var pen = new Pen(edge, 1.5);
        var rect = new Rect(1, 1, w - 2, h - 2);
        dc.DrawRoundedRectangle(fill, pen, rect, 14, 14);

        // The corner zones, in the Mac's sense: the origin is the bottom left.
        var cw = rect.Width * cornerSize; var ch = rect.Height * cornerSize;
        void Corner(TouchpadCorner corner, double x, double y)
        {
            var on = bound.Contains(TouchpadGestures.CornerTap(corner));
            var r = new Rect(x, y, cw, ch);
            dc.PushOpacity(on ? 0.35 : 0.12);
            dc.DrawRectangle(on ? accent : text, null, r);
            dc.Pop();
            dc.DrawRectangle(null, new Pen(on ? accent : edge, 1) { DashStyle = on ? DashStyles.Solid : DashStyles.Dash }, r);
        }
        Corner(TouchpadCorner.TopLeft, rect.Left, rect.Top);
        Corner(TouchpadCorner.TopRight, rect.Right - cw, rect.Top);
        Corner(TouchpadCorner.BottomLeft, rect.Left, rect.Bottom - ch);
        Corner(TouchpadCorner.BottomRight, rect.Right - cw, rect.Bottom - ch);

        // The fingers, from the latest frame. A lifting finger is an outline; 1.0 of size is a contact 10 mm across.
        var mmToPx = snapshot.WidthMm > 0 ? rect.Width / snapshot.WidthMm : 3.0;
        foreach (var f in snapshot.Contacts)
        {
            var cx = rect.Left + f.X * rect.Width;
            var cy = rect.Top + (1 - f.Y) * rect.Height;
            var radius = f.Size > 0 ? Math.Clamp(f.Size * TouchpadLayout.MmPerSizeUnit * mmToPx / 2, 7, 40) : 10;
            dc.PushOpacity(f.Touching ? 0.85 : 0.6);
            dc.DrawEllipse(f.Touching ? accent : null, new Pen(accent, 2), new Point(cx, cy), radius, radius);
            dc.Pop();
        }

        if (!snapshot.Heard)
        {
            var t = new FormattedText("Touch the pad to test it", CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface("Segoe UI"), 13, text, dpi);
            dc.DrawText(t, new Point((w - t.Width) / 2, (h - t.Height) / 2));
        }
        else if (snapshot.Fingers == 0 && snapshot.Contacts.Count == 0 && snapshot.LastGesture is { } g && (DateTime.Now - snapshot.LastGestureAt).TotalSeconds < 2)
        {
            var t = new FormattedText(g.Title(), CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface("Segoe UI"), 16, primary, dpi);
            dc.DrawText(t, new Point((w - t.Width) / 2, (h - t.Height) / 2));
        }
    }
}
