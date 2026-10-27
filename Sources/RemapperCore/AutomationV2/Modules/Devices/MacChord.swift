import Foundation

/// Shortcut text for the API (`ctrl+alt+t`, `cmd+shift+4`) and the macOS key code and modifier names a shortcut action stores. The key words are the ones the Windows chord text uses
/// (`pageup`, `minus`, `grave`, `f5`), so a chord reads the same on both computers; modifiers are `ctrl`, `alt` (Option), `shift`, `cmd` and `fn`. Pure. Mirrors the table in `MacKeyMap.cs`.
public enum MacChord {
    static let keys: [(code: Int, name: String)] = {
        var k: [(Int, String)] = []
        let letters: [(Int, String)] = [(0, "a"), (11, "b"), (8, "c"), (2, "d"), (14, "e"), (3, "f"), (5, "g"), (4, "h"), (34, "i"), (38, "j"), (40, "k"), (37, "l"), (46, "m"), (45, "n"), (31, "o"), (35, "p"),
                                        (12, "q"), (15, "r"), (1, "s"), (17, "t"), (32, "u"), (9, "v"), (13, "w"), (7, "x"), (16, "y"), (6, "z")]
        let digits: [(Int, String)] = [(29, "0"), (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"), (22, "6"), (26, "7"), (28, "8"), (25, "9")]
        let fkeys: [(Int, String)] = [(122, "f1"), (120, "f2"), (99, "f3"), (118, "f4"), (96, "f5"), (97, "f6"), (98, "f7"), (100, "f8"), (101, "f9"), (109, "f10"), (103, "f11"), (111, "f12"),
                                      (105, "f13"), (107, "f14"), (113, "f15"), (106, "f16"), (64, "f17"), (79, "f18"), (80, "f19"), (90, "f20")]
        let named: [(Int, String)] = [(123, "left"), (126, "up"), (124, "right"), (125, "down"), (49, "space"), (36, "enter"), (48, "tab"), (51, "backspace"), (117, "delete"), (53, "esc"),
                                      (115, "home"), (119, "end"), (116, "pageup"), (121, "pagedown"), (27, "minus"), (24, "plus"), (33, "lbracket"), (30, "rbracket"), (42, "backslash"),
                                      (41, "semicolon"), (39, "quote"), (43, "comma"), (47, "period"), (44, "slash"), (50, "grave"),
                                      (82, "num0"), (83, "num1"), (84, "num2"), (85, "num3"), (86, "num4"), (87, "num5"), (88, "num6"), (89, "num7"), (91, "num8"), (92, "num9")]
        k += letters; k += digits; k += fkeys; k += named
        return k
    }()

    static let byName: [String: Int] = {
        var d = Dictionary(uniqueKeysWithValues: keys.map { ($0.name, $0.code) })
        for (alias, name) in [("return", "enter"), ("escape", "esc"), ("del", "delete"), ("=", "plus"), ("-", "minus"), (",", "comma"), (".", "period"), ("/", "slash"), ("`", "grave")] { d[alias] = d[name] }
        return d
    }()
    static let byCode: [Int: String] = Dictionary(uniqueKeysWithValues: keys.map { ($0.code, $0.name) })

    static let modifierWords: [String: String] = ["ctrl": "control", "control": "control", "alt": "option", "option": "option", "opt": "option", "shift": "shift", "cmd": "command", "command": "command", "win": "command", "fn": "fn"]
    static let modifierOrder = ["control", "option", "shift", "command", "fn"]
    static let modifierShort = ["control": "ctrl", "option": "alt", "shift": "shift", "command": "cmd", "fn": "fn"]

    /// `ctrl+alt+t` to `(17, ["control", "option"])`. Exactly one key, any modifiers; nil when a word is unknown or there is no key.
    public static func parse(_ text: String) -> (keyCode: Int, modifiers: [String])? {
        var parts = text.split(separator: "+", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if text.trimmingCharacters(in: .whitespaces).hasSuffix("++") { parts.append("plus") }
        var mods = Set<String>()
        var key: Int?
        for p in parts {
            if let m = modifierWords[p] { mods.insert(m) }
            else if let c = byName[p], key == nil { key = c }
            else { return nil }
        }
        guard let key else { return nil }
        return (key, modifierOrder.filter { mods.contains($0) })
    }

    /// The text for a key code and modifier names, or nil when the key has no name here.
    public static func describe(keyCode: Int?, modifiers: [String]?) -> String? {
        guard let keyCode, let name = byCode[keyCode] else { return nil }
        let set = Set((modifiers ?? []).map { $0.lowercased() })
        return (modifierOrder.filter { set.contains($0) }.compactMap { modifierShort[$0] } + [name]).joined(separator: "+")
    }

    /// For the host: the members a shortcut action stores for this text.
    public static func stored(_ text: String) -> [String: JSONValue]? {
        guard let (code, mods) = parse(text) else { return nil }
        var o: [String: JSONValue] = ["keyCode": .num(code)]
        if !mods.isEmpty { o["modifiers"] = .array(mods.map { .string($0) }) }
        return o
    }

    public static func describe(stored action: JSONValue) -> String? {
        describe(keyCode: action["keyCode"]?.asInt, modifiers: (action["modifiers"]?.asArray ?? []).compactMap { $0.asString })
    }
}
