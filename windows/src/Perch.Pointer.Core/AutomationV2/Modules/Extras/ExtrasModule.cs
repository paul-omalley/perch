namespace Perch.Pointer.Core.V2;

/// <summary>Extras area (phase 9): keep-awake schedules, backup, sync, history, Home, Mirror, read-only keyboards. A stub for now.</summary>
public sealed class ExtrasModule : IAutomationModule
{
    public string Id => "extras";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(false, "The extras area is not built yet."));
        b.Feature("vialMacroWrite", () => new Capability(false, "The Windows Vial byte writer is not verified."));
    }
}
