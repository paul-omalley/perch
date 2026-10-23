import Foundation
import Testing
@testable import RemapperCore

private func padded(_ bytes: [UInt8], to n: Int = 32, fill: UInt8 = 0) -> [UInt8] { bytes + [UInt8](repeating: fill, count: max(0, n - bytes.count)) }

/// Vial support, checked against what a real Ergohaven Velvet answered (docs/fixtures/vial). No keyboard is touched.
@Suite("Vial")
struct VialTests {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/fixtures/vial")

    private static func fixture(_ name: String) throws -> Data { try Data(contentsOf: fixtures.appendingPathComponent(name)) }


    // MARK: Requests

    @Test func requestsAreWhatTheProtocolSays() {
        #expect(Vial.requestKeyboardID() == VIA.pad([0xFE, 0x00]))
        #expect(Vial.requestDefinitionSize() == VIA.pad([0xFE, 0x01]))
        #expect(Vial.requestDefinitionBlock(0x01020304) == VIA.pad([0xFE, 0x02, 0x04, 0x03, 0x02, 0x01]))
        #expect(Vial.requestDefinitionBlock(37) == VIA.pad([0xFE, 0x02, 37, 0, 0, 0]))
        #expect(Vial.requestUnlockStatus() == VIA.pad([0xFE, 0x05]))
        #expect(Vial.startUnlock() == VIA.pad([0xFE, 0x06]))
        #expect(Vial.requestUnlockPoll() == VIA.pad([0xFE, 0x07]))
        #expect(Vial.lock() == VIA.pad([0xFE, 0x08]))
        #expect(Vial.requestDynamicEntryCounts() == VIA.pad([0xFE, 0x0D, 0x00]))
        #expect(Vial.requestSetting(qsid: 324) == VIA.pad([0xFE, 0x0A, 0x44, 0x01]))      // 324 = 0x0144, little-endian
        #expect(Vial.requestSetting(qsid: 121) == VIA.pad([0xFE, 0x0A, 121, 0]))
        for request in [Vial.requestKeyboardID(), Vial.requestDefinitionSize(), Vial.requestDefinitionBlock(3), Vial.requestUnlockStatus(),
                        Vial.requestUnlockPoll(), Vial.requestDynamicEntryCounts(), Vial.requestSetting(qsid: 1)] {
            #expect(request.count == 32 && Vial.isVialRequest(request) && !Vial.isWrite(request))
        }
    }

    @Test func onlyTheWritesAreMarkedAsWrites() {
        #expect(Vial.isWrite(Vial.startUnlock()) && Vial.isWrite(Vial.lock()))
        #expect(Vial.isWrite(VIA.pad([0xFE, 0x0B, 1, 0])))
        #expect(!Vial.isWrite(VIA.requestProtocolVersion()) && !Vial.isVialRequest(VIA.requestProtocolVersion()))
        // VIA's own writes count, and its reads do not.
        #expect(Vial.isWrite(VIA.setKeycode(layer: 0, row: 0, col: 0, code: 4)) && Vial.isWrite(VIA.writeKeymapBuffer(offset: 0, data: [1])))
        #expect(Vial.isWrite(VIA.bootloaderJump()) && Vial.isWrite(VIA.writeMacroBuffer(offset: 0, data: [1])))
        #expect(Vial.isWrite(VIA.setEncoder(layer: 0, index: 0, clockwise: true, code: 4)) && Vial.isWrite(VIA.pad([VIA.Command.setKeyboardValue, 2, 0, 0, 0, 1])))
        for read in [VIA.requestLayerCount(), VIA.requestKeymapBuffer(offset: 0, size: 28), VIA.requestLayoutOptions(), VIA.requestMacroCount(),
                     VIA.requestMacroBuffer(offset: 0, size: 28), VIA.requestEncoder(layer: 0, index: 0, clockwise: false), VIA.pad([0x08, 0xE8, 0x01])] {
            #expect(!Vial.isWrite(read))
        }
        // Dynamic entries: reads (counts, gets) are fine, sets are writes.
        #expect(!Vial.isWrite(VIA.pad([0xFE, 0x0D, 0x01, 0])) && !Vial.isWrite(VIA.pad([0xFE, 0x0D, 0x03, 0])))
        #expect(Vial.isWrite(VIA.pad([0xFE, 0x0D, 0x02, 0])) && Vial.isWrite(VIA.pad([0xFE, 0x0D, 0x08, 0])))
    }

    @Test func aLockedKeyboardDoesNotGetConfigurationChangesButCanBeUnlocked() {
        #expect(Vial.changesConfiguration(VIA.setKeycode(layer: 0, row: 0, col: 0, code: 4)))
        #expect(Vial.changesConfiguration(VIA.pad([0xFE, 0x0B, 1, 0])))
        #expect(!Vial.changesConfiguration(Vial.startUnlock()) && !Vial.changesConfiguration(Vial.lock()))
        #expect(!Vial.changesConfiguration(Vial.requestUnlockStatus()) && !Vial.changesConfiguration(VIA.requestLayerCount()))
    }

    @Test func onlyALockedVialKeyboardRefusesChanges() {
        let key = VIA.setKeycode(layer: 0, row: 0, col: 0, code: 4)
        let buffer = VIA.writeKeymapBuffer(offset: 0, data: [0, 4])
        let setting = VIA.pad([0xFE, 0x0B, 1, 0])
        let changes = [key, buffer, setting, VIA.writeMacroBuffer(offset: 0, data: [1]), VIA.setEncoder(layer: 0, index: 0, clockwise: false, code: 4),
                       VIA.pad([VIA.Command.setKeyboardValue, 2, 0, 0, 0, 1])]
        let allowed = [VIA.requestLayerCount(), VIA.requestKeymapBuffer(offset: 0, size: 28), Vial.requestUnlockStatus(), Vial.requestUnlockPoll(),
                       Vial.startUnlock(), Vial.lock(), Vial.requestSetting(qsid: 1), VIA.requestProtocolVersion()]
        for request in changes {
            #expect(Vial.refuses(request, whileLock: .locked))
            #expect(!Vial.refuses(request, whileLock: .unlocked))
            #expect(!Vial.refuses(request, whileLock: .unknown))          // an unreadable lock is left to the keyboard
            #expect(!Vial.refuses(request, whileLock: nil))               // a plain VIA keyboard is never held back
        }
        for request in allowed {
            for state in [Vial.LockState.locked, .unlocked, .unknown] { #expect(!Vial.refuses(request, whileLock: state)) }
            #expect(!Vial.refuses(request, whileLock: nil))
        }
    }

    // MARK: Replies recorded from the Velvet

    /// FE 00: protocol 6, keyboard id ea4c379db209bcb9 (little-endian on the wire).
    private let identityReply = padded([0x06, 0, 0, 0, 0xB9, 0xBC, 0x09, 0xB2, 0x9D, 0x37, 0x4C, 0xEA])

    @Test func theKeyboardIDAndProtocolAreRead() throws {
        let id = try #require(Vial.identity(from: identityReply))
        #expect(id.protocolVersion == 6)
        #expect(id.keyboardID == 0xea4c379db209bcb9)
        #expect(id.keyboardIDText == "ea4c379db209bcb9")
    }

    @Test func aPlainVIAKeyboardIsNotTakenForVial() {
        // QMK answers a command it does not know with 0xFF first; a board that echoes the request gives FE 00 00...
        #expect(Vial.identity(from: padded([0xFF, 0x00])) == nil)
        #expect(Vial.identity(from: Vial.requestKeyboardID()) == nil)
        #expect(Vial.identity(from: padded([])) == nil)
        #expect(Vial.identity(from: [0x06, 0, 0, 0]) == nil)
        #expect(Vial.identity(from: padded([0x06, 0, 0, 0], fill: 0)) == nil)                                  // an id of zero
        #expect(Vial.identity(from: padded([0x00, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8])) == nil)                   // protocol zero
    }

    @Test func theDefinitionSizeIsRead() {
        #expect(Vial.definitionSize(from: padded([0x9C, 0x04, 0, 0])) == 1180)
        #expect(Vial.definitionSize(from: padded([0, 0, 0, 0])) == nil)
        #expect(Vial.definitionSize(from: padded([0xFF, 0xFF, 0xFF, 0xFF])) == nil)
        #expect(Vial.blockCount(forSize: 1180) == 37 && Vial.blockCount(forSize: 1152) == 36 && Vial.blockCount(forSize: 1) == 1)
    }

    @Test func lockedWithTwoKeysToHold() throws {
        let status = try #require(Vial.unlockStatus(from: padded([0, 0, 1, 3, 1, 4], fill: 0xFF)))
        #expect(!status.unlocked && !status.inProgress)
        #expect(status.keys == [Vial.UnlockKey(row: 1, col: 3), Vial.UnlockKey(row: 1, col: 4)])
    }

    @Test func unlockedAndInProgressAreTold() throws {
        let unlocked = try #require(Vial.unlockStatus(from: padded([1, 0], fill: 0xFF)))
        #expect(unlocked.unlocked && !unlocked.inProgress && unlocked.keys.isEmpty)
        let going = try #require(Vial.unlockStatus(from: padded([0, 1, 1, 3], fill: 0xFF)))
        #expect(!going.unlocked && going.inProgress && going.keys.count == 1)
        #expect(Vial.unlockStatus(from: [0]) == nil)
    }

    @Test func aFullListOfKeysStopsAtFifteen() throws {
        let reply = [UInt8]([0, 0] + (0..<15).flatMap { [UInt8($0), 1] })
        #expect(try #require(Vial.unlockStatus(from: reply + [0, 0])).keys.count == 15)
    }

    @Test func theUnlockPollCarriesTheCounter() throws {
        let poll = try #require(Vial.unlockPoll(from: padded([0, 1, 37])))
        #expect(!poll.unlocked && poll.inProgress && poll.counter == 37)
        #expect(try #require(Vial.unlockPoll(from: padded([1, 0, 0]))).unlocked)
        #expect(Vial.unlockPoll(from: [0, 1]) == nil)
    }

    @Test func theDynamicEntryCountsAreRead() throws {
        let counts = try #require(Vial.dynamicEntryCounts(from: padded([32, 32, 32, 0, 0])))
        #expect(counts == Vial.DynamicCounts(tapDance: 32, combos: 32, keyOverrides: 32, altRepeat: 0, featureBits: 0))
        #expect(Vial.dynamicEntryCounts(from: [32, 32]) == nil)
    }

    @Test func aSettingIsReadLittleEndian() throws {
        let one = try #require(Vial.setting(from: padded([0, 0x0B])))
        #expect(one.isOK && one.value(width: 1) == 0x0B)
        let two = try #require(Vial.setting(from: padded([0, 0x34, 0x12])))
        #expect(two.value(width: 2) == 0x1234 && two.value(width: 4) == 0x1234)
        let refused = try #require(Vial.setting(from: padded([1, 5])))
        #expect(!refused.isOK && refused.value(width: 1) == nil)
        #expect(Vial.setting(from: [0, 1]) == nil)
    }

    // MARK: The definition

    @Test func theCompressedDefinitionUnpacksToTheKnownJSON() throws {
        let compressed = [UInt8](try Self.fixture("velvet-definition.xz"))
        #expect(compressed.count == 1180 && compressed.starts(with: Vial.xzMagic))
        let json = try #require(Vial.decompress(compressed))
        let expected = try JSONSerialization.jsonObject(with: Self.fixture("velvet-definition.json")) as? NSDictionary
        let got = try JSONSerialization.jsonObject(with: json) as? NSDictionary
        #expect(got != nil && got == expected)
    }

    @Test func somethingThatIsNotXZIsRefused() throws {
        #expect(Vial.decompress([]) == nil)
        #expect(Vial.decompress([UInt8]("{\"name\":\"x\"}".utf8)) == nil)
        var damaged = [UInt8](try Self.fixture("velvet-definition.xz"))
        #expect(Vial.decompress(Array(damaged.prefix(600))) == nil)       // cut short
        for i in 40..<80 { damaged[i] ^= 0xFF }
        #expect(Vial.decompress(damaged) == nil)                          // damaged inside
        #expect(throws: VialDefinition.Failure.notCompressed) { try VialDefinition.parse(compressed: [1, 2, 3]) }
    }

    @Test func theDefinitionComesBackFromBlocksAsTheKeyboardSendsThem() throws {
        let compressed = [UInt8](try Self.fixture("velvet-definition.xz"))
        // The last block is full of whatever the firmware's buffer held: only `size` bytes count.
        var blocks: [[UInt8]] = stride(from: 0, to: compressed.count, by: 32).map {
            padded(Array(compressed[$0..<min($0 + 32, compressed.count)]), fill: 0xAA)
        }
        #expect(blocks.count == 37)
        #expect(Vial.assembleDefinition(blocks: blocks, size: 1180) == compressed)
        #expect(Vial.assembleDefinition(blocks: Array(blocks.dropLast()), size: 1180) == nil)
        blocks[5] = [1, 2, 3]
        #expect(Vial.assembleDefinition(blocks: blocks, size: 1180) == nil)
    }

    private func velvet() throws -> VialDefinition { try VialDefinition.parse(compressed: [UInt8](Self.fixture("velvet-definition.xz"))) }

    @Test func theVelvetsDefinitionIsParsed() throws {
        let v = try velvet()
        let def = v.definition
        #expect(def.name == "Ergohaven Velvet")
        #expect(def.matrix.rows == 8 && def.matrix.cols == 6)
        #expect(def.vendorProductId == 0xE126_00BE)
        #expect(VIADefinition.usbIDs(in: v.json)?.vendorID == 0xE126 && VIADefinition.usbIDs(in: v.json)?.productID == 0x00BE)
        #expect(def.customKeycodes?.count == 13)
        #expect(def.customKeycodes?.first?.name == "BT0" && def.customKeycodes?.last?.name == "EH_TXT")
        #expect(def.layouts.labels?.count == 1 && def.layouts.labels?.first?.name == "Right trackball instead of key")
        #expect(def.encoderCount == 0)
    }

    @Test func theVelvetHas46KeysAfterTheLayoutOption() throws {
        let def = try velvet().definition
        let keys = def.visibleKeys(options: [0])
        #expect(keys.count == 46)
        #expect(Set(keys.map { $0.row * 100 + $0.col }).count == 46)
        #expect(keys.allSatisfy { $0.row < 8 && $0.col < 6 })
        // The option swaps one key for the trackball.
        #expect(def.visibleKeys(options: [1]).count == 45)
    }

    @Test func theVialExtrasAreKept() throws {
        let extras = try velvet().extras
        #expect(extras.firmware == VialExtras.Firmware(name: "RMK", version: "0.2.0"))
        #expect(extras.firmwareText == "RMK 0.2.0")
        #expect(extras.manufacturer == "Ergohaven")
        #expect(extras.entropy == VialExtras.Entropy(batteryHalves: true, liveFeatures: ["time", "media"], firmwareUpdateAsset: "velvet-qube"))
        #expect(extras.settings.map(\.name) == ["Trackball", "Auto layer"])
        #expect(extras.settings.map(\.fields.count) == [13, 6])
        let fields = extras.settings[0].fields
        #expect(fields[0] == VialExtras.SettingField(title: "Trackball enabled", qsid: 334, kind: .boolean(bit: 0, layoutOption: 0)))
        #expect(fields[1].kind == .select(variants: ["Normal", "Sniper", "Scroll", "Text"]) && fields[1].qsid == 135)
        #expect(fields[4] == VialExtras.SettingField(title: "Scroll sens", qsid: 128, kind: .integer(min: 1, max: 255, width: 1)))
        if case .select(let variants) = extras.settings[1].fields[5].kind { #expect(variants.count == 6 && variants[0] == "250 ms") } else { Issue.record("not a choice") }
    }

    @Test func aDefinitionThatIsNotOneIsRefused() {
        #expect(throws: VialDefinition.Failure.notADefinition) { try VialDefinition.parse(json: Data("nope".utf8)) }
        #expect(throws: VialDefinition.Failure.notADefinition) { try VialDefinition.parse(json: Data("{\"name\":\"x\"}".utf8)) }
    }

    @Test func aSettingOfAnUnknownKindIsSkippedNotFatal() throws {
        let json = """
        {"name":"X","vendorId":"0x1","productId":"0x2","matrix":{"rows":1,"cols":1},"layouts":{"keymap":[["0,0"]]},
         "settings":[{"name":"G","fields":[{"type":"wobble","title":"?","qsid":1},{"type":"boolean","title":"B","qsid":2,"bit":3}]}]}
        """
        let v = try VialDefinition.parse(json: Data(json.utf8))
        #expect(v.extras.settings[0].fields == [VialExtras.SettingField(title: "B", qsid: 2, kind: .boolean(bit: 3, layoutOption: nil))])
        #expect(v.extras.firmware == nil && v.extras.entropy == nil)
    }

    // MARK: Keycodes, against the Velvet's real keymap

    private func keymap() throws -> VIAKeymap {
        var codes: [UInt16] = []
        for line in try String(contentsOf: Self.fixtures.appendingPathComponent("velvet-keymap.txt"), encoding: .utf8).split(separator: "\n") {
            if line.hasPrefix("layer") { continue }
            codes += line.split(separator: " ").compactMap { UInt16($0, radix: 16) }
        }
        return VIAKeymap(layers: 16, rows: 8, cols: 6, codes: codes)
    }

    @Test func theKeymapTextBecomesAKeymapThatSurvivesTheWire() throws {
        let map = try keymap()
        #expect(map.codes.count == 16 * 8 * 6)
        #expect(map.code(layer: 0, row: 3, col: 5) == 0x5221 && map.code(layer: 3, row: 0, col: 0) == 0x7C00)
        // Read the way the keyboard hands it over: 28 bytes at a time, then put back together.
        let bytes = map.bytes
        var read: [UInt8] = []
        for chunk in VIA.chunks(total: bytes.count) { read += bytes[chunk.offset..<(chunk.offset + chunk.size)] }
        #expect(VIAKeymap(layers: 16, rows: 8, cols: 6, bytes: read) == map)
    }

    @Test func everyCodeOnTheVelvetHasASensibleLabel() throws {
        let custom = (try velvet().definition.customKeycodes ?? []).map { $0.shortName ?? $0.name }
        for code in Set(try keymap().codes) {
            let label = QMKKeycode.label(code, custom: custom)
            #expect(label.kind != .unknown, "0x\(String(code, radix: 16)) has no label")
            #expect(!label.main.hasPrefix("0x") || label.kind == .none, "0x\(String(code, radix: 16)) shows as a number")
            #expect(!QMKKeycode.detail(code, custom: (try velvet().definition.customKeycodes ?? []).map { ($0.name, $0.title) }).hasPrefix("Keycode 0x"), "0x\(String(code, radix: 16)) has no description")
        }
    }

    @Test func theNumberingIsTheCurrentQMKOne() {
        #expect(QMKKeycode.label(0x5221, naming: .mac).main == "MO 1")
        #expect(QMKKeycode.label(0x5222).main == "MO 2" && QMKKeycode.label(0x5223).main == "MO 3")
        #expect(QMKKeycode.label(0x7C00).main == "Boot" && QMKKeycode.label(0x7C00).kind == .quantum)
        #expect(QMKKeycode.label(0x7E00, custom: ["BT0"]).main == "BT0" && QMKKeycode.label(0x7E00).kind == .custom)
        #expect(QMKKeycode.momentaryBase == 0x5220 && QMKKeycode.customBase == 0x7E00)
        // Shift and the key, and Alt and an arrow (the Velvet's layers 1 and 2).
        #expect(QMKKeycode.label(0x0236).main == "⇧," && QMKKeycode.label(0x0450).main == "⌥←")
        #expect(QMKKeycode.label(0x00A8).main == "Mute" && QMKKeycode.label(0x00AE).main == "Play")
        #expect(QMKKeycode.label(0x00D1).kind == .mouse)
    }

    @Test func theDefinitionsOwnKeysAppearByName() throws {
        let custom = try #require(try velvet().definition.customKeycodes)
        let names = custom.map { $0.shortName ?? $0.name }
        #expect(QMKKeycode.label(0x7E0A, custom: names).main == "Sniper mode")
        #expect(QMKKeycode.label(0x7E05, custom: names).main == "Next BT")              // "Next\nBT" on one line
        #expect(QMKKeycode.label(0x7E0C, custom: names).kind == .custom)
        let picker = QMKKeycode.groups(layers: 16, macros: 0, custom: custom.map { ($0.name, $0.shortName, $0.title) })
        let own = try #require(picker.first { $0.title == "This keyboard" })
        #expect(own.items.count == 13 && own.items[0].code == 0x7E00 && own.items[0].label == "BT0" && own.items[0].detail == "Bluetooth Channel 0")
        #expect(own.items.allSatisfy { !$0.label.contains("\n") })
        #expect(QMKKeycode.detail(0x7E0A, custom: custom.map { ($0.name, $0.title) }) == "Set trackball to sniper mode")
    }

    // MARK: Unlock

    private let hold = [Vial.UnlockKey(row: 1, col: 3), Vial.UnlockKey(row: 1, col: 4)]
    private func lockedStatus() -> Vial.UnlockStatus { Vial.UnlockStatus(unlocked: false, inProgress: false, keys: hold) }

    @Test func anUnlockGoesThroughItsStates() {
        var u = VialUnlock()
        #expect(u.phase == .idle && !u.isBusy && u.keysToHold.isEmpty)
        u.statusRead(lockedStatus())
        #expect(u.phase == .idle && u.knownKeys == hold)
        let began = u.begin()
        #expect(began)
        #expect(u.phase == .started(keys: hold) && u.isBusy && u.keysToHold == hold)
        u.startAccepted()
        #expect(u.phase == .polling(keys: hold, counter: nil) && u.progress == nil)
        u.poll(Vial.UnlockPoll(unlocked: false, inProgress: true, counter: 50), elapsed: 0.2)
        #expect(u.phase == .polling(keys: hold, counter: 50) && u.progress == 0)
        u.poll(Vial.UnlockPoll(unlocked: false, inProgress: true, counter: 25), elapsed: 1.4)
        #expect(u.progress == 0.5 && u.keysToHold == hold)
        u.poll(Vial.UnlockPoll(unlocked: true, inProgress: false, counter: 0), elapsed: 2.6)
        #expect(u.phase == .unlocked && u.isUnlocked && !u.isBusy && u.keysToHold.isEmpty)
    }

    @Test func aStatusReadOfAnUnlockedKeyboardUnlocks() {
        var u = VialUnlock()
        u.statusRead(Vial.UnlockStatus(unlocked: true, inProgress: false, keys: []))
        #expect(u.isUnlocked)
        let again = u.begin()
        #expect(!again)                                                  // nothing to start
        u.statusRead(lockedStatus())                                     // locked again, by the keyboard or from here
        #expect(u.phase == .idle && u.knownKeys == hold)
    }

    @Test func anUnlockCannotStartWithoutKnowingTheKeys() {
        var u = VialUnlock()
        let began = u.begin()
        #expect(!began)
        if case .failed = u.phase {} else { Issue.record("should have failed") }
        u.clearFailure()
        #expect(u.phase == .idle)
    }

    @Test func anUnlockCannotStartTwice() {
        var u = VialUnlock()
        u.statusRead(lockedStatus())
        let first = u.begin(), second = u.begin()
        #expect(first && !second)
    }

    @Test func theKeyboardGivingUpFailsTheUnlock() {
        var u = VialUnlock()
        u.statusRead(lockedStatus()); _ = u.begin(); u.startAccepted()
        u.poll(Vial.UnlockPoll(unlocked: false, inProgress: false, counter: 50), elapsed: 3)
        if case .failed = u.phase {} else { Issue.record("should have failed") }
        #expect(!u.isBusy && u.keysToHold.isEmpty)
        let retry = u.begin()
        #expect(retry)                                                   // and it can be tried again
    }

    @Test func theUnlockTimesOut() {
        var u = VialUnlock(timeout: 60)
        u.statusRead(lockedStatus()); _ = u.begin(); u.startAccepted()
        u.poll(Vial.UnlockPoll(unlocked: false, inProgress: true, counter: 50), elapsed: 59.8)
        #expect(u.isBusy)
        u.poll(Vial.UnlockPoll(unlocked: false, inProgress: true, counter: 50), elapsed: 60.0)
        if case .failed(let why) = u.phase { #expect(why.contains("timed out")) } else { Issue.record("should have timed out") }
        // Silence from the keyboard times out too.
        var quiet = VialUnlock(timeout: 60)
        quiet.statusRead(lockedStatus()); _ = quiet.begin(); quiet.startAccepted()
        quiet.pollLost(elapsed: 10)
        #expect(quiet.isBusy)
        quiet.pollLost(elapsed: 61)
        #expect(!quiet.isBusy)
    }

    @Test func aStartThatDoesNotGetThroughFails() {
        var u = VialUnlock()
        u.statusRead(lockedStatus()); _ = u.begin()
        u.startFailed()
        if case .failed = u.phase {} else { Issue.record("should have failed") }
    }

    @Test func cancellingAndLockingGoBackToIdle() {
        var u = VialUnlock()
        u.statusRead(lockedStatus()); _ = u.begin(); u.startAccepted()
        u.cancel()
        #expect(u.phase == .idle)
        u.statusRead(Vial.UnlockStatus(unlocked: true, inProgress: false, keys: []))
        u.locked()
        #expect(u.phase == .idle && !u.isUnlocked)
    }

    @Test func aPollOutsideAnUnlockChangesNothing() {
        var u = VialUnlock()
        u.poll(Vial.UnlockPoll(unlocked: true, inProgress: false, counter: 0), elapsed: 0)
        #expect(u.phase == .idle)
    }

    // MARK: Keys the layout options hide

    @Test func theTrackballsTapKeyIsHiddenWhenTheBallIsOnTheRight() throws {
        let def = try velvet().definition
        // With the key drawn there is nothing hidden.
        #expect(def.hiddenKeys(options: [0]).isEmpty)
        // With the ball in its place the key at row 7, column 1 is not drawn, but it is still there to set.
        let hidden = def.hiddenKeys(options: [1])
        #expect(hidden.count == 1 && hidden[0].row == 7 && hidden[0].col == 1)
        #expect(hidden[0].isTrackball && hidden[0].title == "Trackball tap" && hidden[0].group == 0 && hidden[0].choice == 0)
        #expect(!def.visibleKeys(options: [1]).contains { $0.row == 7 && $0.col == 1 })
        // Drawn or not, every matrix key of the layout is one or the other.
        #expect(def.visibleKeys(options: [1]).count + hidden.count == def.visibleKeys(options: [0]).count)
    }

    @Test func aHiddenKeyThatIsNotAboutATrackballIsNamedByItsPlace() throws {
        let json = """
        {"name":"X","vendorId":"0x1","productId":"0x2","matrix":{"rows":2,"cols":3},
         "layouts":{"labels":[["Split", "Off", "On"],"Wide shift"],"keymap":[["0,0","0,1\\n\\n\\n\\n\\n\\n\\n\\n0,1"],["1,0\\n\\n\\n\\n\\n\\n\\n\\n1,1","1,1\\n\\n\\n\\n\\n\\n\\n\\n1,0"]]}}
        """
        let def = try VIADefinition.decodeAny(Data(json.utf8))
        #expect(def.hiddenKeys(options: [0, 0]).map { "\($0.row),\($0.col)" } == ["0,1", "1,0"])
        #expect(def.hiddenKeys(options: [0, 0]).first?.title == "Row 0, column 1" && def.hiddenKeys(options: [0, 0]).first?.isTrackball == false)
        #expect(def.hiddenKeys(options: [1, 1]).map { "\($0.row),\($0.col)" } == ["1,1"])
    }

    @Test func aLinkedSettingsTitleCanSayItIsTheTrackball() throws {
        let json = """
        {"name":"X","vendorId":"0x1","productId":"0x2","matrix":{"rows":1,"cols":2},
         "layouts":{"labels":["Right side"],"keymap":[["0,0","0,1\\n\\n\\n\\n\\n\\n\\n\\n0,0"]]}}
        """
        let def = try VIADefinition.decodeAny(Data(json.utf8))
        #expect(def.hiddenKeys(options: [1]).first?.isTrackball == false)
        #expect(def.hiddenKeys(options: [1], linkedTitles: [0: "Trackball enabled"]).first?.isTrackball == true)
        #expect(def.hiddenKeys(options: [1], linkedTitles: [1: "Trackball enabled"]).first?.isTrackball == false)
    }
}
