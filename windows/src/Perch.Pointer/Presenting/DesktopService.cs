using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;

namespace Perch.Pointer.Presenting;

/// <summary>
/// Hide Desktop and Focus Dim. Hide Desktop puts the wallpaper over the desktop icons (a window just above the desktop and below every other window,
/// so nothing is moved and Explorer is not touched). Focus Dim darkens everything except the active window (or the active app's windows) and the taskbar.
/// Neither is on when Perch starts.
/// </summary>
internal sealed class DesktopService : IDisposable
{
    private readonly Dispatcher ui;
    private readonly Func<IReadOnlyList<MonitorInfo>> monitors;
    private readonly Func<IReadOnlyList<RectD>> extraBright;
    private DesktopSettings settings = new();

    public bool DesktopHidden { get; private set; }
    public bool DimOn { get; private set; }
    public event Action? Changed;

    public DesktopService(Dispatcher ui, Func<IReadOnlyList<MonitorInfo>> monitors, Func<IReadOnlyList<RectD>> extraBright)
    {
        this.ui = ui; this.monitors = monitors; this.extraBright = extraBright;
        coverTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromSeconds(1) };
        coverTimer.Tick += (_, _) => KeepCoversInPlace();
        dimTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromMilliseconds(80) };
        dimTimer.Tick += (_, _) => UpdateDim(false);
    }

    public void Apply(DesktopSettings s)
    {
        settings = s.Clamped();
        if (DimOn) UpdateDim(true);
    }

    // ---- Hide Desktop

    private sealed class Cover
    {
        public required Window Window;
        public required IntPtr Hwnd;
        public required MonitorInfo Monitor;
    }

    private readonly List<Cover> covers = new();
    private readonly DispatcherTimer coverTimer;

    public void HideDesktop()
    {
        if (DesktopHidden) return;
        try
        {
            var list = monitors();
            if (list.Count == 0) { Log.Warn("Hide Desktop: Windows would not list the monitors"); return; }
            var picture = WallpaperPicture.Load();
            foreach (var m in list) covers.Add(MakeCover(m, picture, list));
            DesktopHidden = true;
            coverTimer.Start();
            KeepCoversInPlace();
            Log.Info("Hide Desktop on");
        }
        catch (Exception e)
        {
            Log.Error("Hide Desktop failed", e);
            DropCovers();
        }
        Changed?.Invoke();
    }

    public void ShowDesktop()
    {
        if (!DesktopHidden) return;
        DropCovers();
        Log.Info("Hide Desktop off");
        Changed?.Invoke();
    }

    public void ToggleDesktop() { if (DesktopHidden) ShowDesktop(); else HideDesktop(); }

    private void DropCovers()
    {
        coverTimer.Stop();
        foreach (var c in covers) { try { c.Window.Close(); } catch (Exception e) { Log.Warn("Could not close a wallpaper cover: " + e.Message); } }
        covers.Clear();
        DesktopHidden = false;
    }

    private static Cover MakeCover(MonitorInfo m, WallpaperPicture picture, IReadOnlyList<MonitorInfo> all)
    {
        var window = new Window
        {
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false, ShowActivated = false, Focusable = false,
            Background = new SolidColorBrush(picture.Background), WindowStartupLocation = WindowStartupLocation.Manual, Left = 0, Top = 0, Width = 1, Height = 1,
        };
        var hwnd = new WindowInteropHelper(window).EnsureHandle();
        var ex = PresentingNative.GetWindowLong(hwnd, PresentingNative.GWL_EXSTYLE);
        PointerNative.SetWindowLong(hwnd, PresentingNative.GWL_EXSTYLE, ex | PresentingNative.WS_EX_NOACTIVATE | PresentingNative.WS_EX_TOOLWINDOW);
        window.Show();
        PointerNative.SetWindowPos(hwnd, PresentingNative.IconWindow(), m.X, m.Y, m.Width, m.Height, PresentingNative.SWP_NOACTIVATE | PresentingNative.SWP_SHOWWINDOW);
        var dpi = VisualTreeHelper.GetDpi(window);
        var inv = dpi.DpiScaleX > 0 ? 1.0 / dpi.DpiScaleX : 1.0 / Math.Max(m.Scale, 0.5);
        // Everything is laid out in physical pixels on a canvas that is scaled down to the window's units.
        var canvas = new Canvas { Width = m.Width, Height = m.Height, ClipToBounds = true, RenderTransform = new ScaleTransform(inv, inv) };
        picture.DrawOn(canvas, m, all);
        window.Content = new Grid { Children = { canvas }, ClipToBounds = true };
        return new Cover { Window = window, Hwnd = hwnd, Monitor = m };
    }

    /// <summary>Keep each cover just above the desktop and below every other window (Windows moves the desktop about when Explorer restarts).</summary>
    private void KeepCoversInPlace()
    {
        var desktop = PresentingNative.IconWindow();
        if (desktop == IntPtr.Zero) return;
        foreach (var c in covers)
            PointerNative.SetWindowPos(c.Hwnd, desktop, 0, 0, 0, 0, PresentingNative.SWP_NOMOVE | PresentingNative.SWP_NOSIZE | PresentingNative.SWP_NOACTIVATE);
    }

    // ---- Focus Dim

    /// <summary>A bright rectangle in screen pixels.</summary>
    private readonly record struct Hole(double X, double Y, double W, double H)
    {
        public static Hole Lerp(Hole a, Hole b, double t) => new(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t, a.W + (b.W - a.W) * t, a.H + (b.H - a.H) * t);
        public Hole Collapsed() => new(X + W / 2, Y + H / 2, 0, 0);
    }

    private sealed class DimSurface
    {
        public required OverlayWindow Window;
        public required System.Windows.Shapes.Path Shade;
        public string Signature = "";
        public bool Visible;
    }

    private readonly Dictionary<int, DimSurface> dims = new();
    private readonly DispatcherTimer dimTimer;

    // Focus Dim follows the window that has held the focus for the settle time, then moves the bright area over to it.
    private readonly DimFollower follower = new();
    private readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
    private List<long> committed = new();                 // the windows kept bright now
    private List<Hole> shown = new();                     // where their bright rectangles are drawn (they glide to the new ones)
    private List<Hole> glideFrom = new(), glideTo = new();
    private double glideStart, glideLength;
    private bool gliding;
    private DispatcherTimer? glideTimer;

    public void DimOnNow()
    {
        if (DimOn) return;
        DimOn = true;
        follower.Reset(); committed = new(); shown = new(); gliding = false;
        dimTimer.Start();
        UpdateDim(true);
        Log.Info("Focus Dim on");
        Changed?.Invoke();
    }

    public void DimOff()
    {
        if (!DimOn) return;
        DimOn = false;
        dimTimer.Stop();
        StopGlide();
        DropDims();
        Log.Info("Focus Dim off");
        Changed?.Invoke();
    }

    public void ToggleDim() { if (DimOn) DimOff(); else DimOnNow(); }

    private void DropDims()
    {
        foreach (var d in dims.Values) { try { d.Window.CloseQuietly(); } catch { } }
        dims.Clear();
    }

    /// <summary>The windows on screen, front to back, as the rules want them: only ordinary, visible windows, with the active one first.</summary>
    private static (List<(ScreenWindow Window, RECT Bounds)> Windows, int FrontPid, IntPtr Front) WindowsOnScreen()
    {
        var list = new List<(ScreenWindow, RECT)>();
        var front = PresentingNative.GetForegroundWindow();
        var frontClass = front == IntPtr.Zero ? "" : PresentingNative.ClassOf(front);
        var frontPid = front == IntPtr.Zero || PresentingNative.IsShellClass(frontClass) ? -1 : PresentingNative.PidOf(front);
        PresentingNative.EnumWindows((h, _) =>
        {
            try
            {
                if (!PresentingNative.IsWindowVisible(h) || PresentingNative.IsIconic(h) || PresentingNative.IsCloaked(h)) return true;
                if ((PresentingNative.GetWindowLong(h, PresentingNative.GWL_EXSTYLE) & PresentingNative.WS_EX_TOOLWINDOW) != 0 && h != front) return true;
                if (PresentingNative.IsShellClass(PresentingNative.ClassOf(h))) return true;
                if (PresentingNative.VisibleBounds(h) is not { } r) return true;
                list.Add((new ScreenWindow(h.ToInt64(), PresentingNative.PidOf(h), 0), r));
            }
            catch { /* a window that went away while we looked */ }
            return true;
        }, IntPtr.Zero);
        // The window with the keyboard comes first, so the active-window rule keeps that one bright.
        var at = list.FindIndex(w => w.Item1.Number == front.ToInt64());
        if (at > 0) { var w = list[at]; list.RemoveAt(at); list.Insert(0, w); }
        return (list, frontPid, front);
    }

    /// <summary>Is the window with the focus a system prompt or a helper (a credential or consent prompt, a flyout, a launcher) that should not move the dimming?</summary>
    private static bool IsTransientForeground(IntPtr front)
    {
        if (front == IntPtr.Zero) return false;
        try
        {
            var pid = PresentingNative.PidOf(front);
            if (pid == Environment.ProcessId) return false;
            return FocusDimRules.IsTransientWindow(PresentingNative.ProcessNameOf(pid), PresentingNative.ClassOf(front), PresentingNative.IsOwnerlessToolWindow(front));
        }
        catch { return false; }
    }

    private void UpdateDim(bool force)
    {
        try
        {
            var list = monitors();
            if (list.Count == 0) return;
            if (dims.Count != list.Count) { DropDims(); }
            var (windows, frontPid, front) = WindowsOnScreen();
            var byNumber = windows.ToDictionary(w => w.Window.Number, w => w.Bounds);
            var transient = settings.DimIgnoreSystemPrompts && IsTransientForeground(front);

            // The window kept bright went away (closed or minimised): the next one is shown at once.
            if (follower.Current is { } gone && !byNumber.ContainsKey(gone)) follower.Reset();

            if (!transient)
            {
                var bright = FocusDimRules.Bright(settings.DimMode, windows.Select(w => w.Window).ToList(), frontPid);
                long? candidate = bright.Count > 0 ? bright[0].Number : null;
                var action = follower.Update(candidate, clock.Elapsed.TotalSeconds, settings.DimSettleSeconds);
                var numbers = bright.Select(b => b.Number).ToList();
                if (action.Commit)
                {
                    var from = shown.Count > 0 && committed.Count > 0 ? new List<Hole>(shown) : null;
                    committed = numbers;
                    var to = HolesOf(committed, byNumber);
                    if (from != null && to.Count > 0 && settings.DimAnimates && !force) StartGlide(from, to);
                    else { StopGlide(); shown = to; }
                }
                else if (candidate == follower.Current) committed = numbers;     // the same window, so its run of windows may have changed: follow that now
            }

            var target = HolesOf(committed, byNumber);
            if (gliding) glideTo = target;
            else shown = target;
            Redraw(list, force);
        }
        catch (Exception e) { Log.Warn("Focus Dim could not update: " + e.Message); }
    }

    private static List<Hole> HolesOf(List<long> numbers, Dictionary<long, RECT> byNumber)
    {
        var holes = new List<Hole>();
        foreach (var n in numbers)
            if (byNumber.TryGetValue(n, out var r)) holes.Add(new Hole(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top));
        return holes;
    }

    /// <summary>Draw the shade on every monitor: the bright windows (where they are now, part way through a glide), the taskbars and Perch's own windows.</summary>
    private void Redraw(IReadOnlyList<MonitorInfo> list, bool force)
    {
        var holes = new List<(double X, double Y, double W, double H)>();
        foreach (var h in shown) holes.Add((h.X, h.Y, h.W, h.H));
        // A system prompt that has the focus is kept bright so it can be read, without moving the dimming to it.
        if (settings.DimIgnoreSystemPrompts && PresentingNative.GetForegroundWindow() is var fg && IsTransientForeground(fg) && PresentingNative.VisibleBounds(fg) is { } pr)
            holes.Add((pr.Left, pr.Top, pr.Right - pr.Left, pr.Bottom - pr.Top));
        // The taskbar and Perch's own floating windows are never dimmed.
        foreach (var t in PresentingNative.Taskbars()) holes.Add((t.Left, t.Top, t.Right - t.Left, t.Bottom - t.Top));
        foreach (var e in extraBright()) holes.Add((e.X, e.Y, e.Width, e.Height));
        var show = committed.Count > 0 && shown.Count > 0;
        var colour = Color.FromRgb(Byte(settings.DimColor.R), Byte(settings.DimColor.G), Byte(settings.DimColor.B));
        for (var i = 0; i < list.Count; i++)
        {
            if (!dims.TryGetValue(i, out var d)) d = MakeDim(i, list[i]);
            var signature = string.Join('|', holes.Select(h => $"{h.X:0},{h.Y:0},{h.W:0},{h.H:0}")) + $"/{settings.DimStrength:0.00}/{colour}/{show}";
            if (!force && d.Signature == signature) continue;
            d.Signature = signature;
            DrawDim(d, holes, colour);
            var fade = settings.DimAnimates ? Math.Min(settings.DimFadeSeconds, 0.35) : 0;
            if (show != d.Visible) { d.Visible = show; d.Window.FadeTo(show ? 1 : 0, fade); }
            else if (force) d.Window.FadeTo(show ? 1 : 0, 0);
        }
    }

    // ---- the glide: the bright area moves from the old window to the new one instead of jumping

    private void StartGlide(List<Hole> from, List<Hole> to)
    {
        // Windows that are new or gone grow or shrink from their middle, so every rectangle has a partner.
        var n = Math.Max(from.Count, to.Count);
        glideFrom = new List<Hole>(); glideTo = new List<Hole>();
        for (var i = 0; i < n; i++)
        {
            var a = i < from.Count ? from[i] : (Hole?)null;
            var b = i < to.Count ? to[i] : (Hole?)null;
            glideFrom.Add(a ?? b!.Value.Collapsed());
            glideTo.Add(b ?? a!.Value.Collapsed());
        }
        glideStart = clock.Elapsed.TotalSeconds;
        glideLength = Math.Max(settings.DimFadeSeconds, 0.05);
        gliding = true;
        shown = new List<Hole>(glideFrom);
        glideTimer ??= new DispatcherTimer(DispatcherPriority.Render, ui) { Interval = TimeSpan.FromMilliseconds(16) };
        glideTimer.Tick -= GlideTick;
        glideTimer.Tick += GlideTick;
        glideTimer.Start();
    }

    private void GlideTick(object? sender, EventArgs e)
    {
        if (!gliding || !DimOn) { StopGlide(); return; }
        var t = Math.Clamp((clock.Elapsed.TotalSeconds - glideStart) / glideLength, 0, 1);
        var eased = t * t * (3 - 2 * t);                                       // slow at both ends
        var frame = new List<Hole>();
        for (var i = 0; i < glideTo.Count; i++) frame.Add(Hole.Lerp(i < glideFrom.Count ? glideFrom[i] : glideTo[i], glideTo[i], eased));
        shown = frame;
        try { Redraw(monitors(), false); } catch (Exception ex) { Log.Warn("Focus Dim could not move: " + ex.Message); }
        if (t >= 1)
        {
            gliding = false;
            shown = glideTo.Where(h => h.W > 0 && h.H > 0).ToList();
            StopGlide();
        }
    }

    private void StopGlide()
    {
        gliding = false;
        glideTimer?.Stop();
    }

    private static byte Byte(double v) => (byte)Math.Round(Math.Clamp(v, 0, 1) * 255);

    private DimSurface MakeDim(int index, MonitorInfo m)
    {
        var window = new OverlayWindow(m, excludeFromCapture: false);
        var shade = new System.Windows.Shapes.Path { IsHitTestVisible = false };
        window.Surface.Children.Add(shade);
        window.Present();
        var d = new DimSurface { Window = window, Shade = shade };
        dims[index] = d;
        return d;
    }

    private void DrawDim(DimSurface d, List<(double X, double Y, double W, double H)> holes, Color colour)
    {
        var w = d.Window;
        var m = w.Monitor;
        var full = new RectangleGeometry(new Rect(0, 0, w.Surface.Width, w.Surface.Height));
        System.Windows.Media.Geometry? cut = null;
        foreach (var h in holes)
        {
            var topLeft = w.ToSurface(new PointD(h.X, h.Y));
            var rect = new Rect(topLeft, new Size(h.W * w.Inv, h.H * w.Inv));
            rect.Intersect(new Rect(0, 0, w.Surface.Width, w.Surface.Height));
            if (rect.IsEmpty || rect.Width < 1 || rect.Height < 1) continue;
            System.Windows.Media.Geometry hole = new RectangleGeometry(rect);
            cut = cut == null ? hole : new CombinedGeometry(GeometryCombineMode.Union, cut, hole);
        }
        d.Shade.Data = cut == null ? full : new CombinedGeometry(GeometryCombineMode.Exclude, full, cut);
        d.Shade.Fill = new SolidColorBrush(colour);
        d.Shade.Opacity = settings.DimStrength;
    }

    /// <summary>The screens changed: covers and dimming made for the old layout are thrown away and made again.</summary>
    public void ScreensChanged()
    {
        var hidden = DesktopHidden;
        if (hidden) { DropCovers(); HideDesktop(); }
        if (DimOn) { DropDims(); UpdateDim(true); }
    }

    public void Dispose()
    {
        dimTimer.Stop(); coverTimer.Stop(); glideTimer?.Stop();
        DropCovers(); DropDims();
        DimOn = false;
    }
}

/// <summary>The wallpaper as Windows has it: the picture (or a solid colour), how it is fitted, and the drawing of it for one monitor.</summary>
internal sealed class WallpaperPicture
{
    private BitmapSource? image;
    private WallpaperFit fit = WallpaperFit.Fill;
    public Color Background { get; private set; } = Colors.Black;

    public static WallpaperPicture Load()
    {
        var p = new WallpaperPicture();
        try
        {
            using var desktop = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop");
            var style = int.TryParse(desktop?.GetValue("WallpaperStyle") as string, out var s) ? s : 10;
            var tile = (desktop?.GetValue("TileWallpaper") as string) == "1";
            p.fit = WallpaperLayout.From(style, tile);
            using var colours = Registry.CurrentUser.OpenSubKey(@"Control Panel\Colors");
            var parts = (colours?.GetValue("Background") as string)?.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (parts is { Length: 3 } && byte.TryParse(parts[0], out var r) && byte.TryParse(parts[1], out var g) && byte.TryParse(parts[2], out var b)) p.Background = Color.FromRgb(r, g, b);
        }
        catch (Exception e) { Log.Warn("Could not read the wallpaper settings: " + e.Message); }

        var path = PresentingNative.WallpaperPath();
        if (string.IsNullOrWhiteSpace(path) || !File.Exists(path))
            path = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Themes\TranscodedWallpaper");
        if (File.Exists(path))
        {
            try
            {
                var bmp = new BitmapImage();
                bmp.BeginInit();
                bmp.UriSource = new Uri(path);
                bmp.CacheOption = BitmapCacheOption.OnLoad;
                bmp.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
                bmp.EndInit();
                bmp.Freeze();
                p.image = bmp;
            }
            catch (Exception e) { Log.Warn("Could not read the wallpaper picture: " + e.Message); }
        }
        return p;
    }

    /// <summary>Draw it for one monitor on a canvas of that monitor's physical pixels.</summary>
    public void DrawOn(Canvas canvas, MonitorInfo m, IReadOnlyList<MonitorInfo> all)
    {
        canvas.Background = new SolidColorBrush(Background);
        if (image == null) return;
        double iw = image.PixelWidth, ih = image.PixelHeight;
        if (fit == WallpaperFit.Tile)
        {
            canvas.Background = new ImageBrush(image) { TileMode = TileMode.Tile, Viewport = new Rect(0, 0, iw, ih), ViewportUnits = BrushMappingMode.Absolute, Stretch = Stretch.Fill };
            return;
        }
        double ox = 0, oy = 0, tw = m.Width, th = m.Height;
        if (fit == WallpaperFit.Span && all.Count > 1)
        {
            // One picture across every monitor: this monitor shows its own part of it.
            var left = all.Min(a => a.X); var top = all.Min(a => a.Y);
            tw = all.Max(a => a.X + a.Width) - left; th = all.Max(a => a.Y + a.Height) - top;
            ox = left - m.X; oy = top - m.Y;
        }
        var (x, y, w, h) = WallpaperLayout.Place(fit, iw, ih, tw, th);
        var picture = new System.Windows.Controls.Image { Source = image, Width = w, Height = h, Stretch = Stretch.Fill };
        RenderOptions.SetBitmapScalingMode(picture, BitmapScalingMode.HighQuality);
        Canvas.SetLeft(picture, ox + x); Canvas.SetTop(picture, oy + y);
        canvas.Children.Add(picture);
    }
}
