import Foundation
import RemapperCore

/// Registers the extras area with the Mac app's services (docs/cli-api-v2.md section 9.1). The registry (`AutomationModules.swift`) calls `make`.
enum ExtrasHostModule {
    @MainActor
    static func make(_ bridge: HostBridge) -> ModuleDescriptor {
        let host = MacExtrasHost(bridge: bridge)
        host.start()
        return ExtrasModule.descriptor(host: host)
    }
}
