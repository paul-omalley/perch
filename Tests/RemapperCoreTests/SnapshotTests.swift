import Foundation
import Testing
@testable import RemapperCore

@Suite("Configuration history")
struct SnapshotTests {
    private func keyboard(codes: [UInt16] = [0x04, 0x05, 0x06, 0x07, 0x08, 0x09], macros: [[MacroAction]] = [[], []],
                          menu: [String: Int] = ["id_brightness": 100], encoders: [UInt16]? = nil, keychron: KeychronSnapshot? = nil) -> KeyboardState {
        KeyboardState(vendorID: 0x3434, productID: 0x08D0, protocolVersion: 12, layers: 2, rows: 1, cols: 3, codes: codes,
                      macroCount: macros.count, macros: Data(VIAMacros.buffer(for: macros, bufferSize: 64)!), encoders: encoders, menuValues: menu, keychron: keychron)
    }

    private func snapshot(_ k: KeyboardState? = nil, mouse: MouseState? = nil, reason: DeviceSnapshot.Reason = .connected, date: Date = Date()) -> DeviceSnapshot {
        DeviceSnapshot(deviceID: "kbd-3434-08d0", deviceName: "Test", date: date, reason: reason, keyboard: k, mouse: mouse)
    }

    private func temp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("perch-history-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func contentIsComparedWithoutTheLabelOrTime() {
        let a = snapshot(keyboard(), reason: .connected, date: Date(timeIntervalSince1970: 0))
        let b = snapshot(keyboard(), reason: .manual, date: Date(timeIntervalSince1970: 999))
        #expect(a.sameContent(as: b))
        #expect(!a.sameContent(as: snapshot(keyboard(codes: [0x04, 0x05, 0x06, 0x07, 0x08, 0x0A]))))
    }

    @Test func theStoreKeepsSnapshotsNewestFirstAndSkipsRepeats() throws {
        let store = SnapshotStore(directory: temp())
        let t = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(try store.record(snapshot(keyboard(), date: t)) != nil)
        #expect(try store.record(snapshot(keyboard(), date: t + 60)) == nil)               // nothing changed
        #expect(try store.record(snapshot(keyboard(menu: ["id_brightness": 90]), reason: .afterChange, date: t + 120)) != nil)
        let list = store.list(deviceID: "kbd-3434-08d0")
        #expect(list.count == 2 && list[0].reason == .afterChange && list[1].reason == .connected)
        #expect(list[0].keyboard?.menuValues["id_brightness"] == 90)
        store.delete(deviceID: "kbd-3434-08d0", id: list[0].id)
        #expect(store.list(deviceID: "kbd-3434-08d0").count == 1)
        #expect(store.devices() == ["kbd-3434-08d0"])
    }

    @Test func aManualSnapshotIsKeptEvenWhenNothingChanged() throws {
        let store = SnapshotStore(directory: temp())
        try store.record(snapshot(keyboard()))
        #expect(try store.record(snapshot(keyboard(), reason: .manual), skipIfUnchanged: false) != nil)
        #expect(store.list(deviceID: "kbd-3434-08d0").count == 2)
    }

    @Test func retentionThinsOldSnapshotsButNeverTheOnesYouSaved() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ days: Double, _ reason: DeviceSnapshot.Reason, _ id: String) -> DeviceSnapshot {
            var s = snapshot(keyboard(), reason: reason, date: now - days * 86_400); s.id = id; return s
        }
        let all = [at(0.1, .afterChange, "new"), at(1, .afterChange, "recent"), at(10.1, .afterChange, "dayA"), at(10.2, .beforeChange, "dayB"),
                   at(10.3, .afterChange, "dayC"), at(30, .manual, "mine"), at(30.5, .afterChange, "old"), at(200, .afterChange, "ancient"),
                   at(500, .afterChange, "dropped"), at(40, .beforeRestore, "undo")]
        let keep = SnapshotRetention.ids(toKeepFrom: all, now: now)
        #expect(keep.contains("new") && keep.contains("recent"))
        #expect(keep.contains("mine") && keep.contains("undo"))
        #expect(keep.contains("ancient"))                             // one for its week
        #expect(!keep.contains("dropped"))                            // over a year old
        #expect([keep.contains("dayA"), keep.contains("dayB"), keep.contains("dayC")].filter { $0 }.count == 1)   // one a day
    }

    @Test func aKeyChangeIsDescribedInWords() {
        let old = snapshot(keyboard()), new = snapshot(keyboard(codes: [0x04, 0x05, 0x39, 0x07, 0x08, 0x09]))
        let changes = SnapshotDiff.between(old, new)
        #expect(changes.count == 1)
        #expect(changes[0].area == "Keys" && changes[0].text == "Layer 0, row 0, column 2: C → Caps")
    }

    @Test func aMacrosTextIsNeverShown() {
        let secret = "hunter2-correct-horse"
        let old = snapshot(keyboard(macros: [[], [.text("short")]])), new = snapshot(keyboard(macros: [[], [.text(secret)]]))
        let changes = SnapshotDiff.between(old, new)
        #expect(changes.contains { $0.area == "Macros" && $0.text.hasPrefix("Macro 1 changed") })
        #expect(!changes.contains { $0.text.contains(secret) || $0.text.contains("short") })
    }

    @Test func settingsKnobsAndKeychronChangesAreReported() {
        let old = snapshot(keyboard(menu: ["id_qmk_rgb_matrix_brightness": 100], encoders: [0xA9, 0xAA, 0, 0],
                                    keychron: KeychronSnapshot(debounceType: 4, debounceMilliseconds: 20, backlightSeconds: 600, sleepSeconds: 7200)))
        let new = snapshot(keyboard(menu: ["id_qmk_rgb_matrix_brightness": 140], encoders: [0xA9, 0xA8, 0, 0],
                                    keychron: KeychronSnapshot(debounceType: 4, debounceMilliseconds: 12, backlightSeconds: 600, sleepSeconds: 7200)))
        let text = SnapshotDiff.between(old, new, naming: .init(menuTitles: ["id_qmk_rgb_matrix_brightness": "Brightness"])).map(\.text)
        #expect(text.contains("Brightness: 100 → 140"))
        #expect(text.contains { $0.contains("knob 1 turn right") && $0.contains("Vol −") && $0.contains("Mute") })
        #expect(text.contains { $0.hasPrefix("Debounce:") && $0.contains("20 ms") && $0.contains("12 ms") })
    }

    @Test func aMouseSnapshotRoundTripsThroughTheConfig() {
        var config = AppConfig(bindings: [])
        let kind = DeviceKind.istPro
        config.deviceSettings[kind.rawValue] = DeviceSettings(dpi: 800)
        config.profiles = [BindingProfile(device: kind, app: nil, bindings: [ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.none))]),
                           BindingProfile(device: .huge, app: nil, bindings: [ButtonBinding(Trigger(.hidBit, 1), ActionSpec(.none))])]
        let saved = MouseState(config: config, device: kind)
        #expect(saved.settings?.dpi == 800 && saved.profiles.count == 1)
        config.deviceSettings[kind.rawValue] = DeviceSettings(dpi: 1600)
        config.profiles.removeAll { $0.device == kind }
        saved.apply(to: &config, device: kind)
        #expect(config.deviceSettings[kind.rawValue]?.dpi == 800)
        #expect(config.profiles.filter { $0.device == kind }.count == 1)
        #expect(config.profiles.filter { $0.device == .huge }.count == 1)          // another mouse is untouched
    }

    @Test func aMouseChangeIsDescribedAndTypedTextIsNotRepeated() {
        let a = MouseState(settings: DeviceSettings(dpi: 800), profiles: [BindingProfile(device: .istPro, app: "com.apple.Safari", appName: "Safari",
                                                                                          bindings: [ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.none))])])
        let b = MouseState(settings: DeviceSettings(dpi: 1600, smartShift: true),
                           profiles: [BindingProfile(device: .istPro, app: "com.apple.Safari", appName: "Safari",
                                                     bindings: [ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.typeText, target: "my-password-123"))])])
        let changes = SnapshotDiff.between(snapshot(mouse: a), snapshot(mouse: b))
        let text = changes.map(\.text)
        #expect(text.contains("Resolution (DPI): 800 → 1600"))
        #expect(text.contains("SmartShift: not set → on"))
        #expect(text.contains { $0.hasPrefix("Safari · Button 5:") && $0.contains("nothing") && $0.contains("type text") })
        #expect(!text.contains { $0.contains("my-password-123") })
    }

    @Test func snapshotDescribesARing() {
        #expect(SnapshotDiff.describe(ActionSpec(.ring, ring: ActionsRingSpec.optionsPlusDefaults)) == "Actions Ring, 8 actions")
        #expect(SnapshotDiff.describe(ActionSpec(.ring, ring: ActionsRingSpec(slots: [ActionSpec(.none), ActionSpec(.shortcut, keyCode: 8)]))) == "Actions Ring, 1 action")
        #expect(SnapshotDiff.describe(ActionSpec(.ring)) == "Actions Ring, 8 actions")      // no member: the defaults
        // A change is worded with it, and what is typed into a slot is not repeated.
        let secret = ActionSpec(.ring, ring: ActionsRingSpec(slots: [ActionSpec(.typeText, target: "my-password-123")]))
        let a = MouseState(profiles: [BindingProfile(device: .istPro, app: nil, appName: nil, bindings: [ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.none))])])
        let b = MouseState(profiles: [BindingProfile(device: .istPro, app: nil, appName: nil, bindings: [ButtonBinding(Trigger(.hidBit, 4), secret)])])
        let text = SnapshotDiff.between(snapshot(mouse: a), snapshot(mouse: b)).map(\.text)
        #expect(text.contains { $0.contains("nothing") && $0.contains("Actions Ring, 1 action") })
        #expect(!text.contains { $0.contains("my-password-123") })
    }
}
