import Foundation

/// One step of a keyboard macro, as QMK stores it.
public enum MacroAction: Equatable, Sendable {
    /// Typed out as text (printable ASCII, tab and new line).
    case text(String)
    case tap(UInt16)
    case down(UInt16)
    case up(UInt16)
    /// Wait, in milliseconds.
    case delay(Int)
    /// Bytes this version of Perch does not understand, kept exactly so saving never damages them.
    case raw([UInt8])
}

/// Reads and writes the keyboard's macro buffer: every macro is a run of bytes ending in a zero byte. Plain bytes are
/// typed characters; byte 1 begins an action (tap, down, up, delay) followed by what it acts on.
public enum VIAMacros {
    static let prefix: UInt8 = 0x01
    static let tapCode: UInt8 = 0x01, downCode: UInt8 = 0x02, upCode: UInt8 = 0x03, delayCode: UInt8 = 0x04
    /// The same three with a 16-bit keycode (low byte first), for keys above 0xFF.
    static let tap16: UInt8 = 0x05, down16: UInt8 = 0x06, up16: UInt8 = 0x07

    public static let maxDelay = 254 + 254 * 255

    /// Can this character be typed by a macro?
    public static func isTypable(_ c: Character) -> Bool {
        guard c.isASCII, let v = c.asciiValue else { return false }
        return (0x20...0x7E).contains(v) || v == 0x09 || v == 0x0A
    }

    // MARK: Decoding

    public static func decode(_ buffer: [UInt8], count: Int) -> [[MacroAction]] {
        var macros: [[MacroAction]] = []
        var i = 0
        while macros.count < count {
            var actions: [MacroAction] = []
            var text = ""
            func flush() { if !text.isEmpty { actions.append(.text(text)); text = "" } }
            parsing: while i < buffer.count, buffer[i] != 0 {
                let b = buffer[i]
                guard b == prefix else {
                    text.unicodeScalars.append(Unicode.Scalar(b)); i += 1; continue
                }
                flush()
                func rest() { var end = i; while end < buffer.count, buffer[end] != 0 { end += 1 }; actions.append(.raw(Array(buffer[i..<end]))); i = end }
                guard i + 1 < buffer.count else { rest(); break parsing }
                let code = buffer[i + 1]
                switch code {
                case tapCode, downCode, upCode:
                    guard i + 2 < buffer.count, buffer[i + 2] != 0 else { rest(); break parsing }
                    let kc = UInt16(buffer[i + 2])
                    actions.append(code == tapCode ? .tap(kc) : code == downCode ? .down(kc) : .up(kc)); i += 3
                case tap16, down16, up16:
                    guard i + 3 < buffer.count, buffer[i + 2] != 0 || buffer[i + 3] != 0 else { rest(); break parsing }
                    let kc = UInt16(buffer[i + 2]) | UInt16(buffer[i + 3]) << 8
                    actions.append(code == tap16 ? .tap(kc) : code == down16 ? .down(kc) : .up(kc)); i += 4
                case delayCode:
                    guard i + 3 < buffer.count, buffer[i + 2] != 0, buffer[i + 3] != 0 else { rest(); break parsing }
                    actions.append(.delay(Int(buffer[i + 2]) - 1 + (Int(buffer[i + 3]) - 1) * 255)); i += 4
                default:
                    // Something newer than we know: keep the rest of this macro untouched.
                    rest()
                    break parsing
                }
            }
            flush()
            macros.append(actions)
            if i < buffer.count, buffer[i] == 0 { i += 1 } else if i >= buffer.count { break }
        }
        while macros.count < count { macros.append([]) }
        return macros
    }

    // MARK: Encoding

    /// The bytes of one macro, without its closing zero. Nil if it holds something that cannot be stored.
    public static func encode(_ actions: [MacroAction]) -> [UInt8]? {
        var out: [UInt8] = []
        for action in actions {
            switch action {
            case .text(let s):
                for ch in s {
                    guard isTypable(ch), let v = ch.asciiValue else { return nil }
                    out.append(v)
                }
            case .tap(let kc): guard let b = keyBytes(kc, short: tapCode, long: tap16) else { return nil }; out += b
            case .down(let kc): guard let b = keyBytes(kc, short: downCode, long: down16) else { return nil }; out += b
            case .up(let kc): guard let b = keyBytes(kc, short: upCode, long: up16) else { return nil }; out += b
            case .delay(let ms):
                let v = min(max(ms, 0), maxDelay)
                out += [prefix, delayCode, UInt8(v % 255 + 1), UInt8(v / 255 + 1)]
            case .raw(let bytes): out += bytes
            }
        }
        return out
    }

    private static func keyBytes(_ kc: UInt16, short: UInt8, long: UInt8) -> [UInt8]? {
        guard kc != 0 else { return nil }
        if kc <= 0xFF { return [prefix, short, UInt8(kc)] }
        return [prefix, long, UInt8(kc & 0xFF), UInt8(kc >> 8)]
    }

    public static func size(of actions: [MacroAction]) -> Int? { encode(actions).map(\.count) }

    /// The whole buffer for every macro, zero-padded to `bufferSize`. Nil if a macro cannot be stored or they do not fit.
    public static func buffer(for macros: [[MacroAction]], bufferSize: Int) -> [UInt8]? {
        var out: [UInt8] = []
        for m in macros {
            guard let bytes = encode(m) else { return nil }
            out += bytes; out.append(0)
        }
        guard out.count <= bufferSize else { return nil }
        return out + [UInt8](repeating: 0, count: bufferSize - out.count)
    }

    /// How many bytes of a buffer are in use: up to and including its last non-zero byte.
    public static func lastUsedByte(in buffer: [UInt8]) -> Int {
        (buffer.lastIndex(where: { $0 != 0 }).map { $0 + 1 }) ?? 0
    }

    /// How many bytes the macros use, including each one's closing zero.
    public static func bytesUsed(by macros: [[MacroAction]]) -> Int {
        macros.reduce(0) { $0 + (size(of: $1) ?? 0) + 1 }
    }
}
