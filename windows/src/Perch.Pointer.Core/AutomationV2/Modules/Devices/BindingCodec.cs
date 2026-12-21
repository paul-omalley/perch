using System.Globalization;
using System.Text.Json.Nodes;
using Perch.Core.Catalog;
using Perch.Core.Config;

namespace Perch.Pointer.Core.V2;

// Trigger ids, binding ids and the action spec of the API (contract sections 5.1 and 9). Pure: no app, no system calls. The shared file format stores a binding as
// {trigger:{kind,value}, action:{kind,...}, note?}; the API writes the same things in words a person can type. Mirrors BindingCodec.swift: same ids, same checks, same messages.

public readonly record struct TriggerRef(string Kind, int Value);

/// <summary>What the action codec needs from the app: the macros, the shortcut text rules and what runs here.</summary>
public sealed class ActionContext
{
    public IReadOnlyList<(string Id, string Name)> Macros { get; init; } = Array.Empty<(string, string)>();
    public Func<string, JsonObject?> ParseShortcut { get; init; } = _ => null;
    public Func<JsonNode, string?> DescribeShortcut { get; init; } = _ => null;
    public Func<JsonNode, string?> Support { get; init; } = _ => null;
}

/// <summary>The outcome of reading an action: the stored action, or the problems.</summary>
public sealed record ActionBuild(JsonNode? Action, List<JsonObject> Problems)
{
    public bool Ok => Action != null;
    public static ActionBuild Fail(params JsonObject[] problems) => new(null, problems.ToList());
    public static ActionBuild Fail(List<JsonObject> problems) => new(null, problems);
}

public static class BindingCodec
{
    public static readonly string[] TriggerKinds = { "hidBit", "key", "wheel", "control", "gesture" };
    private static readonly string[] WheelNames = { "up", "down", "tiltLeft", "tiltRight" };

    // ---- trigger ids

    /// <summary><c>hidBit-5</c>, <c>key-105</c>, <c>wheel-up</c>, <c>control-0x53</c>, <c>gesture-30</c>.</summary>
    public static string TriggerId(TriggerRef t) => t.Kind switch
    {
        "wheel" => "wheel-" + (t.Value >= 0 && t.Value < WheelNames.Length ? WheelNames[t.Value] : t.Value.ToString(CultureInfo.InvariantCulture)),
        "control" => "control-0x" + t.Value.ToString("x", CultureInfo.InvariantCulture),
        _ => $"{t.Kind}-{t.Value.ToString(CultureInfo.InvariantCulture)}",
    };

    /// <summary>Reads a trigger id (<c>hidBit-5</c>, <c>hidBit:5</c>, <c>wheel-tiltLeft</c>, <c>control-0x53</c>, <c>control-83</c>). Words are matched by their exact spelling.</summary>
    public static TriggerRef? ParseTrigger(string text)
    {
        var t = text.Trim();
        var cut = t.IndexOfAny(new[] { '-', ':' });
        if (cut < 0) return null;
        var kind = t[..cut]; var rest = t[(cut + 1)..];
        if (!TriggerKinds.Contains(kind) || rest.Length == 0) return null;
        if (kind == "wheel" && Array.IndexOf(WheelNames, rest) is var i and >= 0) return new TriggerRef(kind, i);
        int value;
        if (rest.StartsWith("0x", StringComparison.OrdinalIgnoreCase)) { if (!int.TryParse(rest[2..], NumberStyles.HexNumber, CultureInfo.InvariantCulture, out value)) return null; }
        else if (!int.TryParse(rest, NumberStyles.None, CultureInfo.InvariantCulture, out value)) return null;
        if (value < 0 || value > 0xFFFFFFF) return null;
        if (kind == "wheel" && value >= WheelNames.Length) return null;
        return new TriggerRef(kind, value);
    }

    /// <summary>A stored trigger <c>{kind, value}</c>.</summary>
    public static TriggerRef? TriggerOf(JsonNode? stored) => stored is JsonObject && Jx.Str(stored["kind"]) is { } k && Nx.Int(stored["value"]) is { } v ? new TriggerRef(k, v) : null;

    public static JsonObject StoredTrigger(TriggerRef t) => new() { ["kind"] = t.Kind, ["value"] = t.Value };

    /// <summary>What the hardware calls the control, for <c>device show</c>.</summary>
    public static string HardwareId(TriggerRef t) => t.Kind switch
    {
        "hidBit" => $"HID bit {t.Value} (button {t.Value + 1})",
        "key" => $"virtual key {t.Value}",
        "wheel" => $"wheel notch {t.Value}",
        "control" => "Logitech CID 0x" + t.Value.ToString("x", CultureInfo.InvariantCulture),
        _ => $"gesture {t.Value}",
    };

    // ---- binding ids

    /// <summary><c>&lt;device&gt;~&lt;app&gt;~&lt;trigger id&gt;</c>, with an empty device or app when the scope has none: <c>istPro~~hidBit-5</c>. Derived, never stored, so it cannot go out of step with the file.</summary>
    public static string BindingId(string? device, string? app, TriggerRef trigger) => $"{device ?? ""}~{app ?? ""}~{TriggerId(trigger)}";

    public static (string? Device, string? App, TriggerRef Trigger)? ParseBindingId(string text)
    {
        var first = text.IndexOf('~'); var last = text.LastIndexOf('~');
        if (first < 0 || first >= last) return null;
        var device = text[..first]; var app = text[(first + 1)..last]; var trig = text[(last + 1)..];
        if (ParseTrigger(trig) is not { } t) return null;
        return (device.Length == 0 ? null : device, app.Length == 0 ? null : app, t);
    }

    /// <summary><c>&lt;device&gt;~&lt;app&gt;</c>: a profile's id.</summary>
    public static string ProfileId(string? device, string? app) => $"{device ?? ""}~{app ?? ""}";

    public static (string? Device, string? App)? ParseProfileId(string text)
    {
        var cut = text.IndexOf('~');
        if (cut < 0) return null;
        var device = text[..cut]; var app = text[(cut + 1)..];
        return (device.Length == 0 ? null : device, app.Length == 0 ? null : app);
    }

    // ---- catalogue facts (derived from the shared catalogue)

    internal static readonly HashSet<string> SensitiveKinds = new() { "launch", "shell", "typeText" };

    internal sealed class CatalogueFacts
    {
        public Dictionary<string, (string Title, JsonObject? Spec)> Entries = new();
        public List<string> Order = new();
        public HashSet<string> MediaKeys = new();
        public HashSet<string> SystemActions = new();
    }

    internal static readonly CatalogueFacts Catalogue = BuildCatalogue();

    private static CatalogueFacts BuildCatalogue()
    {
        var f = new CatalogueFacts();
        foreach (var e in ActionCatalog.Entries)
        {
            var spec = e.Spec == null ? null : JsonNode.Parse(ConfigJson.Serialize(e.Spec)) as JsonObject;
            f.Entries[e.Id] = (e.Title, spec);
            f.Order.Add(e.Id);
            if (spec != null)
            {
                if (Jx.Str(spec["mediaKey"]) is { } m) f.MediaKeys.Add(m);
                if (Jx.Str(spec["systemAction"]) is { } a) f.SystemActions.Add(a);
            }
        }
        return f;
    }

    private static readonly string[] IdentityMembers = { "kind", "keyCode", "modifiers", "systemAction", "button", "clickCount", "mediaKey", "direction" };

    /// <summary>The members that decide whether a stored action is a catalogue entry (the rest is the preset's label), as text for comparing.</summary>
    internal static string Identity(JsonNode spec)
    {
        var o = new SortedDictionary<string, string>(StringComparer.Ordinal);
        foreach (var k in IdentityMembers)
        {
            var v = spec[k];
            if (v == null) continue;
            if (k == "modifiers")
            {
                var names = (v as JsonArray)?.Select(Jx.Str).Where(s => s != null).Select(s => s!).OrderBy(s => s, StringComparer.Ordinal).ToList() ?? new List<string>();
                if (names.Count == 0) continue;
                o[k] = string.Join(",", names);
            }
            else if (k == "clickCount" && Nx.Int(v) == 1) continue;
            else o[k] = v.ToJsonString();
        }
        return string.Join("|", o.Select(kv => kv.Key + "=" + kv.Value));
    }

    private static readonly Dictionary<string, string> CatalogueByIdentity = BuildIdentityIndex();

    private static Dictionary<string, string> BuildIdentityIndex()
    {
        var d = new Dictionary<string, string>();
        foreach (var id in Catalogue.Order)
            if (Catalogue.Entries[id].Spec is { } spec) d.TryAdd(Identity(spec), id);        // the first entry in catalogue order wins, as the Mac's first(where:) does
        return d;
    }

    // ---- stored action to the API's view

    public static JsonObject ActionView(JsonNode stored, ActionContext ctx, int depth = 0)
    {
        var o = new JsonObject();
        var kind = Jx.Str(stored["kind"]) ?? "none";
        JsonObject Finish(string title) { o["title"] = title; return o; }

        // A catalogue choice: by preset, else by what the action is.
        if (Jx.Str(stored["preset"]) is { } preset && Catalogue.Entries.TryGetValue(preset, out var e) && e.Spec != null && (kind != "shortcut" || Jx.Str(stored["target"]) == null))
        {
            o["kind"] = "catalogue"; o["id"] = preset;
            return Finish(e.Title);
        }
        if ((kind is "shortcut" or "system" or "mouseClick" or "media" or "scrollStep") && Jx.Str(stored["target"]) == null)
        {
            if (CatalogueByIdentity.TryGetValue(Identity(stored), out var id))
            {
                o["kind"] = "catalogue"; o["id"] = id;
                return Finish(Catalogue.Entries[id].Title);
            }
        }
        o["kind"] = kind;
        switch (kind)
        {
            case "shortcut":
            {
                var text = ctx.DescribeShortcut(stored) ?? Jx.Str(stored["target"]);
                if (text != null) o["shortcut"] = text;
                if (stored["keyCode"] != null) o["keyCode"] = stored["keyCode"]!.DeepClone();
                if (stored["modifiers"] is JsonArray m && m.Count > 0) o["modifiers"] = m.DeepClone();
                return Finish(text != null ? $"Shortcut {text}" : "Keyboard shortcut");
            }
            case "macro":
            {
                var id = Jx.Str(stored["target"]) ?? "";
                var name = ctx.Macros.Where(m => string.Equals(m.Id, id, StringComparison.OrdinalIgnoreCase)).Select(m => m.Name).FirstOrDefault();
                o["target"] = id; o["macro"] = name;
                return Finish(name != null ? $"Run macro {name}" : "Run a macro (not found)");
            }
            case "effects" or "pointerSpeed" or "scrollMode":
            {
                var mode = Jx.Str(stored["mode"]) == "toggle" ? "toggle" : "hold";
                o["mode"] = mode;
                if (kind == "pointerSpeed" && Nx.Num(stored["speedFactor"]) is { } f) o["speedPercent"] = Math.Round(f * 100, MidpointRounding.AwayFromZero);
                var name = kind == "effects" ? "Highlighter / magnifier" : kind == "pointerSpeed" ? "Slow pointer" : "Scroll mode";
                return Finish($"{name} ({mode})");
            }
            case "launch" or "shell" or "typeText":
            {
                var target = Jx.Str(stored["target"]) ?? "";
                o["target"] = target; o["sensitive"] = true;
                return Finish(kind == "launch" ? $"Open {target}" : kind == "shell" ? $"Run {target}" : "Type text");
            }
            case "mouseClick":
                if (stored["button"] != null) o["button"] = stored["button"]!.DeepClone();
                if (stored["clickCount"] != null) o["clickCount"] = stored["clickCount"]!.DeepClone();
                return Finish($"Mouse button {Nx.Int(stored["button"]) ?? 0}");
            case "media": if (stored["mediaKey"] != null) o["mediaKey"] = stored["mediaKey"]!.DeepClone(); return Finish($"Media key {Jx.Str(stored["mediaKey"]) ?? ""}");
            case "scrollStep": if (stored["direction"] != null) o["direction"] = stored["direction"]!.DeepClone(); return Finish($"Scroll {Jx.Str(stored["direction"]) ?? ""}");
            case "system": if (stored["systemAction"] != null) o["systemAction"] = stored["systemAction"]!.DeepClone(); return Finish($"System action {Jx.Str(stored["systemAction"]) ?? ""}");
            case "haptic": if (stored["waveform"] != null) o["waveform"] = stored["waveform"]!.DeepClone(); return Finish("Haptic pulse");
            case "gesture":
            {
                var g = stored["gesture"];
                o["threshold"] = g?["threshold"]?.DeepClone() ?? 100; o["freezePointer"] = g?["freezePointer"]?.DeepClone() ?? true; o["showFeedback"] = g?["showFeedback"]?.DeepClone() ?? true;
                if (Jx.Str(g?["style"]) == "mouse") o["style"] = "mouse";
                var actions = new JsonObject();
                if (g?["actions"] is JsonObject ga && depth < 2) foreach (var kv in ga) if (kv.Value != null) actions[kv.Key] = ActionView(kv.Value, ctx, depth + 1);
                o["actions"] = actions;
                return Finish($"Gesture button, {actions.Count} action{(actions.Count == 1 ? "" : "s")}");
            }
            case "press":
            {
                var p = stored["press"];
                o["longPressSeconds"] = p?["longPressSeconds"]?.DeepClone() ?? 0.45;
                var actions = new JsonObject();
                if (p?["actions"] is JsonObject pa && depth < 2) foreach (var kv in pa) if (kv.Value != null) actions[kv.Key] = ActionView(kv.Value, ctx, depth + 1);
                o["actions"] = actions;
                return Finish($"Short and long press, {actions.Count} action{(actions.Count == 1 ? "" : "s")}");
            }
            case "ring":
            {
                var storedSlots = stored["ring"]?["slots"] as JsonArray
                    ?? JsonNode.Parse(ActionsRingSpec.OptionsPlusDefaults().ToJsonElement().GetRawText())?["slots"] as JsonArray
                    ?? new JsonArray();
                var slots = storedSlots.Take(ActionsRingSpec.MaxSlots).Where(s => s != null).Select(s => s!).ToList();
                o["slots"] = new JsonArray(depth < 2 ? slots.Select(s => (JsonNode?)ActionView(s, ctx, depth + 1)).ToArray() : Array.Empty<JsonNode?>());
                return Finish(ActionsRingSpec.SummaryFor(slots.Count(s => Jx.Str(s["kind"]) != "none")));
            }
            case "passthrough": return Finish("Normal behaviour");
            case "none": return Finish("Nothing (swallow)");
            default: return Finish(kind);
        }
    }

    // ---- the API's action to the stored one

    internal static JsonObject Problem(string path, string code, string message, IEnumerable<string>? allowed = null, double? min = null, double? max = null) =>
        Failure.Problem(path, code, message, allowed == null ? null : Jx.Strings(allowed), min, max);

    private static readonly Dictionary<string, string[]> ActionMembers = new()
    {
        ["catalogue"] = new[] { "id" }, ["shortcut"] = new[] { "shortcut", "keyCode", "modifiers" }, ["macro"] = new[] { "target", "macro" }, ["effects"] = new[] { "mode" },
        ["pointerSpeed"] = new[] { "mode", "speedPercent" }, ["scrollMode"] = new[] { "mode" }, ["launch"] = new[] { "target", "sensitive" }, ["shell"] = new[] { "target", "sensitive" },
        ["typeText"] = new[] { "target", "sensitive" }, ["mouseClick"] = new[] { "button", "clickCount" }, ["media"] = new[] { "mediaKey" }, ["scrollStep"] = new[] { "direction" },
        ["system"] = new[] { "systemAction" }, ["haptic"] = new[] { "waveform" }, ["gesture"] = new[] { "threshold", "freezePointer", "showFeedback", "style", "actions" },
        ["press"] = new[] { "longPressSeconds", "actions" }, ["ring"] = new[] { "slots" }, ["none"] = Array.Empty<string>(), ["passthrough"] = Array.Empty<string>(),
    };

    public static readonly string[] ActionKindNames = { "catalogue", "shortcut", "macro", "effects", "pointerSpeed", "scrollMode", "launch", "shell", "typeText", "mouseClick", "media", "scrollStep", "system", "haptic", "gesture", "press", "ring", "none", "passthrough" };

    /// <summary>
    /// Builds the stored action from the API's. Problems name the member (<c>action.shortcut</c>). <paramref name="inside"/> is true for the actions of a gesture, a short and long press or an Actions Ring slot,
    /// which cannot hold another gesture, press or ring. <paramref name="inSlot"/> marks an Actions Ring slot, which may run a macro. <paramref name="lenient"/> lets a launch, shell or typed-text target be empty.
    /// </summary>
    public static ActionBuild BuildAction(JsonNode? input, ActionContext ctx, string path = "action", bool inside = false, bool lenient = false, bool inSlot = false)
    {
        if (Jx.Str(input) is { } text)
        {
            if (Shorthand(text) is not { } expanded) return ActionBuild.Fail(Problem(path, "unreadable", $"\"{text}\" is not an action: give a catalogue id, kind:value (shortcut:ctrl+alt+t) or a JSON action."));
            return BuildAction(expanded, ctx, path, inside, lenient, inSlot);
        }
        if (input is not JsonObject o || Jx.Str(o["kind"]) is not { } kind)
            return ActionBuild.Fail(Problem(path, "missing-kind", $"An action needs a kind: one of {string.Join(", ", ActionKindNames)}.", ActionKindNames));
        if (!ActionMembers.TryGetValue(kind, out var members))
            return ActionBuild.Fail(Problem($"{path}.kind", "not-allowed", $"\"{kind}\" is not an action kind.", ActionKindNames));
        var problems = new List<JsonObject>();
        foreach (var k in o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal))
            if (k != "kind" && k != "title" && !members.Contains(k)) problems.Add(Problem($"{path}.{k}", "unknown-member", $"{kind} actions do not take {k}."));
        if (problems.Count > 0) return ActionBuild.Fail(problems);
        if (inside && (kind is "gesture" or "press" or "ring" || (!inSlot && kind == "macro")))
            return ActionBuild.Fail(Problem($"{path}.kind", "not-allowed", $"A gesture, short and long press or Actions Ring cannot hold a {kind} action."));
        ActionBuild Fail(string member, string code, string message) => ActionBuild.Fail(Problem($"{path}.{member}", code, message));
        string? Str(string k) => Jx.Str(o[k]);
        var outObj = new JsonObject { ["kind"] = kind };
        switch (kind)
        {
            case "catalogue":
            {
                if (Str("id") is not { } id) return Fail("id", "missing", "Give the catalogue id (perch action list).");
                if (!Catalogue.Entries.TryGetValue(id, out var e)) return Fail("id", "not-found", $"\"{id}\" is not in the action catalogue.");
                if (e.Spec == null) return Fail("id", "needs-details", $"\"{id}\" needs details: use its own kind (for example {{\"kind\":\"effects\",\"mode\":\"hold\"}}).");
                outObj = (JsonObject)e.Spec.DeepClone();
                if (id != "disable") outObj["preset"] = id;          // "Nothing" stores no preset, as the Buttons page does
                break;
            }
            case "shortcut":
            {
                // A shown shortcut carries both the text and the stored key code: the key code wins (it is what every platform reads), so a shown action can be sent back.
                if (Nx.Int(o["keyCode"]) is { } code)
                {
                    if (code < 0 || code > 127) return Fail("keyCode", "out-of-range", "keyCode is a macOS virtual key code, 0 to 127.");
                    outObj["keyCode"] = code;
                    var mods = (o["modifiers"] as JsonArray)?.Select(Jx.Str).Where(s => s != null).Select(s => s!).ToList() ?? new List<string>();
                    foreach (var m in mods) if (m is not ("command" or "shift" or "option" or "control" or "fn")) return Fail("modifiers", "not-allowed", $"\"{m}\" is not a modifier: command, shift, option, control or fn.");
                    if (mods.Count > 0) outObj["modifiers"] = Jx.Strings(mods);
                }
                else if (Str("shortcut") is { } chord)
                {
                    if (ctx.ParseShortcut(chord) is not { } parts) return Fail("shortcut", "unreadable", $"\"{chord}\" is not a shortcut this computer can type, for example ctrl+alt+t.");
                    foreach (var kv in parts) outObj[kv.Key] = kv.Value?.DeepClone();
                }
                else return Fail("shortcut", "missing", "Give shortcut (text such as ctrl+alt+t).");
                outObj["preset"] = "shortcut";
                break;
            }
            case "macro":
            {
                if (Str("target") is not { Length: > 0 } reference) return Fail("target", "missing", "Give the macro's id or name.");
                try
                {
                    var m = Ref.Resolve(ctx.Macros, reference, "macro", x => x.Id, x => x.Name);
                    outObj["target"] = m.Item.Id.ToLowerInvariant();
                }
                catch (ApiFailure f) { return Fail("target", f.Failure.Code == ErrorCode.Ambiguous ? "ambiguous" : "not-found", f.Failure.Message); }
                break;
            }
            case "effects" or "pointerSpeed" or "scrollMode":
            {
                var mode = Str("mode") ?? "hold";
                if (mode != "hold" && mode != "toggle") return ActionBuild.Fail(Problem($"{path}.mode", "not-allowed", "mode is hold or toggle.", new[] { "hold", "toggle" }));
                outObj["mode"] = mode;
                if (kind == "pointerSpeed" && o["speedPercent"] is { } p)
                {
                    if (Nx.Num(p) is not { } n || n < 5 || n > 100) return ActionBuild.Fail(Problem($"{path}.speedPercent", "out-of-range", "speedPercent is 5 to 100.", null, 5, 100));
                    outObj["speedFactor"] = Math.Round(n, MidpointRounding.AwayFromZero) / 100;
                }
                break;
            }
            case "launch" or "shell" or "typeText":
            {
                var t = Str("target") ?? (lenient ? "" : null);
                if (t == null || (t.Length == 0 && !lenient)) return Fail("target", "missing", $"Give the target: {(kind == "launch" ? "an app, file or URL" : kind == "shell" ? "a command" : "the text to type")}.");
                outObj["target"] = t;
                break;
            }
            case "mouseClick":
            {
                if (Nx.Int(o["button"]) is not { } b || b < 0 || b > 4) return ActionBuild.Fail(Problem($"{path}.button", "out-of-range", "button is 0 (left) to 4 (forward).", null, 0, 4));
                outObj["button"] = b;
                if (o["clickCount"] is { } c)
                {
                    if (Nx.Int(c) is not { } n || (n != 1 && n != 2)) return ActionBuild.Fail(Problem($"{path}.clickCount", "out-of-range", "clickCount is 1 or 2.", null, 1, 2));
                    if (n == 2) outObj["clickCount"] = 2;
                }
                break;
            }
            case "media":
            {
                if (Str("mediaKey") is not { } m || !Catalogue.MediaKeys.Contains(m))
                {
                    var keys = Catalogue.MediaKeys.OrderBy(x => x, StringComparer.Ordinal).ToList();
                    return ActionBuild.Fail(Problem($"{path}.mediaKey", "not-allowed", $"mediaKey is one of {string.Join(", ", keys)}.", keys));
                }
                outObj["mediaKey"] = m;
                break;
            }
            case "scrollStep":
            {
                var dirs = new[] { "up", "down", "left", "right" };
                if (Str("direction") is not { } d || !dirs.Contains(d)) return ActionBuild.Fail(Problem($"{path}.direction", "not-allowed", "direction is up, down, left or right.", dirs));
                outObj["direction"] = d;
                break;
            }
            case "system":
            {
                if (Str("systemAction") is not { } a || !Catalogue.SystemActions.Contains(a))
                    return ActionBuild.Fail(Problem($"{path}.systemAction", "not-allowed", "systemAction is one of the catalogue's system actions (perch action list).", Catalogue.SystemActions.OrderBy(x => x, StringComparer.Ordinal).ToList()));
                outObj["systemAction"] = a;
                break;
            }
            case "haptic":
            {
                if (Nx.Int(o["waveform"]) is not { } w || w < 0 || w > 255) return ActionBuild.Fail(Problem($"{path}.waveform", "out-of-range", "waveform is a pattern number, 0 to 255.", null, 0, 255));
                outObj["waveform"] = w;
                break;
            }
            case "gesture":
            {
                var g = new JsonObject();
                var t = o.ContainsKey("threshold") ? Nx.Num(o["threshold"]) ?? double.NaN : 100;
                if (double.IsNaN(t) || t < 30 || t > 400) return ActionBuild.Fail(Problem($"{path}.threshold", "out-of-range", "threshold is 30 to 400.", null, 30, 400));
                g["threshold"] = t;
                g["freezePointer"] = Jx.Bool(o["freezePointer"]) ?? true;
                g["showFeedback"] = Jx.Bool(o["showFeedback"]) ?? true;
                if (o.TryGetPropertyValue("style", out var styleNode) && styleNode != null)
                {
                    var styleName = Jx.Str(styleNode);
                    if (styleName is not ("ball" or "mouse"))
                        return ActionBuild.Fail(Problem($"{path}.style", "not-allowed", "style is ball or mouse.", new[] { "ball", "mouse" }));
                    if (styleName == "mouse") g["style"] = "mouse";
                }
                var keys = new[] { "tap", "up", "down", "left", "right" };
                var actions = new JsonObject();
                if (o["actions"] is JsonObject given)
                    foreach (var kv in given.OrderBy(k => k.Key, StringComparer.Ordinal))
                    {
                        if (!keys.Contains(kv.Key)) return ActionBuild.Fail(Problem($"{path}.actions.{kv.Key}", "not-allowed", "A gesture has tap, up, down, left and right.", keys));
                        var r = BuildAction(kv.Value, ctx, $"{path}.actions.{kv.Key}", true, lenient);
                        if (!r.Ok) return r;
                        if (Jx.Str(r.Action!["kind"]) is not ("none" or "passthrough")) actions[kv.Key] = r.Action;
                    }
                g["actions"] = actions;
                outObj["gesture"] = g;
                break;
            }
            case "press":
            {
                var p = new JsonObject();
                var s = o.ContainsKey("longPressSeconds") ? Nx.Num(o["longPressSeconds"]) ?? double.NaN : 0.45;
                if (double.IsNaN(s) || s < 0.2 || s > 1.5) return ActionBuild.Fail(Problem($"{path}.longPressSeconds", "out-of-range", "longPressSeconds is 0.2 to 1.5.", null, 0.2, 1.5));
                p["longPressSeconds"] = s;
                var actions = new JsonObject();
                if (o["actions"] is JsonObject given)
                    foreach (var kv in given.OrderBy(k => k.Key, StringComparer.Ordinal))
                    {
                        if (kv.Key != "short" && kv.Key != "long") return ActionBuild.Fail(Problem($"{path}.actions.{kv.Key}", "not-allowed", "A short and long press has short and long.", new[] { "short", "long" }));
                        var r = BuildAction(kv.Value, ctx, $"{path}.actions.{kv.Key}", true, lenient);
                        if (!r.Ok) return r;
                        if (Jx.Str(r.Action!["kind"]) is not ("none" or "passthrough")) actions[kv.Key] = r.Action;
                    }
                p["actions"] = actions;
                outObj["press"] = p;
                break;
            }
            case "ring":
            {
                if (!o.TryGetPropertyValue("slots", out var listNode) || listNode == null)
                    return Fail("slots", "missing", $"Give slots: 1 to {ActionsRingSpec.MaxSlots} actions, clockwise from the top.");
                if (listNode is not JsonArray items)
                    return Fail("slots", "unreadable", "slots is a list of actions, clockwise from the top.");
                if (items.Count < 1 || items.Count > ActionsRingSpec.MaxSlots)
                    return ActionBuild.Fail(Problem($"{path}.slots", "out-of-range", $"An Actions Ring has 1 to {ActionsRingSpec.MaxSlots} slots.", null, 1, ActionsRingSpec.MaxSlots));
                var slots = new JsonArray();
                for (var i = 0; i < items.Count; i++)
                {
                    var r = BuildAction(items[i], ctx, $"{path}.slots.{i}", inside: true, lenient: lenient, inSlot: true);
                    if (!r.Ok) return r;
                    var slotKind = Jx.Str(r.Action!["kind"]) ?? "";
                    if (!ActionsRingSpec.AllowedInSlot(slotKind))
                        return ActionBuild.Fail(Problem($"{path}.slots.{i}.kind", "not-allowed", $"A {slotKind} action cannot sit in an Actions Ring slot."));
                    slots.Add(r.Action);
                }
                outObj["ring"] = new JsonObject { ["slots"] = slots };
                break;
            }
        }
        if (ctx.Support(outObj) is { } reason) return ActionBuild.Fail(Problem(path, "not-supported-here", reason));
        return new ActionBuild(outObj, new List<JsonObject>());
    }

    /// <summary>
    /// An action written as one word for the command line: a catalogue id (<c>snapLeft</c>), <c>kind:value</c> (<c>shortcut:ctrl+alt+t</c>, <c>macro:Sign off</c>, <c>launch:/Applications/Safari.app</c>,
    /// <c>effects:toggle</c>, <c>system:missionControl</c>), <c>none</c>, <c>passthrough</c>, or JSON text.
    /// </summary>
    public static JsonNode? Shorthand(string text)
    {
        var t = text.Trim();
        if (t.Length == 0) return null;
        if (t.StartsWith('{')) { try { return JsonNode.Parse(t) as JsonObject; } catch (System.Text.Json.JsonException) { return null; } }
        var cut = t.IndexOf(':');
        if (cut >= 0)
        {
            var kind = t[..cut]; var rest = t[(cut + 1)..];
            var members = new Dictionary<string, string>
            {
                ["shortcut"] = "shortcut", ["macro"] = "target", ["launch"] = "target", ["shell"] = "target", ["text"] = "target", ["typeText"] = "target", ["effects"] = "mode", ["pointerSpeed"] = "mode",
                ["scrollMode"] = "mode", ["system"] = "systemAction", ["media"] = "mediaKey", ["scrollStep"] = "direction", ["catalogue"] = "id",
            };
            if (!members.TryGetValue(kind, out var member) || rest.Length == 0) return null;
            return new JsonObject { ["kind"] = kind == "text" ? "typeText" : kind, [member] = rest };
        }
        if (t is "none" or "passthrough") return new JsonObject { ["kind"] = t };
        return new JsonObject { ["kind"] = "catalogue", ["id"] = t };
    }

    /// <summary>The note a binding gets when none is given: the action's title (not for the kinds that carry private text).</summary>
    public static string? DefaultNote(JsonNode stored, ActionContext ctx)
    {
        if (SensitiveKinds.Contains(Jx.Str(stored["kind"]) ?? "")) return null;
        return Jx.Str(ActionView(stored, ctx)["title"]);
    }

    /// <summary>Whether a stored action holds text that can be private (a launch target, a shell command, typed text), here or inside a gesture, press or ring.</summary>
    public static bool IsSensitive(JsonNode stored)
    {
        if (SensitiveKinds.Contains(Jx.Str(stored["kind"]) ?? "")) return true;
        foreach (var key in new[] { "gesture", "press" })
            if (stored[key]?["actions"] is JsonObject a && a.Any(kv => kv.Value != null && IsSensitive(kv.Value))) return true;
        if (stored["ring"]?["slots"] is JsonArray slots && slots.Any(v => v != null && IsSensitive(v))) return true;
        return false;
    }
}

/// <summary>Numbers read from JSON that may have been built in code (an int) or parsed (a double): both read the same.</summary>
public static class Nx
{
    public static double? Num(JsonNode? n)
    {
        if (n is not JsonValue v) return null;
        if (v.TryGetValue<string>(out _) || v.TryGetValue<bool>(out _)) return null;
        if (v.TryGetValue<int>(out var i)) return i;
        if (v.TryGetValue<long>(out var l)) return l;
        if (v.TryGetValue<double>(out var d)) return d;
        if (v.TryGetValue<decimal>(out var m)) return (double)m;
        return null;
    }
    public static int? Int(JsonNode? n) => Num(n) is { } d && d == Math.Floor(d) && Math.Abs(d) < 9e15 ? (int)d : null;
}
