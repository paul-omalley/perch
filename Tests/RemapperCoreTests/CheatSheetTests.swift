import Foundation
import Testing
@testable import RemapperCore

@Suite struct CheatSheetTests {
    private let back = Trigger(.hidBit, 3), forward = Trigger(.hidBit, 4), middle = Trigger(.hidBit, 2)

    private var devices: [CheatSheetDevice] {
        [CheatSheetDevice(kind: .huge, title: "HUGE", controls: [.init(back, "Back"), .init(forward, "Forward"), .init(middle, "Middle")])]
    }

    private var config: AppConfig {
        AppConfig(bindings: [], profiles: [
            BindingProfile(device: .huge, bindings: [ButtonBinding(back, ActionSpec(.typeText, target: "hunter2")),
                                                     ButtonBinding(forward, ActionSpec(.shell, target: "secret-command"))]),
            BindingProfile(device: .huge, app: "com.example.editor", bindings: [ButtonBinding(back, ActionSpec(.ring, ring: ActionsRingSpec(slots: [ActionSpec(.none), ActionSpec(.typeText, target: "hunter2")]))),
                                                                              ButtonBinding(forward, ActionSpec(.passthrough))]),
        ])
    }

    @Test func showsOnlyWhatIsBoundAndNeverTypedTextOrCommands() {
        let s = CheatSheet.sections(config: config, app: nil, devices: devices)
        #expect(s.count == 1)
        #expect(s[0].rows == [CheatSheetRow(control: "Back", action: "Type text", fromApp: false),
                              CheatSheetRow(control: "Forward", action: "Run a command", fromApp: false)])
        #expect(s[0].rings.isEmpty)
    }

    @Test func anAppOverrideIsMarkedIncludingOneThatTurnsAControlOff() {
        let s = CheatSheet.sections(config: config, app: "com.example.editor", devices: devices)
        #expect(s[0].rows == [CheatSheetRow(control: "Forward", action: "Normal action", fromApp: true)])
        #expect(s[0].rings == [CheatSheetRing(control: "Back", slots: ["", "Type text"], fromApp: true)])
    }

    @Test func aDeviceWithNothingBoundIsLeftOut() {
        #expect(CheatSheet.sections(config: AppConfig(bindings: []), app: nil, devices: devices).isEmpty)
    }

    @Test func layersThatChangeNothingAreLeftOut() {
        let keys = [(x: 0.0, y: 0.0, w: 1.0, h: 1.0, row: 0, col: 0)]
        let codes: [UInt16] = [4, 1, 5, 6, 7, 8]
        let layers = CheatSheet.layers(count: codes.count, keys: keys, code: { l, _, _ in codes[l] }, label: { _, c in "k\(c)" })
        #expect(layers.map(\.index) == [0, 2, 3, 4])      // layer 1 is all see-through, and no more than four are shown
        #expect(layers[1].keys[0].label == "k5")
    }

    @Test func theShortcutSurvivesASyncRoundTrip() {
        var config = AppConfig(bindings: [])
        config.cheatSheet = CheatSheetSettings(keyCode: 44, modifiers: ["command"])
        var other = AppConfig(bindings: [])
        SyncItems.apply(SyncItems.items(config: config, registry: [:], keyboards: [:]), to: &other)
        #expect(other.cheatSheet == config.cheatSheet)
    }
}
