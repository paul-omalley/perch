using Perch.Platform;
using Perch.Platform.Native;
using Perch.Pointer.Core;

namespace Perch.Pointer.ZoomTools;

/// <summary>
/// Zoom, Draw and the break timer: the three global hot keys (registered through <see cref="GlobalHotKey"/>), and the one overlay at a time on the display the
/// pointer is on. A mode started again while it is showing ends. All the rules (view maths, drawing, break state machine, hot key planning) are in
/// Perch.Pointer.Core; this is the part that asks Windows. It must be made and used on the UI thread.
/// </summary>
internal sealed class ZoomToolsService : IDisposable
{
    private sealed class Slot : IDisposable
    {
        public readonly GlobalHotKey Key = new();
        public HotKeySpec? Registered, Refused;
        public string? Problem;
        private readonly string name;

        public Slot(string name) { this.name = name; }

        public void Configure(HotKeySpec? wanted)
        {
            switch (HotKeyPlanner.Plan(wanted, Registered, Refused))
            {
                case HotKeyAction.Unregister:
                    Key.Unregister(); Registered = null; Refused = null; Problem = null;
                    break;
                case HotKeyAction.Register:
                    if (Key.Register(wanted!.Value.Modifiers, wanted.Value.Vk)) { Registered = wanted; Refused = null; Problem = null; Log.Info(name + " shortcut registered"); }
                    else { Registered = null; Refused = wanted; Problem = HotKeyPlanner.ProblemText(Key.LastError); }
                    break;
                default:
                    if (wanted == null) { Refused = null; Problem = null; }
                    break;
            }
        }

        public void Dispose() => Key.Dispose();
    }

    private readonly Slot zoomSlot = new("Zoom"), drawSlot = new("Draw"), breakSlot = new("Break timer");
    private ZoomToolsSettings settings = new();
    private ZoomOverlayWindow? overlay;
    private BreakWindow? breakWindow;
    private bool disposed;

    /// <summary>Raised when a mode starts or ends (so the tray menu and the page can show the truth).</summary>
    public event Action? Changed;

    /// <summary>Asked to show a short message on screen.</summary>
    public Action<string>? Say { get; set; }

    public ZoomToolsSettings Settings => settings;
    public bool BreakRunning => breakWindow != null;
    public bool ZoomShowing => overlay != null;
    /// <summary>Draw is on (the overlay is in Draw mode).</summary>
    public bool DrawShowing => overlay?.Current == ZoomOverlayWindow.Mode.Draw;
    /// <summary>The break timer as the automation API says it: idle, running (with the seconds left) or expired (with how long it has run over).</summary>
    public (string Phase, int? SecondsLeft, int? OverSeconds) BreakState()
    {
        if (breakWindow is not { } w) return ("idle", null, null);
        return w.IsExpired ? ("expired", null, (int)Math.Floor(w.OverSeconds)) : ("running", (int)Math.Ceiling(w.RemainingSeconds), null);
    }
    public string? ZoomShortcutProblem => zoomSlot.Problem;
    public string? DrawShortcutProblem => drawSlot.Problem;
    public string? BreakShortcutProblem => breakSlot.Problem;

    public ZoomToolsService()
    {
        zoomSlot.Key.Pressed += () => Report(ShowZoom());
        drawSlot.Key.Pressed += () => Report(ShowDraw());
        breakSlot.Key.Pressed += () => Report(StartBreak(null, toggle: true));
    }

    private void Report((bool Ok, string Message) result) { if (!result.Ok) Say?.Invoke(result.Message); }

    public void Apply(ZoomToolsSettings s)
    {
        if (disposed) return;
        settings = s.Clamped();
        zoomSlot.Configure(settings.ZoomHotKey);
        drawSlot.Configure(settings.DrawHotKey);
        breakSlot.Configure(settings.BreakHotKey);
    }

    // ---- the modes

    /// <summary>Still zoom: a snapshot of the display the pointer is on, zoomed. Starting it while it shows ends it.</summary>
    public (bool Ok, string Message) ShowZoom()
    {
        if (disposed) return (false, "Perch is closing.");
        if (breakWindow != null) return (false, "A break is on. End it first.");
        if (overlay != null) { overlay.CloseQuietly(); return (true, "Zoom closed"); }
        return Open(startZoomed: true);
    }

    /// <summary>Draw: on the picture while zoomed, or on a snapshot at 1x. Starting it while it shows ends it.</summary>
    public (bool Ok, string Message) ShowDraw()
    {
        if (disposed) return (false, "Perch is closing.");
        if (breakWindow != null) return (false, "A break is on. End it first.");
        if (overlay != null)
        {
            if (overlay.Current == ZoomOverlayWindow.Mode.Draw) { overlay.CloseQuietly(); return (true, "Draw closed"); }
            overlay.SwitchToDraw();
            return (true, "Drawing");
        }
        return Open(startZoomed: false);
    }

    private (bool Ok, string Message) Open(bool startZoomed)
    {
        try
        {
            var display = FullDisplayWindow.DisplayUnderPointer();
            if (display is not { } d) return (false, "Windows would not say which display the pointer is on.");
            var picture = ZoomOverlayWindow.Snapshot(d);          // before the window exists, so it is not in the picture
            if (picture == null) return (false, "Windows would not let Perch copy the screen.");
            var window = new ZoomOverlayWindow(d, picture, settings, startZoomed);
            window.Closed += (_, _) => { if (ReferenceEquals(overlay, window)) overlay = null; Changed?.Invoke(); };
            overlay = window;
            window.Present();
            Changed?.Invoke();
            return (true, startZoomed ? "Zoom" : "Draw");
        }
        catch (Exception e)
        {
            Log.Error("Could not start Zoom and Draw", e);
            overlay = null;
            return (false, "That did not work: " + e.Message);
        }
    }

    /// <summary>The break timer. With <paramref name="toggle"/> (a hot key, the tray, a button) starting it while it runs ends it; without (automation) it starts again from the new time.</summary>
    public (bool Ok, string Message) StartBreak(int? minutes, bool toggle)
    {
        if (disposed) return (false, "Perch is closing.");
        if (breakWindow != null)
        {
            breakWindow.CloseQuietly();
            if (toggle) return (true, "Break ended");
        }
        overlay?.CloseQuietly();
        try
        {
            var display = FullDisplayWindow.DisplayUnderPointer();
            if (display is not { } d) return (false, "Windows would not say which display the pointer is on.");
            var m = Math.Clamp(minutes ?? settings.BreakMinutes, ZoomToolsSettings.MinBreakMinutes, ZoomToolsSettings.MaxBreakMinutes);
            var window = new BreakWindow(d, settings, m);
            window.Closed += (_, _) => { if (ReferenceEquals(breakWindow, window)) breakWindow = null; Changed?.Invoke(); };
            breakWindow = window;
            window.Present();
            Changed?.Invoke();
            return (true, $"Break started: {m} minute{(m == 1 ? "" : "s")}");
        }
        catch (Exception e)
        {
            Log.Error("Could not start the break timer", e);
            breakWindow = null;
            return (false, "That did not work: " + e.Message);
        }
    }

    public (bool Ok, string Message) StopBreak()
    {
        if (breakWindow == null) return (true, "No break is running");
        breakWindow.CloseQuietly();
        return (true, "Break ended");
    }

    /// <summary>End whatever is showing (Perch quits or pauses).</summary>
    public void CloseAll()
    {
        try { overlay?.CloseQuietly(); } catch (Exception e) { Log.Warn("Could not close Zoom: " + e.Message); }
        try { breakWindow?.CloseQuietly(); } catch (Exception e) { Log.Warn("Could not close the break timer: " + e.Message); }
    }

    public void Dispose()
    {
        if (disposed) return;
        CloseAll();
        disposed = true;
        zoomSlot.Dispose(); drawSlot.Dispose(); breakSlot.Dispose();
    }
}
