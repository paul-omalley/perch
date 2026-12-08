import Foundation
import Testing
@testable import RemapperCore

/// The words and choices the Teleprompter settings page builds from plain values (Task 11): the "finish in N minutes" field, pace and time
/// words, the library's groups and each script's menu, the "what was removed" summary and the speech model rows.
@Suite struct TeleprompterPageModelTests {
    // MARK: Finish in N minutes

    @Test func minutesAreReadAsWholeDecimalOrMinutesAndSeconds() {
        #expect(TeleprompterPageText.minutes(from: "5") == 5)
        #expect(TeleprompterPageText.minutes(from: " 10 ") == 10)
        #expect(TeleprompterPageText.minutes(from: "4.5") == 4.5)
        #expect(TeleprompterPageText.minutes(from: "4,5") == 4.5)
        #expect(TeleprompterPageText.minutes(from: "4:30") == 4.5)
        #expect(TeleprompterPageText.minutes(from: "0:45") == 0.75)
        #expect(TeleprompterPageText.minutes(from: "12 min") == 12)
    }

    @Test func minutesThatMakeNoSenseAreRefused() {
        for text in ["", "  ", "abc", "0", "0:00", "-3", "4:75", "4:3:2", "1e3", "601", "nan", "inf", "4:", ":30", "5..5"] {
            #expect(TeleprompterPageText.minutes(from: text) == nil, "\"\(text)\"")
        }
        #expect(TeleprompterPageText.minutes(from: "600") == 600, "ten hours is the most")
    }

    @Test func finishingInATimeGivesThePaceAndSaysWhenItHitsALimit() {
        let fits = TeleprompterPageText.finish(minutes: 10, words: 1500)
        #expect(fits?.wpm == 150 && fits?.note == "That is 150 words a minute.")
        let fast = TeleprompterPageText.finish(minutes: 2, words: 1500)
        #expect(fast?.wpm == 300 && fast?.note == "The fastest pace is 300 words a minute, so the script takes about 5 minutes.")
        let slow = TeleprompterPageText.finish(minutes: 10, words: 100)
        #expect(slow?.wpm == 60 && slow?.note == "The slowest pace is 60 words a minute, so the script takes about 2 minutes.")
        #expect(TeleprompterPageText.finish(minutes: 5, words: 0) == nil, "nothing to read, nothing to work out")
        // The pace is the one TeleprompterRun works out.
        #expect(TeleprompterPageText.finish(minutes: 7, words: 1000)?.wpm == TeleprompterRun.wpm(forFinishingIn: 7, words: 1000))
    }

    // MARK: Pace, time and words

    @Test func paceTimeAndWordCountsReadNaturally() {
        #expect(TeleprompterPageText.wpm(150) == "150 words a minute")
        #expect(TeleprompterPageText.words(1) == "1 word" && TeleprompterPageText.words(0) == "0 words")
        #expect(TeleprompterPageText.words(1240) == "1,240 words" && TeleprompterPageText.words(1_234_567) == "1,234,567 words")
        #expect(TeleprompterPageText.duration(seconds: 0) == "no time")
        #expect(TeleprompterPageText.duration(seconds: 30) == "under a minute")
        #expect(TeleprompterPageText.duration(seconds: 70) == "about 1 minute")
        #expect(TeleprompterPageText.duration(seconds: 150) == "about 3 minutes")
        #expect(TeleprompterPageText.duration(seconds: 3600) == "about 1 hour")
        #expect(TeleprompterPageText.duration(seconds: 3900) == "about 1 hour 5 minutes")
        #expect(TeleprompterPageText.duration(seconds: 7260) == "about 2 hours 1 minute")
        #expect(TeleprompterPageText.duration(seconds: .nan) == "no time" && TeleprompterPageText.duration(seconds: -5) == "no time")
        #expect(TeleprompterPageText.summary(words: 1240, wpm: 150) == "1,240 words, about 8 minutes at 150 words a minute")
        #expect(TeleprompterPageText.summary(words: 0, wpm: 150) == "Nothing to read")
    }

    // MARK: What was removed

    @Test func theRemovedSummaryCountsEachRuleInTheCleanersOrder() {
        #expect(TeleprompterPageText.removedSummary([]) == "Nothing was removed.")
        let items = [RemovedItem(rule: "tagsAndTasks", text: "#a"), RemovedItem(rule: "comments", text: "x"), RemovedItem(rule: "frontMatter", text: "title: A"),
                     RemovedItem(rule: "comments", text: "y"), RemovedItem(rule: "callouts", text: "[!note]"), RemovedItem(rule: "tagsAndTasks", text: "- [ ] b"),
                     RemovedItem(rule: "comments", text: "z")]
        #expect(TeleprompterPageText.removedSummary(items) == "Removed the front matter, 3 comments, 1 callout and 2 tags, tasks or footnotes.")
        #expect(TeleprompterPageText.removedSummary([RemovedItem(rule: "wikiLinks", text: "![[a]]")]) == "Removed 1 embed.")
        #expect(TeleprompterPageText.removedSummary([RemovedItem(rule: "codeAndQueries", text: "x"), RemovedItem(rule: "codeAndQueries", text: "y")])
                == "Removed 2 code or query blocks.")
        #expect(TeleprompterPageText.removedSummary([RemovedItem(rule: "markdown", text: "![a](b)"), RemovedItem(rule: "relatedSections", text: "## Links"),
                                                     RemovedItem(rule: "someday", text: "?")])
                == "Removed 1 image or link reference, 1 related or links section and 1 other item.")
        #expect(TeleprompterPageText.removedSummary([RemovedItem(rule: "speakerLabels", text: "Paul:"), RemovedItem(rule: "speakerLabels", text: "Alex:")])
                == "Removed 2 speaker names.")
        #expect(TeleprompterPageText.removedSummary([RemovedItem(rule: "relatedSections", text: "## Links"), RemovedItem(rule: "speakerLabels", text: "Paul:")])
                == "Removed 1 related or links section and 1 speaker name.")
        // Each item's heading in the list.
        #expect(TeleprompterPageText.ruleTitle("frontMatter") == "Front matter" && TeleprompterPageText.ruleTitle("wikiLinks") == "Embed")
        #expect(TeleprompterPageText.ruleTitle("someday") == "Other")
        #expect(TeleprompterPageText.ruleTitle("speakerLabels") == "Speaker label")
    }

    @Test func theCleaningRowsNameTheirTitlesAsAList() {
        #expect(TeleprompterPageText.orList(["Script", "Say"]) == "Script or Say")
        #expect(TeleprompterPageText.orList(["Related", "Links", "References"]) == "Related, Links or References")
        #expect(TeleprompterPageText.orList(["Notes"]) == "Notes")
        #expect(TeleprompterPageText.orList([]) == "(none set)")
    }

    // MARK: The library

    private func script(_ title: String, source: String? = nil, pinned: Bool = false) -> ScriptSummary {
        ScriptSummary(StoredScript(title: title, raw: "words", sourcePath: source, pinned: pinned, lastOpened: Date(timeIntervalSince1970: 1_000)),
                      sourceExists: true)
    }

    @Test func aSummaryKeepsWhatTheListShowsAndNotTheText() {
        let full = StoredScript(title: "Talk", raw: String(repeating: "word ", count: 1000), sourcePath: "/x/t.md", useRaw: true, pinned: true,
                                lastOpened: Date(timeIntervalSince1970: 5))
        let s = ScriptSummary(full, sourceExists: false)
        #expect(s.id == full.id && s.title == "Talk" && s.sourcePath == "/x/t.md" && s.pinned && s.useRaw && !s.sourceExists)
        #expect(s.lastOpened == Date(timeIntervalSince1970: 5) && s.rawWordCount == 1000)
    }

    @Test func theLibraryIsGroupedPinnedThenFilesThenPastedKeepingTheOrder() {
        let a = script("A pasted"), b = script("B file", source: "/x/b.md"), c = script("C pinned file", source: "/x/c.md", pinned: true)
        let d = script("D pinned paste", pinned: true), e = script("E file", source: "/x/e.md")
        let groups = TeleprompterLibraryGroups.make([a, b, c, d, e])
        #expect(groups.map(\.id) == ["pinned", "files", "recent"])
        #expect(groups.map(\.title) == ["Pinned", "From files", "Pasted (recent)"])
        #expect(groups[0].scripts.map(\.title) == ["C pinned file", "D pinned paste"])
        #expect(groups[1].scripts.map(\.title) == ["B file", "E file"])
        #expect(groups[2].scripts.map(\.title) == ["A pasted"])
        #expect(TeleprompterLibraryGroups.make([b]).map(\.id) == ["files"], "empty groups are left out")
        #expect(TeleprompterLibraryGroups.make([]).isEmpty)
    }

    @Test func eachScriptsMenuOffersWhatItCanDo() {
        let pasted = TeleprompterScriptMenu.entries(script("A"))
        #expect(pasted.flattenedIDs() == ["rename", "pin", "delete"])
        #expect(pasted.first == .item(id: "rename", title: "Rename"))
        #expect(pasted.last == .item(id: "delete", title: "Delete…", destructive: true))
        let file = TeleprompterScriptMenu.entries(script("B", source: "/x/b.md", pinned: true))
        #expect(file.flattenedIDs() == ["rename", "pin", "reload", "reveal", "delete"])
        #expect(file.contains(.item(id: "pin", title: "Unpin")) && file.contains(.item(id: "reload", title: "Reload from file")))
        #expect(file.contains(.item(id: "reveal", title: "Show the file in Finder")))
    }

    @Test func theSourceLineSaysWhereAScriptCameFrom() {
        #expect(TeleprompterPageText.source(path: nil, home: "/Users/p", exists: true) == "Pasted text")
        #expect(TeleprompterPageText.source(path: "/Users/p/Notes/Talk.md", home: "/Users/p", exists: true) == "~/Notes/Talk.md")
        #expect(TeleprompterPageText.source(path: "/Users/pa/Talk.md", home: "/Users/p", exists: true) == "/Users/pa/Talk.md", "only the home folder itself becomes ~")
        #expect(TeleprompterPageText.source(path: "/Volumes/X/Talk.md", home: "/Users/p", exists: false)
                == "/Volumes/X/Talk.md (the file is missing, so the stored copy is used)")
    }

    @Test func aPastedScriptSaysWhenItWillBeRemoved() {
        let opened = Date(timeIntervalSince1970: 1_000_000)
        let day = 86_400.0
        #expect(TeleprompterPageText.recentNote(lastOpened: opened, now: opened) == "Removed in 30 days unless you pin it")
        #expect(TeleprompterPageText.recentNote(lastOpened: opened, now: opened + 18 * day) == "Removed in 12 days unless you pin it")
        #expect(TeleprompterPageText.recentNote(lastOpened: opened, now: opened + 29.2 * day) == "Removed in 1 day unless you pin it")
        #expect(TeleprompterPageText.recentNote(lastOpened: opened, now: opened + 31 * day) == "Removed when Perch next starts unless you pin it")
        #expect(TeleprompterPageText.recentNote(lastOpened: opened + day, now: opened) == "Removed in 30 days unless you pin it", "a clock that went back")
    }

    // MARK: Voice status line

    @Test func theVoiceStatusLineDropsTheNeedsAModelWarningOnceOneIsInstalled() {
        let needs = TeleprompterVoiceStatusText.Status.failed(VoiceFollowCore.needsModelMessage)
        let installed = TeleprompterVoiceStatusText.line(needs, installed: ["small.en"], chosen: "small.en")
        #expect(installed.text == TeleprompterVoiceStatusText.ready && !installed.warning)
        let none = TeleprompterVoiceStatusText.line(needs, installed: [], chosen: "small.en")
        #expect(none.text == TeleprompterVoiceStatusText.noModel && !none.warning)
        let other = TeleprompterVoiceStatusText.line(needs, installed: ["base.en"], chosen: "small.en")
        #expect(other.text == TeleprompterVoiceStatusText.chosenMissing && !other.warning)
        // A real failure stays, model or not.
        let denied = TeleprompterVoiceStatusText.line(.failed("The microphone is not allowed"), installed: ["small.en"], chosen: "small.en")
        #expect(denied.text == "The microphone is not allowed" && denied.warning)
        #expect(TeleprompterVoiceStatusText.line(.listening, installed: ["small.en"], chosen: "small.en").text == "Listening")
        #expect(TeleprompterVoiceStatusText.line(.preparing("Loading the model"), installed: [], chosen: "small.en").text == "Loading the model")
        #expect(TeleprompterVoiceStatusText.isNeedsModel(needs) && !TeleprompterVoiceStatusText.isNeedsModel(.idle))
    }

    // MARK: Cleaning changes keep the place

    @Test func changingACleaningRuleKeepsThePlaceOnTheSameWords() {
        // Switching Markdown stripping off adds the image and link words, so index 12 would point at other text without the carry.
        let raw = "![chart](a.png) **Intro** here we go now. [Docs](https://x.y) Then the second part of the talk begins with this sentence about pricing and value for the customer."
        let on = CleanerOptions(), off = CleanerOptions(markdown: false)
        let before = ScriptStats.spokenWords(TeleprompterBlocks.blocks(raw: raw, useRaw: false, options: on).blocks)
        let after = ScriptStats.spokenWords(TeleprompterBlocks.blocks(raw: raw, useRaw: false, options: off).blocks)
        #expect(before.count != after.count, "the rule changes the word count (\(before.count) then \(after.count))")
        let at = 12.0
        let carried = PositionCarry.position(afterReloading: before, new: after, oldPosition: at)
        #expect(after[Int(carried)] == before[Int(at)], "\(before[Int(at)]) stays under the reading line, not \(after[Int(at)])")
        #expect(Array(after[Int(carried)..<Int(carried) + 5]) == Array(before[12..<17]))
    }

    // MARK: Speech models

    @Test func eachModelRowGivesItsSizeBeforeTheDownload() {
        let small = WhisperModelCatalog.model(id: "small.en")!
        #expect(TeleprompterModelText.supporting(small, installed: false, installedSize: nil, progress: nil) == "Download about 487 MB")
        #expect(TeleprompterModelText.supporting(small, installed: false, installedSize: nil, progress: 0.424) == "Downloading, 42%")
        #expect(TeleprompterModelText.supporting(small, installed: true, installedSize: "about 512 MB", progress: nil) == "Installed, about 512 MB on disk")
        #expect(TeleprompterModelText.supporting(small, installed: true, installedSize: nil, progress: nil) == "Installed")
        #expect(TeleprompterModelText.chosen(setting: "") == "small.en" && TeleprompterModelText.chosen(setting: "nonsense") == "small.en")
        #expect(TeleprompterModelText.chosen(setting: "base.en") == "base.en")
        #expect(TeleprompterModelText.isRecommended("small.en") && !TeleprompterModelText.isRecommended("tiny.en"))
    }
}
