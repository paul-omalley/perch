using Perch.Core.Config;

namespace Perch.Pointer.Core.Momentum;

/// <summary>Scroll velocity tracking, ball touch watch, and scroll-glide launch/brake rules.</summary>
public sealed class ScrollReleaseTracker
{
    public const double Window = 0.08;
    private readonly ReleaseVelocityEstimator estimator = new(Window);
    private double x, y;
    private (double Monotonic, double Wall)? last;

    public void Add(int horizontal, int vertical, double monotonic, double wall)
    {
        if (last is { } l) estimator.NoteGap(wall - l.Wall, monotonic - l.Monotonic);
        last = (monotonic, wall);
        x += horizontal;
        y += vertical;
        estimator.Add(new MotionSample(x, y, horizontal, vertical, monotonic, true));
    }

    public void Reset()
    {
        estimator.Reset();
        x = 0; y = 0;
        last = null;
    }

    public ReleaseVelocity? Release(double now) => estimator.Release(now);
}

public sealed class BallTouchWatch
{
    public const double QuietGap = 0.12;
    private double? last;

    public void Launched(double time) => last = time;
    public void Reset() => last = null;

    public bool Count(double time)
    {
        if (last is not { } previous) return false;
        last = time;
        return time - previous >= QuietGap;
    }
}

public static class ScrollGlideRules
{
    public const double MaximumAge = 0.08;
    public const double QuietMaximumAge = 0.12;
    public const double SlowestMinimumSpeed = 1_500.0;
    public const double FastestMinimumSpeed = 150.0;
    public const double MaximumSpeed = CoastLaunchPolicy.MaximumSpeed;
    public const double ButtonGrace = 0.2;

    public static double MinimumSpeed(double sensitivity)
    {
        var t = double.IsNaN(sensitivity) || double.IsInfinity(sensitivity) ? new MomentumTuning().Sensitivity : Math.Clamp(sensitivity, 0, 1);
        return SlowestMinimumSpeed * Math.Pow(FastestMinimumSpeed / SlowestMinimumSpeed, t);
    }

    public static bool AnyBallEnabled(AppConfig config)
    {
        static bool On(MomentumSettings? m) => m != null && m.Scroll.Enabled && m.Scroll.KeepGlidingAfterBallRelease;
        if (On(PointerConfig.SharedWheel(config).Momentum)) return true;
        return PointerConfig.DeviceSettingsKinds(config).Any(k => k != "trackpad" && On(PointerConfig.OwnMomentum(config, k)));
    }

    public static bool TrackpadEnabled(AppConfig config) => PointerConfig.Momentum(config, "trackpad").Scroll.Enabled;

    public static bool AnyGlideEnabled(AppConfig config) => AnyBallEnabled(config) || TrackpadEnabled(config);

    public static (double Vx, double Vy)? Launch(ReleaseVelocity? v, ScrollMomentum momentum, bool appDisabled) =>
        LaunchCore(v, momentum, appDisabled, MaximumAge);

    public static (double Vx, double Vy)? QuietLaunch(ReleaseVelocity? v, ScrollMomentum momentum, bool appDisabled) =>
        LaunchCore(v, momentum, appDisabled, QuietMaximumAge);

    private static (double Vx, double Vy)? LaunchCore(ReleaseVelocity? v, ScrollMomentum momentum, bool appDisabled, double oldest)
    {
        if (!momentum.Enabled || !momentum.KeepGlidingAfterBallRelease || appDisabled ||
            v is not { } vel || !vel.Touched || vel.Age > oldest || !double.IsFinite(vel.Vx) || !double.IsFinite(vel.Vy))
            return null;
        var speed = Math.Sqrt(vel.Vx * vel.Vx + vel.Vy * vel.Vy);
        if (speed < MinimumSpeed(momentum.Tuning.Sensitivity) || speed > MaximumSpeed) return null;
        return (vel.Vx, vel.Vy);
    }

    public static bool ShouldBrakeOnButton(bool isOurs, bool isActive, bool stopOnClick, double sinceLaunch, bool padGlide = false) =>
        !isOurs && isActive && stopOnClick && (padGlide || sinceLaunch >= ButtonGrace);

    public static bool ShouldBrakeOnWheel(bool isOurs, bool isActive, bool isNativeMomentum = false, bool padGlide = false) =>
        !isOurs && isActive && !(padGlide && isNativeMomentum);
}
