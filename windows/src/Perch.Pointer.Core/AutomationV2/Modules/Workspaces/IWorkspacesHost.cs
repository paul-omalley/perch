namespace Perch.Pointer.Core.V2;

// The workspaces area's view of the app (contract section 15.1): one narrow interface, implemented by the Windows app in Perch.Windows/Control/AutomationV2/HostBridge.Workspaces.cs
// and by a fake in the tests. Everything the module decides (names, ids, plans, validation, import and export, results) is pure code in this folder; this interface is only
// what needs the system or the app's own services. Mirrors WorkspacesHost.swift on the Mac.

/// <summary>A display as the API names it: the contract's stable id ("d-" plus 12 hex) next to the layout code's <see cref="WorkDisplay"/> (Index is the 0-based position items store; the API shows it plus one).</summary>
public sealed record WorkspaceDisplay(string Id, WorkDisplay Info)
{
    public string Name => Info.Title;
}

/// <summary>An app a person can name when adding an item: what to call it and the program that starts it.</summary>
public sealed record WorkspaceAppInfo(string Name, string Exe);

/// <summary>What happened to one item of a run (the job's itemResult).</summary>
public sealed record WorkspaceRunItemResult(string Outcome, string? Note = null, string? Reason = null, string? ErrorCode = null, string? WindowId = null, string? DisplayId = null, RectD? Rect = null);

/// <summary>What the host calls while it carries out a run, in this order: Begin, then for each item Step and Item, then End (or Fail). ShouldCancel is asked before each item and while waiting for a window.</summary>
public sealed class WorkspaceRunHooks
{
    public Func<bool> ShouldCancel { get; init; } = () => false;
    public Action<int> Begin { get; init; } = _ => { };
    public Action<int, string> Step { get; init; } = (_, _) => { };
    public Action<int, WorkspaceRunItemResult> Item { get; init; } = (_, _) => { };
    public Action End { get; init; } = () => { };
    public Action<Failure> Fail { get; init; } = _ => { };
}

/// <summary>A workspace being run now, by anything (the app, a link, the CLI).</summary>
public sealed record WorkspaceRunState(string Id, string Name, int Step = 0, int Of = 0, string? Label = null);

/// <summary>The result of editing the list: applied (the whole list now), declined (the change gave up) or timed out (the UI thread did not answer).</summary>
public sealed record WorkspaceEditOutcome(WorkspaceEditKind Kind, IReadOnlyList<Workspace>? List = null)
{
    public static WorkspaceEditOutcome Applied(IReadOnlyList<Workspace> list) => new(WorkspaceEditKind.Applied, list);
    public static readonly WorkspaceEditOutcome Declined = new(WorkspaceEditKind.Declined);
    public static readonly WorkspaceEditOutcome TimedOut = new(WorkspaceEditKind.TimedOut);
}

public enum WorkspaceEditKind { Applied, Declined, TimedOut }

/// <summary>'Update from open windows': the workspace with each open item's display and place re-read, how many changed and the names of the apps that are not open.</summary>
public sealed record WorkspaceUpdateResult(Workspace Workspace, int Updated, IReadOnlyList<string> Missing);

public interface IWorkspacesHost
{
    /// <summary>The workspaces now, in the order the app shows them: copies (an edit never touches them), with an id on every item.</summary>
    IReadOnlyList<Workspace> Workspaces();
    /// <summary>The displays now, with their ids.</summary>
    IReadOnlyList<WorkspaceDisplay> Displays();
    /// <summary>The windows a run may take for an item (the capture rules, minimised ones included).</summary>
    IReadOnlyList<WindowFacts> OpenWindows();
    /// <summary>Whether the program is on this PC. Null when this host cannot tell.</summary>
    bool? ProgramExists(string exe);
    /// <summary>What a run needs that is missing now. Always empty on Windows.</summary>
    IReadOnlyList<string> MissingPermissions();
    /// <summary>
    /// Replace the list through the app's own path (the one the pages use), so the config revision, the sync item and setting.changed behave as for an edit in the app.
    /// <paramref name="change"/> runs on the UI thread against the live list (copies) and returns the new list, or null to decline. With <paramref name="undo"/>, the app's
    /// own Undo toast is offered with that text.
    /// </summary>
    WorkspaceEditOutcome Edit(string source, string? undo, Func<List<Workspace>, List<Workspace>?> change);
    /// <summary>The windows capture may save, front first. Null when the platform needs a permission first.</summary>
    IReadOnlyList<CaptureCandidate>? CaptureCandidates();
    /// <summary>An app a person named: a program path, or the name of an open app. Null when there is none.</summary>
    WorkspaceAppInfo? ResolveApp(string text);
    /// <summary>'Update from open windows' for a copy of the workspace. Null when the platform needs a permission first.</summary>
    WorkspaceUpdateResult? UpdatedFromOpen(Workspace workspace);
    /// <summary>The run in progress, if any (started by anything).</summary>
    WorkspaceRunState? CurrentRun();
    /// <summary>Start a run through the app's own code, reporting through <paramref name="hooks"/>. Returns at once; a failure means it did not start.</summary>
    Failure? StartRun(Workspace workspace, WorkspaceRunHooks hooks);
    /// <summary>Ask the run in progress to stop before its next item. Returns whether there was one.</summary>
    bool CancelCurrentRun();
}
