using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Perch.Pointer.Core.Teleprompter;

/// <summary>One script stored in the local library (<c>&lt;id&gt;.json</c>).</summary>
[JsonConverter(typeof(StoredScriptConverter))]
public sealed class StoredScript : IEquatable<StoredScript>
{
    public string Id { get; set; }
    public string Title { get; set; }
    public string Raw { get; set; }
    public string? SourcePath { get; set; }
    public DateTimeOffset? SourceModified { get; set; }
    public bool UseRaw { get; set; }
    public double Position { get; set; }
    public bool Pinned { get; set; }
    public DateTimeOffset LastOpened { get; set; }

    public StoredScript(
        string? id = null,
        string title = "",
        string raw = "",
        string? sourcePath = null,
        DateTimeOffset? sourceModified = null,
        bool useRaw = false,
        double position = 0,
        bool pinned = false,
        DateTimeOffset? lastOpened = null)
    {
        Id = id ?? Guid.NewGuid().ToString("D");
        Title = title;
        Raw = raw;
        SourcePath = sourcePath;
        SourceModified = sourceModified;
        UseRaw = useRaw;
        Position = position;
        Pinned = pinned;
        LastOpened = lastOpened ?? DateTimeOffset.UtcNow;
    }

    public StoredScript Clone() => new(Id, Title, Raw, SourcePath, SourceModified, UseRaw, Position, Pinned, LastOpened);

    public bool Equals(StoredScript? o) =>
        o != null && Id == o.Id && Title == o.Title && Raw == o.Raw && SourcePath == o.SourcePath
        && SourceModified == o.SourceModified && UseRaw == o.UseRaw && Position == o.Position
        && Pinned == o.Pinned && LastOpened == o.LastOpened;

    public override bool Equals(object? obj) => Equals(obj as StoredScript);
    public override int GetHashCode() => HashCode.Combine(Id, Title, Position, Pinned, LastOpened);
}

internal sealed class StoredScriptConverter : JsonConverter<StoredScript>
{
    private static DateTimeOffset? ParseIso(JsonElement el)
    {
        if (el.ValueKind != JsonValueKind.String) return null;
        return DateTimeOffset.TryParse(el.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var d) ? d : null;
    }

    public override StoredScript Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        using var doc = JsonDocument.ParseValue(ref reader);
        var root = doc.RootElement;
        if (root.ValueKind != JsonValueKind.Object) throw new JsonException("Script must be an object");
        if (!root.TryGetProperty("id", out var idEl) || idEl.ValueKind != JsonValueKind.String)
            throw new JsonException("Script missing id");

        var s = new StoredScript(id: idEl.GetString()!, lastOpened: DateTimeOffset.UtcNow);
        var protectedByDoubt = false;
        foreach (var p in root.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "title":
                    if (v.ValueKind == JsonValueKind.String) s.Title = v.GetString() ?? "";
                    else if (v.ValueKind != JsonValueKind.Null) throw new JsonException("title must be string");
                    break;
                case "raw":
                    if (v.ValueKind == JsonValueKind.String) s.Raw = v.GetString() ?? "";
                    else if (v.ValueKind != JsonValueKind.Null) throw new JsonException("raw must be string");
                    break;
                case "sourcePath":
                    if (v.ValueKind == JsonValueKind.String) s.SourcePath = v.GetString();
                    else if (v.ValueKind != JsonValueKind.Null) protectedByDoubt = true;
                    break;
                case "sourceModified":
                    s.SourceModified = ParseIso(v);
                    break;
                case "useRaw":
                    if (v.ValueKind is JsonValueKind.True or JsonValueKind.False) s.UseRaw = v.GetBoolean();
                    break;
                case "position":
                    if (v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var pos) && double.IsFinite(pos) && pos > 0)
                        s.Position = pos;
                    break;
                case "pinned":
                    if (v.ValueKind is JsonValueKind.True or JsonValueKind.False) s.Pinned = v.GetBoolean();
                    else if (v.ValueKind != JsonValueKind.Null) protectedByDoubt = true;
                    break;
                case "lastOpened":
                    if (ParseIso(v) is { } dt) s.LastOpened = dt;
                    break;
            }
        }
        if (protectedByDoubt) s.Pinned = true;
        return s;
    }

    public override void Write(Utf8JsonWriter writer, StoredScript value, JsonSerializerOptions options)
    {
        writer.WriteStartObject();
        writer.WriteString("id", value.Id);
        writer.WriteString("lastOpened", value.LastOpened.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture));
        writer.WriteBoolean("pinned", value.Pinned);
        writer.WriteNumber("position", value.Position);
        writer.WriteString("raw", value.Raw);
        if (value.SourceModified is { } sm)
            writer.WriteString("sourceModified", sm.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture));
        if (value.SourcePath != null)
            writer.WriteString("sourcePath", value.SourcePath);
        writer.WriteString("title", value.Title);
        writer.WriteBoolean("useRaw", value.UseRaw);
        writer.WriteEndObject();
    }
}

/// <summary>Local folder of JSON scripts. Unreadable files are skipped and never deleted.</summary>
public sealed class ScriptLibrary
{
    public static readonly TimeSpan RecentsLifetime = TimeSpan.FromDays(30);
    public string DirectoryPath { get; }

    public ScriptLibrary(string directoryPath)
    {
        DirectoryPath = directoryPath;
    }

    public static bool IsValidId(string? id) =>
        id != null && id.Length == 36 && Guid.TryParseExact(id, "D", out _);

    public List<StoredScript> List()
    {
        var scripts = new List<StoredScript>();
        if (!Directory.Exists(DirectoryPath)) return scripts;
        string[] files;
        try { files = Directory.GetFiles(DirectoryPath, "*.json"); }
        catch (IOException) { return scripts; }
        catch (UnauthorizedAccessException) { return scripts; }
        foreach (var file in files)
        {
            var script = Read(file);
            if (script != null) scripts.Add(script);
        }
        scripts.Sort((a, b) =>
        {
            var cmp = b.LastOpened.CompareTo(a.LastOpened);
            return cmp != 0 ? cmp : string.CompareOrdinal(a.Id, b.Id);
        });
        return scripts;
    }

    public void Save(StoredScript s)
    {
        if (!IsValidId(s.Id)) throw new ArgumentException("Invalid script id", nameof(s));
        Directory.CreateDirectory(DirectoryPath);
        var target = FilePath(s.Id);
        var temp = target + "." + Guid.NewGuid().ToString("N") + ".tmp";
        var json = JsonSerializer.Serialize(s);
        File.WriteAllText(temp, json);
        File.Move(temp, target, overwrite: true);
    }

    public StoredScript? Load(string id)
    {
        if (!IsValidId(id)) return null;
        var script = Read(FilePath(id));
        return script != null && string.Equals(script.Id, id, StringComparison.OrdinalIgnoreCase) ? script : null;
    }

    public void Delete(string id)
    {
        if (!IsValidId(id)) return;
        try
        {
            var path = FilePath(id);
            if (File.Exists(path)) File.Delete(path);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    public void PruneRecents(DateTimeOffset now)
    {
        foreach (var s in List())
        {
            if (!s.Pinned && s.SourcePath == null && now - s.LastOpened > RecentsLifetime)
                Delete(s.Id);
        }
    }

    public static bool NeedsReload(StoredScript s, DateTimeOffset? fileModified)
    {
        if (s.SourcePath == null || fileModified is not { } fm) return false;
        if (s.SourceModified is not { } sm) return true;
        return Math.Abs((fm - sm).TotalMilliseconds) > 1.0;
    }

    private string FilePath(string id) => Path.Combine(DirectoryPath, id + ".json");

    private static StoredScript? Read(string path)
    {
        try
        {
            var text = File.ReadAllText(path);
            if (string.IsNullOrWhiteSpace(text)) return null;
            var script = JsonSerializer.Deserialize<StoredScript>(text);
            if (script == null || !IsValidId(script.Id)) return null;
            var stem = Path.GetFileNameWithoutExtension(path);
            return string.Equals(script.Id, stem, StringComparison.OrdinalIgnoreCase) ? script : null;
        }
        catch (Exception)
        {
            return null;
        }
    }
}

public static class PositionCarry
{
    public const int RunLength = 5;
    public const int SearchRadius = 2500;

    public static double PositionAfterReloading(IReadOnlyList<string> oldWords, IReadOnlyList<string> newWords, double oldPosition)
    {
        if (oldWords.Count == 0 || newWords.Count == 0 || !double.IsFinite(oldPosition)) return 0;
        var p = Math.Clamp(oldPosition, 0, oldWords.Count);
        var fraction = p / oldWords.Count * newWords.Count;
        if (oldWords.Count < RunLength || newWords.Count < RunLength) return fraction;

        var lastNewStart = newWords.Count - RunLength;
        var expected = Math.Clamp((int)fraction, 0, lastNewStart);
        var lo = Math.Max(0, expected - SearchRadius);
        var hi = Math.Min(lastNewStart, expected + SearchRadius);
        var windowLen = hi + RunLength - lo;
        var window = new string[windowLen];
        for (var i = 0; i < windowLen; i++) window[i] = ScriptAligner.Normalise(newWords[lo + i]);

        var lastOldStart = oldWords.Count - RunLength;
        var here = Math.Clamp((int)p, 0, lastOldStart);
        foreach (var start in new[] { here, here - RunLength, here + RunLength })
        {
            if (start < 0 || start > lastOldStart) continue;
            var run = new string[RunLength];
            var hasEmpty = false;
            for (var i = 0; i < RunLength; i++)
            {
                run[i] = ScriptAligner.Normalise(oldWords[start + i]);
                if (run[i].Length == 0) { hasEmpty = true; break; }
            }
            if (hasEmpty) continue;
            if (Nearest(run, window, lo, expected, lo, hi) is { } found)
                return Math.Clamp(found + (p - start), 0, newWords.Count);
        }
        return fraction;
    }

    private static int? Nearest(string[] run, string[] window, int windowStart, int expected, int lo, int hi)
    {
        bool Matches(int j)
        {
            var k = j - windowStart;
            for (var i = 0; i < run.Length; i++)
                if (window[k + i] != run[i]) return false;
            return true;
        }
        var reach = Math.Max(expected - lo, hi - expected);
        for (var d = 0; d <= reach; d++)
        {
            if (expected + d <= hi && Matches(expected + d)) return expected + d;
            if (d > 0 && expected - d >= lo && Matches(expected - d)) return expected - d;
        }
        return null;
    }
}
