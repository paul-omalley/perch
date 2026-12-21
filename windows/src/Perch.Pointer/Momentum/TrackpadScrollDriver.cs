using System.Diagnostics;
using Perch.Platform.Features;
using Perch.Pointer.Core.Momentum;

namespace Perch.Pointer.Momentum;

/// <summary>
/// Direct-Manipulation-safe trackpad inertia scroll driver.
/// Only launches a glide if WH_MOUSE_LL actually observed WM_MOUSEWHEEL / WM_MOUSEHWHEEL events during a &gt;= 2-finger gesture.
/// </summary>
internal sealed class TrackpadScrollDriver
{
    private readonly object gate = new();
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly ScrollGlideDriver glide;
    private readonly ScrollReleaseTracker tracker = new();
    private ScrollMomentum settings = new();
    private Func<bool> appDisabled;
    private double? lastTwoFingerAt;
    private double lastMouseActivity = double.NegativeInfinity;
    private bool inMultiTouch;
    private bool sawWheelDuringGesture;

    public TrackpadScrollDriver(ScrollGlideDriver glide, Func<bool> appDisabled)
    {
        this.glide = glide;
        this.appDisabled = appDisabled;
    }

    public void Configure(ScrollMomentum next) { lock (gate) settings = next.Clamped(); }

    public void OnMouseActivity() { lock (gate) lastMouseActivity = clock.Elapsed.TotalSeconds; }

    public void OnWheel(int delta, bool horizontal)
    {
        lock (gate)
        {
            var now = clock.Elapsed.TotalSeconds;
            if (!settings.Enabled || !TrackpadScrollRules.IsPadScroll(now, lastTwoFingerAt, lastMouseActivity)) return;
            sawWheelDuringGesture = true;
            var px = (int)Math.Round(delta / 2.0);
            tracker.Add(horizontal ? px : 0, horizontal ? 0 : px, now, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
        }
    }

    public void OnPadFrame(TouchpadContactFrame frame)
    {
        double? launchVx = null, launchVy = null;
        ScrollMomentum launchSettings;
        lock (gate)
        {
            var now = clock.Elapsed.TotalSeconds;
            if (frame.FingerCount >= 2)
            {
                lastTwoFingerAt = now;
                if (!inMultiTouch) { inMultiTouch = true; sawWheelDuringGesture = false; tracker.Reset(); }
            }
            else if (inMultiTouch && frame.FingerCount < 2)
            {
                inMultiTouch = false;
                var sawWheel = sawWheelDuringGesture;
                sawWheelDuringGesture = false;
                var v = tracker.Release(now);
                tracker.Reset();
                if (TrackpadScrollRules.Launch(v, settings, appDisabled(), sawWheel) is { } vel)
                {
                    launchVx = vel.Vx;
                    launchVy = vel.Vy;
                }
            }
            launchSettings = settings;
        }
        if (launchVx is { } vx && launchVy is { } vy)
            glide.LaunchFromPad(vx, vy, launchSettings);
    }

    public void Reset()
    {
        lock (gate)
        {
            inMultiTouch = false;
            sawWheelDuringGesture = false;
            lastTwoFingerAt = null;
            tracker.Reset();
        }
    }
}
