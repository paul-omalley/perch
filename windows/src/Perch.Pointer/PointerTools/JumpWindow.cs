using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.PointerTools;

/// <summary>
/// The Mouse Jump map as a window: a rounded panel centred on the display the pointer is on, with each display drawn where it is (a picture of it when
/// there is one), its number and name, a dot where the pointer is now, and a highlight under the pointer. It is a real, focused window so Esc and the
/// number keys work, and it closes when it loses the focus.
/// </summary>
internal sealed class JumpWindow : Window
{
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);

    private readonly JumpPlan plan;
    private readonly Canvas surface = new();
    private readonly Dictionary<int, Border> tiles = new();
    private int? hover;
    private bool closing;
    private readonly IntPtr hwnd;

    public event Action<PointD>? Picked;
    public event Action<int>? Digit;
    public event Action? EscapePressed;
    public event Action? FocusLost;

    /// <summary>Where the window is, in virtual desktop pixels (a click outside it closes the map).</summary>
    public RectD Placement { get; private set; }

    private static Brush Res(string key, Brush fallback) => Application.Current?.TryFindResource(key) as Brush ?? fallback;

    public JumpWindow(JumpPlan plan, IReadOnlyDictionary<int, BitmapSource> previews)
    {
        this.plan = plan;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        Topmost = true;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = 0; Top = 0;
        Width = plan.Map.Size.Width; Height = plan.Map.Size.Height;
        Opacity = 0;
        System.Windows.Automation.AutomationProperties.SetName(this, "Mouse Jump");

        surface.Width = plan.Map.Size.Width; surface.Height = plan.Map.Size.Height;
        surface.Background = Brushes.Transparent;
        Content = surface;
        Build(previews);
        hwnd = new System.Windows.Interop.WindowInteropHelper(this).EnsureHandle();

        surface.MouseMove += (_, e) => SetHover(plan.Map.IndexAt(ToPoint(e)));
        surface.MouseLeave += (_, _) => SetHover(null);
        surface.MouseLeftButtonDown += (_, e) => { e.Handled = true; Picked?.Invoke(ToPoint(e)); };
        KeyDown += OnKeyDown;
        Deactivated += (_, _) => { if (!closing) FocusLost?.Invoke(); };
    }

    private PointD ToPoint(MouseEventArgs e) { var p = e.GetPosition(surface); return new PointD(p.X, p.Y); }

    private void Build(IReadOnlyDictionary<int, BitmapSource> previews)
    {
        var panel = new Border
        {
            Width = plan.Map.Size.Width - 2, Height = plan.Map.Size.Height - 2, CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1),
            Background = Res("ApplicationBackgroundBrush", new SolidColorBrush(Color.FromRgb(32, 32, 32))),
            BorderBrush = Res("ControlStrokeColorDefaultBrush", new SolidColorBrush(Color.FromArgb(80, 128, 128, 128))),
            IsHitTestVisible = false, Opacity = 0.96,
        };
        Canvas.SetLeft(panel, 1); Canvas.SetTop(panel, 1);
        surface.Children.Add(panel);

        var text = Res("TextFillColorPrimaryBrush", Brushes.White);
        foreach (var e in plan.Map.Entries)
        {
            Brush fill = Res("ControlFillColorSecondaryBrush", new SolidColorBrush(Color.FromArgb(60, 128, 128, 128)));
            if (previews.TryGetValue(e.Index, out var image)) fill = new ImageBrush(image) { Stretch = Stretch.Fill };
            var label = new TextBlock
            {
                Text = $"{e.Index + 1}  {plan.Displays[e.Index].Name}", FontSize = 12, FontWeight = FontWeights.Medium, Foreground = text,
                TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = Math.Max(40, e.Drawn.Width - 28),
            };
            var tag = new Border
            {
                Child = label, CornerRadius = new CornerRadius(5), Padding = new Thickness(6, 3, 6, 3), Margin = new Thickness(8, 8, 0, 0),
                HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
                Background = Res("ApplicationBackgroundBrush", new SolidColorBrush(Color.FromRgb(32, 32, 32))), Opacity = 0.88,
            };
            var tile = new Border
            {
                Width = Math.Max(1, e.Drawn.Width), Height = Math.Max(1, e.Drawn.Height), CornerRadius = new CornerRadius(6),
                Background = fill, BorderThickness = new Thickness(1), BorderBrush = Res("ControlStrokeColorDefaultBrush", Brushes.Gray),
                Child = tag, ClipToBounds = true, IsHitTestVisible = false,
            };
            Canvas.SetLeft(tile, e.Drawn.X); Canvas.SetTop(tile, e.Drawn.Y);
            surface.Children.Add(tile);
            tiles[e.Index] = tile;
        }

        if (plan.PointerOnMap is { } p)
        {
            var dot = new Ellipse
            {
                Width = 12, Height = 12, IsHitTestVisible = false, StrokeThickness = 2, Stroke = Brushes.White,
                Fill = Res("AccentFillColorDefaultBrush", new SolidColorBrush(Color.FromRgb(0, 120, 215))),
            };
            Canvas.SetLeft(dot, p.X - 6); Canvas.SetTop(dot, p.Y - 6);
            surface.Children.Add(dot);
        }
    }

    private void SetHover(int? index)
    {
        if (index == hover) return;
        if (hover is { } old && tiles.TryGetValue(old, out var was)) { was.BorderThickness = new Thickness(1); was.BorderBrush = Res("ControlStrokeColorDefaultBrush", Brushes.Gray); }
        hover = index;
        if (index is { } now && tiles.TryGetValue(now, out var tile)) { tile.BorderThickness = new Thickness(3); tile.BorderBrush = Res("AccentFillColorDefaultBrush", new SolidColorBrush(Color.FromRgb(0, 120, 215))); }
    }

    private void OnKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape) { e.Handled = true; EscapePressed?.Invoke(); return; }
        var digit = e.Key >= Key.D1 && e.Key <= Key.D9 ? e.Key - Key.D0 : e.Key >= Key.NumPad1 && e.Key <= Key.NumPad9 ? e.Key - Key.NumPad0 : 0;
        if (digit != 0) { e.Handled = true; Digit?.Invoke(digit); }
    }

    private (int X, int Y, int W, int H)? target;

    /// <summary>Moving to a display with another scale makes Windows resize the window for that scale. The size wanted is in physical pixels already, so put it back.</summary>
    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        if (target is { } t && !closing) PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, t.X, t.Y, t.W, t.H, PointerNative.SWP_NOACTIVATE);
    }

    /// <summary>Put the window in the middle of the display the pointer is on (in physical pixels, so mixed scaling cannot move it) and bring it to the front.</summary>
    public void Present()
    {
        var anchor = plan.Displays[Math.Clamp(plan.AnchorIndex, 0, plan.Displays.Count - 1)];
        var scale = Math.Max(anchor.Scale, 0.5);
        var w = (int)Math.Ceiling(plan.Map.Size.Width * scale);
        var h = (int)Math.Ceiling(plan.Map.Size.Height * scale);
        var x = (int)Math.Round(anchor.Bounds.X + (anchor.Bounds.Width - w) / 2);
        var y = (int)Math.Round(anchor.Bounds.Y + (anchor.Bounds.Height - h) / 2);
        Show();
        target = (x, y, w, h);
        PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, x, y, w, h, PointerNative.SWP_SHOWWINDOW);
        Placement = new RectD(x, y, w, h);
        Opacity = 1;
        Activate();
        try { SetForegroundWindow(hwnd); } catch { }
        Focus();
    }

    public void CloseQuietly()
    {
        if (closing) return;
        closing = true;
        try { Close(); }
        catch (Exception e) { Log.Warn("Could not close the Mouse Jump map: " + e.Message); }
    }
}

/// <summary>Shows the map for <see cref="MouseJumpController"/>: a picture of each display is copied first (a plain screen copy, before the window is up), then the window opens.</summary>
internal sealed class WpfJumpView : IJumpView
{
    private JumpWindow? window;

    public event Action<PointD>? Picked;
    public event Action<int>? Digit;
    public event Action? EscapePressed;
    public event Action? FocusLost;

    /// <summary>Where the map is on screen (virtual desktop pixels), or null when it is not showing.</summary>
    public RectD? Placement => window?.Placement;

    public void Show(JumpPlan plan)
    {
        Close();
        var previews = new Dictionary<int, BitmapSource>();
        if (plan.WantPreviews)
        {
            // Before the window exists, so the map is not in the pictures.
            var scale = Math.Max(plan.Displays[Math.Clamp(plan.AnchorIndex, 0, plan.Displays.Count - 1)].Scale, 0.5);
            foreach (var e in plan.Map.Entries)
            {
                var image = ScreenPreview.Capture(e.Real, (int)Math.Round(e.Drawn.Width * scale), (int)Math.Round(e.Drawn.Height * scale));
                if (image != null) previews[e.Index] = image;
            }
        }
        var w = new JumpWindow(plan, previews);
        w.Picked += p => Picked?.Invoke(p);
        w.Digit += d => Digit?.Invoke(d);
        w.EscapePressed += () => EscapePressed?.Invoke();
        w.FocusLost += () => FocusLost?.Invoke();
        window = w;
        w.Present();
    }

    public void Close()
    {
        var w = window;
        window = null;
        w?.CloseQuietly();
    }
}
