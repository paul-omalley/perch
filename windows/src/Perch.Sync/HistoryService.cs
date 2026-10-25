using Perch.Core.Config;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using System.Text.Json;
using Perch.Sync.Core;

namespace Perch.Sync;

/// <summary>
/// Every device's history: snapshots of what the shared config holds for it, taken when Perch starts, a little after changes stop, and
/// before every restore, plus the ones the person saves. Plain JSON files under Perch's data folder, never sent anywhere.
/// A keyboard's own state (its keys, knobs, lighting and settings, and a Keychron's extras and RMK native actions, but never its macros) is in a snapshot too, once Perch has read
/// the keyboard: it comes from the keyboards feature (<see cref="KeyboardSync"/>) in the same JSON the Mac keeps, and a restore puts it back through that feature's checked,
/// read-back path.
/// </summary>
internal sealed class HistoryService : IDisposable
{
    private readonly IPerchHost host;
    private readonly SafetyCopies safety;
    private Timer? debounce;
    private Timer? startTimer;
    private bool disposed;
    private IKeyboardSyncSource? attached;
    private readonly Dictionary<string, Timer> keyboardTimers = new(StringComparer.Ordinal);
    private readonly HashSet<string> connectTaken = new(StringComparer.Ordinal);

    public SnapshotStore Store { get; }
    /// <summary>Raised on the UI thread when a snapshot is added or removed.</summary>
    public event Action? Changed;

    public HistoryService(IPerchHost host, string folder, string safetyFolder)
    {
        this.host = host; Store = new SnapshotStore(folder); safety = new SafetyCopies(safetyFolder);
    }

    public void Start()
    {
        // The first snapshot a few seconds after start-up, so there is always a "before".
        startTimer = new Timer(_ => host.RunOnUi(() => Safely(() => RecordAll(SnapshotReason.Connected))), null, TimeSpan.FromSeconds(8), Timeout.InfiniteTimeSpan);
        KeyboardSync.SourceChanged += AttachKeyboards;
        AttachKeyboards();
    }

    // ---- keyboards (their state comes from the keyboards feature, which may start before or after this one)

    private static IKeyboardSyncSource? KeyboardSource => KeyboardSync.Source;

    private void AttachKeyboards()
    {
        if (disposed) return;
        if (attached != null) attached.Changed -= OnKeyboardChanged;
        attached = KeyboardSource;
        if (attached != null) attached.Changed += OnKeyboardChanged;
    }

    /// <summary>On the UI thread: a keyboard was read (a "when it connected" snapshot a few seconds later, once per keyboard) or changed (an "after changes" one a little after the last edit).</summary>
    private void OnKeyboardChanged(string kind, KeyboardChangeKind change)
    {
        if (disposed) return;
        switch (change)
        {
            case KeyboardChangeKind.Read: if (!connectTaken.Contains(kind)) ScheduleKeyboard(kind, TimeSpan.FromSeconds(6), SnapshotReason.Connected, 10); break;
            // The first change of a session is about to be sent: keep the keyboard as it is now, at once, as the Mac's safety copy does (nothing is read, so it cannot hold anything up).
            case KeyboardChangeKind.AboutToChange: Safely(() => RecordKeyboard(kind, SnapshotReason.BeforeChange)); break;
            default: ScheduleKeyboard(kind, TimeSpan.FromSeconds(20), SnapshotReason.AfterChange, 10); break;
        }
    }

    private void ScheduleKeyboard(string kind, TimeSpan wait, SnapshotReason reason, int triesLeft)
    {
        lock (keyboardTimers)
        {
            if (keyboardTimers.Remove(kind, out var old)) old.Dispose();
            keyboardTimers[kind] = new Timer(_ => host.RunOnUi(() => Safely(() =>
            {
                lock (keyboardTimers) { if (keyboardTimers.Remove(kind, out var t)) t.Dispose(); }
                RecordKeyboardNow(kind, reason, triesLeft);
            })), null, wait, Timeout.InfiniteTimeSpan);
        }
    }

    /// <summary>A snapshot of one keyboard, if it has been read completely (if the lighting is still being read, tried again in a few seconds).</summary>
    private void RecordKeyboardNow(string kind, SnapshotReason reason, int triesLeft)
    {
        if (disposed || KeyboardSource is not { } source) return;
        if (source.CurrentState(kind) == null) { if (triesLeft > 0) ScheduleKeyboard(kind, TimeSpan.FromSeconds(3), reason, triesLeft - 1); return; }
        RecordKeyboard(kind, reason);
        if (reason == SnapshotReason.Connected) connectTaken.Add(kind);
    }

    /// <summary>Record one device's snapshot with the keyboard's state in it (and what the config holds for it, if anything). False if there was nothing to record.</summary>
    public bool RecordKeyboard(string kind, SnapshotReason reason, string? note = null, bool force = false)
    {
        var snapshot = Make(kind, reason, note);
        if (snapshot == null) return false;
        Record(snapshot, force);
        return true;
    }

    private DeviceSnapshot? Make(string device, SnapshotReason reason, string? note = null)
    {
        var config = DeviceConfigState.From(host.Config, device);
        JsonElement? keyboard = KeyboardSource?.CurrentState(device)?.ToElement();
        if (config.IsEmpty && keyboard == null) return null;
        return new DeviceSnapshot { DeviceID = device, DeviceName = DeviceKinds.Title(device), Reason = reason, Note = note, Keyboard = keyboard, Mouse = config.IsEmpty ? null : config };
    }

    /// <summary>The keyboards History or sync can say something about: those on a cable now and those with a keyboard snapshot from before.</summary>
    public IEnumerable<string> KeyboardKinds()
    {
        var kinds = new SortedSet<string>(StringComparer.Ordinal);
        foreach (var k in KeyboardSource?.Connected() ?? Array.Empty<string>()) kinds.Add(k);
        try { foreach (var d in Store.Devices().Where(d => d.StartsWith("kbd-", StringComparison.Ordinal))) kinds.Add(d); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { /* only what is connected, then */ }
        return kinds;
    }

    /// <summary>What a keyboard last held: the state read from it this session, or else the newest snapshot that has one. Null if Perch has never read it on this PC.</summary>
    public KeyboardState? LatestKeyboardState(string kind)
    {
        if (KeyboardSource?.CurrentState(kind) is { } live) return live;
        try { return Store.List(kind).Select(s => s.KeyboardState).FirstOrDefault(k => k != null); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    /// <summary>Called after any config change: a snapshot of the result is taken a little after the last edit.</summary>
    public void OnConfigChanged()
    {
        if (disposed) return;
        debounce ??= new Timer(_ => host.RunOnUi(() => Safely(() => RecordAll(SnapshotReason.AfterChange))));
        debounce.Change(TimeSpan.FromSeconds(15), Timeout.InfiniteTimeSpan);
    }

    private static void Safely(Action a)
    {
        try { a(); } catch (Exception e) { Log.Warn("History could not take a snapshot: " + e.Message); }
    }

    // ---- looking at the history

    /// <summary>The devices the config has something for: settings, overrides or button profiles.</summary>
    public static List<string> DevicesIn(AppConfig config)
    {
        var set = new SortedSet<string>(StringComparer.Ordinal);
        foreach (var section in new[] { "deviceSettings", "deviceOverrides" })
            if (config.Extra != null && config.Extra.TryGetValue(section, out var all) && all.ValueKind == System.Text.Json.JsonValueKind.Object)
                foreach (var p in all.EnumerateObject()) set.Add(p.Name);
        foreach (var p in config.Profiles) if (!string.IsNullOrEmpty(p.Device)) set.Add(p.Device!);
        return set.ToList();
    }

    public List<DeviceSnapshot> Snapshots(string device) => Store.List(device);

    /// <summary>The device as the config has it right now, for comparing with a snapshot.</summary>
    public DeviceSnapshot Current(string device) => new()
    {
        DeviceID = device, DeviceName = DeviceKinds.Title(device), Reason = SnapshotReason.Manual, Mouse = DeviceConfigState.From(host.Config, device),
        Keyboard = KeyboardSource?.CurrentState(device)?.ToElement(),
    };

    /// <summary>The names a description of this device's keyboard changes needs (empty for anything that is not a keyboard on a cable).</summary>
    public KeyboardDiffNaming NamingFor(string device) => KeyboardSource?.NamingFor(device) ?? new KeyboardDiffNaming();

    /// <summary>Whether this device is a keyboard that is on a cable now, so its state can be read and put back.</summary>
    public bool KeyboardConnected(string device) => KeyboardSource?.Connected().Contains(device) == true;

    // ---- taking snapshots

    public string? Record(DeviceSnapshot snapshot, bool force = false)
    {
        try
        {
            var path = Store.Record(snapshot, skipIfUnchanged: !force);
            Store.Prune(snapshot.DeviceID);
            if (path != null) Changed?.Invoke();
            return path;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Log.Warn($"History could not save a snapshot for {snapshot.DeviceID}: {e.Message}");
            return null;
        }
    }

    /// <summary>Every device that has something configured, and every keyboard that has been read. Quiet when nothing differs from its latest snapshot (except before a restore, which is always kept).</summary>
    public void RecordAll(SnapshotReason reason)
    {
        var devices = new SortedSet<string>(DevicesIn(host.Config), StringComparer.Ordinal);
        foreach (var kind in KeyboardSource?.Connected() ?? Array.Empty<string>()) devices.Add(kind);
        foreach (var device in devices)
        {
            var snapshot = Make(device, reason);
            if (snapshot != null) Record(snapshot);
        }
    }

    public void SaveByHand(string device, string? note)
    {
        var snapshot = Current(device);
        snapshot.Reason = SnapshotReason.Manual;
        snapshot.Note = string.IsNullOrWhiteSpace(note) ? null : note.Trim();
        Record(snapshot, force: true);
    }

    public void Delete(DeviceSnapshot snapshot)
    {
        Store.Delete(snapshot.DeviceID, snapshot.Id);
        Changed?.Invoke();
    }

    // ---- restoring

    /// <summary>
    /// Put a device back the way a snapshot had it. The current state is saved first (a snapshot and a whole-config safety copy), so the
    /// restore can be undone, and afterwards the config is read back and compared with the snapshot. Call on the UI thread.
    /// </summary>
    public RestoreReport Restore(DeviceSnapshot snapshot, string device)
    {
        try
        {
            var target = snapshot.Mouse;
            if (target == null) return RestoreReport.Failed("That snapshot has no settings to put back.");
            var config = host.Config;
            var now = DeviceConfigState.From(config, device);
            Record(new DeviceSnapshot
            {
                DeviceID = device, DeviceName = DeviceKinds.Title(device), Reason = SnapshotReason.BeforeRestore, Mouse = now,
                Note = "Before restoring " + snapshot.Date.ToLocalTime().ToString("d MMM yyyy, h:mm tt"),
            }, force: true);
            safety.Save(config, "historyrestore");

            var copy = ConfigStore.Decode(ConfigStore.Encode(config));
            target.Apply(copy, device);
            host.UpdateConfig(copy);

            var after = DeviceConfigState.From(host.Config, device);
            var leftovers = after.SameAs(target) ? new List<SnapshotChange>() : SnapshotDiff.Config(after, target, device);
            var count = SnapshotDiff.Config(now, target, device).Count;
            return new RestoreReport { Changed = count, Remaining = leftovers, Notes = new[] { "Perch's features pick the change up straight away." } };
        }
        catch (Exception e)
        {
            Log.Error("History restore failed", e);
            return RestoreReport.Failed("The restore did not work: " + e.Message);
        }
    }

    /// <summary>
    /// Put a device back the way a snapshot had it. A keyboard's state goes back to the keyboard itself (it has to be on a cable and unlocked): a snapshot of how it is now is
    /// saved first so this can be undone from here, nothing that restarts or erases the keyboard is ever put on it, each write is read back, and everything is read again to say
    /// what still differs. A snapshot that holds only settings from the config is restored with <see cref="Restore"/>. Call on the UI thread.
    /// </summary>
    public async Task<RestoreReport> RestoreAsync(DeviceSnapshot snapshot, string device)
    {
        if (snapshot.KeyboardState is not { } target) return Restore(snapshot, device);
        var source = KeyboardSource;
        if (source == null || !source.Connected().Contains(device)) return RestoreReport.Failed("Plug the keyboard in by cable first: it has to be connected to be restored.");
        RestoreReport? config = null;
        try
        {
            RecordKeyboard(device, SnapshotReason.BeforeRestore, "Before restoring " + snapshot.Date.ToLocalTime().ToString("d MMM yyyy, h:mm tt"), force: true);
            if (snapshot.Mouse is { IsEmpty: false }) config = Restore(snapshot, device);
            var report = await source.RestoreAsync(device, target, null).ConfigureAwait(true);
            if (report.Failure == null) RecordKeyboard(device, SnapshotReason.AfterChange);
            var notes = report.Notes.ToList();
            if (config is { Failure: not null }) notes.Add(config.Failure);
            return new RestoreReport
            {
                Changed = report.Changed + (config?.Changed ?? 0), Failure = report.Failure, Notes = notes, ReadBackFrom = "keyboard",
                Remaining = report.Remaining.Select(c => new SnapshotChange(c.Area, c.Text)).Concat(config?.Remaining ?? Array.Empty<SnapshotChange>()).ToList(),
            };
        }
        catch (Exception e)
        {
            Log.Error("History restore of a keyboard failed", e);
            return RestoreReport.Failed("The restore did not work: " + e.Message);
        }
    }

    public void Dispose()
    {
        disposed = true;
        KeyboardSync.SourceChanged -= AttachKeyboards;
        if (attached != null) { attached.Changed -= OnKeyboardChanged; attached = null; }
        lock (keyboardTimers) { foreach (var t in keyboardTimers.Values) t.Dispose(); keyboardTimers.Clear(); }
        debounce?.Dispose(); startTimer?.Dispose();
    }

    internal void RaiseChanged() => Changed?.Invoke();
}
