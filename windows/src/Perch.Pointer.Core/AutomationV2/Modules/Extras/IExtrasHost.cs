namespace Perch.Pointer.Core.V2;

// What the extras area needs from the app (docs/cli-api-v2.md section 9.1): one interface, implemented by the Windows app in Perch.Windows/Control/AutomationV2/HostBridge.Extras.cs and by a
// fake in the tests. The module decides every shape, name, rule and message that does not need the system; this interface is only what does. Every method may be called from any thread; the
// app's implementation hops to the UI thread itself. A job's work (BackupCreate, BackupRestore, SyncNow, HistoryRestore) reports through <c>done</c>, once, on any thread. Mirrors ExtrasHost.swift.

/// <summary>A value or the failure that stopped it (Swift's <c>Result</c>).</summary>
public sealed class ExtrasResult<T>
{
    public T? Value { get; }
    public Failure? Failure { get; }
    private ExtrasResult(T? value, Failure? failure) { Value = value; Failure = failure; }
    public bool IsOk => Failure == null;
    public static ExtrasResult<T> Ok(T value) => new(value, null);
    public static ExtrasResult<T> Fail(Failure failure) => new(default, failure);
}

/// <summary>The result of editing a list through the app's store.</summary>
public enum ExtrasEdit
{
    /// <summary>Applied.</summary>
    Applied,
    /// <summary>The change declined to run (the list was not what the caller read).</summary>
    Declined,
    /// <summary>The app's UI thread did not answer in time.</summary>
    TimedOut,
}

// ---- Keep Awake

public sealed record ExtrasKeepAwakeStatus(bool On, string? Mode = null, string? Reason = null, DateTimeOffset? EndsAt = null, int? DefaultMinutes = null);

// ---- Backup and sync

public sealed record ExtrasBackupSettings(string Path, bool IsDefault, bool Exists, bool Automatic, int Keep, bool IncludeMacros, bool HasSavedPassphrase);

public sealed record ExtrasBackupFile(string Name, DateTimeOffset Date, long Size, bool Automatic);

/// <summary>What restoring one item would do, as the app's preview says it. <c>Kind</c> is changed, added or removed.</summary>
public sealed record ExtrasBackupChange(string Item, string Kind, IReadOnlyList<string>? Details = null);

/// <summary><c>Macros</c> is none, sealed-openable or sealed-needs-passphrase.</summary>
public sealed record ExtrasBackupInspect(DateTimeOffset CreatedAt, string? Host, string? AppVersion, int ItemCount, string Macros, IReadOnlyList<ExtrasBackupChange> Changes);

public sealed record ExtrasBackupCreated(ExtrasBackupFile File, IReadOnlyList<string>? Notes = null);

/// <summary><c>Macros</c> is restored, left-out or none.</summary>
public sealed record ExtrasBackupRestored(string? SafetyCopy, bool SettingsChanged, int Names = 0, IReadOnlyList<string>? KeyboardsWaiting = null, string Macros = "none", IReadOnlyList<string>? Notes = null);

/// <summary><c>State</c> is off, idle, syncing, error, conflicts or needs-choice. <c>Host</c> is the server's host name only.</summary>
public sealed record ExtrasSyncStatus(bool Enabled, bool Configured, string State, DateTimeOffset? LastSynced = null, string? Detail = null, string? Error = null, int Conflicts = 0, string? Host = null);

// ---- History

/// <summary><c>Kind</c> is mouse or keyboard.</summary>
public sealed record ExtrasHistoryDevice(string Id, string Name, string Kind, int Count, DateTimeOffset? Latest = null);

public sealed record ExtrasHistorySnapshot(string Id, DateTimeOffset Date, string Reason, string? Note = null);

/// <summary>A snapshot compared with the device now.</summary>
public sealed record ExtrasHistoryComparison(IReadOnlyList<string> Changes, bool Restorable = true, string? RestoreNote = null);

public sealed record ExtrasHistoryRestore(int Changed, IReadOnlyList<string>? Remaining = null, IReadOnlyList<string>? Notes = null);

// ---- Health, Mirror, break

/// <summary>Totals only: never a key, never what was typed.</summary>
public sealed record ExtrasKeyUse(bool Counting, int Days = 0, long Presses = 0, long SuspectedDoubleTypes = 0);

public sealed record ExtrasHealth(string DeviceId, string Name, bool Connected, int? BatteryPercent = null, bool Charging = false, int Readings = 0, DateTimeOffset? Since = null,
    DateTimeOffset? LastReading = null, double? HoursLeft = null, ExtrasKeyUse? KeyUse = null);

public sealed record ExtrasCamera(string Id, string Name);

/// <summary><c>Permission</c> is granted, denied, not-determined or unknown.</summary>
public sealed record ExtrasCameras(IReadOnlyList<ExtrasCamera> Cameras, string? Selected = null, string Permission = "unknown");

/// <summary><c>Phase</c> is idle, running or expired.</summary>
public sealed record ExtrasBreak(string Phase, int? SecondsLeft = null, int? OverSeconds = null);

/// <summary>A workspace as Home needs to know it.</summary>
public sealed record ExtrasHomeWorkspace(string Id, string Name);

public interface IExtrasHost
{
    /// <summary>Features this build does not have, by feature (keepAwake, backup, sync, history, health, home, mirror, breakTimer) and why.</summary>
    IReadOnlyDictionary<string, string> Unavailable { get; }

    // Keep Awake
    ExtrasKeepAwakeStatus KeepAwakeStatus();
    IReadOnlyList<KeepAwakeSchedule> KeepAwakeSchedules();
    /// <summary>
    /// Replace the schedule list through the store the Keep Awake page binds to (one undo step, the revision bump and sync follow). <paramref name="change"/> runs on the UI thread against
    /// the live list (copies) and returns the new one, or null to decline. With <paramref name="undo"/>, the app's own Undo is offered with that text.
    /// </summary>
    ExtrasEdit EditKeepAwakeSchedules(string source, string? undo, Func<List<KeepAwakeSchedule>, List<KeepAwakeSchedule>?> change);

    // Backup
    ExtrasBackupSettings BackupSettings();
    IReadOnlyList<ExtrasBackupFile> BackupFiles();
    ExtrasResult<ExtrasBackupInspect> BackupInspect(string name);
    void BackupCreate(Action<ExtrasResult<ExtrasBackupCreated>> done);
    void BackupRestore(string name, Action<ExtrasResult<ExtrasBackupRestored>> done);

    // Sync
    ExtrasSyncStatus SyncStatus();
    void SyncNow(Action<ExtrasResult<ExtrasSyncStatus>> done);

    // History
    IReadOnlyList<ExtrasHistoryDevice> HistoryDevices();
    IReadOnlyList<ExtrasHistorySnapshot> HistorySnapshots(string device);
    ExtrasHistoryComparison? HistoryCompare(string device, string snapshot);
    ExtrasResult<ExtrasHistorySnapshot> HistorySave(string device, string? note);
    void HistoryRestore(string device, string snapshot, Action<ExtrasResult<ExtrasHistoryRestore>> done);

    // Health, Mirror, break timer
    IReadOnlyList<ExtrasHealth> Health();
    ExtrasCameras MirrorCameras();
    ExtrasBreak BreakStatus();

    // Home
    IReadOnlyList<string> HomeQuickActions();
    IReadOnlyList<ExtrasHomeWorkspace> HomeWorkspaces();
    /// <summary>Replace the Home list through the app's store. <paramref name="change"/> runs on the UI thread against the live list and returns the new one, or null to decline.</summary>
    ExtrasEdit EditHome(string source, Func<List<string>, List<string>?> change);
}
