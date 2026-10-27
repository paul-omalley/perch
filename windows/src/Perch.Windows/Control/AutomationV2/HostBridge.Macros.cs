using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using Perch.Core.Config;
using Perch.Keyboards.Core;
using Perch.Macros;
using Perch.Macros.Core;
using Perch.Platform;
using Perch.Platform.Ui;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;
using Perch.Windows.Engine;

namespace Perch.Windows.Control.AutomationV2;

/// <summary>
/// The macros area bound to the app (contract section 15): reads and writes the macro list through the same engine call the Macros page uses (<c>UpdateConfig</c>: one config change, the revision and the
/// events follow from it), plays macros through the same runtime a bound button uses, and reads keyboard macros from the keyboards feature. The module itself (<see cref="MacrosModule"/>) is pure and lives in
/// <c>Perch.Pointer.Core</c>; this is its host. Mirrors <c>MacrosHostModule.swift</c> on the Mac.
/// </summary>
internal sealed class MacrosHostPart : IMacrosHost
{
    private readonly PerchEngine engine;
    private int apiEdits;                       // edits the API is making itself: it publishes their macro.changed, so the config observer skips them
    private readonly object watchGate = new();
    private Dictionary<string, (string Name, string Json)> last = new();
    private readonly Dictionary<string, (string Action, string Name)> pending = new();
    private System.Threading.Timer? flush;
    private V2Services? services;

    public MacrosHostPart(PerchEngine engine) { this.engine = engine; }

    // ---- the UI thread

    private static T OnUi<T>(Func<T> work)
    {
        var dispatcher = Application.Current?.Dispatcher ?? throw new Failure(ErrorCode.NotRunning, "Perch is still starting.", null, "Try again in a moment.").Throw();
        if (dispatcher.CheckAccess()) return work();
        var op = dispatcher.InvokeAsync(work);
        try
        {
            if (!op.Task.Wait(TimeSpan.FromSeconds(10))) throw new Failure(ErrorCode.Busy, "Perch's main thread did not answer in time.", null, "Try again in a moment.").Throw();
            return op.Task.Result;
        }
        catch (AggregateException e) when (e.InnerException != null)
        {
            System.Runtime.ExceptionServices.ExceptionDispatchInfo.Capture(e.InnerException).Throw();
            throw;
        }
    }

    // ---- the saved macros

    private static JsonObject ToJson(Macro m)
    {
        if (m.UnreadableOriginal is { } original) return JsonNode.Parse(original.GetRawText()) as JsonObject ?? new JsonObject { ["id"] = m.Id, ["name"] = m.Name };
        var o = (JsonNode.Parse(ConfigJson.Serialize(m)) as JsonObject) ?? new JsonObject();
        // What plays, not what happens to be written: the effective values, as the Mac's reader gives them.
        o["id"] = m.Id; o["name"] = m.Name;
        o["mode"] = m.EffectiveMode;
        if (m.EffectiveMode == MacroModes.RepeatCount) o["repeatCount"] = m.EffectiveRepeatCount; else o.Remove("repeatCount");
        o["gapMs"] = m.EffectiveGapMs;
        o["ifRunning"] = m.EffectiveIfRunning;
        return o;
    }

    private static Macro ToMacro(JsonObject json)
    {
        try
        {
            var m = ConfigJson.Deserialize<Macro>(json.ToJsonString());
            if (m != null) return m;
        }
        catch (JsonException) { }
        return new Macro { Id = MacroApi.Str(json["id"]) ?? "", Name = MacroApi.Str(json["name"]) ?? "Unreadable macro", UnreadableOriginal = JsonSerializer.SerializeToElement(json) };
    }

    private static List<JsonObject> List(AppConfig config) => MacroStore.Read(config).Select(ToJson).ToList();

    private static Dictionary<string, int> Counts(AppConfig config) =>
        MacroStore.References(config).GroupBy(r => r.MacroId.ToLowerInvariant()).ToDictionary(g => g.Key, g => g.Count());

    public IReadOnlyList<JsonObject> Macros()
    {
        var config = engine.Config;
        if (MacroStore.SectionIsUnreadable(config)) throw new Failure(ErrorCode.Internal, "The macros in config.json could not be read.", null, "Perch leaves them as they are: fix the file or restore a backup.").Throw();
        return List(config);
    }

    public IReadOnlyDictionary<string, int> BindingCounts() => Counts(engine.Config);

    public string NewMacroId() => MacroStore.NewId();

    public MacroEdit Edit(string source, bool apply, Func<IReadOnlyList<JsonObject>, IReadOnlyDictionary<string, int>, MacroEdit> body) => OnUi(() =>
    {
        var config = engine.Config;
        if (apply && MacroStore.SectionIsUnreadable(config)) throw new Failure(ErrorCode.Internal, "The macros in config.json could not be read.", null, "Perch leaves them as they are: fix the file or restore a backup.").Throw();
        var edit = body(List(config), Counts(config));
        if (!apply || edit.NewList == null) return edit;
        var macros = edit.NewList.Select(ToMacro).ToList();
        // A macro that is deleted or replaced stops playing first, as it does from the Macros page.
        foreach (var id in edit.Stop) MacrosFeature.StopAndWait(id);
        var undo = ConfigUndo.Capture(new[] { ConfigUndo.Slice.Macros }, config);
        var updated = MacroStore.Edit(config, list => { list.Clear(); list.AddRange(macros); });
        Interlocked.Increment(ref apiEdits);
        try { engine.UpdateConfig(updated); }
        finally { Interlocked.Decrement(ref apiEdits); }
        lock (watchGate) last = Snapshot(engine.Config);
        if (edit.UndoMessage != null) UndoableEdit.Offer(engine, edit.UndoMessage, back => undo.Restore(back));
        return edit;
    });

    // ---- playing

    public ISet<string> RunningIds() => new HashSet<string>(MacrosFeature.RunningIds(), StringComparer.OrdinalIgnoreCase);

    public MacroRunStart StartRun(JsonObject macro, Action<int, int, string> onStep, Action<string, int, int> onEnd)
    {
        var result = MacrosFeature.StartApi(ToMacro(macro), onStep, s => onEnd(s.Ending, s.Passes, s.DurationMs));
        return result switch
        {
            MacroApiStartKind.Started => MacroRunStart.Started,
            MacroApiStartKind.Busy => MacroRunStart.Busy,
            MacroApiStartKind.Empty => MacroRunStart.Empty,
            MacroApiStartKind.Paused => MacroRunStart.Paused,
            _ => throw new Failure(ErrorCode.NotRunning, "The Macros feature is not running.", null, "Try again in a moment.").Throw(),
        };
    }

    public bool StopRun(string id) => MacrosFeature.StopAndWait(id);

    public int StopAllRuns() => MacrosFeature.StopAllAndWait();

    // ---- keyboard macros

    public IReadOnlyList<KeyboardBoardInfo> Keyboards()
    {
        var source = KeyboardSync.Source;
        if (source == null) return Array.Empty<KeyboardBoardInfo>();
        var boards = new List<KeyboardBoardInfo>();
        foreach (var kind in source.Connected())
        {
            var state = source.CurrentState(kind);
            var macros = source.CurrentMacros(kind);
            var read = state != null || macros != null;
            var count = state?.MacroCount ?? macros?.Count;
            var ids = ViaDefinitionImport.IdsOfKind(kind);
            var slots = new List<IReadOnlyList<KeyboardMacroAction>>();
            if (read)
            {
                var decoded = macros != null ? ViaMacros.Decode(macros.Data, macros.Count) : Enumerable.Range(0, count ?? 0).Select(_ => new List<MacroAction>()).ToList();
                foreach (var actions in decoded) slots.Add(actions.Select(Describe).ToList());
            }
            boards.Add(new KeyboardBoardInfo(kind, source.TitleOf(kind), ids?.VendorId ?? state?.VendorID ?? 0, ids?.ProductId ?? state?.ProductID ?? 0, read, read ? count : null, macros?.Data.Length, slots));
        }
        return boards.OrderBy(b => b.Name, StringComparer.OrdinalIgnoreCase).ThenBy(b => b.Id, StringComparer.OrdinalIgnoreCase).ToList();
    }

    private static KeyboardMacroAction Describe(MacroAction a) => a.Kind switch
    {
        MacroKind.Text => new KeyboardMacroAction("text", Text: a.Text),
        MacroKind.Tap => new KeyboardMacroAction("tap", Keycode: a.Key, Key: ViaKeycodeNames.Name(a.Key)),
        MacroKind.Down => new KeyboardMacroAction("down", Keycode: a.Key, Key: ViaKeycodeNames.Name(a.Key)),
        MacroKind.Up => new KeyboardMacroAction("up", Keycode: a.Key, Key: ViaKeycodeNames.Name(a.Key)),
        MacroKind.Delay => new KeyboardMacroAction("delay", Ms: a.Milliseconds),
        _ => new KeyboardMacroAction("raw", Bytes: a.Bytes.Select(b => (int)b).ToList()),
    };

    // ---- macro.changed for a change someone made in the Macros page (or sync, or undo)

    /// <summary>
    /// Start watching the macro list: whenever the config changes and the macros differ, tell event clients which macro was created, changed or deleted. Changes the API makes itself are published by
    /// the module with the source that made them, so they are skipped here. A burst of edits (typing a name) becomes one event per macro, a moment after the last.
    /// </summary>
    public void Start(V2Services s)
    {
        services = s;
        lock (watchGate) last = Snapshot(engine.Config);
        engine.ConfigChanged += OnConfigChanged;
    }

    private static Dictionary<string, (string Name, string Json)> Snapshot(AppConfig config)
    {
        var map = new Dictionary<string, (string, string)>(StringComparer.OrdinalIgnoreCase);
        try { foreach (var m in MacroStore.Read(config)) map[m.Id] = (m.Name, m.UnreadableOriginal?.GetRawText() ?? ConfigJson.Serialize(m)); }
        catch (Exception) { }
        return map;
    }

    private void OnConfigChanged()
    {
        try
        {
            if (Volatile.Read(ref apiEdits) > 0 || services == null) return;
            var now = Snapshot(engine.Config);
            lock (watchGate)
            {
                var before = last; last = now;
                foreach (var change in MacroChanges.Diff(before.ToDictionary(kv => kv.Key, kv => kv.Value), now.ToDictionary(kv => kv.Key, kv => kv.Value)))
                {
                    var merged = MacroChanges.Merge(pending.TryGetValue(change.Id, out var was) ? new MacroChange(change.Id, was.Action, was.Name) : null, change);
                    pending[change.Id] = (merged.Action, merged.Name);
                }
                if (pending.Count > 0) flush ??= new System.Threading.Timer(_ => Flush(), null, 400, System.Threading.Timeout.Infinite);
            }
        }
        catch (Exception e) { Log.Warn("Automation: macro change watch failed: " + e.Message); }
    }

    private void Flush()
    {
        Dictionary<string, (string Action, string Name)> batch;
        lock (watchGate) { batch = new Dictionary<string, (string, string)>(pending); pending.Clear(); flush?.Dispose(); flush = null; }
        var s = services;
        if (s == null) return;
        foreach (var (id, c) in batch.OrderBy(b => b.Key, StringComparer.Ordinal))
            s.Events.Publish("macro.changed", new JsonObject { ["action"] = c.Action, ["id"] = id, ["name"] = c.Name, ["revision"] = s.Revision.Current, ["source"] = "ui" });
    }
}
