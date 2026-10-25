using System.Runtime.InteropServices;
using Perch.Platform;

namespace Perch.Pointer.Presenting;

/// <summary>
/// The window events Focus Dim follows instead of polling: the foreground window changing, a window being dragged or sized (start and end), moving or resizing
/// (location change), closing, and minimising or restoring. They are out-of-context hooks (<c>WINEVENT_OUTOFCONTEXT</c>): Windows posts each event to the thread
/// that set the hook, so the callback runs on the UI thread between its other messages and nothing is injected into other programs.
/// <para>
/// How much of the system wakes Perch: foreground, move/size start and end, and minimise/restore are rare, so they are hooked for every process. Location change and
/// destroy are not rare (location change is raised system-wide for every window, caret and the mouse cursor), so Windows would wake Perch hundreds of times a second
/// for events it then ignores. They are therefore hooked only for the processes that own the bright windows (<c>idProcess</c> of <c>SetWinEventHook</c>, see
/// <see cref="FollowProcesses"/>): Windows then never posts the rest to Perch at all. This deliberately includes Perch's own process when its own window is the
/// bright one (dragging Perch's window must still update the dimming), so the flag <c>WINEVENT_SKIPOWNPROCESS</c> is not used for these two. If a process hook cannot
/// be set, the two events fall back to one system-wide hook (as before) until the next change of processes. Dispose takes every hook off again.
/// </para>
/// </summary>
internal sealed class WinEventHooks : IDisposable
{
    public const uint Foreground = 0x0003, MoveSizeStart = 0x000A, MoveSizeEnd = 0x000B, MinimizeStart = 0x0016, MinimizeEnd = 0x0017, ObjectDestroy = 0x8001, LocationChange = 0x800B;
    /// <summary>The object id of a window itself (not its caret, cursor or a child element).</summary>
    public const int ObjIdWindow = 0;

    private delegate void WinEventProc(IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint threadId, uint timeMs);

    [DllImport("user32.dll")] private static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr module, WinEventProc proc, uint pid, uint thread, uint flags);
    [DllImport("user32.dll")] private static extern bool UnhookWinEvent(IntPtr hook);
    private const uint WineventOutOfContext = 0x0000;

    // One delegate for the life of the process (as NativeFill keeps its window procedure): Windows can still deliver an event that was already queued after
    // UnhookWinEvent, and that must never call into a collected delegate. The callback finds the instance that is set up now; none after Dispose.
    private static readonly WinEventProc sharedProc = Callback;
    private static volatile WinEventHooks? active;

    private readonly List<IntPtr> hooks = new();           // the hooks that last as long as Focus Dim is on
    private readonly List<IntPtr> processHooks = new();    // location change and destroy: per bright process, or one system-wide hook
    private HashSet<uint> processes = new();
    private bool started;
    private readonly Action<uint, IntPtr, int, int> handler;

    public WinEventHooks(Action<uint, IntPtr, int, int> handler) { this.handler = handler; }

    /// <summary>Set the hooks (on the thread that will pump messages). True when the foreground hook is in; the rest are a bonus (location change is set by <see cref="FollowProcesses"/>).</summary>
    public bool Start()
    {
        active = this;
        started = true;
        var foreground = Hook(hooks, Foreground, Foreground, 0);
        Hook(hooks, MoveSizeStart, MoveSizeEnd, 0);
        Hook(hooks, MinimizeStart, MinimizeEnd, 0);
        return foreground;
    }

    /// <summary>
    /// Hear location changes and closings of the windows of exactly these processes (and no others). Called whenever the set of bright windows may have changed; does
    /// nothing when the set of processes is the same. An empty set hears none (nothing is bright, and the next foreground event brings the full look back).
    /// </summary>
    public void FollowProcesses(IEnumerable<uint> pids)
    {
        if (!started) return;
        var wanted = new HashSet<uint>(pids.Where(p => p != 0));
        if (wanted.SetEquals(processes) && (processHooks.Count > 0 || wanted.Count == 0)) return;
        UnhookAll(processHooks);
        processes = wanted;
        var failed = false;
        foreach (var pid in wanted)
        {
            if (!Hook(processHooks, LocationChange, LocationChange, pid)) failed = true;
            if (!Hook(processHooks, ObjectDestroy, ObjectDestroy, pid)) failed = true;
        }
        if (failed)
        {
            // Windows would not hook one of the processes: hear the two events from every process instead, as before. Correct, only noisier.
            UnhookAll(processHooks);
            Log.Warn("Focus Dim: could not follow the bright window's process, so it listens to every window's location changes instead");
            Hook(processHooks, LocationChange, LocationChange, 0);
            Hook(processHooks, ObjectDestroy, ObjectDestroy, 0);
        }
    }

    private static bool Hook(List<IntPtr> into, uint min, uint max, uint pid)
    {
        try
        {
            var h = SetWinEventHook(min, max, IntPtr.Zero, sharedProc, pid, 0, WineventOutOfContext);
            if (h == IntPtr.Zero) { Log.Warn($"Focus Dim: Windows would not set the window event hook {min:X}-{max:X}"); return false; }
            into.Add(h);
            return true;
        }
        catch (Exception e) { Log.Warn("Focus Dim: could not set a window event hook: " + e.Message); return false; }
    }

    private static void UnhookAll(List<IntPtr> list)
    {
        foreach (var h in list) { try { UnhookWinEvent(h); } catch { /* the process is ending */ } }
        list.Clear();
    }

    private static void Callback(IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint threadId, uint timeMs)
    {
        var current = active;        // null after Dispose: a late event is dropped
        if (current == null) return;
        try { current.handler(eventType, hwnd, idObject, idChild); }
        catch (Exception e) { Log.Warn("Focus Dim: a window event could not be handled: " + e.Message); }
    }

    public void Dispose()
    {
        if (ReferenceEquals(active, this)) active = null;
        started = false;
        UnhookAll(hooks);
        UnhookAll(processHooks);
        processes = new();
    }
}
