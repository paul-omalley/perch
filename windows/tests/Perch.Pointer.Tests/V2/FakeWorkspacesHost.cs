using System.Text.Json;
using System.Text.Json.Nodes;
using Perch.Pointer.Core;
using Perch.Pointer.Core.V2;

namespace Perch.Pointer.Tests.V2;

/// <summary>
/// A fake <see cref="IWorkspacesHost"/> built from the "workspaces" section of a conformance host fixture (docs/conformance/hosts/workspaces.json): displays, apps, open windows and the
/// stored workspaces. A run derives each item's outcome from the plan and executes inline; with <c>run.holdAfter = N</c> it executes N items, then a background thread waits (at most
/// 5 seconds) until cancel is requested and ends the run. Used by the conformance cases and the unit tests.
/// </summary>
internal sealed class FakeWorkspacesHost : IWorkspacesHost
{
    private readonly object gate = new();
    public List<Workspace> List;
    public List<WorkspaceDisplay> DisplayList = new();
    public List<(string Name, string Bundle, string Exe, bool Running, bool Installed)> Apps = new();
    public List<(long Id, string App, string Title, RectD Frame)> Windows = new();
    public HashSet<string> FailApps = new(StringComparer.OrdinalIgnoreCase);
    public int? HoldAfter;
    public List<string> MissingPerms = new();
    public Action? Changed;
    public int EditCount;
    public string? LastUndo, LastSource;
    private volatile bool cancelFlag;
    private WorkspaceRunState? run;
    public Thread? Background;

    public FakeWorkspacesHost(JsonObject? section)
    {
        List = new List<Workspace>();
        if (section == null) return;
        foreach (var d in (section["displays"] as JsonArray) ?? new JsonArray())
        {
            var o = (JsonObject)d!;
            RectD R(JsonNode? n) => new(n!["x"]!.GetValue<double>(), n["y"]!.GetValue<double>(), n["w"]!.GetValue<double>(), n["h"]!.GetValue<double>());
            DisplayList.Add(new WorkspaceDisplay(o["id"]!.GetValue<string>(), new WorkDisplay(o["index"]!.GetValue<int>(), o["name"]!.GetValue<string>(), R(o["usable"]), R(o["frame"]), o["main"]?.GetValue<bool>() ?? false)));
        }
        foreach (var a in (section["apps"] as JsonArray) ?? new JsonArray())
        {
            var o = (JsonObject)a!;
            Apps.Add((o["name"]!.GetValue<string>(), o["bundleId"]?.GetValue<string>() ?? "", o["exe"]?.GetValue<string>() ?? "", o["running"]?.GetValue<bool>() ?? false, o["installed"]?.GetValue<bool>() ?? true));
        }
        foreach (var w in (section["windows"] as JsonArray) ?? new JsonArray())
        {
            var o = (JsonObject)w!; var f = o["frame"]!;
            Windows.Add((o["id"]!.GetValue<long>(), o["app"]!.GetValue<string>(), o["title"]!.GetValue<string>(), new RectD(f["x"]!.GetValue<double>(), f["y"]!.GetValue<double>(), f["w"]!.GetValue<double>(), f["h"]!.GetValue<double>())));
        }
        foreach (var w in (section["workspaces"] as JsonArray) ?? new JsonArray())
            List.Add(Workspace.FromJson(JsonSerializer.SerializeToElement(w), out _));
        List = WorkspaceApi.WithIds(List);
        if (section["run"] is JsonObject r)
        {
            HoldAfter = r["holdAfter"]?.GetValue<int>();
            foreach (var n in (r["failApps"] as JsonArray) ?? new JsonArray()) FailApps.Add(n!.GetValue<string>());
        }
    }

    public IReadOnlyList<Workspace> Workspaces() { lock (gate) return WorkspaceApi.WithIds(List); }
    public IReadOnlyList<WorkspaceDisplay> Displays() => DisplayList;

    public IReadOnlyList<WindowFacts> OpenWindows() =>
        Apps.Select((a, i) => (a, i)).Where(x => x.a.Running).Select(x => new WindowFacts(1000 + x.i, x.a.Name, "Window", x.a.Exe, 100 + x.i)).ToList();

    public bool? ProgramExists(string exe) => Apps.Where(a => string.Equals(a.Exe, exe, StringComparison.OrdinalIgnoreCase)).Select(a => (bool?)a.Installed).FirstOrDefault();
    public IReadOnlyList<string> MissingPermissions() => MissingPerms;

    public WorkspaceEditOutcome Edit(string source, string? undo, Func<List<Workspace>, List<Workspace>?> change)
    {
        lock (gate)
        {
            var next = change(WorkspaceApi.WithIds(List));
            if (next == null) return WorkspaceEditOutcome.Declined;
            List = WorkspaceApi.Copy(next);
            EditCount++; LastUndo = undo; LastSource = source;
        }
        Changed?.Invoke();
        return WorkspaceEditOutcome.Applied(Workspaces());
    }

    public IReadOnlyList<CaptureCandidate>? CaptureCandidates()
    {
        var infos = DisplayList.Select(d => d.Info).ToList();
        var list = new List<CaptureCandidate>();
        foreach (var (id, app, title, frame) in Windows)
        {
            var a = Apps.First(x => x.Name == app);
            var facts = new WindowFacts(id, title, "Window", a.Exe, 100);
            var display = WorkspaceLayout.DisplayFor(frame, infos)!;
            list.Add(new CaptureCandidate(new OpenWindow(facts, frame), a.Name, display, WorkspaceLayout.FractionOf(frame, display), true));
        }
        return list;
    }

    public WorkspaceAppInfo? ResolveApp(string text)
    {
        var t = text.Trim();
        foreach (var a in Apps.Where(x => x.Installed))
            if (string.Equals(a.Exe, t, StringComparison.OrdinalIgnoreCase) || string.Equals(a.Name, t, StringComparison.OrdinalIgnoreCase)
                || string.Equals(Path.GetFileNameWithoutExtension(a.Exe.Replace('\\', '/')), Path.GetFileNameWithoutExtension(t), StringComparison.OrdinalIgnoreCase)) return new WorkspaceAppInfo(a.Name, a.Exe);
        return null;
    }

    public WorkspaceUpdateResult? UpdatedFromOpen(Workspace workspace)
    {
        var copy = workspace.Clone();
        var outcome = WorkspaceCapture.Update(copy, CaptureCandidates()!.ToList());
        return new WorkspaceUpdateResult(copy, outcome.Updated, outcome.NotOpen);
    }

    public WorkspaceRunState? CurrentRun() { lock (gate) return run; }

    public Failure? StartRun(Workspace workspace, WorkspaceRunHooks hooks)
    {
        var plan = WorkspacePlanApi.Make(workspace, Displays(), OpenWindows(), ProgramExists, MissingPermissions());
        cancelFlag = false;
        var n = plan.Entries.Count;
        lock (gate) run = new WorkspaceRunState(workspace.Id, workspace.Name, 0, n);
        hooks.Begin(n);
        var upTo = HoldAfter is { } h ? Math.Min(h, n) : n;
        for (var i = 0; i < upTo; i++)
        {
            if (hooks.ShouldCancel() || cancelFlag) break;
            Execute(plan.Entries[i], i, hooks);
        }
        if (HoldAfter == null) { lock (gate) run = null; hooks.End(); return null; }
        Background = new Thread(() =>
        {
            var until = DateTime.UtcNow.AddSeconds(5);
            while (DateTime.UtcNow < until && !hooks.ShouldCancel() && !cancelFlag) Thread.Sleep(10);
            lock (gate) run = null;
            hooks.End();
        }) { IsBackground = true };
        Background.Start();
        return null;
    }

    private void Execute(WorkspacePlanEntry e, int i, WorkspaceRunHooks hooks)
    {
        lock (gate) run = run == null ? null : run with { Step = i + 1, Label = e.Name };
        hooks.Step(i, e.Name);
        WorkspaceRunItemResult r;
        if (FailApps.Contains(e.Name) && e.Action is "launch" or "move") r = new WorkspaceRunItemResult("failed", $"{e.Name} could not be placed", e.Action == "launch" ? WorkspaceReason.LaunchFailed : null, "internal");
        else r = e.Action switch
        {
            "launch" => new WorkspaceRunItemResult("launched", null, null, null, null, e.Display?.Id, e.Rect),
            "move" => new WorkspaceRunItemResult("moved", null, null, null, null, e.Display?.Id, e.Rect),
            "unchanged" => new WorkspaceRunItemResult("unchanged", e.Note, e.Reason),
            _ => new WorkspaceRunItemResult("skipped", e.Note, e.Reason),
        };
        hooks.Item(i, r);
    }

    public bool CancelCurrentRun()
    {
        lock (gate) { if (run == null) return false; }
        cancelFlag = true;
        return true;
    }
}

/// <summary>The conformance harness's hook for the workspaces area: a fixture with a "workspaces" section gets the module enabled and a <see cref="FakeWorkspacesHost"/> as its host service.</summary>
internal static class WorkspacesConformance
{
    public static FakeWorkspacesHost? Attach(JsonObject? fixture, IEnumerable<IAutomationModule> modules, AutomationV2ConformanceTests.ConformanceHost host)
    {
        if (fixture?["workspaces"] is not JsonObject section) return null;
        var fake = new FakeWorkspacesHost(section);
        host.Services[typeof(IWorkspacesHost)] = fake;
        foreach (var m in modules.OfType<WorkspacesModule>()) m.Enabled = true;
        return fake;
    }

    public static void Bind(this FakeWorkspacesHost fake, V2Runtime runtime) => fake.Changed = () => runtime.Revision.Bump();
}
