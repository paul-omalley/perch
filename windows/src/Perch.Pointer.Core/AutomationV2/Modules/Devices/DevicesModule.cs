namespace Perch.Pointer.Core.V2;

/// <summary>Devices, profiles and bindings area (phase 6). A stub: phase 6 adds its routes and the <c>device.connected</c>/<c>device.disconnected</c> events here.</summary>
public sealed class DevicesModule : IAutomationModule
{
    public string Id => "devices";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(false, "The devices area is not built yet."));
        b.Feature("profileSwitching", () => new Capability(false, "Profiles are chosen by device and front app, automatically."));
        b.Feature("profileRemove", () => new Capability(false, "Perch for Windows cannot remove an app profile yet."));
        b.EventType("device.connected");
        b.EventType("device.disconnected");
    }
}
