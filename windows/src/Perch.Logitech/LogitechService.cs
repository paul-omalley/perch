using Perch.Platform.Ui;
using System.Diagnostics;
using System.Text;
using System.Text.Json;
using Perch.Core.Actions;
using Perch.Core.Config;
using Perch.Core.Input;
using Perch.Logitech.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Hid;

namespace Perch.Logitech;

/// <summary>One Logitech device on a link, with the single-file queue its operations run through.</summary>
internal sealed class LogitechDevice : IHidppLine
{
    public HidppLink Link { get; }
    public byte Index { get; }
    public HidppDevice Dev { get; }
    public string Key => $"{Link.Key}:{Index}";
    private readonly SemaphoreSlim gate = new(1, 1);
    public readonly object NoticeGate = new();
    public volatile bool ReconnectPending;
    /// <summary>Do not try to change what is taken over on this device before this time (UTC ticks): it did not answer, so it is probably asleep.</summary>
    public long BackoffUntilTicks;

    public LogitechDevice(HidppLink link, byte index)
    {
        Link = link; Index = index;
        Dev = new HidppDevice(this);
    }

    public Task<byte[]?> Send(byte featureIndex, byte function, byte[] parameters, int timeoutMs) =>
        Link.Send(Index, featureIndex, function, parameters, timeoutMs);

    public Task Delay(int milliseconds) => Task.Delay(milliseconds);

    public void Log(string text) => Platform.Log.Info($"logitech: {(Dev.S.Name.Length > 0 ? Dev.S.Name : "slot " + Index)}: {text}");

    /// <summary>Run one operation on this device at a time, so a settings write never interleaves with a status read or a takeover.</summary>
    public async Task RunExclusive(Func<Task> work, int waitMs = -1)
    {
        if (!await gate.WaitAsync(waitMs).ConfigureAwait(false)) return;
        try { await work().ConfigureAwait(false); }
        catch (Exception e) { Platform.Log.Error($"logitech: {Dev.Name} operation failed", e); }
        finally { gate.Release(); }
    }

    public async Task<T?> RunExclusiveResult<T>(Func<Task<T>> work)
    {
        await gate.WaitAsync().ConfigureAwait(false);
        try { return await work().ConfigureAwait(false); }
        catch (Exception e) { Platform.Log.Error($"logitech: {Dev.Name} operation failed", e); return default; }
        finally { gate.Release(); }
    }
}

/// <summary>
/// Talks HID++ 2.0 to Logitech devices through their receivers (and Bluetooth, if Windows lets it). It does three jobs: it finds the
/// devices and learns what each one is and which controls it has; it "diverts" the controls that have a binding, which makes the
/// device report them to Perch instead of doing its own thing (the rest are left strictly alone); and it turns those reports into
/// presses and releases of <c>Trigger(control, cid)</c>. It also reads and writes the device settings the person has chosen.
///
/// Everything slow runs on the thread pool; nothing here is called from, or waits on, the UI thread (a device that does not answer
/// only costs its request timeout). The only things written to a device are: what the person changed (to that device's kind only),
/// the controls with a binding (taken over, and handed back when unbound, on pause and on exit), and, for a gaming mouse Perch
/// switched to host mode, putting it back on its own profile on the way out.
/// </summary>
internal sealed class LogitechService
{
    private const int RescanSeconds = 10, StatusSeconds = 120;

    private readonly IPerchHost host;
    private readonly object gate = new();
    private readonly object reconcileGate = new();
    private readonly List<HidppLink> links = new();
    private readonly Dictionary<string, LogitechDevice> devices = new();
    private readonly HashSet<string> discovering = new();
    private readonly Dictionary<string, string> openFailures = new();
    private readonly List<string> interfaceNotes = new();
    private System.Threading.Timer? rescanTimer, statusTimer, divertTimer, settingsTimer;
    private Dictionary<string, JsonElement> lastSettings = new();
    private string lastSignature = "";
    private volatile bool stopping;
    private volatile bool started;
    private Conflicts.State conflicts;
    private int lastAliasCount = -1;

    /// <summary>The set of devices, or what the Home page shows about them, changed. Raised on a thread-pool thread.</summary>
    public event Action? Changed;

    public LogitechService(IPerchHost host) { this.host = host; }

    public Conflicts.State Running => conflicts;

    // ------------------------------------------------------------------ start and stop

    public void Start()
    {
        if (started) return;
        started = true;
        LogitechRegistration.RegisterKinds();
        host.RegisterActionHandler(new HapticActionHandler(this));
        host.RegisterActionHandler(new RatchetActionHandler(this));
        host.RegisterHaptics(HasHaptics, (kind, waveform) => PlayHaptic(waveform, kind));
        host.RegisterEasySwitch(EasySwitchDevices, SwitchEasySwitchHostAsync);
        lastSettings = DeviceSettingsStore.ReadRaw(host.Config);       // what is stored at start-up is not "a change"
        host.ConfigChanged += OnConfigChanged;
        host.AppChanged += OnAppChanged;
        host.PausedChanged += OnPausedChanged;
        host.SystemResumed += OnSystemResumed;
        HidWatcher.Instance.Changed += OnHidChanged;
        HidWatcher.Instance.Start();

        divertTimer = new System.Threading.Timer(_ => Guard(() => ReconcileDiverts()), null, Timeout.Infinite, Timeout.Infinite);
        settingsTimer = new System.Threading.Timer(_ => Guard(() => ReconcileSettings()), null, Timeout.Infinite, Timeout.Infinite);
        // A device that was asleep when we looked is found when it next answers.
        rescanTimer = new System.Threading.Timer(_ => Guard(Rescan), null, RescanSeconds * 1000, RescanSeconds * 1000);
        // Batteries change slowly: look every couple of minutes.
        statusTimer = new System.Threading.Timer(_ => Guard(RefreshAll), null, StatusSeconds * 1000, StatusSeconds * 1000);

        var snapshot = HidWatcher.Instance.Snapshot;
        RunAsync(() => { UpdateConflicts(); Reconcile(snapshot); return Task.CompletedTask; });
    }

    /// <summary>
    /// Hand everything back and close. The UI thread waits about a second at most: the slow part (a device that has gone to sleep, or a
    /// write to a mouse's memory that must finish first) runs on a worker, and the links are closed only when that is done.
    /// </summary>
    public void Stop()
    {
        if (!started) return;
        stopping = true;
        host.ConfigChanged -= OnConfigChanged;
        host.AppChanged -= OnAppChanged;
        host.PausedChanged -= OnPausedChanged;
        host.SystemResumed -= OnSystemResumed;
        HidWatcher.Instance.Changed -= OnHidChanged;
        rescanTimer?.Dispose(); statusTimer?.Dispose(); divertTimer?.Dispose(); settingsTimer?.Dispose();

        List<LogitechDevice> all;
        lock (gate) all = devices.Values.Where(d => d.Dev.S.Ready).ToList();
        foreach (var d in all) ReleaseHeld(d);                            // nothing may stay "down" in the engine
        var worker = Task.Run(async () =>
        {
            try
            {
                var clock = Stopwatch.StartNew();
                bool Expired() => clock.ElapsedMilliseconds > 3000;
                await Task.WhenAll(all.Select(async d =>
                {
                    // A write to the mouse's memory is never cut off: wait for it, and say so. Anything else gets a short wait, then is given back regardless.
                    if (d.Dev.S.Writing)
                    {
                        d.Dev.S.Status.Note = "Finishing a write to the mouse";
                        Log.Info("logitech: waiting for a write to the mouse's memory to finish before closing");
                        await d.RunExclusive(() => Diverts.ReleaseAll(d.Dev, restoreHostMode: true, () => false), 60000).ConfigureAwait(false);
                    }
                    else
                    {
                        await d.RunExclusive(() => Diverts.ReleaseAll(d.Dev, restoreHostMode: true, Expired), 500).ConfigureAwait(false);
                        if (d.Dev.S.Applied.Count > 0 || d.Dev.S.Attempted.Count > 0 || d.Dev.S.ThumbDiverted || d.Dev.S.HostModeByPerch)
                            await Diverts.ReleaseAll(d.Dev, true, Expired).ConfigureAwait(false);
                    }
                })).ConfigureAwait(false);
            }
            catch (Exception e) { Log.Warn("logitech: handing controls back: " + e.Message); }
            finally
            {
                List<HidppLink> toClose;
                lock (gate) { toClose = links.ToList(); links.Clear(); devices.Clear(); }
                foreach (var l in toClose) { l.Notice -= OnNotice; l.Closed -= OnLinkClosed; l.Dispose(); }
                Log.Info("logitech: stopped");
            }
        });
        try { worker.Wait(1000); } catch (Exception e) { Log.Warn("logitech: stopping: " + e.Message); }
        if (!worker.IsCompleted) Log.Info("logitech: still handing controls back in the background");
    }

    private static void Guard(Action a)
    {
        try { a(); } catch (Exception e) { Log.Error("logitech: background work failed", e); }
    }

    /// <summary>Run slow work on the thread pool, never on the caller's thread, and never let it throw.</summary>
    private static void RunAsync(Func<Task> work) => Task.Run(async () =>
    {
        try { await work().ConfigureAwait(false); }
        catch (Exception e) { Log.Error("logitech: background work failed", e); }
    });

    // ------------------------------------------------------------------ links

    private void OnHidChanged(IReadOnlyList<HidInfo> snapshot) => Guard(() => Reconcile(snapshot));

    /// <summary>Open the HID++ channels that have appeared and close the ones that have gone.</summary>
    private void Reconcile(IReadOnlyList<HidInfo> snapshot)
    {
        if (stopping) return;
        var openClock = Stopwatch.StartNew();
        lock (reconcileGate)
        {
            var groups = new Dictionary<string, (HidInfo? Long, HidInfo? Short)>();
            var notes = new List<string>();
            foreach (var info in snapshot)
            {
                if (info.Vid != Channels.LogitechVendor) continue;
                var kind = Channels.Classify(info.Vid, info.UsagePage, info.Usage, info.InputLength, info.OutputLength);
                notes.Add(Channels.Describe(info.Vid, info.Pid, info.UsagePage, info.Usage, info.InputLength, info.OutputLength, kind) + (string.IsNullOrEmpty(info.Product) ? "" : " " + info.Product));
                if (kind == ChannelKind.None) continue;
                var key = Channels.GroupKey(info.Path);
                groups.TryGetValue(key, out var g);
                groups[key] = kind == ChannelKind.Long ? (info, g.Short) : (g.Long, info);
            }
            lock (gate) { interfaceNotes.Clear(); interfaceNotes.AddRange(notes); }

            List<HidppLink> existing;
            lock (gate) existing = links.ToList();
            foreach (var link in existing)
                if (!groups.TryGetValue(link.Key, out var g) || g.Long == null) RemoveLink(link, "its HID interface went away");

            foreach (var (key, (longInfo, shortInfo)) in groups)
            {
                if (longInfo == null) continue;
                lock (gate) if (links.Any(l => l.Key == key)) continue;
                var link = HidppLink.Open(key, longInfo, shortInfo, out var error);
                if (link == null)
                {
                    var text = $"error {error}";
                    if (!openFailures.TryGetValue(key, out var seen) || seen != text)
                    {
                        openFailures[key] = text;
                        Log.Warn($"logitech: could not open the HID++ channel of {longInfo.Product ?? "a Logitech device"} ({longInfo.Id}): {text}");
                    }
                    continue;
                }
                openFailures.Remove(key);
                link.Notice += OnNotice;
                link.Closed += OnLinkClosed;
                lock (gate) links.Add(link);
                Log.Info($"logitech: HID++ interface: {link.Label} ({link.ConnectionName}, {(link.HasShortChannel ? "short and long channels" : "long channel only")}) opened in {openClock.ElapsedMilliseconds} ms");
                RunAsync(() => ScanLink(link));
            }
        }
        RaiseChangedIfNeeded();
    }

    private void OnLinkClosed(HidppLink link) => Guard(() => RemoveLink(link, "it closed"));

    private void RemoveLink(HidppLink link, string why)
    {
        List<LogitechDevice> gone;
        lock (gate)
        {
            if (!links.Remove(link)) return;
            gone = devices.Values.Where(d => d.Link == link).ToList();
            foreach (var d in gone) devices.Remove(d.Key);
        }
        foreach (var d in gone) ReleaseHeld(d);
        link.Notice -= OnNotice; link.Closed -= OnLinkClosed;
        try { link.Dispose(); } catch (Exception e) { Log.Warn("logitech: closing a link: " + e.Message); }
        Log.Info($"logitech: HID++ interface removed: {link.Label} ({why})");
        RaiseChangedIfNeeded();
    }

    // ------------------------------------------------------------------ discovery

    private async Task ScanLink(HidppLink link)
    {
        var clock = Stopwatch.StartNew();
        try { await ScanSlots(link).ConfigureAwait(false); }
        finally { Log.Info($"logitech: first look at {link.Label} took {clock.ElapsedMilliseconds} ms"); }
    }

    private async Task ScanSlots(HidppLink link)
    {
        if (link.IsReceiver)
            // All six slots at once: an empty one takes its full timeout to give up (or an error answer if the receiver sends one).
            await Task.WhenAll(Enumerable.Range(1, 6).Select(i => DiscoverAsync(link, (byte)i, pingTries: 3))).ConfigureAwait(false);
        else
            await DiscoverAsync(link, Hidpp.BluetoothIndex, pingTries: 3).ConfigureAwait(false);
    }

    private void Rescan()
    {
        if (stopping) return;
        UpdateConflicts();
        Reconcile(HidWatcher.Instance.Snapshot);        // cheap and idempotent: picks up an interface that would not open, or one replugged between two polls
        List<HidppLink> current;
        lock (gate) current = links.ToList();
        foreach (var link in current)
        {
            var indexes = link.IsReceiver ? Enumerable.Range(1, 6).Select(i => (byte)i) : new[] { Hidpp.BluetoothIndex };
            foreach (var index in indexes)
            {
                bool known;
                lock (gate) known = devices.TryGetValue($"{link.Key}:{index}", out var d) && d.Dev.S.Ready;
                var l = link; var i = index;
                if (!known) RunAsync(() => DiscoverAsync(l, i, pingTries: 1));
            }
        }
    }

    private async Task DiscoverAsync(HidppLink link, byte index, int pingTries)
    {
        if (stopping) return;
        var key = $"{link.Key}:{index}";
        LogitechDevice ld;
        lock (gate)
        {
            // One look at a time per slot. Two at once interleave their name reads and leave a half-read name that matches no model.
            if (discovering.Contains(key)) return;
            if (devices.TryGetValue(key, out var known) && known.Dev.S.Ready) return;
            discovering.Add(key);
            ld = known ?? new LogitechDevice(link, index);
        }
        try
        {
            var clock = Stopwatch.StartNew();
            var outcome = await Discovery.Identify(ld.Dev, pingTries, pingTries > 1 ? 800 : 1500).ConfigureAwait(false);
            if (pingTries > 1) Log.Info($"logitech: slot {index} on {link.Label}: {outcome} after {clock.ElapsedMilliseconds} ms");
            if (outcome != DiscoverOutcome.Ready || stopping) return;
            ld.Dev.S.Status.Id = key;
            ld.Dev.S.Status.Connection = link.ConnectionName;
            lock (gate) devices[key] = ld;
            var kind = ld.Dev.S.Kind;
            if (kind != null && !Models.IsBuiltIn(kind)) DeviceKinds.RegisterTitle(kind, ld.Dev.S.Name);
            Log.Info($"logitech: {ld.Dev.S.Name} found on {link.ConnectionName}, slot {index} ({(kind == null ? "not a mouse Perch manages" : DeviceKinds.Title(kind))}, {ld.Dev.S.Controls.Count} controls, {Models.DeviceTypeName(ld.Dev.S.DeviceType)})");
            RaiseChangedIfNeeded();
            await ld.RunExclusive(() => Arrive(ld)).ConfigureAwait(false);
            Log.Info($"logitech: {ld.Dev.S.Name} ready (read, controls and settings) {clock.ElapsedMilliseconds} ms after it was first asked");
            UpdateAliases();
            RaiseChangedIfNeeded();
        }
        catch (Exception e) { Log.Error($"logitech: looking at slot {index} failed", e); }
        finally { lock (gate) discovering.Remove(key); }
    }

    /// <summary>A device has been found, or has come back: read it first (so the takeover knows what it has), take over what is bound, apply what was chosen.</summary>
    private async Task Arrive(LogitechDevice ld, bool applyStored = true)
    {
        await StatusReader.Read(ld.Dev).ConfigureAwait(false);
        ld.Dev.S.Status.Connection = ld.Link.ConnectionName;
        await ApplyDiverts(ld, force: true).ConfigureAwait(false);
        // Only a device that has just been met gets its stored settings. One that merely woke keeps what it has: the person may
        // have changed the resolution with the mouse's own button since.
        if (applyStored) await ApplyStored(ld).ConfigureAwait(false);
    }

    /// <summary>The settings the person chose, written to a device that has just been found, but only where it does not already have them.</summary>
    private async Task ApplyStored(LogitechDevice ld)
    {
        if (stopping || ld.Dev.S.Kind is not { } kind) return;
        var stored = DeviceSettingsStore.For(host.Config, kind);
        var groups = DeviceSettingsStore.Stored(stored);
        if (stored == null || groups == SettingGroups.None) return;
        await SettingsApplier.Apply(ld.Dev, stored, groups, onArrival: true).ConfigureAwait(false);
    }

    // ------------------------------------------------------------------ taking controls over

    private async Task ApplyDiverts(LogitechDevice ld, bool force = false)
    {
        var s = ld.Dev.S;
        if (!s.Ready || s.Kind is not { } kind) return;
        // A device that did not answer the last attempt is left alone for a while, so a sleeping device does not hold its queue (and the
        // person's setting writes behind it) with a run of timeouts on every config or app change. Anything it sends wakes it up again.
        if (!force && DateTime.UtcNow.Ticks < Interlocked.Read(ref ld.BackoffUntilTicks)) return;
        DivertWanted wanted;
        if (stopping || host.IsPaused) wanted = new DivertWanted(new Dictionary<int, bool>(), false);       // paused: hand everything back
        else
        {
            var planned = host.PlainResolved(kind);
            wanted = Diverts.Wanted(s, cid => planned.IsBound(new Trigger(Trigger.Control, cid)));
        }
        var invertThumb = DeviceSettingsStore.For(host.Config, kind)?.InvertThumbWheel;
        var other = conflicts.OptionsPlus || conflicts.GHub;
        var outcome = await Diverts.Apply(ld.Dev, wanted, invertThumb, other).ConfigureAwait(false);
        Interlocked.Exchange(ref ld.BackoffUntilTicks, outcome.Failed ? DateTime.UtcNow.AddSeconds(BackoffSeconds).Ticks : 0);
        if (outcome.Failed) ld.Dev.Log($"did not answer; not trying to change what is taken over again for {BackoffSeconds} s unless it wakes");
        // A control handed back while it was held would stay down in the engine: let it go.
        foreach (var cid in outcome.HandedBack) ReleaseOne(ld, cid);
    }

    private const int BackoffSeconds = 30;

    /// <summary>The device sent something: it is awake, so any back-off ends.</summary>
    private static void Awake(LogitechDevice ld) => Interlocked.Exchange(ref ld.BackoffUntilTicks, 0);

    /// <summary>What is bound may have changed (the config, the app in front, pause): take over or hand back to match.</summary>
    private void ReconcileDiverts()
    {
        if (stopping) return;
        List<LogitechDevice> ready;
        lock (gate) ready = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Kind != null).ToList();
        foreach (var d in ready) { var dev = d; RunAsync(() => dev.RunExclusive(() => ApplyDiverts(dev))); }
    }

    private void OnConfigChanged()
    {
        if (stopping) return;
        divertTimer?.Change(150, Timeout.Infinite);
        settingsTimer?.Change(400, Timeout.Infinite);          // a slider being dragged must not send a write for every pixel
    }

    private void OnAppChanged(string? app) { if (!stopping) divertTimer?.Change(100, Timeout.Infinite); }

    private void OnPausedChanged() { if (!stopping) divertTimer?.Change(0, Timeout.Infinite); }

    // ------------------------------------------------------------------ settings

    /// <summary>The settings in the config changed: write only what changed, and only to the devices of the kind it belongs to.</summary>
    private void ReconcileSettings()
    {
        if (stopping) return;
        var now = DeviceSettingsStore.ReadRaw(host.Config);
        var diff = DeviceSettingsStore.Diff(lastSettings, now);
        lastSettings = now;
        foreach (var (kind, groups) in diff)
        {
            var settings = DeviceSettingsStore.For(now, kind);
            if (settings == null) continue;
            List<LogitechDevice> targets;
            lock (gate) targets = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Kind == kind).ToList();
            if (targets.Count == 0) continue;
            Log.Info($"logitech: device settings changed for {kind} ({groups}): sending them to that device only");
            foreach (var t in targets)
            {
                var ld = t;
                RunAsync(() => ld.RunExclusive(async () =>
                {
                    await SettingsApplier.Apply(ld.Dev, settings, groups, onArrival: false).ConfigureAwait(false);
                    await StatusReader.Read(ld.Dev).ConfigureAwait(false);
                    await ApplyDiverts(ld).ConfigureAwait(false);         // the thumb wheel's direction rides along with its takeover
                    RaiseChangedIfNeeded();
                }));
            }
        }
    }

    /// <summary>Store a change to one device kind's settings (from a page). Writes to the config; the device is written a moment later, by the same path as any other change.</summary>
    public void ChangeSettings(string kind, Action<DeviceSettingsDto> edit)
    {
        var current = DeviceSettingsStore.For(host.Config, kind) ?? new DeviceSettingsDto();
        edit(current);
        // A device with onboard profiles ignores host settings while it runs its own profile, so changing one means Perch takes charge.
        if (StatusFor(kind)?.HasOnboardProfiles == true && current.RunOnMouse == null && (DeviceSettingsStore.Stored(current) & ~SettingGroups.Mode) != SettingGroups.None)
            current.RunOnMouse = false;
        host.UpdateConfig(DeviceSettingsStore.With(host.Config, kind, current));
    }

    // ------------------------------------------------------------------ reports in

    private void OnNotice(HidppLink link, byte[] r)
    {
        if (stopping) return;
        var p = Hidpp.Parse(r, link.IsReceiver);
        switch (p.Kind)
        {
            case ReportKind.ConnectionNotice:
            {
                LogitechDevice? ld;
                lock (gate) devices.TryGetValue($"{link.Key}:{p.Index}", out ld);
                if (p.LinkLost)
                {
                    if (ld != null) { ReleaseHeld(ld); ld.Dev.S.Status.Asleep = true; RaiseChangedIfNeeded(); }
                }
                else
                {
                    var index = p.Index;
                    if (ld == null || !ld.Dev.S.Ready) RunAsync(() => DiscoverAsync(link, index, pingTries: 3));
                    else if (ld.Dev.S.Status.Asleep) Reconnected(ld);        // it had dropped off: it has forgotten what was taken over
                    // a plain connect notice from a device that never dropped changes nothing (as on the Mac)
                }
                break;
            }
            // A device's own report has a software id of zero; some send a non-zero one. Whatever did not answer a request of ours is
            // an event, and HandleNotification only acts on the events it knows.
            case ReportKind.Notification:
            case ReportKind.Reply:
                HandleNotification(link, p, r);
                break;
        }
    }

    private void HandleNotification(HidppLink link, ParsedReport p, byte[] r)
    {
        LogitechDevice? ld;
        lock (gate) devices.TryGetValue($"{link.Key}:{p.Index}", out ld);
        if (ld == null || !ld.Dev.S.Ready)
        {
            // Something we have not met yet: the device has woken or just arrived. (An answer to another program's request is not a reason to look.)
            var ok = p.Kind == ReportKind.Notification && (link.IsReceiver ? p.Index is >= 1 and <= 6 : true);
            if (ok) { var index = p.Index; RunAsync(() => DiscoverAsync(link, index, pingTries: 3)); }
            return;
        }
        Awake(ld);
        var s = ld.Dev.S;
        if (s.Features.TryGetValue(FeatureId.ReprogControls, out var rIdx) && p.Feature == rIdx)
        {
            if (p.Function == 0) Diverted(ld, r);                                // function 1 is raw movement, which Perch never asks for
        }
        else if (s.Features.TryGetValue(FeatureId.ThumbWheel, out var tIdx) && p.Feature == tIdx && p.Function == 0)
            ThumbRotated(ld, r);
        else if (s.Features.TryGetValue(FeatureId.WirelessStatus, out var wIdx) && p.Feature == wIdx)
            Reconnected(ld);                                                      // the device has (re)connected and has forgotten what we asked
    }

    /// <summary>The controls currently held, from a diverted-buttons report: press and release events for the engine.</summary>
    private void Diverted(LogitechDevice ld, byte[] r)
    {
        if (ld.Dev.S.Kind is not { } kind) return;
        List<(int Cid, bool Down)> changes;
        lock (ld.NoticeGate)
        {
            // Only controls the device really has: an answer to some other program's request must not be read as a press.
            var now = Notifications.HeldControls(r).Where(c => ld.Dev.S.Controls.ContainsKey(c)).ToHashSet();
            changes = Notifications.Changes(ld.Dev.S.Down, now);
            ld.Dev.S.Down = now;
        }
        foreach (var (cid, down) in changes)
        {
            Log.Info($"logitech: {ld.Dev.Name}: control 0x{cid:X4} {(down ? "DOWN" : "up")}");
            host.Fire(new TriggerEvent(kind, new Trigger(Trigger.Control, cid), down, false));
        }
    }

    private void ThumbRotated(LogitechDevice ld, byte[] r)
    {
        if (ld.Dev.S.Kind is not { } kind) return;
        List<int> steps;
        lock (ld.NoticeGate) steps = Notifications.ThumbSteps(ld.Dev.S, Hidpp.Signed16(r, 4));
        foreach (var cid in steps) host.Fire(new TriggerEvent(kind, new Trigger(Trigger.Control, cid), true, true));
    }

    /// <summary>A device went away or slept mid-press: let everything go so nothing sticks down.</summary>
    private void ReleaseHeld(LogitechDevice ld)
    {
        if (ld.Dev.S.Kind is not { } kind) return;
        List<int> held;
        lock (ld.NoticeGate) { held = ld.Dev.S.Down.ToList(); ld.Dev.S.Down.Clear(); }
        foreach (var cid in held)
        {
            var trigger = new Trigger(Trigger.Control, cid);
            host.InterruptTrigger(trigger);
            host.Fire(new TriggerEvent(kind, trigger, false, false));
        }
    }

    /// <summary>Let one control go if it is held (it was handed back, so its release will never come).</summary>
    private void ReleaseOne(LogitechDevice ld, int cid)
    {
        if (ld.Dev.S.Kind is not { } kind) return;
        bool was;
        lock (ld.NoticeGate) was = ld.Dev.S.Down.Remove(cid);
        if (was)
        {
            var trigger = new Trigger(Trigger.Control, cid);
            host.InterruptTrigger(trigger);
            host.Fire(new TriggerEvent(kind, trigger, false, false));
        }
    }

    /// <summary>The PC woke or was unlocked: a release may have been missed while it slept, so nothing is left held. Taken-over controls are looked at again.</summary>
    private void OnSystemResumed()
    {
        if (stopping) return;
        List<LogitechDevice> all;
        lock (gate) all = devices.Values.ToList();
        foreach (var d in all) { ReleaseHeld(d); Awake(d); }
        divertTimer?.Change(500, Timeout.Infinite);
    }

    /// <summary>The device has reconnected (woke up, or came back): it has forgotten what was taken over, so look again.</summary>
    private void Reconnected(LogitechDevice ld)
    {
        if (ld.ReconnectPending || stopping) return;
        ld.ReconnectPending = true;
        Task.Run(async () =>
        {
            try
            {
                await Task.Delay(500).ConfigureAwait(false);               // a wake-up often sends both kinds of notice
                ld.ReconnectPending = false;
                if (stopping) return;
                ld.Dev.Log("reconnected");
                await ld.RunExclusive(async () =>
                {
                    ld.Dev.S.Applied.Clear();
                    ld.Dev.S.Attempted.Clear();
                    ld.Dev.S.Cleared.Clear();
                    ld.Dev.S.ThumbDiverted = false;
                    ld.Dev.S.Status.Asleep = false;
                    Awake(ld);
                    await Arrive(ld, applyStored: false).ConfigureAwait(false);
                }).ConfigureAwait(false);
                RaiseChangedIfNeeded();
            }
            catch (Exception e) { ld.ReconnectPending = false; Log.Error("logitech: reconnect handling failed", e); }
        });
    }

    // ------------------------------------------------------------------ status

    private void RefreshAll()
    {
        if (stopping) return;
        List<LogitechDevice> ready;
        lock (gate) ready = devices.Values.Where(d => d.Dev.S.Ready).ToList();
        foreach (var d in ready) { var dev = d; RunAsync(() => dev.RunExclusive(async () => { await StatusReader.Read(dev.Dev).ConfigureAwait(false); RaiseChangedIfNeeded(); })); }
    }

    /// <summary>Read one kind's devices again now (the Refresh button).</summary>
    public async Task RefreshAsync(string kind)
    {
        List<LogitechDevice> ready;
        lock (gate) ready = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Kind == kind).ToList();
        await Task.WhenAll(ready.Select(d => d.RunExclusive(() => StatusReader.Read(d.Dev)))).ConfigureAwait(false);
        RaiseChangedIfNeeded();
    }

    /// <summary>A copy of what is known about the devices of a kind (the first, if two of the same model are connected), or null if none is connected.</summary>
    public LogitechStatus? StatusFor(string kind)
    {
        lock (gate)
        {
            var d = devices.Values.Where(x => x.Dev.S.Ready && x.Dev.S.Kind == kind).OrderBy(x => x.Key).FirstOrDefault();
            if (d == null) return null;
            return Snapshot(d);
        }
    }

    /// <summary>A copy of a device's status. The status is changed on another thread while a device is being written, so a copy that trips over that is simply tried again.</summary>
    private static LogitechStatus Snapshot(LogitechDevice d)
    {
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                var st = d.Dev.S.Status.Clone();
                st.Connection = d.Link.ConnectionName;
                return st;
            }
            catch (Exception e) when (attempt < 3 && e is InvalidOperationException or ArgumentException) { Thread.Sleep(2); }
        }
    }

    /// <summary>A copy of what is known about a device's state, safe to read on the UI thread while the pool threads go on changing the real one.</summary>
    public DeviceState? StateFor(string kind)
    {
        LogitechDevice? d;
        lock (gate) d = devices.Values.Where(x => x.Dev.S.Ready && x.Dev.S.Kind == kind).OrderBy(x => x.Key).FirstOrDefault();
        return d?.Dev.S.Copy();
    }

    public IReadOnlyList<DeviceInfo> Devices()
    {
        lock (gate)
        {
            var list = new List<DeviceInfo>();
            foreach (var group in devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Kind != null).GroupBy(d => d.Dev.S.Kind!).OrderBy(g => g.Key))
            {
                var d = group.OrderBy(x => x.Key).First();
                var st = Snapshot(d);
                list.Add(new DeviceInfo
                {
                    Kind = group.Key,
                    Title = Models.TitleFor(group.Key, d.Dev.S.Name),
                    Class = DeviceClass.Mouse,
                    Subtitle = SettingsText.Subtitle(st),
                    Status = st.Note ?? (st.Asleep ? "Asleep" : "Connected"),
                    Tone = st.Note != null ? StatusTone.Info : st.Asleep ? StatusTone.Neutral : StatusTone.Good,
                    Feature = LogitechRegistration.OwnerId,
                });
            }
            return list;
        }
    }

    public int LinkCount { get { lock (gate) return links.Count; } }

    /// <summary>
    /// Note each connected mouse's battery for the Health page's chart and days-left estimate, as the Mac's HealthService.logBattery does for every
    /// status it reads. One reading per kind (the first of two of the same model), none from a mouse that is asleep (its last reading is old news), and
    /// the store itself keeps only readings that add something (a changed level or charging state, or half an hour since the last).
    /// </summary>
    private void RecordBatteries()
    {
        try
        {
            List<(string Kind, int Percent, bool Charging)> readings;
            lock (gate)
                readings = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Kind != null).GroupBy(d => d.Dev.S.Kind!)
                    .Select(g => (Kind: g.Key, Status: Snapshot(g.OrderBy(x => x.Key).First())))
                    .Where(x => x.Status.BatteryPercent is not null && !x.Status.Asleep)
                    .Select(x => (x.Kind, x.Status.BatteryPercent!.Value, x.Status.Charging)).ToList();
            if (readings.Count == 0) return;
            var folder = Path.Combine(host.DataDir, "health");
            foreach (var (kind, percent, charging) in readings) Perch.Sync.Core.BatteryStores.Record(folder, kind, percent, charging);
        }
        catch (Exception e) { Log.Warn("logitech: could not note the battery: " + e.Message); }
    }

    private void RaiseChangedIfNeeded()
    {
        RecordBatteries();
        string signature;
        lock (gate) signature = string.Join("|", Devices().Select(d => $"{d.Kind};{d.Subtitle};{d.Status}"));
        if (signature == lastSignature) return;
        lastSignature = signature;
        try { Changed?.Invoke(); } catch (Exception e) { Log.Error("logitech: change handler failed", e); }
    }

    /// <summary>
    /// Standard mouse buttons arrive through the receiver's mouse interface, which does not say which mouse they came from. When one
    /// pointing device is the only one on a receiver, tell Perch that receiver's USB id means that device, so its buttons can be bound.
    /// </summary>
    private void UpdateAliases()
    {
        List<(string Kind, int Pid, string Title)> found;
        lock (gate) found = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Kind != null).Select(d => (d.Dev.S.Kind!, d.Link.ProductId, Models.TitleFor(d.Dev.S.Kind!, d.Dev.S.Name))).ToList();
        var map = ButtonAliases.For(found.Select(f => (f.Kind, f.Pid)));
        foreach (var (pid, kind) in map)
        {
            var title = found.First(f => f.Kind == kind).Title;
            DeviceKinds.RegisterUsb("046d", pid.ToString("x4"), kind, title);
        }
        if (map.Count != lastAliasCount) { lastAliasCount = map.Count; Log.Info("logitech: receivers whose mouse buttons belong to one device: " + (map.Count == 0 ? "none" : string.Join(", ", map.Select(kv => $"046d:{kv.Key:x4} is {kv.Value}")))); }
    }

    // ------------------------------------------------------------------ other software

    private void UpdateConflicts()
    {
        try
        {
            var names = Process.GetProcesses().Select(p => { try { return p.ProcessName; } finally { p.Dispose(); } }).ToList();
            var state = Perch.Logitech.Core.Conflicts.Detect(names);
            if (state.OptionsPlus && !conflicts.OptionsPlus) Log.Warn("logitech: warning: Logi Options+ is running; it takes over the same Logitech buttons as Perch");
            if (state.GHub && !conflicts.GHub) Log.Warn("logitech: warning: Logitech G HUB is running; it also manages gaming mice");
            conflicts = state;
        }
        catch (Exception e) { Log.Warn("logitech: could not list running programs: " + e.Message); }
    }

    // ------------------------------------------------------------------ haptics and onboard profiles

    /// <summary>
    /// Play a haptic pattern. A pattern played by a control of a haptic device goes to that device only; from anything else (a button
    /// on another mouse, the pattern picker) it goes to every connected device that can. Returns at once; the devices are asked in the
    /// background, one operation at a time on each, and a device busy for more than a couple of seconds is skipped.
    /// </summary>
    /// <summary>Whether a ready haptic device matching <paramref name="sourceKind"/> (or any ready haptic device) allows haptic ticks right now.</summary>
    public bool HasHaptics(string? sourceKind = null)
    {
        List<LogitechDevice> targets;
        lock (gate) targets = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Status.HasHaptics).ToList();
        if (sourceKind != null && targets.Any(d => d.Dev.S.Kind == sourceKind))
            targets = targets.Where(d => d.Dev.S.Kind == sourceKind).ToList();
        return targets.Any(d =>
        {
            var kind = d.Dev.S.Kind;
            var setting = kind != null ? DeviceSettingsStore.For(host.Config, kind)?.HapticsEnabled : null;
            return d.Dev.S.Status.HasHaptics && d.Dev.S.Status.HapticsEnabled != false && setting != false;
        });
    }

    public void PlayHaptic(int waveform, string? sourceKind = null)
    {
        List<LogitechDevice> targets;
        lock (gate) targets = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Status.HasHaptics).ToList();
        if (sourceKind != null && targets.Any(d => d.Dev.S.Kind == sourceKind)) targets = targets.Where(d => d.Dev.S.Kind == sourceKind).ToList();
        if (targets.Count == 0) { Log.Info("logitech: haptic pattern asked for, but no connected device has haptics"); return; }
        foreach (var t in targets) { var d = t; RunAsync(() => d.RunExclusive(() => Haptics.Play(d.Dev, waveform), 2000)); }
    }

    /// <summary>Snapshot of ready Logitech devices reporting Easy-Switch channels.</summary>
    public IReadOnlyList<EasySwitchDeviceSnapshot> EasySwitchDevices()
    {
        lock (gate)
        {
            return devices.Values
                .Where(d => d.Dev.S.Ready && d.Dev.S.Status.EasySwitch != null)
                .Select(d =>
                {
                    var es = d.Dev.S.Status.EasySwitch!;
                    var hosts = es.Hosts.Select(h => new EasySwitchHostSnapshot(h.Index, h.Paired, h.BusTitle, h.Name)).ToList();
                    return new EasySwitchDeviceSnapshot(d.Dev.S.Kind ?? "", d.Dev.Name, es.Count, es.Current, hosts);
                })
                .OrderBy(d => d.Name, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }
    }

    /// <summary>Opt-in Desk KVM Easy-Switch host switch (ChangeHost 0x1814 fn1).</summary>
    public async Task<(bool Ok, string Message)> SwitchEasySwitchHostAsync(int hostIndex, string? deviceKind, bool allowHostSwitch)
    {
        if (!allowHostSwitch)
            return (false, "Easy-Switch host switching is turned off in Desk KVM settings.");
        LogitechDevice? target;
        lock (gate)
        {
            var candidates = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Status.EasySwitch != null).ToList();
            if (!string.IsNullOrWhiteSpace(deviceKind))
            {
                var q = deviceKind.Trim();
                target = candidates.FirstOrDefault(d => string.Equals(d.Dev.S.Kind, q, StringComparison.OrdinalIgnoreCase))
                         ?? candidates.FirstOrDefault(d => d.Dev.Name.Contains(q, StringComparison.OrdinalIgnoreCase));
            }
            else
            {
                var recent = host.RecentMouse;
                target = (recent != null ? candidates.FirstOrDefault(d => string.Equals(d.Dev.S.Kind, recent, StringComparison.OrdinalIgnoreCase)) : null)
                         ?? candidates.FirstOrDefault();
            }
        }
        if (target == null)
            return (false, string.IsNullOrWhiteSpace(deviceKind)
                ? "No Logitech Easy-Switch device is connected."
                : $"No connected Easy-Switch device matched \"{deviceKind}\".");
        var res = await target.RunExclusiveResult(() => target.Dev.CallHostSwitch(hostIndex, allowHostSwitch)).ConfigureAwait(false);
        return res.Message == null ? (false, $"Could not reach {target.Dev.Name}.") : res;
    }

    /// <summary>Change the profile a gaming mouse runs on its own: checked, backed up, written, read back, and put right if it did not stick.</summary>
    public async Task<OnboardOutcome> UpdateOnboardProfile(string kind, Action<OnboardProfileV8> modify, bool dryRun = false)
    {
        LogitechDevice? ld;
        lock (gate) ld = devices.Values.FirstOrDefault(d => d.Dev.S.Ready && d.Dev.S.Kind == kind && d.Dev.S.Status.HasOnboardProfiles);
        if (ld == null) return new OnboardOutcome(false, new[] { $"{DeviceKinds.Title(kind)} is not connected or did not answer. Move the mouse to wake it and try again." });
        var sink = new FileBackupSink(Path.Combine(host.DataDir, "backups"));
        ld.Dev.S.Writing = true;                  // from now until it ends, closing the link has to wait for it
        OnboardOutcome? result;
        try
        {
            result = await ld.RunExclusiveResult(async () =>
            {
                if (stopping) return new OnboardOutcome(false, new[] { "Perch is closing, so nothing was written." });
                ld.Dev.S.Status.Note = "Writing to the mouse";
                RaiseChangedIfNeeded();
                try { return await OnboardMemory.Update(ld.Dev, kind, DeviceKinds.Title(kind), sink, DateTimeOffset.Now, modify, dryRun).ConfigureAwait(false); }
                finally { ld.Dev.S.Status.Note = null; }
            }).ConfigureAwait(false);
        }
        finally { ld.Dev.S.Writing = false; }
        if (!stopping) await ld.RunExclusive(() => StatusReader.Read(ld.Dev)).ConfigureAwait(false);
        RaiseChangedIfNeeded();
        return result ?? new OnboardOutcome(false, new[] { "Something went wrong talking to the mouse. Nothing was confirmed written; see the log." });
    }

    // ------------------------------------------------------------------ diagnostics

    /// <summary>A read-only description of what is connected, for the Logitech page: the HID interfaces, then each device's features and controls.</summary>
    public async Task<string> DescribeAsync()
    {
        var sb = new StringBuilder();
        List<string> notes; List<HidppLink> current; List<LogitechDevice> all; Dictionary<string, string> failures;
        lock (reconcileGate) failures = new Dictionary<string, string>(openFailures);
        lock (gate) { notes = interfaceNotes.ToList(); current = links.ToList(); all = devices.Values.OrderBy(d => d.Key).ToList(); }
        sb.AppendLine("Logitech HID interfaces Windows lists:");
        if (notes.Count == 0) sb.AppendLine("  none");
        foreach (var n in notes) sb.AppendLine("  " + n);
        sb.AppendLine();
        sb.AppendLine("HID++ links open: " + (current.Count == 0 ? "none" : string.Join("; ", current.Select(l => $"{l.Label} ({l.ConnectionName})"))));
        foreach (var (key, why) in failures) sb.AppendLine($"  could not open {key}: {why}");
        foreach (var d in all)
        {
            sb.AppendLine();
            sb.AppendLine($"Slot {d.Index} on {d.Link.ConnectionName}:");
            var text = await d.RunExclusiveResult(() => DeviceReport.Describe(d.Dev)).ConfigureAwait(false);
            sb.Append(text ?? "  (did not answer)\n");
        }
        return sb.ToString();
    }

    // ------------------------------------------------------------------ ratchet and free spin

    /// <summary>Flip the wheel between ratchet and free spin on every connected mouse that can (the one the button is on, if it can).
    /// Saved as the device's wheel mode, the same as choosing it on the settings page.</summary>
    public async void ToggleRatchet(string? sourceKind = null)
    {
        try
        {
            List<string> kinds;
            lock (gate) kinds = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Kind != null && d.Dev.S.Status.HasSmartShift).Select(d => d.Dev.S.Kind!).Distinct().ToList();
            if (sourceKind != null && kinds.Contains(sourceKind)) kinds = new List<string> { sourceKind };
            if (kinds.Count == 0) { ScreenFlash.Show("No connected mouse has a ratchet to switch"); return; }
            foreach (var kind in kinds)
            {
                await RefreshAsync(kind);          // the mouse's own button may have changed it since it was last read
                var saved = DeviceSettingsStore.For(host.Config, kind)?.WheelModeValue;
                var next = (StatusFor(kind)?.WheelMode ?? saved) == WheelStyle.FreeSpin ? WheelStyle.Ratchet : WheelStyle.FreeSpin;
                ChangeSettings(kind, d => d.WheelModeValue = next);
                if (saved == next) Resend(kind);   // nothing changed in the config, so nothing else would send it
                ScreenFlash.Show(next == WheelStyle.FreeSpin ? "Scroll wheel: free spin" : "Scroll wheel: ratchet");
            }
        }
        catch (Exception e) { Log.Error("Could not switch the wheel", e); }
    }

    private void Resend(string kind)
    {
        var settings = DeviceSettingsStore.For(host.Config, kind);
        if (settings == null) return;
        List<LogitechDevice> targets;
        lock (gate) targets = devices.Values.Where(d => d.Dev.S.Ready && d.Dev.S.Kind == kind).ToList();
        foreach (var t in targets)
        {
            var ld = t;
            RunAsync(() => ld.RunExclusive(async () =>
            {
                await SettingsApplier.Apply(ld.Dev, settings, SettingGroups.Wheel, onArrival: false).ConfigureAwait(false);
                await StatusReader.Read(ld.Dev).ConfigureAwait(false);
                RaiseChangedIfNeeded();
            }));
        }
    }

    private sealed class RatchetActionHandler : IFeatureActionHandler
    {
        private readonly LogitechService service;
        public RatchetActionHandler(LogitechService service) { this.service = service; }
        public string Kind => "ratchet";
        public void Down(ActionSpec action, TriggerEvent source) =>
            System.Windows.Application.Current?.Dispatcher.BeginInvoke(() => service.ToggleRatchet(source.Device));
        public void Up(ActionSpec action, TriggerEvent source) { }
    }

    // ------------------------------------------------------------------ the haptic action

    private sealed class HapticActionHandler : IFeatureActionHandler
    {
        private readonly LogitechService service;
        public HapticActionHandler(LogitechService service) { this.service = service; }
        public string Kind => ActionKinds.Haptic;
        public void Down(ActionSpec action, TriggerEvent source) => service.PlayHaptic(LogitechRegistration.WaveformFor(action), source.Device);
        public void Up(ActionSpec action, TriggerEvent source) { }
    }
}
