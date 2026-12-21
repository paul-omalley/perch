using System.Globalization;
using System.Text.Json;

namespace Perch.Pointer.Core.Teleprompter;

// Teleprompter script library: one JSON file per script, source tracking and "recents" pruning, and the position carry used when a sourced script
// is re-read after its file changed (a port of ScriptLibrary.swift, the same file format, so a library folder copied from a Mac opens here).
//
// Safety rules: a file that cannot be parsed is skipped and never deleted or rewritten; writes are atomic (a temporary file replaces the target);
// an id becomes a file name only after IsValidId accepts it (a canonical UUID), so it can never reach outside the folder. Script text is never logged.

public sealed class ScriptLibraryException : Exception
{
    public ScriptLibraryException() : base("That script id is not valid.") { }
}

/// <summary>One script in the library. Raw is the text as imported or pasted; the cleaned blocks are rebuilt from it. Position is a fractional spoken-word index.</summary>
public sealed record StoredScript
{
    public string Id { get; init; } = Guid.NewGuid().ToString().ToUpperInvariant();
    public string Title { get; init; } = "";
    public string Raw { get; init; } = "";
    public string? SourcePath { get; init; }
    public DateTimeOffset? SourceModified { get; init; }
    public bool UseRaw { get; init; }
    public double Position { get; init; }
    public bool Pinned { get; init; }
    public DateTimeOffset LastOpened { get; init; } = DateTimeOffset.Now;

    /// <summary>
    /// Reads one stored script, forgivingly: unknown keys are ignored, a missing key takes its default, a wrongly typed optional value is missing.
    /// Only the id is required, and a title or raw text of the wrong type fails rather than becoming empty text a later save would write back.
    /// A pinned or sourcePath key that is present but unreadable counts as pinned, so pruning never drops a script it cannot be sure about.
    /// </summary>
    public static StoredScript? FromJson(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var r = doc.RootElement;
            if (r.ValueKind != JsonValueKind.Object) return null;
            if (!r.TryGetProperty("id", out var idE) || idE.ValueKind != JsonValueKind.String) return null;
            string? Text(string key, bool required)
            {
                if (!r.TryGetProperty(key, out var e) || e.ValueKind == JsonValueKind.Null) return "";
                if (e.ValueKind != JsonValueKind.String) throw new FormatException(key);
                return e.GetString();
            }
            bool Unreadable(string key, JsonValueKind want) => r.TryGetProperty(key, out var e) && e.ValueKind != JsonValueKind.Null
                && !(want == JsonValueKind.True ? e.ValueKind is JsonValueKind.True or JsonValueKind.False : e.ValueKind == want);
            string? sourcePath = r.TryGetProperty("sourcePath", out var sp) && sp.ValueKind == JsonValueKind.String ? sp.GetString() : null;
            var doubt = Unreadable("sourcePath", JsonValueKind.String) || Unreadable("pinned", JsonValueKind.True);
            var position = r.TryGetProperty("position", out var pe) && pe.ValueKind == JsonValueKind.Number && pe.TryGetDouble(out var pd) && double.IsFinite(pd) && pd > 0 ? pd : 0;
            var pinned = r.TryGetProperty("pinned", out var pn) && pn.ValueKind == JsonValueKind.True;
            return new StoredScript
            {
                Id = idE.GetString()!, Title = Text("title", false)!, Raw = Text("raw", false)!, SourcePath = sourcePath,
                SourceModified = Date(r, "sourceModified"),
                UseRaw = r.TryGetProperty("useRaw", out var ur) && ur.ValueKind == JsonValueKind.True,
                Position = position, Pinned = pinned || doubt,
                LastOpened = Date(r, "lastOpened") ?? DateTimeOffset.Now,
            };
        }
        catch (Exception e) when (e is JsonException or FormatException) { return null; }
    }

    private static DateTimeOffset? Date(JsonElement r, string key)
    {
        if (!r.TryGetProperty(key, out var e) || e.ValueKind != JsonValueKind.String) return null;
        return DateTimeOffset.TryParse(e.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var d) ? d : null;
    }

    /// <summary>ISO 8601 in UTC with milliseconds, as the Mac writes them, with keys sorted.</summary>
    public string ToJson()
    {
        using var stream = new MemoryStream();
        using (var w = new Utf8JsonWriter(stream))
        {
            w.WriteStartObject();
            w.WriteString("id", Id);
            w.WriteString("lastOpened", Iso(LastOpened));
            w.WriteBoolean("pinned", Pinned);
            w.WriteNumber("position", Position);
            w.WriteString("raw", Raw);
            if (SourceModified is { } m) w.WriteString("sourceModified", Iso(m));
            if (SourcePath != null) w.WriteString("sourcePath", SourcePath);
            w.WriteString("title", Title);
            w.WriteBoolean("useRaw", UseRaw);
            w.WriteEndObject();
        }
        return System.Text.Encoding.UTF8.GetString(stream.ToArray());
    }

    internal static string Iso(DateTimeOffset d) => d.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture);
}

/// <summary>The folder of stored scripts: &lt;id&gt;.json, one file each.</summary>
public sealed class ScriptLibrary
{
    public string Directory { get; }

    /// <summary>Unpinned scripts with no source file that were last opened longer ago than this are pruned.</summary>
    public static readonly TimeSpan RecentsLifetime = TimeSpan.FromDays(30);

    public ScriptLibrary(string directory) => Directory = directory;

    /// <summary>True for a canonical UUID string (36 characters, hex and dashes) and nothing else.</summary>
    public static bool IsValidId(string id) => id.Length == 36 && Guid.TryParseExact(id, "D", out _);

    /// <summary>All readable scripts, most recently opened first (ties by id). Files that cannot be read, or whose id does not match their name, are skipped.</summary>
    public List<StoredScript> List()
    {
        var scripts = new List<StoredScript>();
        if (!System.IO.Directory.Exists(Directory)) return scripts;
        foreach (var path in System.IO.Directory.EnumerateFiles(Directory, "*.json"))
        {
            if (Path.GetFileName(path).StartsWith('.')) continue;
            if (Read(path) is { } s) scripts.Add(s);
        }
        return scripts.OrderByDescending(s => s.LastOpened).ThenBy(s => s.Id, StringComparer.Ordinal).ToList();
    }

    /// <summary>Writes the script atomically, creating the folder if needed. Throws for an id that is not a UUID.</summary>
    public void Save(StoredScript s)
    {
        if (!IsValidId(s.Id)) throw new ScriptLibraryException();
        System.IO.Directory.CreateDirectory(Directory);
        var target = FileFor(s.Id);
        var temp = Path.Combine(Directory, "." + s.Id + "." + Guid.NewGuid().ToString("N") + ".tmp");
        File.WriteAllText(temp, s.ToJson());
        File.Move(temp, target, overwrite: true);
    }

    /// <summary>The stored script, or null when the id is not valid, the file is missing or it cannot be parsed.</summary>
    public StoredScript? Load(string id)
    {
        if (!IsValidId(id)) return null;
        var s = Read(FileFor(id));
        return s != null && string.Equals(s.Id, id, StringComparison.OrdinalIgnoreCase) ? s : null;
    }

    /// <summary>Removes the script's file. Safe for an unknown or invalid id.</summary>
    public void Delete(string id)
    {
        if (!IsValidId(id)) return;
        try { File.Delete(FileFor(id)); } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }

    /// <summary>Removes unpinned scripts that have no source file and were last opened more than 30 days before now. Unreadable files are never deleted.</summary>
    public void PruneRecents(DateTimeOffset now)
    {
        foreach (var s in List())
            if (!s.Pinned && s.SourcePath == null && now - s.LastOpened > RecentsLifetime) Delete(s.Id);
    }

    /// <summary>
    /// True when the script came from a file that still exists and whose modification time differs from the stored one by more than a millisecond,
    /// in either direction. With no recorded time the file counts as changed.
    /// </summary>
    public static bool NeedsReload(StoredScript s, DateTimeOffset? fileModified)
    {
        if (s.SourcePath == null || fileModified is not { } f) return false;
        if (s.SourceModified is not { } stored) return true;
        return Math.Abs((f - stored).TotalSeconds) > 0.001;
    }

    private string FileFor(string id) => Path.Combine(Directory, id + ".json");

    private static StoredScript? Read(string path)
    {
        try
        {
            var text = File.ReadAllText(path);
            if (text.Length == 0) return null;
            var s = StoredScript.FromJson(text);
            if (s == null || !IsValidId(s.Id)) return null;
            return string.Equals(s.Id, Path.GetFileNameWithoutExtension(path), StringComparison.OrdinalIgnoreCase) ? s : null;
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
    }
}

/// <summary>Where to put the reading position after a script is reloaded from its file and its words changed.</summary>
public static class PositionCarry
{
    internal const int RunLength = 5;
    internal const int SearchRadius = 2_500;

    /// <summary>
    /// Finds the run of five words at the old position (or just before or after it) in the new words, nearest the same relative place, and puts the
    /// position at the same word and fraction there. Words compare case, punctuation and number-format insensitively. With no match, the same fraction.
    /// </summary>
    public static double AfterReloading(IReadOnlyList<string> old, IReadOnlyList<string> @new, double oldPosition)
    {
        if (old.Count == 0 || @new.Count == 0 || !double.IsFinite(oldPosition)) return 0;
        var p = Math.Min(Math.Max(oldPosition, 0), old.Count);
        var fraction = p / old.Count * @new.Count;
        if (old.Count < RunLength || @new.Count < RunLength) return fraction;
        var lastNewStart = @new.Count - RunLength;
        var expected = Math.Min(Math.Max((int)fraction, 0), lastNewStart);
        var lo = Math.Max(0, expected - SearchRadius);
        var hi = Math.Min(lastNewStart, expected + SearchRadius);
        var window = new string[hi + RunLength - lo];
        for (var i = 0; i < window.Length; i++) window[i] = ScriptAligner.Normalise(@new[lo + i]);
        var lastOldStart = old.Count - RunLength;
        var here = Math.Min(Math.Max((int)p, 0), lastOldStart);
        foreach (var start in new[] { here, here - RunLength, here + RunLength })
        {
            if (start < 0 || start > lastOldStart) continue;
            var run = new string[RunLength];
            for (var i = 0; i < RunLength; i++) run[i] = ScriptAligner.Normalise(old[start + i]);
            if (run.Contains("")) continue;
            if (Nearest(run, window, lo, expected, hi) is { } found)
                return Math.Min(Math.Max(found + (p - start), 0), @new.Count);
        }
        return fraction;
    }

    private static int? Nearest(string[] run, string[] window, int lo, int expected, int hi)
    {
        bool Matches(int j) { var k = j - lo; for (var i = 0; i < run.Length; i++) if (window[k + i] != run[i]) return false; return true; }
        var reach = Math.Max(expected - lo, hi - expected);
        for (var d = 0; d <= reach; d++)
        {
            if (expected + d <= hi && Matches(expected + d)) return expected + d;
            if (d > 0 && expected - d >= lo && Matches(expected - d)) return expected - d;
        }
        return null;
    }
}
