import Testing
import Foundation
@testable import RemapperCore

/// `TextExtraction.deckNotes(html:)` on the deck shapes Paul actually builds: only the speaker notes come back, never the slide text.
@Suite struct TeleprompterDeckNotesTests {
    private func pairs(_ r: [(slide: Int, notes: String)]) -> [String] {
        r.map { "\($0.slide)|\($0.notes)" }
    }

    private func notes(_ html: String) -> [String] { pairs(TextExtraction.deckNotes(html: html)) }

    // MARK: Per-slide JS objects with template literals

    /// A trimmed copy of the shape of the Claude Team Enablement deck: slide HTML with no notes, then a SLIDES array.
    private let objectDeck = #"""
    <html><head><style>#notes{display:none}.notes-header{font-weight:700}</style></head><body>
    <div class="slide" id="s1"><h1>Cover slide heading</h1></div>
    <div class="slide" id="s2"><p>Second slide body text</p></div>
    <div class="slide" id="s3"><p>Third slide body text</p></div>
    <aside id="notes-panel"><div class="notes-header">Notes</div><div id="ntext"></div></aside>
    <script>
    const SLIDES = [
      { title: "Cover", notes: `Good afternoon, everyone.

    [PAUSE]

    Welcome to the session.`, layout: "title" },
      { title: "Agenda", notes: `Three things today.\n\n[PAUSE]\n\nFirst, the why.`, layout: "list" },
      { title: "Close", notes: `Thank you.`, layout: "end" },
    ];
    document.getElementById('ntext').textContent = 'The speaker notes I\'m reading to you right now.';
    </script></body></html>
    """#

    @Test func templateLiteralNotesGiveOneSlidePerObject() {
        #expect(notes(objectDeck) == [
            "1|Good afternoon, everyone.\n\n[PAUSE]\n\nWelcome to the session.",
            "2|Three things today.\n\n[PAUSE]\n\nFirst, the why.",
            "3|Thank you.",
        ])
    }

    @Test func slideTextNeverLeaksIntoDeckNotes() {
        let joined = TextExtraction.deckNotes(html: objectDeck).map(\.notes).joined()
        #expect(!joined.contains("Cover slide heading"))
        #expect(!joined.contains("Second slide body"))
        #expect(!joined.contains("speaker notes I"))
    }

    @Test func assemblerHoldsOnlyTheNoteText() {
        let raw = ImportAssembler.raw(fromSlides: TextExtraction.deckNotes(html: objectDeck))
        #expect(raw.hasPrefix("# Slide 1\n\nGood afternoon, everyone."))
        #expect(raw.contains("# Slide 3\n\nThank you."))
        #expect(!raw.contains("Cover slide heading"))
        #expect(!raw.contains("layout"))
        #expect(!raw.contains("Agenda"))
    }

    // MARK: Per-scene arrays of beats

    @Test func sceneArraysJoinBeatsWithABlankLine() {
        let html = #"""
        <script>
        const scene1 = { id: 'office', notes: [
          'Open on the dullest slide...<em>Before you start...</em> then wait.',
          '"Here is the agenda." Read it flat.',
          'It\'s a trap, don\'t rush.',
        ], other: 1 };
        const scene2 = { id: 'intro', notes: ['Only one beat'] };
        </script>
        """#
        #expect(notes(html) == [
            "1|Open on the dullest slide...Before you start... then wait.\n\n\"Here is the agenda.\" Read it flat.\n\nIt's a trap, don't rush.",
            "2|Only one beat",
        ])
    }

    @Test func engineCodeIsNotReadAsNotes() {
        let html = #"""
        <div id="notes" class="panel"></div>
        <script>
        const line = R.def.notes[R.bt];
        $('notes').classList.add('show');
        document.getElementById("notes").textContent = R.def.notes[R.bt] || '';
        const scene = { id: 'one', notes: ['Real beat one', 'Real beat two'] };
        </script>
        """#
        #expect(notes(html) == ["1|Real beat one\n\nReal beat two"])
    }

    // MARK: Other conventions

    @Test func revealAsideNotes() {
        let html = """
        <div class="reveal"><div class="slides">
        <section><h2>Slide A heading</h2><p>Visible body A</p><aside class="notes">Say hello.<br>Then pause.</aside></section>
        <section><h2>Slide B heading</h2><aside class="notes"><p>Para one</p><p>Para two &amp; more</p></aside></section>
        </div></div>
        """
        #expect(notes(html) == ["1|Say hello.\nThen pause.", "2|Para one\n\nPara two & more"])
    }

    @Test func speakerNoteClasses() {
        let html = """
        <div class="slide"><h2>One</h2><div class="speaker-notes">First note</div></div>
        <div class="slide"><h2>Two</h2><p class="intro presenter-notes extra">Second note</p></div>
        <div class="slide"><h2>Three</h2><span class="speaker-note">Third note</span></div>
        <div class="slide"><h2>Four</h2><div class="notes">Fourth note</div></div>
        <div class="slide"><h2>Five</h2><div class="notes-header">Not a note</div></div>
        """
        #expect(notes(html) == ["1|First note", "2|Second note", "3|Third note", "4|Fourth note"])
    }

    @Test func noteAttributesOnAnyElement() {
        let html = """
        <div class="slide" data-speaker-notes="One &amp; two&#10;next line"><h2>A</h2></div>
        <div class="slide" data-presenter-notes="Presenter says hi"><h2>B</h2></div>
        <article class="slide" data-notes="Plain data-notes on an article"><h2>C</h2></article>
        """
        #expect(notes(html) == ["1|One & two\nnext line", "2|Presenter says hi", "3|Plain data-notes on an article"])
    }

    @Test func jsonNotesKeyInAScript() {
        let html = #"""
        <h1>Slideshow</h1>
        <script type="application/json" id="deck-data">
        { "scenes": [ { "sceneId": "hook", "notes": "Pause on the number." },
                      { "sceneId": "proof", "notes": "Second\nline of notes." } ] }
        </script>
        """#
        #expect(notes(html) == ["1|Pause on the number.", "2|Second\nline of notes."])
    }

    @Test func otherKeySpellings() {
        let html = #"""
        <script>
        const a = { speakerNotes: "Camel case", speaker_notes: 'Snake case', presenterNotes: `Presenter`, 'notes': "Quoted single" };
        </script>
        """#
        #expect(notes(html) == ["1|Camel case", "2|Snake case", "3|Presenter", "4|Quoted single"])
    }

    // MARK: Precedence and shells

    @Test func shellsAndEngineCodeAroundRealDataNotes() {
        let html = #"""
        <style>#notes{display:none} #notes-panel{width:300px} .notes-header{color:red}</style>
        <aside id="notes-panel"></aside><div id="notes"></div>
        <section class="slide"><h2>Slide text one</h2></section>
        <section class="slide" data-notes="Real note one"><h2>Slide text two</h2></section>
        <script>$('notes').classList.add('x'); const t = R.def.notes[R.bt]; var o = { notes: 'script note' };</script>
        """#
        #expect(notes(html) == ["2|Real note one"])
    }

    @Test func htmlNotesBeatScriptNotes() {
        let html = #"""
        <div class="slide" data-speaker-notes="HTML note"><h2>Text</h2></div>
        <script>const s = [{ notes: 'script note' }];</script>
        """#
        #expect(notes(html) == ["1|HTML note"])
    }

    @Test func sessionDeckBeatsEverythingElse() {
        let html = #"""
        <section class="slide" data-notes="Session note"><aside class="notes">Reveal note</aside></section>
        <script>const s = [{ notes: 'script note' }];</script>
        """#
        #expect(notes(html) == ["1|Session note"])
    }

    @Test func shellsOnlyGiveNothingSoTheImporterFallsBack() {
        let html = #"""
        <style>#notes{display:none} #notes-panel{width:300px}</style>
        <aside id="notes-panel"> </aside><div id="notes"></div>
        <aside class="notes">   <p></p><br> </aside>
        <div class="slide"><h2>Visible slide text</h2><p>More visible text</p></div>
        <script>
        $('notes').classList.toggle('open');
        const note = R.def.notes[R.bt];
        document.querySelector('.notes-header').textContent = 'Notes';
        const msg = 'The speaker notes I\'m reading to you right now.';
        </script>
        """#
        #expect(notes(html).isEmpty)
    }

    @Test func emptyNoteElementsDoNotShiftNumbering() {
        let html = """
        <aside class="notes"></aside>
        <section><aside class="notes"> <p></p> </aside></section>
        <div data-speaker-notes="  "></div>
        <section><aside class="notes">First real note</aside></section>
        <section><aside class="notes">Second real note</aside></section>
        """
        #expect(notes(html) == ["1|First real note", "2|Second real note"])
    }

    @Test func nestedNotesElementsGiveOneNote() {
        let html = #"<section><div class="notes">Outer <div class="notes">inner</div> tail</div></section>"#
        #expect(notes(html) == ["1|Outer\ninner\ntail"])
    }

    @Test func commentsAndScriptStringsDoNotMakeHTMLNotes() {
        let html = #"""
        <!-- <aside class="notes">Commented out</aside> -->
        <script>var tpl = '<aside class="notes">in a string</aside>';</script>
        <p>Plain text</p>
        """#
        #expect(notes(html).isEmpty)
    }

    // MARK: JS literal parsing

    @Test func stringEscapes() {
        let html = #"""
        <script>
        var a = { notes: 'It\'s \"fine\"\tOK \\ \/ é \u{1F600} \x41' };
        var b = { notes: "Line one\nLine two\r\nLine three" };
        var c = { notes: `Back\`tick and \${not dynamic}` };
        var d = { notes: 'Joined \
        across lines' };
        var e = { notes: '😀 pair, \uD83D lone' };
        </script>
        """#
        #expect(notes(html) == [
            "1|It's \"fine\"\tOK \\ / é 😀 A",
            "2|Line one\nLine two\r\nLine three",
            "3|Back`tick and ${not dynamic}",
            "4|Joined across lines",
            "5|😀 pair, \u{FFFD} lone",
        ])
    }

    @Test func templateWithInterpolationIsSkippedButCounted() {
        let html = #"""
        <script>
        var a = { notes: `Hello ${name}, welcome` };
        var b = { notes: `Static note` };
        var c = { notes: ['Beat one', `Dynamic ${x}`, 'Beat three'] };
        </script>
        """#
        #expect(notes(html) == ["2|Static note", "3|Beat one\n\nBeat three"])
    }

    @Test func nonLiteralValuesAreSkipped() {
        let html = #"""
        <script>
        var a = { notes: someVariable };
        var b = { notes: fn('x') };
        var c = { notes: 'a' + 'b' };
        var d = { notes: ['ok', variable] };
        var e = { notes: 42 };
        var f = { notes: null };
        var g = { notes: 'Fine' };
        </script>
        """#
        #expect(notes(html) == ["1|Fine"])
    }

    @Test func keyBoundaries() {
        let html = #"""
        <script>
        a.notes = 'assignment';
        x.notes: 'member';
        var mynotes = { mynotes: 'prefixed', $notes: 'dollar', notesPanel: 'suffixed', _notes: 'under' };
        var q = { "notes" : 'spaced colon', notes
          :   "newline before colon", /* c */ notes: /* gap */ 'comment gap' };
        </script>
        """#
        #expect(notes(html) == ["1|spaced colon", "2|newline before colon", "3|comment gap"])
    }

    @Test func commentsBetweenArrayElements() {
        let html = #"""
        <script>
        var s = { notes: [ 'one', // first
           /* skip */ 'two' ,
           'three', ] };
        var empty = { notes: [] };
        var t = { notes: 'after' };
        </script>
        """#
        #expect(notes(html) == ["1|one\n\ntwo\n\nthree", "3|after"])
    }

    @Test func inlineHTMLInScriptNotesIsConvertedToText() {
        let html = #"""
        <script>
        var a = { notes: 'Say <strong>this</strong> then<br>pause &amp; breathe. 5 < 6.' };
        var b = { notes: '<em></em>   ' };
        </script>
        """#
        #expect(notes(html) == ["1|Say this then\npause & breathe. 5 < 6."])
    }

    @Test func commentsInScriptsAreNotNotes() {
        let html = #"""
        <script>
        var a = [
          // { notes: 'old line comment', },
          /* { notes: "old block comment" } */
          { notes: 'live one' },
        ];
        var url = { href: 'http://example.com/x', notes: 'after a url on the same line' };
        </script>
        """#
        #expect(notes(html) == ["1|live one", "2|after a url on the same line"])
    }

    @Test func quotedKeyNeedsAnObjectContext() {
        let html = #"""
        <script>
        var label = cond ? 'notes' : 'slides';
        var other = cond ? "notes" : "Speaker view";
        var ok = { "id": 1, "notes": "json style" };
        var ok2 = {'notes': 'single quoted key'};
        </script>
        """#
        #expect(notes(html) == ["1|json style", "2|single quoted key"])
    }

    @Test func dashedNamesAreNotKeys() {
        let html = #"""
        <script>
        var css = { 'data-notes': 'x' };
        el.style = "--notes: 'x'";
        var v = { data-notes: 'y', notes: 'real' };
        </script>
        """#
        #expect(notes(html) == ["1|real"])
    }

    // MARK: Broken input

    @Test func unterminatedStringsGiveUpOnThatKeyOnly() {
        let html = #"""
        <script>
        var a = { notes: 'good one' };
        var b = { notes: 'never closed
        var c = { notes: "also good" };
        var d = { notes: `unterminated template to the end
        </script>
        """#
        #expect(notes(html) == ["1|good one", "2|also good"])
    }

    @Test func cutOffInput() {
        #expect(notes("<script>var a = { notes: 'cut off").isEmpty)
        #expect(notes("<script>var a = { notes: [ 'a', 'b").isEmpty)
        #expect(notes("<script>var a = { notes: \"esc\\").isEmpty)
        #expect(notes("<script>var a = { notes").isEmpty)
        #expect(notes("<script>var a = { notes:").isEmpty)
        #expect(notes("<script>var a = { notes: [").isEmpty)
        #expect(notes("<script").isEmpty)
        #expect(notes("<aside class=\"notes\">never closed").isEmpty)
        #expect(notes("<div class=\"notes\" data-x=\"cut").isEmpty)
        #expect(notes("<!-- never closed <aside class=\"notes\">x</aside>").isEmpty)
        #expect(notes("").isEmpty)
    }

    @Test func unclosedScriptStillGivesItsNotes() {
        #expect(notes("<script>const S = [{ notes: 'kept' }, { notes: 'also kept' }];") == ["1|kept", "2|also kept"])
    }

    @Test func styleBodiesAreNotScripts() {
        #expect(notes("<style>.x { notes: 'css' }</style><p>text</p>").isEmpty)
    }

    @Test func hugeAdversarialPagesFinish() {
        let chunk = #"""
        notes notes: 'unterminated quote
        "notes": "
        notes: `template
        <aside class="notes"> <div class="notes" data-x="1"> </aside> <p class="speaker-notes">
        $('notes') R.def.notes[R.bt] notes: [ 'a', notes:[ "b
        """#
        let reps = 5_000_000 / chunk.utf8.count
        let body = String(repeating: chunk + "\n", count: reps)
        let blockComments = String(repeating: "notes/*x ", count: 5_000_000 / 9)       // every key runs into an unclosed block comment
        let lineComments = String(repeating: "notes//x ", count: 5_000_000 / 9)        // ... or a line comment on one long line
        let commentStarts = String(repeating: "/*x //y ", count: 5_000_000 / 8)
        let unclosedTags = String(repeating: "<div class=\"notes\"><span x=\"y\"> notes: 'a' </b></i></div2>", count: 60_000)
        let pages = [
            "<script>" + body,                                  // unclosed script, unterminated quotes
            "<html>" + body,                                    // many openers that never close
            "<script>" + body + "</script><script>" + body,
            "<script>" + blockComments,
            "<script>" + lineComments,
            "<script>" + commentStarts,
            "<script>{" + String(repeating: "\"notes\" /*", count: 500_000),
            unclosedTags,
        ]
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for page in pages { _ = TextExtraction.deckNotes(html: page) }
        }
        // Linear time takes 10 to 15 seconds in a debug build; the quadratic scans this guards against take minutes.
        #expect(elapsed < .seconds(40))
    }
}
