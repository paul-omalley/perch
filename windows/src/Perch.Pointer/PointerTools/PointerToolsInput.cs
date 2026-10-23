using System.Diagnostics;
using Perch.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;

namespace Perch.Pointer.PointerTools;

/// <summary>
/// The hook side of the pointer tools: Cursor Wrap (it moves the pointer from the mouse hook), and the little the other three need to know (the pointer
/// moved, a key went down, a modifier was tapped, a button was clicked). Everything here runs inside the Windows hook callbacks, so it only decides and
/// queues: nothing blocks, and it never records or logs which key was pressed. It sees a key only as "a key went down" (to hide the pointer while typing),
/// the modifiers by name (for the double tap) and Esc and the digits 1 to 9 (to close the spotlight and the map).
/// </summary>
internal sealed class PointerToolsInput : IPointerFilter, IHookObserver, IKeyObserver
{
    private sealed class Layout
    {
        public static readonly Layout Empty = new(Array.Empty<RectD>());
        public readonly RectD[] Displays;
        public Layout(RectD[] displays) { Displays = displays; }
    }

    // What the hook reads. Written by the UI thread, read by the hook thread.
    private volatile Layout layout = Layout.Empty;
    private volatile bool wrapOn, wrapHorizontal, wrapVertical, wrapSingle, wrapDragging;
    private volatile bool hideOn, typingHides, hiddenMirror;
    private volatile bool spotlightOn, spotlightShowing, jumpShowing;
    private volatile int spotlightKey;
    private volatile bool resetRequested;
    private long moveStamp, keyStamp;
    private int pumpQueued;

    // Hook thread only.
    private int lastX, lastY;
    private bool hasLast;
    private readonly SpotlightKeyWatcher watcher = new();
    private int held;                                           // which modifier keys are down, one bit each (see HeldBit)
    private SpotlightKey watcherKey = SpotlightKey.Control;

    // What the hook tells the service. Each is called on the hook thread and only posts.
    public Action? PumpRequested;                               // the pointer moved or a key went down while it matters (hidden, or about to be hidden)
    public Action? SpotlightTapped;                             // the chosen modifier was tapped twice
    public Action? EscapePressed;                               // Esc while the spotlight or the map is showing
    public Action? ClickedWhileShowing;                         // a mouse button went down while the spotlight or the map is showing
    public Action<int>? DigitPressed;                           // 1 to 9 while the map is showing

    public long MoveStamp => Interlocked.Read(ref moveStamp);
    public long KeyStamp => Interlocked.Read(ref keyStamp);

    /// <summary>The service has dealt with the queued request, so the hook may ask again.</summary>
    public void PumpDone() => Interlocked.Exchange(ref pumpQueued, 0);

    public bool HiddenMirror { set => hiddenMirror = value; }
    public bool SpotlightShowing { set => spotlightShowing = value; }
    public bool JumpShowing { set => jumpShowing = value; }

    public void SetDisplays(IEnumerable<RectD> displays) => layout = new Layout(displays.ToArray());

    public void Configure(PointerToolsSettings s)
    {
        wrapHorizontal = s.WrapHorizontal; wrapVertical = s.WrapVertical; wrapSingle = s.WrapOnSingleDisplay; wrapDragging = s.WrapWhileDragging;
        wrapOn = s.WrapEnabled && (s.WrapHorizontal || s.WrapVertical);
        hideOn = s.HideEnabled; typingHides = s.HideEnabled && s.HideWhileTyping;
        spotlightOn = s.SpotlightEnabled; spotlightKey = (int)s.SpotlightKey;
        resetRequested = true;
    }

    /// <summary>The hook thread owns the position and key state, so a reset is asked for here and done there.</summary>
    private void ApplyReset()
    {
        if (!resetRequested) return;
        resetRequested = false;
        held = 0; watcher.Reset(); hasLast = false;
    }

    private static long Now() => Stopwatch.GetTimestamp();
    private static double Seconds() => Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;

    private void AskForPump()
    {
        if (Interlocked.Exchange(ref pumpQueued, 1) == 0) PumpRequested?.Invoke();
    }

    // ---- IPointerFilter

    public bool WantsMoves => wrapOn || hideOn;
    public bool OnWheel(int delta, bool horizontal, string? device) => false;
    public bool OnButton(int hidBit, bool down, string? device) => false;

    public bool OnMove(int x, int y, string? device)
    {
        try
        {
            ApplyReset();
            if (hideOn)
            {
                Interlocked.Exchange(ref moveStamp, Now());
                if (hiddenMirror) AskForPump();            // the pointer must come back now, not at the next timer tick
            }
            return wrapOn && Wrap(x, y);
        }
        catch (Exception e) { HookLog.Error("Pointer tools (move) failed", e); return false; }
    }

    /// <summary>Cursor Wrap. The pointer has just reached (x, y); when that is the outer edge of all the displays and the move was pushing outward, it goes to the far side.</summary>
    private bool Wrap(int x, int y)
    {
        var px = lastX; var py = lastY; var had = hasLast;
        lastX = x; lastY = y; hasLast = true;
        if (!had) return false;
        int dx = x - px, dy = y - py;
        if (dx == 0 && dy == 0) return false;
        var displays = layout.Displays;
        if (displays.Length == 0) return false;

        // Almost every move is nowhere near an edge, so look for one cheaply before doing anything else.
        var near = false;
        for (var i = 0; i < displays.Length && !near; i++)
        {
            var d = displays[i];
            near = (wrapHorizontal && (x <= d.X + 1.5 || x >= d.X + d.Width - 1.5)) || (wrapVertical && (y <= d.Y + 1.5 || y >= d.Y + d.Height - 1.5));
        }
        if (!near) return false;
        if (!wrapDragging && AnyButtonDown()) return false;

        var target = CursorWrap.Target(new PointD(x, y), new PointD(dx, dy), displays, wrapHorizontal, wrapVertical, wrapSingle);
        if (target is not { } t) return false;
        int tx = (int)Math.Round(t.X), ty = (int)Math.Round(t.Y);
        PointerNative.SetCursorPos(tx, ty);
        lastX = tx; lastY = ty;
        // The move that reached the edge is dropped: Windows would otherwise finish moving the pointer to it after this returns, undoing the jump.
        return true;
    }

    private static bool AnyButtonDown() =>
        (PointerNative.GetAsyncKeyState(0x01) & 0x8000) != 0 || (PointerNative.GetAsyncKeyState(0x02) & 0x8000) != 0 ||
        (PointerNative.GetAsyncKeyState(0x04) & 0x8000) != 0 || (PointerNative.GetAsyncKeyState(0x05) & 0x8000) != 0 ||
        (PointerNative.GetAsyncKeyState(0x06) & 0x8000) != 0;

    // ---- IHookObserver (a click while the spotlight or the map is up, or the pointer is hidden)

    public bool WantsInput => spotlightShowing || jumpShowing || hideOn;
    public bool WantsWheelTrace => false;
    public void OnInjectedWheel(int delta, bool horizontal, bool ours) { }
    public bool OnKey(ushort vk, bool down) => false;

    public void OnMouseButton(int button, bool down)
    {
        if (!down) return;
        try
        {
            if (hideOn)
            {
                Interlocked.Exchange(ref moveStamp, Now());     // pressing a button brings the pointer back, like moving it
                if (hiddenMirror) AskForPump();
            }
            if (spotlightShowing || jumpShowing) ClickedWhileShowing?.Invoke();
        }
        catch (Exception e) { HookLog.Error("Pointer tools (click) failed", e); }
    }

    // ---- IKeyObserver

    public bool WantsKeys => typingHides || spotlightOn || spotlightShowing || jumpShowing;

    // The bit a modifier key has in the held mask: left and right of each, so a key coming up on one side does not forget the other.
    private static int HeldBit(ushort vk) => vk switch
    {
        0xA2 or 0x11 => 1, 0xA3 => 2,                       // left and right Ctrl
        0xA0 or 0x10 => 4, 0xA1 => 8,                       // Shift
        0xA4 or 0x12 => 16, 0xA5 => 32,                     // Alt (Option)
        0x5B => 64, 0x5C => 128,                            // the Windows keys (Command)
        _ => 0,
    };

    private static readonly (int Bit, ushort Vk)[] HeldKeys =
    {
        (1, 0xA2), (2, 0xA3), (4, 0xA0), (8, 0xA1), (16, 0xA4), (32, 0xA5), (64, 0x5B), (128, 0x5C),
    };

    private static PointerModifiers Modifiers(int mask)
    {
        var m = PointerModifiers.None;
        if ((mask & 0x03) != 0) m |= PointerModifiers.Control;
        if ((mask & 0x0C) != 0) m |= PointerModifiers.Shift;
        if ((mask & 0x30) != 0) m |= PointerModifiers.Option;
        if ((mask & 0xC0) != 0) m |= PointerModifiers.Command;
        return m;
    }

    public void OnAnyKey(ushort vk, uint scanCode, bool down, bool repeat)
    {
        try
        {
            ApplyReset();
            var bit = HeldBit(vk);
            if (bit != 0)
            {
                if (!spotlightOn || repeat) return;
                // A key-up that was missed (the hook was reinstalled while a key was held) must not leave a modifier "held" for good: forget any that is up now.
                foreach (var (b, key) in HeldKeys)
                    if ((held & b) != 0 && b != bit && (PointerNative.GetAsyncKeyState(key) & 0x8000) == 0) held &= ~b;
                if (down) held |= bit; else held &= ~bit;
                var wanted = (SpotlightKey)spotlightKey;
                if (wanted != watcherKey) { watcherKey = wanted; watcher.Key = wanted; }
                if (watcher.ModifiersChanged(Modifiers(held), Seconds())) SpotlightTapped?.Invoke();
                return;
            }
            if (!down) return;
            if (spotlightOn) watcher.OtherKey();                 // Ctrl+C is not a tap of Ctrl
            if (vk == 0x1B && (spotlightShowing || jumpShowing)) EscapePressed?.Invoke();
            else if (jumpShowing && TryDigit(vk, out var digit)) DigitPressed?.Invoke(digit);
            if (typingHides && !repeat)
            {
                Interlocked.Exchange(ref keyStamp, Now());       // only that a key went down, never which
                if (!hiddenMirror) AskForPump();
            }
        }
        catch (Exception e) { HookLog.Error("Pointer tools (key) failed", e); }
    }

    private static bool TryDigit(ushort vk, out int digit)
    {
        digit = vk is >= 0x31 and <= 0x39 ? vk - 0x30 : vk is >= 0x61 and <= 0x69 ? vk - 0x60 : 0;
        return digit != 0;
    }

    /// <summary>Forget what the hook thinks is held (the feature was switched off, or Perch paused).</summary>
    public void Reset() => resetRequested = true;
}
