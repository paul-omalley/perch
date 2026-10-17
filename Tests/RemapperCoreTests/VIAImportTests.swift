import Foundation
import Testing
@testable import RemapperCore

@Suite("VIA definition import")
struct VIAImportTests {
    /// A small board in the form VIA's public repository uses: a keymap, with the USB IDs as hex strings.
    private let raw = """
    {"name": "TEST BOARD", "vendorId": "0x1234", "productId": "0xABCD", "matrix": {"rows": 5, "cols": 16},
     "layouts": {"labels": [["Split", "Off", "On"]], "keymap": [
       ["0,0", "0,1", {"w": 2}, "0,2"],
       [{"x": 0.25}, "1,0", {"d": true}, "1,1"],
       [{"r": 12, "rx": 4, "ry": 2}, "2,0", "2,1"],
       ["3,0", "0,15\\n\\n\\n\\n\\n\\n\\n\\n\\ne0"],
       ["4,0\\n\\n\\n\\n\\n\\n\\n\\n0,0", "4,1\\n\\n\\n\\n\\n\\n\\n\\n0,1", "4,2\\n\\n\\n\\n\\n\\n\\n\\n0,1"]
     ]}}
    """.data(using: .utf8)!

    @Test func theRepositoryFormBecomesAKeyList() throws {
        let def = try VIADefinition.decodeAny(raw)
        #expect(def.matrix.rows == 5 && def.matrix.cols == 16)
        let keys = def.layouts.keys
        func key(_ r: Int, _ c: Int) -> VIADefinition.Key? { keys.first { $0.row == r && $0.col == c } }
        // The cursor runs along the row, a width moves the next key on, and each row is one unit down.
        #expect(key(0, 0)?.x == 0 && key(0, 0)?.y == 0)
        #expect(key(0, 2)?.x == 2 && key(0, 2)?.w == 2)
        #expect(key(1, 0)?.x == 0.25 && key(1, 0)?.y == 1)
        // Rotation is about (rx, ry); the cursor starts there, and the next row starts under it.
        #expect(key(2, 0)?.x == 4 && key(2, 0)?.y == 2 && key(2, 0)?.r == 12 && key(2, 0)?.rx == 4 && key(2, 0)?.ry == 2)
        #expect(key(2, 1)?.x == 5)
        #expect(key(3, 0)?.x == 4 && key(3, 0)?.y == 3)
    }

    @Test func aDecalIsMarkedAndAKnobKeepsItsPush() throws {
        let def = try VIADefinition.decodeAny(raw)
        #expect(def.layouts.keys.first { $0.row == 1 && $0.col == 1 }?.d == true)
        // The knob is drawn as the key it pushes as, and says which encoder it turns.
        #expect(def.layouts.keys.first { $0.row == 0 && $0.col == 15 }?.ei == 0)
        #expect(def.encoderCount == 1)
        #expect(def.layouts.keys.first { $0.row == 0 && $0.col == 0 }?.ei == nil)
    }

    @Test func layoutOptionKeysAreSeparatedFromTheBase() throws {
        let def = try VIADefinition.decodeAny(raw)
        #expect(!def.layouts.keys.contains { $0.row == 4 })
        #expect(def.visibleKeys(options: [0]).filter { $0.row == 4 }.map(\.col) == [0])
        #expect(def.visibleKeys(options: [1]).filter { $0.row == 4 }.map(\.col) == [1, 2])
    }

    @Test func hexIDsBecomeTheVendorProductID() throws {
        let ids = VIADefinition.usbIDs(in: raw)
        #expect(ids?.vendorID == 0x1234 && ids?.productID == 0xABCD)
        #expect(try VIADefinition.decodeAny(raw).vendorProductId == 0x1234_ABCD)
    }

    @Test func aDefinitionAlreadyInKeyListFormPassesThrough() throws {
        let processed = """
        {"name": "X", "vendorProductId": 1331118352, "matrix": {"rows": 1, "cols": 1},
         "layouts": {"keys": [{"row": 0, "col": 0, "x": 1, "y": 2}]}}
        """.data(using: .utf8)!
        let def = try VIADefinition.decodeAny(processed)
        #expect(def.layouts.keys.count == 1 && def.layouts.keys[0].x == 1)
        let ids = VIADefinition.usbIDs(in: processed)
        #expect(ids?.vendorID == 0x4F57 && ids?.productID == 0x4110)
    }

    @Test func somethingThatIsNotADefinitionIsRefused() {
        #expect(throws: VIADefinition.ImportError.notJSON) { try VIADefinition.decodeAny(Data("nope".utf8)) }
        #expect(throws: VIADefinition.ImportError.noLayout) { try VIADefinition.decodeAny(Data("{\"name\": \"x\"}".utf8)) }
    }

    @Test func keyboardNamesAreTidied() {
        #expect(VIADefinition.displayName(vendorID: 0x4F57, productID: 0x4110, definitionName: "QK ALICE") == "QK Alice Duo")
        #expect(VIADefinition.displayName(vendorID: 1, productID: 2, definitionName: "KEYCHRON Q1 PRO") == "Keychron Q1 Pro")
        #expect(VIADefinition.displayName(vendorID: 1, productID: 2, definitionName: "Keychron Q1 Pro") == "Keychron Q1 Pro")
        #expect(VIADefinition.displayName(vendorID: 0x3434, productID: 0x1234, definitionName: "Keychron Q1 Pro ISO Knob") == "Keychron Q1 Pro")
        #expect(VIADefinition.displayName(vendorID: 0x3434, productID: 0x08D0, definitionName: "Keychron Q13 Max ANSI Knob") == "Keychron Q13 Max")
        #expect(VIADefinition.looksUnchosen("QK ALICE") && !VIADefinition.looksUnchosen("QK Alice Duo") && !VIADefinition.looksUnchosen("My board"))
    }

    @Test func theRepositoryListIsNarrowedByName() {
        let paths = ["v3/keychron/q1/v2/ansi.json", "v3/keychron/k8/ansi.json", "v3/qwertykeys/qk65/qk65_hotswap.json",
                     "v3/cipulot/ec_alice/ec_alice.json", "README.md", "via_json/foo.json"]
        let found = VIARepository.candidates(paths: paths, names: ["Keychron Q1 Pro", "Keychron"])
        #expect(found.first == "v3/keychron/q1/v2/ansi.json")
        #expect(!found.contains("v3/qwertykeys/qk65/qk65_hotswap.json"))
        #expect(!found.contains("README.md") && !found.contains("via_json/foo.json"))
        #expect(VIARepository.candidates(paths: paths, names: ["", ""]).isEmpty)
    }

    @Test func keychronFoldersAreRankedByName() {
        let dirs = ["q13_max", "q13_pro", "q0_max", "q0_plus", "k8_pro", "v1_max", "common"]
        #expect(VIARepository.rankDirectories(dirs, names: ["Keychron Q13 Max", "Keychron"]).first == "q13_max")
        #expect(VIARepository.rankDirectories(dirs, names: ["Q0 Max"]).first == "q0_max")
        #expect(!VIARepository.rankDirectories(dirs, names: ["Q0 Max"]).contains("common"))
        #expect(VIARepository.rankDirectories(dirs, names: ["", ""]).isEmpty)
    }
}
