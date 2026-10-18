using System.Diagnostics;
using Perch.Core.Config;
using Perch.Core.Input;
using Perch.Macros.Core;
using Perch.Platform;
using Perch.Platform.Features;

namespace Perch.Macros;

/// <summary>
/// Runs macros. A press of a bound control reaches <see cref="Handler"/> on the engine's worker thread; it only decides (through the pure
/// <see cref="MacroDispatcher"/>) and hands the playing to the macro's own background thread, so nothing here ever blocks a hook.
/// Every run ends by letting go of whatever it holds: when it finishes, when it is stopped, and when Perch is paused, resumed from sleep or quits.
/// Nothing about a macro's steps, text or keys is ever logged: only "started", "finished" or "stopped" with the first 8 characters of its id.
/// </summary>
internal sealed class MacroRuntime
{
    private sealed class RunHandle
    {
        public int Id;
        public string MacroId = "";
        public MacroCursor Cursor = null!;
        public readonly ManualResetEventSlim Wake = new(false);
        public readonly ManualResetEventSlim Done = new(false);
        public RunHandle? WaitFor;
        public Thread? Thread;
    }

    private sealed class Handler : IFeatureActionHandler
    {
        private readonly MacroRuntime rt;
        public Handler(MacroRuntime rt) { this.rt = rt; }
        public string Kind => MacroKinds.Kind;
        public void Down(ActionSpec action, TriggerEvent source) => rt.OnDown(action, source);
        public void Up(ActionSpec action, TriggerEvent source) => rt.OnUp(source);
    }

    private readonly IPerchHost host;
    private readonly object gate = new();
    private readonly MacroDispatcher dispatcher = new();
    private readonly Dictionary<int, RunHandle> runs = new();
    private Dictionary<string, Macro>? cache;
    private bool started;

    public MacroRuntime(IPerchHost host) { this.host = host; }

    /// <summary>Raised (on a background thread) whenever a run starts or ends, so a page can show what is running.</summary>
    public event Action? RunsChanged;

    public void Start()
    {
        if (started) return;
        started = true;
        MacroKinds.Register();
        host.RegisterActionHandler(new Handler(this));
        host.ConfigChanged += OnConfigChanged;
        host.PausedChanged += OnPausedChanged;
        host.SystemResumed += OnResumed;
        Log.Info("Macros feature started");
    }

    public void Stop()
    {
        if (!started) return;
        started = false;
        host.ConfigChanged -= OnConfigChanged;
        host.PausedChanged -= OnPausedChanged;
        host.SystemResumed -= OnResumed;
        StopAll();
        // Give every run a moment to let go by itself, then let go of anything that is left.
        RunHandle[] pending;
        lock (gate) pending = runs.Values.ToArray();
        var deadline = Stopwatch.StartNew();
        foreach (var r in pending) r.Done.Wait(Math.Max(0, 1500 - (int)deadline.ElapsedMilliseconds));
        MacroInput.ReleaseAllHeld();
        Log.Info("Macros feature stopped");
    }

    private void OnConfigChanged() { lock (gate) cache = null; }

    /// <summary>Paused: stop everything at once, which lets go of every key and button.</summary>
    private void OnPausedChanged() { if (host.IsPaused) StopAll(); }

    /// <summary>Woke from sleep or the session came back: a release may have been lost, so stop everything.</summary>
    private void OnResumed() => StopAll();

    // ---- what the page asks

    public bool IsRunning(string macroId) { lock (gate) return dispatcher.IsRunning(macroId); }

    public int RunningCount { get { lock (gate) return dispatcher.ActiveCount; } }

    public void StopAll() { lock (gate) Execute(dispatcher.StopAll()); }

    public void Stop(string macroId) { lock (gate) Execute(dispatcher.Stop(macroId)); }

    /// <summary>Play the macro once from the editor, whatever its mode says. Does nothing if it is already running.</summary>
    public void Test(Macro macro)
    {
        var once = macro.Clone();
        once.Mode = MacroModes.Once;
        once.IfRunning = MacroIfRunning.Ignore;
        lock (gate) Execute(dispatcher.Down(once, "test:" + macro.Id, instant: true));
    }

    // ---- from the engine

    private void OnDown(ActionSpec action, TriggerEvent source)
    {
        try
        {
            if (host.IsPaused) return;
            var macro = Lookup(action.Target);
            if (macro == null) { Log.Info("Macro not found: " + Short(action.Target)); return; }
            if (macro.IsUnreadable) { Log.Info("Macro could not be read: " + Short(action.Target)); return; }
            lock (gate) Execute(dispatcher.Down(macro, Owner(source), source.Instant));
        }
        catch (Exception e) { Log.Error("Macro press failed", e); }
    }

    private void OnUp(TriggerEvent source)
    {
        try { lock (gate) Execute(dispatcher.Up(Owner(source))); }
        catch (Exception e) { Log.Error("Macro release failed", e); }
    }

    private static string Owner(TriggerEvent s) => $"{s.Device}|{s.Trigger?.Kind}:{s.Trigger?.Value}";

    private static string Short(string? id) => string.IsNullOrEmpty(id) ? "(none)" : id.Length <= 8 ? id : id[..8];

    private Macro? Lookup(string? id)
    {
        if (string.IsNullOrEmpty(id)) return null;
        Dictionary<string, Macro> map;
        lock (gate)
        {
            cache ??= BuildCache();
            map = cache;
        }
        return map.GetValueOrDefault(id.ToLowerInvariant());
    }

    private Dictionary<string, Macro> BuildCache()
    {
        var map = new Dictionary<string, Macro>(StringComparer.Ordinal);
        try
        {
            foreach (var m in MacroStore.Read(host.Config))
                if (!string.IsNullOrEmpty(m.Id)) map[m.Id.ToLowerInvariant()] = m;
        }
        catch (Exception e) { Log.Error("Could not read the macros", e); }
        return map;
    }

    // ---- carrying out the dispatcher's commands (always under the lock)

    private void Execute(IReadOnlyList<MacroCommand> commands)
    {
        foreach (var c in commands)
        {
            switch (c.Kind)
            {
                case MacroCommandKind.Start:
                {
                    var h = new RunHandle { Id = c.RunId, MacroId = c.Macro!.Id, Cursor = new MacroCursor(c.Macro, c.ControlHeld) };
                    if (c.WaitForRunId is { } w) runs.TryGetValue(w, out h.WaitFor);
                    runs[h.Id] = h;
                    h.Thread = new Thread(() => Play(h)) { IsBackground = true, Name = "Perch macro " + Short(h.MacroId) };
                    h.Thread.Start();
                    break;
                }
                case MacroCommandKind.Cancel:
                    if (runs.TryGetValue(c.RunId, out var cancel)) { cancel.Cursor.Stop(); cancel.Wake.Set(); }
                    break;
                case MacroCommandKind.Release:
                    if (runs.TryGetValue(c.RunId, out var release)) release.Cursor.Release();
                    break;
            }
        }
        if (commands.Count > 0) RaiseRunsChanged();
    }

    private void RaiseRunsChanged()
    {
        try { RunsChanged?.Invoke(); } catch (Exception) { }
    }

    // ---- one run, on its own thread

    private void Play(RunHandle h)
    {
        var stopped = false;
        try
        {
            // A run that replaces another waits for it to finish letting go, so the old release cannot undo the new press.
            h.WaitFor?.Done.Wait(5000);
            Log.Info("Macro started: " + Short(h.MacroId));
            var clock = Stopwatch.StartNew();
            while (h.Cursor.TryNext(clock.ElapsedMilliseconds, out var op)) Do(h, op);
            stopped = h.Cursor.StopRequested || h.Cursor.EndedByCap;
            if (h.Cursor.EndedByCap) Log.Warn("Macro stopped at the 10 minute limit: " + Short(h.MacroId));
        }
        catch (Exception e)
        {
            // The message is about the system call, never about the steps.
            Log.Error("Macro failed: " + Short(h.MacroId), e);
            stopped = true;
        }
        finally
        {
            try
            {
                // Whatever happened, let go of everything this run still holds.
                h.Cursor.Stop();
                while (h.Cursor.TryNext(0, out var op))
                    if (op.Kind is MacroOpKind.KeyUp or MacroOpKind.MouseUp) Do(h, op);
            }
            catch (Exception e) { Log.Error("Macro could not let go", e); }
            Log.Info((stopped ? "Macro stopped: " : "Macro finished: ") + Short(h.MacroId));
            h.Done.Set();
            lock (gate)
            {
                dispatcher.Finished(h.Id);
                runs.Remove(h.Id);
            }
            RaiseRunsChanged();
        }
    }

    private static void Do(RunHandle h, MacroOp op)
    {
        switch (op.Kind)
        {
            case MacroOpKind.Wait: h.Wake.Wait(op.Ms); break;
            case MacroOpKind.KeyDown: MacroInput.Key(op.Usage, up: false); break;
            case MacroOpKind.KeyUp: MacroInput.Key(op.Usage, up: true); break;
            case MacroOpKind.MouseDown: MacroInput.Mouse(op.Button, up: false); break;
            case MacroOpKind.MouseUp: MacroInput.Mouse(op.Button, up: true); break;
            case MacroOpKind.Wheel: MacroInput.Wheel(op.X, op.Y); break;
            case MacroOpKind.Text: if (op.Text != null) MacroInput.TypeText(op.Text, () => h.Cursor.StopRequested); break;
            case MacroOpKind.Action: if (op.Action != null) MacroActions.Run(op.Action); break;
        }
    }
}
