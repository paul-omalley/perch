using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Adding and changing one app of a workspace from what a script sends. Strict (a wrong type or an out of range value is an error, nothing is clamped); the app's own tolerant
// decoder is for files, not for typed requests. No system calls. Mirrors WorkspaceItemEdits.swift.

public sealed class WorkspaceItemFields
{
    public string? App { get; set; }
    public string? Window { get; set; }
    public string? Display { get; set; }
    public string? Layout { get; set; }
    public FrameFraction? Frame { get; set; }
    public bool TitleGiven { get; set; }
    public string? TitleContains { get; set; }
    public bool? LaunchIfClosed { get; set; }
    public double? LaunchTimeoutSeconds { get; set; }
    public bool? Minimised { get; set; }
    public string? AppName { get; set; }

    public bool IsEmpty => App == null && Window == null && Display == null && Layout == null && Frame == null && !TitleGiven && LaunchIfClosed == null && LaunchTimeoutSeconds == null && Minimised == null && AppName == null;
}

public static class WorkspaceItemEdits
{
    private static Failure Wrong(string member, string want) => Failure.Invalid($"{member} must be {want}.", "wrong-type", member: member);

    /// <summary>Read the members of POST .../items and PATCH .../items/{item}. Throws the failure.</summary>
    public static WorkspaceItemFields Parse(JsonObject body, bool adding)
    {
        var f = new WorkspaceItemFields();
        if (body.ContainsKey("app")) f.App = J.Str(body["app"]) ?? throw Wrong("app", "text").Throw();
        if (body.ContainsKey("window")) f.Window = J.Str(body["window"]) ?? throw Wrong("window", "text").Throw();
        if (body.ContainsKey("display")) f.Display = J.Str(body["display"]) ?? throw Wrong("display", "text").Throw();
        if (body.ContainsKey("layout")) f.Layout = J.Str(body["layout"]) ?? throw Wrong("layout", "text").Throw();
        if (body.ContainsKey("frame") && body["frame"] != null) f.Frame = WorkspaceFrames.Parse(body["frame"]!);
        else if (body.ContainsKey("frame")) throw WorkspaceFramesBad().Throw();
        if (body.ContainsKey("titleContains"))
        {
            var v = body["titleContains"];
            if (v == null) { f.TitleGiven = true; f.TitleContains = null; }
            else if (J.Str(v) is { } s) { f.TitleGiven = true; var t = s.Trim(); f.TitleContains = t.Length == 0 ? null : t; }
            else throw Wrong("titleContains", "text or null").Throw();
        }
        if (body.ContainsKey("launchIfClosed")) f.LaunchIfClosed = J.Bool(body["launchIfClosed"]) ?? throw Wrong("launchIfClosed", "true or false").Throw();
        if (body.ContainsKey("minimised")) f.Minimised = J.Bool(body["minimised"]) ?? throw Wrong("minimised", "true or false").Throw();
        if (body.ContainsKey("launchTimeoutSeconds"))
        {
            if (J.Num(body["launchTimeoutSeconds"]) is not { } n || !double.IsFinite(n)) throw Wrong("launchTimeoutSeconds", "a number").Throw();
            if (!(n >= 1 && n <= 120))
                throw Failure.Validation("launchTimeoutSeconds must be from 1 to 120.", Failure.Problem("launchTimeoutSeconds", "out-of-range", "Must be from 1 to 120 seconds.", null, 1, 120)).Throw();
            f.LaunchTimeoutSeconds = n;
        }
        if (body.ContainsKey("appName"))
        {
            var s = J.Str(body["appName"]) ?? throw Wrong("appName", "text").Throw();
            var t = s.Trim();
            if (t.Length == 0) throw Failure.Validation("The app's name cannot be empty.", Failure.Problem("appName", "empty", "Give the app a name.")).Throw();
            f.AppName = t;
        }
        if (f.Layout != null && f.Frame != null) throw Failure.Invalid("Give a layout or a frame, not both.", "conflicting-members", member: "frame").Throw();
        if (adding && f.App == null && f.Window == null) throw Failure.Invalid("Say which app: app (a program path or the name of an open app) or window (an id from capture).", "missing-member", member: "app").Throw();
        if (adding && f.App != null && f.Window != null) throw Failure.Invalid("Give app or window, not both.", "conflicting-members", member: "window").Throw();
        if (!adding && f.IsEmpty)
            throw Failure.Invalid("There is nothing to change.", "empty-patch", hint: "Give at least one of display, layout, frame, titleContains, launchIfClosed, launchTimeoutSeconds, minimised, appName.").Throw();
        return f;
    }

    private static Failure WorkspaceFramesBad() =>
        Failure.Validation("The frame must be {x, y, w, h} or the text x,y,w,h.", Failure.Problem("frame", "bad-frame", "The frame must be {x, y, w, h} or the text x,y,w,h."))
            with { Hint = "A frame is fractions of the display: x, y, w and h, for example 0, 0, 0.5, 1." };

    /// <summary>A copy of the item with the given fields applied: place first (a layout or frame; a display with no place yet fills it), then the rest. Throws the failure.</summary>
    public static WorkspaceItem Apply(WorkspaceItemFields f, WorkspaceItem item, IReadOnlyList<WorkspaceDisplay> displays)
    {
        var o = item.Clone();
        var frame = f.Frame;
        var clearFrame = false;
        if (f.Layout is { } name)
        {
            var l = WorkspaceLayouts.Named(name)
                ?? throw Failure.Validation($"\"{name}\" is not a layout.", Failure.Problem("layout", "not-allowed", "Not a layout name.", J.Strings(WorkspaceLayouts.Names))).Throw();
            if (l.Frame is { } lf) frame = lf.Clone(); else clearFrame = true;
        }
        if (f.Display is { } text)
        {
            var d = WorkspaceDisplayRefs.Resolve(text, displays);
            o.Display = WorkspaceDisplayRefs.RefFor(d);
            if (frame == null && !clearFrame && o.Frame == null) frame = WorkspaceLayouts.All[0].Frame!.Clone();
        }
        if (clearFrame) o.Frame = null; else if (frame != null) o.Frame = frame;
        if (f.TitleGiven) o.TitleContains = f.TitleContains;
        if (f.LaunchIfClosed is { } b) o.LaunchIfClosed = b;
        if (f.LaunchTimeoutSeconds is { } t) o.LaunchTimeoutSeconds = t;
        if (f.Minimised is { } m) o.Minimised = m;
        if (f.AppName is { } n) o.AppName = n;
        return o;
    }

    /// <summary>A new item for an app a person named.</summary>
    public static WorkspaceItem NewItem(WorkspaceAppInfo app, Func<string> makeId) => new()
    {
        Id = makeId(), AppName = app.Name, Windows = new WindowsTarget { Exe = app.Exe }, LaunchIfClosed = true, LaunchTimeoutSeconds = WorkspaceItem.DefaultTimeoutSeconds,
    };

    /// <summary>The items with one moved to a 1-based position. Null when the position is outside the list.</summary>
    public static List<WorkspaceItem>? Move(IReadOnlyList<WorkspaceItem> items, string id, int to)
    {
        var from = items.ToList().FindIndex(i => i.Id == id);
        if (to < 1 || to > items.Count || from < 0) return null;
        var list = items.Select(i => i.Clone()).ToList();
        var item = list[from];
        list.RemoveAt(from);
        list.Insert(to - 1, item);
        return list;
    }

    /// <summary>The 1-based position of an item.</summary>
    public static int? Position(string id, IReadOnlyList<WorkspaceItem> items)
    {
        for (var i = 0; i < items.Count; i++) if (items[i].Id == id) return i + 1;
        return null;
    }
}

public static class WorkspaceChangeEvents
{
    public sealed record Change(string Action, string Id, string Name);

    /// <summary>
    /// What changed between two lists of workspaces, as workspace.changed events: create, delete, rename (only the name differs), update (anything else differs) and reorder
    /// (the same workspaces in another order). Used for edits made in the app, by sync or by Undo; edits made through the API publish their own event.
    /// </summary>
    public static List<Change> Diff(IReadOnlyList<Workspace> old, IReadOnlyList<Workspace> now)
    {
        var o = new List<Change>();
        var oldById = new Dictionary<string, Workspace>();
        foreach (var w in old) oldById.TryAdd(w.Id, w);
        var newIds = now.Select(w => w.Id).ToHashSet();
        foreach (var w in now)
        {
            if (!oldById.TryGetValue(w.Id, out var before)) { o.Add(new Change("create", w.Id, w.Name)); continue; }
            if (WorkspaceApi.Same(before, w)) continue;
            var renamedOnly = before.Clone(); renamedOnly.Name = w.Name;
            o.Add(new Change(WorkspaceApi.Same(renamedOnly, w) ? "rename" : "update", w.Id, w.Name));
        }
        foreach (var w in old) if (!newIds.Contains(w.Id)) o.Add(new Change("delete", w.Id, w.Name));
        if (o.Count == 0)
        {
            var a = old.Select(w => w.Id).ToList(); var b = now.Select(w => w.Id).ToList();
            if (!a.SequenceEqual(b) && a.ToHashSet().SetEquals(b))
                for (var i = 0; i < b.Count && i < a.Count; i++)
                    if (a[i] != b[i]) { o.Add(new Change("reorder", now[i].Id, now[i].Name)); break; }
        }
        return o;
    }
}
