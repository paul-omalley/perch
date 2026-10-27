using Perch.Windows.Engine;

namespace Perch.Windows.Control.AutomationV2;

/// <summary>
/// The Windows half of the module registry (contract section 15.2). The list of modules itself is <c>Perch.Pointer.Core/AutomationV2/AutomationModules.cs</c> (it has to be
/// there so the unit tests build the same router as the app). The modules reach the app only through narrow host interfaces defined next to them in the core; each area adds one
/// line here that gives the host its implementation, from its own <c>HostBridge.&lt;Area&gt;.cs</c>.
/// </summary>
internal static class AutomationHostParts
{
    public static void Attach(HostBridge host, PerchEngine engine)
    {
        // Phase 3  settings:    host.Add<ISettingsHost>(new SettingsHostPart(engine));
        // Phase 4  workspaces:  host.Add<IWorkspacesHost>(new WorkspacesHostPart(engine));
        // Phase 5  macros:      host.Add<IMacrosHost>(new MacrosHostPart(engine));
        // Phase 6  devices:     host.Add<IDevicesHost>(new DevicesHostPart(engine));
        // Phase 7  windows:     host.Add<IWindowsHost>(new WindowsHostPart(engine));
        // Phase 9  extras:      host.Add<IExtrasHost>(new ExtrasHostPart(engine));
    }
}
