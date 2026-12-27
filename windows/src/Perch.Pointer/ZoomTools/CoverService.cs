using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;

namespace Perch.Pointer.ZoomTools;

/// <summary>
/// Cover boxes and the privacy curtain. Both are ordinary topmost windows that are deliberately not left out of screen captures, so a
/// share of the whole display shows them in place of what is underneath. Made and used on the UI thread.
/// </summary>
internal sealed class CoverService : IDisposable
{
    private readonly List<(string Display, Window Window)> boxes = new();
    private string curtainKey = "";
    /// <summary>Covers were on when the displays changed to ones no box fits; they come back when one does.</summary>
    private bool waiting;
    private readonly DispatcherTimer onTop = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private Window? curtain;
    private CoverEditor? editor;
    private bool disposed;

    public event Action? Changed;
    public Action<string>? Say { get; set; }
    public string CurtainText { get; set; } = ZoomToolsSettings.DefaultCurtainText;

    public bool CoversOn { get; private set; }
    public bool CurtainOn => curtain != null;

    private static string FilePath => System.IO.Path.Combine(Paths.DataDir, "cover-boxes.json");

    public CoverService()
    {
        // Other windows also ask to be on top; a cover has to stay there.
        onTop.Tick += (_, _) => { foreach (var (_, w) in boxes) Raise(w); if (curtain != null) Raise(curtain); };
        SystemEvents.DisplaySettingsChanged += OnDisplaysChanged;
    }

    private static CoverLayouts Load()
    {
        try { return CoverLayouts.Parse(File.Exists(FilePath) ? File.ReadAllText(FilePath) : null); }
        catch (Exception e) { Log.Warn("Could not read the cover boxes: " + e.Message); return new CoverLayouts(); }
    }

    private static string KeyOf(MonitorInfo m) => CoverLayouts.Key(m.X, m.Y, m.Width, m.Height);

    public (bool Ok, string Message) ToggleCovers() => SetCovers(!CoversOn);

    public (bool Ok, string Message) SetCovers(bool on)
    {
        if (disposed) return (false, "Perch is closing.");
        editor?.Close();
        CloseBoxes();
        waiting = false;
        if (on && ShowBoxes() == 0)
        {
            Finish(false);
            return (false, "No cover boxes yet. Draw them first with Edit cover boxes.");
        }
        Finish(on);
        return (true, on ? "Cover boxes on" : "Cover boxes off");

        void Finish(bool now) { CoversOn = now; Watch(); Changed?.Invoke(); }
    }

    private int ShowBoxes()
    {
        var layouts = Load();
        var monitors = OverlayWindow.Monitors();
        var connected = monitors.Select(KeyOf).ToList();
        foreach (var m in monitors)
            foreach (var b in layouts.For(KeyOf(m), connected))
            {
                var w = Plain(new Border { Background = Brushes.Black, BorderBrush = Brushes.DimGray, BorderThickness = new Thickness(1) }, clickThrough: true);
                Put(w, m.X + (int)Math.Floor(b.X * m.Width), m.Y + (int)Math.Floor(b.Y * m.Height), (int)Math.Ceiling(b.W * m.Width), (int)Math.Ceiling(b.H * m.Height));
                boxes.Add((KeyOf(m), w));
            }
        return boxes.Count;
    }

    /// <summary>Take down the boxes of one display, or of all of them.</summary>
    private void CloseBoxes(string? display = null)
    {
        foreach (var (key, w) in boxes) if (display == null || key == display) w.Close();
        boxes.RemoveAll(b => display == null || b.Display == display);
    }

    /// <summary>Draw, move and resize the boxes of the display the pointer is on. Ending it leaves the covers on.</summary>
    public (bool Ok, string Message) ToggleEdit()
    {
        if (disposed) return (false, "Perch is closing.");
        if (editor != null) { editor.Close(); return (true, "Cover boxes saved"); }
        if (curtain != null) return (false, "The curtain is up. Take it down first.");
        if (FullDisplayWindow.DisplayUnderPointer() is not { } d) return (false, "Windows would not say which display the pointer is on.");
        CloseBoxes(KeyOf(d));                            // the other displays stay covered
        var layouts = Load();
        var window = new CoverEditor(layouts.For(KeyOf(d), OverlayWindow.Monitors().Select(KeyOf).ToList()));
        window.Closed += (_, _) =>
        {
            editor = null;
            layouts.Set(KeyOf(d), window.Boxes);
            try { Directory.CreateDirectory(Paths.DataDir); File.WriteAllText(FilePath, layouts.ToJson()); }
            catch (Exception e) { Log.Warn("Could not keep the cover boxes: " + e.Message); Say?.Invoke("Those boxes could not be saved."); }
            if (disposed) return;
            CloseBoxes();
            waiting = false;
            CoversOn = ShowBoxes() > 0;
            Watch();
            Changed?.Invoke();
        };
        editor = window;
        Put(window, d.X, d.Y, d.Width, d.Height);
        window.Activate();
        window.Focus();
        Changed?.Invoke();
        return (true, "Editing cover boxes");
    }

    public (bool Ok, string Message) ToggleCurtain()
    {
        if (disposed) return (false, "Perch is closing.");
        if (curtain != null) { curtain.Close(); return (true, "Curtain down"); }
        editor?.Close();
        if (FullDisplayWindow.DisplayUnderPointer() is not { } d) return (false, "Windows would not say which display the pointer is on.");
        var text = new TextBlock
        {
            Text = CurtainText, Foreground = Brushes.White, FontSize = 48, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(48),
        };
        var window = Plain(new Border { Background = new SolidColorBrush(Color.FromRgb(18, 18, 22)), Child = text }, clickThrough: false);
        window.PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) { e.Handled = true; window.Close(); } };
        window.MouseDoubleClick += (_, _) => window.Close();
        window.Closed += (_, _) => { curtain = null; Watch(); Changed?.Invoke(); };
        curtain = window;
        curtainKey = KeyOf(d);
        Put(window, d.X, d.Y, d.Width, d.Height);
        window.Activate();
        window.Focus();
        Watch();
        Changed?.Invoke();
        return (true, "Curtain up");
    }

    private static Window Plain(UIElement content, bool clickThrough)
    {
        var w = new Window
        {
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, AllowsTransparency = true, Background = Brushes.Transparent, ShowInTaskbar = false,
            Topmost = true, ShowActivated = false, Content = content, WindowStartupLocation = WindowStartupLocation.Manual, Left = 0, Top = 0, Width = 1, Height = 1,
        };
        var hwnd = new WindowInteropHelper(w).EnsureHandle();
        var style = PointerNative.GetWindowLong(hwnd, PointerNative.GWL_EXSTYLE) | PointerNative.WS_EX_TOOLWINDOW;
        if (clickThrough) style |= PointerNative.WS_EX_TRANSPARENT | PointerNative.WS_EX_NOACTIVATE;
        PointerNative.SetWindowLong(hwnd, PointerNative.GWL_EXSTYLE, style);
        return w;
    }

    private static void Put(Window w, int x, int y, int width, int height)
    {
        w.Show();
        var hwnd = new WindowInteropHelper(w).Handle;
        // Twice: moving to a display with another scale makes WPF resize the window the first time.
        for (var i = 0; i < 2; i++) PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, x, y, width, height, PointerNative.SWP_NOACTIVATE | PointerNative.SWP_SHOWWINDOW);
    }

    private static void Raise(Window w)
    {
        var hwnd = new WindowInteropHelper(w).Handle;
        if (hwnd != IntPtr.Zero) PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, 0, 0, 0, 0, 0x1 | 0x2 | PointerNative.SWP_NOACTIVATE);      // no size, no move
    }

    private void Watch() { if (CoversOn || curtain != null) onTop.Start(); else onTop.Stop(); }

    private void OnDisplaysChanged(object? sender, EventArgs e) => Application.Current?.Dispatcher.BeginInvoke(() =>
    {
        if (disposed) return;
        if (curtain != null) RefitCurtain(curtain);
        if (editor != null || !(CoversOn || waiting)) return;
        CloseBoxes();
        var shown = ShowBoxes();
        // Never say "on" while nothing is covered.
        if (shown == 0 && !waiting) Say?.Invoke("The displays changed and no cover boxes fit them. Nothing is covered.");
        waiting = shown == 0;
        CoversOn = shown > 0;
        Watch();
        Changed?.Invoke();
    });

    /// <summary>Keep the curtain over its display: the same one, else one of the same size, else the main one.</summary>
    private void RefitCurtain(Window window)
    {
        var monitors = OverlayWindow.Monitors();
        var size = curtainKey[..(curtainKey.IndexOf('@') + 1)];
        var found = monitors.Where(m => KeyOf(m) == curtainKey).Concat(monitors.Where(m => KeyOf(m).StartsWith(size, StringComparison.Ordinal)))
            .Concat(monitors.Where(m => m.Primary)).Concat(monitors).Take(1).ToList();
        if (found.Count == 0) return;
        curtainKey = KeyOf(found[0]);
        Put(window, found[0].X, found[0].Y, found[0].Width, found[0].Height);
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        SystemEvents.DisplaySettingsChanged -= OnDisplaysChanged;
        onTop.Stop();
        editor?.Close();
        curtain?.Close();
        CloseBoxes();
    }
}

/// <summary>The dimmed display the boxes are drawn on. Drag to draw, drag a box to move it or its corner to resize, right click or Delete to remove.</summary>
internal sealed class CoverEditor : Window
{
    private const double Handle = 16;
    private readonly Canvas canvas = new() { Background = new SolidColorBrush(Color.FromArgb(70, 0, 0, 0)) };
    private readonly List<CoverBox> boxes;
    private int selected = -1;
    private bool resizing, making, dragging;
    private PointD from;
    private CoverBox original;

    public IReadOnlyList<CoverBox> Boxes => boxes;

    public CoverEditor(IReadOnlyList<CoverBox> existing)
    {
        boxes = existing.ToList();
        WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize; AllowsTransparency = true; Background = Brushes.Transparent; ShowInTaskbar = false;
        Topmost = true; WindowStartupLocation = WindowStartupLocation.Manual; Left = 0; Top = 0; Width = 1; Height = 1; Cursor = Cursors.Cross;
        Content = canvas;
        canvas.SizeChanged += (_, _) => Redraw();
        MouseLeftButtonDown += OnDown;
        MouseMove += OnMove;
        MouseLeftButtonUp += (_, _) => { dragging = false; ReleaseMouseCapture(); };
        MouseRightButtonUp += (_, e) => Remove(Hit(At(e)));
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key is Key.Escape or Key.Enter) { e.Handled = true; Close(); }
            else if (e.Key is Key.Delete or Key.Back) { e.Handled = true; Remove(selected); }
        };
    }

    private PointD At(MouseEventArgs e)
    {
        var p = e.GetPosition(canvas);
        return new PointD(p.X / Math.Max(canvas.ActualWidth, 1), p.Y / Math.Max(canvas.ActualHeight, 1));
    }

    private int Hit(PointD p) => boxes.FindLastIndex(b => b.Contains(p));

    private void Remove(int index)
    {
        if (index < 0 || index >= boxes.Count) return;
        boxes.RemoveAt(index);
        selected = -1; dragging = false;
        Redraw();
    }

    private void OnDown(object sender, MouseButtonEventArgs e)
    {
        from = At(e);
        selected = Hit(from);
        making = selected < 0;
        if (!making)
        {
            original = boxes[selected];
            resizing = (original.X + original.W - from.X) * canvas.ActualWidth <= Handle && (original.Y + original.H - from.Y) * canvas.ActualHeight <= Handle;
        }
        dragging = true;
        CaptureMouse();
        Redraw();
    }

    private void OnMove(object sender, MouseEventArgs e)
    {
        if (!dragging) return;
        var p = At(e);
        if (making)
        {
            // A plain click draws nothing.
            if (selected < 0)
            {
                if (Math.Abs(p.X - from.X) * canvas.ActualWidth < 4 && Math.Abs(p.Y - from.Y) * canvas.ActualHeight < 4) return;
                boxes.Add(default);
                selected = boxes.Count - 1;
            }
            boxes[selected] = CoverBox.Between(from, p);
        }
        else boxes[selected] = resizing ? original.ResizedBy(p.X - from.X, p.Y - from.Y) : original.MovedBy(p.X - from.X, p.Y - from.Y);
        Redraw();
    }

    private void Redraw()
    {
        canvas.Children.Clear();
        double w = canvas.ActualWidth, h = canvas.ActualHeight;
        for (var i = 0; i < boxes.Count; i++)
        {
            var b = boxes[i];
            Add(new Rectangle { Width = b.W * w, Height = b.H * h, Fill = Brushes.Black, Stroke = i == selected ? Brushes.DeepSkyBlue : Brushes.White, StrokeThickness = 2 }, b.X * w, b.Y * h);
            Add(new Rectangle { Width = Handle, Height = Handle, Fill = Brushes.White }, (b.X + b.W) * w - Handle, (b.Y + b.H) * h - Handle);
        }
        var help = new TextBlock { Text = "Drag to draw a box. Drag a box to move it, its corner to resize. Right click or Delete removes it. Esc or Enter when done.", Foreground = Brushes.White, Background = Brushes.Black, Padding = new Thickness(12, 6, 12, 6), FontSize = 15 };
        help.Measure(new Size(w, h));
        Add(help, Math.Max(0, (w - help.DesiredSize.Width) / 2), 24);
    }

    private void Add(UIElement element, double x, double y)
    {
        Canvas.SetLeft(element, x);
        Canvas.SetTop(element, y);
        canvas.Children.Add(element);
    }
}
