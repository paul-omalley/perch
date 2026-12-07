import Foundation

// Pure helpers behind the teleprompter's file import. The readers themselves (zip, PDFKit, NSAttributedString) live in the app target;
// everything here takes bytes or strings and returns text, so it is tested without touching any file.

/// Why an import failed. The messages are shown to Paul as they are.
public enum ImportError: LocalizedError, Equatable {
    case empty
    case noPDFText
    case protectedOrDamaged
    case tooLarge
    case pages

    public var errorDescription: String? {
        switch self {
        case .empty: return "That file is empty"
        case .noPDFText: return "This PDF has no text I can read (scanned pages are not supported)"
        case .protectedOrDamaged: return "That file is protected or damaged"
        case .tooLarge: return "That file is too large"
        case .pages: return "Pages files are not supported: export to Word or PDF"
        }
    }
}

/// The file kinds the importer knows, chosen by the file's extension. Anything unknown is tried as text.
public enum ImportFormat: Equatable {
    case text, docx, rtf, rtfd, odt, pdf, pptx, html, pages

    public static func detect(pathExtension: String) -> ImportFormat {
        switch pathExtension.trimmingCharacters(in: .whitespaces).lowercased() {
        case "docx": return .docx
        case "rtf": return .rtf
        case "rtfd": return .rtfd
        case "odt": return .odt
        case "pdf": return .pdf
        case "pptx": return .pptx
        case "html", "htm": return .html
        case "pages": return .pages
        default: return .text      // txt, md, markdown, and anything else
        }
    }
}

public enum ImportText {
    /// Paragraphs joined with a blank line, each trimmed, empty ones dropped. The cleaner treats each as a paragraph.
    public static func join(_ paragraphs: [String]) -> String {
        paragraphs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// One paragraph per line (any newline kind, including the Unicode line and paragraph separators); object-replacement characters
    /// (attachments in rich text) and blank lines are dropped.
    public static func paragraphs(fromLines text: String) -> [String] {
        text.replacingOccurrences(of: "\u{FFFC}", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Paragraphs from the text of each PDF page. PDF text comes with a hard line break at every wrapped line, so within a page
    /// consecutive lines are joined with a space. A paragraph ends at a blank line, or after a line that ends like a sentence
    /// (full stop, question or exclamation mark, colon, closing quote or bracket) and is clearly shorter than the page's longest line.
    /// A line that is only a bracketed direction (`[pause]`) is its own paragraph.
    /// Each page starts a new paragraph.
    public static func pdfParagraphs(pages: [String]) -> [String] {
        var result: [String] = []
        let enders = CharacterSet(charactersIn: ".!?:\u{201D}\")]")
        for page in pages {
            let lines = page.components(separatedBy: CharacterSet(charactersIn: "\n\r\u{2028}\u{2029}"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
            let longest = lines.map(\.count).max() ?? 0
            var current: [String] = []
            func flush() {
                let text = current.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { result.append(text) }
                current = []
            }
            for line in lines {
                if line.isEmpty { flush(); continue }
                if line.hasPrefix("["), line.hasSuffix("]") {      // a stage direction on its own line
                    flush()
                    current = [line]
                    flush()
                    continue
                }
                current.append(line)
                if let last = line.unicodeScalars.last, enders.contains(last), Double(line.count) < 0.7 * Double(longest) { flush() }
            }
            flush()
        }
        return result
    }

    /// Visible text of an HTML page, for pages that are not a session deck. Scripts, styles, the title and comments are removed;
    /// block-level tags (and `<br>`) end a paragraph; other tags vanish without leaving a space; entities are decoded last, so an
    /// escaped `&lt;p&gt;` stays text. Each line is whitespace-collapsed and the lines are joined with a blank line.
    public static func stripTags(_ html: String) -> String {
        guard !html.isEmpty else { return "" }
        var s = html
        for pattern in [#"<!--.*?-->"#, #"<script\b[^>]*>.*?</script\s*>"#, #"<style\b[^>]*>.*?</style\s*>"#, #"<title\b[^>]*>.*?</title\s*>"#] {
            s = replace(pattern, in: s, with: "")
        }
        let blocks = "p|div|br|hr|h[1-6]|li|ul|ol|tr|table|section|article|header|footer|aside|nav|blockquote|pre|figure|figcaption|dd|dt|dl|main"
        s = replace("</?(?:\(blocks))(?=[\\s/>])[^>]*>", in: s, with: "\n")
        s = replace(#"</?[A-Za-z][^>]*>"#, in: s, with: "")
        s = TextExtraction.decodeEntities(s)
        let lines = s.components(separatedBy: CharacterSet(charactersIn: "\n\r"))
            .map { replace(#"\s+"#, in: $0, with: " ").trimmingCharacters(in: .whitespaces) }
        return join(lines)
    }

    private static func replace(_ pattern: String, in s: String, with template: String) -> String {
        guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return s }
        return rx.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    // MARK: Titles

    /// A script title from a file name: the extension (up to six letters or digits) is dropped.
    public static func title(fromFilename name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = trimmed
        if let dot = trimmed.lastIndex(of: ".") {
            let ext = trimmed[trimmed.index(after: dot)...]
            if (1...6).contains(ext.count), ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
                base = String(trimmed[..<dot])
            }
        }
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? "Untitled script" : base
    }

    /// A title for pasted text: its first line with any leading `#` marks removed, cut to 60 characters.
    public static func title(fromText text: String) -> String {
        for line in text.components(separatedBy: CharacterSet(charactersIn: "\n\r")) {
            var t = line.trimmingCharacters(in: .whitespaces)
            while t.hasPrefix("#") { t.removeFirst() }
            t = t.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { continue }
            if t.count > 60 { return String(t.prefix(60)).trimmingCharacters(in: .whitespaces) + "\u{2026}" }
            return t
        }
        return "Pasted script"
    }

    // MARK: Binary detection

    /// True when the first 8 KB holds a NUL byte, which text never does (UTF-16 with a byte order mark is the exception). Used so a
    /// corrupt or foreign binary file given a text extension is reported instead of shown as noise.
    public static func looksBinary(_ data: Data) -> Bool {
        let head = data.prefix(8192)
        if head.count >= 2 {
            let a = head[head.startIndex], b = head[head.startIndex + 1]
            if (a == 0xFF && b == 0xFE) || (a == 0xFE && b == 0xFF) { return false }
        }
        return head.contains(0)
    }
}

/// Rules for zip entry names, applied both to names found in an archive listing and to names asked for.
public enum ZipPathGuard {
    /// A name is safe when it is relative, has no `..` anywhere, no backslash, and no control characters.
    public static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, path.utf8.count <= 1024, !path.hasPrefix("/"), !path.contains("..") else { return false }
        for scalar in path.unicodeScalars where scalar.value < 0x20 || scalar.value == 0x7F || scalar == "\\" { return false }
        return true
    }

    /// `unzip` reads a name as a wildcard pattern; a backslash makes `* ? [ ]` literal.
    public static func escapedForUnzip(_ path: String) -> String {
        var out = ""
        for ch in path {
            if "*?[]".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }
}

/// XML from a file Paul did not write is never given to the parser if it declares a document type or an entity (the way entity
/// expansion attacks work). Real Word and PowerPoint parts never have either.
public enum XMLGuard {
    public static func isSafe(_ data: Data) -> Bool {
        guard !data.isEmpty else { return true }
        // UTF-16 and UTF-32 put a zero byte between letters; dropping them lets the same scan see the markers.
        let bytes = data.contains(0) ? data.filter { $0 != 0 } : data
        return !contains("<!doctype", in: bytes) && !contains("<!entity", in: bytes)
    }

    private static func contains(_ marker: String, in bytes: Data) -> Bool {
        let needle = Array(marker.utf8)
        let n = needle.count
        guard bytes.count >= n else { return false }
        let hay = [UInt8](bytes)
        var i = 0
        let last = hay.count - n
        while i <= last {
            if hay[i] == UInt8(ascii: "<") {
                var k = 1
                while k < n {
                    var b = hay[i + k]
                    if b >= 65 && b <= 90 { b += 32 }
                    if b != needle[k] { break }
                    k += 1
                }
                if k == n { return true }
            }
            i += 1
        }
        return false
    }
}
