import Foundation
import Testing
@testable import RemapperCore

@Suite("Key tester")
struct KeyTesterTests {
    // MARK: Matrix

    @Test func theMatrixQuestionIsAReadOfVIAsKeyboardValue() {
        #expect(SwitchMatrix.request(firstRow: 0) == VIA.pad([0x02, 0x03, 0]))
        #expect(SwitchMatrix.request(firstRow: 4) == VIA.pad([0x02, 0x03, 4]))
        #expect(!Vial.isWrite(SwitchMatrix.request(firstRow: 0)))                  // the first read changes nothing
        #expect(!Vial.changesConfiguration(SwitchMatrix.request(firstRow: 0)))
        #expect(SwitchMatrix.request(firstRow: 0)[0] == VIA.Command.getKeyboardValue && SwitchMatrix.request(firstRow: 0)[0] != VIA.Command.setKeyboardValue)
    }

    @Test func rowsAreAsWideAsTheirColumnsNeedAndPacketsHoldTwentyEightBytes() {
        #expect(SwitchMatrix.rowWidth(cols: 6) == 1 && SwitchMatrix.rowWidth(cols: 8) == 1 && SwitchMatrix.rowWidth(cols: 9) == 2)
        #expect(SwitchMatrix.rowWidth(cols: 16) == 2 && SwitchMatrix.rowWidth(cols: 17) == 3 && SwitchMatrix.rowWidth(cols: 32) == 4 && SwitchMatrix.rowWidth(cols: 33) == nil)
        #expect(SwitchMatrix.rowsPerPacket(cols: 6) == 28 && SwitchMatrix.rowsPerPacket(cols: 16) == 14 && SwitchMatrix.rowsPerPacket(cols: 24) == 9)
        #expect(SwitchMatrix.firstRows(rows: 8, cols: 6) == [0])                      // the Velvet: one question
        #expect(SwitchMatrix.firstRows(rows: 40, cols: 6) == [0, 28])
        #expect(SwitchMatrix.firstRows(rows: 5, cols: 16) == [0])
        #expect(SwitchMatrix.firstRows(rows: 30, cols: 16) == [0, 14, 28])
    }

    @Test func aRowIsReadMostSignificantByteFirstWithBitNBeingColumnN() throws {
        // The Velvet: 8 rows of 6 columns, one byte each. Row 1 has columns 3 and 4 down (the unlock keys), row 7 column 1.
        let reply = VIA.pad([0x02, 0x03, 0x00, 0, 0b0001_1000, 0, 0, 0, 0, 0, 0b0000_0010])
        let rows = try #require(SwitchMatrix.rows(from: reply, firstRow: 0, totalRows: 8, cols: 6))
        #expect(rows == [0, 0b11000, 0, 0, 0, 0, 0, 0b10])
        #expect(SwitchMatrix.pressed(rows: rows, cols: 6) == [MatrixKey(row: 1, col: 3), MatrixKey(row: 1, col: 4), MatrixKey(row: 7, col: 1)])
        // Two bytes a row: high byte first.
        let wide = VIA.pad([0x02, 0x03, 0x00, 0x01, 0x80, 0x00, 0x01])
        let wideRows = try #require(SwitchMatrix.rows(from: wide, firstRow: 0, totalRows: 2, cols: 16))
        #expect(wideRows == [0x0180, 0x0001])
        #expect(SwitchMatrix.pressed(rows: wideRows, cols: 16) == [MatrixKey(row: 0, col: 7), MatrixKey(row: 0, col: 8), MatrixKey(row: 1, col: 0)])
    }

    @Test func bitsPastTheColumnsAreIgnoredAndOtherRepliesAreNotAnswers() throws {
        let noisy = VIA.pad([0x02, 0x03, 0x00, 0xFF])
        #expect(SwitchMatrix.rows(from: noisy, firstRow: 0, totalRows: 1, cols: 6) == [0b11_1111])
        // The layout options reply shares the command byte but not the value id.
        #expect(SwitchMatrix.rows(from: VIA.pad([0x02, 0x02, 0, 0, 0, 1]), firstRow: 0, totalRows: 1, cols: 6) == nil)
        #expect(!SwitchMatrix.isReply(VIA.pad([0x02, 0x02])) && SwitchMatrix.isReply(VIA.pad([0x02, 0x03])))
        #expect(SwitchMatrix.rows(from: [0x02, 0x03, 0], firstRow: 0, totalRows: 4, cols: 6) == nil)         // too short
        #expect(SwitchMatrix.rows(from: noisy, firstRow: 0, totalRows: 1, cols: 40) == nil)
        // The last question may cover fewer rows than a packet holds.
        let last = VIA.pad([0x02, 0x03, 0x1C, 1, 2, 3, 4])
        #expect(SwitchMatrix.rows(from: last, firstRow: 28, totalRows: 30, cols: 6)?.count == 2)
    }

    @Test func theTesterKeepsKeysLitOnceTheyHaveBeenDown() {
        var state = MatrixTesterState()
        #expect(!state.answered && state.downCount == 0)
        let a = MatrixKey(row: 0, col: 0), b = MatrixKey(row: 1, col: 3), c = MatrixKey(row: 7, col: 1)
        state.update(down: [])
        #expect(state.answered && state.seen.isEmpty)                         // a first read with nothing pressed changes nothing
        state.update(down: [a, b])
        #expect(state.downCount == 2 && state.seen == [a, b] && state.mostDown == 2)
        state.update(down: [c])
        #expect(state.down == [c] && state.seen == [a, b, c] && state.mostDown == 2)
        state.reset()
        #expect(state.down.isEmpty && state.seen.isEmpty && state.mostDown == 0)
    }

    // MARK: Operating system keys

    @Test func pressesAreLoggedWithTheirDownAndUpTimes() {
        var s = KeyTestSession()
        s.down(keyCode: 0, name: "A", at: 1.0)
        #expect(s.held == [0: "A"] && s.log.count == 1 && s.log[0].upAt == nil)
        s.up(keyCode: 0, at: 1.12)
        #expect(s.held.isEmpty && s.log[0].heldFor.map { abs($0 - 0.12) < 1e-9 } == true && s.presses == 1)
    }

    @Test func rolloverIsTheMostKeysHeldAtOnce() {
        var s = KeyTestSession()
        for (i, code) in [0, 1, 2, 3].enumerated() { s.down(keyCode: code, name: "k\(code)", at: Double(i) * 0.1) }
        #expect(s.held.count == 4 && s.mostHeld == 4)
        s.up(keyCode: 0, at: 1); s.up(keyCode: 1, at: 1.1)
        s.down(keyCode: 5, name: "k5", at: 1.2)
        #expect(s.held.count == 3 && s.mostHeld == 4)
        // A second down for a key that is already down is not another press.
        s.down(keyCode: 5, name: "k5", at: 1.3)
        #expect(s.presses == 5 && s.held.count == 3)
    }

    @Test func aKeyThatComesDownAgainAtOnceIsChatter() {
        var s = KeyTestSession()
        s.down(keyCode: 4, name: "H", at: 10.000); s.up(keyCode: 4, at: 10.060)
        s.down(keyCode: 4, name: "H", at: 10.072)                            // 12 ms after the up
        #expect(s.chatter.count == 1 && s.chatter[0].keyCode == 4 && abs(s.chatter[0].gapMilliseconds - 12) < 0.001)
        s.up(keyCode: 4, at: 10.130)
        s.down(keyCode: 4, name: "H", at: 10.300)                            // a real second press, 170 ms later
        #expect(s.chatter.count == 1)
        // A different key is not chatter, and the limit can be set.
        s.up(keyCode: 4, at: 10.35); s.down(keyCode: 5, name: "G", at: 10.36)
        #expect(s.chatter.count == 1)
        var strict = KeyTestSession(chatterLimit: 0.005)
        strict.down(keyCode: 1, name: "S", at: 0); strict.up(keyCode: 1, at: 0.05); strict.down(keyCode: 1, name: "S", at: 0.06)
        #expect(strict.chatter.isEmpty)
    }

    @Test func theRepeatDelayAndRateAreMeasuredFromAHeldKey() throws {
        var s = KeyTestSession()
        s.down(keyCode: 0, name: "A", at: 5.0)
        s.down(keyCode: 0, name: "A", at: 5.5, isRepeat: true)               // first repeat after 0.5 s
        for i in 1...4 { s.down(keyCode: 0, name: "A", at: 5.5 + Double(i) * 0.05, isRepeat: true) }
        let delay = try #require(s.repeatDelay), interval = try #require(s.repeatInterval), rate = try #require(s.repeatRate)
        #expect(abs(delay - 0.5) < 1e-9)
        #expect(abs(interval - 0.05) < 1e-9 && abs(rate - 20) < 1e-6)
        #expect(s.log[0].repeats == 5 && s.presses == 1)
        // A repeat for a key that was never seen going down is ignored.
        s.down(keyCode: 9, name: "?", at: 6, isRepeat: true)
        #expect(s.log.count == 1)
    }

    @Test func clearingForgetsEverything() {
        var s = KeyTestSession()
        s.down(keyCode: 0, name: "A", at: 0); s.down(keyCode: 0, name: "A", at: 0.4, isRepeat: true); s.up(keyCode: 0, at: 0.5); s.down(keyCode: 0, name: "A", at: 0.51)
        #expect(!s.log.isEmpty && !s.chatter.isEmpty)
        s.clear()
        #expect(s == KeyTestSession() && s.log.isEmpty && s.held.isEmpty && s.mostHeld == 0 && s.repeatDelay == nil && s.chatter.isEmpty)
    }

    @Test func theLogIsCapped() {
        var s = KeyTestSession()
        for i in 0..<(KeyTestSession.logLimit + 30) { s.down(keyCode: i % 50, name: "k", at: Double(i)); s.up(keyCode: i % 50, at: Double(i) + 0.5) }
        #expect(s.log.count == KeyTestSession.logLimit && s.presses == KeyTestSession.logLimit + 30)
    }
}
