using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// The API's JSON for workspaces (schema resources.schema.json: workspace, workspaceItem, workspaceListEntry) and the one function that cleans incoming workspaces (create, patch,
// import) before the app's tolerant decoder reads them. Members that are absent are left out, never written as null (except a redacted field in an export), so the Mac and Windows
// modules print the same bytes. No system calls. Mirrors WorkspaceApiJson.swift.

public static class WorkspaceApi
{
    /// <summary>What an item is called: its app name, else its program's name, else "An app".</summary>
    public static string Label(WorkspaceItem item) => item.DisplayName;

    /// <summary>How this computer finds the item's app: the program path. Null when the item has no Windows target (it is for the other platform).</summary>
    public static string? TargetHere(WorkspaceItem item) => string.IsNullOrWhiteSpace(item.Windows?.Exe) ? null : item.Windows!.Exe;

    public static int ItemsWithoutTarget(Workspace w) => w.Items.Count(i => TargetHere(i) == null);
    public static bool RunnableHere(Workspace w) => w.Items.Any(i => TargetHere(i) != null);

    /// <summary>How many different displays the items name (by name, or by position when there is no name). Items with no display do not count.</summary>
    public static int DisplayCount(Workspace w)
    {
        var keys = new HashSet<string>(StringComparer.Ordinal);
        foreach (var item in w.Items)
        {
            if (item.Display is not { } d) continue;
            var name = d.Name.Trim().ToLowerInvariant();
            keys.Add(name.Length == 0 ? "#" + d.Index : name);
        }
        return keys.Count;
    }

    /// <summary>The id an item gets when the file had none: the same every time, from its workspace and position.</summary>
    public static string StableItemId(string workspaceId, int index)
    {
        var hash = SHA1.HashData(Encoding.UTF8.GetBytes("perch-workspace-item:" + workspaceId + ":" + index));
        return new Guid(hash.AsSpan(0, 16)).ToString("D").ToUpperInvariant();
    }

    /// <summary>A copy of the workspaces with an id on every item (made up the same way every time for an item that had none).</summary>
    public static List<Workspace> WithIds(IEnumerable<Workspace> list)
    {
        var copy = list.Select(w => w.Clone()).ToList();
        foreach (var w in copy)
            for (var i = 0; i < w.Items.Count; i++)
                if (string.IsNullOrWhiteSpace(w.Items[i].Id)) w.Items[i].Id = StableItemId(w.Id, i);
        return copy;
    }

    public static List<Workspace> Copy(IEnumerable<Workspace> list) => list.Select(w => w.Clone()).ToList();

    private static JsonNode? Node(JsonElement e) => JsonNode.Parse(e.GetRawText());

    private static void Extras(JsonObject o, Dictionary<string, JsonElement>? extra)
    {
        if (extra == null) return;
        foreach (var kv in extra) o[kv.Key] = Node(kv.Value);
    }

    public static JsonObject Frame(FrameFraction f) => J.FrameJson(f);

    /// <summary>An item as stored (and as exported), nothing added.</summary>
    public static JsonObject ItemJson(WorkspaceItem i)
    {
        var o = new JsonObject();
        Extras(o, i.Extra);
        o["id"] = i.Id ?? "";
        o["appName"] = i.AppName;
        if (i.Mac != null) { var m = new JsonObject(); Extras(m, i.Mac.Extra); m["bundleID"] = i.Mac.BundleID ?? ""; o["mac"] = m; }
        if (i.Windows != null) { var w = new JsonObject(); Extras(w, i.Windows.Extra); if (i.Windows.Exe != null) w["exe"] = i.Windows.Exe; o["windows"] = w; }
        if (i.TitleContains != null) o["titleContains"] = i.TitleContains;
        if (i.Display != null) { var d = new JsonObject(); Extras(d, i.Display.Extra); d["index"] = i.Display.Index; d["name"] = i.Display.Name; o["display"] = d; }
        if (i.Frame != null) { var f = new JsonObject(); Extras(f, i.Frame.Extra); f["x"] = i.Frame.X; f["y"] = i.Frame.Y; f["w"] = i.Frame.W; f["h"] = i.Frame.H; o["frame"] = f; }
        o["launchIfClosed"] = i.LaunchIfClosed;
        o["launchTimeoutSeconds"] = i.LaunchTimeoutSeconds;
        o["minimised"] = i.Minimised;
        return o;
    }

    /// <summary>A workspace as stored (and as exported), nothing added.</summary>
    public static JsonObject WorkspaceJson(Workspace w)
    {
        var o = new JsonObject();
        Extras(o, w.Extra);
        o["id"] = w.Id;
        o["name"] = w.Name;
        o["items"] = new JsonArray(w.Items.Select(i => (JsonNode?)ItemJson(i)).ToArray());
        if (w.CreatedText is { Length: > 0 } c) o["createdAt"] = c;
        return o;
    }

    /// <summary>Whether two workspaces hold the same data.</summary>
    public static bool Same(Workspace a, Workspace b) => JsonNode.DeepEquals(WorkspaceJson(a), WorkspaceJson(b));
    public static bool Same(WorkspaceItem a, WorkspaceItem b) => JsonNode.DeepEquals(ItemJson(a), ItemJson(b));

    public static JsonObject ListEntry(Workspace w)
    {
        var o = new JsonObject
        {
            ["id"] = w.Id, ["name"] = w.Name, ["itemCount"] = w.Items.Count, ["displayCount"] = DisplayCount(w), ["runnableHere"] = RunnableHere(w), ["itemsWithoutTarget"] = ItemsWithoutTarget(w),
        };
        if (w.CreatedText is { Length: > 0 } c) o["createdAt"] = c;
        return o;
    }

    public static JsonObject SummaryRef(Workspace w) => new() { ["id"] = w.Id, ["name"] = w.Name };
    public static JsonObject Summary(Workspace w) => new() { ["id"] = w.Id, ["name"] = w.Name, ["itemCount"] = w.Items.Count };

    /// <summary>The refs a lookup runs over.</summary>
    public static IEnumerable<Workspace> Candidates(IEnumerable<Workspace> list) => list;

    // ---- the display an item means now

    /// <summary>The display an item means now, as the Mac's WorkspaceLayout.display(for:in:) says it: by name (two with one name are told apart by position), then by position (a fallback when a name was given), then the main one (a fallback).</summary>
    public static (WorkspaceDisplay Display, bool Fallback)? ChooseDisplay(DisplayRef? wanted, IReadOnlyList<WorkspaceDisplay> displays)
    {
        if (displays.Count == 0) return null;
        var main = displays.FirstOrDefault(d => d.Info.IsMain) ?? displays[0];
        if (wanted == null) return (main, false);
        var name = wanted.Name.Trim().ToLowerInvariant();
        if (name.Length > 0)
        {
            var named = displays.Where(d => d.Info.Name.ToLowerInvariant() == name).ToList();
            var hit = named.FirstOrDefault(d => d.Info.Index == wanted.Index) ?? named.FirstOrDefault();
            if (hit != null) return (hit, false);
        }
        var byIndex = displays.FirstOrDefault(d => d.Info.Index == wanted.Index);
        if (byIndex != null) return (byIndex, name.Length > 0);
        return (main, true);
    }

    /// <summary>What an item asked for, in words: the display's name, or "display 2" (1-based) when it has none; "main" when it named none.</summary>
    public static string RequestedLabel(DisplayRef? r)
    {
        if (r == null) return "main";
        var name = r.Name.Trim();
        return name.Length == 0 ? $"display {r.Index + 1}" : name;
    }

    public sealed record ResolvedDisplay(WorkspaceDisplay Display, string Requested, bool Fallback, bool Missing);

    public static ResolvedDisplay? Resolved(WorkspaceItem item, IReadOnlyList<WorkspaceDisplay> displays)
    {
        if (ChooseDisplay(item.Display, displays) is not { } found) return null;
        var name = (item.Display?.Name ?? "").Trim().ToLowerInvariant();
        var missing = name.Length > 0 && !displays.Any(d => d.Info.Name.ToLowerInvariant() == name);
        return new ResolvedDisplay(found.Display, RequestedLabel(item.Display), found.Fallback, missing);
    }

    public static JsonObject DisplayJson(ResolvedDisplay r, bool withRequested = true)
    {
        var d = new JsonObject { ["id"] = r.Display.Id, ["index"] = r.Display.Info.Index + 1, ["name"] = r.Display.Name };
        if (withRequested) d["requested"] = r.Requested;
        d["fallback"] = r.Fallback;
        if (r.Missing) d["missing"] = true;
        return d;
    }

    /// <summary>The rectangle an item's window gets on the displays that are here now (physical pixels), or null when it has no frame or there are no displays.</summary>
    public static RectD? PlacedRect(WorkspaceItem item, IReadOnlyList<WorkspaceDisplay> displays)
    {
        if (item.Frame == null || displays.Count == 0) return null;
        return WorkspaceLayout.Resolve(item, displays.Select(d => d.Info).ToList())?.Frame;
    }

    public const string Unit = "pixels";

    /// <summary>GET /v2/workspaces/{ref}: the workspace as stored, with, for each item, whether it has a target here, its place in words, the layout it is, and the display and rectangle it gets now.</summary>
    public static JsonObject ShowJson(Workspace w, IReadOnlyList<WorkspaceDisplay> displays)
    {
        var o = WorkspaceJson(w);
        var items = new JsonArray();
        var missing = new List<string>();
        for (var n = 0; n < w.Items.Count; n++)
        {
            var item = w.Items[n];
            var i = (JsonObject)((JsonArray)o["items"]!)[n]!.DeepClone();
            if (TargetHere(item) is { } t) i["hereTarget"] = t;
            i["hasTarget"] = TargetHere(item) != null;
            if (item.Frame is { } f)
            {
                i["placeWords"] = WorkspaceLayouts.Words(f);
                if (WorkspaceLayouts.Matching(f) is { } l) i["layout"] = l.Name;
            }
            if (item.Frame != null && Resolved(item, displays) is { } r)
            {
                var resolved = new JsonObject { ["display"] = DisplayJson(r) };
                if (PlacedRect(item, displays) is { } rect) { resolved["rect"] = J.Rect(rect); resolved["unit"] = Unit; }
                i["resolved"] = resolved;
                if (r.Fallback && !missing.Contains(r.Requested)) missing.Add(r.Requested);
            }
            items.Add(i);
        }
        o["items"] = items;
        o["itemCount"] = w.Items.Count;
        o["displayCount"] = DisplayCount(w);
        o["runnableHere"] = RunnableHere(w);
        o["itemsWithoutTarget"] = ItemsWithoutTarget(w);
        o["missingDisplays"] = J.Strings(missing);
        return o;
    }

    // ---- redaction

    /// <summary>A workspace for an export: with includeSensitive false a window title rule is set to null and named in the item's _redacted array.</summary>
    public static (JsonObject Json, bool Sensitive) ExportItem(Workspace w, bool includeSensitive)
    {
        var o = WorkspaceJson(w);
        var sensitive = false;
        var items = new JsonArray();
        foreach (var e in (JsonArray)o["items"]!)
        {
            var i = (JsonObject)e!.DeepClone();
            if (J.Str(J.Get(i, "titleContains")) != null)
            {
                sensitive = true;
                if (!includeSensitive) { i["titleContains"] = null; i["_redacted"] = new JsonArray("titleContains"); }
            }
            items.Add(i);
        }
        o["items"] = items;
        return (o, sensitive);
    }

    /// <summary>The 1-based positions of the items of an incoming workspace that have fields left out when it was exported.</summary>
    public static List<int> RedactedItems(JsonNode? raw)
    {
        var list = new List<int>();
        if (raw is not JsonObject o || J.Arr(J.Get(o, "items")) is not { } items) return list;
        for (var n = 0; n < items.Count; n++)
            if (items[n] is JsonObject io && J.Arr(J.Get(io, "_redacted")) is { Count: > 0 }) list.Add(n + 1);
        return list;
    }
}

public sealed record NormalisedWorkspace(JsonObject Json, List<string> Repaired, List<string> Problems);

public static class WorkspaceNormaliser
{
    /// <summary>
    /// Clean one workspace as JSON before the tolerant decoder reads it: ids for what has none, a name, items that are objects, frames inside the display, launch timeouts from 1 to 120
    /// seconds, a blank title rule dropped. Unknown members are kept. Null when <paramref name="raw"/> is not an object.
    /// </summary>
    public static NormalisedWorkspace? Normalise(JsonNode? raw, Func<string> makeId)
    {
        if (raw is not JsonObject src) return null;
        var o = (JsonObject)src.DeepClone();
        var repaired = new List<string>(); var problems = new List<string>();
        if ((J.Str(J.Get(o, "id")) ?? "").Trim().Length == 0) o["id"] = makeId();
        var name = (J.Str(J.Get(o, "name")) ?? "").Trim();
        if (name.Length == 0) { o["name"] = "Workspace"; repaired.Add("name defaulted"); } else o["name"] = name;
        if (J.Str(J.Get(o, "createdAt")) == null) o.Remove("createdAt");
        var items = new JsonArray();
        var given = J.Arr(J.Get(o, "items"));
        for (var index = 0; index < (given?.Count ?? 0); index++)
        {
            var n = index + 1;
            if (given![index] is not JsonObject i) { problems.Add($"item {n} is not an object"); continue; }
            if ((J.Str(J.Get(i, "id")) ?? "").Trim().Length == 0) { i["id"] = makeId(); repaired.Add($"item {n}: id assigned"); }
            if (J.Str(J.Get(i, "appName")) == null) i["appName"] = "";
            if (i.ContainsKey("mac") && i["mac"] is not JsonObject) i.Remove("mac");
            if (i.ContainsKey("windows") && i["windows"] is not JsonObject) i.Remove("windows");
            if (i.ContainsKey("titleContains"))
            {
                var t = i["titleContains"];
                if (J.Str(t) is { } s && s.Trim().Length > 0) i["titleContains"] = s;
                else { if (J.Str(t) is { Length: > 0 }) repaired.Add($"item {n}: title rule cleared"); i.Remove("titleContains"); }
            }
            if (i.ContainsKey("display"))
            {
                if (i["display"] is JsonObject dd)
                {
                    var idx = J.Int(J.Get(dd, "index")) ?? 0;
                    dd["index"] = idx; dd["name"] = J.Str(J.Get(dd, "name")) ?? "";
                }
                else i.Remove("display");
            }
            if (i.ContainsKey("frame"))
            {
                if (i["frame"] is JsonObject fo)
                {
                    double Num(string k, double d) => J.Num(J.Get(fo, k)) is { } v && double.IsFinite(v) ? v : d;
                    var given0 = new FrameFraction(Num("x", 0), Num("y", 0), Num("w", 1), Num("h", 1));
                    var c = WorkspaceLayout.Clamp(given0);
                    if (c.X != given0.X || c.Y != given0.Y || c.W != given0.W || c.H != given0.H) repaired.Add($"item {n}: frame clamped");
                    fo["x"] = c.X; fo["y"] = c.Y; fo["w"] = c.W; fo["h"] = c.H;
                }
                else { i.Remove("frame"); repaired.Add($"item {n}: frame ignored"); }
            }
            if (J.Num(J.Get(i, "launchTimeoutSeconds")) is { } to && double.IsFinite(to))
            {
                var c = Math.Min(Math.Max(to, 1), 120);
                if (c != to) repaired.Add($"item {n}: launch timeout clamped");
                i["launchTimeoutSeconds"] = c;
            }
            else i["launchTimeoutSeconds"] = 15;
            if (J.Bool(J.Get(i, "launchIfClosed")) == null) i["launchIfClosed"] = true;
            if (J.Bool(J.Get(i, "minimised")) == null) i["minimised"] = false;
            items.Add(i.DeepClone());
        }
        o["items"] = items;
        return new NormalisedWorkspace(o, repaired, problems);
    }

    /// <summary>The workspace the app's own decoder makes from cleaned JSON.</summary>
    public static Workspace? Decode(JsonObject json)
    {
        try { return Workspace.FromJson(JsonSerializer.SerializeToElement(json), out _); }
        catch (JsonException) { return null; }
    }
}
