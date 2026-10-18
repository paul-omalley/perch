using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Sync.Core;

/// <summary>
/// What sits on the server: every synced item with when and by which machine it last changed, as one JSON file (<c>state.json</c>,
/// the same file the Mac reads and writes). One file means one compare-and-swap (an If-Match write) covers everything.
/// </summary>
public sealed class SyncDocument
{
    public const string FormatName = "perch-sync";
    public const int CurrentSchema = 1;

    public sealed class Entry
    {
        public JsonElement Value { get; set; }
        public DateTimeOffset ModifiedAt { get; set; }
        public string WriterID { get; set; } = "";
    }

    public string Format { get; set; } = FormatName;
    public int SchemaVersion { get; set; } = CurrentSchema;
    public int Revision { get; set; }
    public DateTimeOffset UpdatedAt { get; set; }
    public string WriterID { get; set; } = "";
    public string WriterName { get; set; } = "";
    public Dictionary<string, Entry> Items { get; set; } = new(StringComparer.Ordinal);

    public Dictionary<string, JsonElement> Values => Items.ToDictionary(e => e.Key, e => e.Value.Value, StringComparer.Ordinal);

    public byte[] ToBytes()
    {
        var items = new JsonObject();
        foreach (var (k, e) in Items)
            items[k] = PerchJson.Obj(("value", PerchJson.Node(e.Value)), ("modifiedAt", PerchJson.FormatDate(e.ModifiedAt)), ("writerID", e.WriterID));
        var o = PerchJson.Obj(("format", Format), ("schemaVersion", SchemaVersion), ("revision", Revision), ("updatedAt", PerchJson.FormatDate(UpdatedAt)),
                              ("writerID", WriterID), ("writerName", WriterName), ("items", items));
        return PerchJson.WriteBytes(PerchJson.ToElement(o));
    }

    /// <summary>Read a document. Throws <see cref="WebDavException"/> (Unreadable) for anything that is not one.</summary>
    public static SyncDocument Parse(byte[] data)
    {
        try
        {
            var root = PerchJson.Parse(data);
            if (root.ValueKind != JsonValueKind.Object) throw new FormatException("it is not a JSON object");
            var doc = new SyncDocument
            {
                Format = root.Str("format") ?? throw new FormatException("format is missing"),
                SchemaVersion = root.Int("schemaVersion") ?? throw new FormatException("schemaVersion is missing"),
                Revision = root.Int("revision") ?? throw new FormatException("revision is missing"),
                WriterID = root.Str("writerID") ?? throw new FormatException("writerID is missing"),
                WriterName = root.Str("writerName") ?? throw new FormatException("writerName is missing"),
            };
            if (!PerchJson.TryParseDate(root.Str("updatedAt"), out var updated)) throw new FormatException("updatedAt is missing or not a date");
            doc.UpdatedAt = updated;
            if (root.Prop("items") is not { ValueKind: JsonValueKind.Object } items) throw new FormatException("items is missing");
            foreach (var p in items.EnumerateObject())
            {
                if (!PerchJson.TryParseDate(p.Value.Str("modifiedAt"), out var modified)) throw new FormatException($"an item has no date");
                doc.Items[p.Name] = new Entry
                {
                    Value = (p.Value.Prop("value") ?? throw new FormatException("an item has no value")).Clone(),
                    ModifiedAt = modified,
                    WriterID = p.Value.Str("writerID") ?? throw new FormatException("an item has no writer"),
                };
            }
            return doc;
        }
        catch (Exception e) when (e is FormatException or JsonException or InvalidOperationException)
        {
            throw new WebDavException(WebDavErrorKind.Unreadable, e.Message);
        }
    }
}

/// <summary>
/// What this PC and the server last agreed on. It is also exactly what the server held at <see cref="ETag"/>, which is what lets the next
/// sync tell a change made here from a change made there.
/// </summary>
public sealed class SyncBase
{
    public Dictionary<string, JsonElement> Items { get; set; } = new(StringComparer.Ordinal);
    public string? ETag { get; set; }
    public int Revision { get; set; }
    public DateTimeOffset SyncedAt { get; set; }

    public SyncBase() { }
    public SyncBase(IReadOnlyDictionary<string, JsonElement> items, string? etag, int revision, DateTimeOffset syncedAt)
    {
        Items = PerchJson.CopyItems(items); ETag = etag; Revision = revision; SyncedAt = syncedAt;
    }

    public byte[] ToBytes()
    {
        var o = PerchJson.Obj(("items", PerchJson.ItemsObject(Items)), ("revision", Revision), ("syncedAt", PerchJson.FormatDate(SyncedAt)));
        if (ETag != null) o["etag"] = ETag;
        return PerchJson.WriteBytes(PerchJson.ToElement(o));
    }

    public static SyncBase? TryParse(byte[] data)
    {
        try
        {
            var root = PerchJson.Parse(data);
            if (root.Prop("items") is not { ValueKind: JsonValueKind.Object } items || !PerchJson.TryParseDate(root.Str("syncedAt"), out var at)) return null;
            return new SyncBase(items.EnumerateObject().ToDictionary(p => p.Name, p => p.Value.Clone(), StringComparer.Ordinal), root.Str("etag"), root.Int("revision") ?? 1, at);
        }
        catch (JsonException) { return null; }
    }
}

/// <summary>What to do the first time a machine meets a synced copy that already exists.</summary>
public enum FirstSyncChoice { UseThisPc, UseSyncedCopy, Merge }

public sealed record SyncSummary(int Items, string WriterName, DateTimeOffset UpdatedAt);

/// <summary>An item both sides changed, differently, since they last agreed.</summary>
public sealed record SyncConflict(string Key, JsonElement? Local, JsonElement? Remote);

public enum SyncChoice { Mine, Theirs }

public sealed class SyncResult
{
    public enum Kinds { UpToDate, Pushed, Pulled, Merged, Created, NeedsChoice, Conflicts }

    public Kinds Kind { get; init; }
    /// <summary>For <see cref="Kinds.NeedsChoice"/>: how many items this PC holds, and what the server holds.</summary>
    public int LocalCount { get; init; }
    public SyncSummary? Remote { get; init; }
    public IReadOnlyList<SyncConflict> Conflicts { get; init; } = Array.Empty<SyncConflict>();
    /// <summary>The new agreed state (the old one, when nothing was agreed).</summary>
    public SyncBase? Base { get; init; }
    /// <summary>What this PC should now hold.</summary>
    public Dictionary<string, JsonElement> Items { get; init; } = new(StringComparer.Ordinal);
    public IReadOnlyList<string> FromRemote { get; init; } = Array.Empty<string>();
    public IReadOnlyList<string> Sent { get; init; } = Array.Empty<string>();
}

public sealed class MergeResult
{
    public Dictionary<string, JsonElement> Merged { get; } = new(StringComparer.Ordinal);
    public List<SyncConflict> Conflicts { get; } = new();
    /// <summary>Items the merge took from the synced copy (changes to apply here).</summary>
    public List<string> FromRemote { get; } = new();
    /// <summary>Items only this PC had changed (changes to send).</summary>
    public List<string> FromLocal { get; } = new();
}

/// <summary>
/// A three-way merge of two sets of items against the last set both agreed on. For each item: the same on both sides is kept;
/// changed only on one side takes that side (a deletion counts as a change); changed on both is a conflict, left as this PC has
/// it until the person chooses.
/// </summary>
public static class SyncMerge
{
    public static MergeResult Merge(IReadOnlyDictionary<string, JsonElement> baseItems, IReadOnlyDictionary<string, JsonElement> local,
                                    IReadOnlyDictionary<string, JsonElement> remote, IReadOnlyDictionary<string, SyncChoice>? resolutions = null)
    {
        var result = new MergeResult();
        foreach (var key in baseItems.Keys.Union(local.Keys).Union(remote.Keys).OrderBy(k => k, StringComparer.Ordinal))
        {
            JsonElement? b = baseItems.TryGetValue(key, out var bv) ? bv : null;
            JsonElement? l = local.TryGetValue(key, out var lv) ? lv : null;
            JsonElement? r = remote.TryGetValue(key, out var rv) ? rv : null;
            JsonElement? chosen;
            if (PerchJson.DeepEquals(l, r)) chosen = l;
            else if (PerchJson.DeepEquals(l, b)) { chosen = r; result.FromRemote.Add(key); }
            else if (PerchJson.DeepEquals(r, b)) { chosen = l; result.FromLocal.Add(key); }
            else if (resolutions != null && resolutions.TryGetValue(key, out var choice))
            {
                chosen = choice == SyncChoice.Mine ? l : r;
                if (choice == SyncChoice.Theirs) result.FromRemote.Add(key); else result.FromLocal.Add(key);
            }
            else { result.Conflicts.Add(new SyncConflict(key, l, r)); chosen = l; }
            if (chosen.HasValue) result.Merged[key] = chosen.Value;
        }
        return result;
    }
}
