import CoreGraphics
import Foundation
import RemapperCore

/// `--selftest-hyper` runs `HyperKeyController.perform` against a pretend `hidutil` that keeps three keyboards' mappings in memory and prints and takes
/// the real tool's formats. It never runs the real tool, posts a key or makes a tap, so it is safe anywhere. Prints what it checked and exits 0 or 1.
final class FakeHIDUtil: HIDUtilRunning, @unchecked Sendable {
    struct Board { var id: String; var vendor: Int; var product: Int; var location: Int; var mapping: [[String: Int]]?; var product_name = "Board" }
    var boards: [Board]
    var failSets = false
    var sets: [String] = []
    var gets = 0

    init(boards: [Board]) { self.boards = boards }

    func run(_ arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String)? {
        if arguments == ["list"] {
            var out = "Services:\nVendorID ProductID LocationID UsagePage Usage RegistryID  Transport Class Product UserClass Built-In\n"
            out += "0x0      0x0       0x54503564 65280     5     0x100000b49 (null)    AppleSMCKeysEndpoint  PMU tdev5  (null) 1\n"
            for b in boards { out += "0x\(String(b.vendor, radix: 16))  0x\(String(b.product, radix: 16))  0x\(String(b.location, radix: 16)) 1 6 0x\(b.id) USB AppleUserHIDEventService \(b.product_name) (null) 0\n" }
            return (0, out + "\nDevices:\n")
        }
        guard arguments.count >= 5, arguments[0] == "property", arguments[1] == "--matching" else { return (1, "bad arguments") }
        if arguments[3] == "--get" {
            gets += 1
            var out = "RegistryID  Key                   Value\n"
            for b in boards {
                guard let m = b.mapping, !m.isEmpty else { out += "\(b.id)   UserKeyMapping   (null)\n"; continue }
                out += "\(b.id)   UserKeyMapping   (\n"
                out += m.map { "        {\n        HIDKeyboardModifierMappingDst = \($0[HyperKeyMapping.dstKey] ?? 0);\n        HIDKeyboardModifierMappingSrc = \($0[HyperKeyMapping.srcKey] ?? 0);\n    }" }.joined(separator: ",\n")
                out += "\n)\n"
            }
            return (0, out)
        }
        if arguments[3] == "--set" {
            sets.append(arguments[2])
            if failSets { return (1, "failed") }
            guard let match = (try? JSONSerialization.jsonObject(with: Data(arguments[2].utf8))) as? [String: Int],
                  let body = (try? JSONSerialization.jsonObject(with: Data(arguments[4].utf8))) as? [String: [[String: Int]]], let mapping = body["UserKeyMapping"] else { return (1, "bad json") }
            for i in boards.indices where boards[i].vendor == match["VendorID"] && boards[i].product == match["ProductID"] && boards[i].location == match["LocationID"] { boards[i].mapping = mapping }
            return (0, "")
        }
        return (1, "unknown")
    }
}

enum HyperKeySelfTest {
    static func run() -> Bool {
        var ok = true
        func check(_ good: Bool, _ what: String) { if !good { ok = false }; print("\(good ? "ok  " : "FAIL") \(what)") }
        let brightness = [HyperKeyMapping.srcKey: 51539607663, HyperKeyMapping.dstKey: 30064771179]
        let capsToF18 = [HyperKeyMapping.srcKey: 30064771129, HyperKeyMapping.dstKey: 30064771181]
        let fake = FakeHIDUtil(boards: [
            .init(id: "100000d4c", vendor: 0, product: 0, location: 0x6f, mapping: [brightness]),
            .init(id: "10003542f", vendor: 0x5ac, product: 0x24f, location: 0, mapping: [capsToF18, brightness], product_name: "Karabiner DriverKit VirtualHIDKeyboard 1.8.0"),
            .init(id: "100035564", vendor: 0x4f57, product: 0x4110, location: 0x2111200, mapping: nil),
        ])
        let ours = HyperKeyMapping.mappingEntry(for: .capsLock)
        let on = HyperKeyController.perform(source: .capsLock, runner: fake, label: "selftest")
        check(on == .active(keyboards: 2), "turning on reports Active on 2 keyboards, not counting Karabiner's (\(on))")
        check(fake.boards[0].mapping == [brightness, ours], "the Apple keyboard keeps its own entry and gains Perch's")
        check(fake.boards[1].mapping == [capsToF18, brightness], "Karabiner's virtual keyboard is left exactly as Karabiner set it")
        check(fake.boards[2].mapping == [ours], "a keyboard with no mapping gets only Perch's")
        let sets = fake.sets.count
        check(HyperKeyController.perform(source: .capsLock, runner: fake, label: "selftest again") == .active(keyboards: 2) && fake.sets.count == sets, "turning on again writes nothing")
        let changed = HyperKeyController.perform(source: .rightOption, runner: fake, label: "selftest change")
        check(changed == .active(keyboards: 2) && fake.boards[2].mapping == [HyperKeyMapping.mappingEntry(for: .rightOption)], "changing the key takes the old entry away (\(changed))")
        let off = HyperKeyController.perform(source: nil, runner: fake, label: "selftest off")
        check(off == .off && fake.boards[0].mapping == [brightness] && fake.boards[1].mapping == [capsToF18, brightness] && fake.boards[2].mapping == [], "turning off keeps every other entry and clears only Perch's (\(off))")
        let sets2 = fake.sets.count
        check(HyperKeyController.perform(source: nil, runner: fake, label: "selftest nothing") == .off && fake.sets.count == sets2, "with nothing of Perch's to remove, nothing is written")
        fake.failSets = true
        let failed = HyperKeyController.perform(source: .capsLock, runner: fake, label: "selftest fail")
        check(failed.failureReason != nil, "a keyboard that will not take the change is reported (\(failed.text))")
        check(HyperKeyController.perform(source: .capsLock, runner: NoHIDUtil(), label: "selftest absent").failureReason != nil, "a hidutil that does not answer is reported")
        check(!fake.sets.contains { $0.contains("\"VendorID\":\(0x5ac)") }, "no --set was ever sent for Karabiner's virtual keyboard (\(fake.sets.count) sets in all)")
        tapChecks(check)
        return ok
    }

    /// The tap actions, driven through the controller with a fake Caps Lock and a fake key poster: nothing is toggled or posted for real.
    private static func tapChecks(_ check: (Bool, String) -> Void) {
        let caps = FakeCapsLock()
        let keys = RecordingKeys()
        let c = HyperKeyController(runner: NoHIDUtil(), capsLock: caps, keys: keys)
        let trigger = HyperKeyMapping.triggerKeyCode
        func tap(_ settings: HyperKeySettings, between chord: Int? = nil) {
            keys.events = []; caps.toggles = 0
            c.configureTap(settings)
            _ = c.handle(keyCode: trigger, isDown: true, isRepeat: false)
            if let chord { _ = c.handle(keyCode: chord, isDown: true, isRepeat: false); _ = c.handle(keyCode: chord, isDown: false, isRepeat: false) }
            _ = c.handle(keyCode: trigger, isDown: false, isRepeat: false)
        }
        tap(HyperKeySettings(enabled: true, source: .capsLock, tapAction: .capsLock))
        check(caps.toggles == 1, "a quick tap with Caps Lock chosen toggles Caps Lock once (\(caps.toggles))")
        check(keys.events.count == 8 && keys.events.allSatisfy { $0.modifierKey }, "and posts only the four modifiers going down and up, nothing else (\(keys.events.count) events)")
        tap(HyperKeySettings(enabled: true, source: .capsLock, tapAction: .capsLock), between: 15)
        check(caps.toggles == 0, "Hyper plus another key does not toggle Caps Lock")
        tap(HyperKeySettings(enabled: true, source: .rightShift, tapAction: .capsLock))
        check(caps.toggles == 0, "Caps Lock chosen but another key is Hyper: the tap does nothing")
        tap(HyperKeySettings(enabled: true, source: .capsLock, tapAction: .nothing))
        check(caps.toggles == 0 && keys.events.count == 8, "Does nothing posts nothing beyond the modifiers")
        tap(HyperKeySettings(enabled: true, source: .capsLock, tapAction: .escape))
        check(caps.toggles == 0 && keys.events.suffix(2).map { $0.keyCode } == [53, 53] && keys.events.suffix(2).map { $0.down } == [true, false], "Escape is a key down and up of code 53")
        tap(HyperKeySettings(enabled: true, source: .capsLock, tapAction: .shortcut, tapKeyCode: 15, tapModifiers: ["control", "option", "shift", "command"]))
        let sc = Array(keys.events.suffix(2))
        let all: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
        check(keys.events.count == 10 && sc.map { $0.keyCode } == [15, 15] && sc.map { $0.down } == [true, false] && sc.allSatisfy { $0.flags == all && !$0.modifierKey },
              "a shortcut tap posts R down then up with all four modifiers as flags, after the Hyper modifiers are up (\(keys.events.count) events)")
        check(keys.events[4..<8].allSatisfy { !$0.down && $0.flags.isSubset(of: all) } && keys.events[7].flags.isEmpty, "the Hyper modifiers are all up before the shortcut")
        tap(HyperKeySettings(enabled: true, source: .capsLock, tapAction: .shortcut, tapKeyCode: nil, tapModifiers: ["command"]))
        check(keys.events.count == 8, "a shortcut tap with no key set posts nothing")
        tap(HyperKeySettings(enabled: true, source: .capsLock, tapAction: .shortcut, tapKeyCode: 15, tapModifiers: ["command"]), between: 0)
        check(keys.events.count == 8, "Hyper plus another key does not send the shortcut")
    }
}

final class FakeCapsLock: CapsLockToggling {
    var toggles = 0
    func toggle() -> Bool? { toggles += 1; return toggles % 2 == 1 }
}

final class RecordingKeys: HyperKeyPosting {
    struct Event { var keyCode: Int; var flags: CGEventFlags; var down: Bool; var modifierKey: Bool }
    var events: [Event] = []
    func post(keyCode: Int, flags: CGEventFlags, down: Bool, modifierKey: Bool) { events.append(.init(keyCode: keyCode, flags: flags, down: down, modifierKey: modifierKey)) }
}

private struct NoHIDUtil: HIDUtilRunning {
    func run(_ arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String)? { nil }
}
