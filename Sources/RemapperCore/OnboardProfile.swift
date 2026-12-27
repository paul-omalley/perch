import Foundation

/// CRC-16/CCITT (polynomial 0x1021, starting at 0xFFFF), the checksum Logitech gaming mice keep
/// in the last two bytes of every onboard-memory sector.
public enum CRC16 {
    public static func ccitt(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return crc
    }
}

/// What a button does when its onboard profile runs on its own, in the four bytes the mouse
/// keeps for it. Anything this does not recognise is kept as `raw` and written back untouched.
public enum OnboardButtonAction: Equatable, Sendable {
    case none
    /// A mouse button, as a bit mask: 1 left, 2 right, 4 middle, 8 back, 16 forward.
    case mouseButton(UInt16)
    /// A keyboard key with modifiers (the USB HID modifier byte and key usage).
    case key(modifiers: UInt8, usage: UInt8)
    /// A media key, by USB HID consumer usage.
    case consumer(UInt16)
    /// One of the mouse's own functions (cycle DPI, switch profile...).
    case function(code: UInt8, data: UInt8)
    case raw([UInt8])

    public init(bytes b: [UInt8]) {
        guard b.count == 4 else { self = .raw(b); return }
        switch (b[0], b[1]) {
        case (0x80, 0x00): self = .none
        case (0x80, 0x01): self = .mouseButton(UInt16(b[2]) << 8 | UInt16(b[3]))
        case (0x80, 0x02): self = .key(modifiers: b[2], usage: b[3])
        case (0x80, 0x03): self = .consumer(UInt16(b[2]) << 8 | UInt16(b[3]))
        case (0x90, _): self = .function(code: b[1], data: b[3])
        default: self = .raw(b)
        }
    }

    public var bytes: [UInt8] {
        switch self {
        case .none: return [0x80, 0x00, 0xFF, 0xFF]
        case .mouseButton(let mask): return [0x80, 0x01, UInt8(mask >> 8), UInt8(mask & 0xFF)]
        case .key(let modifiers, let usage): return [0x80, 0x02, modifiers, usage]
        case .consumer(let usage): return [0x80, 0x03, UInt8(usage >> 8), UInt8(usage & 0xFF)]
        case .function(let code, let data): return [0x90, code, 0xFF, data]
        case .raw(let b): return b
        }
    }
}

/// One entry of the mouse's resolution table.
public struct OnboardDPIStep: Equatable, Sendable {
    public var x: Int
    public var y: Int
    /// The lift-off distance setting stored with it.
    public var lod: UInt8
    public init(x: Int, y: Int, lod: UInt8) { self.x = x; self.y = y; self.lod = lod }
}

/// A profile sector of the PRO X2 SUPERSTRIKE (profile format 8): 255 bytes, the last two a CRC.
///
/// The layout below is what was read from that mouse, checked by recomputing the CRC of every
/// populated sector, and by writing nothing it does not understand: every byte outside the fields
/// named here is kept exactly as read. It is **not** a published format and has been seen on one
/// model only, so other mice must not use it.
///
///     0x00  report rate (Logitech's extended index: 3 is 1 ms)
///     0x01  default resolution step    0x02  shift resolution step
///     0x04  five steps of five bytes: x (2, little endian), y (2), lift-off distance (1)
///     0x30  five buttons of four bytes: G1 left, G2 right, G3 middle, G4 back, G5 forward
public struct OnboardProfileV8: Equatable, Sendable {
    public static let sectorSize = 255
    public static let stepCount = 5
    public static let buttonCount = 5
    private static let dpiOffset = 4
    private static let buttonOffset = 0x30

    /// The sector exactly as it stands, CRC included.
    public private(set) var bytes: [UInt8]

    /// Nil unless this is a full sector whose CRC checks out.
    public init?(sector: [UInt8]) {
        guard sector.count == Self.sectorSize else { return nil }
        let stored = UInt16(sector[Self.sectorSize - 2]) << 8 | UInt16(sector[Self.sectorSize - 1])
        guard stored == CRC16.ccitt(Array(sector.dropLast(2))) else { return nil }
        bytes = sector
    }

    public var reportRateIndex: Int {
        get { Int(bytes[0]) }
        set { bytes[0] = UInt8(clamping: newValue) }
    }

    public var defaultStep: Int {
        get { Int(bytes[1]) }
        set { bytes[1] = UInt8(clamping: min(max(newValue, 0), Self.stepCount - 1)) }
    }

    public var shiftStep: Int {
        get { Int(bytes[2]) }
        set { bytes[2] = UInt8(clamping: min(max(newValue, 0), Self.stepCount - 1)) }
    }

    public var steps: [OnboardDPIStep] {
        get {
            (0..<Self.stepCount).map { i in
                let o = Self.dpiOffset + i * 5
                return OnboardDPIStep(x: Int(bytes[o]) | Int(bytes[o + 1]) << 8,
                                      y: Int(bytes[o + 2]) | Int(bytes[o + 3]) << 8, lod: bytes[o + 4])
            }
        }
        set {
            for (i, step) in newValue.prefix(Self.stepCount).enumerated() {
                let o = Self.dpiOffset + i * 5
                let x = min(max(step.x, 100), 32000), y = min(max(step.y, 100), 32000)
                bytes[o] = UInt8(x & 0xFF); bytes[o + 1] = UInt8(x >> 8)
                bytes[o + 2] = UInt8(y & 0xFF); bytes[o + 3] = UInt8(y >> 8)
                bytes[o + 4] = step.lod
            }
        }
    }

    public var buttons: [OnboardButtonAction] {
        get {
            (0..<Self.buttonCount).map { i in
                let o = Self.buttonOffset + i * 4
                return OnboardButtonAction(bytes: Array(bytes[o..<o + 4]))
            }
        }
        set {
            for (i, action) in newValue.prefix(Self.buttonCount).enumerated() {
                let o = Self.buttonOffset + i * 4
                bytes.replaceSubrange(o..<o + 4, with: action.bytes)
            }
        }
    }

    /// The sector ready to write: the same bytes with the CRC worked out afresh.
    public func serialised() -> [UInt8] {
        var out = Array(bytes.dropLast(2))
        let crc = CRC16.ccitt(out)
        out.append(UInt8(crc >> 8)); out.append(UInt8(crc & 0xFF))
        return out
    }
}

// MARK: - From Perch's buttons to the mouse's

/// What of Perch's configuration for a mouse can run on the mouse itself. Only single presses of
/// a mouse button, a keyboard shortcut or a media key can: anything that needs Perch to think
/// (gestures, effects, window snapping, OCR...) cannot, and is listed as skipped.
public enum OnboardExport {
    public struct Plan: Equatable, Sendable {
        /// One per button, in order.
        public var actions: [OnboardButtonAction]
        /// Buttons whose Perch action cannot run on the mouse: (button number from 1, what it does).
        public var skipped: [(button: Int, title: String)]

        public static func == (a: Plan, b: Plan) -> Bool {
            a.actions == b.actions && a.skipped.map(\.button) == b.skipped.map(\.button)
        }
    }

    /// `bindings` are the ones in force for the mouse; a button with none keeps its normal job.
    public static func plan(from bindings: ResolvedBindings, buttons: Int = OnboardProfileV8.buttonCount) -> Plan {
        var actions: [OnboardButtonAction] = []
        var skipped: [(Int, String)] = []
        for i in 0..<buttons {
            let normal = OnboardButtonAction.mouseButton(UInt16(1) << UInt16(i))
            guard let binding = bindings.binding(for: Trigger(.hidBit, i)) else { actions.append(normal); continue }
            if let action = action(for: binding.action) {
                actions.append(action)
            } else {
                actions.append(normal)
                skipped.append((i + 1, title(for: binding)))
            }
        }
        return Plan(actions: actions, skipped: skipped)
    }

    private static func title(for binding: ButtonBinding) -> String {
        ActionCatalog.title(for: ButtonRow(binding: binding).actionID)
    }

    /// The onboard equivalent of an action, or nil when the mouse cannot do it alone.
    public static func action(for spec: ActionSpec) -> OnboardButtonAction? {
        switch spec.kind {
        case .none:
            return OnboardButtonAction.none
        case .mouseClick:
            guard spec.clickCount ?? 1 == 1, let b = spec.button, (0...4).contains(b) else { return nil }
            return .mouseButton(UInt16(1) << UInt16(b))
        case .shortcut:
            let spec = spec.translatedForMac
            guard let code = spec.keyCode, let usage = hidUsage(forMacKeyCode: code) else { return nil }
            return .key(modifiers: modifierByte(spec.modifiers ?? []), usage: usage)
        case .media:
            guard let name = spec.mediaKey, let usage = consumerUsage[name] else { return nil }
            return .consumer(usage)
        case .system:
            // Mission Control's own shortcut is Control+Up Arrow.
            if spec.systemAction == "missionControl" { return .key(modifiers: 0x01, usage: 0x52) }
            return nil
        default:
            return nil
        }
    }

    /// A short description of an onboard action, for the confirmation shown before saving.
    public static func describe(_ action: OnboardButtonAction) -> String {
        switch action {
        case .none: return "Does nothing"
        case .mouseButton(let mask):
            let names = [1: "Left click", 2: "Right click", 4: "Middle click", 8: "Back", 16: "Forward"]
            return names[Int(mask)] ?? "Mouse button"
        case .key(let modifiers, let usage):
            var parts: [String] = []
            if modifiers & 0x01 != 0 { parts.append("Control") }
            if modifiers & 0x04 != 0 { parts.append("Option") }
            if modifiers & 0x02 != 0 { parts.append("Shift") }
            if modifiers & 0x08 != 0 { parts.append("Command") }
            let key = hidKeyNames[usage] ?? String(format: "key 0x%02X", usage)
            return (parts + [key]).joined(separator: " + ")
        case .consumer(let usage):
            return consumerUsage.first { $0.value == usage }.map { "Media: \($0.key)" } ?? "Media key"
        case .function(let code, _): return "Mouse function \(code)"
        case .raw: return "Left as it is"
        }
    }

    private static let hidKeyNames: [UInt8: String] = {
        var m: [UInt8: String] = [0x28: "Return", 0x29: "Esc", 0x2A: "Delete", 0x2B: "Tab", 0x2C: "Space",
                                  0x4F: "Right Arrow", 0x50: "Left Arrow", 0x51: "Down Arrow", 0x52: "Up Arrow",
                                  0x4A: "Home", 0x4B: "Page Up", 0x4D: "End", 0x4E: "Page Down"]
        for i in 0..<26 { m[UInt8(0x04 + i)] = String(UnicodeScalar(UInt8(65 + i))) }
        for i in 0..<9 { m[UInt8(0x1E + i)] = "\(i + 1)" }
        m[0x27] = "0"
        for i in 0..<12 { m[UInt8(0x3A + i)] = "F\(i + 1)" }
        return m
    }()

    /// USB HID modifier byte: left Control 1, Shift 2, Alt/Option 4, GUI/Command 8.
    static func modifierByte(_ modifiers: [String]) -> UInt8 {
        var byte: UInt8 = 0
        for m in modifiers {
            switch m {
            case "control": byte |= 0x01
            case "shift": byte |= 0x02
            case "option", "alt": byte |= 0x04
            case "command": byte |= 0x08
            default: break
            }
        }
        return byte
    }

    static let consumerUsage: [String: UInt16] = [
        "playPause": 0x00CD, "next": 0x00B5, "previous": 0x00B6, "volumeUp": 0x00E9,
        "volumeDown": 0x00EA, "mute": 0x00E2, "brightnessUp": 0x006F, "brightnessDown": 0x0070,
    ]

    /// macOS virtual key code to USB HID keyboard usage, for the keys a shortcut is likely to use.
    public static func hidUsage(forMacKeyCode code: Int) -> UInt8? { macToHID[code] }

    private static let macToHID: [Int: UInt8] = {
        var m: [Int: UInt8] = [:]
        // Letters, in macOS key-code order, then their USB usages (A is 0x04).
        let letters: [(Int, Character)] = [(0, "a"), (11, "b"), (8, "c"), (2, "d"), (14, "e"), (3, "f"), (5, "g"), (4, "h"),
                                           (34, "i"), (38, "j"), (40, "k"), (37, "l"), (46, "m"), (45, "n"), (31, "o"), (35, "p"),
                                           (12, "q"), (15, "r"), (1, "s"), (17, "t"), (32, "u"), (9, "v"), (13, "w"), (7, "x"),
                                           (16, "y"), (6, "z")]
        for (code, ch) in letters { m[code] = UInt8(ch.asciiValue! - Character("a").asciiValue!) + 0x04 }
        // Digits 1...9 then 0.
        for (i, code) in [18, 19, 20, 21, 23, 22, 26, 28, 25, 29].enumerated() { m[code] = 0x1E + UInt8(i) }
        let others: [Int: UInt8] = [
            36: 0x28, 53: 0x29, 51: 0x2A, 48: 0x2B, 49: 0x2C, 27: 0x2D, 24: 0x2E, 33: 0x2F, 30: 0x30, 42: 0x31,
            41: 0x33, 39: 0x34, 50: 0x35, 43: 0x36, 47: 0x37, 44: 0x38,
            122: 0x3A, 120: 0x3B, 99: 0x3C, 118: 0x3D, 96: 0x3E, 97: 0x3F, 98: 0x40, 100: 0x41, 101: 0x42, 109: 0x43, 103: 0x44, 111: 0x45,
            115: 0x4A, 116: 0x4B, 117: 0x4C, 119: 0x4D, 121: 0x4E, 124: 0x4F, 123: 0x50, 125: 0x51, 126: 0x52,
        ]
        m.merge(others) { a, _ in a }
        return m
    }()
}
