namespace Perch.Pointer.Core;

/// <summary>
/// Combines the two views of the ball's movement while scroll mode swallows the pointer: the mouse's own raw counts (better: no
/// screen edges, no pointer acceleration) and the change in the hook's reported position (the fallback when Raw Input is not
/// delivering). While raw counts are flowing the hook's are ignored, so nothing is counted twice. Thread safe: the raw counts
/// arrive on the UI thread, the hook's on the hook thread, and they are drained on a timer.
/// </summary>
public sealed class MotionMerger
{
    /// <summary>Raw counts count as "flowing" for this long after the last one.</summary>
    public const double RawFreshSeconds = 0.15;

    private readonly object gate = new();
    private double rawX, rawY;
    private int hookX, hookY;           // from the hook thread, so added to without taking the lock
    private double lastRaw = double.NegativeInfinity;

    public void AddRaw(double dx, double dy, double t)
    {
        lock (gate) { rawX += dx; rawY += dy; lastRaw = t; }
    }

    public void AddHook(int dx, int dy)
    {
        Interlocked.Add(ref hookX, dx);
        Interlocked.Add(ref hookY, dy);
    }

    /// <summary>Everything since the last drain: the raw counts if they are flowing, else the hook's.</summary>
    public (double Dx, double Dy) Drain(double t)
    {
        lock (gate)
        {
            var hx = Interlocked.Exchange(ref hookX, 0);
            var hy = Interlocked.Exchange(ref hookY, 0);
            var rawFlowing = t - lastRaw <= RawFreshSeconds;
            var r = rawFlowing || rawX != 0 || rawY != 0 ? (rawX, rawY) : ((double)hx, (double)hy);
            rawX = rawY = 0;
            return r;
        }
    }

    public void Clear()
    {
        lock (gate)
        {
            rawX = rawY = 0; lastRaw = double.NegativeInfinity;
            Interlocked.Exchange(ref hookX, 0); Interlocked.Exchange(ref hookY, 0);
        }
    }
}

/// <summary>The wheel amount to send for scroll mode, in Windows wheel units (120 is one notch).</summary>
public readonly record struct WheelUnits(int Horizontal, int Vertical)
{
    public bool IsZero => Horizontal == 0 && Vertical == 0;
}

/// <summary>
/// Scroll mode: the ball scrolls like a wheel while held or toggled. Counts go in, wheel units come out on a timer.
/// A pixel is two wheel units (a notch is 120 units and about 60 pixels, as on the Mac), so slow rolling still sends small,
/// high-resolution steps.
/// </summary>
public sealed class ScrollModeController
{
    /// <summary>Wheel units per scrolled pixel: a 120 unit notch is about 60 pixels.</summary>
    public const int UnitsPerPixel = 2;
    /// <summary>A held scroll mode whose ball has been still this long is assumed to have lost its release, and ends.</summary>
    public const double HoldIdleLimitSeconds = 30;
    /// <summary>A toggled scroll mode with the ball still this long switches itself off, so the pointer is never stuck.</summary>
    public const double ToggleIdleLimitSeconds = 120;

    private readonly ScrollConverter converter = new();
    private readonly MotionMerger merger = new();
    private ScrollSettings settings = new();
    private double lastActivity;
    /// <summary>A ball this long at rest may start off in a new direction (a toggled scroll mode has no release to do it).</summary>
    public const double AxisRestSeconds = 0.6;

    public bool Active { get; private set; }
    /// <summary>True when it was switched on by a held button (so a lost release matters sooner).</summary>
    public bool Held { get; private set; }

    public MotionMerger Motion => merger;

    public void Configure(ScrollSettings s) { settings = s; }

    public void SetActive(bool on, bool held, double t)
    {
        if (on == Active) { Held = on && held; return; }
        Active = on;
        Held = on && held;
        converter.Reset();
        merger.Clear();
        lastActivity = t;
    }

    /// <summary>Drain the counts and convert them. Returns what to send (zero if nothing yet).</summary>
    public WheelUnits Tick(double t)
    {
        if (!Active) return default;
        var d = merger.Drain(t);
        if (d.Dx != 0 || d.Dy != 0)
        {
            if (!Held && t - lastActivity > AxisRestSeconds) converter.Unlock();
            lastActivity = t;
        }
        var o = converter.Convert(d.Dx, d.Dy, settings);
        return new WheelUnits(o.Horizontal * UnitsPerPixel, o.Vertical * UnitsPerPixel);
    }

    /// <summary>True once the ball has been still for so long that scroll mode should end.</summary>
    public bool IdleExpired(double t) => Active && t - lastActivity > (Held ? HoldIdleLimitSeconds : ToggleIdleLimitSeconds);
}
