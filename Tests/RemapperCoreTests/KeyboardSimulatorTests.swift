import Testing
@testable import RemapperCore

/// The demo keyboard's stand-in (`ErgohavenSimulator`) also answers the questions the keyboard pages ask beyond keys and native actions (Task 15a): the
/// macro memory, Vial's QMK settings, the keyboard's own menu values (lighting and the like) and the switch matrix. The pictures and the accessibility
/// check drive the real `KeyboardBoard` against it, so what it answers is checked here with the same request and reply code Perch uses on a real keyboard.
@Suite struct KeyboardSimulatorTests {
    private func answer(_ sim: ErgohavenSimulator, _ request: [UInt8]) throws -> [UInt8] { try #require(sim.respond(request)) }

    @Test func theProtocolVersionIsTheOneSet() throws {
        let sim = ErgohavenSimulator()
        #expect(VIA.protocolVersion(from: try answer(sim, VIA.requestProtocolVersion())) == 9)        // as before
        sim.protocolVersion = 12
        #expect(VIA.protocolVersion(from: try answer(sim, VIA.requestProtocolVersion())) == 12)
    }

    @Test func anUnlockTakesAsManyPollsAsAskedAndEveryRequestIsLogged() throws {
        let sim = ErgohavenSimulator(locked: true)
        sim.unlockPollsNeeded = 3
        _ = try answer(sim, Vial.startUnlock())
        for _ in 0..<2 { _ = try answer(sim, Vial.requestUnlockPoll()); #expect(sim.locked) }
        _ = try answer(sim, Vial.requestUnlockPoll())
        #expect(!sim.locked)
        #expect(sim.requests.count == 4 && sim.requests.first == Vial.startUnlock())
    }

    @Test func keychronSettingChangesAreAcceptedOnlyWhenAsked() throws {
        let sim = ErgohavenSimulator()
        let set = Keychron.setDebounce(type: 1, milliseconds: 22)
        #expect(sim.respond(set) == nil)
        sim.acceptsKeychronSettings = true
        #expect(Keychron.accepted(try answer(sim, set), sub: Keychron.setDebounceSub))
    }

    @Test func aKeyboardWithNoMacroMemorySaysSoAsBefore() throws {
        let sim = ErgohavenSimulator()
        #expect(VIA.macroCount(from: try answer(sim, VIA.requestMacroCount())) == 0)
        #expect(VIA.macroBufferSize(from: try answer(sim, VIA.requestMacroBufferSize())) == 0)
    }

    @Test func macroMemoryIsReadInChunksAndDecodesToTheMacrosPutThere() throws {
        let sim = ErgohavenSimulator()
        let macros: [[MacroAction]] = [[.text("Hello")], [.tap(0x04), .delay(100), .tap(0x05)], [], []]
        sim.setMacros(macros, bufferSize: 256)
        #expect(VIA.macroCount(from: try answer(sim, VIA.requestMacroCount())) == 4)
        #expect(VIA.macroBufferSize(from: try answer(sim, VIA.requestMacroBufferSize())) == 256)
        var read: [UInt8] = []
        for chunk in VIA.chunks(total: 256) {
            let reply = try answer(sim, VIA.requestMacroBuffer(offset: chunk.offset, size: chunk.size))
            read += try #require(VIA.bufferData(from: reply, size: chunk.size))
        }
        #expect(read.count == 256)
        #expect(VIAMacros.decode(read, count: 4) == macros)
    }

    @Test func aMacroWriteChangesTheMemoryAndIsRecordedAsAWrite() throws {
        let sim = ErgohavenSimulator()
        sim.setMacros([[], []], bufferSize: 64)
        let bytes = try #require(VIAMacros.buffer(for: [[.text("ok")], []], bufferSize: 64))
        for chunk in VIA.chunks(total: bytes.count) {
            _ = try answer(sim, VIA.writeMacroBuffer(offset: chunk.offset, data: Array(bytes[chunk.offset..<(chunk.offset + chunk.size)])))
        }
        #expect(sim.macroBuffer == bytes)
        #expect(VIAMacros.decode(sim.macroBuffer, count: 2) == [[.text("ok")], []])
        #expect(sim.writes.contains { $0.first == VIA.Command.macroSetBuffer })
    }

    @Test func aVialSettingIsReadAndWrittenLittleEndian() throws {
        let sim = ErgohavenSimulator()
        sim.settings[128] = 300
        let reply = try #require(Vial.setting(from: try answer(sim, Vial.requestSetting(qsid: 128))))
        #expect(reply.isOK && reply.value(width: 2) == 300)
        let write = Vial.setSetting(qsid: 128, value: 1234, width: 2)
        #expect(Vial.settingWriteAccepted(reply: try answer(sim, write), request: write))
        #expect(sim.settings[128] == 1234)
        #expect(sim.writes.last == write)
    }

    @Test func aSettingTheKeyboardDoesNotHaveIsNotReadAsAValue() throws {
        let sim = ErgohavenSimulator()
        let reply = try #require(Vial.setting(from: try answer(sim, Vial.requestSetting(qsid: 7))))
        #expect(!reply.isOK && reply.value(width: 1) == nil)
    }

    @Test func theSettingsQueryListsTheIdsAfterTheOneAsked() throws {
        let sim = ErgohavenSimulator()
        #expect(Vial.settingsQuery(from: try answer(sim, Vial.requestSettingsQuery(after: 0)), request: Vial.requestSettingsQuery(after: 0)) == [])
        sim.advertisedSettings = [2, 7, 18, 19]
        let request = Vial.requestSettingsQuery(after: 7)
        #expect(Vial.settingsQuery(from: try answer(sim, request), request: request) == [18, 19])
        let all = Vial.requestSettingsQuery(after: 0)
        #expect(Vial.settingsQuery(from: try answer(sim, all), request: all) == [2, 7, 18, 19])
    }

    @Test func aMenuValueIsReadBackAsWritten() throws {
        let sim = ErgohavenSimulator()
        let address = VIAMenu.Address(name: "id_qmk_rgblight_brightness", channel: 21, ids: [1])
        #expect(VIA.menuValueBytes(from: try answer(sim, VIA.requestMenuValue(address)), address: address, size: 1) == [0])
        sim.menuValues[[21, 1]] = [180]
        #expect(VIA.menuValueBytes(from: try answer(sim, VIA.requestMenuValue(address)), address: address, size: 1) == [180])
        _ = try answer(sim, VIA.setMenuValue(address, data: [42]))
        #expect(VIA.menuValueBytes(from: try answer(sim, VIA.requestMenuValue(address)), address: address, size: 1) == [42])
        #expect(sim.writes.last?.first == VIA.Command.customSet)
    }

    @Test func theSwitchMatrixSaysWhichKeysAreDown() throws {
        let sim = ErgohavenSimulator(layers: 1, rows: 8, cols: 6)
        sim.pressed = [MatrixKey(row: 0, col: 0), MatrixKey(row: 3, col: 5), MatrixKey(row: 7, col: 2)]
        var rows: [UInt32] = []
        for first in SwitchMatrix.firstRows(rows: 8, cols: 6) {
            let reply = try answer(sim, SwitchMatrix.request(firstRow: first))
            #expect(SwitchMatrix.isReply(reply))
            rows += try #require(SwitchMatrix.rows(from: reply, firstRow: first, totalRows: 8, cols: 6))
        }
        #expect(SwitchMatrix.pressed(rows: rows, cols: 6) == sim.pressed)
    }

    @Test func aWideMatrixIsAnsweredTwoBytesARow() throws {
        let sim = ErgohavenSimulator(layers: 1, rows: 5, cols: 16)
        sim.pressed = [MatrixKey(row: 4, col: 15), MatrixKey(row: 1, col: 8)]
        var rows: [UInt32] = []
        for first in SwitchMatrix.firstRows(rows: 5, cols: 16) {
            rows += try #require(SwitchMatrix.rows(from: try answer(sim, SwitchMatrix.request(firstRow: first)), firstRow: first, totalRows: 5, cols: 16))
        }
        #expect(SwitchMatrix.pressed(rows: rows, cols: 16) == sim.pressed)
    }

    @Test func theLayoutOptionsValueIsStillAnsweredWithTheStoredOptions() throws {
        let sim = ErgohavenSimulator()
        sim.layoutOptions = 0x01
        #expect(VIA.layoutOptions(from: try answer(sim, VIA.requestLayoutOptions())) == 1)
        // Setting them, as `KeyboardBoard.setLayoutOptions` does, is read back and recorded as a write.
        _ = try answer(sim, VIA.pad([VIA.Command.setKeyboardValue, VIA.KeyboardValue.layoutOptions, 0, 0, 0, 2]))
        #expect(sim.layoutOptions == 2)
        #expect(VIA.layoutOptions(from: try answer(sim, VIA.requestLayoutOptions())) == 2)
        #expect(sim.writes.last?.first == VIA.Command.setKeyboardValue)
    }
}
