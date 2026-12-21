using System.Diagnostics;
using Perch.Input;
using Perch.Pointer.Core.Momentum;

namespace Perch.Pointer.Momentum;

/// <summary>Drives ball scroll-mode and trackpad inertia scroll glides at ~120 Hz using SendInput wheel units.</summary>
internal sealed class ScrollGlideDriver : IDisposable
{
    private readonly object gate = new();
    private readonly PointerTicker ticker;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private ScrollGlideStepper? stepper;
    private ScrollMomentum activeSettings = new();
    private double launchedAt;
    private bool padGlide;
    private readonly BallTouchWatch ballWatch = new();
    private readonly ScrollReleaseTracker ballTracker = new();

    public ScrollGlideDriver()
    {
        ticker = new PointerTicker("Perch scroll glide", 1.0 / 120.0, Tick);
    }

    public bool IsActive { get { lock (gate) return stepper?.IsActive == true; } }
    public bool BallGlideActive { get { lock (gate) return !padGlide && stepper?.IsActive == true; } }

    public void RecordBallOutput(int horizontal, int vertical)
    {
        lock (gate) ballTracker.Add(horizontal, vertical, clock.Elapsed.TotalSeconds, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
    }

    public void ResetBallTracker() { lock (gate) ballTracker.Reset(); }

    public bool TryLaunchFromBall(ScrollMomentum settings, bool appDisabled, bool quiet = false)
    {
        lock (gate)
        {
            var v = ballTracker.Release(clock.Elapsed.TotalSeconds);
            ballTracker.Reset();
            var vel = quiet
                ? ScrollGlideRules.QuietLaunch(v, settings, appDisabled)
                : ScrollGlideRules.Launch(v, settings, appDisabled);
            if (vel is not { } launch) return false;
            return StartLocked(launch.Vx, launch.Vy, settings, isPad: false);
        }
    }

    public bool LaunchFromPad(double vx, double vy, ScrollMomentum settings)
    {
        lock (gate) return StartLocked(vx, vy, settings, isPad: true);
    }

    private bool StartLocked(double vx, double vy, ScrollMomentum settings, bool isPad)
    {
        var s = new ScrollGlideStepper(settings.Tuning, phases: false, gestureOpen: false);
        if (!s.Launch(vx, vy)) return false;
        stepper = s;
        activeSettings = settings.Clamped();
        padGlide = isPad;
        launchedAt = clock.Elapsed.TotalSeconds;
        if (!isPad) ballWatch.Launched(launchedAt); else ballWatch.Reset();
        ticker.Start();
        return true;
    }

    public void OnBallRawMove()
    {
        lock (gate)
        {
            if (padGlide || stepper?.IsActive != true) return;
            if (ballWatch.Count(clock.Elapsed.TotalSeconds)) CancelLocked();
        }
    }

    public void OnMouseButton()
    {
        lock (gate)
        {
            if (stepper?.IsActive != true) return;
            var since = clock.Elapsed.TotalSeconds - launchedAt;
            if (ScrollGlideRules.ShouldBrakeOnButton(isOurs: false, isActive: true, activeSettings.StopOnClick, since, padGlide))
                CancelLocked();
        }
    }

    public void OnWheel()
    {
        lock (gate)
        {
            if (stepper?.IsActive == true) CancelLocked();
        }
    }

    public void Cancel() { lock (gate) CancelLocked(); }

    private void CancelLocked()
    {
        stepper?.Cancel();
        stepper = null;
        ballWatch.Reset();
        ticker.Stop();
    }

    private void Tick(double dt)
    {
        int h = 0, v = 0;
        lock (gate)
        {
            if (stepper == null || !stepper.IsActive) { CancelLocked(); return; }
            foreach (var step in stepper.Tick(dt))
            {
                h += step.Horizontal;
                v += step.Vertical;
            }
            if (!stepper.IsActive) CancelLocked();
        }
        if (h != 0 || v != 0) InputSender.WheelUnits(h, v);
    }

    public void Dispose() { Cancel(); ticker.Dispose(); }
}
