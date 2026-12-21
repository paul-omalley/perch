namespace Perch.Pointer.Core.Momentum;

/// <summary>
/// A running glide: a velocity in pixels per second that decays via v' = -k*v - c*sign(v).
/// Ported from macOS MomentumGlide.swift (closed-form integration independent of tick rate).
/// </summary>
public sealed class MomentumGlide
{
    public const double MinimumSpeed = 8.0;
    public const double MaxTick = 0.05;
    public const double ShortestTimeConstant = 0.25;
    public const double LongestTimeConstant = 2.5;
    public const double FirmestDrag = 1000.0;
    public const double MaxSpeed = 100_000.0;

    private readonly MomentumTuning tuning;
    private double vx, vy;
    private double carryX, carryY;
    private bool active;

    public MomentumGlide(MomentumTuning tuning) { this.tuning = tuning.Clamped(); }

    public bool IsActive => active;
    public (double X, double Y) Velocity => (vx, vy);

    public static double TimeConstant(double glide) =>
        ShortestTimeConstant * Math.Pow(LongestTimeConstant / ShortestTimeConstant, glide);

    public static double Drag(double firmness) => FirmestDrag * firmness;

    public static double LaunchSpeed(double distance, MomentumTuning tuning)
    {
        if (!double.IsFinite(distance) || distance <= 0) return 0;
        var t = tuning.Clamped();
        var k = 1.0 / TimeConstant(t.Glide);
        var c = Drag(t.Firmness);
        double Travel(double s) => c > 0 ? s / k - (c / (k * k)) * Math.Log(1.0 + k * s / c) : s / k;
        var target = distance + Travel(MinimumSpeed);
        if (Travel(MaxSpeed) <= target) return MaxSpeed;
        double lo = 0, hi = MaxSpeed;
        for (var i = 0; i < 60; i++)
        {
            var mid = (lo + hi) / 2.0;
            if (Travel(mid) < target) lo = mid; else hi = mid;
        }
        return hi;
    }

    public void Launch(double vx, double vy)
    {
        carryX = 0; carryY = 0;
        Set(vx, vy);
    }

    public void AddImpulse(double dvx, double dvy) => Set(vx + dvx, vy + dvy);

    public void Cancel()
    {
        vx = 0; vy = 0; carryX = 0; carryY = 0; active = false;
    }

    public (int Dx, int Dy)? Tick(double dt)
    {
        if (!active) return null;
        var step = double.IsFinite(dt) ? Math.Clamp(dt, 0, MaxTick) : 0;
        var speed = Math.Sqrt(vx * vx + vy * vy);
        if (speed <= 0) { Cancel(); return null; }

        var k = 1.0 / TimeConstant(tuning.Glide);
        var c = Drag(tuning.Firmness);
        var t = step;
        if (c > 0) t = Math.Min(t, Math.Log(1.0 + k * speed / c) / k);
        var fade = 1.0 - Math.Exp(-k * t);
        var drift = c / k;
        var distance = (speed + drift) * fade / k - drift * t;
        var remaining = Math.Max(0, (speed + drift) * (1.0 - fade) - drift);

        var ux = vx / speed;
        var uy = vy / speed;
        carryX += ux * distance;
        carryY += uy * distance;
        var dx = (int)Math.Truncate(carryX);
        var dy = (int)Math.Truncate(carryY);
        carryX -= dx;
        carryY -= dy;

        if (remaining < MinimumSpeed) Cancel();
        else { vx = ux * remaining; vy = uy * remaining; }
        return (dx, dy);
    }

    private void Set(double newX, double newY)
    {
        if (!double.IsFinite(newX) || !double.IsFinite(newY)) { Cancel(); return; }
        var x = newX; var y = newY;
        var big = Math.Max(Math.Abs(x), Math.Abs(y));
        if (big > MaxSpeed) { x *= MaxSpeed / big; y *= MaxSpeed / big; }
        var speed = Math.Sqrt(x * x + y * y);
        if (speed > MaxSpeed) { x *= MaxSpeed / speed; y *= MaxSpeed / speed; }
        if (speed < MinimumSpeed) Cancel();
        else { vx = x; vy = y; active = true; }
    }
}
