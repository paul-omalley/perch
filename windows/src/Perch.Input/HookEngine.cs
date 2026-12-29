using System.Runtime.InteropServices;
using Perch.Core.Config;
using Perch.Core.Elecom;
using Perch.Core.Input;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Platform.Native;

namespace Perch.Input;

/// <summary>
/// Optional extra for a host: the mouse that moved in the last few seconds. Pointer moves use it (a stale device must not be blamed
/// for a touchpad's movement), while buttons and the wheel use <see cref="IHookHost.RecentDevice"/>, which does not expire. A host that
/// does not implement it gets <see cref="IHookHost.RecentDevice"/> for moves too.
/// </summary>
public interface IHookHostEx
{
    string? RecentMoveDevice { get; }
}

/// <summary>What the hooks ask the rest of Perch. Kept tiny because the hook callbacks must return quickly.</summary>
public interface IHookHost
{
    bool Paused { get; }
    /// <summary>The mouse that was last active, if it is one Perch names.</summary>
    string? RecentDevice { get; }
    /// <summary>True if the trigger has a binding that does something here, so the event should be swallowed.</summary>
    bool IsBound(string? device, Trigger trigger);
    void Fire(TriggerEvent e);
}

/// <summary>
/// An optional extra for a pointer filter: it can be told about left and right clicks (which Perch never touches) and offered a
/// few dismiss keys (Return, Space, Esc, Backspace and the arrows). Used by the highlighter's "keep the effect on screen" option,
/// which is taken away by a click, a pointer move or one of those keys. A filter opts in by implementing this too, and only
/// receives anything while <see cref="WantsInput"/> is true, so nothing is read the rest of the time.
/// </summary>
public interface IHookObserver
{
    bool WantsInput { get; }
    /// <summary>A mouse button changed: 0 left, 1 right, 2 middle, 3 back, 4 forward. Cannot swallow it.</summary>
    void OnMouseButton(int button, bool down);
    /// <summary>One of the dismiss keys went down or up. Return true to swallow it. The key is never logged.</summary>
    bool OnKey(ushort vk, bool down);
    /// <summary>True while wheel events that other programs (or Perch itself) inject should be reported, for a diagnostic readout.</summary>
    bool WantsWheelTrace { get; }
    /// <summary>A wheel event that was injected arrived: by another program, or by Perch itself (<paramref name="ours"/>). Cannot swallow it.</summary>
    void OnInjectedWheel(int delta, bool horizontal, bool ours);
}

/// <summary>
/// Low-level mouse and keyboard hooks on their own thread. The mouse hook handles the middle button, the side
/// buttons, the wheel and tilt; the keyboard hook looks only at F13 to F20 and only swallows one that has a binding.
/// Events Perch sent itself are ignored. Windows removes a hook that is slow, so the callbacks only decide and queue.
/// A button release is swallowed only if its press was, so an app never sees a press without a release.
/// </summary>
/// <summary>
/// Sees every key press and release (never swallows or changes one), for Keystrokes. Called on the hook thread, so it must only queue the key and
/// return. It receives nothing while <see cref="WantsKeys"/> is false; nothing is logged or kept here.
/// </summary>
public interface IKeyObserver
{
    bool WantsKeys { get; }
    /// <summary>A key went down or up. <paramref name="repeat"/> is true for the key repeating while held.</summary>
    void OnAnyKey(ushort vk, uint scanCode, bool down, bool repeat);
}

/// <summary>
/// Priority hook slot for the Hyper key, evaluated first on the hook thread before any other observer or binding.
/// Also receives mouse button-down notifications so Hyper+click is treated as a chord instead of a tap.
/// </summary>
public interface IHyperKeyHook
{
    /// <summary>Returns true to swallow the key event.</summary>
    bool OnKey(ushort vk, uint scanCode, uint flags, bool down);
    /// <summary>Called when any physical mouse button (left, right, middle, X1, X2) goes down.</summary>
    void OnMouseDown();
}

/// <summary>Turns one shortcut into another. Sees real (not injected) keys only, on the hook thread.</summary>
public interface IKeyRewriter
{
    /// <summary>Returns true to swallow the key event.</summary>
    bool OnKey(ushort vk, bool down);
    void Reset();
}

public sealed class HookEngine : IDisposable
{
    private volatile IKeyRewriter? rewriter;
    public IKeyRewriter? Rewriter { get => rewriter; set => rewriter = value; }

    private const uint WM_REINSTALL = 0x8001;                   // WM_APP + 1, posted to the hook thread

    private readonly IHookHost host;
    private readonly IHookHostEx? hostEx;
    private readonly HookProc mouseProc, keyProc;               // kept in fields so the garbage collector cannot free them
    private readonly Dictionary<Trigger, string?> swallowedDown = new();   // hook thread only: press swallowed, with the device it came from
    private readonly HashSet<ushort> swallowedKeys = new();
    private int wheelRemainder, tiltRemainder;                  // high-resolution wheels send fractions of a notch
    private Thread? thread;
    private uint threadId;
    private IntPtr mouseHook, keyHook;

    public bool Installed { get; private set; }

    private volatile IPointerFilter[] filters = Array.Empty<IPointerFilter>();
    private volatile IHookObserver[] observers = Array.Empty<IHookObserver>();
    private volatile IKeyObserver[] keyObservers = Array.Empty<IKeyObserver>();
    private volatile IHyperKeyHook? hyperHook;
    private readonly HashSet<ushort> keysDown = new();             // hook thread only: tells a held key repeating from a fresh press

    /// <summary>Priority Hyper key hook (evaluated before filters, observers, and bindings).</summary>
    public IHyperKeyHook? HyperHook { get => hyperHook; set => hyperHook = value; }

    /// <summary>Register a pointer filter (and, if it implements <see cref="IHookObserver"/>, its observer side). Safe to call from any thread.</summary>
    public void AddFilter(IPointerFilter f)
    {
        lock (this)
        {
            filters = filters.Append(f).ToArray();
            if (f is IHookObserver o) observers = observers.Append(o).ToArray();
            if (f is IKeyObserver k) keyObservers = keyObservers.Append(k).ToArray();
        }
    }

    public void RemoveFilter(IPointerFilter f)
    {
        lock (this)
        {
            filters = filters.Where(x => x != f).ToArray();
            if (f is IHookObserver o) observers = observers.Where(x => x != o).ToArray();
            if (f is IKeyObserver k) keyObservers = keyObservers.Where(x => x != k).ToArray();
        }
    }

    public HookEngine(IHookHost host)
    {
        this.host = host;
        hostEx = host as IHookHostEx;
        mouseProc = MouseProc;
        keyProc = KeyProc;
    }

    public void Start()
    {
        if (thread != null) return;
        PointerNative.OptOutOfPowerThrottling();
        var ready = new ManualResetEventSlim(false);
        thread = new Thread(() =>
        {
            threadId = Win32.GetCurrentThreadId();
            Install();
            ready.Set();
            while (Win32.GetMessage(out var msg, IntPtr.Zero, 0, 0) > 0)
            {
                if (msg.Message == WM_REINSTALL) { Uninstall(); Install(); continue; }
                Win32.TranslateMessage(ref msg);
                Win32.DispatchMessage(ref msg);
            }
            Uninstall();
        }) { IsBackground = true, Name = "Perch hooks", Priority = ThreadPriority.Highest };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        ready.Wait(3000);
    }

    private void Install()
    {
        var module = Win32.GetModuleHandle(null);
        mouseHook = Win32.SetWindowsHookEx(Win32.WH_MOUSE_LL, mouseProc, module, 0);
        keyHook = Win32.SetWindowsHookEx(Win32.WH_KEYBOARD_LL, keyProc, module, 0);
        Installed = mouseHook != IntPtr.Zero;
        if (mouseHook == IntPtr.Zero) Log.Error("Could not install the mouse hook (error " + Marshal.GetLastWin32Error() + ")");
        if (keyHook == IntPtr.Zero) Log.Warn("Could not install the keyboard hook (error " + Marshal.GetLastWin32Error() + ")");
        Log.Info($"Hooks installed: mouse={(mouseHook != IntPtr.Zero)}, keyboard={(keyHook != IntPtr.Zero)}");
        ReleaseSwallowed();
        wheelRemainder = tiltRemainder = 0;
    }

    /// <summary>
    /// Forget every press that was swallowed (pause, a reinstall after sleep), but first tell the rest of Perch that each one came up,
    /// so no held shortcut, mode or pointer freeze is left waiting for a release that this hook will never see.
    /// </summary>
    private void ReleaseSwallowed()
    {
        rewriter?.Reset();
        if (swallowedDown.Count > 0)
        {
            foreach (var (trigger, device) in swallowedDown.ToList()) host.Fire(new TriggerEvent(device, trigger, false, false));
            swallowedDown.Clear();
        }
        if (swallowedKeys.Count > 0)
        {
            foreach (var vk in swallowedKeys.ToList())
                if (KeyTriggers.MacCodeFor(vk) is { } mac) host.Fire(new TriggerEvent(null, new Trigger(Trigger.Key, mac), false, false));
            swallowedKeys.Clear();
        }
    }

    private void Uninstall()
    {
        if (mouseHook != IntPtr.Zero) Win32.UnhookWindowsHookEx(mouseHook);
        if (keyHook != IntPtr.Zero) Win32.UnhookWindowsHookEx(keyHook);
        mouseHook = keyHook = IntPtr.Zero;
        Installed = false;
    }

    /// <summary>
    /// Windows silently drops a hook that ever takes too long, and hooks can go quiet after sleep or a screen lock.
    /// Calling this puts them back (done after resume and unlock).
    /// </summary>
    public void Reinstall()
    {
        if (threadId != 0) Win32.PostThreadMessage(threadId, WM_REINSTALL, IntPtr.Zero, IntPtr.Zero);
    }

    // Read the hook's structure in place: the hooks run for every pointer move, so nothing here may allocate.
    private static unsafe MSLLHOOKSTRUCT ReadMouse(IntPtr p) => *(MSLLHOOKSTRUCT*)p;
    private static unsafe KBDLLHOOKSTRUCT ReadKey(IntPtr p) => *(KBDLLHOOKSTRUCT*)p;

    private static readonly Trigger[] WheelTriggers =
    {
        Trigger.WheelNotch(WheelDirection.Up), Trigger.WheelNotch(WheelDirection.Down),
        Trigger.WheelNotch(WheelDirection.TiltLeft), Trigger.WheelNotch(WheelDirection.TiltRight),
    };
    private static readonly Trigger Middle = Trigger.Button(2), Back = Trigger.Button(3), Forward = Trigger.Button(4);

    private IntPtr Next(int code, IntPtr w, IntPtr l, bool mouse) =>
        Win32.CallNextHookEx(mouse ? mouseHook : keyHook, code, w, l);

    private IntPtr MouseProc(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code < 0) return Next(code, wParam, lParam, true);
        if (host.Paused) { if (swallowedDown.Count > 0) ReleaseSwallowed(); return Next(code, wParam, lParam, true); }
        // Pointer movement and the main buttons are by far the most frequent events (thousands a second on a gaming mouse),
        // so they are passed on before anything is read or allocated.
        var msg = wParam.ToInt32();
        var hh = hyperHook;
        if (hh != null && msg is 0x0201 or 0x0204 or Win32.WM_MBUTTONDOWN or Win32.WM_XBUTTONDOWN)
        {
            try
            {
                var ms = ReadMouse(lParam);
                if ((ms.Flags & (Win32.LLMHF_INJECTED | Win32.LLMHF_LOWER_IL_INJECTED)) == 0 && ms.ExtraInfo != Win32.PerchMagic)
                    hh.OnMouseDown();
            }
            catch (Exception e) { HookLog.Error("Hyper mouse hook failed", e); }
        }
        var fs = filters;
        if (observers.Length > 0 && msg is 0x0201 or 0x0202 or 0x0204 or 0x0205 or 0x0207 or 0x0208)
            NotifyButton(msg, lParam);
        if (msg == 0x0200 /* WM_MOUSEMOVE */)
        {
            if (fs.Length == 0) return Next(code, wParam, lParam, true);
            var any = false;
            foreach (var f in fs) if (f.WantsMoves) { any = true; break; }
            if (!any) return Next(code, wParam, lParam, true);
            try
            {
                var mv = ReadMouse(lParam);
                if ((mv.Flags & (Win32.LLMHF_INJECTED | Win32.LLMHF_LOWER_IL_INJECTED)) == 0 && mv.ExtraInfo != Win32.PerchMagic)
                {
                    var dev = hostEx != null ? hostEx.RecentMoveDevice : host.RecentDevice;
                    foreach (var f in fs) if (f.WantsMoves && f.OnMove(mv.X, mv.Y, dev)) return (IntPtr)1;
                }
            }
            catch (Exception e) { HookLog.Error("Pointer filter failed", e); }
            return Next(code, wParam, lParam, true);
        }
        if (msg != Win32.WM_MBUTTONDOWN && msg != Win32.WM_MBUTTONUP && msg != Win32.WM_XBUTTONDOWN && msg != Win32.WM_XBUTTONUP
            && msg != Win32.WM_MOUSEWHEEL && msg != Win32.WM_MOUSEHWHEEL)
            return Next(code, wParam, lParam, true);
        try
        {
            var s = ReadMouse(lParam);
            if ((s.Flags & (Win32.LLMHF_INJECTED | Win32.LLMHF_LOWER_IL_INJECTED)) != 0 || s.ExtraInfo == Win32.PerchMagic)
            {
                if (msg is Win32.WM_MOUSEWHEEL or Win32.WM_MOUSEHWHEEL) NotifyInjectedWheel(msg == Win32.WM_MOUSEHWHEEL, (short)(s.MouseData >> 16), s.ExtraInfo == Win32.PerchMagic);
                return Next(code, wParam, lParam, true);
            }

            var device = host.RecentDevice;
            if (fs.Length > 0)
            {
                // Pointer filters see wheel and button events first and may swallow them.
                switch (msg)
                {
                    case Win32.WM_MOUSEWHEEL: foreach (var f in fs) if (f.OnWheel((short)(s.MouseData >> 16), false, device)) return (IntPtr)1; break;
                    case Win32.WM_MOUSEHWHEEL: foreach (var f in fs) if (f.OnWheel((short)(s.MouseData >> 16), true, device)) return (IntPtr)1; break;
                    case Win32.WM_MBUTTONDOWN: case Win32.WM_MBUTTONUP:
                        foreach (var f in fs) if (f.OnButton(2, msg == Win32.WM_MBUTTONDOWN, device)) return (IntPtr)1; break;
                    case Win32.WM_XBUTTONDOWN: case Win32.WM_XBUTTONUP:
                    {
                        var w = (int)(s.MouseData >> 16) & 0xFFFF;
                        if (w is 1 or 2) foreach (var f in fs) if (f.OnButton(w == 1 ? 3 : 4, msg == Win32.WM_XBUTTONDOWN, device)) return (IntPtr)1;
                        break;
                    }
                }
            }
            switch (msg)
            {
                case Win32.WM_MBUTTONDOWN: return Button(Middle, true, device, code, wParam, lParam);
                case Win32.WM_MBUTTONUP: return Button(Middle, false, device, code, wParam, lParam);
                case Win32.WM_XBUTTONDOWN:
                case Win32.WM_XBUTTONUP:
                {
                    var which = (int)(s.MouseData >> 16) & 0xFFFF;
                    if (which is not (1 or 2)) break;
                    return Button(which == 1 ? Back : Forward, msg == Win32.WM_XBUTTONDOWN, device, code, wParam, lParam);
                }
                case Win32.WM_MOUSEWHEEL:
                {
                    var delta = (short)(s.MouseData >> 16);
                    if (delta == 0) break;
                    return Notch(ref wheelRemainder, delta, delta > 0 ? WheelDirection.Up : WheelDirection.Down, device, code, wParam, lParam);
                }
                case Win32.WM_MOUSEHWHEEL:
                {
                    var delta = (short)(s.MouseData >> 16);
                    if (delta == 0) break;
                    return Notch(ref tiltRemainder, delta, delta > 0 ? WheelDirection.TiltRight : WheelDirection.TiltLeft, device, code, wParam, lParam);
                }
            }
        }
        catch (Exception e) { HookLog.Error("Mouse hook failed", e); }
        return Next(code, wParam, lParam, true);
    }

    private void NotifyInjectedWheel(bool horizontal, int delta, bool ours)
    {
        try { foreach (var o in observers) if (o.WantsWheelTrace) o.OnInjectedWheel(delta, horizontal, ours); }
        catch (Exception e) { HookLog.Error("Wheel trace failed", e); }
    }

    /// <summary>Tell the observers that want it about a left, right or middle button. Never swallows, never throws.</summary>
    private void NotifyButton(int msg, IntPtr lParam)
    {
        try
        {
            var any = false;
            foreach (var o in observers) if (o.WantsInput) { any = true; break; }
            if (!any) return;
            var s = ReadMouse(lParam);
            if ((s.Flags & (Win32.LLMHF_INJECTED | Win32.LLMHF_LOWER_IL_INJECTED)) != 0 || s.ExtraInfo == Win32.PerchMagic) return;
            var button = msg is 0x0201 or 0x0202 ? 0 : msg is 0x0204 or 0x0205 ? 1 : 2;
            var down = msg is 0x0201 or 0x0204 or 0x0207;
            foreach (var o in observers) if (o.WantsInput) o.OnMouseButton(button, down);
        }
        catch (Exception e) { HookLog.Error("Hook observer failed", e); }
    }

    private IntPtr Button(Trigger trigger, bool down, string? device, int code, IntPtr w, IntPtr l, bool mouse = true)
    {
        if (down)
        {
            if (!host.IsBound(device, trigger))
            {
                HookLog.Note("unbound:" + trigger.Kind + trigger.Value + ":" + device, $"Hook: {trigger.Kind} {trigger.Value} pressed on {device ?? "an unidentified mouse"}; no binding applies to that mouse, so it passes through");
                return Next(code, w, l, mouse);
            }
            // A press for a button that is still marked down means its release was lost: send it before the new press.
            if (swallowedDown.Remove(trigger, out var staleDevice)) host.Fire(new TriggerEvent(staleDevice, trigger, false, false));
            swallowedDown[trigger] = device;
            host.Fire(new TriggerEvent(device, trigger, true, false));
            return (IntPtr)1;
        }
        // Only a release whose press was swallowed is swallowed, with the same device as the press.
        if (swallowedDown.Remove(trigger, out var pressDevice))
        {
            host.Fire(new TriggerEvent(pressDevice, trigger, false, false));
            return (IntPtr)1;
        }
        return Next(code, w, l, mouse);
    }

    private IntPtr Notch(ref int remainder, int delta, WheelDirection direction, string? device, int code, IntPtr w, IntPtr l)
    {
        var trigger = WheelTriggers[(int)direction];
        if (!host.IsBound(device, trigger)) { remainder = 0; return Next(code, w, l, true); }
        // A bound wheel or tilt is swallowed entirely; the action fires once per whole notch (a high-resolution wheel
        // sends many small steps for each notch).
        var notches = Math.Abs(WheelAccumulator.TakeNotches(ref remainder, delta));
        for (var i = 0; i < notches; i++) host.Fire(new TriggerEvent(device, trigger, true, true));
        return (IntPtr)1;
    }

    private IntPtr KeyProc(int code, IntPtr wParam, IntPtr lParam)
    {
        if (code < 0) return Next(code, wParam, lParam, false);
        if (host.Paused) { rewriter?.Reset(); if (swallowedKeys.Count > 0) ReleaseSwallowed(); return Next(code, wParam, lParam, false); }
        try
        {
            var s = ReadKey(lParam);
            var vk = (ushort)s.VkCode;
            var msgCode = wParam.ToInt32();
            var keyDown = msgCode is Win32.WM_KEYDOWN or Win32.WM_SYSKEYDOWN;
            if (!keyDown && s.ExtraInfo != Win32.PerchMagic && (s.Flags & (Win32.LLKHF_INJECTED | Win32.LLKHF_LOWER_IL_INJECTED)) == 0) InputSender.NotePhysicalKeyUp(vk);
            // IST Pro buttons 6 to 8, sent as keys by the mouse itself. Handled before any observer, so they are never
            // shown or rewritten as typing. An unbound one passes through like any other key.
            if (IstProOnboardKeys.ButtonFor(vk) is { } button && s.ExtraInfo != Win32.PerchMagic
                && (s.Flags & (Win32.LLKHF_INJECTED | Win32.LLKHF_LOWER_IL_INJECTED)) == 0)
            {
                var trigger = Trigger.Button(button);
                if (keyDown && swallowedDown.ContainsKey(trigger)) return (IntPtr)1;   // the key repeating while held
                return Button(trigger, keyDown, DeviceKinds.IstPro, code, wParam, lParam, mouse: false);
            }
            var hh = hyperHook;
            if (hh != null && s.ExtraInfo != Win32.PerchMagic && (s.Flags & (Win32.LLKHF_INJECTED | Win32.LLKHF_LOWER_IL_INJECTED)) == 0)
            {
                if (hh.OnKey(vk, s.ScanCode, s.Flags, keyDown)) return (IntPtr)1;
            }
            var ko = keyObservers;
            if (ko.Length > 0 && s.ExtraInfo != Win32.PerchMagic)
            {
                var isDown = wParam.ToInt32() is Win32.WM_KEYDOWN or Win32.WM_SYSKEYDOWN;
                var repeat = isDown && !keysDown.Add(vk);
                if (!isDown) keysDown.Remove(vk);
                foreach (var o in ko) if (o.WantsKeys) o.OnAnyKey(vk, s.ScanCode, isDown, repeat);
            }
            if (s.ExtraInfo != Win32.PerchMagic && (s.Flags & (Win32.LLKHF_INJECTED | Win32.LLKHF_LOWER_IL_INJECTED)) == 0
                && rewriter?.OnKey(vk, keyDown) == true) return (IntPtr)1;
            var os = observers;
            if (os.Length > 0 && IsDismissKey(vk) && (s.Flags & (Win32.LLKHF_INJECTED | Win32.LLKHF_LOWER_IL_INJECTED)) == 0 && s.ExtraInfo != Win32.PerchMagic)
            {
                var down = wParam.ToInt32() is Win32.WM_KEYDOWN or Win32.WM_SYSKEYDOWN;
                var swallow = false;
                foreach (var o in os) if (o.WantsInput && o.OnKey(vk, down)) swallow = true;
                if (swallow) return (IntPtr)1;
            }
            if (KeyTriggers.IsWatchedVk(vk) && (s.Flags & (Win32.LLKHF_INJECTED | Win32.LLKHF_LOWER_IL_INJECTED)) == 0 && s.ExtraInfo != Win32.PerchMagic)
            {
                var mac = KeyTriggers.MacCodeFor(vk)!.Value;
                var trigger = new Trigger(Trigger.Key, mac);
                var msg = wParam.ToInt32();
                var down = msg is Win32.WM_KEYDOWN or Win32.WM_SYSKEYDOWN;
                var device = host.RecentDevice;
                if (down && (swallowedKeys.Contains(vk) || host.IsBound(device, trigger)))
                {
                    if (swallowedKeys.Add(vk)) host.Fire(new TriggerEvent(device, trigger, true, false));   // ignore auto-repeat
                    return (IntPtr)1;
                }
                if (!down && swallowedKeys.Remove(vk))
                {
                    host.Fire(new TriggerEvent(device, trigger, false, false));
                    return (IntPtr)1;
                }
            }
        }
        catch (Exception e) { HookLog.Error("Keyboard hook failed", e); }
        return Next(code, wParam, lParam, false);
    }

    /// <summary>Return, Space, Esc, Backspace and the four arrows: the keys that take a kept highlighter away.</summary>
    private static bool IsDismissKey(ushort vk) => vk is 0x0D or 0x20 or 0x1B or 0x08 or (>= 0x25 and <= 0x28);

    public void Dispose()
    {
        if (threadId != 0) Win32.PostThreadMessage(threadId, Win32.WM_QUIT, IntPtr.Zero, IntPtr.Zero);
        thread?.Join(1500);
    }
}
