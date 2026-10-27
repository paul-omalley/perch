namespace Perch.Macros.Core;

public enum MacroCommandKind
{
    /// <summary>Start a new run (after <see cref="MacroCommand.WaitForRunId"/> has finished, if it is set).</summary>
    Start,
    /// <summary>Stop a run now and let go of everything it holds.</summary>
    Cancel,
    /// <summary>The control that started the run was let go.</summary>
    Release,
}

/// <summary>What a press of a control did, for the one that wants to say so (the API's macro.run, which used to say "Started" whatever happened).</summary>
public enum MacroDownOutcome { Started, Restarted, Stopped, Ignored, Busy }

/// <param name="RunId">The run this is about (new for a start).</param>
/// <param name="Macro">The macro to play, for a start.</param>
/// <param name="ControlHeld">For a start: whether the control can be held (false for a wheel notch or gesture).</param>
/// <param name="WaitForRunId">For a start: a run of the same macro that is being stopped and must finish first, so its release of held keys cannot undo the new run's.</param>
public sealed record MacroCommand(MacroCommandKind Kind, int RunId, Macro? Macro = null, bool ControlHeld = false, int? WaitForRunId = null);

/// <summary>
/// The decisions about what a press or release of a macro's control means, with no threads in them: what "ifRunning" does, that a toggle
/// stops, that no more than 8 macros run at once, and which run a release belongs to. The runtime locks around it and carries out the commands.
/// </summary>
public sealed class MacroDispatcher
{
    private sealed class Run
    {
        public int Id;
        public string MacroId = "";
        public string Owner = "";
        public bool ControlHeld;
        public bool Cancelling;
    }

    private readonly List<Run> runs = new();
    private int nextId = 1;

    /// <summary>Runs started and not yet finished (including ones being stopped).</summary>
    public int ActiveCount => runs.Count;

    public bool IsRunning(string macroId) => runs.Any(r => Same(r.MacroId, macroId) && !r.Cancelling);

    public IReadOnlyList<int> RunIds => runs.Select(r => r.Id).ToList();

    /// <summary>What the last <see cref="Down"/> did (read under the same lock that made the call).</summary>
    public MacroDownOutcome LastOutcome { get; private set; } = MacroDownOutcome.Started;

    /// <summary>The ids (lower case) of the macros playing now: runs that are being stopped do not count.</summary>
    public IReadOnlyCollection<string> RunningMacroIds => runs.Where(r => !r.Cancelling).Select(r => r.MacroId.ToLowerInvariant()).Distinct().ToList();

    /// <summary>A control bound to <paramref name="macro"/> went down. <paramref name="owner"/> names the control (device and trigger).</summary>
    public IReadOnlyList<MacroCommand> Down(Macro macro, string owner, bool instant)
    {
        var commands = new List<MacroCommand>();
        LastOutcome = MacroDownOutcome.Started;
        var existing = runs.FirstOrDefault(r => Same(r.MacroId, macro.Id) && !r.Cancelling);
        if (existing != null)
        {
            if (macro.EffectiveMode == MacroModes.Toggle)
            {
                LastOutcome = MacroDownOutcome.Stopped;
                Cancel(existing, commands);
                return commands;
            }
            switch (macro.EffectiveIfRunning)
            {
                case MacroIfRunning.Stop: LastOutcome = MacroDownOutcome.Stopped; Cancel(existing, commands); return commands;
                case MacroIfRunning.Restart: LastOutcome = MacroDownOutcome.Restarted; Cancel(existing, commands); break;
                default: LastOutcome = MacroDownOutcome.Ignored; return commands;                       // ignore
            }
        }

        // Runs of this macro still finishing (after a stop or restart) hold their keys until they are done: start after the last of them.
        var previous = runs.LastOrDefault(r => Same(r.MacroId, macro.Id));
        // Runs of other macros each use a slot; this macro takes one slot however many of its own runs are still finishing.
        if (runs.Count(r => !Same(r.MacroId, macro.Id)) >= MacroLimits.MaxConcurrentRuns) { LastOutcome = MacroDownOutcome.Busy; return commands; }

        var run = new Run { Id = nextId++, MacroId = macro.Id, Owner = owner, ControlHeld = !instant };
        runs.Add(run);
        commands.Add(new MacroCommand(MacroCommandKind.Start, run.Id, macro, !instant, previous?.Id));
        return commands;
    }

    /// <summary>
    /// The API starts a macro as a job: it plays once, as a wheel notch would, whatever its mode says the next press does. Unlike a press it never stops or restarts a macro that is playing already:
    /// it refuses (<see cref="LastOutcome"/> is Ignored) and refuses when eight other macros are playing (Busy).
    /// </summary>
    public IReadOnlyList<MacroCommand> StartOnce(Macro macro, string owner)
    {
        var commands = new List<MacroCommand>();
        if (runs.Any(r => Same(r.MacroId, macro.Id) && !r.Cancelling)) { LastOutcome = MacroDownOutcome.Ignored; return commands; }
        if (runs.Count(r => !Same(r.MacroId, macro.Id)) >= MacroLimits.MaxConcurrentRuns) { LastOutcome = MacroDownOutcome.Busy; return commands; }
        var previous = runs.LastOrDefault(r => Same(r.MacroId, macro.Id));
        var run = new Run { Id = nextId++, MacroId = macro.Id, Owner = owner, ControlHeld = false };
        runs.Add(run);
        commands.Add(new MacroCommand(MacroCommandKind.Start, run.Id, macro, false, previous?.Id));
        LastOutcome = MacroDownOutcome.Started;
        return commands;
    }

    /// <summary>A control went up. Runs it started stop looping (a repeatWhileHeld macro finishes its pass).</summary>
    public IReadOnlyList<MacroCommand> Up(string owner)
    {
        var commands = new List<MacroCommand>();
        foreach (var r in runs.Where(r => r.Owner == owner && r.ControlHeld && !r.Cancelling))
        {
            r.ControlHeld = false;
            commands.Add(new MacroCommand(MacroCommandKind.Release, r.Id));
        }
        return commands;
    }

    /// <summary>The player has finished a run (however it ended).</summary>
    public void Finished(int runId) => runs.RemoveAll(r => r.Id == runId);

    /// <summary>Stop every run (paused, resumed from sleep, quitting, the Stop all button).</summary>
    public IReadOnlyList<MacroCommand> StopAll()
    {
        var commands = new List<MacroCommand>();
        foreach (var r in runs.ToList()) Cancel(r, commands);
        return commands;
    }

    /// <summary>Stop the runs of one macro.</summary>
    public IReadOnlyList<MacroCommand> Stop(string macroId)
    {
        var commands = new List<MacroCommand>();
        foreach (var r in runs.Where(r => Same(r.MacroId, macroId)).ToList()) Cancel(r, commands);
        return commands;
    }

    private static void Cancel(Run r, List<MacroCommand> commands)
    {
        if (r.Cancelling) return;
        r.Cancelling = true;
        commands.Add(new MacroCommand(MacroCommandKind.Cancel, r.Id));
    }

    private static bool Same(string a, string b) => string.Equals(a, b, StringComparison.OrdinalIgnoreCase);
}
