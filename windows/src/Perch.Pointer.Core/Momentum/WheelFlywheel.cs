using Perch.Core.Config;

namespace Perch.Pointer.Core.Momentum;

/// <summary>
/// Windows high-resolution wheel flywheel adapted from macOS WheelFlywheel.swift.
/// Tracks sustained notches/sec (not raw fractional steps) and requires &gt;= 3.0 sustained notches before engaging inertia.
/// </summary>
public sealed class WheelFlywheel
{
    public const double SpinThresholdLeastSensitive = 30.0;
    public const double SpinThresholdMostSensitive = 5.0;
    public const double SustainedNotches = 3.0;

    private readonly SmoothScroller scroller = new();
    private MomentumGlide glide = new(new MomentumTuning());
    private MomentumTuning glideTuning = new MomentumTuning().Clamped();
    private double lastClickX = double.NegativeInfinity;
    private double lastClickY = double.NegativeInfinity;
    private double dirX, dirY;
    private double fastNotches;
    private bool engaged;

    public bool IsActive => scroller.IsActive || glide.IsActive || engaged;
    public bool IsGlideEngaged => glide.IsActive;

    public static double SpinThreshold(double sensitivity)
    {
        var s = double.IsNaN(sensitivity) || double.IsInfinity(sensitivity) ? new MomentumTuning().Sensitivity : Math.Clamp(sensitivity, 0, 1);
        return SpinThresholdLeastSensitive * Math.Pow(SpinThresholdMostSensitive / SpinThresholdLeastSensitive, s);
    }

    /// <summary>Feed wheel travel in notches (positive up and right; fractional high-resolution steps allowed).</summary>
    public void AddNotches(double vertical, double horizontal, double time, SmoothScrollSettings smooth, ScrollMomentum momentum)
    {
        var v = double.IsFinite(vertical) ? vertical : 0;
        var h = double.IsFinite(horizontal) ? horizontal : 0;
        if (v == 0 && h == 0) return;
        var wasActive = IsActive;

        double Rate(double last, double magnitude)
        {
            var gap = time - last;
            return gap > 0 && gap < 0.6 ? Math.Max(magnitude, 0.01) / gap : 0;
        }
        var spin = Math.Max(v != 0 ? Rate(lastClickY, Math.Abs(v)) : 0, h != 0 ? Rate(lastClickX, Math.Abs(h)) : 0);
        var opposed = wasActive && ((v != 0 && dirY != 0 && (v < 0) != (dirY < 0)) || (h != 0 && dirX != 0 && (h < 0) != (dirX < 0)));
        if (v != 0) { lastClickY = time; dirY = v < 0 ? -1 : 1; }
        if (h != 0) { lastClickX = time; dirX = h < 0 ? -1 : 1; }

        if (!momentum.Enabled)
        {
            fastNotches = 0;
            glide.Cancel();
            scroller.AddWheel(v, h, time, smooth);
            return;
        }

        var threshold = SpinThreshold(momentum.Tuning.Sensitivity);
        var magnitude = Math.Max(Math.Abs(v), Math.Abs(h));
        if (opposed)
        {
            glide.Cancel();
            scroller.Cancel();
            fastNotches = 0;
            scroller.AddWheel(v, h, time, smooth);
            return;
        }

        fastNotches = spin >= threshold ? fastNotches + magnitude : 0;
        var toGlide = glide.IsActive || fastNotches >= SustainedNotches;
        if (!toGlide)
        {
            scroller.AddWheel(v, h, time, smooth);
            return;
        }

        var tuning = momentum.Tuning.Clamped();
        if (!glide.IsActive && !tuning.Equals(glideTuning))
        {
            glide = new MomentumGlide(tuning);
            glideTuning = tuning;
        }

        var boost = 1.0 + Math.Clamp(smooth.Acceleration, 0, 1) * (Math.Clamp(spin, 3, 30) - 3.0) / 9.0;
        var pixels = SmoothScrollSettings.PixelsPerClick * Math.Clamp(smooth.Distance, 0.1, 5.0) * boost;
        double Speed(double lines) => MomentumGlide.LaunchSpeed(Math.Abs(lines) * pixels, glideTuning) * (lines < 0 ? -1 : 1);
        glide.AddImpulse(Speed(h), Speed(v));
        if (glide.IsActive) engaged = true;
        else scroller.AddWheel(v, h, time, smooth);
    }

    public SmoothScroller.Step? Tick(double dt, SmoothScrollSettings smooth, ScrollMomentum momentum)
    {
        if (!IsActive || dt <= 0) return null;
        if (!momentum.Enabled) glide.Cancel();

        var queued = scroller.Tick(dt, smooth);
        var gliding = glide.IsActive ? glide.Tick(dt) : null;
        var dx = (queued?.Dx ?? 0) + (gliding?.Dx ?? 0);
        var dy = (queued?.Dy ?? 0) + (gliding?.Dy ?? 0);
        if (!glide.IsActive && !scroller.IsActive) engaged = false;
        return dx != 0 || dy != 0 ? new SmoothScroller.Step(dx, dy) : null;
    }

    public void Cancel()
    {
        scroller.Cancel();
        glide.Cancel();
        engaged = false;
        dirX = 0; dirY = 0;
        fastNotches = 0;
    }
}

public readonly record struct WheelEventTraits(bool IsOurs, bool IsContinuous, bool HasModifiers)
{
    public bool IsPlainWheel => !IsOurs && !IsContinuous && !HasModifiers;
}

public sealed record WheelFlywheelPlan(SmoothScrollSettings Smooth, ScrollMomentum Momentum);

public static class WheelFlywheelRules
{
    public static bool AnyEnabled(AppConfig config)
    {
        if (PointerConfig.SharedWheel(config).Momentum?.Scroll.Enabled == true) return true;
        return PointerConfig.DeviceSettingsKinds(config).Any(k => k != "trackpad" && PointerConfig.OwnMomentum(config, k)?.Scroll.Enabled == true);
    }

    public static WheelFlywheelPlan? Plan(AppConfig config, string? device, WheelEventTraits ev, string? foregroundApp)
    {
        if (string.IsNullOrEmpty(device) || device == "trackpad" || !ev.IsPlainWheel) return null;
        var momentum = PointerConfig.Momentum(config, device);
        if (!momentum.Scroll.Enabled || MomentumAppList.Contains(foregroundApp, momentum.DisabledApps)) return null;
        return new WheelFlywheelPlan(PointerConfig.SmoothScroll(config, device) ?? new SmoothScrollSettings(), momentum.Scroll.Clamped());
    }

    public static bool ShouldBrakeOnButton(bool isOurs, bool isActive, ScrollMomentum momentum) =>
        !isOurs && isActive && momentum.StopOnClick;
}
