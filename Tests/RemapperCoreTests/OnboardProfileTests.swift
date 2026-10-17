import Foundation
import Testing
@testable import RemapperCore

/// Sector 1 of a PRO X2 SUPERSTRIKE, read from the mouse on 2026-10-16: the profile it runs on
/// its own, as it left the factory.
private let superstrikeSector1 = "030300002003200302B004B0040240064006026009600902800C800C0200000000FF00FFFFFF14080C14080C3C002C018001000180010002800100048001000880010010FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF0300000000001F400000000300000000001F400000000300000000001F403200000300000000001F40320000032A38"

private func bytes(_ hex: String) -> [UInt8] {
    stride(from: 0, to: hex.count, by: 2).map {
        UInt8(hex[hex.index(hex.startIndex, offsetBy: $0)..<hex.index(hex.startIndex, offsetBy: $0 + 2)], radix: 16)!
    }
}

@Suite("Onboard profile")
struct OnboardProfileTests {
    @Test func crcMatchesWhatTheMouseStored() {
        let sector = bytes(superstrikeSector1)
        #expect(sector.count == 255)
        #expect(CRC16.ccitt(Array(sector.dropLast(2))) == 0x2A38)
    }

    @Test func parsesTheRealSector() throws {
        let profile = try #require(OnboardProfileV8(sector: bytes(superstrikeSector1)))
        #expect(profile.reportRateIndex == 3)
        #expect(profile.steps.map(\.x) == [800, 1200, 1600, 2400, 3200])
        #expect(profile.steps.map(\.y) == [800, 1200, 1600, 2400, 3200])
        #expect(profile.buttons == [.mouseButton(1), .mouseButton(2), .mouseButton(4), .mouseButton(8), .mouseButton(16)])
    }

    @Test func writingBackUnchangedGivesTheSameBytes() throws {
        let original = bytes(superstrikeSector1)
        let profile = try #require(OnboardProfileV8(sector: original))
        #expect(profile.serialised() == original)
    }

    @Test func changesTouchOnlyTheirOwnBytesAndFixTheCRC() throws {
        let original = bytes(superstrikeSector1)
        var profile = try #require(OnboardProfileV8(sector: original))
        profile.buttons[3] = .key(modifiers: 0x01, usage: 0x52)         // G4 -> Control+Up
        var steps = profile.steps
        steps[0].x = 1000; steps[0].y = 1000
        profile.steps = steps
        let out = profile.serialised()
        #expect(OnboardProfileV8(sector: out) != nil)                   // CRC valid again
        let changed = (0..<253).filter { out[$0] != original[$0] }
        // Only the first DPI step (offsets 4...7) and G4 (0x3C...0x3F) differ.
        #expect(changed.allSatisfy { (4...7).contains($0) || (0x3C...0x3F).contains($0) }, "\(changed)")
        #expect(OnboardProfileV8(sector: out)?.buttons[3] == .key(modifiers: 0x01, usage: 0x52))
    }

    @Test func rejectsSectorsWithABadChecksumOrLength() {
        var sector = bytes(superstrikeSector1)
        sector[0x30] ^= 0xFF
        #expect(OnboardProfileV8(sector: sector) == nil)
        #expect(OnboardProfileV8(sector: Array(sector.dropLast())) == nil)
    }

    @Test func buttonActionsRoundTripTheirBytes() {
        let actions: [OnboardButtonAction] = [.none, .mouseButton(8), .key(modifiers: 0x09, usage: 0x04),
                                              .consumer(0x00CD), .function(code: 5, data: 0), .raw([0x12, 0x34, 0x56, 0x78])]
        for a in actions { #expect(OnboardButtonAction(bytes: a.bytes) == a) }
    }
}

@Suite("Onboard export")
struct OnboardExportTests {
    private func resolved(_ list: [ButtonBinding]) -> ResolvedBindings {
        var c = AppConfig(bindings: [])
        c.setOwnBindings(list, in: BindingScope(device: .istPro))
        return c.resolved(device: .istPro, app: nil)
    }

    @Test func shortcutsBecomeKeysWithModifiers() {
        // Command+Shift+4 is the area screenshot: key code 21.
        let a = OnboardExport.action(for: ActionSpec(.shortcut, keyCode: 21, modifiers: ["command", "shift"]))
        #expect(a == .key(modifiers: 0x0A, usage: 0x21))
        #expect(OnboardExport.hidUsage(forMacKeyCode: 0) == 0x04)       // A
        #expect(OnboardExport.hidUsage(forMacKeyCode: 126) == 0x52)     // Up Arrow
    }

    @Test func missionControlIsControlUp() {
        #expect(OnboardExport.action(for: ActionSpec(.system, systemAction: "missionControl")) == .key(modifiers: 0x01, usage: 0x52))
    }

    @Test func mediaKeysAndClicksMap() {
        #expect(OnboardExport.action(for: ActionSpec(.media, mediaKey: "playPause")) == .consumer(0x00CD))
        #expect(OnboardExport.action(for: ActionSpec(.mouseClick, button: 4)) == .mouseButton(16))
        #expect(OnboardExport.action(for: ActionSpec(.mouseClick, button: 0, clickCount: 2)) == nil)   // a double click needs software
    }

    @Test func thingsNeedingPerchAreSkippedAndTheButtonKeepsItsNormalJob() {
        let plan = OnboardExport.plan(from: resolved([
            ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.system, systemAction: "missionControl")),
            ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.effects)),
        ]))
        #expect(plan.actions[3] == .key(modifiers: 0x01, usage: 0x52))
        #expect(plan.actions[4] == .mouseButton(16))
        #expect(plan.skipped.map(\.button) == [5])
        #expect(plan.actions[0] == .mouseButton(1))
    }
}

@Suite("Onboard descriptions")
struct OnboardDescriptionTests {
    @Test func describesWhatWillBeSaved() {
        #expect(OnboardExport.describe(.mouseButton(8)) == "Back")
        #expect(OnboardExport.describe(.key(modifiers: 0x01, usage: 0x52)) == "Control + Up Arrow")
        #expect(OnboardExport.describe(.key(modifiers: 0x0A, usage: 0x21)) == "Shift + Command + 4")
        #expect(OnboardExport.describe(.consumer(0x00CD)) == "Media: playPause")
    }
}

@Suite("Resolution lists")
struct DPIListTests {
    @Test func theMXMastersRealReplyIsOneRangeInFifties() {
        // Read from an MX Master 3S: 200, then every 50 up to 8000, then the end marker.
        let list = DPIList.values(fromBytes: [0x00, 0xC8, 0xE0, 0x32, 0x1F, 0x40, 0x00, 0x00])
        #expect(list.first == 200 && list.last == 8000)
        #expect(list.count == (8000 - 200) / 50 + 1)
        #expect(list.contains(1000) && !list.contains(1010))
    }

    @Test func plainValuesAndSeveralRangesJoinUp() {
        // 400, 800, then 1000 to 2000 in hundreds, then 2500, then 3000 to 3200 in tens.
        let list = DPIList.values(fromWords: [400, 800, 0xE064, 2000, 2500, 0xE00A, 2500 + 0, 0])
        #expect(Array(list.prefix(3)) == [400, 800, 900])      // a range runs on from the value before it
        #expect(list.contains(2000) && list.contains(2500))
    }

    @Test func aBrokenRangeStopsInsteadOfGuessing() {
        #expect(DPIList.values(fromWords: [0xE032, 8000]) == [])   // a step with nothing before it
        #expect(DPIList.values(fromWords: [200, 0xE000, 400]) == [200])   // a zero step
    }

    @Test func nearestPicksTheClosestSupportedValue() {
        let list = [800, 1200, 1600, 3200]
        #expect(DPIList.nearest(to: 1500, in: list) == 1600)
        #expect(DPIList.nearest(to: 100, in: list) == 800)
        #expect(DPIList.nearest(to: 9000, in: list) == 3200)
        #expect(DPIList.nearest(to: 5, in: []) == nil)
    }
}

@Suite("Per-device effect settings")
struct DeviceOverrideTests {
    @Test func aMouseUsesTheSharedSettingsUntilYouChangeSomething() {
        var c = AppConfig(bindings: [])
        c.effects.vignetteDiameterPercent = 40
        #expect(c.effects(for: .istPro).vignetteDiameterPercent == 40)
        #expect(!c.hasOwnSettings(.istPro))

        c.updateEffects(for: .istPro) { $0.vignetteDiameterPercent = 70 }
        #expect(c.effects(for: .istPro).vignetteDiameterPercent == 70)     // its own now
        #expect(c.effects(for: .mxMaster3S).vignetteDiameterPercent == 40) // everyone else unchanged
        #expect(c.effects.vignetteDiameterPercent == 40)                   // and so are the shared ones
        #expect(c.hasOwnSettings(.istPro))
    }

    @Test func theFirstChangeCopiesEverythingElseFromTheSharedSettings() {
        var c = AppConfig(bindings: [])
        c.effects.magnification = 3
        c.updateEffects(for: .huge) { $0.vignetteDiameterPercent = 55 }
        #expect(c.effects(for: .huge).magnification == 3)
    }

    @Test func clearingReturnsToTheSharedSettings() {
        var c = AppConfig(bindings: [])
        c.updatePointerSpeed(for: .istPro) { $0.factor = 0.2 }
        c.updateScroll(for: .istPro) { $0.speed = 0.9 }
        #expect(c.pointerSpeed(for: .istPro).factor == 0.2 && c.scroll(for: .istPro).speed == 0.9)
        c.clearOwnSettings(for: .istPro)
        #expect(c.pointerSpeed(for: .istPro).factor == c.pointerSpeed.factor)
        #expect(!c.hasOwnSettings(.istPro))
    }

    @Test func filesFromBeforeThisExistedStillLoad() throws {
        let data = try JSONEncoder().encode(AppConfig(bindings: []))
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "deviceOverrides")
        let old = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: old)
        #expect(decoded.deviceOverrides.isEmpty)
    }

    @Test func overridesSurviveASaveAndLoad() throws {
        var c = AppConfig(bindings: [])
        c.updateEffects(for: .proX2Superstrike) { $0.freeze = true }
        let back = try JSONDecoder().decode(AppConfig.self, from: JSONEncoder().encode(c))
        #expect(back.effects(for: .proX2Superstrike).freeze)
    }
}

@Suite("ELECOM IST Pro resolution messages")
struct ElecomProtocolTests {
    private func hex(_ f: [UInt8]) -> String { f.prefix(10).map { String(format: "%02x", $0) }.joined() }

    @Test func theMessagesMatchWhatMouseAssistantSent() {
        // Captured from Mouse Assistant: stage 2 set to 1100 (0x0B), direct and through the dongle.
        #expect(hex(ElecomIstPro.setStageFrame(stage: 0, cpi: 500, bridged: false)) == "05006201050005000000")
        #expect(hex(ElecomIstPro.setStageFrame(stage: 1, cpi: 1100, bridged: false)) == "0500620106000b000000")
        #expect(hex(ElecomIstPro.setStageFrame(stage: 2, cpi: 1500, bridged: false)) == "0500620107000f000000")
        #expect(hex(ElecomIstPro.commitFrame(bridged: false)).hasPrefix("050062400100000000"))
        #expect(hex(ElecomIstPro.setStageFrame(stage: 0, cpi: 500, bridged: true)).hasPrefix("05040062010500050000"))
        #expect(hex(ElecomIstPro.setStageFrame(stage: 1, cpi: 1100, bridged: true)).hasPrefix("050400620106000b00"))
        #expect(hex(ElecomIstPro.commitFrame(bridged: true)).hasPrefix("0504006240010000"))
        #expect(ElecomIstPro.setStageFrame(stage: 1, cpi: 1000, bridged: false).count == 64)
    }

    @Test func aSequenceIsEveryStageThenTheCommit() {
        let seq = ElecomIstPro.sequence(stages: [500, 1100, 1500], bridged: false)
        #expect(seq.count == 4)
        #expect(seq.map { $0[3] } == [0x01, 0x01, 0x01, 0x40])
        #expect(seq.map { $0[6] } == [5, 11, 15, 0])
    }

    @Test func valuesAreKeptInRangeAndInHundreds() {
        #expect(ElecomIstPro.clamped(1049) == 1000)
        #expect(ElecomIstPro.clamped(1050) == 1100)
        #expect(ElecomIstPro.clamped(5) == 100)
        #expect(ElecomIstPro.clamped(99999) == 12000)
        #expect(ElecomIstPro.cpiChoices.count == 120)
    }

    @Test func repliesAreRecognisedByTheirEcho() {
        let request = ElecomIstPro.setStageFrame(stage: 1, cpi: 1100, bridged: false)
        // From the capture: 05 00 62 21 06 00 0b 00 ...
        let reply: [UInt8] = [0x05, 0x00, 0x62, 0x21, 0x06, 0x00, 0x0B, 0x00] + [UInt8](repeating: 0, count: 56)
        #expect(ElecomIstPro.answers(reply, request: request, bridged: false))
        var wrong = reply; wrong[4] = 0x07
        #expect(!ElecomIstPro.answers(wrong, request: request, bridged: false))
        let bridgedRequest = ElecomIstPro.setStageFrame(stage: 1, cpi: 1100, bridged: true)
        let bridgedReply: [UInt8] = [0x05, 0x04, 0x00, 0x62, 0x21, 0x06, 0x00, 0x0B] + [UInt8](repeating: 0, count: 56)
        #expect(ElecomIstPro.answers(bridgedReply, request: bridgedRequest, bridged: true))
        // A commit is answered with command 0x21 too (from the capture: 05 00 62 21 01 00 0a 00).
        let commitReply: [UInt8] = [0x05, 0x00, 0x62, 0x21, 0x01, 0x00, 0x0A, 0x00] + [UInt8](repeating: 0, count: 56)
        #expect(ElecomIstPro.answers(commitReply, request: ElecomIstPro.commitFrame(bridged: false), bridged: false))
        // A stage must echo the value we sent, not just its id.
        var staleValue = reply; staleValue[6] = 0x0A
        #expect(!ElecomIstPro.answers(staleValue, request: request, bridged: false))
        let pending: [UInt8] = [0x05, 0x80, 0x00, 0x62, 0x21, 0x06] + [UInt8](repeating: 0, count: 58)   // dongle "still working"
        #expect(!ElecomIstPro.answers(pending, request: bridgedRequest, bridged: true))
    }
}
