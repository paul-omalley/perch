using Perch.Platform.Ui;
using System.IO;
using System.Diagnostics;
using System.Windows.Threading;
using Microsoft.Win32;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Input;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Audio;
using Perch.Pointer.Overlay;
using Perch.Pointer.PointerTools;
using Perch.Pointer.Presenting;
using Perch.Pointer.WindowTools;
using Perch.Pointer.ZoomTools;

namespace Perch.Pointer;

/// <summary>
/// Everything the Pointer feature does while Perch runs: the four action kinds (effects, slow pointer, scroll mode, gestures), the
/// hook filter, the wheel pipeline and the overlays. The decisions live in Perch.Pointer.Core and are tested; this is the thin
/// layer that wires them to Windows. All state is touched on the UI thread (the engine's worker thread posts to it), except the few
/// fields the hook thread reads, which the filter keeps volatile.
///
/// Safety, in every mode: a held mode ends when its release is lost (a hold that stops moving for 30 s, a toggled scroll mode idle for
/// two minutes), when Perch is paused, and on exit; the left and right buttons are never seen by any filter; and nothing throws out of
/// a hook callback.
/// </summary>
internal sealed class PointerRuntime
{
    private sealed class Handler : IFeatureActionHandler
    {
        private readonly PointerRuntime rt;
        public string Kind { get; }
        public Handler(PointerRuntime rt, string kind) { this.rt = rt; Kind = kind; }
        public void Down(ActionSpec action, TriggerEvent source) => rt.Post(() => rt.Dispatch(Kind, action, source, down: true));
        public void Up(ActionSpec action, TriggerEvent source) => rt.Post(() => rt.Dispatch(Kind, action, source, down: false));
    }

    /// <summary>Push-to-talk and push-to-mute: a press, a release, and a cancel that must not unmute.</summary>
    private sealed class MicHandler : IFeatureActionHandler
    {
        private readonly PointerRuntime rt;
        public MicHandler(PointerRuntime rt) => this.rt = rt;
        public string Kind => "micHold";
        private static string Holder(TriggerEvent source) => source.Trigger.ToString();
        // A wheel notch has no release, so there is nothing to hold.
        public void Down(ActionSpec a, TriggerEvent source) { if (!source.Instant && source.Trigger != null) Press(a, source); }
        private void Press(ActionSpec a, TriggerEvent source) => rt.Post(() => rt.mic.Down(a.SystemAction == "pushToMute" ? MicHoldKind.Mute : MicHoldKind.Talk, Holder(source)));
        public void Up(ActionSpec a, TriggerEvent source) => rt.Post(() => rt.mic.Up(Holder(source)));
        public void Cancel(ActionSpec a, TriggerEvent source) => rt.Post(() => rt.mic.Abort());
    }

    private sealed class EffectsOutput : IEffectsOutput
    {
        private readonly PointerRuntime rt;
        public EffectsOutput(PointerRuntime rt) { this.rt = rt; }
        public PointD PointerPosition() => Cursor();
        public IReadOnlyList<RectD> ScreenFrames() => rt.frames;
        public void Show(EffectKind kind, PointD position, bool followsPointer) => rt.ShowEffect(kind, position, followsPointer);
        public void Move(PointD position) => rt.session?.Move(position);
        public void Hide(bool fade) { var s = rt.session; rt.session = null; s?.Hide(fade); rt.UpdateLensScroll(); rt.FlushZoom(); }
        public void WarpPointer(PointD position) => PointerNative.SetCursorPos((int)Math.Round(position.X), (int)Math.Round(position.Y));
        public void SetPointerFrozen(bool frozen) => rt.filter.SetHold(PointerHookFilter.Hold.Effects, frozen, rt.effectsDevice);
        public void Flash(string text) => FlashHud.Show(text);
    }

    private sealed class GestureOutput : IGestureOutput
    {
        private readonly PointerRuntime rt;
        public GestureOutput(PointerRuntime rt) { this.rt = rt; }
        public void BeginFeedback() { rt.feedback?.Finish(0); rt.feedback = new GestureFeedbackOverlay(Cursor(), rt.monitors); }
        public void AddMovement(double dx, double dy) => rt.feedback?.AddMovement(dx, dy);
        public void UpdateFeedback(GestureDirection? direction, string? title, bool cancelled = false) => rt.feedback?.Update(direction, title, cancelled);
        public void FinishFeedback(double labelLingerSeconds) { rt.feedback?.Finish(labelLingerSeconds); rt.feedback = null; }
        public void SetPointerFrozen(bool frozen) => rt.filter.SetHold(PointerHookFilter.Hold.Gesture, frozen, rt.gestureDevice);
        public void Fire(ActionSpec action) => rt.FireGestureAction(action);
        public string? TitleOf(ActionSpec? action) => ActionExecutor.Title(action);
        public void TickHaptic() { if (rt.host.HasHaptics(rt.gestureDevice)) rt.host.PlayHaptic(rt.gestureDevice, ActionsRingHaptics.HoverWaveform); }
    }

    private const double SlowTestSeconds = 15;

    private readonly IPerchHost host;
    private readonly Dispatcher ui = System.Windows.Application.Current.Dispatcher;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly WheelPipeline wheel;
    private readonly PointerHookFilter filter;
    private readonly EffectsController effects;
    private readonly GestureController gesture;
    private readonly ScrollModeController scrollMode = new();
    private readonly object scrollGate = new();
    private readonly PointerTicker scrollTicker;
    private readonly DispatcherTimer timer;
    private readonly List<IFeatureActionHandler> handlers = new();
    private IReadOnlyList<MonitorInfo> monitors = Array.Empty<MonitorInfo>();
    private IReadOnlyList<RectD> frames = Array.Empty<RectD>();
    private OverlaySession? session;
    private readonly CursorRingService ring;
    private readonly RingHotKey ringKey;
    private readonly ToolHotKeys toolKeys;
    private readonly KeystrokeService keystrokes;
    private readonly KeepAwakeService keepAwake;
    private readonly DesktopService desktop;
    private readonly MirrorService mirror;
    private readonly PointerToolsService tools;
    private readonly AlwaysOnTopService pins;
    private readonly WorkspaceService workspaces;
    private readonly ZoomToolsService zoomTools;
    private readonly Momentum.MomentumService momentum;
    private readonly Audio.AudioService audio;
    private readonly Audio.MicService mic;
    private readonly HyperKey.HyperKeyController hyperKey;
    private readonly Teleprompter.TeleprompterService teleprompter;
    private readonly Presenting.TalkTimerService talkTimer;
    private readonly Presenting.CheatSheetService cheatSheet = new();
    private readonly CheatSheetHotKey cheatSheetKey;
    private readonly Presenting.DeskKvmService deskKvm;
    private readonly SceneService scenes;
    private GestureFeedbackOverlay? feedback;
    private readonly ActionsRingHold ringHold = new();
    private readonly ActionsRingOverlay ringOverlay = new();
    private EffectSettings currentEffects = new();
    private string? effectsDevice, gestureDevice, scrollDevice;
    private int effectsBit, gestureBit, scrollBit, slowBit;
    private bool slowHeld;
    private bool dismissWatching;
    private bool started;
    private DispatcherTimer? slowTestTimer;

    internal Audio.AudioService Audio => audio;
    internal Audio.MicService Mic => mic;
    internal HyperKey.HyperKeyController HyperKey => hyperKey;
    internal Teleprompter.TeleprompterService Teleprompter => teleprompter;
    internal Presenting.TalkTimerService TalkTimer => talkTimer;
    internal Presenting.DeskKvmService DeskKvm => deskKvm;
    internal IPerchHost Host => host;
    internal SceneService Scenes => scenes;

    public PointerRuntime(IPerchHost host)
    {
        this.host = host;
        wheel = new WheelPipeline(host);
        momentum = new Momentum.MomentumService(host, () => frames);
        audio = new Audio.AudioService(host);
        mic = new Audio.MicService(audio, host.DataDir);
        hyperKey = new HyperKey.HyperKeyController(host, ui);
        teleprompter = new Teleprompter.TeleprompterService(host, ui);
        talkTimer = new Presenting.TalkTimerService(host, ui, teleprompter);
        deskKvm = new Presenting.DeskKvmService(host);
        scenes = new SceneService(host, ui, this);
        wheel.Momentum = momentum;
        filter = new PointerHookFilter(host, wheel, (bit, device) => Post(() => ReleaseHeld(bit, device)),
            () => Post(() => { effects!.PointerMovedWhileFrozen(Now); AfterEffects(); }),
            () => Post(() => { effects!.DismissFrozenEffect(); AfterEffects(); }),
            delta => Post(() => ZoomWheel(delta / 120.0)));
        filter.ScrollMotion = scrollMode.Motion;
        filter.RingMoveObserver = (x, y) => Post(() => OnRingMove(x, y));
        filter.MomentumButtonObserver = down => momentum.OnMouseButton(down);
        filter.MomentumKeyObserver = () => momentum.OnKeyDown();
        filter.MomentumMouseMoveObserver = () => { momentum.Coast.OnMouseMove(); momentum.PadScroll.OnMouseActivity(); };
        keystrokes = new KeystrokeService(ui, () => monitors);
        keepAwake = new KeepAwakeService(ui);
        mirror = new MirrorService(ui, () => monitors);
        tools = new PointerToolsService(host, ui, () => monitors);
        pins = new AlwaysOnTopService(ui) { Say = text => FlashHud.Show(text, 2.2) };
        zoomTools = new ZoomToolsService { Say = text => FlashHud.Show(text, 2.2) };
        workspaces = new WorkspaceService(host) { Say = (text, seconds) => Post(() => FlashHud.Show(text, seconds)) };
        desktop = new DesktopService(ui, () => monitors, () => mirror.Bounds is { } b ? new[] { b } : Array.Empty<RectD>());
        keepAwake.StoppedItself += why => FlashHud.Show("Keep Awake turned off: " + why);
        keepAwake.StartedItself += why => FlashHud.Show("Keep Awake turned on by " + why);
        keepAwake.Restored += how => FlashHud.Show("Keep Awake restored (" + how + ")");
        mirror.Said += text => FlashHud.Show(text);
        ring = new CursorRingService(() => monitors, (_, _) => UpdateLensScroll(), SaveRingZoom);
        ringKey = new RingHotKey(() => { if (started) ToggleRing(); });
        cheatSheetKey = new CheatSheetHotKey(() => { if (started) cheatSheet.Down("shortcut"); }, () => cheatSheet.Up("shortcut"));
        toolKeys = new ToolHotKeys(ToolKeyPressed);
        effects = new EffectsController(new EffectsOutput(this));
        gesture = new GestureController(new GestureOutput(this));
        scrollTicker = new PointerTicker("Perch scroll mode", 1.0 / 125, ScrollTick);
        timer = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = TimeSpan.FromMilliseconds(20) };
        timer.Tick += (_, _) => OnTimer();
    }

    private double Now => clock.Elapsed.TotalSeconds;
    private static PointD Cursor() { var (x, y) = PointerNative.Cursor(); return new PointD(x, y); }
    private void Post(Action a) { try { host.RunOnUi(a); } catch (Exception e) { Log.Warn("Could not queue pointer work: " + e.Message); } }
    private static bool Matches(string? device, string? target) => device == null || target == null || device == target;

    // ---- the Scroll test card

    /// <summary>The last wheel events and what became of each (filled only while the Pointer page is open or logging is on).</summary>
    public WheelTrace WheelTrace => wheel.Trace;

    private DispatcherTimer? wheelLogTimer;
    private double wheelLogUntil;
    private const double WheelLogSeconds = 120;

    /// <summary>Write each wheel event to the log (wheel data only) for two minutes, then switch itself off.</summary>
    public void SetWheelLogging(bool on)
    {
        wheel.Trace.SetLogging(on);
        wheelLogTimer?.Stop(); wheelLogTimer = null;
        if (!on) return;
        wheelLogUntil = Now + WheelLogSeconds;
        Log.Info("Wheel logging on for two minutes");
        wheelLogTimer = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromMilliseconds(500) };
        wheelLogTimer.Tick += (_, _) =>
        {
            try
            {
                // Written from here, never from the hook, so the log's disk write cannot slow the hook.
                foreach (var e in wheel.Trace.TakePendingLog()) Log.Info("wheel: " + WheelTrace.Describe(e));
                if (Now > wheelLogUntil) { SetWheelLogging(false); Log.Info("Wheel logging switched itself off"); }
            }
            catch (Exception ex) { Log.Error("Wheel logging failed", ex); }
        };
        wheelLogTimer.Start();
    }

    // ---- start and stop

    public void Start()
    {
        if (started) return;
        started = true;
        foreach (var kind in PointerKinds.All.Append(PointerKinds.RingKind))
        {
            var h = new Handler(this, kind);
            handlers.Add(h);
            host.RegisterActionHandler(h);
        }
        ScreenFlash.Show = text => FlashHud.Show(text);
        var micHandler = new MicHandler(this);
        handlers.Add(micHandler);
        host.RegisterActionHandler(micHandler);
        foreach (var name in new[] { "pushToTalk", "pushToMute" })
            ActionPlanner.RegisterSystemAction(name, a => new FeaturePlan("pointer", "micHold", a));
        RefreshMonitors();
        host.AddPointerFilter(tools.Filter);         // first, so Cursor Wrap sees every move before the slow pointer can take it
        host.AddPointerFilter(filter);
        host.AddPointerFilter(keystrokes);
        host.RawMouseMove += OnRaw;
        host.ConfigChanged += OnConfigChanged;
        host.PausedChanged += OnPausedChanged;
        host.SystemResumed += OnResumed;
        host.TriggerInterrupted += OnTriggerInterrupted;
        SystemEvents.DisplaySettingsChanged += OnDisplaysChanged;
        RefreshConfig();
        Post(RestoreSwitches);
        Log.Info("Pointer feature started");
    }

    public void Stop()
    {
        if (!started) return;
        started = false;
        SetWheelLogging(false);
        host.RawMouseMove -= OnRaw;
        host.ConfigChanged -= OnConfigChanged;
        host.PausedChanged -= OnPausedChanged;
        host.SystemResumed -= OnResumed;
        host.TriggerInterrupted -= OnTriggerInterrupted;
        SystemEvents.DisplaySettingsChanged -= OnDisplaysChanged;
        scenes.Changed -= OnSwitchesChanged;
        desktop.Changed -= OnSwitchesChanged;      // before anything below turns them off
        scenes.Dispose();              // first: restoring an active scene needs every tool it touched still alive
        CancelEverything();
        host.RemovePointerFilter(filter);
        host.RemovePointerFilter(keystrokes);
        host.RemovePointerFilter(tools.Filter);
        tools.Dispose();
        pins.Dispose();                // every pinned window is let go before Perch exits
        mic.Dispose();                 // muted if a talk hold was used
        zoomTools.Dispose();           // a zoom or a break on screen is closed and the three hot keys are given back
        keystrokes.Dispose();
        keepAwake.Dispose(); desktop.Dispose(); mirror.Dispose();
        scrollTicker.Dispose();
        wheel.Dispose();
        momentum.Dispose();
        audio.Dispose();
        hyperKey.Dispose();
        teleprompter.Dispose();
        talkTimer.Dispose();
        deskKvm.Dispose();
        ring.Stop();
        ringKey.Dispose();
        cheatSheetKey.Dispose();
        cheatSheet.Dispose();
        toolKeys.Dispose();
        ringOverlay.Dispose();
        FlashHud.Close();
        Log.Info("Pointer feature stopped");
    }

    private void OnConfigChanged() => Post(RefreshConfig);

    private void RefreshConfig()
    {
        try { wheel.SetPolicies(WheelPolicies.Build(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the wheel settings", e); }
        try { momentum.Apply(host.Config); filter.MomentumWatching = momentum.AnyEnabled; }
        catch (Exception e) { Log.Error("Could not read the momentum settings", e); }
        try { ring.Apply(PointerConfig.Ring(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the cursor ring settings", e); }
        try { ringKey.Apply(PointerConfig.Ring(host.Config)); }
        catch (Exception e) { Log.Error("Could not register the cursor ring shortcut", e); }
        try { toolKeys.Apply(host.Config); }
        catch (Exception e) { Log.Error("Could not register the presenting tool shortcuts", e); }
        try { keystrokes.Apply(PointerConfig.Keystrokes(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the Keystrokes settings", e); }
        try { keepAwake.Apply(PointerConfig.KeepAwake(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the Keep Awake settings", e); }
        try { desktop.Apply(PointerConfig.Desktop(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the Hide Desktop and Focus Dim settings", e); }
        try { mirror.Apply(PointerConfig.Mirror(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the Mirror settings", e); }
        try { audio.RefreshConfig(host.Config); }
        catch (Exception e) { Log.Error("Could not read the Audio settings", e); }
        try { hyperKey.Apply(host.Config); }
        catch (Exception e) { Log.Error("Could not read the Hyper key settings", e); }
        try { teleprompter.Apply(PointerConfig.Teleprompter(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the Teleprompter settings", e); }
        try { cheatSheetKey.Apply(PointerConfig.CheatSheet(host.Config)); }
        catch (Exception e) { Log.Error("Could not register the cheat sheet shortcut", e); }
        try { talkTimer.Apply(PointerConfig.TalkTimer(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the Talk Timer settings", e); }
        try { scenes.RefreshConfig(); }
        catch (Exception e) { Log.Error("Could not read the Scenes settings", e); }
        try { tools.Apply(PointerConfig.PointerTools(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the pointer tools settings", e); }
        try { pins.Apply(PointerConfig.WindowTools(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the Always On Top settings", e); }
        try { mic.Apply(host.Config); }
        catch (Exception e) { Log.Warn("Could not apply the microphone settings: " + e.Message); }
        try { zoomTools.Apply(PointerConfig.ZoomTools(host.Config)); }
        catch (Exception e) { Log.Error("Could not read the Zoom and Draw settings", e); }
    }

    /// <summary>Woke from sleep, or the session came back: a release may have been lost while we were away, so end every mode.</summary>
    private void OnResumed() => Post(CancelEverything);

    private string SwitchFile => Path.Combine(host.DataDir, "switches.json");

    private void RestoreSwitches()
    {
        if (!started) return;
        var was = SwitchMemory.Load(SwitchFile);
        if (PointerConfig.Desktop(host.Config).RestoreSwitches)
        {
            if (was.HideDesktop) Safely("restore Hide Desktop", () => desktop.HideDesktop());
            hideStillWanted = was.HideDesktop && !desktop.DesktopHidden;      // it failed (Explorer not ready?): remember it for next time
            if (was.FocusDim) Safely("restore Focus Dim", () => desktop.DimOnNow());
        }
        desktop.Changed += OnSwitchesChanged;
        scenes.Changed += OnSwitchesChanged;     // ending a Scene may change nothing else, and what was done by hand during it counts
        RememberSwitches();
    }

    // Looked at afterwards, so a Scene that is switching things on has finished saying it is active.
    private void OnSwitchesChanged() => Post(RememberSwitches);

    private bool hideStillWanted;

    private void RememberSwitches()
    {
        if (desktop.DesktopHidden) hideStillWanted = false;
        // While a Scene is on, what was on before it is what to come back to.
        if (started && !scenes.IsActive) new SwitchMemory(desktop.DesktopHidden || hideStillWanted, desktop.DimOn).Save(SwitchFile);
    }

    private void OnPausedChanged()
    {
        if (host.IsPaused) Post(CancelEverything);
    }

    private void OnDisplaysChanged(object? sender, EventArgs e) => Post(() => { RefreshMonitors(); effects.ScreensChanged(); keystrokes.ScreensChanged(); desktop.ScreensChanged(); tools.ScreensChanged(); teleprompter.EnsureOnScreen(); talkTimer.EnsureOnScreen(); _ = deskKvm.RefreshMonitorsAsync(); AfterEffects(); });

    private void RefreshMonitors()
    {
        monitors = OverlayWindow.Monitors();
        frames = monitors.Select(m => new RectD(m.X, m.Y, m.Width, m.Height)).ToList();
        filter.SetBounds(frames);
    }

    /// <summary>End everything now and give the pointer back: paused, exiting, or a display change. Never leaves the pointer held.</summary>
    private void CancelEverything()
    {
        // The three holds that freeze the pointer go first, each on its own, so nothing that fails below can leave it stuck.
        foreach (var h in new[] { PointerHookFilter.Hold.Scroll, PointerHookFilter.Hold.Gesture, PointerHookFilter.Hold.Effects })
        {
            try { filter.SetHold(h, false, null); }
            catch (Exception e) { Log.Error("Could not release the pointer", e); }
        }
        Safely("cheat sheet", () => cheatSheet.Close());
        Safely("actions ring", () => { ringHold.Close(); filter.SetRingWatch(false); ringOverlay.Hide(); });
        Safely("momentum", () => momentum.CancelAll());
        Safely("hyper key", () => hyperKey.ReleaseHeld());
        Safely("teleprompter", () => teleprompter.CancelIfRunning());
        Safely("effects", () => effects.CancelAll(fast: true));
        Safely("gesture", () => gesture.Cancel());
        Safely("scroll mode", () => SetScrollMode(false, false, null, quiet: true));
        Safely("slow pointer", () => SetSlow(null, null, quiet: true));
        Safely("wheel", () => wheel.Cancel());
        Safely("cursor ring lens", () => ring.ReleaseHolds());
        Safely("pointer tools", () => tools.ReleaseAll());
        Safely("zoom and draw", () => zoomTools.CloseAll());
        Safely("microphone", () => mic.Abort());
        effectsBit = gestureBit = scrollBit = slowBit = 0;
        Safely("timers", AfterEffects);
        Safely("raw", UpdateRawWanted);
    }

    private static void Safely(string what, Action a)
    {
        try { a(); }
        catch (Exception e) { Log.Error($"Could not end the pointer modes cleanly ({what})", e); }
    }

    // ---- the four action kinds

    /// <summary>Which of the buttons the hook can see (middle, back, forward) started this, so its release can be confirmed from the hook.</summary>
    private static int HookButton(TriggerEvent e) => e.Trigger is { Kind: Trigger.HidBit, Value: >= 2 and <= 4 } t ? t.Value : 0;

    private void Dispatch(string kind, ActionSpec spec, TriggerEvent source, bool down)
    {
        if (!started) return;
        try
        {
            // Wheel notches, and the short and long halves of a press, go down and up together: they act as toggles, as on the Mac.
            var instant = source.Instant || source.Trigger == null;
            var mode = instant ? ActivationMode.Toggle : ActivationModes.Of(spec.Mode);
            var device = source.Device ?? host.RecentMouse;
            var button = instant ? 0 : HookButton(source);
            switch (kind)
            {
                case ActionKinds.Effects: EffectsAction(mode, down, device, button); break;
                case ActionKinds.PointerSpeed: SlowAction(spec, mode, down, device, button); break;
                case ActionKinds.ScrollMode: ScrollAction(mode, down, device, button); break;
                case ActionKinds.Gesture: if (!instant) GestureAction(spec, source, down, device, button); break;
                case ActionKinds.Ring: if (!instant) ActionsRingAction(spec, source, down, device); break;
                case PointerKinds.RingKind: RingAction(spec, source, down, instant); break;
            }
        }
        catch (Exception e) { Log.Error($"Pointer action '{kind}' failed", e); }
    }

    // effects

    private void ConfigureEffects(string? device)
    {
        var config = host.Config;
        currentEffects = PointerConfig.Effects(config, device);
        effects.Configure(currentEffects, PointerConfig.Gate(config, device), PointerConfig.Ring(config).AlwaysOn);
    }

    private void EffectsAction(ActivationMode mode, bool down, string? device, int button)
    {
        if (down && !effects.IsHolding) ConfigureEffects(device);
        effectsDevice = device;
        if (mode == ActivationMode.Toggle)
        {
            if (down) { ConfigureEffects(device); effects.ToggleClicked(Now); }
        }
        else if (down) { effectsBit = button; filter.SetHoldButton(PointerHookFilter.Hold.Effects, button); effects.HoldDown(Now); }
        else { effectsBit = 0; effects.HoldUp(Now); }
        AfterEffects();
    }

    private void AfterEffects()
    {
        UpdateTimer();
        UpdateRawWanted();
        if (effects.IsFrozen != dismissWatching)
        {
            dismissWatching = effects.IsFrozen;
            filter.SetDismissWatch(dismissWatching);
        }
    }

    /// <summary>Raw movement is only raised while a mode is using it.</summary>
    private void UpdateRawWanted() => RawInputAttributor.RawMovesWanted = scrollMode.Active || gesture.IsActive || effects.IsHolding || momentum.BallGlideActive;

    private void UpdateTimer()
    {
        SetRendering(session != null);
        var want = effects.WantsTicks || gesture.IsActive;
        if (want && !timer.IsEnabled) timer.Start();
        else if (!want && timer.IsEnabled) timer.Stop();
    }

    // While an effect is on screen it is also driven on every rendered frame, so the spotlight follows the ball as smoothly as the
    // display can show it, not just every 20 ms.
    private bool rendering;

    private void OnFrame(object? sender, EventArgs e) => OnTimer();

    private void SetRendering(bool on)
    {
        if (on == rendering) return;
        rendering = on;
        if (on) System.Windows.Media.CompositionTarget.Rendering += OnFrame;
        else System.Windows.Media.CompositionTarget.Rendering -= OnFrame;
    }

    private void OnTimer()
    {
        try
        {
            var t = Now;
            effects.Tick(t);
            gesture.Tick(t);
            AfterEffects();
        }
        catch (Exception e) { Log.Error("Effects timer failed", e); }
    }

    private void ShowEffect(EffectKind kind, PointD position, bool followsPointer)
    {
        session?.Hide(false);
        session = null;
        OverlaySession? s = null;
        try
        {
            if (kind == EffectKind.Vignette) s = new VignetteSession(currentEffects, position, monitors);
            else if (kind == EffectKind.Ring) s = new RingEffectSession(ring, currentEffects.FadeDuration);
            else
            {
                var m = new MagnifierSession(currentEffects, position, monitors, followsPointer ? Cursor : null);
                s = m;
                if (!m.HasPicture) { m.Hide(false); s = null; FlashHud.Show("The magnifier could not copy the screen"); Log.Warn("The magnifier could not copy the screen"); return; }
            }
            session = s;
            s.Show(position);
            UpdateLensScroll();
            SetRendering(true);
            Log.Info($"Effect started: {kind}");
        }
        catch (Exception e)
        {
            Log.Error("Could not show the effect", e);
            session = null;
            try { s?.Hide(false); } catch { }       // never leave half-built windows on screen
        }
    }

    /// <summary>Show an effect for a few seconds, following the pointer (the Preview buttons on the Effects page).</summary>
    public void Preview(string? device, EffectKind kind)
    {
        ConfigureEffects(device);
        effectsDevice = device;
        effects.Preview(kind, Now);
        AfterEffects();
    }

    private void OnRaw(string? device, int dx, int dy)
    {
        if (!started) return;
        // Raw counts arrive on the UI thread, for every mouse; each mode takes only the mouse that started it.
        var t = Now;
        if (scrollMode.Active && Matches(device, scrollDevice)) scrollMode.Motion.AddRaw(dx, dy, t);
        else if (momentum.BallGlideActive) momentum.OnBallRawMove();
        if (gesture.IsActive && Matches(device, gestureDevice)) gesture.Moved(dx, dy, t);
        if (effects.IsHolding && Matches(device, effectsDevice)) { effects.RawMotion(dx, dy, t); AfterEffects(); }
    }

    // the wheel and the lens: zoom with the wheel or a two-finger scroll, and keep the zoom as the setting

    /// <summary>Which lens the wheel zooms, if either is open, and by what rule (the ring's lens first).</summary>
    private void UpdateLensScroll()
    {
        if (ring.LensOpen) filter.SetLensScroll(true, ring.ScrollMode);
        else if (session is MagnifierSession) filter.SetLensScroll(true, currentEffects.MagnifierScrollMode);
        else { filter.SetLensScroll(false, ScrollZoomMode.Off); FlushZoom(); }
    }

    private void ZoomWheel(double steps)
    {
        if (ring.LensOpen) { ring.ZoomLens(steps); return; }
        if (session is not MagnifierSession m) return;
        m.ZoomBy(steps);
        SaveMagnification(Math.Round(m.Zoom, 2));
    }

    private bool zoomUnsaved;

    /// <summary>Keep the zoom in the settings as it changes, in memory so a page that is open follows it; it is written to disk when the lens closes.</summary>
    private void SaveRingZoom(double level) => ChangeConfigQuietly(c => PointerConfig.UpdateRing(c, r => r.MagnifierScale = level));

    private void SaveMagnification(double level) => ChangeConfigQuietly(c =>
    {
        // A mouse that already has effect settings of its own keeps the zoom there; otherwise it goes to the shared ones, so the wheel never gives a mouse its own copy.
        var device = PointerConfig.HasOwnEffects(c, effectsDevice) ? effectsDevice : null;
        PointerConfig.UpdateEffects(c, device, e => e.Magnification = level);
    });

    private void ChangeConfigQuietly(Action<Perch.Core.Config.AppConfig> change)
    {
        try
        {
            var copy = PointerConfig.Copy(host.Config);
            change(copy);
            zoomUnsaved = true;
            host.UpdateConfig(copy, save: false);
        }
        catch (Exception e) { Log.Warn("Could not keep the zoom: " + e.Message); }
    }

    private void FlushZoom()
    {
        if (!zoomUnsaved || ring.LensOpen || session is MagnifierSession) return;
        zoomUnsaved = false;
        try { host.UpdateConfig(PointerConfig.Copy(host.Config), save: true); }
        catch (Exception e) { Log.Warn("Could not save the zoom: " + e.Message); }
    }

    // the cursor ring's own actions: open the lens (held, or toggled), and turn the ring on and off

    private void RingAction(ActionSpec spec, TriggerEvent source, bool down, bool instant)
    {
        switch (spec.SystemAction)
        {
            case "ringLens":
                // A control that goes down and up in one go (a wheel notch) cannot hold anything, so it toggles instead.
                if (instant) { if (down) ring.LensToggle(); break; }
                var holder = source.Trigger?.ToString() ?? "control";
                if (down) ring.LensDown(holder); else ring.LensUp(holder);
                break;
            case "ringLensToggle": if (down) ring.LensToggle(); break;
            case "cheatSheet":
                // A control that goes down and up in one go (a wheel notch) cannot hold anything, so it opens and closes.
                if (instant) { if (down) cheatSheet.Toggle(); break; }
                var peeker = source.Trigger?.ToString() ?? "control";
                if (down) cheatSheet.Down(peeker); else cheatSheet.Up(peeker);
                break;
            case "cheatSheetToggle": if (down) cheatSheet.Toggle(); break;
            case "toggleCursorRing": if (down) ToggleRing(); break;
            case "toggleKeystrokes": if (down) ToggleKeystrokes(); break;
            case "toggleKeepAwake": if (down) ToggleKeepAwake(); break;
            case "toggleHideDesktop": if (down) ToggleHideDesktop(); break;
            case "toggleFocusDim": if (down) ToggleFocusDim(); break;
            case "toggleMirror": if (down) ToggleMirror(); break;
            case "toggleAlwaysOnTop": if (down) FlashHud.Show(pins.Toggle().Message, 2.2); break;
            case "zoomStill": if (down && zoomTools.ShowZoom() is { Ok: false } zoomProblem) FlashHud.Show(zoomProblem.Message, 2.2); break;
            case "zoomDraw": if (down && zoomTools.ShowDraw() is { Ok: false } drawProblem) FlashHud.Show(drawProblem.Message, 2.2); break;
            case "coverBoxes": if (down && zoomTools.Cover.ToggleCovers() is { Ok: false } coverProblem) FlashHud.Show(coverProblem.Message, 2.2); break;
            case "coverEdit": if (down && zoomTools.Cover.ToggleEdit() is { Ok: false } editProblem) FlashHud.Show(editProblem.Message, 2.2); break;
            case "privacyCurtain": if (down && zoomTools.Cover.ToggleCurtain() is { Ok: false } curtainProblem) FlashHud.Show(curtainProblem.Message, 2.2); break;
            case "liveDraw": if (down && zoomTools.ToggleLive() is { Ok: false } liveProblem) FlashHud.Show(liveProblem.Message, 2.2); break;
            case "liveDrawThrough": if (down && zoomTools.ToggleLiveThrough() is { Ok: false } throughProblem) FlashHud.Show(throughProblem.Message, 2.2); break;
            case "breakTimer": if (down && zoomTools.StartBreak(null, toggle: true) is { Ok: false } breakProblem) FlashHud.Show(breakProblem.Message, 2.2); break;
        }
    }

    /// <summary>Turn "show the ring at all times" on or off (the tray menu and any button bound to it).</summary>
    public void ToggleRing()
    {
        var copy = PointerConfig.Copy(host.Config);
        var on = !PointerConfig.Ring(copy).AlwaysOn;
        PointerConfig.UpdateRing(copy, r => r.AlwaysOn = on);
        host.UpdateConfig(copy);
        FlashHud.Show(on ? "Cursor ring on" : "Cursor ring off");
    }

    /// <summary>Turn Keystrokes on or off (the tray menu and any button bound to it).</summary>
    public void ToggleKeystrokes()
    {
        var copy = PointerConfig.Copy(host.Config);
        var on = !PointerConfig.Keystrokes(copy).Enabled;
        PointerConfig.UpdateKeystrokes(copy, k => { if (on) { var back = k.SwitchedOn(); k.Enabled = back.Enabled; k.ShowKeys = back.ShowKeys; k.SoundEnabled = back.SoundEnabled; } else k.Enabled = false; });     // back on with key caps and sounds if both had been switched off
        host.UpdateConfig(copy);
        FlashHud.Show(on ? "Keystrokes on" : "Keystrokes off");
    }

    // The presenting tools. Whether each is on is never saved (Perch never starts with the PC held awake, the desktop hidden or a camera on).

    public KeepAwakeService KeepAwake => keepAwake;
    public DesktopService Desktop => desktop;
    public MirrorService Mirror => mirror;

    public void ToggleKeepAwake()
    {
        keepAwake.Toggle();
        FlashHud.Show(keepAwake.IsOn ? "Keep Awake on, " + keepAwake.Description : "Keep Awake off");
    }

    public bool KeepAwakeDisplaySleep => PointerConfig.KeepAwake(host.Config).AllowScreenSaver;

    public void ToggleKeepAwakeDisplaySleep()
    {
        var copy = PointerConfig.Copy(host.Config);
        var on = !PointerConfig.KeepAwake(copy).AllowScreenSaver;
        PointerConfig.UpdateKeepAwake(copy, k => k.AllowScreenSaver = on);
        host.UpdateConfig(copy);
        FlashHud.Show(on ? "Keep Awake: the display can sleep" : "Keep Awake: the display stays on");
    }

    public void ToggleHideDesktop()
    {
        var was = desktop.DesktopHidden;
        desktop.ToggleDesktop();
        // A failure has already told the user why (DesktopService), and the switch stays where it was.
        if (desktop.DesktopHidden != was) FlashHud.Show(desktop.DesktopHidden ? "Desktop icons hidden" : "Desktop icons shown");
    }
    public void ToggleFocusDim() { desktop.ToggleDim(); FlashHud.Show(desktop.DimOn ? "Focus Dim on" : "Focus Dim off"); }
    public void ToggleMirror() { mirror.Toggle(); }

    public bool KeystrokesAreOn => PointerConfig.Keystrokes(host.Config).Enabled;

    // The pointer tools: Cursor Wrap, Auto Hide Cursor, the spotlight and Mouse Jump. Whether each is on is a setting (all are off to begin with).

    public PointerToolsService Tools => tools;
    public AlwaysOnTopService Pins => pins;
    public ZoomToolsService ZoomTools => zoomTools;
    public WorkspaceService Workspaces => workspaces;
    public bool CursorWrapOn => PointerConfig.PointerTools(host.Config).WrapEnabled;
    public bool AutoHideCursorOn => PointerConfig.PointerTools(host.Config).HideEnabled;
    public bool SpotlightOn => PointerConfig.PointerTools(host.Config).SpotlightEnabled;

    private void ToggleTool(Func<PointerToolsSettings, bool> get, Action<PointerToolsSettings, bool> set, string name)
    {
        var copy = PointerConfig.Copy(host.Config);
        var on = !get(PointerConfig.PointerTools(copy));
        PointerConfig.UpdatePointerTools(copy, p => set(p, on));
        host.UpdateConfig(copy);
        FlashHud.Show(name + (on ? " on" : " off"));
    }

    public void ToggleCursorWrap() => ToggleTool(p => p.WrapEnabled, (p, v) => p.WrapEnabled = v, "Cursor Wrap");
    public void ToggleAutoHideCursor() => ToggleTool(p => p.HideEnabled, (p, v) => p.HideEnabled = v, "Auto Hide Cursor");
    public void ToggleSpotlight() => ToggleTool(p => p.SpotlightEnabled, (p, v) => p.SpotlightEnabled = v, "Find my pointer");

    /// <summary>Play a few keys in a pack from the settings page.</summary>
    public void TryKeySound(KeystrokeSettings settings) => keystrokes.TrySound(settings);

    /// <summary>Ring the typewriter bell once from the settings page.</summary>
    public void TryBell(KeystrokeSettings settings) => keystrokes.TryBell(settings);

    /// <summary>Why the cursor ring's on and off shortcut did not take (another program has it), or null.</summary>
    public string? RingShortcutProblem => ringKey.Problem;

    /// <summary>Why a presenting tool's shortcut did not take (another program, or another Perch tool, has it), or null.</summary>
    public string? ToolShortcutProblem(PresentingTool tool) => toolKeys.Problem(tool);

    /// <summary>A presenting tool's shortcut was pressed: the same toggle as the tray menu and the Home switch.</summary>
    private void ToolKeyPressed(PresentingTool tool)
    {
        if (!started) return;
        try
        {
            switch (tool)
            {
                case PresentingTool.KeepAwake: ToggleKeepAwake(); break;
                case PresentingTool.HideDesktop: ToggleHideDesktop(); break;
                case PresentingTool.FocusDim: ToggleFocusDim(); break;
                case PresentingTool.Mirror: ToggleMirror(); break;
                case PresentingTool.Keystrokes: ToggleKeystrokes(); break;
            }
        }
        catch (Exception e) { Log.Error($"The {PresentingShortcuts.Title(tool)} shortcut failed", e); }
    }

    public bool RingIsOn => PointerConfig.Ring(host.Config).AlwaysOn;

    // slow pointer

    private bool slowOn;
    private string? slowFor;

    private void SlowAction(ActionSpec spec, ActivationMode mode, bool down, string? device, int button)
    {
        var factor = spec.SpeedFactor ?? PointerConfig.PointerSpeed(host.Config, device).Factor;
        var next = ActivationModes.Next(mode, down, slowOn);
        if (next == null) return;
        slowHeld = mode == ActivationMode.Hold;
        slowBit = next.Value && slowHeld ? button : 0;
        SetSlow(next.Value ? factor : null, device, quiet: slowHeld);      // held, you know it is on: the message is for toggles
    }

    private void SetSlow(double? factor, string? device, bool quiet = false)
    {
        var on = factor is { } f && f < 1;
        slowTestTimer?.Stop(); slowTestTimer = null;
        if (on == slowOn && !on) return;
        slowOn = on;
        slowFor = on ? device : null;
        filter.SetSlow(on ? factor!.Value : 1.0, device);
        Log.Info(on ? $"Slow pointer on ({factor!.Value:P0})" : "Slow pointer off");
        if (!quiet) FlashHud.Show(on ? $"Slow {factor!.Value:P0}" : "Normal speed");
    }

    /// <summary>Slow the pointer for 15 seconds, then put it back (the "Try it" button), or switch it off if it is on.</summary>
    public void TestSlow(string? device)
    {
        if (slowOn) { SetSlow(null, null); return; }
        var factor = PointerConfig.PointerSpeed(host.Config, device).Factor;
        SetSlow(factor, device);
        slowTestTimer = new DispatcherTimer(DispatcherPriority.Normal, ui) { Interval = TimeSpan.FromSeconds(SlowTestSeconds) };
        slowTestTimer.Tick += (_, _) => { Log.Info("Slow pointer test timed out; restoring normal speed"); SetSlow(null, null); };
        slowTestTimer.Start();
    }

    // scroll mode

    private int heldButtonHint;

    private void ScrollAction(ActivationMode mode, bool down, string? device, int button)
    {
        var next = ActivationModes.Next(mode, down, scrollMode.Active);
        if (next == null) return;
        heldButtonHint = button;
        SetScrollMode(next.Value, mode == ActivationMode.Hold, device, quiet: mode == ActivationMode.Hold);
        scrollBit = next.Value && mode == ActivationMode.Hold ? button : 0;
    }

    private void SetScrollMode(bool on, bool held, string? device, bool quiet = false)
    {
        if (on == scrollMode.Active)
        {
            if (!on) scrollBit = 0;
            return;
        }
        if (on && PointerNative.InjectionBlockedAtPointer())
        {
            // The window under the pointer is elevated, so Windows would drop the wheel steps we send and the pointer would be frozen for nothing.
            Log.Info("Scroll mode not started: the window under the pointer is elevated, which Windows will not let Perch scroll");
            if (!quiet) FlashHud.Show("Scroll mode cannot reach an administrator window");
            return;
        }
        var endedDevice = scrollDevice;
        scrollDevice = on ? device : null;
        lock (scrollGate)
        {
            scrollMode.Configure(PointerConfig.Scroll(host.Config, device));
            scrollMode.SetActive(on, held, Now);
        }
        if (on) momentum.ScrollGlide.ResetBallTracker();
        else if (!quiet) momentum.OnScrollModeEnded(endedDevice);
        filter.SetHold(PointerHookFilter.Hold.Scroll, on, device);
        if (on) filter.SetHoldButton(PointerHookFilter.Hold.Scroll, held ? heldButtonHint : 0);
        UpdateRawWanted();
        if (on) scrollTicker.Start(); else { scrollTicker.Stop(); scrollBit = 0; }
        Log.Info(on ? "Scroll mode on" : "Scroll mode off");
        if (!quiet) FlashHud.Show(on ? "Scroll mode" : "Pointer mode");
    }

    /// <summary>About 125 times a second, on the ticker's thread: turn what the ball did into wheel steps.</summary>
    private void ScrollTick(double dt)
    {
        WheelUnits units;
        bool expired;
        lock (scrollGate)
        {
            var t = Now;
            units = scrollMode.Tick(t);
            expired = scrollMode.IdleExpired(t);
        }
        if (!units.IsZero)
        {
            InputSender.WheelUnits(units.Horizontal, units.Vertical);
            momentum.OnBallOutput(units.Horizontal, units.Vertical);
        }
        if (expired)
        {
            Log.Warn("Scroll mode ended: the ball was still for too long (its release was probably lost)");
            Post(() => SetScrollMode(false, false, null));
        }
    }

    // gestures

    private void GestureAction(ActionSpec spec, TriggerEvent source, bool down, string? device, int button)
    {
        if (down)
        {
            if (gesture.IsActive) return;
            gestureDevice = device;
            gestureBit = button;
            filter.SetHoldButton(PointerHookFilter.Hold.Gesture, button);
            gesture.Begin(source.Trigger, GestureSpec.From(spec), Now);
            Log.Info("Gesture started");
        }
        else
        {
            var outcome = gesture.End(source.Trigger, Now);
            gestureBit = 0;
            if (outcome is { } o) Log.Info($"Gesture ended: {o.Result}{(o.Direction is { } d ? " " + d.Key() : "")}");
        }
        filter.SetHoldButton(PointerHookFilter.Hold.Gesture, gesture.IsActive ? gestureBit : 0);
        UpdateTimer();
        UpdateRawWanted();
    }

    // actions ring

    private MonitorInfo? MonitorAt(int px, int py)
    {
        foreach (var m in monitors)
            if (px >= m.X && px < m.X + m.Width && py >= m.Y && py < m.Y + m.Height) return m;
        foreach (var m in monitors)
            if (m.Primary) return m;
        return monitors.Count > 0 ? monitors[0] : null;
    }

    private static PointD ToDip(int px, int py, MonitorInfo? m)
    {
        var scale = m is { Scale: > 0 } mm ? mm.Scale : 1.0;
        return new PointD(px / scale, py / scale);
    }

    private static RectD ToDipRect(MonitorInfo? m)
    {
        if (m is not { } mm) return new RectD(0, 0, System.Windows.SystemParameters.PrimaryScreenWidth, System.Windows.SystemParameters.PrimaryScreenHeight);
        var scale = mm.Scale > 0 ? mm.Scale : 1.0;
        return new RectD(mm.X / scale, mm.Y / scale, mm.Width / scale, mm.Height / scale);
    }

    private void ActionsRingAction(ActionSpec spec, TriggerEvent source, bool down, string? device)
    {
        if (source.Trigger == null) return;
        if (down)
        {
            if (ringHold.IsOpen) return;
            var (px, py) = PointerNative.Cursor();
            var mon = MonitorAt(px, py);
            var pressDip = ToDip(px, py, mon);
            var visibleDip = ToDipRect(mon);
            var ringSpec = ActionsRingSpec.From(spec);
            var session = new ActionsRingSession(ringSpec, pressDip, visibleDip, Now, host.HasHaptics(device));
            if (!ringHold.Open(session, source.Trigger, device)) return;
            var labels = ringSpec.Slots.Select(slot => slot.Kind == ActionKinds.None ? "" : PointerActions.ChoiceOf(slot) != null ? PointerActions.Summary(slot) : (ActionExecutor.Title(slot) ?? "")).ToList();
            ringOverlay.Show(session.Centre, session, labels);
            filter.SetRingWatch(true);
            Log.Info($"Actions Ring opened ({ringSpec.Slots.Count} slots)");
        }
        else
        {
            var outcome = ringHold.Release(source.Trigger);
            if (outcome == null) return;
            filter.SetRingWatch(false);
            ringOverlay.Hide();
            if (outcome is ActionsRingOutcome.Run run && ActionsRingSpec.OneShot(run.Action) is { } oneshot)
            {
                var err = host.RunOnce(oneshot);
                if (err != null) Log.Warn("Actions Ring slot could not run: " + err);
            }
        }
    }

    private void OnRingMove(int px, int py)
    {
        if (!ringHold.IsOpen) return;
        var pt = ToDip(px, py, MonitorAt(px, py));
        foreach (var ev in ringHold.Move(pt, Now))
        {
            switch (ev)
            {
                case ActionsRingEvent.Highlight h: ringOverlay.UpdateHighlight(h.Slot); break;
                case ActionsRingEvent.Tick tick: host.PlayHaptic(ringHold.Device, tick.Waveform); break;
            }
        }
    }

    private void OnTriggerInterrupted(Trigger trigger) => Post(() =>
    {
        if (ringHold.Interrupt(trigger)) { filter.SetRingWatch(false); ringOverlay.Hide(); }
    });

    /// <summary>Run a gesture's action as an instant press and release. Effects, slow pointer and scroll mode act as toggles.</summary>
    private void FireGestureAction(ActionSpec action)
    {
        var own = ActionExecutor.Run(action);
        if (own == null) return;
        if (own.Feature != "pointer") { host.RunOnce(own.Spec); return; }      // another feature's action, such as the ratchet toggle
        Dispatch(own.Kind, own.Spec, default, down: true);
        Dispatch(own.Kind, own.Spec, default, down: false);
    }

    // a hook-visible button came up: confirm any hold it started has ended (a second source for a lost release)

    private void ReleaseHeld(int button, string? device)
    {
        try
        {
            if (button <= 0) return;
            // The release of button N on another mouse is not this hold's release.
            if (scrollBit == button && scrollMode.Active && scrollMode.Held && Matches(device, scrollDevice)) { SetScrollMode(false, false, null); }
            if (slowBit == button && slowHeld && slowOn && Matches(device, slowFor)) { SetSlow(null, null); slowBit = 0; }
            if (effectsBit == button && effects.IsHolding && Matches(device, effectsDevice)) { effects.HoldUp(Now); effectsBit = 0; AfterEffects(); }
            if (gestureBit == button && gesture.IsActive && Matches(device, gestureDevice)) { gesture.Cancel(); gestureBit = 0; UpdateTimer(); UpdateRawWanted(); }
        }
        catch (Exception e) { Log.Error("Could not confirm a button release", e); }
    }
}
