import Testing
import Foundation
@testable import RemapperCore

/// The frames for native key actions, and what a key with one is called. The replies are laid out as Ergohaven's published source lays them out;
/// nothing here talks to a keyboard (the stand-in is `ErgohavenSimulator`).
struct RMKFrameTests {
    private func padded(_ b: [UInt8]) -> [UInt8] { VIA.pad(b) }

    // MARK: Requests

    @Test func requestsAreBuiltTheWayTheKeyboardReadsThem() {
        #expect(Ergohaven.requestKeyAction(layer: 2, row: 3, col: 4) == padded([0x08, 0xE8, 0x03, 0x01, 2, 3, 4]))
        #expect(Ergohaven.requestKeyActionScan(from: 0x0102) == padded([0x08, 0xE8, 0x04, 0x01, 0x02, 0x01]))
        #expect(Ergohaven.requestDynamicAction(kind: .comboOutput, index: 5, field: 0) == padded([0x08, 0xE8, 0x05, 0x01, 0, 5, 0]))
        #expect(Ergohaven.requestDynamicAction(kind: .morse, index: 7, field: 3) == padded([0x08, 0xE8, 0x05, 0x01, 1, 7, 3]))
        #expect(Ergohaven.requestDynamicScan(from: 300) == padded([0x08, 0xE8, 0x06, 0x01, 0x2C, 0x01]))
        #expect(Ergohaven.requestComboLayer(index: 9) == padded([0x08, 0xE8, 0x07, 0x01, 9]))
        #expect(Ergohaven.setComboLayer(index: 9, layer: 2) == padded([0x07, 0xE8, 0x07, 0x01, 9, 1, 2]))
        #expect(Ergohaven.setComboLayer(index: 9, layer: nil) == padded([0x07, 0xE8, 0x07, 0x01, 9, 0, 0]))
    }

    @Test func aSetCarriesTheLengthAndThePayloadFromByteEight() throws {
        let action = RMK.KeyAction.single(.keyWithModifier(hid: 4, mods: .leftControl))        // 02 03 04 01
        let frame = try #require(Ergohaven.setKeyAction(layer: 1, row: 2, col: 3, action: action))
        #expect(frame == padded([0x07, 0xE8, 0x03, 0x01, 1, 2, 3, 4, 0x02, 0x03, 0x04, 0x01]))
        let dynamic = try #require(Ergohaven.setDynamicAction(kind: .morse, index: 4, field: 1, action: .single(.user(0x90))))
        #expect(dynamic == padded([0x07, 0xE8, 0x05, 0x01, 1, 4, 1, 3, 0x02, 0x13, 0x90]))
    }

    @Test func aPayloadThatDoesNotFitAFrameIsNeverBuilt() {
        let tooLong = RMK.KeyAction.raw([UInt8](repeating: 1, count: 25))
        #expect(Ergohaven.setKeyAction(layer: 0, row: 0, col: 0, action: tooLong) == nil)
        #expect(Ergohaven.setKeyAction(layer: 0, row: 0, col: 0, action: .raw([])) == nil)
        #expect(Ergohaven.setKeyAction(layer: 0, row: 0, col: 0, action: .raw([UInt8](repeating: 0, count: 24))) != nil)
        #expect(Ergohaven.setDynamicAction(kind: .comboOutput, index: 0, field: 0, action: tooLong) == nil)
        // The largest action Perch builds (a tap-hold with a long profile) is well inside it.
        let big = RMK.KeyAction.tapHold(tap: .keyWithModifier(hid: 0xE7, mods: .rightGui), hold: .layerOnWithModifier(255, .rightGui), profile: RMK.MorseProfile(raw: 0xFFFF_FFFF))
        #expect(big.bytes.count <= 24)
    }

    @Test func everyWriteIsRecognisedAsAWriteSoALockedOrReadOnlyConnectionRefusesIt() throws {
        let set = try #require(Ergohaven.setKeyAction(layer: 0, row: 0, col: 0, action: .single(.user(0x90))))
        #expect(Vial.isWrite(set) && Vial.changesConfiguration(set))
        #expect(Vial.refuses(set, whileLock: .locked) && !Vial.refuses(set, whileLock: .unlocked))
        #expect(Vial.isWrite(Ergohaven.setComboLayer(index: 0, layer: 1)))
        #expect(Vial.isWrite(try #require(Ergohaven.setDynamicAction(kind: .comboOutput, index: 0, field: 0, action: .no))))
        for read in [Ergohaven.requestKeyAction(layer: 0, row: 0, col: 0), Ergohaven.requestKeyActionScan(from: 0), Ergohaven.requestDynamicScan(from: 0),
                     Ergohaven.requestComboLayer(index: 0), Ergohaven.requestCapabilities(), Ergohaven.requestDynamicAction(kind: .morse, index: 0, field: 0)] {
            #expect(!Vial.isWrite(read))
        }
    }

    // MARK: Replies

    @Test func aGetReplyHasItsStatusLengthAndPayload() throws {
        let request = Ergohaven.requestKeyAction(layer: 0, row: 1, col: 2)
        let ok = padded([0x08, 0xE8, 0x03, 0x01, 0x00, 0x03, 0x02, 0x13, 0x90])
        let reply = try #require(Ergohaven.keyActionReply(from: ok, to: request))
        #expect(reply.status == .ok && reply.payload == [0x02, 0x13, 0x90])
        #expect(RMK.KeyAction.decode(reply.payload) == .single(.user(0x90)))
        let invalid = try #require(Ergohaven.keyActionReply(from: padded([0x08, 0xE8, 0x03, 0x01, 0x03, 0x00])))
        #expect(invalid.status == .invalidPosition && invalid.payload.isEmpty && invalid.status.problem != nil)
        // Not answers: the request itself echoed back, another sub-command, another version, a length that is not possible, too short.
        #expect(Ergohaven.keyActionReply(from: request, to: request) == nil)
        #expect(Ergohaven.keyActionReply(from: padded([0x08, 0xE8, 0x04, 0x01, 0x00, 0x03, 1, 2, 3])) == nil)
        #expect(Ergohaven.keyActionReply(from: padded([0x08, 0xE8, 0x03, 0x02, 0x00, 0x03, 1, 2, 3])) == nil)
        #expect(Ergohaven.keyActionReply(from: padded([0x08, 0xE8, 0x03, 0x01, 0x00, 25, 1, 2, 3])) == nil)
        #expect(Ergohaven.keyActionReply(from: padded([0x08, 0xE8, 0x03, 0x01, 0x00, 0x00])) == nil)
        #expect(Ergohaven.keyActionReply(from: [0x08, 0xE8, 0x03]) == nil)
        #expect(Ergohaven.keyActionReply(from: padded([0xFF, 0xE8, 0x03, 0x01, 0x00, 0x03, 1, 2, 3])) == nil)
    }

    @Test func aSetReplyIsItsStatusAndMayAnswerWithEitherCommandByte() throws {
        let request = try #require(Ergohaven.setKeyAction(layer: 0, row: 0, col: 0, action: .single(.user(0x90))))
        #expect(Ergohaven.setReply(from: padded([0x07, 0xE8, 0x03, 0x01, 0x00]), to: request) == .ok)
        #expect(Ergohaven.setReply(from: padded([0x08, 0xE8, 0x03, 0x01, 0x04]), to: request) == .invalidPayload)
        #expect(Ergohaven.setReply(from: request, to: request) == nil)                 // an echo is no answer
        #expect(Ergohaven.setReply(from: padded([0x07, 0xE8, 0x05, 0x01, 0x00]), to: request) == nil)
        #expect(Ergohaven.setReply(from: padded([0x07, 0xE8, 0x05, 0x01, 0x00]), sub: Ergohaven.Sub.dynamicAction) == .ok)
        #expect(Ergohaven.Status(9) == .other(9) && Ergohaven.Status(9).problem != nil && Ergohaven.Status.ok.problem == nil)
    }

    @Test func aScanStepWorksForBothScans() {
        let found = padded([0x08, 0xE8, 0x06, 0x01, 0x00, 0x2C, 0x01, 0x03, 0x02, 0x13, 0x90])
        #expect(Ergohaven.scanStep(from: found, sub: Ergohaven.Sub.scanDynamicActions) == .found(index: 300, payload: [0x02, 0x13, 0x90]))
        #expect(Ergohaven.scanStep(from: found, sub: Ergohaven.Sub.scanKeyActions) == nil)
        #expect(Ergohaven.scanStep(from: padded([0x08, 0xE8, 0x06, 0x01, 0x01]), sub: Ergohaven.Sub.scanDynamicActions) == .finished)
        #expect(Ergohaven.scanStep(from: padded([0x08, 0xE8, 0x06, 0x01, 0x00, 0x01, 0x00, 0x00]), sub: Ergohaven.Sub.scanDynamicActions) == nil)
    }

    @Test func comboLayerRepliesMustEchoTheirIndex() throws {
        let some = padded([0x08, 0xE8, 0x07, 0x01, 0x00, 0x01, 0x02, 0x09])
        #expect(Ergohaven.comboLayerReply(from: some, index: 9) == Ergohaven.ComboLayerReply(status: .ok, layer: 2, index: 9))
        #expect(Ergohaven.comboLayerReply(from: some, index: 8) == nil)
        let none = padded([0x08, 0xE8, 0x07, 0x01, 0x00, 0x00, 0x00, 0x09])
        #expect(Ergohaven.comboLayerReply(from: none, index: 9)?.layer == nil && Ergohaven.comboLayerReply(from: none, index: 9)?.status == .ok)
        #expect(Ergohaven.comboLayerReply(from: padded([0x08, 0xE8, 0x07, 0x01, 0x00, 0x05, 0x00, 0x09]), index: 9) == nil)       // an invalid marker
        #expect(Ergohaven.comboLayerReply(from: padded([0x08, 0xE8, 0x07, 0x01, 0x03, 0x00, 0x00, 0x09]), index: 9)?.status == .invalidPosition)
    }

    @Test func aFlatDynamicIndexIsAComboOrAMorseField() {
        #expect(Ergohaven.dynamicTarget(ofFlatIndex: 0, comboCount: 32) == .comboOutput(index: 0))
        #expect(Ergohaven.dynamicTarget(ofFlatIndex: 31, comboCount: 32) == .comboOutput(index: 31))
        #expect(Ergohaven.dynamicTarget(ofFlatIndex: 32, comboCount: 32) == .morse(index: 0, field: .tap))
        #expect(Ergohaven.dynamicTarget(ofFlatIndex: 32 + 4 * 5 + 3, comboCount: 32) == .morse(index: 5, field: .tapHold))
        #expect(Ergohaven.dynamicTarget(ofFlatIndex: -1, comboCount: 32) == nil)
    }

    // MARK: What the keyboard can take

    @Test func capabilityBitsGateWhatCanBeWritten() {
        let universal = RMK.KeyAction.single(.user(0x90)), russian = RMK.KeyAction.single(.user(0xB1)), control = RMK.KeyAction.single(.user(0x82))
        let repeatKey = RMK.KeyAction.single(.special(1)), graveEscape = RMK.KeyAction.single(.special(0)), morse = RMK.KeyAction.morse(3)
        let tapHold = RMK.KeyAction.tapHold(tap: .user(0xB0), hold: .modifier(.leftShift), profile: RMK.MorseProfile())
        let plain = RMK.KeyAction.single(.keyWithModifier(hid: 4, mods: .leftControl))
        #expect(Ergohaven.Capabilities.required(for: universal) == [.keyActions, .universalSymbols])
        #expect(Ergohaven.Capabilities.required(for: control) == [.keyActions, .universalSymbols])
        #expect(Ergohaven.Capabilities.required(for: russian) == [.keyActions, .russianLetters])
        #expect(Ergohaven.Capabilities.required(for: repeatKey) == [.keyActions, .repeatKey])
        #expect(Ergohaven.Capabilities.required(for: morse) == [.keyActions, .morse])
        #expect(Ergohaven.Capabilities.required(for: tapHold) == [.keyActions, .russianLetters])
        #expect(Ergohaven.Capabilities.required(for: plain) == [.keyActions] && Ergohaven.Capabilities.required(for: graveEscape) == [.keyActions])
        let velvet = Ergohaven.Capabilities(rawValue: 0x00FF)
        for a in [universal, russian, control, repeatKey, morse, tapHold, plain, graveEscape] { #expect(velvet.allows(a)) }
        let basic: Ergohaven.Capabilities = [.keyActions, .universalSymbols]
        #expect(basic.allows(universal) && basic.allows(plain) && !basic.allows(russian) && !basic.allows(repeatKey) && !basic.allows(morse) && !basic.allows(tapHold))
        #expect(!Ergohaven.Capabilities([]).allows(plain))
    }

    // MARK: A whole exchange, against the stand-in

    private func exchange(_ board: ErgohavenSimulator) -> ([UInt8]) -> [UInt8]? { { board.respond($0) } }
    /// The answer to a request, or the test stops.
    private func answer(_ board: ErgohavenSimulator, _ request: [UInt8]) throws -> [UInt8] { try #require(board.respond(request)) }

    @Test func aKeyIsWrittenReadBackAndFoundByTheScan() throws {
        let board = ErgohavenSimulator()
        let ask = exchange(board)
        let action = RMK.KeyAction.single(.user(0x90))
        let set = try #require(Ergohaven.setKeyAction(layer: 2, row: 3, col: 4, action: action))
        #expect(Ergohaven.setReply(from: try answer(board, set), to: set) == .ok)
        let get = Ergohaven.requestKeyAction(layer: 2, row: 3, col: 4)
        let back = try #require(Ergohaven.keyActionReply(from: try answer(board, get), to: get))
        #expect(RMK.KeyAction.decode(back.payload) == action)
        let found = Ergohaven.scanKeyActions(rows: 8, cols: 6, ask: ask)
        #expect(found.count == 1 && found[0].layer == 2 && found[0].row == 3 && found[0].col == 4 && RMK.KeyAction.decode(found[0].payload) == action)
        // A position with nothing native says so, and a position that is not on the keyboard is refused.
        let none = try #require(Ergohaven.keyActionReply(from: try answer(board, Ergohaven.requestKeyAction(layer: 0, row: 0, col: 0))))
        #expect(none.status == .end)
        #expect(Ergohaven.keyActionReply(from: try answer(board, Ergohaven.requestKeyAction(layer: 99, row: 0, col: 0)))?.status == .invalidPosition)
    }

    @Test func aLockedKeyboardTakesNoWrite() throws {
        let board = ErgohavenSimulator(locked: true)
        let set = try #require(Ergohaven.setKeyAction(layer: 0, row: 0, col: 0, action: .single(.user(0x90))))
        #expect(board.respond(set) == nil && board.natives.isEmpty && board.writes.isEmpty)
        #expect(board.respond(Ergohaven.requestCapabilities()) != nil)                 // reads still work
        // The unlock itself is allowed through (and it is what the person asked for).
        _ = board.respond(Vial.startUnlock()); _ = board.respond(Vial.requestUnlockPoll()); _ = board.respond(Vial.requestUnlockPoll())
        #expect(!board.locked && board.respond(set) != nil && board.natives.count == 1)
    }

    @Test func aPlainCodeWrittenOverANativeKeyTakesItsPlace() throws {
        let board = ErgohavenSimulator()
        let set = try #require(Ergohaven.setKeyAction(layer: 0, row: 1, col: 1, action: .single(.user(0x91))))
        _ = board.respond(set)
        #expect(board.natives.count == 1)
        _ = board.respond(VIA.setKeycode(layer: 0, row: 1, col: 1, code: 0x0004))
        #expect(board.natives.isEmpty && board.codes[board.flat(layer: 0, row: 1, col: 1)] == 0x0004)
    }

    @Test func dynamicActionsAreWrittenReadAndScannedWithComboFirst() throws {
        let board = ErgohavenSimulator()
        let ask = exchange(board)
        let combo = try #require(Ergohaven.setDynamicAction(kind: .comboOutput, index: 3, field: 0, action: .single(.user(0x93))))
        let morse = try #require(Ergohaven.setDynamicAction(kind: .morse, index: 2, field: 2, action: .single(.special(1))))
        #expect(Ergohaven.setReply(from: try answer(board, combo), sub: Ergohaven.Sub.dynamicAction, to: combo) == .ok)
        #expect(Ergohaven.setReply(from: try answer(board, morse), sub: Ergohaven.Sub.dynamicAction, to: morse) == .ok)
        let found = Ergohaven.scanDynamicActions(ask: ask)
        #expect(found.map(\.index) == [3, 32 + 2 * 4 + 2])
        #expect(found.map { Ergohaven.dynamicTarget(ofFlatIndex: $0.index, comboCount: 32) } == [.comboOutput(index: 3), .morse(index: 2, field: .doubleTap)])
        let get = Ergohaven.requestDynamicAction(kind: .morse, index: 2, field: 2)
        let back = try #require(Ergohaven.dynamicActionReply(from: try answer(board, get), to: get))
        #expect(RMK.KeyAction.decode(back.payload) == .single(.special(1)))
        // A keyboard without the bit refuses the field.
        let plain = ErgohavenSimulator(capabilities: [.keyActions])
        #expect(Ergohaven.dynamicActionReply(from: try answer(plain, get))?.status == .invalidPosition)
    }

    @Test func comboLayersAreSetAndClearedAndReadBack() throws {
        let board = ErgohavenSimulator()
        _ = board.respond(Ergohaven.setComboLayer(index: 4, layer: 2))
        #expect(Ergohaven.comboLayerReply(from: try answer(board, Ergohaven.requestComboLayer(index: 4)), index: 4)?.layer == 2)
        _ = board.respond(Ergohaven.setComboLayer(index: 4, layer: nil))
        let cleared = Ergohaven.comboLayerReply(from: try answer(board, Ergohaven.requestComboLayer(index: 4)), index: 4)
        #expect(cleared?.layer == nil && cleared?.status == .ok)
        // Without the combo-layer bit the request is echoed back, which is no answer.
        let without = ErgohavenSimulator(capabilities: [.keyActions])
        #expect(Ergohaven.comboLayerReply(from: try answer(without, Ergohaven.requestComboLayer(index: 4)), index: 4) == nil)
    }

    // MARK: Backups and snapshots

    private func state(natives: [NativeActionBackup]?) -> KeyboardState {
        KeyboardState(vendorID: 0xE126, productID: 0x00BE, protocolVersion: 9, layers: 2, rows: 2, cols: 2, codes: [4, 5, 6, 7, 8, 9, 10, 11], nativeActions: natives)
    }

    @Test func nativeActionsSurviveABackupRoundTripAndKeepTheirBytes() throws {
        let natives = NativeActionBackup.list([(1, 0, 1, [0x02, 0x13, 0x90]), (0, 1, 0, [0x05, 0x04]), (0, 0, 0, [0x09, 0x01])])      // the last one Perch cannot read
        #expect(natives.map(\.position.layer) == [0, 0, 1] && natives[0].hex == "0901")
        let original = state(natives: natives)
        let data = try JSONEncoder().encode(original)
        let again = try JSONDecoder().decode(KeyboardState.self, from: data)
        #expect(again == original && again.nativeActions?[0].payload == [0x09, 0x01] && again.nativeActions?[0].action == .raw([0x09, 0x01]))
        #expect(again.nativeActions?[1].action == .morse(4) && again.nativeActions?[2].action == .single(.user(0x90)))
        // The sync form carries them too.
        let sync = KeyboardSyncState(name: "Velvet", state: original)
        #expect(sync.state().nativeActions == natives)
    }

    @Test func aBackupWithoutNativeActionsStillLoadsAndKeepsNoneAndAnEmptyListMeansNone() throws {
        let plain = state(natives: nil)
        let json = String(data: try JSONEncoder().encode(plain), encoding: .utf8) ?? ""
        #expect(!json.contains("nativeActions"))                                        // nothing new appears for a board with none to give
        let old = try JSONDecoder().decode(KeyboardState.self, from: Data(json.utf8))
        #expect(old.nativeActions == nil && old == plain)
        let none = state(natives: [])
        let back = try JSONDecoder().decode(KeyboardState.self, from: try JSONEncoder().encode(none))
        #expect(back.nativeActions == [] && back != plain)
    }

    @Test func aBadHexStringIsNotAPayload() {
        #expect(NativeActionBackup(layer: 0, row: 0, col: 0, hex: "0").payload == nil)
        #expect(NativeActionBackup(layer: 0, row: 0, col: 0, hex: "zz").payload == nil)
        #expect(NativeActionBackup(layer: 0, row: 0, col: 0, hex: "zz").action == .raw([]))
    }

    @Test func theSnapshotDiffNamesNativeChanges() {
        let before = state(natives: [NativeActionBackup(layer: 0, row: 1, col: 0, payload: RMK.KeyAction.single(.user(0x90)).bytes)])
        let after = state(natives: [NativeActionBackup(layer: 0, row: 1, col: 0, payload: RMK.KeyAction.single(.special(1)).bytes),
                                    NativeActionBackup(layer: 1, row: 0, col: 1, payload: RMK.KeyAction.morse(2).bytes)])
        let changes = SnapshotDiff.between(DeviceSnapshot(deviceID: "k", deviceName: "k", reason: .manual, keyboard: before),
                                           DeviceSnapshot(deviceID: "k", deviceName: "k", reason: .manual, keyboard: after))
        let texts = changes.filter { $0.area == "Native actions" }.map(\.text)
        #expect(texts.count == 2)
        #expect(texts[0] == "Layer 0, row 1, column 0: Universal: . → Repeat key")
        #expect(texts[1] == "Layer 1, row 0, column 1: a normal key → Tap dance 2")
        // No list on one side means "not known", so nothing is claimed.
        #expect(SnapshotDiff.between(DeviceSnapshot(deviceID: "k", deviceName: "k", reason: .manual, keyboard: state(natives: nil)),
                                     DeviceSnapshot(deviceID: "k", deviceName: "k", reason: .manual, keyboard: after)).allSatisfy { $0.area != "Native actions" })
    }
}
