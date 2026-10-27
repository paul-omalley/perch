import Foundation

/// The `settings` module (docs/cli-api-v2.md section 15). Registered already, so the phase that builds this area adds files here and in its host module
/// and edits nothing shared. Until then it only reports `available: false` in /v2/capabilities.
public enum SettingsModule {
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor.stub("settings", reason: "The settings area is not built yet.", features: features)
    }
    static let features: [String: ModuleFeature] = [
        "wholeConfigReset": ModuleFeature(available: false, reason: "The settings area is not built yet."),
    ]
}
