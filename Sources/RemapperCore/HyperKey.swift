import Foundation

// The Hyper key: one physical key (Caps Lock by default) that holds Command, Option, Control and Shift together. The key is turned into a private
// trigger key (F19) at the HID level with `hidutil`, and Perch's event tap turns that trigger into the four held modifiers (Mac, see docs/hyper-key.md).
// Everything here is pure: the settings, the mapping entries `hidutil` is given, the parse of what `hidutil` prints, the plan of what to change, and the
// state machine. The system calls are in `Sources/TrackballRemapper/HyperKeyController.swift`.

/// What happens when the Hyper key is pressed and let go with nothing else pressed in between.
/// The stored words are `nothing`, `escape`, `capsLock` and `shortcut`; a build that does not know one reads it as `nothing`.
public enum HyperTapAction: String, Codable, Sendable, CaseIterable {
    case nothing, escape
    /// Toggles Caps Lock (capitals and the keyboard light). Only while Caps Lock is the Hyper key: see `HyperKeySettings.effectiveTapAction`.
    case capsLock
    /// Presses the shortcut in `HyperKeySettings.tapKeyCode` and `tapModifiers`.
    case shortcut

    public var title: String {
        switch self {
        case .nothing: return "Does nothing"
        case .escape: return "Escape"
        case .capsLock: return "Caps Lock"
        case .shortcut: return "Keyboard shortcut"
        }
    }

    /// What the settings page offers for a tap. Caps Lock is offered while Caps Lock is the Hyper key, and also while it is the saved choice (the key was
    /// changed away from Caps Lock afterwards), so the picker still shows what is saved and the page can say why it does nothing.
    public static func offered(source: HyperSource, saved: HyperTapAction) -> [HyperTapAction] {
        allCases.filter { $0 != .capsLock || source == .capsLock || saved == .capsLock }
    }
}

/// The physical key that becomes Hyper. Stored as a string: "capsLock", "rightCommand", "rightOption", "rightControl", "rightShift", or
/// "usage:<decimal USB keyboard-page usage>" for any other key.
public enum HyperSource: Codable, Equatable, Hashable, Sendable {
    case capsLock, rightCommand, rightOption, rightControl, rightShift
    case key(usage: Int)

    /// The keys offered by name.
    public static let presets: [HyperSource] = [.capsLock, .rightCommand, .rightOption, .rightControl, .rightShift]
    /// The usages a "usage:" key may have: the keyboard page's ordinary keys up to the right-hand modifiers. Below 4 are error codes, not keys.
    public static let usableUsages = 0x04...0xE7

    /// USB keyboard page usage: Caps Lock 0x39, Right Control 0xE4, Right Shift 0xE5, Right Option (Alt) 0xE6, Right Command (GUI) 0xE7.
    public var hidUsage: Int {
        switch self {
        case .capsLock: return 0x39
        case .rightCommand: return 0xE7
        case .rightOption: return 0xE6
        case .rightControl: return 0xE4
        case .rightShift: return 0xE5
        case .key(let usage): return usage
        }
    }

    public var title: String {
        switch self {
        case .capsLock: return "Caps Lock"
        case .rightCommand: return "Right Command"
        case .rightOption: return "Right Option"
        case .rightControl: return "Right Control"
        case .rightShift: return "Right Shift"
        case .key(let usage): return HyperKeyMapping.keyName(forUsage: usage) ?? String(format: "Key (usage 0x%02X)", usage)
        }
    }

    public var encoded: String {
        switch self {
        case .capsLock: return "capsLock"
        case .rightCommand: return "rightCommand"
        case .rightOption: return "rightOption"
        case .rightControl: return "rightControl"
        case .rightShift: return "rightShift"
        case .key(let usage): return "usage:\(usage)"
        }
    }

    /// nil for a string this build does not know.
    public init?(encoded: String) {
        switch encoded {
        case "capsLock": self = .capsLock
        case "rightCommand": self = .rightCommand
        case "rightOption": self = .rightOption
        case "rightControl": self = .rightControl
        case "rightShift": self = .rightShift
        default:
            guard encoded.hasPrefix("usage:"), let usage = Int(encoded.dropFirst("usage:".count)), Self.usableUsages.contains(usage) else { return nil }
            // A usage that is one of the named keys is the named key, so the same key is never two different values.
            self = Self.presets.first { $0.hidUsage == usage } ?? .key(usage: usage)
        }
    }

    /// A value this build cannot read (a newer build's, a typo) is Caps Lock, the default, rather than a decoding failure.
    public init(from decoder: Decoder) throws {
        let text = try? decoder.singleValueContainer().decode(String.self)
        self = text.flatMap(HyperSource.init(encoded:)) ?? .capsLock
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(encoded)
    }
}

public struct HyperKeySettings: Codable, Equatable, Sendable {
    /// Off unless asked for: turning it on remaps a key on every keyboard.
    public var enabled: Bool
    public var source: HyperSource
    public var tapAction: HyperTapAction
    /// The shortcut a tap presses when `tapAction` is `.shortcut` (a macOS virtual key code; nil is not set, and then the tap does nothing), and the
    /// modifiers held with it (control, option, shift, command: all four are allowed). Not used by any other tap action.
    public var tapKeyCode: Int?
    public var tapModifiers: [String]

    public init(enabled: Bool = false, source: HyperSource = .capsLock, tapAction: HyperTapAction = .nothing, tapKeyCode: Int? = nil, tapModifiers: [String] = []) {
        self.enabled = enabled; self.source = source; self.tapAction = tapAction; self.tapKeyCode = tapKeyCode; self.tapModifiers = tapModifiers
    }

    private enum CodingKeys: String, CodingKey { case enabled, source, tapAction, tapKeyCode, tapModifiers }

    /// What a tap really does. Caps Lock is only a tap action while Caps Lock is the Hyper key (any other key has no Caps Lock to toggle), so with another
    /// key chosen it does nothing until the choice is changed; the saved choice is kept, so picking Caps Lock again brings it back.
    public var effectiveTapAction: HyperTapAction {
        tapAction == .capsLock && source != .capsLock ? .nothing : tapAction
    }

    /// Whether a shortcut is set for the `.shortcut` tap. Key code 0 (A) is a key.
    public var hasTapShortcut: Bool { tapKeyCode != nil }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(source, forKey: .source)
        try c.encode(tapAction, forKey: .tapAction)
        // The key is written only when set. The modifiers are always written, as the settings registry reads every list from the model's own JSON
        // (the same as the desktop shortcuts).
        if let tapKeyCode { try c.encode(tapKeyCode, forKey: .tapKeyCode) }
        try c.encode(tapModifiers, forKey: .tapModifiers)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        source = (try? c.decodeIfPresent(HyperSource.self, forKey: .source)) ?? .capsLock
        tapAction = (try? c.decodeIfPresent(HyperTapAction.self, forKey: .tapAction)) ?? .nothing
        tapKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .tapKeyCode)) ?? nil
        tapModifiers = (try? c.decodeIfPresent([String].self, forKey: .tapModifiers)) ?? []
    }
}

// MARK: - The mapping `hidutil` is given

/// One keyboard (an HID service) as `hidutil list` shows it.
public struct HIDKeyboardService: Equatable, Sendable {
    public var registryID: String
    public var vendorID: Int
    public var productID: Int
    public var locationID: Int
    public var usagePage: Int
    public var usage: Int
    /// What `hidutil list` printed after the registry id (transport, class, product name and the rest of the row).
    public var name: String
    public init(registryID: String, vendorID: Int, productID: Int, locationID: Int, usagePage: Int, usage: Int, name: String = "") {
        self.registryID = registryID; self.vendorID = vendorID; self.productID = productID; self.locationID = locationID
        self.usagePage = usagePage; self.usage = usage; self.name = name
    }

    /// A keyboard Perch never reads, changes or clears: Karabiner-Elements' virtual keyboard. Karabiner installs its own mapping there (Caps Lock to F18
    /// and modifier fixes) and owns it; it is not a physical keyboard, so there is no key of Perch's to map on it.
    public var isOffLimits: Bool { name.lowercased().contains("karabiner") }
}

/// What to set on the keyboards that match one description: the whole list that keyboard should have.
public struct HIDMappingChange: Equatable, Sendable {
    /// The `--matching` JSON for it.
    public var matching: String
    public var mapping: [[String: Int]]
    public var registryIDs: [String]
}

public enum HyperKeyMapping {
    /// F19: macOS virtual key code 80, USB keyboard-page usage 0x6E. Nothing sends it, and it is not on any Apple keyboard.
    public static let triggerKeyCode = 80
    public static let triggerUsage = 0x6E
    /// `hidutil` writes a keyboard-page usage as the page (7) in the high word and the usage in the low: 0x7_0000_0000 | usage.
    public static let keyboardPage = 0x7_0000_0000
    public static let srcKey = "HIDKeyboardModifierMappingSrc"
    public static let dstKey = "HIDKeyboardModifierMappingDst"

    public static func mappingEntry(for source: HyperSource) -> [String: Int] {
        [srcKey: keyboardPage | source.hidUsage, dstKey: keyboardPage | triggerUsage]
    }

    /// Whether an entry is Perch's own: it sends a key to the trigger.
    public static func isPerchs(_ entry: [String: Int]) -> Bool { entry[dstKey] == keyboardPage | triggerUsage }

    /// The list with this source's entry in it: any entry that already maps the same key is replaced (a key can only be mapped once), every other entry is
    /// kept as it was, and Perch's own entry for another source is dropped so the trigger is only ever sent by the key now chosen.
    public static func merged(existing: [[String: Int]], adding source: HyperSource) -> [[String: Int]] {
        let entry = mappingEntry(for: source)
        return existing.filter { $0[srcKey] != entry[srcKey] && !isPerchs($0) } + [entry]
    }

    /// The list without Perch's own entries; every other entry is kept as it was.
    public static func removed(existing: [[String: Int]]) -> [[String: Int]] {
        existing.filter { !isPerchs($0) }
    }

    // MARK: Keys by number

    /// The USB usage for a macOS virtual key code, for choosing "another key" by pressing it. The ordinary keys, F1 to F20, the arrows and the editing keys;
    /// nil for a key that is not one (a modifier does not send a key down, and the trigger itself is never offered).
    public static func usage(forMacKeyCode code: Int) -> Int? {
        if code == triggerKeyCode { return nil }
        if let u = OnboardExport.hidUsage(forMacKeyCode: code) { return Int(u) }
        return extraUsages[code]
    }

    /// The macOS key code for a usage, for the warning about a key a binding already uses.
    public static func macKeyCode(forUsage usage: Int) -> Int? {
        switch usage {
        case 0x39: return 57
        case 0xE7: return 54
        case 0xE6: return 61
        case 0xE4: return 59
        case 0xE5: return 60
        default: return reverse[usage]
        }
    }

    /// F13 to F20 and the rest of the keys the Onboard table leaves out.
    private static let extraUsages: [Int: Int] = [105: 0x68, 107: 0x69, 113: 0x6A, 106: 0x6B, 64: 0x6C, 79: 0x6D, 90: 0x6F]

    private static let reverse: [Int: Int] = {
        var out: [Int: Int] = [:]
        for code in 0...127 { if let u = usage(forMacKeyCode: code), out[u] == nil { out[u] = code } }
        return out
    }()

    /// A name for the keys a person is likely to choose; nil otherwise.
    public static func keyName(forUsage usage: Int) -> String? {
        switch usage {
        case 0x39: return "Caps Lock"
        case 0xE7: return "Right Command"
        case 0xE6: return "Right Option"
        case 0xE4: return "Right Control"
        case 0xE5: return "Right Shift"
        case 0x04...0x1D: return String(UnicodeScalar(UInt8(0x41 + usage - 0x04)))
        case 0x1E...0x26: return "\(usage - 0x1E + 1)"
        case 0x27: return "0"
        case 0x28: return "Return"
        case 0x29: return "Esc"
        case 0x2A: return "Delete"
        case 0x2B: return "Tab"
        case 0x2C: return "Space"
        case 0x3A...0x45: return "F\(usage - 0x3A + 1)"
        case 0x68...0x6F: return "F\(usage - 0x68 + 13)"
        case 0x4A: return "Home"
        case 0x4B: return "Page Up"
        case 0x4C: return "Forward Delete"
        case 0x4D: return "End"
        case 0x4E: return "Page Down"
        case 0x4F: return "Right Arrow"
        case 0x50: return "Left Arrow"
        case 0x51: return "Down Arrow"
        case 0x52: return "Up Arrow"
        default: return nil
        }
    }

    // MARK: Warnings

    /// A plain sentence when the chosen key is a poor choice, or nil. `bindingKeyCodes` are the macOS key codes the buttons' own bindings already use.
    public static func warning(for source: HyperSource, bindingKeyCodes: Set<Int>) -> String? {
        if source.hidUsage == triggerUsage {
            return "\(source.title) is the key Perch uses inside to make Hyper work. Choose a different key."
        }
        if let code = macKeyCode(forUsage: source.hidUsage), bindingKeyCodes.contains(code) {
            return "\(source.title) already has a button binding. With Hyper on it would no longer be the key that binding sees."
        }
        if case .key(let usage) = source, !HyperSource.usableUsages.contains(usage) {
            return "That is not a key Perch can use as Hyper."
        }
        return nil
    }
}

// MARK: - Reading and changing the keyboards with `hidutil`

/// What `hidutil` prints and takes. `hidutil property --get UserKeyMapping` prints one row per HID *service*, each with its own mapping, and many services
/// have mappings the system put there (the brightness and function keys on an Apple keyboard, for one), so a mapping is read, changed and written back
/// keyboard by keyboard, never as one list for all of them.
public enum HyperKeyHID {
    /// The `--matching` that lists keyboards only (usage page 1, usage 6).
    public static let keyboardMatching = "{\"PrimaryUsagePage\":1,\"PrimaryUsage\":6}"

    /// A registry id the way `--get` prints it (no 0x, lower case) from the way `list` prints it.
    static func normalisedID(_ text: String) -> String {
        var t = text.lowercased()
        if t.hasPrefix("0x") { t.removeFirst(2) }
        return t
    }

    /// `hidutil property --matching '{...}' --get UserKeyMapping`: a header row, then for each service its registry id, the key and either `(null)` or an
    /// old-style plist array of `{ HIDKeyboardModifierMappingDst = N; HIDKeyboardModifierMappingSrc = N; }`. The result has an entry (maybe empty) for every
    /// service named. Output with no service rows but with entries (a single bare array) is read as one service with the id "".
    public static func parseMappings(_ text: String) -> [String: [[String: Int]]] {
        var out: [String: [[String: Int]]] = [:]
        var current: String?
        var dst: Int?, src: Int?
        func value(_ line: Substring) -> Int? {
            guard let eq = line.firstIndex(of: "=") else { return nil }
            let digits = line[line.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " ;\t"))
            if digits.hasPrefix("0x") { return Int(digits.dropFirst(2), radix: 16) }
            return Int(digits)
        }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            if parts.count >= 2, parts[1] == "UserKeyMapping", parts[0].allSatisfy({ $0.isHexDigit }) {
                current = normalisedID(String(parts[0]))
                out[current!] = out[current!] ?? []
                dst = nil; src = nil
                continue
            }
            if line.contains(Self.dstName) { dst = value(Substring(line)) }
            else if line.contains(Self.srcName) { src = value(Substring(line)) }
            if line.hasPrefix("}"), let d = dst, let s = src {
                let id = current ?? ""
                out[id, default: []].append([HyperKeyMapping.srcKey: s, HyperKeyMapping.dstKey: d])
                dst = nil; src = nil
            }
        }
        return out
    }
    private static let dstName = HyperKeyMapping.dstKey
    private static let srcName = HyperKeyMapping.srcKey

    /// `hidutil list`: the "Services:" table (the "Devices:" table after it is not used). Each row starts VendorID, ProductID, LocationID, UsagePage, Usage,
    /// RegistryID; the numbers are hex with 0x or decimal. Only the keyboards (usage page 1, usage 6) are returned.
    public static func parseKeyboards(_ text: String) -> [HIDKeyboardService] {
        var out: [HIDKeyboardService] = []
        var inServices = false
        func number(_ s: Substring) -> Int? { s.hasPrefix("0x") ? Int(s.dropFirst(2), radix: 16) : Int(s) }
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Services:") { inServices = true; continue }
            if line.hasPrefix("Devices:") { inServices = false; continue }
            guard inServices else { continue }
            let t = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard t.count >= 6, let v = number(t[0]), let p = number(t[1]), let l = number(t[2]), let page = number(t[3]), let usage = number(t[4]) else { continue }
            guard page == 1, usage == 6 else { continue }
            out.append(HIDKeyboardService(registryID: normalisedID(String(t[5])), vendorID: v, productID: p, locationID: l, usagePage: page, usage: usage,
                                          name: t.dropFirst(6).joined(separator: " ")))
        }
        return out
    }

    /// The keyboards Perch maps: every keyboard `hidutil` lists that answered, without the ones it must leave alone.
    public static func mappable(_ keyboards: [HIDKeyboardService], mappings: [String: [[String: Int]]]) -> [HIDKeyboardService] {
        keyboards.filter { mappings[$0.registryID] != nil && !$0.isOffLimits }
    }

    /// What to change so that every keyboard has Perch's entry for `source` (or none, with `source` nil) and keeps everything else it had. Keyboards that
    /// are already right are not in the result. Keyboards that look the same to `--matching` (same vendor, product and location) are treated as one, with the
    /// entries they have between them.
    public static func plan(source: HyperSource?, mappings: [String: [[String: Int]]], keyboards: [HIDKeyboardService]) -> [HIDMappingChange] {
        var groups: [(key: String, services: [HIDKeyboardService])] = []
        // A keyboard that is not Perch's to touch (Karabiner's virtual one) is never in a group, so it is never read-modified-written, cleared or counted.
        for k in keyboards where mappings[k.registryID] != nil && !k.isOffLimits {
            let key = matching(for: k)
            if let i = groups.firstIndex(where: { $0.key == key }) { groups[i].services.append(k) } else { groups.append((key, [k])) }
        }
        var out: [HIDMappingChange] = []
        for group in groups {
            var existing: [[String: Int]] = []
            for s in group.services { for e in mappings[s.registryID] ?? [] where !existing.contains(e) { existing.append(e) } }
            // One keyboard of the group may be right and another not: change the group unless every one already is.
            let target = source.map { HyperKeyMapping.merged(existing: existing, adding: $0) } ?? HyperKeyMapping.removed(existing: existing)
            let allRight = group.services.allSatisfy { mappings[$0.registryID] == target }
            if !allRight { out.append(HIDMappingChange(matching: group.key, mapping: target, registryIDs: group.services.map(\.registryID))) }
        }
        return out
    }

    static func matching(for k: HIDKeyboardService) -> String {
        "{\"VendorID\":\(k.vendorID),\"ProductID\":\(k.productID),\"LocationID\":\(k.locationID),\"PrimaryUsagePage\":\(k.usagePage),\"PrimaryUsage\":\(k.usage)}"
    }

    /// The `--set` argument for a list: `{"UserKeyMapping":[{"HIDKeyboardModifierMappingDst":...,"HIDKeyboardModifierMappingSrc":...}]}`.
    public static func setArgument(_ mapping: [[String: Int]]) -> String {
        let entries = mapping.map { e in
            "{\"\(HyperKeyMapping.dstKey)\":\(e[HyperKeyMapping.dstKey] ?? 0),\"\(HyperKeyMapping.srcKey)\":\(e[HyperKeyMapping.srcKey] ?? 0)}"
        }
        return "{\"UserKeyMapping\":[\(entries.joined(separator: ","))]}"
    }

    /// Whether any keyboard has an entry of Perch's, for knowing there is something to take away.
    public static func hasPerchsEntry(_ mappings: [String: [[String: Int]]]) -> Bool {
        mappings.values.contains { $0.contains(where: HyperKeyMapping.isPerchs) }
    }
}
