import Foundation

/// Turns what you type into a macro, and maps Mac key codes onto the USB key numbers a keyboard understands.
public enum MacKeys {
    /// Mac virtual key code → USB HID keyboard usage (the number QMK uses for a basic key).
    private static let table: [UInt16: UInt16] = [
        0: 0x04, 11: 0x05, 8: 0x06, 2: 0x07, 14: 0x08, 3: 0x09, 5: 0x0A, 4: 0x0B, 34: 0x0C, 38: 0x0D, 40: 0x0E, 37: 0x0F,
        46: 0x10, 45: 0x11, 31: 0x12, 35: 0x13, 12: 0x14, 15: 0x15, 1: 0x16, 17: 0x17, 32: 0x18, 9: 0x19, 13: 0x1A, 7: 0x1B,
        16: 0x1C, 6: 0x1D,
        18: 0x1E, 19: 0x1F, 20: 0x20, 21: 0x21, 23: 0x22, 22: 0x23, 26: 0x24, 28: 0x25, 25: 0x26, 29: 0x27,
        36: 0x28, 53: 0x29, 51: 0x2A, 48: 0x2B, 49: 0x2C, 27: 0x2D, 24: 0x2E, 33: 0x2F, 30: 0x30, 42: 0x31,
        41: 0x33, 39: 0x34, 50: 0x35, 43: 0x36, 47: 0x37, 44: 0x38, 57: 0x39, 10: 0x64,
        122: 0x3A, 120: 0x3B, 99: 0x3C, 118: 0x3D, 96: 0x3E, 97: 0x3F, 98: 0x40, 100: 0x41, 101: 0x42, 109: 0x43, 103: 0x44, 111: 0x45,
        115: 0x4A, 116: 0x4B, 117: 0x4C, 119: 0x4D, 121: 0x4E, 124: 0x4F, 123: 0x50, 125: 0x51, 126: 0x52,
        59: 0xE0, 56: 0xE1, 58: 0xE2, 55: 0xE3, 62: 0xE4, 60: 0xE5, 61: 0xE6, 54: 0xE7,
        // F13 to F20, Help, and the number pad.
        105: 0x68, 107: 0x69, 113: 0x6A, 106: 0x6B, 64: 0x6C, 79: 0x6D, 80: 0x6E, 90: 0x6F, 114: 0x49,
        71: 0x53, 75: 0x54, 67: 0x55, 78: 0x56, 69: 0x57, 76: 0x58,
        83: 0x59, 84: 0x5A, 85: 0x5B, 86: 0x5C, 87: 0x5D, 88: 0x5E, 89: 0x5F, 91: 0x60, 92: 0x61, 82: 0x62, 65: 0x63, 81: 0x67,
    ]

    public static func usage(forMacKeyCode code: UInt16) -> UInt16? { table[code] }

    private static let reverse: [UInt16: UInt16] = Dictionary(table.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })

    /// The Mac virtual key code that types a USB keyboard usage: the other way round from `usage(forMacKeyCode:)`. Nil for a
    /// usage the Mac table does not have, which a macro skips.
    public static func macKeyCode(forUsage usage: Int) -> UInt16? {
        guard (0...0xFFFF).contains(usage) else { return nil }
        return reverse[UInt16(usage)]
    }

    /// Is this usage a modifier (Ctrl, Shift, Alt or Cmd, either side)?
    public static func isModifier(_ usage: UInt16) -> Bool { (0xE0...0xE7).contains(usage) }

    private static let plain: [UInt16: Character] = {
        var m: [UInt16: Character] = [:]
        for (i, c) in "abcdefghijklmnopqrstuvwxyz".enumerated() { m[0x04 + UInt16(i)] = c }
        for (i, c) in "1234567890".enumerated() { m[0x1E + UInt16(i)] = c }
        m[0x2C] = " "; m[0x2D] = "-"; m[0x2E] = "="; m[0x2F] = "["; m[0x30] = "]"; m[0x31] = "\\"
        m[0x33] = ";"; m[0x34] = "'"; m[0x35] = "`"; m[0x36] = ","; m[0x37] = "."; m[0x38] = "/"
        return m
    }()

    /// The character this key types with nothing held, if it is a plain typing key.
    public static func character(forUsage usage: UInt16) -> Character? { plain[usage] }
}

/// Collects key presses and releases and turns them into macro actions.
public struct MacroRecorder: Sendable {
    public struct Event: Equatable, Sendable {
        public var usage: UInt16
        public var isDown: Bool
        /// Seconds since recording began.
        public var time: Double
        public init(usage: UInt16, isDown: Bool, time: Double) { self.usage = usage; self.isDown = isDown; self.time = time }
    }

    public private(set) var events: [Event] = []
    private var held: Set<UInt16> = []

    public init() {}

    public var isEmpty: Bool { events.isEmpty }

    /// Add a press or release. Repeats from holding a key down are ignored.
    public mutating func record(usage: UInt16, isDown: Bool, at time: Double) {
        if isDown { guard held.insert(usage).inserted else { return } } else { guard held.remove(usage) != nil else { return } }
        events.append(Event(usage: usage, isDown: isDown, time: time))
    }

    /// The macro for what was recorded. A press straight followed by its own release becomes a tap; runs of plain typing
    /// become text. With `keepTiming`, pauses longer than `pause` seconds become waits.
    public func actions(keepTiming: Bool = false, pause: Double = 0.12) -> [MacroAction] {
        var out: [MacroAction] = []
        var heldModifiers = 0
        var i = 0
        func appendText(_ c: Character) {
            if case .text(let s)? = out.last { out[out.count - 1] = .text(s + String(c)) } else { out.append(.text(String(c))) }
        }
        var previousEnd: Double?
        while i < events.count {
            let e = events[i]
            if keepTiming, let end = previousEnd, e.time - end > pause {
                out.append(.delay(Int((e.time - end) * 1000 / 10) * 10))
            }
            if e.isDown, i + 1 < events.count, !events[i + 1].isDown, events[i + 1].usage == e.usage {
                if heldModifiers == 0, let ch = MacKeys.character(forUsage: e.usage) { appendText(ch) } else { out.append(.tap(e.usage)) }
                previousEnd = events[i + 1].time
                i += 2
                continue
            }
            if MacKeys.isModifier(e.usage) { heldModifiers += e.isDown ? 1 : -1; heldModifiers = max(0, heldModifiers) }
            out.append(e.isDown ? .down(e.usage) : .up(e.usage))
            previousEnd = e.time
            i += 1
        }
        // Anything still held when recording stopped is let go, so the macro cannot leave a key stuck.
        for u in held.sorted() { out.append(.up(u)) }
        return out
    }
}

public extension MacroRecorder {
    /// What was recorded as macro steps: every press and release as a `key` step, with `wait` steps for the gaps. With `keepTiming`
    /// the gaps are the real ones, rounded to 10 ms (a gap under 10 ms makes no wait, and one over a minute is split into several);
    /// without it every step is 50 ms after the one before. Anything still held when recording stopped is let go at the end, and
    /// there are never more steps than a macro may have.
    func macroSteps(keepTiming: Bool, fixedGapMs: Int = 50) -> [MacroStep] {
        var out: [MacroStep] = []
        var previous: Double?
        func wait(_ ms: Int) {
            var left = ms
            while left >= MacroLimits.minWaitMilliseconds {
                let chunk = min(left, MacroLimits.maxWaitMilliseconds)
                out.append(.wait(chunk)); left -= chunk
            }
        }
        var down = Set<UInt16>()
        for e in events {
            if let previous {
                if keepTiming { wait(Int(((e.time - previous) * 1000 / 10).rounded()) * 10) } else { wait(fixedGapMs) }
            }
            out.append(.key(Int(e.usage), e.isDown ? .down : .up))
            if e.isDown { down.insert(e.usage) } else { down.remove(e.usage) }
            previous = e.time
        }
        for u in down.sorted() { out.append(.key(Int(u), .up)) }
        return Array(out.prefix(MacroLimits.maxSteps))
    }
}
