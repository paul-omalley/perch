import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterImportSupportTests {

    // MARK: Format detection

    @Test func formatsByExtension() {
        #expect(ImportFormat.detect(pathExtension: "txt") == .text)
        #expect(ImportFormat.detect(pathExtension: "MD") == .text)
        #expect(ImportFormat.detect(pathExtension: "markdown") == .text)
        #expect(ImportFormat.detect(pathExtension: "docx") == .docx)
        #expect(ImportFormat.detect(pathExtension: "DOCX") == .docx)
        #expect(ImportFormat.detect(pathExtension: "rtf") == .rtf)
        #expect(ImportFormat.detect(pathExtension: "rtfd") == .rtfd)
        #expect(ImportFormat.detect(pathExtension: "odt") == .odt)
        #expect(ImportFormat.detect(pathExtension: "pdf") == .pdf)
        #expect(ImportFormat.detect(pathExtension: "pptx") == .pptx)
        #expect(ImportFormat.detect(pathExtension: "html") == .html)
        #expect(ImportFormat.detect(pathExtension: "htm") == .html)
        #expect(ImportFormat.detect(pathExtension: "pages") == .pages)
        #expect(ImportFormat.detect(pathExtension: " Pages ") == .pages)
    }

    @Test func unknownOrMissingExtensionIsTriedAsText() {
        #expect(ImportFormat.detect(pathExtension: "") == .text)
        #expect(ImportFormat.detect(pathExtension: "script") == .text)
        #expect(ImportFormat.detect(pathExtension: "doc") == .text)
    }

    // MARK: Error messages

    @Test func errorMessagesAreExact() {
        #expect(ImportError.empty.errorDescription == "That file is empty")
        #expect(ImportError.noPDFText.errorDescription == "This PDF has no text I can read (scanned pages are not supported)")
        #expect(ImportError.protectedOrDamaged.errorDescription == "That file is protected or damaged")
        #expect(ImportError.tooLarge.errorDescription == "That file is too large")
        #expect(ImportError.pages.errorDescription == "Pages files are not supported: export to Word or PDF")
        #expect(ImportError.empty.localizedDescription == "That file is empty")
    }

    @Test func noMessageHasAnEmDash() {
        for e in [ImportError.empty, .noPDFText, .protectedOrDamaged, .tooLarge, .pages] {
            #expect(!(e.errorDescription ?? "").contains("\u{2014}"))
        }
    }

    // MARK: Paragraphs

    @Test func paragraphsAreJoinedWithABlankLine() {
        #expect(ImportText.join(["One.", "Two.", "Three."]) == "One.\n\nTwo.\n\nThree.")
    }

    @Test func joiningTrimsAndDropsBlankParagraphs() {
        #expect(ImportText.join(["  One. ", "", "   ", "\n", "Two."]) == "One.\n\nTwo.")
        #expect(ImportText.join([]) == "")
        #expect(ImportText.join(["", " "]) == "")
    }

    @Test func linesBecomeParagraphsOnAnyNewline() {
        let text = "One.\nTwo.\r\nThree.\rFour.\u{2028}Five.\u{2029}Six."
        #expect(ImportText.paragraphs(fromLines: text) == ["One.", "Two.", "Three.", "Four.", "Five.", "Six."])
    }

    @Test func linesDropBlanksAndAttachmentCharacters() {
        #expect(ImportText.paragraphs(fromLines: "One.\n\n  \n\u{FFFC}\nTwo.\u{FFFC}") == ["One.", "Two."])
        #expect(ImportText.paragraphs(fromLines: "") == [])
    }

    // MARK: PDF paragraphs

    @Test func pdfBlankLinesSeparateParagraphsAndWrappedLinesJoin() {
        let page = "The first line of the opening\nparagraph wraps here.\n\nSecond paragraph."
        #expect(ImportText.pdfParagraphs(pages: [page]) == [
            "The first line of the opening paragraph wraps here.",
            "Second paragraph.",
        ])
    }

    @Test func pdfShortLineEndingInAFullStopEndsTheParagraph() {
        // The long lines wrap; "Short end." is a paragraph's last line, so the next line starts a new paragraph.
        let page = """
        This is a long line of text that fills the whole measure of the page nicely
        and carries on over a second line of the same length as the first one here
        Short end.
        A new paragraph begins on the very next line and also runs the full width
        of the page before it finishes.
        """
        let result = ImportText.pdfParagraphs(pages: [page])
        #expect(result.count == 2)
        #expect(result[0].hasSuffix("Short end."))
        #expect(result[1].hasPrefix("A new paragraph"))
    }

    @Test func pdfBracketedDirectionIsItsOwnParagraph() {
        let page = "A full line of the script that runs the whole width of the page here and more\n[pause]\nThe next full line of the script that also runs the whole width of the page"
        #expect(ImportText.pdfParagraphs(pages: [page]) == [
            "A full line of the script that runs the whole width of the page here and more",
            "[pause]",
            "The next full line of the script that also runs the whole width of the page",
        ])
    }

    @Test func pdfPagesAreSeparateParagraphsAndEmptyPagesAreSkipped() {
        #expect(ImportText.pdfParagraphs(pages: ["Page one.", "", "   ", "Page two."]) == ["Page one.", "Page two."])
        #expect(ImportText.pdfParagraphs(pages: []) == [])
        #expect(ImportText.pdfParagraphs(pages: ["", " \n "]) == [])
    }

    // MARK: HTML fallback

    @Test func stripTagsKeepsBlocksAsParagraphs() {
        let html = "<html><head><title>T</title><style>p{color:red}</style></head><body><h1>Heading</h1><p>First <b>bold</b> para.</p><p>Second&nbsp;para &amp; more.</p><script>var x = '<p>no</p>';</script><!-- hidden --><ul><li>One</li><li>Two</li></ul></body></html>"
        let text = ImportText.stripTags(html)
        let paragraphs = text.components(separatedBy: "\n\n")
        #expect(paragraphs.contains("Heading"))
        #expect(paragraphs.contains("First bold para."))
        #expect(paragraphs.contains("Second para & more."))
        #expect(paragraphs.contains("One"))
        #expect(paragraphs.contains("Two"))
        #expect(!text.contains("var x"))
        #expect(!text.contains("color:red"))
        #expect(!text.contains("hidden"))
        #expect(!text.contains("<"))
    }

    @Test func stripTagsBreaksOnBr() {
        #expect(ImportText.stripTags("<p>Line one<br>Line two<br/>Line three</p>") == "Line one\n\nLine two\n\nLine three")
    }

    @Test func stripTagsOnPlainTextOrEmptyIsHarmless() {
        #expect(ImportText.stripTags("") == "")
        #expect(ImportText.stripTags("Just words.") == "Just words.")
        #expect(ImportText.stripTags("1 < 2 and 3 > 2") == "1 < 2 and 3 > 2")
    }

    // MARK: Titles

    @Test func titleFromFilenameDropsTheExtension() {
        #expect(ImportText.title(fromFilename: "Keynote script.docx") == "Keynote script")
        #expect(ImportText.title(fromFilename: "notes.v2.md") == "notes.v2")
        #expect(ImportText.title(fromFilename: ".txt") == "Untitled script")
        #expect(ImportText.title(fromFilename: "") == "Untitled script")
        #expect(ImportText.title(fromFilename: "   .md") == "Untitled script")
    }

    @Test func titleFromPastedTextIsTheFirstLine() {
        #expect(ImportText.title(fromText: "\n\n# Opening remarks\n\nHello") == "Opening remarks")
        #expect(ImportText.title(fromText: "Good morning everyone. Welcome.") == "Good morning everyone. Welcome.")
        #expect(ImportText.title(fromText: "   \n  ") == "Pasted script")
        let long = String(repeating: "word ", count: 40)
        let title = ImportText.title(fromText: long)
        #expect(title.count <= 61)
        #expect(title.hasSuffix("\u{2026}"))
    }

    // MARK: Binary detection

    @Test func nulBytesMeanBinary() {
        #expect(ImportText.looksBinary(Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x00, 0x01])))
        #expect(!ImportText.looksBinary(Data("plain text\nwith lines".utf8)))
        #expect(!ImportText.looksBinary(Data()))
    }

    @Test func utf16TextWithABOMIsNotBinary() {
        let utf16 = Data([0xFF, 0xFE]) + "Hi there".data(using: .utf16LittleEndian)!
        #expect(!ImportText.looksBinary(utf16))
        let utf16be = Data([0xFE, 0xFF]) + "Hi there".data(using: .utf16BigEndian)!
        #expect(!ImportText.looksBinary(utf16be))
    }

    // MARK: Zip entry paths

    @Test func safeEntryPaths() {
        #expect(ZipPathGuard.isSafe("word/document.xml"))
        #expect(ZipPathGuard.isSafe("ppt/slides/_rels/slide1.xml.rels"))
        #expect(ZipPathGuard.isSafe("ppt/notesSlides/notesSlide12.xml"))
    }

    @Test func unsafeEntryPaths() {
        #expect(!ZipPathGuard.isSafe(""))
        #expect(!ZipPathGuard.isSafe("/etc/passwd"))
        #expect(!ZipPathGuard.isSafe("../outside.xml"))
        #expect(!ZipPathGuard.isSafe("a/../b.xml"))
        #expect(!ZipPathGuard.isSafe("a/b/.."))
        #expect(!ZipPathGuard.isSafe("a..b/c.xml"))
        #expect(!ZipPathGuard.isSafe("a\\b.xml"))
        #expect(!ZipPathGuard.isSafe("a/b\nc.xml"))
        #expect(!ZipPathGuard.isSafe("a/b\u{0}c.xml"))
    }

    @Test func aLeadingDashIsNeverASafeEntryName() {
        #expect(!ZipPathGuard.isSafe("-d"))
        #expect(!ZipPathGuard.isSafe("-p"))
        #expect(!ZipPathGuard.isSafe("--help"))
        #expect(ZipPathGuard.isSafe("ppt/-dash.xml"))
    }

    @Test func escapingProtectsUnzipWildcards() {
        #expect(ZipPathGuard.escapedForUnzip("word/document.xml") == "word/document.xml")
        #expect(ZipPathGuard.escapedForUnzip("a[1]*?.xml") == "a\\[1\\]\\*\\?.xml")
    }

    // MARK: XML guard

    @Test func xmlWithADoctypeOrEntityIsRefused() {
        #expect(!XMLGuard.isSafe(Data("<?xml version=\"1.0\"?><!DOCTYPE lolz [<!ENTITY a \"x\">]><r>&a;</r>".utf8)))
        #expect(!XMLGuard.isSafe(Data("<?xml version=\"1.0\"?><!doctype r><r/>".utf8)))
        #expect(!XMLGuard.isSafe(Data("<r><!ENTITY a \"x\"></r>".utf8)))
        #expect(!XMLGuard.isSafe(Data("<!EnTiTy a \"x\">".utf8)))
    }

    @Test func plainXmlIsAccepted() {
        #expect(XMLGuard.isSafe(Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?><w:document xmlns:w=\"x\"><w:p><w:t>DOCTYPE is a word</w:t></w:p></w:document>".utf8)))
        #expect(XMLGuard.isSafe(Data()))
    }

    @Test func utf16XmlWithADoctypeIsRefused() {
        let xml = "<?xml version=\"1.0\"?><!DOCTYPE r><r/>"
        var data = Data([0xFF, 0xFE])
        data.append(xml.data(using: .utf16LittleEndian)!)
        #expect(!XMLGuard.isSafe(data))
        var be = Data([0xFE, 0xFF])
        be.append(xml.data(using: .utf16BigEndian)!)
        #expect(!XMLGuard.isSafe(be))
    }

    // MARK: HTML scanner: unclosed constructs and speed

    @Test func anUnclosedCommentIsPlainTextToTheEnd() {
        #expect(ImportText.stripTags("<p>Before</p><!-- never closed <b>text</b>") == "Before\n\n<!-- never closed text")
    }

    @Test func anUnclosedTagWithNoGreaterThanIsPlainText() {
        #expect(ImportText.stripTags("<p>One</p><a href=\"x\" and then words") == "One\n\n<a href=\"x\" and then words")
    }

    @Test func anUnclosedScriptDropsOnlyItsOpeningTag() {
        #expect(ImportText.stripTags("<p>One</p><script>var a = 1;") == "One\n\nvar a = 1;")
    }

    @Test func aDeclarationAndClosedConstructsAreRemoved() {
        let html = "<!DOCTYPE html><html><head><TITLE>Name</TITLE><Style>x{}</Style></head><body><P>Hi</P><SCRIPT type=\"x\">1</SCRIPT></body></html>"
        #expect(ImportText.stripTags(html) == "Hi")
    }

    @Test func adversarialInputsFinishQuickly() {
        let pieces = ["<!-- ", "<script ", "<a ", "<title", "<style ", "</", "<!", "<p ", "&", "<scr", "<!-", "<![CDATA[", "<script>", "<title>"]
        for piece in pieces {
            let html = String(repeating: piece, count: 1_000_000 / piece.count)
            let start = Date()
            let text = ImportText.stripTags(html)
            let seconds = Date().timeIntervalSince(start)
            #expect(seconds < 2.0, "\(piece.debugDescription) took \(seconds) s")
            #expect(!text.isEmpty || piece.hasPrefix("<script>") || piece.hasPrefix("<title>"))
        }
    }

    @Test func adversarialMixedBlocksFinishQuickly() {
        let html = String(repeating: "<p>word <b>bold</b> &amp; <i>it</i></p>\n<!-- c --><script>x</script>", count: 20_000)
        let start = Date()
        let text = ImportText.stripTags(html)
        #expect(Date().timeIntervalSince(start) < 2.0)
        #expect(text.hasPrefix("word bold & it"))
    }

    @Test func theHTMLTextCapIsAFewMegabytes() {
        #expect(ImportText.maximumHTMLTextBytes >= 1_000_000)
        #expect(ImportText.maximumHTMLTextBytes <= 10_000_000)
    }
}
