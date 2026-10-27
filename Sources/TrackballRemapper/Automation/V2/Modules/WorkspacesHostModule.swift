import Foundation
import RemapperCore

/// Registers the workspaces area with the Mac app's services (docs/cli-api-v2.md section 15). The registry (`AutomationModules.swift`) calls `make`.
enum WorkspacesHostModule {
    @MainActor
    static func make(_ bridge: HostBridge) -> ModuleDescriptor {
        let host = MacWorkspacesHost(bridge: bridge)
        host.start()
        return WorkspacesModule.descriptor(host: host)
    }
}
