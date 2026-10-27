import Foundation

/// The `devices` module (docs/cli-api-v2.md section 15). Registered already, so the phase that builds this area adds files here and in its host module
/// and edits nothing shared. Until then it only reports `available: false` in /v2/capabilities.
public enum DevicesModule {
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor.stub("devices", reason: "The devices area is not built yet.", features: features)
    }
    static let features: [String: ModuleFeature] = [
        "profileSwitching": ModuleFeature(available: false, reason: "Profiles are chosen by device and front app, automatically."),
    ]
}
