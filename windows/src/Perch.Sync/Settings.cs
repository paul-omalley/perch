namespace Perch.Sync;

/// <summary>Where the synced copy lives and who is asking. The password is not here: it is in the secret store (<c>sync-webdav</c>).</summary>
internal sealed class SyncSettings
{
    public bool Enabled { get; set; }
    /// <summary>The folder on the WebDAV server, for example https://sync.example.com/perch-sync.</summary>
    public string Folder { get; set; } = "";
    public string Username { get; set; } = "";
    /// <summary>Extra request headers, one "Name: value" per line, for a proxy in front of the server.</summary>
    public string Headers { get; set; } = "";
    /// <summary>Whether the server refuses a write over a copy that changed (found by "Test connection").</summary>
    public bool ConditionalWrites { get; set; } = true;
    /// <summary>Names this PC in the synced copy. Made once.</summary>
    public string HostID { get; set; } = "";
}

internal sealed class BackupSettings
{
    public string? FolderPath { get; set; }
    public bool Automatic { get; set; }
    public int Keep { get; set; } = 14;
    /// <summary>Whether keyboard macros go into a backup, sealed with a passphrase (the Mac's "include keyboard macros"). Off until chosen: macros can hold passwords.</summary>
    public bool IncludeMacros { get; set; }
}

/// <summary>The names the Mac uses for its Keychain items, so the two stay recognisable.</summary>
internal static class SecretNames
{
    public const string SyncPassword = "sync-webdav";
    public const string BackupPassphrase = "backup-passphrase";
}
