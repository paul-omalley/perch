import Testing
import Foundation
@testable import RemapperCore

/// Decks whose P teleprompter reads `const SCRIPT = { 1: `...` }` (the full talk track) next to a `const NOTES = { 1: [...] }` of quick
/// cues: the talk track is what the teleprompter imports, keyed by slide number, and the slide text never comes back.
@Suite struct TeleprompterDeckScriptMapTests {
    private func pairs(_ html: String) -> [String] {
        TextExtraction.deckNotes(html: html).map { "\($0.slide)|\($0.notes)" }
    }

    /// A trimmed copy of the shape of the Snowflake panel deck.
    private let panelDeck = #"""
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
    """#

    @Test func talkTrackIsKeyedBySlideNumberAndNotesCuesAreIgnored() {
        #expect(pairs(panelDeck) == [
            "1|Thanks, everyone. I'll jump straight in.\n\nThe title is \"Account intelligence you can trust\".",
            "2|So here's how I'm thinking about the time.\n\nAbout twenty minutes on the build.",
            "23|To wrap up, any questions?",
        ])
    }

    @Test func aBracketedHoldInstructionHasNothingToSay() {
        let html = "<script>const SCRIPT = { 0: `[Opening hold. Nothing to say here.]`, 1: `Hello [PAUSE] there.` }</script>"
        #expect(pairs(html) == ["1|Hello [PAUSE] there."])
    }

    @Test func aNotesMapAloneStillBeatsSlideText() {
        let html = "<section><h1>Heading</h1></section><script>const NOTES = { 1: ['First cue', 'Second cue'], 2: ['Only cue'] };</script>"
        #expect(pairs(html) == ["1|First cue\n\nSecond cue", "2|Only cue"])
    }

    @Test func otherDeckFormatsOutrankTheNotesMap() {
        let html = #"<aside class="notes">Real note</aside><script>const NOTES = { 1: ['a cue'] }</script>"#
        #expect(pairs(html) == ["1|Real note"])
    }

    @Test func nameMatchingIsByDeclarationAndWholeWord() {
        // not declared here, a longer name, a property read, a comparison, and an array rather than an object
        let html = """
        <script>
        SCRIPT = { 1: `assigned without a declaration` };
        const SCRIPTS = { 1: `longer name` };
        const x = window.SCRIPT[1];
        if (SCRIPT == { 1: `compared` }) {}
        let TALKTRACK = ['not an object'];
        </script>
        """
        #expect(pairs(html).isEmpty)
        #expect(pairs("<script>window.SCRIPT = { 3: 'on window' }</script>") == ["3|on window"])
        #expect(pairs("<script>var script = { '4': \"quoted key\" }</script>") == ["4|quoted key"])
    }

    @Test func templatesWithPlaceholdersAndNonLiteralsAreSkippedAndTheObjectStopsAtThem() {
        let html = "<script>const SCRIPT = { 1: `fine`, 2: `has ${name} in it`, 3: 'also fine', 4: someVariable, 5: 'never read' }</script>"
        #expect(pairs(html) == ["1|fine", "3|also fine"])
    }

    @Test func aTalkTrackInsideACommentOrStringIsNotRead() {
        let html = "<script>// const SCRIPT = { 1: 'commented out' }\n/* const SCRIPT = { 2: 'blocked' } */ const s = \"x\";</script>"
        #expect(pairs(html).isEmpty)
    }

    @Test func brokenObjectsGiveWhatWasReadAndNeverHang() {
        #expect(pairs("<script>const SCRIPT = { 1: `kept`, 2: `never closed") == ["1|kept"])
        #expect(pairs("<script>const SCRIPT = { 1: 'a' + 'b', 2: 'c' }</script>").isEmpty)
        #expect(pairs("<script>const SCRIPT = {").isEmpty)
        #expect(pairs("<script>const SCRIPT = { 1:").isEmpty)
        let flood = "<script>" + String(repeating: "const SCRIPT = { 1: `x", count: 200_000)
        _ = pairs(flood)                                             // only that it returns
    }

    @Test func importAssemblerHeadsEachSlideWithItsKey() {
        let raw = ImportAssembler.raw(fromSlides: TextExtraction.deckNotes(html: panelDeck))
        #expect(raw.hasPrefix("# Slide 1\n\nThanks, everyone."))
        #expect(raw.contains("# Slide 23\n\nTo wrap up"))
        #expect(!raw.contains("Slide text that must not come back"))
        #expect(!raw.contains("Opening hold"))
    }
}
