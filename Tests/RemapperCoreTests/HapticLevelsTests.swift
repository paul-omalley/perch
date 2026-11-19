import Foundation
import Testing
@testable import RemapperCore

// Which haptic patterns a device is offered (its capability mask), the named strength levels, and snapping a stored
// strength to the nearest named level. The MX Master 4's mask comes from the live dump.

@Suite struct HapticLevelsTests {
    private func dumpMask() throws -> UInt32 {
        let caps = try #require(HIDPPHapticCapabilities(payload: try MX4Dump.payload(0x19B0, fn: 0)))
        return try #require(caps.waveformMask)
    }

    @Test func whisperIsOffered() {
        #expect(HapticPattern.all.map(\.id) == Array(0...18) + [27])
        let whisper = HapticPattern.named(27)
        #expect(whisper?.logiName == "whisper_collision")
        #expect(whisper?.title == "Whisper tap")
        #expect(whisper?.category == .taps)
    }

    @Test func mx4OffersSixteen() throws {
        let mask = try dumpMask()
        #expect(mask == 0x0800_7FFF)
        let offered = HapticPattern.offered(masks: [mask])
        #expect(offered.map(\.id) == Array(0...14) + [27])
        #expect(offered.count == 16)
    }

    @Test func noMasksOffersAll() {
        #expect(HapticPattern.offered(masks: []) == HapticPattern.all)
    }

    @Test func unionOfMasks() {
        // One device with patterns 0 and 1, another with 17 and 27: a pattern that either can play is offered.
        let offered = HapticPattern.offered(masks: [0b11, 1 << 17 | 1 << 27])
        #expect(offered.map(\.id) == [0, 1, 17, 27])
    }

    /// A capabilities record with the given mask bytes (nil or 0 means the mouse did not say), built through the real parser.
    private func capabilities(mask: UInt32?) throws -> HIDPPHapticCapabilities {
        let m = mask ?? 0
        let payload: [UInt8] = [0, 1, 0, 60, UInt8(m >> 24 & 0xFF), UInt8(m >> 16 & 0xFF), UInt8(m >> 8 & 0xFF), UInt8(m & 0xFF)]
        return try #require(HIDPPHapticCapabilities(payload: payload))
    }

    @Test func maskedAndMaskLessOffersEverything() throws {
        // The silent-narrowing case: an MX Master 4 (16 patterns) next to a haptic device that gave no mask (plays all).
        let mx4 = try #require(HIDPPHapticCapabilities(payload: try MX4Dump.payload(0x19B0, fn: 0)))
        let maskLess = try capabilities(mask: nil)
        #expect(maskLess.waveformMask == nil)
        #expect(HapticPattern.offered(capabilities: [mx4, maskLess]) == HapticPattern.all)
        #expect(HapticPattern.offered(capabilities: [maskLess, mx4]) == HapticPattern.all)
    }

    @Test func twoMaskedDevicesOfferTheUnion() throws {
        let a = try capabilities(mask: 0b11), b = try capabilities(mask: 1 << 17 | 1 << 27)
        #expect(HapticPattern.offered(capabilities: [a, b]).map(\.id) == [0, 1, 17, 27])
        let mx4 = try #require(HIDPPHapticCapabilities(payload: try MX4Dump.payload(0x19B0, fn: 0)))
        #expect(HapticPattern.offered(capabilities: [mx4]).map(\.id) == Array(0...14) + [27])
    }

    @Test func zeroMaskMeansEverything() throws {
        // A zero mask reads as "did not say" (nil) in the parser, and `offered(masks:)` treats a literal 0 the same way.
        #expect(try capabilities(mask: 0).waveformMask == nil)
        #expect(HapticPattern.offered(capabilities: [try capabilities(mask: 0)]) == HapticPattern.all)
        #expect(HapticPattern.offered(masks: [0]) == HapticPattern.all)
        #expect(HapticPattern.offered(masks: [0x0800_7FFF, 0]) == HapticPattern.all)
    }

    @Test func noCapabilitiesOffersAll() {
        #expect(HapticPattern.offered(capabilities: []) == HapticPattern.all)
    }

    @Test func defaultFallsBackToLightTap() throws {
        let mx4 = HapticPattern.offered(masks: [try dumpMask()])
        #expect(HapticPattern.defaultID(offered: mx4) == 4)
        #expect(HapticPattern.defaultID(offered: HapticPattern.all) == 17)
        let onlyBumps = HapticPattern.offered(masks: [1 << 2 | 1 << 3])
        #expect(HapticPattern.defaultID(offered: onlyBumps) == 2)
        #expect(HapticPattern.defaultID == 17)       // the plain constant stays for callers that have no device
        #expect(HapticPattern.defaultID(offered: []) == 17)
    }

    @Test func aHapticDeviceNotYetReadOffersEverything() throws {
        // The Devices and Buttons pages pass every connected haptic device, read or not: one whose capabilities have not come in yet (nil) may play
        // anything, so it must not let a read MX Master 4 narrow the offer.
        let mx4 = try #require(HIDPPHapticCapabilities(payload: try MX4Dump.payload(0x19B0, fn: 0)))
        #expect(HapticPattern.offered(devices: [mx4, nil]) == HapticPattern.all)
        #expect(HapticPattern.offered(devices: [nil]) == HapticPattern.all)
        #expect(HapticPattern.offered(devices: [mx4]).map(\.id) == Array(0...14) + [27])
        #expect(HapticPattern.offered(devices: []) == HapticPattern.all)
    }

    @Test func aPulseLeftOnItsDefaultPlaysAPatternTheDeviceHas() throws {
        // A Haptic pulse action with no pattern of its own: each device plays its own starting pattern (Light tap on an MX Master 4, which has no 17).
        let mx4 = try #require(HIDPPHapticCapabilities(payload: try MX4Dump.payload(0x19B0, fn: 0)))
        #expect(HapticPattern.playable(nil, capabilities: mx4) == 4)
        #expect(HapticPattern.playable(nil, capabilities: nil) == 17)
        // A chosen pattern is kept as chosen (the service skips a device that lacks it and says so).
        #expect(HapticPattern.playable(9, capabilities: mx4) == 9)
        #expect(HapticPattern.playable(17, capabilities: mx4) == 17)
    }

    @Test func choosingTheHapticPulseStartsOnAnOfferedPattern() throws {
        let mx4 = HapticPattern.offered(masks: [try dumpMask()])
        #expect(HapticPattern.startingID(current: 17, offered: mx4) == 4)
        #expect(HapticPattern.startingID(current: 9, offered: mx4) == 9)
        #expect(HapticPattern.startingID(current: 17, offered: HapticPattern.all) == 17)
    }

    @Test func aStoredStrengthIsShownAsItIs() {
        // A named level only when the strength is exactly one; the 40 an MX Master 4 starts on is shown as 40, not as Low.
        // The unit is kept, as the page's other percentages are shown and read ("75%").
        let levels = HapticLevels.mxMaster4
        #expect(HapticLevels.title(45, levels: levels) == "Low (45%)")
        #expect(HapticLevels.title(100, levels: levels) == "High (100%)")
        #expect(HapticLevels.title(40, levels: levels) == "40%")
        #expect(HapticLevels.spoken(45, levels: levels) == "Low, 45%")
        #expect(HapticLevels.spoken(40, levels: levels) == "40%")
    }

    @Test func aLevelNamedByItsNumberIsNotSaidTwice() throws {
        // A device that takes specific levels (Spotlight 2): the levels are named by their numbers, so a level is shown and read once, with its unit.
        let levels = try #require(HapticLevels.named(for: .spotlight2, format: .specificLevels))
        #expect(HapticLevels.title(75, levels: levels) == "75%")
        #expect(HapticLevels.spoken(75, levels: levels) == "75%")
        #expect(HapticLevels.title(25, levels: levels) == "25%")
        #expect(HapticLevels.title(40, levels: levels) == "40%")
        #expect(HapticLevels.spoken(40, levels: levels) == "40%")
    }

    @Test func mx4NamedLevels() {
        #expect(HapticLevels.mxMaster4 == [
            HapticNamedLevel(name: "Subtle", value: 25), HapticNamedLevel(name: "Low", value: 45),
            HapticNamedLevel(name: "Medium", value: 60), HapticNamedLevel(name: "High", value: 100),
        ])
        // The mouse says "any level" (levels format 0), so the four words are a host-side list keyed by the model.
        #expect(HapticLevels.named(for: .mxMaster4, format: .allLevels) == HapticLevels.mxMaster4)
        #expect(HapticLevels.named(for: .mxMaster4, format: nil) == HapticLevels.mxMaster4)
    }

    @Test func specificLevelsFormat() {
        #expect(HapticLevels.specific.map(\.value) == [25, 50, 75, 100])
        #expect(HapticLevels.named(for: .spotlight2, format: .specificLevels) == HapticLevels.specific)
        #expect(HapticLevels.named(for: nil, format: .specificLevels) == HapticLevels.specific)
    }

    @Test func freeSliderOtherwise() {
        #expect(HapticLevels.named(for: .spotlight2, format: .allLevels) == nil)
        #expect(HapticLevels.named(for: nil, format: nil) == nil)
        #expect(HapticLevels.named(for: .mxMaster3S, format: .allLevels) == nil)
    }

    @Test func snapToNearest() {
        let levels = HapticLevels.mxMaster4
        #expect(HapticLevels.snap(40, to: levels) == 45)
        #expect(HapticLevels.snap(35, to: levels) == 45)      // equidistant from 25 and 45: a tie goes up
        #expect(HapticLevels.snap(100, to: levels) == 100)
        #expect(HapticLevels.snap(0, to: levels) == 25)
        #expect(HapticLevels.snap(80, to: levels) == 100)
        #expect(HapticLevels.snap(60, to: levels) == 60)
        #expect(HapticLevels.snap(50, to: []) == 50)          // nothing to snap to leaves the value alone
    }
}

// The service rules that cannot be run here (the app target is not importable) are held to its source.

@Suite struct HapticServiceSourceTests {
    private func service() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/Logitech/LogitechService.swift"), encoding: .utf8)
    }

    /// The text from a marker to the next `private func` / `func` declaration.
    private func body(_ text: String, from marker: String) throws -> String {
        let start = try #require(text.range(of: marker), "\(marker) is gone")
        let end = text.range(of: "\n    func ", range: start.upperBound..<text.endIndex)?.lowerBound
            ?? text.range(of: "\n    private func ", range: start.upperBound..<text.endIndex)?.lowerBound ?? text.endIndex
        return String(text[start.lowerBound..<end])
    }

    @Test func batterySavingIsOnlyChangedWhereTheMouseCanSwitchIt() throws {
        let apply = try body(try service(), from: "private func applySettings(")
        #expect(apply.contains("hapticCapabilities?.powerSaveSupported"), "applySettings does not look at powerSaveSupported")
        #expect(apply.contains("s.hapticPowerSave ?? dev.status.hapticPowerSave ?? false"), "the chosen bit is not the setting, then the mouse's own")
        // Without the capability the bit written is the mouse's own, never the setting.
        let line = try #require(apply.split(separator: "\n").first { $0.contains("let powerSave =") }.map(String.init))
        #expect(line.contains("canSavePower ?"), "the powerSave bit is not gated by canSavePower: \(line)")
        #expect(line.contains(": (dev.status.hapticPowerSave ?? false)"), "without the capability the mouse's own bit is not kept: \(line)")
    }

    @Test func aPatternIsOnlyPlayedWhereItIsInTheMask() throws {
        let play = try body(try service(), from: "func playHaptic(_ waveform: Int, on kind: DeviceKind?)")
        #expect(play.contains("if let caps = dev.status.hapticCapabilities, !caps.supports(waveform) {"), "the mask check is not a plain guard on supports")
        let supports = try #require(play.range(of: "supports(waveform)"), "playHaptic does not check the mask")
        let send = try #require(play.range(of: "hapticPlayFunction"), "playHaptic no longer plays")
        #expect(supports.lowerBound < send.lowerBound, "playHaptic sends before it checks the mask")
        #expect(play.contains("dev.kind != kind"), "playHaptic does not filter by kind")
        #expect(play.contains("skipped"), "a skipped device is not logged")
    }

    @Test func aPulseWithNoPatternIsLeftToEachDevice() throws {
        // The engine passes the action's own pattern, nil included; the service picks one each device can play (not a fixed 17).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let engine = try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/Engine.swift"), encoding: .utf8)
        #expect(engine.contains("onHaptic?(action.waveform)"), "the engine does not pass the action's own pattern")
        #expect(!engine.contains("action.waveform ?? HapticPattern.defaultID"), "the engine still fills in pattern 17")
        let play = try body(try service(), from: "func playHapticAction(")
        #expect(play.contains("HapticPattern.playable(nil, capabilities: dev.status.hapticCapabilities)"), "the service does not pick per device")
    }

    @Test func capabilitiesAreReadOnceByTheGetter() throws {
        let text = try service()
        #expect(text.contains("st.hapticCapabilities == nil, let r0 = await call(dev, 0x19B0, 0)"))
    }
}
