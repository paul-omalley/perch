using System.Globalization;
using System.Text.Json;
using Perch.Core.Config;

namespace Perch.Sync.Core;

/// <summary>
/// Items this PC does not model (the Mac's <c>registry/*</c> and <c>keyboard/*</c>, and anything newer), kept exactly as they arrived so they
/// can be sent back unchanged. Without this, syncing from Windows would look like deleting them. Never read by anything else.
/// </summary>
public sealed class ForeignItemsStore
{
    private readonly string path;
    public ForeignItemsStore(string path) { this.path = path; }

    public Dictionary<string, JsonElement> Load()
    {
        var items = new Dictionary<string, JsonElement>(StringComparer.Ordinal);
        try
        {
            if (!File.Exists(path)) return items;
            var root = PerchJson.Parse(File.ReadAllBytes(path));
            if (root.ValueKind == JsonValueKind.Object)
                foreach (var p in root.EnumerateObject()) if (ConfigItems.IsForeign(p.Name)) items[p.Name] = p.Value.Clone();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { }
        return items;
    }

    /// <summary>Keep exactly the foreign items among <paramref name="items"/>: what a sync says the shared copy holds.</summary>
    public void Replace(IReadOnlyDictionary<string, JsonElement> items) => Write(items.Where(i => ConfigItems.IsForeign(i.Key)));

    /// <summary>Add or update the foreign items among <paramref name="items"/> and leave the others: what a restore does (a backup never deletes them).</summary>
    public void Merge(IReadOnlyDictionary<string, JsonElement> items)
    {
        var all = Load();
        foreach (var (k, v) in items) if (ConfigItems.IsForeign(k)) all[k] = v.Clone();
        Write(all);
    }

    private void Write(IEnumerable<KeyValuePair<string, JsonElement>> items)
    {
        var map = PerchJson.CopyItems(items);
        if (map.Count == 0) { try { File.Delete(path); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } return; }
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
        var temp = path + ".tmp";
        File.WriteAllBytes(temp, PerchJson.WriteBytes(PerchJson.ToElement(PerchJson.ItemsObject(map))));
        File.Move(temp, path, true);
    }
}

/// <summary>
/// A whole copy of the config, kept before anything from a backup, a sync or a restore is applied, so it can always be put back. History
/// only covers each device's own settings; this covers the shared ones too. The newest ten stay.
/// </summary>
public sealed class SafetyCopies
{
    public const int Keep = 10;
    private readonly string folder;
    public SafetyCopies(string folder) { this.folder = folder; }

    /// <summary>The path of the copy, or null if it could not be saved (a problem to report, never a reason to stop the restore silently).</summary>
    public string? Save(AppConfig config, string label, DateTimeOffset? at = null)
    {
        try
        {
            Directory.CreateDirectory(folder);
            var safeLabel = new string(label.Where(char.IsLetterOrDigit).ToArray());
            var stamp = (at ?? DateTimeOffset.Now).ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture);
            var path = Path.Combine(folder, $"config-before-{safeLabel}-{stamp}.json");
            for (var n = 2; File.Exists(path); n++) path = Path.Combine(folder, $"config-before-{safeLabel}-{stamp}-{n}.json");
            File.WriteAllText(path, ConfigStore.Encode(config));
            foreach (var old in Directory.EnumerateFiles(folder, "config-before-*.json").OrderByDescending(f => Path.GetFileName(f), StringComparer.Ordinal).Skip(Keep))
            {
                try { File.Delete(old); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            }
            return path;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    public static AppConfig? Load(string path)
    {
        try { return ConfigStore.Decode(File.ReadAllText(path)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or InvalidDataException) { return null; }
    }
}
