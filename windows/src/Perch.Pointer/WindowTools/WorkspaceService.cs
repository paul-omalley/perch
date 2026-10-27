using System.Diagnostics;
using Perch.Platform;
using Perch.Platform.Features;
using Perch.Pointer.Core;

namespace Perch.Pointer.WindowTools;

/// <summary>
/// Workspaces: capture the open windows, edit a workspace, and run one (start the apps that are not open, wait for their first window, put every window
/// where the workspace says). The decisions are in Perch.Pointer.Core (<see cref="WorkspacePlan"/> and friends); this asks Windows. A run happens on a
/// worker thread, never the UI thread, and never closes, quits or kills anything: it only starts programs and moves and un-minimises windows. One run at a time.
/// </summary>
internal sealed class WorkspaceService
{
    private readonly IPerchHost host;
    private int running;

    /// <summary>Raised on any thread when a run starts or ends.</summary>
    public event Action? Changed;

    /// <summary>Asked to show a short message on screen, for a few seconds (the host puts it on the UI thread).</summary>
    public Action<string, double>? Say { get; set; }

    public bool IsRunning => Volatile.Read(ref running) == 1;
    public string? RunningName { get; private set; }

    public WorkspaceService(IPerchHost host) { this.host = host; }

    // ---- reading and editing (UI thread)

    public List<Workspace> List() => WorkspaceStore.Read(host.Config);

    /// <summary>A workspace by id or by name; the error is in words when there is none, or the name is shared by two.</summary>
    public (Workspace? Workspace, string? Error) Find(string? idOrName)
    {
        var all = List();
        if (WorkspaceStore.FindByIdOrName(all, idOrName) is { } w) return (w, null);
        var name = (idOrName ?? "").Trim();
        var same = all.Count(x => string.Equals(x.Name.Trim(), name, StringComparison.OrdinalIgnoreCase));
        return (null, same > 1 ? $"More than one workspace is called \"{name}\". Use its id, or rename one." : $"There is no workspace called \"{name}\".");
    }

    /// <summary>Change one workspace (by id) in a copy of the config and save it.</summary>
    public void Edit(string id, Action<Workspace> change)
    {
        var copy = WorkspaceStore.Edit(host.Config, list => { if (WorkspaceStore.Find(list, id) is { } w) change(w); });
        host.UpdateConfig(copy);
    }

    public void EditAll(Action<List<Workspace>> change) => host.UpdateConfig(WorkspaceStore.Edit(host.Config, change));

    public string Rename(string id, string name)
    {
        var final = name;
        EditAll(list => { if (WorkspaceStore.Find(list, id) is { } w) final = WorkspaceEdit.Rename(list, w, name); });
        return final;
    }

    public void Delete(string id) => EditAll(list => list.RemoveAll(w => string.Equals(w.Id, id, StringComparison.OrdinalIgnoreCase)));

    // ---- capture

    /// <summary>The open windows worth saving, front first, each with its display and place.</summary>
    public List<CaptureCandidate> CaptureCandidates() =>
        WorkspaceCapture.Candidates(WindowNative.OpenWindows(), WindowNative.Displays(), WindowNative.AppNameOf);

    /// <summary>Save the chosen windows as a new workspace with a name nobody has used. Returns the workspace.</summary>
    public Workspace Create(string? name, IEnumerable<CaptureCandidate> chosen)
    {
        Workspace? made = null;
        EditAll(list =>
        {
            made = WorkspaceEdit.NewWorkspace(name, list.Select(w => w.Name), WorkspaceCapture.ItemsFor(chosen));
            list.Add(made);
        });
        return made!;
    }

    /// <summary>'Update from open windows' for one workspace.</summary>
    public UpdateOutcome UpdateFromOpen(string id)
    {
        var open = CaptureCandidates();
        UpdateOutcome outcome = new(0, Array.Empty<string>());
        Edit(id, w => outcome = WorkspaceCapture.Update(w, open));
        return outcome;
    }

    // ---- editing a workspace that exists

    /// <summary>The displays now, for the monitor pickers.</summary>
    public IReadOnlyList<WorkDisplay> Displays() => WindowNative.Displays();

    /// <summary>Add the chosen open windows to the end of a workspace. Everything else in it is left as it was. Returns how many were added.</summary>
    public int AddWindows(string id, IEnumerable<CaptureCandidate> chosen)
    {
        var added = 0;
        var list = chosen.ToList();
        Edit(id, w => added = WorkspaceMerge.AddWindows(w, list));
        return added;
    }

    /// <summary>Apply a redesign (see <see cref="WorkspaceMerge.ApplyRedesign"/>) and the new name. Null when the workspace changed while the dialog was open (nothing is saved).</summary>
    public RedesignOutcome? Redesign(string id, IEnumerable<(RedesignRow Row, bool Ticked)> choices, int itemCountAtStart, string? newName)
    {
        RedesignOutcome? outcome = null;
        var picks = choices.ToList();
        EditAll(list =>
        {
            if (WorkspaceStore.Find(list, id) is not { } w) return;
            outcome = WorkspaceMerge.ApplyRedesign(w, picks, itemCountAtStart);
            if (outcome != null && !string.IsNullOrWhiteSpace(newName) && !string.Equals(newName.Trim(), w.Name.Trim(), StringComparison.Ordinal)) WorkspaceEdit.Rename(list, w, newName);
        });
        return outcome;
    }

    /// <summary>Add an app that is not open.</summary>
    public WorkspaceItem? AddExe(string id, string exe, DisplayRef? display, LayoutPreset preset)
    {
        WorkspaceItem? made = null;
        var name = AppNameOf(exe);
        Edit(id, w => made = WorkspaceMerge.AddExe(w, exe, name, display, preset));
        return made;
    }

    private static string? AppNameOf(string exe) { try { return WindowNative.AppNameOf(exe); } catch { return null; } }

    /// <summary>Change one item's screen and/or place without capturing.</summary>
    public void PlaceItem(string id, int index, DisplayRef? display, LayoutPreset? preset, FrameFraction? exact = null)
    {
        Edit(id, w =>
        {
            if (index < 0 || index >= w.Items.Count) return;
            var item = w.Items[index];
            if (display != null) WorkspacePresets.SetDisplay(item, display);
            if (preset is { } p) WorkspacePresets.SetFrame(item, WorkspacePresets.Fraction(p));
            if (exact != null) WorkspacePresets.SetFrame(item, exact);
        });
    }

    // ---- running

    /// <summary>What a caller outside the app (the automation API's run job) can watch and steer while a run goes. The app's own Run buttons pass none.</summary>
    internal sealed class RunObserver
    {
        /// <summary>Asked before each item and while waiting for a window. A cancel never undoes what was done: apps already opened stay open.</summary>
        public Func<bool> ShouldCancel { get; init; } = () => false;
        public Action<int> Begin { get; init; } = _ => { };
        public Action<int, string> Step { get; init; } = (_, _) => { };
        public Action<int, StepResult> Item { get; init; } = (_, _) => { };
        public Action End { get; init; } = () => { };
        public Action<string> Fail { get; init; } = _ => { };
    }

    private volatile bool cancelRequested;
    private volatile int stepAt, stepOf;
    private volatile string? stepLabel;

    /// <summary>Asks the run in progress to stop before its next item (the Run buttons and the API's job both honour it).</summary>
    public void RequestCancel() => cancelRequested = true;

    /// <summary>The step the run in progress has reached, for the automation API's status.</summary>
    public (int Step, int Of, string? Label)? StepNow => IsRunning && stepOf > 0 ? (stepAt, stepOf, stepLabel) : null;

    /// <summary>The id of the workspace being run, or null.</summary>
    public string? RunningId { get; private set; }

    /// <summary>Start a workspace in the background. Returns an error to show, or null when it has started.</summary>
    public string? Start(Workspace workspace) => Start(workspace, null);

    internal string? Start(Workspace workspace, RunObserver? observer)
    {
        if (Interlocked.CompareExchange(ref running, 1, 0) != 0) return $"The workspace {RunningName} is still running.";
        var copy = workspace.Clone();
        RunningName = copy.Name;
        RunningId = copy.Id;
        cancelRequested = false; stepAt = 0; stepOf = 0; stepLabel = null;
        Log.Info("Workspace run started");
        Changed?.Invoke();
        Task.Run(() => RunCore(copy, observer));
        return null;
    }

    private void Hud(string message, double seconds = 1.6) { try { Say?.Invoke(message, seconds); } catch (Exception e) { Log.Warn("Could not show a workspace message: " + e.Message); } }

    private static bool Usable(OpenWindow w) => WorkspaceCapture.Matchable(w.Facts, w.Frame);

    private void RunCore(Workspace workspace, RunObserver? observer)
    {
        var result = new WorkspaceResult();
        var stop = new Func<bool>(() => cancelRequested || (observer?.ShouldCancel() ?? false));
        var planned = 0;
        try
        {
            if (workspace.Items.Count == 0) { Hud($"{workspace.Name} has no apps yet.", 3); observer?.Begin(0); observer?.End(); return; }
            Hud("Workspace: " + workspace.Name);
            var displays = WindowNative.Displays();
            var windows = WindowNative.OpenWindows().Where(Usable).Select(w => w.Facts).ToList();
            var steps = WorkspacePlan.Build(workspace, windows, displays, File.Exists);
            planned = steps.Count;
            stepOf = steps.Count;
            var claimed = new HashSet<long>(steps.Where(s => s.Kind == StepKind.Move).Select(s => s.Window!.Handle));
            observer?.Begin(steps.Count);
            for (var n = 0; n < steps.Count; n++)
            {
                var step = steps[n];
                if (stop()) break;
                var name = step.Item.DisplayName;
                stepAt = n + 1; stepLabel = name;
                observer?.Step(n, name);
                StepResult r;
                try
                {
                    r = step.Kind switch
                    {
                        StepKind.Skip => new StepResult(name, StepOutcome.Skipped, step.Reason, step.Code, Handle: step.Window?.Handle),
                        StepKind.Move => Move(step, step.Window!.Handle, launched: false),
                        _ => LaunchAndMove(step, claimed, stop),
                    };
                }
                catch (Exception e)
                {
                    Log.Error($"Workspace step failed for {name}", e);
                    r = new StepResult(name, StepOutcome.Skipped, $"{name} could not be placed", null, "internal");
                }
                result.Add(r);
                observer?.Item(n, r);
            }
        }
        catch (Exception e)
        {
            Log.Error("A workspace run failed", e);
            Hud("That workspace did not run: " + e.Message, 4);
            observer?.Fail(e.Message);
            return;
        }
        finally
        {
            Volatile.Write(ref running, 0);
            RunningName = null; RunningId = null; stepOf = 0;
            Changed?.Invoke();
        }
        var summary = result.Summary();
        if (result.Results.Count < planned) summary += ". Stopped before the rest.";
        Log.Info("Workspace run finished: " + summary);
        Hud($"{workspace.Name}: {summary}", 4.5);
        observer?.End();
    }

    private StepResult Move(WorkspaceStep step, long handle, bool launched)
    {
        var name = step.Item.DisplayName;
        var hwnd = new IntPtr(handle);
        var outcome = WindowNative.Place(hwnd, step.Placement!.Frame, step.Item.Minimised);
        if (outcome == WindowNative.PlaceResult.Placed && launched)
        {
            // A window that has just opened often moves itself once more as it restores its own last position: check once and say it again.
            Thread.Sleep(600);
            if (WindowNative.IsWindow(hwnd) && WindowNative.Frame(hwnd) is { } now && !Near(now, step.Placement.Frame) && !step.Item.Minimised)
                outcome = WindowNative.Place(hwnd, step.Placement.Frame, false);
        }
        return outcome switch
        {
            WindowNative.PlaceResult.Placed => new StepResult(name, launched ? StepOutcome.Launched : StepOutcome.Moved, null, null, null, handle, step.Placement.Frame, step.Placement.Display.Index),
            WindowNative.PlaceResult.NeedsAdministrator => new StepResult(name, StepOutcome.Skipped, $"{name} runs as an administrator, so Perch cannot move it", V2Reasons.ElevatedWindow, null, handle),
            _ => new StepResult(name, StepOutcome.Skipped, $"Windows would not move {name}", null, "internal", handle),
        };
    }

    private static bool Near(RectD a, RectD b) => Math.Abs(a.X - b.X) <= 4 && Math.Abs(a.Y - b.Y) <= 4 && Math.Abs(a.Width - b.Width) <= 4 && Math.Abs(a.Height - b.Height) <= 4;

    private StepResult LaunchAndMove(WorkspaceStep step, HashSet<long> claimed, Func<bool> stop)
    {
        var item = step.Item;
        var name = item.DisplayName;
        var exe = item.Windows!.Exe!;
        Hud($"Opening {name}...");
        try
        {
            using var started = Process.Start(new ProcessStartInfo(exe) { UseShellExecute = true, WorkingDirectory = Path.GetDirectoryName(exe) ?? "" });
        }
        catch (Exception e)
        {
            Log.Warn($"Could not start {name}: {e.Message}");
            return new StepResult(name, StepOutcome.Skipped, $"{name} could not be started", V2Reasons.LaunchFailed, "internal");
        }

        var timeout = TimeSpan.FromSeconds(item.TimeoutSeconds);
        var clock = Stopwatch.StartNew();
        WindowFacts? hit = null;
        while (clock.Elapsed < timeout)
        {
            hit = Find(item, claimed);
            if (hit != null) break;
            // A cancel stops the wait, not the app that is already starting: it stays open, unplaced.
            if (stop()) return new StepResult(name, StepOutcome.Launched, $"{name} was opened, then the run was stopped before its window was placed");
            Thread.Sleep(250);
        }
        if (hit == null) return new StepResult(name, StepOutcome.Skipped, $"{name} showed no window in {item.TimeoutSeconds:0} seconds", V2Reasons.TimedOut, "timeout");

        // The first window of an app is often a splash screen that is replaced by the real one: wait a moment and take what is there then.
        Thread.Sleep(700);
        if (Find(item, claimed) is { } settled) hit = settled;
        claimed.Add(hit.Handle);
        if (step.Placement == null) return new StepResult(name, StepOutcome.Launched, null, null, null, hit.Handle);          // an item with no place saved is only started
        return Move(step, hit.Handle, launched: true);
    }

    private static WindowFacts? Find(WorkspaceItem item, HashSet<long> claimed)
    {
        var list = WindowNative.OpenWindows().Where(Usable).Select(w => w.Facts).ToList();
        return WorkspaceMatch.Assign(new[] { item }, list, claimed)[0];
    }
}

/// <summary>The reason codes the automation API uses (Perch.Pointer.Core.V2.WorkspaceReason), under short names for this file.</summary>
internal static class V2Reasons
{
    public const string ElevatedWindow = Perch.Pointer.Core.V2.WorkspaceReason.ElevatedWindow;
    public const string LaunchFailed = Perch.Pointer.Core.V2.WorkspaceReason.LaunchFailed;
    public const string TimedOut = Perch.Pointer.Core.V2.WorkspaceReason.TimedOut;
}
