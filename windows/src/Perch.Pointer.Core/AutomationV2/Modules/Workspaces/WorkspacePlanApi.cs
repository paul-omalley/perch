using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// GET /v2/workspaces/{ref}/plan and POST .../run?dryRun=true: what a run would do, item by item, with no side effects. It follows the same rules a run does (the same matching of open
// windows, the same layout), so a plan says what a run then does. Mirrors WorkspacePlanApi.swift.

/// <summary>Why an item is skipped, unchanged or failed, as codes a script can test (the note says it in words).</summary>
public static class WorkspaceReason
{
    public const string NoTarget = "no-target-for-this-platform";
    public const string NotRunningLaunchOff = "app-not-running-and-launch-off";
    public const string NotInstalled = "not-installed";
    public const string NoDisplays = "no-displays";
    public const string NoPlaceSaved = "no-place-saved";
    public const string FullScreen = "full-screen";
    public const string ElevatedWindow = "elevated-window";
    public const string NoWindow = "no-window";
    public const string LaunchFailed = "launch-failed";
    public const string TimedOut = "no-window-in-time";
    public const string StoppedBeforeRun = "cancelled";
    /// <summary>A skip for one of these is a problem (the run is partial); the others are what the workspace asked for.</summary>
    public static readonly HashSet<string> Problems = new() { NotInstalled, NoDisplays, FullScreen, ElevatedWindow, NoWindow };
}

public sealed class WorkspacePlanEntry
{
    public int Index { get; init; }
    public required WorkspaceItem Item { get; init; }
    public required string Name { get; init; }
    /// <summary>launch, move, unchanged or skip.</summary>
    public string Action { get; set; } = "skip";
    public string? Reason { get; set; }
    public string? Note { get; set; }
    public bool Running { get; init; }
    public WorkspaceDisplay? Display { get; set; }
    public string? Requested { get; set; }
    public bool Fallback { get; set; }
    public bool Missing { get; set; }
    public RectD? Rect { get; set; }
    public bool Clamped { get; set; }

    private static long N(double v) => (long)Math.Round(v, MidpointRounding.AwayFromZero);

    public string? WhereText => Rect is { } r && Display != null ? $"{N(r.X)},{N(r.Y)} {N(r.Width)}x{N(r.Height)} on {Display.Name}" : null;

    public JsonObject ToJson()
    {
        var o = new JsonObject { ["item"] = new JsonObject { ["id"] = Item.Id, ["name"] = Name }, ["action"] = Action, ["running"] = Running };
        if (Reason != null) o["reason"] = Reason;
        if (Note != null) o["note"] = Note;
        if (Display != null)
        {
            var d = new JsonObject { ["id"] = Display.Id, ["index"] = Display.Info.Index + 1, ["name"] = Display.Name, ["fallback"] = Fallback };
            if (Requested != null) d["requested"] = Requested;
            if (Missing) d["missing"] = true;
            o["display"] = d;
        }
        if (Rect is { } r) { o["rect"] = J.Rect(r); o["unit"] = WorkspaceApi.Unit; }
        if (Rect != null) o["clamped"] = Clamped;
        if (WhereText is { } w) o["where"] = w;
        return o;
    }
}

public sealed class WorkspacePlanResult
{
    public required Workspace Workspace { get; init; }
    public required List<WorkspacePlanEntry> Entries { get; init; }
    public required List<string> Needs { get; init; }

    public int Count(string action) => Entries.Count(e => e.Action == action);

    public List<string> MissingDisplays()
    {
        var o = new List<string>();
        foreach (var e in Entries) if (e.Fallback && e.Requested is { } r && !o.Contains(r)) o.Add(r);
        return o;
    }

    public JsonObject ToJson() => new()
    {
        ["workspace"] = WorkspaceApi.SummaryRef(Workspace),
        ["items"] = new JsonArray(Entries.Select(e => (JsonNode?)e.ToJson()).ToArray()),
        ["counts"] = new JsonObject { ["launch"] = Count("launch"), ["move"] = Count("move"), ["unchanged"] = Count("unchanged"), ["skip"] = Count("skip") },
        ["missingDisplays"] = J.Strings(MissingDisplays()),
        ["needs"] = J.Strings(Needs),
    };
}

public static class WorkspacePlanApi
{
    /// <summary>"Windows" here; the Mac module says "Mac". It only changes the note about an item for the other platform.</summary>
    public const string PlatformName = "Windows";

    public static WorkspacePlanResult Make(Workspace workspace, IReadOnlyList<WorkspaceDisplay> displays, IReadOnlyList<WindowFacts> windows, Func<string, bool?> programExists, IReadOnlyList<string> missingPermissions)
    {
        var candidates = workspace.Items.Select(i => WorkspaceApi.TargetHere(i) == null ? new WorkspaceItem() : i).ToList();
        var assigned = WorkspaceMatch.Assign(candidates, windows);
        var entries = new List<WorkspacePlanEntry>();
        for (var n = 0; n < workspace.Items.Count; n++)
        {
            var item = workspace.Items[n];
            var label = WorkspaceApi.Label(item);
            var e = new WorkspacePlanEntry { Index = n, Item = item, Name = label, Running = assigned[n] != null };
            if (WorkspaceApi.TargetHere(item) == null) { e.Reason = WorkspaceReason.NoTarget; e.Note = $"{label} has no {PlatformName} app"; }
            else if (assigned[n] != null)
            {
                if (item.Frame == null) { e.Action = "unchanged"; e.Reason = WorkspaceReason.NoPlaceSaved; e.Note = $"{label} has no saved place, so there is nothing to move"; }
                else e.Action = "move";
            }
            else if (!item.LaunchIfClosed) { e.Reason = WorkspaceReason.NotRunningLaunchOff; e.Note = $"{label} is not open"; }
            else if (programExists(item.Windows!.Exe!) == false) { e.Reason = WorkspaceReason.NotInstalled; e.Note = $"{label} is not installed"; }
            else e.Action = "launch";

            if ((e.Action == "launch" || e.Action == "move") && item.Frame != null)
            {
                if (displays.Count == 0) { e.Action = "skip"; e.Reason = WorkspaceReason.NoDisplays; e.Note = $"There are no displays to place {label} on"; }
                else if (WorkspaceApi.Resolved(item, displays) is { } r)
                {
                    e.Display = r.Display; e.Requested = r.Requested; e.Fallback = r.Fallback; e.Missing = r.Missing;
                    e.Rect = WorkspaceApi.PlacedRect(item, displays);
                    var c = WorkspaceLayout.Clamp(item.Frame);
                    e.Clamped = c.X != item.Frame.X || c.Y != item.Frame.Y || c.W != item.Frame.W || c.H != item.Frame.H;
                }
            }
            entries.Add(e);
        }
        var actionable = entries.Any(e => e.Action is "launch" or "move");
        return new WorkspacePlanResult { Workspace = workspace, Entries = entries, Needs = actionable ? missingPermissions.ToList() : new List<string>() };
    }
}

// ---- what a run reports

public static class WorkspaceRunResults
{
    public static JsonObject ItemJson(WorkspaceItem item, string name, WorkspaceRunItemResult r)
    {
        var o = new JsonObject { ["item"] = new JsonObject { ["id"] = item.Id, ["name"] = name }, ["outcome"] = r.Outcome };
        if (r.Note != null) o["note"] = r.Note;
        if (r.Reason != null) o["reason"] = r.Reason;
        if (r.WindowId != null) o["windowId"] = r.WindowId;
        if (r.DisplayId != null) o["display"] = r.DisplayId;
        if (r.Rect is { } f) o["frame"] = J.Rect(f);
        if (r.ErrorCode != null) o["errorCode"] = r.ErrorCode;
        return o;
    }

    public static Dictionary<string, int> Counts(IEnumerable<WorkspaceRunItemResult> results)
    {
        var c = new Dictionary<string, int>();
        foreach (var r in results) c[r.Outcome] = c.GetValueOrDefault(r.Outcome) + 1;
        return c;
    }

    /// <summary>ok, or partial when an item failed or was skipped for a problem (not installed, full screen, an elevated window, no displays).</summary>
    public static string Status(IEnumerable<WorkspaceRunItemResult> results) =>
        results.Any(r => r.Outcome == "failed" || (r.Outcome == "skipped" && WorkspaceReason.Problems.Contains(r.Reason ?? ""))) ? "partial" : "ok";

    /// <summary>"Launched 1, moved 2, skipped 1: Foo has no Windows app". Zero counts are left out; at most two notes are given.</summary>
    public static string Summary(IReadOnlyList<WorkspaceRunItemResult> results)
    {
        if (results.Count == 0) return "Nothing to do";
        var c = Counts(results);
        var parts = new List<string>();
        foreach (var key in new[] { "launched", "moved", "unchanged", "skipped", "failed", "stopped" })
            if (c.TryGetValue(key, out var n) && n > 0) parts.Add($"{key} {n}");
        var line = string.Join(", ", parts);
        line = line.Length == 0 ? line : char.ToUpperInvariant(line[0]) + line[1..];
        var notes = results.Where(r => (r.Outcome == "skipped" || r.Outcome == "failed") && !string.IsNullOrEmpty(r.Note)).Select(r => r.Note!).ToList();
        if (notes.Count > 0) line += ": " + string.Join("; ", notes.Take(2)) + (notes.Count > 2 ? $" and {notes.Count - 2} more" : "");
        return line;
    }

    /// <summary>The job's result once every item has an outcome.</summary>
    public static JsonObject Result(JsonArray items, IReadOnlyList<WorkspaceRunItemResult> results)
    {
        var counts = new JsonObject();
        foreach (var kv in Counts(results)) counts[kv.Key] = kv.Value;
        return new JsonObject { ["status"] = Status(results), ["counts"] = counts, ["items"] = items, ["summary"] = Summary(results) };
    }
}
