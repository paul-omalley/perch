import Foundation

/// The `diagnostics` module: owns the server-side doctor checks. More checks are added to `checks` by the diagnostics phase.
public enum DiagnosticsModule {
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor(id: "diagnostics", doctorChecks: DiagnosticsChecks.all(), cliFragments: ["diagnostics.json"])
    }
}
