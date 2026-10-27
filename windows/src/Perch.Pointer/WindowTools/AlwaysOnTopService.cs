using System.Windows.Threading;
using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;

namespace Perch.Pointer.WindowTools;

/// <summary>What a pin, unpin or toggle did, in words for the screen.</summary>
internal readonly record struct PinResult(bool Ok, string Message);

/// <summary>
/// Always On Top. Pins the window in front (SetWindowPos with HWND_TOPMOST, the real thing), draws the optional border that follows it, and lets go of
/// every pinned window when it is switched off and when Perch exits. A pinned window that closes is forgotten. Never pins Perch's own windows, the
/// desktop or the taskbar, or a window that already stays on top by itself (that is reported). All the rules are in <see cref="PinRules"/> and
/// <see cref="PinTracker"/>; this is the part that asks Windows. It must be made and used on the UI thread.
/// </summary>
internal sealed class AlwaysOnTopService : IDisposable
{
    private sealed class Pinned
    {
        public IntPtr Window;
        public string Label = "";
        public WindowNative.LookMemory Look;
        public PinBorderWindow? Border;
    }

    private readonly Dispatcher ui;
    private readonly PinTracker tracker = new();
    private readonly Dictionary<long, Pinned> pinned = new();
    private readonly GlobalHotKey hotKey = new();
    private readonly DispatcherTimer watch;
    private readonly DispatcherTimer follow;
    private WindowToolsSettings settings = new();
    private HotKeySpec? registered, refused;
    private long lastOrdinary;
    private bool disposed;

    /// <summary>Raised when a window is pinned or let go (so Home, the tray and the page can show the truth).</summary>
    public event Action? Changed;

    /// <summary>Asked to show a short message on screen (the host decides how).</summary>
    public Action<string>? Say { get; set; }

    /// <summary>Why the shortcut did not take (another program has it), or null.</summary>
    public string? ShortcutProblem { get; private set; }

    public AlwaysOnTopService(Dispatcher ui)
    {
        this.ui = ui;
        watch = new DispatcherTimer(DispatcherPriority.Background, ui) { Interval = TimeSpan.FromMilliseconds(250) };
        watch.Tick += (_, _) => Watch();
        follow = new DispatcherTimer(DispatcherPriority.Render, ui) { Interval = TimeSpan.FromMilliseconds(50) };
        follow.Tick += (_, _) => FollowBorders();
        hotKey.Pressed += () => { var r = Toggle(); Say?.Invoke(r.Message); };
        watch.Start();
    }

    public bool Any => tracker.Any;
    public int Count => tracker.Count;
    public string? Detail => tracker.Detail;
    public IReadOnlyList<(long Handle, string Label)> Entries => tracker.Entries;
    public bool IsPinned(long handle) => tracker.IsPinned(handle);
    public WindowToolsSettings Settings => settings;

    // ---- settings

    public void Apply(WindowToolsSettings s)
    {
        if (disposed) return;
        var old = settings;
        settings = s.Clamped();
        ConfigureHotKey();
        if (old.PinBorder != settings.PinBorder || old.PinOpacity != settings.PinOpacity || old.PinClickThrough != settings.PinClickThrough || !SameColour(old, settings))
            RestyleAll();
    }

    private static bool SameColour(WindowToolsSettings a, WindowToolsSettings b) =>
        a.PinBorderColor.R == b.PinBorderColor.R && a.PinBorderColor.G == b.PinBorderColor.G && a.PinBorderColor.B == b.PinBorderColor.B && a.PinBorderColor.A == b.PinBorderColor.A;

    private void ConfigureHotKey()
    {
        var wanted = HotKeySpec.From(settings.AlwaysOnTopKeyCode, settings.AlwaysOnTopModifiers);
        switch (HotKeyPlanner.Plan(wanted, registered, refused))
        {
            case HotKeyAction.Unregister:
                hotKey.Unregister(); registered = null; refused = null; ShortcutProblem = null;
                break;
            case HotKeyAction.Register:
                if (hotKey.Register(wanted!.Value.Modifiers, wanted.Value.Vk)) { registered = wanted; refused = null; ShortcutProblem = null; Log.Info("Always On Top shortcut registered"); }
                else { registered = null; refused = wanted; ShortcutProblem = HotKeyPlanner.ProblemText(hotKey.LastError); }
                break;
            default:
                if (wanted == null) { refused = null; ShortcutProblem = null; }
                break;
        }
    }

    /// <summary>The look and the border follow the settings for every pinned window (the person changed one on the page, or a sync did).</summary>
    private void RestyleAll()
    {
        foreach (var p in pinned.Values.ToList())
        {
            try
            {
                WindowNative.RestoreLook(p.Window, p.Look);
                p.Look = default;
                if (WindowNative.IsWindow(p.Window) && WindowNative.LookIsSafe(WindowNative.Facts(p.Window))) p.Look = WindowNative.ApplyLook(p.Window, settings);
                if (settings.PinBorder)
                {
                    if (p.Border == null) p.Border = new PinBorderWindow(p.Window, settings.PinBorderColor);
                    else p.Border.SetColour(settings.PinBorderColor);
                }
                else { p.Border?.CloseQuietly(); p.Border = null; }
            }
            catch (Exception e) { Log.Warn("Could not restyle a pinned window: " + e.Message); }
        }
        UpdateTimers();
    }

    // ---- which window

    /// <summary>The window to act on: the one in front, or the last ordinary one when Perch or the shell is in front.</summary>
    public WindowFacts? FrontWindow()
    {
        WindowFacts? fore = null, last = null;
        try
        {
            var f = Win32.GetForegroundWindow();
            if (f != IntPtr.Zero) fore = WindowNative.Facts(f);
            if (lastOrdinary != 0 && WindowNative.IsWindow(new IntPtr(lastOrdinary))) last = WindowNative.Facts(new IntPtr(lastOrdinary));
        }
        catch (Exception e) { Log.Warn("Could not read the front window: " + e.Message); }
        return PinRules.ChooseFront(fore, last);
    }

    // ---- pin and unpin

    /// <summary>Pin the front window, or unpin it when it is already pinned (the shortcut, the tray and the page).</summary>
    public PinResult Toggle() => Run(tracker.PlanToggle(FrontWindow()));

    /// <summary>Pin the front window (automation "on").</summary>
    public PinResult PinFront() => Run(tracker.PlanOn(FrontWindow()));

    private PinResult Run(PinStep step)
    {
        if (disposed) return new(false, "Perch is closing.");
        switch (step.Kind)
        {
            case PinStepKind.Pin: return Pin(step.Window!);
            case PinStepKind.Unpin:
            {
                var label = tracker.Entries.FirstOrDefault(e => e.Handle == step.Window!.Handle).Label ?? PinRules.Label(step.Window!);
                Unpin(step.Window!.Handle);
                return new(true, "Unpinned: " + label);
            }
            default: return new(false, step.Reason ?? "That window cannot be pinned.");
        }
    }

    /// <summary>Pin a window by handle (the API): the same rules as the shortcut. Must be called on the UI thread.</summary>
    internal PinResult PinWindow(WindowFacts facts)
    {
        if (disposed) return new(false, "Perch is closing.");
        if (tracker.IsPinned(facts.Handle)) return new(true, "Already pinned: " + PinRules.Label(facts));
        var decision = PinRules.Check(facts);
        return decision.Ok ? Pin(facts) : new(false, decision.Reason ?? "That window cannot be pinned.");
    }

    private PinResult Pin(WindowFacts facts)
    {
        var hwnd = new IntPtr(facts.Handle);
        var label = PinRules.Label(facts);
        try
        {
            if (!WindowNative.Raise(hwnd))
                return new(false, $"Windows would not keep {label} on top. If it runs as an administrator, Perch has to run as one too.");
            var p = new Pinned { Window = hwnd, Label = label };
            if (WindowNative.LookIsSafe(facts)) p.Look = WindowNative.ApplyLook(hwnd, settings);
            if (settings.PinBorder) p.Border = new PinBorderWindow(hwnd, settings.PinBorderColor);
            pinned[facts.Handle] = p;
            tracker.Add(facts.Handle, label);
            UpdateTimers();
            FollowBorders();
            Log.Info("Pinned a window on top");
            Changed?.Invoke();
            return new(true, "Pinned on top: " + label);
        }
        catch (Exception e)
        {
            Log.Error("Could not pin a window", e);
            return new(false, "Could not pin that window: " + e.Message);
        }
    }

    /// <summary>Let one window go (it stays open and keeps its place; it just no longer stays on top).</summary>
    public void Unpin(long handle)
    {
        if (!pinned.TryGetValue(handle, out var p)) { tracker.Remove(handle); return; }
        Release(p, windowStillThere: true);
        pinned.Remove(handle);
        tracker.Remove(handle);
        UpdateTimers();
        Log.Info("Unpinned a window");
        Changed?.Invoke();
    }

    /// <summary>Let every pinned window go. Returns how many were pinned.</summary>
    public int UnpinAll()
    {
        var all = pinned.Values.ToList();
        foreach (var p in all) Release(p, windowStillThere: true);
        pinned.Clear();
        tracker.Clear();
        UpdateTimers();
        if (all.Count > 0) { Log.Info("Unpinned every window"); Changed?.Invoke(); }
        return all.Count;
    }

    private static void Release(Pinned p, bool windowStillThere)
    {
        try { p.Border?.CloseQuietly(); } catch { }
        p.Border = null;
        if (!windowStillThere || !WindowNative.IsWindow(p.Window)) return;
        try { WindowNative.RestoreLook(p.Window, p.Look); } catch (Exception e) { Log.Warn("Could not restore a window's look: " + e.Message); }
        try { WindowNative.Lower(p.Window); } catch (Exception e) { Log.Warn("Could not let a window go: " + e.Message); }
    }

    // ---- watching

    private void UpdateTimers()
    {
        var borders = pinned.Values.Any(p => p.Border != null);
        if (borders && !follow.IsEnabled) follow.Start();
        else if (!borders && follow.IsEnabled) follow.Stop();
    }

    private void FollowBorders()
    {
        foreach (var p in pinned.Values.ToList())
        {
            try { if (p.Border != null && !p.Border.Follow()) { p.Border.CloseQuietly(); p.Border = null; } }
            catch (Exception e) { Log.Warn("A pin border could not follow its window: " + e.Message); }
        }
    }

    private void Watch()
    {
        try
        {
            // Remember the last ordinary window that was in front, so a click on the tray or on Perch's own page still knows what to pin.
            var f = Win32.GetForegroundWindow();
            if (f != IntPtr.Zero)
            {
                var facts = WindowNative.Facts(f);
                if (!facts.IsOwnProcess && !PinRules.IsShell(facts.ClassName) && facts.IsVisible && !facts.IsMinimised) lastOrdinary = facts.Handle;
            }

            if (pinned.Count == 0) return;
            // A closed window is forgotten; one that no longer stays on top (the app took it off) is forgotten too.
            var gone = tracker.Forget(h => WindowNative.IsWindow(new IntPtr(h)) && WindowNative.IsTopmost(new IntPtr(h)));
            if (gone.Count == 0) return;
            foreach (var h in gone)
            {
                if (!pinned.Remove(h, out var p)) continue;
                Release(p, windowStillThere: WindowNative.IsWindow(p.Window));
            }
            UpdateTimers();
            Log.Info($"Forgot {gone.Count} pinned window(s) that closed or stopped staying on top");
            Changed?.Invoke();
        }
        catch (Exception e) { Log.Warn("Always On Top could not check its windows: " + e.Message); }
    }

    // ---- stop

    public void Dispose()
    {
        if (disposed) return;
        try { UnpinAll(); } catch (Exception e) { Log.Warn("Always On Top did not stop cleanly: " + e.Message); }
        disposed = true;
        watch.Stop(); follow.Stop();
        hotKey.Dispose();
        Changed = null;
    }
}
