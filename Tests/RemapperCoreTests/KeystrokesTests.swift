import Foundation
import Testing
@testable import RemapperCore

@Suite("Keystrokes") struct KeystrokesTests {
    @Test func settingsReadAnOlderFileAndKeepTheirDefaults() throws {
        let s = try JSONDecoder().decode(KeystrokeSettings.self, from: Data("{\"enabled\":true,\"style\":\"flat\"}".utf8))
        #expect(s.enabled)
        #expect(s.style == .flat)
        #expect(s.size == .medium)
        #expect(s.soundEnabled == false)
        #expect(s.soundPack == "Cream")
        // A value from a build with more choices than this one is ignored, not fatal.
        let odd = try JSONDecoder().decode(KeystrokeSettings.self, from: Data("{\"transition\":\"spin\",\"enabled\":true}".utf8))
        #expect(odd.transition == .blob && odd.enabled)
    }

    @Test func clampingHoldsRangesAndTheConfigKeepsKeystrokes() throws {
        var s = KeystrokeSettings(); s.duration = 99; s.opacity = 0; s.soundVolume = 5; s.spacing = -3
        let c = s.clamped
        #expect(c.duration == 5 && c.opacity == 0.3 && c.soundVolume == 1 && c.spacing == 0)
        var config = AppConfig.default
        config.keystrokes.enabled = true; config.keystrokes.soundPack = "Oreo"
        let back = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(config))
        #expect(back.keystrokes.soundPack == "Oreo" && back.keystrokes.enabled)
        #expect(SyncItems.globalKeys.contains("global/keystrokes"))
    }

    @Test func lettersAndSpecialKeysGetTheRightCaps() {
        #expect(KeyCaps.cap(keyCode: 32, characters: "u").title == "U")
        #expect(KeyCaps.cap(keyCode: 51, characters: nil).title == "delete")
        #expect(KeyCaps.cap(keyCode: 53, characters: nil).kind == .escape)
        #expect(KeyCaps.cap(keyCode: 122, characters: nil).title == "F1")
        #expect(KeyCaps.cap(keyCode: 123, characters: nil).symbol == "←")
        #expect(KeyCaps.cap(keyCode: 49, characters: " ").width > 3)
        #expect(KeyCaps.modifierCap(59)?.title == "control" && KeyCaps.modifierCap(55)?.title == "cmd")
        #expect(KeyCaps.modifierCap(0) == nil)
    }

    @Test func aShortcutShowsItsModifiersThenTheKeyAndGoesAwayAfterTheDuration() {
        var m = KeystrokeModel(mode: .all, duration: 1)
        m.modifier(55, down: true, at: 0)
        m.keyDown(8, characters: "c", at: 0.1)
        #expect(m.display(at: 0.2)?.caps.map(\.title) == ["cmd", "C"])
        m.keyDown(8, characters: "c", isRepeat: true, at: 0.3)       // a held key repeating keeps it up
        m.modifier(55, down: false, at: 0.4)
        #expect(m.display(at: 1.0)?.caps.map(\.title) == ["cmd", "C"])
        #expect(m.display(at: 1.4) == nil)
    }

    @Test func modifiersDrawInTheUsualOrderAndStayWhileHeld() {
        var m = KeystrokeModel(mode: .all, duration: 1)
        m.modifier(55, down: true, at: 0)
        m.modifier(59, down: true, at: 0.1)
        #expect(m.display(at: 30)?.caps.map(\.title) == ["control", "cmd"])      // still held, long after the duration
        m.modifier(55, down: false, at: 31)
        #expect(m.display(at: 31.1)?.caps.map(\.title) == ["control"])
        m.modifier(59, down: false, at: 32)
        #expect(m.display(at: 32.5) != nil)
        #expect(m.display(at: 33.5) == nil)
    }

    @Test func plainTypingReplacesTheLastKey() {
        var m = KeystrokeModel(mode: .all, duration: 1)
        m.keyDown(0, characters: "a", at: 0)
        let first = m.display(at: 0.1)!
        m.keyDown(11, characters: "b", at: 0.5)
        let second = m.display(at: 0.6)!
        #expect(second.caps.map(\.title) == ["B"])
        #expect(second.generation > first.generation)
    }

    @Test func shortcutsOnlyIgnoresPlainTypingAndShiftLetters() {
        var m = KeystrokeModel(mode: .shortcuts, duration: 1)
        m.keyDown(0, characters: "a", at: 0)
        #expect(m.display(at: 0.1) == nil)
        m.modifier(56, down: true, at: 1)
        m.keyDown(0, characters: "A", at: 1.1)
        #expect(m.display(at: 1.2) == nil)                             // shift alone is typing
        m.modifier(56, down: false, at: 1.3)
        m.modifier(59, down: true, at: 2)
        #expect(m.display(at: 2.1) == nil)                             // modifiers alone are not a shortcut
        m.keyDown(32, characters: "u", at: 2.2)
        #expect(m.display(at: 2.3)?.caps.map(\.title) == ["control", "U"])
    }

    @Test func resetForgetsEverything() {
        var m = KeystrokeModel()
        m.modifier(55, down: true, at: 0); m.keyDown(8, characters: "c", at: 0.1)
        m.reset()
        #expect(m.display(at: 0.2) == nil)
    }

    @Test func soundsAreSharedOutTheSameWayEveryTime() {
        let pack = KeyboardSoundPacks.Pack(keys: Array(1...20) + [3676], large: [5, 18, 7, 20])
        #expect(KeyboardSoundPacks.sound(forKeyCode: 49, in: pack) == 5)         // space is the longest recording
        #expect(KeyboardSoundPacks.sound(forKeyCode: 36, in: pack) == 18)
        let a = KeyboardSoundPacks.sound(forKeyCode: 0, in: pack)!
        #expect(a == KeyboardSoundPacks.sound(forKeyCode: 0, in: pack))
        #expect(![5, 18, 7, 20, 3676].contains(a))                               // an ordinary key never takes a big one or an odd number
        #expect(KeyboardSoundPacks.sound(forKeyCode: 0, in: .init(keys: [], large: [])) == nil)
    }

    @Test func soundsPanTowardTheirSideOfTheKeyboard() {
        #expect(KeyboardSoundPacks.pan(forKeyCode: 12, spread: 1) < 0)           // Q is on the left
        #expect(KeyboardSoundPacks.pan(forKeyCode: 35, spread: 1) > 0)           // P is on the right
        #expect(KeyboardSoundPacks.pan(forKeyCode: 12, spread: 0) == 0)
        #expect(abs(KeyboardSoundPacks.pan(forKeyCode: 49, spread: 1)) < 0.2)
    }
}

@Suite("Turning Keystrokes on")
struct KeystrokesSwitchOnTests {
    @Test func bothPartsOffComeBackOn() {
        var s = KeystrokeSettings(); s.enabled = false; s.showKeys = false; s.soundEnabled = false
        let on = s.switchedOn
        #expect(on.enabled && on.showKeys && on.soundEnabled)
    }

    @Test func aPartThatIsStillOnIsLeftAlone() {
        var s = KeystrokeSettings(); s.enabled = false; s.showKeys = true; s.soundEnabled = false
        let silent = s.switchedOn
        #expect(silent.enabled && silent.showKeys && !silent.soundEnabled)
        s.showKeys = false; s.soundEnabled = true
        let keysOff = s.switchedOn
        #expect(keysOff.enabled && !keysOff.showKeys && keysOff.soundEnabled)
    }

    @Test func alreadyOnChangesNothing() {
        let s = KeystrokeSettings()
        #expect(s.switchedOn.enabled)
        var on = s; on.enabled = true
        #expect(on.switchedOn == on)
    }
}


@Suite("Typewriter bell on Return")
struct ReturnBellTests {
    @Test func returnAndEnterRingIt() {
        #expect(KeyboardSoundPacks.isReturnKey(36) && KeyboardSoundPacks.isReturnKey(76))
        #expect(!KeyboardSoundPacks.isReturnKey(49) && !KeyboardSoundPacks.isReturnKey(51) && !KeyboardSoundPacks.isReturnKey(0))
    }

    @Test func offByDefaultAndSurvivesAnOldConfig() throws {
        #expect(!KeystrokeSettings().returnBell)
        let old = try JSONDecoder().decode(KeystrokeSettings.self, from: Data(#"{"soundEnabled":true}"#.utf8))
        #expect(!old.returnBell && old.soundEnabled)
        var s = KeystrokeSettings(); s.returnBell = true
        #expect(try JSONDecoder().decode(KeystrokeSettings.self, from: JSONEncoder().encode(s)).returnBell)
    }
}
