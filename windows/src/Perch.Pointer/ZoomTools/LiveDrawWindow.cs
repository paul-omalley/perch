using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Pointer.Core;

namespace Perch.Pointer.ZoomTools;

/// <summary>
/// Live draw: a transparent topmost window over one display. In Draw it takes the mouse and, while it has the focus, the keys. In click-through every click
/// goes to the app underneath and the ink stays. It is deliberately not left out of screen captures: the audience has to see it.
/// </summary>
internal sealed class LiveDrawWindow : Window
{
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);

    private sealed class Surface(Action<DrawingContext> paint) : FrameworkElement
    {
        protected override void OnRender(DrawingContext dc) => paint(dc);
    }

    // Alpha 1: not visible, but Windows gives a layered window the mouse only where it is not fully transparent.
    private static readonly Brush HitBrush = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0));

    private readonly MonitorInfo display;
    private readonly IntPtr hwnd;
    private readonly LiveInk ink = new();
    private readonly PenState pen;
    private readonly Surface surface;
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(33) };
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private IntPtr previous;
    private bool stamping, tabHeld, closing;
    private bool? laserSetting;

    public LiveDrawMode Mode { get; private set; } = LiveDrawMode.Off;
    public Action<string>? Say { get; set; }
    public event Action? ModeChanged;

    public LiveDrawWindow(MonitorInfo display, ZoomToolsSettings settings)
    {
        this.display = display;
        pen = new PenState(settings);
        Apply(settings);
        WindowStyle = WindowStyle.None; ResizeMode = ResizeMode.NoResize; AllowsTransparency = true; ShowInTaskbar = false; Topmost = true;
        ShowActivated = false; Focusable = true;
        Background = Brushes.Transparent;
        WindowStartupLocation = WindowStartupLocation.Manual; Left = 0; Top = 0; Width = 1; Height = 1;
        surface = new Surface(Paint);
        Content = surface;
        hwnd = new WindowInteropHelper(this).EnsureHandle();
        SetStyles(through: true);
        timer.Tick += (_, _) => { var had = ink.HasLaserInk; ink.Expire(Now); if (had) surface.InvalidateVisual(); else timer.Stop(); };
        PreviewKeyDown += OnKey;
        PreviewKeyUp += (_, e) => { if (e.Key == Key.Tab) { tabHeld = false; e.Handled = true; } };
        MouseLeftButtonDown += OnDown;
        MouseMove += OnMove;
        MouseLeftButtonUp += (_, _) => Finish();
        LostMouseCapture += (_, _) => Finish();
        MouseRightButtonUp += (_, e) => { e.Handled = true; Close(); };
        MouseWheel += (_, e) => { if ((Keyboard.Modifiers & ModifierKeys.Alt) != 0) StepWidth(Math.Sign(e.Delta)); };
        // Alt+Tab or a click on another display: stop holding the mouse, keep the ink.
        Deactivated += (_, _) => { if (!closing && Mode == LiveDrawMode.Draw) SetMode(LiveDrawMode.ClickThrough, returnFocus: false); };
        Closing += (_, _) => { closing = true; timer.Stop(); };
        Closed += (_, _) => GiveFocusBack();
    }

    private double Now => clock.Elapsed.TotalSeconds;

    /// <summary>New settings while it is up: they apply from the next stroke.</summary>
    public void Apply(ZoomToolsSettings s)
    {
        // Only a changed setting overrides what L has done since.
        if (laserSetting != s.LiveLaser) ink.Laser = s.LiveLaser;
        laserSetting = s.LiveLaser;
        ink.LaserSeconds = s.LaserSeconds;
    }

    public void Present()
    {
        Show();
        PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, display.X, display.Y, display.Width, display.Height, PointerNative.SWP_NOACTIVATE | PointerNative.SWP_SHOWWINDOW);
        SetMode(LiveDrawMode.Draw);
    }

    private void SetStyles(bool through)
    {
        var style = PointerNative.GetWindowLong(hwnd, PointerNative.GWL_EXSTYLE) | PointerNative.WS_EX_TOOLWINDOW;
        var block = PointerNative.WS_EX_TRANSPARENT | PointerNative.WS_EX_NOACTIVATE;
        PointerNative.SetWindowLong(hwnd, PointerNative.GWL_EXSTYLE, through ? style | block : style & ~block);
    }

    public void SetMode(LiveDrawMode mode, bool returnFocus = true)
    {
        if (closing || mode == Mode) return;
        if (mode == LiveDrawMode.Off) { Close(); return; }
        var first = Mode == LiveDrawMode.Off;
        Mode = mode;
        if (mode == LiveDrawMode.Draw)
        {
            var front = GetForegroundWindow();
            if (front != hwnd) previous = front;
            SetStyles(through: false);
            Background = HitBrush;
            Cursor = Cursors.Pen;
            PointerNative.SetWindowPos(hwnd, PointerNative.HWND_TOPMOST, display.X, display.Y, display.Width, display.Height, PointerNative.SWP_SHOWWINDOW);
            Activate();
            SetForegroundWindow(hwnd);
            Focus();
            Say?.Invoke("Live draw: Space clicks through, L laser, N steps, Esc ends");
        }
        else
        {
            Finish();
            tabHeld = false;
            SetStyles(through: true);
            Background = Brushes.Transparent;
            if (returnFocus) GiveFocusBack();
            if (!first) Say?.Invoke("Click-through: use the shortcut or the tray to draw again");
        }
        surface.InvalidateVisual();
        ModeChanged?.Invoke();
    }

    private void GiveFocusBack()
    {
        if (previous != IntPtr.Zero && GetForegroundWindow() == hwnd) SetForegroundWindow(previous);
    }

    // ---- input

    /// <summary>The pointer in physical pixels from the display's top left.</summary>
    private PointD At(MouseEventArgs e)
    {
        var p = e.GetPosition(surface);
        var dpi = VisualTreeHelper.GetDpi(this);
        return new PointD(p.X * dpi.DpiScaleX, p.Y * dpi.DpiScaleY);
    }

    private StrokeKind Kind() =>
        ShapeBuilder.KindFor((Keyboard.Modifiers & ModifierKeys.Shift) != 0, (Keyboard.Modifiers & ModifierKeys.Control) != 0, tabHeld);

    private void OnDown(object sender, MouseButtonEventArgs e)
    {
        e.Handled = true;
        if (stamping) ink.Stamp(At(e), pen.Colour);
        else { ink.Begin(At(e), pen, Kind()); CaptureMouse(); }
        surface.InvalidateVisual();
    }

    private void OnMove(object sender, MouseEventArgs e)
    {
        if (!ink.IsDrawing) return;
        ink.SetKind(Kind());
        ink.Move(At(e));
        surface.InvalidateVisual();
    }

    private void Finish()
    {
        if (!ink.IsDrawing) return;
        ink.End(Now);
        if (IsMouseCaptured) ReleaseMouseCapture();
        if (ink.HasLaserInk) timer.Start();
        surface.InvalidateVisual();
    }

    private void StepWidth(int direction) { pen.StepWidth(direction); Say?.Invoke($"Pen {pen.Width:0} px"); }

    private void OnKey(object sender, KeyEventArgs e)
    {
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        var control = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
        var shift = (Keyboard.Modifiers & ModifierKeys.Shift) != 0;
        var alt = (Keyboard.Modifiers & ModifierKeys.Alt) != 0;
        if (key == Key.Tab) { tabHeld = true; e.Handled = true; return; }
        if (key is Key.LeftAlt or Key.RightAlt or Key.F10) { e.Handled = true; return; }      // never let Alt open the window menu
        switch (LiveKeyMap.For(key.ToString(), control, shift, alt, out var command))
        {
            case LiveKey.Leave: Close(); break;
            case LiveKey.ClickThrough: SetMode(LiveDrawMode.ClickThrough); break;
            case LiveKey.ToggleLaser: ink.Laser = !ink.Laser; Say?.Invoke(ink.Laser ? "Laser ink on" : "Laser ink off"); break;
            case LiveKey.ToggleStamp: stamping = !stamping; Say?.Invoke(stamping ? $"Step stamps (next is {ink.NextStamp})" : "Pen"); break;
            case LiveKey.Draw:
                switch (command.Kind)
                {
                    case DrawCommandKind.Colour: pen.Colour = command.Colour!; pen.Highlighter = command.Highlighter; break;
                    case DrawCommandKind.WidthDown: StepWidth(-1); break;
                    case DrawCommandKind.WidthUp: StepWidth(1); break;
                    case DrawCommandKind.EraseAll: ink.EraseAll(); break;
                    case DrawCommandKind.Undo:
                        ink.Expire(Now);                       // never bring back ink whose time has passed
                        ink.Undo();
                        if (ink.HasLaserInk) timer.Start();
                        break;
                }
                break;
            default: return;
        }
        e.Handled = true;
        surface.InvalidateVisual();
    }

    // ---- painting, in physical pixels

    private void Paint(DrawingContext dc)
    {
        var dpi = VisualTreeHelper.GetDpi(this);
        dc.PushTransform(new ScaleTransform(1 / dpi.DpiScaleX, 1 / dpi.DpiScaleY));
        var now = Now;
        foreach (var item in ink.Items)
        {
            dc.PushOpacity(LiveInk.Opacity(item, now));
            if (item.Stroke is { } stroke) ZoomOverlayWindow.PaintStroke(dc, stroke);
            else if (item.Stamp is { } stamp) PaintStamp(dc, stamp, dpi.PixelsPerDip);
            dc.Pop();
        }
        if (ink.Preview() is { } live) ZoomOverlayWindow.PaintStroke(dc, live);
        // A thin frame says the mouse is being taken.
        if (Mode == LiveDrawMode.Draw)
            dc.DrawRectangle(null, new Pen(ZoomOverlayWindow.BrushOf(pen.Colour, 0.8), 3), new Rect(1.5, 1.5, display.Width - 3, display.Height - 3));
        dc.Pop();
    }

    private void PaintStamp(DrawingContext dc, StepStamp stamp, double pixelsPerDip)
    {
        var radius = LiveInk.StampRadius * Math.Max(display.Scale, 0.5);
        var at = new Point(stamp.At.X, stamp.At.Y);
        dc.DrawEllipse(ZoomOverlayWindow.BrushOf(stamp.Colour), new Pen(Brushes.White, radius / 9), at, radius, radius);
        var c = stamp.Colour;
        var ink = 0.299 * c.R + 0.587 * c.G + 0.114 * c.B > 0.6 ? Brushes.Black : Brushes.White;
        var text = new FormattedText(stamp.Number.ToString(CultureInfo.InvariantCulture), CultureInfo.InvariantCulture, FlowDirection.LeftToRight,
            new Typeface("Segoe UI Semibold"), radius * 1.1, ink, pixelsPerDip);
        dc.DrawText(text, new Point(at.X - text.Width / 2, at.Y - text.Height / 2));
    }
}
