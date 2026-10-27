namespace Perch.Pointer.Core.V2;

/// <summary>Workspaces area (phase 4). A stub: phase 4 adds its routes, the <c>workspace.run</c> job and <c>workspace.changed</c> events here.</summary>
public sealed class WorkspacesModule : IAutomationModule
{
    public string Id => "workspaces";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(false, "The workspaces area is not built yet."));
        b.Feature("workspaceCancel", () => new Capability(false, "A workspace run cannot be cancelled yet."));
        b.JobKind("workspace.run");
        b.EventType("workspace.changed");
    }
}
