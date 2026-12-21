using System.Diagnostics;
using Perch.Core.Config;
using Perch.Input;
using Perch.Platform.Features;
using Perch.Pointer.Core;

namespace Perch.Pointer;

/// <summary>
/// The wheel half of the pointer feature: flips the wheel of a mouse that cannot reverse itself (a per-mouse "natural" or
/// "traditional" choice, as Scroll Reverser did) and turns the wheel into a smooth, eased glide of small wheel steps sent up to 240 times
/// a second. Off for every mouse until switched on for it. A wheel notch the user has bound to an action is left to Perch's own
/// bindings, and so is anything the pipeline cannot replace (an elevated window, a mouse it cannot name). Perch's own injected scrolls
/// are recognised and ignored by the hooks, so nothing loops; injected scrolls from other programs are ignored too.
/// Wheel travel is continuous: a mouse in high-resolution mode, which sends many small steps for each notch, glides the same as one
/// that sends whole notches.
/// </summary>
internal sealed class WheelPipeline : IDisposable
{
    private sealed class Lane
    {
        public readonly SmoothScroller Scroller = new();
        public readonly WheelEmitter Emitter = new();
        public SmoothScrollSettings Settings = new();
    }

    private static readonly Trigger[] Notches =
    {
        Trigger.WheelNotch(WheelDirection.Up), Trigger.WheelNotch(WheelDirection.Down),
        Trigger.WheelNotch(WheelDirection.TiltLeft), Trigger.WheelNotch(WheelDirection.TiltRight),
    };

    private readonly IPerchHost host;
    private readonly object gate = new();
    private readonly Dictionary<string, Lane> lanes = new();
    private readonly PointerTicker ticker;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private volatile Dictionary<string, WheelPolicy> policies = new();

    public WheelTrace Trace { get; } = new();
    public Momentum.MomentumService? Momentum { get; set; }

    public WheelPipeline(IPerchHost host)
    {
        this.host = host;
        ticker = new PointerTicker("Perch smooth scroll", 1.0 / 240, Tick);
    }

    /// <summary>Replace the per-mouse choices (after a config change). Mice that no longer glide drop what they were gliding.</summary>
    public void SetPolicies(Dictionary<string, WheelPolicy> next)
    {
        policies = next;
        lock (gate)
        {
            foreach (var key in lanes.Keys.Where(k => !next.TryGetValue(k, out var p) || !p.Smoothing).ToList()) lanes.Remove(key);
        }
    }

    private void Note(string? device, int delta, bool horizontal, bool used, WheelNote note, string? via = null)
    {
        if (Trace.Enabled) Trace.Add(new WheelTraceEntry(DateTime.Now, device, delta, horizontal, used, note, via));
    }

    /// <summary>A wheel event another program (or Perch) injected: never touched, only reported to the Scroll test.</summary>
    public void NoteInjected(int delta, bool horizontal, bool ours) =>
        Note(null, delta, horizontal, false, ours ? WheelNote.InjectedByPerch : WheelNote.InjectedByOther);

    /// <summary>Called on the hook thread for each wheel or tilt event. Returns true if it was taken over.</summary>
    public bool Handle(int delta, bool horizontal, string? device)
    {
        if (delta == 0) return false;
        var p = policies;
        if (device == null)
        {
            if (p.Count > 0 || Trace.Enabled) Note(null, delta, horizontal, false, WheelNote.Unattributed);
            return false;
        }
        var policy = WheelPolicies.Find(p, device, out var via);
        var direction = horizontal ? (delta > 0 ? WheelDirection.TiltRight : WheelDirection.TiltLeft) : (delta > 0 ? WheelDirection.Up : WheelDirection.Down);
        if (host.Resolved(device).IsBound(Notches[(int)direction])) { Note(device, delta, horizontal, false, WheelNote.Bound, via); return false; }

        if (Momentum != null && !PointerNative.InjectionBlockedAtPointer() && !PointerNative.AnyModifierDown())
        {
            var flipM = policy != null && (horizontal ? policy.FlipHorizontal : policy.FlipVertical);
            var dM = flipM ? -delta : delta;
            if (Momentum.TryHandleWheel(dM, horizontal, device))
            {
                Note(device, delta, horizontal, true, WheelNote.Smoothed, via);
                return true;
            }
        }
        if (policy == null) { Note(device, delta, horizontal, false, WheelNote.SmoothingOff); return false; }

        // Windows drops input injected into an elevated window by an app that is not elevated, so the real wheel is left alone there.
        if (PointerNative.InjectionBlockedAtPointer()) { Note(device, delta, horizontal, false, WheelNote.Elevated, via); return false; }

        var flip = horizontal ? policy.FlipHorizontal : policy.FlipVertical;
        var d = flip ? -delta : delta;

        // With a modifier held the app wants the plain wheel (Ctrl and wheel zooms, Shift and wheel goes sideways): no glide then.
        var modifier = PointerNative.AnyModifierDown();
        if (policy.Smooth is { } smooth && !modifier)
        {
            AddWheel(device, smooth, d, horizontal);
            Note(device, delta, horizontal, true, WheelNote.Smoothed, via);
            return true;
        }
        if (flip)
        {
            InputSender.WheelUnits(horizontal ? d : 0, horizontal ? 0 : d);
            Note(device, delta, horizontal, true, WheelNote.Flipped, via);
            return true;
        }
        Note(device, delta, horizontal, false, modifier && policy.Smoothing ? WheelNote.Modifier : WheelNote.SmoothingOff, via);
        return false;
    }

    private void AddWheel(string device, SmoothScrollSettings settings, int delta, bool horizontal)
    {
        lock (gate)
        {
            if (!lanes.TryGetValue(device, out var lane)) { lane = new Lane(); lanes[device] = lane; }
            lane.Settings = settings;
            var notches = delta / 120.0;          // continuous: a high-resolution wheel's small steps are added as they come
            lane.Scroller.AddWheel(horizontal ? 0 : notches, horizontal ? notches : 0, clock.Elapsed.TotalSeconds, settings);
            ticker.Start();          // under the same lock the tick decides to stop under, so wheel travel is never left waiting
        }
    }

    private void Tick(double dt)
    {
        int dx = 0, dy = 0;
        var anyActive = false;
        // A modifier pressed mid-glide means the user wants the plain wheel (zoom, sideways): stop gliding at once.
        var modifier = PointerNative.AnyModifierDown();
        lock (gate)
        {
            foreach (var lane in lanes.Values)
            {
                if (modifier) { lane.Scroller.Cancel(); lane.Emitter.Reset(); continue; }
                if (lane.Scroller.Tick(dt, lane.Settings) is { } step)
                    lane.Emitter.Add(step.Dx * SmoothScrollSettings.UnitsPerPixel, step.Dy * SmoothScrollSettings.UnitsPerPixel);
                var active = lane.Scroller.IsActive;
                var (x, y) = lane.Emitter.Take(lane.Settings.Quantum, flush: !active);
                dx += x; dy += y;
                if (active) anyActive = true;
            }
            if (!anyActive) ticker.Stop();
        }
        if (dx != 0 || dy != 0) InputSender.WheelUnits(dx, dy);
    }

    /// <summary>Stop gliding at once and forget what was left (pause, exit).</summary>
    public void Cancel()
    {
        lock (gate) { foreach (var l in lanes.Values) { l.Scroller.Cancel(); l.Emitter.Reset(); } lanes.Clear(); }
        ticker.Stop();
    }

    public void Dispose()
    {
        Cancel();
        ticker.Dispose();
    }
}
