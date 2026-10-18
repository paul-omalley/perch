namespace Perch.Pointer.Core;

/// <summary>
/// The hold-to-activate state machine (a port of ActivationGate.swift). Nothing appears when the button goes down. The gate opens
/// (the effect starts) only once the user has moved far enough or held long enough. A release before that is a short press: a
/// first one is a click, and a second one inside the double press window is a double press (cycle the effect).
/// Time is injected (monotonic seconds), so the whole thing is unit tested.
/// </summary>
public sealed class ActivationGate
{
    public enum Release
    {
        /// <summary>The button was released after the gate had opened.</summary>
        Active,
        /// <summary>A short press that was not part of a double press.</summary>
        Click,
        /// <summary>A second short press inside the double press window.</summary>
        DoublePress,
        /// <summary>The button was not down.</summary>
        None,
    }

    public GateConfig Config { get; set; }
    public bool IsDown { get; private set; }
    public bool IsActive { get; private set; }

    private double downTime;
    private double sumSquares;
    private double? lastShortPress;

    public ActivationGate(GateConfig? config = null) { Config = config ?? new GateConfig(); }

    public void ButtonDown(double t)
    {
        IsDown = true;
        IsActive = false;
        downTime = t;
        sumSquares = 0;
    }

    /// <summary>Feed raw movement. Returns true on the call that opens the gate.</summary>
    public bool Motion(double dx, double dy, double t)
    {
        if (!IsDown || IsActive) return false;
        sumSquares += dx * dx + dy * dy;
        return Evaluate(t);
    }

    /// <summary>Call periodically so a still hold can open the gate. Returns true on the call that opens it.</summary>
    public bool Tick(double t)
    {
        if (!IsDown || IsActive) return false;
        return Evaluate(t);
    }

    public Release ButtonUp(double t)
    {
        if (!IsDown) return Release.None;
        // A hold that crossed the threshold between ticks still counts as active.
        if (!IsActive) Evaluate(t);
        var wasActive = IsActive;
        IsDown = false;
        IsActive = false;
        sumSquares = 0;
        if (wasActive) return Release.Active;

        if (lastShortPress is { } last && t - last < Config.DoublePressWindow)
        {
            lastShortPress = null;
            return Release.DoublePress;
        }
        lastShortPress = t;
        return Release.Click;
    }

    /// <summary>Drop any in-flight state, for example when the display configuration changes or Perch is paused.</summary>
    public void Reset()
    {
        IsDown = false;
        IsActive = false;
        sumSquares = 0;
        lastShortPress = null;
    }

    private bool Evaluate(double t)
    {
        var farEnough = Math.Sqrt(sumSquares) > Config.StartDistance;
        var heldLongEnough = (t - downTime) > Config.HoldThreshold;
        if (farEnough || heldLongEnough)
        {
            IsActive = true;
            return true;
        }
        return false;
    }
}

/// <summary>Collects raw deltas between flushes (Logi sums queued deltas and applies them on a 20 ms timer rather than per report).</summary>
public struct MotionAccumulator
{
    private double dx, dy;

    public void Add(double ax, double ay) { dx += ax; dy += ay; }

    public (double Dx, double Dy) Drain()
    {
        var r = (dx, dy);
        dx = 0; dy = 0;
        return r;
    }

    public void Clear() { dx = 0; dy = 0; }
}
