using System.Text.Json.Nodes;
using Perch.Core.Config;

namespace Perch.Pointer.Core.V2;

// The bindings as the API sees them: the base list and the profiles of the shared file format, with the scope rules of the config (AppConfig.ScopeChain, OwnBindings, SetOwnBindings, Resolve) written once over
// JSON so the Mac module does the same sums on the same shapes. Pure. Mirrors BindingTable.swift.

/// <summary>One binding with where it lives.</summary>
public sealed record BindingRecord(BindingScope Scope, string? AppName, TriggerRef Trigger, JsonNode Stored, int Order)
{
    public string Id => BindingCodec.BindingId(Scope.Device, Scope.App, Trigger);
}

public static class BindingTable
{
    public static JsonObject ScopeJson(BindingScope s)
    {
        var o = new JsonObject();
        if (s.Device != null) o["device"] = s.Device;
        if (s.App != null) o["app"] = s.App;
        return o;
    }

    /// <summary>Most specific first: device and app together, the app on any device, the device in any app, then everything.</summary>
    public static List<BindingScope> ScopeChain(BindingScope scope)
    {
        var chain = new List<BindingScope>();
        if (scope.Device != null && scope.App != null) chain.Add(scope);
        if (scope.App != null) chain.Add(new BindingScope(null, scope.App));
        if (scope.Device != null) chain.Add(new BindingScope(scope.Device, null));
        chain.Add(new BindingScope());
        return chain;
    }

    private static string? Opt(JsonNode? n) => Jx.Str(n) is { Length: > 0 } s ? s : null;

    public static BindingScope ProfileScope(JsonNode p) => new(Opt(p["device"]), Opt(p["app"]));

    public static int ProfileIndex(BindingSnapshot snap, BindingScope scope) => snap.Profiles.FindIndex(p => ProfileScope(p) == scope);

    /// <summary>The bindings stored for exactly this scope, with no inheritance.</summary>
    public static List<JsonNode> Own(BindingSnapshot snap, BindingScope scope)
    {
        if (scope.IsEverything) return snap.Base.ToList();
        var i = ProfileIndex(snap, scope);
        return i < 0 ? new List<JsonNode>() : (snap.Profiles[i]["bindings"] as JsonArray)?.Where(n => n != null).Select(n => n!).ToList() ?? new List<JsonNode>();
    }

    /// <summary>Replace the bindings stored for exactly this scope. A device-only profile with nothing in it is dropped; an app profile is kept so the app stays in the list.</summary>
    public static void SetOwn(BindingSnapshot snap, BindingScope scope, IEnumerable<JsonNode> list, string? appName = null)
    {
        var l = list.Select(n => n.DeepClone()).ToList();
        if (scope.IsEverything) { snap.Base = l; return; }
        var i = ProfileIndex(snap, scope);
        if (i >= 0)
        {
            var p = (JsonObject)snap.Profiles[i].DeepClone();
            p["bindings"] = new JsonArray(l.Select(n => (JsonNode?)n).ToArray());
            if (appName != null) p["appName"] = appName;
            if (l.Count == 0 && scope.App == null) snap.Profiles.RemoveAt(i); else snap.Profiles[i] = p;
        }
        else if (l.Count > 0 || scope.App != null)
        {
            var p = new JsonObject();
            if (scope.Device != null) p["device"] = scope.Device;
            if (scope.App != null) p["app"] = scope.App;
            if (appName != null) p["appName"] = appName;
            p["bindings"] = new JsonArray(l.Select(n => (JsonNode?)n).ToArray());
            snap.Profiles.Add(p);
        }
    }

    public static TriggerRef? TriggerOf(JsonNode b) => BindingCodec.TriggerOf(b["trigger"]);

    /// <summary>Every scope that holds bindings or an app profile: the base first, then the profiles in file order.</summary>
    public static List<(BindingScope Scope, string? AppName, List<JsonNode> Bindings)> Scopes(BindingSnapshot snap)
    {
        var o = new List<(BindingScope, string?, List<JsonNode>)>();
        if (snap.Base.Count > 0) o.Add((new BindingScope(), null, snap.Base.ToList()));
        foreach (var p in snap.Profiles) o.Add((ProfileScope(p), Jx.Str(p["appName"]), (p["bindings"] as JsonArray)?.Where(n => n != null).Select(n => n!).ToList() ?? new List<JsonNode>()));
        return o;
    }

    /// <summary>Every binding, in the order of <see cref="Scopes"/>, each with its place in its scope's list. A binding whose trigger cannot be read is left out (it cannot be addressed).</summary>
    public static List<BindingRecord> Records(BindingSnapshot snap)
    {
        var o = new List<BindingRecord>();
        foreach (var (scope, appName, list) in Scopes(snap))
        {
            var seen = new HashSet<TriggerRef>();
            for (var i = 0; i < list.Count; i++)
            {
                if (TriggerOf(list[i]) is not { } t || !seen.Add(t)) continue;
                o.Add(new BindingRecord(scope, appName, t, list[i], i + 1));
            }
        }
        return o;
    }

    public static BindingRecord? Find(BindingSnapshot snap, string? device, string? app, TriggerRef trigger) =>
        Records(snap).FirstOrDefault(r => r.Scope == new BindingScope(device, app) && r.Trigger == trigger);

    /// <summary>For each control, the binding that decides it when <paramref name="device"/> is used in <paramref name="app"/>, with the scope it came from. A passthrough reads as none.</summary>
    public static List<(BindingRecord Record, string Source)> Effective(BindingSnapshot snap, string device, string? app)
    {
        var all = Records(snap);
        var want = new BindingScope(device, app);
        var winner = new Dictionary<TriggerRef, BindingRecord>();
        var order = new List<TriggerRef>();
        foreach (var s in Enumerable.Reverse(ScopeChain(want)))          // least specific first, so a more specific scope overwrites
            foreach (var r in all.Where(r => r.Scope == s))
            {
                if (Jx.Str(r.Stored["action"]?["kind"]) == "passthrough") { winner.Remove(r.Trigger); continue; }
                if (!winner.ContainsKey(r.Trigger)) order.Add(r.Trigger);
                winner[r.Trigger] = r;
            }
        return order.Where(winner.ContainsKey).Select(t => (winner[t], SourceName(winner[t].Scope, want))).ToList();
    }

    /// <summary><c>own</c>, <c>inherited-app</c>, <c>inherited-device</c> or <c>inherited-global</c>.</summary>
    public static string SourceName(BindingScope scope, BindingScope wanted)
    {
        if (scope == wanted) return "own";
        if (scope.IsEverything) return "inherited-global";
        if (scope.Device == null) return "inherited-app";
        return "inherited-device";
    }

    // ---- views

    public static string DefaultControlName(TriggerRef t) => t.Kind switch
    {
        "hidBit" => t.Value switch { 0 => "Left click", 1 => "Right click", 2 => "Middle click", 3 => "Back", 4 => "Forward", _ => $"Button {t.Value + 1}" },
        "wheel" => t.Value is >= 0 and < 4 ? new[] { "Wheel up", "Wheel down", "Tilt left", "Tilt right" }[t.Value] : $"Wheel {t.Value}",
        "key" => $"Key {t.Value}",
        "control" => "Control 0x" + t.Value.ToString("x"),
        _ => $"Gesture {t.Value}",
    };

    public static JsonObject TriggerView(TriggerRef t, IEnumerable<ControlFact> controls)
    {
        var name = controls.FirstOrDefault(c => c.Kind == t.Kind && c.Value == t.Value)?.Name ?? DefaultControlName(t);
        return new JsonObject { ["id"] = BindingCodec.TriggerId(t), ["kind"] = t.Kind, ["value"] = t.Value, ["name"] = name };
    }

    public static JsonObject ScopeView(BindingScope s, string? appName)
    {
        var o = ScopeJson(s);
        if (s.App != null && appName != null) o["appName"] = appName;
        return o;
    }

    /// <summary>A binding as <c>binding show</c> and <c>binding list</c> print it.</summary>
    public static JsonObject View(BindingRecord r, IEnumerable<ControlFact> controls, ActionContext ctx, string? source = null)
    {
        var action = r.Stored["action"] ?? new JsonObject { ["kind"] = "none" };
        var o = new JsonObject
        {
            ["id"] = r.Id, ["scope"] = ScopeView(r.Scope, r.AppName), ["trigger"] = TriggerView(r.Trigger, controls), ["action"] = BindingCodec.ActionView(action, ctx), ["order"] = r.Order,
            ["note"] = Jx.Str(r.Stored["note"]),
        };
        var problems = new List<string>();
        if (ctx.Support(action) is { } reason) problems.Add(reason);
        if (Jx.Str(action["kind"]) == "macro" && !ctx.Macros.Any(m => string.Equals(m.Id, Jx.Str(action["target"]) ?? "", StringComparison.OrdinalIgnoreCase))) problems.Add("The macro this plays has been deleted.");
        o["valid"] = problems.Count == 0;
        if (problems.Count > 0) o["problems"] = Jx.Strings(problems);
        if (BindingCodec.IsSensitive(action)) o["containsSensitive"] = true;
        if (source != null) o["source"] = source;
        return o;
    }

    // ---- editing

    public static JsonObject Make(TriggerRef trigger, JsonNode action, string? note)
    {
        var o = new JsonObject { ["trigger"] = BindingCodec.StoredTrigger(trigger), ["action"] = action.DeepClone() };
        if (note != null) o["note"] = note;
        return o;
    }

    public static List<JsonNode> Moved(IReadOnlyList<JsonNode> list, int from, int to)
    {
        var l = list.ToList();
        var item = l[from];
        l.RemoveAt(from);
        l.Insert(Math.Min(Math.Max(to, 0), l.Count), item);
        return l;
    }
}
