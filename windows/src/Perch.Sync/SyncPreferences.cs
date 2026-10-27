namespace Perch.Sync;

/// <summary>
/// The per-computer sync and backup settings, for the automation API's settings area (docs/cli-api-v2.md section 8). Keys are the part after "computer.": sync.enabled, sync.folder,
/// sync.username, sync.conditionalWrites, backup.folder, backup.automatic, backup.keep, backup.includeMacros. Writes go through the services' own methods, as the page does.
/// Secrets (the sync password, the sync headers, the backup passphrase) are only ever asked whether they are set: they are never read out of this class.
/// </summary>
public static class SyncPreferences
{
    public static bool Available => SyncFeature.Current?.Services != null;

    /// <summary>The value of a setting, as a JSON-ready object (bool, int, string or null), or "unknown" for a key this class does not hold.</summary>
    public static bool TryGet(string key, out object? value)
    {
        value = null;
        if (SyncFeature.Current?.Services is not { } s) return false;
        switch (key)
        {
            case "sync.enabled": value = s.Sync.Settings.Enabled; return true;
            case "sync.folder": value = s.Sync.Settings.Folder; return true;
            case "sync.username": value = s.Sync.Settings.Username; return true;
            case "sync.conditionalWrites": value = s.Sync.Settings.ConditionalWrites; return true;
            case "backup.folder": value = s.Backup.Settings.FolderPath; return true;
            case "backup.automatic": value = s.Backup.Settings.Automatic; return true;
            case "backup.keep": value = s.Backup.Settings.Keep; return true;
            case "backup.includeMacros": value = s.Backup.Settings.IncludeMacros; return true;
            default: return false;
        }
    }

    /// <summary>Changes a setting the way the Backup and Sync page does. Returns false for a key this class does not hold or while the feature has not started.</summary>
    public static bool TrySet(string key, object? value)
    {
        if (SyncFeature.Current?.Services is not { } s) return false;
        var sync = s.Sync; var backup = s.Backup;
        switch (key)
        {
            case "sync.enabled": sync.SetEnabled((bool)value!, runNow: false); return true;
            case "sync.folder": sync.SaveConnection((string?)value ?? "", sync.Settings.Username, sync.Settings.Headers, null, sync.Settings.ConditionalWrites); return true;
            case "sync.username": sync.SaveConnection(sync.Settings.Folder, (string?)value ?? "", sync.Settings.Headers, null, sync.Settings.ConditionalWrites); return true;
            case "sync.conditionalWrites": sync.SaveConnection(sync.Settings.Folder, sync.Settings.Username, sync.Settings.Headers, null, (bool)value!); return true;
            case "backup.folder": backup.SetFolder((string?)value); return true;
            case "backup.automatic": backup.SetAutomatic((bool)value!); return true;
            case "backup.keep": backup.SetKeep((int)value!); return true;
            case "backup.includeMacros": backup.SetIncludeMacros((bool)value!); return true;
            default: return false;
        }
    }

    /// <summary>Whether a secret has a value: "sync.password", "sync.headers", "backup.passphrase". Null when it cannot be told.</summary>
    public static bool? IsSecretSet(string key)
    {
        if (SyncFeature.Current?.Services is not { } s) return null;
        return key switch
        {
            "sync.password" => s.Sync.HasSavedPassword,
            "sync.headers" => !string.IsNullOrEmpty(s.Sync.Settings.Headers),
            "backup.passphrase" => s.Backup.HasSavedPassphrase,
            _ => null,
        };
    }
}
