import Foundation

/// VIA's raw-HID protocol (QMK firmware, usage page 0xFF60, usage 0x61): every request and reply is one 32-byte
/// packet whose first byte is the command. Worked out against a QK Alice Duo (protocol version 12).
public enum VIA {
    public static let usagePage = 0xFF60
    public static let usage = 0x61
    public static let packetSize = 32
    /// A buffer read or write carries at most this many data bytes (32 less command, offset and size).
    public static let maxChunk = 28

    public enum Command {
        public static let protocolVersion: UInt8 = 0x01
        public static let getKeyboardValue: UInt8 = 0x02
        public static let setKeyboardValue: UInt8 = 0x03
        public static let getKeycode: UInt8 = 0x04
        public static let setKeycode: UInt8 = 0x05
        public static let customSet: UInt8 = 0x07
        public static let customGet: UInt8 = 0x08
        public static let customSave: UInt8 = 0x09
        public static let bootloaderJump: UInt8 = 0x0B
        public static let macroCount: UInt8 = 0x0C
        public static let macroBufferSize: UInt8 = 0x0D
        public static let macroGetBuffer: UInt8 = 0x0E
        public static let macroSetBuffer: UInt8 = 0x0F
        public static let macroReset: UInt8 = 0x10
        public static let getEncoder: UInt8 = 0x14
        public static let setEncoder: UInt8 = 0x15
        public static let layerCount: UInt8 = 0x11
        public static let getBuffer: UInt8 = 0x12
        public static let setBuffer: UInt8 = 0x13
    }

    public enum KeyboardValue {
        public static let uptime: UInt8 = 0x01
        public static let layoutOptions: UInt8 = 0x02
    }

    public static func pad(_ bytes: [UInt8]) -> [UInt8] { bytes + [UInt8](repeating: 0, count: max(0, packetSize - bytes.count)) }

    // MARK: Requests

    /// Restart the keyboard into its bootloader (update mode). The keyboard may not answer.
    public static func bootloaderJump() -> [UInt8] { pad([Command.bootloaderJump]) }

    public static func requestProtocolVersion() -> [UInt8] { pad([Command.protocolVersion]) }
    public static func requestLayerCount() -> [UInt8] { pad([Command.layerCount]) }
    public static func requestLayoutOptions() -> [UInt8] { pad([Command.getKeyboardValue, KeyboardValue.layoutOptions]) }
    public static func requestMacroCount() -> [UInt8] { pad([Command.macroCount]) }
    public static func requestMacroBufferSize() -> [UInt8] { pad([Command.macroBufferSize]) }

    /// Read `size` bytes (at most 28) of the keymap buffer at `offset`.
    public static func requestKeymapBuffer(offset: Int, size: Int) -> [UInt8] {
        pad([Command.getBuffer, UInt8(offset >> 8), UInt8(offset & 0xFF), UInt8(size)])
    }

    /// Write up to 28 bytes of the keymap buffer at `offset`.
    public static func writeKeymapBuffer(offset: Int, data: [UInt8]) -> [UInt8] {
        pad([Command.setBuffer, UInt8(offset >> 8), UInt8(offset & 0xFF), UInt8(data.count)] + data)
    }

    public static func requestMacroBuffer(offset: Int, size: Int) -> [UInt8] {
        pad([Command.macroGetBuffer, UInt8(offset >> 8), UInt8(offset & 0xFF), UInt8(size)])
    }

    public static func writeMacroBuffer(offset: Int, data: [UInt8]) -> [UInt8] {
        pad([Command.macroSetBuffer, UInt8(offset >> 8), UInt8(offset & 0xFF), UInt8(data.count)] + data)
    }

    /// Set one key's code.
    public static func setKeycode(layer: Int, row: Int, col: Int, code: UInt16) -> [UInt8] {
        pad([Command.setKeycode, UInt8(layer), UInt8(row), UInt8(col), UInt8(code >> 8), UInt8(code & 0xFF)])
    }

    /// What one turn of a knob does on a layer. The reply repeats the request, then the 16-bit keycode.
    public static func requestEncoder(layer: Int, index: Int, clockwise: Bool) -> [UInt8] {
        pad([Command.getEncoder, UInt8(layer), UInt8(index), clockwise ? 1 : 0])
    }

    public static func setEncoder(layer: Int, index: Int, clockwise: Bool, code: UInt16) -> [UInt8] {
        pad([Command.setEncoder, UInt8(layer), UInt8(index), clockwise ? 1 : 0, UInt8(code >> 8), UInt8(code & 0xFF)])
    }

    public static func encoderCode(from reply: [UInt8]) -> UInt16? {
        reply.count >= 6 && reply[0] == Command.getEncoder ? UInt16(reply[4]) << 8 | UInt16(reply[5]) : nil
    }

    public static func requestCustomValue(channel: UInt8, id: UInt8, value: UInt8) -> [UInt8] {
        pad([Command.customGet, channel, id, value])
    }

    public static func setCustomValue(channel: UInt8, id: UInt8, value: UInt8, extra: [UInt8] = []) -> [UInt8] {
        pad([Command.customSet, channel, id, value] + extra)
    }

    /// Read a menu control: command, channel and the control's value ids. The reply repeats them, then the value.
    public static func requestMenuValue(_ address: VIAMenu.Address) -> [UInt8] {
        pad([Command.customGet, address.channel] + address.ids)
    }

    /// Write a menu control's value.
    public static func setMenuValue(_ address: VIAMenu.Address, data: [UInt8]) -> [UInt8] {
        pad([Command.customSet, address.channel] + address.ids + data)
    }

    /// The value bytes of a menu read: what follows the command, channel and ids the reply echoes.
    public static func menuValueBytes(from reply: [UInt8], address: VIAMenu.Address, size: Int) -> [UInt8]? {
        let header = 2 + address.ids.count
        guard reply.count >= header + size, reply[0] == Command.customGet, reply[1] == address.channel,
              Array(reply[2..<header]) == address.ids else { return nil }
        return Array(reply[header..<(header + size)])
    }

    public static func saveCustomChannel(_ channel: UInt8) -> [UInt8] { pad([Command.customSave, channel]) }

    // MARK: Replies

    /// A reply echoes the command byte; anything else is not the answer to this request.
    public static func isReply(_ reply: [UInt8], to request: [UInt8]) -> Bool {
        reply.count >= 1 && request.count >= 1 && reply[0] == request[0]
    }

    public static func protocolVersion(from reply: [UInt8]) -> Int? {
        reply.count >= 3 && reply[0] == Command.protocolVersion ? Int(reply[1]) << 8 | Int(reply[2]) : nil
    }

    public static func layerCount(from reply: [UInt8]) -> Int? {
        reply.count >= 2 && reply[0] == Command.layerCount ? Int(reply[1]) : nil
    }

    public static func macroCount(from reply: [UInt8]) -> Int? {
        reply.count >= 2 && reply[0] == Command.macroCount ? Int(reply[1]) : nil
    }

    public static func macroBufferSize(from reply: [UInt8]) -> Int? {
        reply.count >= 3 && reply[0] == Command.macroBufferSize ? Int(reply[1]) << 8 | Int(reply[2]) : nil
    }

    /// The data of a buffer read reply (after command, offset and size).
    public static func bufferData(from reply: [UInt8], size: Int) -> [UInt8]? {
        guard reply.count >= 4 + size else { return nil }
        return Array(reply[4..<(4 + size)])
    }

    /// The layout options value (four big-endian bytes after command and id).
    public static func layoutOptions(from reply: [UInt8]) -> UInt32? {
        guard reply.count >= 6, reply[0] == Command.getKeyboardValue, reply[1] == KeyboardValue.layoutOptions else { return nil }
        return UInt32(reply[2]) << 24 | UInt32(reply[3]) << 16 | UInt32(reply[4]) << 8 | UInt32(reply[5])
    }

    /// Chunks `(offset, size)` covering `total` bytes, at most 28 each.
    public static func chunks(total: Int, size: Int = maxChunk) -> [(offset: Int, size: Int)] {
        stride(from: 0, to: total, by: size).map { ($0, min(size, total - $0)) }
    }
}

/// A keymap as stored on the keyboard: `layers` x `rows` x `cols` 16-bit keycodes, big-endian, row-major per layer.
public struct VIAKeymap: Equatable, Codable, Sendable {
    public var layers: Int
    public var rows: Int
    public var cols: Int
    public var codes: [UInt16]

    public init(layers: Int, rows: Int, cols: Int, codes: [UInt16]? = nil) {
        self.layers = layers; self.rows = rows; self.cols = cols
        self.codes = codes ?? [UInt16](repeating: 0, count: layers * rows * cols)
    }

    public var byteCount: Int { layers * rows * cols * 2 }

    public init?(layers: Int, rows: Int, cols: Int, bytes: [UInt8]) {
        guard bytes.count >= layers * rows * cols * 2 else { return nil }
        self.init(layers: layers, rows: rows, cols: cols)
        for i in 0..<(layers * rows * cols) { codes[i] = UInt16(bytes[i * 2]) << 8 | UInt16(bytes[i * 2 + 1]) }
    }

    public var bytes: [UInt8] { codes.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] } }

    private func index(_ layer: Int, _ row: Int, _ col: Int) -> Int? {
        guard (0..<layers).contains(layer), (0..<rows).contains(row), (0..<cols).contains(col) else { return nil }
        return (layer * rows + row) * cols + col
    }

    public func code(layer: Int, row: Int, col: Int) -> UInt16? { index(layer, row, col).map { codes[$0] } }

    public mutating func set(_ code: UInt16, layer: Int, row: Int, col: Int) {
        if let i = index(layer, row, col) { codes[i] = code }
    }

    /// The positions whose codes differ, for writing only what changed.
    public func differences(from other: VIAKeymap) -> [(layer: Int, row: Int, col: Int, code: UInt16)] {
        guard other.layers == layers, other.rows == rows, other.cols == cols else { return [] }
        var out: [(Int, Int, Int, UInt16)] = []
        for l in 0..<layers { for r in 0..<rows { for c in 0..<cols {
            let i = (l * rows + r) * cols + c
            if codes[i] != other.codes[i] { out.append((l, r, c, codes[i])) }
        } } }
        return out
    }
}
