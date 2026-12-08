import Foundation

/// Speaker notes of HTML decks that are not session-decks, found in one pass over the page's bytes (so no page, however broken,
/// takes more than linear time). `TextExtraction.deckNotes` tries the session-deck format first, then these two, in this order:
///
/// 1. `markupNotes`: notes written as HTML. An element whose class list has `notes`, `speaker-notes`, `speaker-note` or
///    `presenter-notes` (reveal.js is `<aside class="notes">`), and an element with a `data-speaker-notes`,
///    `data-presenter-notes` or `data-notes` attribute. Matching is on the class or attribute only, never on an `id`, so the empty
///    `<div id="notes">` and `<aside id="notes-panel">` panels that a deck's own script fills in are not notes.
/// 2. `scriptNotes`: an object key called `notes`, `speakerNotes`, `speaker_notes` or `presenterNotes` in a `<script>`, whose value is
///    a string literal or an array of them (a `SLIDES` array of `{ title, notes: `...` }`, a scene's `notes: [ 'beat', ... ]`, a JSON
///    island). Anything else, such as `R.def.notes[R.bt]` or `$('notes')`, is not a note.
///
/// Notes are not cleaned further here: the cleaner does that downstream.
enum DeckNotes {
    // MARK: Notes written as HTML

    private static let noteClasses: Set<Substring> = ["notes", "speaker-notes", "speaker-note", "presenter-notes"]
    private static let noteAttributes = ["data-speaker-notes", "data-presenter-notes", "data-notes"]
    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr", "param",
    ]

    private struct OpenElement {
        var name: String
        /// True for the outermost notes element being read.
        var isNotes: Bool
        var contentStart: Int
    }

    /// Slide numbers are the order in which the notes appear. An empty note element is not a note and does not take a number, so an
    /// empty `class="notes"` shell cannot shift the real ones.
    /// A notes element inside another one is part of the outer one. One that never closes before the page ends gives nothing.
    static func markupNotes(_ bytes: [UInt8]) -> [(slide: Int, notes: String)] {
        let n = bytes.count
        var result: [(slide: Int, notes: String)] = []
        var slideCount = 0
        var stack: [OpenElement] = []
        var openCounts: [String: Int] = [:]
        var inNotes = false
        var i = 0

        while i < n {
            guard bytes[i] == UInt8(ascii: "<") else { i += 1; continue }

            if TextExtraction.matches("<!--", in: bytes, at: i) {
                guard let end = TextExtraction.find("-->", in: bytes, from: i + 4) else { break }
                i = end + 3
                continue
            }
            if let raw = TextExtraction.rawTextTag(in: bytes, at: i) {
                guard let close = TextExtraction.find("</\(raw)", in: bytes, from: i + 1 + raw.utf8.count) else { break }
                i = close + 2 + raw.utf8.count
                continue
            }

            let closing = i + 1 < n && bytes[i + 1] == UInt8(ascii: "/")
            var j = i + (closing ? 2 : 1)
            guard j < n, isLetter(bytes[j]) else { i += 1; continue }
            let nameStart = j
            while j < n, isNameByte(bytes[j]) { j += 1 }
            let name = String(decoding: bytes[nameStart..<j].map(TextExtraction.lower), as: UTF8.self)

            if closing {
                guard let gt = TextExtraction.find(">", in: bytes, from: j) else { break }
                if let count = openCounts[name], count > 0 {
                    while let top = stack.popLast() {
                        openCounts[top.name, default: 1] -= 1
                        if top.isNotes {
                            inNotes = false
                            if let text = elementText(bytes, from: top.contentStart, to: i) {
                                slideCount += 1
                                result.append((slide: slideCount, notes: text))
                            }
                        }
                        if top.name == name { break }
                    }
                }
                i = gt + 1
                continue
            }

            guard let tag = TextExtraction.parseTag(bytes, nameStart: j) else { break }
            i = tag.end
            var isNotes = false
            if !inNotes {
                // `data-notes` on a `<section>` is the session-deck format, which only counts on a `section.slide` (and that is read first).
                let attributes = name == "section" ? noteAttributes.filter { $0 != "data-notes" } : noteAttributes
                if let attribute = attributes.first(where: { tag.attributes[$0] != nil }), let value = tag.attributes[attribute] {
                    let text = TextExtraction.decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        slideCount += 1
                        result.append((slide: slideCount, notes: text))
                    }
                } else if let classes = tag.attributes["class"],
                          classes.split(whereSeparator: { $0.isWhitespace }).contains(where: { noteClasses.contains($0) }) {
                    isNotes = true
                }
            }
            if voidTags.contains(name) || bytes[tag.end - 2] == UInt8(ascii: "/") { continue }      // `<br>` and `<x/>` hold nothing
            stack.append(OpenElement(name: name, isNotes: isNotes, contentStart: tag.end))
            openCounts[name, default: 0] += 1
            if isNotes { inNotes = true }
        }
        return result
    }

    /// The visible text of an element's content: block tags end a paragraph, entities decoded, blank lines collapsed to one.
    private static func elementText(_ bytes: [UInt8], from start: Int, to end: Int) -> String? {
        guard start < end else { return nil }
        let stripped = HTMLText.strip(String(decoding: bytes[start..<end], as: UTF8.self))
        let decoded = TextExtraction.decodeEntities(stripped)
        var lines: [Substring] = []
        for line in decoded.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty, lines.last?.isEmpty ?? true { continue }       // no leading blank lines, no run of them
            lines.append(Substring(trimmed))
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: Notes inside scripts

    /// Each key occurrence with a string-literal (or array-of-literals) value is one slide, in document order; one whose value is
    /// empty, or is a template with `${...}` in it, is counted and then omitted.
    static func scriptNotes(_ bytes: [UInt8]) -> [(slide: Int, notes: String)] {
        scanScripts(bytes) { scanner, start, end in scanner.scan(from: start, to: end) }
    }

    // MARK: Talk tracks keyed by slide number

    private static let talkTrackNames: Set<String> = [
        "script", "talktrack", "talk_track", "teleprompter", "speakerscript", "speaker_script", "spokenscript", "spoken_script",
    ]
    private static let cueMapNames: Set<String> = ["notes", "speakernotes", "speaker_notes", "presenternotes"]

    /// A deck whose full spoken talk track is an object literal keyed by slide number: `const SCRIPT = { 0: `...`, 1: `...` }`
    /// (the P teleprompter of a deck built that way). The key is the slide number, so a slide with no talk track leaves a gap.
    static func talkTrackNotes(_ bytes: [UInt8]) -> [(slide: Int, notes: String)] {
        scanScripts(bytes) { scanner, start, end in scanner.scanIndexed(from: start, to: end, names: talkTrackNames) }
    }

    /// The same shape under a notes name, `const NOTES = { 1: ['cue', 'cue'] }` (a notes pane's quick cues). Only used when the deck
    /// has no talk track and no `notes:` keys, because cues are shorter than what is said.
    static func cueMapNotes(_ bytes: [UInt8]) -> [(slide: Int, notes: String)] {
        scanScripts(bytes) { scanner, start, end in scanner.scanIndexed(from: start, to: end, names: cueMapNames) }
    }

    /// Runs `scan` over the body of every `<script>` in the page (comments and other raw-text elements skipped) and returns what it found.
    private static func scanScripts(
        _ bytes: [UInt8], _ scan: (inout ScriptScanner, _ start: Int, _ end: Int) -> Void
    ) -> [(slide: Int, notes: String)] {
        var scanner = ScriptScanner(bytes: bytes)
        let n = bytes.count
        var i = 0
        while i < n {
            guard bytes[i] == UInt8(ascii: "<") else { i += 1; continue }
            if TextExtraction.matches("<!--", in: bytes, at: i) {
                guard let end = TextExtraction.find("-->", in: bytes, from: i + 4) else { break }
                i = end + 3
                continue
            }
            guard let raw = TextExtraction.rawTextTag(in: bytes, at: i) else { i += 1; continue }
            guard let tag = TextExtraction.parseTag(bytes, nameStart: i + 1 + raw.utf8.count) else { break }
            let close = TextExtraction.find("</\(raw)", in: bytes, from: tag.end)       // a script with no end tag runs to the end of the page
            if raw == "script" { scan(&scanner, tag.end, close ?? n) }
            guard let close else { break }
            i = close + 2 + raw.utf8.count
        }
        return scanner.result
    }

    private struct ScriptScanner {
        private static let keys: [[UInt8]] = ["notes", "speakerNotes", "speaker_notes", "presenterNotes"].map { Array($0.utf8) }

        let b: [UInt8]
        var result: [(slide: Int, notes: String)] = []
        private var count = 0
        /// A `/*` that found no `*/` before the end of the script: no later one will either, so the search is not repeated.
        private var blockCommentUnclosedFrom = Int.max
        /// The end of the line most recently searched for: a search that starts inside `from...to` ends at `to`.
        private var lineSearched: (from: Int, to: Int) = (0, -1)

        init(bytes: [UInt8]) { b = bytes }

        /// One left-to-right pass: every byte is looked at once for a key, and a value that is read is skipped over, so a key written
        /// inside a note's own text is not a second key. Nothing is scanned twice but the few bytes of a key that turns out not to be one.
        mutating func scan(from start: Int, to end: Int) {
            blockCommentUnclosedFrom = Int.max
            lineSearched = (0, -1)
            var p = start
            while p < end {
                let c = b[p]
                if c == UInt8(ascii: "/"), p + 1 < end, Self.opensComment(after: p > start ? b[p - 1] : 0) {
                    if b[p + 1] == UInt8(ascii: "/") { p = lineEnd(from: p, end); continue }
                    if b[p + 1] == UInt8(ascii: "*") { p = blockCommentEnd(from: p, end) ?? end; continue }
                }
                guard c == UInt8(ascii: "n") || c == UInt8(ascii: "s") || c == UInt8(ascii: "p") else { p += 1; continue }
                let previous: UInt8 = p > start ? b[p - 1] : 0
                if isIdentifierByte(previous) || previous == UInt8(ascii: ".") || previous == UInt8(ascii: "-") { p += 1; continue }
                guard let length = Self.keys.first(where: { matches($0, at: p, end: end) })?.count else { p += 1; continue }

                var q = p + length
                if previous == UInt8(ascii: "'") || previous == UInt8(ascii: "\"") {       // a quoted key: `"notes"`
                    guard q < end, b[q] == previous, startsMember(beforeQuoteAt: p - 1, scriptStart: start) else { p += 1; continue }
                    q += 1
                } else if q < end, isIdentifierByte(b[q]) {                                // `notesPanel`
                    p += 1
                    continue
                }
                q = skipTrivia(q, end)
                guard q < end, b[q] == UInt8(ascii: ":") else { p += 1; continue }
                let v = skipTrivia(q + 1, end)
                guard v < end else { return }

                switch b[v] {
                case UInt8(ascii: "'"), UInt8(ascii: "\""), UInt8(ascii: "`"):
                    switch parseString(at: v, end: end) {
                    case let .text(text, dynamic, next):
                        let after = skipTrivia(next, end)
                        if after >= end || [UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]"), UInt8(ascii: ";")].contains(b[after]) {
                            count += 1
                            if !dynamic, let note = Self.noteText(text) { result.append((slide: count, notes: note)) }
                            p = next
                        } else {
                            p = v                                                        // `'a' + b`: not a plain literal
                        }
                    case let .unterminated(resume):
                        p = max(resume, v + 1)
                    }
                case UInt8(ascii: "["):
                    switch parseArray(at: v, end: end) {
                    case let .array(texts, next):
                        count += 1
                        let note = texts.joined(separator: "\n\n")
                        if !note.isEmpty { result.append((slide: count, notes: note)) }
                        p = next
                    case let .notLiterals(resume), let .unterminated(resume):
                        p = max(resume, v + 1)
                    }
                default:
                    p = v                                                                // a variable, a call, a number
                }
            }
        }

        // MARK: Objects keyed by slide number

        /// Finds `const NAME = {` (or `let`, `var`, `window.NAME =`) for a name in `names`, any case, and reads the object as
        /// `{ 3: 'text', 4: [ 'beat', 'beat' ] }` into `result` with the key as the slide number. One pass: a name is looked at once and
        /// a read object is skipped over.
        mutating func scanIndexed(from start: Int, to end: Int, names: Set<String>) {
            blockCommentUnclosedFrom = Int.max
            lineSearched = (0, -1)
            var p = start
            while p < end {
                let c = b[p]
                if c == UInt8(ascii: "/"), p + 1 < end, Self.opensComment(after: p > start ? b[p - 1] : 0) {
                    if b[p + 1] == UInt8(ascii: "/") { p = lineEnd(from: p, end); continue }
                    if b[p + 1] == UInt8(ascii: "*") { p = blockCommentEnd(from: p, end) ?? end; continue }
                }
                guard isIdentifierByte(c) else { p += 1; continue }
                var q = p
                while q < end, isIdentifierByte(b[q]) { q += 1 }                       // whole words only, so each byte is read once
                defer { p = max(p, q) }
                guard q - p <= 16, q - p >= 5, Self.nameInitials.contains(TextExtraction.lower(b[p])),
                      names.contains(String(decoding: b[p..<q].map(TextExtraction.lower), as: UTF8.self)),
                      isDeclaration(ofNameAt: p, scriptStart: start) else { continue }
                let eq = skipTrivia(q, end)
                guard eq + 1 < end, b[eq] == UInt8(ascii: "="), b[eq + 1] != UInt8(ascii: "=") else { continue }
                let open = skipTrivia(eq + 1, end)
                guard open < end, b[open] == UInt8(ascii: "{") else { continue }
                q = max(readIndexedObject(at: open, end: end), open + 1)
            }
        }

        /// First letters of every name looked for (script, talktrack, teleprompter, speaker…, spoken…, notes, presenternotes): most words are
        /// ruled out by their first byte, without building a string.
        private static let nameInitials: Set<UInt8> = Set("stnp".utf8)

        /// `const`, `let` or `var` before the name, or `window.`, `globalThis.` or `self.`.
        private func isDeclaration(ofNameAt p: Int, scriptStart: Int) -> Bool {
            var k = p - 1
            if k >= scriptStart, b[k] == UInt8(ascii: ".") {
                return ["window", "globalThis", "self"].contains(word(endingAt: k, scriptStart: scriptStart))
            }
            guard k >= scriptStart, TextExtraction.isSpace(b[k]) else { return false }
            while k >= scriptStart, TextExtraction.isSpace(b[k]) { k -= 1 }
            return ["const", "let", "var"].contains(word(endingAt: k + 1, scriptStart: scriptStart))
        }

        /// The identifier that ends just before `end`.
        private func word(endingAt end: Int, scriptStart: Int) -> String {
            var s = end
            while s > scriptStart, end - s < 16, isIdentifierByte(b[s - 1]) { s -= 1 }
            return String(decoding: b[s..<end], as: UTF8.self)
        }

        /// Reads `{ key: value, ... }` from the brace at `s`; returns where reading stopped. A key must be a whole number (quoted or
        /// not) and a value a string literal or an array of them; the first thing that is not stops the object, keeping what was read.
        private mutating func readIndexedObject(at s: Int, end: Int) -> Int {
            var k = s + 1
            while true {
                k = skipTrivia(k, end)
                guard k < end else { return end }
                if b[k] == UInt8(ascii: "}") { return k + 1 }

                var quote: UInt8 = 0
                if b[k] == UInt8(ascii: "'") || b[k] == UInt8(ascii: "\"") { quote = b[k]; k += 1 }
                var number = 0
                var digits = 0
                while k < end, b[k] >= 48, b[k] <= 57, digits < 6 { number = number * 10 + Int(b[k] - 48); digits += 1; k += 1 }
                guard digits > 0 else { return k }
                if quote != 0 {
                    guard k < end, b[k] == quote else { return k }
                    k += 1
                }
                k = skipTrivia(k, end)
                guard k < end, b[k] == UInt8(ascii: ":") else { return k }
                k = skipTrivia(k + 1, end)
                guard k < end else { return end }

                var note: String?
                switch b[k] {
                case UInt8(ascii: "'"), UInt8(ascii: "\""), UInt8(ascii: "`"):
                    switch parseString(at: k, end: end) {
                    case let .text(text, dynamic, next):
                        note = dynamic ? nil : Self.noteText(text)
                        k = next
                    case let .unterminated(resume):
                        return max(resume, k + 1)
                    }
                case UInt8(ascii: "["):
                    switch parseArray(at: k, end: end) {
                    case let .array(texts, next):
                        note = texts.isEmpty ? nil : texts.joined(separator: "\n\n")
                        k = next
                    case let .notLiterals(resume), let .unterminated(resume):
                        return max(resume, k + 1)
                    }
                default:
                    return k
                }
                k = skipTrivia(k, end)
                guard k < end else { return end }
                guard b[k] == UInt8(ascii: ",") || b[k] == UInt8(ascii: "}") else { return k }          // `'a' + b` is not a plain literal
                if let note, !Self.isStageDirection(note) { result.append((slide: number, notes: note)) }
                if b[k] == UInt8(ascii: ",") { k += 1 }
            }
        }

        /// A note that is only one bracketed instruction, such as `[Opening hold. Nothing to say here.]`, has nothing to read out.
        private static func isStageDirection(_ note: String) -> Bool {
            note.hasPrefix("[") && note.hasSuffix("]") && note.filter { $0 == "[" }.count == 1
        }

        // MARK: Reading values

        private enum Literal {
            case text(String, dynamic: Bool, next: Int)
            case unterminated(resume: Int)
        }

        private enum ArrayValue {
            case array([String], next: Int)
            case notLiterals(resume: Int)
            case unterminated(resume: Int)
        }

        /// A `[ 'a', "b", `c` ]` of string literals, comma-separated, with comments allowed between the parts. A template with `${`
        /// is left out of the beats.
        private mutating func parseArray(at s: Int, end: Int) -> ArrayValue {
            var items: [String] = []
            var k = s + 1
            while true {
                k = skipTrivia(k, end)
                guard k < end else { return .unterminated(resume: end) }
                if b[k] == UInt8(ascii: "]") { return .array(items, next: k + 1) }
                guard b[k] == UInt8(ascii: "'") || b[k] == UInt8(ascii: "\"") || b[k] == UInt8(ascii: "`") else { return .notLiterals(resume: k) }
                switch parseString(at: k, end: end) {
                case let .text(text, dynamic, next):
                    if !dynamic, let note = Self.noteText(text) { items.append(note) }
                    k = skipTrivia(next, end)
                case let .unterminated(resume):
                    return .unterminated(resume: resume)
                }
                guard k < end else { return .unterminated(resume: end) }
                if b[k] == UInt8(ascii: ",") { k += 1 } else if b[k] != UInt8(ascii: "]") { return .notLiterals(resume: k) }
            }
        }

        /// A JS string literal starting at the opening quote `s`. Escapes are decoded; a raw line break ends an unterminated `'...'` or
        /// `"..."`, and an unterminated template runs to `end`. `${` inside a template marks it dynamic.
        private func parseString(at s: Int, end: Int) -> Literal {
            let quote = b[s]
            let isTemplate = quote == UInt8(ascii: "`")
            var out: [UInt8] = []
            var dynamic = false
            var k = s + 1
            while k < end {
                let c = b[k]
                if c == quote { return .text(String(decoding: out, as: UTF8.self), dynamic: dynamic, next: k + 1) }
                if c == UInt8(ascii: "\\") {
                    guard k + 1 < end else { return .unterminated(resume: end) }
                    k = appendEscape(at: k, end: end, to: &out)
                    continue
                }
                if c == 10 || c == 13 {
                    guard isTemplate else { return .unterminated(resume: k) }
                    out.append(10)                                       // a template's line breaks are `\n` whatever the file used
                    k += (c == 13 && k + 1 < end && b[k + 1] == 10) ? 2 : 1
                    continue
                }
                if isTemplate, c == UInt8(ascii: "$"), k + 1 < end, b[k + 1] == UInt8(ascii: "{") { dynamic = true }
                out.append(c)
                k += 1
            }
            return .unterminated(resume: end)
        }

        /// Decodes the escape that starts at the backslash `k` into `out`; returns where reading goes on.
        private func appendEscape(at k: Int, end: Int, to out: inout [UInt8]) -> Int {
            let e = b[k + 1]
            switch e {
            case UInt8(ascii: "n"): out.append(10)
            case UInt8(ascii: "r"): out.append(13)
            case UInt8(ascii: "t"): out.append(9)
            case UInt8(ascii: "b"): out.append(8)
            case UInt8(ascii: "f"): out.append(12)
            case UInt8(ascii: "v"): out.append(11)
            case UInt8(ascii: "0"): out.append(0)
            case UInt8(ascii: "x"):
                if let value = hex(at: k + 2, count: 2, end: end) {
                    Self.appendScalar(value, to: &out)
                    return k + 4
                }
                out.append(e)
            case UInt8(ascii: "u"):
                return appendUnicodeEscape(at: k, end: end, to: &out)
            case 10:                                                      // a backslash before a line break continues the string
                return k + 2
            case 13:
                return k + 2 + ((k + 2 < end && b[k + 2] == 10) ? 1 : 0)
            case 0xE2 where k + 3 < end && b[k + 2] == 0x80 && (b[k + 3] == 0xA8 || b[k + 3] == 0xA9):
                return k + 4                                              // U+2028 and U+2029 count as line breaks too
            default:
                out.append(e)                                             // `\'` `\"` `\`` `\\` `\/` and any other
            }
            return k + 2
        }

        /// `\uXXXX` (with a following `\uXXXX` to complete a surrogate pair) or `\u{X...}`. A lone surrogate becomes U+FFFD.
        private func appendUnicodeEscape(at k: Int, end: Int, to out: inout [UInt8]) -> Int {
            if k + 2 < end, b[k + 2] == UInt8(ascii: "{") {
                var j = k + 3
                var value: UInt32 = 0
                var digits = 0
                while j < end, let d = Self.hexDigit(b[j]), digits < 8 { value = value << 4 | d; digits += 1; j += 1 }
                if digits > 0, j < end, b[j] == UInt8(ascii: "}") {
                    Self.appendScalar(value, to: &out)
                    return j + 1
                }
                out.append(UInt8(ascii: "u"))
                return k + 2
            }
            guard let unit = hex(at: k + 2, count: 4, end: end) else { out.append(UInt8(ascii: "u")); return k + 2 }
            if (0xD800...0xDBFF).contains(unit) {
                if k + 11 < end, b[k + 6] == UInt8(ascii: "\\"), b[k + 7] == UInt8(ascii: "u"),
                   let low = hex(at: k + 8, count: 4, end: end), (0xDC00...0xDFFF).contains(low) {
                    Self.appendScalar(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00), to: &out)
                    return k + 12
                }
                Self.appendScalar(0xFFFD, to: &out)
            } else {
                Self.appendScalar(unit, to: &out)                        // a lone low surrogate is not a scalar: it becomes U+FFFD
            }
            return k + 6
        }

        private func hex(at k: Int, count: Int, end: Int) -> UInt32? {
            guard k + count <= end else { return nil }
            var value: UInt32 = 0
            for j in k..<(k + count) {
                guard let d = Self.hexDigit(b[j]) else { return nil }
                value = value << 4 | d
            }
            return value
        }

        private static func hexDigit(_ x: UInt8) -> UInt32? {
            switch x {
            case 48...57: return UInt32(x - 48)
            case 65...70: return UInt32(x - 55)
            case 97...102: return UInt32(x - 87)
            default: return nil
            }
        }

        private static func appendScalar(_ value: UInt32, to out: inout [UInt8]) {
            let scalar = Unicode.Scalar(value) ?? "\u{FFFD}"
            out.append(contentsOf: Array(String(Character(scalar)).utf8))
        }

        // MARK: Scanning helpers

        /// Whitespace and `//` and `/* */` comments.
        private mutating func skipTrivia(_ from: Int, _ end: Int) -> Int {
            var k = from
            while k < end {
                let c = b[k]
                if TextExtraction.isSpace(c) {
                    k += 1
                } else if c == UInt8(ascii: "/"), k + 1 < end, b[k + 1] == UInt8(ascii: "/") {
                    k = lineEnd(from: k, end)
                } else if c == UInt8(ascii: "/"), k + 1 < end, b[k + 1] == UInt8(ascii: "*") {
                    guard let after = blockCommentEnd(from: k, end) else { return end }
                    k = after
                } else {
                    break
                }
            }
            return k
        }

        /// Where the line that `k` is on ends (the line break, or `end`). The last answer is kept, so many comment openers on one long
        /// line cost one search, not one each.
        private mutating func lineEnd(from k: Int, _ end: Int) -> Int {
            if k >= lineSearched.from, k <= lineSearched.to { return lineSearched.to }
            var j = k
            while j < end, b[j] != 10 { j += 1 }
            lineSearched = (k, j)
            return j
        }

        /// The position after the `*/` that closes the `/*` at `k`, or `nil` when it is never closed (remembered).
        private mutating func blockCommentEnd(from k: Int, _ end: Int) -> Int? {
            if k >= blockCommentUnclosedFrom { return nil }
            var j = k + 2
            while j + 1 < end {
                if b[j] == UInt8(ascii: "*"), b[j + 1] == UInt8(ascii: "/") { return j + 2 }
                j += 1
            }
            blockCommentUnclosedFrom = k
            return nil
        }

        /// A `/` starts a comment where a token may start: not inside `http://` or after an identifier or a quote.
        private static func opensComment(after previous: UInt8) -> Bool {
            previous == 0 || TextExtraction.isSpace(previous) || [UInt8(ascii: ";"), UInt8(ascii: ","), UInt8(ascii: "{"), UInt8(ascii: "}"),
                                                                 UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "["), UInt8(ascii: "]")].contains(previous)
        }

        /// A quoted key is an object member: the quote at `quote` follows `{` or `,` (or starts the script). A string in `c ? 'notes' : x`
        /// or `f('notes')` is not one.
        private func startsMember(beforeQuoteAt quote: Int, scriptStart: Int) -> Bool {
            var k = quote - 1
            while k >= scriptStart, TextExtraction.isSpace(b[k]) { k -= 1 }
            return k < scriptStart || b[k] == UInt8(ascii: "{") || b[k] == UInt8(ascii: ",")
        }

        private func matches(_ literal: [UInt8], at p: Int, end: Int) -> Bool {
            guard p + literal.count <= end else { return false }
            for k in 0..<literal.count where b[p + k] != literal[k] { return false }
            return true
        }

        private func isIdentifierByte(_ x: UInt8) -> Bool {
            isLetter(x) || (x >= 48 && x <= 57) || x == UInt8(ascii: "_") || x == UInt8(ascii: "$") || x >= 0x80
        }

        /// The text of one note: inline HTML to text, entities decoded, trimmed; `nil` when nothing is left.
        private static func noteText(_ raw: String) -> String? {
            let withoutTags = raw.utf8.contains(UInt8(ascii: "<")) ? HTMLText.strip(raw) : raw
            let text = TextExtraction.decodeEntities(withoutTags).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }
}

private func isLetter(_ x: UInt8) -> Bool { (x >= 65 && x <= 90) || (x >= 97 && x <= 122) }

private func isNameByte(_ x: UInt8) -> Bool {
    isLetter(x) || (x >= 48 && x <= 57) || x == UInt8(ascii: ":") || x == UInt8(ascii: "-")
}
