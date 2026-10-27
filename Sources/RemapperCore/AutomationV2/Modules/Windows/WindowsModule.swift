import Foundation

/// The `windows` module (docs/cli-api-v2.md section 15). Registered already, so the phase that builds this area adds files here and in its host module
/// and edits nothing shared. Until then it only reports `available: false` in /v2/capabilities.
public enum WindowsModule {
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor.stub("windows", reason: "The windows area is not built yet.", features: features)
    }
    static let features: [String: ModuleFeature] = [
        "windowTargeting": ModuleFeature(available: false, reason: "Acting on a chosen window arrives with the windows area."),
    ]
}
