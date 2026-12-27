using System.Text.Json.Nodes;
using Perch.Core.Actions;
using Perch.Core.Catalog;

namespace Perch.Pointer.Core.V2;

// The action descriptors (contract section 9, "Actions"), built from the catalogue this app already has, plus what is true of each action on each
// platform. The tables are copied from the Mac's ActionTable (WindowsActions.swift): the conformance cases and the unit tests check the same ids.

public sealed record ActionInfo(string Id, string Title, string Category, bool Runnable, string? NotRunnableReason, bool Targetable, bool MacAvailable, bool WindowsAvailable,
    string? WindowsReason, IReadOnlyList<string> Needs, IReadOnlyList<JsonObject> Parameters, string? Cli, string? Layout)
{
    public bool Available(string platform) => platform == "windows" ? WindowsAvailable : MacAvailable;

    public JsonObject ToJson()
    {
        var o = new JsonObject
        {
            ["id"] = Id, ["title"] = Title, ["category"] = Category, ["runnable"] = Runnable, ["targetable"] = Targetable, ["tier"] = "guarded",
            ["platforms"] = new JsonObject { ["mac"] = MacAvailable, ["windows"] = WindowsAvailable },
            ["parameters"] = new JsonArray(Parameters.Select(p => (JsonNode?)p.DeepClone()).ToArray()),
        };
        if (NotRunnableReason != null) o["notRunnableReason"] = NotRunnableReason;
        if (Needs.Count > 0) o["needs"] = new JsonArray(Needs.Select(n => (JsonNode?)JsonValue.Create(n)).ToArray());
        if (Targetable) o["target"] = new JsonObject { ["members"] = new JsonArray(TargetSpec.Members.Select(m => (JsonNode?)JsonValue.Create(m)).ToArray()) };
        if (Cli != null) o["cli"] = Cli;
        if (WindowsReason != null && !WindowsAvailable) o["windowsReason"] = WindowsReason;
        return o;
    }
}

public static class ActionTable
{
    /// <summary>The catalogue ids that put a window at a named layout (so they take a target), and the layout each does.</summary>
    public static readonly IReadOnlyDictionary<string, string> LayoutByAction = new Dictionary<string, string>
    {
        ["snapLeft"] = "leftHalf", ["snapRight"] = "rightHalf", ["snapTop"] = "topHalf", ["snapBottom"] = "bottomHalf", ["centreHalf"] = "centreHalf",
        ["topLeft"] = "topLeft", ["topRight"] = "topRight", ["bottomLeft"] = "bottomLeft", ["bottomRight"] = "bottomRight",
        ["firstThird"] = "firstThird", ["centreThird"] = "centreThird", ["lastThird"] = "lastThird",
        ["firstTwoThirds"] = "firstTwoThirds", ["centreTwoThirds"] = "centreTwoThirds", ["lastTwoThirds"] = "lastTwoThirds",
        ["maximise"] = "maximise", ["almostMaximise"] = "almostMaximise", ["maximiseHeight"] = "maximiseHeight", ["centreWindow"] = "centre",
        ["makeSmaller"] = "makeSmaller", ["makeLarger"] = "makeLarger", ["moveLeft"] = "moveLeft", ["moveRight"] = "moveRight", ["moveUp"] = "moveUp", ["moveDown"] = "moveDown",
        ["nextDisplay"] = "nextDisplay", ["previousDisplay"] = "previousDisplay", ["restoreWindow"] = "restoreWindow",
    };

    public const string Minimise = "minimise", TogglePin = "toggleAlwaysOnTop";

    /// <summary>What Windows cannot do, and why (the catalogue entries <c>WindowsTable</c> marks unavailable).</summary>
    public static readonly IReadOnlyDictionary<string, string> WindowsReasons = new Dictionary<string, string>
    {
        ["appExpose"] = "Windows has no App Exposé equivalent",
        ["nextWindow"] = "Windows has no next-window-of-this-app key",
        ["previousWindow"] = "Windows has no previous-window-of-this-app key",
        ["hideApp"] = "Windows cannot hide an app",
        ["hideOthers"] = "Windows cannot hide other apps",
        ["toggleDock"] = "No equivalent of hiding the Dock",
        ["lookUp"] = "No equivalent of Look Up",
        ["screenshotTimer"] = "The Snipping Tool delay needs its own window",
    };

    private static readonly HashSet<string> HeldButton = new() { "highlighter", "slowPointer", "scrollMode", "gesture", "press", "pushToTalk", "pushToMute", "ring", "haptic" };

    /// <summary>The readable CLI spelling of the actions that have one (contract section 9, "Readable aliases").</summary>
    public static readonly IReadOnlyDictionary<string, string> Cli = new Dictionary<string, string>
    {
        ["snapLeft"] = "window snap left", ["snapRight"] = "window snap right", ["snapTop"] = "window snap top", ["snapBottom"] = "window snap bottom",
        ["firstThird"] = "window snap first-third", ["centreThird"] = "window snap centre-third", ["lastThird"] = "window snap last-third",
        ["firstTwoThirds"] = "window snap first-two-thirds", ["centreTwoThirds"] = "window snap centre-two-thirds", ["lastTwoThirds"] = "window snap last-two-thirds",
        ["topLeft"] = "window snap top-left", ["topRight"] = "window snap top-right", ["bottomLeft"] = "window snap bottom-left", ["bottomRight"] = "window snap bottom-right",
        ["centreHalf"] = "window snap centre-half",
        ["moveLeft"] = "window move left", ["moveRight"] = "window move right", ["moveUp"] = "window move up", ["moveDown"] = "window move down",
        ["makeSmaller"] = "window resize smaller", ["makeLarger"] = "window resize larger",
        ["maximise"] = "window maximise", ["almostMaximise"] = "window almost-maximise", ["maximiseHeight"] = "window maximise-height", ["centreWindow"] = "window centre",
        ["restoreWindow"] = "window restore", ["nextDisplay"] = "window next-display", ["previousDisplay"] = "window previous-display",
        ["minimise"] = "window minimise", ["toggleAlwaysOnTop"] = "window pin",
    };

    private static JsonObject P(string name, string type, bool required = false, string[]? allowed = null)
    {
        var o = new JsonObject { ["name"] = name, ["type"] = type, ["required"] = required };
        if (allowed != null) o["enum"] = new JsonArray(allowed.Select(a => (JsonNode?)JsonValue.Create(a)).ToArray());
        return o;
    }

    public static List<JsonObject> Parameters(string id) => id switch
    {
        "highlighter" or "slowPointer" or "scrollMode" => new() { P("mode", "string", allowed: new[] { "hold", "toggle" }) },
        "gesture" => new() { P("swipes", "object", true) },
        "press" => new() { P("short", "object", true), P("long", "object", true) },
        "ring" => new() { P("slots", "array", true) },
        "haptic" => new() { P("pattern", "string", true) },
        "shortcut" => new() { P("keyCode", "integer", true), P("modifiers", "array", allowed: new[] { "control", "option", "command", "shift" }) },
        "launch" => new() { P("target", "string", true) },
        "shell" => new() { P("command", "string", true) },
        "text" => new() { P("text", "string", true) },
        "macro" => new() { P("macro", "string", true) },
        _ => new(),
    };

    public static IReadOnlyList<string> CategoryNames { get; } = Enum.GetValues<CatalogCategory>().Select(c => c.ToString().ToLowerInvariant()).ToArray();

    /// <summary>Everything in the catalogue, in catalogue order.</summary>
    public static List<ActionInfo> All() => ActionCatalog.Entries.Select(entry =>
    {
        var id = entry.Id;
        var runnable = entry.Spec != null;
        string? reason = null;
        if (!runnable) reason = id == "macro" ? "use-macro-run" : HeldButton.Contains(id) ? "needs-held-button" : "needs-parameter";
        LayoutByAction.TryGetValue(id, out var layout);
        var targetable = layout != null || id == Minimise || id == TogglePin;
        var needs = new List<string>();
        if (layout != null || id == Minimise) needs = new() { "accessibility", "unelevated-window" };
        if (id == TogglePin) needs = new() { "screen-recording" };
        WindowsReasons.TryGetValue(id, out var wr);
        Cli.TryGetValue(id, out var cli);
        return new ActionInfo(id, entry.Title, entry.Category.ToString().ToLowerInvariant(), runnable, reason, targetable, true, wr == null, wr, needs,
            runnable ? new List<JsonObject>() : Parameters(id), cli, layout);
    }).ToList();
}

/// <summary>The names <c>place</c> and <c>layouts</c> accept for a layout: the layout name, the catalogue action id, or the kebab-case words.</summary>
public static class LayoutNames
{
    public static readonly IReadOnlyList<string> All = new[]
    {
        "leftHalf", "rightHalf", "centreHalf", "topHalf", "bottomHalf", "topLeft", "topRight", "bottomLeft", "bottomRight",
        "firstThird", "centreThird", "lastThird", "firstTwoThirds", "centreTwoThirds", "lastTwoThirds",
        "maximise", "almostMaximise", "maximiseHeight", "centre", "makeSmaller", "makeLarger", "moveLeft", "moveRight", "moveUp", "moveDown",
        "nextDisplay", "previousDisplay", "restoreWindow",
    };

    /// <summary>Layouts whose rectangle depends on where the window is now (or which window it is).</summary>
    public static readonly IReadOnlySet<string> Relative = new HashSet<string> { "maximiseHeight", "centre", "makeSmaller", "makeLarger", "moveLeft", "moveRight", "moveUp", "moveDown", "nextDisplay", "previousDisplay", "restoreWindow" };

    public static string Kebab(string name)
    {
        var sb = new System.Text.StringBuilder();
        foreach (var ch in name) { if (char.IsUpper(ch)) sb.Append('-').Append(char.ToLowerInvariant(ch)); else sb.Append(ch); }
        return sb.ToString();
    }

    public static string? Normalise(string text)
    {
        var t = text.Trim();
        var hit = All.FirstOrDefault(n => string.Equals(n, t, StringComparison.OrdinalIgnoreCase));
        if (hit != null) return hit;
        var action = ActionTable.LayoutByAction.FirstOrDefault(kv => string.Equals(kv.Key, t, StringComparison.OrdinalIgnoreCase));
        if (action.Key != null) return action.Value;
        var folded = t.ToLowerInvariant();
        return All.FirstOrDefault(n => Kebab(n) == folded);
    }

    public static string? ActionFor(string layout) => ActionTable.LayoutByAction.FirstOrDefault(kv => kv.Value == layout).Key;

    public static bool TryLayout(string name, out WindowLayout layout)
    {
        // The enum names are the same words with a capital first letter.
        return Enum.TryParse(name.Length == 0 ? name : char.ToUpperInvariant(name[0]) + name[1..], out layout);
    }
}

/// <summary>The geometry of the named layouts, from the same pure code the layout actions use (<c>WindowLayouts.Target</c>), in <see cref="WRect"/>s.</summary>
public static class LayoutMath
{
    private static LayoutRect L(WRect r) => new(r.X, r.Y, r.W, r.H);
    private static WRect W(LayoutRect r) => new(r.X, r.Y, r.Width, r.Height);

    /// <summary>The frame a layout gives a window now at <paramref name="current"/>, in a display's usable area; null for the layouts with no fixed place.</summary>
    public static WRect? Target(string layout, WRect area, WRect current)
    {
        if (!LayoutNames.TryLayout(layout, out var l)) return null;
        return WindowLayouts.Target(l, L(area), L(current)) is { } r ? W(r) : null;
    }

    /// <summary>A window moved from one display's usable area to another's: the same relative place and size, kept inside the new area.</summary>
    public static WRect Moved(WRect frame, WRect from, WRect to)
    {
        if (!(from.W > 0 && from.H > 0)) return frame;
        double rx = (frame.X - from.X) / from.W, ry = (frame.Y - from.Y) / from.H;
        var w = Math.Min(frame.W / from.W * to.W, to.W); var h = Math.Min(frame.H / from.H * to.H, to.H);
        var x = Math.Max(to.X, Math.Min(to.X + rx * to.W, to.X + to.W - w)); var y = Math.Max(to.Y, Math.Min(to.Y + ry * to.H, to.Y + to.H - h));
        return new WRect(x, y, w, h);
    }
}
