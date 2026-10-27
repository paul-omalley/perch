import Foundation

/// The `macros` module (docs/cli-api-v2.md section 15). Registered already, so the phase that builds this area adds files here and in its host module
/// and edits nothing shared. Until then it only reports `available: false` in /v2/capabilities.
public enum MacrosModule {
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor.stub("macros", reason: "The macros area is not built yet.", features: features)
    }
    static let features: [String: ModuleFeature] = [
        "vialMacroWrite": ModuleFeature(available: false, reason: "Keyboard macro writes are read-only in API 2.0."),
    ]
}
