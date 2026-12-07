import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterExtractionTests {
    // MARK: Fixtures

    private func fixtureURL(_ relative: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/teleprompter")
            .appendingPathComponent(relative)
    }

    private func fixtureData(_ relative: String) throws -> Data {
        try Data(contentsOf: fixtureURL(relative))
    }

    private func data(_ s: String) -> Data { Data(s.utf8) }

    /// The slide-notes fixture laid out the way Task 9 will hand it over: full zip-root paths as keys.
    private struct PptxParts {
        var presentation: Data
        var presentationRels: Data
        var notesByPath: [String: Data]
        var slideRelsByPath: [String: Data]
    }

    private func pptxParts() throws -> PptxParts {
        let dir = "slide-notes"
        var notes: [String: Data] = [:]
        var rels: [String: Data] = [:]
        for n in [1, 3, 4, 5] {
            notes["ppt/notesSlides/notesSlide\(n).xml"] = try fixtureData("\(dir)/notesSlide\(n).xml")
        }
        for n in 1...5 {
            rels["ppt/slides/_rels/slide\(n).xml.rels"] = try fixtureData("\(dir)/slide\(n).xml.rels")
        }
        return PptxParts(
            presentation: try fixtureData("\(dir)/presentation.xml"),
            presentationRels: try fixtureData("\(dir)/presentation.xml.rels"),
            notesByPath: notes,
            slideRelsByPath: rels
        )
    }

    private func pptxNotes(_ p: PptxParts) -> [(slide: Int, notes: String)] {
        TextExtraction.pptxNotes(
            presentationXML: p.presentation,
            presentationRels: p.presentationRels,
            notesByPath: p.notesByPath,
            slideRelsByPath: p.slideRelsByPath
        )
    }

    private func pairs(_ r: [(slide: Int, notes: String)]) -> [String] {
        r.map { "\($0.slide)|\($0.notes)" }
    }

    // MARK: Word

    @Test func docxParagraphsInOrder() throws {
        let paragraphs = TextExtraction.docxParagraphs(documentXML: try fixtureData("document.xml"))
        #expect(paragraphs == [
            "Good morning everyone.",
            "First line of the story\nsecond line of the story.",
            "Thanks for coming.",
        ])
    }

    @Test func docxIgnoresDeletedTextAndAlternateContentFallback() {
        let xml = """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
        xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"><w:body>
        <w:p><w:r><w:t>Kept</w:t></w:r><w:del><w:r><w:delText>Removed</w:delText></w:r></w:del></w:p>
        <w:p><mc:AlternateContent><mc:Choice><w:r><w:t>Box</w:t></w:r></mc:Choice>\
        <mc:Fallback><w:r><w:t>Box</w:t></w:r></mc:Fallback></mc:AlternateContent></w:p>
        </w:body></w:document>
        """
        #expect(TextExtraction.docxParagraphs(documentXML: data(xml)) == ["Kept", "Box"])
    }

    @Test func docxCorruptOrEmptyDataGivesNoParagraphs() {
        #expect(TextExtraction.docxParagraphs(documentXML: Data()) == [])
        #expect(TextExtraction.docxParagraphs(documentXML: data("this is not xml at all")) == [])
        #expect(TextExtraction.docxParagraphs(documentXML: data("<w:document><w:body><w:p><w:r><w:t>cut off")) == [])
        #expect(TextExtraction.docxParagraphs(documentXML: Data([0xFF, 0x00, 0xFE, 0x13, 0x80])) == [])
    }

    // MARK: PowerPoint

    @Test func pptxNotesFollowSlideOrderNotFileOrder() throws {
        let r = pptxNotes(try pptxParts())
        // presentation.xml orders the slides as slide3, slide1, slide4, slide2, slide5.
        #expect(r.first?.slide == 1)
        #expect(r.first?.notes == "Open with the story about the lighthouse.\nThen pause\nand ask the room.")
        #expect(r.count >= 2)
        #expect(r[1].slide == 2)
        #expect(r[1].notes == "Welcome everyone. Take a breath before you start.")
    }

    @Test func pptxSkipsSlidesWithoutNotes() throws {
        let r = pptxNotes(try pptxParts())
        // slide2 has no notes slide, slide4's notes body is only whitespace; numbering still counts them.
        #expect(pairs(r) == [
            "1|Open with the story about the lighthouse.\nThen pause\nand ask the room.",
            "2|Welcome everyone. Take a breath before you start.",
            "5|Close on the call to action & thank them.",
        ])
    }

    @Test func pptxExcludesSlideNumberAndImagePlaceholders() throws {
        let joined = pptxNotes(try pptxParts()).map(\.notes).joined(separator: "\n")
        #expect(!joined.contains("{B2C1A4D0"))
        for n in ["3", "4", "5"] { #expect(!joined.split(separator: "\n").contains(Substring(n))) }
    }

    @Test func pptxMissingPartsAreSkippedNotFatal() throws {
        var p = try pptxParts()
        p.notesByPath.removeValue(forKey: "ppt/notesSlides/notesSlide3.xml")
        p.slideRelsByPath.removeValue(forKey: "ppt/slides/_rels/slide1.xml.rels")
        #expect(pairs(pptxNotes(p)) == ["5|Close on the call to action & thank them."])
    }

    @Test func pptxCorruptOrEmptyDataGivesNoNotes() throws {
        let p = try pptxParts()
        #expect(TextExtraction.pptxNotes(presentationXML: Data(), presentationRels: Data(), notesByPath: [:], slideRelsByPath: [:]).isEmpty)
        #expect(TextExtraction.pptxNotes(presentationXML: data("garbage"), presentationRels: data("garbage"),
                                         notesByPath: p.notesByPath, slideRelsByPath: p.slideRelsByPath).isEmpty)
        #expect(TextExtraction.pptxNotes(presentationXML: p.presentation, presentationRels: Data([0xFF, 0xFE]),
                                         notesByPath: p.notesByPath, slideRelsByPath: p.slideRelsByPath).isEmpty)
        // Corrupt notes part: that slide is dropped, others survive.
        var broken = p
        broken.notesByPath["ppt/notesSlides/notesSlide1.xml"] = data("<p:notes><p:sp><oops")
        #expect(pairs(pptxNotes(broken)).map { $0.prefix(1) } == ["1", "5"])
    }

    // MARK: Deck HTML

    @Test func deckNotesFromRealDeck() throws {
        let html = try String(contentsOf: fixtureURL("deck.html"), encoding: .utf8)
        let r = TextExtraction.deckNotes(html: html)
        // Slide numbers are positions among the deck's slide sections, as the deck's own notes panel counts them.
        #expect(pairs(r) == [
            "1|Hold on this slide until the room settles.",
            "2|Good morning, everyone.\n\nToday we keep the light on. It's \"simple\", but it isn't easy & it never was.",
            "5|Single quoted attribute: the \"story\" of the Fastnet rock. 5 < 6 > 4.",
            "6|Trim the wick.\nCheck the oil.\nPolish the lens.",
        ])
    }

    @Test func deckIgnoresCommentsAndScripts() throws {
        let html = try String(contentsOf: fixtureURL("deck.html"), encoding: .utf8)
        let joined = TextExtraction.deckNotes(html: html).map(\.notes).joined()
        #expect(!joined.contains("Commented out"))
        #expect(!joined.contains("Inside a script"))
    }

    @Test func deckWithoutSlidesOrNotesGivesNothing() {
        #expect(TextExtraction.deckNotes(html: "").isEmpty)
        #expect(TextExtraction.deckNotes(html: "<html><body><p>Just a page</p></body></html>").isEmpty)
        #expect(TextExtraction.deckNotes(html: "<section class=\"slide\"><p>No notes</p></section>").isEmpty)
        // Truncated tag and a non-slide section never crash.
        #expect(TextExtraction.deckNotes(html: "<section class=\"slide\" data-notes=\"cut off").isEmpty)
        #expect(TextExtraction.deckNotes(html: "<section class=\"hero\" data-notes=\"not a slide\"></section>").isEmpty)
    }

    @Test func deckDecodesNumericEntities() {
        let r = TextExtraction.deckNotes(html: "<section class=\"slide\" data-notes=\"A&#10;B&#x41;&#39;&nbsp;C &amp;quot;\"></section>")
        #expect(pairs(r) == ["1|A\nBA' C &quot;"])
    }

    // MARK: Text decoding

    @Test func decodeTextHandlesBomAndLatin1() {
        #expect(TextExtraction.decodeText(Data([0xE9])) == "é")
        #expect(TextExtraction.decodeText(Data("héllo".utf8)) == "héllo")
        // UTF-8 with BOM: BOM is dropped.
        #expect(TextExtraction.decodeText(Data([0xEF, 0xBB, 0xBF]) + Data("hi".utf8)) == "hi")
        // UTF-16 little and big endian with BOM.
        #expect(TextExtraction.decodeText(Data([0xFF, 0xFE, 0x68, 0x00, 0xE9, 0x00])) == "hé")
        #expect(TextExtraction.decodeText(Data([0xFE, 0xFF, 0x00, 0x68, 0x00, 0xE9])) == "hé")
        // Windows-1252 specifics: curly quotes and euro sign.
        #expect(TextExtraction.decodeText(Data([0x93, 0x68, 0x69, 0x94, 0x80])) == "\u{201C}hi\u{201D}\u{20AC}")
        // Bytes undefined in Windows-1252 still decode to something rather than nil.
        #expect(TextExtraction.decodeText(Data([0x41, 0x81, 0x42])) != nil)
        // Odd-length UTF-16 (truncated) does not give up.
        #expect(TextExtraction.decodeText(Data([0xFF, 0xFE, 0x68, 0x00, 0x69])) != nil)
    }

    @Test func emptyDataGivesNil() {
        #expect(TextExtraction.decodeText(Data()) == nil)
    }

    // MARK: Assembler

    @Test func assemblerMakesSlideHeadings() {
        let raw = ImportAssembler.raw(fromSlides: [(slide: 2, notes: "First notes."), (slide: 5, notes: "Second\nnotes.")])
        #expect(raw == "# Slide 2\n\nFirst notes.\n\n# Slide 5\n\nSecond\nnotes.")
        #expect(ImportAssembler.raw(fromSlides: []) == "")
    }

    @Test func assemblerOutputBecomesCleanerSections() {
        let raw = ImportAssembler.raw(fromSlides: [(slide: 1, notes: "Hello there."), (slide: 3, notes: "Goodbye now.")])
        let blocks = ScriptCleaner.clean(raw, options: CleanerOptions()).blocks
        #expect(blocks == [
            .heading(level: 1, text: "Slide 1"),
            .spoken(text: "Hello there."),
            .heading(level: 1, text: "Slide 3"),
            .spoken(text: "Goodbye now."),
        ])
    }
}
