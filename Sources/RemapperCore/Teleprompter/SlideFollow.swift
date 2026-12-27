import Foundation

/// The cues shown as coloured badges. Any other stage direction keeps the plain style.
public enum CueKind: Equatable, Sendable {
    case pause, demo, nextSlide

    public static func of(_ direction: String) -> CueKind? {
        let t = direction.trimmingCharacters(in: .whitespaces).lowercased()
        func starts(_ word: String) -> Bool {
            t.hasPrefix(word) && !(t.dropFirst(word.count).first.map { $0.isLetter || $0.isNumber } ?? false)
        }
        if starts("next slide") { return .nextSlide }
        if starts("pause") { return .pause }
        if starts("demo") { return .demo }
        return nil
    }
}

/// Following a slideshow by counting clicks: which "# Slide N" the deck should be on. Slides without notes have no heading, so the
/// count is kept apart from the script's position and the script stays where it is on those.
public enum SlideFollow {
    public static func number(_ heading: String) -> Int? {
        let parts = heading.split(whereSeparator: { $0.isWhitespace })
        guard parts.count >= 2, parts[0].lowercased() == "slide" else { return nil }
        let digits = parts[1].prefix(while: { $0.isNumber })
        guard (1...4).contains(digits.count), !(parts[1].dropFirst(digits.count).first?.isLetter ?? false) else { return nil }
        return Int(digits)
    }

    /// The slide the given position is in: the last slide heading at or before it, else 1.
    public static func at(_ sections: [ScriptNavigation.Section], position: Double) -> Int {
        var slide = 1
        for s in sections where Double(s.word) <= position + 0.5 {
            if let n = number(s.title) { slide = n }
        }
        return slide
    }

    /// One click on or back, from the first slide to the last one the script has notes for.
    public static func step(_ sections: [ScriptNavigation.Section], slide: Int, delta: Int) -> Int {
        let last = max(sections.compactMap { number($0.title) }.max() ?? 1, 1)
        return min(max(slide + delta, 1), last)
    }

    /// Where the slide's notes start, or nil when it has none.
    public static func word(_ sections: [ScriptNavigation.Section], slide: Int) -> Int? {
        sections.first { number($0.title) == slide }?.word
    }
}
