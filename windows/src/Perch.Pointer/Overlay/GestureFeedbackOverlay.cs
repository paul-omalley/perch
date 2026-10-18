using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Overlay;

/// <summary>
/// What you see while a gesture is in progress (the Mac's GestureFeedback): a trail following the ball and a floating label with the
/// direction and what letting go will do. The label only appears once a swipe is long enough, so a plain press shows nothing.
/// One transparent click-through window on the monitor the gesture began on. The pill is dark with white text whatever the theme,
/// because it floats over any window.
/// </summary>
internal sealed class GestureFeedbackOverlay
{
    /// <summary>Screen pixels of trail per raw count. The trail is only a guide, not the real path.</summary>
    private const double TrailScale = 0.60;
    private const int MaxTrailPoints = 256;

    private readonly OverlayWindow window;
    private readonly Polyline trail = new() { Stroke = new SolidColorBrush(Color.FromArgb(235, 255, 255, 255)), StrokeThickness = 7, StrokeLineJoin = PenLineJoin.Round, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, IsHitTestVisible = false };
    private readonly Polyline shadow = new() { Stroke = new SolidColorBrush(Color.FromArgb(110, 0, 0, 0)), StrokeThickness = 11, StrokeLineJoin = PenLineJoin.Round, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, IsHitTestVisible = false };
    private readonly Border pill;
    private readonly TextBlock text;
    private PointD virtualPos;
    private PointD lastPoint;
    private bool closed;
    private bool pillShown;

    public GestureFeedbackOverlay(PointD pointer, IReadOnlyList<MonitorInfo> monitors)
    {
        var m = monitors.FirstOrDefault(x => pointer.X >= x.X && pointer.X < x.X + x.Width && pointer.Y >= x.Y && pointer.Y < x.Y + x.Height);
        if (m.Width <= 0) m = monitors[0];
        window = new OverlayWindow(m);
        virtualPos = lastPoint = pointer;
        text = new TextBlock { Foreground = Brushes.White, FontSize = 22, FontWeight = FontWeights.SemiBold, TextAlignment = TextAlignment.Center };
        pill = new Border
        {
            Child = text, CornerRadius = new CornerRadius(24), Padding = new Thickness(24, 12, 24, 12), Opacity = 0, IsHitTestVisible = false,
            Background = new SolidColorBrush(Color.FromArgb(228, 28, 28, 30)), BorderBrush = new SolidColorBrush(Color.FromArgb(70, 255, 255, 255)), BorderThickness = new Thickness(1),
        };
        window.Surface.Children.Add(shadow);
        window.Surface.Children.Add(trail);
        window.Surface.Children.Add(pill);
        window.Present();
        window.Opacity = 1;
        AddPoint(pointer);
    }

    /// <summary>Raw counts have y growing downwards, as the screen does.</summary>
    public void AddMovement(double dx, double dy)
    {
        if (closed) return;
        virtualPos = new PointD(virtualPos.X + dx * TrailScale, virtualPos.Y + dy * TrailScale);
        AddPoint(virtualPos);
        if (pillShown) PlacePill();
    }

    private void AddPoint(PointD p)
    {
        if (lastPoint.Distance(p) < 2 && trail.Points.Count > 0) return;
        lastPoint = p;
        var s = window.ToSurface(p);
        trail.Points.Add(s);
        shadow.Points.Add(s);
        // A long gesture must not grow the trail without bound: keep the most recent part.
        while (trail.Points.Count > MaxTrailPoints) { trail.Points.RemoveAt(0); shadow.Points.RemoveAt(0); }
    }

    /// <summary>The label rides just above the end of the trail, so it never covers the trail itself.</summary>
    private void PlacePill()
    {
        pill.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var size = pill.DesiredSize;
        var end = window.ToSurface(virtualPos);
        var x = Math.Clamp(end.X - size.Width / 2, 8, Math.Max(8, window.Surface.Width - size.Width - 8));
        var y = Math.Clamp(end.Y - 44 - size.Height, 8, Math.Max(8, window.Surface.Height - size.Height - 8));
        Canvas.SetLeft(pill, x);
        Canvas.SetTop(pill, y);
    }

    /// <summary>The direction so far and, if letting go now would do something, its name. A null direction hides the label unless cancelled.</summary>
    public void Update(GestureDirection? direction, string? title, bool cancelled)
    {
        if (closed) return;
        string label;
        if (cancelled) label = "Cancelled";
        else if (direction is { } d) label = title != null ? $"{d.Arrow()}  ·  {title}" : d.Arrow();
        else { FadePill(0, 0.1); pillShown = false; return; }
        text.Text = label;
        pillShown = true;
        PlacePill();
        FadePill(1, 0.1);
    }

    private void FadePill(double to, double seconds) => pill.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(to, TimeSpan.FromSeconds(seconds)));

    /// <summary>The trail goes at once; the label stays a moment so you see what ran.</summary>
    public void Finish(double labelLingerSeconds)
    {
        if (closed) return;
        closed = true;
        var fade = new DoubleAnimation(0, TimeSpan.FromSeconds(0.1));
        trail.BeginAnimation(UIElement.OpacityProperty, fade);
        shadow.BeginAnimation(UIElement.OpacityProperty, fade);
        var timer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(Math.Max(labelLingerSeconds, 0.01)) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            var a = new DoubleAnimation(0, TimeSpan.FromSeconds(0.15));
            a.Completed += (_, _) => window.CloseQuietly();
            pill.BeginAnimation(UIElement.OpacityProperty, a);
        };
        timer.Start();
    }
}
