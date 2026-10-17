import Foundation
import Testing
@testable import RemapperCore

@Suite("VIA keycode names")
struct VIAKeycodeNameTests {
    @Test func plainKeysUseVIAsNames() {
        #expect(VIAKeycodeNames.name(for: 0x0004) == "KC_A")
        #expect(VIAKeycodeNames.name(for: 0x0000) == "KC_NO")
        #expect(VIAKeycodeNames.name(for: 0x0001) == "KC_TRNS")
        #expect(VIAKeycodeNames.name(for: 0x00A8) == "KC_MUTE")
        #expect(VIAKeycodeNames.name(for: 0x00E1) == "KC_LSFT")
    }

    @Test func layerMacroAndKeyboardCodesAreWrittenWithTheirNumber() {
        #expect(VIAKeycodeNames.name(for: 0x5221) == "MO(1)")
        #expect(VIAKeycodeNames.name(for: 0x5203) == "TO(3)")
        #expect(VIAKeycodeNames.name(for: 0x5262) == "TG(2)")
        #expect(VIAKeycodeNames.name(for: 0x7703) == "MACRO(3)")
        #expect(VIAKeycodeNames.name(for: 0x7E0B) == "CUSTOM(11)")
    }

    @Test func compositeCodesFollowVIAsForms() {
        #expect(VIAKeycodeNames.name(for: 0x4104) == "LT(1,KC_A)")
        #expect(VIAKeycodeNames.name(for: 0x0204) == "S(KC_A)")
        #expect(VIAKeycodeNames.name(for: 0x0104) == "C(KC_A)")
        #expect(VIAKeycodeNames.name(for: 0x0F04) == "HYPR(KC_A)")
        #expect(VIAKeycodeNames.name(for: 0x0304) == "C(S(KC_A))")
        #expect(VIAKeycodeNames.name(for: 0x2104) == "MT(MOD_LCTL,KC_A)")
        #expect(VIAKeycodeNames.name(for: 0x2304) == "MT(MOD_LCTL | MOD_LSFT,KC_A)")
        #expect(VIAKeycodeNames.name(for: 0x52A2) == "OSM(MOD_LSFT)")
    }

    @Test func anUnnamedCodeIsWrittenAsHex() {
        #expect(VIAKeycodeNames.name(for: 0x7C73) == "0x7c73")        // Caps Word: newer than VIA's tables
        #expect(VIAKeycodeNames.name(for: 0x5701) == "0x5701")
        #expect(VIAKeycodeNames.code(for: "0x5701") == 0x5701)
    }

    @Test func namesReadBackToTheirCodes() {
        #expect(VIAKeycodeNames.code(for: "KC_A") == 0x04)
        #expect(VIAKeycodeNames.code(for: "kc_a") == 0x04)
        #expect(VIAKeycodeNames.code(for: "MO(1)") == 0x5221)
        #expect(VIAKeycodeNames.code(for: "LT(1, KC_A)") == 0x4104)
        #expect(VIAKeycodeNames.code(for: "LCTL(KC_A)") == 0x0104)
        #expect(VIAKeycodeNames.code(for: "MT(MOD_LCTL | MOD_LSFT, KC_A)") == 0x2304)
        #expect(VIAKeycodeNames.code(for: "KC_TILD") == 0x0235)         // an old name: S(KC_GRV)
        #expect(VIAKeycodeNames.code(for: "NOT_A_KEY") == nil)
        #expect(VIAKeycodeNames.code(for: "MO(99)") == nil)
        #expect(VIAKeycodeNames.code(for: "") == nil)
    }

    @Test func protocol13RenamesTheLightingKeys() {
        #expect(VIAKeycodeNames.name(for: 0x7820, protocolVersion: 12) == "RGB_TOG")
        #expect(VIAKeycodeNames.name(for: 0x7820, protocolVersion: 13) == "UG_TOGG")
        #expect(VIAKeycodeNames.code(for: "UG_TOGG") == 0x7820)
        #expect(VIAKeycodeNames.code(for: "RGB_TOG") == 0x7820)
    }

    /// Saving and loading must never change a key, whatever it is.
    @Test func everyCodeSurvivesAWriteAndRead() {
        for version in [12, 13] {
            var failures: [String] = []
            for raw in 0...0xFFFF {
                let code = UInt16(raw)
                let name = VIAKeycodeNames.name(for: code, protocolVersion: version)
                if VIAKeycodeNames.code(for: name) != code { failures.append("\(String(code, radix: 16)) -> \(name)") }
            }
            #expect(failures.isEmpty, "protocol \(version): \(failures.prefix(8))")
        }
    }
}

@Suite("VIA macro text")
struct VIAMacroTextTests {
    @Test func aMacroBecomesVIAsExpression() {
        let actions: [MacroAction] = [.text("hi "), .tap(0x28), .down(0xE1), .tap(0x04), .up(0xE1), .delay(250)]
        #expect(VIAMacroText.expression(for: actions) == "hi {KC_ENT}{+KC_LSFT}{KC_A}{-KC_LSFT}{250}")
    }

    @Test func anExpressionBecomesActions() {
        #expect(VIAMacroText.actions(from: "hi {KC_ENT}{+KC_LSFT}{KC_A}{-KC_LSFT}{250}")
                == [.text("hi "), .tap(0x28), .down(0xE1), .tap(0x04), .up(0xE1), .delay(250)])
    }

    @Test func aChordPressesInOrderAndReleasesInReverse() {
        #expect(VIAMacroText.actions(from: "{KC_LCTL,KC_C}") == [.down(0xE0), .down(0x06), .up(0x06), .up(0xE0)])
    }

    @Test func bracesInTextAreEscaped() {
        #expect(VIAMacroText.expression(for: [.text("a{b")]) == "a\\{b")
        #expect(VIAMacroText.actions(from: "a\\{b") == [.text("a{b")])
    }

    @Test func somethingUnreadableIsRefused() {
        #expect(VIAMacroText.actions(from: "{NOT_A_KEY}") == nil)
        #expect(VIAMacroText.actions(from: "{KC_A") == nil)
        #expect(VIAMacroText.actions(from: "caf\u{e9}") == nil)
        #expect(VIAMacroText.expression(for: [.raw([1, 9])]) == nil)
    }

    @Test func textSurvivesTheRoundTrip() {
        let actions: [MacroAction] = [.text("Hello, {world}!\tTab\nLine"), .delay(30), .tap(0x2B)]
        let text = VIAMacroText.expression(for: actions)!
        #expect(VIAMacroText.actions(from: text) == actions)
    }
}

@Suite("VIA saved layouts")
struct VIALayoutFileTests {
    private let map = VIAKeymap(layers: 2, rows: 2, cols: 3, codes: [0x04, 0x05, 0x06, 0x07, 0x5221, 0x00, 0x01, 0x4104, 0x7E00, 0x7701, 0x0204, 0x0000])

    private func file(macros: [[MacroAction]]? = [[.text("ab")], []], encoders: VIALayoutFile.EncoderMap = [[(0xA9, 0xAA), (0x04, 0x05)]]) throws -> VIALayoutFile {
        try VIALayoutFile(name: "Test Board", vendorID: 0x3434, productID: 0x08D0, keymap: map, macros: macros, encoders: encoders, protocolVersion: 12)
    }

    @Test func aLayoutRoundTripsThroughItsText() throws {
        let original = try file()
        let text = original.text(columns: 3)
        let read = try VIALayoutFile.read(Data(text.utf8))
        #expect(read == original)
        #expect(read.layers[0] == ["KC_A", "KC_B", "KC_C", "KC_D", "MO(1)", "KC_NO"])
        #expect(read.vendorProductId == 0x3434_08D0)
        #expect(read.macros == ["ab", ""])
        #expect(read.encoders == [[["KC_VOLU", "KC_VOLD"], ["KC_A", "KC_B"]]])
    }

    @Test func resolvingGivesBackTheOriginalKeys() throws {
        let read = try VIALayoutFile.read(Data(try file().text(columns: 3).utf8))
        let resolved = try read.resolve(vendorID: 0x3434, productID: 0x08D0, current: VIAKeymap(layers: 2, rows: 2, cols: 3),
                                        macroCount: 2, encoderCount: 1, includeMacros: true)
        #expect(resolved.keymap == map)
        #expect(resolved.macros == [[.text("ab")], []])
        #expect(resolved.encoders?.first?.map { [$0.ccw, $0.cw] } == [[0xA9, 0xAA], [0x04, 0x05]])
    }

    @Test func macrosAreLeftAloneUnlessAskedFor() throws {
        let resolved = try file().resolve(vendorID: 0x3434, productID: 0x08D0, current: VIAKeymap(layers: 2, rows: 2, cols: 3),
                                          macroCount: 2, encoderCount: 1, includeMacros: false)
        #expect(resolved.macros == nil)
    }

    @Test func aFileForAnotherKeyboardIsRefused() throws {
        #expect(throws: VIALayoutFile.Failure.differentKeyboard("Test Board")) {
            try file().resolve(vendorID: 0x4F57, productID: 0x4110, current: VIAKeymap(layers: 2, rows: 2, cols: 3), macroCount: 2, encoderCount: 1, includeMacros: true)
        }
    }

    @Test func theShapeMustMatchTheKeyboard() throws {
        let f = try file()
        #expect(throws: VIALayoutFile.Failure.layerCount(file: 2, keyboard: 4)) {
            try f.resolve(vendorID: 0x3434, productID: 0x08D0, current: VIAKeymap(layers: 4, rows: 2, cols: 3), macroCount: 2, encoderCount: 1, includeMacros: true)
        }
        #expect(throws: VIALayoutFile.Failure.keyCount(layer: 0, file: 6, keyboard: 8)) {
            try f.resolve(vendorID: 0x3434, productID: 0x08D0, current: VIAKeymap(layers: 2, rows: 2, cols: 4), macroCount: 2, encoderCount: 1, includeMacros: true)
        }
        #expect(throws: VIALayoutFile.Failure.macroCount(file: 2, keyboard: 16)) {
            try f.resolve(vendorID: 0x3434, productID: 0x08D0, current: VIAKeymap(layers: 2, rows: 2, cols: 3), macroCount: 16, encoderCount: 1, includeMacros: true)
        }
    }

    @Test func unknownKeysAreReportedAndNothingIsApplied() throws {
        var f = try file()
        f.layers[1][2] = "KC_MADE_UP"
        #expect(throws: VIALayoutFile.Failure.unknownKeycodes(["KC_MADE_UP"])) {
            try f.resolve(vendorID: 0x3434, productID: 0x08D0, current: VIAKeymap(layers: 2, rows: 2, cols: 3), macroCount: 2, encoderCount: 1, includeMacros: true)
        }
    }

    @Test func aMacroPerchCannotWriteAsTextStopsTheExport() {
        #expect(throws: VIALayoutFile.Failure.macroUnstorable(0)) {
            try VIALayoutFile(name: "x", vendorID: 1, productID: 2, keymap: map, macros: [[.raw([1, 9])]], encoders: [], protocolVersion: 12)
        }
    }

    @Test func somethingThatIsNotALayoutIsRefused() {
        #expect(throws: VIALayoutFile.Failure.notALayout) { try VIALayoutFile.read(Data("nope".utf8)) }
        #expect(throws: VIALayoutFile.Failure.notALayout) { try VIALayoutFile.read(Data("{\"name\": \"x\"}".utf8)) }
    }

    /// The structure VIA's own app writes, as seen in its save-load source.
    @Test func aFileInVIAsOwnShapeIsRead() throws {
        let json = """
        {"name": "Q1", "vendorProductId": 875823360, "macros": ["{KC_A}"], "layers": [["KC_A", "MO(1)"]], "encoders": [[["KC_VOLD", "KC_VOLU"]]]}
        """
        let f = try VIALayoutFile.read(Data(json.utf8))
        let r = try f.resolve(vendorID: 0x3434, productID: 0x0100, current: VIAKeymap(layers: 1, rows: 1, cols: 2), macroCount: 1, encoderCount: 1, includeMacros: true)
        #expect(r.keymap.codes == [0x04, 0x5221])
        #expect(r.macros == [[.tap(0x04)]])
        #expect(r.encoders?.first?.first.map { [$0.ccw, $0.cw] } == [0xAA, 0xA9])
    }
}
