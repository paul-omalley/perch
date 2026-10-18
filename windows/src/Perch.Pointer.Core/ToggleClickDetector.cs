namespace Perch.Pointer.Core;

/// <summary>
/// One click toggles an effect on or off; a double click cycles to the next effect (a port of ToggleClickDetector.swift).
/// The first click of a double click looks exactly like a single click, so: turning on happens immediately on the first click;
/// turning off is deferred by the window, to see whether a second click follows. If it does, that was a double click: cycle the
/// effect and stay on. So only "off" can lag, by one window, and double clicking while the effect is on never flickers it.
/// Time is injected (monotonic seconds).
/// </summary>
public sealed class ToggleClickDetector
{
    public enum Action { None, TurnOn, TurnOff, Cycle }

    public double Window { get; set; }
    /// <summary>Whether the effect should currently be showing.</summary>
    public bool IsOn { get; private set; }
    /// <summary>True while a turn-off is waiting on a possible second click.</summary>
    public bool HasPendingOff => pendingOffAt != null;

    private double? lastClick;
    private double? pendingOffAt;

    public ToggleClickDetector(double window = 0.4) { Window = window; }

    /// <summary>A press of the toggle button.</summary>
    public Action Click(double t)
    {
        if (lastClick is { } last && t - last < Window)
        {
            // Second click of a double click.
            lastClick = null;
            pendingOffAt = null;
            IsOn = true;
            return Action.Cycle;
        }
        lastClick = t;
        if (IsOn)
        {
            pendingOffAt = t + Window;      // maybe a double click: wait and see
            return Action.None;
        }
        IsOn = true;
        return Action.TurnOn;
    }

    /// <summary>Call periodically so a deferred turn-off can fire.</summary>
    public Action Tick(double t)
    {
        if (pendingOffAt is not { } deadline || t < deadline) return Action.None;
        pendingOffAt = null;
        IsOn = false;
        return Action.TurnOff;
    }

    public void Reset()
    {
        IsOn = false;
        lastClick = null;
        pendingOffAt = null;
    }
}
