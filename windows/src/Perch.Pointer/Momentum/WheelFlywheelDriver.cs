using System.Diagnostics;
using Perch.Core.Config;
using Perch.Input;
using Perch.Pointer.Core;
using Perch.Pointer.Core.Momentum;

namespace Perch.Pointer.Momentum;

/// <summary>Per-mouse wheel flywheel driver using Windows high-resolution fractional notches.</summary>
internal sealed class WheelFlywheelDriver : IDisposable
{
    private sealed class Lane
    {
        public readonly WheelFlywheel Flywheel = new();
        public readonly WheelEmitter Emitter = new();
        public SmoothScrollSettings Smooth = new();
        public ScrollMomentum Momentum = new();
    }

    private readonly object gate = new();
    private readonly Dictionary<string, Lane> lanes = new();
    private readonly PointerTicker ticker;
    private readonly Stopwatch clock = Stopwatch.StartNew();

    public WheelFlywheelDriver()
    {
        ticker = new PointerTicker("Perch wheel flywheel", 1.0 / 240.0, Tick);
    }

    public bool IsActive { get { lock (gate) return lanes.Values.Any(l => l.Flywheel.IsActive); } }

    public void AddWheel(string device, double verticalNotches, double horizontalNotches, WheelFlywheelPlan plan)
    {
        lock (gate)
        {
            if (!lanes.TryGetValue(device, out var lane)) { lane = new Lane(); lanes[device] = lane; }
            lane.Smooth = plan.Smooth;
            lane.Momentum = plan.Momentum;
            lane.Flywheel.AddNotches(verticalNotches, horizontalNotches, clock.Elapsed.TotalSeconds, plan.Smooth, plan.Momentum);
            ticker.Start();
        }
    }

    public void OnMouseButton()
    {
        lock (gate)
        {
            foreach (var lane in lanes.Values)
                if (WheelFlywheelRules.ShouldBrakeOnButton(isOurs: false, lane.Flywheel.IsActive, lane.Momentum))
                {
                    lane.Flywheel.Cancel();
                    lane.Emitter.Reset();
                }
            if (!lanes.Values.Any(l => l.Flywheel.IsActive)) ticker.Stop();
        }
    }

    public void Cancel()
    {
        lock (gate)
        {
            foreach (var l in lanes.Values) { l.Flywheel.Cancel(); l.Emitter.Reset(); }
            lanes.Clear();
            ticker.Stop();
        }
    }

    private void Tick(double dt)
    {
        int dx = 0, dy = 0;
        var any = false;
        var modifier = PointerNative.AnyModifierDown();
        lock (gate)
        {
            foreach (var lane in lanes.Values)
            {
                if (modifier) { lane.Flywheel.Cancel(); lane.Emitter.Reset(); continue; }
                if (lane.Flywheel.Tick(dt, lane.Smooth, lane.Momentum) is { } step)
                    lane.Emitter.Add(step.Dx * SmoothScrollSettings.UnitsPerPixel, step.Dy * SmoothScrollSettings.UnitsPerPixel);
                var active = lane.Flywheel.IsActive;
                var (x, y) = lane.Emitter.Take(lane.Smooth.Quantum, flush: !active);
                dx += x; dy += y;
                if (active) any = true;
            }
            if (!any) ticker.Stop();
        }
        if (dx != 0 || dy != 0) InputSender.WheelUnits(dx, dy);
    }

    public void Dispose() { Cancel(); ticker.Dispose(); }
}
