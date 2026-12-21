namespace Perch.Pointer.Core.Momentum;

/// <summary>Direct-Manipulation-safe trackpad scroll rules for Windows Precision Touchpads.</summary>
public static class TrackpadScrollRules
{
    public const double ContactWindow = 0.25;
    public const double MouseQuietPeriod = 0.25;
    public const double MaximumAge = 0.08;
    public const double SlowestMinimumSpeed = ScrollGlideRules.SlowestMinimumSpeed;
    public const double FastestMinimumSpeed = ScrollGlideRules.FastestMinimumSpeed;
    public const double MaximumSpeed = ScrollGlideRules.MaximumSpeed;

    public static bool IsPadScroll(double now, double? lastTwoFingerContact, double? lastMouseActivity)
    {
        if (!double.IsFinite(now) || lastTwoFingerContact is not { } touched) return false;
        var age = now - touched;
        if (age < 0 || age > ContactWindow) return false;
        if (lastMouseActivity is { } mouse && now - mouse < MouseQuietPeriod) return false;
        return true;
    }

    public static double MinimumSpeed(double sensitivity)
    {
        var t = double.IsNaN(sensitivity) || double.IsInfinity(sensitivity) ? new MomentumTuning().Sensitivity : Math.Clamp(sensitivity, 0, 1);
        return SlowestMinimumSpeed * Math.Pow(FastestMinimumSpeed / SlowestMinimumSpeed, t);
    }

    /// <summary>
    /// On Windows, only launch a synthetic touchpad inertia glide when WH_MOUSE_LL actually saw wheel events during
    /// a >= 2-finger gesture (never double Direct Manipulation inertia).
    /// </summary>
    public static (double Vx, double Vy)? Launch(ReleaseVelocity? v, ScrollMomentum momentum, bool appDisabled, bool sawWheelDuringGesture)
    {
        if (!momentum.Enabled || appDisabled || !sawWheelDuringGesture ||
            v is not { } vel || !vel.Touched || vel.Age > MaximumAge ||
            !double.IsFinite(vel.Vx) || !double.IsFinite(vel.Vy))
            return null;
        var speed = Math.Sqrt(vel.Vx * vel.Vx + vel.Vy * vel.Vy);
        if (speed < MinimumSpeed(momentum.Tuning.Sensitivity) || speed > MaximumSpeed) return null;
        return (vel.Vx, vel.Vy);
    }
}
