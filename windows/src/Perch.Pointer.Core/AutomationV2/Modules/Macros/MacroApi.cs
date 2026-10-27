using System.Text.Json;
using System.Text.Json.Nodes;

namespace Perch.Pointer.Core.V2;

/// <summary>
/// The pure half of the macros API (contract section 9, docs/perch-macros-format.md): what a macro looks like to a client, what a client may send, how steps are edited, how an export is redacted
/// and how an import is planned. It works on the shared file format's JSON, so the Mac module (MacroApi.swift) does the same sums on the same shapes and the two return the same bytes.
/// No system calls, nothing about the app.
/// </summary>
public static class MacroApi
{
    // ---- limits and words (docs/perch-macros-format.md)

    public static readonly string[] Modes = { "once", "repeatWhileHeld", "toggle", "repeatCount" };
    public static readonly string[] IfRunningValues = { "ignore", "restart", "stop" };
    public static readonly string[] KeyActions = { "tap", "down", "up" };
    public static readonly string[] MouseActions = { "click", "down", "up" };
    public static readonly string[] MouseButtons = { "left", "right", "middle", "back", "forward" };
    public static readonly string[] StepTypes = { "key", "text", "wait", "mouse", "scroll", "action" };
    /// <summary>The action kinds a step may carry. Never <c>shell</c> (a macro cannot run commands) or <c>macro</c> (a macro cannot start a macro).</summary>
    public static readonly string[] ActionKinds = { "shortcut", "system", "media", "launch", "typeText", "mouseClick", "scrollStep" };
    private static readonly HashSet<string> SensitiveActionKinds = new() { "launch", "typeText", "shell" };
    public const int MaxSteps = 500;
    public const int MinWaitMs = 10, MaxWaitMs = 60_000;
    public const int MinRepeat = 1, MaxRepeat = 1000, DefaultRepeat = 3;
    public const int MaxGapMs = 60_000;
    public const int MinClick = 1, MaxClick = 3;
    public const int MinUsage = 0x04, MaxUsage = 0xE7;
    /// <summary>Scroll lines a step may carry through the API (the stricter of the two apps' own limits).</summary>
    public const int MaxScrollLines = 100;
    public const int MaxNameLength = 200;
    public const int MaxConcurrent = 8;
    public const int MaxRunMs = 600_000;

    private static readonly HashSet<string> KnownKeys = new() { "id", "name", "mode", "repeatCount", "gapMs", "ifRunning", "steps" };
    /// <summary>Members that only exist in what the API shows. A body that carries them (a <c>show</c> saved to a file) is not refused: they are left out.</summary>
    private static readonly HashSet<string> ViewOnlyKeys = new() { "bindingCount", "problems", "running", "containsSensitive", "_redacted" };

    // ---- small helpers

    public static string? Str(JsonNode? n) => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
    public static bool? Bool(JsonNode? n) => n is JsonValue v && v.TryGetValue<bool>(out var b) ? b : null;
    public static JsonNode? Get(JsonNode? n, string key) => n is JsonObject o && o.TryGetPropertyValue(key, out var v) ? v : null;
    public static JsonObject? Obj(JsonNode? n) => n as JsonObject;
    public static JsonArray? Arr(JsonNode? n) => n as JsonArray;
    public static bool IsNull(JsonNode? n) => n == null || n.GetValueKind() == JsonValueKind.Null;

    private static double? Dbl(JsonNode? n)
    {
        if (n is not JsonValue v || v.GetValueKind() != JsonValueKind.Number) return null;
        if (v.TryGetValue<double>(out var d)) return d;
        if (v.TryGetValue<long>(out var l)) return l;
        if (v.TryGetValue<int>(out var i)) return i;
        if (v.TryGetValue<decimal>(out var m)) return (double)m;
        return null;
    }

    /// <summary>A whole number (a number written as 4.0 reads as 4), and nothing that could overflow.</summary>
    public static long? Whole(JsonNode? n)
    {
        var d = Dbl(n);
        return d is { } x && double.IsFinite(x) && x == Math.Floor(x) && Math.Abs(x) < 1e12 ? (long)x : null;
    }

    private static long Clamp(long n, long lo, long hi) => Math.Min(Math.Max(n, lo), hi);
    private static JsonNode Num(long n) => n >= int.MinValue && n <= int.MaxValue ? JsonValue.Create((int)n)! : JsonValue.Create(n)!;

    private static bool IsUuid(string s)
    {
        var parts = s.Split('-');
        if (parts.Length != 5 || parts[0].Length != 8 || parts[1].Length != 4 || parts[2].Length != 4 || parts[3].Length != 4 || parts[4].Length != 12) return false;
        return s.All(c => c == '-' || Uri.IsHexDigit(c));
    }

    public static string Fold(string s) => s.Trim();
    private static bool SameName(string a, string b) => string.Equals(a.Trim(), b.Trim(), StringComparison.OrdinalIgnoreCase);

    /// <summary><c>base</c>, then <c>base 2</c>, <c>base 3</c>... the first that no macro has (case-insensitive, trimmed), as the apps name a new or copied macro.</summary>
    public static string UniqueName(string baseName, IEnumerable<string> taken)
    {
        var used = new HashSet<string>(taken.Select(t => t.Trim()), StringComparer.OrdinalIgnoreCase);
        if (!used.Contains(baseName.Trim())) return baseName;
        for (var n = 2; ; n++) { var candidate = $"{baseName} {n}"; if (!used.Contains(candidate.Trim())) return candidate; }
    }

    // ---- reading a macro

    /// <summary>The macro as the API shows it before the read-only members are added: every member in its place, numbers inside their limits, members this version does not know kept.</summary>
    public static JsonObject Canonical(JsonNode? raw)
    {
        var o = raw as JsonObject ?? new JsonObject();
        var outObj = new JsonObject();
        foreach (var kv in o) if (!KnownKeys.Contains(kv.Key) && !ViewOnlyKeys.Contains(kv.Key)) outObj[kv.Key] = kv.Value?.DeepClone();
        outObj["id"] = Str(o["id"]) ?? "";
        outObj["name"] = Str(o["name"]) ?? "";
        var mode = Str(o["mode"]) is { } m && Modes.Contains(m) ? m : "once";
        outObj["mode"] = mode;
        if (mode == "repeatCount") outObj["repeatCount"] = Num(Clamp(Whole(o["repeatCount"]) ?? DefaultRepeat, MinRepeat, MaxRepeat));
        outObj["gapMs"] = Num(Clamp(Whole(o["gapMs"]) ?? 0, 0, MaxGapMs));
        outObj["ifRunning"] = Str(o["ifRunning"]) is { } r && IfRunningValues.Contains(r) ? r : "ignore";
        outObj["steps"] = o["steps"] is JsonArray a ? (JsonArray)a.DeepClone() : new JsonArray();
        return outObj;
    }

    /// <summary><c>Canonical</c>, but a macro that was stored with a repeat count it does not use keeps it (a round trip must not lose it).</summary>
    public static JsonObject CanonicalWithExtras(JsonObject o)
    {
        var c = Canonical(o);
        if (!c.ContainsKey("repeatCount") && Whole(o["repeatCount"]) is { } n) c["repeatCount"] = Num(Clamp(n, MinRepeat, MaxRepeat));
        return c;
    }

    /// <summary>The step's type word when this version understands it, in the way the apps' own readers do: a step with a bad number or an unknown word is "not understood" (kept, never played).</summary>
    public static string? KnownType(JsonNode? step)
    {
        if (step is not JsonObject o || Str(o["type"]) is not { } type) return null;
        bool OptionalWord(string key, string[] allowed) => !o.ContainsKey(key) || (Str(o[key]) is { } s && allowed.Contains(s));
        switch (type)
        {
            case "key": return Whole(o["usage"]) != null && OptionalWord("action", KeyActions) ? type : null;
            case "text": return Str(o["text"]) != null ? type : null;
            case "wait": return Whole(o["ms"]) != null ? type : null;
            case "mouse":
                if (Str(o["button"]) is not { } b || !MouseButtons.Contains(b) || !OptionalWord("action", MouseActions)) return null;
                if (o.ContainsKey("count") && Whole(o["count"]) == null) return null;
                return type;
            case "scroll":
                if (o.ContainsKey("x") && Whole(o["x"]) == null) return null;
                if (o.ContainsKey("y") && Whole(o["y"]) == null) return null;
                return type;
            case "action": return Str(Get(o["action"], "kind")) != null ? type : null;
            default: return null;
        }
    }

    /// <summary>Whether a step does anything when it plays.</summary>
    public static bool Plays(JsonNode? step)
    {
        if (KnownType(step) is not { } type || step is not JsonObject o) return false;
        switch (type)
        {
            case "key": return Whole(o["usage"]) is { } u && u >= MinUsage && u <= MaxUsage;
            case "text": return !string.IsNullOrEmpty(Str(o["text"]));
            case "wait": case "mouse": return true;
            case "scroll": return (Whole(o["x"]) ?? 0) != 0 || (Whole(o["y"]) ?? 0) != 0;
            default: return ActionKinds.Contains(Str(Get(o["action"], "kind")) ?? "");
        }
    }

    /// <summary>The fields of a step that a person may not want shared: a typed text, the target of a launch, a typed-text action or a shell command.</summary>
    public static List<string> SensitiveFields(JsonNode? step)
    {
        var fields = new List<string>();
        if (step is not JsonObject o) return fields;
        switch (Str(o["type"]))
        {
            case "text": if (!string.IsNullOrEmpty(Str(o["text"]))) fields.Add("text"); break;
            case "action":
                var spec = o["action"];
                if (Str(Get(spec, "kind")) is { } kind && SensitiveActionKinds.Contains(kind) && !string.IsNullOrEmpty(Str(Get(spec, "target")))) fields.Add("action.target");
                break;
        }
        return fields;
    }

    public static bool ContainsSensitive(JsonNode? raw) => (Arr(Get(raw, "steps")) ?? new JsonArray()).Any(s => SensitiveFields(s).Count > 0);

    /// <summary>What is worth saying about a macro that is not an error: the same sentences as the Mac Macros page. Never what a step types or presses.</summary>
    public static List<string> Problems(JsonNode? raw)
    {
        var o = Canonical(raw);
        var steps = ((JsonArray)o["steps"]!).ToList();
        var outList = new List<string>();
        if (steps.Count == 0) outList.Add("This macro has no steps yet.");
        if (steps.Count > MaxSteps) outList.Add($"A macro can have at most {MaxSteps} steps. Only the first {MaxSteps} will play.");
        var unknown = steps.Count(s => KnownType(s) == null);
        if (unknown > 0) outList.Add($"{unknown} step{(unknown == 1 ? " is" : "s are")} not understood by this version of Perch. {(unknown == 1 ? "It is" : "They are")} kept, and skipped when the macro plays.");
        var skipped = steps.Count(s => KnownType(s) == "action" && !ActionKinds.Contains(Str(Get(Get(s, "action"), "kind")) ?? ""));
        if (skipped > 0) outList.Add($"{skipped} action step{(skipped == 1 ? " uses" : "s use")} an action a macro may not run (a shell command or another macro). {(skipped == 1 ? "It is" : "They are")} skipped.");
        if (steps.Count > 0 && !steps.Take(MaxSteps).Any(Plays)) outList.Add("None of the steps can play, so this macro does nothing.");
        return outList;
    }

    /// <summary>A macro as <c>GET /v2/macros/{ref}</c> shows it.</summary>
    public static JsonObject View(JsonNode? raw, int bindings, bool running)
    {
        var o = Canonical(raw);
        o["bindingCount"] = bindings;
        o["running"] = running;
        o["containsSensitive"] = ContainsSensitive(raw);
        o["problems"] = new JsonArray(Problems(raw).Select(p => (JsonNode?)JsonValue.Create(p)).ToArray());
        return o;
    }

    /// <summary>One row of <c>GET /v2/macros</c>.</summary>
    public static JsonObject ListEntry(JsonNode? raw, int bindings, bool running)
    {
        var o = Canonical(raw);
        return new JsonObject
        {
            ["id"] = o["id"]!.DeepClone(), ["name"] = o["name"]!.DeepClone(), ["mode"] = o["mode"]!.DeepClone(), ["stepCount"] = ((JsonArray)o["steps"]!).Count,
            ["bindingCount"] = bindings, ["running"] = running, ["containsSensitive"] = ContainsSensitive(raw),
        };
    }

    // ---- checking what a client sends

    private static void Add(List<JsonObject> problems, string path, string code, string message, JsonNode? allowed = null, double? min = null, double? max = null) =>
        problems.Add(Failure.Problem(path, code, message, allowed, min, max));

    private static JsonArray Words(IEnumerable<string> words) => new(words.Select(w => (JsonNode?)JsonValue.Create(w)).ToArray());

    private static readonly Dictionary<string, HashSet<string>> StepMembers = new()
    {
        ["key"] = new() { "type", "usage", "action" }, ["text"] = new() { "type", "text" }, ["wait"] = new() { "type", "ms" },
        ["mouse"] = new() { "type", "button", "action", "count" }, ["scroll"] = new() { "type", "x", "y" }, ["action"] = new() { "type", "action" },
    };

    /// <summary>
    /// One step the way a client sends it, checked strictly and written in its normal form. Out of range is refused, never clamped. <paramref name="tolerate"/> lists members to let through that the step
    /// type does not define (the ones a step already holds when it is edited in place).
    /// </summary>
    public static JsonObject? NormaliseStep(JsonNode? step, string path, List<JsonObject> problems, ISet<string>? tolerate = null)
    {
        tolerate ??= new HashSet<string>();
        if (step is not JsonObject o) { Add(problems, path, "wrong-type", "A step is an object such as {\"type\":\"wait\",\"ms\":100}."); return null; }
        if (Str(o["type"]) is not { } type) { Add(problems, $"{path}.type", "missing-member", "A step needs a type.", Words(StepTypes)); return null; }
        if (!StepMembers.TryGetValue(type, out var members)) { Add(problems, $"{path}.type", "not-allowed", $"\"{type}\" is not a step type.", Words(StepTypes)); return null; }
        var before = problems.Count;
        foreach (var key in o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal))
            if (!members.Contains(key) && !tolerate.Contains(key)) Add(problems, $"{path}.{key}", "unknown-member", $"A {type} step has no \"{key}\".");
        var outObj = new JsonObject { ["type"] = type };
        foreach (var key in tolerate) if (!members.Contains(key) && o[key] is { } extra) outObj[key] = extra.DeepClone();

        string? Word(string key, string[] allowed, string? dflt)
        {
            if (!o.ContainsKey(key)) { if (dflt == null) Add(problems, $"{path}.{key}", "missing-member", $"A {type} step needs \"{key}\".", Words(allowed)); return dflt; }
            if (Str(o[key]) is not { } s || !allowed.Contains(s)) { Add(problems, $"{path}.{key}", "not-allowed", $"\"{key}\" is one of {string.Join(", ", allowed)}.", Words(allowed)); return null; }
            return s;
        }
        long? Number(string key, long lo, long hi, long? dflt)
        {
            if (!o.ContainsKey(key)) { if (dflt == null) Add(problems, $"{path}.{key}", "missing-member", $"A {type} step needs \"{key}\".", null, lo, hi); return dflt; }
            if (Whole(o[key]) is not { } n) { Add(problems, $"{path}.{key}", "wrong-type", $"\"{key}\" is a whole number.", null, lo, hi); return null; }
            if (n < lo || n > hi) { Add(problems, $"{path}.{key}", "out-of-range", $"\"{key}\" is from {lo} to {hi}.", null, lo, hi); return null; }
            return n;
        }

        switch (type)
        {
            case "key":
                if (Number("usage", MinUsage, MaxUsage, null) is { } u) outObj["usage"] = Num(u);
                if (Word("action", KeyActions, "tap") is { } ka) outObj["action"] = ka;
                break;
            case "text":
                if (o.ContainsKey("text"))
                {
                    if (Str(o["text"]) is { } s) { if (s.Length == 0) Add(problems, $"{path}.text", "empty", "A text step needs some text to type."); else outObj["text"] = s; }
                    else Add(problems, $"{path}.text", "wrong-type", "\"text\" is a string.");
                }
                else Add(problems, $"{path}.text", "missing-member", "A text step needs \"text\".");
                break;
            case "wait":
                if (Number("ms", MinWaitMs, MaxWaitMs, null) is { } ms) outObj["ms"] = Num(ms);
                break;
            case "mouse":
                if (Word("button", MouseButtons, null) is { } b) outObj["button"] = b;
                var action = Word("action", MouseActions, "click");
                if (action != null) outObj["action"] = action;
                if (action == "click") { if (Number("count", MinClick, MaxClick, 1) is { } c) outObj["count"] = Num(c); }
                else if (o.ContainsKey("count")) Add(problems, $"{path}.count", "not-allowed", "\"count\" is only for a click.");
                break;
            case "scroll":
                var x = Number("x", -MaxScrollLines, MaxScrollLines, 0);
                var y = Number("y", -MaxScrollLines, MaxScrollLines, 0);
                if (x != null && y != null)
                {
                    if (x == 0 && y == 0) Add(problems, path, "empty", "A scroll step has to scroll somewhere: give x or y.");
                    outObj["x"] = Num(x.Value); outObj["y"] = Num(y.Value);
                }
                break;
            default: // action
                if (o["action"] is not JsonObject spec) { Add(problems, $"{path}.action", "missing-member", "An action step needs \"action\", an object such as {\"kind\":\"shortcut\",...}."); break; }
                if (Str(spec["kind"]) is not { } kind) { Add(problems, $"{path}.action.kind", "missing-member", "The action needs a kind.", Words(ActionKinds)); break; }
                if (!ActionKinds.Contains(kind))
                {
                    Add(problems, $"{path}.action.kind", "not-allowed",
                        kind is "shell" or "macro" ? $"A macro may not run {(kind == "shell" ? "a shell command" : "another macro")}." : $"\"{kind}\" is not an action a macro step can run.", Words(ActionKinds));
                    break;
                }
                outObj["action"] = spec.DeepClone();
                break;
        }
        return problems.Count == before ? outObj : null;
    }

    /// <summary>A whole list of steps. More than 500 is refused.</summary>
    public static JsonArray? NormaliseSteps(JsonArray list, string path, List<JsonObject> problems)
    {
        if (list.Count > MaxSteps) { Add(problems, path, "too-many", $"A macro can have at most {MaxSteps} steps.", null, null, MaxSteps); return null; }
        var before = problems.Count;
        var outList = new JsonArray();
        for (var i = 0; i < list.Count; i++) if (NormaliseStep(list[i], $"{path}[{i}]", problems) is { } n) outList.Add(n);
        return problems.Count == before ? outList : null;
    }

    /// <summary>Edits to the steps of one macro, in order: <c>add</c> (<c>step</c>, optional <c>at</c>), <c>remove</c> (<c>at</c>), <c>move</c> (<c>from</c>, <c>to</c>), <c>edit</c> (<c>at</c>, <c>set</c>).</summary>
    public static JsonArray? ApplyOps(JsonArray ops, JsonArray steps, List<JsonObject> problems)
    {
        var list = steps.Select(s => s?.DeepClone()).ToList();
        var before = problems.Count;
        for (var i = 0; i < ops.Count; i++)
        {
            var path = $"ops[{i}]";
            if (ops[i] is not JsonObject o) { Add(problems, path, "wrong-type", "An edit is an object such as {\"op\":\"remove\",\"at\":2}."); continue; }
            var kinds = new[] { "add", "remove", "move", "edit" };
            if (Str(o["op"]) is not { } kind || !kinds.Contains(kind)) { Add(problems, $"{path}.op", "not-allowed", "\"op\" is one of add, remove, move, edit.", Words(kinds)); continue; }
            var allowed = kind == "add" ? new[] { "op", "step", "at" } : kind == "remove" ? new[] { "op", "at" } : kind == "move" ? new[] { "op", "from", "to" } : new[] { "op", "at", "set" };
            foreach (var key in o.Select(kv => kv.Key).OrderBy(k => k, StringComparer.Ordinal)) if (!allowed.Contains(key)) Add(problems, $"{path}.{key}", "unknown-member", $"{kind} has no \"{key}\".");
            int? Index(string key, int hi)
            {
                if (!o.ContainsKey(key)) { Add(problems, $"{path}.{key}", "missing-member", $"{kind} needs \"{key}\" (a step number from 0).", null, 0, Math.Max(hi, 0)); return null; }
                if (Whole(o[key]) is not { } n) { Add(problems, $"{path}.{key}", "wrong-type", $"\"{key}\" is a whole number.", null, 0, Math.Max(hi, 0)); return null; }
                if (n < 0 || n > hi) { Add(problems, $"{path}.{key}", "out-of-range", $"There is no step {n}: the macro has {list.Count}.", null, 0, Math.Max(hi, 0)); return null; }
                return (int)n;
            }
            switch (kind)
            {
                case "add":
                {
                    var at = list.Count;
                    if (o.ContainsKey("at")) { if (Index("at", list.Count) is not { } n) continue; at = n; }
                    if (!o.ContainsKey("step")) { Add(problems, $"{path}.step", "missing-member", "add needs \"step\"."); continue; }
                    if (NormaliseStep(o["step"], $"{path}.step", problems) is { } added) list.Insert(at, added);
                    break;
                }
                case "remove":
                    if (Index("at", list.Count - 1) is { } r) list.RemoveAt(r);
                    break;
                case "move":
                {
                    var from = Index("from", list.Count - 1);
                    var to = Index("to", list.Count - 1);
                    if (from != null && to != null) { var s = list[from.Value]; list.RemoveAt(from.Value); list.Insert(to.Value, s); }
                    break;
                }
                default:
                {
                    if (Index("at", list.Count - 1) is not { } at) continue;
                    if (o["set"] is not JsonObject changes) { Add(problems, $"{path}.set", "missing-member", "edit needs \"set\", the members to change."); continue; }
                    var merged = (JsonObject)list[at]!.DeepClone();
                    if (Str(changes["type"]) is { } t && t != Str(merged["type"])) { Add(problems, $"{path}.set.type", "not-allowed", "A step cannot change its type: remove it and add another."); continue; }
                    foreach (var kv in changes) merged[kv.Key] = kv.Value?.DeepClone();
                    // Moving a mouse step off "click" drops its count (a click's count is not meant for down or up).
                    if (Str(merged["type"]) == "mouse" && Str(merged["action"]) is { } ma && ma != "click" && !changes.ContainsKey("count")) merged.Remove("count");
                    var held = new HashSet<string>(((JsonObject)list[at]!).Select(kv => kv.Key));
                    if (NormaliseStep(merged, $"{path}.set", problems, held) is { } edited) list[at] = edited;
                    break;
                }
            }
        }
        return problems.Count == before ? new JsonArray(list.ToArray()) : null;
    }

    /// <summary>
    /// Check a macro definition the way create and update take it, and build the macro. <paramref name="baseMacro"/> is the macro being changed (null for a new one). <paramref name="taken"/> are the other macros' names.
    /// </summary>
    public static JsonObject? Build(JsonObject body, JsonObject? baseMacro, IReadOnlyList<string> taken, string id, string defaultName, List<JsonObject> problems)
    {
        var before = problems.Count;
        var outObj = baseMacro != null ? (JsonObject)baseMacro.DeepClone()
            : new JsonObject { ["mode"] = "once", ["gapMs"] = 0, ["ifRunning"] = "ignore", ["steps"] = new JsonArray() };
        outObj["id"] = id;
        if (body.ContainsKey("name"))
        {
            if (Str(body["name"]) is { } s)
            {
                var trimmed = s.Trim();
                if (trimmed.Length == 0) Add(problems, "name", "empty", "A macro needs a name.");
                else if (trimmed.Length > MaxNameLength) Add(problems, "name", "too-long", $"A name is at most {MaxNameLength} characters.", null, null, MaxNameLength);
                else if (taken.Any(t => SameName(t, trimmed))) Add(problems, "name", "duplicate-name", $"There is a macro called \"{trimmed}\" already.");
                else outObj["name"] = trimmed;
            }
            else Add(problems, "name", "wrong-type", "\"name\" is a string.");
        }
        else if (baseMacro == null) outObj["name"] = UniqueName(defaultName, taken);
        if (body.ContainsKey("mode"))
        {
            if (Str(body["mode"]) is { } m && Modes.Contains(m)) outObj["mode"] = m;
            else Add(problems, "mode", "not-allowed", $"\"mode\" is one of {string.Join(", ", Modes)}.", Words(Modes));
        }
        void Number(string key, long lo, long hi)
        {
            if (!body.ContainsKey(key)) return;
            if (Whole(body[key]) is not { } n) { Add(problems, key, "wrong-type", $"\"{key}\" is a whole number.", null, lo, hi); return; }
            if (n < lo || n > hi) { Add(problems, key, "out-of-range", $"\"{key}\" is from {lo} to {hi}.", null, lo, hi); return; }
            outObj[key] = Num(n);
        }
        Number("repeatCount", MinRepeat, MaxRepeat);
        Number("gapMs", 0, MaxGapMs);
        if (body.ContainsKey("ifRunning"))
        {
            if (Str(body["ifRunning"]) is { } r && IfRunningValues.Contains(r)) outObj["ifRunning"] = r;
            else Add(problems, "ifRunning", "not-allowed", $"\"ifRunning\" is one of {string.Join(", ", IfRunningValues)}.", Words(IfRunningValues));
        }
        if (body.ContainsKey("steps"))
        {
            if (body["steps"] is JsonArray list) { if (NormaliseSteps(list, "steps", problems) is { } n) outObj["steps"] = n; }
            else Add(problems, "steps", "wrong-type", "\"steps\" is a list of steps.");
        }
        if (Str(outObj["mode"]) == "repeatCount" && Whole(outObj["repeatCount"]) == null) outObj["repeatCount"] = Num(DefaultRepeat);
        return problems.Count == before ? outObj : null;
    }

    // ---- export

    /// <summary>The macro as an export item: the file format only, with sensitive fields set to null and named in the step's <c>_redacted</c> unless <paramref name="includeSensitive"/>.</summary>
    public static JsonObject ExportItem(JsonNode? raw, bool includeSensitive)
    {
        var o = Canonical(raw);
        if (includeSensitive) return o;
        o["steps"] = new JsonArray(((JsonArray)o["steps"]!).Select(s => (JsonNode?)Redact(s)).ToArray());
        return o;
    }

    public static JsonNode? Redact(JsonNode? step)
    {
        var fields = SensitiveFields(step);
        if (fields.Count == 0 || step is not JsonObject src) return step?.DeepClone();
        var o = (JsonObject)src.DeepClone();
        foreach (var f in fields)
        {
            if (f == "text") o["text"] = null;
            else if (f == "action.target" && o["action"] is JsonObject spec) spec["target"] = null;
        }
        o["_redacted"] = Words(fields);
        return o;
    }

    /// <summary>The export file (<c>export-file.schema.json</c>).</summary>
    public static JsonObject ExportFile(IEnumerable<JsonNode> items, bool includeSensitive, string app, string version, string platform, string exportedAt)
    {
        var list = items.ToList();
        var sensitive = includeSensitive && list.Any(ContainsSensitive);
        return new JsonObject
        {
            ["format"] = "perch.export", ["version"] = 1, ["kind"] = "macros", ["exportedAt"] = exportedAt,
            ["source"] = new JsonObject { ["app"] = app, ["version"] = version, ["platform"] = platform, ["apiVersion"] = V2Options.ApiVersion },
            ["redacted"] = !includeSensitive, ["containsSensitive"] = sensitive,
            ["items"] = new JsonArray(list.Select(i => (JsonNode?)ExportItem(i, includeSensitive)).ToArray()),
        };
    }

    // ---- import

    public sealed class ImportOutcome
    {
        public required List<JsonObject> Plan { get; init; }
        public required JsonObject Summary { get; init; }
        /// <summary>The whole list after the import.</summary>
        public required List<JsonObject> NewList { get; init; }
        public required List<JsonObject> Changes { get; init; }
        /// <summary>The macros an import would overwrite.</summary>
        public required List<(string Id, string Name)> Replaced { get; init; }
        public bool WouldChange { get; init; }
    }

    private static List<string> RedactedPaths(JsonNode? item, int index)
    {
        var outList = new List<string>();
        var steps = Arr(Get(item, "steps")) ?? new JsonArray();
        for (var j = 0; j < steps.Count; j++)
            foreach (var f in (Arr(Get(steps[j], "_redacted")) ?? new JsonArray()).Select(Str).Where(f => f != null)) outList.Add($"file.items[{index}].steps[{j}].{f}");
        return outList;
    }

    /// <summary>
    /// Plan an import (which is also what a dry run returns) and, with nothing refused, the list that results. Items are tolerant: unknown members are kept, a malformed one is reported as invalid and the
    /// others still import. A file that was exported redacted is refused unless <paramref name="allowRedacted"/>. Throws an <see cref="ApiFailure"/> for a refusal.
    /// </summary>
    public static ImportOutcome PlanImport(JsonNode? file, string onConflict, bool allowRedacted, IReadOnlyList<JsonObject> existing, Func<string> newId)
    {
        var fileProblems = new List<JsonObject>();
        if (file is not JsonObject f) throw Failure.Validation("The file is not a Perch export.", Failure.Problem("file", "wrong-type", "Send the export file as the \"file\" member.")).Throw();
        if (Str(f["format"]) != "perch.export") Add(fileProblems, "file.format", "not-allowed", "This is not a Perch export file (format perch.export).");
        if (Whole(f["version"]) is { } v) { if (v != 1) Add(fileProblems, "file.version", "not-allowed", $"This export file is version {v}; this Perch reads version 1."); }
        else Add(fileProblems, "file.version", "missing-member", "The export file has no version.");
        if (Str(f["kind"]) is { } k) { if (k != "macros") Add(fileProblems, "file.kind", "wrong-kind", $"This file holds {k}, not macros."); }
        else Add(fileProblems, "file.kind", "missing-member", "The export file has no kind.");
        if (f["items"] is not JsonArray items) { Add(fileProblems, "file.items", "missing-member", "The export file has no items."); throw Failure.Validation("That is not a macro export file.", fileProblems.ToArray()).Throw(); }
        if (fileProblems.Count > 0) throw Failure.Validation("That is not a macro export file.", fileProblems.ToArray()).Throw();

        if (!allowRedacted)
        {
            var refused = new List<JsonObject>();
            for (var i = 0; i < items.Count; i++) foreach (var p in RedactedPaths(items[i], i)) Add(refused, p, "redacted", "This was removed when the file was exported.");
            if (refused.Count > 0)
                throw new Failure(ErrorCode.ValidationFailed, "The file was exported with the sensitive content removed.", new JsonObject { ["problems"] = new JsonArray(refused.Select(p => (JsonNode?)p).ToArray()) },
                    "Import with allowRedacted (--allow-redacted) to bring the rest in, with those fields empty.").Throw();
        }

        var list = existing.Select(m => (JsonObject)m.DeepClone()).ToList();
        var plan = new List<JsonObject>(); var changes = new List<JsonObject>(); var replaced = new List<(string Id, string Name)>();
        var counts = new Dictionary<string, int> { ["create"] = 0, ["skip"] = 0, ["replace"] = 0, ["rename"] = 0, ["invalid"] = 0 };
        int IndexOf(string id) => list.FindIndex(m => string.Equals((Str(m["id"]) ?? "").Trim(), id.Trim(), StringComparison.OrdinalIgnoreCase));
        List<string> Names() => list.Select(m => Str(m["name"]) ?? "").ToList();

        for (var i = 0; i < items.Count; i++)
        {
            var item = items[i];
            void Invalid(string message)
            {
                counts["invalid"]++;
                var shown = new JsonObject();
                shown["id"] = Str(Get(item, "id")); shown["name"] = Str(Get(item, "name"));
                plan.Add(new JsonObject { ["item"] = shown, ["action"] = "invalid", ["repaired"] = new JsonArray(), ["problems"] = Words(new[] { message }) });
            }
            if (item is not JsonObject src) { Invalid("This item is not a macro."); continue; }
            var o = (JsonObject)src.DeepClone();
            var name = Str(o["name"])?.Trim();
            if (string.IsNullOrEmpty(name)) { Invalid("The macro has no name."); continue; }
            if (o["steps"] is not JsonArray) { Invalid("The macro has no list of steps."); continue; }
            var repaired = new List<string>();
            o["name"] = name;
            var id = (Str(o["id"]) ?? "").ToLowerInvariant();
            if (!IsUuid(id)) { id = newId(); repaired.Add("a new id was made"); }
            o["id"] = id;
            if (Str(o["mode"]) is { } mode && !Modes.Contains(mode)) { o["mode"] = "once"; repaired.Add("the mode was not understood, so it is once"); }
            if (o.ContainsKey("mode") && Str(o["mode"]) == null) { o["mode"] = "once"; repaired.Add("the mode was not understood, so it is once"); }
            foreach (var (key, lo, hi) in new[] { ("repeatCount", (long)MinRepeat, (long)MaxRepeat), ("gapMs", 0L, (long)MaxGapMs) })
            {
                if (!o.ContainsKey(key)) continue;
                if (Whole(o[key]) is { } n) { if (n < lo || n > hi) { o[key] = Num(Clamp(n, lo, hi)); repaired.Add($"{key} was clamped to {lo} to {hi}"); } }
                else { o.Remove(key); repaired.Add($"{key} was not a whole number and was left out"); }
            }
            if (Str(o["ifRunning"]) is { } ir && !IfRunningValues.Contains(ir)) { o.Remove("ifRunning"); repaired.Add("ifRunning was not understood and was left out"); }
            var steps = ((JsonArray)o["steps"]!).Select(s => s?.DeepClone()).ToList();
            if (steps.Count > MaxSteps) { steps = steps.Take(MaxSteps).ToList(); repaired.Add($"the steps were cut to {MaxSteps}"); }
            for (var j = 0; j < steps.Count; j++)
            {
                if (steps[j] is not JsonObject so) continue;
                if (Str(so["type"]) == "wait" && Whole(so["ms"]) is { } ms && (ms < MinWaitMs || ms > MaxWaitMs)) { so["ms"] = Num(Clamp(ms, MinWaitMs, MaxWaitMs)); repaired.Add($"step {j + 1}: the wait was clamped to {MinWaitMs} to {MaxWaitMs} ms"); }
                if (Str(so["type"]) == "mouse" && Whole(so["count"]) is { } c && (c < MinClick || c > MaxClick)) { so["count"] = Num(Clamp(c, MinClick, MaxClick)); repaired.Add($"step {j + 1}: the click count was clamped to {MinClick} to {MaxClick}"); }
            }
            o["steps"] = new JsonArray(steps.ToArray());

            var conflict = IndexOf(id);
            var action = "create";
            string? newName = null, newIdValue = null;
            var target = (JsonObject)o.DeepClone();
            if (conflict >= 0)
            {
                switch (onConflict)
                {
                    case "replace": action = "replace"; break;
                    case "rename":
                    {
                        action = "rename";
                        newIdValue = newId(); target["id"] = newIdValue;
                        var unique = UniqueName(name, Names());
                        if (unique != name) { newName = unique; target["name"] = unique; }
                        break;
                    }
                    default: action = "skip"; break;
                }
            }
            if (action == "skip")
            {
                counts["skip"]++;
                plan.Add(new JsonObject { ["item"] = new JsonObject { ["id"] = id, ["name"] = name }, ["action"] = "skip", ["repaired"] = Words(repaired), ["problems"] = Words(Problems(o)) });
                continue;
            }
            // Redacted fields come in empty, and a replace never overwrites a field with one: it keeps what the macro held.
            var restored = false;
            if (allowRedacted)
            {
                var old = conflict >= 0 ? (Arr(Get(list[conflict], "steps")) ?? new JsonArray()) : new JsonArray();
                var rebuilt = new List<JsonNode?>();
                var targetSteps = ((JsonArray)target["steps"]!).ToList();
                for (var j = 0; j < targetSteps.Count; j++)
                {
                    var step = targetSteps[j];
                    if (step is not JsonObject so || Arr(so["_redacted"]) is not { Count: > 0 } marks) { rebuilt.Add(step?.DeepClone()); continue; }
                    var fields = marks.Select(Str).Where(x => x != null).Select(x => x!).ToList();
                    if (fields.Count == 0) { rebuilt.Add(step.DeepClone()); continue; }
                    var copy = (JsonObject)so.DeepClone();
                    copy.Remove("_redacted");
                    foreach (var field in fields)
                    {
                        JsonNode? kept = null;
                        if (action == "replace" && j < old.Count && Str(Get(old[j], "type")) == Str(copy["type"])) kept = field == "text" ? Get(old[j], "text") : Get(Get(old[j], "action"), "target");
                        if (field == "text") copy["text"] = kept?.DeepClone() ?? "";
                        else if (field == "action.target" && copy["action"] is JsonObject spec) { if (kept != null) spec["target"] = kept.DeepClone(); else spec.Remove("target"); }
                        if (kept != null) restored = true;
                    }
                    rebuilt.Add(copy);
                }
                target["steps"] = new JsonArray(rebuilt.ToArray());
                if (((JsonArray)src["steps"]!).Any(s => Arr(Get(s, "_redacted")) is { Count: > 0 }))
                    repaired.Add(restored ? "redacted fields kept what the macro held" : "redacted fields were left empty");
            }
            target.Remove("_redacted");
            var clean = CanonicalWithExtras(target);
            var entry = new JsonObject
            {
                ["item"] = new JsonObject { ["id"] = id, ["name"] = name }, ["action"] = action, ["repaired"] = Words(repaired), ["problems"] = Words(Problems(clean)),
            };
            if (newName != null) entry["newName"] = newName;
            if (newIdValue != null) entry["newId"] = newIdValue;
            plan.Add(entry);
            counts[action]++;
            if (action == "replace")
            {
                replaced.Add((Str(list[conflict]["id"]) ?? id, Str(list[conflict]["name"]) ?? ""));
                list[conflict] = clean;
                changes.Add(new JsonObject { ["action"] = "update", ["id"] = id, ["name"] = name });
            }
            else
            {
                list.Add(clean);
                changes.Add(new JsonObject { ["action"] = "import", ["id"] = clean["id"]!.DeepClone(), ["name"] = clean["name"]!.DeepClone() });
            }
        }
        var summary = new JsonObject { ["create"] = counts["create"], ["skip"] = counts["skip"], ["replace"] = counts["replace"], ["rename"] = counts["rename"], ["invalid"] = counts["invalid"] };
        return new ImportOutcome { Plan = plan, Summary = summary, NewList = list, Changes = changes, Replaced = replaced, WouldChange = counts["create"] + counts["replace"] + counts["rename"] > 0 };
    }
}
