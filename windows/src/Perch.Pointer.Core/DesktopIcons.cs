namespace Perch.Pointer.Core;

// Hide Desktop on Windows hides the desktop icons the way Explorer's own View > "Show desktop icons" does: it sends that command (WM_COMMAND 0x7402) to the desktop's
// SHELLDLL_DefView, and falls back to hiding the icon layer (the SysListView32) itself when the command changes nothing. Whatever it does is checked afterwards: Hide Desktop is only
// "on" when the icons really are hidden. The rules (DesktopTree, DesktopIconPlanner) and the sequence here are pure, so they are tested with made-up window trees;
// the real Windows calls sit behind IDesktopShell.

/// <summary>The desktop windows, as the Windows side offers them.</summary>
public interface IDesktopShell
{
    /// <summary>Read the desktop's window tree and the HideIcons setting now.</summary>
    DesktopObservation Observe();
    /// <summary>Send WM_COMMAND 0x7402 to the desktop view. Returns false when Explorer did not take it (it is hung, or the window went away). Must not block for long.</summary>
    bool SendToggleCommand(long defView);
    /// <summary>Show or hide a window of Explorer's directly (ShowWindow). Must not block on a stuck Explorer.</summary>
    void SetWindowVisible(long window, bool visible);
    void Sleep(int milliseconds);
}

/// <summary>A note left on disk while Perch has the icons hidden, so a Perch that was killed or crashed can put them back the next time it starts.</summary>
public interface IDesktopIconMarker
{
    bool Exists { get; }
    void Write();
    void Clear();
}

/// <summary>Hides and shows the desktop icons, checks that it worked, and guarantees they come back: the marker is written before anything is changed and removed only after the icons are shown again.
/// If the icons were already hidden when Perch was asked (the user hid them), Perch counts as on but never shows them.</summary>
public sealed class DesktopIconController
{
    private readonly IDesktopShell shell;
    private readonly IDesktopIconMarker marker;
    private readonly Action<string> log;
    private readonly int settleMs, pollMs;
    private int failures;

    public DesktopIconController(IDesktopShell shell, IDesktopIconMarker marker, Action<string>? log = null, int settleMs = 400, int pollMs = 50)
    {
        this.shell = shell; this.marker = marker; this.log = log ?? (_ => { }); this.settleMs = settleMs; this.pollMs = pollMs;
    }

    /// <summary>Hide Desktop is on: the icons are hidden (by Perch, or by the user before Perch was asked).</summary>
    public bool Active { get; private set; }
    /// <summary>Perch itself hid the icons, so Perch is the one that puts them back.</summary>
    public bool PerchHid { get; private set; }
    public DesktopMethod HiddenWith { get; private set; }

    // ---- the public moves

    /// <summary>Hide the icons and check that they are hidden.</summary>
    public DesktopIconResult Hide()
    {
        if (Active) return new DesktopIconResult { Ok = true, AlreadyThere = true };
        var startedHidden = Analyse().IconsHidden == true;
        if (!startedHidden) marker.Write();                  // first, so a crash after this point is always repaired
        var r = Apply(true);
        if (!r.Ok)
        {
            if (!startedHidden) marker.Clear();
            return r;
        }
        Active = true; failures = 0;
        PerchHid = !r.AlreadyThere;
        HiddenWith = r.Method;
        if (r.AlreadyThere) { log("Hide Desktop: the icons were already hidden before Perch was asked, so Perch will leave them hidden when it is turned off"); marker.Clear(); }
        return r;
    }

    /// <summary>Turn Hide Desktop off: show the icons again if Perch was the one that hid them. Safe to call at any time.</summary>
    public DesktopIconResult Show()
    {
        Active = false;
        if (!PerchHid) { marker.Clear(); return new DesktopIconResult { Ok = true, AlreadyThere = true }; }
        var r = Apply(false);
        if (r.Ok) { PerchHid = false; HiddenWith = DesktopMethod.None; marker.Clear(); }
        else log("Hide Desktop could not show the icons again (" + r.Reason + "); the note stays so the next start tries again");
        return r;
    }

    /// <summary>About once a second while on: if Explorer shows the icons again (it restarted, or something toggled them) and Perch hid them, hide them again. Null when there was nothing to do.</summary>
    public DesktopIconResult? KeepHidden()
    {
        if (!Active) return null;
        var view = Analyse();
        if (view.IconsHidden == true) { failures = 0; return null; }
        if (!DesktopIconPlanner.ShouldReHide(view, PerchHid, failures)) return null;
        log("Hide Desktop: the icons are showing again, hiding them again");
        var r = Apply(true);
        if (r.Ok) { failures = 0; HiddenWith = r.Method; } else failures++;
        return r;
    }

    /// <summary>At start: if a previous Perch left the note (it was killed or crashed with the icons hidden), show them and clear it. True when that happened.</summary>
    public bool RecoverFromLastRun()
    {
        if (!marker.Exists) return false;
        log("Hide Desktop: a note from an earlier run says the icons were hidden, showing them");
        var r = Apply(false);
        if (r.Ok) marker.Clear();
        else log("Hide Desktop: could not show the icons from the earlier run: " + r.Reason);
        return r.Ok;
    }

    // ---- one verified change

    private DesktopView Analyse() => DesktopTree.Analyse(shell.Observe());

    /// <summary>Make the icons hidden or shown, then read the desktop again to see that they are. Tries Explorer's command first, then the layer directly.</summary>
    public DesktopIconResult Apply(bool wantHidden)
    {
        var steps = new List<string>();
        void Step(string s) { steps.Add(s); log("Hide Desktop: " + s); }
        var view = Analyse();
        Step($"wanted {(wantHidden ? "hidden" : "shown")}; found {Describe(view)}");
        var step = DesktopIconPlanner.First(view, wantHidden);
        if (step == DesktopIconPlanner.Step.Nothing)
        {
            Step("the icons are already like that");
            return new DesktopIconResult { Ok = true, AlreadyThere = true, Steps = steps };
        }
        var method = DesktopMethod.None;
        while (step is DesktopIconPlanner.Step.SendCommand or DesktopIconPlanner.Step.ShowWindowDirect)
        {
            bool waited;
            if (step == DesktopIconPlanner.Step.SendCommand)
            {
                method = DesktopMethod.Command;
                var delivered = shell.SendToggleCommand(view.DefView!.Handle);
                Step(delivered ? $"sent Explorer's \"Show desktop icons\" command (0x{DesktopTree.ToggleIconsCommand:X}) to window {view.DefView.Handle}" : "Explorer did not answer the \"Show desktop icons\" command");
                waited = delivered;
            }
            else
            {
                method = DesktopMethod.Direct;
                shell.SetWindowVisible(view.ListView!.Handle, !wantHidden);
                Step($"{(wantHidden ? "hid" : "showed")} the icon layer (window {view.ListView.Handle}) directly");
                waited = true;
            }
            if (waited)
            {
                for (var t = 0; t < settleMs; t += pollMs)
                {
                    shell.Sleep(pollMs);
                    view = Analyse();
                    if (view.IconsHidden == wantHidden)
                    {
                        Step($"checked: the icons are {(wantHidden ? "hidden" : "shown")} (after {t + pollMs} ms)");
                        return new DesktopIconResult { Ok = true, Method = method, Steps = steps };
                    }
                }
                Step($"checked: the icons did not change within {settleMs} ms; found {Describe(view)}");
            }
            else view = Analyse();
            if (view.IconsHidden == wantHidden) return new DesktopIconResult { Ok = true, Method = method, Steps = steps };
            step = DesktopIconPlanner.Next(step, view);
        }
        var reason = DesktopIconPlanner.Describe(view, wantHidden);
        Step("failed: " + reason);
        return DesktopIconResult.Fail(reason, steps);
    }

    public static string Describe(DesktopView v)
        => (v.DefView == null ? "no SHELLDLL_DefView" : $"SHELLDLL_DefView {v.DefView.Handle} in {v.Host?.Class ?? "?"} {v.Host?.Handle}")
        + (v.ListView == null ? ", no SysListView32" : $", SysListView32 {v.ListView.Handle} {(v.ListViewVisible == true ? "visible" : "hidden")}")
        + $", HideIcons {(v.HideIcons?.ToString() ?? "not set")}";
}
