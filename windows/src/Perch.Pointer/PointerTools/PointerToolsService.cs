using System.Diagnostics;
using System.Windows.Threading;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Native;
using Perch.Pointer.Core;
using Perch.Pointer.Overlay;

namespace Perch.Pointer.PointerTools;

/// <summary>
/// Cursor Wrap, Auto Hide Cursor, the double-tap spotlight and Mouse Jump (the Mac's PointerToolsService). One service, one hook filter. The hook only
/// decides and queues (see <see cref="PointerToolsInput"/>); the drawing and the hiding happen here, on the UI thread. It never records what is typed.
/// None of the four is on until it is switched on in the settings, and the pointer always comes back: when Auto Hide Cursor is switched off, when Perch
/// pauses or quits, and at the next start if Perch was killed while it was hidden.
/// </summary>
internal sealed class PointerToolsService : IDisposable
{
    private readonly IPerchHost host;
    private readonly Dispatcher ui;
    private readonly Func<IReadOnlyList<MonitorInfo>> monitors;
    private readonly PointerToolsInput input = new();
    private readonly CursorHider hider = new(new WindowsCursorBackend(), new FileCursorMarker());
    private readonly DispatcherTimer hideTimer;
    private readonly DispatcherTimer followTimer;
    private readonly DispatcherTimer spotlightEndTimer;
    private readonly EventHandler exitHandler;
    private readonly WpfJumpView jumpView = new();
    private readonly MouseJumpController jump;
    private readonly GlobalHotKey hotKey = new();
    private PointerToolsSettings settings = new();
    private AutoHideCursor? autoHide;
    private long seenMove, seenKey;
    private VignetteSession? spotlight;
    private HotKeySpec? registered;
    private bool disposed;

    /// <summary>Raised when the spotlight or the map opens or closes.</summary>
    public event Action? Changed;

    public PointerToolsService(IPerchHost host, Dispatcher ui, Func<IReadOnlyList<MonitorInfo>> monitors)
    {
        this.host = host; this.ui = ui; this.monitors = monitors;
        hideTimer = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = TimeSpan.FromMilliseconds(100) };
        hideTimer.Tick += (_, _) => HideTick();
        followTimer = new DispatcherTimer(DispatcherPriority.Render, ui) { Interval = TimeSpan.FromMilliseconds(16) };
        followTimer.Tick += (_, _) => FollowPointer();
        spotlightEndTimer = new DispatcherTimer(DispatcherPriority.Normal, ui);
        spotlightEndTimer.Tick += (_, _) => { spotlightEndTimer.Stop(); EndSpotlight(); };

        jump = new MouseJumpController(jumpView, new CursorMover(), NativeDisplays.Displays, () => { var (x, y) = PointerNative.Cursor(); return new PointD(x, y); });
        jumpView.Picked += p => { jump.Pick(p); SyncJumpMirror(); };
        jumpView.Digit += d => { jump.PressDigit(d); SyncJumpMirror(); };
        jumpView.EscapePressed += () => { jump.PressEscape(); SyncJumpMirror(); };
        jumpView.FocusLost += () => { jump.Deactivated(); SyncJumpMirror(); };
        hotKey.Pressed += ToggleJump;

        input.PumpRequested = () => Post(Pump);
        input.SpotlightTapped = () => Post(() => { if (spotlight != null) EndSpotlight(); else ShowSpotlight(); });
        input.EscapePressed = () => Post(() => { EndSpotlight(); CloseJump(); });
        input.ClickedWhileShowing = () => Post(OnClickWhileShowing);
        input.DigitPressed = d => Post(() => { jump.PressDigit(d); SyncJumpMirror(); });

        // The pointer was left hidden by an earlier Perch that was killed or crashed: bring it back before anything else.
        try { if (hider.RecoverFromLastRun()) Log.Warn("Auto Hide Cursor: the pointer had been left hidden by an earlier run, so it was shown again"); }
        catch (Exception e) { Log.Warn("Could not check for a hidden pointer: " + e.Message); }
        // A normal exit that skips Dispose still puts it back.
        exitHandler = (_, _) => { try { if (hider.IsHidden) hider.Show(); } catch { } };
        AppDomain.CurrentDomain.ProcessExit += exitHandler;
    }

    public IPointerFilter Filter => input;
    public bool SpotlightShowing => spotlight != null;
    public bool JumpShowing => jump.IsShowing;

    /// <summary>Why the Mouse Jump shortcut is not working, in words, or null when it is (or when none is set).</summary>
    public string? JumpShortcutProblem { get; private set; }

    private void Post(Action a) { try { host.RunOnUi(a); } catch (Exception e) { Log.Warn("Could not queue pointer tools work: " + e.Message); } }
    private static double Seconds(long stamp) => stamp / (double)Stopwatch.Frequency;
    private static double Now => Seconds(Stopwatch.GetTimestamp());

    private sealed class CursorMover : IPointerMover
    {
        public void MoveTo(PointD p) => PointerNative.SetCursorPos((int)Math.Round(p.X), (int)Math.Round(p.Y));
    }

    // ---- settings

    public void Apply(PointerToolsSettings s)
    {
        if (disposed) return;
        var old = settings;
        settings = s.Clamped();
        input.Configure(settings);
        RefreshDisplays();

        // Auto Hide Cursor
        if (!settings.HideEnabled)
        {
            RestoreCursor();
            autoHide = null;
            hideTimer.Stop();
        }
        else
        {
            if (autoHide == null || !old.HideEnabled || old.HideAfterSeconds != settings.HideAfterSeconds || old.HideWhileTyping != settings.HideWhileTyping)
            {
                RestoreCursor();
                autoHide = new AutoHideCursor(settings.HideAfterSeconds, settings.HideWhileTyping, Now);
                seenMove = input.MoveStamp; seenKey = input.KeyStamp;
            }
            if (!hideTimer.IsEnabled) hideTimer.Start();
        }

        if (!settings.SpotlightEnabled) EndSpotlight(immediately: true);
        else if (old.SpotlightRadius != settings.SpotlightRadius && spotlight != null) spotlight.RadiusUnits = settings.SpotlightRadius;
        if (!settings.JumpEnabled) CloseJump();
        ConfigureHotKey();
    }

    /// <summary>The displays changed (plugged in, unplugged, rearranged or rescaled).</summary>
    public void ScreensChanged()
    {
        RefreshDisplays();
        if (spotlight != null) ShowSpotlight();            // made for the old layout: made again
        CloseJump();
    }

    private void RefreshDisplays() => input.SetDisplays(monitors().Select(m => new RectD(m.X, m.Y, m.Width, m.Height)));

    private void ConfigureHotKey()
    {
        var spec = settings.JumpEnabled ? HotKeySpec.From(settings.JumpKeyCode, settings.JumpModifiers) : null;
        if (spec == null) { hotKey.Unregister(); registered = null; JumpShortcutProblem = null; return; }
        if (hotKey.IsRegistered && registered == spec) return;
        if (hotKey.Register(spec.Value.Modifiers, spec.Value.Vk))
        {
            registered = spec; JumpShortcutProblem = null;
            Log.Info("Mouse Jump shortcut registered");
        }
        else
        {
            registered = null;
            JumpShortcutProblem = hotKey.LastError == 1409 ? "Another program already uses that shortcut. Choose a different one." : "Windows would not let Perch use that shortcut. Choose a different one.";
        }
    }

    /// <summary>Everything transient ends now and the pointer comes back: paused, woke from sleep, or a display change that broke something.</summary>
    public void ReleaseAll()
    {
        EndSpotlight(immediately: true);
        CloseJump();
        RestoreCursor();
        input.Reset();
    }

    // ---- Auto Hide Cursor

    private void HideTick()
    {
        try
        {
            if (host.IsPaused) { if (hider.IsHidden) RestoreCursor(); return; }    // paused: the hook sees nothing, so nothing would bring it back
            if (autoHide == null) return;
            Pump();
            Handle(autoHide.Tick(Now));
        }
        catch (Exception e) { Log.Warn("Auto Hide Cursor could not update: " + e.Message); }
    }

    /// <summary>Take in what the hook saw since last time (the pointer moved, a key went down), in the order it happened.</summary>
    private void Pump()
    {
        input.PumpDone();
        if (autoHide == null || host.IsPaused) return;
        var m = input.MoveStamp; var k = input.KeyStamp;
        var newMove = m != seenMove; var newKey = k != seenKey;
        if (!newMove && !newKey) return;
        if (newMove && (!newKey || m < k)) { seenMove = m; Handle(autoHide.Moved(Seconds(m))); newMove = false; }
        if (newKey) { seenKey = k; Handle(autoHide.KeyPressed(Seconds(k))); }
        if (newMove) { seenMove = m; Handle(autoHide.Moved(Seconds(m))); }
    }

    private void Handle(CursorChange change)
    {
        if (change == CursorChange.Hide) HideCursor();
        else if (change == CursorChange.Show) ShowCursor();
    }

    private void HideCursor()
    {
        try
        {
            if (hider.Hide()) { input.HiddenMirror = true; return; }
            Log.Warn("Auto Hide Cursor: Windows would not let Perch hide the pointer");
        }
        catch (Exception e) { Log.Warn("Auto Hide Cursor could not hide the pointer: " + e.Message); }
        autoHide?.Reset(Now);                 // not hidden after all: try again after the usual wait
    }

    private void ShowCursor()
    {
        try { if (hider.IsHidden) hider.Show(); }
        catch (Exception e) { Log.Warn("Auto Hide Cursor could not put the pointer back: " + e.Message); }
        input.HiddenMirror = hider.IsHidden;
    }

    private void RestoreCursor()
    {
        autoHide?.Reset(Now);
        ShowCursor();
    }

    // ---- Spotlight

    /// <summary>Dim everything except a circle around the pointer, which follows it until a click, Esc, another double tap or the set time.</summary>
    public void ShowSpotlight()
    {
        if (disposed) return;
        EndSpotlight(immediately: true);
        var list = monitors();
        if (list.Count == 0) return;
        try
        {
            var (x, y) = PointerNative.Cursor();
            var here = new PointD(x, y);
            var e = new EffectSettings
            {
                OnlyCurrentScreen = false, FadeDuration = 0.18,
                VignetteColor = new RGBA(0, 0, 0, settings.SpotlightDim),
            };
            var session = new VignetteSession(e, here, list) { RadiusUnits = settings.SpotlightRadius };
            session.Show(here);
            spotlight = session;
            input.SpotlightShowing = true;
            followTimer.Start();
            if (settings.SpotlightFadeSeconds > 0)
            {
                spotlightEndTimer.Interval = TimeSpan.FromSeconds(settings.SpotlightFadeSeconds);
                spotlightEndTimer.Start();
            }
            Log.Info("Spotlight shown");
        }
        catch (Exception ex)
        {
            Log.Error("Could not show the spotlight", ex);
            EndSpotlight(immediately: true);
        }
        Changed?.Invoke();
    }

    public void EndSpotlight(bool immediately = false)
    {
        followTimer.Stop(); spotlightEndTimer.Stop();
        var s = spotlight;
        spotlight = null;
        input.SpotlightShowing = false;
        if (s == null) return;
        try { s.Hide(fade: !immediately); }
        catch (Exception e) { Log.Warn("Could not end the spotlight: " + e.Message); }
        Changed?.Invoke();
    }

    private void FollowPointer()
    {
        try
        {
            var (x, y) = PointerNative.Cursor();
            spotlight?.Move(new PointD(x, y));
        }
        catch (Exception e) { Log.Warn("The spotlight could not follow the pointer: " + e.Message); }
    }

    // ---- Mouse Jump

    public void ToggleJump()
    {
        if (disposed) return;
        try { jump.Toggle(settings); }
        catch (Exception e) { Log.Error("Mouse Jump failed", e); CloseJump(); }
        SyncJumpMirror();
    }

    public void ShowJump()
    {
        if (disposed) return;
        try { jump.Show(settings); }
        catch (Exception e) { Log.Error("Mouse Jump failed", e); CloseJump(); }
        SyncJumpMirror();
    }

    public void CloseJump()
    {
        try { jump.Close(); }
        catch (Exception e) { Log.Warn("Could not close the Mouse Jump map: " + e.Message); }
        SyncJumpMirror();
    }

    private bool lastJumpShowing;

    private void SyncJumpMirror()
    {
        input.JumpShowing = jump.IsShowing;
        if (jump.IsShowing != lastJumpShowing) { lastJumpShowing = jump.IsShowing; Changed?.Invoke(); }
    }

    /// <summary>A button went down while the spotlight or the map is up: the spotlight ends, and the map closes when the click was outside it.</summary>
    private void OnClickWhileShowing()
    {
        if (spotlight != null) EndSpotlight();
        if (jump.IsShowing && jumpView.Placement is { } map)
        {
            var (x, y) = PointerNative.Cursor();
            if (!map.Contains(new PointD(x, y))) { CloseJump(); }
        }
    }

    // ---- stop

    public void Dispose()
    {
        if (disposed) return;
        try { ReleaseAll(); } catch (Exception e) { Log.Warn("Pointer tools did not stop cleanly: " + e.Message); }
        disposed = true;
        hideTimer.Stop(); followTimer.Stop(); spotlightEndTimer.Stop();
        AppDomain.CurrentDomain.ProcessExit -= exitHandler;
        hotKey.Dispose();
        input.Configure(new PointerToolsSettings());
        Changed = null;
    }
}
