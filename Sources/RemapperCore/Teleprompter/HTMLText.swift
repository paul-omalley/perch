import Foundation

/// Visible text of an HTML page in one pass over its bytes, so no page, however it is broken, can take more than linear time.
/// (Regular expressions that look for a closing marker from every opener rescan to the end of the page for each unclosed one.)
///
/// A construct that never closes is plain text: its `<` is kept as a literal and scanning goes on after it. A search that fails once
/// is remembered (nothing later can succeed either), so a page of a million unclosed openers costs one failed search, not a million.
/// Scripts, styles, the title, comments and declarations are removed; block tags and `<br>` end a paragraph; other tags vanish.
enum HTMLText {
    private static let rawText: Set<String> = ["script", "style", "title"]
    private static let blocks: Set<String> = [
        "p", "div", "br", "hr", "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul", "ol", "tr", "table", "section", "article", "header",
        "footer", "aside", "nav", "blockquote", "pre", "figure", "figcaption", "dd", "dt", "dl", "main",
    ]

    /// Text with `\n` where a paragraph ends and entities not yet decoded.
    static func strip(_ html: String) -> String {
        var scan = Scanner(bytes: Array(html.utf8))
        return scan.run()
    }

    private struct Scanner {
        let b: [UInt8]
        var out: [UInt8] = []
        /// For each searched literal, the lowest position a search for it started from and failed: it fails from there on.
        var failedFrom: [String: Int] = [:]

        init(bytes: [UInt8]) {
            b = bytes
            out.reserveCapacity(bytes.count)
        }

        mutating func run() -> String {
            let n = b.count
            var i = 0
            while i < n {
                let c = b[i]
                guard c == UInt8(ascii: "<") else { out.append(c); i += 1; continue }

                if matches("<!--", at: i) {
                    if let end = find("-->", from: i + 4) { i = end + 3 } else { out.append(c); i += 1 }
                    continue
                }
                if i + 1 < n, b[i + 1] == UInt8(ascii: "!") || b[i + 1] == UInt8(ascii: "?") {      // a declaration or instruction
                    if let end = find(">", from: i + 2) { i = end + 1 } else { out.append(c); i += 1 }
                    continue
                }

                var j = i + 1
                let closing = j < n && b[j] == UInt8(ascii: "/")
                if closing { j += 1 }
                let nameStart = j
                while j < n, Self.isNameByte(b[j]) { j += 1 }
                guard j > nameStart, Self.isLetter(b[nameStart]) else { out.append(c); i += 1; continue }
                let name = String(decoding: b[nameStart..<j].map(Self.lower), as: UTF8.self)

                guard let gt = find(">", from: j) else { out.append(c); i += 1; continue }
                var next = gt + 1
                if !closing, HTMLText.rawText.contains(name), let close = find("</" + name, from: next) {
                    next = find(">", from: close + 2 + name.utf8.count).map { $0 + 1 } ?? n
                } else if HTMLText.blocks.contains(name) {
                    out.append(UInt8(ascii: "\n"))
                }
                i = next
            }
            return String(decoding: out, as: UTF8.self)
        }

        // MARK: Searching

        private static func lower(_ x: UInt8) -> UInt8 { (x >= 65 && x <= 90) ? x + 32 : x }
        private static func isLetter(_ x: UInt8) -> Bool { (x >= 65 && x <= 90) || (x >= 97 && x <= 122) }
        private static func isNameByte(_ x: UInt8) -> Bool { isLetter(x) || (x >= 48 && x <= 57) || x == UInt8(ascii: ":") || x == UInt8(ascii: "-") }

        /// Case-insensitive match of an ASCII literal at `i`.
        private func matches(_ literal: String, at i: Int) -> Bool {
            let lit = Array(literal.utf8)
            guard i + lit.count <= b.count else { return false }
            for k in 0..<lit.count where Self.lower(b[i + k]) != Self.lower(lit[k]) { return false }
            return true
        }

        /// Position of the next case-insensitive `literal` at or after `from`; a failure is remembered.
        private mutating func find(_ literal: String, from: Int) -> Int? {
            if let failed = failedFrom[literal], from >= failed { return nil }
            let lit = Array(literal.utf8)
            let first = Self.lower(lit[0])
            var i = from
            while i + lit.count <= b.count {
                if Self.lower(b[i]) == first {
                    var k = 1
                    while k < lit.count, Self.lower(b[i + k]) == Self.lower(lit[k]) { k += 1 }
                    if k == lit.count { return i }
                }
                i += 1
            }
            failedFrom[literal] = min(failedFrom[literal] ?? from, from)
            return nil
        }
    }
}
