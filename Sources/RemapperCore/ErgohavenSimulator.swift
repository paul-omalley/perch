import Foundation

/// A stand-in for an Ergohaven Velvet that answers the questions Perch asks, from memory. It exists for the tests and for the demo keyboard
/// (`PERCH_DEMO_VELVET`), so the key pages can be tried and photographed with no keyboard plugged in. It never touches hardware.
///
/// What it does is what Perch's reading of the published protocol says a keyboard should do. Anything the real firmware may do differently (for
/// example what a plain write over a native key leaves behind) is marked `assumed`: it is a guess to be checked on the real keyboard.
public final class ErgohavenSimulator {
    public let layers: Int, rows: Int, cols: Int
    public var capabilities: Ergohaven.Capabilities
    public var locked: Bool
    /// The 16-bit code at each position, layer by layer, row by row.
    public var codes: [UInt16]
    /// Native key actions by flat index (layer x rows x cols + row x cols + col): the firmware's own bytes.
    public var natives: [Int: [UInt8]] = [:]
    /// Native dynamic actions by flat index: combos first, then four fields for each morse entry.
    public var dynamicNatives: [Int: [UInt8]] = [:]
    public var comboLayers: [Int: Int] = [:]
    public var comboCount = 32, tapDanceCount = 32
    /// Dynamic entries as Vial stores them (tap dance and combo), by kind and slot.
    public var entries: [VialDynamicKind: [Int: [UInt8]]] = [:]
    /// Every request that would change the keyboard, in the order they came (a test reads this to see what was sent).
    public private(set) var writes: [[UInt8]] = []
    private var unlockPolls = 0

    public init(layers: Int = 16, rows: Int = 8, cols: Int = 6, codes: [UInt16]? = nil, capabilities: Ergohaven.Capabilities = Ergohaven.Capabilities(rawValue: 0x00FF), locked: Bool = false) {
        self.layers = layers; self.rows = rows; self.cols = cols; self.capabilities = capabilities; self.locked = locked
        self.codes = codes ?? [UInt16](repeating: 0, count: layers * rows * cols)
    }

    public func flat(layer: Int, row: Int, col: Int) -> Int { layer * rows * cols + row * cols + col }

    private func reply(_ bytes: [UInt8]) -> [UInt8] { VIA.pad(bytes) }
    private func isWrite(_ request: [UInt8]) -> Bool { Vial.isWrite(request) }

    /// The answer to one 32-byte request, or nil where a real keyboard would stay silent.
    public func respond(_ request: [UInt8]) -> [UInt8]? {
        guard let first = request.first else { return nil }
        if isWrite(request) {
            // A locked Vial keyboard refuses changes (the unlock and lock themselves excepted).
            if locked && Vial.changesConfiguration(request) { return nil }
            writes.append(request)
        }
        if first == Vial.prefix { return vial(request) }
        switch first {
        case VIA.Command.protocolVersion: return reply([0x01, 0x00, 0x09])
        case VIA.Command.layerCount: return reply([0x11, UInt8(layers)])
        case VIA.Command.getKeyboardValue: return reply([0x02, request.count > 1 ? request[1] : 0, 0, 0, 0, 0])
        case VIA.Command.macroCount: return reply([0x0C, 0])
        case VIA.Command.macroBufferSize: return reply([0x0D, 0, 0])
        case VIA.Command.getBuffer:
            guard request.count >= 4 else { return nil }
            let offset = Int(request[1]) << 8 | Int(request[2]), size = Int(request[3])
            var out: [UInt8] = [0x12, request[1], request[2], request[3]]
            for i in 0..<size {
                let byteIndex = offset + i, code = byteIndex / 2 < codes.count ? codes[byteIndex / 2] : 0
                out.append(byteIndex % 2 == 0 ? UInt8(code >> 8) : UInt8(code & 0xFF))
            }
            return reply(out)
        case VIA.Command.setKeycode:
            guard request.count >= 6 else { return nil }
            let layer = Int(request[1]), row = Int(request[2]), col = Int(request[3])
            guard layer < layers, row < rows, col < cols else { return reply(request) }
            codes[flat(layer: layer, row: row, col: col)] = UInt16(request[4]) << 8 | UInt16(request[5])
            natives[flat(layer: layer, row: row, col: col)] = nil          // assumed: a plain code written over a native action replaces it
            return reply(request)
        case Ergohaven.get, Ergohaven.set: return ergohaven(request)
        default: return nil
        }
    }

    // MARK: Vial

    private func vial(_ request: [UInt8]) -> [UInt8]? {
        guard request.count >= 2 else { return nil }
        switch request[1] {
        case Vial.Command.unlockStatus: return reply([locked ? 0 : 1, 0, 1, 3, 1, 4, 0xFF, 0xFF])
        case Vial.Command.unlockStart: unlockPolls = 2; return reply([0, 1, 50])
        case Vial.Command.unlockPoll:
            if unlockPolls > 0 { unlockPolls -= 1; if unlockPolls == 0 { locked = false } }
            return reply([locked ? 0 : 1, locked ? 1 : 0, UInt8(max(0, unlockPolls) * 20)])
        case Vial.Command.lock: locked = true; return reply([0, 0])
        case 0x09: return reply([0xFF, 0xFF])
        case Vial.Command.dynamicEntry:
            guard request.count >= 3 else { return nil }
            if request[2] == 0x00 { return reply([UInt8(tapDanceCount), UInt8(comboCount), 0, 0, 0]) }
            guard let kind = VialDynamicKind.allCases.first(where: { $0.getOp == request[2] || $0.setOp == request[2] }), request.count >= 4 else { return nil }
            let index = Int(request[3])
            if request[2] == kind.setOp {
                entries[kind, default: [:]][index] = Array(request[4..<(4 + kind.entrySize)])
                return reply([0])
            }
            return reply([0] + (entries[kind]?[index] ?? [UInt8](repeating: 0, count: kind.entrySize)))
        default: return nil
        }
    }

    // MARK: Ergohaven

    private func header(_ request: [UInt8], _ sub: UInt8) -> [UInt8] { [request[0], Ergohaven.namespace, sub, Ergohaven.version] }

    private func ergohaven(_ request: [UInt8]) -> [UInt8]? {
        guard request.count >= 4, request[1] == Ergohaven.namespace else { return nil }
        let sub = request[2], isSet = request[0] == Ergohaven.set
        if sub == Ergohaven.Sub.battery { return reply([0x08, 0xE8, 0x01, 0x01, 0x03, 85, 47]) }
        if sub == Ergohaven.Sub.capabilities { return reply([0x08, 0xE8, 0x02, 0x01, UInt8(capabilities.rawValue & 0xFF), UInt8(capabilities.rawValue >> 8)]) }
        guard capabilities.contains(.keyActions), request[3] == Ergohaven.version else { return request }       // an unknown command is echoed back
        switch sub {
        case Ergohaven.Sub.keyAction:
            guard request.count >= 8 else { return nil }
            let layer = Int(request[4]), row = Int(request[5]), col = Int(request[6])
            guard layer < layers, row < rows, col < cols else { return reply(header(request, sub) + [3]) }
            let index = flat(layer: layer, row: row, col: col)
            if isSet {
                let length = Int(request[7])
                guard (1...Ergohaven.maxNativePayload).contains(length), request.count >= 8 + length else { return reply(header(request, sub) + [4]) }
                natives[index] = Array(request[8..<(8 + length)])
                return reply(header(request, sub) + [0])
            }
            guard let payload = natives[index] else { return reply(header(request, sub) + [1]) }     // nothing native here
            return reply(header(request, sub) + [0, UInt8(payload.count)] + payload)
        case Ergohaven.Sub.scanKeyActions: return scan(request, sub: sub, store: natives)
        case Ergohaven.Sub.dynamicAction:
            guard request.count >= 8 else { return nil }
            let kind = request[4], index = Int(request[5]), field = Int(request[6])
            let flatIndex = kind == 0 ? index : comboCount + index * 4 + field
            guard (kind == 0 && index < comboCount && capabilities.contains(.comboOutput)) || (kind == 1 && index < tapDanceCount && field < 4 && capabilities.contains(.morse)) else {
                return reply(header(request, sub) + [3])
            }
            if isSet {
                let length = Int(request[7])
                guard (1...Ergohaven.maxNativePayload).contains(length), request.count >= 8 + length else { return reply(header(request, sub) + [4]) }
                dynamicNatives[flatIndex] = Array(request[8..<(8 + length)])
                return reply(header(request, sub) + [0])
            }
            guard let payload = dynamicNatives[flatIndex] else { return reply(header(request, sub) + [1]) }
            return reply(header(request, sub) + [0, UInt8(payload.count)] + payload)
        case Ergohaven.Sub.scanDynamicActions: return scan(request, sub: sub, store: dynamicNatives)
        case Ergohaven.Sub.comboLayer:
            guard capabilities.contains(.comboLayers), request.count >= 5 else { return request }
            let index = Int(request[4])
            if isSet { comboLayers[index] = request[5] == 1 ? Int(request[6]) : nil }
            let layer = comboLayers[index]
            return reply(header(request, sub) + [0, layer == nil ? 0 : 1, UInt8(layer ?? 0), UInt8(index)])
        default: return request
        }
    }

    private func scan(_ request: [UInt8], sub: UInt8, store: [Int: [UInt8]]) -> [UInt8] {
        let cursor = Int(request[4]) | Int(request[5]) << 8
        guard let index = store.keys.filter({ $0 >= cursor }).min(), let payload = store[index] else { return reply(header(request, sub) + [1]) }
        return reply(header(request, sub) + [0, UInt8(index & 0xFF), UInt8(index >> 8), UInt8(payload.count)] + payload)
    }
}
