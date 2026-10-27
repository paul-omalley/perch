import Foundation
import RemapperCore

/// THE REGISTRY: one line per feature area (docs/cli-api-v2.md section 15). Every area is listed already, as a stub that only reports
/// `available: false`. A phase that builds an area replaces its line with the real module and edits nothing else shared:
///
///     SettingsModule.descriptor()                      // phase 1: a pure stub
///     SettingsHostModule.make(bridge)                  // phase 3: the pure module bound to the app's services (Modules/SettingsHostModule.swift)
///
/// A module's own files: pure logic in RemapperCore/AutomationV2/Modules/<Area>/, the binding to services in Automation/V2/Modules/<Area>HostModule.swift
/// and its host methods in HostBridge+<Area>.swift. Its CLI commands go in docs/schemas/cli/<area>.json (then run tools/gen_automation_tables.py).
enum AutomationModules {
    @MainActor
    static func all(_ bridge: HostBridge) -> [ModuleDescriptor] {
        let list: [ModuleDescriptor] = [
            CoreModule.descriptor(),
            SettingsHostModule.make(bridge),
            WorkspacesHostModule.make(bridge),
            MacrosHostModule.make(bridge),
            DevicesHostModule.make(bridge),
            WindowsModule.descriptor(host: bridge.makeWindowsHost()),
            DiagnosticsModule.descriptor(),
            ExtrasHostModule.make(bridge),
        ]
        let missing = Set(AutomationAreas.all).subtracting(list.map(\.id))
        if !missing.isEmpty { Log.info("automation: modules not registered: \(missing.sorted())") }
        return list
    }
}
