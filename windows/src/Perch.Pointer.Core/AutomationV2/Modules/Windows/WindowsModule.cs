namespace Perch.Pointer.Core.V2;

/// <summary>Actions, displays and windows area (phase 7). A stub: phase 7 adds its routes and the <c>display.changed</c> event here.</summary>
public sealed class WindowsModule : IAutomationModule
{
    public string Id => "windows";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(false, "The actions, displays and windows area is not built yet."));
        b.Feature("alwaysOnTop", () => new Capability(true, null, "topmost"));
        b.Feature("windowTargeting", () => new Capability(false, "Window actions act on the front window only."));
        b.Feature("elevatedWindowMove", () => new Capability(false, "An elevated window cannot be moved unless Perch is elevated too."));
        b.EventType("display.changed");
    }
}
