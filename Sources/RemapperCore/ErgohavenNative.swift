import Foundation

/// The frames for RMK native key actions, and for the dynamic native actions (combo outputs and morse fields) and combo layers.
/// Layouts (confirmed from Ergohaven's published Entropy source, for byte positions only): every request is `<08 get or 07 set> E8 <sub> <version 1> ...`.
///
/// * `03` one key: get `layer row col`, reply `status length payload...` from byte 4; set `layer row col length payload...` (payload from byte 8, at most 24 bytes).
/// * `04` scan: `cursor u16 LE` from byte 4, reply `status index u16 LE length payload...` (payload from byte 8).
/// * `05` one dynamic action: `kind index field`, kind 0 combo output (field 0), kind 1 morse entry (field 0 tap, 1 hold, 2 double tap, 3 tap then hold); same reply and set layouts as `03`.
/// * `06` scan of the dynamic actions: like `04`; the flat index counts the combos first, then four fields per morse entry.
/// * `07` combo layer: get `index`, reply `status marker layer index`; set `index marker layer` (marker 0 means no layer).
///
/// Status byte: 0 ok, 1 end of a scan, 2 unsupported version, 3 invalid position, 4 invalid payload.
extension Ergohaven {
    public static let set: UInt8 = 0x07
    public static let maxNativePayload = 24

    public enum Status: Equatable, Sendable {
        case ok, end, unsupportedVersion, invalidPosition, invalidPayload
        case other(UInt8)
        public init(_ byte: UInt8) {
            switch byte {
            case 0: self = .ok
            case 1: self = .end
            case 2: self = .unsupportedVersion
            case 3: self = .invalidPosition
            case 4: self = .invalidPayload
            default: self = .other(byte)
            }
        }
        /// What went wrong, in words, for a status that is not ok.
        public var problem: String? {
            switch self {
            case .ok: return nil
            case .end: return "There is nothing at that place."
            case .unsupportedVersion: return "The keyboard does not speak this version of the native action protocol."
            case .invalidPosition: return "The keyboard says that is not a key position it has."
            case .invalidPayload: return "The keyboard did not accept that action."
            case .other(let b): return "The keyboard answered with an unknown status (\(b))."
            }
        }
    }

    // MARK: Header

    /// A reply to a native request: the right sub-command and version. A set may answer with either command byte, so both are accepted.
    static func nativeHeader(_ reply: [UInt8], sub: UInt8) -> Bool {
        reply.count >= 5 && (reply[0] == get || reply[0] == set) && reply[1] == namespace && reply[2] == sub && reply[3] == version
    }

    // MARK: One key

    /// The reply to a get: the status, and the payload where there is one. Nil for a reply that is not the answer, including the request echoed back.
    public static func keyActionReply(from reply: [UInt8], to request: [UInt8]? = nil) -> (status: Status, payload: [UInt8])? {
        payloadReply(reply, sub: Sub.keyAction, request: request)
    }

    /// The reply to a set: its status. Nil for a reply that is not the answer, including the request echoed back.
    public static func setReply(from reply: [UInt8], sub: UInt8 = Sub.keyAction, to request: [UInt8]? = nil) -> Status? {
        guard nativeHeader(reply, sub: sub), request == nil || reply != request! else { return nil }
        return Status(reply[4])
    }

    private static func payloadReply(_ reply: [UInt8], sub: UInt8, request: [UInt8]?) -> (status: Status, payload: [UInt8])? {
        guard nativeHeader(reply, sub: sub), reply.count >= 6, request == nil || reply != request! else { return nil }
        let status = Status(reply[4])
        guard status == .ok else { return (status, []) }
        let length = Int(reply[5])
        guard (1...maxNativePayload).contains(length), reply.count >= 6 + length else { return nil }
        return (status, Array(reply[6..<(6 + length)]))
    }

    /// Write one key's action. Nil when the payload will not fit a frame (24 bytes) or is empty. A write: the keyboard must be unlocked.
    public static func setKeyAction(layer: Int, row: Int, col: Int, action: RMK.KeyAction) -> [UInt8]? {
        let payload = action.bytes
        guard (1...maxNativePayload).contains(payload.count) else { return nil }
        return VIA.pad([set, namespace, Sub.keyAction, version, UInt8(layer & 0xFF), UInt8(row & 0xFF), UInt8(col & 0xFF), UInt8(payload.count)] + payload)
    }

    // MARK: Scans

    /// A scan reply for either scan: `04` (keys) or `06` (dynamic actions). Status 1 is the end; a found action has 1 to 24 bytes.
    public static func scanStep(from reply: [UInt8], sub: UInt8) -> ScanStep? {
        guard reply.count >= 8, reply[0] == get, reply[1] == namespace, reply[2] == sub, reply[3] == version else { return nil }
        switch reply[4] {
        case 0x01: return .finished
        case 0x00:
            let length = Int(reply[7])
            guard (1...maxNativePayload).contains(length), reply.count >= 8 + length else { return nil }
            return .found(index: Int(reply[5]) | Int(reply[6]) << 8, payload: Array(reply[8..<(8 + length)]))
        default: return nil
        }
    }

    // MARK: Dynamic actions

    public enum DynamicKind: UInt8, Sendable { case comboOutput = 0, morse = 1 }

    public static func requestDynamicAction(kind: DynamicKind, index: Int, field: Int) -> [UInt8] {
        VIA.pad([get, namespace, Sub.dynamicAction, version, kind.rawValue, UInt8(index & 0xFF), UInt8(field & 0xFF)])
    }

    public static func dynamicActionReply(from reply: [UInt8], to request: [UInt8]? = nil) -> (status: Status, payload: [UInt8])? {
        payloadReply(reply, sub: Sub.dynamicAction, request: request)
    }

    /// Write one dynamic action (a combo's output, or a morse entry's tap, hold, double tap or tap-then-hold). A write.
    public static func setDynamicAction(kind: DynamicKind, index: Int, field: Int, action: RMK.KeyAction) -> [UInt8]? {
        let payload = action.bytes
        guard (1...maxNativePayload).contains(payload.count) else { return nil }
        return VIA.pad([set, namespace, Sub.dynamicAction, version, kind.rawValue, UInt8(index & 0xFF), UInt8(field & 0xFF), UInt8(payload.count)] + payload)
    }

    public static func requestDynamicScan(from cursor: Int) -> [UInt8] {
        VIA.pad([get, namespace, Sub.scanDynamicActions, version, UInt8(cursor & 0xFF), UInt8((cursor >> 8) & 0xFF)])
    }

    /// What a flat index of the dynamic scan is: a combo's output, or one of the four fields of a morse entry.
    public enum DynamicTarget: Hashable, Sendable {
        case comboOutput(index: Int)
        case morse(index: Int, field: Field)
        public enum Field: Int, CaseIterable, Sendable {
            case tap = 0, hold = 1, doubleTap = 2, tapHold = 3
            public var title: String {
                switch self { case .tap: return "Tap"; case .hold: return "Hold"; case .doubleTap: return "Double tap"; case .tapHold: return "Tap, then hold" }
            }
        }
    }

    public static func dynamicTarget(ofFlatIndex index: Int, comboCount: Int) -> DynamicTarget? {
        guard index >= 0, comboCount >= 0 else { return nil }
        if index < comboCount { return .comboOutput(index: index) }
        let morse = index - comboCount
        guard let field = DynamicTarget.Field(rawValue: morse % 4) else { return nil }
        return .morse(index: morse / 4, field: field)
    }

    /// Every dynamic native action the scan can find, given a way to ask (same rules as `scanKeyActions`).
    public static func scanDynamicActions(limit: Int = 1024, ask: ([UInt8]) -> [UInt8]?) -> [(index: Int, payload: [UInt8])] {
        var found: [(Int, [UInt8])] = []
        var cursor = 0
        for _ in 0..<limit {
            guard let step = ask(requestDynamicScan(from: cursor)).flatMap({ scanStep(from: $0, sub: Sub.scanDynamicActions) }) else { break }
            guard case .found(let index, let payload) = step, index >= cursor else { break }
            found.append((index, payload))
            cursor = index + 1
        }
        return found.map { (index: $0.0, payload: $0.1) }
    }

    // MARK: Combo layers

    public static func requestComboLayer(index: Int) -> [UInt8] { VIA.pad([get, namespace, Sub.comboLayer, version, UInt8(index & 0xFF)]) }

    /// A write: a combo's layer, or none to make it work on every layer.
    public static func setComboLayer(index: Int, layer: Int?) -> [UInt8] {
        VIA.pad([set, namespace, Sub.comboLayer, version, UInt8(index & 0xFF), layer == nil ? 0 : 1, UInt8((layer ?? 0) & 0xFF)])
    }

    public struct ComboLayerReply: Equatable, Sendable {
        public let status: Status
        public let layer: Int?
        public let index: Int
    }

    /// `status marker layer index`: the index must be the one asked for, which is how a stale reply is told. A marker other than 0 or 1 is no answer.
    public static func comboLayerReply(from reply: [UInt8], index: Int) -> ComboLayerReply? {
        guard nativeHeader(reply, sub: Sub.comboLayer), reply.count >= 8, Int(reply[7]) == index & 0xFF else { return nil }
        let status = Status(reply[4])
        guard status == .ok else { return ComboLayerReply(status: status, layer: nil, index: index) }
        switch reply[5] {
        case 0: return ComboLayerReply(status: status, layer: nil, index: index)
        case 1: return ComboLayerReply(status: status, layer: Int(reply[6]), index: index)
        default: return nil
        }
    }
}

extension Ergohaven.Sub {
    public static let comboLayer: UInt8 = 0x07
}

// MARK: - What the keyboard says it can do

extension Ergohaven.Capabilities {
    /// What an action needs the keyboard to support. Every native action needs `keyActions`; Universal Symbols, Russian letters, the repeat key and
    /// morse references each need their own bit.
    public static func required(for action: RMK.KeyAction) -> Ergohaven.Capabilities {
        var needs: Ergohaven.Capabilities = [.keyActions]
        func add(_ a: RMK.Action) {
            switch a {
            case .user(let id):
                if RMK.Universal.symbol(id: id) != nil || RMK.Universal.control(id: id) != nil { needs.insert(.universalSymbols) }
                if RMK.Universal.letter(id: id) != nil { needs.insert(.russianLetters) }
            case .special(1): needs.insert(.repeatKey)
            default: break
            }
        }
        switch action {
        case .single(let a), .tap(let a): add(a)
        case .tapHold(let tap, let hold, _): add(tap); add(hold)
        case .morse: needs.insert(.morse)
        default: break
        }
        return needs
    }

    /// Can this keyboard take the action? (An action Perch could not read, kept as raw bytes, only needs the basic bit: it came from the keyboard.)
    public func allows(_ action: RMK.KeyAction) -> Bool { contains(Self.required(for: action)) }
}
