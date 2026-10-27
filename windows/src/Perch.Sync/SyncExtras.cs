using System.Net.Sockets;
using System.Windows;
using Perch.Core.Config;
using Perch.Core.Devices;
using Perch.Keyboards.Core;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Sync.Core;

namespace Perch.Sync;

/// <summary>A backup file was written by anything. <c>Source</c> is ui (the button), api or cli (a request), or automatic (the daily one).</summary>
public sealed record BackupWrittenInfo(string Name, long Size, bool Automatic, string Source);

/// <summary>
/// What the automation API's extras area (docs/cli-api-v2.md section 9.1) reads and does through Backup and Sync, History and Health, in the API's own types. It goes through the same services the
/// pages use (<see cref="BackupService"/>, <see cref="SyncService"/>, <see cref="HistoryService"/>, <see cref="HealthService"/>, <see cref="KeyUseService"/>), on the UI thread where they ask for it, so
/// the safety copies, History snapshots, revisions and events are the app's own. Never takes or returns a password, passphrase, header or token: a backup is sealed only with the passphrase saved on
/// this PC, sync shows the server's host name only, and key use is totals. Null (or a failure) means Backup and Sync has not started.
/// </summary>
public static class SyncExtras
{
    private static SyncServices? S => SyncFeature.Current?.Services;

    /// <summary>Whether Backup and Sync has started.</summary>
    public static bool Started => S != null;

    /// <summary>Set while a request that came through the API runs, so the backup it makes says who asked. Null for the app's own button.</summary>
    private static volatile string? requestSource;

    /// <summary>A backup file was written, by anything.</summary>
    public static event Action<BackupWrittenInfo>? BackupWritten;

    static SyncExtras()
    {
        BackupService.Written += (name, size, automatic) =>
        {
            try { BackupWritten?.Invoke(new BackupWrittenInfo(name, size, automatic, requestSource ?? (automatic ? "automatic" : "ui"))); }
            catch (Exception e) { Log.Warn("A listener for a new backup failed: " + e.Message); }
        };
    }

    private static Failure NotStarted() => new(ErrorCode.NotRunning, "Backup and Sync has not started yet.", null, "Try again in a moment.");

    private static T? OnUi<T>(Func<T> work)
    {
        var dispatcher = Application.Current?.Dispatcher;
        if (dispatcher == null) return default;
        if (dispatcher.CheckAccess()) return work();
        var tcs = new TaskCompletionSource<T>(TaskCreationOptions.RunContinuationsAsynchronously);
        dispatcher.BeginInvoke(() => { try { tcs.SetResult(work()); } catch (Exception e) { tcs.SetException(e); } });
        return tcs.Task.Wait(TimeSpan.FromSeconds(10)) ? tcs.Task.Result : default;
    }

    private static void OnUiLater(Action work)
    {
        var dispatcher = Application.Current?.Dispatcher;
        if (dispatcher == null) return;
        if (dispatcher.CheckAccess()) work(); else dispatcher.BeginInvoke(work);
    }

    // ---- backup

    public static ExtrasBackupSettings? BackupSettings()
    {
        if (S is not { } s) return null;
        var b = s.Backup;
        return new ExtrasBackupSettings(b.Folder, b.FolderIsDefault, b.FolderExists, b.Settings.Automatic, b.Settings.Keep, b.Settings.IncludeMacros, b.HasSavedPassphrase);
    }

    public static IReadOnlyList<ExtrasBackupFile> BackupFiles()
    {
        if (S is not { } s) return Array.Empty<ExtrasBackupFile>();
        return OnUi(() =>
        {
            s.Backup.Refresh();
            return (IReadOnlyList<ExtrasBackupFile>)s.Backup.Files.Select(f => new ExtrasBackupFile(f.Name, f.Date, f.Size, f.IsAutomatic)).ToList();
        }) ?? Array.Empty<ExtrasBackupFile>();
    }

    /// <summary>The file in the backup folder with exactly this name: the only way a request reaches a file (it never names a path).</summary>
    private static BackupFile? FindFile(SyncServices s, string name) => s.Backup.Files.FirstOrDefault(f => string.Equals(f.Name, name, StringComparison.Ordinal));

    public static ExtrasResult<ExtrasBackupInspect> BackupInspect(string name)
    {
        if (S is not { } s) return ExtrasResult<ExtrasBackupInspect>.Fail(NotStarted());
        return OnUi(() =>
        {
            try
            {
                var file = FindFile(s, name) ?? throw new BackupException(BackupErrorKind.NotABackup);
                var ins = s.Backup.Inspect(file.Path);
                var access = s.Backup.MacroAccessFor(ins.Bundle);
                var macros = access switch { BackupService.MacroAccess.OpenedWithSavedPassphrase => "sealed-openable", BackupService.MacroAccess.NeedsPassphrase => "sealed-needs-passphrase", _ => "none" };
                var changes = ins.Preview.Entries.Select(e => new ExtrasBackupChange(ConfigItems.Title(e.Key, DeviceKinds.Title), e.Kind.ToString().ToLowerInvariant(),
                    e.Details.Select(d => $"{d.Area}: {d.Text}").ToList())).ToList();
                return ExtrasResult<ExtrasBackupInspect>.Ok(new ExtrasBackupInspect(ins.Bundle.CreatedAt, ins.Bundle.Host, ins.Bundle.AppVersion, ins.Bundle.Items.Count, macros, changes));
            }
            catch (BackupException e) { return ExtrasResult<ExtrasBackupInspect>.Fail(new Failure(ErrorCode.ValidationFailed, "That backup could not be read: " + e.Message)); }
        }) ?? ExtrasResult<ExtrasBackupInspect>.Fail(new Failure(ErrorCode.Busy, "Perch's main thread did not answer in time."));
    }

    /// <summary>Make a backup the way the Back up now button does (the passphrase saved on this PC seals macros; none is ever typed here).</summary>
    public static void BackupCreate(string source, Action<ExtrasResult<ExtrasBackupCreated>> done)
    {
        if (S is not { } s) { done(ExtrasResult<ExtrasBackupCreated>.Fail(NotStarted())); return; }
        OnUiLater(() =>
        {
            try
            {
                requestSource = source;
                string path;
                try { path = s.Backup.BackUp(null, automatic: false); } finally { requestSource = null; }
                var info = new FileInfo(path);
                var notes = new List<string>();
                if (s.Backup.LastError is { Length: > 0 } note) notes.Add(note);
                done(ExtrasResult<ExtrasBackupCreated>.Ok(new ExtrasBackupCreated(new ExtrasBackupFile(info.Name, new DateTimeOffset(info.LastWriteTimeUtc, TimeSpan.Zero), info.Length, false), notes)));
            }
            catch (BackupException e) { done(ExtrasResult<ExtrasBackupCreated>.Fail(new Failure(ErrorCode.ValidationFailed, e.Message))); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { done(ExtrasResult<ExtrasBackupCreated>.Fail(new Failure(ErrorCode.ValidationFailed, "The backup folder cannot be written."))); }
            catch (Exception e) { Log.Warn("Backup from the API failed: " + e.GetType().Name); done(ExtrasResult<ExtrasBackupCreated>.Fail(new Failure(ErrorCode.Internal, "The backup did not work: " + e.Message))); }
        });
    }

    /// <summary>Restore a backup the way the Restore button does: a History snapshot of each device and a whole safety copy first, keyboards set aside, sealed macros opened only with the saved passphrase.</summary>
    public static void BackupRestore(string name, Action<ExtrasResult<ExtrasBackupRestored>> done)
    {
        if (S is not { } s) { done(ExtrasResult<ExtrasBackupRestored>.Fail(NotStarted())); return; }
        OnUiLater(() =>
        {
            try
            {
                var file = FindFile(s, name) ?? throw new BackupException(BackupErrorKind.NotABackup);
                var ins = s.Backup.Inspect(file.Path);
                var (applied, macroSets) = s.Backup.Restore(ins, null);
                var macros = !ins.Bundle.HasMacros ? "none" : macroSets > 0 ? "restored" : "left-out";
                var notes = new List<string>();
                if (macros == "left-out") notes.Add("Sealed macros were left out: no passphrase is saved on this computer.");
                if (applied.ForeignItems > 0) notes.Add($"{applied.ForeignItems} {(applied.ForeignItems == 1 ? "item" : "items")} from another computer {(applied.ForeignItems == 1 ? "was" : "were")} kept aside, not applied here.");
                if (applied.SafetyCopy == null) notes.Add("A safety copy of the settings could not be saved first.");
                done(ExtrasResult<ExtrasBackupRestored>.Ok(new ExtrasBackupRestored(applied.SafetyCopy, applied.SettingsChanged, applied.NamesApplied, applied.Waiting.ToList(), macros, notes)));
            }
            catch (BackupException e) { done(ExtrasResult<ExtrasBackupRestored>.Fail(new Failure(ErrorCode.ValidationFailed, "That backup could not be restored: " + e.Message))); }
            catch (Exception e) { Log.Error("Restore from the API failed", e); done(ExtrasResult<ExtrasBackupRestored>.Fail(new Failure(ErrorCode.Internal, "The restore did not work: " + e.Message))); }
        });
    }

    public static BackupFolderFacts? BackupFolder()
    {
        if (S is not { } s) return null;
        var b = s.Backup;
        var folder = b.Folder;
        var exists = Directory.Exists(folder);
        // Writable is judged without writing anything (a probe file in a cloud-synced folder would sync): the folder is there, is not read-only, and its drive is ready.
        var writable = false;
        try
        {
            if (exists)
            {
                var root = Path.GetPathRoot(Path.GetFullPath(folder));
                writable = !new DirectoryInfo(folder).Attributes.HasFlag(FileAttributes.ReadOnly) && (root == null || new DriveInfo(root).IsReady);
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException) { writable = false; }
        return new BackupFolderFacts(b.Settings.Automatic, folder, exists, writable);
    }

    // ---- sync

    private static string StateOf(SyncStatus status) => status switch
    {
        SyncStatus.Off => "off", SyncStatus.Idle or SyncStatus.UpToDate => "idle", SyncStatus.Syncing => "syncing", SyncStatus.Failed => "error",
        SyncStatus.NeedsChoice => "needs-choice", _ => "conflicts",
    };

    private static ExtrasSyncStatus StatusOf(SyncServices s)
    {
        var sync = s.Sync;
        var folder = sync.Settings.Folder;
        return new ExtrasSyncStatus(sync.Settings.Enabled, sync.IsConfigured, StateOf(sync.Status), sync.LastSynced, sync.Detail, sync.FailureMessage, sync.Conflicts.Count,
            string.IsNullOrWhiteSpace(folder) ? null : SecretFilter.HostOnly(folder));
    }

    public static ExtrasSyncStatus Status() => S is { } s ? StatusOf(s) : new ExtrasSyncStatus(false, false, "off");

    /// <summary>Run one round the way the Sync now button does, and report how it ended.</summary>
    public static void SyncNow(Action<ExtrasResult<ExtrasSyncStatus>> done)
    {
        if (S is not { } s) { done(ExtrasResult<ExtrasSyncStatus>.Fail(NotStarted())); return; }
        _ = Task.Run(async () =>
        {
            try
            {
                await s.Sync.SyncNowAsync(manual: true).ConfigureAwait(false);
                // a round that was already running reports when it has finished
                for (var i = 0; i < 120 && s.Sync.Status == SyncStatus.Syncing; i++) await Task.Delay(500).ConfigureAwait(false);
                done(ExtrasResult<ExtrasSyncStatus>.Ok(StatusOf(s)));
            }
            catch (Exception e) { Log.Warn("Sync from the API failed: " + e.GetType().Name); done(ExtrasResult<ExtrasSyncStatus>.Fail(new Failure(ErrorCode.Internal, "Sync stopped: " + e.Message))); }
        });
    }

    /// <summary>The state moved (off, idle, syncing, error, conflicts, needs-choice). Raised on the UI thread, only when the state differs from the last one told.</summary>
    public static event Action<ExtrasSyncStatus>? SyncStateChanged;
    private static string? lastTold;
    private static SyncService? watched;

    /// <summary>Start telling <see cref="SyncStateChanged"/> (once; safe to call again). Returns false until Backup and Sync has started.</summary>
    public static bool WatchSync()
    {
        if (S is not { } s) return false;
        if (ReferenceEquals(watched, s.Sync)) return true;
        watched = s.Sync;
        lastTold = StateOf(s.Sync.Status);
        s.Sync.Changed += () =>
        {
            var now = StatusOf(s);
            if (now.State == lastTold) return;
            lastTold = now.State;
            try { SyncStateChanged?.Invoke(now); } catch (Exception e) { Log.Warn("A listener for sync changes failed: " + e.Message); }
        };
        return true;
    }

    /// <summary>A bounded (3 s) connection to the sync server's host, nothing sent: no request, no credentials. Only the host name is reported.</summary>
    public static async Task<SyncReachabilityFact?> ReachabilityAsync()
    {
        if (S is not { } s) return null;
        var sync = s.Sync;
        if (!sync.Settings.Enabled) return new SyncReachabilityFact("off");
        if (!sync.IsConfigured) return new SyncReachabilityFact("not-configured");
        if (!Uri.TryCreate(sync.Settings.Folder.Trim(), UriKind.Absolute, out var uri) || string.IsNullOrEmpty(uri.Host)) return new SyncReachabilityFact("unreachable", SecretFilter.HostOnly(sync.Settings.Folder), "the address is not a web address");
        var host = SecretFilter.HostOnly(sync.Settings.Folder);
        try
        {
            using var client = new TcpClient();
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(3));
            await client.ConnectAsync(uri.Host, uri.Port, timeout.Token).ConfigureAwait(false);
            return new SyncReachabilityFact("reachable", host);
        }
        catch (OperationCanceledException) { return new SyncReachabilityFact("unreachable", host, "timed out"); }
        catch (SocketException e) { return new SyncReachabilityFact("unreachable", host, e.SocketErrorCode == SocketError.HostNotFound ? "the name could not be found" : e.SocketErrorCode == SocketError.ConnectionRefused ? "the connection was refused" : "no connection"); }
        catch (Exception e) { return new SyncReachabilityFact("unreachable", host, e.GetType().Name); }
    }

    // ---- history

    private static string NameOf(string device) => (device.StartsWith("kbd-", StringComparison.Ordinal) ? KeyboardSync.Source?.TitleOf(device) : null) ?? DeviceKinds.Title(device);

    private static string KindOf(SyncServices s, string device) => device.StartsWith("kbd-", StringComparison.Ordinal) || s.History.KeyboardKinds().Contains(device) ? "keyboard" : "mouse";

    public static IReadOnlyList<ExtrasHistoryDevice> HistoryDevices()
    {
        if (S is not { } s) return Array.Empty<ExtrasHistoryDevice>();
        var list = new List<ExtrasHistoryDevice>();
        try
        {
            foreach (var d in s.History.Store.Devices())
            {
                var snaps = s.History.Snapshots(d);
                list.Add(new ExtrasHistoryDevice(d, NameOf(d), KindOf(s, d), snaps.Count, snaps.Count == 0 ? null : snaps.Max(x => x.Date)));
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Warn("The API could not list the history: " + e.Message); }
        return list;
    }

    public static IReadOnlyList<ExtrasHistorySnapshot> HistorySnapshots(string device)
    {
        if (S is not { } s) return Array.Empty<ExtrasHistorySnapshot>();
        try { return s.History.Snapshots(device).Select(x => new ExtrasHistorySnapshot(x.Id, x.Date, x.Reason.Raw(), x.Note)).ToList(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return Array.Empty<ExtrasHistorySnapshot>(); }
    }

    /// <summary>A snapshot compared with the device now, as the History page does it. Null when the device cannot be read now (a keyboard that Perch has not read this session).</summary>
    public static ExtrasHistoryComparison? HistoryCompare(string device, string snapshot)
    {
        if (S is not { } s) return null;
        return OnUi(() =>
        {
            var snap = s.History.Snapshots(device).FirstOrDefault(x => x.Id == snapshot);
            if (snap == null) return null;
            var now = s.History.Current(device);
            var hasState = now.Mouse is { IsEmpty: false } || now.Keyboard.HasValue;
            if (!hasState || (snap.Keyboard.HasValue && !now.Keyboard.HasValue)) return null;
            var changes = SnapshotDiff.Between(now, snap, device, s.History.NamingFor(device)).Select(c => c.Text).ToList();
            if (snap.Keyboard.HasValue && !s.History.KeyboardConnected(device))
                return new ExtrasHistoryComparison(changes, false, "Plug the keyboard in by cable first: it has to be connected to be restored.");
            if (snap.Mouse == null && !snap.Keyboard.HasValue) return new ExtrasHistoryComparison(changes, false, "That snapshot has no settings to put back.");
            return new ExtrasHistoryComparison(changes, true);
        });
    }

    public static ExtrasResult<ExtrasHistorySnapshot> HistorySave(string device, string? note)
    {
        if (S is not { } s) return ExtrasResult<ExtrasHistorySnapshot>.Fail(NotStarted());
        return OnUi(() =>
        {
            var now = s.History.Current(device);
            if (!(now.Mouse is { IsEmpty: false } || now.Keyboard.HasValue))
                return ExtrasResult<ExtrasHistorySnapshot>.Fail(new Failure(ErrorCode.ValidationFailed, $"Nothing is set up for {NameOf(device)} yet, so there is nothing to keep."));
            var before = s.History.Snapshots(device).Select(x => x.Id).ToHashSet();
            s.History.SaveByHand(device, note);
            var made = s.History.Snapshots(device).Where(x => !before.Contains(x.Id)).OrderByDescending(x => x.Date).FirstOrDefault();
            return made == null ? ExtrasResult<ExtrasHistorySnapshot>.Fail(new Failure(ErrorCode.Internal, "The snapshot could not be saved."))
                                : ExtrasResult<ExtrasHistorySnapshot>.Ok(new ExtrasHistorySnapshot(made.Id, made.Date, made.Reason.Raw(), made.Note));
        }) ?? ExtrasResult<ExtrasHistorySnapshot>.Fail(new Failure(ErrorCode.Busy, "Perch's main thread did not answer in time."));
    }

    /// <summary>The app's own restore: the current state is saved first as a "Before a restore" snapshot; a keyboard goes back through the keyboards feature's checked, read-back path.</summary>
    public static void HistoryRestore(string device, string snapshot, Action<ExtrasResult<ExtrasHistoryRestore>> done)
    {
        if (S is not { } s) { done(ExtrasResult<ExtrasHistoryRestore>.Fail(NotStarted())); return; }
        OnUiLater(async () =>
        {
            try
            {
                var snap = s.History.Snapshots(device).FirstOrDefault(x => x.Id == snapshot);
                if (snap == null) { done(ExtrasResult<ExtrasHistoryRestore>.Fail(Failure.NotFound("snapshot", snapshot))); return; }
                var report = await s.History.RestoreAsync(snap, device).ConfigureAwait(true);
                if (report.Failure != null) { done(ExtrasResult<ExtrasHistoryRestore>.Fail(new Failure(ErrorCode.Internal, report.Failure))); return; }
                done(ExtrasResult<ExtrasHistoryRestore>.Ok(new ExtrasHistoryRestore(report.Changed, report.Remaining.Select(c => c.Text).ToList(), report.Notes.ToList())));
            }
            catch (Exception e) { Log.Error("History restore from the API failed", e); done(ExtrasResult<ExtrasHistoryRestore>.Fail(new Failure(ErrorCode.Internal, "The restore did not work: " + e.Message))); }
        });
    }

    // ---- health

    /// <summary>
    /// The battery and key use of each device Perch lists. Battery is the last reading and the estimate the Health page shows. Key use is TOTALS ONLY and only for a keyboard whose key counting
    /// was switched on (<c>counting:false</c> otherwise): never a key, never what was typed.
    /// </summary>
    public static IReadOnlyList<ExtrasHealth> Health(IReadOnlyList<DeviceInfo> devices)
    {
        if (S is not { } s) return Array.Empty<ExtrasHealth>();
        var list = new List<ExtrasHealth>();
        foreach (var d in devices)
        {
            try
            {
                var samples = s.Health.Batteries.Samples(d.Kind);
                int? percent = null; var charging = false; DateTimeOffset? since = null, last = null; double? hours = null;
                if (samples.Count > 0)
                {
                    var latest = samples[^1];
                    percent = latest.Percent; charging = latest.Charging; since = samples[0].Date; last = latest.Date;
                    hours = BatteryTrend.EstimateFrom(samples)?.HoursLeft;
                }
                ExtrasKeyUse? keyUse = null;
                if (d.Class == DeviceClass.Keyboard)
                {
                    if (!s.KeyUse.IsEnabled(d.Kind)) keyUse = new ExtrasKeyUse(false);
                    else
                    {
                        var log = s.KeyUse.Snapshot(d.Kind);
                        var totals = log.Totals();
                        keyUse = new ExtrasKeyUse(true, log.Days.Count, totals.Presses.Values.Sum(v => (long)v), totals.Chatter.Values.Sum(v => (long)v));
                    }
                }
                var connected = !d.Status.StartsWith("Not connected", StringComparison.OrdinalIgnoreCase);
                list.Add(new ExtrasHealth(d.Kind, d.Title, connected, percent, charging, samples.Count, since, last, hours, keyUse));
            }
            catch (Exception e) { Log.Warn("The API could not read health for a device: " + e.GetType().Name); }
        }
        return list;
    }
}
