using System.Text.Json;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Sync.Core;

namespace Perch.Sync;

internal sealed record BackupFile(string Path, DateTimeOffset Date, long Size)
{
    public string Name => System.IO.Path.GetFileName(Path);
    public bool IsAutomatic => BackupFiles.IsAutomatic(Name);
}

/// <summary>A backup file read from disk, with what restoring it would change.</summary>
internal sealed record BackupInspection(string File, PerchBundle Bundle, RestorePreview Preview);

/// <summary>
/// Backup files: plain <c>.perch</c> JSON (the same files the Mac makes), kept in a folder the person chooses (by default a Perch folder
/// inside their Google Drive "Apps" folder, next to the other apps' backups). Nothing is written until the person asks for a backup
/// or switches on the daily one.
/// </summary>
internal sealed class BackupService : IDisposable
{
    private readonly IPerchHost host;
    private readonly ConfigApplier applier;
    private readonly string settingsFile;
    private BackupSettings settings;
    private Timer? timer;
    private readonly object gate = new();

    public IReadOnlyList<BackupFile> Files { get; private set; } = Array.Empty<BackupFile>();
    public string? LastError { get; private set; }
    /// <summary>Raised on the UI thread.</summary>
    public event Action? Changed;
    /// <summary>A backup file was written, by anything: the file's name, its size in bytes and whether it was the automatic one. Raised on the thread that wrote it (the UI thread).</summary>
    internal static event Action<string, long, bool>? Written;

    public BackupService(IPerchHost host, ConfigApplier applier, string syncFolder)
    {
        this.host = host; this.applier = applier;
        settingsFile = Path.Combine(syncFolder, "backup-settings.json");
        settings = JsonFile.Load<BackupSettings>(settingsFile);
    }

    public BackupSettings Settings => settings;

    // ---- the passphrase

    /// <summary>Whether a passphrase is saved (secret name "backup-passphrase", as on the Mac).</summary>
    public bool HasSavedPassphrase => host.Secrets.Has(SecretNames.BackupPassphrase);

    public bool SavePassphrase(string passphrase)
    {
        var trimmed = passphrase.Trim();
        if (trimmed.Length == 0) return false;
        try { host.Secrets.Set(SecretNames.BackupPassphrase, trimmed); return true; }
        catch (Exception e) { Log.Warn("Could not save the backup passphrase: " + e.GetType().Name); return false; }
    }

    public void ForgetPassphrase()
    {
        try { host.Secrets.Set(SecretNames.BackupPassphrase, null); } catch (Exception e) { Log.Warn("Could not forget the backup passphrase: " + e.GetType().Name); }
    }

    private string? SavedPassphrase() { try { return host.Secrets.Get(SecretNames.BackupPassphrase); } catch (Exception) { return null; } }

    // ---- where they go

    public static string SuggestedFolder()
    {
        try
        {
            var drives = DriveInfo.GetDrives().Where(d => d.DriveType is DriveType.Fixed or DriveType.Network or DriveType.Removable).Select(d => d.Name[0]).ToList();
            return BackupFolders.Suggested(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                                           Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), drives, Directory.Exists);
        }
        catch (Exception e)
        {
            Log.Warn("Could not look for Google Drive: " + e.Message);
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "Perch Backups");
        }
    }

    public string Folder => settings.FolderPath ?? SuggestedFolder();
    public bool FolderIsDefault => settings.FolderPath == null;
    public bool FolderExists => Directory.Exists(Folder);

    public void SetFolder(string? folder) { Update(s => s.FolderPath = folder); Refresh(); }
    public void SetAutomatic(bool on) { Update(s => s.Automatic = on); if (on) RunAutomaticIfDue(); }
    public void SetKeep(int n) => Update(s => s.Keep = Math.Clamp(n, 1, 365));
    public void SetIncludeMacros(bool on) => Update(s => s.IncludeMacros = on);

    private void Update(Action<BackupSettings> change)
    {
        lock (gate) { change(settings); JsonFile.Save(settingsFile, settings); }
        Changed?.Invoke();
    }

    public void Start()
    {
        Refresh();
        timer = new Timer(_ => host.RunOnUi(() => { try { RunAutomaticIfDue(); } catch (Exception e) { Log.Warn("Automatic backup failed: " + e.Message); } }),
                          null, TimeSpan.FromSeconds(30), TimeSpan.FromHours(1));
    }

    // ---- listing

    public void Refresh()
    {
        var list = new List<BackupFile>();
        try
        {
            if (Directory.Exists(Folder))
                foreach (var f in new DirectoryInfo(Folder).EnumerateFiles("*." + BackupFiles.FileExtension))
                    if (!f.Attributes.HasFlag(FileAttributes.Hidden)) list.Add(new BackupFile(f.FullName, new DateTimeOffset(f.LastWriteTimeUtc, TimeSpan.Zero), f.Length));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Warn("Could not list the backup folder: " + e.Message); }
        Files = list.OrderByDescending(f => f.Date).ToList();
        Changed?.Invoke();
    }

    public DateTimeOffset? LastBackup => Files.Count > 0 ? Files[0].Date : null;

    // ---- making

    /// <summary>
    /// What supplies each keyboard's macros for a backup: the ones that arrived with a waiting keyboard, else the memory last read from a connected keyboard (in memory only). They
    /// go in only when "include keyboard macros" is on and a passphrase seals them (set by <see cref="SyncFeature"/>).
    /// </summary>
    public static Func<IReadOnlyDictionary<string, MacroBlob>>? MacroProvider { get; set; }

    /// <summary>Write a backup now. Returns the file. Call on the UI thread.</summary>
    public string BackUp(string? typedPassphrase = null, bool automatic = false)
    {
        IReadOnlyDictionary<string, MacroBlob> macros = settings.IncludeMacros ? MacroProvider?.Invoke() ?? new Dictionary<string, MacroBlob>() : new Dictionary<string, MacroBlob>();
        string? phrase = null; string? note = null;
        if (settings.IncludeMacros)
        {
            phrase = new[] { typedPassphrase, SavedPassphrase() }.FirstOrDefault(p => !string.IsNullOrEmpty(p));
            if (phrase == null && macros.Count > 0) { note = "Macros were left out of that backup because no passphrase is saved. Save one in Backup and Sync."; macros = new Dictionary<string, MacroBlob>(); }
        }
        var machine = Environment.MachineName;
        var bundle = PerchBundle.Make(applier.LocalItems(), macros, phrase, AppInfo.Version, machine, DateTimeOffset.UtcNow);
        var data = bundle.ToBytes();
        if (data.Length > PerchBundle.MaximumBytes) throw new BackupException(BackupErrorKind.TooLarge);
        Directory.CreateDirectory(Folder);
        var name = BackupFiles.Unique(BackupFiles.Name(automatic, DateTimeOffset.Now, machine), n => File.Exists(Path.Combine(Folder, n)));
        var path = Path.Combine(Folder, name);
        var temp = path + ".tmp";
        File.WriteAllBytes(temp, data);
        File.Move(temp, path, true);
        LastError = note;
        Log.Info($"backup: wrote {name} ({data.Length} bytes, {bundle.Items.Count} items, macros {(bundle.HasMacros ? "sealed" : "left out")})");
        Refresh();
        try { Written?.Invoke(name, data.Length, automatic); } catch (Exception e) { Log.Warn("A listener for a new backup failed: " + e.Message); }
        return path;
    }

    /// <summary>One automatic backup a day, when switched on.</summary>
    public void RunAutomaticIfDue()
    {
        if (!settings.Automatic) return;
        Refresh();
        var listing = Files.Select(f => new BackupFiles.Listing(f.Name, f.Date)).ToList();
        if (BackupFiles.HasAutomatic(DateTimeOffset.Now, listing)) return;
        try
        {
            BackUp(null, automatic: true);
            var after = Files.Select(f => new BackupFiles.Listing(f.Name, f.Date)).ToList();
            foreach (var name in BackupFiles.ToDelete(after, settings.Keep))
            {
                try { File.Delete(Path.Combine(Folder, name)); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            }
            Refresh();
        }
        catch (Exception e)
        {
            LastError = e is BackupException ? e.Message : "The daily backup could not be written: " + e.Message;
            Log.Warn("backup: automatic backup failed: " + e.GetType().Name);
            Changed?.Invoke();
        }
    }

    // ---- restoring

    public BackupInspection Inspect(string path)
    {
        var info = new FileInfo(path);
        if (!info.Exists) throw new BackupException(BackupErrorKind.NotABackup);
        if (info.Length > PerchBundle.MaximumBytes) throw new BackupException(BackupErrorKind.TooLarge);
        var bundle = PerchBundle.Read(File.ReadAllBytes(path));
        return new BackupInspection(path, bundle, BackupRestore.Preview(bundle.Items, applier.LocalItems()));
    }

    public enum MacroAccess { None, OpenedWithSavedPassphrase, NeedsPassphrase }

    public MacroAccess MacroAccessFor(PerchBundle bundle)
    {
        if (!bundle.HasMacros) return MacroAccess.None;
        var saved = SavedPassphrase();
        if (!string.IsNullOrEmpty(saved)) { try { bundle.Macros(saved); return MacroAccess.OpenedWithSavedPassphrase; } catch (BackupException) { } }
        return MacroAccess.NeedsPassphrase;
    }

    /// <summary>
    /// Put a backup onto this PC. Each device's settings are saved to History first and a whole copy of the config is kept, so it can be
    /// undone. Items this PC does not model (a Mac's keyboards) are kept aside, not written anywhere. Call on the UI thread.
    /// </summary>
    public (ConfigApplier.Applied Applied, int MacroSets) Restore(BackupInspection inspection, string? typedPassphrase)
    {
        // Sealed macros are opened with the passphrase typed for this restore, then the one saved on this PC. They are only set aside with the keyboard they belong to (in the
        // secret store, encrypted for this Windows account), never put on a keyboard here and never written in the clear.
        var macros = new Dictionary<string, MacroBlob>();
        if (inspection.Bundle.HasMacros)
        {
            foreach (var phrase in new[] { typedPassphrase, SavedPassphrase() })
            {
                if (string.IsNullOrEmpty(phrase)) continue;
                try { foreach (var (kind, blob) in inspection.Bundle.Macros(phrase)) macros[kind] = blob; break; }
                catch (BackupException) { /* try the next one */ }
            }
            if (macros.Count == 0 && !string.IsNullOrEmpty(typedPassphrase)) throw new BackupException(BackupErrorKind.WrongPassphrase);      // they typed one, and it was wrong
        }
        var applied = applier.Apply(inspection.Bundle.Items, "restore", fromSync: false, macros);
        Log.Info($"backup: restored {Path.GetFileName(inspection.File)} (settings changed {applied.SettingsChanged}, {applied.ForeignItems} items kept aside, {applied.Waiting.Count} keyboards waiting, macros {(macros.Count == 0 ? "not included" : "included")})");
        return (applied, macros.Count);
    }

    public void Dispose() => timer?.Dispose();
}
