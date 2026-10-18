namespace Perch.Pointer.Core;

/// <summary>
/// The maths of the glide, with no clock or screen: feed it wheel travel and the passage of time, and it says how many pixels to
/// scroll next. Based on the Mac's SmoothScroll.swift, tuned for Windows:
///  - one notch becomes a quick start and a long, soft, eased-out tail (an exponential ease, so each tick covers the same share of
///    what is left, whatever the tick length);
///  - wheel travel is continuous: a high-resolution wheel that sends many small steps for each notch adds up to the same glide as a
///    wheel that sends whole notches;
///  - several notches in quick succession add up, and spinning fast travels further still (acceleration, from how much wheel travel
///    there was in the last third of a second);
///  - a change of direction brakes at once: what was left going the other way is dropped;
///  - distance is conserved: a notch always travels the same total, and the last fraction of a pixel is sent at the end.
/// </summary>
public sealed class SmoothScroller
{
    /// <summary>What to scroll this tick, in pixels (fractions are kept and sent later by <see cref="WheelEmitter"/>).</summary>
    public readonly record struct Step(double Dx, double Dy);

    /// <summary>The most pixels a pile of fast wheel travel may queue up, so a burst never means a long unstoppable run.</summary>
    public const double QueueLimit = 8000.0;
    /// <summary>The window the spin speed is measured over, in seconds.</summary>
    public const double RateWindow = 0.30;
    /// <summary>Spin speeds (notches a second) between which acceleration builds up from nothing to full.</summary>
    public const double RateStart = 6, RateFull = 24;
    /// <summary>How many times further the fastest spin travels at full acceleration, on top of 1.</summary>
    public const double MaxBoost = 3.0;

    private struct Axis
    {
        public double Remaining;       // pixels still to travel
        public double Rate;            // recent wheel travel, in notches a second
        public double RateAt;

        public static Axis Fresh() => new() { RateAt = double.NegativeInfinity };

        public void Add(double lines, double time, SmoothScrollSettings s)
        {
            if (lines == 0) return;
            // The spin speed: an exponentially fading sum of the travel, so many small steps count the same as one big one.
            var gap = time - RateAt;
            Rate = (double.IsNegativeInfinity(RateAt) ? 0 : Rate * Math.Exp(-Math.Max(gap, 0) / RateWindow)) + Math.Abs(lines) / RateWindow;
            RateAt = time;
            var accel = Math.Min(Math.Max(s.Acceleration, 0), 1);
            var boost = 1 + accel * MaxBoost * Math.Min(Math.Max((Rate - RateStart) / (RateFull - RateStart), 0), 1);
            var pixels = lines * SmoothScrollSettings.PixelsPerClick * Math.Min(Math.Max(s.Distance, 0.1), 5) * boost;
            // Turning round: what was left in the other direction is dropped, so the page answers at once.
            if (Remaining != 0 && (Remaining < 0) != (pixels < 0)) Remaining = 0;
            Remaining = Math.Min(Math.Max(Remaining + pixels, -QueueLimit), QueueLimit);
        }

        public double Step(double fraction)
        {
            var take = Remaining * fraction;
            Remaining -= take;
            return take;
        }

        public double Flush()
        {
            var r = Remaining;
            Remaining = 0;
            return r;
        }
    }

    private Axis x = Axis.Fresh(), y = Axis.Fresh();

    /// <summary>Something is gliding.</summary>
    public bool IsActive => x.Remaining != 0 || y.Remaining != 0;

    /// <summary>Wheel travel in notches (positive up and right). Fractions are fine: a high-resolution wheel adds up to whole notches.</summary>
    public void AddWheel(double vertical, double horizontal, double time, SmoothScrollSettings settings)
    {
        y.Add(vertical, time, settings);
        x.Add(horizontal, time, settings);
    }

    /// <summary>Advance by dt seconds. Returns what to send, or null if there is nothing to send this time.</summary>
    public Step? Tick(double dt, SmoothScrollSettings settings)
    {
        if (!IsActive || dt <= 0) return null;
        // Exponential ease-out: each tick covers the same share of what remains, whatever the tick length.
        var fraction = 1 - Math.Exp(-dt / settings.GlideSeconds);
        var dx = x.Step(fraction);
        var dy = y.Step(fraction);
        // Close enough: send the last of it now, so the tail never stalls a fraction of a pixel short.
        if (Math.Max(Math.Abs(x.Remaining), Math.Abs(y.Remaining)) < 0.5) { dx += x.Flush(); dy += y.Flush(); }
        return new Step(dx, dy);
    }

    /// <summary>Stop at once, dropping whatever is left.</summary>
    public void Cancel() { x = Axis.Fresh(); y = Axis.Fresh(); }
}

/// <summary>
/// Turns the glide's pixels into wheel units to send, in steps no smaller than a chosen size. The fraction that is not yet a whole step
/// is carried, so slow tails never stall and the total sent is exactly the total glided; when the glide ends what is left is sent.
/// Steps are multiples of the chosen size, which is what lets apps that ignore tiny wheel deltas still see a sensible one.
/// </summary>
public sealed class WheelEmitter
{
    private double accX, accY;

    public void Add(double dxUnits, double dyUnits)
    {
        // A change of direction starts the count again, so a small leftover never fights the new direction.
        if (accX != 0 && dxUnits != 0 && Math.Sign(accX) != Math.Sign(dxUnits)) accX = 0;
        if (accY != 0 && dyUnits != 0 && Math.Sign(accY) != Math.Sign(dyUnits)) accY = 0;
        accX += dxUnits; accY += dyUnits;
    }

    /// <summary>The whole steps to send now. With <paramref name="flush"/> (the glide has ended) the rest is sent as well, rounded.</summary>
    public (int X, int Y) Take(int quantum, bool flush)
    {
        quantum = Math.Clamp(quantum, 1, 120);
        return (TakeAxis(ref accX, quantum, flush), TakeAxis(ref accY, quantum, flush));
    }

    private static int TakeAxis(ref double acc, int quantum, bool flush)
    {
        if (flush)
        {
            var r = (int)Math.Round(acc, MidpointRounding.AwayFromZero);
            acc = 0;
            return r;
        }
        var n = (int)Math.Truncate(acc / quantum);
        var o = n * quantum;
        acc -= o;
        return o;
    }

    public void Reset() { accX = accY = 0; }
}

/// <summary>Named settings for the three glide sliders, so one choice sets them all.</summary>
public static class SmoothPresets
{
    public sealed record Preset(string Name, bool Enabled, double Smoothness, double Distance, double Acceleration);

    public static readonly Preset Off = new("Off", false, 0.4, 1.0, 0.3);
    /// <summary>The Mac's defaults: a short, light glide.</summary>
    public static readonly Preset Subtle = new("Subtle", true, 0.40, 1.0, 0.30);
    /// <summary>The default when smoothing is switched on: clearly eased, notches add up.</summary>
    public static readonly Preset Smooth = new("Smooth", true, 0.55, 1.5, 0.50);
    public static readonly Preset Silky = new("Silky", true, 0.80, 2.0, 0.70);

    public static readonly IReadOnlyList<Preset> All = new[] { Off, Subtle, Smooth, Silky };

    /// <summary>Set the three sliders (and on or off). The smallest step and the Mac-only flag are left alone.</summary>
    public static void Apply(SmoothScrollSettings s, Preset p)
    {
        s.Enabled = p.Enabled;
        if (!p.Enabled) return;          // "Off" keeps the sliders where they were, so switching back on is where you left it
        s.Smoothness = p.Smoothness; s.Distance = p.Distance; s.Acceleration = p.Acceleration;
    }

    /// <summary>The preset these settings match exactly, or null for a custom mix.</summary>
    public static Preset? Match(SmoothScrollSettings s)
    {
        if (!s.Enabled) return Off;
        return All.Skip(1).FirstOrDefault(p => Near(p.Smoothness, s.Smoothness) && Near(p.Distance, s.Distance) && Near(p.Acceleration, s.Acceleration));
    }

    private static bool Near(double a, double b) => Math.Abs(a - b) < 0.011;
}
