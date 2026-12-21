using Perch.Pointer.Core.Teleprompter;
using Xunit;

namespace Perch.Pointer.Tests.Teleprompter;

// A port of the Mac's TeleprompterDeckNotesTests.swift: only the speaker notes come back, never the slide text.
public class TeleprompterDeckNotesTests
{
    private static List<string> Notes(string html) => TextExtraction.DeckNotes(html).Select(x => $"{x.Slide}|{x.Notes}").ToList();

    // MARK: Per-slide JS objects with template literals

    /// A trimmed copy of the shape of the Claude Team Enablement deck: slide HTML with no notes, then a SLIDES array.
    private const string objectDeck = """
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
    """;

    [Fact] public void TemplateLiteralNotesGiveOneSlidePerObject() {
        Assert.Equal(new[] {
            "1|Good afternoon, everyone.\n\n[PAUSE]\n\nWelcome to the session.",
            "2|Three things today.\n\n[PAUSE]\n\nFirst, the why.",
            "3|Thank you.",
        }, Notes(objectDeck));
    }

    [Fact] public void SlideTextNeverLeaksIntoDeckNotes() {
        var joined = string.Concat(TextExtraction.DeckNotes(objectDeck).Select(x => x.Notes));
        Assert.DoesNotContain("Cover slide heading", joined);
        Assert.DoesNotContain("Second slide body", joined);
        Assert.DoesNotContain("speaker notes I", joined);
    }

    [Fact] public void AssemblerHoldsOnlyTheNoteText() {
        var raw = ImportAssembler.Raw(TextExtraction.DeckNotes(objectDeck));
        Assert.StartsWith("# Slide 1\n\nGood afternoon, everyone.", raw);
        Assert.Contains("# Slide 3\n\nThank you.", raw);
        Assert.DoesNotContain("Cover slide heading", raw);
        Assert.DoesNotContain("layout", raw);
        Assert.DoesNotContain("Agenda", raw);
    }

    // MARK: Per-scene arrays of beats

    [Fact] public void SceneArraysJoinBeatsWithABlankLine() {
        var html = """
        <script>
        const scene1 = { id: 'office', notes: [
          'Open on the dullest slide...<em>Before you start...</em> then wait.',
          '"Here is the agenda." Read it flat.',
          'It\'s a trap, don\'t rush.',
        ], other: 1 };
        const scene2 = { id: 'intro', notes: ['Only one beat'] };
        </script>
        """;
        Assert.Equal(new[] {
            "1|Open on the dullest slide...Before you start... then wait.\n\n\"Here is the agenda.\" Read it flat.\n\nIt's a trap, don't rush.",
            "2|Only one beat",
        }, Notes(html));
    }

    [Fact] public void EngineCodeIsNotReadAsNotes() {
        var html = """
        <div id="notes" class="panel"></div>
        <script>
        const line = R.def.notes[R.bt];
        $('notes').classList.add('show');
        document.getElementById("notes").textContent = R.def.notes[R.bt] || '';
        const scene = { id: 'one', notes: ['Real beat one', 'Real beat two'] };
        </script>
        """;
        Assert.Equal(new[] {"1|Real beat one\n\nReal beat two"}, Notes(html));
    }

    // MARK: Other conventions

    [Fact] public void RevealAsideNotes() {
        var html = """
        <div class="reveal"><div class="slides">
        <section><h2>Slide A heading</h2><p>Visible body A</p><aside class="notes">Say hello.<br>Then pause.</aside></section>
        <section><h2>Slide B heading</h2><aside class="notes"><p>Para one</p><p>Para two &amp; more</p></aside></section>
        </div></div>
        """;
        Assert.Equal(new[] {"1|Say hello.\nThen pause.", "2|Para one\n\nPara two & more"}, Notes(html));
    }

    [Fact] public void SpeakerNoteClasses() {
        var html = """
        <div class="slide"><h2>One</h2><div class="speaker-notes">First note</div></div>
        <div class="slide"><h2>Two</h2><p class="intro presenter-notes extra">Second note</p></div>
        <div class="slide"><h2>Three</h2><span class="speaker-note">Third note</span></div>
        <div class="slide"><h2>Four</h2><div class="notes">Fourth note</div></div>
        <div class="slide"><h2>Five</h2><div class="notes-header">Not a note</div></div>
        """;
        Assert.Equal(new[] {"1|First note", "2|Second note", "3|Third note", "4|Fourth note"}, Notes(html));
    }

    [Fact] public void NoteAttributesOnAnyElement() {
        var html = """
        <div class="slide" data-speaker-notes="One &amp; two&#10;next line"><h2>A</h2></div>
        <div class="slide" data-presenter-notes="Presenter says hi"><h2>B</h2></div>
        <article class="slide" data-notes="Plain data-notes on an article"><h2>C</h2></article>
        """;
        Assert.Equal(new[] {"1|One & two\nnext line", "2|Presenter says hi", "3|Plain data-notes on an article"}, Notes(html));
    }

    [Fact] public void JsonNotesKeyInAScript() {
        var html = """
        <h1>Slideshow</h1>
        <script type="application/json" id="deck-data">
        { "scenes": [ { "sceneId": "hook", "notes": "Pause on the number." },
                      { "sceneId": "proof", "notes": "Second\nline of notes." } ] }
        </script>
        """;
        Assert.Equal(new[] {"1|Pause on the number.", "2|Second\nline of notes."}, Notes(html));
    }

    [Fact] public void OtherKeySpellings() {
        var html = """
        <script>
        const a = { speakerNotes: "Camel case", speaker_notes: 'Snake case', presenterNotes: `Presenter`, 'notes': "Quoted single" };
        </script>
        """;
        Assert.Equal(new[] {"1|Camel case", "2|Snake case", "3|Presenter", "4|Quoted single"}, Notes(html));
    }

    // MARK: Precedence and shells

    [Fact] public void ShellsAndEngineCodeAroundRealDataNotes() {
        var html = """
        <style>#notes{display:none} #notes-panel{width:300px} .notes-header{color:red}</style>
        <aside id="notes-panel"></aside><div id="notes"></div>
        <section class="slide"><h2>Slide text one</h2></section>
        <section class="slide" data-notes="Real note one"><h2>Slide text two</h2></section>
        <script>$('notes').classList.add('x'); const t = R.def.notes[R.bt]; var o = { notes: 'script note' };</script>
        """;
        Assert.Equal(new[] {"2|Real note one"}, Notes(html));
    }

    [Fact] public void HtmlNotesBeatScriptNotes() {
        var html = """
        <div class="slide" data-speaker-notes="HTML note"><h2>Text</h2></div>
        <script>const s = [{ notes: 'script note' }];</script>
        """;
        Assert.Equal(new[] {"1|HTML note"}, Notes(html));
    }

    [Fact] public void SessionDeckBeatsEverythingElse() {
        var html = """
        <section class="slide" data-notes="Session note"><aside class="notes">Reveal note</aside></section>
        <script>const s = [{ notes: 'script note' }];</script>
        """;
        Assert.Equal(new[] {"1|Session note"}, Notes(html));
    }

    [Fact] public void ShellsOnlyGiveNothingSoTheImporterFallsBack() {
        var html = """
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
        """;
        Assert.Empty(Notes(html));
    }

    [Fact] public void EmptyNoteElementsDoNotShiftNumbering() {
        var html = """
        <aside class="notes"></aside>
        <section><aside class="notes"> <p></p> </aside></section>
        <div data-speaker-notes="  "></div>
        <section><aside class="notes">First real note</aside></section>
        <section><aside class="notes">Second real note</aside></section>
        """;
        Assert.Equal(new[] {"1|First real note", "2|Second real note"}, Notes(html));
    }

    [Fact] public void NestedNotesElementsGiveOneNote() {
        var html = """<section><div class="notes">Outer <div class="notes">inner</div> tail</div></section>""";
        Assert.Equal(new[] {"1|Outer\ninner\ntail"}, Notes(html));
    }

    [Fact] public void CommentsAndScriptStringsDoNotMakeHTMLNotes() {
        var html = """
        <!-- <aside class="notes">Commented out</aside> -->
        <script>var tpl = '<aside class="notes">in a string</aside>';</script>
        <p>Plain text</p>
        """;
        Assert.Empty(Notes(html));
    }

    // MARK: JS literal parsing

    [Fact] public void StringEscapes() {
        var html = """
        <script>
        var a = { notes: 'It\'s \"fine\"\tOK \\ \/ é \u{1F600} \x41' };
        var b = { notes: "Line one\nLine two\r\nLine three" };
        var c = { notes: `Back\`tick and \${not dynamic}` };
        var d = { notes: 'Joined \
        across lines' };
        var e = { notes: '😀 pair, \uD83D lone' };
        </script>
        """;
        Assert.Equal(new[] {
            "1|It's \"fine\"\tOK \\ / é 😀 A",
            "2|Line one\nLine two\r\nLine three",
            "3|Back`tick and ${not dynamic}",
            "4|Joined across lines",
            "5|😀 pair, \uFFFD lone",
        }, Notes(html));
    }

    [Fact] public void TemplateWithInterpolationIsSkippedButCounted() {
        var html = """
        <script>
        var a = { notes: `Hello ${name}, welcome` };
        var b = { notes: `Static note` };
        var c = { notes: ['Beat one', `Dynamic ${x}`, 'Beat three'] };
        </script>
        """;
        Assert.Equal(new[] {"2|Static note", "3|Beat one\n\nBeat three"}, Notes(html));
    }

    [Fact] public void NonLiteralValuesAreSkipped() {
        var html = """
        <script>
        var a = { notes: someVariable };
        var b = { notes: fn('x') };
        var c = { notes: 'a' + 'b' };
        var d = { notes: ['ok', variable] };
        var e = { notes: 42 };
        var f = { notes: null };
        var g = { notes: 'Fine' };
        </script>
        """;
        Assert.Equal(new[] {"1|Fine"}, Notes(html));
    }

    [Fact] public void KeyBoundaries() {
        var html = """
        <script>
        a.notes = 'assignment';
        x.notes: 'member';
        var mynotes = { mynotes: 'prefixed', $notes: 'dollar', notesPanel: 'suffixed', _notes: 'under' };
        var q = { "notes" : 'spaced colon', notes
          :   "newline before colon", /* c */ notes: /* gap */ 'comment gap' };
        </script>
        """;
        Assert.Equal(new[] {"1|spaced colon", "2|newline before colon", "3|comment gap"}, Notes(html));
    }

    [Fact] public void CommentsBetweenArrayElements() {
        var html = """
        <script>
        var s = { notes: [ 'one', // first
           /* skip */ 'two' ,
           'three', ] };
        var empty = { notes: [] };
        var t = { notes: 'after' };
        </script>
        """;
        Assert.Equal(new[] {"1|one\n\ntwo\n\nthree", "3|after"}, Notes(html));
    }

    [Fact] public void InlineHTMLInScriptNotesIsConvertedToText() {
        var html = """
        <script>
        var a = { notes: 'Say <strong>this</strong> then<br>pause &amp; breathe. 5 < 6.' };
        var b = { notes: '<em></em>   ' };
        </script>
        """;
        Assert.Equal(new[] {"1|Say this then\npause & breathe. 5 < 6."}, Notes(html));
    }

    [Fact] public void CommentsInScriptsAreNotNotes() {
        var html = """
        <script>
        var a = [
          // { notes: 'old line comment', },
          /* { notes: "old block comment" } */
          { notes: 'live one' },
        ];
        var url = { href: 'http://example.com/x', notes: 'after a url on the same line' };
        </script>
        """;
        Assert.Equal(new[] {"1|live one", "2|after a url on the same line"}, Notes(html));
    }

    [Fact] public void QuotedKeyNeedsAnObjectContext() {
        var html = """
        <script>
        var label = cond ? 'notes' : 'slides';
        var other = cond ? "notes" : "Speaker view";
        var ok = { "id": 1, "notes": "json style" };
        var ok2 = {'notes': 'single quoted key'};
        </script>
        """;
        Assert.Equal(new[] {"1|json style", "2|single quoted key"}, Notes(html));
    }

    [Fact] public void DashedNamesAreNotKeys() {
        var html = """
        <script>
        var css = { 'data-notes': 'x' };
        el.style = "--notes: 'x'";
        var v = { data-notes: 'y', notes: 'real' };
        </script>
        """;
        Assert.Equal(new[] {"1|real"}, Notes(html));
    }

    // MARK: Broken input

    [Fact] public void UnterminatedStringsGiveUpOnThatKeyOnly() {
        var html = """
        <script>
        var a = { notes: 'good one' };
        var b = { notes: 'never closed
        var c = { notes: "also good" };
        var d = { notes: `unterminated template to the end
        </script>
        """;
        Assert.Equal(new[] {"1|good one", "2|also good"}, Notes(html));
    }

    [Fact] public void CutOffInput() {
        Assert.Empty(Notes("<script>var a = { notes: 'cut off"));
        Assert.Empty(Notes("<script>var a = { notes: [ 'a', 'b"));
        Assert.Empty(Notes("<script>var a = { notes: \"esc\\"));
        Assert.Empty(Notes("<script>var a = { notes"));
        Assert.Empty(Notes("<script>var a = { notes:"));
        Assert.Empty(Notes("<script>var a = { notes: ["));
        Assert.Empty(Notes("<script"));
        Assert.Empty(Notes("<aside class=\"notes\">never closed"));
        Assert.Empty(Notes("<div class=\"notes\" data-x=\"cut"));
        Assert.Empty(Notes("<!-- never closed <aside class=\"notes\">x</aside>"));
        Assert.Empty(Notes(""));
    }

    [Fact] public void UnclosedScriptStillGivesItsNotes() {
        Assert.Equal(new[] {"1|kept", "2|also kept"}, Notes("<script>const S = [{ notes: 'kept' }, { notes: 'also kept' }];"));
    }

    [Fact] public void StyleBodiesAreNotScripts() {
        Assert.Empty(Notes("<style>.x { notes: 'css' }</style><p>text</p>"));
    }

    [Fact] public void HugeAdversarialPagesFinish() {
        var chunk = """
        notes notes: 'unterminated quote
        "notes": "
        notes: `template
        <aside class="notes"> <div class="notes" data-x="1"> </aside> <p class="speaker-notes">
        $('notes') R.def.notes[R.bt] notes: [ 'a', notes:[ "b
        """;
        var reps = 5_000_000 / System.Text.Encoding.UTF8.GetByteCount(chunk);
        var body = string.Concat(Enumerable.Repeat(chunk + "\n", reps));
        var blockComments = string.Concat(Enumerable.Repeat("notes/*x ", 5_000_000 / 9));
        var lineComments = string.Concat(Enumerable.Repeat("notes//x ", 5_000_000 / 9));
        var commentStarts = string.Concat(Enumerable.Repeat("/*x //y ", 5_000_000 / 8));
        var unclosedTags = string.Concat(Enumerable.Repeat("<div class=\"notes\"><span x=\"y\"> notes: 'a' </b></i></div2>", 60_000));
        var pages = new[]
        {
            "<script>" + body, "<html>" + body, "<script>" + body + "</script><script>" + body, "<script>" + blockComments, "<script>" + lineComments,
            "<script>" + commentStarts, "<script>{" + string.Concat(Enumerable.Repeat("\"notes\" /*", 500_000)), unclosedTags,
        };
        var watch = System.Diagnostics.Stopwatch.StartNew();
        foreach (var page in pages) TextExtraction.DeckNotes(page);
        Assert.True(watch.Elapsed < TimeSpan.FromSeconds(40), "took " + watch.Elapsed);
    }

}
