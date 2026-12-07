import Foundation

// Voice follow: matches what Paul has just said against the script words near the cursor and moves the cursor forward.
// Pure and tested. The follower (Task 10) feeds WhisperKit's rolling hypothesis into `hear` and seeks the run to the result.
//
// How it works:
// - Script words are normalised once (case, punctuation, accents, numbers spoken as words or digits) and indexed by token.
//   Indices stay aligned with the raw spoken words; a word that normalises to nothing (a lone dash) can never match.
// - Each `hear` takes only the last few normalised words of the transcript (fillers and bracketed tags such as
//   "[BLANK_AUDIO]" dropped) and finds chains of matches inside a bounded window around `position`. A chain may skip
//   a few script words (Paul skipped or Whisper missed them) and a few heard words (ad-libs, mis-hearings). Merged and
//   split words ("log in" heard as "login", "Datadog" heard as "data dog") count as one match.
// - The best forward chain wins (most matches, then nearest). Bigger moves need more evidence, and a chain that the
//   current place explains just as well (re-reading, a repeated phrase) never pulls the cursor ahead.
// - It never moves backwards on its own. `reanchor` is the only way back, and it fences off the words already heard so
//   the rolling text cannot drag the cursor straight back to where it was.
// Script text and transcripts are never logged.

public struct ScriptAligner {
    // MARK: Tuning (pinned by TeleprompterAlignerTests)

    /// Script words behind `position` searched, so a chain can include context already read.
    static let windowBehind = 40
    /// Script words ahead of `position` searched; nothing further ahead can ever match.
    static let windowAhead = 120
    /// Normalised transcript words looked at per call (the latest speech); older words are ignored.
    static let tailWords = 12
    /// Characters taken from the end of the transcript before splitting, so a long rolling text costs the same as a short one.
    static let tailCharacters = 800
    /// Largest step between matched heard words in a chain (3 = up to two extra or mis-heard words in between).
    static let maxTranscriptGap = 3
    /// Largest step between matched script words in a chain (4 = up to three skipped script words in between).
    static let maxScriptGap = 4
    /// A move of up to this many words needs only the last two matched words to be consecutive.
    static let smallStep = 4
    /// A move of more than `smallStep` and up to this many words also needs at least `mediumMinMatches` matches.
    static let longJump = 12
    /// Matches needed in a chain for a move of 5 to 12 words.
    static let mediumMinMatches = 3
    /// Consecutive matched words (consecutive in both script and transcript) needed for a move of more than `longJump` words.
    static let longJumpMinRun = 4
    /// Heard words remembered at `reanchor`; anything up to them in later transcripts is treated as already heard.
    static let fenceLength = 4
    /// Last fenced words that may be revised by the recogniser and still be recognised as the fence (two left to match).
    static let fenceRevisable = 2

    // MARK: State

    /// Index of the next script word to be read: one past the last matched word. 0 to the word count.
    public private(set) var position: Int

    private let count: Int
    private let spanEnd: [Int]                // per script word, the last word its token covers (a number said in words)
    private let isContent: [Bool]             // per script word, false for function words ("and", "the", "one") and empties
    private let ids: [String: Int]            // token to id, for script tokens and adjacent script pairs joined
    private let postings: [[Int]]             // id to sorted script indices holding that token
    private let joinedPostings: [[Int]]       // id to sorted script indices k where tokens k and k+1 joined give it
    private var lastHeard: [String] = []      // normalised words of the last transcript tail
    private var fence: [String]?              // set by reanchor: words heard before it

    /// True while words heard before the last `reanchor` are still being set aside (for tests).
    var isFenced: Bool { fence != nil }

    public init(scriptWords: [String], startIndex: Int = 0) {
        let (tokens, spanEnd) = Self.tokeniseWithSpans(scriptWords)
        var ids: [String: Int] = [:]
        var postings: [[Int]] = []
        var joined: [[Int]] = []
        func intern(_ token: String) -> Int {
            if let id = ids[token] { return id }
            let id = postings.count
            ids[token] = id
            postings.append([])
            joined.append([])
            return id
        }
        for (k, token) in tokens.enumerated() where !token.isEmpty {
            postings[intern(token)].append(k)
        }
        for k in tokens.indices where !tokens[k].isEmpty {
            let next = spanEnd[k] + 1
            if next < tokens.count, !tokens[next].isEmpty {
                joined[intern(tokens[k] + tokens[next])].append(k)
            }
        }
        self.count = tokens.count
        self.spanEnd = spanEnd
        self.isContent = tokens.map { !$0.isEmpty && !Self.functionWords.contains($0) }
        self.ids = ids
        self.postings = postings
        self.joinedPostings = joined
        self.position = min(max(startIndex, 0), tokens.count)
    }

    // MARK: Public API

    /// Feeds the latest rolling transcript. Returns the new position when it moved forward, otherwise nil
    /// (silence, unmatched speech, not enough evidence, or text already followed).
    public mutating func hear(_ transcript: String) -> Int? {
        let heard = Self.transcriptTail(transcript, words: Self.tailWords + Self.fenceLength)
        // Silence, fillers only or a tag such as [BLANK_AUDIO]: nothing to follow, and the fence and the last words
        // heard are kept (Pause stops the mic, so these arrive around every nudge).
        guard !heard.isEmpty else { return nil }
        defer { lastHeard = heard }
        guard count > 0 else { return nil }
        var fresh = heard[...]
        if let fence {
            if let end = Self.end(of: fence, in: heard) {
                fresh = heard[(end + 1)...]
            } else {
                self.fence = nil   // the old words have rolled out of the text, or it was replaced
            }
        }
        let tail = Array(fresh.suffix(Self.tailWords))
        guard !tail.isEmpty, let next = bestMove(tail), next > position else { return nil }
        position = next
        return next
    }

    /// Moves the cursor to `index` (clamped to the script), forwards or backwards. Used when Paul nudges the position
    /// by hand. Words heard before this call are fenced off so the rolling text does not pull the cursor back.
    public mutating func reanchor(at index: Int) {
        position = min(max(index, 0), count)
        fence = lastHeard.isEmpty ? nil : Array(lastHeard.suffix(Self.fenceLength))
    }

    /// Normalises one word for matching: lower case, accents and punctuation stripped, and numbers unified so that
    /// "15", "fifteen" and "Fifteen," all give "15" ("twenty-five" gives "25", "1,000" and "thousand" give "1000").
    public static func normalise(_ word: String) -> String {
        let lower = fold(word)
        return normalise(lower: lower, plain: stripped(lower))
    }

    // MARK: Matching

    private struct Match {
        var j0, j1: Int   // heard word span (j1 = j0 + 1 when two heard words make one script word)
        var k0, k1: Int   // script word span (k1 = k0 + 1 when one heard word covers two script words)
        var score = 1     // matches in the best chain ending here
        var run = 1       // consecutive matches ending here
        var ahead = 0     // content-word matches at or after `position` in the best chain ending here
        var linked = false // some chain ending here starts at or behind `position` (continuous with the current place)
    }

    private func bestMove(_ tail: [String]) -> Int? {
        let m = tail.count
        let lo = max(0, position - Self.windowBehind)
        let hi = min(count, position + Self.windowAhead)
        guard lo < hi else { return nil }

        var matches: [Match] = []
        func add(_ j0: Int, _ j1: Int, _ k0: Int, _ k1: Int, content: Bool) {
            guard k1 < hi else { return }
            var match = Match(j0: j0, j1: j1, k0: k0, k1: k1)
            match.ahead = content && k0 >= position ? 1 : 0
            match.linked = k1 < position
            matches.append(match)
        }
        for j in 0..<m {
            if let id = ids[tail[j]] {
                for k in Self.indices(postings[id], from: lo, below: hi) {
                    add(j, j, k, spanEnd[k], content: isContent[k])
                }
                for k in Self.indices(joinedPostings[id], from: lo, below: hi) {
                    let next = spanEnd[k] + 1
                    add(j, j, k, spanEnd[next], content: isContent[k] || isContent[next])
                }
            }
            if j + 1 < m, let id = ids[tail[j] + tail[j + 1]] {
                for k in Self.indices(postings[id], from: lo, below: hi) {
                    add(j, j + 1, k, spanEnd[k], content: isContent[k])
                }
            }
        }
        guard !matches.isEmpty else { return nil }

        // Chains: matches are in heard order, so every possible predecessor comes earlier in the array.
        for p in matches.indices {
            let cur = matches[p]
            var q = p - 1
            while q >= 0, matches[q].j0 >= cur.j0 - Self.maxTranscriptGap - 1 {
                let prev = matches[q]
                let dj = cur.j0 - prev.j1
                let dk = cur.k0 - prev.k1
                if dj >= 1, dj <= Self.maxTranscriptGap, dk >= 1, dk <= Self.maxScriptGap {
                    let score = prev.score + 1
                    let ahead = prev.ahead + cur.ahead
                    if score > matches[p].score || (score == matches[p].score && ahead > matches[p].ahead) {
                        matches[p].score = score
                        matches[p].ahead = ahead
                    }
                    if dj == 1, dk == 1 { matches[p].run = max(matches[p].run, prev.run + 1) }
                    if prev.linked { matches[p].linked = true }
                }
                q -= 1
            }
        }

        // The strongest chain at the current place (or behind it) ending at or after each heard word.
        var stayFrom = [Int](repeating: 0, count: m + 1)
        for match in matches where match.k1 + 1 <= position {
            stayFrom[match.j1] = max(stayFrom[match.j1], match.score)
        }
        if m > 0 { for j in stride(from: m - 1, through: 0, by: -1) { stayFrom[j] = max(stayFrom[j], stayFrom[j + 1]) } }

        var best: (score: Int, advance: Int)?
        for match in matches {
            let advance = match.k1 + 1 - position
            guard advance > 0 else { continue }
            if stayFrom[match.j1] >= match.score { continue }   // the current place explains this speech just as well
            let enough: Bool
            // Beyond a small step, function words alone ("and then we", "one of the") are not evidence: Paul ad-libs them.
            // A chain that runs on from the current place (each step within the gap limits) is reading, not an
            // ad-lib, so it needs no content word: this keeps chunked updates through function-word text in step.
            let evidence = match.ahead >= 1 || match.linked
            if advance > Self.longJump {
                enough = match.run >= Self.longJumpMinRun && evidence
            } else if advance > Self.smallStep {
                enough = match.run >= 2 && match.score >= Self.mediumMinMatches && evidence
            } else {
                enough = match.run >= 2
            }
            guard enough else { continue }
            if let b = best, b.score > match.score || (b.score == match.score && b.advance <= advance) { continue }
            best = (match.score, advance)
        }
        return best.map { position + $0.advance }
    }

    /// The elements of a sorted array within `from..<below`.
    private static func indices(_ sorted: [Int], from: Int, below: Int) -> ArraySlice<Int> {
        guard from < below, !sorted.isEmpty else { return [] }
        var a = 0, b = sorted.count
        while a < b { let mid = (a + b) / 2; if sorted[mid] < from { a = mid + 1 } else { b = mid } }
        var end = a
        while end < sorted.count, sorted[end] < below { end += 1 }
        return sorted[a..<end]
    }

    /// Where the fenced words end in `heard` (latest occurrence), or nil when they are gone. Tolerates up to
    /// `fenceRevisable` of the last fenced words having been revised: it matches a shorter start of the fence and
    /// treats as many words after it as heard too.
    private static func end(of fence: [String], in heard: [String]) -> Int? {
        for dropped in 0...min(fenceRevisable, max(fence.count - 2, 0)) {
            if let e = lastEnd(of: fence.dropLast(dropped), in: heard) { return min(e + dropped, heard.count - 1) }
        }
        return nil
    }

    private static func lastEnd(of needle: ArraySlice<String>, in hay: [String]) -> Int? {
        let n = needle.count
        guard n > 0, n <= hay.count else { return nil }
        for start in stride(from: hay.count - n, through: 0, by: -1) where hay[start..<(start + n)].elementsEqual(needle) {
            return start + n - 1
        }
        return nil
    }

    // MARK: Normalisation

    /// Hesitations Whisper writes out; never matched.
    static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "erm", "er", "ah", "ahh", "hmm", "hm", "mm", "mmm", "mhm"]

    /// Everyday words (normalised) that do not count as evidence for a move of more than `smallStep` words, because
    /// people ad-lib them all the time. "1" is "one" ("one of the").
    static let functionWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "then", "if", "of", "to", "in", "on", "at", "by", "for", "from",
        "with", "as", "into", "about", "up", "out", "over", "than", "too", "very", "also", "just", "now", "well",
        "is", "it", "its", "was", "were", "be", "been", "being", "are", "am", "do", "does", "did", "have", "has", "had",
        "i", "im", "we", "you", "youre", "he", "she", "they", "me", "us", "him", "her", "them", "my", "our",
        "your", "their", "this", "that", "thats", "these", "those", "there", "theres", "here", "what", "which", "who",
        "when", "where", "how", "why", "not", "no", "yes", "all", "can", "will", "would", "could", "should", "lets",
        "dont", "like", "get", "got", "go", "going", "really", "okay", "ok", "right", "know", "think", "some", "any", "1",
    ]

    /// The last `words` normalised words of a transcript, with fillers and bracketed tags removed.
    static func transcriptTail(_ transcript: String, words: Int) -> [String] {
        var text = Substring(transcript)
        var cut = false
        if let start = transcript.index(transcript.endIndex, offsetBy: -tailCharacters, limitedBy: transcript.startIndex),
           start > transcript.startIndex {
            cut = !transcript[transcript.index(before: start)].isWhitespace
            text = transcript[start...]
        }
        var cleaned = ""
        cleaned.reserveCapacity(text.utf8.count)
        var depth = 0
        for c in text {
            switch c {
            case "[", "(", "<", "{": depth += 1; cleaned.append(" ")
            case "]", ")", ">", "}": depth = max(0, depth - 1); cleaned.append(" ")
            default: if depth == 0 { cleaned.append(c) }
            }
        }
        var raw = cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if cut, !raw.isEmpty, !(text.first?.isWhitespace ?? true) { raw.removeFirst() }
        let tokens = tokenise(raw).filter { !$0.isEmpty && !fillers.contains($0) }
        return Array(tokens.suffix(words))
    }

    /// Normalised tokens, one per word (index aligned). A number said over several words ("one hundred and twenty")
    /// becomes one token on its first word and empty tokens on the rest, so it matches "120".
    static func tokenise(_ words: [String]) -> [String] { tokeniseWithSpans(words).tokens }

    /// As `tokenise`, plus for each word the index of the last word its token covers (the last word of a number said
    /// over several words, otherwise the word itself), so a match on the number ends after the whole number.
    static func tokeniseWithSpans(_ words: [String]) -> (tokens: [String], spanEnd: [Int]) {
        let lowered = words.map(fold)
        let plain = lowered.map(stripped)
        var out = [String](repeating: "", count: words.count)
        var spanEnd = Array(words.indices)
        var i = 0
        while i < words.count {
            if let number = parseNumber(plain, i), number.next - i >= 2 {
                out[i] = String(number.value)
                for k in i..<number.next { spanEnd[k] = number.next - 1 }
                i = number.next
            } else {
                out[i] = normalise(lower: lowered[i], plain: plain[i])
                i += 1
            }
        }
        return (out, spanEnd)
    }

    private static func normalise(lower: String, plain: String) -> String {
        if lower.contains("-") {
            let parts = lower.split(separator: "-").map { stripped(String($0)) }.filter { !$0.isEmpty }
            if parts.count > 1, let number = parseNumber(parts, 0), number.next == parts.count { return String(number.value) }
        }
        if let number = parseNumber([plain], 0) { return String(number.value) }
        return plain
    }

    private static func fold(_ word: String) -> String {
        let lower = word.lowercased()
        return lower.utf8.allSatisfy({ $0 < 0x80 }) ? lower : lower.folding(options: .diacriticInsensitive, locale: nil)
    }

    private static func stripped(_ word: String) -> String {
        if word.utf8.allSatisfy({ ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) }) { return word }
        return String(word.filter { $0.isLetter || $0.isNumber })
    }

    // MARK: Numbers (0 to 999,999 in words; digits pass through with separators removed)

    private static let units: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    ]
    private static let teens: [String: Int] = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    private typealias Parsed = (value: Int, next: Int)

    /// 0 to 99: "seven", "fifteen", "forty", "forty two".
    private static func parseSmall(_ w: [String], _ i: Int) -> Parsed? {
        guard i < w.count else { return nil }
        if let t = tens[w[i]] {
            if i + 1 < w.count, let u = units[w[i + 1]], u > 0 { return (t + u, i + 2) }
            return (t, i + 1)
        }
        if let v = teens[w[i]] ?? units[w[i]] { return (v, i + 1) }
        return nil
    }

    /// 0 to 999: a small number, or "[one to nine] hundred [and] [small]".
    private static func parseGroup(_ w: [String], _ i: Int) -> Parsed? {
        guard i < w.count else { return nil }
        var value: Int
        var j: Int
        if w[i] == "hundred" {
            value = 100; j = i + 1
        } else if let small = parseSmall(w, i) {
            guard small.next < w.count, w[small.next] == "hundred", (1...9).contains(small.value) else { return small }
            value = small.value * 100; j = small.next + 1
        } else {
            return nil
        }
        if j < w.count, w[j] == "and", let rest = parseSmall(w, j + 1) { return (value + rest.value, rest.next) }
        if let rest = parseSmall(w, j) { return (value + rest.value, rest.next) }
        return (value, j)
    }

    /// A number in words starting at `i`, up to "[group] thousand [and] [group]".
    private static func parseNumber(_ w: [String], _ i: Int) -> Parsed? {
        guard i < w.count else { return nil }
        if w[i] == "thousand" { return (1000, i + 1) }
        guard let group = parseGroup(w, i) else { return nil }
        guard group.value >= 1, group.next < w.count, w[group.next] == "thousand" else { return group }
        let value = group.value * 1000
        let j = group.next + 1
        if j < w.count, w[j] == "and", let rest = parseGroup(w, j + 1) { return (value + rest.value, rest.next) }
        if let rest = parseGroup(w, j) { return (value + rest.value, rest.next) }
        return (value, j)
    }
}
