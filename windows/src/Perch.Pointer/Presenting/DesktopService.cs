using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;

namespace Perch.Pointer.Presenting;

/// <summary>
/// Hide Desktop and Focus Dim. Hide Desktop hides the desktop icons the way Explorer's own View menu does (nothing is moved or deleted, and the wallpaper stays), checks that they really are
/// hidden, looks again every second while on, and always puts them back: on turning off, on exit, and at the next start if Perch was killed (a marker file is left while hidden).
/// Icons the user had already hidden are never shown by Perch. Focus Dim darkens everything except the active window (or the active app's windows) and the taskbar.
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
        keepTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromSeconds(1) };
        keepTimer.Tick += (_, _) => KeepIconsHidden();
        // Perch was killed or crashed last time with the icons hidden: bring them back before anything else.
        try { if (icons.RecoverFromLastRun()) Log.Warn("Hide Desktop: the desktop icons had been left hidden by an earlier run, so they were shown again"); }
        catch (Exception e) { Log.Warn("Could not check for hidden desktop icons: " + e.Message); }
        // A normal exit that skips Dispose still puts them back.
        exitHandler = (_, _) => { try { if (icons.PerchHid) icons.Show(); } catch { } };
        AppDomain.CurrentDomain.ProcessExit += exitHandler;
        dimTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromMilliseconds(80) };
        dimTimer.Tick += (_, _) => UpdateDim(false);
    }

    public void Apply(DesktopSettings s)
    {
        var before = settings;
        settings = s.Clamped();
        if (!DimOn) return;
        // A change between plain dimming and a style with blur needs the dimming windows made again (the frosted layer sits under them).
        if (FocusDimLook.NeedsBlur(before.DimStyle) != FocusDimLook.NeedsBlur(settings.DimStyle)) DropDims();
        UpdateDim(true);
    }

    // ---- Hide Desktop

    private readonly DesktopIconController icons = new(new WindowsDesktopShell(), new FileIconMarker(), m => Log.Info(m));
    private readonly DispatcherTimer keepTimer;
    private readonly EventHandler exitHandler;

    /// <summary>Why the last attempt to hide or show the icons failed (shown on the Desktop page); empty when it did not.</summary>
    public string Problem { get; private set; } = "";

    /// <summary>Hide the icons. Hide Desktop only turns on when they really are hidden afterwards; otherwise the reason is shown and nothing changes.</summary>
    public void HideDesktop()
    {
        if (DesktopHidden) return;
        try
        {
            var r = icons.Hide();
            if (!r.Ok)
            {
                Problem = r.Reason;
                Log.Warn("Hide Desktop: " + r.Reason);
                FlashHud.Show(r.Reason);
                Changed?.Invoke();
                return;
            }
            Problem = "";
            DesktopHidden = true;
            keepTimer.Start();
            Log.Info("Hide Desktop on (" + (r.AlreadyThere ? "the icons were already hidden" : "by " + r.Method) + ")");
        }
        catch (Exception e)
        {
            Log.Error("Hide Desktop failed", e);
            Problem = "Explorer did not hide the icons: " + e.Message;
            FlashHud.Show(Problem);
            RestoreIcons();
        }
        Changed?.Invoke();
    }

    public void ShowDesktop()
    {
        if (!DesktopHidden) return;
        RestoreIcons();
        Log.Info("Hide Desktop off");
        Changed?.Invoke();
    }

    public void ToggleDesktop() { if (DesktopHidden) ShowDesktop(); else HideDesktop(); }

    private void RestoreIcons()
    {
        keepTimer.Stop();
        try
        {
            var r = icons.Show();
            if (!r.Ok) { Problem = r.Reason; FlashHud.Show(r.Reason); }
        }
        catch (Exception e) { Log.Warn("Could not show the desktop icons again: " + e.Message); }
        DesktopHidden = false;
    }

    /// <summary>Explorer makes a new, visible icon layer when it restarts, and anything can show them again: keep them hidden while Hide Desktop is on.</summary>
    private void KeepIconsHidden()
    {
        try
        {
            var r = icons.KeepHidden();
            if (r is { Ok: false }) Log.Warn("Hide Desktop could not keep the icons hidden: " + r.Reason);
        }
        catch (Exception e) { Log.Warn("Hide Desktop could not keep the icons hidden: " + e.Message); }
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
        /// <summary>The frosted layer under the colour layer, for the Blur styles; null for plain Dim, or when Windows would not blur.</summary>
        public DimBlur? Blur;
    }

    /// <summary>Windows refused the blur this time, so Focus Dim only dims until it is switched off and on again.</summary>
    private bool blurBroken;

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
        blurBroken = false;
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
        foreach (var d in dims.Values)
        {
            try { d.Window.CloseQuietly(); } catch { }
            try { d.Blur?.Dispose(); } catch { }
        }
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
            var signature = string.Join('|', holes.Select(h => $"{h.X:0},{h.Y:0},{h.W:0},{h.H:0}")) + $"/{settings.DimStrength:0.00}/{colour}/{show}/{settings.DimStyle}/{settings.DimBlurRadius:0}";
            if (!force && d.Signature == signature) continue;
            d.Signature = signature;
            DrawDim(d, holes, colour, show);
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
        // The frosted layer is made first so the colour layer is above it.
        var blur = MakeBlur(m);
        var window = new OverlayWindow(m, excludeFromCapture: false);
        var shade = new System.Windows.Shapes.Path { IsHitTestVisible = false };
        window.Surface.Children.Add(shade);
        window.Present();
        // The frosted windows sit directly under this colour window, however many of them the bright windows need.
        if (blur != null) blur.Above = window.Hwnd;
        var d = new DimSurface { Window = window, Shade = shade, Blur = blur };
        dims[index] = d;
        return d;
    }

    /// <summary>The frosted layer for one monitor, or null for plain Dim, or when Windows would not blur (then Focus Dim only dims, and says so once in the log).</summary>
    private DimBlur? MakeBlur(MonitorInfo m)
    {
        if (!FocusDimLook.NeedsBlur(settings.DimStyle) || blurBroken) return null;
        DimBlur? blur = null;
        try
        {
            blur = new DimBlur(m);
            if (blur.Works) return blur;
            Log.Info("Focus Dim: Windows would not blur the screen here, so it only dims");
        }
        catch (Exception e) { Log.Warn("Focus Dim: the blur could not be made, so it only dims: " + e.Message); }
        blurBroken = true;
        try { blur?.Dispose(); } catch { /* it never showed */ }
        return null;
    }

    private void DrawDim(DimSurface d, List<(double X, double Y, double W, double H)> holes, Color colour, bool show)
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
        var look = FocusDimLook.For(settings.DimStyle, settings.DimStrength, settings.DimBlurRadius, d.Blur != null);
        d.Shade.Opacity = look.TintOpacity;
        // The frosted layer is made of rectangles that leave the bright windows alone (and is not there at all while nothing is dimmed).
        d.Blur?.Cut(show ? holes : null);
        d.Blur?.SetShown(look.BlurOpacity);
    }

    /// <summary>The screens changed: the icons stay hidden (checked again), and dimming made for the old layout is thrown away and made again.</summary>
    public void ScreensChanged()
    {
        if (DesktopHidden) KeepIconsHidden();
        if (DimOn) { DropDims(); UpdateDim(true); }
    }

    public void Dispose()
    {
        dimTimer.Stop(); keepTimer.Stop(); glideTimer?.Stop();
        AppDomain.CurrentDomain.ProcessExit -= exitHandler;
        if (DesktopHidden) RestoreIcons();
        DropDims();
        DimOn = false;
    }
}
