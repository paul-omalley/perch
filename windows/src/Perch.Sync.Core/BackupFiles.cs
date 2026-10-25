using System.Globalization;
using System.Text.Json;

namespace Perch.Sync.Core;

/// <summary>What putting a backup (or a synced copy) onto this PC would change, before anything is touched.</summary>
public sealed class RestorePreview
{
    public enum Kind { Added, Changed, Removed }

    public sealed record Entry(string Key, Kind Kind, IReadOnlyList<SnapshotChange> Details);

    public IReadOnlyList<Entry> Entries { get; }
    public RestorePreview(IReadOnlyList<Entry> entries) { Entries = entries; }
    public bool IsEmpty => Entries.Count == 0;
    public int Count(Kind kind) => Entries.Count(e => e.Kind == kind);
}

public static class BackupRestore
{
    /// <summary>Whether applying items removes a missing item from this PC (device and profile items do; the rest are left alone).</summary>
    public static bool RemovesWhenMissing(string key) => key.StartsWith("device/", StringComparison.Ordinal) || key.StartsWith("profile/", StringComparison.Ordinal);

    public static RestorePreview Preview(IReadOnlyDictionary<string, JsonElement> incoming, IReadOnlyDictionary<string, JsonElement> current)
    {
        var entries = new List<RestorePreview.Entry>();
        foreach (var key in incoming.Keys.Union(current.Keys).OrderBy(k => k, StringComparer.Ordinal))
        {
            var has = current.TryGetValue(key, out var old);
            var coming = incoming.TryGetValue(key, out var nw);
            if (!has && coming) entries.Add(new(key, RestorePreview.Kind.Added, Array.Empty<SnapshotChange>()));
            else if (has && coming && !PerchJson.DeepEquals(old, nw))
                entries.Add(new(key, RestorePreview.Kind.Changed, key.StartsWith("keyboard/", StringComparison.Ordinal) ? KeyboardItemDiff.Between(old, nw) : Array.Empty<SnapshotChange>()));
            else if (has && !coming && RemovesWhenMissing(key)) entries.Add(new(key, RestorePreview.Kind.Removed, Array.Empty<SnapshotChange>()));
        }
        return new RestorePreview(entries);
    }
}

/// <summary>
/// A keyboard as sync and backups carry it (<c>keyboard/&lt;id&gt;</c>): its keys, knobs, lighting and settings, never its macros.
/// This PC never writes them to a keyboard from here: it describes what differs (with the keys' own names when it can read both, in numbers when it cannot) and sets
/// what arrives aside until the person applies it.
/// </summary>
public static class KeyboardItemDiff
{
    public static IReadOnlyList<SnapshotChange> Between(JsonElement a, JsonElement b)
    {
        var list = new List<SnapshotChange>();
        if (a.ValueKind != JsonValueKind.Object || b.ValueKind != JsonValueKind.Object) return list;
        // Both are keyboards this PC can read: describe them with the keys' own names, as History does.
        if (Perch.Keyboards.Core.KeyboardState.FromElement(a) is { } sa && Perch.Keyboards.Core.KeyboardState.FromElement(b) is { } sb)
        {
            var named = Perch.Keyboards.Core.KeyboardStateDiff.Between(sa, sb).Select(c => new SnapshotChange(c.Area, c.Text)).ToList();
            if (named.Count > 0) return named;
        }
        int Of(JsonElement e, string n) => e.Int(n) ?? 0;
        var (la, ra, ca) = (Of(a, "layers"), Of(a, "rows"), Of(a, "cols"));
        var (lb, rb, cb) = (Of(b, "layers"), Of(b, "rows"), Of(b, "cols"));
        if ((la, ra, ca) != (lb, rb, cb))
            list.Add(new SnapshotChange("Keys", $"The keyboard's shape changed ({la} layers of {ra}x{ca}, now {lb} of {rb}x{cb}), so its keys cannot be compared."));
        else
        {
            var codesA = Numbers(a, "codes"); var codesB = Numbers(b, "codes");
            var per = Math.Max(ra * ca, 1);
            for (var i = 0; i < Math.Min(codesA.Count, codesB.Count); i++)
                if (codesA[i] != codesB[i])
                {
                    var layer = i / per; var pos = i % per;
                    list.Add(new SnapshotChange("Keys", $"Layer {layer}, row {pos / Math.Max(ca, 1)}, column {pos % Math.Max(ca, 1)}: 0x{codesA[i]:X4} to 0x{codesB[i]:X4}"));
                }
            var encA = Numbers(a, "encoders"); var encB = Numbers(b, "encoders");
            if (encA.Count == encB.Count && la > 0)
            {
                var perKnob = la * 2;
                for (var i = 0; i < encA.Count; i++)
                    if (encA[i] != encB[i])
                        list.Add(new SnapshotChange("Knob", $"Layer {(i % perKnob) / 2}, knob {i / perKnob + 1} turn {(i % 2 == 0 ? "left" : "right")}: 0x{encA[i]:X4} to 0x{encB[i]:X4}"));
            }
        }
        var menuA = Menu(a); var menuB = Menu(b);
        foreach (var name in menuA.Keys.Union(menuB.Keys).OrderBy(k => k, StringComparer.Ordinal))
        {
            int? x = menuA.TryGetValue(name, out var xv) ? xv : null; int? y = menuB.TryGetValue(name, out var yv) ? yv : null;
            if (x != y) list.Add(new SnapshotChange("Lighting & settings", $"{name.Replace("id_", "")}: {(x?.ToString() ?? "unknown")} to {(y?.ToString() ?? "unknown")}"));
        }
        if (!PerchJson.DeepEquals(a.Prop("layoutOptions"), b.Prop("layoutOptions"))) list.Add(new SnapshotChange("Layout", "Layout choices changed"));
        if (!PerchJson.DeepEquals(a.Prop("keychron"), b.Prop("keychron"))) list.Add(new SnapshotChange("Keychron", "Keychron options changed"));
        return list;
    }

    private static List<int> Numbers(JsonElement e, string name) =>
        e.Prop(name) is { ValueKind: JsonValueKind.Array } arr ? arr.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.Number).Select(x => (int)x.GetDouble()).ToList() : new List<int>();

    private static Dictionary<string, int> Menu(JsonElement e)
    {
        var d = new Dictionary<string, int>(StringComparer.Ordinal);
        if (e.Prop("menuValues") is { ValueKind: JsonValueKind.Object } m)
            foreach (var p in m.EnumerateObject()) if (p.Value.ValueKind == JsonValueKind.Number) d[p.Name] = (int)p.Value.GetDouble();
        return d;
    }
}

/// <summary>Backup files on disk: naming, uniqueness, and which automatic ones to prune.</summary>
public static class BackupFiles
{
    public const string FileExtension = "perch";

    public sealed record Listing(string Name, DateTimeOffset Date);

    /// <summary><c>perch-backup-2026-10-17-093042-&lt;host&gt;.perch</c> for a backup asked for, <c>perch-auto-...</c> for the daily one (local time).</summary>
    public static string Name(bool automatic, DateTimeOffset date, string host, TimeZoneInfo? zone = null)
    {
        var local = TimeZoneInfo.ConvertTime(date, zone ?? TimeZoneInfo.Local);
        var safe = new string(host.ToLowerInvariant().Select(c => char.IsLetter(c) || char.IsDigit(c) ? c : '-').ToArray());
        if (safe.Length > 32) safe = safe[..32];
        return $"perch-{(automatic ? "auto" : "backup")}-{local.ToString("yyyy-MM-dd-HHmmss", CultureInfo.InvariantCulture)}-{safe}.{FileExtension}";
    }

    /// <summary>The name, or the same with -2, -3 before the extension, so a backup never replaces another file.</summary>
    public static string Unique(string name, Func<string, bool> exists)
    {
        if (!exists(name)) return name;
        var stem = Path.GetFileNameWithoutExtension(name); var ext = Path.GetExtension(name);
        var n = 2;
        while (exists($"{stem}-{n}{ext}")) n++;
        return $"{stem}-{n}{ext}";
    }

    public static bool IsAutomatic(string name) => name.StartsWith("perch-auto-", StringComparison.Ordinal) && name.EndsWith("." + FileExtension, StringComparison.Ordinal);

    /// <summary>The automatic backups to delete so only the newest <paramref name="keep"/> remain. Backups made by hand are never touched.</summary>
    public static IReadOnlyList<string> ToDelete(IEnumerable<Listing> files, int keep) =>
        files.Where(f => IsAutomatic(f.Name)).OrderByDescending(f => f.Date).Skip(Math.Max(keep, 1)).Select(f => f.Name).ToList();

    /// <summary>Whether the day already has an automatic backup (so there is one a day at most).</summary>
    public static bool HasAutomatic(DateTimeOffset day, IEnumerable<Listing> files, TimeZoneInfo? zone = null)
    {
        var z = zone ?? TimeZoneInfo.Local;
        var d = TimeZoneInfo.ConvertTime(day, z).Date;
        return files.Any(f => IsAutomatic(f.Name) && TimeZoneInfo.ConvertTime(f.Date, z).Date == d);
    }
}

/// <summary>Where backups go by default: a Perch folder inside the Google Drive "Apps" folder, as on the Mac, else Documents.</summary>
public static class BackupFolders
{
    /// <summary>
    /// Google Drive for desktop appears as a drive letter ("G:\My Drive"), or as a folder in the user profile ("My Drive", "Google Drive").
    /// The first of those that has an Apps folder wins: <c>...\Apps\Perch</c>.
    /// </summary>
    public static IEnumerable<string> DriveRoots(string userProfile, IEnumerable<char> driveLetters)
    {
        foreach (var letter in driveLetters)
        {
            yield return $@"{char.ToUpperInvariant(letter)}:\My Drive";
            yield return $@"{char.ToUpperInvariant(letter)}:\Google Drive\My Drive";
        }
        yield return Join(userProfile, "My Drive");
        yield return Join(Join(userProfile, "Google Drive"), "My Drive");
        yield return Join(userProfile, "Google Drive");
    }

    public static string Suggested(string userProfile, string documents, IEnumerable<char> driveLetters, Func<string, bool> directoryExists)
    {
        foreach (var root in DriveRoots(userProfile, driveLetters))
        {
            var apps = Join(root, "Apps");
            if (directoryExists(apps)) return Join(apps, "Perch");
        }
        return Join(documents, "Perch Backups");
    }

    /// <summary>Windows paths, whatever machine is asking (so the choice can be tested anywhere).</summary>
    private static string Join(string folder, string name) => folder.TrimEnd('\\', '/') + "\\" + name;

    public static bool IsGoogleDrive(string path) =>
        path.Contains("My Drive", StringComparison.OrdinalIgnoreCase) || path.Contains("Google Drive", StringComparison.OrdinalIgnoreCase);
}
