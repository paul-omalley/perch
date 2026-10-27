import Foundation

/// The `workspaces` module (docs/cli-api-v2.md section 15). Registered already, so the phase that builds this area adds files here and in its host module
/// and edits nothing shared. Until then it only reports `available: false` in /v2/capabilities.
public enum WorkspacesModule {
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor.stub("workspaces", reason: "The workspaces area is not built yet.", features: features)
    }
    static let features: [String: ModuleFeature] = [
        "workspaceCancel": ModuleFeature(available: false, reason: "Cancelling a workspace run arrives with the workspaces area."),
    ]
}
