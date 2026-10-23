import Foundation

/// Vial's standard QMK settings: the ids, names, widths and ranges Vial's own configurator uses for the settings its firmware can hold (auto shift,
/// tap-hold timings, combo term, one-shot keys, mouse keys, grave escape, magic). A keyboard lists which of them it has with `FE 09`; Perch shows only
/// those. The table is Perch's own transcription of the public Vial settings list (ids and widths are what the firmware defines).
public enum VialQMKSettings {
    private typealias Field = VialExtras.SettingField

    private static func flag(_ title: String, _ qsid: Int, bit: Int = 0, width: Int? = nil) -> Field {
        Field(title: title, qsid: qsid, kind: .boolean(bit: bit, layoutOption: nil), declaredWidth: width)
    }
    private static func number(_ title: String, _ qsid: Int, _ max: Int, width: Int) -> Field {
        Field(title: title, qsid: qsid, kind: .integer(min: 0, max: max, width: width))
    }

    /// Every group Vial defines, in Vial's order.
    public static let groups: [VialExtras.SettingsGroup] = [
        .init(name: "Magic", fields: [
            flag("Swap Caps Lock and Left Control", 21, bit: 0, width: 4), flag("Treat Caps Lock as Control", 21, bit: 1, width: 4),
            flag("Swap Left Alt and GUI", 21, bit: 2, width: 4), flag("Swap Right Alt and GUI", 21, bit: 3, width: 4),
            flag("Disable the GUI keys", 21, bit: 4, width: 4), flag("Swap ` and Escape", 21, bit: 5, width: 4),
            flag("Swap \\ and Backspace", 21, bit: 6, width: 4), flag("Enable N-key rollover", 21, bit: 7, width: 4),
            flag("Swap Left Control and GUI", 21, bit: 8, width: 4), flag("Swap Right Control and GUI", 21, bit: 9, width: 4)]),
        .init(name: "Grave Escape", fields: [
            flag("Always send Escape if Alt is pressed", 1, bit: 0), flag("Always send Escape if Control is pressed", 1, bit: 1),
            flag("Always send Escape if GUI is pressed", 1, bit: 2), flag("Always send Escape if Shift is pressed", 1, bit: 3)]),
        .init(name: "Tap-Hold", fields: [
            number("Tapping Term", 7, 10000, width: 2),
            flag("Permissive Hold", 8, bit: 0), flag("Ignore Mod Tap Interrupt", 8, bit: 1), flag("Tapping Force Hold", 8, bit: 2), flag("Retro Tapping", 8, bit: 3),
            flag("Permissive Hold (per key)", 22), flag("Hold On Other Key Press", 23), flag("Retro Tapping (per key)", 24),
            number("Quick Tap Term", 25, 10000, width: 2),
            number("Tap Code Delay", 18, 1000, width: 2), number("Tap Hold Caps Delay", 19, 1000, width: 2), number("Tapping Toggle", 20, 100, width: 1),
            flag("Chordal Hold", 26), number("Flow Tap", 27, 10000, width: 2)]),
        .init(name: "Auto Shift", fields: [
            flag("Enable", 3, bit: 0), flag("Enable for modifiers", 3, bit: 1), number("Timeout", 4, 1000, width: 2),
            flag("Do not Auto Shift special keys", 3, bit: 2), flag("Do not Auto Shift numeric keys", 3, bit: 3), flag("Do not Auto Shift alpha characters", 3, bit: 4),
            flag("Enable keyrepeat", 3, bit: 5), flag("Disable keyrepeat when timeout is exceeded", 3, bit: 6)]),
        .init(name: "Combo", fields: [number("Time out period for combos", 2, 10000, width: 2)]),
        .init(name: "One Shot Keys", fields: [
            number("Taps that hold the key until tapped once again", 5, 50, width: 1), number("Time (in ms) before the one shot key is released", 6, 60000, width: 2)]),
        .init(name: "Mouse keys", fields: [
            number("Delay between pressing a movement key and cursor movement", 9, 10000, width: 2), number("Time between cursor movements in milliseconds", 10, 10000, width: 2),
            number("Step size", 11, 1000, width: 2), number("Maximum cursor speed at which acceleration stops", 12, 1000, width: 2),
            number("Time until maximum cursor speed is reached", 13, 1000, width: 2), number("Delay between pressing a wheel key and wheel movement", 14, 10000, width: 2),
            number("Time between wheel movements", 15, 10000, width: 2), number("Maximum number of scroll steps per scroll action", 16, 1000, width: 2),
            number("Time until maximum scroll speed is reached", 17, 1000, width: 2)]),
    ]

    /// Every setting id the table knows.
    public static let knownIDs: Set<Int> = Set(groups.flatMap(\.fields).map(\.qsid))

    /// The groups made of only the settings a keyboard lists (`supported`), leaving out any the definition's own pages already show (`excluding`).
    /// A group with nothing left is dropped.
    public static func groups(supported: Set<Int>, excluding: Set<Int> = []) -> [VialExtras.SettingsGroup] {
        groups.compactMap { group in
            let fields = group.fields.filter { supported.contains($0.qsid) && !excluding.contains($0.qsid) }
            return fields.isEmpty ? nil : VialExtras.SettingsGroup(name: group.name, fields: fields)
        }
    }
}

extension Vial {
    /// WRITE-free question: which settings does the keyboard have, after this id? The reply lists up to 15 ids (u16 little-endian), ended by 0xFFFF.
    public static func requestSettingsQuery(after qsid: Int) -> [UInt8] {
        VIA.pad([prefix, 0x09, UInt8(qsid & 0xFF), UInt8((qsid >> 8) & 0xFF)])
    }

    /// The ids in a query reply, nil when the keyboard did not answer it (it echoed the request, or answered with another command).
    public static func settingsQuery(from reply: [UInt8], request: [UInt8]) -> [Int]? {
        guard reply.count >= 32 else { return nil }
        if Array(reply.prefix(4)) == Array(request.prefix(4)) { return nil }          // an echo: a keyboard that does not know the command
        var ids: [Int] = []
        var i = 0
        while i + 1 < reply.count {
            let id = Int(reply[i]) | Int(reply[i + 1]) << 8
            if id == 0xFFFF { break }
            ids.append(id); i += 2
        }
        return ids
    }

    /// Every setting id the keyboard has: ask after 0, then after the last id of each answer, until an answer is empty. `ask` returns the reply to a request.
    /// Stops after `limit` questions, or when an answer does not move on.
    public static func querySettings(limit: Int = 200, ask: ([UInt8]) -> [UInt8]?) -> [Int]? {
        var all: [Int] = []
        var cursor = 0
        for turn in 0..<limit {
            let request = requestSettingsQuery(after: cursor)
            guard let ids = ask(request).flatMap({ settingsQuery(from: $0, request: request) }) else { return turn == 0 ? nil : all }
            guard let last = ids.last, last > cursor else { return all }
            all += ids; cursor = last
        }
        return all
    }
}
