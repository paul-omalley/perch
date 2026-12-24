using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.Presenting;

/// <summary>What is on the sheet right now, gathered by the app (which knows the devices, the front app and the keyboards).</summary>
public sealed record CheatSheetContent(string? AppName, IReadOnlyList<CheatSheetSection> Sections, IReadOnlyList<CheatSheetBoard> Boards);

/// <summary>Set once by the app at start-up.</summary>
public static class CheatSheetSources
{
    public static Func<CheatSheetContent>? Gather { get; set; }
}

/// <summary>
/// The hold-to-peek cheat sheet: a read-only window over the screen with what each control does in the app in front. It takes no clicks or keys,
/// is left out of screen shares and changes nothing. Use it on the UI thread.
/// </summary>
internal sealed class CheatSheetService : IDisposable
{
    private readonly HashSet<string> holders = new();
    private bool latched;
    private Window? window;

    public void Down(string holder) { holders.Add(holder); Show(); }

    public void Up(string holder)
    {
        if (holders.Remove(holder) && holders.Count == 0 && !latched) Hide();
    }

    public void Toggle()
    {
        if (latched) Close();
        else { latched = true; Show(); }
    }

    public void Close()
    {
        holders.Clear();
        latched = false;
        Hide();
    }

    public void Dispose() => Close();

    private void Hide()
    {
        window?.Close();
        window = null;
    }

    private void Show()
    {
        if (window != null || CheatSheetSources.Gather is not { } gather) return;
        try
        {
            var area = SystemParameters.WorkArea;
            var view = new Viewbox { Child = Build(gather()), StretchDirection = StretchDirection.DownOnly, MaxWidth = area.Width - 40, MaxHeight = area.Height - 40 };
            window = new Window
            {
                Content = view, WindowStyle = WindowStyle.None, AllowsTransparency = true, Background = Brushes.Transparent, ResizeMode = ResizeMode.NoResize,
                ShowInTaskbar = false, ShowActivated = false, Topmost = true, IsHitTestVisible = false, Focusable = false,
                SizeToContent = SizeToContent.WidthAndHeight, WindowStartupLocation = WindowStartupLocation.CenterScreen,
            };
            var hwnd = new WindowInteropHelper(window).EnsureHandle();
            var ex = PresentingNative.GetWindowLong(hwnd, PresentingNative.GWL_EXSTYLE);
            Perch.Input.PointerNative.SetWindowLong(hwnd, PresentingNative.GWL_EXSTYLE,
                ex | PresentingNative.WS_EX_NOACTIVATE | PresentingNative.WS_EX_TOOLWINDOW | PresentingNative.WS_EX_TRANSPARENT);
            if (Environment.OSVersion.Version.Build >= 19041) Perch.Input.PointerNative.SetWindowDisplayAffinity(hwnd, Perch.Input.PointerNative.WDA_EXCLUDEFROMCAPTURE);
            window.Show();
        }
        catch (Exception e)
        {
            Log.Warn("cheat sheet: could not show: " + e.Message);
            Hide();
        }
    }

    private static TextBlock Text(string text, double size = 13, bool bold = false, double width = double.NaN, double opacity = 1)
    {
        var t = new TextBlock { Text = text, FontSize = size, Width = width, Opacity = opacity, TextTrimming = TextTrimming.CharacterEllipsis, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal };
        t.SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
        return t;
    }

    private static Border Chip(UIElement child, double radius = 10)
    {
        var b = new Border { Child = child, CornerRadius = new CornerRadius(radius), Padding = new Thickness(7, 1, 7, 2) };
        b.SetResourceReference(Border.BackgroundProperty, "ControlFillColorSecondaryBrush");
        return b;
    }

    private static UIElement Build(CheatSheetContent content)
    {
        var all = new StackPanel();
        all.Children.Add(Text(content.AppName is { } app ? $"In {app}" : "Cheat sheet", 20, true));
        if (content.Sections.Count == 0 && content.Boards.Count == 0) all.Children.Add(Text("No control does anything of its own here.", opacity: 0.7));
        var columns = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
        foreach (var section in content.Sections) columns.Children.Add(Section(section));
        all.Children.Add(columns);
        foreach (var board in content.Boards) all.Children.Add(Board(board));
        var card = new Border { Child = all, CornerRadius = new CornerRadius(20), Padding = new Thickness(24), BorderThickness = new Thickness(1) };
        card.SetResourceReference(Border.BackgroundProperty, "SolidBackgroundFillColorBaseBrush");
        card.SetResourceReference(Border.BorderBrushProperty, "ControlStrokeColorDefaultBrush");
        return card;
    }

    private static UIElement Section(CheatSheetSection section)
    {
        var panel = new StackPanel { Margin = new Thickness(0, 0, 28, 0) };
        panel.Children.Add(Text(section.Title, 14, true));
        foreach (var row in section.Rows)
        {
            var line = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 5, 0, 0) };
            line.Children.Add(Text(row.Control, width: 170, opacity: 0.7));
            line.Children.Add(Text(row.Action, width: 210));
            if (row.FromApp) line.Children.Add(Chip(Text("This app", 11, true)));
            panel.Children.Add(line);
        }
        foreach (var ring in section.Rings)
        {
            panel.Children.Add(Text($"Actions Ring on {ring.Control}" + (ring.FromApp ? " (this app)" : ""), 13, true));
            // The bubbles where the ring would put them: clockwise from the top.
            var canvas = new Canvas { Width = 360, Height = 210 };
            for (var i = 0; i < ring.Slots.Count; i++)
            {
                if (ring.Slots[i].Length == 0) continue;
                var angle = (double)i / ring.Slots.Count * 2 * Math.PI;
                var chip = Chip(new TextBlock { Text = ring.Slots[i], FontSize = 11, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, VerticalAlignment = VerticalAlignment.Center }, 16);
                ((TextBlock)chip.Child).SetResourceReference(TextBlock.ForegroundProperty, "TextFillColorPrimaryBrush");
                chip.Width = 100;
                chip.Height = 34;
                Canvas.SetLeft(chip, 180 + Math.Sin(angle) * 125 - 50);
                Canvas.SetTop(chip, 105 - Math.Cos(angle) * 85 - 17);
                canvas.Children.Add(chip);
            }
            panel.Children.Add(canvas);
        }
        return panel;
    }

    private static UIElement Board(CheatSheetBoard board)
    {
        const double unit = 32;
        var panel = new StackPanel { Margin = new Thickness(0, 14, 0, 0) };
        panel.Children.Add(Text(board.Title, 14, true));
        if (board.Note != null) panel.Children.Add(Text(board.Note, 11, opacity: 0.7));
        var layers = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var layer in board.Layers)
        {
            if (layer.Keys.Count == 0) continue;
            double minX = layer.Keys.Min(k => k.Cx - k.Reach.X), minY = layer.Keys.Min(k => k.Cy - k.Reach.Y);
            var canvas = new Canvas { Width = (layer.Keys.Max(k => k.Cx + k.Reach.X) - minX) * unit, Height = (layer.Keys.Max(k => k.Cy + k.Reach.Y) - minY) * unit };
            foreach (var k in layer.Keys)
            {
                var label = Text(k.Label, 9);
                label.TextWrapping = TextWrapping.Wrap;
                label.TextAlignment = TextAlignment.Center;
                label.VerticalAlignment = VerticalAlignment.Center;
                var cap = Chip(label, 5);
                cap.Padding = new Thickness(1);
                cap.Width = Math.Max(1, k.W * unit - 2);
                cap.Height = Math.Max(1, k.H * unit - 2);
                cap.RenderTransformOrigin = new Point(0.5, 0.5);
                cap.RenderTransform = new RotateTransform(k.R);
                Canvas.SetLeft(cap, (k.Cx - k.W / 2 - minX) * unit);
                Canvas.SetTop(cap, (k.Cy - k.H / 2 - minY) * unit);
                canvas.Children.Add(cap);
            }
            var one = new StackPanel { Margin = new Thickness(0, 6, 18, 0) };
            one.Children.Add(Text(layer.Index == 0 ? "Base layer" : $"Layer {layer.Index}", 11, true));
            one.Children.Add(canvas);
            layers.Children.Add(one);
        }
        panel.Children.Add(layers);
        return panel;
    }
}
