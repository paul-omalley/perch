import RemapperCore

/// The settings area bound to the Mac app (docs/cli-api-v2.md section 15): the pure module from RemapperCore with the app's services behind it.
/// The host methods are in `HostBridge+Settings.swift`.
enum SettingsHostModule {
    static func make(_ bridge: HostBridge) -> ModuleDescriptor {
        SettingsModule.descriptor(host: AppSettingsHost(bridge: bridge))
    }
}
