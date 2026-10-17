import Foundation
import Testing
@testable import RemapperCore

@Suite("VIA menus")
struct VIAMenuTests {
    /// The shape of the QK Alice Duo's own menus: groups inside a menu, each control addressed by channel and value.
    private let definition = """
    {"name": "T", "vendorProductId": 1, "matrix": {"rows": 1, "cols": 1}, "layouts": {"keys": []},
     "menus": ["qmk_lighting", {"label": "Lighting", "content": [
        {"label": "Underglow", "content": [
          {"label": "Brightness", "type": "range", "options": [0, 255], "content": ["id_brightness", 21, 1]},
          {"label": "Effect", "type": "dropdown", "options": ["All Off", "Solid", "Breathing"], "content": ["id_effect", 21, 2]},
          {"label": "Colour", "type": "color", "showIf": "{id_effect} != 0 && {id_effect} != 2", "content": ["id_color", 21, 4]}]}]},
      {"label": "Config", "content": [
        {"label": "Features", "content": [
          {"label": "Delay", "type": "range", "options": [1, 500], "content": ["id_delay", 17, 7]},
          {"label": "Mode", "type": "dropdown", "options": [["Default", 0], ["Eager", 3]], "content": ["id_mode", 17, 6]},
          {"label": "NKRO", "type": "toggle", "content": ["id_nkro", 19, 1]},
          {"label": "Key", "type": "keycode", "content": ["id_key", 23, 5]},
          {"label": "Mystery", "type": "wobble", "content": ["id_mystery", 23, 9]}]}]}]}
    """.data(using: .utf8)!

    private func menus() throws -> [VIAMenu] { try VIADefinition.decode(definition).menus }

    @Test func menusAreReadAndAnUnreadableEntryIsSkipped() throws {
        let m = try menus()
        #expect(m.map(\.label) == ["Lighting", "Config"])          // the built-in menu name was skipped, not fatal
        let controls = m.flatMap(\.controls)
        #expect(controls.count == 8)
        #expect(controls.first?.address == VIAMenu.Address(name: "id_brightness", channel: 21, ids: [1]))
    }

    @Test func controlKindsAndSizes() throws {
        let c = try Dictionary(uniqueKeysWithValues: menus().flatMap(\.controls).compactMap { m in m.address.map { ($0.name, m) } })
        #expect(c["id_brightness"]?.kind == .range(0, 255) && c["id_brightness"]?.valueSize == 1)
        #expect(c["id_delay"]?.kind == .range(1, 500) && c["id_delay"]?.valueSize == 2)
        #expect(c["id_effect"]?.kind == .dropdown([.init(label: "All Off", value: 0), .init(label: "Solid", value: 1), .init(label: "Breathing", value: 2)]))
        #expect(c["id_mode"]?.kind == .dropdown([.init(label: "Default", value: 0), .init(label: "Eager", value: 3)]))
        #expect(c["id_color"]?.kind == .color && c["id_color"]?.valueSize == 2)
        #expect(c["id_nkro"]?.kind == .toggle && c["id_key"]?.kind == .keycode && c["id_key"]?.valueSize == 2)
        #expect(c["id_mystery"]?.kind == .unsupported)
    }

    @Test func valuesAreStoredBigEndianWhenTheyNeedTwoBytes() throws {
        let c = try Dictionary(uniqueKeysWithValues: menus().flatMap(\.controls).compactMap { m in m.address.map { ($0.name, m) } })
        #expect(c["id_delay"]?.encode(300) == [0x01, 0x2C] && c["id_delay"]?.decode([0x01, 0x2C]) == 300)
        #expect(c["id_brightness"]?.encode(200) == [200] && c["id_brightness"]?.decode([200, 99]) == 200)
        #expect(c["id_color"]?.encode(0x80C8) == [0x80, 0xC8])
        #expect(c["id_delay"]?.decode([0x01]) == nil)
    }

    @Test func menuPacketsFollowVIA() throws {
        let a = VIAMenu.Address(name: "x", channel: 21, ids: [2])
        #expect(VIA.requestMenuValue(a).prefix(3) == [0x08, 21, 2])
        #expect(VIA.setMenuValue(a, data: [5]).prefix(4) == [0x07, 21, 2, 5])
        #expect(VIA.menuValueBytes(from: VIA.pad([0x08, 21, 2, 7]), address: a, size: 1) == [7])
        #expect(VIA.menuValueBytes(from: VIA.pad([0x08, 22, 2, 7]), address: a, size: 1) == nil)      // another channel
    }

    @Test func conditionsAreEvaluated() {
        let v = ["a": 0, "b": 2, "c": 35]
        #expect(!VIAMenuCondition.isShown("{a} != 0", values: v))
        #expect(VIAMenuCondition.isShown("{b} != 0 && {b} != 35", values: v))
        #expect(!VIAMenuCondition.isShown("{c} != 0 && {c} != 35", values: v))
        #expect(VIAMenuCondition.isShown("{a} == 0 || {b} > 5", values: v))
        #expect(VIAMenuCondition.isShown("({b} + 1) >= 3 && !{a}", values: v))
        #expect(!VIAMenuCondition.isShown("{missing} > 0", values: v))                               // an unread value counts as 0
        #expect(VIAMenuCondition.isShown(nil, values: v) && VIAMenuCondition.isShown("", values: v))
        #expect(VIAMenuCondition.isShown("{b} ??? 3", values: v))                                    // unreadable: shown
    }
}
