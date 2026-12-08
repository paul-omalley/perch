import Foundation

// Teleprompter window maths with no AppKit: the map from a reading position (a fractional spoken-word index) to a height in the laid-out
// script and back, sentence and section stops for the jump keys, the 3-2-1 count in, the frame clock, progress and time, how often the
// position is saved, and the blocks a stored script shows. The window feeds in the numbers; everything here is tested.

/// Where each spoken word sits vertically in the laid-out script, collapsed to one entry per line. The height for a position runs smoothly from
/// one line's first word to the next line's first word, so a steady pace scrolls at a steady speed instead of jumping a line at a time.
public struct ScrollLineMap: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        /// The index of the first spoken word on the line.
        public var firstWord: Int
        /// The line's height in the laid-out script (its middle, say: the caller decides, as long as it is the same for every line).
        public var y: Double

        public init(firstWord: Int, y: Double) { self.firstWord = firstWord; self.y = y }
    }

    public let lines: [Line]
    public let wordCount: Int
    /// The height the position reaches at the very end of the script (just past the last line).
    public let endY: Double

    public static let empty = ScrollLineMap(wordYs: [], endY: 0)

    /// `wordYs[i]` is the height of word i's line. Heights should never go down; one that does (or is not a number) is held at the line above.
    public init(wordYs: [Double], endY: Double) {
        var lines: [Line] = []
        var last = -Double.infinity
        for (i, raw) in wordYs.enumerated() {
            let y = raw.isFinite ? max(raw, last) : last
            guard y.isFinite else { continue }        // only possible before the first usable height
            if lines.isEmpty || y > last + 0.5 { lines.append(Line(firstWord: i, y: y)) }
            last = max(last, y)
        }
        self.lines = lines
        self.wordCount = lines.isEmpty ? 0 : wordYs.count
        let lastY = lines.last?.y ?? 0
        self.endY = endY.isFinite ? max(endY, lastY) : lastY
    }

    /// The height for a position (clamped to the script; NaN is the top).
    public func y(at position: Double) -> Double {
        guard let first = lines.first else { return 0 }
        let p = position.isNaN ? 0 : min(max(position, 0), Double(wordCount))
        let i = lineIndex(containing: p)
        let (startWord, startY) = (Double(lines[i].firstWord), lines[i].y)
        let (endWord, endHeight) = i + 1 < lines.count ? (Double(lines[i + 1].firstWord), lines[i + 1].y) : (Double(wordCount), endY)
        guard p > startWord, endWord > startWord else { return i == 0 ? min(startY, first.y) : startY }
        return startY + (p - startWord) / (endWord - startWord) * (endHeight - startY)
    }

    /// The position whose height is `y` (the inverse of `y(at:)`), clamped to the script.
    public func position(atY y: Double) -> Double {
        guard let first = lines.first, !y.isNaN else { return 0 }
        if y <= first.y { return Double(first.firstWord) }
        if y >= endY { return Double(wordCount) }
        // The last line whose height is at or above y.
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].y <= y { lo = mid } else { hi = mid - 1 }
        }
        let startWord = Double(lines[lo].firstWord), startY = lines[lo].y
        let (endWord, endHeight) = lo + 1 < lines.count ? (Double(lines[lo + 1].firstWord), lines[lo + 1].y) : (Double(wordCount), endY)
        guard endHeight > startY else { return startWord }
        return startWord + (y - startY) / (endHeight - startY) * (endWord - startWord)
    }

    private func lineIndex(containing p: Double) -> Int {
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if Double(lines[mid].firstWord) <= p { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
}

/// Stops for the "back a sentence" and "next section" keys, as spoken-word indices.
public enum ScriptNavigation {
    public struct Section: Equatable, Sendable {
        public var title: String
        public var level: Int
        /// The first spoken word after the heading (the word count when nothing follows it).
        public var word: Int

        public init(title: String, level: Int, word: Int) { self.title = title; self.level = level; self.word = word }
    }

    /// The first word of each spoken block, and each word that follows one ending in `.`, `!` or `?` (closing quotes and brackets allowed).
    public static func sentenceStarts(_ blocks: [ScriptBlock]) -> [Int] {
        var starts: [Int] = []
        var index = 0
        for case .spoken(let text) in blocks {
            let words = text.split(whereSeparator: { $0.isWhitespace })
            for (i, word) in words.enumerated() {
                if i == 0 { starts.append(index) }
                else if endsSentence(words[i - 1]) { starts.append(index) }
                index += 1
            }
        }
        return starts
    }

    /// The first word of each spoken block (a paragraph), for a clicker set to step a paragraph at a time.
    public static func paragraphStarts(_ blocks: [ScriptBlock]) -> [Int] {
        var starts: [Int] = []
        var index = 0
        for case .spoken(let text) in blocks {
            let count = text.split(whereSeparator: { $0.isWhitespace }).count
            if count > 0 { starts.append(index) }
            index += count
        }
        return starts
    }

    /// Each heading, with the spoken word it leads to.
    public static func sections(_ blocks: [ScriptBlock]) -> [Section] {
        var sections: [Section] = []
        var index = 0
        for block in blocks {
            switch block {
            case .heading(let level, let text): sections.append(Section(title: text, level: level, word: index))
            case .spoken(let text): index += text.split(whereSeparator: { $0.isWhitespace }).count
            case .direction: break
            }
        }
        return sections
    }

    /// Where a jump of `steps` stops lands from `position`. Forward goes to the next stop after the position (staying put when there is none).
    /// Back goes to the start of the current stop when at least one word into it, otherwise to the one before (the top when there is none).
    public static func target(from position: Double, stops: [Int], steps: Int, wordCount: Int) -> Double {
        let p = position.isNaN ? 0 : min(max(position, 0), Double(max(wordCount, 0)))
        if steps == 0 { return position.isFinite ? p : 0 }
        let n = steps == Int.min ? Int.max : abs(steps)
        if steps > 0 {
            guard let k = stops.firstIndex(where: { Double($0) > p + 0.01 }) else { return p }
            let i = n - 1 >= stops.count - k ? stops.count - 1 : k + n - 1
            return Double(stops[i])
        }
        guard let k = stops.lastIndex(where: { Double($0) <= p - 1 }) else { return 0 }
        return Double(stops[n - 1 > k ? 0 : k - (n - 1)])
    }

    private static func endsSentence(_ word: Substring) -> Bool {
        let closers: Set<Character> = ["\"", "'", ")", "]", "\u{201D}", "\u{2019}"]
        var w = word
        while let c = w.last, closers.contains(c) { w = w.dropLast() }
        guard let c = w.last else { return false }
        return c == "." || c == "!" || c == "?" || c == "\u{2026}"
    }
}

/// The 3-2-1 count in before a script starts moving.
public enum TeleprompterCountdown {
    public static let seconds = 3.0

    /// The number to show `elapsed` seconds into the count (3, 2, 1), or nil once it is over (or for a time that is not a number).
    public static func value(elapsed: Double) -> Int? {
        guard !elapsed.isNaN else { return nil }
        let t = max(elapsed, 0)
        guard t < seconds else { return nil }
        return Int(seconds) - Int(t)
    }
}

/// The time between two display frames, safe to feed to the pace maths.
public enum FrameClock {
    /// The most one frame may move the script, so a stall, a sleep or a debugger pause does not leap ahead.
    public static let maxDelta = 0.25

    /// Seconds from `previous` to `now`: 0 for the first frame, a step back or anything not finite, at most `maxDelta`.
    public static func delta(from previous: Double?, to now: Double) -> Double {
        guard let previous, previous.isFinite, now.isFinite else { return 0 }
        let d = now - previous
        guard d.isFinite, d > 0 else { return 0 }
        return min(d, maxDelta)
    }
}

/// How far through the script the reader is, in a fraction and in time at the current pace.
public struct TeleprompterProgress: Equatable, Sendable {
    public var fraction: Double
    public var elapsed: Double
    public var remaining: Double

    public init(position: Double, wordCount: Int, totalSeconds: Double) {
        guard wordCount > 0, position.isFinite, totalSeconds.isFinite, totalSeconds > 0 else {
            fraction = 0; elapsed = 0; remaining = 0
            if wordCount > 0, position.isFinite { fraction = min(max(position / Double(wordCount), 0), 1) }
            return
        }
        fraction = min(max(position / Double(wordCount), 0), 1)
        elapsed = fraction * totalSeconds
        remaining = totalSeconds - elapsed
    }

    /// Seconds to read `wordCount` words at `wpm`: the same as `ScriptStats.seconds`, from a word count the caller already has, so the
    /// window can work out the time every frame without splitting the script again. Zero for no words or a pace that is not above zero.
    public static func totalSeconds(wordCount: Int, wpm: Int) -> Double {
        guard wordCount > 0, wpm > 0 else { return 0 }
        return Double(wordCount) / Double(wpm) * 60
    }

    /// "m:ss", or "h:mm:ss" from an hour, rounded to the second. Anything negative or not a number is "0:00".
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(min(seconds, 359_999).rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// How often the reading position is written back to the library while it moves: at most once per `interval` seconds, and only when it changed.
/// Pausing, hiding and opening another script save straight away (the caller does that and calls `markSaved`).
public struct PositionSaveDebounce: Equatable, Sendable {
    public var interval: Double = 5
    public private(set) var savedPosition: Double
    public private(set) var savedAt: Double

    public init(saved position: Double, at time: Double) { savedPosition = position; savedAt = time }

    /// True (and remembered as saved) when the position moved since the last save and `interval` seconds have passed.
    public mutating func shouldSave(position: Double, now: Double) -> Bool {
        guard position.isFinite, now.isFinite, abs(position - savedPosition) > 0.01, now - savedAt >= interval else { return false }
        markSaved(position: position, now: now)
        return true
    }

    public mutating func markSaved(position: Double, now: Double) {
        if position.isFinite { savedPosition = position }
        if now.isFinite { savedAt = now }
    }
}

/// The blocks a stored script shows: the cleaner's, or with "Use raw text" every paragraph as it is (whitespace collapsed, nothing removed).
public enum TeleprompterBlocks {
    public static func blocks(raw: String, useRaw: Bool, options: CleanerOptions) -> (title: String?, blocks: [ScriptBlock]) {
        guard useRaw else {
            let r = ScriptCleaner.clean(raw, options: options)
            return (r.title, r.blocks)
        }
        var blocks: [ScriptBlock] = []
        var paragraph: [Substring] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.spoken(text: paragraph.joined(separator: " "))) }
            paragraph = []
        }
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let words = line.split(whereSeparator: { $0.isWhitespace })
            if words.isEmpty { flush() } else { paragraph.append(contentsOf: words) }
        }
        flush()
        return (nil, blocks)
    }
}
