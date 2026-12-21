using System.Diagnostics;
using Perch.Input;
using Perch.Platform.Features;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Momentum;

namespace Perch.Pointer.Momentum;

/// <summary>Cursor coast driver for Windows Precision Touchpads: glides the pointer on flick lift using SendInput relative moves.</summary>
internal sealed class CursorCoastDriver : IDisposable
{
    private readonly object gate = new();
    private readonly PointerTicker ticker;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly CoastContact contact = new();
    private readonly ReleaseVelocityEstimator estimator = new();
    private MomentumGlide? glide;
    private CursorMomentum settings = new();
    private Func<IReadOnlyList<RectD>> boundsProvider;
    private Func<bool> appDisabled;
    private double lastMouseMotion = double.NegativeInfinity;
    private int lastCursorX, lastCursorY;
    private bool haveCursor;
    private bool buttonHeld;

    public CursorCoastDriver(Func<IReadOnlyList<RectD>> boundsProvider, Func<bool> appDisabled)
    {
        this.boundsProvider = boundsProvider;
        this.appDisabled = appDisabled;
        ticker = new PointerTicker("Perch cursor coast", 1.0 / 120.0, Tick);
    }

    public bool IsActive { get { lock (gate) return glide?.IsActive == true; } }

    public void Configure(CursorMomentum next)
    {
        lock (gate)
        {
            settings = next.Clamped();
            if (!settings.Enabled) CancelLocked();
        }
    }

    public void OnMouseMove()
    {
        lock (gate)
        {
            lastMouseMotion = clock.Elapsed.TotalSeconds;
            if (glide?.IsActive == true) CancelLocked();
        }
    }

    public void OnMouseButton(bool down)
    {
        lock (gate)
        {
            buttonHeld = down;
            if (down && glide?.IsActive == true) CancelLocked();
        }
    }

    public void OnKeyDown()
    {
        lock (gate)
        {
            if (settings.StopOnKey && glide?.IsActive == true) CancelLocked();
        }
    }

    public void OnPadFrame(TouchpadContactFrame frame)
    {
        lock (gate)
        {
            if (!settings.Enabled) return;
            var now = clock.Elapsed.TotalSeconds;
            var change = contact.Frame(frame.FingerCount, now);
            var (cx, cy) = PointerNative.Cursor();
            if (change == CoastContact.Change.TouchDown)
            {
                CancelLocked();
                estimator.Reset();
                lastCursorX = cx; lastCursorY = cy; haveCursor = true;
            }
            if (frame.FingerCount > 0)
            {
                var dx = haveCursor ? cx - lastCursorX : 0;
                var dy = haveCursor ? cy - lastCursorY : 0;
                lastCursorX = cx; lastCursorY = cy; haveCursor = true;
                estimator.Add(new MotionSample(cx, cy, dx, dy, now, FingersDown: true, ProcessedTime: now));
            }
            if (change == CoastContact.Change.Lift)
            {
                var vel = estimator.Release(now);
                estimator.Reset();
                haveCursor = false;
                var ctx = new LaunchContext(contact.IsLive(now), contact.FingersDown, buttonHeld, now - lastMouseMotion, appDisabled(), glide?.IsActive == true);
                if (CoastLaunchPolicy.Launch(vel, ctx, settings) is { } launch)
                {
                    glide = new MomentumGlide(settings.Tuning);
                    glide.Launch(launch.Vx, launch.Vy);
                    if (glide.IsActive) ticker.Start();
                }
            }
        }
    }

    public void Cancel() { lock (gate) { CancelLocked(); contact.Reset(); estimator.Reset(); haveCursor = false; } }

    private void CancelLocked()
    {
        glide?.Cancel();
        glide = null;
        ticker.Stop();
    }

    private void Tick(double dt)
    {
        int dx = 0, dy = 0;
        lock (gate)
        {
            if (glide == null || !glide.IsActive) { CancelLocked(); return; }
            if (glide.Tick(dt) is not { } step) return;
            var (cx, cy) = PointerNative.Cursor();
            var (vx, vy) = glide.Velocity;
            var bounds = boundsProvider();
            var (pos, nextVel) = MomentumEdgeRules.Resolve(new PointD(cx, cy), new PointD(step.Dx, step.Dy), new PointD(vx, vy), bounds, settings.Edge);
            dx = (int)Math.Round(pos.X - cx);
            dy = (int)Math.Round(pos.Y - cy);
            if ((nextVel.X == 0 && vx != 0) || (nextVel.Y == 0 && vy != 0))
            {
                if (Math.Sqrt(nextVel.X * nextVel.X + nextVel.Y * nextVel.Y) < MomentumGlide.MinimumSpeed) CancelLocked();
                else glide.Launch(nextVel.X, nextVel.Y);
            }
            else if (nextVel.X != vx || nextVel.Y != vy)
            {
                glide.Launch(nextVel.X, nextVel.Y);
            }
            if (glide != null && !glide.IsActive) CancelLocked();
        }
        if (dx != 0 || dy != 0) InputSender.MouseMoveRelative(dx, dy);
    }

    public void Dispose() { Cancel(); ticker.Dispose(); }
}
