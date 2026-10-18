namespace Perch.Macros.Core;

/// <summary>
/// Turns the key presses of a recording into steps: a <c>key</c> step for each press and release, and a <c>wait</c> step for each gap
/// (rounded to 10 ms, or a fixed 50 ms when the person turned "Keep my timing" off). A key that is still held when recording stops is
/// let go at the end, so a macro never leaves a key stuck. Nothing here touches the config: the page applies the result when the person stops.
/// </summary>
public sealed class MacroRecorderLogic
{
    private readonly bool keepTiming;
    private readonly int maxSteps;
    private readonly List<MacroStep> steps = new();
    private readonly List<int> heldOrder = new();
    private ulong? lastNs;

    public MacroRecorderLogic(bool keepTiming, int maxSteps = MacroLimits.MaxSteps)
    {
        this.keepTiming = keepTiming;
        this.maxSteps = maxSteps;
    }

    public int Count => steps.Count;
    public bool IsFull { get; private set; }

    /// <summary>
    /// Add one key press or release. <paramref name="timeNs"/> is the time of the event in nanoseconds (only the differences matter).
    /// Returns true if it was recorded. A repeat of a key that is already down, a release of a key that was never pressed here, and
    /// anything that is not a key Windows can play are ignored.
    /// </summary>
    public bool Add(int usage, bool down, ulong timeNs)
    {
        if (!UsageKeys.IsKeyboardUsage(usage) || !UsageKeys.IsSupported(usage)) return false;
        var isHeld = heldOrder.Contains(usage);
        if (down && isHeld) return false;                    // auto-repeat
        if (!down && !isHeld) return false;                  // pressed before recording began

        var gap = Gap(timeNs);
        var needed = (gap > 0 ? 1 : 0) + 1;
        var heldAfter = heldOrder.Count + (down ? 1 : -1);
        if (steps.Count + needed + heldAfter > maxSteps) { IsFull = true; return false; }

        if (gap > 0) steps.Add(MacroStep.Wait(gap));
        steps.Add(MacroStep.Key(usage, down ? KeyActions.Down : KeyActions.Up));
        if (down) heldOrder.Add(usage); else heldOrder.Remove(usage);
        lastNs = timeNs;
        return true;
    }

    private int Gap(ulong timeNs)
    {
        if (lastNs is not { } last) return 0;                // no wait before the first key
        if (!keepTiming) return MacroLimits.FixedRecordGapMs;
        var ms = timeNs > last ? (timeNs - last) / 1_000_000.0 : 0;
        var rounded = (int)Math.Min(MacroLimits.MaxWaitMs, Math.Round(ms / 10.0, MidpointRounding.AwayFromZero) * 10);
        return rounded < MacroLimits.MinWaitMs ? 0 : rounded;
    }

    /// <summary>The recorded steps, with a release for every key still held (last pressed, first released).</summary>
    public List<MacroStep> Finish()
    {
        var result = steps.Select(s => s.Clone()).ToList();
        for (var i = heldOrder.Count - 1; i >= 0; i--) result.Add(MacroStep.Key(heldOrder[i], KeyActions.Up));
        return result;
    }
}
