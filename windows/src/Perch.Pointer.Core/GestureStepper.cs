namespace Perch.Pointer.Core;

/// <summary>
/// Continuous mouse-style gesture stepper ported from macOS GestureStepper.swift.
/// Drops initial click settle motion, applies a dead zone, fires immediately at threshold, and repeats after axis pauses.
/// </summary>
public sealed class GestureStepper
{
    public const double TapFraction = 0.75;
    public const double DefaultSettle = 0.12;
    public const double DefaultDeadZone = 25;
    public const double DefaultRepeatPauseX = 0.4;
    public const double DefaultRepeatPauseY = 0.3;

    public double Threshold { get; set; }
    public double Settle { get; }
    public double DeadZone { get; }
    public double RepeatPauseX { get; }
    public double RepeatPauseY { get; }

    public double NetX { get; private set; }
    public double NetY { get; private set; }
    private double peak;
    private double began;
    private GestureDirection? lastDirection;
    private double lastFired;
    public bool HasFired { get; private set; }

    public GestureStepper(double threshold = GestureSpeed.Standard, double settle = DefaultSettle,
        double deadZone = DefaultDeadZone, double repeatPauseX = DefaultRepeatPauseX, double repeatPauseY = DefaultRepeatPauseY)
    {
        Threshold = threshold;
        Settle = settle;
        DeadZone = deadZone;
        RepeatPauseX = repeatPauseX;
        RepeatPauseY = repeatPauseY;
    }

    public void Begin(double time)
    {
        began = time;
        NetX = 0; NetY = 0; peak = 0;
        lastDirection = null;
        lastFired = 0;
        HasFired = false;
    }

    public double EffectiveDeadZone => Math.Min(DeadZone, 0.5 * Threshold);
    public bool IsInDeadZone => Math.Sqrt(NetX * NetX + NetY * NetY) < EffectiveDeadZone;

    public GestureDirection? Move(double dx, double dy, double time)
    {
        if (time - began < Settle) return null;

        NetX += dx; NetY += dy;

        GestureDirection? paused = null;
        if (lastDirection is { } last && time - lastFired < PauseFor(last) - 1e-9)
        {
            paused = last;
            switch (last)
            {
                case GestureDirection.Right: NetX = Math.Min(NetX, Threshold); break;
                case GestureDirection.Left: NetX = Math.Max(NetX, -Threshold); break;
                case GestureDirection.Down: NetY = Math.Min(NetY, Threshold); break;
                case GestureDirection.Up: NetY = Math.Max(NetY, -Threshold); break;
            }
        }

        var distance = Math.Sqrt(NetX * NetX + NetY * NetY);
        if (distance >= EffectiveDeadZone) peak = Math.Max(peak, distance);

        if (Direction() is not { } d || d == paused) return null;
        HasFired = true;
        lastDirection = d;
        lastFired = time;
        NetX = 0; NetY = 0;
        return d;
    }

    public bool IsTap(double time) => !HasFired && peak < TapFraction * Threshold;

    private double PauseFor(GestureDirection d) =>
        d is GestureDirection.Left or GestureDirection.Right ? RepeatPauseX : RepeatPauseY;

    private GestureDirection? Direction()
    {
        var ax = Math.Abs(NetX);
        var ay = Math.Abs(NetY);
        var major = Math.Max(ax, ay);
        var minor = Math.Max(0, Math.Min(ax, ay) - EffectiveDeadZone);
        if (major < Threshold || major < minor * GestureRecognizer.Dominance) return null;
        if (ax >= ay) return NetX > 0 ? GestureDirection.Right : GestureDirection.Left;
        return NetY > 0 ? GestureDirection.Down : GestureDirection.Up;
    }
}
