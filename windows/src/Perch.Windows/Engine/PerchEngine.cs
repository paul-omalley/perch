using System.Collections.Concurrent;
using System.Diagnostics;
using Microsoft.Win32;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Elecom;
using Perch.Core.Input;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Windows.Actions;
using Perch.Windows.Elecom;

namespace Perch.Windows.Engine;

/// <summary>
/// The heart of Perch for Windows: holds the config, follows the foreground app, runs the ELECOM engine and the hooks,
/// and turns trigger events into actions. All actions run on one worker thread, in order, so a slow action can never
/// stall a hook or the driver reader.
/// </summary>
internal sealed class PerchEngine : IHookHost, IHookHostEx, IPerchHost, IDisposable
{
    private sealed class Held
    {
        public required ActionPlan Plan;
        public ActionPlan? Deferred;
        public bool Consumed;
        public bool Modified;
        public TriggerEvent Source;
        public double StartedAt;
        public PressTracker? Press;
        public PressPlan? PressPlan;
        public System.Threading.Timer? Timer;
    }

    /// <summary>A held shortcut is let go after this long, in case its release event was lost (an unplug, say).</summary>
    private const double MaxHoldSeconds = 30;

    private readonly string configPath;
    private readonly object configGate = new();
    private AppConfig config;
    private readonly ConcurrentDictionary<string, PlannedBindings> cache = new();
    private int generation;
    private readonly BlockingCollection<Action> work = new();
    private readonly Dictionary<Trigger, Held> held = new();     // worker thread only
    private readonly Thread worker;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly ForegroundTracker foreground = new();
    private readonly RawInputAttributor? attributor;
    private readonly HookEngine hooks;
    private readonly ElecomEngine elecom;
    private readonly System.Threading.Timer holdWatchdog;
    private FileSystemWatcher? watcher;
    private DateTime lastOwnWrite = DateTime.MinValue;
    private volatile bool paused;
    private volatile bool disposed;

    private readonly Dictionary<string, IFeatureActionHandler> handlers = new();
    private readonly object handlerGate = new();
    private readonly System.Windows.Threading.Dispatcher ui = System.Windows.Application.Current.Dispatcher;
    private readonly DpapiSecretStore secrets = new(Path.Combine(Paths.DataDir, "secrets.dat"));

    public event Action? StatusChanged;
    public event Action? ConfigChanged;
    public event Action<string?>? AppChanged;
    public event Action? PausedChanged;
    public event Action? SystemResumed;
    public event Action<string?, int, int>? RawMouseMove;

    public PerchEngine(string configPath)
    {
        this.configPath = configPath;
        config = LoadConfig();
        attributor = TryCreateAttributor();
        hooks = new HookEngine(this);
        hooks.Rewriter = new ShortcutTranslation(() => foreground.Current);
        elecom = new ElecomEngine(() => PlainResolved(DeviceKinds.IstPro).Raw);
        elecom.ButtonEvent += OnElecomButton;
        elecom.StatusChanged += () => StatusChanged?.Invoke();
        elecom.LinkLost += () => Enqueue(CancelAllHeld);
        foreground.Changed += app => { InvalidateCache(); elecom.Reapply(); StatusChanged?.Invoke(); AppChanged?.Invoke(app); };
        if (attributor != null) attributor.RawMove += (kind, dx, dy) => RawMouseMove?.Invoke(kind, dx, dy);
        usesModifiers = ModifierBindings.Read(config).Count > 0;
        worker = new Thread(WorkLoop) { IsBackground = true, Name = "Perch actions" };
        holdWatchdog = new System.Threading.Timer(_ => Enqueue(ReleaseStaleHolds), null, 5000, 5000);
    }

    private static RawInputAttributor? TryCreateAttributor()
    {
        try { return new RawInputAttributor(); }
        catch (Exception e) { Log.Error("Raw Input attribution unavailable", e); return null; }
    }

    private AppConfig LoadConfig()
    {
        try { return ConfigStore.LoadOrCreate(configPath); }
        catch (Exception e)
        {
            Log.Error("Could not read the config; using the starter config in memory (the file is left untouched)", e);
            return AppConfig.Starter();
        }
    }

    // ---- public surface for the tray and settings

    public AppConfig Config { get { lock (configGate) return config; } }
    public string ConfigPath => configPath;
    public string DataDir => Paths.DataDir;
    public ISecretStore Secrets => secrets;
    public string? RecentMouse => attributor?.RecentKind;
    public void RunOnUi(Action action) => ui.BeginInvoke(action);
    public void NotifyStatusChanged() => StatusChanged?.Invoke();

    public void Fire(TriggerEvent e) => Post(e);

    public void RegisterActionHandler(IFeatureActionHandler handler) { lock (handlerGate) handlers[handler.Kind] = handler; }
    private Func<string?, bool>? hasHaptics;
    private Action<string?, int>? playHaptic;
    private Func<IReadOnlyList<EasySwitchDeviceSnapshot>>? easySwitchDevices;
    private Func<int, string?, bool, Task<(bool Ok, string Message)>>? switchEasySwitchHost;
    public event Action<Trigger>? TriggerInterrupted;
    public void RegisterHaptics(Func<string?, bool> hasHaptics, Action<string?, int> playHaptic) { this.hasHaptics = hasHaptics; this.playHaptic = playHaptic; }
    public bool HasHaptics(string? deviceKind) => hasHaptics?.Invoke(deviceKind) ?? false;
    public void PlayHaptic(string? deviceKind, int waveform) => playHaptic?.Invoke(deviceKind, waveform);
    public void RegisterEasySwitch(Func<IReadOnlyList<EasySwitchDeviceSnapshot>> listDevices, Func<int, string?, bool, Task<(bool Ok, string Message)>> switchHost)
    {
        easySwitchDevices = listDevices;
        switchEasySwitchHost = switchHost;
    }
    public IReadOnlyList<EasySwitchDeviceSnapshot> EasySwitchDevices() => easySwitchDevices?.Invoke() ?? Array.Empty<EasySwitchDeviceSnapshot>();
    public Task<(bool Ok, string Message)> SwitchEasySwitchHostAsync(int hostIndex, string? deviceKind, bool allowHostSwitch) =>
        switchEasySwitchHost?.Invoke(hostIndex, deviceKind, allowHostSwitch)
        ?? Task.FromResult((false, "No Logitech Easy-Switch device is connected."));
    public void InterruptTrigger(Trigger trigger) => TriggerInterrupted?.Invoke(trigger);
    private sealed class HyperHookAdapter : IHyperKeyHook
    {
        private readonly Func<ushort, uint, uint, bool, bool> onKey;
        private readonly Action onMouseDown;
        public HyperHookAdapter(Func<ushort, uint, uint, bool, bool> onKey, Action onMouseDown) { this.onKey = onKey; this.onMouseDown = onMouseDown; }
        public bool OnKey(ushort vk, uint scanCode, uint flags, bool down) => onKey(vk, scanCode, flags, down);
        public void OnMouseDown() => onMouseDown();
    }
    public void SetHyperKeyHook(Func<ushort, uint, uint, bool, bool>? onKey, Action? onMouseDown) =>
        hooks.HyperHook = onKey != null && onMouseDown != null ? new HyperHookAdapter(onKey, onMouseDown) : null;
    public void AddPointerFilter(IPointerFilter filter) => hooks.AddFilter(filter);
    public void RemovePointerFilter(IPointerFilter filter) => hooks.RemoveFilter(filter);
    public string? CurrentApp => foreground.Current;
    public bool HooksInstalled => hooks.Installed;
    public string ElecomStatus => "ELECOM driver not used: IST Pro buttons 6 to 8 are keys stored on the mouse";

    public bool IsPaused
    {
        get => paused;
        set
        {
            if (paused == value) return;
            paused = value;
            if (value) Enqueue(CancelAllHeld);
            elecom.SetPaused(value);
            Log.Info(value ? "Perch paused" : "Perch resumed");
            StatusChanged?.Invoke();
            PausedChanged?.Invoke();
        }
    }

    public void SetPaused(bool value) => IsPaused = value;

    /// <summary>Reset the ELECOM driver and set it up again.</summary>
    public void ResetElecom() => elecom.RequestReset();

    public void Start()
    {
        worker.Start();
        hooks.Start();
        // The ELECOM engine is deliberately not started: configuring ELECOM's filter driver blue screened the PC.
        // IST Pro buttons 6 to 8 arrive as keys stored on the mouse (IstProOnboardKeys).
        WatchConfig();
        SystemEvents.PowerModeChanged += OnPowerModeChanged;
        SystemEvents.SessionSwitch += OnSessionSwitch;
        Log.Info("Perch engine started");
    }

    private void OnPowerModeChanged(object? sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Suspend)
        {
            Log.Info("Suspending: cancelling held actions and active modes");
            Enqueue(CancelAllHeld);
            RunOnUi(() => SystemResumed?.Invoke());
            return;
        }
        if (e.Mode != PowerModes.Resume) return;
        Log.Info("Resumed from sleep: reinstalling the hooks and re-checking the driver");
        Enqueue(CancelAllHeld);
        RunOnUi(() => SystemResumed?.Invoke());
        hooks.Reinstall();
        elecom.Reapply();
    }

    private void OnSessionSwitch(object? sender, SessionSwitchEventArgs e)
    {
        if (e.Reason is SessionSwitchReason.SessionLock or SessionSwitchReason.ConsoleDisconnect or SessionSwitchReason.RemoteDisconnect or SessionSwitchReason.SessionLogoff)
        {
            Log.Info($"Session event ({e.Reason}): cancelling held actions and active modes");
            Enqueue(CancelAllHeld);
            RunOnUi(() => SystemResumed?.Invoke());
            return;
        }
        if (e.Reason != SessionSwitchReason.SessionUnlock && e.Reason != SessionSwitchReason.ConsoleConnect && e.Reason != SessionSwitchReason.RemoteConnect) return;
        Log.Info("Session came back: reinstalling the hooks and re-checking the driver");
        Enqueue(CancelAllHeld);
        RunOnUi(() => SystemResumed?.Invoke());
        hooks.Reinstall();
        elecom.Reapply();
    }

    /// <summary>
    /// Let go of everything that is held down (buttons, keys, drags) and tell every feature to do the same: the Mac's <c>engine.cancelEverything()</c>, called before
    /// "Reset everything to defaults" swaps the whole config, so nothing is left pressed by a binding that is about to disappear.
    /// </summary>
    public void CancelEverything()
    {
        Enqueue(CancelAllHeld);
        RunOnUi(() => SystemResumed?.Invoke());
    }

    /// <summary>Replace the config (after an edit in the settings window), optionally saving it.</summary>
    public void UpdateConfig(AppConfig newConfig, bool save = true)
    {
        lock (configGate) config = newConfig;
        InvalidateCache();
        if (save)
        {
            try { lastOwnWrite = DateTime.UtcNow; ConfigStore.Save(newConfig, configPath); }
            catch (Exception e) { Log.Error("Could not save the config", e); }
        }
        elecom.Reapply();
        StatusChanged?.Invoke();
        ConfigChanged?.Invoke();
    }

    private void InvalidateCache()
    {
        Interlocked.Increment(ref generation);
        cache.Clear();
        lock (configGate) usesModifiers = ModifierBindings.Read(config).Count > 0;
    }

    private void WatchConfig()
    {
        try
        {
            var dir = Path.GetDirectoryName(configPath)!;
            Directory.CreateDirectory(dir);
            watcher = new FileSystemWatcher(dir, Path.GetFileName(configPath)) { NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.FileName };
            FileSystemEventHandler changed = (_, _) => ReloadFromDisk();
            watcher.Changed += changed;
            watcher.Created += changed;
            watcher.Renamed += (_, _) => ReloadFromDisk();            // editors that save by renaming a temp file over the config
            watcher.EnableRaisingEvents = true;
        }
        catch (Exception e) { Log.Warn("Cannot watch the config file: " + e.Message); }
    }

    private void ReloadFromDisk()
    {
        if ((DateTime.UtcNow - lastOwnWrite).TotalSeconds < 2) return;
        Thread.Sleep(400);                                             // let the writer finish
        try
        {
            var c = ConfigStore.Decode(File.ReadAllText(configPath));
            Log.Info("Config file changed on disk; reloaded");
            UpdateConfig(c, save: false);
        }
        catch (Exception e) { Log.Warn("Config file changed but could not be read yet: " + e.Message); }
    }

    // ---- resolving bindings

    private volatile bool usesModifiers;

    /// <summary>The chord-starting buttons that are down. Written on the thread that reports the press, so the very next event sees it.</summary>
    private readonly System.Collections.Concurrent.ConcurrentDictionary<Trigger, byte> heldStarters = new();

    private static ResolvedBindings WithChords(AppConfig c, ResolvedBindings resolved, string? device, string? app, Trigger[] down)
    {
        var all = ModifierBindings.Read(c);
        var map = resolved.Pairs.ToDictionary(p => p.Key, p => p.Value);
        // A starter with no action of its own still has to be taken over, so it replays its ordinary click when let go alone.
        foreach (var s in ModifierBindings.Starters(all, device, app))
            if (s.Kind == Trigger.HidBit && (!map.TryGetValue(s, out var own) || !ActionPlanner.IsRunnable(own.Action)))
                map[s] = new ButtonBinding(s, new ActionSpec { Kind = ActionKinds.MouseClick, Button = s.Value });
        return ModifierBindings.Overlay(new ResolvedBindings(map), ModifierBindings.MatchChords(all, device, app, down));
    }

    /// <summary>Queue the event with the chord buttons that were down when it happened: the worker may run it after they are let go.</summary>
    private void Post(TriggerEvent e)
    {
        var down = heldStarters.Keys.OrderBy(t => t.Value).ToArray();
        NoteStarter(e);
        Enqueue(() => Handle(e, down));
    }

    private void NoteStarter(TriggerEvent e)
    {
        if (!e.Down) { heldStarters.TryRemove(e.Trigger, out _); return; }
        if (!usesModifiers) return;
        AppConfig c;
        lock (configGate) c = config;
        if (ModifierBindings.Starters(ModifierBindings.Read(c), e.Device, Profiled(c, foreground.Current)).Contains(e.Trigger)) heldStarters[e.Trigger] = 0;
    }

    // Removing an app's profile retires its modifier entries too, and undoing the removal brings them back.
    private static string? Profiled(AppConfig c, string? app) => c.Profiles.Any(p => p.App == app) ? app : null;

    /// <summary>Whether this press runs an entry that needs modifiers, which must then be lifted so they do not join what is sent.</summary>
    private bool IsModified(TriggerEvent e)
    {
        if (!usesModifiers) return false;
        var mods = InputSender.HeldModifierNames();
        if (mods.Count == 0) return false;
        AppConfig c;
        lock (configGate) c = config;
        return ModifierBindings.Match(ModifierBindings.Read(c), e.Device, Profiled(c, foreground.Current), mods).Any(m => m.Trigger == e.Trigger);
    }

    public PlannedBindings PlainResolved(string? device)
    {
        AppConfig c;
        lock (configGate) c = config;
        return new PlannedBindings(c.Resolve(device, foreground.Current));
    }

    public PlannedBindings Resolved(string? device) => ResolvedWith(device, heldStarters.Keys.OrderBy(t => t.Value).ToArray());

    private PlannedBindings ResolvedWith(string? device, Trigger[] down)
    {
        var app = foreground.Current;
        var mods = usesModifiers ? InputSender.HeldModifierNames() : Array.Empty<string>();
        var key = (device ?? "") + "|" + (app ?? "") + "|" + string.Join("+", mods) + "|" + string.Join("+", down.Select(t => t.Value));
        if (cache.TryGetValue(key, out var hit)) return hit;
        var gen = Volatile.Read(ref generation);
        AppConfig c;
        lock (configGate) c = config;
        var resolved = c.Resolve(device, app);
        if (mods.Count > 0) resolved = ModifierBindings.Overlay(resolved, ModifierBindings.Match(ModifierBindings.Read(c), device, Profiled(c, app), mods));
        if (usesModifiers) resolved = WithChords(c, resolved, device, Profiled(c, app), down);
        var built = new PlannedBindings(resolved);
        if (gen == Volatile.Read(ref generation)) cache[key] = built;      // do not cache a result built from a config that has since changed
        return built;
    }

    // ---- IHookHost (called on the hook thread: keep it quick)

    bool IHookHost.Paused => paused;
    string? IHookHost.RecentDevice => attributor?.RecentKind;
    // ---- opt-in raw input requests

    private RawKeyboardMonitor? keyMonitor;

    public IDisposable RequestRawMouseMoves()
    {
        RawInputAttributor.AddRawMoveDemand(1);
        return new RequestHandle(() => RawInputAttributor.AddRawMoveDemand(-1));
    }

    public IDisposable RequestKeyPresses(IReadOnlyCollection<string> kinds, Action<KeyPress> sink)
    {
        keyMonitor ??= new RawKeyboardMonitor();
        var inner = keyMonitor.Add(kinds, sink);
        return new RequestHandle(() => RunOnUi(inner.Dispose));
    }

    private sealed class RequestHandle : IDisposable
    {
        private Action? release;
        public RequestHandle(Action release) { this.release = release; }
        public void Dispose() { var r = Interlocked.Exchange(ref release, null); r?.Invoke(); }
    }

    string? IHookHostEx.RecentMoveDevice => attributor?.RecentMoveKind;

    // The hooks only ever see the middle and side buttons, wheel and tilt, so a bad binding cannot take left or right click.
    bool IHookHost.IsBound(string? device, Trigger trigger) => Resolved(device).IsBound(trigger);

    void IHookHost.Fire(TriggerEvent e) => Post(e);

    // ---- ELECOM driver events (called on the reader thread)

    private void OnElecomButton(ElecomButtonEvent e)
    {
        if (paused) return;
        var ev = new TriggerEvent(DeviceKinds.IstPro, Trigger.Button(e.Slot), e.Pressed, false);
        Post(ev);
    }

    // ---- the worker thread

    private void Enqueue(Action a)
    {
        if (disposed) return;
        try { work.Add(a); }
        catch (InvalidOperationException) { /* shutting down */ }
    }

    private void WorkLoop()
    {
        foreach (var item in work.GetConsumingEnumerable())
        {
            try { item(); }
            catch (Exception e) { Log.Error("Action worker failed", e); }
        }
    }

    private double Now => clock.Elapsed.TotalSeconds;

    private void Handle(TriggerEvent e, Trigger[] down)
    {
        var planned = ResolvedWith(e.Device, down).Get(e.Trigger);

        if (e.Down)
        {
            if (planned is not { Runnable: true })
            {
                Log.Info($"{DeviceKinds.Title(e.Device)}: {ControlCatalog.Title(e.Trigger, e.Device)} pressed, no action here, ignored");
                return;
            }
            if (held.ContainsKey(e.Trigger)) return;                      // auto-repeat of a button that is already down
            Log.Info($"{DeviceKinds.Title(e.Device)}: {ControlCatalog.Title(e.Trigger, e.Device)} -> {Perch.Core.Catalog.ActionCatalog.Title(planned.Binding.Action)}  [{CurrentApp ?? "?"}]");
            if (usesModifiers)
            {
                AppConfig c;
                lock (configGate) c = config;
                var all = ModifierBindings.Read(c);
                var app = Profiled(c, foreground.Current);
                var chords = ModifierBindings.MatchChords(all, e.Device, app, down).Where(m => m.Trigger == e.Trigger).ToList();
                foreach (var chord in chords)
                    if (held.TryGetValue(chord.Hold!, out var starter)) starter.Consumed = true;
                // A button that completes a chord runs at once, even if it also starts another.
                if (chords.Count == 0 && !e.Instant && ModifierBindings.Starters(all, e.Device, app).Contains(e.Trigger))
                {
                    held[e.Trigger] = new Held { Plan = new NothingPlan(), Deferred = planned.Plan, Modified = IsModified(e), Source = e, StartedAt = Now };
                    return;
                }
            }
            // Feature actions (effects, ring and so on) send no keys, so the held modifiers are left alone for them.
            using (var lift = IsModified(e) && planned.Plan is not FeaturePlan ? InputSender.LiftModifiers() : null)
            {
                // A modified shortcut is tapped rather than held: letting it go later would release a modifier still being held.
                if (lift != null && planned.Plan is ChordPlan chord) { InputSender.Tap(chord.Keys); held[e.Trigger] = new Held { Plan = new NothingPlan(), Source = e, StartedAt = Now }; }
                else Begin(e, planned.Plan);
                if (e.Instant) End(e.Trigger);                            // a wheel notch is a press and release in one
            }
        }
        else End(e.Trigger);
    }

    private void Begin(TriggerEvent e, ActionPlan plan)
    {
        var trigger = e.Trigger;
        switch (plan)
        {
            case FeaturePlan fp:
            {
                IFeatureActionHandler? h;
                lock (handlerGate) handlers.TryGetValue(fp.Kind, out h);
                if (h == null) { Log.Warn($"No feature handles the action kind '{fp.Kind}'"); return; }
                h.Down(fp.Spec, e);
                held[trigger] = new Held { Plan = plan, Source = e, StartedAt = Now };
                break;
            }

            case ChordPlan c:
                InputSender.ChordDown(c.Keys);
                held[trigger] = new Held { Plan = plan, Source = e, StartedAt = Now };
                break;

            case PressPlan p:
            {
                var tracker = new PressTracker(p.LongSeconds);
                tracker.Down(Now);
                var h = new Held { Plan = plan, Source = e, StartedAt = Now, Press = tracker, PressPlan = p };
                h.Timer = new System.Threading.Timer(_ => Enqueue(() => TickPress(trigger)), null, 25, 25);
                held[trigger] = h;
                break;
            }

            default:
                ActionRunner.Run(plan);
                held[trigger] = new Held { Plan = plan, Source = e, StartedAt = Now };   // remembered so the matching release is consumed
                break;
        }
    }

    private void TickPress(Trigger trigger)
    {
        if (!held.TryGetValue(trigger, out var h) || h.Press == null || h.PressPlan == null) return;
        if (h.Press.Tick(Now) == PressTracker.Result.Long) RunPressHalf(h.PressPlan.Long);
    }

    private void RunPressHalf(ActionPlan? half)
    {
        if (half is FeaturePlan fp)
        {
            IFeatureActionHandler? fh;
            lock (handlerGate) handlers.TryGetValue(fp.Kind, out fh);
            fh?.Down(fp.Spec, default); fh?.Up(fp.Spec, default);
        }
        else if (half is ChordPlan c) InputSender.Tap(c.Keys);                 // a press-and-hold half is only ever tapped
        else if (half != null) ActionRunner.Run(half);
    }

    /// <summary>Run an action once, as if its button was pressed and let go (automation: the perch tool, links and the Stream Deck). Call it on the UI thread.</summary>
    public string? RunOnce(ActionSpec spec)
    {
        var plan = ActionPlanner.Plan(spec);
        switch (plan)
        {
            case UnavailablePlan u: return u.Reason;
            case NothingPlan: return null;
            case FeaturePlan fp:
            {
                IFeatureActionHandler? fh;
                lock (handlerGate) handlers.TryGetValue(fp.Kind, out fh);
                if (fh == null) return $"Nothing handles the action kind '{fp.Kind}'.";
                if (fp.Kind == "micHold") return "Push-to-talk and push-to-mute need a held button.";
                fh.Down(fp.Spec, default); fh.Up(fp.Spec, default);
                return null;
            }
            case PressPlan p: RunPressHalf(p.Short ?? p.Long); return null;
            case ChordPlan c: InputSender.Tap(c.Keys); return null;
            default: ActionRunner.Run(plan); return null;
        }
    }

    private void End(Trigger trigger)
    {
        if (!held.Remove(trigger, out var h)) return;
        h.Timer?.Dispose();
        if (h.Deferred != null)
        {
            // A chord starter let go on its own runs its action now, as a press and release.
            if (h.Consumed) return;
            using var lift = h.Modified && h.Deferred is not FeaturePlan ? InputSender.LiftModifiers() : null;
            if (lift != null && h.Deferred is ChordPlan keys) InputSender.Tap(keys.Keys);
            else { Begin(h.Source, h.Deferred); End(trigger); }
            return;
        }
        switch (h.Plan)
        {
            case FeaturePlan fp:
            {
                IFeatureActionHandler? fh;
                lock (handlerGate) handlers.TryGetValue(fp.Kind, out fh);
                fh?.Up(fp.Spec, h.Source);
                break;
            }
            case ChordPlan c: InputSender.ChordUp(c.Keys); break;
            case PressPlan p when h.Press != null:
            {
                var result = h.Press.Up(Now);
                if (result == PressTracker.Result.Short) RunPressHalf(p.Short);
                else if (result == PressTracker.Result.Long) RunPressHalf(p.Long);
                break;
            }
        }
    }

    /// <summary>Let go of everything that is held without running any action: keys up, timers off. Used on pause, on losing the driver and on exit.</summary>
    private void CancelAllHeld()
    {
        foreach (var (trigger, h) in held.ToList())
        {
            h.Timer?.Dispose();
            if (h.Plan is ChordPlan c) InputSender.ChordUp(c.Keys);
            else if (h.Plan is FeaturePlan fp) { IFeatureActionHandler? fh; lock (handlerGate) handlers.TryGetValue(fp.Kind, out fh); fh?.Cancel(fp.Spec, h.Source); }
            held.Remove(trigger);
        }
        heldStarters.Clear();
    }

    private void ReleaseStaleHolds()
    {
        foreach (var (trigger, h) in held.ToList())
        {
            if (h.Plan is FeaturePlan) continue;                 // features (scroll mode, gestures) keep their own safety limits and always get their release
            if (Now - h.StartedAt < MaxHoldSeconds) continue;
            Log.Warn($"Releasing {trigger}: held for over {MaxHoldSeconds:0} seconds (its release was probably lost)");
            h.Timer?.Dispose();
            if (h.Plan is ChordPlan c) InputSender.ChordUp(c.Keys);
            held.Remove(trigger);
            heldStarters.TryRemove(trigger, out _);
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        try { watcher?.Dispose(); } catch { }
        SystemEvents.PowerModeChanged -= OnPowerModeChanged;
        SystemEvents.SessionSwitch -= OnSessionSwitch;
        holdWatchdog.Dispose();
        // Stop the sources first, so nothing new can be pressed, then let go of anything held, then stop the worker.
        hooks.Dispose();
        elecom.Dispose();
        foreground.Dispose();
        attributor?.Dispose();
        keyMonitor?.Dispose();
        try { work.Add(CancelAllHeld); } catch (InvalidOperationException) { }
        disposed = true;
        work.CompleteAdding();
        worker.Join(2000);
    }
}
