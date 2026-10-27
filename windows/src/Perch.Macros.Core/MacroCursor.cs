namespace Perch.Macros.Core;

/// <summary>
/// The playing of one macro run, one operation at a time, with no clock and no Windows in it. The player asks for the next operation, does it
/// (sleeping through a wait), and asks again, telling the cursor how many milliseconds have passed since the run began. The loop rules,
/// the 10 ms floor, the 10 minute cap, and letting go of every key and button still held are all decided here, so they can be tested.
///
/// <see cref="Release"/> and <see cref="Stop"/> may be called from any thread; everything else belongs to the thread that plays.
/// </summary>
public sealed class MacroCursor
{
    private enum Phase { Playing, Gap, Epilogue, Done }

    private readonly IReadOnlyList<MacroOp> pass;
    private readonly int[] stepOf;
    private readonly string mode;
    private readonly int repeatCount;
    private readonly int gapMs;
    private readonly bool controlHeldAtStart;
    private readonly Queue<MacroOp> queue = new();
    private readonly List<(bool Mouse, int Id)> held = new();
    private volatile bool released, stopped;
    private Phase phase = Phase.Playing;
    private int opIndex;

    /// <param name="macro">The macro to play. It is read once; later edits do not change this run.</param>
    /// <param name="controlHeld">
    /// True if the control that started it can be held (a mouse button). A wheel notch or gesture cannot, so a repeatWhileHeld macro
    /// started by one plays once.
    /// </param>
    public MacroCursor(Macro macro, bool controlHeld)
    {
        var planned = MacroPlanner.PassSteps(macro);
        pass = planned.Select(p => p.Op).ToList();
        stepOf = planned.Select(p => p.Step).ToArray();
        mode = macro.EffectiveMode;
        repeatCount = macro.EffectiveRepeatCount;
        gapMs = macro.EffectiveGapMs;
        controlHeldAtStart = controlHeld;
    }

    /// <summary>The control was let go. A repeatWhileHeld macro finishes its current pass and stops.</summary>
    public void Release() => released = true;

    /// <summary>Stop now: the next operation is the release of everything still held, then the run is over.</summary>
    public void Stop() => stopped = true;

    public bool StopRequested => stopped;
    public bool IsDone => phase == Phase.Done;
    /// <summary>How many complete passes have been played.</summary>
    public int PassesCompleted { get; private set; }
    public bool EndedByCap { get; private set; }
    /// <summary>The (zero-based) step the operation last returned by <see cref="TryNext"/> came from, or -1 when it was not one of a step's (a pause between passes, the letting go at the end).</summary>
    public int CurrentStep { get; private set; } = -1;

    /// <summary>The keys and buttons that are down right now (usages for keys, <see cref="MacroMouseButton"/> values for buttons).</summary>
    public IReadOnlyList<(bool Mouse, int Id)> Held => held.ToList();

    /// <summary>
    /// The next operation, or false when the run is over. <paramref name="nowMs"/> is the time since the run began, used for the 10 minute cap.
    /// A wait that would run past the cap is shortened so the run ends on time.
    /// </summary>
    public bool TryNext(long nowMs, out MacroOp op)
    {
        while (true)
        {
            if (phase == Phase.Done) { op = null!; return false; }
            if (phase != Phase.Epilogue)
            {
                if (stopped) BeginEpilogue();
                else if (nowMs >= MacroLimits.MaxRunMs) { EndedByCap = true; BeginEpilogue(); }
            }

            if (queue.Count > 0)
            {
                CurrentStep = -1;
                op = Track(Clamp(queue.Dequeue(), nowMs));
                return true;
            }

            switch (phase)
            {
                case Phase.Epilogue:
                    phase = Phase.Done;
                    continue;

                case Phase.Gap:
                    // The gap has been waited out. Look at the control again: if it was let go during the gap, the run is over.
                    if (!ShouldContinue()) { BeginEpilogue(); continue; }
                    phase = Phase.Playing;
                    opIndex = 0;
                    continue;

                default:
                    if (pass.Count == 0) { BeginEpilogue(); continue; }        // nothing in it can play: never spin on an empty pass
                    if (opIndex < pass.Count)
                    {
                        CurrentStep = stepOf[opIndex];
                        op = Track(Clamp(pass[opIndex++], nowMs));
                        return true;
                    }
                    PassesCompleted++;
                    if (!ShouldContinue()) { BeginEpilogue(); continue; }
                    queue.Enqueue(MacroOp.Wait(Math.Max(MacroLimits.MinLoopIntervalMs, gapMs)));
                    phase = Phase.Gap;
                    continue;
            }
        }
    }

    private bool ShouldContinue() => mode switch
    {
        MacroModes.RepeatCount => PassesCompleted < repeatCount,
        MacroModes.RepeatWhileHeld => controlHeldAtStart && !released,
        MacroModes.Toggle => true,                       // only Stop ends it
        _ => false,
    };

    private void BeginEpilogue()
    {
        phase = Phase.Epilogue;
        queue.Clear();
        for (var i = held.Count - 1; i >= 0; i--)
            queue.Enqueue(held[i].Mouse ? MacroOp.MouseUp((MacroMouseButton)held[i].Id) : MacroOp.KeyUp(held[i].Id));
    }

    private static MacroOp Clamp(MacroOp op, long nowMs)
    {
        if (op.Kind != MacroOpKind.Wait) return op;
        var remaining = MacroLimits.MaxRunMs - nowMs;
        return op.Ms > remaining ? MacroOp.Wait((int)Math.Max(1, remaining)) : op;
    }

    private MacroOp Track(MacroOp op)
    {
        switch (op.Kind)
        {
            case MacroOpKind.KeyDown: if (!held.Contains((false, op.Usage))) held.Add((false, op.Usage)); break;
            case MacroOpKind.KeyUp: held.Remove((false, op.Usage)); break;
            case MacroOpKind.MouseDown: if (!held.Contains((true, (int)op.Button))) held.Add((true, (int)op.Button)); break;
            case MacroOpKind.MouseUp: held.Remove((true, (int)op.Button)); break;
        }
        return op;
    }
}
