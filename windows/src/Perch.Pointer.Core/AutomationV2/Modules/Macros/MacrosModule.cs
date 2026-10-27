namespace Perch.Pointer.Core.V2;

/// <summary>Macros area (phase 5). A stub: phase 5 adds its routes, the <c>macro.run</c> job and <c>macro.changed</c> events here.</summary>
public sealed class MacrosModule : IAutomationModule
{
    public string Id => "macros";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(false, "The macros area is not built yet."));
        b.JobKind("macro.run");
        b.EventType("macro.changed");
    }
}
