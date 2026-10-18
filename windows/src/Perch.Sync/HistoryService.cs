using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Sync.Core;

namespace Perch.Sync;

/// <summary>
/// Every device's history: snapshots of what the shared config holds for it, taken when Perch starts, a little after changes stop, and
/// before every restore, plus the ones the person saves. Plain JSON files under Perch's data folder, never sent anywhere.
/// (Keyboard hardware state, keys and lighting, lives on the keyboard itself and is read by the Keyboards feature, so it is not here.)
/// </summary>
internal sealed class HistoryService : IDisposable
{
    private readonly IPerchHost host;
    private readonly SafetyCopies safety;
    private Timer? debounce;
    private Timer? startTimer;
    private bool disposed;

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
    };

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

    /// <summary>Every device that has something configured. Quiet when nothing differs from its latest snapshot (except before a restore, which is always kept).</summary>
    public void RecordAll(SnapshotReason reason)
    {
        foreach (var device in DevicesIn(host.Config))
        {
            var state = DeviceConfigState.From(host.Config, device);
            if (state.IsEmpty) continue;
            Record(new DeviceSnapshot { DeviceID = device, DeviceName = DeviceKinds.Title(device), Reason = reason, Mouse = state });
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

    public void Dispose()
    {
        disposed = true;
        debounce?.Dispose(); startTimer?.Dispose();
    }

    internal void RaiseChanged() => Changed?.Invoke();
}
