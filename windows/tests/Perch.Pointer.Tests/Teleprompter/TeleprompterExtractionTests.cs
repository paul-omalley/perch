using System.Text;
using Perch.Pointer.Core.Teleprompter;
using Xunit;
using static Perch.Pointer.Tests.Teleprompter.T;

namespace Perch.Pointer.Tests.Teleprompter;

// A port of the Mac's TeleprompterExtractionTests.swift and TeleprompterDeckScriptMapTests.swift.
public class TeleprompterExtractionTests
{
    private static byte[] Data(string s) => Encoding.UTF8.GetBytes(s);

    private sealed class PptxParts
    {
        public byte[] Presentation = Array.Empty<byte>(), PresentationRels = Array.Empty<byte>();
        public Dictionary<string, byte[]> Notes = new(), Rels = new();
    }

    private static PptxParts Parts()
    {
        var p = new PptxParts { Presentation = FixtureBytes("slide-notes/presentation.xml"), PresentationRels = FixtureBytes("slide-notes/presentation.xml.rels") };
        foreach (var n in new[] { 1, 3, 4, 5 }) p.Notes[$"ppt/notesSlides/notesSlide{n}.xml"] = FixtureBytes($"slide-notes/notesSlide{n}.xml");
        for (var n = 1; n <= 5; n++) p.Rels[$"ppt/slides/_rels/slide{n}.xml.rels"] = FixtureBytes($"slide-notes/slide{n}.xml.rels");
        return p;
    }

    private static List<(int Slide, string Notes)> Notes(PptxParts p) => TextExtraction.PptxNotes(p.Presentation, p.PresentationRels, p.Notes, p.Rels);
    private static List<string> Pairs(IEnumerable<(int Slide, string Notes)> r) => r.Select(x => $"{x.Slide}|{x.Notes}").ToList();

    [Fact]
    public void DocxParagraphsInOrder() =>
        Assert.Equal(new[] { "Good morning everyone.", "First line of the story\nsecond line of the story.", "Thanks for coming." }, TextExtraction.DocxParagraphs(FixtureBytes("document.xml")));

    [Fact]
    public void DocxIgnoresDeletedTextAndAlternateContentFallback()
    {
        var xml = "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"><w:body>\n"
            + "<w:p><w:r><w:t>Kept</w:t></w:r><w:del><w:r><w:delText>Removed</w:delText></w:r></w:del></w:p>\n"
            + "<w:p><mc:AlternateContent><mc:Choice><w:r><w:t>Box</w:t></w:r></mc:Choice><mc:Fallback><w:r><w:t>Box</w:t></w:r></mc:Fallback></mc:AlternateContent></w:p>\n"
            + "</w:body></w:document>";
        Assert.Equal(new[] { "Kept", "Box" }, TextExtraction.DocxParagraphs(Data(xml)));
    }

    [Fact]
    public void DocxCorruptOrEmptyDataGivesNoParagraphs()
    {
        Assert.Empty(TextExtraction.DocxParagraphs(Array.Empty<byte>()));
        Assert.Empty(TextExtraction.DocxParagraphs(Data("this is not xml at all")));
        Assert.Empty(TextExtraction.DocxParagraphs(Data("<w:document><w:body><w:p><w:r><w:t>cut off")));
        Assert.Empty(TextExtraction.DocxParagraphs(new byte[] { 0xFF, 0x00, 0xFE, 0x13, 0x80 }));
    }

    [Fact]
    public void PptxNotesFollowSlideOrderAndSkipSlidesWithoutNotes()
    {
        var r = Notes(Parts());
        Assert.Equal(new[]
        {
            "1|Open with the story about the lighthouse.\nThen pause\nand ask the room.",
            "2|Welcome everyone. Take a breath before you start.",
            "5|Close on the call to action & thank them.",
        }, Pairs(r));
        var joined = string.Join("\n", r.Select(x => x.Notes));
        Assert.DoesNotContain("{B2C1A4D0", joined);
        foreach (var n in new[] { "3", "4", "5" }) Assert.DoesNotContain(n, joined.Split('\n'));
    }

    [Fact]
    public void PptxMissingPartsAreSkippedNotFatal()
    {
        var p = Parts();
        p.Notes.Remove("ppt/notesSlides/notesSlide3.xml");
        p.Rels.Remove("ppt/slides/_rels/slide1.xml.rels");
        Assert.Equal(new[] { "5|Close on the call to action & thank them." }, Pairs(Notes(p)));
    }

    [Fact]
    public void PptxCorruptOrEmptyDataGivesNoNotes()
    {
        var p = Parts();
        Assert.Empty(TextExtraction.PptxNotes(Array.Empty<byte>(), Array.Empty<byte>(), new Dictionary<string, byte[]>(), new Dictionary<string, byte[]>()));
        Assert.Empty(TextExtraction.PptxNotes(Data("garbage"), Data("garbage"), p.Notes, p.Rels));
        Assert.Empty(TextExtraction.PptxNotes(p.Presentation, new byte[] { 0xFF, 0xFE }, p.Notes, p.Rels));
        p.Notes["ppt/notesSlides/notesSlide1.xml"] = Data("<p:notes><p:sp><oops");
        Assert.Equal(new[] { "1", "5" }, Pairs(Notes(p)).Select(x => x[..1]));
    }

    [Fact]
    public void DeckNotesFromRealDeck()
    {
        Assert.Equal(new[]
        {
            "1|Hold on this slide until the room settles.",
            "2|Good morning, everyone.\n\nToday we keep the light on. It's \"simple\", but it isn't easy & it never was.",
            "5|Single quoted attribute: the \"story\" of the Fastnet rock. 5 < 6 > 4.",
            "6|Trim the wick.\nCheck the oil.\nPolish the lens.",
        }, Pairs(TextExtraction.DeckNotes(Fixture("deck.html"))));
        var joined = string.Concat(TextExtraction.DeckNotes(Fixture("deck.html")).Select(x => x.Notes));
        Assert.DoesNotContain("Commented out", joined);
        Assert.DoesNotContain("Inside a script", joined);
    }

    [Fact]
    public void DeckWithoutSlidesOrNotesGivesNothing()
    {
        Assert.Empty(TextExtraction.DeckNotes(""));
        Assert.Empty(TextExtraction.DeckNotes("<html><body><p>Just a page</p></body></html>"));
        Assert.Empty(TextExtraction.DeckNotes("<section class=\"slide\"><p>No notes</p></section>"));
        Assert.Empty(TextExtraction.DeckNotes("<section class=\"slide\" data-notes=\"cut off"));
        Assert.Empty(TextExtraction.DeckNotes("<section class=\"hero\" data-notes=\"not a slide\"></section>"));
    }

    [Fact]
    public void DeckDecodesNumericEntities() =>
        Assert.Equal(new[] { "1|A\nBA' C &quot;" }, Pairs(TextExtraction.DeckNotes("<section class=\"slide\" data-notes=\"A&#10;B&#x41;&#39;&nbsp;C &amp;quot;\"></section>")));

    [Fact]
    public void DecodeTextHandlesBomAndLatin1()
    {
        Assert.Equal("é", TextExtraction.DecodeText(new byte[] { 0xE9 }));
        Assert.Equal("héllo", TextExtraction.DecodeText(Data("héllo")));
        Assert.Equal("hi", TextExtraction.DecodeText(new byte[] { 0xEF, 0xBB, 0xBF, (byte)'h', (byte)'i' }));
        Assert.Equal("hé", TextExtraction.DecodeText(new byte[] { 0xFF, 0xFE, 0x68, 0x00, 0xE9, 0x00 }));
        Assert.Equal("hé", TextExtraction.DecodeText(new byte[] { 0xFE, 0xFF, 0x00, 0x68, 0x00, 0xE9 }));
        Assert.Equal("\u201Chi\u201D\u20AC", TextExtraction.DecodeText(new byte[] { 0x93, 0x68, 0x69, 0x94, 0x80 }));
        Assert.NotNull(TextExtraction.DecodeText(new byte[] { 0x41, 0x81, 0x42 }));
        Assert.NotNull(TextExtraction.DecodeText(new byte[] { 0xFF, 0xFE, 0x68, 0x00, 0x69 }));
        Assert.Null(TextExtraction.DecodeText(Array.Empty<byte>()));
    }

    [Fact]
    public void AssemblerMakesSlideHeadingsThatBecomeSections()
    {
        Assert.Equal("# Slide 2\n\nFirst notes.\n\n# Slide 5\n\nSecond\nnotes.", ImportAssembler.Raw(new[] { (2, "First notes."), (5, "Second\nnotes.") }));
        Assert.Equal("", ImportAssembler.Raw(Array.Empty<(int, string)>()));
        Assert.Equal(new[] { H(1, "Slide 1"), S("Hello there."), H(1, "Slide 3"), S("Goodbye now.") },
            ScriptCleaner.Clean(ImportAssembler.Raw(new[] { (1, "Hello there."), (3, "Goodbye now.") }), new CleanerOptions()).Blocks);
    }

    // ---- talk tracks keyed by slide number

    private const string PanelDeck = """
        <html><body>
        <section class="slide"><h1>Account intelligence you can trust</h1><p>Slide text that must not come back</p></section>
        <script>
        /* Speaker notes pane (N key): quick cues. The full talk track lives in script.js. */
        const NOTES = {
        0: ['Opening hold: logo only'],
        1: [
          'Straight in, no warm-up',
          'The one idea: <b>trust</b>. I\'ll call out GA',
          '~40 sec'
        ],
        };
        </script>
        <script>
        /* Full talk track (P key). */
        const SCRIPT = {
        0: `[Opening hold. Nothing to say here. Click once and the title slide animates in.]`,
        1: `Thanks, everyone. I'll jump straight in.

        The title is "Account intelligence you can trust".`,

        2: `So here's how I'm thinking about the time.\n\nAbout twenty minutes on the build.`,
        23: `To wrap up, any questions?`
        };
        </script></body></html>
        """;

    private static List<string> DeckPairs(string html) => Pairs(TextExtraction.DeckNotes(html));

    [Fact]
    public void TalkTrackIsKeyedBySlideNumberAndNotesCuesAreIgnored() => Assert.Equal(new[]
    {
        "1|Thanks, everyone. I'll jump straight in.\n\nThe title is \"Account intelligence you can trust\".",
        "2|So here's how I'm thinking about the time.\n\nAbout twenty minutes on the build.",
        "23|To wrap up, any questions?",
    }, DeckPairs(PanelDeck));

    [Fact]
    public void ABracketedHoldInstructionHasNothingToSay() =>
        Assert.Equal(new[] { "1|Hello [PAUSE] there." }, DeckPairs("<script>const SCRIPT = { 0: `[Opening hold. Nothing to say here.]`, 1: `Hello [PAUSE] there.` }</script>"));

    [Fact]
    public void ANotesMapAloneStillBeatsSlideTextButOtherFormatsOutrankIt()
    {
        Assert.Equal(new[] { "1|First cue\n\nSecond cue", "2|Only cue" }, DeckPairs("<section><h1>Heading</h1></section><script>const NOTES = { 1: ['First cue', 'Second cue'], 2: ['Only cue'] };</script>"));
        Assert.Equal(new[] { "1|Real note" }, DeckPairs("<aside class=\"notes\">Real note</aside><script>const NOTES = { 1: ['a cue'] }</script>"));
    }

    [Fact]
    public void NameMatchingIsByDeclarationAndWholeWord()
    {
        var html = "<script>\nSCRIPT = { 1: `assigned without a declaration` };\nconst SCRIPTS = { 1: `longer name` };\nconst x = window.SCRIPT[1];\nif (SCRIPT == { 1: `compared` }) {}\nlet TALKTRACK = ['not an object'];\n</script>";
        Assert.Empty(DeckPairs(html));
        Assert.Equal(new[] { "3|on window" }, DeckPairs("<script>window.SCRIPT = { 3: 'on window' }</script>"));
        Assert.Equal(new[] { "4|quoted key" }, DeckPairs("<script>var script = { '4': \"quoted key\" }</script>"));
    }

    [Fact]
    public void TemplatesWithPlaceholdersAndNonLiteralsAreSkippedAndTheObjectStopsAtThem() =>
        Assert.Equal(new[] { "1|fine", "3|also fine" }, DeckPairs("<script>const SCRIPT = { 1: `fine`, 2: `has ${name} in it`, 3: 'also fine', 4: someVariable, 5: 'never read' }</script>"));

    [Fact]
    public void ATalkTrackInsideACommentOrStringIsNotRead() =>
        Assert.Empty(DeckPairs("<script>// const SCRIPT = { 1: 'commented out' }\n/* const SCRIPT = { 2: 'blocked' } */ const s = \"x\";</script>"));

    [Fact]
    public void BrokenObjectsGiveWhatWasReadAndNeverHang()
    {
        Assert.Equal(new[] { "1|kept" }, DeckPairs("<script>const SCRIPT = { 1: `kept`, 2: `never closed"));
        Assert.Empty(DeckPairs("<script>const SCRIPT = { 1: 'a' + 'b', 2: 'c' }</script>"));
        Assert.Empty(DeckPairs("<script>const SCRIPT = {"));
        Assert.Empty(DeckPairs("<script>const SCRIPT = { 1:"));
        DeckPairs("<script>" + string.Concat(Enumerable.Repeat("const SCRIPT = { 1: `x", 200_000)));
    }

    [Fact]
    public void ImportAssemblerHeadsEachSlideWithItsKey()
    {
        var raw = ImportAssembler.Raw(TextExtraction.DeckNotes(PanelDeck));
        Assert.StartsWith("# Slide 1\n\nThanks, everyone.", raw);
        Assert.Contains("# Slide 23\n\nTo wrap up", raw);
        Assert.DoesNotContain("Slide text that must not come back", raw);
        Assert.DoesNotContain("Opening hold", raw);
    }
}
