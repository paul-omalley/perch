import Foundation

/// Pure text extraction from already-unzipped file parts. The zip reading itself lives in the app target
/// (`ZipEntries`); everything here takes bytes or a string and returns text. Corrupt or empty input never
/// crashes: it gives an empty array (or `nil` for `decodeText`).
public enum TextExtraction {

    // MARK: Word

    /// Paragraphs of a `word/document.xml`, in document order. Runs (`w:t`) are joined with nothing in
    /// between, `w:br` and `w:cr` become `\n`, whitespace-only paragraphs are dropped, and the text of
    /// deleted runs (`w:delText`) and `mc:Fallback` duplicates is ignored. Malformed XML gives `[]`.
    public static func docxParagraphs(documentXML: Data) -> [String] {
        guard !documentXML.isEmpty else { return [] }
        let handler = DocxHandler()
        guard parse(documentXML, with: handler), !handler.failed else { return [] }
        return handler.paragraphs
    }

    // MARK: PowerPoint

    /// Speaker notes of a .pptx, in the slide order given by `presentation.xml` (not file order).
    ///
    /// Path keys are zip-root-relative, exactly as they appear in the archive, for example
    /// `ppt/notesSlides/notesSlide1.xml` (notes) and `ppt/slides/_rels/slide1.xml.rels` (slide rels).
    /// A leading slash on a key is tolerated. The returned `slide` number is the slide's 1-based position
    /// in the presentation, so it stays correct when earlier slides have no notes. Slides with no notes
    /// slide, or whose notes body is only whitespace, are omitted. Any part that is missing or corrupt
    /// drops only that slide.
    public static func pptxNotes(
        presentationXML: Data,
        presentationRels: Data,
        notesByPath: [String: Data],
        slideRelsByPath: [String: Data],
        slidesByPath: [String: Data] = [:]
    ) -> [(slide: Int, notes: String)] {
        guard !presentationXML.isEmpty, !presentationRels.isEmpty else { return [] }

        let order = IdListHandler()
        guard parse(presentationXML, with: order), !order.failed else { return [] }
        let presentationRelationships = RelsHandler()
        guard parse(presentationRels, with: presentationRelationships), !presentationRelationships.failed else { return [] }

        var targetByID: [String: String] = [:]
        for rel in presentationRelationships.relationships where !rel.isExternal {
            targetByID[rel.id] = resolve(rel.target, relativeTo: "ppt")
        }

        var result: [(slide: Int, notes: String)] = []
        var number = 0       // the place in the slideshow, which skips hidden slides
        for rid in order.relationshipIDs {
            guard let slidePath = targetByID[rid] else { number += 1; continue }
            let hidden = lookup(slidesByPath, slidePath).map(isHidden) ?? false
            if !hidden { number += 1 }
            guard let slideRelsData = lookup(slideRelsByPath, relsPath(forPart: slidePath)),
                  let slideRels = parsedRels(slideRelsData),
                  let notesRel = slideRels.relationships.first(where: { $0.type.hasSuffix("/notesSlide") && !$0.isExternal }),
                  let notesData = lookup(notesByPath, resolve(notesRel.target, relativeTo: directory(of: slidePath))),
                  let notes = notesBody(notesData)
            else { continue }
            result.append((slide: hidden ? 0 : number, notes: notes))
        }
        return result
    }

    private static func isHidden(_ slideXML: Data) -> Bool {
        String(decoding: slideXML.prefix(2000), as: UTF8.self)
            .range(of: "<p:sld\\b[^>]*\\sshow=\"(0|false)\"", options: .regularExpression) != nil
    }

    private static func parsedRels(_ data: Data) -> RelsHandler? {
        let handler = RelsHandler()
        guard parse(data, with: handler), !handler.failed else { return nil }
        return handler
    }

    /// The text of the body placeholder of one notes slide, trimmed; `nil` if it has none or is only whitespace.
    private static func notesBody(_ data: Data) -> String? {
        let handler = NotesHandler()
        guard parse(data, with: handler), !handler.failed else { return nil }
        let text = handler.paragraphs.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: Deck HTML

    /// Speaker notes from a session-deck HTML file. Each slide is a `<section class="slide ...">` whose
    /// notes live in its `data-notes` attribute (newlines as `&#10;`, quotes as `&quot;`, ampersands as
    /// `&amp;`). The returned `slide` is the section's 1-based position among the deck's slide sections,
    /// which is the number the deck's own notes panel shows (a `data-slide` label can be a bullet on a
    /// hold slide, so it is not used). Slides without notes, or with whitespace-only notes, are omitted.
    /// HTML comments and `<script>`/`<style>` blocks are skipped.
    ///
    /// Other decks keep their notes elsewhere, so when that finds nothing the page is tried in two more ways,
    /// and the first that finds any notes wins (so the slide text never comes back when there are notes):
    /// notes written as HTML (`<aside class="notes">`, the `speaker-notes` family of classes, `data-speaker-notes`
    /// and friends), then a talk track keyed by slide number (`const SCRIPT = { 1: `...` }`, the P teleprompter of
    /// such a deck), then a `notes` key in a script (a `SLIDES` array, a per-scene array of beats, a JSON island), and
    /// last a notes map keyed by slide number (`const NOTES = { 1: ['cue'] }`).
    /// A page with notes in none of these gives `[]`. See `DeckNotes`.
    public static func deckNotes(html: String) -> [(slide: Int, notes: String)] {
        let bytes = Array(html.utf8)
        let sessionDeck = sessionDeckNotes(bytes)
        if !sessionDeck.isEmpty { return sessionDeck }
        let markup = DeckNotes.markupNotes(bytes)
        if !markup.isEmpty { return markup }
        let talkTrack = DeckNotes.talkTrackNotes(bytes)
        if !talkTrack.isEmpty { return talkTrack }
        let keyed = DeckNotes.scriptNotes(bytes)
        if !keyed.isEmpty { return keyed }
        return DeckNotes.cueMapNotes(bytes)
    }

    /// The session-deck format: `data-notes` on `<section class="slide">`.
    private static func sessionDeckNotes(_ bytes: [UInt8]) -> [(slide: Int, notes: String)] {
        let n = bytes.count
        var result: [(slide: Int, notes: String)] = []
        var slideCount = 0
        var i = 0
        while i < n {
            guard bytes[i] == UInt8(ascii: "<") else { i += 1; continue }

            if matches("<!--", in: bytes, at: i) {
                guard let end = find("-->", in: bytes, from: i + 4) else { break }
                i = end + 3
                continue
            }
            if let raw = rawTextTag(in: bytes, at: i) {
                guard let close = find("</\(raw)", in: bytes, from: i + 1 + raw.utf8.count) else { break }
                i = close + 2 + raw.utf8.count
                continue
            }
            if isOpenTag("section", in: bytes, at: i) {
                guard let tag = parseTag(bytes, nameStart: i + 1 + "section".utf8.count) else { break }
                i = tag.end
                let classes = (tag.attributes["class"] ?? "").split(whereSeparator: { $0.isWhitespace })
                guard classes.contains("slide") else { continue }
                slideCount += 1
                if let value = tag.attributes["data-notes"] {
                    let notes = decodeEntities(value).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !notes.isEmpty { result.append((slide: slideCount, notes: notes)) }
                }
                continue
            }
            i += 1
        }
        return result
    }

    // MARK: Plain text

    /// Decodes the bytes of a text file: UTF-8 (a leading BOM is dropped), then UTF-16 when it starts
    /// with a BOM, then Windows-1252 (falling back to ISO Latin-1 for the few bytes 1252 leaves undefined).
    /// Only empty data gives `nil`.
    public static func decodeText(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        let bytes = [UInt8](data)

        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            if let s = String(data: Data(bytes[3...]), encoding: .utf8) { return s }
        } else if let s = String(data: data, encoding: .utf8) {
            return s
        }

        if bytes.count >= 2 {
            let littleEndian = bytes[0] == 0xFF && bytes[1] == 0xFE
            let bigEndian = bytes[0] == 0xFE && bytes[1] == 0xFF
            if littleEndian || bigEndian {
                var payload = Array(bytes[2...])
                if payload.count % 2 == 1 { payload.removeLast() }
                let encoding: String.Encoding = littleEndian ? .utf16LittleEndian : .utf16BigEndian
                if let s = String(data: Data(payload), encoding: encoding) { return s }
            }
        }

        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    // MARK: Shared XML helpers

    private static func parse(_ data: Data, with delegate: XMLParserDelegate) -> Bool {
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        return parser.parse()
    }

    /// Zip-root-relative path of a relationship target found in a part under `base`.
    fileprivate static func resolve(_ target: String, relativeTo base: String) -> String {
        var parts: [Substring] = target.hasPrefix("/") ? [] : base.split(separator: "/")
        for piece in target.split(separator: "/") {
            switch piece {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(piece)
            }
        }
        return parts.joined(separator: "/")
    }

    private static func directory(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// `ppt/slides/slide1.xml` -> `ppt/slides/_rels/slide1.xml.rels`
    private static func relsPath(forPart path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "_rels/\(path).rels" }
        return "\(path[..<slash])/_rels/\(path[path.index(after: slash)...]).rels"
    }

    private static func lookup(_ dict: [String: Data], _ path: String) -> Data? {
        dict[path] ?? dict["/" + path]
    }

    fileprivate static func localName(_ qualified: String) -> String {
        guard let colon = qualified.lastIndex(of: ":") else { return qualified }
        return String(qualified[qualified.index(after: colon)...])
    }

    // MARK: HTML scanning helpers

    static func lower(_ b: UInt8) -> UInt8 { (b >= 65 && b <= 90) ? b + 32 : b }

    static func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 9 || b == 10 || b == 13 || b == 12 }

    /// Case-insensitive prefix match of an ASCII literal at `i`.
    static func matches(_ literal: String, in bytes: [UInt8], at i: Int) -> Bool {
        let lit = Array(literal.utf8)
        guard i + lit.count <= bytes.count else { return false }
        for k in 0..<lit.count where lower(bytes[i + k]) != lower(lit[k]) { return false }
        return true
    }

    static func find(_ literal: String, in bytes: [UInt8], from start: Int) -> Int? {
        let lit = Array(literal.utf8).map(lower)
        guard !lit.isEmpty, bytes.count >= lit.count, start <= bytes.count - lit.count else { return nil }
        let first = lit[0]
        var i = max(start, 0)
        let last = bytes.count - lit.count
        while i <= last {
            if lower(bytes[i]) == first {
                var k = 1
                while k < lit.count, lower(bytes[i + k]) == lit[k] { k += 1 }
                if k == lit.count { return i }
            }
            i += 1
        }
        return nil
    }

    /// `<name` followed by whitespace, `/` or `>`.
    static func isOpenTag(_ name: String, in bytes: [UInt8], at i: Int) -> Bool {
        guard matches("<" + name, in: bytes, at: i) else { return false }
        let after = i + 1 + name.utf8.count
        guard after < bytes.count else { return false }
        return isSpace(bytes[after]) || bytes[after] == UInt8(ascii: "/") || bytes[after] == UInt8(ascii: ">")
    }

    static func rawTextTag(in bytes: [UInt8], at i: Int) -> String? {
        for name in ["script", "style"] where isOpenTag(name, in: bytes, at: i) { return name }
        return nil
    }

    /// Parses attributes from just after the tag name to the closing `>`, respecting quoted values (a
    /// `>` inside a quoted `data-notes` value does not end the tag). `nil` when the tag is cut off.
    static func parseTag(_ bytes: [UInt8], nameStart: Int) -> (attributes: [String: String], end: Int)? {
        let n = bytes.count
        var j = nameStart
        var attributes: [String: String] = [:]
        while j < n {
            while j < n, isSpace(bytes[j]) || bytes[j] == UInt8(ascii: "/") { j += 1 }
            guard j < n else { return nil }
            if bytes[j] == UInt8(ascii: ">") { return (attributes, j + 1) }

            let nameBegin = j
            while j < n, !isSpace(bytes[j]), bytes[j] != UInt8(ascii: "="), bytes[j] != UInt8(ascii: ">"), bytes[j] != UInt8(ascii: "/") { j += 1 }
            let name = String(decoding: bytes[nameBegin..<j], as: UTF8.self).lowercased()
            while j < n, isSpace(bytes[j]) { j += 1 }

            var value = ""
            if j < n, bytes[j] == UInt8(ascii: "=") {
                j += 1
                while j < n, isSpace(bytes[j]) { j += 1 }
                guard j < n else { return nil }
                let quote = bytes[j]
                if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                    j += 1
                    let valueBegin = j
                    while j < n, bytes[j] != quote { j += 1 }
                    guard j < n else { return nil }
                    value = String(decoding: bytes[valueBegin..<j], as: UTF8.self)
                    j += 1
                } else {
                    let valueBegin = j
                    while j < n, !isSpace(bytes[j]), bytes[j] != UInt8(ascii: ">") { j += 1 }
                    value = String(decoding: bytes[valueBegin..<j], as: UTF8.self)
                }
            }
            if !name.isEmpty, attributes[name] == nil { attributes[name] = value }
        }
        return nil
    }

    /// Decodes the entities a deck can contain: numeric (`&#10;`, `&#x41;`) and the common named ones.
    /// A single left-to-right pass, so `&amp;quot;` becomes the literal text `&quot;`.
    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        var out = String.UnicodeScalarView()
        let scalars = Array(s.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c == "&" {
                var k = i + 1
                while k < scalars.count, k - i <= 10, scalars[k] != ";", scalars[k] != "&" { k += 1 }
                if k < scalars.count, scalars[k] == ";" {
                    let token = String(String.UnicodeScalarView(scalars[(i + 1)..<k]))
                    var replacement: String?
                    if token.hasPrefix("#x") || token.hasPrefix("#X") {
                        replacement = UInt32(token.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
                    } else if token.hasPrefix("#") {
                        replacement = UInt32(token.dropFirst(1)).flatMap(Unicode.Scalar.init).map { String($0) }
                    } else {
                        replacement = named[token]
                    }
                    if let replacement {
                        out.append(contentsOf: replacement.unicodeScalars)
                        i = k + 1
                        continue
                    }
                }
            }
            out.append(c)
            i += 1
        }
        return String(out)
    }
}

// MARK: - Word handler

private final class DocxHandler: NSObject, XMLParserDelegate {
    var paragraphs: [String] = []
    var failed = false

    private var stack: [String] = []          // open elements, local names
    private var buffers: [String] = []        // one per open paragraph (paragraphs can nest in text boxes)
    private var inText = false
    private var fallbackDepth = 0

    private var active: Bool { fallbackDepth == 0 && !buffers.isEmpty }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = TextExtraction.localName(elementName)
        switch name {
        case "p": buffers.append("")
        case "t": inText = true
        case "br", "cr": if active { buffers[buffers.count - 1] += "\n" }
        case "tab": if active, stack.last == "r" { buffers[buffers.count - 1] += " " }   // not a tab-stop definition
        case "Fallback": fallbackDepth += 1
        default: break
        }
        stack.append(name)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = TextExtraction.localName(elementName)
        if !stack.isEmpty { stack.removeLast() }
        switch name {
        case "t": inText = false
        case "Fallback": fallbackDepth = max(0, fallbackDepth - 1)
        case "p":
            guard let text = buffers.popLast() else { break }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if fallbackDepth == 0, !trimmed.isEmpty { paragraphs.append(trimmed) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText, active { buffers[buffers.count - 1] += string }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { failed = true }
}

// MARK: - PowerPoint handlers

/// `presentation.xml`: the `r:id` of each `p:sldId`, in order.
private final class IdListHandler: NSObject, XMLParserDelegate {
    var relationshipIDs: [String] = []
    var failed = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard TextExtraction.localName(elementName) == "sldId" else { return }
        if let rid = attributeDict.first(where: { $0.key == "r:id" || $0.key.hasSuffix(":id") })?.value {
            relationshipIDs.append(rid)
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { failed = true }
}

private struct Relationship {
    var id: String
    var type: String
    var target: String
    var isExternal: Bool
}

/// A `.rels` file.
private final class RelsHandler: NSObject, XMLParserDelegate {
    var relationships: [Relationship] = []
    var failed = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard TextExtraction.localName(elementName) == "Relationship",
              let id = attributeDict["Id"], let target = attributeDict["Target"] else { return }
        relationships.append(Relationship(
            id: id,
            type: attributeDict["Type"] ?? "",
            target: target,
            isExternal: attributeDict["TargetMode"] == "External"
        ))
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { failed = true }
}

/// A notes slide: paragraphs (`a:p`) of shapes (`p:sp`) whose placeholder (`p:ph`) is the notes body.
/// Slide-number, slide-image, date, header and footer placeholders are ignored.
private final class NotesHandler: NSObject, XMLParserDelegate {
    var paragraphs: [String] = []
    var failed = false

    private var inShape = false
    private var placeholderType: String?
    private var shapeParagraphs: [String] = []
    private var buffer: String?
    private var inText = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch TextExtraction.localName(elementName) {
        case "sp":
            inShape = true
            placeholderType = nil
            shapeParagraphs = []
        case "ph": if inShape { placeholderType = attributeDict["type"] ?? "" }
        case "p": if inShape { buffer = "" }
        case "t": inText = true
        case "br": if buffer != nil { buffer! += "\n" }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch TextExtraction.localName(elementName) {
        case "t": inText = false
        case "p": if let text = buffer { shapeParagraphs.append(text); buffer = nil }
        case "sp":
            if placeholderType == "body" { paragraphs.append(contentsOf: shapeParagraphs) }
            inShape = false
            placeholderType = nil
            shapeParagraphs = []
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText, buffer != nil { buffer! += string }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) { failed = true }
}

// MARK: - Assembler

/// Turns per-slide notes into one raw script that `ScriptCleaner` treats as sections.
public enum ImportAssembler {
    /// A Markdown heading `# Slide N`, a blank line, then that slide's notes; slides separated by a blank line.
    public static func raw(fromSlides: [(slide: Int, notes: String)]) -> String {
        fromSlides
            .map { ($0.slide == 0 ? "# Hidden slide" : "# Slide \($0.slide)") + "\n\n\($0.notes)" }
            .joined(separator: "\n\n")
    }
}
