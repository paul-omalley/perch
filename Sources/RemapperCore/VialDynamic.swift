import Foundation

/// The four kinds of dynamic entry a Vial keyboard can hold. Each has a get and a set command under `FE 0D`, an index, and a fixed entry size.
public enum VialDynamicKind: String, CaseIterable, Identifiable, Sendable {
    case tapDance, combo, keyOverride, altRepeat
    public var id: String { rawValue }

    public var getOp: UInt8 { switch self { case .tapDance: return 0x01; case .combo: return 0x03; case .keyOverride: return 0x05; case .altRepeat: return 0x07 } }
    public var setOp: UInt8 { getOp + 1 }
    /// The entry's bytes on the wire.
    public var entrySize: Int { self == .altRepeat ? 6 : 10 }

    public var title: String {
        switch self { case .tapDance: return "Tap dance"; case .combo: return "Combos"; case .keyOverride: return "Key overrides"; case .altRepeat: return "Alt repeat" }
    }
    public var singular: String {
        switch self { case .tapDance: return "tap dance"; case .combo: return "combo"; case .keyOverride: return "key override"; case .altRepeat: return "alt repeat key" }
    }

    /// How many slots the keyboard has of this kind.
    public func count(in counts: Vial.DynamicCounts) -> Int {
        switch self { case .tapDance: return counts.tapDance; case .combo: return counts.combos; case .keyOverride: return counts.keyOverrides; case .altRepeat: return counts.altRepeat }
    }

    /// An entry with every byte zero (what a cleared slot holds).
    public var blank: VialDynamicEntry { VialDynamicEntry(kind: self, bytes: [UInt8](repeating: 0, count: entrySize))! }
}

private func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
private func le(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }

/// One slot, as the keyboard stores it. Layouts (Vial's own protocol, little-endian):
/// tap dance `on_tap, on_hold, on_double_tap, on_tap_hold, tapping_term` (5 x u16); combo `input x4, output` (5 x u16);
/// key override `trigger, replacement, layers` (3 x u16) then `trigger_mods, negative_mod_mask, suppressed_mods, options` (4 x u8);
/// alt repeat `keycode, alt_keycode` (2 x u16) then `allowed_mods, options` (2 x u8).
public enum VialEntryValue: Equatable, Sendable {
    case tapDance(onTap: UInt16, onHold: UInt16, onDoubleTap: UInt16, onTapHold: UInt16, tappingTerm: UInt16)
    case combo(keys: [UInt16], output: UInt16)
    case keyOverride(trigger: UInt16, replacement: UInt16, layers: UInt16, triggerMods: UInt8, negativeModMask: UInt8, suppressedMods: UInt8, options: UInt8)
    case altRepeat(keycode: UInt16, altKeycode: UInt16, allowedMods: UInt8, options: UInt8)
}

public struct VialDynamicEntry: Equatable, Sendable {
    public let kind: VialDynamicKind
    public var value: VialEntryValue

    public init(kind: VialDynamicKind, value: VialEntryValue) { self.kind = kind; self.value = value }

    /// Nil when there are too few bytes for the kind.
    public init?(kind: VialDynamicKind, bytes b: [UInt8]) {
        guard b.count >= kind.entrySize else { return nil }
        self.kind = kind
        switch kind {
        case .tapDance: value = .tapDance(onTap: u16(b, 0), onHold: u16(b, 2), onDoubleTap: u16(b, 4), onTapHold: u16(b, 6), tappingTerm: u16(b, 8))
        case .combo: value = .combo(keys: [u16(b, 0), u16(b, 2), u16(b, 4), u16(b, 6)], output: u16(b, 8))
        case .keyOverride: value = .keyOverride(trigger: u16(b, 0), replacement: u16(b, 2), layers: u16(b, 4), triggerMods: b[6], negativeModMask: b[7], suppressedMods: b[8], options: b[9])
        case .altRepeat: value = .altRepeat(keycode: u16(b, 0), altKeycode: u16(b, 2), allowedMods: b[4], options: b[5])
        }
    }

    /// From a get reply (status 0, then the entry).
    public init?(kind: VialDynamicKind, reply: [UInt8]) {
        guard let bytes = Vial.dynamicEntryBytes(from: reply, kind: kind) else { return nil }
        self.init(kind: kind, bytes: bytes)
    }

    public var bytes: [UInt8] {
        switch value {
        case .tapDance(let a, let b, let c, let d, let e): return [a, b, c, d, e].flatMap(le)
        case .combo(let keys, let out): return (Array(keys.prefix(4)) + [UInt16](repeating: 0, count: max(0, 4 - keys.count)) + [out]).flatMap(le)
        case .keyOverride(let t, let r, let l, let tm, let nm, let sm, let o): return le(t) + le(r) + le(l) + [tm, nm, sm, o]
        case .altRepeat(let k, let a, let m, let o): return le(k) + le(a) + [m, o]
        }
    }

    // MARK: Options

    /// Key override option bits (Vial's): bit 0 trigger down, 1 required mod down, 2 negative mod up, 3 one mod, 4 no re-register, 5 no unregister on other key, 7 enabled.
    public static let overrideEnabledBit: UInt8 = 0x80
    /// Alt repeat option bits: bit 0 default to this alt key, 1 bidirectional, 2 ignore mod handedness, 3 enabled.
    public static let altRepeatEnabledBit: UInt8 = 0x08

    /// Nothing is set in this slot (the keycodes are zero). An override or alt repeat key counts as empty even if only its options are set.
    public var isEmpty: Bool {
        switch value {
        case .tapDance(let a, let b, let c, let d, _): return [a, b, c, d].allSatisfy { $0 == 0 }
        case .combo(let keys, let out): return keys.allSatisfy { $0 == 0 } && out == 0
        case .keyOverride(let t, let r, _, _, _, _, _): return t == 0 && r == 0
        case .altRepeat(let k, let a, _, _): return k == 0 && a == 0
        }
    }

    /// Whether the slot is switched on, for the kinds that have a switch (the others are on when they hold something).
    public var isEnabled: Bool {
        switch value {
        case .keyOverride(_, _, _, _, _, _, let o): return o & Self.overrideEnabledBit != 0
        case .altRepeat(_, _, _, let o): return o & Self.altRepeatEnabledBit != 0
        default: return !isEmpty
        }
    }

    /// Every keycode the slot holds, for the editor's fields.
    public var keycodes: [UInt16] {
        switch value {
        case .tapDance(let a, let b, let c, let d, _): return [a, b, c, d]
        case .combo(let keys, let out): return keys + [out]
        case .keyOverride(let t, let r, _, _, _, _, _): return [t, r]
        case .altRepeat(let k, let a, _, _): return [k, a]
        }
    }

    // MARK: Summary

    /// The modifier mask as text: left-hand bits 0 to 3 are Ctrl, Shift, Alt, Gui; the right-hand ones are bits 4 to 7. Symbols on a Mac.
    public static func modsText(_ mask: UInt8, naming: KeyNaming = .mac) -> String {
        let left: [(UInt8, String, String)] = [(0x01, "⌃", "Ctrl"), (0x02, "⇧", "Shift"), (0x04, "⌥", "Alt"), (0x08, "⌘", "Win")]
        func text(_ bits: UInt8, prefix: String) -> [String] {
            left.filter { bits & $0.0 != 0 }.map { naming == .mac ? prefix + $0.1 : prefix + $0.2 }
        }
        let parts = text(mask & 0x0F, prefix: "") + text(mask >> 4, prefix: "R")
        return naming == .mac ? parts.joined() : parts.joined(separator: "+")
    }

    /// A line for the list, such as "A + S → Esc". `label` names a keycode the way the keymap does.
    public func summary(label: (UInt16) -> String, naming: KeyNaming = .mac) -> String {
        if isEmpty { return "Empty" }
        func name(_ code: UInt16) -> String { code == 0 ? "none" : label(code) }
        switch value {
        case .tapDance(let a, let b, let c, let d, let term):
            var parts: [String] = []
            if a != 0 { parts.append("Tap \(name(a))") }
            if b != 0 { parts.append("Hold \(name(b))") }
            if c != 0 { parts.append("Double \(name(c))") }
            if d != 0 { parts.append("Tap and hold \(name(d))") }
            return parts.joined(separator: ", ") + (term != 0 ? " (\(term) ms)" : "")
        case .combo(let keys, let out):
            return keys.filter { $0 != 0 }.map(name).joined(separator: " + ") + " → " + name(out)
        case .keyOverride(let t, let r, _, let tm, _, _, let o):
            let mods = Self.modsText(tm, naming: naming)
            let from = (mods.isEmpty ? "" : mods + (naming == .mac ? "" : "+")) + name(t)
            return from + " → " + name(r) + (o & Self.overrideEnabledBit == 0 ? " (off)" : "")
        case .altRepeat(let k, let a, _, let o):
            return name(k) + " → " + name(a) + (o & Self.altRepeatEnabledBit == 0 ? " (off)" : "")
        }
    }
}
