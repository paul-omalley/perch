import Foundation

// MARK: - The keyboard's own switch matrix (Vial and VIA)

/// One position of a keyboard's switch matrix.
public struct MatrixKey: Hashable, Sendable, Comparable {
    public let row: Int
    public let col: Int
    public init(row: Int, col: Int) { self.row = row; self.col = col }
    public static func < (a: MatrixKey, b: MatrixKey) -> Bool { a.row != b.row ? a.row < b.row : a.col < b.col }
}

/// VIA's "switch matrix state" (get keyboard value `0x03`): a read of which switches are down right now.
/// Request `02 03 <first row>`; the reply starts `02 03 <first row>` and from byte 3 holds one number per row, most significant byte first, each row
/// `ceil(columns / 8)` bytes wide, as many rows as fit in 28 bytes. Bit `n` of a row is column `n`. (QMK's `via.c`, `id_switch_matrix_state`.)
public enum SwitchMatrix {
    public static let valueID: UInt8 = 0x03

    /// Read only: the command byte is VIA's "get keyboard value".
    public static func request(firstRow: Int) -> [UInt8] { VIA.pad([VIA.Command.getKeyboardValue, valueID, UInt8(firstRow & 0xFF)]) }

    /// Bytes per row, or nil for a matrix wider than 32 columns (not what VIA can send).
    public static func rowWidth(cols: Int) -> Int? { cols >= 1 && cols <= 32 ? (cols + 7) / 8 : nil }

    public static func rowsPerPacket(cols: Int) -> Int { rowWidth(cols: cols).map { 28 / $0 } ?? 0 }

    /// The first rows of each question that covers every row.
    public static func firstRows(rows: Int, cols: Int) -> [Int] {
        let per = rowsPerPacket(cols: cols)
        return per > 0 ? stride(from: 0, to: rows, by: per).map { $0 } : []
    }

    /// Is this reply the answer to the matrix question (and not, say, a layout options reply, which shares the command byte)?
    public static func isReply(_ reply: [UInt8]) -> Bool { reply.count >= 3 && reply[0] == VIA.Command.getKeyboardValue && reply[1] == valueID }

    /// The rows in one reply, starting at `firstRow`: nil if it is not a matrix reply.
    public static func rows(from reply: [UInt8], firstRow: Int, totalRows: Int, cols: Int) -> [UInt32]? {
        guard isReply(reply), let width = rowWidth(cols: cols) else { return nil }
        let count = min(rowsPerPacket(cols: cols), totalRows - firstRow)
        guard count > 0, reply.count >= 3 + count * width else { return nil }
        let mask: UInt32 = cols >= 32 ? 0xFFFF_FFFF : (1 << UInt32(cols)) - 1
        return (0..<count).map { r in
            (0..<width).reduce(UInt32(0)) { $0 << 8 | UInt32(reply[3 + r * width + $1]) } & mask
        }
    }

    /// The pressed positions in a full set of rows.
    public static func pressed(rows: [UInt32], cols: Int) -> Set<MatrixKey> {
        var out = Set<MatrixKey>()
        for (r, value) in rows.enumerated() { for c in 0..<min(cols, 32) where value & (1 << UInt32(c)) != 0 { out.insert(MatrixKey(row: r, col: c)) } }
        return out
    }
}

/// What the matrix tester shows: the keys down now, and every key that has been down since the last reset (kept lit so a person can test every switch).
public struct MatrixTesterState: Equatable, Sendable {
    public private(set) var down: Set<MatrixKey> = []
    public private(set) var seen: Set<MatrixKey> = []
    /// Set once any answer has arrived, so "nothing pressed" can be told from "no answer".
    public private(set) var answered = false

    public init() {}

    public var downCount: Int { down.count }
    public var mostDown = 0

    public mutating func update(down now: Set<MatrixKey>) {
        answered = true
        down = now
        seen.formUnion(now)
        mostDown = max(mostDown, now.count)
    }

    public mutating func reset() { down = []; seen = []; mostDown = 0 }
}

// MARK: - Any keyboard, through the operating system

/// One press seen by the tester: the key, when it went down and, once it has, up.
public struct KeyPress: Equatable, Identifiable, Sendable {
    public let id: Int
    public let keyCode: Int
    public let name: String
    public let modifiers: String
    public let downAt: TimeInterval
    public var upAt: TimeInterval?
    /// How many auto-repeat events followed the press.
    public var repeats = 0

    public var heldFor: TimeInterval? { upAt.map { $0 - downAt } }
}

/// The same key going down again almost at once after it came up: a switch that bounces. `gap` is the time between the up and the next down.
public struct KeyChatter: Equatable, Identifiable, Sendable {
    public let id: Int
    public let keyCode: Int
    public let name: String
    public let gap: TimeInterval
    public var gapMilliseconds: Double { gap * 1000 }
}

/// What the key tester works out from the stream of key events: a log of presses, which keys are held, the most held at once (rollover), the keyboard's repeat
/// delay and rate, and chatter. It keeps only what is on the screen and is emptied by `clear()`. Nothing here writes anywhere.
public struct KeyTestSession: Equatable, Sendable {
    public static let chatterLimit: TimeInterval = 0.030
    public static let logLimit = 200

    public private(set) var log: [KeyPress] = []
    public private(set) var chatter: [KeyChatter] = []
    public private(set) var held: [Int: String] = [:]
    public private(set) var mostHeld = 0
    /// Time from a key going down to its first repeat, in seconds (the last measured).
    public private(set) var repeatDelay: TimeInterval?
    /// Time between repeats, in seconds (the average of the last run).
    public private(set) var repeatInterval: TimeInterval?
    public private(set) var presses = 0

    private var nextID = 0
    private var lastUp: [Int: TimeInterval] = [:]
    private var lastRepeat: [Int: TimeInterval] = [:]
    private var repeatGaps: [Int: [TimeInterval]] = [:]
    private var openIndex: [Int: Int] = [:]
    private let limit: TimeInterval

    public init(chatterLimit: TimeInterval = KeyTestSession.chatterLimit) { limit = chatterLimit }

    /// Repeats per second, from the average gap.
    public var repeatRate: Double? { repeatInterval.flatMap { $0 > 0 ? 1 / $0 : nil } }

    /// A key went down (`isRepeat` for the keyboard's auto-repeat of a held key).
    public mutating func down(keyCode: Int, name: String, modifiers: String = "", at time: TimeInterval, isRepeat: Bool = false) {
        if isRepeat {
            guard let index = openIndex[keyCode] else { return }
            log[index].repeats += 1
            let since = lastRepeat[keyCode] ?? log[index].downAt
            if lastRepeat[keyCode] == nil { repeatDelay = time - log[index].downAt }
            else { repeatGaps[keyCode, default: []].append(time - since); repeatInterval = repeatGaps[keyCode].map { $0.reduce(0, +) / Double($0.count) } }
            lastRepeat[keyCode] = time
            return
        }
        guard held[keyCode] == nil else { return }             // a down for a key already down is not a new press
        if let up = lastUp[keyCode], time - up <= limit, time >= up {
            chatter.append(KeyChatter(id: nextID, keyCode: keyCode, name: name, gap: time - up)); nextID += 1
        }
        held[keyCode] = name
        mostHeld = max(mostHeld, held.count)
        presses += 1
        log.append(KeyPress(id: nextID, keyCode: keyCode, name: name, modifiers: modifiers, downAt: time)); nextID += 1
        repeatGaps[keyCode] = nil; lastRepeat[keyCode] = nil
        openIndex[keyCode] = log.count - 1
        trim()
    }

    public mutating func up(keyCode: Int, at time: TimeInterval) {
        held[keyCode] = nil
        lastUp[keyCode] = time
        if let index = openIndex.removeValue(forKey: keyCode), log.indices.contains(index) { log[index].upAt = time }
    }

    /// Forget everything shown: the log, what is held and the measurements.
    public mutating func clear() { self = KeyTestSession(chatterLimit: limit) }

    private mutating func trim() {
        guard log.count > Self.logLimit else { return }
        let drop = log.count - Self.logLimit
        log.removeFirst(drop)
        openIndex = openIndex.compactMapValues { $0 - drop >= 0 ? $0 - drop : nil }
        if chatter.count > Self.logLimit { chatter.removeFirst(chatter.count - Self.logLimit) }
    }
}
