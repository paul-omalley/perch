using Perch.Pointer.Core.V2;
using Perch.Pointer.WindowTools;
using Perch.Windows.Engine;

namespace Perch.Windows.Control.AutomationV2;

/// <summary>
/// The workspaces area's part of the host (contract section 15): the service the module asks for through <c>Service&lt;IWorkspacesHost&gt;()</c>. The work is in
/// <see cref="WorkspacesHostPart"/> (Perch.Pointer), next to <c>WorkspaceService</c> and the window code it uses; this only gives it the event bus and the config revision, which the
/// runtime owns and which exist once the runtime has been made.
/// </summary>
internal sealed partial class HostBridge
{
    /// <summary>Set by <see cref="AutomationService"/> once the runtime exists.</summary>
    internal V2Runtime? Runtime { get; set; }

    internal IWorkspacesHost MakeWorkspacesHost(PerchEngine engine) =>
        new WorkspacesHostPart(engine, (type, data) => Runtime?.Events.Publish(type, data), () => Runtime?.Revision.Current ?? "");
}
