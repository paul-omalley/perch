using System.Text.Json;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Sync.Core;

namespace Perch.Sync;

internal enum SyncStatus { Off, Idle, Syncing, UpToDate, Failed, NeedsChoice, Conflicts }

/// <summary>
/// Keeps this PC's settings in step with a synced copy on the person's own WebDAV server, with the Mac's rules (see
/// <see cref="SyncEngine"/>): it reads before it writes, never overwrites a copy it has not read, merges item by item, and asks about
/// real conflicts. Off until the person turns it on and types the password. Experimental, as on the Mac.
/// </summary>
internal sealed class SyncService : IDisposable
{
    private readonly IPerchHost host;
    private readonly ConfigApplier applier;
    private readonly string folder;
    private readonly string settingsFile, baseFile;
    private readonly HttpClientTransport transport = new();
    private readonly object gate = new();
    private SyncSettings settings;
    private SyncBase? @base;
    private bool running, runAgain;
    private volatile bool applying;
    private int failures;
    private DateTimeOffset? blockedUntil;
    private FirstSyncChoice? firstChoice;
    private CancellationTokenSource? debounce;
    private CancellationTokenSource? background;
    private DateTimeOffset? firstUnsentEdit;
    private DateTimeOffset? lastRoundStarted;
    private bool disposed;

    public bool Allowed { get; }
    public SyncStatus Status { get; private set; }
    public DateTimeOffset? LastSynced { get; private set; }
    /// <summary>What the last round did, in a sentence.</summary>
    public string? Detail { get; private set; }
    public string? FailureMessage { get; private set; }
    public (int Local, SyncSummary Remote)? FirstSync { get; private set; }
    public IReadOnlyList<SyncConflict> Conflicts { get; private set; } = Array.Empty<SyncConflict>();
    /// <summary>The safety copy taken just before the last change from the server was applied, so it can be undone.</summary>
    public string? UndoCopy { get; private set; }
    /// <summary>Raised on the UI thread.</summary>
    public event Action? Changed;

    public SyncService(IPerchHost host, ConfigApplier applier, string syncFolder, bool? allowed = null)
    {
        this.host = host; this.applier = applier; folder = syncFolder;
        settingsFile = Path.Combine(folder, "settings.json");
        baseFile = Path.Combine(folder, "base.json");
        Allowed = allowed ?? SyncGuard.IsAllowed();
        if (!Allowed)
        {
            settings = new SyncSettings();
            Status = SyncStatus.Off;
            Log.Info("sync: off for this run (a test, demo or scratch run never syncs)");
            return;
        }
        settings = JsonFile.Load<SyncSettings>(settingsFile);
        if (string.IsNullOrEmpty(settings.HostID)) { settings.HostID = Guid.NewGuid().ToString().ToUpperInvariant(); }
        try { if (File.Exists(baseFile)) @base = SyncBase.TryParse(File.ReadAllBytes(baseFile)); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        MigrateNativeItems();
        LastSynced = @base?.SyncedAt;
        Status = settings.Enabled ? (LastSynced.HasValue ? SyncStatus.UpToDate : SyncStatus.Idle) : SyncStatus.Off;
    }

    /// <summary>
    /// An item this PC used to carry through (the Mac's macros, once) and now reads itself must be forgotten from the record of what was last
    /// agreed, or the first round would send this PC's idea of it over the Mac's. The list of items this PC treated as its own is kept beside the record.
    /// </summary>
    private void MigrateNativeItems()
    {
        var listFile = Path.Combine(folder, "native-items.json");
        var now = ConfigItems.NativeGlobalKeys().OrderBy(k => k, StringComparer.Ordinal).ToList();
        List<string>? before = null;
        try { if (File.Exists(listFile)) before = JsonSerializer.Deserialize<List<string>>(File.ReadAllText(listFile)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { }
        var migrated = NativeItemMigration.Reconcile(@base, before, now, out var forgotten);
        if (forgotten.Count > 0)
        {
            @base = migrated;
            SaveBase();
            Log.Info("sync: now reads " + string.Join(", ", forgotten) + " itself; the next round treats it as a new item");
        }
        if (before == null || !before.OrderBy(k => k, StringComparer.Ordinal).SequenceEqual(now))
        {
            try { Directory.CreateDirectory(folder); File.WriteAllText(listFile, JsonSerializer.Serialize(now)); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Warn("sync: could not save the list of items this PC reads: " + e.Message); }
        }
    }

    public SyncSettings Settings => settings;
    public string HostName => Environment.MachineName;

    /// <summary>Whether a password is saved (secret name "sync-webdav", as on the Mac).</summary>
    public bool HasSavedPassword => host.Secrets.Has(SecretNames.SyncPassword);
    public bool IsConfigured => !string.IsNullOrEmpty(settings.Folder) && !string.IsNullOrEmpty(settings.Username) && (HasSavedPassword || !string.IsNullOrEmpty(TestPassword()));

    /// <summary>For testing without touching the secret store: PERCH_SYNC_PASSWORD.</summary>
    private static string? TestPassword() => Environment.GetEnvironmentVariable("PERCH_SYNC_PASSWORD");

    private string? Password()
    {
        if (TestPassword() is { Length: > 0 } env) return env;
        try { return host.Secrets.Get(SecretNames.SyncPassword); } catch (Exception) { return null; }
    }

    private void Notify() => host.RunOnUi(() => { try { Changed?.Invoke(); } catch (Exception e) { Log.Warn("A page failed to refresh: " + e.Message); } });

    // ---- settings

    /// <summary>The address, login and (if given) password the person typed. The password is only changed when one is given.</summary>
    public void SaveConnection(string address, string username, string headers, string? newPassword, bool conditionalWrites)
    {
        if (!Allowed) return;
        lock (gate)
        {
            settings.Folder = address.Trim(); settings.Username = username.Trim(); settings.Headers = headers; settings.ConditionalWrites = conditionalWrites;
        }
        if (!string.IsNullOrEmpty(newPassword)) host.Secrets.Set(SecretNames.SyncPassword, newPassword);
        SaveSettings();
        Notify();
    }

    private void SaveSettings() { if (!Allowed) return; lock (gate) JsonFile.Save(settingsFile, settings); }

    public void SetEnabled(bool on, bool runNow = true)
    {
        if (!Allowed) return;
        lock (gate) settings.Enabled = on;
        SaveSettings();
        if (on)
        {
            Status = LastSynced.HasValue ? SyncStatus.UpToDate : SyncStatus.Idle;
            StartBackground();
            if (runNow) _ = SyncNowAsync(true);
        }
        else
        {
            Status = SyncStatus.Off; StopBackground(); FirstSync = null; Conflicts = Array.Empty<SyncConflict>();
        }
        Notify();
    }

    /// <summary>Forget the server, the password and the record of what was last agreed. The synced copy on the server is left alone.</summary>
    public void Disconnect()
    {
        if (!Allowed) return;
        try { host.Secrets.Set(SecretNames.SyncPassword, null); } catch (Exception e) { Log.Warn("Could not forget the sync password: " + e.GetType().Name); }
        lock (gate) { settings.Enabled = false; settings.Folder = ""; settings.Username = ""; settings.Headers = ""; }
        SaveSettings();
        @base = null; LastSynced = null; Detail = null; FirstSync = null; Conflicts = Array.Empty<SyncConflict>(); firstChoice = null; failures = 0; blockedUntil = null; UndoCopy = null;
        try { if (File.Exists(baseFile)) File.Delete(baseFile); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        StopBackground();
        Status = SyncStatus.Off;
        Notify();
    }

    // ---- the server

    private WebDavClient MakeClient(string address, string user, string password, string headers)
    {
        if (!Uri.TryCreate(address.Trim(), UriKind.Absolute, out var uri)) throw new WebDavException(WebDavErrorKind.BadAddress);
        return new WebDavClient(new WebDavConfig(uri, user, password, WebDavConfig.ParseHeaders(headers)), transport);
    }

    /// <summary>Try the address and login the person typed, before saving anything. Leaves nothing behind on the server.</summary>
    public async Task<WebDavClient.TestReport> TestAsync(string address, string user, string typedPassword, string headers)
    {
        try
        {
            var password = string.IsNullOrEmpty(typedPassword) ? (Password() ?? "") : typedPassword;
            return await MakeClient(address, user, password, headers).TestAsync(createFolder: true).ConfigureAwait(false);
        }
        catch (WebDavException e)
        {
            return new WebDavClient.TestReport { Ok = false, Summary = e.Message, Diagnostics = e.Message };
        }
        catch (Exception e)
        {
            Log.Warn("Connection test failed: " + e.GetType().Name);
            return new WebDavClient.TestReport { Ok = false, Summary = "The test could not run: " + e.Message, Diagnostics = e.Message };
        }
    }

    // ---- when to sync

    public void Start()
    {
        if (Allowed && settings.Enabled) { StartBackground(); Schedule(SyncPolicy.AtStart); }
    }

    /// <summary>Called after any settings edit: sent a little after the last one, not on every slider tick (but within a minute of the first).</summary>
    public void ConfigChanged()
    {
        if (!Allowed || !settings.Enabled || applying || disposed) return;
        var now = DateTimeOffset.UtcNow;
        TimeSpan delay;
        lock (gate) { firstUnsentEdit ??= now; delay = SyncPolicy.EditDelayFor(now, firstUnsentEdit); }
        Schedule(delay);
    }

    /// <summary>Perch's window came to the front: see whether the Mac (or another PC) has changed something, unless a round has only just run.</summary>
    public void Activated()
    {
        if (!Allowed || !settings.Enabled || disposed) return;
        bool due;
        lock (gate) due = !running && SyncPolicy.ShouldCheckOnActivate(DateTimeOffset.UtcNow, lastRoundStarted);
        if (due) Schedule(SyncPolicy.AfterActivate);
    }

    private void Schedule(TimeSpan after)
    {
        CancellationTokenSource cts;
        lock (gate)
        {
            debounce?.Cancel(); debounce?.Dispose();
            debounce = cts = new CancellationTokenSource();
        }
        _ = Task.Run(async () =>
        {
            try { await Task.Delay(after, cts.Token).ConfigureAwait(false); }
            catch (OperationCanceledException) { return; }
            await SyncNowAsync(false).ConfigureAwait(false);
        });
    }

    private void StartBackground()
    {
        lock (gate)
        {
            if (background != null) return;
            background = new CancellationTokenSource();
        }
        var token = background.Token;
        // A conditional request every few minutes: an unchanged copy costs next to nothing.
        _ = Task.Run(async () =>
        {
            while (!token.IsCancellationRequested)
            {
                try { await Task.Delay(SyncPolicy.PollInterval, token).ConfigureAwait(false); } catch (OperationCanceledException) { return; }
                await SyncNowAsync(false).ConfigureAwait(false);
            }
        });
    }

    private void StopBackground()
    {
        lock (gate)
        {
            background?.Cancel(); background?.Dispose(); background = null;
            debounce?.Cancel(); debounce?.Dispose(); debounce = null;
        }
    }

    /// <summary>The PC woke or unlocked (<see cref="IPerchHost.SystemResumed"/>): forget any back-off, since the network has probably changed, and sync soon.</summary>
    public void Resumed()
    {
        if (!Allowed || !settings.Enabled || disposed) return;
        failures = 0; blockedUntil = null;
        Schedule(SyncPolicy.AfterWake);          // replaces any timer already waiting
    }

    // ---- one round

    /// <summary>One round. Automatic rounds hold back after a failure (1 minute, doubling to 30); a person's click never does.</summary>
    public async Task SyncNowAsync(bool manual, FirstSyncChoice? choice = null, IReadOnlyDictionary<string, SyncChoice>? resolutions = null)
    {
        if (!Allowed || !settings.Enabled || disposed) return;
        if (!manual && SyncPolicy.RetryWhenUnblocked(DateTimeOffset.UtcNow, blockedUntil) is { } wait0)
        {
            Schedule(wait0);                      // held back after a failure: try again as soon as that ends, not at the next poll
            return;
        }
        lock (gate)
        {
            if (running) { runAgain = true; return; }
            running = true;
            firstUnsentEdit = null; lastRoundStarted = DateTimeOffset.UtcNow;
        }
        Status = SyncStatus.Syncing; Notify();
        TimeSpan? retryAfter = null;
        try
        {
            var password = Password();
            if (string.IsNullOrEmpty(password)) throw new WebDavException(WebDavErrorKind.Unauthorized);
            var engine = new SyncEngine(MakeClient(settings.Folder, settings.Username, password, settings.Headers), settings.HostID, HostName, settings.ConditionalWrites);
            var local = applier.LocalItems();
            if (choice.HasValue) firstChoice = choice;
            using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(2));
            var result = await engine.SyncAsync(local, @base, choice ?? firstChoice, resolutions, timeout.Token).ConfigureAwait(false);
            await FinishAsync(result, local).ConfigureAwait(false);
            failures = 0; blockedUntil = null;
        }
        catch (Exception e) when (e is not OutOfMemoryException)
        {
            failures++;
            var wait = SyncPolicy.Backoff(failures);
            blockedUntil = DateTimeOffset.UtcNow + wait;
            var message = e is WebDavException or BackupException ? e.Message : e is OperationCanceledException ? "The server took too long to answer." : "Sync stopped: " + e.Message;
            Log.Warn($"sync: failed ({(e as WebDavException)?.Kind.ToString() ?? e.GetType().Name}); next automatic try in {(int)wait.TotalSeconds} s");
            Status = SyncStatus.Failed; FailureMessage = message; Detail = null;
            retryAfter = wait + TimeSpan.FromSeconds(1);
        }
        bool again;
        lock (gate) { running = false; again = runAgain; runAgain = false; }
        Notify();
        if (again) Schedule(SyncPolicy.Rerun);
        else if (retryAfter is { } retry && !manual && settings.Enabled && !disposed) Schedule(retry);     // do not wait for the next poll: the change is still waiting to go
    }

    private async Task FinishAsync(SyncResult result, IReadOnlyDictionary<string, JsonElement> local)
    {
        switch (result.Kind)
        {
            case SyncResult.Kinds.NeedsChoice:
                FirstSync = (result.LocalCount, result.Remote!); Conflicts = Array.Empty<SyncConflict>(); Status = SyncStatus.NeedsChoice;
                return;
            case SyncResult.Kinds.Conflicts:
                Conflicts = result.Conflicts; FirstSync = null; Status = SyncStatus.Conflicts;
                return;
        }
        FirstSync = null; Conflicts = Array.Empty<SyncConflict>();
        ConfigApplier.Applied? applied = null;
        if (!PerchJson.SameItems(result.Items, local))
        {
            // Onto the UI thread, through the host, with a safety copy first.
            var done = new TaskCompletionSource<ConfigApplier.Applied?>();
            host.RunOnUi(() =>
            {
                applying = true;
                try { done.SetResult(applier.Apply(result.Items, "sync", fromSync: true)); }
                catch (Exception e) { done.SetException(e); }
                finally { applying = false; }
            });
            applied = await done.Task.ConfigureAwait(false);
            if (applied?.SafetyCopy != null && applied.SettingsChanged) UndoCopy = applied.SafetyCopy;
        }
        @base = result.Base;
        firstChoice = null;
        SaveBase();
        LastSynced = result.Base?.SyncedAt ?? DateTimeOffset.UtcNow;
        Status = SyncStatus.UpToDate; FailureMessage = null;
        Detail = Sentence(result, applied);
        if (result.Kind != SyncResult.Kinds.UpToDate) Log.Info("sync: " + Detail);
    }

    private static string Sentence(SyncResult result, ConfigApplier.Applied? applied)
    {
        static string N(int count, string noun) => $"{count} {noun}{(count == 1 ? "" : "s")}";
        switch (result.Kind)
        {
            case SyncResult.Kinds.UpToDate: return "Already up to date.";
            case SyncResult.Kinds.Created: return $"Started the synced copy from this PC ({N(result.Sent.Count, "item")}).";
        }
        var text = result.Kind switch
        {
            SyncResult.Kinds.Pushed => $"sent {N(result.Sent.Count, "change")}",
            SyncResult.Kinds.Pulled => $"received {N(result.FromRemote.Count, "change")}",
            SyncResult.Kinds.Merged => $"sent {N(result.Sent.Count, "change")} and received {N(result.FromRemote.Count, "change")}",
            _ => "",
        };
        if (applied is { Waiting.Count: > 0 })
            text += (text.Length == 0 ? "" : ", ") + $"{N(applied.Waiting.Count, "keyboard")} waiting for you to apply";
        if (applied is { NamesApplied: > 0 })
            text += (text.Length == 0 ? "" : ", ") + $"{N(applied.NamesApplied, "device name")} updated";
        if (text.Length == 0) return "Done.";
        return char.ToUpperInvariant(text[0]) + text[1..] + ".";
    }

    private void SaveBase()
    {
        if (!Allowed || @base == null) return;
        try
        {
            Directory.CreateDirectory(folder);
            var temp = baseFile + ".tmp";
            File.WriteAllBytes(temp, @base.ToBytes());
            File.Move(temp, baseFile, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Warn("sync: could not save the sync record: " + e.Message); }
    }

    // ---- decisions

    public void ChooseFirst(FirstSyncChoice choice) => _ = SyncNowAsync(true, choice);

    public void Resolve(IReadOnlyDictionary<string, SyncChoice> choices) => _ = SyncNowAsync(true, null, choices);

    /// <summary>Put the settings back the way they were before the last change from the server. Call on the UI thread.</summary>
    public bool Undo()
    {
        if (UndoCopy == null) return false;
        applying = true;
        try
        {
            if (!applier.Undo(UndoCopy)) return false;
            UndoCopy = null;
            Detail = "Put back the way it was before the last change from the server. The next sync will send that to the synced copy.";
            return true;
        }
        finally { applying = false; }
    }

    public void Dispose()
    {
        disposed = true;
        StopBackground();
        transport.Dispose();
    }
}
