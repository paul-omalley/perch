import Foundation
@testable import RemapperCore

/// The fake settings host the conformance cases run against (docs/conformance/README.md, host fixture `settings`). It keeps values by key (and `key@device`),
/// so the cases test the module's own rules; the real model plumbing is tested separately (SettingsConfigTests). The Windows tests build the same fake.
final class FakeSettingsHost: SettingsHost {
    let registry: SettingsRegistry
    var values: [String: JSONValue] = [:]
    var secrets: Set<String> = []
    var devices: [String] = ["istPro", "trackpad"]
    var resetAllSupported = true
    var applied: [[SettingChange]] = []
    var busy = false

    init(fixture: JSONValue?, registry: SettingsRegistry = .standard) {
        self.registry = registry
        for (k, v) in fixture?["values"]?.asObject ?? [:] { values[k] = v }
        secrets = Set((fixture?["secrets"]?.asArray ?? []).compactMap(\.asString))
        if let d = fixture?["devices"]?.asArray { devices = d.compactMap(\.asString) }
        if let r = fixture?["resetAll"]?.asBool { resetAllSupported = r }
    }

    var supportsResetAll: Bool { resetAllSupported }
    func deviceIds() -> [String]? { devices }
    func isSet(_ key: String) -> Bool? { secrets.contains(key) }
    func saveSafetyCopy(label: String) -> String? { "/test/safety/config-before-\(label).json" }

    private func storeKey(_ ref: SettingRef) -> String { ref.device.map { "\(ref.key)@\($0)" } ?? ref.key }

    private func current(_ ref: SettingRef) -> SettingReading {
        guard let d = registry.find(ref.key) else { return SettingReading(value: .null) }
        if let v = values[storeKey(ref)] { return SettingReading(value: v) }
        if ref.device != nil, d.inheritsGlobal {
            return SettingReading(value: values[ref.key] ?? d.defaultValue, isOwn: false)
        }
        return SettingReading(value: d.defaultValue, isOwn: ref.device == nil)
    }

    func read(_ refs: [SettingRef]) -> [SettingReading]? { busy ? nil : refs.map(current) }

    func apply(_ changes: [SettingChange], source: String) -> Result<[SettingApplied], Failure> {
        applied.append(changes)
        var out: [SettingApplied] = []
        for c in changes {
            let before = current(c.ref)
            if c.value.isNull { values[storeKey(c.ref)] = nil } else { values[storeKey(c.ref)] = c.value }
            let after = current(c.ref)
            out.append(SettingApplied(ref: c.ref, previous: before.value, value: after.value, changed: !ConfigSettings.same(before.value, after.value)))
        }
        return .success(out)
    }

    func resetAll(source: String) -> Result<JSONValue, Failure> {
        values = [:]
        return .success(["undo": "/test/safety/config-before-reset.json"])
    }
}
