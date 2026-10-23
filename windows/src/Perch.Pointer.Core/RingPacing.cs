namespace Perch.Pointer.Core;

/// <summary>
/// How often the cursor ring's frame timer needs to run. While anything moves (the pointer, a click, a spring, a fade, a ripple) it runs
/// every <see cref="ActiveMs"/>. When nothing is happening it drops to <see cref="RestMs"/>, which only polls the pointer, the buttons and the lens
/// key (three cheap calls) and draws nothing; a change takes it straight back to the fast rate and draws on that same tick, so the ring is at
/// most one slow tick (one frame at 60 Hz) late at the first movement and never lags once the pointer is moving.
/// </summary>
public static class RingPacing
{
    public const int ActiveMs = 8, RestMs = 16;

    /// <summary>Seconds a pulse for attention must be at least away before the slow rate is allowed (so it starts on time).</summary>
    public const double AttentionLead = 0.1;

    /// <summary>
    /// True when the next tick can be the slow one.
    /// <paramref name="frameChanged"/>: the pointer moved, the colour, size, opacity or scale differs from what is on screen, or the settings changed.
    /// <paramref name="settled"/>: the click springs and the pulse have come to rest. <paramref name="alphaSettled"/>: the fade has reached its target.
    /// <paramref name="secondsToAttention"/>: seconds until the next attention pulse is due, or null when there is none.
    /// </summary>
    public static bool CanRest(bool frameChanged, bool buttonDown, bool rippleActive, bool settled, bool alphaSettled, double? secondsToAttention) =>
        !frameChanged && !buttonDown && !rippleActive && settled && alphaSettled && !(secondsToAttention is { } s && s < AttentionLead);

    public static int IntervalMs(bool rest) => rest ? RestMs : ActiveMs;

    /// <summary>Seconds until the next attention pulse is due: it fires when the pointer has rested for <paramref name="every"/> and the last pulse was that long ago. Null for never.</summary>
    public static double? SecondsToAttention(double? every, double sinceMove, double sinceLastPulse) =>
        every is { } e ? Math.Max(e - sinceMove, e - sinceLastPulse) : null;

    /// <summary>How often, while resting, to put the ring's window back on top of other topmost windows (it did so every frame while it moved).</summary>
    public const double RaiseEverySeconds = 0.5;
}
