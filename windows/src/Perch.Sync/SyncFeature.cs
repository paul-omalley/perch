using Perch.Platform;
using Perch.Platform.Features;

namespace Perch.Sync;

/// <summary>The services the pages use. All of them live as long as the feature does.</summary>
internal sealed class SyncServices
{
    public required IPerchHost Host { get; init; }
    public required HistoryService History { get; init; }
    public required ConfigApplier Applier { get; init; }
    public required BackupService Backup { get; init; }
    public required SyncService Sync { get; init; }
    public required HealthService Health { get; init; }
    public required KeyUseService KeyUse { get; init; }
}

/// <summary>
/// Backup and Sync, History and Health. It owns no devices: a Backup &amp; Sync page for the whole app, and a History page and a Health
/// page for every device any other feature shows. Everything starts off: nothing is written to a backup folder or sent to a server until
/// the person asks, and sync needs a server address, a login and a typed password.
/// </summary>
public sealed class SyncFeature : IPerchFeature
{
    private IPerchHost? host;
    private SyncServices? services;
    private bool activatedHooked;

    public string Id => "sync";

#pragma warning disable CS0067 // this feature never has devices of its own
    public event Action? DevicesChanged;
#pragma warning restore CS0067

    /// <summary>
    /// What supplies keyboard macros for a backup, sealed with a passphrase (and only when "include keyboard macros" is on). This feature sets it when it starts: the macros of a
    /// keyboard waiting for a decision, else the macro memory last read from a connected keyboard (in memory only; it is never written to disk in the clear).
    /// </summary>
    public static Func<IReadOnlyDictionary<string, Perch.Sync.Core.MacroBlob>>? MacroProvider
    {
        get => BackupService.MacroProvider;
        set => BackupService.MacroProvider = value;
    }

    internal SyncServices? Services => services;

    /// <summary>The running feature, for the automation API's settings area (SyncPreferences). Null until it has started.</summary>
    internal static SyncFeature? Current { get; private set; }

    public void Start(IPerchHost host)
    {
        this.host = host;
        try
        {
            var root = host.DataDir;
            var syncFolder = Path.Combine(root, "sync");
            var safety = Path.Combine(root, "safety");
            var history = new HistoryService(host, Path.Combine(root, "history"), safety);
            var applier = new ConfigApplier(host, syncFolder, safety, history);
            var backup = new BackupService(host, applier, syncFolder);
            var sync = new SyncService(host, applier, syncFolder);
            var healthFolder = Path.Combine(root, "health");
            var health = new HealthService(host, healthFolder);
            var keyUse = new KeyUseService(host, healthFolder);
            Current = this;
            services = new SyncServices { Host = host, History = history, Applier = applier, Backup = backup, Sync = sync, Health = health, KeyUse = keyUse };
            host.ConfigChanged += OnConfigChanged;
            host.SystemResumed += OnResumed;
            if (System.Windows.Application.Current is { } app) { app.Activated += OnActivated; activatedHooked = true; }
            MacroProvider = () => KeyboardMacrosForBackup(applier);
            history.Start();
            keyUse.Start();
            backup.Start();
            sync.Start();
        }
        catch (Exception e)
        {
            // Pages show a notice instead; the rest of Perch carries on.
            Log.Error("Backup and Sync could not start", e);
        }
    }

    /// <summary>Each keyboard's macros as a backup seals them: a waiting keyboard's own, else the memory last read from the connected keyboard.</summary>
    private static IReadOnlyDictionary<string, Perch.Sync.Core.MacroBlob> KeyboardMacrosForBackup(ConfigApplier applier)
    {
        var macros = new Dictionary<string, Perch.Sync.Core.MacroBlob>(StringComparer.Ordinal);
        foreach (var kind in applier.Pending.Items.Keys)
            if (applier.Pending.Macros(kind) is { } waiting) macros[kind] = waiting;
        if (Perch.Keyboards.Core.KeyboardSync.Source is { } source)
            foreach (var kind in source.Connected())
                if (!macros.ContainsKey(kind) && source.CurrentMacros(kind) is { } live) macros[kind] = new Perch.Sync.Core.MacroBlob(live.Count, live.Data);
        return macros;
    }

    private void OnConfigChanged()
    {
        try
        {
            services?.History.OnConfigChanged();
            services?.Sync.ConfigChanged();
        }
        catch (Exception e) { Log.Warn("Backup and Sync could not note a config change: " + e.Message); }
    }

    /// <summary>Perch's window came to the front: look at the synced copy (not if a round has only just run).</summary>
    private void OnActivated(object? sender, EventArgs e)
    {
        try { services?.Sync.Activated(); }
        catch (Exception ex) { Log.Warn("Backup and Sync could not handle the window coming forward: " + ex.Message); }
    }

    private void OnResumed()
    {
        try
        {
            services?.Sync.Resumed();
            services?.Health.Resumed();
            services?.KeyUse.Resumed();
            services?.Backup.RunAutomaticIfDue();
        }
        catch (Exception e) { Log.Warn("Backup and Sync could not handle waking: " + e.Message); }
    }

    public void Stop()
    {
        try
        {
            if (host != null) { host.ConfigChanged -= OnConfigChanged; host.SystemResumed -= OnResumed; }
            MacroProvider = null;
            if (activatedHooked && System.Windows.Application.Current is { } app) app.Activated -= OnActivated;
            activatedHooked = false;
            services?.Health.Stop();
            services?.KeyUse.Stop();
            services?.Sync.Dispose();
            services?.Backup.Dispose();
            services?.History.Dispose();
        }
        catch (Exception e) { Log.Warn("Backup and Sync did not stop cleanly: " + e.Message); }
        services = null;
    }

    public IReadOnlyList<DeviceInfo> Devices() => Array.Empty<DeviceInfo>();

    public IEnumerable<PerchPage> PagesFor(DeviceInfo device) =>
        device.Kind == "trackpad" ? new PerchPage[] { new HistoryPage(this) }        // a touchpad has no battery, report rate or key use to check
                                  : new PerchPage[] { new HistoryPage(this), new HealthPage(this) };

    public IEnumerable<PerchPage> GlobalPages() => new PerchPage[] { new BackupSyncPage(this) };
}
