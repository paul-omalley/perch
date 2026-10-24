import Testing
import Foundation
@testable import RemapperCore

/// RMK native key actions, checked against the real postcard bytes made by tools/rmkvec from Ergohaven's rmk-types (docs/fixtures/rmk).
/// No keyboard is touched.
struct RMKActionTests {
    static let golden: [(name: String, bytes: [UInt8])] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/fixtures/rmk/keyaction-golden.tsv")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            return (String(parts[0]), hexBytes(String(parts[1])))
        }
    }()

    static func hexBytes(_ s: String) -> [UInt8] {
        var out: [UInt8] = [], i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2); out.append(UInt8(s[i..<j], radix: 16) ?? 0); i = j }
        return out
    }

    // MARK: The golden file

    @Test func goldenFileIsThereAndBig() {
        #expect(Self.golden.count >= 500)
        #expect(Self.golden.first?.name == "No" && Self.golden.first?.bytes == [0])
        #expect(Set(Self.golden.map(\.name)).count == Self.golden.count)          // every case once
    }

    @Test func everyGoldenVectorDecodesToItsNameAndEncodesBackToItsBytes() {
        var failures: [String] = []
        for (name, bytes) in Self.golden {
            let action = RMK.KeyAction.decode(bytes)
            if action.isRaw { failures.append("raw: \(name)"); continue }
            if RMK.rustName(action) != name { failures.append("name: \(name) came out as \(RMK.rustName(action))") }
            if action.bytes != bytes { failures.append("bytes: \(name)") }
        }
        #expect(failures.isEmpty, "\(failures.prefix(10))")
    }

    @Test func theFirstTwelveVectorsAreTheOriginalOnes() throws {
        let originals: [(String, [UInt8])] = [
            ("No", [0x00]), ("Transparent", [0x01]), ("Single(Key(Hid(A)))", [0x02, 0x01, 0x00, 0x04]), ("Single(LayerOn(1))", [0x02, 0x04, 0x01]),
            ("Single(LayerToggle(2))", [0x02, 0x07, 0x02]), ("Single(TriggerMacro(3))", [0x02, 0x0C, 0x03]), ("Single(Special(Repeat))", [0x02, 0x12, 0x01]),
            ("Single(Special(GraveEscape))", [0x02, 0x12, 0x00]), ("Single(User(5))", [0x02, 0x13, 0x05]), ("Tap(Key(Hid(B)))", [0x03, 0x01, 0x00, 0x05]),
            ("Morse(4)", [0x05, 0x04]), ("Single(KeyWithModifier(A, LCtrl))", [0x02, 0x03, 0x04, 0x01]),
        ]
        for (i, (name, bytes)) in originals.enumerated() {
            #expect(Self.golden[i].name == name && Self.golden[i].bytes == bytes)
        }
    }

    @Test func everyKeyCodeFamilyIsCovered() {
        let names = Set(Self.golden.map(\.name))
        for entry in RMK.hidTable { #expect(names.contains("Single(Key(Hid(\(entry.name))))"), "\(entry.name)") }
        for entry in RMK.consumerTable { #expect(names.contains("Single(Key(Consumer(\(entry.name))))"), "\(entry.name)") }
        for entry in RMK.systemTable { #expect(names.contains("Single(Key(SystemControl(\(entry.name))))"), "\(entry.name)") }
        for name in RMK.lightTable { #expect(names.contains("Single(Light(\(name)))"), "\(name)") }
        for name in RMK.keyboardActionTable { #expect(names.contains("Single(KeyboardControl(\(name)))"), "\(name)") }
        for name in RMK.specialTable { #expect(names.contains("Single(Special(\(name)))"), "\(name)") }
    }

    @Test func everyActionVariantAppearsInTheGoldenFile() {
        let prefixes = ["No", "Key(", "Modifier(", "KeyWithModifier(", "LayerOn(", "LayerOnWithModifier(", "LayerOff(", "LayerToggle(", "DefaultLayer(",
                        "LayerToggleOnly(", "TriLayerLower", "TriLayerUpper", "TriggerMacro(", "OneShotLayer(", "OneShotModifier(", "OneShotKey(", "Light(",
                        "KeyboardControl(", "Special(", "User(", "PersistentDefaultLayer("]
        for p in prefixes { #expect(Self.golden.contains { $0.name.hasPrefix("Single(" + p) }, "\(p)") }
        #expect(Self.golden.contains { $0.name.hasPrefix("Tap(") } && Self.golden.contains { $0.name.hasPrefix("TapHold(") } && Self.golden.contains { $0.name.hasPrefix("Morse(") })
    }

    // MARK: Postcard details

    @Test func postcardWritesEnumsByPositionAndIntegersAsVarints() throws {
        // Mouse keys are written by their position in the list (0xC3), not their HID number (0xCD): a two-byte varint.
        let mouseUp = try #require(Self.golden.first { $0.name == "Single(Key(Hid(MouseUp)))" })
        #expect(mouseUp.bytes == [0x02, 0x01, 0x00, 0xC3, 0x01])
        #expect(RMK.hidTable[0xC3].name == "MouseUp" && RMK.hidTable[0xC3].value == 0xCD)
        // A profile is a u32 varint: a hold of 200 ms is `c8 01`.
        let hold = try #require(Self.golden.first { $0.name.hasPrefix("TapHold(Key(Hid(A)), Modifier(LCtrl), P(uni=-,flow=-,mode=-,hold=200") })
        #expect(Array(hold.bytes.suffix(2)) == [0xC8, 0x01])
        #expect(RMK.KeyAction.decode([0x05, 0x04]) == .morse(4))
        #expect(RMK.KeyAction.decode([0x02, 0x04, 0x01]) == .single(.layerOn(1)))
        #expect(RMK.KeyAction.decode([0x02, 0x03, 0x04, 0x01]) == .single(.keyWithModifier(hid: 4, mods: .leftControl)))
    }

    @Test func aPayloadThatCannotBeReadExactlyIsKeptAsItIs() {
        let unknownVariant: [UInt8] = [0x09, 0x01, 0x02]
        let truncated: [UInt8] = [0x02, 0x04]
        let trailing: [UInt8] = [0x00, 0x00]
        let unknownAction: [UInt8] = [0x02, 0x7F, 0x01]
        let longVarint: [UInt8] = [0x02, 0x01, 0x00, 0x84, 0x00]          // 4 written the long way: would not encode back the same
        let overflow: [UInt8] = [0x04, 0x01, 0x00, 0x04, 0x02, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F]
        let badFamily: [UInt8] = [0x02, 0x01, 0x03, 0x00]
        for bytes in [unknownVariant, truncated, trailing, unknownAction, longVarint, overflow, badFamily, []] {
            let action = RMK.KeyAction.decode(bytes)
            #expect(action == .raw(bytes), "\(bytes)")
            #expect(action.bytes == bytes)
        }
    }

    @Test func aKeyThisTableHasNotMetSurvivesALookupAndARoundTrip() {
        let bytes: [UInt8] = [0x02, 0x01, 0x00, 0xE8, 0x07]                // hid key at position 1000
        let action = RMK.KeyAction.decode(bytes)
        #expect(action == .single(.key(.hid(1000))) && action.bytes == bytes)
        #expect(action.label().main == "Key #1000")
    }

    @Test func profileFieldsPackAndUnpack() {
        var p = RMK.MorseProfile()
        #expect(p.isDefault && p.mode == nil && p.holdTimeout == nil)
        p.mode = .permissiveHold; p.holdTimeout = 250; p.gapTimeout = 120; p.unilateralTap = true; p.flowTap = false
        #expect(p.mode == .permissiveHold && p.holdTimeout == 250 && p.gapTimeout == 120 && p.unilateralTap == true && p.flowTap == false)
        p.holdTimeout = 99999
        #expect(p.holdTimeout == 8191)
        p.mode = nil; p.flowTap = nil
        #expect(p.mode == nil && p.flowTap == nil && p.gapTimeout == 120)
        #expect(RMK.MorseProfile(raw: 0x8000_0000).mode == .holdOnOtherPress && RMK.MorseProfile(raw: 0xC000_0000).mode == .normal)
    }

    @Test func modifierSetsConvertToPerchsAndBack() {
        #expect(RMK.Mods([.leftControl, .leftShift]).perch == QMKKeycode.Mods([.control, .shift]))
        #expect(RMK.Mods.rightAlt.perch == QMKKeycode.Mods([.alt, .right]))
        #expect(RMK.Mods([.leftControl, .rightShift]).perch == nil)
        #expect(RMK.Mods(perch: QMKKeycode.Mods([.gui, .right])) == .rightGui)
        #expect(RMK.Mods(perch: QMKKeycode.Mods([.control, .alt])) == [.leftControl, .leftAlt])
        #expect(RMK.Mods([.leftControl, .rightShift]).text(.windows) == "Ctrl+RShift")
    }
}
