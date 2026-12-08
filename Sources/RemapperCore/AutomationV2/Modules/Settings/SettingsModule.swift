import Foundation

/// The `settings` module (docs/cli-api-v2.md sections 8 and 15): the descriptor registry and its routes. Pure: it reaches the app only through
/// `SettingsHost`, so the same code and the same conformance cases run against a fake host.
public enum SettingsModule {
    /// The module bound to a host. Without one it only reports `available: false` in /v2/capabilities, as the stub did.
    public static func descriptor(host: SettingsHost? = nil, registry: SettingsRegistry = .standard) -> ModuleDescriptor {
        guard let host else { return ModuleDescriptor.stub("settings", reason: "The settings area is not built yet.", features: [:]) }
        let r = SettingsRoutes(host: host, registry: registry)
        return ModuleDescriptor(
            id: "settings",
            routes: r.routes(),
            jobKinds: ["setting.set"],
            events: ["setting.changed"],
            schemas: [],
            capabilities: { _ in
                ModuleCapabilities(area: ModuleFeature(available: true), features: [
                    "wholeConfigReset": host.supportsResetAll ? ModuleFeature(available: true) : ModuleFeature(available: false, reason: "Resetting the whole config is not built on Windows yet."),
                    "settingsRegistry": ModuleFeature(available: true, mode: "\(registry.descriptors.count) settings"),
                ])
            },
            cliFragments: ["settings.json"],
            settingsFragments: SettingsModule.fragments)
    }

    /// The fragment files under docs/schemas/settings (the generated table is their merge).
    public static let fragments = ["gate.json", "pointerSpeed.json", "scroll.json", "effects.json", "ring.json", "sharedWheel.json", "keystrokes.json", "keepAwake.json", "desktop.json",
                                   "mirror.json", "audio.json", "hyperKey.json", "pointerTools.json", "windowTools.json", "zoomTools.json", "teleprompter.json", "device.json", "computer.json"]

    /// The doctor check `settings.registry`: every default in the table passes its own rules, and every name is unique.
    public static func registryCheck(_ registry: SettingsRegistry = .standard) -> DoctorResult {
        var problems: [String] = []
        var seen = Set<String>()
        for d in registry.descriptors {
            if !seen.insert(d.key.lowercased()).inserted { problems.append("\(d.key) is listed twice.") }
            if d.secret || d.isNullable { continue }
            if case .failure(let p) = SettingValidation.check(d, d.defaultValue) { problems.append("The default of \(d.key) is not allowed: \(p.first?["message"]?.asString ?? "")") }
        }
        if registry.descriptors.isEmpty { problems.append("The settings table is empty.") }
        if problems.isEmpty { return DoctorResult("settings.registry", .pass, "Settings registry", message: "\(registry.descriptors.count) settings described.") }
        return DoctorResult("settings.registry", .fail, "Settings registry", message: problems[0], details: ["problems": .array(problems.map { .string($0) })], hint: "This is a bug in this build of Perch.")
    }
}
