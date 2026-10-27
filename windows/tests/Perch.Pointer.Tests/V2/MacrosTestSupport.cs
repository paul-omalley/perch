using System.Text.Json.Nodes;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// A fake of the app's side of the macros area, built from the <c>macros</c> member of a conformance host fixture (docs/conformance/hosts/macros.json): the macro list in memory, a player that finishes at
/// once, holds until stopped, or refuses, and the keyboards. Writes it applies are noted so a test can see them. Never types or clicks. Mirrors Tests/RemapperCoreTests/MacrosTestSupport.swift.
/// </summary>
internal sealed class FakeMacrosHost : IMacrosHost
{
    private readonly object gate = new();
    public List<JsonObject> List = new();
    public Dictionary<string, int> Bindings = new();
    public string RunMode = "instant";
    public int IdCounter = 1;
    public List<KeyboardBoardInfo> Boards = new();
    private readonly Dictionary<string, Action<string, int, int>> ends = new();
    public List<string> UndoMessages = new(), Stopped = new(), Started = new();
    public int EditCount;
    public Action OnChange = () => { };

    public FakeMacrosHost(JsonObject? fixture = null)
    {
        if (fixture == null) return;
        List = (fixture["list"] as JsonArray)?.OfType<JsonObject>().Select(o => (JsonObject)o.DeepClone()).ToList() ?? new();
        Bindings = (fixture["bindings"] as JsonObject)?.ToDictionary(kv => kv.Key.ToLowerInvariant(), kv => kv.Value!.GetValue<int>()) ?? new();
        RunMode = MacroApi.Str(fixture["runMode"]) ?? "instant";
        IdCounter = fixture["idStart"]?.GetValue<int>() ?? 1;
        Boards = (fixture["keyboards"] as JsonArray)?.OfType<JsonObject>().Select(b => new KeyboardBoardInfo(
            MacroApi.Str(b["id"]) ?? "", MacroApi.Str(b["name"]) ?? "", b["vendorId"]?.GetValue<int>() ?? 0, b["productId"]?.GetValue<int>() ?? 0, b["macrosRead"]?.GetValue<bool>() ?? true,
            b["macroCount"]?.GetValue<int>(), b["macroBufferSize"]?.GetValue<int>(),
            (b["slots"] as JsonArray)?.Select(slot => (IReadOnlyList<KeyboardMacroAction>)((slot as JsonArray) ?? new JsonArray()).OfType<JsonObject>().Select(a => new KeyboardMacroAction(
                MacroApi.Str(a["type"]) ?? "raw", MacroApi.Str(a["text"]), a["keycode"]?.GetValue<int>(), MacroApi.Str(a["key"]), a["ms"]?.GetValue<int>(),
                (a["bytes"] as JsonArray)?.Select(x => x!.GetValue<int>()).ToList())).ToList()).ToList() ?? new List<IReadOnlyList<KeyboardMacroAction>>())).ToList() ?? new();
    }

    public IReadOnlyList<JsonObject> Macros() => List.Select(o => (JsonObject)o.DeepClone()).ToList();
    public IReadOnlyDictionary<string, int> BindingCounts() => Bindings;
    public string NewMacroId() { lock (gate) return $"00000000-0000-4000-8000-{IdCounter++:x12}"; }

    public MacroEdit Edit(string source, bool apply, Func<IReadOnlyList<JsonObject>, IReadOnlyDictionary<string, int>, MacroEdit> body)
    {
        var edit = body(Macros(), Bindings);
        if (!apply || edit.NewList == null) return edit;
        EditCount++;
        foreach (var id in edit.Stop) StopRun(id);
        if (edit.UndoMessage != null) UndoMessages.Add(edit.UndoMessage);
        List = edit.NewList.Select(o => (JsonObject)o.DeepClone()).ToList();
        OnChange();
        return edit;
    }

    public ISet<string> RunningIds() { lock (gate) return new HashSet<string>(ends.Keys); }

    public MacroRunStart StartRun(JsonObject macro, Action<int, int, string> onStep, Action<string, int, int> onEnd)
    {
        var id = (MacroApi.Str(macro["id"]) ?? "").ToLowerInvariant();
        var steps = macro["steps"] as JsonArray ?? new JsonArray();
        var first = MacroApi.Str(MacroApi.Get(steps.FirstOrDefault(), "type")) ?? "unknown";
        switch (RunMode)
        {
            case "busy": return MacroRunStart.Busy;
            case "paused": return MacroRunStart.Paused;
            case "permission": return new MacroRunStart(MacroRunStartKind.NeedsPermission, "accessibility");
            case "hold":
                Started.Add(id);
                lock (gate) ends[id] = onEnd;
                onStep(1, steps.Count, first);
                return MacroRunStart.Started;
            default:
                Started.Add(id);
                onStep(1, steps.Count, first);
                onEnd("completed", 1, 20);
                return MacroRunStart.Started;
        }
    }

    public bool StopRun(string id)
    {
        var key = id.ToLowerInvariant();
        Action<string, int, int>? end;
        lock (gate) { if (!ends.TryGetValue(key, out end)) return false; ends.Remove(key); }
        Stopped.Add(key);
        end("stopped", 0, 500);
        return true;
    }

    public int StopAllRuns()
    {
        string[] ids; lock (gate) ids = ends.Keys.ToArray();
        foreach (var id in ids) StopRun(id);
        return ids.Length;
    }

    public IReadOnlyList<KeyboardBoardInfo> Keyboards() => Boards;
}

internal static class MacrosConformance
{
    /// <summary>The macros area for a conformance fixture: the fake host built from its <c>macros</c> member (an empty one when it has none, so the area is always there).</summary>
    public static void Attach(Dictionary<Type, object> services, JsonObject fixture) => services[typeof(IMacrosHost)] = new FakeMacrosHost(fixture["macros"] as JsonObject);
}
