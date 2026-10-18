using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Perch.Platform;

/// <summary>Where Perch keeps passwords and passphrases. On Windows they are encrypted for the current user (DPAPI).</summary>
public interface ISecretStore
{
    string? Get(string name);
    void Set(string name, string? value);
    bool Has(string name);
}

/// <summary>
/// A small file of secrets, each encrypted with the Windows Data Protection API for this user. Another user, or another
/// PC, cannot read it. (The Mac keeps these in the Keychain: items "sync-webdav" and "backup-passphrase" under service "Perch".)
/// </summary>
public sealed class DpapiSecretStore : ISecretStore
{
    private readonly string path;
    private readonly object gate = new();
    private Dictionary<string, string>? cache;

    public DpapiSecretStore(string path) { this.path = path; }

    private Dictionary<string, string> Load()
    {
        if (cache != null) return cache;
        cache = new Dictionary<string, string>();
        try
        {
            if (File.Exists(path))
            {
                var raw = File.ReadAllText(path);
                var d = JsonSerializer.Deserialize<Dictionary<string, string>>(raw);
                if (d != null) cache = d;
            }
        }
        catch (Exception e) { Log.Warn("Could not read the secrets file: " + e.Message); }
        return cache;
    }

    public string? Get(string name)
    {
        lock (gate)
        {
            if (!Load().TryGetValue(name, out var enc)) return null;
            try { return Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(enc), null, DataProtectionScope.CurrentUser)); }
            catch (Exception e) { Log.Warn("Could not decrypt a secret: " + e.Message); return null; }
        }
    }

    public bool Has(string name) { lock (gate) return Load().ContainsKey(name); }

    public void Set(string name, string? value)
    {
        lock (gate)
        {
            var d = Load();
            if (value == null) d.Remove(name);
            else d[name] = Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(value), null, DataProtectionScope.CurrentUser));
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, JsonSerializer.Serialize(d));
        }
    }
}
