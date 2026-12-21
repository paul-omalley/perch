namespace Perch.Pointer.Core.Momentum;

/// <summary>What the driver knows at the moment of trackpad lift, apart from velocity.</summary>
public readonly record struct LaunchContext(bool PadLive, bool FingersDown, bool ButtonHeld, double SecondsSinceMouseMotion, bool AppDisabled, bool Busy);

/// <summary>Pure cursor-coast launch policy ported from CoastLaunchPolicy.swift.</summary>
public static class CoastLaunchPolicy
{
    public const double MaximumAge = 0.12;
    public const double MouseQuietPeriod = 0.25;
    public const double SlowestMinimumSpeed = 2_400.0;
    public const double FastestMinimumSpeed = 240.0;
    public const double MaximumSpeed = 84_000.0;

    public static double MinimumSpeed(double sensitivity)
    {
        var t = double.IsNaN(sensitivity) || double.IsInfinity(sensitivity) ? new MomentumTuning().Sensitivity : Math.Clamp(sensitivity, 0, 1);
        return SlowestMinimumSpeed * Math.Pow(FastestMinimumSpeed / SlowestMinimumSpeed, t);
    }

    public static (double Vx, double Vy)? Launch(ReleaseVelocity? v, LaunchContext ctx, CursorMomentum s)
    {
        if (!s.Enabled || ctx.Busy || !ctx.PadLive || ctx.FingersDown || ctx.ButtonHeld || ctx.AppDisabled ||
            ctx.SecondsSinceMouseMotion < MouseQuietPeriod || v is not { } vel || !vel.Touched || vel.Age > MaximumAge ||
            !double.IsFinite(vel.Vx) || !double.IsFinite(vel.Vy))
            return null;
        var speed = Math.Sqrt(vel.Vx * vel.Vx + vel.Vy * vel.Vy);
        if (speed < MinimumSpeed(s.Tuning.Sensitivity) || speed > MaximumSpeed) return null;
        return (vel.Vx, vel.Vy);
    }
}
