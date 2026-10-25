using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Perch.Core.Config;

namespace Perch.Pointer.Core;

// Workspaces: named sets of apps and where their windows go. The model is the Mac's global/workspaces (docs/workspaces.md), read and written
// in the same JSON so the two platforms sync. Reading is forgiving, one key at a time; keys this version does not know are kept and written back
// (so the `mac` entry the Mac wrote survives a save made here). No system calls, so all of it is tested anywhere.

/// <summary>Where a window goes, as fractions (0 to 1) of the display's usable area, top left origin, so it survives a different resolution.</summary>
public sealed class FrameFraction : IEquatable<FrameFraction>
{
    public double X { get; set; }
    public double Y { get; set; }
    public double W { get; set; } = 1;
    public double H { get; set; } = 1;
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public FrameFraction() { }
    public FrameFraction(double x, double y, double w, double h) { X = x; Y = y; W = w; H = h; }

    public FrameFraction Clone() => new(X, Y, W, H) { Extra = TolerantJson.CloneExtra(Extra) };

    public static FrameFraction FromJson(JsonElement e)
    {
        var f = new FrameFraction();
        if (e.ValueKind != JsonValueKind.Object) return f;
        foreach (var p in e.EnumerateObject())
        {
            switch (p.Name)
            {
                case "x": f.X = TolerantJson.Number(p.Value, f.X); break;
                case "y": f.Y = TolerantJson.Number(p.Value, f.Y); break;
                case "w": f.W = TolerantJson.Number(p.Value, f.W); break;
                case "h": f.H = TolerantJson.Number(p.Value, f.H); break;
                default: (f.Extra ??= new())[p.Name] = p.Value.Clone(); break;
            }
        }
        return f;
    }

    public void WriteTo(Utf8JsonWriter w)
    {
        w.WriteStartObject();
        w.WriteNumber("x", X); w.WriteNumber("y", Y); w.WriteNumber("w", W); w.WriteNumber("h", H);
        TolerantJson.WriteExtra(w, Extra);
        w.WriteEndObject();
    }

    public bool Equals(FrameFraction? o) => o != null && X == o.X && Y == o.Y && W == o.W && H == o.H && TolerantJson.SameExtra(Extra, o.Extra);
    public override bool Equals(object? obj) => Equals(obj as FrameFraction);
    public override int GetHashCode() => HashCode.Combine(X, Y, W, H);
}

/// <summary>Which display a window goes to: matched by name first, then by index, then the main display.</summary>
public sealed class DisplayRef : IEquatable<DisplayRef>
{
    public int Index { get; set; }
    public string Name { get; set; } = "";
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public DisplayRef() { }
    public DisplayRef(int index, string name) { Index = index; Name = name; }

    public DisplayRef Clone() => new(Index, Name) { Extra = TolerantJson.CloneExtra(Extra) };

    public static DisplayRef FromJson(JsonElement e)
    {
        var d = new DisplayRef();
        if (e.ValueKind != JsonValueKind.Object) return d;
        foreach (var p in e.EnumerateObject())
        {
            switch (p.Name)
            {
                case "index": d.Index = TolerantJson.WholeNumber(p.Value) ?? d.Index; break;
                case "name": d.Name = TolerantJson.Text(p.Value) ?? d.Name; break;
                default: (d.Extra ??= new())[p.Name] = p.Value.Clone(); break;
            }
        }
        return d;
    }

    public void WriteTo(Utf8JsonWriter w)
    {
        w.WriteStartObject();
        w.WriteNumber("index", Index); w.WriteString("name", Name);
        TolerantJson.WriteExtra(w, Extra);
        w.WriteEndObject();
    }

    public bool Equals(DisplayRef? o) => o != null && Index == o.Index && Name == o.Name && TolerantJson.SameExtra(Extra, o.Extra);
    public override bool Equals(object? obj) => Equals(obj as DisplayRef);
    public override int GetHashCode() => HashCode.Combine(Index, Name);
}

/// <summary>The Mac's way to find the app (<c>{"bundleID": ...}</c>). Windows never uses it but keeps it exactly, so a save here does not lose it.</summary>
public sealed class MacTarget
{
    public string? BundleID { get; set; }
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public MacTarget Clone() => new() { BundleID = BundleID, Extra = TolerantJson.CloneExtra(Extra) };

    public static MacTarget FromJson(JsonElement e)
    {
        var m = new MacTarget();
        if (e.ValueKind != JsonValueKind.Object) return m;
        foreach (var p in e.EnumerateObject())
        {
            if (p.Name == "bundleID") m.BundleID = TolerantJson.Text(p.Value);
            else (m.Extra ??= new())[p.Name] = p.Value.Clone();
        }
        return m;
    }

    public void WriteTo(Utf8JsonWriter w)
    {
        w.WriteStartObject();
        if (BundleID != null) w.WriteString("bundleID", BundleID);
        TolerantJson.WriteExtra(w, Extra);
        w.WriteEndObject();
    }
}

/// <summary>The Windows way to find and start the app: the program's full path.</summary>
public sealed class WindowsTarget
{
    public string? Exe { get; set; }
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public WindowsTarget Clone() => new() { Exe = Exe, Extra = TolerantJson.CloneExtra(Extra) };

    public static WindowsTarget FromJson(JsonElement e)
    {
        var t = new WindowsTarget();
        if (e.ValueKind != JsonValueKind.Object) return t;
        foreach (var p in e.EnumerateObject())
        {
            if (p.Name == "exe") t.Exe = TolerantJson.Text(p.Value);
            else (t.Extra ??= new())[p.Name] = p.Value.Clone();
        }
        return t;
    }

    public void WriteTo(Utf8JsonWriter w)
    {
        w.WriteStartObject();
        if (Exe != null) w.WriteString("exe", Exe);
        TolerantJson.WriteExtra(w, Extra);
        w.WriteEndObject();
    }
}

public sealed class WorkspaceItem
{
    public const int DefaultTimeoutSeconds = 15, MinTimeoutSeconds = 1, MaxTimeoutSeconds = 120;

    /// <summary>The Mac gives each item an id; one made here gets one too so the Mac's list keeps a steady identity. Null when the file had none.</summary>
    public string? Id { get; set; }
    public string AppName { get; set; } = "";
    public MacTarget? Mac { get; set; }
    public WindowsTarget? Windows { get; set; }
    /// <summary>Only a window whose title has this in it (any case) counts as this item's window. Null matches any window of the app.</summary>
    public string? TitleContains { get; set; }
    public DisplayRef? Display { get; set; }
    /// <summary>Where the window goes. Null means no place to move it to (an item the Mac could not place): it is only started.</summary>
    public FrameFraction? Frame { get; set; }
    public bool LaunchIfClosed { get; set; } = true;
    public double LaunchTimeoutSeconds { get; set; } = DefaultTimeoutSeconds;
    public bool Minimised { get; set; }
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public WorkspaceItem Clone() => new()
    {
        Id = Id, AppName = AppName, Mac = Mac?.Clone(), Windows = Windows?.Clone(), TitleContains = TitleContains, Display = Display?.Clone(), Frame = Frame?.Clone(),
        LaunchIfClosed = LaunchIfClosed, LaunchTimeoutSeconds = LaunchTimeoutSeconds, Minimised = Minimised, Extra = TolerantJson.CloneExtra(Extra),
    };

    /// <summary>The wait for a first window, held to 1 to 120 seconds.</summary>
    public double TimeoutSeconds => Math.Min(Math.Max(LaunchTimeoutSeconds, MinTimeoutSeconds), MaxTimeoutSeconds);

    /// <summary>What to call the app: its name, else its program, else "An app".</summary>
    public string DisplayName => !string.IsNullOrWhiteSpace(AppName) ? AppName.Trim()
        : !string.IsNullOrWhiteSpace(Windows?.Exe) ? Path.GetFileNameWithoutExtension(Windows!.Exe!.Replace('\\', '/'))
        : "An app";

    public static WorkspaceItem FromJson(JsonElement e)
    {
        if (e.ValueKind != JsonValueKind.Object) throw new JsonException("A workspace item is an object.");
        var i = new WorkspaceItem();
        foreach (var p in e.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "id": i.Id = TolerantJson.Text(v); break;
                case "appName": i.AppName = TolerantJson.Text(v) ?? ""; break;
                case "mac": i.Mac = v.ValueKind == JsonValueKind.Object ? MacTarget.FromJson(v) : null; break;
                case "windows": i.Windows = v.ValueKind == JsonValueKind.Object ? WindowsTarget.FromJson(v) : null; break;
                case "titleContains": i.TitleContains = TolerantJson.Text(v) is { } t && t.Trim().Length > 0 ? t : null; break;
                case "display": i.Display = v.ValueKind == JsonValueKind.Object ? DisplayRef.FromJson(v) : null; break;
                case "frame": i.Frame = v.ValueKind == JsonValueKind.Object ? FrameFraction.FromJson(v) : null; break;
                case "launchIfClosed": i.LaunchIfClosed = TolerantJson.Bool(v, i.LaunchIfClosed); break;
                case "launchTimeoutSeconds": i.LaunchTimeoutSeconds = TolerantJson.Number(v, i.LaunchTimeoutSeconds); break;
                case "minimised": i.Minimised = TolerantJson.Bool(v, i.Minimised); break;
                default: (i.Extra ??= new())[p.Name] = v.Clone(); break;
            }
        }
        return i;
    }

    public void WriteTo(Utf8JsonWriter w)
    {
        w.WriteStartObject();
        if (Id != null) w.WriteString("id", Id);
        w.WriteString("appName", AppName);
        if (Mac != null) { w.WritePropertyName("mac"); Mac.WriteTo(w); }
        if (Windows != null) { w.WritePropertyName("windows"); Windows.WriteTo(w); }
        if (TitleContains != null) w.WriteString("titleContains", TitleContains); else w.WriteNull("titleContains");
        if (Display != null) { w.WritePropertyName("display"); Display.WriteTo(w); }
        if (Frame != null) { w.WritePropertyName("frame"); Frame.WriteTo(w); }
        w.WriteBoolean("launchIfClosed", LaunchIfClosed);
        w.WriteNumber("launchTimeoutSeconds", LaunchTimeoutSeconds);
        w.WriteBoolean("minimised", Minimised);
        TolerantJson.WriteExtra(w, Extra);
        w.WriteEndObject();
    }
}

public sealed class Workspace
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public List<WorkspaceItem> Items { get; set; } = new();
    /// <summary>The creation time exactly as it was written (the Mac writes an ISO 8601 text), or null.</summary>
    public JsonElement? CreatedAt { get; set; }
    public Dictionary<string, JsonElement>? Extra { get; set; }

    public Workspace Clone() => new()
    {
        Id = Id, Name = Name, Items = Items.Select(i => i.Clone()).ToList(), CreatedAt = CreatedAt?.Clone(), Extra = TolerantJson.CloneExtra(Extra),
    };

    /// <summary>The creation time as text, for a list ("2026-10-24"), or null.</summary>
    public string? CreatedText => CreatedAt is { ValueKind: JsonValueKind.String } c ? c.GetString() : null;

    /// <summary>
    /// Read one workspace. Items that cannot be read are left out (and counted in <paramref name="skippedItems"/>); a missing id is made up the same way
    /// every time from the name, so reading twice gives the same id. Throws <see cref="JsonException"/> when it is not an object.
    /// </summary>
    public static Workspace FromJson(JsonElement e, out int skippedItems)
    {
        skippedItems = 0;
        if (e.ValueKind != JsonValueKind.Object) throw new JsonException("A workspace is an object.");
        var w = new Workspace();
        foreach (var p in e.EnumerateObject())
        {
            var v = p.Value;
            switch (p.Name)
            {
                case "id": w.Id = TolerantJson.Text(v) ?? ""; break;
                case "name": w.Name = TolerantJson.Text(v) ?? ""; break;
                case "items":
                    if (v.ValueKind == JsonValueKind.Array)
                        foreach (var item in v.EnumerateArray())
                        {
                            try { w.Items.Add(WorkspaceItem.FromJson(item)); }
                            catch (JsonException) { skippedItems++; }
                        }
                    break;
                case "createdAt": w.CreatedAt = v.Clone(); break;
                default: (w.Extra ??= new())[p.Name] = v.Clone(); break;
            }
        }
        if (string.IsNullOrWhiteSpace(w.Id)) w.Id = WorkspaceStore.StableId(w.Name);
        return w;
    }

    public void WriteTo(Utf8JsonWriter wr)
    {
        wr.WriteStartObject();
        wr.WriteString("id", Id);
        wr.WriteString("name", Name);
        wr.WriteStartArray("items");
        foreach (var i in Items) i.WriteTo(wr);
        wr.WriteEndArray();
        if (CreatedAt is { } c) { wr.WritePropertyName("createdAt"); c.WriteTo(wr); }
        TolerantJson.WriteExtra(wr, Extra);
        wr.WriteEndObject();
    }

    public JsonElement ToElement()
    {
        using var stream = new MemoryStream();
        using (var w = new Utf8JsonWriter(stream)) WriteTo(w);
        using var doc = JsonDocument.Parse(stream.ToArray());
        return doc.RootElement.Clone();
    }

    public string ToJson() => ToElement().GetRawText();
}

/// <summary>Reads and writes the <c>workspaces</c> section of the config (the Mac's global/workspaces: an array of workspaces, empty to begin with).</summary>
public static class WorkspaceStore
{
    public const string Section = "workspaces";

    /// <summary>
    /// All workspaces, in file order. One that cannot be read at all (not an object) is left out of this list but the section is only rewritten by
    /// <see cref="Write"/>, so callers that save should use <see cref="Edit"/>, which keeps the unreadable ones.
    /// </summary>
    public static List<Workspace> Read(AppConfig config) => ReadWithRaw(config).Select(r => r.Workspace).Where(w => w != null).Select(w => w!).ToList();

    private static List<(Workspace? Workspace, JsonElement Raw)> ReadWithRaw(AppConfig config)
    {
        var list = new List<(Workspace?, JsonElement)>();
        if (config.Extra == null || !config.Extra.TryGetValue(Section, out var section) || section.ValueKind != JsonValueKind.Array) return list;
        foreach (var el in section.EnumerateArray())
        {
            try { list.Add((Workspace.FromJson(el, out _), el.Clone())); }
            catch (JsonException) { list.Add((null, el.Clone())); }
        }
        return list;
    }

    /// <summary>True if there is a <c>workspaces</c> section that is not an array. It is left alone rather than replaced.</summary>
    public static bool SectionIsUnreadable(AppConfig config) =>
        config.Extra != null && config.Extra.TryGetValue(Section, out var el) && el.ValueKind is not (JsonValueKind.Array or JsonValueKind.Null or JsonValueKind.Undefined);

    public static void Write(AppConfig config, IEnumerable<Workspace> workspaces)
    {
        var elements = workspaces.Select(w => w.ToElement()).ToList();
        config.SetSection(Section, elements);
    }

    /// <summary>A copy of the config with the workspaces changed by <paramref name="change"/>. Edit a copy and hand it to the host; never the live config. Entries that could not be read at all are kept, after the others.</summary>
    public static AppConfig Edit(AppConfig current, Action<List<Workspace>> change)
    {
        var copy = ConfigStore.Decode(ConfigStore.Encode(current));
        var raw = ReadWithRaw(copy);
        var workspaces = raw.Where(r => r.Workspace != null).Select(r => r.Workspace!).ToList();
        change(workspaces);
        var elements = workspaces.Select(w => w.ToElement()).Concat(raw.Where(r => r.Workspace == null).Select(r => r.Raw)).ToList();
        copy.SetSection(Section, elements);
        return copy;
    }

    public static Workspace? Find(IEnumerable<Workspace> workspaces, string? id) =>
        string.IsNullOrEmpty(id) ? null : workspaces.FirstOrDefault(w => string.Equals(w.Id, id, StringComparison.OrdinalIgnoreCase));

    /// <summary>A workspace by its id, else by its name (any case, spaces at the ends ignored). The name must match exactly one.</summary>
    public static Workspace? FindByIdOrName(IEnumerable<Workspace> workspaces, string? idOrName)
    {
        if (string.IsNullOrWhiteSpace(idOrName)) return null;
        var list = workspaces.ToList();
        var byId = Find(list, idOrName.Trim());
        if (byId != null) return byId;
        var named = list.Where(w => string.Equals(w.Name.Trim(), idOrName.Trim(), StringComparison.OrdinalIgnoreCase)).ToList();
        return named.Count == 1 ? named[0] : null;
    }

    public static string NewId() => Guid.NewGuid().ToString("D").ToUpperInvariant();

    /// <summary>The same id every time for the same name (used only when a workspace came without one).</summary>
    public static string StableId(string name)
    {
        var hash = SHA1.HashData(Encoding.UTF8.GetBytes("perch-workspace:" + name));
        return new Guid(hash.AsSpan(0, 16)).ToString("D").ToUpperInvariant();
    }

    public static string NowText(DateTime? utc = null) => (utc ?? DateTime.UtcNow).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    /// <summary>Parse a JSON array (or one workspace) of workspaces: for tests and the self check.</summary>
    public static List<Workspace> Parse(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var list = new List<Workspace>();
        var items = doc.RootElement.ValueKind == JsonValueKind.Array ? doc.RootElement.EnumerateArray().ToList() : new List<JsonElement> { doc.RootElement };
        foreach (var el in items)
        {
            try { list.Add(Workspace.FromJson(el, out _)); } catch (JsonException) { }
        }
        return list;
    }

    public static string ToJson(IEnumerable<Workspace> workspaces)
    {
        var sb = new StringBuilder("[");
        var first = true;
        foreach (var w in workspaces) { if (!first) sb.Append(','); first = false; sb.Append(w.ToJson()); }
        return sb.Append(']').ToString();
    }
}

/// <summary>Names and the small edits a person makes to a workspace (all pure).</summary>
public static class WorkspaceEdit
{
    public const string DefaultName = "Workspace";

    /// <summary>A name nobody has used yet ("Workspace", then "Workspace 2", "Workspace 3"...). Comparison ignores case and spaces at the ends.</summary>
    public static string UniqueName(string? wanted, IEnumerable<string> taken, string? exceptName = null)
    {
        var baseName = string.IsNullOrWhiteSpace(wanted) ? DefaultName : wanted.Trim();
        var used = new HashSet<string>(taken.Where(t => exceptName == null || !string.Equals(t.Trim(), exceptName.Trim(), StringComparison.OrdinalIgnoreCase)).Select(t => t.Trim()), StringComparer.OrdinalIgnoreCase);
        if (!used.Contains(baseName)) return baseName;
        for (var n = 2; ; n++)
        {
            var candidate = $"{baseName} {n}";
            if (!used.Contains(candidate)) return candidate;
        }
    }

    /// <summary>Rename a workspace; the name is made unique among the others. Returns the name it got.</summary>
    public static string Rename(IList<Workspace> all, Workspace target, string newName)
    {
        var name = UniqueName(newName, all.Where(w => !ReferenceEquals(w, target) && w.Id != target.Id).Select(w => w.Name));
        target.Name = name;
        return name;
    }

    /// <summary>Move an item one place up (-1) or down (+1). Returns whether it moved.</summary>
    public static bool MoveItem(Workspace w, int index, int direction)
    {
        var to = index + direction;
        if (index < 0 || index >= w.Items.Count || to < 0 || to >= w.Items.Count) return false;
        (w.Items[index], w.Items[to]) = (w.Items[to], w.Items[index]);
        return true;
    }

    public static bool RemoveItem(Workspace w, int index)
    {
        if (index < 0 || index >= w.Items.Count) return false;
        w.Items.RemoveAt(index);
        return true;
    }

    public static bool SetLaunch(Workspace w, int index, bool launch)
    {
        if (index < 0 || index >= w.Items.Count) return false;
        w.Items[index].LaunchIfClosed = launch;
        return true;
    }

    /// <summary>
    /// Only a window whose title has this text in it (any case) counts as the item's window. Blank text is no rule at all, as on the Mac, so the item
    /// matches any window of its program again.
    /// </summary>
    public static bool SetTitleContains(Workspace w, int index, string? text)
    {
        if (index < 0 || index >= w.Items.Count) return false;
        w.Items[index].TitleContains = string.IsNullOrWhiteSpace(text) ? null : text.Trim();
        return true;
    }

    public static bool SetMinimised(Workspace w, int index, bool minimised)
    {
        if (index < 0 || index >= w.Items.Count) return false;
        w.Items[index].Minimised = minimised;
        return true;
    }

    /// <summary>A copy to start from: a new id, a name that is not taken, and a new creation time.</summary>
    public static Workspace Duplicate(Workspace source, IEnumerable<string> taken)
    {
        var copy = source.Clone();
        copy.Id = WorkspaceStore.NewId();
        foreach (var item in copy.Items) if (item.Id != null) item.Id = WorkspaceStore.NewId();          // each item is its own, not the original's
        copy.Name = UniqueName(source.Name + " copy", taken);
        copy.CreatedAt = JsonDocument.Parse("\"" + WorkspaceStore.NowText() + "\"").RootElement.Clone();
        return copy;
    }

    public static Workspace NewWorkspace(string? name, IEnumerable<string> taken, IEnumerable<WorkspaceItem> items) => new()
    {
        Id = WorkspaceStore.NewId(), Name = UniqueName(name, taken), Items = items.ToList(),
        CreatedAt = JsonDocument.Parse("\"" + WorkspaceStore.NowText() + "\"").RootElement.Clone(),
    };
}
