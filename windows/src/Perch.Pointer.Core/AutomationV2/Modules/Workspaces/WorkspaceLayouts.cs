using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

// The named places on a display that the API accepts (--layout left-half), how a frame reads in words, how a person names a display, and how a frame is checked. The same table
// and rules are in the Mac module (WorkspaceLayouts.swift); the conformance cases pin both. No system calls.

/// <summary>Small typed readers over <see cref="JsonNode"/>, matching the Mac's JSONValue accessors (a number is not a string, a whole number is an int).</summary>
internal static class J
{
    public static string? Str(JsonNode? n) => n is JsonValue v && v.GetValueKind() == JsonValueKind.String ? v.GetValue<string>() : null;
    public static bool? Bool(JsonNode? n) => n is JsonValue v && v.GetValueKind() is JsonValueKind.True or JsonValueKind.False ? v.GetValueKind() == JsonValueKind.True : null;
    public static double? Num(JsonNode? n) =>
        n is JsonValue v && v.GetValueKind() == JsonValueKind.Number && double.TryParse(v.ToJsonString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : null;
    public static int? Int(JsonNode? n) => Num(n) is { } d && d == Math.Floor(d) && Math.Abs(d) < 9e15 ? (int)d : null;
    public static JsonObject? Obj(JsonNode? n) => n as JsonObject;
    public static JsonArray? Arr(JsonNode? n) => n as JsonArray;
    public static bool IsNull(JsonNode? n) => n == null;
    /// <summary>The member of an object, or null (also null for a JSON null).</summary>
    public static JsonNode? Get(JsonObject o, string key) => o.TryGetPropertyValue(key, out var v) ? v : null;
    public static bool Has(JsonObject o, string key) => o.ContainsKey(key);
    public static JsonArray Strings(IEnumerable<string> items) => new(items.Select(s => (JsonNode?)JsonValue.Create(s)).ToArray());
    public static JsonObject Rect(RectD r) => new() { ["x"] = r.X, ["y"] = r.Y, ["w"] = r.Width, ["h"] = r.Height };
    public static JsonObject FrameJson(FrameFraction f) => new() { ["x"] = f.X, ["y"] = f.Y, ["w"] = f.W, ["h"] = f.H };
    /// <summary>A whole number of percent, halves rounded away from zero (as the Mac does).</summary>
    public static int Percent(double v) => (int)Math.Round(v * 100, MidpointRounding.AwayFromZero);
    public static double Round4(double v) => Math.Round(v * 10000, MidpointRounding.AwayFromZero) / 10000;
}

public sealed record WorkspaceLayout_(string Name, string Title, FrameFraction? Frame);

public static class WorkspaceLayouts
{
    private static FrameFraction F(double x, double y, double w, double h) => new(x, y, w, h);

    public static readonly IReadOnlyList<WorkspaceLayout_> All = new[]
    {
        new WorkspaceLayout_("whole-display", "Whole display", F(0, 0, 1, 1)),
        new WorkspaceLayout_("left-half", "Left half", F(0, 0, 0.5, 1)),
        new WorkspaceLayout_("right-half", "Right half", F(0.5, 0, 0.5, 1)),
        new WorkspaceLayout_("top-half", "Top half", F(0, 0, 1, 0.5)),
        new WorkspaceLayout_("bottom-half", "Bottom half", F(0, 0.5, 1, 0.5)),
        new WorkspaceLayout_("centre-half", "Centre half", F(0.25, 0, 0.5, 1)),
        new WorkspaceLayout_("first-third", "First third", F(0, 0, 0.3333, 1)),
        new WorkspaceLayout_("centre-third", "Middle third", F(0.3333, 0, 0.3333, 1)),
        new WorkspaceLayout_("last-third", "Last third", F(0.6667, 0, 0.3333, 1)),
        new WorkspaceLayout_("first-two-thirds", "First two thirds", F(0, 0, 0.6667, 1)),
        new WorkspaceLayout_("last-two-thirds", "Last two thirds", F(0.3333, 0, 0.6667, 1)),
        new WorkspaceLayout_("top-left", "Top left quarter", F(0, 0, 0.5, 0.5)),
        new WorkspaceLayout_("top-right", "Top right quarter", F(0.5, 0, 0.5, 0.5)),
        new WorkspaceLayout_("bottom-left", "Bottom left quarter", F(0, 0.5, 0.5, 0.5)),
        new WorkspaceLayout_("bottom-right", "Bottom right quarter", F(0.5, 0.5, 0.5, 0.5)),
        new WorkspaceLayout_("just-open", "Just open it, do not place it", null),
    };

    public static IReadOnlyList<string> Names => All.Select(l => l.Name).ToList();

    private static string Squash(string s) => new(s.ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());

    /// <summary>A layout by name. left-half, leftHalf and "Left half" all find the same one.</summary>
    public static WorkspaceLayout_? Named(string text)
    {
        var key = Squash(text);
        if (key is "centrethird" or "middlethird") return All.First(l => l.Name == "centre-third");
        if (key == "centerhalf") return All.First(l => l.Name == "centre-half");
        return All.FirstOrDefault(l => Squash(l.Name) == key);
    }

    /// <summary>The layout a frame is, within a small tolerance. Null for a frame of its own or no frame.</summary>
    public static WorkspaceLayout_? Matching(FrameFraction? frame, double tolerance = 0.01)
    {
        if (frame == null) return null;
        return All.FirstOrDefault(l => l.Frame is { } t && Math.Abs(t.X - frame.X) <= tolerance && Math.Abs(t.Y - frame.Y) <= tolerance && Math.Abs(t.W - frame.W) <= tolerance && Math.Abs(t.H - frame.H) <= tolerance);
    }

    /// <summary>A frame in words: "Left half", or "40% wide, 100% tall, at 0%, 0%".</summary>
    public static string Words(FrameFraction frame)
    {
        if (Matching(frame) is { } l) return l.Title;
        return $"{J.Percent(frame.W)}% wide, {J.Percent(frame.H)}% tall, at {J.Percent(frame.X)}%, {J.Percent(frame.Y)}%";
    }
}

public static class WorkspaceFrames
{
    public const double MinimumSide = 0.05;

    private static Failure Bad(string path, string message) =>
        Failure.Validation(message, Failure.Problem(path, "bad-frame", message)) with { Hint = "A frame is fractions of the display: x, y, w and h, for example 0, 0, 0.5, 1." };

    /// <summary>A frame from what a person sent: {x,y,w,h} or the text x,y,w,h (commas or spaces). Fractions of the display, checked strictly. Four places are kept.</summary>
    public static FrameFraction Parse(JsonNode value, string path = "frame")
    {
        double x, y, w, h;
        if (J.Str(value) is { } text)
        {
            var parts = text.Split(new[] { ',', ' ' }, StringSplitOptions.RemoveEmptyEntries);
            double[] n = new double[4];
            if (parts.Length != 4 || !TryAll(parts, n)) throw Bad(path, "The frame must be four numbers: x,y,w,h.").Throw();
            (x, y, w, h) = (n[0], n[1], n[2], n[3]);
        }
        else if (value is JsonObject o)
        {
            var nums = new Dictionary<string, double>();
            foreach (var key in new[] { "x", "y", "w", "h" })
            {
                if (J.Num(J.Get(o, key)) is not { } d) throw Bad(path, $"The frame needs a number for {key}.").Throw();
                nums[key] = d;
            }
            var extra = o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal).FirstOrDefault(k => k is not ("x" or "y" or "w" or "h"));
            if (extra != null) throw Bad(path, $"The frame has no \"{extra}\" member.").Throw();
            (x, y, w, h) = (nums["x"], nums["y"], nums["w"], nums["h"]);
        }
        else throw Bad(path, "The frame must be {x, y, w, h} or the text x,y,w,h.").Throw();
        if (new[] { x, y, w, h }.Any(v => !double.IsFinite(v))) throw Bad(path, "The frame numbers must be finite.").Throw();
        if (!(x >= 0 && x <= 1 && y >= 0 && y <= 1)) throw Bad(path, "x and y are from 0 to 1.").Throw();
        if (!(w >= MinimumSide && w <= 1 && h >= MinimumSide && h <= 1)) throw Bad(path, "w and h are from 0.05 to 1.").Throw();
        if (!(x + w <= 1.0001 && y + h <= 1.0001)) throw Bad(path, "The window must fit on the display: x + w and y + h are at most 1.").Throw();
        return new FrameFraction(J.Round4(x), J.Round4(y), J.Round4(w), J.Round4(h));
    }

    private static bool TryAll(string[] parts, double[] into)
    {
        for (var i = 0; i < 4; i++) if (!double.TryParse(parts[i], NumberStyles.Float, CultureInfo.InvariantCulture, out into[i])) return false;
        return true;
    }
}

public static class WorkspaceDisplayRefs
{
    /// <summary>A display by what a person types (contract section 5.2): main or primary, a 1-based number, an id, or a name (exact, then a unique start).</summary>
    public static WorkspaceDisplay Resolve(string text, IReadOnlyList<WorkspaceDisplay> displays, bool fuzzy = false, bool exact = false)
    {
        var trimmed = text.Trim();
        if (trimmed.Length == 0) throw Failure.Invalid("Give a display: main, a number, an id or a name.", "empty-ref", member: "display").Throw();
        if (displays.Count == 0) throw new Failure(ErrorCode.NotFound, "There are no displays to choose from.", new JsonObject { ["kind"] = "display", ["ref"] = text }).Throw();
        var lower = trimmed.ToLowerInvariant();
        if (lower is "main" or "primary") return displays.FirstOrDefault(d => d.Info.IsMain) ?? displays[0];
        if (!displays.Any(d => d.Id.ToLowerInvariant() == lower) && int.TryParse(lower, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) && n >= 1)
        {
            return displays.FirstOrDefault(d => d.Info.Index + 1 == n)
                ?? throw new Failure(ErrorCode.NotFound, $"There is no display number {n} (there are {displays.Count}).", new JsonObject { ["kind"] = "display", ["ref"] = text }).Throw();
        }
        return Ref.Resolve(displays, trimmed, "display", d => d.Id, d => d.Name, fuzzy, exact).Item;
    }

    /// <summary>What an item stores for a display: its 0-based position and its name.</summary>
    public static DisplayRef RefFor(WorkspaceDisplay d) => new(d.Info.Index, d.Info.Title);
}
