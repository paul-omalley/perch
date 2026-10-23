import Foundation

/// Ergohaven's own commands, which ride on VIA's custom get/set (`0x08` / `0x07`) under the namespace byte `0xE8`. All of these are reads.
/// Layouts were seen on a real Velvet (battery, capabilities) and checked against Ergohaven's public Entropy source for the byte positions only.
public enum Ergohaven {
    public static let get: UInt8 = 0x08
    public static let namespace: UInt8 = 0xE8
    public static let version: UInt8 = 0x01

    public enum Sub {
        public static let battery: UInt8 = 0x01
        public static let capabilities: UInt8 = 0x02
        public static let keyAction: UInt8 = 0x03
        public static let scanKeyActions: UInt8 = 0x04
        public static let dynamicAction: UInt8 = 0x05
        public static let scanDynamicActions: UInt8 = 0x06
    }

    // MARK: Requests

    public static func requestBattery() -> [UInt8] { VIA.pad([get, namespace, Sub.battery]) }
    public static func requestCapabilities() -> [UInt8] { VIA.pad([get, namespace, Sub.capabilities]) }
    /// The native action of one key.
    public static func requestKeyAction(layer: Int, row: Int, col: Int) -> [UInt8] {
        VIA.pad([get, namespace, Sub.keyAction, version, UInt8(layer & 0xFF), UInt8(row & 0xFF), UInt8(col & 0xFF)])
    }
    /// The next native key action at or after a flat index (layer x rows x cols + row x cols + col).
    public static func requestKeyActionScan(from cursor: Int) -> [UInt8] {
        VIA.pad([get, namespace, Sub.scanKeyActions, version, UInt8(cursor & 0xFF), UInt8((cursor >> 8) & 0xFF)])
    }

    // MARK: Battery

    /// The charge of each half, as a percentage, nil where the keyboard does not know it (a half that is off, or a one-piece board).
    public struct Battery: Equatable, Sendable {
        public let left: Int?
        public let right: Int?
        public init(left: Int?, right: Int?) { self.left = left; self.right = right }
        public var isKnown: Bool { left != nil || right != nil }
    }

    /// `08 E8 01 <version 1> <flags> <left> <right>`: flag bit 0 says the left level is valid, bit 1 the right. A level is valid only if it is 100 or less.
    public static func battery(from reply: [UInt8]) -> Battery? {
        guard reply.count >= 7, reply[0] == get, reply[1] == namespace, reply[2] == Sub.battery, reply[3] == version else { return nil }
        func level(_ flag: UInt8, _ value: UInt8) -> Int? { reply[4] & flag != 0 && value <= 100 ? Int(value) : nil }
        return Battery(left: level(0x01, reply[5]), right: level(0x02, reply[6]))
    }

    // MARK: Capabilities

    public struct Capabilities: OptionSet, Sendable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }
        public static let keyActions = Capabilities(rawValue: 0x0001)
        public static let universalSymbols = Capabilities(rawValue: 0x0002)
        public static let russianLetters = Capabilities(rawValue: 0x0004)
        public static let comboOutput = Capabilities(rawValue: 0x0008)
        public static let morse = Capabilities(rawValue: 0x0010)
        public static let comboLayers = Capabilities(rawValue: 0x0020)
        public static let extendedMacros = Capabilities(rawValue: 0x0040)
        public static let repeatKey = Capabilities(rawValue: 0x0080)

        /// The names of the bits that are set, for a report.
        public var names: [String] {
            let all: [(Capabilities, String)] = [(.keyActions, "native key actions"), (.universalSymbols, "Universal Symbols"), (.russianLetters, "Russian letters"),
                                                 (.comboOutput, "combo output"), (.morse, "morse"), (.comboLayers, "combo layers"),
                                                 (.extendedMacros, "extended macros"), (.repeatKey, "repeat key")]
            return all.filter { contains($0.0) }.map(\.1)
        }
    }

    /// `08 E8 02 <version 1> <flags, u16 little-endian>`. A keyboard that does not know the command echoes the request or answers `FF`.
    public static func capabilities(from reply: [UInt8]) -> Capabilities? {
        guard reply.count >= 6, reply[0] == get, reply[1] == namespace, reply[2] == Sub.capabilities, reply[3] == version else { return nil }
        return Capabilities(rawValue: UInt16(reply[4]) | UInt16(reply[5]) << 8)
    }

    // MARK: Native key actions

    /// A key that does something the standard keycodes cannot say. The payload is the firmware's own encoding (RMK's `KeyAction`, serialised
    /// with postcard); its layout is not published, so Perch keeps the bytes and says only that the key has a native action.
    public struct KeyAction: Equatable, Sendable {
        public let layer: Int, row: Int, col: Int
        public let payload: [UInt8]
        public init(layer: Int, row: Int, col: Int, payload: [UInt8]) { self.layer = layer; self.row = row; self.col = col; self.payload = payload }
    }

    public enum ScanStep: Equatable, Sendable {
        /// The next native action, and the flat index it sits at.
        case found(index: Int, payload: [UInt8])
        case finished
    }

    /// Status byte 0 is ok, 1 is the end of the scan; anything else (or the wrong header, or a request echoed back) is no answer.
    public static func scanStep(from reply: [UInt8]) -> ScanStep? {
        guard reply.count >= 8, reply[0] == get, reply[1] == namespace, reply[2] == Sub.scanKeyActions, reply[3] == version else { return nil }
        switch reply[4] {
        case 0x01: return .finished
        case 0x00:
            let length = Int(reply[7])
            // A real action has bytes; an empty one is a request echoed back by a keyboard that does not know the command.
            guard (1...24).contains(length), reply.count >= 8 + length else { return nil }
            return .found(index: Int(reply[5]) | Int(reply[6]) << 8, payload: Array(reply[8..<(8 + length)]))
        default: return nil
        }
    }

    /// Where a flat index is: layer, row, column.
    public static func position(ofFlatIndex index: Int, rows: Int, cols: Int) -> (layer: Int, row: Int, col: Int)? {
        guard rows > 0, cols > 0, index >= 0 else { return nil }
        return (index / (rows * cols), index / cols % rows, index % cols)
    }

    /// Everything the scan can find, given a way to ask. `ask` returns the reply to a request, nil on no answer. At most `limit` questions are asked,
    /// and a keyboard that does not move the cursor on is not asked again.
    public static func scanKeyActions(rows: Int, cols: Int, limit: Int = 1024, ask: ([UInt8]) -> [UInt8]?) -> [KeyAction] {
        var found: [KeyAction] = []
        var cursor = 0
        for _ in 0..<limit {
            guard let step = ask(requestKeyActionScan(from: cursor)).flatMap(scanStep(from:)) else { break }
            guard case .found(let index, let payload) = step, index >= cursor else { break }
            if let p = position(ofFlatIndex: index, rows: rows, cols: cols) { found.append(KeyAction(layer: p.layer, row: p.row, col: p.col, payload: payload)) }
            cursor = index + 1
        }
        return found
    }
}
