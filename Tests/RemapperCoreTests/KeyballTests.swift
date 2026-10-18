import Foundation
import Testing
@testable import RemapperCore

/// The Keyball61 (Yowkees, USB 5957:0100): a split QMK board with a trackball that speaks VIA, supported through its
/// bundled definition. Nothing here touches a real keyboard.
@Suite("Keyball61")
struct KeyballTests {
    private static let definitionURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/KeyboardDefs/5957-0100.json")

    private func load() throws -> VIADefinition { try VIADefinition.decodeAny(Data(contentsOf: Self.definitionURL)) }

    @Test func theBundledDefinitionLoads() throws {
        let def = try load()
        #expect(def.name == "Keyball61")
        #expect(def.vendorProductId == 0x5957_0100)
        let ids = VIADefinition.usbIDs(in: try Data(contentsOf: Self.definitionURL))
        #expect(ids?.vendorID == 0x5957 && ids?.productID == 0x0100)
        #expect(def.matrix.rows == 10 && def.matrix.cols == 8)
        #expect(def.encoderCount == 0)
    }

    @Test func oneLayoutOptionOffersFourBallChoices() throws {
        let def = try load()
        #expect(def.layouts.labels?.count == 1)
        #expect(def.layouts.labels?[0].name == "Ball availability")
        #expect(def.layouts.labels?[0].choices == ["None", "Right", "Left", "Dual"])
        #expect(def.optionChoiceCounts == [4])
        // Two bits, so the value on the board is the choice itself.
        #expect(def.packOptions([2]) == 2 && def.selectedOptions(from: 3) == [3])
    }

    @Test func everyOptionDrawsEachMatrixPositionAtMostOnce() throws {
        let def = try load()
        for choice in 0..<4 {
            let keys = def.visibleKeys(options: [choice])
            let positions = keys.map { "\($0.row),\($0.col)" }
            #expect(Set(positions).count == positions.count, "choice \(choice) draws a position twice")
            #expect(keys.allSatisfy { (0..<10).contains($0.row) && (0..<8).contains($0.col) })
            #expect(!keys.contains { $0.d == true })
        }
    }

    @Test func eachOptionHasTheRightNumberOfKeys() throws {
        let def = try load()
        // 58 keys are always there. A half that has no ball adds the three keys the ball would sit over (a ball on one
        // side gives the 61 keys of the Keyball61's name; no ball is 64, and a ball on each half is 58).
        #expect(def.layouts.keys.count == 58)
        #expect((0..<4).map { def.visibleKeys(options: [$0]).count } == [64, 61, 61, 58])
        // An option the board has never heard of draws the first choice, as for any board.
        #expect(def.visibleKeys(options: []).count == def.visibleKeys(options: [0]).count)
    }

    @Test func theKeysThatSwapWithTheBallLeaveTheOtherHalfAlone() throws {
        let def = try load()
        func rows(_ choice: Int) -> Set<Int> { Set(def.visibleKeys(options: [choice]).map(\.row)) }
        func has(_ choice: Int, _ r: Int, _ c: Int) -> Bool { def.visibleKeys(options: [choice]).contains { $0.row == r && $0.col == c } }
        // Row 4 and row 9 are each half's bottom row, which the ball changes; the main rows never change.
        for choice in 0..<4 { for r in [0, 1, 2, 3, 5, 6, 7, 8] { #expect(rows(choice).contains(r)) } }
        // Ball on the right (1): the right half loses the bottom keys the ball sits over; the left keeps its own.
        #expect(has(0, 4, 4) && has(0, 9, 4))
        #expect(has(1, 4, 4) && !has(1, 9, 4))
        #expect(!has(2, 4, 4) && has(2, 9, 4))
        #expect(!has(3, 4, 4) && !has(3, 9, 4))
    }

    @Test func theRotatedThumbKeysSitWhereTheirRotationPutsThem() throws {
        let def = try load()
        let keys = def.visibleKeys(options: [0])
        func key(_ r: Int, _ c: Int) -> VIADefinition.Key? { keys.first { $0.row == r && $0.col == c } }
        // The four thumb keys are tilted about their own pivots; the pivot is where the key's cursor starts.
        let rotated = [(4, 6), (4, 7), (9, 7), (9, 6)].compactMap { key($0.0, $0.1) }
        #expect(rotated.count == 4)
        #expect(rotated.map(\.r) == [10, 20, -20, -10])
        #expect(Set(rotated.map(\.rx)).count == 4)
        // A tilted key's corners are not square to the grid, and its centre is not its unrotated centre.
        for k in rotated {
            let c = k.corners
            #expect(abs(c[0].x - c[3].x) > 0.05)
            #expect(k.center != CGPoint(x: k.x + k.w / 2, y: k.y + k.h / 2))
        }
        // Left thumb keys tilt one way and right thumb keys the other, and the halves mirror each other.
        let left = [key(4, 6)!, key(4, 7)!], right = [key(9, 6)!, key(9, 7)!]
        #expect(left.allSatisfy { $0.center.x < 8 } && right.allSatisfy { $0.center.x > 8 })
    }

    @Test func unmatrixedOptionKeysAreNotDrawnOrConfused() throws {
        // The firmware's file lists a blank key ("\\n\\n\\n0,2") for some choices; with no matrix position it is skipped.
        let def = try load()
        let all = def.layouts.keys + (def.layouts.optionKeys?.values.flatMap { $0.values.flatMap { $0 } } ?? [])
        #expect(all.allSatisfy { (0..<10).contains($0.row) && (0..<8).contains($0.col) })
    }

    @Test func theKeymapBufferIsReadInWholeChunks() {
        // 4 layers of the 10 x 8 matrix at 2 bytes a key: 640 bytes, 28 at a time.
        for layers in [1, 4, 8, 10] {
            let total = layers * 10 * 8 * 2
            let chunks = VIA.chunks(total: total)
            #expect(chunks.reduce(0) { $0 + $1.size } == total)
            #expect(chunks.first?.offset == 0)
            for (a, b) in zip(chunks, chunks.dropFirst()) { #expect(b.offset == a.offset + a.size) }
            #expect(chunks.allSatisfy { $0.size <= VIA.maxChunk && $0.size > 0 })
            // The offset the keyboard is asked for fits the protocol's two bytes.
            #expect(chunks.allSatisfy { $0.offset <= 0xFFFF })
        }
        // Every matrix position of every layer has its own place in the buffer, last one included.
        var map = VIAKeymap(layers: 4, rows: 10, cols: 8)
        map.set(0x7E01, layer: 3, row: 9, col: 7)
        #expect(map.byteCount == 640)
        let bytes = map.bytes
        #expect(bytes.suffix(2) == [0x7E, 0x01])
        #expect(VIAKeymap(layers: 4, rows: 10, cols: 8, bytes: bytes) == map)
        #expect(VIAKeymap(layers: 4, rows: 10, cols: 8, bytes: Array(bytes.dropLast())) == nil)
    }

    @Test func theSixteenKeyballKeycodesAreNamed() throws {
        let def = try load()
        let expected = ["KBC_RST", "KBC_SAVE", "CPI_I100", "CPI_D100", "CPI_I1K", "CPI_D1K", "SCRL_TO", "SCRL_MO",
                        "SCRL_DVI", "SCRL_DVD", "AML_TO", "AML_I50", "AML_D50", "SSNP_VRT", "SSNP_HOR", "SSNP_FRE"]
        let custom = try #require(def.customKeycodes)
        #expect(custom.map(\.name) == expected)
        #expect(custom.allSatisfy { ($0.shortName ?? "").count >= 4 && ($0.title ?? "").hasPrefix("[\($0.name)]") })
        #expect(Set(custom.compactMap(\.shortName)).count == 16)
        // The key cap shows the short name, the picker lists each with its code, and the inspector says what it does.
        let shorts = custom.map { $0.shortName ?? $0.name }
        for (i, name) in expected.enumerated() {
            let code = UInt16(0x7E00 + i)
            #expect(QMKKeycode.label(code, custom: shorts).main == shorts[i])
            #expect(QMKKeycode.detail(code, custom: custom.map { ($0.name, $0.title) }).hasPrefix("[\(name)]"))
        }
        let groups = QMKKeycode.groups(layers: 4, macros: 0, custom: custom.map { ($0.name, $0.shortName, $0.title) })
        let picker = try #require(groups.first { $0.title == "This keyboard" })
        #expect(picker.items.map(\.code) == (0..<16).map { UInt16(0x7E00 + $0) })
        #expect(picker.items.map(\.label) == shorts)
    }

    @Test func resetAndSaveAreDescribedAsKeyballSettingsNotDangers() throws {
        let custom = try #require(try load().customKeycodes)
        let reset = try #require(custom.first { $0.name == "KBC_RST" }?.title)
        #expect(reset.contains("CPI") && reset.contains("scroll divider") && reset.contains("automatic mouse layer"))
        #expect(!reset.lowercased().contains("erase") && !reset.lowercased().contains("bootloader"))
        // They are the keyboard's own keys, not the QMK special functions (Boot, Reboot, Debug, Clear EEPROM) the picker
        // keeps under Advanced.
        #expect(QMKKeycode.label(0x7E00).kind == .custom && QMKKeycode.label(0x7E01).kind == .custom)
        let advanced = QMKKeycode.groups(layers: 4, macros: 0, custom: custom.map { ($0.name, $0.shortName, $0.title) }).first { $0.title == "Advanced" }
        #expect(advanced?.items.contains { (0x7E00...0x7E0F).contains($0.code) } == false)
    }

    @Test func savedLayoutsNameKeyballCodesOnlyForTheKeyball() throws {
        let def = try load()
        let names = def.customNamesForLayouts(vendorID: 0x5957, productID: 0x0100)
        #expect(names.count == 16 && names[0] == "KBC_RST")
        #expect(VIAKeycodeNames.name(for: 0x7E00, custom: names) == "KBC_RST")
        #expect(VIAKeycodeNames.name(for: 0x7E0F, custom: names) == "SSNP_FRE")
        #expect(VIAKeycodeNames.code(for: "CPI_I100", custom: names) == 0x7E02)
        // Every code still survives a write and a read.
        for i in 0..<16 { let c = UInt16(0x7E00 + i); #expect(VIAKeycodeNames.code(for: VIAKeycodeNames.name(for: c, custom: names), custom: names) == c) }
        // Other boards, and any call without names, keep CUSTOM(n).
        #expect(def.customNamesForLayouts(vendorID: 0x4F57, productID: 0x4110).isEmpty)
        #expect(VIAKeycodeNames.name(for: 0x7E00) == "CUSTOM(0)")
        #expect(VIAKeycodeNames.name(for: 0x7E0B, custom: []) == "CUSTOM(11)")
        #expect(VIAKeycodeNames.code(for: "KBC_RST") == nil)
        #expect(VIAKeycodeNames.code(for: "CUSTOM(1)", custom: names) == 0x7E01)
        // A code beyond the names given is still CUSTOM(n).
        #expect(VIAKeycodeNames.name(for: 0x7E20, custom: names) == "CUSTOM(32)")
    }

    @Test func theKnownNameAndKindAreRight() {
        #expect(VIADefinition.displayName(vendorID: 0x5957, productID: 0x0100, definitionName: "Keyball61") == "Keyball61")
        #expect(VIADefinition.displayName(vendorID: 0x5957, productID: 0x0100, definitionName: "KEYBALL61") == "Keyball61")
        #expect(VIADefinition.displayName(vendorID: 0x4F57, productID: 0x4110, definitionName: "QK ALICE") == "QK Alice Duo")
        #expect(DeviceKind.keyboard(vendorID: 0x5957, productID: 0x0100).rawValue == "kbd-5957-0100")
        #expect(DeviceKind.keyboard(vendorID: 0x5957, productID: 0x0100).isKeyboard)
        // Its trackball is a mouse with the same IDs, and a different kind.
        #expect(DeviceKind.custom(vendorID: 0x5957, productID: 0x0100).rawValue == "usb-5957-0100")
        #expect(!DeviceKind.custom(vendorID: 0x5957, productID: 0x0100).isKeyboard)
        #expect(DeviceKind.keyboard(vendorID: 0x5957, productID: 0x0100) != DeviceKind.custom(vendorID: 0x5957, productID: 0x0100))
    }

    @Test func onlyTheKeyballIsSplitWithATrackball() {
        #expect(VIADefinition.hasPointingDevice(vendorID: 0x5957, productID: 0x0100))
        #expect(VIADefinition.isSplit(vendorID: 0x5957, productID: 0x0100))
        #expect(!VIADefinition.hasPointingDevice(vendorID: 0x4F57, productID: 0x4110))
        #expect(!VIADefinition.isSplit(vendorID: 0x4F57, productID: 0x4110))
        #expect(!VIADefinition.hasPointingDevice(vendorID: 0x3434, productID: 0x08D0))
    }

    @Test func aFirmwareRepositoryFileWithDefaultAlignmentKeepsItsOptions() throws {
        // Option and knob labels sit in the fourth and fifth slots when the file keeps the default text alignment.
        let raw = """
        {"name": "T", "vendorId": "0x1", "productId": "0x2", "matrix": {"rows": 2, "cols": 2},
         "layouts": {"labels": [["Opt", "A", "B"]], "keymap": [
           ["0,0", "0,1\\n\\n\\n\\ne0"], ["1,0\\n\\n\\n0,0", "1,1\\n\\n\\n0,1", "\\n\\n\\n0,1"]]}}
        """.data(using: .utf8)!
        let def = try VIADefinition.decodeAny(raw)
        #expect(def.layouts.keys.map { "\($0.row),\($0.col)" } == ["0,0", "0,1"])
        #expect(def.layouts.keys.last?.ei == 0)
        #expect(def.visibleKeys(options: [0]).map { "\($0.row),\($0.col)" } == ["0,0", "0,1", "1,0"])
        #expect(def.visibleKeys(options: [1]).map { "\($0.row),\($0.col)" } == ["0,0", "0,1", "1,1"])
    }
}
