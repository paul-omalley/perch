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
/// Both come back at the next start if they were on, unless "Turn back on when Perch starts" is off.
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
        // A change between plain dimming and a style with blur needs the dimming windows made again (the frosted windows go under the tint ones).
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
    //
    // How it keeps up with a window. The bright window is followed with Windows's own window events (WinEventHooks): the foreground window changing, a window
    // being dragged or sized, moving or resizing, closing, minimising. Every event asks for an update, and UpdateThrottle turns a flood of them into at most one
    // batch per ~8 ms. The batch itself is cheap: DimLayers moves a handful of plain windows with one DeferWindowPos call and repaints nothing. While the user is
    // dragging or sizing the active window the bright area is that window's live frame, one to one, with no glide; the glide (Fade between windows) is only for
    // focus moving to another window on the same monitors. The 80 ms timer stays as a safety net for what no event reports (a window opening, the order of windows).

    /// <summary>A bright rectangle in screen pixels.</summary>
    private readonly record struct Hole(double X, double Y, double W, double H)
    {
        public static Hole Lerp(Hole a, Hole b, double t) => new(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t, a.W + (b.W - a.W) * t, a.H + (b.H - a.H) * t);
        public Hole Collapsed() => new(X + W / 2, Y + H / 2, 0, 0);
        public (double X, double Y, double W, double H) Tuple => (X, Y, W, H);
    }

    /// <summary>The dimming windows of every monitor (tint, and frost for the Blur styles); null while Focus Dim is off.</summary>
    private DimLayers? layers;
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

    private WinEventHooks? hooks;
    private readonly UpdateThrottle throttle = new();
    private DispatcherTimer? throttleTimer;
    private bool pendingFull;
    private readonly BatchStats stats = new();
    private Dictionary<long, RECT> lastBounds = new();    // the bounds of every window at the last full look, kept up to date for the bright ones by the events
    private IntPtr dragWindow;                            // the window the user is dragging or sizing now (between the start and end events)
    private double lastMoveEvent = double.NegativeInfinity;

    /// <summary>True while the user is dragging or sizing a window (it stops counting a second after the last event, in case the end event is missed).</summary>
    private bool UserIsMoving => dragWindow != IntPtr.Zero && clock.Elapsed.TotalSeconds - lastMoveEvent < 1.0;

    public void DimOnNow()
    {
        if (DimOn) return;
        DimOn = true;
        follower.Reset(); committed = new(); shown = new(); gliding = false;
        StartFollowing();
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
        StopFollowing();
        StopGlide();
        DropDims();
        Log.Info("Focus Dim off");
        Changed?.Invoke();
    }

    public void ToggleDim() { if (DimOn) DimOff(); else DimOnNow(); }

    private void DropDims()
    {
        try { layers?.Dispose(); } catch { /* the windows are going anyway */ }
        layers = null;
    }

    // ---- following the window with events

    private void StartFollowing()
    {
        StopFollowing();
        try
        {
            hooks = new WinEventHooks(OnWinEvent);
            var ok = hooks.Start();
            // With events the timer is only a safety net; without them it has to keep up on its own.
            dimTimer.Interval = TimeSpan.FromMilliseconds(ok ? 80 : 33);
            if (!ok) Log.Warn("Focus Dim: the window events are not available, so it follows by polling and will be less smooth");
        }
        catch (Exception e)
        {
            Log.Warn("Focus Dim: could not follow the window with events, so it polls: " + e.Message);
            dimTimer.Interval = TimeSpan.FromMilliseconds(33);
        }
    }

    private void StopFollowing()
    {
        try { hooks?.Dispose(); } catch { /* the process is ending */ }
        hooks = null;
        throttleTimer?.Stop();
        throttle.Reset();
        pendingFull = false;
        dragWindow = IntPtr.Zero;
    }

    private bool IsBright(IntPtr hwnd) => hwnd != IntPtr.Zero && committed.Contains(hwnd.ToInt64());

    private void OnWinEvent(uint eventType, IntPtr hwnd, int idObject, int idChild)
    {
        if (!DimOn) return;
        var now = clock.Elapsed.TotalSeconds;
        switch (eventType)
        {
            case WinEventHooks.LocationChange:
                // Only the window itself (not its caret or a child) and only a bright one is worth a batch.
                if (idObject != WinEventHooks.ObjIdWindow || idChild != 0 || !IsBright(hwnd)) return;
                stats.Event();
                if (hwnd == dragWindow) lastMoveEvent = now;
                RequestUpdate(false);
                break;
            case WinEventHooks.MoveSizeStart:
                // From here the bright area is the live frame of the window, one to one: any glide in flight is cancelled.
                dragWindow = hwnd; lastMoveEvent = now;
                StopGlide();
                RequestUpdate(true);
                break;
            case WinEventHooks.MoveSizeEnd:
                dragWindow = IntPtr.Zero;
                RequestUpdate(true);
                break;
            case WinEventHooks.ObjectDestroy:
                if (idObject == WinEventHooks.ObjIdWindow && IsBright(hwnd)) RequestUpdate(true);
                break;
            default:      // a new foreground window, a window minimised or restored
                RequestUpdate(true);
                break;
        }
    }

    /// <summary>Ask for the dimming to catch up with the windows. Runs now if it has been a frame since the last one, otherwise once at the end of the frame; events in between join it.</summary>
    private void RequestUpdate(bool full)
    {
        pendingFull |= full;
        var decision = throttle.Request(clock.Elapsed.TotalSeconds);
        switch (decision.Action)
        {
            case ThrottleAction.RunNow:
                RunPending();
                break;
            case ThrottleAction.Schedule:
                throttleTimer ??= new DispatcherTimer(DispatcherPriority.Render, ui);
                throttleTimer.Interval = TimeSpan.FromSeconds(Math.Max(decision.DelaySeconds, 0.001));
                throttleTimer.Tick -= ThrottleTick;
                throttleTimer.Tick += ThrottleTick;
                throttleTimer.Start();
                break;
        }
    }

    private void ThrottleTick(object? sender, EventArgs e)
    {
        throttleTimer?.Stop();
        throttle.Fired(clock.Elapsed.TotalSeconds);
        RunPending();
    }

    private void RunPending()
    {
        if (!DimOn) { pendingFull = false; return; }
        var full = pendingFull;
        pendingFull = false;
        if (full) UpdateDim(false); else FollowBrightWindows();
    }

    /// <summary>
    /// The fast path for a bright window that moved or resized: read the live frame of just those windows and move the rectangles to it, with no glide.
    /// Anything unusual (a window gone or minimised) falls back to the full look.
    /// </summary>
    private void FollowBrightWindows()
    {
        try
        {
            if (committed.Count == 0) { UpdateDim(false); return; }
            foreach (var n in committed)
            {
                var h = new IntPtr(n);
                if (PresentingNative.IsIconic(h) || PresentingNative.VisibleBounds(h) is not { } r) { UpdateDim(false); return; }
                lastBounds[n] = r;
            }
            var target = HolesOf(committed, lastBounds);
            if (gliding) { glideTo = target; return; }          // the glide is still on its way to a window that has moved: it ends on the new place
            shown = target;
            Redraw(monitors(), false);
        }
        catch (Exception e) { Log.Warn("Focus Dim could not follow the window: " + e.Message); }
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
            var (windows, frontPid, front) = WindowsOnScreen();
            var byNumber = windows.ToDictionary(w => w.Window.Number, w => w.Bounds);
            lastBounds = byNumber;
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
                    // Glide only to a window on the same monitors, and never while the user is dragging a window; otherwise the bright area snaps to the live frame.
                    var monitorBoxes = list.Select(m => (m.X, m.Y, m.Width, m.Height)).ToList();
                    var crosses = from != null && FocusDimMotion.CrossesMonitors(from.Select(h => h.Tuple), to.Select(h => h.Tuple), monitorBoxes);
                    var move = FocusDimMotion.DecideMove(settings.DimAnimates && !force, UserIsMoving, from != null && to.Count > 0, crosses);
                    if (move == FocusDimMotion.Move.Glide) StartGlide(from!, to);
                    else { StopGlide(); shown = to; }
                }
                else if (candidate == follower.Current) committed = numbers;     // the same window, so its run of windows may have changed: follow that now
            }

            // Location changes and closings are only heard from the processes that own the bright windows (this one too, when its own window is bright).
            hooks?.FollowProcesses(committed.Select(n => (uint)PresentingNative.PidOf(new IntPtr(n))).Distinct().ToList());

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

    /// <summary>Show the shade on every monitor in one batch: everything except the bright windows (where they are now, part way through a glide), the taskbars and Perch's own windows.</summary>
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
        var fade = settings.DimAnimates ? Math.Min(settings.DimFadeSeconds, 0.35) : 0;
        layers ??= new DimLayers(ui);
        var batch = layers.Present(list, holes, show, settings.DimStyle, settings.DimStrength, settings.DimBlurRadius,
            (Byte(settings.DimColor.R), Byte(settings.DimColor.G), Byte(settings.DimColor.B)), fade, force);
        if (batch.WindowsMoved > 0)
        {
            stats.Batch(batch.Milliseconds, batch.WindowsMoved);
            if (stats.Report(clock.Elapsed.TotalSeconds) is { } line) Log.Info(line);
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
            try { Redraw(monitors(), false); } catch (Exception ex) { Log.Warn("Focus Dim could not move: " + ex.Message); }
        }
    }

    private void StopGlide()
    {
        gliding = false;
        glideTimer?.Stop();
    }

    private static byte Byte(double v) => (byte)Math.Round(Math.Clamp(v, 0, 1) * 255);

    /// <summary>The screens changed: the icons stay hidden (checked again), and dimming made for the old layout is thrown away and made again.</summary>
    public void ScreensChanged()
    {
        if (DesktopHidden) KeepIconsHidden();
        if (DimOn) { DropDims(); UpdateDim(true); }
    }

    public void Dispose()
    {
        dimTimer.Stop(); keepTimer.Stop(); glideTimer?.Stop();
        StopFollowing();
        AppDomain.CurrentDomain.ProcessExit -= exitHandler;
        if (DesktopHidden) RestoreIcons();
        DropDims();
        DimOn = false;
    }
}
