namespace Perch.Pointer.Core.V2;

/// <summary>
/// Settings area (phase 3). A stub for now: it only says in <c>capabilities</c> that it is not built. Phase 3 fills this folder
/// (descriptor registry, list/describe/get/set/validate/apply/diff/export/import) and flips the features below; nothing else needs to change.
/// </summary>
public sealed class SettingsModule : IAutomationModule
{
    public string Id => "settings";

    public void Register(ModuleBuilder b)
    {
        b.Area(() => new Capability(false, "The settings area is not built yet."));
        b.Feature("wholeConfigReset", () => new Capability(false, "Reset of the whole config is not built on Windows yet."));
        b.DoctorChecks(_ => Task.FromResult<IEnumerable<DoctorCheck>>(new[] { DoctorCheck.Skip("settings.registry", "Settings registry", "The settings registry is not built yet.") }));
        b.EventType("setting.changed");
    }
}
