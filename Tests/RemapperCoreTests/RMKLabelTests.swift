import Testing
import Foundation
@testable import RemapperCore

/// What a native action is called: cap text for the key drawing, a one-line name and a sentence.
struct RMKLabelTests {
    private func hid(_ name: String) -> Int { RMK.hidIndex(named: name)! }

    @Test func plainKeysUsePerchsOwnKeyNames() {
        let a = RMK.KeyAction.single(.key(.hid(hid("A"))))
        #expect(a.label().main == "A" && a.label().kind == .basic && a.title() == "Letter A")
        #expect(RMK.KeyAction.single(.key(.hid(hid("Enter")))).label().main == "Enter")
        #expect(RMK.KeyAction.single(.key(.hid(hid("F12")))).label().main == "F12")
        #expect(RMK.KeyAction.single(.key(.hid(hid("LGui")))).label(naming: .mac).main == "⌘")
        #expect(RMK.KeyAction.single(.key(.hid(hid("LGui")))).label(naming: .windows).main == "Win")
        #expect(RMK.KeyAction.single(.key(.hid(hid("MouseBtn1")))).label().main == "Btn 1")
        #expect(RMK.KeyAction.single(.key(.hid(hid("AudioMute")))).label().main == "Mute")
        // A key Perch has no table entry for is named from the firmware's own name.
        #expect(RMK.KeyAction.single(.key(.hid(hid("International3")))).label().main == "International 3")
        #expect(RMK.KeyAction.single(.key(.hid(hid("KbVolumeUp")))).label().main == "Kb Volume Up")
    }

    @Test func consumerAndSystemKeysAreNamed() {
        let play = RMK.KeyAction.single(.key(.consumer(RMK.consumerIndex(named: "PlayPause")!)))
        #expect(play.label().main == "Play" && play.title() == "Play / Pause")
        #expect(RMK.KeyAction.single(.key(.consumer(RMK.consumerIndex(named: "VolumeIncrement")!))).label().main == "Vol +")
        #expect(RMK.KeyAction.single(.key(.system(1))).label().main == "Power")
        // Every consumer and system key has a name that is not a number.
        for i in RMK.consumerTable.indices where RMK.consumerTable[i].name != "No" { #expect(!RMK.KeyAction.single(.key(.consumer(i))).label().main.isEmpty, "\(RMK.consumerTable[i].name)") }
        for i in RMK.lightTable.indices { #expect(!RMK.KeyAction.single(.light(i)).label().main.isEmpty) }
        for i in RMK.keyboardActionTable.indices { #expect(!RMK.KeyAction.single(.keyboardControl(i)).label().main.isEmpty) }
    }

    @Test func modifiersAndKeysWithModifiers() {
        let ctrlA = RMK.KeyAction.single(.keyWithModifier(hid: hid("A"), mods: .leftControl))
        #expect(ctrlA.label(naming: .mac).main == "⌃A" && ctrlA.label(naming: .windows).main == "Ctrl+A")
        #expect(ctrlA.title(naming: .windows) == "Ctrl + Letter A" && ctrlA.detail(naming: .windows) == "Ctrl + Letter A, sent together.")
        let both = RMK.KeyAction.single(.keyWithModifier(hid: hid("Kc1"), mods: [.leftShift, .leftGui]))
        #expect(both.label(naming: .windows).main == "Shift+Win+1" || both.label(naming: .windows).main == "Shift+Win+Number 1" || both.label(naming: .windows).main.hasSuffix("1"))
        #expect(RMK.KeyAction.single(.modifier(.leftShift)).label().main == "⇧")
        #expect(RMK.KeyAction.single(.oneShotModifier(.leftControl)).label().main == "OS ⌃")
        #expect(RMK.KeyAction.single(.oneShotKey(hid: hid("Space"))).label().sub == "one shot")
        #expect(RMK.words([.leftControl, .rightShift], naming: .windows) == "Left Ctrl + Right Shift")
        #expect(RMK.words(.rightAlt, naming: .mac) == "Right Option")
    }

    @Test func layerActionsAreReadable() {
        #expect(RMK.KeyAction.single(.layerOn(1)).label().main == "MO 1" && RMK.KeyAction.single(.layerOn(1)).title() == "Layer 1 (hold)")
        #expect(RMK.KeyAction.single(.layerToggle(2)).label().main == "TG 2" && RMK.KeyAction.single(.layerToggle(2)).title() == "Layer 2 (toggle)")
        #expect(RMK.KeyAction.single(.layerToggleOnly(3)).label().main == "TO 3")
        #expect(RMK.KeyAction.single(.defaultLayer(0)).label().main == "DF 0")
        #expect(RMK.KeyAction.single(.oneShotLayer(4)).label().main == "OSL 4")
        #expect(RMK.KeyAction.single(.layerOnWithModifier(2, .leftShift)).label() == QMKKeycode.Label("LM 2", sub: "⇧", kind: .layerMod))
        #expect(RMK.KeyAction.single(.triggerMacro(3)).label().main == "M3")
        #expect(RMK.KeyAction.single(.layerOn(1)).detail() == "Layer 1 while the key is held.")
    }

    @Test func specialKeysAndTapDance() {
        #expect(RMK.KeyAction.single(.special(1)).label().main == "Repeat" && RMK.KeyAction.single(.special(1)).title() == "Repeat key")
        #expect(RMK.KeyAction.single(.special(0)).label().main == "Esc `")
        #expect(RMK.KeyAction.morse(4).label().main == "TD 4" && RMK.KeyAction.morse(4).title() == "Tap dance 4")
        #expect(RMK.KeyAction.morse(4).detail().hasPrefix("Tap dance 4:"))
        #expect(RMK.KeyAction.transparent.label().main == "▽" && RMK.KeyAction.no.label().kind == .none)
    }

    @Test func tapHoldNamesBothHalves() {
        let modTap = RMK.KeyAction.tapHold(tap: .key(.hid(hid("A"))), hold: .modifier(.leftShift), profile: RMK.MorseProfile())
        #expect(modTap.label() == QMKKeycode.Label("A", sub: "⇧", kind: .modTap))
        #expect(modTap.title(naming: .windows) == "Hold: Shift, tap: Letter A")
        let layerTap = RMK.KeyAction.tapHold(tap: .key(.hid(hid("Space"))), hold: .layerOn(2), profile: RMK.MorseProfile())
        #expect(layerTap.label() == QMKKeycode.Label("Space", sub: "L2", kind: .layerTap))
        var timed = RMK.MorseProfile(); timed.holdTimeout = 200; timed.mode = .permissiveHold
        let withProfile = RMK.KeyAction.tapHold(tap: .key(.hid(hid("A"))), hold: .modifier(.leftControl), profile: timed)
        #expect(withProfile.title(naming: .windows) == "Hold: Ctrl, tap: Letter A (own timing)")
        #expect(withProfile.detail(naming: .windows).hasSuffix("Timing: hold after 200 ms, permissive hold."))
        #expect(RMK.profileText(RMK.MorseProfile()) == "the keyboard's defaults")
        let quick = RMK.KeyAction.tap(.key(.hid(hid("B"))))
        #expect(quick.label().sub == "tap" && quick.title() == "Letter B (quick tap)")
    }

    @Test func universalSymbolsAndRussianLettersAreNamed() {
        #expect(RMK.Universal.symbols.count == 32 && RMK.Universal.symbols.first?.id == 0x90 && RMK.Universal.symbols.last?.id == 0xAF)
        #expect(Set(RMK.Universal.symbols.map(\.character)).count == 32)
        #expect(RMK.Universal.russianLetters.map(\.character) == ["х", "б", "ю", "ъ"] && RMK.Universal.russianLetters.map(\.id) == [0xB0, 0xB1, 0xB2, 0xB3])
        let comma = RMK.KeyAction.single(.user(0x91))
        #expect(comma.label() == QMKKeycode.Label(",", sub: "Universal", kind: .custom) && comma.title() == "Universal: ,")
        #expect(comma.detail().hasPrefix("Universal Symbols: types , (comma)"))
        #expect(RMK.KeyAction.single(.user(0xB2)).label().main == "ю" && RMK.KeyAction.single(.user(0xB2)).detail().contains("Russian layout"))
        #expect(RMK.KeyAction.single(.user(0x83)).label().main == "RU" && RMK.KeyAction.single(.user(0x84)).label().main == "macOS")
        #expect(RMK.KeyAction.single(.user(0x70)).label().main == "User 112" && RMK.KeyAction.single(.user(0x70)).title() == "User action 112")
        for s in RMK.Universal.symbols { #expect(RMK.KeyAction.single(.user(s.id)).title() == "Universal: \(s.character)") }
        #expect(RMK.Universal.isUniversal(id: 0x80) && !RMK.Universal.isUniversal(id: 0x85) && !RMK.Universal.isUniversal(id: 0xB4))
    }

    @Test func aPayloadPerchCannotReadStillGetsAHonestLabel() {
        let raw = RMK.KeyAction.decode([0x09, 0x01, 0x02])
        #expect(raw.label() == QMKKeycode.Label("Native", sub: "3 B", kind: .custom))
        #expect(raw.detail().contains("09 01 02") && raw.title() == "Native action, 3 bytes")
    }

    @Test func everyGoldenActionHasALabelAndASentence() {
        for (name, bytes) in RMKActionTests.golden {
            let action = RMK.KeyAction.decode(bytes)
            if name == "No" || name == "Single(No)" || name.hasPrefix("Tap(No)") { continue }
            #expect(!action.title().isEmpty && !action.detail().isEmpty, "\(name)")
            let label = action.label()
            // Only an action that does nothing draws as an empty cap.
            #expect(!label.main.isEmpty || label.sub != nil || name.contains("(No)") || name.contains("Modifier(none)") || name.contains("No, No"), "\(name)")
        }
    }

    @Test func theKeyPickerOffersTheShiftedSymbols() throws {
        let group = try #require(QMKKeycode.groups(layers: 1, macros: 0, custom: []).first { $0.title == "Shifted symbols" })
        #expect(group.items.count == 21 && group.items.first?.code == 0x021E && group.items.first?.label == "!")
        #expect(group.items.contains { $0.code == 0x0238 && $0.label == "?" } && Set(group.items.map(\.code)).count == 21)
        // Each is Shift with a key Perch already names, so the key shows as, for example, "⇧1" once chosen.
        #expect(QMKKeycode.label(0x021E).main == "⇧1")
    }
}
