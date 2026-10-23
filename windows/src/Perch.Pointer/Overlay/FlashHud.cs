using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Overlay;

/// <summary>A brief message near the bottom of the screen ("Scroll mode", "Slow 30%"), in place of the Mac's menu bar flash.</summary>
internal static class FlashHud
{
    private static OverlayWindow? current;
    private static DispatcherTimer? timer;

    public static void Show(string message, double seconds = 1.2)
    {
        try
        {
            Close();
            var monitors = OverlayWindow.Monitors();
            var (cx, cy) = PointerNative.Cursor();
            var m = monitors.FirstOrDefault(x => cx >= x.X && cx < x.X + x.Width && cy >= x.Y && cy < x.Y + x.Height);
            if (m.Width <= 0) m = monitors[0];
            var window = new OverlayWindow(m);
            var text = new TextBlock { Text = message, Foreground = Brushes.White, FontSize = 20, FontWeight = FontWeights.SemiBold };
            var pill = new Border
            {
                Child = text, CornerRadius = new CornerRadius(22), Padding = new Thickness(22, 10, 22, 10), IsHitTestVisible = false,
                Background = new SolidColorBrush(Color.FromArgb(228, 28, 28, 30)),
            };
            window.Surface.Children.Add(pill);
            window.Relayout += () =>
            {
                pill.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                Canvas.SetLeft(pill, Math.Max(0, (window.Surface.Width - pill.DesiredSize.Width) / 2));
                Canvas.SetTop(pill, Math.Max(0, window.Surface.Height - pill.DesiredSize.Height - 96 * window.Inv * 1.0));
            };
            window.Present();
            window.FadeTo(1, 0.12);
            current = window;
            timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(seconds) };
            timer.Tick += (_, _) => { timer?.Stop(); var w = window; w.FadeTo(0, 0.25, () => { w.CloseQuietly(); if (ReferenceEquals(current, w)) current = null; }); };
            timer.Start();
        }
        catch (Exception e) { Log.Warn("Could not show a message: " + e.Message); }
    }

    public static void Close()
    {
        timer?.Stop(); timer = null;
        current?.CloseQuietly(); current = null;
    }
}
