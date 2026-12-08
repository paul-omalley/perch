import Foundation

// Teleprompter auto-clean: turns a note (usually Obsidian Markdown) into the blocks that are read aloud.
// Pure, never throws, and never deletes prose it does not recognise: anything unfamiliar or malformed
// (an unterminated fence, an unbalanced `[[`, a `%%` with no closing `%%`, a lone `[`) passes through as text.
// Every removal is reported with the name of its rule (a `CleanerOptions` field) so nothing disappears silently.
//
// One line-oriented pass, in this order: front matter, fenced code and query blocks, comments, callouts,
// then each remaining line (headings and Related sections, tasks, tables, lists, speaker labels, inline rules), then paragraph joining.
// Each non-empty paragraph becomes one `.spoken` block; a list item, table row or speaker's turn is its own block.

public enum ScriptCleaner {
    public static func clean(_ raw: String, options: CleanerOptions) -> CleanResult {
        Cleaner(options).run(raw)
    }
}

// MARK: - Patterns

private enum Rx {
    static func make(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // The patterns are constants, so a failure here is a programming error caught by the first test run.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    static let calloutHeader = make(#"^\s*>\s*\[!([^\]\s]+)\][+-]?\s*(.*)$"#)
    static let yamlKey = make(#"^[\p{L}\p{N}_][^:]{0,60}:(\s.*)?$"#)
    static let yamlTitle = make(#"^title\s*:\s*(.*)$"#, [.caseInsensitive])
    static let heading = make(#"^(#{1,6})(?:[ \t]+(.*))?$"#)
    static let headingClose = make(#"\s+#+\s*$"#)
    static let thematicBreak = make(#"^(?:(?:\*\s*){3,}|(?:-\s*){3,}|(?:_\s*){3,})$"#)
    static let task = make(#"^(?:[-*+]|\d{1,3}[.)])\s+\[.\](?:\s|$)"#)
    static let footnoteDef = make(#"^\[\^[^\]\s]+\]:(?:\s|$)"#)
    static let referenceDef = make(#"^\[[^\]^]+\]:\s+(?:https?://|<)\S+"#)
    static let listMarker = make(#"^(?:[-*+]|\d{1,3}[.)])\s+(.*)$"#)
    static let bareMarker = make(#"^(?:[-*+]|\d{1,3}[.)])$"#)
    static let tableSeparatorCell = make(#"^:?-+:?$"#)
    /// A speaker label at the start of a line: an optional leading `[00:12]`, an optional bold wrap, 1 to 4 capitalised words of 2+ characters
    /// (group 1), an optional `(00:12)`, a colon inside or outside the bold wrap, then whitespace and the text (group 2) or the end of the line.
    static let speakerLabel = make(#"^(?:[\[(]\d{1,2}(?::\d{2}){1,2}[\])]\s+)?(?:\*\*|__)?(\p{Lu}[\p{L}'’.\-]+(?:\s+\p{Lu}[\p{L}'’.\-]+){0,3})(?:\s*[\[(]\d{1,2}(?::\d{2}){1,2}[\])])?(?::(?:\*\*|__)?|(?:\*\*|__):)(?:\s+(.*))?$"#)

    static let wikiLink = make(#"(!?)\[\[([^\[\]\n]*)\]\]"#)
    static let inlineQuery = make(#"`\$?=[^`\n]*`"#)
    static let image = make(#"!\[[^\]\n]*\]\([^)\n]*\)"#)
    static let link = make(#"\[([^\[\]\n]+)\]\((?:[^()\s]|\([^()\s]*\))*(?:\s+"[^"\n]*")?\)"#)
    static let referenceLink = make(#"\[([^\[\]\n]+)\]\[[^\[\]\n]*\]"#)
    static let autolink = make(#"<(https?://[^>\s]+)>"#)
    static let lineBreakTag = make(#"<br\s*/?>"#, [.caseInsensitive])
    static let htmlTag = make(#"</?(?:p|div|span|b|i|u|em|strong|a|sup|sub|small|mark|kbd|code|center|font|hr|img|ul|ol|li|h[1-6])(?:\s[^<>\n]*)?/?>"#, [.caseInsensitive])
    static let inlineCode = make(#"`([^`\n]+)`"#)
    static let starEmphasis = make(#"(\*{1,3})(?=\S)(.+?)(?<=\S)\1"#)
    static let underscoreEmphasis = make(#"(?<!\w)(_{1,3})(?=\S)(.+?)(?<=\S)\1(?!\w)"#)
    static let strike = make(#"~~(?=\S)(.+?)(?<=\S)~~"#)
    static let highlight = make(#"==(?=\S)(.+?)(?<=\S)=="#)
    static let escape = make(#"\\([\\`*_{}\[\]()#+\-.!|>~=])"#)
    static let tag = make(#"(^|\s)(#[\p{L}\p{N}_/-]*[\p{L}_][\p{L}\p{N}_/-]*)"#)
    static let footnoteMarker = make(#"\[\^[^\]\s]+\]"#)
    static let direction = make(#"(?<![\[!\\])\[([^\[\]\n]{1,80})\](?![\[\(:])"#)
}

private extension NSRegularExpression {
    func fullRange(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }

    func matches(_ s: String) -> Bool { firstMatch(in: s, options: [], range: fullRange(s)) != nil }

    func replacing(in s: String, with template: String) -> String {
        stringByReplacingMatches(in: s, options: [], range: fullRange(s), withTemplate: template)
    }

    /// Rebuilds `s`, replacing each match with what `replacement` returns (nil keeps the match as it was).
    func transform(_ s: String, _ replacement: (NSTextCheckingResult, NSString) -> String?) -> String {
        let ns = s as NSString
        let found = matches(in: s, options: [], range: NSRange(location: 0, length: ns.length))
        guard !found.isEmpty else { return s }
        var out = ""
        var pos = 0
        for m in found {
            out += ns.substring(with: NSRange(location: pos, length: m.range.location - pos))
            out += replacement(m, ns) ?? ns.substring(with: m.range)
            pos = m.range.location + m.range.length
        }
        out += ns.substring(from: pos)
        return out
    }
}

// MARK: - Cleaner

private final class Cleaner {
    private let o: CleanerOptions
    private var removed: [RemovedItem] = []
    private var blocks: [ScriptBlock] = []
    private var title: String?
    private var paragraph: [String] = []
    private let relatedNames: Set<String>
    private let scriptTitles: Set<String>

    private static let reportLimit = 500

    init(_ options: CleanerOptions) {
        o = options.clamped
        relatedNames = Set(o.relatedHeadings.map(Cleaner.headingKey))
        scriptTitles = Set(o.scriptCalloutTitles.map { $0.lowercased() })
    }

    func run(_ raw: String) -> CleanResult {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var lines = text.components(separatedBy: "\n")

        if o.frontMatter, let close = Cleaner.frontMatterClose(lines) {
            let body = Array(lines[1..<close])
            title = Cleaner.yamlTitle(body)
            note("frontMatter", body.joined(separator: "\n"))
            lines.removeFirst(close + 1)
        }
        if o.codeAndQueries { lines = removeFences(lines) }
        if o.comments {
            var joined = lines.joined(separator: "\n")
            joined = stripDelimited(joined, open: "<!--", close: "-->")
            joined = stripDelimited(joined, open: "%%", close: "%%")
            lines = joined.components(separatedBy: "\n")
        }
        if o.callouts { lines = processCallouts(lines) }
        processLines(lines)
        return CleanResult(title: title, blocks: blocks, removed: removed)
    }

    // MARK: Reporting and small helpers

    private func note(_ rule: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        removed.append(RemovedItem(rule: rule, text: String(t.prefix(Cleaner.reportLimit))))
    }

    private static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func hasLetterOrNumber(_ s: String) -> Bool { s.contains { $0.isLetter || $0.isNumber } }

    private static func headingKey(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while t.hasSuffix(":") { t.removeLast() }
        return t.trimmingCharacters(in: .whitespaces)
    }

    private func flush() {
        guard !paragraph.isEmpty else { return }
        blocks.append(.spoken(text: paragraph.joined(separator: " ")))
        paragraph.removeAll(keepingCapacity: true)
    }

    // MARK: Front matter

    /// The index of the closing fence when the document starts with a YAML-looking `---` block, else nil.
    /// A block that is not YAML (a rule used as a separator around prose) is not front matter and is left alone.
    private static func frontMatterClose(_ lines: [String]) -> Int? {
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        var i = 1
        while i < lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if t == "---" || t == "..." { return i }
            if !yamlLike(lines[i]) { return nil }
            i += 1
        }
        return nil
    }

    private static func yamlLike(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t.hasPrefix("#") || t.hasPrefix("- ") || t == "-" { return true }
        if let c = line.first, c == " " || c == "\t" { return true }
        return Rx.yamlKey.matches(t)
    }

    private static func yamlTitle(_ body: [String]) -> String? {
        for line in body {
            guard let m = Rx.yamlTitle.firstMatch(in: line, options: [], range: Rx.yamlTitle.fullRange(line)) else { continue }
            var v = (line as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if v.count >= 2, let f = v.first, let l = v.last, (f == "\"" && l == "\"") || (f == "'" && l == "'") {
                v = String(v.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            }
            return v.isEmpty ? nil : v
        }
        return nil
    }

    // MARK: Fenced code and query blocks

    private static func fenceOpen(_ line: String) -> (char: Character, length: Int)? {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard let c = t.first, c == "`" || c == "~" else { return nil }
        let run = t.prefix(while: { $0 == c })
        guard run.count >= 3 else { return nil }
        // A backtick fence's info string cannot contain a backtick: that is inline code on one line.
        if c == "`", t.dropFirst(run.count).contains("`") { return nil }
        return (c, run.count)
    }

    private static func isFenceClose(_ line: String, _ c: Character, _ length: Int) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.count >= length && t.allSatisfy { $0 == c }
    }

    private func removeFences(_ lines: [String]) -> [String] {
        var out: [String] = []
        out.reserveCapacity(lines.count)
        // Once a scan finds no closer for a fence of this character and length, a later one at least as long cannot have one either.
        var noCloser: [Character: Int] = [:]
        var i = 0
        while i < lines.count {
            guard let (c, len) = Cleaner.fenceOpen(lines[i]), len < (noCloser[c] ?? Int.max) else { out.append(lines[i]); i += 1; continue }
            var end = i + 1
            var found = false
            while end < lines.count {
                if Cleaner.isFenceClose(lines[end], c, len) { found = true; break }
                end += 1
            }
            if found {
                note("codeAndQueries", lines[i...end].joined(separator: "\n"))
                out.append("")
                i = end + 1
            } else {
                noCloser[c] = min(noCloser[c] ?? Int.max, len)
                out.append(lines[i]); i += 1
            }
        }
        return out
    }

    // MARK: Comments

    /// Removes `open ... close` spans. An opener with no closer is left in place, with all the text after it.
    private func stripDelimited(_ s: String, open: String, close: String) -> String {
        guard s.contains(open) else { return s }
        var out = ""
        var pos = s.startIndex
        while let o = s.range(of: open, range: pos..<s.endIndex) {
            guard let c = s.range(of: close, range: o.upperBound..<s.endIndex) else { break }
            out += s[pos..<o.lowerBound]
            note("comments", String(s[o.upperBound..<c.lowerBound]))
            pos = c.upperBound
        }
        out += s[pos...]
        return out
    }

    // MARK: Callouts

    private func processCallouts(_ lines: [String]) -> [String] {
        var out: [String] = []
        out.reserveCapacity(lines.count)
        var i = 0
        while i < lines.count {
            guard lines[i].contains(">"), let m = Rx.calloutHeader.firstMatch(in: lines[i], options: [], range: Rx.calloutHeader.fullRange(lines[i])) else {
                out.append(lines[i]); i += 1; continue
            }
            let ns = lines[i] as NSString
            let type = ns.substring(with: m.range(at: 1))
            let customTitle = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            var end = i + 1
            while end < lines.count, lines[end].trimmingCharacters(in: .whitespaces).hasPrefix(">") { end += 1 }
            let body = lines[(i + 1)..<end].map(Cleaner.dequote)
            let keep = scriptTitles.contains(type.lowercased()) || (!customTitle.isEmpty && scriptTitles.contains(customTitle.lowercased()))
            out.append("")
            if keep {
                if !customTitle.isEmpty, !scriptTitles.contains(customTitle.lowercased()) { note("callouts", customTitle) }
                out.append(contentsOf: body)
                out.append("")
            } else {
                note("callouts", ([customTitle.isEmpty ? "[!\(type)]" : "[!\(type)] \(customTitle)"] + body).joined(separator: "\n"))
            }
            i = end
        }
        return out
    }

    private static func dequote(_ line: String) -> String {
        var t = Substring(line.trimmingCharacters(in: .whitespaces))
        if t.hasPrefix(">") { t = t.dropFirst() }
        if t.hasPrefix(" ") { t = t.dropFirst() }
        return String(t)
    }

    // MARK: Line pass

    private func processLines(_ lines: [String]) {
        // With front matter left in, a leading YAML block stays as plain text.
        let verbatimEnd = o.frontMatter ? -1 : (Cleaner.frontMatterClose(lines) ?? -1)
        var related: (level: Int, lines: [String])?
        let speakers = o.speakerLabels ? repeatedSpeakers(lines, from: verbatimEnd + 1) : Speakers()
        var reportedSpeakers = Set<String>()

        func closeRelated() {
            if let r = related { note("relatedSections", r.lines.joined(separator: "\n")) }
            related = nil
        }

        for (i, original) in lines.enumerated() {
            var work = original.trimmingCharacters(in: .whitespaces)

            if i <= verbatimEnd {
                if work.isEmpty { flush() } else { paragraph.append(Cleaner.collapse(work)) }
                if i == verbatimEnd { flush() }
                continue
            }

            if related != nil {
                if let h = Cleaner.heading(work), h.level <= related!.level { closeRelated() }
                else { related!.lines.append(original); continue }
            }

            if work.isEmpty { flush(); continue }
            if o.markdown {
                while work.hasPrefix(">") { work = String(work.dropFirst()).trimmingCharacters(in: .whitespaces) }
                if work.isEmpty { flush(); continue }
            }

            if work.hasPrefix("#"), let h = Cleaner.heading(work) {
                flush()
                if o.relatedSections, relatedNames.contains(Cleaner.headingKey(Cleaner.stripHeadingClose(h.text))) {
                    related = (h.level, [work])
                    continue
                }
                if o.markdown {
                    let t = Cleaner.collapse(inline(Cleaner.stripHeadingClose(h.text)))
                    if !t.isEmpty { blocks.append(.heading(level: h.level, text: t)) }
                    continue
                }
            }

            if o.markdown, Rx.thematicBreak.matches(work) { flush(); continue }
            if o.markdown, Rx.bareMarker.matches(work) { flush(); continue }
            if o.tagsAndTasks, Rx.task.matches(work) { flush(); note("tagsAndTasks", work); continue }
            if o.tagsAndTasks, Rx.footnoteDef.matches(work) { flush(); note("tagsAndTasks", work); continue }
            if o.markdown, Rx.referenceDef.matches(work) { flush(); note("markdown", work); continue }

            if o.markdown, work.hasPrefix("|"), work.reduce(0, { $1 == "|" ? $0 + 1 : $0 }) >= 2 {
                let cells = work.split(separator: "|", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
                flush()
                if !cells.isEmpty, cells.allSatisfy({ $0.isEmpty || Rx.tableSeparatorCell.matches($0) }) { continue }
                let row = cells.map { Cleaner.collapse(inline($0)) }.filter { !$0.isEmpty }.joined(separator: ", ")
                add(row, startsItem: false)
                flush()
                continue
            }

            var startsItem = false
            if o.markdown, let m = Rx.listMarker.firstMatch(in: work, options: [], range: Rx.listMarker.fullRange(work)) {
                work = (work as NSString).substring(with: m.range(at: 1))
                startsItem = true
            }
            if !speakers.isEmpty, let label = Cleaner.speakerLabel(work), speakers.accepts(label.name, text: label.text) {
                if reportedSpeakers.insert(label.name).inserted { note("speakerLabels", label.name + ":") }
                // A speaker's turn is its own paragraph; a label with no text on its line is just the break before the next lines.
                flush()
                if label.text.isEmpty { continue }
                work = label.text
                startsItem = true
            }
            add(inline(work), startsItem: startsItem)
        }
        flush()
        closeRelated()
    }

    // MARK: Speaker labels

    /// Names that are not people when they start a line before a colon.
    private static let notSpeakers: Set<String> = [
        "note", "notes", "tip", "tips", "warning", "caution", "important", "remember", "example", "examples", "step", "steps", "summary", "todo",
        "reminder", "idea", "question", "answer", "answers", "goal", "goals", "agenda", "action", "actions", "result", "results", "context",
        "background", "objective", "objectives", "script", "say", "hint", "update", "status", "link", "links", "source", "sources", "quote", "definition",
        "time", "topic", "problem", "solution", "pros", "cons", "title", "name", "overview", "description", "details", "outcome", "outcomes",
        "takeaway", "takeaways", "next steps", "action items", "key points", "talking points",
    ]

    /// The speaker and the text after the label when `line` (already trimmed, list marker removed) starts with one, else nil. The text is
    /// empty for a label alone on its line. Whether the name repeats is for the caller to decide.
    private static func speakerLabel(_ line: String) -> (name: String, text: String)? {
        guard line.contains(":"), let m = Rx.speakerLabel.firstMatch(in: line, options: [], range: Rx.speakerLabel.fullRange(line)) else { return nil }
        let ns = line as NSString
        let name = collapse(ns.substring(with: m.range(at: 1))).replacingOccurrences(of: "\u{2019}", with: "'")
        guard name.count <= 40, !notSpeakers.contains(name.lowercased()) else { return nil }
        let text = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
        return (name, text)
    }

    /// Which labels count as speakers: the names that start at least two lines (a name that turns up once is prose, like "Summary: ..."), and,
    /// in a transcript that puts its labels alone on their lines, any other name alone on a line (a short excerpt may hear a speaker once).
    private struct Speakers {
        var repeating = Set<String>()
        var labelsAloneOnTheirLines = false
        var isEmpty: Bool { repeating.isEmpty && !labelsAloneOnTheirLines }
        func accepts(_ name: String, text: String) -> Bool { repeating.contains(name) || (text.isEmpty && labelsAloneOnTheirLines) }
    }

    private func repeatedSpeakers(_ lines: [String], from start: Int) -> Speakers {
        var counts: [String: Int] = [:]
        var alone: [String: Int] = [:]
        guard start < lines.count else { return Speakers() }
        for line in lines[start...] {
            guard line.contains(":") else { continue }
            var work = line.trimmingCharacters(in: .whitespaces)
            if o.markdown {
                while work.hasPrefix(">") { work = String(work.dropFirst()).trimmingCharacters(in: .whitespaces) }
                if let m = Rx.listMarker.firstMatch(in: work, options: [], range: Rx.listMarker.fullRange(work)) {
                    work = (work as NSString).substring(with: m.range(at: 1))
                }
            }
            guard let label = Cleaner.speakerLabel(work) else { continue }
            counts[label.name, default: 0] += 1
            if label.text.isEmpty { alone[label.name, default: 0] += 1 }
        }
        return Speakers(repeating: Set(counts.filter { $0.value >= 2 }.keys), labelsAloneOnTheirLines: alone.values.contains { $0 >= 2 })
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        guard line.hasPrefix("#"), let m = Rx.heading.firstMatch(in: line, options: [], range: Rx.heading.fullRange(line)) else { return nil }
        let ns = line as NSString
        let text = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
        return (m.range(at: 1).length, text)
    }

    private static func stripHeadingClose(_ s: String) -> String { Rx.headingClose.replacing(in: s, with: "") }

    // MARK: Inline rules

    private func inline(_ input: String) -> String {
        var s = input
        if o.wikiLinks, s.contains("[[") { s = wikiLinks(s) }
        if o.codeAndQueries, s.contains("`") { s = removeAll(Rx.inlineQuery, in: s, rule: "codeAndQueries") }
        if o.markdown { s = markdown(s) }
        if o.tagsAndTasks { s = tagsAndFootnotes(s) }
        return s
    }

    private func removeAll(_ re: NSRegularExpression, in s: String, rule: String) -> String {
        re.transform(s) { m, ns in
            self.note(rule, ns.substring(with: m.range))
            return ""
        }
    }

    private func wikiLinks(_ s: String) -> String {
        Rx.wikiLink.transform(s) { m, ns in
            let whole = ns.substring(with: m.range)
            if m.range(at: 1).length > 0 { self.note("wikiLinks", whole); return "" }
            let inner = ns.substring(with: m.range(at: 2))
            if let bar = inner.firstIndex(of: "|") {
                return String(inner[inner.index(after: bar)...]).trimmingCharacters(in: .whitespaces)
            }
            // `Folder/Note#Heading^block` reads as the note's name; a link that is only an anchor reads as the anchor.
            var target = inner
            if let cut = target.firstIndex(where: { $0 == "#" || $0 == "^" }) {
                let before = String(target[..<cut])
                target = before.isEmpty ? String(target[target.index(after: cut)...]) : before
            }
            if let slash = target.lastIndex(of: "/") { target = String(target[target.index(after: slash)...]) }
            return target.trimmingCharacters(in: .whitespaces)
        }
    }

    private func markdown(_ input: String) -> String {
        var s = input
        if s.contains("![") { s = removeAll(Rx.image, in: s, rule: "markdown") }
        if s.contains("`") { s = Rx.inlineCode.replacing(in: s, with: "$1") }
        if s.contains("](") { s = Rx.link.replacing(in: s, with: "$1") }
        if s.contains("][") { s = Rx.referenceLink.replacing(in: s, with: "$1") }
        if s.contains("<") {
            s = Rx.autolink.replacing(in: s, with: "$1")
            s = Rx.lineBreakTag.replacing(in: s, with: " ")
            s = Rx.htmlTag.replacing(in: s, with: "")
        }
        if s.contains("*") { for _ in 0..<2 { s = Rx.starEmphasis.replacing(in: s, with: "$2") } }
        if s.contains("_") { for _ in 0..<2 { s = Rx.underscoreEmphasis.replacing(in: s, with: "$2") } }
        if s.contains("~~") { s = Rx.strike.replacing(in: s, with: "$1") }
        if s.contains("==") { s = Rx.highlight.replacing(in: s, with: "$1") }
        if s.contains("\\") { s = Rx.escape.replacing(in: s, with: "$1") }
        return s
    }

    private func tagsAndFootnotes(_ input: String) -> String {
        var s = input
        if s.contains("#") {
            s = Rx.tag.transform(s) { m, ns in
                self.note("tagsAndTasks", ns.substring(with: m.range(at: 2)))
                return ns.substring(with: m.range(at: 1))
            }
        }
        if s.contains("[^") { s = removeAll(Rx.footnoteMarker, in: s, rule: "tagsAndTasks") }
        return s
    }

    // MARK: Output

    /// Adds cleaned text to the current paragraph, splitting out `[direction]` pieces as their own blocks.
    private func add(_ s: String, startsItem: Bool) {
        if startsItem { flush() }
        guard o.directions, s.contains("[") else { push(s); return }
        let ns = s as NSString
        var pos = 0
        for m in Rx.direction.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) {
            let rawInner = ns.substring(with: m.range(at: 1))
            let inner = Cleaner.collapse(rawInner)
            guard Cleaner.isDirection(inner), rawInner.first?.isWhitespace == false, rawInner.last?.isWhitespace == false else { continue }
            pushPiece(ns.substring(with: NSRange(location: pos, length: m.range.location - pos)))
            flush()
            blocks.append(.direction(text: inner))
            pos = m.range.location + m.range.length
        }
        if pos == 0 { push(s) } else { pushPiece(ns.substring(from: pos)) }
    }

    private static func isDirection(_ inner: String) -> Bool {
        guard let first = inner.first, first != "!", first != "^" else { return false }
        return hasLetterOrNumber(inner)
    }

    private func push(_ s: String) {
        let t = Cleaner.collapse(s)
        if !t.isEmpty { paragraph.append(t) }
    }

    /// Text beside a direction: stray punctuation left over from `[pause].` is not worth a block of its own.
    private func pushPiece(_ s: String) {
        let t = Cleaner.collapse(s)
        if !t.isEmpty, Cleaner.hasLetterOrNumber(t) { paragraph.append(t) }
    }
}
