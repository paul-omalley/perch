namespace Perch.Pointer.Core.Momentum;

/// <summary>One pointer-motion event used to estimate release velocity.</summary>
public readonly record struct MotionSample(double X, double Y, double Dx, double Dy, double Time, bool FingersDown, double? ProcessedTime = null)
{
    public double EffectiveProcessedTime => ProcessedTime ?? Time;
}

/// <summary>The speed estimated at release, in pixels per second.</summary>
public readonly record struct ReleaseVelocity(double Vx, double Vy, bool Captured, bool Touched, double Age);

/// <summary>Pure release-velocity estimator ported from macOS ReleaseVelocityEstimator.swift.</summary>
public sealed class ReleaseVelocityEstimator
{
    public const double CaptureMinDeltaSpeed = 120.0;
    public const double CapturePositionRatio = 0.25;
    public const double MinimumDt = 1e-4;
    public const double SleepGap = 0.5;

    private readonly double window;
    private readonly int historyLength;
    private readonly List<MotionSample> samples = new();

    public ReleaseVelocityEstimator(double window = 0.08, int historyLength = 24)
    {
        this.window = double.IsFinite(window) && window > 0 ? window : 0.08;
        this.historyLength = Math.Max(2, historyLength);
    }

    public void Add(MotionSample s)
    {
        samples.Add(s);
        if (samples.Count > historyLength) samples.RemoveRange(0, samples.Count - historyLength);
    }

    public void Reset() => samples.Clear();

    public void NoteGap(double wallDelta, double monotonicDelta)
    {
        if (wallDelta - monotonicDelta > SleepGap) Reset();
    }

    public ReleaseVelocity? Release(double now)
    {
        if (samples.Count < 2) return null;
        var newest = samples[^1];
        var recent = samples.Where(s => s.Time >= newest.Time - window).ToList();
        if (recent.Count < 2) recent = samples.Skip(Math.Max(0, samples.Count - 2)).ToList();
        var first = recent[0];
        var last = recent[^1];
        var touched = recent.Count(s => s.FingersDown) * 2 >= recent.Count;
        var dt = Math.Max(Math.Max(last.Time - first.Time, last.EffectiveProcessedTime - first.EffectiveProcessedTime), MinimumDt);
        var vx = (last.X - first.X) / dt;
        var vy = (last.Y - first.Y) / dt;
        double sumDx = 0, sumDy = 0;
        for (var i = 1; i < recent.Count; i++) { sumDx += recent[i].Dx; sumDy += recent[i].Dy; }
        var dvx = sumDx / dt;
        var dvy = sumDy / dt;
        var posSpeed = Math.Sqrt(vx * vx + vy * vy);
        var deltaSpeed = Math.Sqrt(dvx * dvx + dvy * dvy);
        var captured = deltaSpeed > CaptureMinDeltaSpeed && posSpeed < CapturePositionRatio * deltaSpeed;
        if (captured) { vx = dvx; vy = dvy; }
        return new ReleaseVelocity(vx, vy, captured, touched, now - newest.EffectiveProcessedTime);
    }
}
