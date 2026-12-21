using System.Diagnostics;
using System.Text.Json.Nodes;
using System.Windows;
using Perch.Core.Config;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Ui;
using Perch.Pointer;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Sync;
using Perch.Windows.Engine;
using Perch.Windows.Shell;

namespace Perch.Windows.Control.AutomationV2;

/// <summary>
/// The extras area's part of the host (docs/cli-api-v2.md section 9.1): Keep Awake schedules, Backup, Sync, History, Health, Home quick actions, Mirror cameras and the break timer, answered by the
/// services the pages use, through the same stores (so the config revision, Undo and events follow). The pure rules are in <see cref="ExtrasModule"/>; Backup, Sync, History and Health sit in
/// <see cref="SyncExtras"/> (Perch.Sync), next to the services they use. Anything this PC cannot do is said in <see cref="Unavailable"/>, never faked.
/// </summary>
internal sealed class ExtrasHostPart : IExtrasHost
{
    private readonly PerchEngine engine;
    private readonly Func<IReadOnlyList<DeviceInfo>> devices;
    private readonly Action<string, JsonObject> publish;
    private readonly Func<string> revision;
    private readonly object gate = new();
    private int applying;
    private List<string> lastHome = new();
    private bool started;

    public ExtrasHostPart(PerchEngine engine, Func<IReadOnlyList<DeviceInfo>> devices, Action<string, JsonObject> publish, Func<string> revision)
    {
        this.engine = engine; this.devices = devices; this.publish = publish; this.revision = revision;
        try { lastHome = PointerConfig.Home(engine.Config).QuickActions.ToList(); } catch (Exception) { }
    }

    // ---- the UI thread

    private static T? OnUi<T>(Func<T> work)
    {
        var dispatcher = Application.Current?.Dispatcher;
        if (dispatcher == null) return default;
        if (dispatcher.CheckAccess()) return work();
        var tcs = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        dispatcher.BeginInvoke(() => { try { tcs.SetResult(work()); } catch (Exception e) { tcs.SetException(e); } });
        return tcs.Task.Wait(TimeSpan.FromSeconds(10)) ? tcs.Task.Result : default;
    }

    /// <summary>Start telling events for what happens in the app: Home edits, sync state changes, backups written. Once the runtime exists.</summary>
    public void Start()
    {
        if (started) return;
        started = true;
        engine.ConfigChanged += OnConfigChanged;
        SyncExtras.BackupWritten += b => publish("backup.created", new JsonObject { ["id"] = b.Name, ["name"] = b.Name, ["size"] = b.Size, ["automatic"] = b.Automatic, ["source"] = b.Source });
        SyncExtras.SyncStateChanged += s =>
        {
            var data = new JsonObject { ["state"] = s.State };
            if (s.LastSynced is { } t) data["lastSynced"] = Iso.Format(t);
            var detail = s.State == "error" ? s.Error : s.Detail;
            if (!string.IsNullOrEmpty(detail)) data["detail"] = SecretFilter.Redact(detail).Text;
            publish("sync.changed", data);
        };
        TryWatchSync();
    }

    /// <summary>Backup and Sync starts with the other features; if it was not up yet when this started, the next call that needs it asks again.</summary>
    private bool TryWatchSync() => SyncExtras.WatchSync();

    private void OnConfigChanged()
    {
        List<string> now;
        try { now = PointerConfig.Home(engine.Config).QuickActions.ToList(); } catch (Exception) { return; }
        bool quiet, changed;
        lock (gate) { changed = !now.SequenceEqual(lastHome); lastHome = now; quiet = applying > 0; }
        if (changed && !quiet) publish("home.changed", new JsonObject { ["ids"] = new JsonArray(now.Select(i => (JsonNode?)JsonValue.Create(i)).ToArray()), ["revision"] = revision(), ["source"] = "ui" });
        TryWatchSync();
    }

    // ---- what this PC cannot do

    public IReadOnlyDictionary<string, string> Unavailable
    {
        get
        {
            var d = new Dictionary<string, string>();
            if (!SyncExtras.Started)
                foreach (var feature in new[] { "backup", "sync", "history", "health" }) d[feature] = "Backup and Sync has not started yet.";
            if (PointerFeature.CameraFactory == null) d["mirror"] = "This build of Perch cannot list cameras.";
            return d;
        }
    }

    // ---- Keep Awake

    public ExtrasKeepAwakeStatus KeepAwakeStatus()
    {
        var minutes = PointerConfig.KeepAwake(engine.Config).DefaultMinutes;
        return OnUi(() =>
        {
            if (!PointerFeature.KeepAwakeOn) return new ExtrasKeepAwakeStatus(false, DefaultMinutes: minutes);
            DateTimeOffset? ends = PointerFeature.KeepAwakeEndsAt is { } e ? new DateTimeOffset(e) : null;
            return new ExtrasKeepAwakeStatus(true, PointerFeature.KeepAwakeMode, PointerFeature.KeepAwakeReason, ends, minutes);
        }) ?? new ExtrasKeepAwakeStatus(false, DefaultMinutes: minutes);
    }

    private static KeepAwakeSchedule Copy(KeepAwakeSchedule s) => new(s.Days, s.From, s.To, s.Enabled);

    public IReadOnlyList<KeepAwakeSchedule> KeepAwakeSchedules() => PointerConfig.KeepAwake(engine.Config).Schedules.Select(Copy).ToList();

    public ExtrasEdit EditKeepAwakeSchedules(string source, string? undo, Func<List<KeepAwakeSchedule>, List<KeepAwakeSchedule>?> change)
    {
        var outcome = OnUi<ExtrasEdit?>(() =>
        {
            var live = PointerConfig.KeepAwake(engine.Config).Schedules.Select(Copy).ToList();
            if (change(live.Select(Copy).ToList()) is not { } next) return ExtrasEdit.Declined;
            if (next.Count == live.Count && live.Zip(next).All(p => KeepAwakeApi.Same(p.First, p.Second))) return ExtrasEdit.Applied;
            if (undo != null)
            {
                // The page's own delete: one undo step, the Undo button for ten seconds.
                UndoableEdit.Do(engine, undo, cfg =>
                {
                    var before = ConfigUndo.Capture(new[] { ConfigUndo.Slice.KeepAwakeSchedules }, cfg);
                    PointerConfig.UpdateKeepAwake(cfg, k => k.Schedules = next.Select(Copy).ToList());
                    return before.Restore;
                });
            }
            else
            {
                var copy = UndoableEdit.Copy(engine.Config);
                PointerConfig.UpdateKeepAwake(copy, k => k.Schedules = next.Select(Copy).ToList());
                engine.UpdateConfig(copy);
            }
            return ExtrasEdit.Applied;
        });
        return outcome ?? ExtrasEdit.TimedOut;            // the UI thread did not answer: nothing was changed
    }

    // ---- Backup

    public ExtrasBackupSettings BackupSettings() => SyncExtras.BackupSettings() ?? new ExtrasBackupSettings("", false, false, false, 14, false, false);
    public IReadOnlyList<ExtrasBackupFile> BackupFiles() => SyncExtras.BackupFiles();
    public ExtrasResult<ExtrasBackupInspect> BackupInspect(string name) => SyncExtras.BackupInspect(name);
    public void BackupCreate(Action<ExtrasResult<ExtrasBackupCreated>> done) => SyncExtras.BackupCreate("api", done);
    public void BackupRestore(string name, Action<ExtrasResult<ExtrasBackupRestored>> done) => SyncExtras.BackupRestore(name, done);

    // ---- Sync

    public ExtrasSyncStatus SyncStatus() { TryWatchSync(); return SyncExtras.Status(); }
    public void SyncNow(Action<ExtrasResult<ExtrasSyncStatus>> done) => SyncExtras.SyncNow(done);

    // ---- History

    public IReadOnlyList<ExtrasHistoryDevice> HistoryDevices() => SyncExtras.HistoryDevices();
    public IReadOnlyList<ExtrasHistorySnapshot> HistorySnapshots(string device) => SyncExtras.HistorySnapshots(device);
    public ExtrasHistoryComparison? HistoryCompare(string device, string snapshot) => SyncExtras.HistoryCompare(device, snapshot);
    public ExtrasResult<ExtrasHistorySnapshot> HistorySave(string device, string? note) => SyncExtras.HistorySave(device, note);
    public void HistoryRestore(string device, string snapshot, Action<ExtrasResult<ExtrasHistoryRestore>> done) => SyncExtras.HistoryRestore(device, snapshot, done);

    // ---- Health, Mirror, break timer

    public IReadOnlyList<ExtrasHealth> Health() => SyncExtras.Health(devices());

    public ExtrasCameras MirrorCameras()
    {
        try
        {
            var (list, selected) = PointerFeature.MirrorCamerasAsync(engine.Config).GetAwaiter().GetResult();
            // The permission is the person's Windows privacy setting; listing cameras does not read it, and never asks.
            return new ExtrasCameras(list.Select(c => new ExtrasCamera(c.Id, c.Name)).ToList(), string.IsNullOrWhiteSpace(selected) ? null : selected, "unknown");
        }
        catch (Exception e) { Log.Warn("The API could not list the cameras: " + e.GetType().Name); return new ExtrasCameras(Array.Empty<ExtrasCamera>(), null, "unknown"); }
    }

    public ExtrasBreak BreakStatus()
    {
        var (phase, left, over) = OnUi(PointerFeature.BreakState);
        return new ExtrasBreak(phase ?? "idle", left, over);
    }

    // ---- Home

    public IReadOnlyList<string> HomeQuickActions() => PointerConfig.Home(engine.Config).QuickActions.ToList();

    public IReadOnlyList<ExtrasHomeWorkspace> HomeWorkspaces()
    {
        try { return WorkspaceApi.WithIds(WorkspaceStore.Read(engine.Config)).Select(w => new ExtrasHomeWorkspace(w.Id!, w.Name)).ToList(); }
        catch (Exception) { return Array.Empty<ExtrasHomeWorkspace>(); }
    }

    public ExtrasEdit EditHome(string source, Func<List<string>, List<string>?> change)
    {
        var outcome = OnUi<ExtrasEdit?>(() =>
        {
            var live = PointerConfig.Home(engine.Config).QuickActions.ToList();
            if (change(live.ToList()) is not { } next) return ExtrasEdit.Declined;
            if (next.SequenceEqual(live)) return ExtrasEdit.Applied;
            lock (gate) applying++;
            try
            {
                var copy = UndoableEdit.Copy(engine.Config);
                PointerConfig.UpdateHome(copy, h => h.QuickActions = next.ToList());
                engine.UpdateConfig(copy);
            }
            finally { lock (gate) { applying--; lastHome = PointerConfig.Home(engine.Config).QuickActions.ToList(); } }
            return ExtrasEdit.Applied;
        });
        return outcome ?? ExtrasEdit.TimedOut;
    }
}

/// <summary>The additive members of <c>GET /v2/state</c> that only this app can say (docs/cli-api-v2.md section 9.1): whether the break timer is on, <c>details</c> and <c>firstRun</c>.</summary>
internal sealed class StateExtras : IStateExtension
{
    private readonly PerchEngine engine;
    public StateExtras(PerchEngine engine) { this.engine = engine; }

    public void Extend(JsonObject state)
    {
        try
        {
            var config = engine.Config;
            var dispatcher = Application.Current?.Dispatcher;
            (string Phase, bool Zoom, bool Draw, (bool Showing, bool Running, Perch.Pointer.Core.Teleprompter.TeleprompterMode Mode, string? Script) Tp) live =
                ("idle", false, false, (false, false, Perch.Pointer.Core.Teleprompter.TeleprompterMode.Manual, null));
            if (dispatcher != null)
            {
                Func<(string, bool, bool, (bool, bool, Perch.Pointer.Core.Teleprompter.TeleprompterMode, string?))> read = () =>
                    (PointerFeature.BreakState().Phase, PointerFeature.ZoomShowing, PointerFeature.DrawShowing, PointerFeature.TeleprompterSnapshot());
                try { live = dispatcher.CheckAccess() ? read() : dispatcher.Invoke(read, System.Windows.Threading.DispatcherPriority.Normal, CancellationToken.None, TimeSpan.FromSeconds(2)); }
                catch (Exception) { /* the UI thread is busy: say what the config says and leave the live parts at off */ }
            }
            state["breakTimer"] = new JsonObject { ["on"] = live.Phase != "idle" };
            state["teleprompter"] = Perch.Pointer.Core.Teleprompter.TeleprompterAutomation.StateFeature(live.Tp.Showing, live.Tp.Running, live.Tp.Mode, live.Tp.Script);
            state["details"] = StateDetails.Details(config, live.Zoom, live.Draw);
            state["firstRun"] = StateDetails.FirstRun(AppearanceSettings.WelcomeShown);
        }
        catch (Exception e) { Log.Warn("The API could not add the extra state members: " + e.GetType().Name); }
    }
}

internal sealed partial class HostBridge : IDiagnosticsFacts
{
    internal ExtrasHostPart? Extras { get; set; }
    /// <summary>The devices Perch lists, set by the app once the features have started.</summary>
    internal Func<IReadOnlyList<DeviceInfo>> DeviceSource { get; set; } = () => Array.Empty<DeviceInfo>();

    /// <summary>Make the extras part (called from <see cref="AutomationHostParts.Attach"/>): its events need the runtime, which exists only later (see <see cref="StartExtras"/>).</summary>
    internal ExtrasHostPart MakeExtras(PerchEngine engine)
    {
        var part = new ExtrasHostPart(engine, () => DeviceSource(), (type, data) => Runtime?.Events.Publish(type, data), () => Runtime?.Revision.Current ?? "");
        Extras = part;
        return part;
    }

    /// <summary>Start the extras events (home.changed, sync.changed, backup.created) once the runtime exists.</summary>
    public void StartExtras() => Extras?.Start();

    // ---- the facts the extra doctor checks and the log route read (DiagnosticsFacts). Each reads and never changes anything.

    private static readonly DateTime ProcessStart = Process.GetCurrentProcess().StartTime;

    public TokenFileFacts? TokenFileFacts()
    {
        try
        {
            var path = AutomationFiles.TokenPath(Paths.DataDir);
            if (!File.Exists(path)) return new TokenFileFacts(path, false);
            // Windows keeps the file in the person's own AppData folder; it does not say who else can read it, so OwnerOnly stays unknown.
            var running = Runtime?.Services.TokenProvider?.Invoke();
            bool? matches = null;
            if (!string.IsNullOrEmpty(running))
            {
                try { matches = string.Equals(File.ReadAllText(path).Trim(), running, StringComparison.Ordinal); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { matches = null; }
            }
            return new TokenFileFacts(path, true, null, matches);
        }
        catch (Exception) { return null; }
    }

    public bool? InputEngineRunning() => engine.IsPaused ? null : engine.HooksInstalled;

    public IReadOnlyList<DeviceAccessProblem>? DeviceAccessProblems()
    {
        var lines = LogTail.ReadLines(Log.CurrentPath ?? Paths.LogFile, 2000);
        if (lines == null) return null;
        var known = FeatureHost.Current?.AllDevices() ?? Array.Empty<DeviceInfo>();
        // The id is the device id `device list` and the device events use (the feature's device kind), matched by the name the log line holds.
        string? IdOf(string name)
        {
            var hits = known.Where(k => string.Equals(k.Title, name, StringComparison.OrdinalIgnoreCase) || k.Title.Contains(name, StringComparison.OrdinalIgnoreCase) || name.Contains(k.Title, StringComparison.OrdinalIgnoreCase)).Select(k => k.Kind).Distinct().ToList();
            return hits.Count == 1 ? hits[0] : null;
        }
        return DeviceAccessLog.Find(lines, ProcessStart).Select(l => new DeviceAccessProblem(l.Name, l.Cause,
            "Another program may be holding it: quit Logi Options+ or the ELECOM Mouse Assistant, then unplug and replug the device.", IdOf(l.Name))).ToList();
    }

    public IReadOnlyList<DisplayLayoutFact>? DisplayFacts()
    {
        if (windowsArea == null) return null;
        try
        {
            return DisplayCatalog.Number(windowsArea.Displays()).Select(d => new DisplayLayoutFact(d.Index, d.Record.Name, (int)Math.Round(d.Record.Frame.X), (int)Math.Round(d.Record.Frame.Y),
                (int)Math.Round(d.Record.Frame.W), (int)Math.Round(d.Record.Frame.H))).ToList();
        }
        catch (Exception) { return null; }
    }

    public SyncReachabilityFact? SyncReachability()
    {
        try
        {
            var task = SyncExtras.ReachabilityAsync();
            return task.Wait(TimeSpan.FromSeconds(5)) ? task.Result : null;
        }
        catch (Exception) { return null; }
    }

    public BackupFolderFacts? BackupFolderFacts() => SyncExtras.BackupFolder();

    public DiskFacts? DiskFacts()
    {
        long? free = null;
        try
        {
            var root = Path.GetPathRoot(Path.GetFullPath(Paths.DataDir));
            if (root != null) free = new DriveInfo(root).AvailableFreeSpace;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException) { }
        var path = Log.CurrentPath ?? Paths.LogFile;
        return new DiskFacts(path, LogTail.SizeOf(path), free);
    }

    public string? LogPath() => Log.CurrentPath ?? Paths.LogFile;

    public IReadOnlyList<string>? LogLines(int max) => LogTail.ReadLines(Log.CurrentPath ?? Paths.LogFile, max);
}
