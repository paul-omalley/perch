using System.Text.Json;

namespace Perch.Sync.Core;

/// <summary>
/// Keeps sync from chasing its own tail. When items arrive from the shared copy and are written into the config, reading them back out
/// may not give the same JSON (a number written differently, a member the typed model drops and re-adds). Without care, this PC would
/// then look as if it had changed them and send them back, and the Mac would do the same in turn. The shadow remembers, for each such
/// item, the text that arrived and what the config made of it: as long as the config still says the latter, the former is what this
/// PC reports. The moment the person changes the item, the shadow lets go of it.
/// </summary>
public sealed class ItemShadow
{
    private readonly string? path;
    private readonly Dictionary<string, (JsonElement Normalised, JsonElement Source)> entries = new(StringComparer.Ordinal);

    public ItemShadow(string? path = null)
    {
        this.path = path;
        Load();
    }

    public int Count => entries.Count;

    /// <summary>Call after <paramref name="source"/> has been applied: <paramref name="afterApply"/> is what the config now yields for the same keys.</summary>
    public void Record(IReadOnlyDictionary<string, JsonElement> source, IReadOnlyDictionary<string, JsonElement> afterApply)
    {
        foreach (var (key, value) in source)
        {
            if (!ConfigItems.IsNative(key)) continue;
            if (afterApply.TryGetValue(key, out var normalised) && !PerchJson.DeepEquals(value, normalised)) entries[key] = (normalised.Clone(), value.Clone());
            else entries.Remove(key);
        }
        Save();
    }

    /// <summary>The items this PC reports: the config's, with the original text put back for anything the person has not touched since.</summary>
    public Dictionary<string, JsonElement> Resolve(IReadOnlyDictionary<string, JsonElement> fromConfig)
    {
        var result = PerchJson.CopyItems(fromConfig);
        var changed = false;
        foreach (var key in entries.Keys.ToList())
        {
            var (normalised, source) = entries[key];
            if (fromConfig.TryGetValue(key, out var now) && PerchJson.DeepEquals(now, normalised)) result[key] = source.Clone();
            else { entries.Remove(key); changed = true; }
        }
        if (changed) Save();
        return result;
    }

    public void Clear() { entries.Clear(); Save(); }

    private void Load()
    {
        if (path == null || !File.Exists(path)) return;
        try
        {
            var root = PerchJson.Parse(File.ReadAllBytes(path));
            if (root.ValueKind != JsonValueKind.Object) return;
            foreach (var p in root.EnumerateObject())
                if (p.Value.Prop("normalised") is { } n && p.Value.Prop("source") is { } s) entries[p.Name] = (n.Clone(), s.Clone());
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { entries.Clear(); }
    }

    private void Save()
    {
        if (path == null) return;
        try
        {
            if (entries.Count == 0) { if (File.Exists(path)) File.Delete(path); return; }
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path))!);
            var o = new System.Text.Json.Nodes.JsonObject();
            foreach (var (k, v) in entries) o[k] = PerchJson.Obj(("normalised", PerchJson.Node(v.Normalised)), ("source", PerchJson.Node(v.Source)));
            var temp = path + ".tmp";
            File.WriteAllBytes(temp, PerchJson.WriteBytes(PerchJson.ToElement(o)));
            File.Move(temp, path, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { /* only an optimisation: losing it costs one redundant round */ }
    }
}
