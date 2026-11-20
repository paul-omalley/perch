import Foundation

// Search (Command-K): the model, the matching and the ranking. The list of things that can be found is built by the app (`SearchIndex`) from
// `SearchCatalog` and from what exists right now (workspaces, devices, the automation commands). Nothing here touches the system, so the
// matching is tested, and Windows can use the same rules. See docs/design-system.md.

/// Where choosing a result goes. Plain strings, so the destinations mean the same on every platform.
public enum SearchDestination: Equatable, Hashable, Sendable {
    case home
    /// One of the three hubs: `presenting`, `shared` or `devices`.
    case hub(String)
    /// A page of Perch's own, by name: `effects`, `pointer`, `wheel`, `macros`, `backup`, `keystrokes`, `automation`, `keyTester`,
    /// `typingTest`, `keyboard`, `perchSettings`, or a Presenting page: `keepAwake`, `desktop`, `mirror`, `pointerTools`, `alwaysOnTop`, `workspaces`, `zoomDraw`.
    case page(String)
    /// A device (its `DeviceKind` raw value) and, optionally, one of its pages (a `DevicePage` raw value).
    case device(String, page: String?)
    /// Something to run now, through automation: a command id and its arguments.
    case command(String, args: [String: String])
}

/// One thing that can be found.
public struct SearchEntry: Equatable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case page, setting, command, workspace, device }

    public var id: String
    public var title: String
    /// Other words that should find it (synonyms, old names, what it does).
    public var keywords: [String]
    /// Where it lives, outermost first: `["Presenting", "Pointer tools"]`. Shown in grey as "in Presenting, Pointer tools".
    public var breadcrumb: [String]
    public var destination: SearchDestination
    /// The row to scroll to and light up on the page, for a setting.
    public var anchor: String?
    public var kind: Kind
    public var symbol: String
    /// A line to show in grey when there is no breadcrumb (what a command does).
    public var detail: String?

    public init(id: String, title: String, keywords: [String] = [], breadcrumb: [String] = [], destination: SearchDestination, anchor: String? = nil,
                kind: Kind = .setting, symbol: String = "gearshape", detail: String? = nil) {
        self.id = id; self.title = title; self.keywords = keywords; self.breadcrumb = breadcrumb
        self.destination = destination; self.anchor = anchor; self.kind = kind; self.symbol = symbol; self.detail = detail
    }

    /// "Presenting › Pointer tools".
    public var breadcrumbText: String { breadcrumb.joined(separator: " \u{203A} ") }
}

/// A match, with how well it matched and where in the title, so the view can set the matched letters in bold.
public struct SearchResult: Equatable, Sendable, Identifiable {
    public var entry: SearchEntry
    public var score: Double
    /// Character offsets in the entry's title.
    public var titleHighlights: [Range<Int>]
    public var id: String { entry.id }
}

// MARK: - Words

public enum SearchText {
    /// Lower case, accents folded away, apostrophes dropped, anything else that is not a letter or digit a space, spaces collapsed.
    public static func normalise(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        var lastSpace = true
        for ch in folded {
            if ch == "'" || ch == "\u{2019}" { continue }
            if ch.isLetter || ch.isNumber { out.append(ch); lastSpace = false }
            else if !lastSpace { out.append(" "); lastSpace = true }
        }
        if out.hasSuffix(" ") { out.removeLast() }
        return out
    }

    public static func words(_ text: String) -> [String] {
        normalise(text).split(separator: " ").map(String.init)
    }

    /// The fewest single-letter changes (add, drop, change, swap two neighbours) that turn `a` into `b`.
    public static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var d = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in 0...x.count { d[i][0] = i }
        for j in 0...y.count { d[0][j] = j }
        for i in 1...x.count {
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[x.count][y.count]
    }

    /// Whether the letters of `small` appear in `big` in order ("ptrspd" in "pointer speed").
    static func isSubsequence(_ small: String, of big: String) -> Bool {
        var it = big.makeIterator()
        for ch in small { var found = false; while let n = it.next() { if n == ch { found = true; break } }; if !found { return false } }
        return true
    }
}

// MARK: - Synonyms

public enum SearchSynonyms {
    /// What people type, and the words Perch uses for it. A match through one of these counts a little less than the word itself.
    /// An entry's own `keywords` do most of this work; these are for the words that apply across many entries.
    public static let table: [String: [String]] = [
        "dpi": ["cpi", "pointer speed", "resolution", "sensitivity"],
        "cpi": ["dpi", "pointer speed", "resolution"],
        "sensitivity": ["dpi", "cpi", "pointer speed"],
        "resolution": ["dpi", "cpi"],
        "speed": ["pointer speed", "dpi"],
        "zoom": ["magnifier", "lens", "zoom and draw", "magnify"],
        "magnify": ["magnifier", "zoom", "lens"],
        "magnifier": ["zoom", "lens", "magnify"],
        "lens": ["magnifier", "zoom"],
        "wrap": ["cursor wrap", "edge"],
        "edge": ["cursor wrap"],
        "cursor": ["pointer"],
        "pointer": ["cursor"],
        "mouse": ["pointer", "device"],
        "sleep": ["keep awake", "awake"],
        "caffeinate": ["keep awake"],
        "awake": ["keep awake"],
        "webcam": ["mirror", "camera"],
        "camera": ["mirror"],
        "selfie": ["mirror"],
        "ink": ["draw", "pen"],
        "annotate": ["draw", "pen"],
        "whiteboard": ["draw"],
        "pen": ["draw"],
        "timer": ["break timer", "break"],
        "countdown": ["break timer"],
        "pomodoro": ["break timer"],
        "dark": ["appearance", "theme"],
        "light": ["appearance", "theme"],
        "theme": ["appearance"],
        "login": ["open at login", "startup"],
        "startup": ["open at login", "login"],
        "typeface": ["font"],
        "battery": ["health"],
        "backup": ["sync", "restore"],
        "restore": ["backup"],
        "sync": ["backup"],
        "reverse": ["invert", "direction", "natural"],
        "natural": ["direction", "invert", "reverse"],
        "invert": ["reverse", "direction"],
        "scroll": ["wheel", "scrolling"],
        "wheel": ["scroll", "scrolling"],
        "hotkey": ["shortcut"],
        "keybinding": ["shortcut"],
        "shortcut": ["hotkey"],
        "swipe": ["gesture", "gestures"],
        "gesture": ["swipe", "trackpad"],
        "vibration": ["haptic", "haptic feedback"],
        "buzz": ["haptic"],
        "haptics": ["haptic", "haptic feedback"],
        "firmware": ["update", "flash"],
        "flash": ["firmware"],
        "layout": ["workspace", "workspaces"],
        "arrange": ["workspace", "workspaces"],
        "pin": ["always on top", "float"],
        "float": ["always on top"],
        "spotlight": ["find my pointer"],
        "locate": ["find my pointer"],
        "lost": ["find my pointer"],
        "highlight": ["find my pointer", "spotlight"],
        "hide": ["hide desktop", "auto hide"],
        "dim": ["focus dim"],
        "focus": ["focus dim"],
        "sound": ["keyboard sound", "volume"],
        "volume": ["sound"],
        "clicky": ["keyboard sound"],
        "keys": ["keystrokes", "key caps"],
        "present": ["presenting"],
        "presentation": ["presenting"],
        "screen": ["presenting", "display"],
        "display": ["screen"],
        "password": ["passphrase"],
        "automation": ["shortcuts", "stream deck", "links"],
        "streamdeck": ["stream deck", "automation"],
        "ring": ["cursor ring"],
        "circle": ["cursor ring", "find my pointer"],
    ]

    public static func expansions(of word: String) -> [String] { table[word] ?? [] }
}

// MARK: - Matching and ranking

public enum SearchEngine {
    /// How much a field counts for: the title most, other words less, the place least.
    static let titleWeight = 1.0, keywordWeight = 0.75, breadcrumbWeight = 0.4, synonymWeight = 0.85

    private struct Prepared {
        let entry: SearchEntry
        let index: Int
        let title: String, titleWords: [String]
        let keywords: [(text: String, words: [String])]
        let crumb: String, crumbWords: [String]
    }

    private static func prepare(_ entry: SearchEntry, index: Int) -> Prepared {
        let t = SearchText.normalise(entry.title)
        return Prepared(entry: entry, index: index, title: t, titleWords: t.split(separator: " ").map(String.init),
                        keywords: entry.keywords.map { let n = SearchText.normalise($0); return (n, n.split(separator: " ").map(String.init)) },
                        crumb: SearchText.normalise(entry.breadcrumb.joined(separator: " ")),
                        crumbWords: SearchText.words(entry.breadcrumb.joined(separator: " ")))
    }

    /// How well one word (or phrase) matches one field, 0 for not at all.
    private static func score(_ q: String, text: String, words: [String]) -> Double {
        guard !q.isEmpty, !text.isEmpty else { return 0 }
        if q.contains(" ") {
            // A phrase: the whole field, a run of whole words, or just inside it.
            if text == q { return 100 }
            if (" " + text + " ").contains(" " + q + " ") { return 85 }
            if text.contains(q) { return 60 }
            return 0
        }
        if words.contains(q) { return 100 }
        if words.contains(where: { $0.hasPrefix(q) }) { return q.count == 1 ? 40 : 80 }
        if q.count >= 2, text.contains(q) { return 55 }
        guard q.count >= 3 else { return 0 }
        // Typos: one slip in a short word, two in a long one, against whole words or the start of one.
        let allowed = q.count >= 7 ? 2 : (q.count >= 4 ? 1 : 0)
        var best = 0.0
        if allowed > 0 {
            for w in words {
                let whole = SearchText.editDistance(q, w)
                if whole <= allowed { best = max(best, 48 - Double(whole) * 10) }
                if w.count > q.count {
                    let start = String(w.prefix(q.count))
                    let d = SearchText.editDistance(q, start)
                    if d <= allowed { best = max(best, 44 - Double(d) * 10) }
                }
            }
        }
        // Letters in order ("ptr" for pointer), only when the word is not much longer than what was typed.
        if best == 0, q.count >= 3, words.contains(where: { $0.count <= q.count * 3 && SearchText.isSubsequence(q, of: $0) }) { best = 24 }
        return best
    }

    private static func tokenScore(_ q: String, _ p: Prepared) -> Double {
        func best(_ word: String, weight: Double) -> Double {
            var s = score(word, text: p.title, words: p.titleWords) * titleWeight
            for k in p.keywords { s = max(s, score(word, text: k.text, words: k.words) * keywordWeight) }
            s = max(s, score(word, text: p.crumb, words: p.crumbWords) * breadcrumbWeight)
            return s * weight
        }
        var result = best(q, weight: 1)
        for alt in SearchSynonyms.expansions(of: q) { result = max(result, best(alt, weight: synonymWeight)) }
        return result
    }

    /// The things that match `query`, best first. Every word typed has to match something (so a longer query narrows it). An empty query gives
    /// `suggestions`. `recents` are entry ids, newest first: a recent item rises a little, so what you chose before is easy to choose again.
    public static func search(_ query: String, in entries: [SearchEntry], recents: [String] = [], limit: Int = 12) -> [SearchResult] {
        let tokens = SearchText.words(query)
        guard !tokens.isEmpty else { return suggestions(in: entries, recents: recents, limit: limit) }
        let whole = tokens.joined(separator: " ")
        var found: [(result: SearchResult, order: Int)] = []
        for (i, entry) in entries.enumerated() {
            let p = prepare(entry, index: i)
            var total = 0.0
            var ok = true
            for t in tokens {
                let s = tokenScore(t, p)
                if s <= 0 { ok = false; break }
                total += s
            }
            guard ok else { continue }
            var score = total / Double(tokens.count)
            if p.title == whole { score += 60 } else if p.title.hasPrefix(whole) { score += 30 } else if p.titleWords.first.map({ tokens[0].count > 1 && $0.hasPrefix(tokens[0]) }) == true { score += 8 }
            if p.keywords.contains(where: { $0.text == whole }) { score += 22 }        // the query is exactly one of its other names
            switch entry.kind { case .page: score += 6; case .setting: score += 3; case .device: score += 4; case .workspace, .command: score += 0 }
            if let r = recents.firstIndex(of: entry.id) { score += max(26 - Double(r) * 3, 6) }
            found.append((SearchResult(entry: entry, score: score, titleHighlights: highlights(for: query, in: entry.title)), i))
        }
        found.sort { a, b in
            if a.result.score != b.result.score { return a.result.score > b.result.score }
            if a.result.entry.title.count != b.result.entry.title.count { return a.result.entry.title.count < b.result.entry.title.count }
            return a.order < b.order
        }
        return Array(found.prefix(max(limit, 0)).map(\.result))
    }

    /// What to show before anything is typed: what was chosen lately, then the pages.
    public static func suggestions(in entries: [SearchEntry], recents: [String], limit: Int = 12) -> [SearchResult] {
        var out: [SearchResult] = []
        var seen = Set<String>()
        for id in recents {
            if let e = entries.first(where: { $0.id == id }), seen.insert(id).inserted { out.append(SearchResult(entry: e, score: 1_000 - Double(out.count), titleHighlights: [])) }
        }
        for e in entries where e.kind == .page && !seen.contains(e.id) {
            seen.insert(e.id)
            out.append(SearchResult(entry: e, score: 100 - Double(out.count), titleHighlights: []))
        }
        return Array(out.prefix(max(limit, 0)))
    }

    /// Where the typed words appear in the title, as character offsets, to set the matched letters in bold. Only plain text matches are marked.
    public static func highlights(for query: String, in title: String) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        for token in SearchText.words(query) where !token.isEmpty {
            guard let r = title.range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let lo = title.distance(from: title.startIndex, to: r.lowerBound)
            let hi = title.distance(from: title.startIndex, to: r.upperBound)
            ranges.append(lo..<hi)
        }
        // Merge the ones that touch or overlap.
        var merged: [Range<Int>] = []
        for r in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, r.lowerBound <= last.upperBound { merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound) }
            else { merged.append(r) }
        }
        return merged
    }
}

// MARK: - What was chosen lately

/// The entries chosen most recently, newest first. Kept short; saved as a line of text by the app.
public struct SearchRecents: Equatable, Sendable {
    public static let limit = 8
    public private(set) var ids: [String]

    public init(ids: [String] = []) { self.ids = Array(Self.unique(ids).prefix(Self.limit)) }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// Puts the entry first (a repeat moves up rather than appearing twice).
    public mutating func record(_ id: String) {
        ids.removeAll { $0 == id }
        ids.insert(id, at: 0)
        if ids.count > Self.limit { ids.removeLast(ids.count - Self.limit) }
    }

    public mutating func remove(_ id: String) { ids.removeAll { $0 == id } }

    /// Without the ones that no longer exist (a deleted workspace, a forgotten device).
    public func existing(in entries: [SearchEntry]) -> [String] {
        let known = Set(entries.map(\.id))
        return ids.filter { known.contains($0) }
    }

    // One line of text for the preference: the ids, one per line.
    public var encoded: String { ids.joined(separator: "\n") }
    public init(encoded: String?) { self.init(ids: (encoded ?? "").split(separator: "\n").map(String.init)) }
}
