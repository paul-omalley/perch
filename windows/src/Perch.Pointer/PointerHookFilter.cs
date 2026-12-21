using Perch.Core.Config;
using Perch.Input;
using Perch.Platform.Features;
using Perch.Pointer.Core;

namespace Perch.Pointer;

/// <summary>
/// The one pointer filter the feature gives the hook. It runs on the hook thread, so every method decides in microseconds and
/// returns: it swallows moves while the pointer is held still (scroll mode, a gesture, the highlighter), scales them while the
/// slow pointer is on, and handles the wheel (flip, glide). It never sees, and so never swallows, the left and right buttons.
/// Everything that is not for it passes through, and nothing here throws out of a hook callback.
/// </summary>
internal sealed class PointerHookFilter : IPointerFilter, IHookObserver
{
    [Flags]
    public enum Hold { None = 0, Scroll = 1, Gesture = 2, Effects = 4 }

    private readonly IPerchHost host;
    private readonly WheelPipeline wheel;
    private readonly Action<int, string?> onPhysicalRelease;
    private readonly Action onFrozenMove;
    private readonly Action onFrozenDismiss;
    private readonly Action<int>? onLensWheel;
    private volatile int lensScroll = -1;        // -1 while the cursor ring's lens is closed, else the ScrollZoomMode it follows

    // Written on the UI thread (and cleared by the hook thread on a real release), read on the hook thread.
    private int holds;
    private volatile string? holdDevice;
    private readonly int[] holdButtons = new int[3];       // the hook-visible button (middle 2, back 3, forward 4) that holds each, or 0
    private volatile int slowEpoch;
    private double slowFactor = 1.0;          // read with Volatile
    private volatile string? slowDevice;
    private volatile bool dismissWatch;
    private volatile RectD[] bounds = Array.Empty<RectD>();

    // Hook thread only.
    private readonly SlowPointer slow = new();
    private int seenEpoch;
    private int dismissPosted;
    private long lastMovePosted;
    private int lastPostedX = int.MinValue, lastPostedY = int.MinValue;
    private readonly HashSet<ushort> swallowedKeys = new();

    public MotionMerger? ScrollMotion { get; set; }
    public Action<int, int>? RingMoveObserver { get; set; }
    public Action<bool>? MomentumButtonObserver { get; set; }
    public Action? MomentumKeyObserver { get; set; }
    public Action? MomentumMouseMoveObserver { get; set; }
    public volatile bool MomentumWatching;
    private volatile bool ringWatch;

    public void SetRingWatch(bool on) => ringWatch = on;

    public PointerHookFilter(IPerchHost host, WheelPipeline wheel, Action<int, string?> onPhysicalRelease, Action onFrozenMove, Action onFrozenDismiss, Action<int>? onLensWheel = null)
    {
        this.onLensWheel = onLensWheel;
        this.host = host; this.wheel = wheel; this.onPhysicalRelease = onPhysicalRelease;
        this.onFrozenMove = onFrozenMove; this.onFrozenDismiss = onFrozenDismiss;
    }

    private static readonly Hold[] AllHolds = { Hold.Scroll, Hold.Gesture, Hold.Effects };

    private static int Index(Hold h) => h switch { Hold.Scroll => 0, Hold.Gesture => 1, _ => 2 };

    // ---- set from the UI thread

    public void SetHold(Hold which, bool on, string? device)
    {
        // Held pointers share one device: the last one asked for. (Two things holding the pointer on different mice is not a real case.)
        if (on) { holdDevice = device; Interlocked.Or(ref holds, (int)which); }
        else { Interlocked.And(ref holds, ~(int)which); holdButtons[Index(which)] = 0; }
        if (Volatile.Read(ref holds) == 0) holdDevice = null;
    }

    /// <summary>Which hook-visible button holds this mode (0 for none, or for a toggled mode), so its real release can free the pointer from the hook thread.</summary>
    public void SetHoldButton(Hold which, int button) => holdButtons[Index(which)] = button;

    public bool IsHeld(Hold which) => (Volatile.Read(ref holds) & (int)which) != 0;

    public void SetSlow(double factor, string? device)
    {
        slowDevice = device;
        Volatile.Write(ref slowFactor, Math.Min(Math.Max(factor, 0.01), 1.0));
        slowEpoch++;
    }

    public bool IsSlow => Volatile.Read(ref slowFactor) < 1.0;

    /// <summary>While the cursor ring's lens is open the wheel can change its zoom instead of scrolling the page, as the mode says.</summary>
    public void SetLensScroll(bool open, ScrollZoomMode mode) => lensScroll = open ? (int)mode : -1;

    public void SetBounds(IEnumerable<RectD> frames) => bounds = frames.ToArray();

    /// <summary>Watch for a click, a key or a pointer move that takes a kept effect away.</summary>
    public void SetDismissWatch(bool on) { dismissWatch = on; Interlocked.Exchange(ref dismissPosted, 0); }

    // ---- IPointerFilter

    public bool WantsMoves => Volatile.Read(ref holds) != 0 || Volatile.Read(ref slowFactor) < 1.0 || dismissWatch || ringWatch || MomentumWatching;

    private static bool Matches(string? device, string? target) => device == null || target == null || device == target;

    public bool OnMove(int x, int y, string? device)
    {
        try
        {
            if (ringWatch) RingMoveObserver?.Invoke(x, y);
            if (MomentumWatching) MomentumMouseMoveObserver?.Invoke();

            var h = Volatile.Read(ref holds);
            if (h != 0 && Matches(device, holdDevice))
            {
                // The pointer stays where it is. Scroll mode also learns how far the hook says the ball went, as a fallback for Raw Input.
                if (((Hold)h & Hold.Scroll) != 0 && ScrollMotion is { } m)
                {
                    var (cx, cy) = PointerNative.Cursor();
                    m.AddHook(x - cx, y - cy);
                }
                return true;
            }

            var factor = Volatile.Read(ref slowFactor);
            if (factor < 1.0 && Matches(device, slowDevice)) return Slowed(x, y, factor);

            if (dismissWatch)
            {
                // Tell the UI thread the pointer moved (at most every 30 ms); it decides whether that is the tail of the release.
                var now = Environment.TickCount64;
                if (now - lastMovePosted >= 30) { lastMovePosted = now; onFrozenMove(); }
            }
        }
        catch (Exception e) { HookLog.Error("Pointer move filter failed", e); }
        return false;
    }

    private bool Slowed(int x, int y, double factor)
    {
        // Our own SetCursorPos can come back through the hook: it is already where we put it, so let it be.
        var (cx, cy) = PointerNative.Cursor();
        if (seenEpoch != slowEpoch)
        {
            seenEpoch = slowEpoch;
            slow.End();
            slow.Begin(new PointD(cx, cy));
            lastPostedX = lastPostedY = int.MinValue;
        }
        if (x == lastPostedX && y == lastPostedY) return false;
        var r = slow.Apply(x, y, cx, cy, factor, bounds);
        // Nothing to do (a parked pointer, or a step that rounds away): swallow the move without touching the cursor.
        if (r.X == cx && r.Y == cy) return true;
        lastPostedX = r.X; lastPostedY = r.Y;
        // If Windows will not move the cursor, do not swallow the move: the pointer must never stop answering.
        if (!PointerNative.SetCursorPos(r.X, r.Y)) { lastPostedX = lastPostedY = int.MinValue; return false; }
        return true;
    }

    public bool OnWheel(int delta, bool horizontal, string? device)
    {
        try
        {
            var lensMode = lensScroll;
            if (lensMode >= 0 && !horizontal && ((ScrollZoomMode)lensMode).Takes((PointerNative.GetAsyncKeyState(0x10) & 0x8000) != 0))
            {
                onLensWheel?.Invoke(delta);
                return true;                      // the lens took it: the page behind does not scroll
            }
            return wheel.Handle(delta, horizontal, device);
        }
        catch (Exception e) { HookLog.Error("Wheel filter failed", e); return false; }
    }

    public bool OnButton(int hidBit, bool down, string? device)
    {
        // The real release of the button that holds a mode frees the pointer right here on the hook thread, without waiting for the
        // UI thread or the engine (either could be late, or have lost it). Only the same mouse's button counts. Never swallows.
        if (!down)
        {
            try
            {
                foreach (var which in AllHolds)
                    if (holdButtons[Index(which)] == hidBit && Matches(device, holdDevice)) { Interlocked.And(ref holds, ~(int)which); holdButtons[Index(which)] = 0; }
                onPhysicalRelease(hidBit, device);
            }
            catch (Exception e) { HookLog.Error("Button release filter failed", e); }
        }
        return false;
    }

    // ---- IHookObserver (left and right clicks, dismiss keys), only while a kept effect is on screen or momentum is active

    public bool WantsInput => dismissWatch || MomentumWatching;

    public void OnMouseButton(int button, bool down)
    {
        if (MomentumWatching) MomentumButtonObserver?.Invoke(down);
        if (down && dismissWatch && Interlocked.Exchange(ref dismissPosted, 1) == 0) onFrozenDismiss();
    }

    public bool WantsWheelTrace => wheel.Trace.Enabled;

    public void OnInjectedWheel(int delta, bool horizontal, bool ours) => wheel.NoteInjected(delta, horizontal, ours);

    public bool OnKey(ushort vk, bool down)
    {
        if (down)
        {
            if (MomentumWatching) MomentumKeyObserver?.Invoke();
            if (!dismissWatch) return false;
            // Only the press that dismisses the effect is swallowed (as Logi's hotkeys do); later presses belong to the app.
            if (Interlocked.Exchange(ref dismissPosted, 1) != 0) return false;
            swallowedKeys.Add(vk);
            onFrozenDismiss();
            return true;
        }
        // A release is swallowed only if its press was.
        return swallowedKeys.Remove(vk);
    }
}
