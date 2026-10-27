using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// Pure selection logic of the windows area: display ids and refs, window ids, the target of a window action. No system calls, so it is tested.
// A port of Sources/RemapperCore/AutomationV2/Modules/Windows/WindowTargeting.swift: same rules, same messages, same details.

public static class DisplayIds
{
    /// <summary>The Windows id: <c>d-</c> and 12 lower-case hex digits of the SHA-256 of the monitor's device path. It survives reboots and re-plugging.</summary>
    public static string Windows(string devicePath)
    {
        var hash = SHA256.HashData(Encoding.UTF8.GetBytes(devicePath ?? ""));
        return "d-" + Convert.ToHexString(hash, 0, 6).ToLowerInvariant();
    }

    /// <summary>The Mac id: the CGDisplay UUID in lower case.</summary>
    public static string Mac(string uuid) => uuid.Trim().ToLowerInvariant();
}

public static class WindowIds
{
    /// <summary><c>w4182</c> and <c>4182</c> both mean window 4182. Null when the text is not an id.</summary>
    public static string? Normalise(string text)
    {
        var t = text.Trim().ToLowerInvariant();
        if (t.StartsWith('w')) t = t[1..];
        if (t.Length == 0 || t.Length > 18 || !t.All(c => c is >= '0' and <= '9')) return null;
        return "w" + long.Parse(t, System.Globalization.CultureInfo.InvariantCulture);
    }
}

/// <summary>A display with the number the module gives it: left to right, then top to bottom (1-based, for people; not stable).</summary>
public sealed record NumberedDisplay(int Index, DisplayRecord Record)
{
    public string Id => Record.Id;
}

public static class DisplayCatalog
{
    public static List<NumberedDisplay> Number(IEnumerable<DisplayRecord> list) =>
        list.OrderBy(d => d.Frame.X).ThenBy(d => d.Frame.Y).ThenBy(d => d.Id, StringComparer.Ordinal)
            .Select((d, i) => new NumberedDisplay(i + 1, d)).ToList();

    /// <summary>The display holding most of a rectangle, or the nearest one when none overlaps; null when there are no displays.</summary>
    public static NumberedDisplay? Holding(WRect frame, IReadOnlyList<NumberedDisplay> displays)
    {
        NumberedDisplay? best = null; var bestArea = -1.0;
        foreach (var d in displays)
        {
            var a = frame.IntersectionArea(d.Record.Frame);
            if (a > bestArea) { best = d; bestArea = a; }
        }
        if (bestArea <= 0)
        {
            double cx = frame.X + frame.W / 2, cy = frame.Y + frame.H / 2;
            double Dist(WRect f) { var dx = cx - (f.X + f.W / 2); var dy = cy - (f.Y + f.H / 2); return dx * dx + dy * dy; }
            NumberedDisplay? nearest = null;
            foreach (var d in displays) if (nearest == null || Dist(d.Record.Frame) < Dist(nearest.Record.Frame)) nearest = d;
            return nearest;
        }
        return best;
    }

    /// <summary>A display ref: <c>main</c>, <c>primary</c>, a 1-based index, an id, or a name (the one lookup rule). Throws <see cref="ApiFailure"/>.</summary>
    public static (NumberedDisplay Display, string? Matched) Resolve(string reference, IReadOnlyList<NumberedDisplay> displays, bool fuzzy = false, bool exact = false)
    {
        var text = reference.Trim();
        if (text.Length == 0) throw Failure.Invalid("Give a display: main, a number, its id or its name.", "empty-ref", member: "display").Throw();
        var lower = text.ToLowerInvariant();
        if (lower is "main" or "primary")
        {
            var d = displays.FirstOrDefault(x => x.Record.Main) ?? displays.FirstOrDefault();
            if (d == null) throw Failure.NotFound("display", reference).Throw();
            return (d, null);
        }
        // An exact id or name beats a number (a monitor can be called "2").
        ApiFailure? failure = null;
        try
        {
            var m = Ref.Resolve(displays, text, "display", d => d.Id, d => d.Record.Name, fuzzy, exact);
            return (m.Item, m.HowName);
        }
        catch (ApiFailure f) { failure = f; }
        if (int.TryParse(text, System.Globalization.NumberStyles.Integer, System.Globalization.CultureInfo.InvariantCulture, out var n))
        {
            var d = displays.FirstOrDefault(x => x.Index == n);
            if (d == null)
                throw new Failure(ErrorCode.NotFound, $"There is no display {n}. There are {displays.Count}.", new JsonObject { ["kind"] = "display", ["ref"] = reference }, "perch display list shows them.").Throw();
            return (d, null);
        }
        throw failure!;
    }
}

/// <summary><c>target</c> of a window action: <c>window</c> beats <c>app</c>; else <c>app</c> (narrowed by <c>title</c>); else <c>display</c>; else the front window.</summary>
public sealed record TargetSpec(string? Window = null, string? App = null, string? Title = null, string? Display = null)
{
    public static readonly string[] Members = { "window", "app", "title", "display" };
    public bool IsEmpty => Window == null && App == null && Title == null && Display == null;

    private string? Get(string key) => key switch { "window" => Window, "app" => App, "title" => Title, _ => Display };
    private TargetSpec With(string key, string v) => key switch { "window" => this with { Window = v }, "app" => this with { App = v }, "title" => this with { Title = v }, _ => this with { Display = v } };

    /// <summary>From the body's <c>target</c> object and the query (<c>app</c>, <c>window</c>, <c>title</c>, <c>display</c>, what the CLI sends); a body member wins over the query.</summary>
    public static TargetSpec Parse(JsonObject body, IReadOnlyDictionary<string, string> query)
    {
        var spec = new TargetSpec();
        if (body["target"] is { } t)
        {
            if (t is not JsonObject o) throw Failure.Invalid("target must be an object: {window, app, title, display}.", "wrong-type", member: "target").Throw();
            foreach (var key in o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal))
                if (!Members.Contains(key)) throw Failure.Invalid($"target has no member \"{key}\". It takes window, app, title and display.", "unknown-member", member: "target." + key).Throw();
            foreach (var kv in o)
            {
                string? s = null;
                if (kv.Value is JsonValue v) { if (v.TryGetValue<string>(out var str)) s = str; else if (v.TryGetValue<double>(out var d)) s = ((long)d).ToString(System.Globalization.CultureInfo.InvariantCulture); }
                if (s == null) throw Failure.Invalid($"target.{kv.Key} must be text.", "wrong-type", member: "target." + kv.Key).Throw();
                if (string.IsNullOrWhiteSpace(s)) throw Failure.Invalid($"target.{kv.Key} is empty.", "empty-ref", member: "target." + kv.Key).Throw();
                spec = spec.With(kv.Key, s);
            }
        }
        foreach (var key in Members)
            if (spec.Get(key) == null && query.TryGetValue(key, out var s))
            {
                if (string.IsNullOrWhiteSpace(s)) throw Failure.Invalid($"{key} is empty.", "empty-ref", member: key).Throw();
                spec = spec.With(key, s);
            }
        return spec;
    }
}

/// <summary>The window chosen for a request and how it was found: <c>front</c>, <c>window</c>, <c>title</c>, <c>app-front</c>, <c>app-title</c>, <c>display-front</c>.</summary>
public sealed record ResolvedWindow(WindowRecord Window, string Matched);

public static class WindowTargeting
{
    /// <summary>Pick the window a request is about. <paramref name="windows"/> is front to back. Throws <see cref="ApiFailure"/>.</summary>
    public static ResolvedWindow Resolve(TargetSpec target, IReadOnlyList<WindowRecord> windows, IReadOnlyList<NumberedDisplay> displays, string? frontId, bool fuzzy = false, bool exact = false)
    {
        string? DisplayId(WindowRecord w) => DisplayCatalog.Holding(w.Frame, displays)?.Id;
        string Describe(WindowRecord w) => w.Title.Length == 0 ? w.AppName : $"{w.AppName}: {w.Title}";
        var ordinary = windows.Where(w => w.Ordinary).ToList();

        // A window id, or text that is not an id (which then means a title).
        var title = target.Title;
        if (target.Window is { } wref)
        {
            if (WindowIds.Normalise(wref) is { } id)
            {
                var w = windows.FirstOrDefault(x => x.Id == id);
                if (w == null)
                    throw new Failure(ErrorCode.NotFound, $"There is no window {id}.", new JsonObject { ["kind"] = "window", ["ref"] = wref }, "Window ids last only while the window exists. perch window list shows them.").Throw();
                return new ResolvedWindow(w, "window");
            }
            title ??= wref;
        }

        // Narrow by app, then title, then display.
        var pool = ordinary;
        var matchedBy = "front";
        if (target.App is { } app)
        {
            var apps = new Dictionary<string, WindowRecord>();
            foreach (var w in ordinary) apps.TryAdd(w.AppKey, w);
            var m = Ref.Resolve(apps.Values.ToList(), app, "app", w => w.AppKey, w => w.AppName, fuzzy, exact);
            pool = ordinary.Where(w => w.AppKey == m.Item.AppKey).ToList();
            matchedBy = "app-front";
        }
        if (target.Display is { } display)
        {
            var (d, _) = DisplayCatalog.Resolve(display, displays, fuzzy, exact);
            pool = pool.Where(w => DisplayId(w) == d.Id).ToList();
            if (target.App == null && title == null) matchedBy = "display-front";
        }
        if (title != null)
        {
            var needle = title.Trim();
            pool = pool.Where(w => w.Title.Trim().Contains(needle, StringComparison.OrdinalIgnoreCase)).ToList();
            if (pool.Count == 0)
            {
                var who = target.App != null ? $"{target.App} window" : "window";
                throw new Failure(ErrorCode.NotFound, $"No {who} has a title containing \"{title}\".", new JsonObject { ["kind"] = "window", ["ref"] = title },
                    target.Window != null ? "That is not a window id (w123), so it was read as part of a title." : null).Throw();
            }
            if (pool.Count > 1)
            {
                var candidates = new JsonArray(pool.Take(10).Select(w => (JsonNode?)new JsonObject { ["id"] = w.Id, ["name"] = Describe(w) }).ToArray());
                throw new Failure(ErrorCode.Ambiguous, $"More than one window has a title containing \"{title}\".",
                    new JsonObject { ["kind"] = "window", ["ref"] = title, ["candidates"] = candidates }, "Use the window id (perch window list), or more of the title.").Throw();
            }
            return new ResolvedWindow(pool[0], target.App != null ? "app-title" : "title");
        }

        if (target.App != null || target.Display != null)
        {
            // The frontmost of what is left: one that is showing before one that is minimised.
            var w = pool.FirstOrDefault(x => !x.Minimised) ?? pool.FirstOrDefault();
            if (w == null)
            {
                var what = target.App != null ? $"{target.App} has no window" : "There is no window";
                var message = target.App != null ? $"{what}{(target.Display != null ? " on that display" : "")}." : $"{what} on that display.";
                throw new Failure(ErrorCode.NotFound, message, new JsonObject { ["kind"] = "window", ["ref"] = target.App ?? target.Display ?? "" }).Throw();
            }
            return new ResolvedWindow(w, matchedBy);
        }

        var front = frontId == null ? null : windows.FirstOrDefault(x => x.Id == frontId);
        if (front == null)
            throw new Failure(ErrorCode.NotFound, "There is no front window to act on.", new JsonObject { ["kind"] = "window", ["ref"] = "front" }, "Name one with --app, --window or --display.").Throw();
        return new ResolvedWindow(front, "front");
    }
}
