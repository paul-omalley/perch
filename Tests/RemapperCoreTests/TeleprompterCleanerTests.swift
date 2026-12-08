import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterCleanerTests {
    private func clean(_ raw: String, _ options: CleanerOptions = CleanerOptions()) -> CleanResult {
        ScriptCleaner.clean(raw, options: options)
    }

    private func spokenText(_ result: CleanResult) -> String {
        result.blocks.compactMap { if case .spoken(let t) = $0 { return t } else { return nil } }.joined(separator: "\n")
    }

    private func allText(_ result: CleanResult) -> String {
        result.blocks.map { block -> String in
            switch block {
            case .heading(_, let t), .spoken(let t), .direction(let t): return t
            }
        }.joined(separator: "\n")
    }

    private func fixture() throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/teleprompter/obsidian-note.md")
        return try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: Brief tests

    @Test func frontMatterRemovedAndTitleKept() {
        let r = clean("---\ntitle: Demo\ntags: [a, b]\n---\n\nHello there.")
        #expect(r.title == "Demo")
        #expect(r.blocks == [.spoken(text: "Hello there.")])
        #expect(!allText(r).contains("---"))
        #expect(clean("---\ntitle: \"Quoted title\"\n---\nHi").title == "Quoted title")
        #expect(clean("---\ntags: [a]\n---\nHi").title == nil)
    }

    @Test func wikiLinksBecomeAlias() {
        let r = clean("See [[Note|Alias]] and [[Plain Note]] and [[Folder/Deep Note#Part]] now.![[x]] End.")
        #expect(r.blocks == [.spoken(text: "See Alias and Plain Note and Deep Note now. End.")])
        #expect(!allText(r).contains("[["))
        #expect(!allText(r).contains("x]]"))
    }

    @Test func commentsAndCalloutsRemoved() {
        let raw = """
        Before. %% hidden aside %% After.

        %%
        a long
        multi-line comment
        %%

        <!-- html comment --> Kept.

        > [!note] Housekeeping
        > Book the room.
        > Test the adaptor.

        > [!Script]
        > Say this aloud.
        > And this too.

        > [!say] Opening
        > Welcome everyone.

        Last line.
        """
        let r = clean(raw)
        let text = spokenText(r)
        #expect(!text.contains("hidden aside") && !text.contains("multi-line") && !text.contains("html comment"))
        #expect(!text.contains("Book the room") && !text.contains("Housekeeping") && !text.contains("[!"))
        #expect(text.contains("Before.") && text.contains("After.") && text.contains("Kept."))
        #expect(r.blocks.contains(.spoken(text: "Say this aloud. And this too.")))
        #expect(r.blocks.contains(.spoken(text: "Welcome everyone.")))
        #expect(!text.contains("Opening"))
        #expect(text.contains("Last line."))
    }

    @Test func directionsBecomeBlocks() {
        let r = clean("Hello there. [pause] Next idea [show slide 3] done.\n\n[click]")
        #expect(r.blocks == [
            .spoken(text: "Hello there."), .direction(text: "pause"),
            .spoken(text: "Next idea"), .direction(text: "show slide 3"),
            .spoken(text: "done."), .direction(text: "click"),
        ])
        #expect(!ScriptStats.spokenWords(r.blocks).contains("[pause]"))
        #expect(!ScriptStats.spokenWords(r.blocks).contains("pause"))
        #expect(ScriptStats.wordCount(r.blocks) == 5)
    }

    @Test func headingsKept() {
        let r = clean("## Intro\n\nSome words.\n\n#### Deep ##\n\n# Top")
        #expect(r.blocks == [
            .heading(level: 2, text: "Intro"), .spoken(text: "Some words."),
            .heading(level: 4, text: "Deep"), .heading(level: 1, text: "Top"),
        ])
        #expect(clean("####### seven hashes").blocks == [.spoken(text: "####### seven hashes")])
    }

    @Test func markdownStrippedToPlainText() {
        let raw = """
        This is **bold**, *italic*, __strong__, _emphasis_, ~~struck~~ and ==marked== with `code`.
        A [link text](https://example.com/a_(b)) and a ![picture](pic.png) here.

        - first item
        * second item
        1. numbered item
        2) another numbered

        > quoted words

        | Tier | Price |
        | :--- | ---: |
        | Free | Nothing |

        snake_case_name and 5 * 3 * 2 stay put. Line<br>break and <b>tag</b>.
        """
        let r = clean(raw)
        #expect(r.blocks == [
            .spoken(text: "This is bold, italic, strong, emphasis, struck and marked with code. A link text and a here."),
            .spoken(text: "first item"), .spoken(text: "second item"), .spoken(text: "numbered item"), .spoken(text: "another numbered"),
            .spoken(text: "quoted words"),
            .spoken(text: "Tier, Price"), .spoken(text: "Free, Nothing"),
            .spoken(text: "snake_case_name and 5 * 3 * 2 stay put. Line break and tag."),
        ])
    }

    @Test func tagsTasksRelatedRemoved() {
        let raw = """
        Talk about #workshop and #apac/team here. Item #1 and issue #42 stay.

        - [ ] Book the room
        - [x] Send invite
        * [/] Half done

        Footnote here.[^1] And again[^note].

        [^1]: The first note.

        ## Related

        - [[Other]]
        More related prose.

        ### Sub heading in related

        Also dropped.

        ## Links

        - https://example.com

        ## Wrap up

        The end.
        """
        let r = clean(raw)
        #expect(r.blocks == [
            .spoken(text: "Talk about and here. Item #1 and issue #42 stay."),
            .spoken(text: "Footnote here. And again."),
            .heading(level: 2, text: "Wrap up"), .spoken(text: "The end."),
        ])
    }

    @Test func removalsAreReported() {
        let raw = """
        ---
        title: T
        ---
        Text %% c1 %% more #tag.
        <!-- c2 -->
        > [!note] N
        > body
        ```dataview
        LIST
        ```
        ![[embed.png]] ![pic](a.png)
        - [ ] a task
        See[^9] this.
        ## Related
        gone
        """
        let r = clean(raw)
        func items(_ rule: String) -> [String] { r.removed.filter { $0.rule == rule }.map(\.text) }
        #expect(items("frontMatter").count == 1 && items("frontMatter")[0].contains("title: T"))
        #expect(items("comments").contains { $0.contains("c1") } && items("comments").contains { $0.contains("c2") })
        #expect(items("callouts").count == 1 && items("callouts")[0].contains("body"))
        #expect(items("codeAndQueries").count == 1 && items("codeAndQueries")[0].contains("LIST"))
        #expect(items("wikiLinks") == ["![[embed.png]]"])
        #expect(items("markdown") == ["![pic](a.png)"])
        #expect(items("tagsAndTasks").contains("#tag") && items("tagsAndTasks").contains { $0.contains("a task") } && items("tagsAndTasks").contains("[^9]"))
        #expect(items("relatedSections").count == 1 && items("relatedSections")[0].contains("gone"))
        #expect(r.removed.allSatisfy { !$0.text.isEmpty && $0.text.count <= 500 })
    }

    @Test func rulesCanBeSwitchedOff() {
        let fm = clean("---\ntitle: Demo\n---\n\nBody.", CleanerOptions(frontMatter: false))
        #expect(fm.title == nil)
        #expect(allText(fm).contains("---") && allText(fm).contains("title: Demo") && allText(fm).contains("Body."))

        #expect(spokenText(clean("A %% keep %% B", CleanerOptions(comments: false))) == "A %% keep %% B")
        #expect(spokenText(clean("> [!note] Keep\n> this", CleanerOptions(callouts: false))).contains("this"))
        #expect(spokenText(clean("```\ncode here\n```", CleanerOptions(codeAndQueries: false))).contains("code here"))
        #expect(spokenText(clean("[[Note|Alias]]", CleanerOptions(wikiLinks: false))) == "[[Note|Alias]]")
        #expect(spokenText(clean("**bold** text", CleanerOptions(markdown: false))) == "**bold** text")
        #expect(clean("Hi [pause] there", CleanerOptions(directions: false)).blocks == [.spoken(text: "Hi [pause] there")])
        #expect(spokenText(clean("Tag #tag and - [ ] x", CleanerOptions(tagsAndTasks: false))) == "Tag #tag and - [ ] x")
        let related = clean("## Related\n\nStill here.", CleanerOptions(relatedSections: false))
        #expect(related.blocks == [.heading(level: 2, text: "Related"), .spoken(text: "Still here.")])
        let custom = clean("## See also\n\nGone.\n\n## Related\n\nKept.", CleanerOptions(relatedHeadings: ["See also"]))
        #expect(custom.blocks == [.heading(level: 2, text: "Related"), .spoken(text: "Kept.")])
        let titles = clean("> [!Talk]\n> Spoken.\n\n> [!Script]\n> Dropped.", CleanerOptions(scriptCalloutTitles: ["Talk"]))
        #expect(titles.blocks == [.spoken(text: "Spoken.")])
    }

    @Test func realNoteKeepsAllProse() throws {
        let r = clean(try fixture())
        #expect(r.title == "Opening the Datadog workshop")
        let text = spokenText(r)
        let prose = [
            "Good morning everyone, and welcome to the session.",
            "Today we are going to build your first monitor together.",
            "Most teams find out about an outage from a customer, not from a dashboard.",
            "That is the problem we are here to fix.",
            "We will use three ideas today: signals, thresholds and alerts.",
            "See the Datadog docs for the full list.",
            "First, we create a metric monitor.",
            "Second, we set a warning and a critical threshold.",
            "Tier, Price", "Free, Nothing", "Pro, Something",
            "Pick a service you know well",
            "and follow along.",
            "Let me open the monitor page.",
            "Notice that the query preview updates as I type.",
            "Choose a metric.",
            "Add the alert message.",
            "This is the line to remember: alerts should wake someone up only when it matters.",
            "Thanks for coming along today.",
            "Next week we will look at dashboards.",
        ]
        for sentence in prose { #expect(text.contains(sentence), "missing: \(sentence)") }
        let gone = ["TODO", "Remember to book the room", "Housekeeping", "dataview", "TABLE file.mtime", "Book the room", "monitor-screenshot",
                    "#workshop", "[[", "]]", "%%", "[^1]", "Preview refreshes", "Alerting basics", "Workshop checklist", "[!", "---", "https://"]
        for fragment in gone { #expect(!allText(r).contains(fragment), "still present: \(fragment)") }
        #expect(r.blocks.contains(.direction(text: "pause")) && r.blocks.contains(.direction(text: "click")) && r.blocks.contains(.direction(text: "show slide 3")))
        #expect(r.blocks.contains(.heading(level: 1, text: "Opening the workshop")))
        #expect(r.blocks.contains(.heading(level: 2, text: "Why this matters")))
        #expect(r.blocks.contains(.heading(level: 3, text: "A short demo")))
        #expect(r.blocks.contains(.heading(level: 2, text: "Wrap up")))
        #expect(!r.blocks.contains(.heading(level: 2, text: "Related")))
    }

    @Test func onlyFrontMatterGivesNoBlocks() {
        let r = clean("---\ntitle: Only this\n---\n")
        #expect(r.blocks.isEmpty && r.title == "Only this")
        #expect(clean("---\ntitle: Only this\n---").blocks.isEmpty)
        #expect(clean("").blocks.isEmpty && clean("").title == nil && clean("").removed.isEmpty)
        #expect(clean("   \n\n  \n").blocks.isEmpty)
        #expect(clean("%% all of it %%").blocks.isEmpty)
        #expect(clean("## Related\n\nonly related stuff").blocks.isEmpty)
        #expect(clean("```\nonly code\n```").blocks.isEmpty)
    }

    @Test func secondsUsesWpm() {
        let words = Array(repeating: "word", count: 150).joined(separator: " ")
        let blocks: [ScriptBlock] = [.heading(level: 1, text: "Many heading words here"), .spoken(text: words), .direction(text: "long pause for effect")]
        #expect(ScriptStats.wordCount(blocks) == 150)
        #expect(ScriptStats.seconds(blocks: blocks, wpm: 150) == 60)
        #expect(ScriptStats.seconds(blocks: blocks, wpm: 300) == 30)
        #expect(ScriptStats.seconds(blocks: [], wpm: 150) == 0)
        #expect(ScriptStats.seconds(blocks: [.direction(text: "pause")], wpm: 150) == 0)
        #expect(ScriptStats.seconds(blocks: blocks, wpm: 0) == 0)
        #expect(ScriptStats.seconds(blocks: blocks, wpm: -5) == 0)
        #expect(ScriptStats.spokenWords([.spoken(text: "a  b\nc"), .heading(level: 1, text: "x"), .spoken(text: "d")]) == ["a", "b", "c", "d"])
    }

    // MARK: Robustness

    @Test func malformedInputNeverDeletesProse() {
        // Unterminated front matter fence: the lines are kept.
        let fm = clean("---\ntitle: Oops\nThis is real prose with no closing fence.")
        #expect(spokenText(fm).contains("This is real prose with no closing fence."))
        // A leading rule used as a separator is not front matter.
        let rule = clean("---\nOpening words that are not YAML.\n---\nMore words.")
        #expect(spokenText(rule).contains("Opening words that are not YAML.") && spokenText(rule).contains("More words."))
        // Unbalanced wiki brackets.
        #expect(spokenText(clean("Open [[Note and carry on.")) == "Open [[Note and carry on.")
        #expect(spokenText(clean("Close Note]] and carry on.")) == "Close Note]] and carry on.")
        // Comment marker with no closer.
        #expect(spokenText(clean("Start %% never closed and the prose goes on.\n\nSecond paragraph.")).contains("never closed and the prose goes on."))
        #expect(spokenText(clean("Start <!-- never closed and the prose goes on.")).contains("never closed and the prose goes on."))
        // A lone bracket.
        #expect(spokenText(clean("A lone [ bracket and a lone ] bracket.")) == "A lone [ bracket and a lone ] bracket.")
        #expect(clean("Wait [ pause").blocks == [.spoken(text: "Wait [ pause")])
        // Unterminated code fence.
        let fence = clean("Before.\n\n```swift\nAfter the fence with no closer.")
        #expect(spokenText(fence).contains("After the fence with no closer."))
        // Maths-like prose is not an HTML tag; an empty bracket is not a direction.
        #expect(spokenText(clean("If x<y and y>z then [] holds.")) == "If x<y and y>z then [] holds.")
        // A callout marker with nothing after it.
        #expect(clean("> [!note]").blocks.isEmpty)
        // Odd characters and emoji survive.
        #expect(spokenText(clean("Caf\u{E9} \u{1F389} \u{4F60}\u{597D}")) == "Caf\u{E9} \u{1F389} \u{4F60}\u{597D}")
    }

    @Test func crlfAndOldMacLineEndingsAreHandled() {
        let crlf = "---\r\ntitle: Win\r\n---\r\n\r\n# Head\r\n\r\nFirst line\r\nsecond line.\r\n\r\n> [!Script]\r\n> Spoken here.\r\n\r\n```\r\ncode\r\n```\r\n\r\nEnd. [pause]\r\n"
        let r = clean(crlf)
        #expect(r.title == "Win")
        #expect(r.blocks == [
            .heading(level: 1, text: "Head"), .spoken(text: "First line second line."), .spoken(text: "Spoken here."),
            .spoken(text: "End."), .direction(text: "pause"),
        ])
        #expect(clean("One.\rTwo.\r\rThree.").blocks == [.spoken(text: "One. Two."), .spoken(text: "Three.")])
    }

    @Test func paragraphsJoinAndListItemsStaySeparate() {
        let r = clean("Line one of the paragraph\ncontinues here\n   and here.\n\nNext paragraph.\n- item a\n  continued\n- item b")
        #expect(r.blocks == [
            .spoken(text: "Line one of the paragraph continues here and here."),
            .spoken(text: "Next paragraph."), .spoken(text: "item a continued"), .spoken(text: "item b"),
        ])
    }

    @Test func calloutsKeepAllowListContentCaseInsensitively() {
        let r = clean("> [!SCRIPT]- Folded\n> Kept body.\n\n> [!warning]\n> Dropped body.\n\n> A plain quote stays.")
        #expect(r.blocks == [.spoken(text: "Kept body."), .spoken(text: "A plain quote stays.")])
    }

    @Test func tenThousandWordsCleanQuickly() {
        var paragraphs: [String] = ["---", "title: Long", "tags: [a, b]", "---", ""]
        var words = 0
        var n = 0
        while words < 10_500 {
            n += 1
            let p = "Paragraph \(n) has **bold** and *italic* words, a [[Note \(n)|link \(n)]], a [site](https://example.com/\(n)) and a #tag\(n). "
                + "It carries on with plenty of ordinary prose so that the line is long enough to look like a real script. %% aside \(n) %% [pause] Then it ends."
            paragraphs.append(p)
            paragraphs.append("")
            if n % 10 == 0 { paragraphs.append(contentsOf: ["## Section \(n)", "", "- item one", "- item two", "", "> [!note] Skip", "> note body", ""]) }
            words += p.split(separator: " ").count
        }
        let raw = paragraphs.joined(separator: "\n")
        let clock = ContinuousClock()
        var result = CleanResult(title: nil, blocks: [], removed: [])
        let elapsed = clock.measure { result = ScriptCleaner.clean(raw, options: CleanerOptions()) }
        #expect(elapsed < .seconds(1), "took \(elapsed)")
        #expect(result.title == "Long")
        #expect(ScriptStats.wordCount(result.blocks) > 9_000)
        #expect(!allText(result).contains("%%") && !allText(result).contains("[["))
    }

    @Test func pathologicalInputStaysFastAndKeepsProse() {
        let raw = (0..<4_000).map { "Line \($0) of prose [[ open ```x lone [ <!-- never closed #" }.joined(separator: "\n")
        let clock = ContinuousClock()
        var result = CleanResult(title: nil, blocks: [], removed: [])
        let elapsed = clock.measure { result = ScriptCleaner.clean(raw, options: CleanerOptions()) }
        #expect(elapsed < .seconds(1), "took \(elapsed)")
        #expect(spokenText(result).contains("Line 3999 of prose"))
        #expect(ScriptStats.wordCount(result.blocks) >= 4_000 * 4)
    }

    // MARK: Speaker labels

    private func spokenBlocks(_ result: CleanResult) -> [String] {
        result.blocks.compactMap { if case .spoken(let t) = $0 { return t } else { return nil } }
    }

    @Test func speakerLabelsAreStrippedWhenTheNameRepeats() {
        let r = clean("Paul: Hello there.\nAlex: Hi Paul.\nPaul: Great.\nAlex: Yes.")
        // Each labelled line is a new turn, so it starts its own block even with no blank line between turns.
        #expect(spokenBlocks(r) == ["Hello there.", "Hi Paul.", "Great.", "Yes."])
        #expect(!allText(r).contains("Paul:") && !allText(r).contains("Alex:"))
        let blank = clean("Paul: Hello there.\n\nAlex: Hi Paul.\n\nPaul: Great.\n\nAlex: Yes.")
        #expect(spokenBlocks(blank) == ["Hello there.", "Hi Paul.", "Great.", "Yes."])
    }

    @Test func fullNamesAndApostrophesAreSpeakerLabels() {
        let r = clean("Paul O'Malley: One.\n\nAlex Kim: Two.\n\nPaul O\u{2019}Malley: Three.\n\nAlex Kim: Four.\n\nPaul O'Malley: Five.")
        #expect(spokenBlocks(r) == ["One.", "Two.", "Three.", "Four.", "Five."])
        let titled = clean("Dr. Smith: Yes.\n\nMary-Jane Lee: No.\n\nDr. Smith: Maybe.\n\nMary-Jane Lee: Ok.\n\nALICE: Hi.\n\nALICE: Bye.")
        #expect(spokenBlocks(titled) == ["Yes.", "No.", "Maybe.", "Ok.", "Hi.", "Bye."])
    }

    @Test func timestampsAndBoldWrapAroundALabelAreStripped() {
        #expect(spokenBlocks(clean("[00:01] Paul: a\n\n[00:02] Alex: b\n\n[00:03] Paul: c\n\n[00:04] Alex: d")) == ["a", "b", "c", "d"])
        #expect(spokenBlocks(clean("(00:01) Paul: a\n\n(00:02) Paul: b")) == ["a", "b"])
        #expect(spokenBlocks(clean("Paul (00:12): a\n\nPaul (00:20): b")) == ["a", "b"])
        #expect(spokenBlocks(clean("Paul [01:02:33]: a\n\nPaul [01:02:40]: b")) == ["a", "b"])
        #expect(spokenBlocks(clean("**Paul:** a\n\n**Paul:** b")) == ["a", "b"])
        #expect(spokenBlocks(clean("**Paul**: a\n\n**Paul**: b")) == ["a", "b"])
        #expect(spokenBlocks(clean("__Paul:__ a\n\n__Paul:__ b")) == ["a", "b"])
        // A timestamp is not a label of its own, so a timestamp that is not counted does not leave a stray bracket behind.
        #expect(!allText(clean("[00:01] Paul: a\n\n[00:02] Paul: b")).contains("00:0"))
    }

    @Test func speakerLabelsAreStrippedAfterAListMarker() {
        let r = clean("- Paul: a\n- Paul: b")
        #expect(spokenBlocks(r) == ["a", "b"])
    }

    @Test func aLabelThatOccursOnceIsProse() {
        #expect(spokenText(clean("Paul: only once")) == "Paul: only once")
        #expect(spokenText(clean("Paul: only once\nAlex: me too")) == "Paul: only once Alex: me too")
    }

    @Test func commonNonNameLabelsAreKeptEvenWhenTheyRepeat() {
        #expect(spokenText(clean("Note: remember this.\n\nThen go on.")) == "Note: remember this.\nThen go on.")
        #expect(spokenBlocks(clean("Note: a\n\nNote: b")) == ["Note: a", "Note: b"])
        #expect(spokenBlocks(clean("WARNING: a\n\nwarning: b\n\nSummary: c\n\nSummary: d")).count == 4)
        #expect(clean("Note: a\n\nNote: b").removed.isEmpty)
    }

    @Test func aColonInsideASentenceIsNotALabel() {
        #expect(spokenText(clean("Steps are: one, two.")) == "Steps are: one, two.")
        #expect(spokenBlocks(clean("The plan: do it.\n\nThe plan: again.")) == ["The plan: do it.", "The plan: again."])
        // A lower-case start is not a name, and neither is a word with a digit or a long run of words.
        #expect(spokenBlocks(clean("paul: a\n\npaul: b")) == ["paul: a", "paul: b"])
        #expect(spokenBlocks(clean("Room 5: a\n\nRoom 5: b")) == ["Room 5: a", "Room 5: b"])
        #expect(spokenBlocks(clean("One Two Three Four Five: a\n\nOne Two Three Four Five: b")).count == 2)
        #expect(spokenBlocks(clean("One Two Three Four Five: a\n\nOne Two Three Four Five: b"))[0].hasPrefix("One Two"))
        // A time or a URL is not a label either.
        #expect(spokenBlocks(clean("Meet at 10:30 today.\n\nMeet at 10:30 tomorrow.")) == ["Meet at 10:30 today.", "Meet at 10:30 tomorrow."])
        #expect(spokenBlocks(clean("Paul:hello\n\nPaul:again")) == ["Paul:hello", "Paul:again"])
    }

    @Test func singleLetterLabelsAreNotSpeakers() {
        let r = clean("Q: x\nQ: y\nA: z\nA: w")
        #expect(spokenText(r) == "Q: x Q: y A: z A: w")
        #expect(r.removed.isEmpty)
    }

    @Test func aLabelOnItsOwnLineEndsTheParagraphAndIsRemoved() {
        let r = clean("Paul:\nHello there.\nAlex:\nHi.\nPaul:\nBye.")
        #expect(spokenBlocks(r) == ["Hello there.", "Hi.", "Bye."])
        // The same with a bold wrap.
        #expect(spokenBlocks(clean("**Paul:**\nOne.\n**Alex:**\nTwo.\n**Paul:**\nThree.")) == ["One.", "Two.", "Three."])
    }

    @Test func aLabelAloneOnItsLineIsOnlyASpeakerInATranscriptThatDoesThat() {
        // "Alex:" is heard once, but the transcript puts every label on its own line, so it is a speaker too.
        let r = clean("Paul:\nHello there.\nAlex:\nHi.\nPaul:\nBye.")
        #expect(r.removed.map(\.text) == ["Paul:", "Alex:"])
        // Headings written as a word and a colon are left alone when nothing repeats.
        let recipe = "Ingredients:\n- flour\n- eggs\n\nMethod:\nMix well.\n\nPaul: one-off remark"
        #expect(spokenText(clean(recipe)).contains("Ingredients:") && spokenText(clean(recipe)).contains("Method:") && spokenText(clean(recipe)).contains("Paul: one-off remark"))
        #expect(clean(recipe).removed.isEmpty)
        // A single repeated label alone on its line is not enough to start treating other names that way when they have text.
        #expect(spokenBlocks(clean("Paul:\nOne.\nPaul:\nTwo.\n\nAlex: Hi")).contains("Alex: Hi"))
    }

    @Test func eachSpeakerIsReportedOnceNotOncePerTurn() {
        let raw = (0..<50).map { $0 % 2 == 0 ? "Paul: line \($0)" : "Alex Kim: line \($0)" }.joined(separator: "\n")
        let r = clean(raw)
        let reported = r.removed.filter { $0.rule == "speakerLabels" }
        #expect(reported.count == 2)
        #expect(reported.map(\.text) == ["Paul:", "Alex Kim:"])
        #expect(r.removed.count == 2)
        #expect(spokenBlocks(r).prefix(3) == ["line 0", "line 1", "line 2"])
    }

    @Test func speakerLabelsCanBeSwitchedOff() {
        let raw = "Paul: Hello there.\nAlex: Hi Paul.\nPaul: Great.\nAlex: Yes."
        let r = clean(raw, CleanerOptions(speakerLabels: false))
        #expect(spokenText(r) == "Paul: Hello there. Alex: Hi Paul. Paul: Great. Alex: Yes.")
        #expect(r.removed.isEmpty)
    }

    @Test func aLabelThatNeedsTwoLinesIsCountedAfterOtherRulesHaveRun() {
        // The second "Paul:" sits inside a code fence, which is removed first, so the one left in the prose is a one-off.
        let r = clean("Paul: only here\n\n```\nPaul: in code\n```")
        #expect(spokenText(r) == "Paul: only here")
    }

    @Test func aLargeTranscriptCleansQuickly() {
        let raw = (0..<20_000).map { i in
            let who = ["Paul O'Malley", "Alex Kim", "Sam"][i % 3]
            return "[00:\(String(format: "%02d", i % 60))] \(who): This is turn number \(i), said at some length with a comma, and a stop."
        }.joined(separator: "\n")
        let r = clean(raw)
        #expect(r.removed.filter { $0.rule == "speakerLabels" }.count == 3)
        #expect(spokenText(r).hasPrefix("This is turn number 0"))
        #expect(!spokenText(r).contains("Alex Kim:"))
    }
}
