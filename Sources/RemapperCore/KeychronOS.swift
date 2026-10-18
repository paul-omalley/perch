import Foundation

/// Keychron boards with a physical Mac/Windows switch keep two sets of layers in the keyboard: layers 0 and 1 (base, Fn) for the Mac
/// position, 2 and 3 for the Windows position. The switch only chooses which base layer is active (their firmware calls
/// `default_layer_set(1 << (active ? 2 : 0))` at start-up and whenever the switch moves), so nothing can move it from software; what Perch can do is
/// read which one is live and keep the two sets alike. Worked out from Keychron's open firmware; not yet confirmed on a board.
public enum KeychronOS {
    /// The layer that is active as the base: 0 (the Mac position) or 2 (the Windows position), from `KC_GET_DEFAULT_LAYER` (0xA3).
    public static func requestDefaultLayer() -> [UInt8] { VIA.pad([0xA3]) }

    public static func defaultLayer(from reply: [UInt8]) -> Int? {
        reply.count >= 2 && reply[0] == 0xA3 ? Int(reply[1]) : nil
    }

    // MARK: Layer pairs

    /// The layer that does the same job for the other system: 0 with 2, 1 with 3. Nil for a board with fewer than four layers or any other layer.
    public static func partner(of layer: Int, layerCount: Int) -> Int? {
        guard layerCount >= 4 else { return nil }
        switch layer {
        case 0: return 2
        case 1: return 3
        case 2: return 0
        case 3: return 1
        default: return nil
        }
    }

    public static func isWindows(_ layer: Int) -> Bool { layer == 2 || layer == 3 }

    /// "Mac", "Mac Fn", "Windows" or "Windows Fn"; nil for a layer outside the pairs.
    public static func name(of layer: Int, layerCount: Int) -> String? {
        guard layerCount >= 4 else { return nil }
        switch layer {
        case 0: return "Mac"
        case 1: return "Mac Fn"
        case 2: return "Windows"
        case 3: return "Windows Fn"
        default: return nil
        }
    }

    // MARK: Keychron's own Option and Command keycodes

    /// Keychron's layouts put Option and Command on their own custom keycodes (KC_LOPTN, KC_RCMMD and so on), which have no meaning on the Windows
    /// layers. Matched on the names in the board's definition: the index of each such custom key, and the standard key it stands for.
    public static func macModifierIndexes(custom: [(name: String, short: String?, title: String?)]) -> [Int: UInt16] {
        var found: [Int: UInt16] = [:]
        for (i, c) in custom.enumerated() {
            let t = [c.name, c.short, c.title].compactMap { $0 }.joined(separator: " ").lowercased()
            let left = t.contains("left") || t.contains("lopt") || t.contains("lcm"), right = t.contains("right") || t.contains("ropt") || t.contains("rcm")
            let option = t.contains("opt"), command = t.contains("command") || t.contains("cmd") || t.contains("cmm")
            guard left != right, option != command else { continue }
            found[i] = option ? (left ? 0x00E2 : 0x00E6) : (left ? 0x00E3 : 0x00E7)
        }
        return found
    }

    // MARK: Keeping the two sets alike

    public enum Mirrored: Equatable { case code(UInt16), skip }

    /// What to put on `target` so it does for its system what `code` does on `source`.
    /// - Layer keys (MO, TG, TO, OSL, DF, TT, LT, LM) that point at the source system's layers are pointed at the other system's.
    /// - Keychron's custom Option and Command keys become the standard Alt and GUI keys.
    /// - Other custom keys (Mission Control, Task View and the like) are left alone: `.skip`.
    /// - Everything else is copied as it is.
    public static func mirrored(_ code: UInt16, from source: Int, layerCount: Int, macModifiers: [Int: UInt16]) -> Mirrored {
        func other(_ n: Int) -> Int {
            // only layers of the source's own system are re-pointed
            isWindows(n) == isWindows(source) ? (partner(of: n, layerCount: layerCount) ?? n) : n
        }
        switch code {
        case 0x7E00...0x7E3F:
            if let standard = macModifiers[Int(code - 0x7E00)] { return .code(standard) }
            return .skip
        case 0x4000...0x4FFF:
            let n = Int((code >> 8) & 0xF)
            return .code((code & 0xF0FF) | UInt16(other(n) & 0xF) << 8)
        case 0x5000...0x51FF:
            let n = Int((code >> 5) & 0xF)
            return .code((code & ~0x01E0) | UInt16(other(n) & 0xF) << 5)
        case 0x5200...0x529F, 0x52C0...0x52DF:
            let n = Int(code & 0x1F)
            return .code((code & ~0x1F) | UInt16(other(n) & 0x1F))
        default:
            return .code(code)
        }
    }

    public struct Change: Equatable { public let layer: Int, row: Int, col: Int, code: UInt16 }

    /// The keys of `target` that differ from what mirroring `source` would put there.
    public static func plan(_ map: VIAKeymap, from source: Int, macModifiers: [Int: UInt16]) -> [Change] {
        guard let target = partner(of: source, layerCount: map.layers) else { return [] }
        var out: [Change] = []
        for row in 0..<map.rows {
            for col in 0..<map.cols {
                guard let code = map.code(layer: source, row: row, col: col), let now = map.code(layer: target, row: row, col: col) else { continue }
                if case .code(let want) = mirrored(code, from: source, layerCount: map.layers, macModifiers: macModifiers), want != now {
                    out.append(Change(layer: target, row: row, col: col, code: want))
                }
            }
        }
        return out
    }
}
