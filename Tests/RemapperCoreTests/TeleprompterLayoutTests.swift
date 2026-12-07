import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterLayoutTests {
    // Three lines of words: words 0-3 on y 10, 4-6 on y 40, 7-8 on y 70; the end is at 100.
    private let map = ScrollLineMap(wordYs: [10, 10, 10, 10, 40, 40, 40, 70, 70], endY: 100)

    @Test func lineMapCollapsesWordsOnTheSameLine() {
        #expect(map.lines == [.init(firstWord: 0, y: 10), .init(firstWord: 4, y: 40), .init(firstWord: 7, y: 70)])
        #expect(map.wordCount == 9)
        #expect(map.endY == 100)
    }

    @Test func lineMapInterpolatesSmoothlyBetweenLineStarts() {
        #expect(map.y(at: 0) == 10)
        #expect(map.y(at: 2) == 25)        // halfway through the first line's four words
        #expect(map.y(at: 4) == 40)
        #expect(map.y(at: 5.5) == 55)
        #expect(map.y(at: 7) == 70)
        #expect(map.y(at: 8) == 85)        // the last line runs on to the end
        #expect(map.y(at: 9) == 100)
    }

    @Test func lineMapClampsAndIgnoresBadPositions() {
        #expect(map.y(at: -5) == 10)
        #expect(map.y(at: 50) == 100)
        #expect(map.y(at: .nan) == 10)
        #expect(map.y(at: .infinity) == 100)
        #expect(map.y(at: -.infinity) == 10)
    }

    @Test func positionAtYInvertsTheMap() {
        for p in stride(from: 0.0, through: 9.0, by: 0.25) {
            let y = map.y(at: p)
            #expect(abs(map.position(atY: y) - p) < 1e-9, "position \(p)")
        }
        #expect(map.position(atY: -100) == 0)
        #expect(map.position(atY: 1000) == 9)
        #expect(map.position(atY: .nan) == 0)
    }

    @Test func emptyMapIsSafe() {
        let empty = ScrollLineMap(wordYs: [], endY: 0)
        #expect(empty.lines.isEmpty)
        #expect(empty.y(at: 3) == 0)
        #expect(empty.position(atY: 50) == 0)
        #expect(ScrollLineMap.empty.wordCount == 0)
    }

    @Test func lineMapToleratesOddInput() {
        // A y that goes backwards (it should not) is held at the line above, and a non-finite y too; the end is never above the last line.
        let odd = ScrollLineMap(wordYs: [10, 5, .nan, 30], endY: 20)
        #expect(odd.lines == [.init(firstWord: 0, y: 10), .init(firstWord: 3, y: 30)])
        #expect(odd.endY == 30)
        #expect(odd.y(at: 4) == 30)
        #expect(odd.position(atY: 30) == 4)      // the flat last stretch reads as the end
        let one = ScrollLineMap(wordYs: [12], endY: 40)
        #expect(one.y(at: 0.5) == 26)
        #expect(one.position(atY: 26) == 0.5)
    }

    @Test func longMapIsFast() {
        var ys: [Double] = []
        for i in 0..<20_000 { ys.append(Double(i / 8) * 30) }
        let big = ScrollLineMap(wordYs: ys, endY: Double(20_000 / 8) * 30 + 30)
        let start = Date()
        var total = 0.0
        for i in 0..<20_000 { total += big.y(at: Double(i) + 0.5) + big.position(atY: Double(i) * 3) }
        #expect(total > 0)
        #expect(Date().timeIntervalSince(start) < 1)
    }

    // MARK: Sentences and sections

    private let blocks: [ScriptBlock] = [
        .heading(level: 1, text: "Welcome"),
        .spoken(text: "Hello there. This is me!"),          // words 0-4, sentences at 0 and 2
        .direction(text: "pause"),
        .spoken(text: "Are you ready? \"Yes.\" Good"),      // words 5-9, sentences at 5, 8, 9
        .heading(level: 2, text: "Part two"),
        .spoken(text: "And now (the end.) Fin"),            // words 10-14, sentences at 10, 14
        .heading(level: 2, text: "Empty tail"),
    ]

    @Test func sentenceStartsFollowBlocksAndEndPunctuation() {
        #expect(ScriptStats.wordCount(blocks) == 15)
        #expect(ScriptNavigation.sentenceStarts(blocks) == [0, 2, 5, 8, 9, 10, 14])
        #expect(ScriptNavigation.sentenceStarts([]) == [])
        #expect(ScriptNavigation.sentenceStarts([.direction(text: "x"), .heading(level: 1, text: "y")]) == [])
    }

    @Test func sectionsPointAtTheirFirstSpokenWord() {
        let s = ScriptNavigation.sections(blocks)
        #expect(s == [.init(title: "Welcome", level: 1, word: 0), .init(title: "Part two", level: 2, word: 10), .init(title: "Empty tail", level: 2, word: 15)])
    }

    @Test func jumpForwardGoesToTheNextStop() {
        let stops = [0, 2, 5, 8, 9, 10, 14]
        #expect(ScriptNavigation.target(from: 0, stops: stops, steps: 1, wordCount: 15) == 2)
        #expect(ScriptNavigation.target(from: 2.5, stops: stops, steps: 1, wordCount: 15) == 5)
        #expect(ScriptNavigation.target(from: 2, stops: stops, steps: 2, wordCount: 15) == 8)
        #expect(ScriptNavigation.target(from: 1, stops: stops, steps: 100, wordCount: 15) == 14)
        // Nothing ahead: stay where you are.
        #expect(ScriptNavigation.target(from: 14.5, stops: stops, steps: 1, wordCount: 15) == 14.5)
    }

    @Test func jumpBackGoesToTheSentenceStartThenThePreviousOne() {
        let stops = [0, 2, 5, 8, 9, 10, 14]
        // Well into a sentence: back to its start.
        #expect(ScriptNavigation.target(from: 6.5, stops: stops, steps: -1, wordCount: 15) == 5)
        // At (or less than a word into) the start: the one before.
        #expect(ScriptNavigation.target(from: 5, stops: stops, steps: -1, wordCount: 15) == 2)
        #expect(ScriptNavigation.target(from: 5.4, stops: stops, steps: -1, wordCount: 15) == 2)
        #expect(ScriptNavigation.target(from: 6.5, stops: stops, steps: -2, wordCount: 15) == 2)
        #expect(ScriptNavigation.target(from: 6.5, stops: stops, steps: -50, wordCount: 15) == 0)
        #expect(ScriptNavigation.target(from: 0.5, stops: stops, steps: -1, wordCount: 15) == 0)
    }

    @Test func jumpIsSafeWithNoStopsOrBadInput() {
        #expect(ScriptNavigation.target(from: 3, stops: [], steps: 1, wordCount: 10) == 3)
        #expect(ScriptNavigation.target(from: 3, stops: [], steps: -1, wordCount: 10) == 0)
        #expect(ScriptNavigation.target(from: 3, stops: [0, 5], steps: 0, wordCount: 10) == 3)
        #expect(ScriptNavigation.target(from: .nan, stops: [0, 5], steps: 1, wordCount: 10) == 5)
        #expect(ScriptNavigation.target(from: 99, stops: [0, 5], steps: -1, wordCount: 10) == 5)
        #expect(ScriptNavigation.target(from: 0, stops: [0, 5], steps: Int.max, wordCount: 10) == 5)
        #expect(ScriptNavigation.target(from: 9, stops: [0, 5], steps: Int.min, wordCount: 10) == 0)
    }

    // MARK: Countdown, frame clock, progress, saving

    @Test func countdownCountsThreeTwoOneThenEnds() {
        #expect(TeleprompterCountdown.value(elapsed: 0) == 3)
        #expect(TeleprompterCountdown.value(elapsed: 0.99) == 3)
        #expect(TeleprompterCountdown.value(elapsed: 1) == 2)
        #expect(TeleprompterCountdown.value(elapsed: 2.5) == 1)
        #expect(TeleprompterCountdown.value(elapsed: 3) == nil)
        #expect(TeleprompterCountdown.value(elapsed: 1000) == nil)
        #expect(TeleprompterCountdown.value(elapsed: -1) == 3)
        #expect(TeleprompterCountdown.value(elapsed: .nan) == nil)
    }

    @Test func frameDeltaIsFiniteAndHeldToAQuarterSecond() {
        #expect(FrameClock.delta(from: nil, to: 100) == 0)
        #expect(abs(FrameClock.delta(from: 100, to: 100.016) - 0.016) < 1e-9)
        #expect(FrameClock.delta(from: 100, to: 160) == 0.25)       // after a stall or sleep
        #expect(FrameClock.delta(from: 100, to: 99) == 0)
        #expect(FrameClock.delta(from: .nan, to: 1) == 0)
        #expect(FrameClock.delta(from: 1, to: .infinity) == 0)
    }

    @Test func progressAndClock() {
        let p = TeleprompterProgress(position: 75, wordCount: 150, totalSeconds: 60)
        #expect(p.fraction == 0.5)
        #expect(p.elapsed == 30)
        #expect(p.remaining == 30)
        let none = TeleprompterProgress(position: 3, wordCount: 0, totalSeconds: 0)
        #expect(none.fraction == 0 && none.elapsed == 0 && none.remaining == 0)
        let odd = TeleprompterProgress(position: .nan, wordCount: 10, totalSeconds: .infinity)
        #expect(odd.fraction == 0 && odd.elapsed == 0 && odd.remaining == 0)
        let past = TeleprompterProgress(position: 20, wordCount: 10, totalSeconds: 40)
        #expect(past.fraction == 1 && past.remaining == 0)
        #expect(TeleprompterProgress.clock(0) == "0:00")
        #expect(TeleprompterProgress.clock(59.6) == "1:00")
        #expect(TeleprompterProgress.clock(125) == "2:05")
        #expect(TeleprompterProgress.clock(3725) == "1:02:05")
        #expect(TeleprompterProgress.clock(-5) == "0:00")
        #expect(TeleprompterProgress.clock(.nan) == "0:00")
    }

    @Test func totalSecondsFromTheCachedWordCountMatchesScriptStats() {
        let blocks: [ScriptBlock] = [.heading(level: 1, text: "Intro"), .spoken(text: "one two  three"), .direction(text: "pause"), .spoken(text: "four five")]
        for wpm in [-5, 0, 60, 150, 300] {
            #expect(TeleprompterProgress.totalSeconds(wordCount: ScriptStats.wordCount(blocks), wpm: wpm) == ScriptStats.seconds(blocks: blocks, wpm: wpm))
        }
        #expect(TeleprompterProgress.totalSeconds(wordCount: 150, wpm: 150) == 60)
        #expect(TeleprompterProgress.totalSeconds(wordCount: 0, wpm: 150) == 0)
        #expect(TeleprompterProgress.totalSeconds(wordCount: -3, wpm: 150) == 0)
    }

    @Test func positionSavesAreSpacedOut() {
        var saver = PositionSaveDebounce(saved: 0, at: 0)
        #expect(saver.shouldSave(position: 0, now: 100) == false)          // nothing moved
        #expect(saver.shouldSave(position: 3, now: 1) == false)            // moved, but too soon
        #expect(saver.shouldSave(position: 3, now: 5) == true)
        #expect(saver.shouldSave(position: 4, now: 6) == false)
        #expect(saver.shouldSave(position: 4, now: 10.5) == true)
        saver.markSaved(position: 9, now: 11)
        #expect(saver.shouldSave(position: 9, now: 30) == false)
        #expect(saver.shouldSave(position: .nan, now: 40) == false)
    }

    // MARK: Blocks

    @Test func rawTextBecomesParagraphsWithNoCleaning() {
        let raw = "---\ntitle: Talk\n---\n\nFirst  [[line]]\nstill first\n\n\n#tag second\n"
        let r = TeleprompterBlocks.blocks(raw: raw, useRaw: true, options: CleanerOptions())
        #expect(r.title == nil)
        #expect(r.blocks == [.spoken(text: "--- title: Talk ---"), .spoken(text: "First [[line]] still first"), .spoken(text: "#tag second")])
        #expect(TeleprompterBlocks.blocks(raw: " \n\n ", useRaw: true, options: CleanerOptions()).blocks == [])
    }

    @Test func cleanedTextUsesTheCleaner() {
        let raw = "---\ntitle: Talk\n---\nHello [pause] world"
        let r = TeleprompterBlocks.blocks(raw: raw, useRaw: false, options: CleanerOptions())
        let expected = ScriptCleaner.clean(raw, options: CleanerOptions())
        #expect(r.title == expected.title)
        #expect(r.blocks == expected.blocks)
        #expect(r.title == "Talk")
    }
}
