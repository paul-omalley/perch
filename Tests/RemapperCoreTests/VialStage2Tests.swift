import Foundation
import Testing
@testable import RemapperCore

private func padded(_ bytes: [UInt8], fill: UInt8 = 0) -> [UInt8] { bytes + [UInt8](repeating: fill, count: max(0, 32 - bytes.count)) }

/// Vial settings, dynamic entries and the Ergohaven extras. Recorded replies and the Velvet's own definition; no keyboard is touched.
@Suite("Vial settings, dynamic entries and Ergohaven")
struct VialStage2Tests {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/fixtures/vial")

    private func velvet() throws -> VialDefinition {
        try VialDefinition.parse(compressed: [UInt8](Data(contentsOf: Self.fixtures.appendingPathComponent("velvet-definition.xz"))))
    }

    // MARK: QMK settings

    @Test func aSettingIsWrittenLittleEndianAtItsWidth() {
        #expect(Vial.setSetting(qsid: 121, value: 4, width: 1) == VIA.pad([0xFE, 0x0B, 121, 0, 4]))
        #expect(Vial.setSetting(qsid: 324, value: 0x1234, width: 2) == VIA.pad([0xFE, 0x0B, 0x44, 0x01, 0x34, 0x12]))
        #expect(Vial.setSetting(qsid: 1, value: 0x01020304, width: 4) == VIA.pad([0xFE, 0x0B, 1, 0, 4, 3, 2, 1]))
        #expect(Vial.setSetting(qsid: 1, value: 0x1FF, width: 1) == VIA.pad([0xFE, 0x0B, 1, 0, 0xFF]))        // only the bytes asked for
        #expect(Vial.isWrite(Vial.setSetting(qsid: 1, value: 1, width: 1)) && Vial.changesConfiguration(Vial.setSetting(qsid: 1, value: 1, width: 1)))
    }

    @Test func aSettingWriteIsAcceptedByStatusOrByEcho() {
        let request = Vial.setSetting(qsid: 121, value: 4, width: 1)
        #expect(Vial.settingWriteAccepted(reply: padded([0]), request: request))                         // Vial: status 0
        #expect(Vial.settingWriteAccepted(reply: request, request: request))                             // RMK's own settings echo the request
        #expect(!Vial.settingWriteAccepted(reply: padded([1]), request: request))
        #expect(!Vial.settingWriteAccepted(reply: [], request: request))
        #expect(!Vial.settingWriteAccepted(reply: padded([0xFE, 0x0B, 121, 0, 5]), request: request))   // an echo of something else
    }

    @Test func theVelvetsFieldsAreReadFromItsRealValues() throws {
        let extras = try velvet().extras
        // The values the Velvet answered (qsid to stored number).
        let stored: [Int: UInt32] = [121: 4, 135: 0, 131: 0, 128: 8, 127: 4, 129: 16, 143: 4, 324: 1]
        func field(_ title: String) throws -> VialExtras.SettingField { try #require(extras.settings.flatMap(\.fields).first { $0.title == title }) }
        #expect(VialSettingsModel.value(of: try field("Ball DPI"), raw: stored[121]!) == .choice(4))
        #expect(try field("Ball DPI").kind == .select(variants: (1...16).map { String($0 * 200) }))
        #expect(VialSettingsModel.value(of: try field("Mode"), raw: stored[135]!) == .choice(0))
        #expect(VialSettingsModel.value(of: try field("Scroll sens"), raw: stored[128]!) == .number(8))
        #expect(VialSettingsModel.value(of: try field("Sniper sens"), raw: stored[127]!) == .number(4))
        #expect(VialSettingsModel.value(of: try field("Text sens"), raw: stored[129]!) == .number(16))
        #expect(VialSettingsModel.value(of: try field("Auto layer"), raw: stored[143]!) == .choice(4))
        #expect(VialSettingsModel.value(of: try field("Auto layer timeout"), raw: stored[324]!) == .choice(1))
        #expect(extras.settings.flatMap(\.fields).count == 19 && extras.settingIDs.count == 19)
        #expect(extras.settingIDs.allSatisfy { extras.byteWidth(ofQSID: $0) == 1 })
    }

    @Test func aBitSharingItsSettingKeepsTheOtherBits() throws {
        let bit = VialExtras.SettingField(title: "b", qsid: 7, kind: .boolean(bit: 2, layoutOption: nil))
        #expect(VialSettingsModel.value(of: bit, raw: 0b100) == .flag(true) && VialSettingsModel.value(of: bit, raw: 0b011) == .flag(false))
        #expect(VialSettingsModel.raw(setting: .flag(true), for: bit, current: 0b0001_0011) == 0b0001_0111)
        #expect(VialSettingsModel.raw(setting: .flag(false), for: bit, current: 0b0001_0111) == 0b0001_0011)
        #expect(VialSettingsModel.raw(setting: .flag(true), for: bit, current: 0b100) == 0b100)
        // A bit that does not fit the width is refused rather than lost.
        let high = VialExtras.SettingField(title: "h", qsid: 7, kind: .boolean(bit: 9, layoutOption: nil))
        #expect(VialSettingsModel.raw(setting: .flag(true), for: high, current: 0) == nil)
        let wide = VialExtras.SettingField(title: "h", qsid: 7, kind: .boolean(bit: 9, layoutOption: nil), declaredWidth: 2)
        #expect(VialSettingsModel.raw(setting: .flag(true), for: wide, current: 1) == 0x201)
    }

    @Test func choicesAndNumbersAreCheckedAgainstTheirRange() {
        let select = VialExtras.SettingField(title: "s", qsid: 1, kind: .select(variants: ["a", "b", "c"]))
        #expect(VialSettingsModel.raw(setting: .choice(2), for: select, current: 0) == 2)
        #expect(VialSettingsModel.raw(setting: .choice(3), for: select, current: 0) == nil)
        #expect(VialSettingsModel.value(of: select, raw: 99) == .choice(2))                      // a stored value past the list shows as the last
        let number = VialExtras.SettingField(title: "n", qsid: 1, kind: .integer(min: 1, max: 255, width: 1))
        #expect(VialSettingsModel.raw(setting: .number(255), for: number, current: 0) == 255)
        #expect(VialSettingsModel.raw(setting: .number(0), for: number, current: 8) == nil)
        #expect(VialSettingsModel.raw(setting: .number(256), for: number, current: 8) == nil)
        #expect(VialSettingsModel.raw(setting: .flag(true), for: number, current: 8) == nil)     // the wrong kind of value
        let wide = VialExtras.SettingField(title: "w", qsid: 1, kind: .integer(min: 0, max: 1000, width: 2))
        #expect(VialSettingsModel.raw(setting: .number(1000), for: wide, current: 0) == 1000 && wide.byteWidth == 2)
    }

    @Test func fieldsSharingASettingUseTheWidestWidth() {
        var extras = VialExtras()
        extras.settings = [VialExtras.SettingsGroup(name: "g", fields: [
            VialExtras.SettingField(title: "a", qsid: 5, kind: .boolean(bit: 0, layoutOption: nil)),
            VialExtras.SettingField(title: "b", qsid: 5, kind: .boolean(bit: 9, layoutOption: nil), declaredWidth: 2),
            VialExtras.SettingField(title: "c", qsid: 6, kind: .integer(min: 0, max: 5, width: 4))])]
        #expect(extras.byteWidth(ofQSID: 5) == 2 && extras.byteWidth(ofQSID: 6) == 4 && extras.byteWidth(ofQSID: 99) == 1)
        #expect(extras.settingIDs == [5, 6])
    }

    // MARK: Dynamic entries

    @Test func dynamicRequestsAreWhatTheProtocolSays() {
        #expect(Vial.requestDynamicEntry(.tapDance, index: 3) == VIA.pad([0xFE, 0x0D, 0x01, 3]))
        #expect(Vial.requestDynamicEntry(.combo, index: 31) == VIA.pad([0xFE, 0x0D, 0x03, 31]))
        #expect(Vial.requestDynamicEntry(.keyOverride, index: 0) == VIA.pad([0xFE, 0x0D, 0x05, 0]))
        #expect(Vial.requestDynamicEntry(.altRepeat, index: 1) == VIA.pad([0xFE, 0x0D, 0x07, 1]))
        #expect(VialDynamicKind.allCases.map(\.setOp) == [0x02, 0x04, 0x06, 0x08])
        #expect(VialDynamicKind.allCases.map(\.entrySize) == [10, 10, 10, 6])
        for kind in VialDynamicKind.allCases {
            #expect(!Vial.isWrite(Vial.requestDynamicEntry(kind, index: 0)))
            let set = Vial.setDynamicEntry(kind, index: 2, bytes: kind.blank.bytes)
            #expect(Vial.isWrite(set) && Vial.changesConfiguration(set) && set[3] == 2 && set.count == 32)
        }
    }

    @Test func eachEntryKindRoundTripsThroughItsBytes() throws {
        let entries: [VialDynamicEntry] = [
            VialDynamicEntry(kind: .tapDance, value: .tapDance(onTap: 0x0004, onHold: 0x00E1, onDoubleTap: 0x0005, onTapHold: 0x5221, tappingTerm: 200)),
            VialDynamicEntry(kind: .combo, value: .combo(keys: [0x0004, 0x0016, 0, 0], output: 0x0029)),
            VialDynamicEntry(kind: .keyOverride, value: .keyOverride(trigger: 0x004C, replacement: 0x002A, layers: 0xFFFF, triggerMods: 0x02, negativeModMask: 0x04, suppressedMods: 0x02, options: 0x83)),
            VialDynamicEntry(kind: .altRepeat, value: .altRepeat(keycode: 0x0004, altKeycode: 0x0016, allowedMods: 0x02, options: 0x0B)),
        ]
        for entry in entries {
            #expect(entry.bytes.count == entry.kind.entrySize)
            #expect(VialDynamicEntry(kind: entry.kind, bytes: entry.bytes) == entry)
            // As a get reply: status 0, then the entry.
            #expect(VialDynamicEntry(kind: entry.kind, reply: padded([0] + entry.bytes)) == entry)
        }
        #expect(entries[0].bytes == [0x04, 0, 0xE1, 0, 0x05, 0, 0x21, 0x52, 200, 0])
        #expect(entries[1].bytes == [0x04, 0, 0x16, 0, 0, 0, 0, 0, 0x29, 0])
        #expect(entries[2].bytes == [0x4C, 0, 0x2A, 0, 0xFF, 0xFF, 0x02, 0x04, 0x02, 0x83])
        #expect(entries[3].bytes == [0x04, 0, 0x16, 0, 0x02, 0x0B])
    }

    @Test func aReplyWithAStatusOrTooFewBytesIsNotAnEntry() {
        #expect(VialDynamicEntry(kind: .combo, reply: padded([1, 4, 0])) == nil)
        #expect(VialDynamicEntry(kind: .altRepeat, reply: [0, 1, 2]) == nil)
        #expect(VialDynamicEntry(kind: .tapDance, bytes: [1, 2, 3]) == nil)
    }

    @Test func aZeroedSlotIsEmpty() {
        for kind in VialDynamicKind.allCases {
            let blank = kind.blank
            #expect(blank.isEmpty && !blank.isEnabled && blank.bytes.allSatisfy { $0 == 0 })
            #expect(blank.summary(label: { _ in "?" }) == "Empty")
        }
        // Only the options set is still an empty slot.
        #expect(VialDynamicEntry(kind: .keyOverride, bytes: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0x80])!.isEmpty)
        #expect(VialDynamicEntry(kind: .keyOverride, bytes: [4, 0, 5, 0, 0, 0, 0, 0, 0, 0x80])!.isEnabled)
        #expect(!VialDynamicEntry(kind: .keyOverride, bytes: [4, 0, 5, 0, 0, 0, 0, 0, 0, 0])!.isEnabled)
        #expect(VialDynamicEntry(kind: .altRepeat, bytes: [4, 0, 5, 0, 0, 0x08])!.isEnabled)
    }

    @Test func summariesUseTheKeymapsLabels() {
        let name: (UInt16) -> String = { QMKKeycode.label($0).main }
        let combo = VialDynamicEntry(kind: .combo, value: .combo(keys: [0x0004, 0x0016, 0, 0], output: 0x0029))
        #expect(combo.summary(label: name) == "A + S → Esc")
        let dance = VialDynamicEntry(kind: .tapDance, value: .tapDance(onTap: 0x0004, onHold: 0x00E1, onDoubleTap: 0, onTapHold: 0, tappingTerm: 200))
        #expect(dance.summary(label: name) == "Tap A, Hold Shift (200 ms)")
        let override = VialDynamicEntry(kind: .keyOverride, value: .keyOverride(trigger: 0x004C, replacement: 0x002A, layers: 0xFFFF, triggerMods: 0x02, negativeModMask: 0, suppressedMods: 0x02, options: 0x80))
        #expect(override.summary(label: name) == "⇧Del → ⌫")
        #expect(override.summary(label: { QMKKeycode.label($0, naming: .windows).main }, naming: .windows) == "Shift+Del → ⌫")
        var off = override; off.value = .keyOverride(trigger: 0x004C, replacement: 0x002A, layers: 0xFFFF, triggerMods: 0, negativeModMask: 0, suppressedMods: 0, options: 0)
        #expect(off.summary(label: name) == "Del → ⌫ (off)")
        let alt = VialDynamicEntry(kind: .altRepeat, value: .altRepeat(keycode: 0x0004, altKeycode: 0x0016, allowedMods: 0, options: 0x08))
        #expect(alt.summary(label: name) == "A → S")
    }

    @Test func modifierMasksAreNamedByHand() {
        #expect(VialDynamicEntry.modsText(0x01) == "⌃" && VialDynamicEntry.modsText(0x0F) == "⌃⇧⌥⌘")
        #expect(VialDynamicEntry.modsText(0x20) == "R⇧" && VialDynamicEntry.modsText(0x82) == "⇧R⌘")
        #expect(VialDynamicEntry.modsText(0x05, naming: .windows) == "Ctrl+Alt" && VialDynamicEntry.modsText(0) == "")
    }

    @Test func theVelvetsCountsDecideWhichPagesShow() throws {
        let counts = try #require(Vial.dynamicEntryCounts(from: padded([32, 32, 32, 0, 0])))
        #expect(VialDynamicKind.allCases.filter { $0.count(in: counts) > 0 } == [.tapDance, .combo, .keyOverride])
    }

    // MARK: Ergohaven

    @Test func theBatteryReplyFromTheVelvetIsRead() throws {
        let battery = try #require(Ergohaven.battery(from: padded([0x08, 0xE8, 0x01, 0x01, 0x03, 0x55, 0x2F])))
        #expect(battery == Ergohaven.Battery(left: 85, right: 47) && battery.isKnown)
        #expect(Ergohaven.requestBattery() == VIA.pad([0x08, 0xE8, 0x01]))
    }

    @Test func aHalfIsOnlyKnownWhenItsFlagAndLevelAreValid() throws {
        #expect(Ergohaven.battery(from: padded([0x08, 0xE8, 0x01, 0x01, 0x01, 0x55, 0x2F])) == Ergohaven.Battery(left: 85, right: nil))
        #expect(Ergohaven.battery(from: padded([0x08, 0xE8, 0x01, 0x01, 0x02, 0x55, 0x2F])) == Ergohaven.Battery(left: nil, right: 47))
        #expect(Ergohaven.battery(from: padded([0x08, 0xE8, 0x01, 0x01, 0x03, 0xFF, 101])) == Ergohaven.Battery(left: nil, right: nil))
        #expect(Ergohaven.battery(from: padded([0x08, 0xE8, 0x01, 0x01, 0x03, 100, 0])) == Ergohaven.Battery(left: 100, right: 0))
        #expect(!(Ergohaven.battery(from: padded([0x08, 0xE8, 0x01, 0x01, 0x00, 5, 5]))?.isKnown ?? true))
        // Not an answer: another version, another command, an echo, an unknown-command reply.
        #expect(Ergohaven.battery(from: padded([0x08, 0xE8, 0x01, 0x02, 0x03, 5, 5])) == nil)
        #expect(Ergohaven.battery(from: padded([0x08, 0xE8, 0x02, 0x01, 0x03, 5, 5])) == nil)
        #expect(Ergohaven.battery(from: Ergohaven.requestBattery()) == nil)
        #expect(Ergohaven.battery(from: padded([0xFF, 0xE8, 0x01, 0x01, 0x03, 5, 5])) == nil)
        #expect(Ergohaven.battery(from: [0x08, 0xE8, 0x01, 0x01]) == nil)
    }

    @Test func theCapabilitiesWordFromTheVelvetIsRead() throws {
        let caps = try #require(Ergohaven.capabilities(from: padded([0x08, 0xE8, 0x02, 0x01, 0xFF])))
        #expect(caps.rawValue == 0x00FF)
        #expect(caps.contains(.keyActions) && caps.contains(.universalSymbols) && caps.contains(.repeatKey) && caps.contains(.extendedMacros))
        #expect(caps.names.count == 8)
        let few = try #require(Ergohaven.capabilities(from: padded([0x08, 0xE8, 0x02, 0x01, 0x05, 0x01])))
        #expect(few.rawValue == 0x0105 && few.contains(.keyActions) && few.contains(.russianLetters) && !few.contains(.morse))
        #expect(Ergohaven.capabilities(from: Ergohaven.requestCapabilities()) == nil)
        #expect(Ergohaven.capabilities(from: padded([0xFF, 0xE8, 0x02, 0x01, 0xFF])) == nil)
    }

    @Test func nativeKeyActionsAreScannedFromTheirFlatIndex() {
        #expect(Ergohaven.requestKeyActionScan(from: 0x0102) == VIA.pad([0x08, 0xE8, 0x04, 0x01, 0x02, 0x01]))
        #expect(Ergohaven.requestKeyAction(layer: 2, row: 3, col: 4) == VIA.pad([0x08, 0xE8, 0x03, 0x01, 2, 3, 4]))
        let origin = Ergohaven.position(ofFlatIndex: 0, rows: 8, cols: 6)
        #expect(origin?.layer == 0 && origin?.row == 0 && origin?.col == 0)
        let later = Ergohaven.position(ofFlatIndex: 48 + 6 * 3 + 4, rows: 8, cols: 6)
        #expect(later?.layer == 1 && later?.row == 3 && later?.col == 4)
        #expect(Ergohaven.position(ofFlatIndex: 5, rows: 0, cols: 6) == nil)
        func found(_ index: Int, _ payload: [UInt8]) -> [UInt8] { padded([0x08, 0xE8, 0x04, 0x01, 0x00, UInt8(index & 0xFF), UInt8(index >> 8), UInt8(payload.count)] + payload) }
        let end = padded([0x08, 0xE8, 0x04, 0x01, 0x01])
        #expect(Ergohaven.scanStep(from: found(300, [9, 8])) == .found(index: 300, payload: [9, 8]))
        #expect(Ergohaven.scanStep(from: end) == .finished)
        #expect(Ergohaven.scanStep(from: padded([0x08, 0xE8, 0x04, 0x01, 0x02])) == nil)           // unsupported version
        #expect(Ergohaven.scanStep(from: Ergohaven.requestKeyActionScan(from: 0)) == nil)           // an echo
        // A scan that finds two actions, then the end.
        var replies = [found(7, [1]), found(100, [2, 3]), end]
        var cursors: [Int] = []
        let actions = Ergohaven.scanKeyActions(rows: 8, cols: 6) { request in
            cursors.append(Int(request[4]) | Int(request[5]) << 8)
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        #expect(cursors == [0, 8, 101])
        #expect(actions == [Ergohaven.KeyAction(layer: 0, row: 1, col: 1, payload: [1]), Ergohaven.KeyAction(layer: 2, row: 0, col: 4, payload: [2, 3])])
    }

    @Test func aScanThatGoesBackwardsOrIsSilentStops() {
        func found(_ index: Int) -> [UInt8] { padded([0x08, 0xE8, 0x04, 0x01, 0x00, UInt8(index), 0, 1, 7]) }
        var asked = 0
        let loop = Ergohaven.scanKeyActions(rows: 8, cols: 6) { _ in asked += 1; return found(3) }     // keeps answering with index 3
        #expect(loop.count == 1 && asked == 2)
        #expect(Ergohaven.scanKeyActions(rows: 8, cols: 6) { _ in nil }.isEmpty)
        #expect(Ergohaven.scanKeyActions(rows: 8, cols: 6, limit: 3) { _ in found(0) }.count <= 1)
    }

    // MARK: Picker and labels

    @Test func theTapDanceKeysAreInThePickerWhenThereAreSome() {
        #expect(!QMKKeycode.groups(layers: 2, macros: 0, custom: []).contains { $0.title == "Tap dance" })
        let group = QMKKeycode.groups(layers: 2, macros: 0, custom: [], tapDances: 3).first { $0.title == "Tap dance" }
        #expect(group?.items.map(\.code) == [0x5700, 0x5701, 0x5702] && group?.items.first?.label == "TD 0")
    }

    // MARK: Vial's standard QMK settings

    @Test func theSettingsQueryIsPagedByIDAndReadsUntilTheEnd() {
        #expect(Vial.requestSettingsQuery(after: 0) == VIA.pad([0xFE, 0x09, 0, 0]))
        #expect(Vial.requestSettingsQuery(after: 0x0102) == VIA.pad([0xFE, 0x09, 0x02, 0x01]))
        #expect(!Vial.isWrite(Vial.requestSettingsQuery(after: 0)))
        // A keyboard with ids 1 to 20 and 25, answered 15 at a time, the rest of each answer 0xFF.
        let have = Array(1...20) + [25]
        func answer(_ request: [UInt8]) -> [UInt8] {
            let after = Int(request[2]) | Int(request[3]) << 8
            let page = have.filter { $0 > after }.prefix(15)
            return page.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] } + [UInt8](repeating: 0xFF, count: 32 - page.count * 2)
        }
        var questions = 0
        let found = Vial.querySettings { questions += 1; return answer($0) }
        #expect(found == have && questions == 3)
        // The last answer holds nothing: the first entry is already the end marker.
        #expect(Vial.settingsQuery(from: [UInt8](repeating: 0xFF, count: 32), request: Vial.requestSettingsQuery(after: 25)) == [])
    }

    @Test func aKeyboardThatDoesNotKnowTheQueryGivesNothing() {
        let request = Vial.requestSettingsQuery(after: 0)
        #expect(Vial.settingsQuery(from: request, request: request) == nil)                       // echoed back
        #expect(Vial.querySettings { _ in nil } == nil)
        #expect(Vial.querySettings { $0 } == nil)
        // A keyboard that stops moving on is not asked for ever.
        var asked = 0
        let stuck = Vial.querySettings(limit: 50) { _ in asked += 1; return padded([5, 0], fill: 0xFF) }
        #expect(stuck == [5] && asked == 2)
    }

    @Test func theAdvancedPageShowsOnlyWhatTheKeyboardReports() {
        let groups = VialQMKSettings.groups(supported: [1, 3, 4, 7, 99])
        #expect(groups.map(\.name) == ["Grave Escape", "Tap-Hold", "Auto Shift"])
        #expect(groups[0].fields.count == 4 && groups[1].fields.map(\.title) == ["Tapping Term"] && groups[2].fields.map(\.qsid) == [3, 3, 4, 3, 3, 3, 3, 3])
        #expect(VialQMKSettings.groups(supported: []).isEmpty)
        // The definition's own pages keep what they already show.
        #expect(VialQMKSettings.groups(supported: [1, 3], excluding: [1]).map(\.name) == ["Auto Shift"])
    }

    @Test func theTablesWidthsAndRangesAreVials() {
        let all = VialQMKSettings.groups.flatMap(\.fields)
        func field(_ title: String) -> VialExtras.SettingField { all.first { $0.title == title }! }
        #expect(field("Tapping Term").byteWidth == 2 && field("Tapping Term").kind == .integer(min: 0, max: 10000, width: 2))
        #expect(field("Tapping Toggle").byteWidth == 1)
        #expect(field("Swap Caps Lock and Left Control").byteWidth == 4 && field("Enable N-key rollover").kind == .boolean(bit: 7, layoutOption: nil))
        #expect(field("Chordal Hold").qsid == 26 && field("Flow Tap").qsid == 27)
        #expect(VialQMKSettings.knownIDs.count == 27 && VialQMKSettings.knownIDs == Set(1...27))
        // Magic's ten switches share one four byte setting, so a write keeps the others.
        var extras = VialExtras(); extras.settings = [VialQMKSettings.groups[0]]
        #expect(extras.byteWidth(ofQSID: 21) == 4)
        let nkro = field("Enable N-key rollover")
        #expect(VialSettingsModel.raw(setting: .flag(true), for: nkro, current: 0x0000_0201) == 0x0000_0281)
    }
}
