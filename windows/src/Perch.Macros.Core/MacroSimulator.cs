namespace Perch.Macros.Core;

/// <summary>An operation and the time (milliseconds since the run began) at which it is done.</summary>
public sealed record TimedOp(long AtMs, MacroOp Op);

/// <summary>
/// Plays a macro against a made-up clock and made-up button events, and reports what would be done and when. This is what
/// "deterministic" means for the planner: the same macro and the same events always give the same list. The tests use it, and
/// it is a handy way to see what a macro will do without Windows.
/// </summary>
public static class MacroSimulator
{
    public sealed record Script
    {
        /// <summary>False for a wheel notch or gesture, which has no "held".</summary>
        public bool ControlHeld { get; init; } = true;
        /// <summary>The time the control is let go, if it is.</summary>
        public long? ReleaseAtMs { get; init; }
        /// <summary>The time something stops the run (the toggle pressed again, Stop, Pause, quitting).</summary>
        public long? StopAtMs { get; init; }
    }

    public static List<TimedOp> Play(Macro macro, Script? script = null, int maxOps = 2_000_000)
    {
        script ??= new Script();
        var cursor = new MacroCursor(macro, script.ControlHeld);
        var result = new List<TimedOp>();
        long clock = 0;
        var releaseDone = false;
        while (result.Count < maxOps)
        {
            if (!releaseDone && script.ReleaseAtMs <= clock) { cursor.Release(); releaseDone = true; }
            if (script.StopAtMs <= clock) cursor.Stop();
            if (!cursor.TryNext(clock, out var op)) break;
            result.Add(new TimedOp(clock, op));
            if (op.Kind != MacroOpKind.Wait) continue;

            var end = clock + op.Ms;
            if (!releaseDone && script.ReleaseAtMs is { } r && r <= end) { cursor.Release(); releaseDone = true; }
            clock = script.StopAtMs is { } s && s <= end ? Math.Max(clock, s) : end;
        }
        return result;
    }

    /// <summary>The operations only, without times.</summary>
    public static List<MacroOp> Ops(Macro macro, Script? script = null) => Play(macro, script).Select(t => t.Op).ToList();
}
