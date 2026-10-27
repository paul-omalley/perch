using System.Globalization;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// A fake of the app's side of the extras area, built from the <c>extras</c> member of a conformance host fixture (docs/conformance/hosts/extras.json). Everything is in memory: it never touches a
/// file, a server, a device or the user's settings. Events the real app raises on its own (a backup file written, a sync state moving) are published through <see cref="Publish"/>, as the real
/// host does. Mirrors Tests/RemapperCoreTests/ExtrasTestSupport.swift.
/// </summary>
internal sealed class FakeExtrasHost : IExtrasHost
{
    public static DateTimeOffset? Date(JsonNode? text) =>
        FxJ.Str(text) is { } s && DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : null;

    private static JsonObject Obj(JsonNode? n) => n as JsonObject ?? new JsonObject();
    private static IEnumerable<JsonObject> Objects(JsonNode? n) => (n as JsonArray)?.OfType<JsonObject>() ?? Enumerable.Empty<JsonObject>();
    private static List<string> Strs(JsonNode? n) => (n as JsonArray)?.Select(x => FxJ.Str(x)).Where(x => x != null).Select(x => x!).ToList() ?? new List<string>();

    public IReadOnlyDictionary<string, string> Unavailable { get; }
    private readonly JsonObject awake, backup, sync, history;
    public List<KeepAwakeSchedule> Schedules;
    public List<ExtrasBackupFile> Files;
    public ExtrasSyncStatus SyncState;
    public List<ExtrasHealth> HealthList;
    public ExtrasCameras Mirror;
    public ExtrasBreak BreakInfo;
    public List<string> Home;
    public List<ExtrasHomeWorkspace> Workspaces;
    public Action OnChange = () => { };
    public Action<string, JsonObject> Publish = (_, _) => { };
    public List<string> UndoMessages = new(), Restored = new();
    public int Edits, Created;
    public List<(string Device, string? Note)> SavedHistory = new();

    public FakeExtrasHost(JsonObject fixture)
    {
        Unavailable = Obj(fixture["unavailable"]).Where(kv => FxJ.Str(kv.Value) != null).ToDictionary(kv => kv.Key, kv => FxJ.Str(kv.Value)!);
        awake = Obj(fixture["keepAwake"]);
        Schedules = Objects(awake["schedules"]).Select(o => System.Text.Json.JsonSerializer.Deserialize<KeepAwakeSchedule>(o.ToJsonString())!).ToList();
        backup = Obj(fixture["backup"]);
        Files = Objects(backup["files"]).Select(f => new ExtrasBackupFile(FxJ.Str(f["name"]) ?? "", Date(f["date"]) ?? DateTimeOffset.UnixEpoch, FxJ.Int(f["size"]) ?? 0, FxJ.Bool(f["automatic"]) ?? false)).ToList();
        sync = Obj(fixture["sync"]);
        SyncState = SyncInfo(Obj(sync["status"]));
        history = Obj(fixture["history"]);
        HealthList = Objects(fixture["health"]).Select(h =>
        {
            var k = h["keyUse"] as JsonObject;
            return new ExtrasHealth(FxJ.Str(h["id"]) ?? "", FxJ.Str(h["name"]) ?? "", FxJ.Bool(h["connected"]) ?? false, FxJ.Int(h["batteryPercent"]), FxJ.Bool(h["charging"]) ?? false, FxJ.Int(h["readings"]) ?? 0,
                Date(h["since"]), Date(h["lastReading"]), FxJ.Num(h["hoursLeft"]),
                k == null ? null : new ExtrasKeyUse(FxJ.Bool(k["counting"]) ?? false, FxJ.Int(k["days"]) ?? 0, FxJ.Int(k["presses"]) ?? 0, FxJ.Int(k["suspectedDoubleTypes"]) ?? 0));
        }).ToList();
        var m = Obj(fixture["mirror"]);
        Mirror = new ExtrasCameras(Objects(m["cameras"]).Select(c => new ExtrasCamera(FxJ.Str(c["id"]) ?? "", FxJ.Str(c["name"]) ?? "")).ToList(), FxJ.Str(m["selected"]), FxJ.Str(m["permission"]) ?? "unknown");
        var b = Obj(fixture["break"]);
        BreakInfo = new ExtrasBreak(FxJ.Str(b["phase"]) ?? "idle", FxJ.Int(b["secondsLeft"]), FxJ.Int(b["overSeconds"]));
        var h2 = Obj(fixture["home"]);
        Home = Strs(h2["quickActions"]);
        Workspaces = Objects(h2["workspaces"]).Select(w => new ExtrasHomeWorkspace(FxJ.Str(w["id"]) ?? "", FxJ.Str(w["name"]) ?? "")).ToList();
    }

    public static ExtrasSyncStatus SyncInfo(JsonObject j) =>
        new(FxJ.Bool(j["enabled"]) ?? false, FxJ.Bool(j["configured"]) ?? false, FxJ.Str(j["state"]) ?? "off", Date(j["lastSynced"]), FxJ.Str(j["detail"]), FxJ.Str(j["error"]), FxJ.Int(j["conflicts"]) ?? 0, FxJ.Str(j["host"]));

    private static Failure? FailureOf(JsonNode? j)
    {
        if (j is not JsonObject o || o["error"] is not JsonObject e) return null;
        ErrorCodes.TryParse(FxJ.Str(e["code"]) ?? "internal", out var code);
        return new Failure(code, FxJ.Str(e["message"]) ?? "Failed.");
    }

    // ---- Keep Awake

    public ExtrasKeepAwakeStatus KeepAwakeStatus()
    {
        var s = Obj(awake["status"]);
        return new ExtrasKeepAwakeStatus(FxJ.Bool(s["on"]) ?? false, FxJ.Str(s["mode"]), FxJ.Str(s["reason"]), Date(s["endsAt"]), FxJ.Int(s["defaultMinutes"]));
    }

    public IReadOnlyList<KeepAwakeSchedule> KeepAwakeSchedules() => Schedules.Select(KeepAwakeApi.Copy).ToList();

    public ExtrasEdit EditKeepAwakeSchedules(string source, string? undo, Func<List<KeepAwakeSchedule>, List<KeepAwakeSchedule>?> change)
    {
        if (change(Schedules.Select(KeepAwakeApi.Copy).ToList()) is not { } next) return ExtrasEdit.Declined;
        Edits++;
        if (undo != null) UndoMessages.Add(undo);
        Schedules = next; OnChange();
        return ExtrasEdit.Applied;
    }

    // ---- Backup

    public ExtrasBackupSettings BackupSettings()
    {
        var s = Obj(backup["settings"]);
        return new ExtrasBackupSettings(FxJ.Str(s["path"]) ?? "/test/backups", FxJ.Bool(s["isDefault"]) ?? false, FxJ.Bool(s["exists"]) ?? true, FxJ.Bool(s["automatic"]) ?? false, FxJ.Int(s["keep"]) ?? 14,
            FxJ.Bool(s["includeMacros"]) ?? false, FxJ.Bool(s["hasSavedPassphrase"]) ?? false);
    }

    public IReadOnlyList<ExtrasBackupFile> BackupFiles() => Files.ToList();

    public ExtrasResult<ExtrasBackupInspect> BackupInspect(string name)
    {
        if (Obj(backup["inspections"])[name] is not JsonObject i) return ExtrasResult<ExtrasBackupInspect>.Fail(new Failure(ErrorCode.ValidationFailed, "That backup could not be read."));
        var changes = Objects(i["changes"]).Select(c => new ExtrasBackupChange(FxJ.Str(c["item"]) ?? "", FxJ.Str(c["kind"]) ?? "changed", Strs(c["details"]))).ToList();
        return ExtrasResult<ExtrasBackupInspect>.Ok(new ExtrasBackupInspect(Date(i["createdAt"]) ?? DateTimeOffset.Now, FxJ.Str(i["host"]), FxJ.Str(i["appVersion"]), FxJ.Int(i["itemCount"]) ?? 0, FxJ.Str(i["macros"]) ?? "none", changes));
    }

    public void BackupCreate(Action<ExtrasResult<ExtrasBackupCreated>> done)
    {
        var c = Obj(backup["create"]);
        if (FailureOf(c) is { } f) { done(ExtrasResult<ExtrasBackupCreated>.Fail(f)); return; }
        Created++;
        var fj = Obj(c["file"]);
        var file = new ExtrasBackupFile(FxJ.Str(fj["name"]) ?? "Perch new.perch", Date(fj["date"]) ?? DateTimeOffset.Now, FxJ.Int(fj["size"]) ?? 1, false);
        Files.Add(file);
        Publish("backup.created", new JsonObject { ["id"] = file.Name, ["name"] = file.Name, ["size"] = file.Size, ["automatic"] = false, ["source"] = "api" });
        done(ExtrasResult<ExtrasBackupCreated>.Ok(new ExtrasBackupCreated(file, Strs(c["notes"]))));
    }

    public void BackupRestore(string name, Action<ExtrasResult<ExtrasBackupRestored>> done)
    {
        var r = Obj(backup["restore"]);
        if (FailureOf(r) is { } f) { done(ExtrasResult<ExtrasBackupRestored>.Fail(f)); return; }
        Restored.Add(name);
        done(ExtrasResult<ExtrasBackupRestored>.Ok(new ExtrasBackupRestored(FxJ.Str(r["safetyCopy"]), FxJ.Bool(r["settingsChanged"]) ?? true, FxJ.Int(r["names"]) ?? 0, Strs(r["keyboardsWaiting"]), FxJ.Str(r["macros"]) ?? "none", Strs(r["notes"]))));
    }

    // ---- Sync

    public ExtrasSyncStatus SyncStatus() => SyncState;

    public void SyncNow(Action<ExtrasResult<ExtrasSyncStatus>> done)
    {
        if (FailureOf(sync) is { } f) { done(ExtrasResult<ExtrasSyncStatus>.Fail(f)); return; }
        Publish("sync.changed", new JsonObject { ["state"] = "syncing" });
        SyncState = SyncInfo(Obj(sync["after"] ?? sync["status"]));
        Publish("sync.changed", new JsonObject { ["state"] = SyncState.State });
        done(ExtrasResult<ExtrasSyncStatus>.Ok(SyncState));
    }

    // ---- History

    public IReadOnlyList<ExtrasHistoryDevice> HistoryDevices() =>
        Objects(history["devices"]).Select(d => new ExtrasHistoryDevice(FxJ.Str(d["id"]) ?? "", FxJ.Str(d["name"]) ?? "", FxJ.Str(d["kind"]) ?? "mouse", FxJ.Int(d["count"]) ?? 0, Date(d["latest"]))).ToList();

    public IReadOnlyList<ExtrasHistorySnapshot> HistorySnapshots(string device) =>
        Objects(Obj(history["snapshots"])[device]).Select(s => new ExtrasHistorySnapshot(FxJ.Str(s["id"]) ?? "", Date(s["date"]) ?? DateTimeOffset.Now, FxJ.Str(s["reason"]) ?? "manual", FxJ.Str(s["note"]))).ToList();

    public ExtrasHistoryComparison? HistoryCompare(string device, string snapshot)
    {
        if (Obj(history["compare"])[$"{device}/{snapshot}"] is not JsonObject c) return null;
        return new ExtrasHistoryComparison(Strs(c["changes"]), FxJ.Bool(c["restorable"]) ?? true, FxJ.Str(c["restoreNote"]));
    }

    public ExtrasResult<ExtrasHistorySnapshot> HistorySave(string device, string? note)
    {
        if (FailureOf(history["save"]) is { } f) return ExtrasResult<ExtrasHistorySnapshot>.Fail(f);
        SavedHistory.Add((device, note));
        return ExtrasResult<ExtrasHistorySnapshot>.Ok(new ExtrasHistorySnapshot("snap-new", Date(Obj(history["save"])["date"]) ?? DateTimeOffset.Now, "manual", note));
    }

    public void HistoryRestore(string device, string snapshot, Action<ExtrasResult<ExtrasHistoryRestore>> done)
    {
        var r = Obj(history["restore"]);
        if (FailureOf(r) is { } f) { done(ExtrasResult<ExtrasHistoryRestore>.Fail(f)); return; }
        Restored.Add($"{device}/{snapshot}");
        done(ExtrasResult<ExtrasHistoryRestore>.Ok(new ExtrasHistoryRestore(FxJ.Int(r["changed"]) ?? 0, Strs(r["remaining"]), Strs(r["notes"]))));
    }

    // ---- Health, Mirror, break

    public IReadOnlyList<ExtrasHealth> Health() => HealthList.ToList();
    public ExtrasCameras MirrorCameras() => Mirror;
    public ExtrasBreak BreakStatus() => BreakInfo;

    // ---- Home

    public IReadOnlyList<string> HomeQuickActions() => Home.ToList();
    public IReadOnlyList<ExtrasHomeWorkspace> HomeWorkspaces() => Workspaces.ToList();

    public ExtrasEdit EditHome(string source, Func<List<string>, List<string>?> change)
    {
        if (change(Home.ToList()) is not { } next) return ExtrasEdit.Declined;
        Edits++;
        Home = next; OnChange();
        return ExtrasEdit.Applied;
    }
}

/// <summary>The conformance harness's hook for the extras area: a fixture with an "extras" section gets the module bound to a <see cref="FakeExtrasHost"/>.</summary>
internal static class ExtrasConformance
{
    public static List<IAutomationModule> Bind(IEnumerable<IAutomationModule> modules, JsonObject? fixture, out FakeExtrasHost? fake)
    {
        var list = modules.ToList();
        fake = null;
        if (fixture?["extras"] is not JsonObject section) return list;
        fake = new FakeExtrasHost(section);
        for (var i = 0; i < list.Count; i++) if (list[i] is ExtrasModule) list[i] = new ExtrasModule(fake);
        return list;
    }

    public static void Attach(this FakeExtrasHost fake, V2Runtime runtime)
    {
        fake.OnChange = () => runtime.Revision.Bump();
        fake.Publish = (type, data) => runtime.Events.Publish(type, data);
    }
}

/// <summary>The facts the extra doctor checks and the log route read, from the <c>diagnostics</c> member of a fixture (docs/conformance/hosts/extras.json). Absent means "cannot tell".</summary>
internal sealed class ConformanceDiagnostics
{
    private readonly JsonObject fx;
    public ConformanceDiagnostics(JsonObject? fixture) { fx = fixture ?? new JsonObject(); }

    public TokenFileFacts? TokenFileFacts() =>
        fx["tokenFile"] is JsonObject t ? new TokenFileFacts(FxJ.Str(t["path"]), FxJ.Bool(t["exists"]) ?? true, FxJ.Bool(t["ownerOnly"]), FxJ.Bool(t["matchesRunning"])) : null;

    public bool? InputEngineRunning() => FxJ.Bool(fx["inputEngineRunning"]);

    public IReadOnlyList<DeviceAccessProblem>? DeviceAccessProblems() =>
        fx["deviceAccessProblems"] is JsonArray a ? a.OfType<JsonObject>().Select(p => new DeviceAccessProblem(FxJ.Str(p["name"]) ?? "", FxJ.Str(p["cause"]), FxJ.Str(p["hint"]), FxJ.Str(p["id"]))).ToList() : null;

    public IReadOnlyList<DisplayLayoutFact>? DisplayFacts() =>
        fx["displays"] is JsonArray a ? a.OfType<JsonObject>().Select(d => new DisplayLayoutFact(FxJ.Int(d["index"]) ?? 0, FxJ.Str(d["name"]) ?? "", FxJ.Int(d["x"]) ?? 0, FxJ.Int(d["y"]) ?? 0, FxJ.Int(d["width"]) ?? 0, FxJ.Int(d["height"]) ?? 0)).ToList() : null;

    public SyncReachabilityFact? SyncReachability() =>
        fx["syncReachability"] is JsonObject s ? new SyncReachabilityFact(FxJ.Str(s["state"]) ?? "off", FxJ.Str(s["host"]), FxJ.Str(s["reason"])) : null;

    public BackupFolderFacts? BackupFolderFacts() =>
        fx["backupFolder"] is JsonObject b ? new BackupFolderFacts(FxJ.Bool(b["automatic"]) ?? false, FxJ.Str(b["path"]) ?? "", FxJ.Bool(b["exists"]) ?? false, FxJ.Bool(b["writable"]) ?? false) : null;

    public DiskFacts? DiskFacts() =>
        fx["disk"] is JsonObject d ? new DiskFacts(FxJ.Str(d["logPath"]), FxJ.Num(d["logBytes"]) is { } l ? (long)l : null, FxJ.Num(d["freeBytes"]) is { } f ? (long)f : null) : null;

    public string? LogPath() => FxJ.Str((fx["log"] as JsonObject)?["path"]);

    public IReadOnlyList<string>? LogLines(int max) =>
        (fx["log"] as JsonObject)?["lines"] is JsonArray a ? a.Select(x => FxJ.Str(x)).Where(x => x != null).Select(x => x!).TakeLast(max).ToList() : null;
}

/// <summary>Reads of loosely typed fixture JSON (the core's own helper is internal).</summary>
internal static class FxJ
{
    public static string? Str(JsonNode? n) => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
    public static bool? Bool(JsonNode? n) => n is JsonValue v && v.TryGetValue<bool>(out var b) ? b : null;
    public static double? Num(JsonNode? n) => n is JsonValue v && !v.TryGetValue<string>(out _) && !v.TryGetValue<bool>(out _) && v.TryGetValue<double>(out var d) ? d : null;
    public static int? Int(JsonNode? n) => Num(n) is { } d ? (int)d : null;
}
