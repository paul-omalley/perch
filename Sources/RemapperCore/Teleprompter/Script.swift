import Foundation

// Teleprompter script model: the cleaned, ordered pieces of a script, and the word and time maths that come from them.
// Pure and tested. The cleaner that produces blocks lives in ScriptCleaner.swift.

/// One piece of a cleaned script. Headings are section markers, `spoken` is what is read aloud,
/// and `direction` is a stage direction (shown dimmed, skipped by Voice mode and by pace timing).
public enum ScriptBlock: Equatable, Codable, Sendable {
    case heading(level: Int, text: String)
    case spoken(text: String)
    case direction(text: String)
}

/// Something the cleaner took out, with the name of the rule that did it (a `CleanerOptions` field name),
/// so the "what was removed" view can show it and nothing disappears silently.
public struct RemovedItem: Equatable, Codable, Sendable {
    public var rule: String
    public var text: String

    public init(rule: String, text: String) { self.rule = rule; self.text = text }
}

public struct CleanResult: Equatable, Sendable {
    /// The `title` property from the front matter, when there is one.
    public var title: String?
    public var blocks: [ScriptBlock]
    public var removed: [RemovedItem]

    public init(title: String?, blocks: [ScriptBlock], removed: [RemovedItem]) {
        self.title = title; self.blocks = blocks; self.removed = removed
    }
}

/// Word counts and the time estimate. Only `spoken` blocks count: headings and directions are not read aloud.
public enum ScriptStats {
    /// The raw words (split on any whitespace) of the spoken blocks, in order.
    public static func spokenWords(_ blocks: [ScriptBlock]) -> [String] {
        var words: [String] = []
        for case .spoken(let text) in blocks {
            words.append(contentsOf: text.split(whereSeparator: { $0.isWhitespace }).map(String.init))
        }
        return words
    }

    public static func wordCount(_ blocks: [ScriptBlock]) -> Int {
        var n = 0
        for case .spoken(let text) in blocks { n += text.split(whereSeparator: { $0.isWhitespace }).count }
        return n
    }

    /// Seconds to read the spoken words at `wpm` words per minute. Zero for no words or a pace that is not above zero.
    public static func seconds(blocks: [ScriptBlock], wpm: Int) -> Double {
        let words = wordCount(blocks)
        guard words > 0, wpm > 0 else { return 0 }
        return Double(words) / Double(wpm) * 60
    }
}
