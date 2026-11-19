import Foundation
import Testing
@testable import RemapperCore

/// A mouse registered by name before it was built in (`logi-mx-master-4`) is shadowed by the built-in kind, so its settings and
/// bindings would be orphaned. The migration moves them, reports everything it could not move, and can be undone exactly.
@Suite("Logitech kind migration (generic MX Master 4 record to the built-in kind)")
struct LogitechKindMigrationTests {
    let generic = DeviceKind("logi-mx-master-4")
    let logitechTraits = DeviceTraits(name: "MX Master 4", maker: "Logitech", vendorID: 0x046D, productID: 0xC548, family: .logitech,
                                      buttonCount: 6, source: "HID++")
    var registered: [DeviceKind: DeviceTraits] { [generic: logitechTraits] }

    private func shortcut(_ key: Int) -> ActionSpec { ActionSpec(.shortcut, keyCode: key, modifiers: ["command"]) }
    private func bind(_ kind: Trigger.Kind, _ value: Int, _ key: Int) -> ButtonBinding { ButtonBinding(Trigger(kind, value), shortcut(key)) }
    private func profile(_ device: DeviceKind, app: String? = nil, appName: String? = nil, _ bindings: [ButtonBinding]) -> BindingProfile {
        BindingProfile(device: device, app: app, appName: appName, bindings: bindings)
    }
    private func profile(in config: AppConfig, _ device: DeviceKind, app: String?) -> BindingProfile? {
        config.profiles.first { $0.device == device && $0.app == app }
    }

    @Test func emptyRecordJustForgets() throws {
        var config = AppConfig.default
        config.deviceSettings[generic.rawValue] = DeviceSettings(hapticLevel: 40, runOnMouse: false)
        let out = try #require(LogitechKindMigration.migrate(config, registered: registered))
        #expect(out.config.deviceSettings[DeviceKind.mxMaster4.rawValue] == DeviceSettings(hapticLevel: 40))
        #expect(out.config.deviceSettings[DeviceKind.mxMaster4.rawValue]?.runOnMouse == nil)
        #expect(out.config.deviceSettings[generic.rawValue] == nil)
        #expect(out.forget == [generic])
        #expect(out.dropped.isEmpty)
        #expect(out.unmapped.isEmpty)
        #expect(out.config.profiles == config.profiles)
    }

    @Test func populatedRecordMapsButtons() throws {
        var config = AppConfig.default
        let wheel = bind(.wheel, WheelDirection.tiltLeft.rawValue, 1)
        config.profiles = [
            profile(generic, [bind(.hidBit, 2, 10), bind(.hidBit, 3, 11), bind(.hidBit, 4, 12), bind(.hidBit, 5, 13), bind(.hidBit, 0, 14), wheel]),
            profile(generic, app: "com.apple.Safari", appName: "Safari", [bind(.hidBit, 3, 20), bind(.hidBit, 5, 21), bind(.hidBit, 1, 22)]),
        ]
        let out = try #require(LogitechKindMigration.migrate(config, registered: registered))
        let all = try #require(profile(in: out.config, .mxMaster4, app: nil))
        #expect(all.bindings == [bind(.control, 0x52, 10), bind(.control, 0x53, 11), bind(.control, 0x56, 12), wheel])
        let safari = try #require(profile(in: out.config, .mxMaster4, app: "com.apple.Safari"))
        #expect(safari.bindings == [bind(.control, 0x53, 20)])
        #expect(safari.appName == "Safari")
        #expect(!out.config.profiles.contains { $0.device == generic })
        #expect(out.unmapped.count == 2)
        #expect(out.unmapped.contains { $0.contains("hidBit-5") && $0.contains("all apps") })
        #expect(out.unmapped.contains { $0.contains("hidBit-5") && $0.contains("Safari") })
        #expect(out.dropped.count == 2)
        #expect(out.dropped.contains { $0.contains("hidBit-0") && $0.contains("all apps") })
        #expect(out.dropped.contains { $0.contains("hidBit-1") && $0.contains("Safari") })
        #expect(out.forget == [generic])
    }

    @Test func existingMX4ValuesWin() throws {
        var config = AppConfig.default
        config.deviceSettings[generic.rawValue] = DeviceSettings(dpi: 800, hapticLevel: 40, runOnMouse: true)
        config.deviceSettings[DeviceKind.mxMaster4.rawValue] = DeviceSettings(hapticLevel: 70)
        config.profiles = [
            profile(.mxMaster4, [bind(.control, 0x53, 99)]),
            profile(generic, [bind(.hidBit, 3, 11), bind(.hidBit, 2, 10)]),
        ]
        let out = try #require(LogitechKindMigration.migrate(config, registered: registered))
        #expect(out.config.deviceSettings[DeviceKind.mxMaster4.rawValue] == DeviceSettings(dpi: 800, hapticLevel: 70))
        let mx4 = try #require(profile(in: out.config, .mxMaster4, app: nil))
        #expect(mx4.bindings == [bind(.control, 0x53, 99), bind(.control, 0x52, 10)])
        #expect(out.config.profiles.filter { $0.device == .mxMaster4 }.count == 1)
        // The binding that lost to the MX Master 4's own is reported, never lost silently.
        #expect(out.dropped.count == 1)
        #expect(out.dropped.contains { $0.contains("hidBit-3") && $0.contains("all apps") })
    }

    @Test func overridesMove() throws {
        var config = AppConfig.default
        let pointer = PointerSpeedSettings(factor: 0.25)
        var gate = GateConfig(); gate.holdThreshold = 0.77
        var ownGate = GateConfig(); ownGate.holdThreshold = 0.12
        config.deviceOverrides[generic.rawValue] = DeviceOverrides(pointerSpeed: pointer, gate: gate)
        config.deviceOverrides[DeviceKind.mxMaster4.rawValue] = DeviceOverrides(gate: ownGate)
        let out = try #require(LogitechKindMigration.migrate(config, registered: registered))
        #expect(out.config.deviceOverrides[DeviceKind.mxMaster4.rawValue] == DeviceOverrides(pointerSpeed: pointer, gate: ownGate))
        #expect(out.config.deviceOverrides[generic.rawValue] == nil)
    }

    @Test func undoRestoresEverything() throws {
        var config = AppConfig.default
        config.deviceSettings[generic.rawValue] = DeviceSettings(dpi: 800, hapticLevel: 40, runOnMouse: false)
        config.deviceSettings[DeviceKind.mxMaster4.rawValue] = DeviceSettings(hapticLevel: 70)
        config.deviceOverrides[generic.rawValue] = DeviceOverrides(gate: GateConfig())
        config.profiles = [
            profile(.mxMaster4, [bind(.control, 0x53, 99)]),
            profile(generic, [bind(.hidBit, 3, 11), bind(.hidBit, 5, 13), bind(.hidBit, 0, 14)]),
            profile(generic, app: "com.apple.Safari", appName: "Safari", [bind(.hidBit, 2, 20)]),
        ]
        var out = try #require(LogitechKindMigration.migrate(config, registered: registered))
        #expect(out.config != config)
        out.undo.restore(into: &out.config)
        #expect(out.config == config)
    }

    @Test func secondRunDoesNothing() throws {
        var config = AppConfig.default
        config.deviceSettings[generic.rawValue] = DeviceSettings(hapticLevel: 40, runOnMouse: false)
        config.profiles = [profile(generic, [bind(.hidBit, 3, 11)])]
        let first = try #require(LogitechKindMigration.migrate(config, registered: registered))
        var after = registered
        for kind in first.forget { after[kind] = nil }
        #expect(LogitechKindMigration.migrate(first.config, registered: after) == nil)
        // Even if the record came back, the moved config is already in place: running again changes nothing.
        let again = try #require(LogitechKindMigration.migrate(first.config, registered: registered))
        #expect(again.config == first.config)
        #expect(again.dropped.isEmpty && again.unmapped.isEmpty)
    }

    @Test func notLogitechNoMigration() {
        var config = AppConfig.default
        config.deviceSettings[generic.rawValue] = DeviceSettings(hapticLevel: 40)
        var other = logitechTraits; other.family = .other
        #expect(LogitechKindMigration.migrate(config, registered: [generic: other]) == nil)
        #expect(LogitechKindMigration.migrate(config, registered: [:]) == nil)
    }

    @Test func declinedRuleDoesNothing() throws {
        var config = AppConfig.default
        config.deviceSettings[generic.rawValue] = DeviceSettings(hapticLevel: 40, runOnMouse: false)
        config.profiles = [profile(generic, [bind(.hidBit, 3, 11)])]
        #expect(LogitechKindMigration.migrate(config, registered: registered, declined: [generic]) == nil)
        #expect(LogitechKindMigration.migrate(config, registered: registered, declined: [DeviceKind("logi-something-else")]) != nil)
    }

    @Test func rulesTableIsTheMXMaster4() throws {
        let rule = try #require(LogitechKindMigration.rules.first)
        #expect(LogitechKindMigration.rules.count == 1)
        #expect(rule.from == DeviceKind("logi-mx-master-4"))
        #expect(rule.to == .mxMaster4)
        #expect(rule.hidBitToControl == [2: 0x52, 3: 0x53, 4: 0x56])
    }

    @Test func toastNamesTheUnmappedButtons() throws {
        var config = AppConfig.default
        config.profiles = [profile(generic, [bind(.hidBit, 5, 13)])]
        let out = try #require(LogitechKindMigration.migrate(config, registered: registered))
        let text = LogitechKindMigration.toastText(for: out)
        #expect(text.hasPrefix("MX Master 4 settings moved to the built-in model"))
        #expect(text.contains("Button 6"))
        var plain = AppConfig.default
        plain.deviceSettings[generic.rawValue] = DeviceSettings(hapticLevel: 40)
        let quiet = try #require(LogitechKindMigration.migrate(plain, registered: registered))
        #expect(LogitechKindMigration.toastText(for: quiet) == "MX Master 4 settings moved to the built-in model")
        #expect(!text.contains("\u{2014}"))
    }
}

/// The app wiring cannot be imported (the app is an executable), so its order is held to the source: the file is copied aside and a
/// pinned snapshot is taken before anything changes, the config is saved before the registry, the photo is never removed, and it
/// never runs on a config file that could not be read.
@Suite("Logitech kind migration wiring (AppDelegate source)")
struct LogitechKindMigrationWiringTests {
    private func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/\(name)"), encoding: .utf8)
    }

    private func body(of function: String, in text: String) throws -> Substring {
        let start = try #require(text.range(of: "private func \(function)("))
        let end = text.range(of: "\n    }\n", range: start.upperBound..<text.endIndex)?.upperBound ?? text.endIndex
        return text[start.lowerBound..<end]
    }

    private func offset(_ needle: String, in text: Substring) throws -> Int {
        let r = try #require(text.range(of: needle), "missing: \(needle)")
        return text.distance(from: text.startIndex, to: r.lowerBound)
    }

    @Test func backupAndSnapshotComeFirst() throws {
        let app = try source("AppDelegate.swift")
        #expect(app.contains("if loadConfig() { migrateLogitechKinds() }"))
        let fn = try body(of: "migrateLogitechKinds", in: app)
        let copy = try offset("copyItem(at: AppDelegate.configURL, to: backup)", in: fn)
        let snapshot = try offset("ConfigHistory.shared.record(snapshot, force: true)", in: fn)
        let apply = try offset("store.config = outcome.config", in: fn)
        let persist = try offset("persistNow()", in: fn)
        let forget = try offset("DeviceRegistryStore.forgetKeepingPhoto(kind)", in: fn)
        let toast = try offset("ToastCenter.shared.offerUndo(", in: fn)
        #expect(copy < snapshot && snapshot < apply && apply < persist && persist < forget && forget < toast)
        #expect(fn.contains("\"config.before-mx-master-4.json\""))
        #expect(fn.contains("reason: .manual") && fn.contains("note: \"Before Perch moved it to the built-in MX Master 4\""))
        #expect(fn.contains("symbol: \"arrow.uturn.backward\""))
        #expect(!fn.contains("removePhoto"))
        // The launch path says so in the menu bar too, naming the backup, since no window is usually open to show the toast.
        #expect(fn.contains("flash(\"Settings moved to the MX Master 4 model. Backup: \\(backup.lastPathComponent)"))
        #expect(fn.contains("pendingMigrationUndo = (config: store.config"))
    }

    /// An Undo is a decision: it is remembered outside the config (so Undo's own restore cannot wipe it), and the launch path skips a
    /// declined rule before the backup or a pinned snapshot is taken.
    @Test func undoIsRemembered() throws {
        let app = try source("AppDelegate.swift")
        let fn = try body(of: "migrateLogitechKinds", in: app)
        // The Undo is one closure (`undoMove`), offered by the launch toast and again when Settings first opens, so it is the same decision both ways.
        let undoStart = try offset("let undoMove", in: fn)
        let toastStart = try offset("ToastCenter.shared.offerUndo(", in: fn)
        let undoBody = fn[fn.index(fn.startIndex, offsetBy: undoStart)..<fn.index(fn.startIndex, offsetBy: toastStart)]
        #expect(undoBody.contains("LogitechMigrationDeclines.add("))
        #expect(fn[fn.index(fn.startIndex, offsetBy: toastStart)...].contains("undo: undoMove"))
        #expect(app.contains("ToastCenter.shared.offerUndo(pending.text, symbol: \"arrow.uturn.backward\", undo: pending.undo)"))
        let declined = try offset("declined: LogitechMigrationDeclines.kinds", in: fn)
        let copy = try offset("copyItem(at: AppDelegate.configURL, to: backup)", in: fn)
        let snapshot = try offset("ConfigHistory.shared.record(snapshot, force: true)", in: fn)
        #expect(declined < copy && declined < snapshot)
        let store = try source("DeviceRegistryStore.swift")
        #expect(store.contains("enum LogitechMigrationDeclines") && store.contains("UserDefaults.standard"))
    }

    @Test func forgettingKeepsThePhoto() throws {
        let store = try source("DeviceRegistryStore.swift")
        let start = try #require(store.range(of: "static func forgetKeepingPhoto("))
        let end = try #require(store.range(of: "\n    }\n", range: start.upperBound..<store.endIndex))
        let fn = store[start.lowerBound..<end.upperBound]
        #expect(fn.contains("DeviceCatalog.shared.forget(kind)") && fn.contains("save()"))
        #expect(!fn.contains("removePhoto") && !fn.contains("removeItem"))
    }
}
