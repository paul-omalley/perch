import Foundation

/// The names VIA's configurator uses for keycodes (`KC_A`, `MO(1)`, `LT(1,KC_SPC)`, `C(KC_C)`), so a saved layout
/// written here reads in VIA and the other way round. A code VIA has no name for is written as hex (`0x7c73`), the
/// way VIA writes it.
public enum VIAKeycodeNames {
    /// VIA protocol 13 and later renamed the underglow and RGB matrix keycodes.
    private static func table(protocolVersion: Int) -> (byName: [String: UInt16], byCode: [UInt16: String]) {
        protocolVersion >= 13 ? modern : classic
    }

    private static let classic = build(VIAKeycodeTable.v12)
    private static let modern: (byName: [String: UInt16], byCode: [UInt16: String]) = {
        let renamed = Set(["RGB_TOG", "RGB_MOD", "RGB_RMOD", "RGB_HUI", "RGB_HUD", "RGB_SAI", "RGB_SAD", "RGB_VAI", "RGB_VAD",
                           "RGB_SPI", "RGB_SPD", "RGB_M_P", "RGB_M_B", "RGB_M_R", "RGB_M_SW", "RGB_M_SN", "RGB_M_K", "RGB_M_X",
                           "RGB_M_G", "RGB_MODE_RGBTEST"])
        return build(VIAKeycodeTable.v12.filter { !renamed.contains($0.name) } + VIAKeycodeTable.v13Additions)
    }()
    /// Every name either version knows, for reading a file written by either.
    private static let anyName: [String: UInt16] = {
        var all = classic.byName
        for (name, code) in modern.byName where all[name] == nil { all[name] = code }
        return all
    }()

    /// When two names share a code the first one is used (VIA's order).
    private static func build(_ pairs: [(name: String, code: UInt16)]) -> (byName: [String: UInt16], byCode: [UInt16: String]) {
        var byName: [String: UInt16] = [:], byCode: [UInt16: String] = [:]
        for (name, code) in pairs {
            if byName[name] == nil { byName[name] = code }
            if byCode[code] == nil { byCode[code] = name }
        }
        return (byName, byCode)
    }

    // MARK: Modifiers

    private static let modifierWrappers: [(name: String, value: UInt16)] = [
        ("LCTL", 0x0100), ("C", 0x0100), ("LSFT", 0x0200), ("S", 0x0200), ("LALT", 0x0400), ("A", 0x0400),
        ("LGUI", 0x0800), ("LCMD", 0x0800), ("LWIN", 0x0800), ("G", 0x0800),
        ("RCTL", 0x1100), ("RSFT", 0x1200), ("ALGR", 0x1400), ("RALT", 0x1400), ("RCMD", 0x1800), ("RWIN", 0x1800), ("RGUI", 0x1800),
        ("SCMD", 0x0A00), ("SWIN", 0x0A00), ("SGUI", 0x0A00), ("LSG", 0x0A00), ("LAG", 0x0C00), ("RSG", 0x1A00), ("RAG", 0x1C00),
        ("LCA", 0x0500), ("LSA", 0x0600), ("SAGR", 0x1600), ("RSA", 0x1600), ("RCS", 0x1300),
        ("LCAG", 0x0D00), ("MEH", 0x0700), ("HYPR", 0x0F00),
    ]
    /// VIA shows the last name listed for a combination.
    private static let wrapperName: [UInt16: String] = Dictionary(modifierWrappers.map { ($0.value, $0.name) }, uniquingKeysWith: { _, last in last })
    private static let wrapperValue: [String: UInt16] = Dictionary(modifierWrappers.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
    private static let leftSingles: [(String, UInt16)] = [("C", 0x0100), ("S", 0x0200), ("A", 0x0400), ("G", 0x0800)]
    private static let rightSingles: [(String, UInt16)] = [("RCTL", 0x1100), ("RSFT", 0x1200), ("RALT", 0x1400), ("RGUI", 0x1800)]

    private static let modMasks: [(name: String, mask: UInt16)] = [
        ("MOD_LCTL", 0x01), ("MOD_LSFT", 0x02), ("MOD_LALT", 0x04), ("MOD_LGUI", 0x08),
        ("MOD_RCTL", 0x11), ("MOD_RSFT", 0x12), ("MOD_RALT", 0x14), ("MOD_RGUI", 0x18),
        ("MOD_HYPR", 0x0F), ("MOD_MEH", 0x07),
    ]

    /// `MOD_LCTL | MOD_LSFT`; nil when the mask holds no modifier VIA can name (only the right-hand flag, say).
    private static func modifierText(_ mask: UInt16) -> String? {
        let text = modMasks.filter { $0.name != "MOD_HYPR" && $0.name != "MOD_MEH" && ($0.mask & mask) == $0.mask }.map(\.name).joined(separator: " | ")
        return text.isEmpty ? nil : text
    }

    private static func modifierMask(_ text: String) -> UInt16? {
        let parts = text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }
        var value: UInt16 = 0
        for part in parts {
            guard let entry = modMasks.first(where: { $0.name == part }) else { return nil }
            value |= entry.mask
        }
        return value == 0 ? nil : value
    }

    // MARK: Code to name

    /// `custom` are the board's own keycode names (from its definition), by index from 0x7E00; with none given a
    /// board's keycodes are `CUSTOM(n)`, as before.
    public static func name(for code: UInt16, protocolVersion: Int = 12, custom: [String] = []) -> String {
        if (0x7E00...0x7EFF).contains(code), custom.indices.contains(Int(code - 0x7E00)), !custom[Int(code - 0x7E00)].isEmpty { return custom[Int(code - 0x7E00)] }
        let t = table(protocolVersion: protocolVersion)
        if let plain = t.byCode[code] { return plain }
        func basic(_ c: UInt16) -> String? { t.byCode[c] }
        let hex = "0x" + String(code, radix: 16)
        switch code {
        case 0x0100...0x1FFF:
            guard let key = basic(code & 0xFF) else { return hex }
            let mods = code & 0x1F00
            if let exact = wrapperName[mods] { return "\(exact)(\(key))" }
            let singles = (mods & 0x1000) != 0 ? rightSingles : leftSingles
            let on = singles.filter { ($0.1 & mods) == $0.1 }.map(\.0)
            guard !on.isEmpty else { return hex }
            return on.joined(separator: "(") + "(" + key + String(repeating: ")", count: on.count)
        case 0x2000...0x3FFF:
            guard let key = basic(code & 0xFF), let mods = modifierText((code >> 8) & 0x1F) else { return hex }
            return "MT(\(mods),\(key))"
        case 0x4000...0x4FFF:
            guard let key = basic(code & 0xFF) else { return hex }
            return "LT(\((code >> 8) & 0xF),\(key))"
        case 0x5200...0x521F: return "TO(\(code - 0x5200))"
        case 0x5220...0x523F: return "MO(\(code - 0x5220))"
        case 0x5240...0x525F: return "DF(\(code - 0x5240))"
        case 0x5260...0x527F: return "TG(\(code - 0x5260))"
        case 0x5280...0x529F: return "OSL(\(code - 0x5280))"
        case 0x52A0...0x52BF: return modifierText(code & 0x1F).map { "OSM(\($0))" } ?? hex
        case 0x52C0...0x52DF: return "TT(\(code - 0x52C0))"
        case 0x5000...0x51FF: return modifierText(code & 0x1F).map { "LM(\((code >> 5) & 0xF),\($0))" } ?? hex
        case 0x7700...0x777F: return "MACRO(\(code - 0x7700))"
        case 0x7E00...0x7EFF: return "CUSTOM(\(code - 0x7E00))"
        default: return hex
        }
    }

    // MARK: Name to code

    /// The code a name stands for, or nil if it is not one VIA would read.
    public static func code(for name: String, custom: [String] = []) -> UInt16? {
        let text = name.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if let direct = anyName[text] ?? anyName[text.uppercased()] { return direct }
        if let index = custom.firstIndex(of: text), index <= 0xFF { return 0x7E00 + UInt16(index) }
        if let old = VIAKeycodeTable.deprecated.first(where: { $0.name == text.uppercased() }) { return code(for: old.replacement) }
        if text.lowercased().hasPrefix("0x") { return UInt16(text.dropFirst(2), radix: 16) }
        return composite(text.uppercased())
    }

    private static func composite(_ text: String) -> UInt16? {
        let parts = text.split(whereSeparator: { $0 == "(" || $0 == ")" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let head = parts.first else { return nil }
        let argument = parts.count > 1 ? parts[1] : ""
        func number(_ s: String) -> UInt16? { UInt16(s.trimmingCharacters(in: .whitespaces)) }
        func pair() -> (String, String)? {
            let bits = argument.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return bits.count == 2 ? (bits[0], bits[1]) : nil
        }
        func basicKey(_ s: String) -> UInt16? { anyName[s].flatMap { $0 <= 0xFF ? $0 : nil } }
        switch head {
        case "TO", "MO", "DF", "TG", "OSL", "TT":
            guard parts.count == 2, let layer = number(argument), layer <= 0x1F else { return nil }
            let base: UInt16 = ["TO": 0x5200, "MO": 0x5220, "DF": 0x5240, "TG": 0x5260, "OSL": 0x5280, "TT": 0x52C0][head]!
            return base + layer
        case "MACRO":
            guard let n = number(argument), n <= 0x7F else { return nil }
            return 0x7700 + n
        case "CUSTOM":
            guard let n = number(argument), n <= 0xFF else { return nil }
            return 0x7E00 + n
        case "OSM":
            guard let mods = modifierMask(argument) else { return nil }
            return 0x52A0 | (mods & 0x1F)
        case "LM":
            guard let (l, m) = pair(), let layer = number(l), layer <= 0xF, let mods = modifierMask(m) else { return nil }
            return 0x5000 | (layer << 5) | (mods & 0x1F)
        case "LT":
            guard let (l, k) = pair(), let layer = number(l), layer <= 0xF, let key = basicKey(k) else { return nil }
            return 0x4000 | (layer << 8) | key
        case "MT":
            guard let (m, k) = pair(), let mods = modifierMask(m), let key = basicKey(k) else { return nil }
            return 0x2000 | ((mods & 0x1F) << 8) | key
        default:
            // A modifier wrapper around a key, possibly nested: C(S(KC_A)).
            guard wrapperValue[head] != nil, parts.count >= 2 else { return nil }
            var value: UInt16 = 0
            for (i, part) in parts.enumerated() {
                if i == parts.count - 1 {
                    guard let key = basicKey(part) else { return nil }
                    value |= key
                } else {
                    guard let w = wrapperValue[part] else { return nil }
                    value |= w
                }
            }
            return value
        }
    }
}
