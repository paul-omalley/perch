import Foundation
@testable import RemapperCore
import Testing

/// The pure parts of opening, saving and capping scripts off the main thread (the final fix wave): the one size cap, the built script, which
/// script an open means, whether its file is read again, the ticket rules, the coalescing writer's order, and the saved place on the page.
@Suite("Teleprompter opening and saving")
struct TeleprompterOpeningTests {
    // MARK: The one cap

    @Test func everyWayInSharesOneCapOfAMegabyteOfUTF8() {
        #expect(ScriptLimits.maximumTextBytes == 1_000_000)
        #expect(TeleprompterAutomation.textLimitBytes == ScriptLimits.maximumTextBytes)
        #expect(ScriptLimits.problem(String(repeating: "a", count: 1_000_000)) == nil)
        #expect(ScriptLimits.problem(String(repeating: "a", count: 1_000_001)) == ScriptLimits.tooLongMessage)
        // Bytes, not characters.
        #expect(ScriptLimits.problem(String(repeating: "\u{00E9}", count: 500_000)) == nil)
        #expect(ScriptLimits.problem(String(repeating: "\u{00E9}", count: 500_000) + "a") != nil)
        #expect(ScriptLimits.tooLongMessage == "That script is too long to load (the limit is 1 MB of text)")
        #expect(ImportError.tooLong.errorDescription == ScriptLimits.tooLongMessage)
    }

    // MARK: Building

    @Test func aBuiltScriptHoldsTheBlocksWordsStopsAndSectionsOnce() {
        let raw = "# One\n\nHello there. How are you?\n\n# Two\n\nFine thanks."
        let built = BuiltScript.build(raw: raw, useRaw: false, options: CleanerOptions())
        let blocks = TeleprompterBlocks.blocks(raw: raw, useRaw: false, options: CleanerOptions()).blocks
        #expect(built.blocks == blocks)
        #expect(built.spokenWords == ScriptStats.spokenWords(blocks))
        #expect(built.wordCount == built.spokenWords.count)
        #expect(built.sentenceStops == ScriptNavigation.sentenceStarts(blocks))
        #expect(built.paragraphStops == ScriptNavigation.paragraphStarts(blocks))
        #expect(built.sections == ScriptNavigation.sections(blocks))
        #expect(built.useRaw == false && built.options == CleanerOptions())
        #expect(BuiltScript.empty.wordCount == 0 && BuiltScript.empty.blocks.isEmpty)
    }

    @Test func aTitleComesFromTheNoteOrItsFirstWords() {
        #expect(BuiltScript.title(for: "---\ntitle: My talk\n---\nHello", options: CleanerOptions()) == "My talk")
        #expect(BuiltScript.title(for: "one two three four five six seven", options: CleanerOptions()) == "one two three four five six")
        #expect(BuiltScript.title(for: "   ", options: CleanerOptions()) == "Untitled script")
    }

    // MARK: Which script an open means

    private func script(_ title: String, opened: TimeInterval, path: String? = nil) -> StoredScript {
        StoredScript(title: title, raw: "words", sourcePath: path, lastOpened: Date(timeIntervalSince1970: opened))
    }

    @Test func theMostRecentIsTheFirstInTheLibrarysOrder() {
        let a = script("A", opened: 10), b = script("B", opened: 20)
        #expect(ScriptOpening.pick(.mostRecent, from: [b, a]) == .success(b))
        #expect(ScriptOpening.pick(.mostRecent, from: []) == .failure(.empty))
    }

    @Test func anIdOrANameIsMatchedAsAutomationMatchesIt() {
        let a = script("Keynote", opened: 10), b = script("Workshop", opened: 20)
        #expect(ScriptOpening.pick(.id(a.id), from: [b, a]) == .success(a))
        #expect(ScriptOpening.pick(.id(UUID().uuidString), from: [b, a]) == .failure(.notFound))
        #expect(ScriptOpening.pick(.match(name: "work", id: nil), from: [b, a]) == .success(b))
        if case .failure(.automation(let e)) = ScriptOpening.pick(.match(name: "nothing", id: nil), from: [b, a]) {
            #expect(e.kind == .notFound)
        } else { Issue.record("expected an automation error") }
    }

    @Test func theLibraryEntryForAnImportedFileIsFoundByItsPath() {
        let a = script("A", opened: 10, path: "/Users/p/a.md"), b = script("B", opened: 20)
        #expect(ScriptOpening.existing(sourcePath: "/Users/p/a.md", in: [b, a]) == a)
        #expect(ScriptOpening.existing(sourcePath: "/Users/p/other.md", in: [b, a]) == nil)
    }

    // MARK: Whether the file is read again

    @Test func aSourcedScriptIsReadAgainOnlyWhenItsFileChanged() {
        let when = Date(timeIntervalSince1970: 1_000)
        var s = StoredScript(title: "T", raw: "r", sourcePath: "/a.md", sourceModified: when)
        #expect(ScriptOpening.sourceCheck(s, fileModified: when, canReimport: true) == .current)
        #expect(ScriptOpening.sourceCheck(s, fileModified: when.addingTimeInterval(5), canReimport: true) == .reload)
        #expect(ScriptOpening.sourceCheck(s, fileModified: when.addingTimeInterval(5), canReimport: false) == .current)
        #expect(ScriptOpening.sourceCheck(s, fileModified: nil, canReimport: true) == .missing)
        s.sourcePath = nil
        #expect(ScriptOpening.sourceCheck(s, fileModified: nil, canReimport: true) == .current)
    }

    // MARK: Tickets

    @Test func anOpenTicketIsLatestUntilAnythingElseBegins() {
        var tracker = ReloadTracker()
        let open = tracker.begin(scriptID: "")
        #expect(tracker.isLatest(open))
        let next = tracker.begin(scriptID: "")
        #expect(!tracker.isLatest(open) && tracker.isLatest(next))
        tracker.invalidate()
        #expect(!tracker.isLatest(next))
    }

    // MARK: The coalescing writer

    private func s(_ id: String, _ position: Double) -> StoredScript {
        StoredScript(id: id, title: "T", raw: "r", position: position, lastOpened: Date(timeIntervalSince1970: 0))
    }

    @Test func theLatestSaveOfAScriptWinsAndKeepsItsPlaceInTheQueue() {
        let a = UUID().uuidString, b = UUID().uuidString
        var w = PendingLibraryWrites()
        let first = w.save(s(a, 1)), second = w.save(s(b, 1)), third = w.save(s(a, 2))
        #expect(first && !second && !third)       // only the first write asks for a drain
        let drained = w.take(), again = w.take()
        #expect(drained == [.save(s(a, 2)), .save(s(b, 1))])
        #expect(again.isEmpty)
        let afterDrain = w.save(s(a, 3))
        #expect(afterDrain)                        // drained, so the next write asks again
    }

    @Test func aDeleteDropsThatScriptsPendingSaveAndKeepsTheOrder() {
        let a = UUID().uuidString, b = UUID().uuidString
        var w = PendingLibraryWrites()
        _ = w.save(s(a, 1)); _ = w.save(s(b, 1))
        _ = w.delete(id: a)
        let one = w.take()
        #expect(one == [.save(s(b, 1)), .delete(a)])
        // A save after the delete is written after it.
        _ = w.delete(id: b); _ = w.save(s(b, 5))
        let two = w.take()
        #expect(two == [.delete(b), .save(s(b, 5))])
    }

    // MARK: Start from the top

    @Test func theSavedPlaceReadsAsAPercentage() {
        #expect(TeleprompterPageText.place(position: 0, wordCount: 100) == "At the top")
        #expect(TeleprompterPageText.place(position: 42, wordCount: 100) == "Resume at 42%")
        #expect(TeleprompterPageText.place(position: 0.4, wordCount: 100) == "Resume at 1%")
        #expect(TeleprompterPageText.place(position: 99.9, wordCount: 100) == "Resume at 99%")
        #expect(TeleprompterPageText.place(position: 100, wordCount: 100) == "At the end")
        #expect(TeleprompterPageText.place(position: 5, wordCount: 0) == "Nothing to read")
        #expect(TeleprompterPageText.place(position: .nan, wordCount: 10) == "At the top")
    }

    @Test func startingFromTheTopKeepsTheModeAndTheRunState() {
        var run = TeleprompterRun(mode: .pace)
        run.loadScript(position: 40)
        run.play()
        run.seek(to: TeleprompterRun.top, wordCount: 100)
        #expect(run.position == 0 && run.isRunning && run.mode == .pace)
        run.seek(to: TeleprompterRun.end(wordCount: 100), wordCount: 100)
        #expect(run.position == 100)
    }

    // MARK: Small rulings

    @Test func snapToTopIsOffByDefault() {
        #expect(TeleprompterSettings().snapToTop == false)
    }

    @Test func theVoiceFlashSaysWhereToDownloadAModel() {
        #expect(VoiceFollowCore.needsModelFlash == "Download a speech model first (Teleprompter settings, Voice).")
    }
}
