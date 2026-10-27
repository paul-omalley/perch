namespace Perch.Pointer.Core.V2;

/// <summary>
/// THE registry (contract section 15.2): one line per module. Phase 1 lists every area already, with a stub for each, so a later phase fills its own
/// folder under <c>Modules/&lt;Area&gt;/</c> and never edits this file or the core. The Windows host attaches the services the modules ask for in
/// <c>Perch.Windows/Control/AutomationV2/AutomationModules.cs</c>.
/// </summary>
public static class AutomationModules
{
    public static IReadOnlyList<IAutomationModule> All() => new IAutomationModule[]
    {
        new CoreModule(),
        new SettingsModule(),
        new WorkspacesModule(),
        new MacrosModule(),
        new DevicesModule(),
        new WindowsModule(),
        new DiagnosticsModule(),
        new ExtrasModule(),
    };
}
