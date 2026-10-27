using Perch.Pointer.Core.V2;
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
        var settings = new SettingsHostPart(engine);              // Phase 3  settings
        host.Add<ISettingsHost>(settings);
        SettingsModule.Ambient = settings;
        host.Add<IWorkspacesHost>(host.MakeWorkspacesHost(engine));                                       // Phase 4  workspaces
        host.Add<IMacrosHost>(new MacrosHostPart(engine));              // Phase 5, macros: Control/AutomationV2/HostBridge.Macros.cs
        var devices = new DevicesHostPart(engine);                        // Phase 6, devices: Control/AutomationV2/HostBridge.Devices.cs
        host.Add<IDevicesHost>(devices);
        DevicesModule.Ambient = devices;
        host.AttachWindowsArea();        // Phase 7  windows: displays, windows, window targeting (HostBridge.Windows.cs)
        var extras = host.MakeExtras(engine);                         // Phase 9  extras: Control/AutomationV2/HostBridge.Extras.cs (the module reads it from ExtrasModule.Default: the capability checks have no request)
        host.Add<IExtrasHost>(extras);
        ExtrasModule.Default = extras;
        host.Add<IStateExtension>(new StateExtras(engine));
    }
}
