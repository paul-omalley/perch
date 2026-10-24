import Foundation

/// RMK's native key actions: what the Ergohaven Velvet's firmware (RMK) can store at a key position that a 16-bit QMK keycode cannot say.
///
/// Written from the public `rmk-types` crate (Ergohaven's fork of RMK, MIT or Apache-2.0, at the revision Entropy pins). The wire form is
/// **postcard**: an enum is its position in the declaration as a varint, a `u8` is one byte, a `u16` or `u32` is a varint, a struct is its fields in
/// order. The real bytes of every case are in `docs/fixtures/rmk/keyaction-golden.tsv` (made by `tools/rmkvec`), and the tests decode and encode all of them.
///
/// Nothing here is ever lost: a payload this code cannot read, or that would not encode back to the same bytes, is kept as `.raw`.
public enum RMK {

    // MARK: Modifiers

    /// A set of modifier keys, one bit each: left Control, Shift, Alt, GUI (bits 0 to 3), then the right-hand four (bits 4 to 7).
    public struct Mods: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let leftControl = Mods(rawValue: 0x01), leftShift = Mods(rawValue: 0x02), leftAlt = Mods(rawValue: 0x04), leftGui = Mods(rawValue: 0x08)
        public static let rightControl = Mods(rawValue: 0x10), rightShift = Mods(rawValue: 0x20), rightAlt = Mods(rawValue: 0x40), rightGui = Mods(rawValue: 0x80)

        public var left: UInt8 { rawValue & 0x0F }
        public var right: UInt8 { rawValue >> 4 }

        /// Perch's own modifier set (four modifiers and a right-hand flag), when every modifier is on one hand. Nil for a mix of hands.
        public var perch: QMKKeycode.Mods? {
            if left != 0 && right != 0 { return nil }
            if right != 0 { return QMKKeycode.Mods(rawValue: right | 0x10) }
            return QMKKeycode.Mods(rawValue: left)
        }

        /// Modifiers from Perch's set: the right-hand flag moves the four to the right-hand bits.
        public init(perch mods: QMKKeycode.Mods) {
            let four = mods.rawValue & 0x0F
            self.init(rawValue: mods.contains(.right) ? four << 4 : four)
        }

        /// The names the golden file uses: `LCtrl+LShift`, or `none`.
        public var rustName: String {
            let names = ["LCtrl", "LShift", "LAlt", "LGui", "RCtrl", "RShift", "RAlt", "RGui"]
            let parts = (0..<8).filter { rawValue & (1 << $0) != 0 }.map { names[$0] }
            return parts.isEmpty ? "none" : parts.joined(separator: "+")
        }

        /// "⌃⇧" on a Mac, "Ctrl+Shift" on a PC; right-hand keys carry an R. Empty for none.
        public func text(_ naming: KeyNaming) -> String {
            func part(_ bits: UInt8, right: Bool) -> String {
                let m = QMKKeycode.Mods(rawValue: bits | (right ? 0x10 : 0))
                return m.text(naming)
            }
            let l = left != 0 ? part(left, right: false) : "", r = right != 0 ? part(right, right: true) : ""
            if l.isEmpty || r.isEmpty { return l + r }
            return naming == .mac ? l + " " + r : l + "+" + r
        }
    }

    // MARK: Key codes

    /// A key code. Each case holds the variant's position in the firmware's list (what postcard writes), so a key this table has not met still survives.
    public enum KeyCode: Hashable, Sendable {
        case hid(Int)          // a keyboard key (also the modifier keys, media keys written as keyboard codes, and mouse keys)
        case consumer(Int)     // a consumer-page key (play, volume, browser and so on)
        case system(Int)       // power, sleep, wake and the like
    }

    // MARK: Morse profile

    /// How a tap-hold or morse key decides tap from hold: one 32-bit number the firmware packs (mode, gap timeout, unilateral tap, flow tap, hold timeout).
    public struct MorseProfile: Hashable, Sendable {
        public var raw: UInt32
        public init(raw: UInt32 = 0) { self.raw = raw }
        public enum Mode: String, Sendable, CaseIterable { case permissiveHold = "PermissiveHold", holdOnOtherPress = "HoldOnOtherPress", normal = "Normal" }

        private static let timeoutMask: UInt32 = 0x1FFF

        /// Bits 31 and 30: 01 permissive hold, 10 hold on other press, 11 normal, 00 the keyboard's own default.
        public var mode: Mode? {
            get {
                switch raw & 0xC000_0000 {
                case 0xC000_0000: return .normal
                case 0x8000_0000: return .holdOnOtherPress
                case 0x4000_0000: return .permissiveHold
                default: return nil
                }
            }
            set {
                raw &= ~0xC000_0000
                switch newValue {
                case .normal: raw |= 0xC000_0000
                case .holdOnOtherPress: raw |= 0x8000_0000
                case .permissiveHold: raw |= 0x4000_0000
                case nil: break
                }
            }
        }
        /// Bits 16 and 15: 11 yes, 10 no, anything else the keyboard's default.
        public var unilateralTap: Bool? {
            get { Self.tri(raw, shift: 15) }
            set { raw = Self.setTri(raw, shift: 15, newValue) }
        }
        /// Bits 14 and 13: 11 yes, 10 no, anything else the keyboard's default.
        public var flowTap: Bool? {
            get { Self.tri(raw, shift: 13) }
            set { raw = Self.setTri(raw, shift: 13, newValue) }
        }
        /// Bits 12 to 0, in milliseconds (0 is the keyboard's default, 8191 the most).
        public var holdTimeout: Int? {
            get { let t = Int(raw & Self.timeoutMask); return t == 0 ? nil : t }
            set { raw = (raw & ~Self.timeoutMask) | UInt32(min(max(newValue ?? 0, 0), Int(Self.timeoutMask))) }
        }
        /// Bits 29 to 17, in milliseconds (0 is the keyboard's default, 8191 the most).
        public var gapTimeout: Int? {
            get { let t = Int((raw >> 17) & Self.timeoutMask); return t == 0 ? nil : t }
            set { raw = (raw & ~(Self.timeoutMask << 17)) | UInt32(min(max(newValue ?? 0, 0), Int(Self.timeoutMask))) << 17 }
        }
        public var isDefault: Bool { raw == 0 }

        private static func tri(_ raw: UInt32, shift: UInt32) -> Bool? {
            switch (raw >> shift) & 3 { case 3: return true; case 2: return false; default: return nil }
        }
        private static func setTri(_ raw: UInt32, shift: UInt32, _ value: Bool?) -> UInt32 {
            let cleared = raw & ~(3 << shift)
            switch value { case true?: return cleared | 3 << shift; case false?: return cleared | 2 << shift; case nil: return cleared }
        }

        /// The form the golden file names a profile by.
        public var rustName: String {
            func b(_ v: Bool?) -> String { v.map { $0 ? "T" : "F" } ?? "-" }
            func n(_ v: Int?) -> String { v.map(String.init) ?? "-" }
            return "P(uni=\(b(unilateralTap)),flow=\(b(flowTap)),mode=\(mode?.rawValue ?? "-"),hold=\(n(holdTimeout)),gap=\(n(gapTimeout)))"
        }
    }

    // MARK: Actions

    /// One thing a key can do (RMK's `Action`).
    public enum Action: Hashable, Sendable {
        case no
        case key(KeyCode)
        case modifier(Mods)
        case keyWithModifier(hid: Int, mods: Mods)
        case layerOn(UInt8)
        case layerOnWithModifier(UInt8, Mods)
        case layerOff(UInt8)
        case layerToggle(UInt8)
        case defaultLayer(UInt8)
        case layerToggleOnly(UInt8)
        case triLayerLower
        case triLayerUpper
        case triggerMacro(UInt8)
        case oneShotLayer(UInt8)
        case oneShotModifier(Mods)
        case oneShotKey(hid: Int)
        case light(Int)
        case keyboardControl(Int)
        case special(Int)
        case user(UInt8)
        case persistentDefaultLayer(UInt8)
    }

    /// What is stored at a key position (RMK's `KeyAction`).
    public enum KeyAction: Hashable, Sendable {
        case no
        case transparent
        case single(Action)
        /// Pressed and let go at once, without waiting for the key to be released.
        case tap(Action)
        /// The first action on a tap, the second on a hold, decided by the profile.
        case tapHold(tap: Action, hold: Action, profile: MorseProfile)
        /// A reference to morse (tap dance) entry `n`, whose actions are set on the Combos & More page.
        case morse(UInt8)
        /// A payload this code does not know how to read, kept exactly as the keyboard sent it.
        case raw([UInt8])

        public var isRaw: Bool { if case .raw = self { return true }; return false }
    }
}

// MARK: - Postcard

/// The little of postcard this needs: bytes, and unsigned varints (seven bits a byte, low part first, the high bit says more follow).
struct PostcardReader {
    let bytes: [UInt8]
    var position = 0
    init(_ bytes: [UInt8]) { self.bytes = bytes }
    var atEnd: Bool { position >= bytes.count }

    mutating func byte() -> UInt8? {
        guard position < bytes.count else { return nil }
        defer { position += 1 }
        return bytes[position]
    }

    /// A `u32` varint: at most five bytes, and the fifth may only use four bits.
    mutating func varint() -> UInt32? {
        var value: UInt32 = 0
        for i in 0..<5 {
            guard let b = byte() else { return nil }
            if i == 4 && b > 0x0F { return nil }
            value |= UInt32(b & 0x7F) << (7 * UInt32(i))
            if b & 0x80 == 0 { return value }
        }
        return nil
    }
}

func postcardPutVarint(_ value: UInt32, into out: inout [UInt8]) {
    var v = value
    while v >= 0x80 { out.append(UInt8(v & 0x7F) | 0x80); v >>= 7 }
    out.append(UInt8(v))
}

// MARK: - Decoding and encoding

extension RMK.KeyCode {
    fileprivate static func read(_ r: inout PostcardReader) -> RMK.KeyCode? {
        guard let family = r.varint(), let index = r.varint() else { return nil }
        switch family {
        case 0: return .hid(Int(index))
        case 1: return .consumer(Int(index))
        case 2: return .system(Int(index))
        default: return nil
        }
    }

    fileprivate func write(into out: inout [UInt8]) {
        switch self {
        case .hid(let i): out.append(0); postcardPutVarint(UInt32(i), into: &out)
        case .consumer(let i): out.append(1); postcardPutVarint(UInt32(i), into: &out)
        case .system(let i): out.append(2); postcardPutVarint(UInt32(i), into: &out)
        }
    }
}

extension RMK.Action {
    fileprivate static func read(_ r: inout PostcardReader) -> RMK.Action? {
        guard let variant = r.varint() else { return nil }
        func number() -> UInt8? { r.byte() }
        func mods() -> RMK.Mods? { r.byte().map { RMK.Mods(rawValue: $0) } }
        func index() -> Int? { r.varint().map { Int($0) } }
        switch variant {
        case 0: return RMK.Action.no
        case 1: return RMK.KeyCode.read(&r).map { .key($0) }
        case 2: return mods().map { .modifier($0) }
        case 3:
            guard let k = index(), let m = mods() else { return nil }
            return .keyWithModifier(hid: k, mods: m)
        case 4: return number().map { .layerOn($0) }
        case 5:
            guard let n = number(), let m = mods() else { return nil }
            return .layerOnWithModifier(n, m)
        case 6: return number().map { .layerOff($0) }
        case 7: return number().map { .layerToggle($0) }
        case 8: return number().map { .defaultLayer($0) }
        case 9: return number().map { .layerToggleOnly($0) }
        case 10: return .triLayerLower
        case 11: return .triLayerUpper
        case 12: return number().map { .triggerMacro($0) }
        case 13: return number().map { .oneShotLayer($0) }
        case 14: return mods().map { .oneShotModifier($0) }
        case 15: return index().map { .oneShotKey(hid: $0) }
        case 16: return index().map { .light($0) }
        case 17: return index().map { .keyboardControl($0) }
        case 18: return index().map { .special($0) }
        case 19: return number().map { .user($0) }
        case 20: return number().map { .persistentDefaultLayer($0) }
        default: return nil
        }
    }

    fileprivate func write(into out: inout [UInt8]) {
        func variant(_ n: UInt32) { postcardPutVarint(n, into: &out) }
        switch self {
        case .no: variant(0)
        case .key(let k): variant(1); k.write(into: &out)
        case .modifier(let m): variant(2); out.append(m.rawValue)
        case .keyWithModifier(let k, let m): variant(3); postcardPutVarint(UInt32(k), into: &out); out.append(m.rawValue)
        case .layerOn(let n): variant(4); out.append(n)
        case .layerOnWithModifier(let n, let m): variant(5); out.append(n); out.append(m.rawValue)
        case .layerOff(let n): variant(6); out.append(n)
        case .layerToggle(let n): variant(7); out.append(n)
        case .defaultLayer(let n): variant(8); out.append(n)
        case .layerToggleOnly(let n): variant(9); out.append(n)
        case .triLayerLower: variant(10)
        case .triLayerUpper: variant(11)
        case .triggerMacro(let n): variant(12); out.append(n)
        case .oneShotLayer(let n): variant(13); out.append(n)
        case .oneShotModifier(let m): variant(14); out.append(m.rawValue)
        case .oneShotKey(let k): variant(15); postcardPutVarint(UInt32(k), into: &out)
        case .light(let i): variant(16); postcardPutVarint(UInt32(i), into: &out)
        case .keyboardControl(let i): variant(17); postcardPutVarint(UInt32(i), into: &out)
        case .special(let i): variant(18); postcardPutVarint(UInt32(i), into: &out)
        case .user(let n): variant(19); out.append(n)
        case .persistentDefaultLayer(let n): variant(20); out.append(n)
        }
    }

    /// The bytes of this action on its own.
    public var bytes: [UInt8] { var out: [UInt8] = []; write(into: &out); return out }
}

extension RMK.KeyAction {
    /// Read a payload. Always returns something: anything this code cannot read exactly, or that would not encode back to the same bytes, comes back as `.raw`.
    public static func decode(_ payload: [UInt8]) -> RMK.KeyAction {
        var r = PostcardReader(payload)
        guard let parsed = parse(&r), r.atEnd, parsed.bytes == payload else { return .raw(payload) }
        return parsed
    }

    private static func parse(_ r: inout PostcardReader) -> RMK.KeyAction? {
        guard let variant = r.varint() else { return nil }
        switch variant {
        case 0: return RMK.KeyAction.no
        case 1: return .transparent
        case 2: return RMK.Action.read(&r).map { .single($0) }
        case 3: return RMK.Action.read(&r).map { .tap($0) }
        case 4:
            guard let tap = RMK.Action.read(&r), let hold = RMK.Action.read(&r), let profile = r.varint() else { return nil }
            return .tapHold(tap: tap, hold: hold, profile: RMK.MorseProfile(raw: profile))
        case 5: return r.byte().map { .morse($0) }
        default: return nil
        }
    }

    /// The firmware's own bytes for this action: what goes in the payload of `08 E8 03` (set) and what a scan returns.
    public var bytes: [UInt8] {
        var out: [UInt8] = []
        switch self {
        case .no: out.append(0)
        case .transparent: out.append(1)
        case .single(let a): out.append(2); a.write(into: &out)
        case .tap(let a): out.append(3); a.write(into: &out)
        case .tapHold(let tap, let hold, let profile):
            out.append(4); tap.write(into: &out); hold.write(into: &out); postcardPutVarint(profile.raw, into: &out)
        case .morse(let n): out.append(5); out.append(n)
        case .raw(let bytes): return bytes
        }
        return out
    }

    /// The most a frame can carry: 32 bytes less the eight of header in a set.
    public static let maxPayload = 24
    public var fitsInFrame: Bool { bytes.count <= Self.maxPayload }
}
