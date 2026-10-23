import Foundation

// MARK: - Options

/// How long a typing test runs: a time, or a number of words.
public enum TypingLimit: String, Codable, CaseIterable, Sendable {
    case seconds15, seconds30, seconds60, seconds120, words10, words25, words50, words100

    public var isTimed: Bool { seconds > 0 }
    public var seconds: Int {
        switch self { case .seconds15: return 15; case .seconds30: return 30; case .seconds60: return 60; case .seconds120: return 120; default: return 0 }
    }
    public var wordCount: Int {
        switch self { case .words10: return 10; case .words25: return 25; case .words50: return 50; case .words100: return 100; default: return 0 }
    }
    public var title: String { isTimed ? "\(seconds)" : "\(wordCount)" }
}

/// What the person chose for a test.
public struct TypingOptions: Equatable, Codable, Sendable {
    public var limit: TypingLimit
    public var numbers: Bool
    public var punctuation: Bool
    public var symbols: Bool
    public var adaptive: Bool

    public init(limit: TypingLimit = .seconds30, numbers: Bool = false, punctuation: Bool = false, symbols: Bool = false, adaptive: Bool = false) {
        self.limit = limit; self.numbers = numbers; self.punctuation = punctuation; self.symbols = symbols; self.adaptive = adaptive
    }

    public var isTimed: Bool { limit.isTimed }
    public var seconds: Int { limit.seconds }

    /// How many words to make: the count for a word test, plenty for a timed one (nobody types 300 words in 120 seconds, and the text is only drawn as far as needed).
    public var wordsNeeded: Int { isTimed ? 320 : limit.wordCount }

    /// A short line for the history list, for example "30 seconds, numbers, adaptive". Never any text.
    public var label: String {
        var out = isTimed ? "\(seconds) seconds" : "\(limit.wordCount) words"
        if symbols { out += ", symbols" }
        if numbers { out += ", numbers" }
        if punctuation { out += ", punctuation" }
        if adaptive { out += ", adaptive" }
        return out
    }
}

// MARK: - Seeded random numbers

/// A small, repeatable random source (SplitMix64), so a given seed always makes the same text and the generator can be tested.
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - Text

/// Builds the text to type. The adaptive mode leans towards words made of the keys the person gets wrong; all it needs is a count per key, never text.
public enum TypingTextBuilder {
    /// Snippets for the symbols mode (programmers): brackets, operators and the shapes of identifiers, written for Perch.
    public static let symbolTokens: [String] = [
        "{}", "()", "[]", "<>", "=>", "->", "!=", "==", "===", "<=", ">=", "&&", "||", "++", "--", "+=", "-=", "*=", "::", "...", "//", "/*", "*/", ";", "$value", "@name", "#id",
        "x = 1;", "i++;", "a[i]", "f(x)", "if (a)", "for (;;)", "{ a: 1 }", "user_name", "getValue()", "isReady", "MAX_SIZE", "tmp_1", "a && b", "a || b", "!done", "~mask", "x ^ y", "n % 2",
        "\"text\"", "'c'", "`tpl`", "path/to/file", "key=value", "a ? b : c", "a, b, c", "x -> y", "<div>", "</p>", "%d", "\\n", "0x1F", "#!/bin/sh", "@@", "&ref", "*ptr", "_id", "a_b_c",
        "camelCase", "snake_case", "PascalCase", "kebab-case", "fetchData()", "let total = 0", "var count_1", "return x;", "map(f)", "list[0]", "get_item(key)", "isEmpty", "onClick", "file_name.txt",
        "(a + b) * c", "if (!ok) {", "} else {", "[1, 2, 3]", "{ \"id\": 7 }", "x => x * 2", "$(HOME)", "--verbose", "-n 5", "std::vec", "self.name", "this.value", "i < n", "j >= 0", "a |= b", "a &= b",
    ]

    /// The words for a test, `count` of them.
    public static func words<G: RandomNumberGenerator>(_ options: TypingOptions, count: Int, using rng: inout G, weakKeys: [Character: Double] = [:]) -> [String] {
        var words: [String] = []
        words.reserveCapacity(count)
        let useWeights = options.adaptive && !weakKeys.isEmpty
        let wordWeights = useWeights ? TypingWords.all.map { weight(of: $0, weakKeys: weakKeys) } : []
        let tokenWeights = useWeights ? symbolTokens.map { weight(of: $0, weakKeys: weakKeys) } : []
        for _ in 0..<count {
            var w: String
            if options.symbols && Double.random(in: 0..<1, using: &rng) < 0.6 {
                w = pick(symbolTokens, weights: tokenWeights, using: &rng)
            } else {
                w = pick(TypingWords.all, weights: wordWeights, using: &rng)
            }
            if options.numbers && Double.random(in: 0..<1, using: &rng) < 0.15 { w = String(Int.random(in: 0..<10_000, using: &rng)) }
            words.append(w)
        }
        if options.punctuation { addPunctuation(&words, using: &rng) }
        return words
    }

    /// The text of a test as one string, words separated by single spaces.
    public static func text<G: RandomNumberGenerator>(_ options: TypingOptions, using rng: inout G, weakKeys: [Character: Double] = [:]) -> String {
        words(options, count: options.wordsNeeded, using: &rng, weakKeys: weakKeys).joined(separator: " ")
    }

    /// How much more often a word is picked: 1 for a word made of keys the person gets right, up to 6 more for each key they always get wrong.
    public static func weight(of word: String, weakKeys: [Character: Double]) -> Double {
        guard !weakKeys.isEmpty else { return 1 }
        var w = 1.0
        for c in Set(word.lowercased()) {
            if let e = weakKeys[c] { w += 6 * min(max(e, 0), 1) }
        }
        return w
    }

    private static func pick<G: RandomNumberGenerator>(_ list: [String], weights: [Double], using rng: inout G) -> String {
        guard weights.count == list.count, !weights.isEmpty else { return list[Int.random(in: 0..<list.count, using: &rng)] }
        let total = weights.reduce(0, +)
        var target = Double.random(in: 0..<1, using: &rng) * total
        for (i, w) in weights.enumerated() {
            target -= w
            if target <= 0 { return list[i] }
        }
        return list[list.count - 1]
    }

    private static func addPunctuation<G: RandomNumberGenerator>(_ words: inout [String], using rng: inout G) {
        var capital = true
        for i in words.indices {
            var w = words[i]
            guard let first = w.first, first.isLetter else { continue }
            if capital { w = first.uppercased() + w.dropFirst(); capital = false }
            let r = Double.random(in: 0..<1, using: &rng)
            if i == words.count - 1 || r < 0.08 {
                w += Double.random(in: 0..<1, using: &rng) < 0.8 ? "." : "?"
                capital = true
            } else if r < 0.2 { w += "," } else if r < 0.24 { w += ";" }
            words[i] = w
        }
    }
}

// MARK: - A test in progress

public enum TypingCharState: Sendable { case untyped, correct, wrong }

/// The scores of a finished (or stopped) test.
public struct TypingResult: Equatable, Sendable {
    public var wpm: Double
    public var rawWpm: Double
    public var accuracy: Double
    public var consistency: Double
    public var seconds: Double
    public var correctChars: Int
    public var typedChars: Int
    public var keystrokes: Int
    public var wrongKeystrokes: Int
    /// Per key (lower case): how many times it was wanted, and how many of those were wrong. Counts only; never what was typed.
    public var keystrokesByKey: [Character: Int]
    public var errorsByKey: [Character: Int]

    public init(wpm: Double, rawWpm: Double, accuracy: Double, consistency: Double, seconds: Double, correctChars: Int, typedChars: Int, keystrokes: Int, wrongKeystrokes: Int,
                keystrokesByKey: [Character: Int], errorsByKey: [Character: Int]) {
        self.wpm = wpm; self.rawWpm = rawWpm; self.accuracy = accuracy; self.consistency = consistency; self.seconds = seconds; self.correctChars = correctChars
        self.typedChars = typedChars; self.keystrokes = keystrokes; self.wrongKeystrokes = wrongKeystrokes; self.keystrokesByKey = keystrokesByKey; self.errorsByKey = errorsByKey
    }

    /// The keys that were missed, worst first (ties by key), each with its misses and how many times it was wanted.
    public var worstKeys: [(key: Character, errors: Int, strokes: Int)] {
        errorsByKey.filter { $0.value > 0 }
            .map { (key: $0.key, errors: $0.value, strokes: keystrokesByKey[$0.key] ?? $0.value) }
            .sorted { $0.errors != $1.errors ? $0.errors > $1.errors : String($0.key) < String($1.key) }
    }

    public static func == (a: TypingResult, b: TypingResult) -> Bool {
        a.wpm == b.wpm && a.rawWpm == b.rawWpm && a.accuracy == b.accuracy && a.consistency == b.consistency && a.seconds == b.seconds && a.correctChars == b.correctChars
            && a.typedChars == b.typedChars && a.keystrokes == b.keystrokes && a.wrongKeystrokes == b.wrongKeystrokes && a.keystrokesByKey == b.keystrokesByKey && a.errorsByKey == b.errorsByKey
    }
}

/// One typing test: the target text, what has been typed, and the scores. Time is passed in (seconds on any steady clock), so it is tested without waiting.
/// A wrong key still moves the caret and Backspace takes the last character back. The clock starts at the first key. Only counts are kept per key.
public struct TypingSession: Sendable {
    public let target: [Character]
    public let options: TypingOptions
    private var typed: [Character] = []
    private var startTime: Double?
    private var lastTime: Double = 0
    private var stopped = false
    private var keystrokes = 0
    private var wrongKeystrokes = 0
    private var errors: [Character: Int] = [:]
    private var strokes: [Character: Int] = [:]
    /// Characters typed (all of them, right or wrong) by the end of each whole second, for consistency.
    private var secondTotals: [Int] = []

    public init(text: String, options: TypingOptions) {
        target = Array(text)
        self.options = options
    }

    public var caret: Int { typed.count }
    public var started: Bool { startTime != nil }

    public var isFinished: Bool {
        if stopped { return true }
        if let s = startTime, options.isTimed, lastTime - s >= Double(options.seconds) { return true }
        return !options.isTimed && typed.count >= target.count
    }

    public func state(at index: Int) -> TypingCharState {
        guard index < typed.count, index < target.count else { return .untyped }
        return typed[index] == target[index] ? .correct : .wrong
    }

    /// Seconds left in a timed test (the whole limit before the first key).
    public func secondsLeft(now: Double) -> Double {
        guard options.isTimed else { return 0 }
        guard let s = startTime else { return Double(options.seconds) }
        return max(0, Double(options.seconds) - (now - s))
    }

    /// Type a character. Ignored once finished or past the end of the text.
    public mutating func type(_ c: Character, at now: Double) {
        tick(now)
        guard !isFinished, typed.count < target.count else { return }
        if startTime == nil { startTime = now }
        lastTime = now
        let expected = target[typed.count]
        keystrokes += 1
        let key = Character(expected.lowercased())
        strokes[key, default: 0] += 1
        if c != expected { wrongKeystrokes += 1; errors[key, default: 0] += 1 }
        typed.append(c)
        sample(now)
    }

    public mutating func backspace(at now: Double) {
        tick(now)
        guard !isFinished, !typed.isEmpty else { return }
        typed.removeLast()
        lastTime = now
    }

    /// Move the clock on (a timer calls this): a timed test ends when its time is up.
    public mutating func tick(_ now: Double) {
        guard let s = startTime, !stopped else { return }
        lastTime = max(lastTime, now)
        if options.isTimed, lastTime - s >= Double(options.seconds) {
            lastTime = s + Double(options.seconds)
            sample(lastTime)
            stopped = true
        } else {
            sample(lastTime)
        }
    }

    public mutating func stop(at now: Double) { tick(now); stopped = true }

    private mutating func sample(_ now: Double) {
        guard let s = startTime else { return }
        let whole = Int((now - s).rounded(.down))
        while secondTotals.count < whole { secondTotals.append(typed.count) }
    }

    public func result() -> TypingResult {
        let seconds = startTime.map { max(0.001, lastTime - $0) } ?? 0.001
        var correct = 0
        for i in 0..<typed.count where typed[i] == target[i] { correct += 1 }
        let minutes = seconds / 60
        let r1 = { (v: Double) in (v * 10).rounded() / 10 }
        return TypingResult(wpm: r1(Double(correct) / 5 / minutes), rawWpm: r1(Double(typed.count) / 5 / minutes),
                            accuracy: keystrokes == 0 ? 0 : r1(100 * Double(keystrokes - wrongKeystrokes) / Double(keystrokes)),
                            consistency: r1(Self.consistency(of: secondTotals)), seconds: (seconds * 100).rounded() / 100,
                            correctChars: correct, typedChars: typed.count, keystrokes: keystrokes, wrongKeystrokes: wrongKeystrokes,
                            keystrokesByKey: strokes, errorsByKey: errors)
    }

    /// 100 for an even pace, lower the more the speed swings from second to second (one minus the spread over the mean, held to 0 to 100).
    /// `totals` is the number of characters typed by the end of each whole second.
    public static func consistency(of totals: [Int]) -> Double {
        var perSecond: [Double] = []
        var previous = 0
        for t in totals { perSecond.append(Double(t - previous) * 12); previous = t }     // characters a second as words a minute: x 60 / 5
        guard perSecond.count >= 2 else { return perSecond.isEmpty ? 0 : 100 }
        let mean = perSecond.reduce(0, +) / Double(perSecond.count)
        guard mean > 0 else { return 0 }
        let variance = perSecond.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(perSecond.count)
        return min(100, max(0, 100 * (1 - variance.squareRoot() / mean)))
    }
}

// MARK: - What is kept

/// One finished test as it is kept: the scores only, never the text.
public struct TypingHistoryEntry: Codable, Equatable, Sendable, Identifiable {
    public var when: Date
    public var label: String
    public var wpm: Double
    public var rawWpm: Double
    public var accuracy: Double
    public var consistency: Double
    public var seconds: Double
    public var id: Date { when }

    public init(when: Date, label: String, wpm: Double, rawWpm: Double, accuracy: Double, consistency: Double, seconds: Double) {
        self.when = when; self.label = label; self.wpm = wpm; self.rawWpm = rawWpm; self.accuracy = accuracy; self.consistency = consistency; self.seconds = seconds
    }
}

/// What is stored locally (`typing-history.json`): the last results, and a count per key (wanted, and missed) that steers the adaptive mode. Never any typed text.
public struct TypingStore: Codable, Equatable, Sendable {
    public static let maxHistory = 50
    public var history: [TypingHistoryEntry] = []
    public var strokes: [String: Int] = [:]
    public var errors: [String: Int] = [:]

    public init() {}

    public mutating func add(_ result: TypingResult, options: TypingOptions, when: Date) {
        history.insert(TypingHistoryEntry(when: when, label: options.label, wpm: result.wpm, rawWpm: result.rawWpm, accuracy: result.accuracy,
                                          consistency: result.consistency, seconds: result.seconds), at: 0)
        if history.count > Self.maxHistory { history.removeLast(history.count - Self.maxHistory) }
        for (k, v) in result.keystrokesByKey { strokes[String(k), default: 0] += v }
        for (k, v) in result.errorsByKey { errors[String(k), default: 0] += v }
    }

    /// For each key with enough presses to judge, its miss rate (0 to 1): the weights for the adaptive mode.
    public func weakKeys(minStrokes: Int = 5) -> [Character: Double] {
        var out: [Character: Double] = [:]
        for (k, e) in errors where k.count == 1 && e > 0 {
            let s = strokes[k] ?? 0
            if s >= minStrokes, let c = k.first { out[c] = min(1, Double(e) / Double(s)) }
        }
        return out
    }

    public mutating func clearKeyCounts() { strokes = [:]; errors = [:] }

    public func encoded() -> Data? {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try? enc.encode(self)
    }

    /// An empty store for nothing, or for a file that cannot be read.
    public static func decode(_ data: Data?) -> TypingStore {
        guard let data else { return TypingStore() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(TypingStore.self, from: data)) ?? TypingStore()
    }
}
