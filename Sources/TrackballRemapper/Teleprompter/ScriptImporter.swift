import AppKit
import PDFKit
import RemapperCore

/// Turns a file (or the clipboard) into a script title and its raw text, ready for the cleaner. The parsing of Word, PowerPoint and HTML
/// parts is in `RemapperCore` (`TextExtraction`, `ImportAssembler`, `ImportText`) and tested there; this file only reads files.
///
/// Every failure is an `ImportError` with the message to show. Nothing here logs script text; only error types are ever logged. The text
/// taken out of any file is held to the one cap every way in shares (`ScriptLimits`, 1 MB of UTF-8), so a reload inherits it too.
/// Importing reads the whole file and can take a moment for a large deck or PDF, so call it off the main thread when the file is big.
enum ScriptImporter {
    /// Files over this size are refused before they are read.
    static let maximumFileBytes = 100 * 1024 * 1024
    /// A PDF's page text over this many bytes stops the read early (twice the cap: the paragraphs come out a little shorter than the pages).
    private static let maximumPDFBytes = 2 * ScriptLimits.maximumTextBytes

    /// The one serial queue file imports run on, so PDFKit and the document readers are never used by two imports at once and an
    /// import never runs on the main thread (Perch's event tap shares the main run loop, so a slow import there would stall the mouse
    /// and keyboard system-wide). Callers on the main thread use `importFile(_:completion:)`.
    static let queue = DispatchQueue(label: "au.trackballremapper.teleprompter.import", qos: .userInitiated)

    /// Imports on `queue` and calls `completion` on the main thread.
    static func importFile(_ url: URL, completion: @escaping (Result<(title: String, raw: String), Error>) -> Void) {
        queue.async {
            let result = Result { try importFile(url) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Reads the file now, on the calling thread. Call it from `queue` (or any background thread), never from the main thread.
    static func importFile(_ url: URL) throws -> (title: String, raw: String) {
        let format = ImportFormat.detect(pathExtension: url.pathExtension)
        if format == .pages { throw ImportError.pages }

        let file = url.resolvingSymlinksInPath()
        let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isReadableKey])
        guard let values else { throw ImportError.protectedOrDamaged }
        let isDirectory = values.isDirectory ?? false
        // An rtfd is a folder (a package); everything else must be a plain readable file.
        if isDirectory != (format == .rtfd) { throw ImportError.protectedOrDamaged }
        if values.isReadable == false { throw ImportError.protectedOrDamaged }
        if !isDirectory {
            let size = values.fileSize ?? 0
            if size == 0 { throw ImportError.empty }
            if size > maximumFileBytes { throw ImportError.tooLarge }
        }

        let raw: String
        switch format {
        case .text: raw = try text(file)
        case .docx: raw = try docx(file)
        case .rtf: raw = try attributed(file, type: .rtf)
        case .rtfd: raw = try attributed(file, type: .rtfd)
        case .odt: raw = try attributed(file, type: .openDocument)
        case .pdf: raw = try pdf(file)
        case .pptx: raw = try pptx(file)
        case .html: raw = try html(file)
        case .pages: throw ImportError.pages
        }
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ImportError.empty }
        if ScriptLimits.problem(raw) != nil { throw ImportError.tooLong }
        return (ImportText.title(fromFilename: url.lastPathComponent), raw)
    }

    /// The text on the general pasteboard, or `nil` when there is none. Text over the cap throws `ImportError.tooLong`. The title is
    /// made from it off the main thread (by the service).
    static func clipboardText() throws -> String? {
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if ScriptLimits.problem(text) != nil { throw ImportError.tooLong }
        return text
    }

    // MARK: Formats

    private static func readData(_ file: URL) throws -> Data {
        do { return try Data(contentsOf: file, options: .mappedIfSafe) } catch { throw ImportError.protectedOrDamaged }
    }

    private static func text(_ file: URL) throws -> String {
        let data = try readData(file)
        if ImportText.looksBinary(data) { throw ImportError.protectedOrDamaged }
        guard let text = TextExtraction.decodeText(data) else { throw ImportError.empty }
        return text
    }

    /// A password-protected .docx is not a zip at all (it is an encrypted container), so it fails here as protected.
    private static func docx(_ file: URL) throws -> String {
        let parts = try ZipEntries.read(file, paths: ["word/document.xml"])
        guard let xml = parts["word/document.xml"] else { throw ImportError.protectedOrDamaged }
        return ImportText.join(TextExtraction.docxParagraphs(documentXML: xml))
    }

    private static func attributed(_ file: URL, type: NSAttributedString.DocumentType) throws -> String {
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: type]
        guard let string = try? NSAttributedString(url: file, options: options, documentAttributes: nil) else {
            throw ImportError.protectedOrDamaged
        }
        return ImportText.join(ImportText.paragraphs(fromLines: string.string))
    }

    private static func pdf(_ file: URL) throws -> String {
        guard let document = PDFDocument(url: file) else { throw ImportError.protectedOrDamaged }
        if document.isLocked, !document.unlock(withPassword: "") { throw ImportError.protectedOrDamaged }
        var pages: [String] = []
        var bytes = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let text = page.string ?? ""
            bytes += text.utf8.count
            if bytes > maximumPDFBytes { throw ImportError.tooLong }
            pages.append(text)
        }
        let paragraphs = ImportText.pdfParagraphs(pages: pages)
        if paragraphs.isEmpty { throw ImportError.noPDFText }
        return ImportText.join(paragraphs)
    }

    /// Slides with notes become "# Slide N" sections, in slide order. A deck with no speaker notes at all reads as empty.
    private static func pptx(_ file: URL) throws -> String {
        let presentationPath = "ppt/presentation.xml"
        let presentationRelsPath = "ppt/_rels/presentation.xml.rels"
        // One listing of the whole `ppt/` folder, then one read of everything needed (zip-root-relative names, as `pptxNotes` expects).
        let names = try ZipEntries.list(file, prefix: "ppt/")
        let notePaths = names.filter { $0.hasPrefix("ppt/notesSlides/") && $0.hasSuffix(".xml") }
        let relPaths = names.filter { $0.hasPrefix("ppt/slides/_rels/") && $0.hasSuffix(".rels") }
        let parts = try ZipEntries.read(file, paths: [presentationPath, presentationRelsPath] + notePaths + relPaths + names.filter { $0.hasPrefix("ppt/slides/") && $0.hasSuffix(".xml") })
        guard let presentation = parts[presentationPath], let rels = parts[presentationRelsPath] else { throw ImportError.protectedOrDamaged }
        func subset(_ paths: [String]) -> [String: Data] {
            var out: [String: Data] = [:]
            for path in paths { if let data = parts[path] { out[path] = data } }      // a name can be listed twice in a zip
            return out
        }
        let slides = TextExtraction.pptxNotes(presentationXML: presentation, presentationRels: rels,
                                              notesByPath: subset(notePaths), slideRelsByPath: subset(relPaths),
                                              slidesByPath: subset(names.filter { $0.hasPrefix("ppt/slides/") && $0.hasSuffix(".xml") }))
        return ImportAssembler.raw(fromSlides: slides)
    }

    /// A deck page gives its speaker notes, one section per slide, and nothing else (session-deck `data-notes`, reveal.js `<aside class="notes">`,
    /// `speaker-notes` classes and `data-speaker-notes` attributes, a `notes` key in a script: see `TextExtraction.deckNotes`). A page with
    /// no notes in any of those gives its visible text.
    private static func html(_ file: URL) throws -> String {
        let data = try readData(file)
        if ImportText.looksBinary(data) { throw ImportError.protectedOrDamaged }
        guard let page = TextExtraction.decodeText(data) else { throw ImportError.empty }
        let slides = TextExtraction.deckNotes(html: page)
        if !slides.isEmpty { return ImportAssembler.raw(fromSlides: slides) }
        if page.utf8.count > ImportText.maximumHTMLTextBytes { throw ImportError.tooLarge }      // a long page that is not a deck
        return ImportText.stripTags(page)
    }
}
