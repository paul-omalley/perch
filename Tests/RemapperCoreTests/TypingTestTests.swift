import Foundation
import Testing
@testable import RemapperCore

@Suite("Typing test")
struct TypingTestTests {
    private func near(_ a: Double, _ b: Double, _ e: Double) -> Bool { abs(a - b) <= e }
    private func type(_ s: inout TypingSession, _ text: String, from start: Double, step: Double) {
        var t = start
        for c in text { s.type(c, at: t); t += step }
    }

    // MARK: Words

    @Test func wordListIsAThousandPlainLowerCaseUniqueWords() {
        let all = TypingWords.all
        #expect(all.count == 1000)
        #expect(Set(all).count == all.count)
        for w in all { #expect(w.allSatisfy { $0.isASCII && $0.isLowercase && $0.isLetter }) }
    }

    @Test func sameSeedMakesSameTextAndDifferentSeedDiffers() {
        let o = TypingOptions(limit: .words25)
        var a = SeededGenerator(seed: 7), b = SeededGenerator(seed: 7), c = SeededGenerator(seed: 8)
        let ta = TypingTextBuilder.text(o, using: &a), tb = TypingTextBuilder.text(o, using: &b), tc = TypingTextBuilder.text(o, using: &c)
        #expect(ta == tb)
        #expect(ta != tc)
        #expect(ta.split(separator: " ").count == 25)
    }

    @Test func timedTestsGetPlentyOfWords() {
        #expect(TypingOptions(limit: .seconds120).wordsNeeded >= 200)
        #expect(TypingOptions(limit: .words100).wordsNeeded == 100)
    }

    @Test func numbersPunctuationAndSymbols() {
        var rng = SeededGenerator(seed: 1)
        let nums = TypingTextBuilder.words(TypingOptions(limit: .words100, numbers: true), count: 400, using: &rng)
        #expect(nums.contains { $0.allSatisfy(\.isNumber) })
        let punct = TypingTextBuilder.words(TypingOptions(limit: .words100, punctuation: true), count: 100, using: &rng)
        #expect(punct[0].first!.isUppercase)
        #expect(punct.last!.hasSuffix(".") || punct.last!.hasSuffix("?"))
        #expect(punct.contains { $0.hasSuffix(",") })
        let sym = TypingTextBuilder.words(TypingOptions(limit: .words100, symbols: true), count: 300, using: &rng)
        let tokens = Set(TypingTextBuilder.symbolTokens)
        let fromTokens = sym.filter { tokens.contains($0) }.count
        #expect(fromTokens > 100)
        #expect(fromTokens < 250)
        #expect(TypingTextBuilder.symbolTokens.contains("snake_case") && TypingTextBuilder.symbolTokens.contains("camelCase"))
    }

    @Test func adaptiveLeansTowardsWeakKeys() {
        let weak: [Character: Double] = ["z": 1, "q": 1, "x": 1]
        var plain = SeededGenerator(seed: 3), adaptive = SeededGenerator(seed: 3)
        func hits(_ words: [String]) -> Int { words.filter { $0.contains { weak[$0] != nil } }.count }
        let base = TypingTextBuilder.words(TypingOptions(limit: .words100), count: 2000, using: &plain, weakKeys: weak)
        let adapt = TypingTextBuilder.words(TypingOptions(limit: .words100, adaptive: true), count: 2000, using: &adaptive, weakKeys: weak)
        #expect(hits(adapt) > hits(base) * 2)
    }

    @Test func weightIsOneWithoutWeakKeysAndGrowsWithThem() {
        #expect(TypingTextBuilder.weight(of: "zebra", weakKeys: [:]) == 1)
        #expect(TypingTextBuilder.weight(of: "cat", weakKeys: ["z": 1]) == 1)
        #expect(TypingTextBuilder.weight(of: "zzz", weakKeys: ["z": 1]) == 7)       // a letter counts once however often it is in the word
        #expect(TypingTextBuilder.weight(of: "ZED", weakKeys: ["z": 0.5]) == 4)
    }

    // MARK: Session

    @Test func perfectTypingScores() {
        var s = TypingSession(text: "hello world", options: TypingOptions(limit: .words10))
        type(&s, "hello world", from: 0, step: 0.1)       // 11 characters, 10 gaps of 0.1 s: 1 second
        #expect(s.isFinished)
        let r = s.result()
        #expect(r.accuracy == 100)
        #expect(r.correctChars == 11)
        #expect(near(r.seconds, 1.0, 0.001))
        #expect(near(r.wpm, 11.0 / 5 * 60, 0.1))        // 132
        #expect(r.rawWpm == r.wpm)
    }

    @Test func wrongKeysCountAgainstAccuracyAndAreListedByKey() {
        var s = TypingSession(text: "abab", options: TypingOptions(limit: .words10))
        s.type("a", at: 0); s.type("x", at: 0.5); s.type("a", at: 1); s.type("y", at: 1.5)
        #expect(s.isFinished)
        let r = s.result()
        #expect(r.accuracy == 50)
        #expect(r.errorsByKey == ["b": 2])
        #expect(r.keystrokesByKey == ["a": 2, "b": 2])
        #expect(r.correctChars == 2)
        #expect(r.wpm < r.rawWpm)
        #expect(r.worstKeys.first?.key == "b")
        #expect(r.worstKeys.first?.errors == 2)
    }

    @Test func statesAndBackspace() {
        var s = TypingSession(text: "cat", options: TypingOptions(limit: .words10))
        s.type("c", at: 0); s.type("o", at: 0.1)
        #expect(s.state(at: 0) == .correct)
        #expect(s.state(at: 1) == .wrong)
        #expect(s.state(at: 2) == .untyped)
        #expect(s.caret == 2)
        s.backspace(at: 0.2)
        #expect(s.caret == 1)
        #expect(s.state(at: 1) == .untyped)
        s.type("a", at: 0.3); s.type("t", at: 0.4)
        #expect(s.isFinished)
        let r = s.result()
        #expect(r.correctChars == 3)
        #expect(r.wrongKeystrokes == 1)      // the slip still counts against accuracy
        #expect(r.keystrokes == 4)
        #expect(r.accuracy == 75)
    }

    @Test func backspaceAtStartAndAfterFinishDoNothing() {
        var s = TypingSession(text: "ab", options: TypingOptions(limit: .words10))
        s.backspace(at: 0)
        #expect(s.caret == 0)
        #expect(!(s.started))
        s.type("a", at: 0); s.type("b", at: 1)
        s.backspace(at: 2); s.type("z", at: 3)
        #expect(s.caret == 2)
    }

    @Test func timedTestStartsAtFirstKeyAndEndsWhenTimeIsUp() {
        var s = TypingSession(text: String(repeating: "ab ", count: 200), options: TypingOptions(limit: .seconds15))
        #expect(s.secondsLeft(now: 100) == 15)           // nothing yet: the whole time, whatever the clock says
        s.tick(100); #expect(!(s.started))
        s.type("a", at: 10)
        #expect(near(s.secondsLeft(now: 15), 10, 0.001))
        s.tick(24.9); #expect(!(s.isFinished))
        s.tick(25); #expect(s.isFinished)
        s.type("b", at: 26)                                      // ignored
        #expect(s.result().typedChars == 1)
        #expect(near(s.result().seconds, 15, 0.001))
    }

    @Test func typingPastTheEndOfTheTimeIsIgnoredAndTheTimeIsHeldAtTheLimit() {
        var s = TypingSession(text: String(repeating: "a", count: 100), options: TypingOptions(limit: .seconds15))
        s.type("a", at: 0)
        s.type("a", at: 20)
        #expect(s.result().typedChars == 1)
        #expect(near(s.result().seconds, 15, 0.001))
    }

    @Test func stopEndsTheTest() {
        var s = TypingSession(text: "abc def", options: TypingOptions(limit: .words10))
        s.type("a", at: 0); s.stop(at: 2)
        #expect(s.isFinished)
        #expect(near(s.result().seconds, 2, 0.001))
    }

    @Test func consistencyIs100ForAnEvenPaceAndDropsForAnUnevenOne() {
        #expect(near(TypingSession.consistency(of: [5, 10, 15, 20, 25]), 100, 0.001))
        #expect(TypingSession.consistency(of: []) == 0)
        #expect(TypingSession.consistency(of: [5]) == 100)
        let uneven = TypingSession.consistency(of: [10, 10, 20, 20, 30])
        #expect(uneven < 80)
        #expect(uneven > 0)
        #expect(TypingSession.consistency(of: [0, 0, 0]) == 0)
    }

    @Test func sessionConsistencyComesFromTheSecondsOfTheRun() {
        var s = TypingSession(text: String(repeating: "a", count: 100), options: TypingOptions(limit: .seconds30))
        for i in 0..<10 { s.type("a", at: Double(i) * 0.5) }        // 2 characters every second for 5 seconds
        s.tick(5)
        #expect(near(s.result().consistency, 100, 0.5))
    }

    @Test func nothingTypedScoresZeroWithoutDividingByZero() {
        let r = TypingSession(text: "abc", options: TypingOptions(limit: .words10)).result()
        #expect(r.wpm == 0)
        #expect(r.accuracy == 0)
    }

    @Test func labels() {
        #expect(TypingOptions(limit: .seconds30).label == "30 seconds")
        #expect(TypingOptions(limit: .words50, numbers: true, adaptive: true).label == "50 words, numbers, adaptive")
        #expect(TypingOptions(limit: .seconds60, punctuation: true, symbols: true).label == "60 seconds, symbols, punctuation")
    }

    // MARK: Store

    private func result(wpm: Double, errors: [Character: Int] = [:], strokes: [Character: Int] = [:]) -> TypingResult {
        TypingResult(wpm: wpm, rawWpm: wpm, accuracy: 96, consistency: 80, seconds: 30, correctChars: 100, typedChars: 104, keystrokes: 104, wrongKeystrokes: 4,
                     keystrokesByKey: strokes, errorsByKey: errors)
    }

    @Test func historyKeepsTheLast50NewestFirst() {
        var store = TypingStore()
        for i in 0..<60 { store.add(result(wpm: Double(i)), options: TypingOptions(), when: Date(timeIntervalSince1970: Double(i))) }
        #expect(store.history.count == 50)
        #expect(store.history.first?.wpm == 59)
        #expect(store.history.last?.wpm == 10)
    }

    @Test func keyCountsAddUpAndWeakKeysNeedEnoughPresses() {
        var store = TypingStore()
        store.add(result(wpm: 40, errors: ["e": 4, "q": 1], strokes: ["e": 20, "q": 2, "a": 30]), options: TypingOptions(), when: Date())
        store.add(result(wpm: 40, errors: ["e": 1], strokes: ["e": 10]), options: TypingOptions(), when: Date())
        #expect(store.strokes["e"] == 30)
        #expect(store.errors["e"] == 5)
        let weak = store.weakKeys()
        #expect(near(weak["e"] ?? 0, 5.0 / 30, 0.0001))
        #expect(weak["q"] == nil)         // only two presses: too few to judge
        #expect(weak["a"] == nil)         // never wrong
        store.clearKeyCounts()
        #expect(store.weakKeys().isEmpty)
        #expect(store.history.count == 2)
    }

    @Test func storeRoundTripsAndNeverHoldsText() throws {
        var store = TypingStore()
        store.add(result(wpm: 55.5, errors: ["e": 2], strokes: ["e": 10]), options: TypingOptions(limit: .words25, symbols: true), when: Date(timeIntervalSince1970: 1_700_000_000))
        let data = try #require(store.encoded())
        #expect(TypingStore.decode(data) == store)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("25 words, symbols"))
        #expect(!(json.contains("hello")))
    }

    @Test func brokenOrMissingFileGivesAnEmptyStore() {
        #expect(TypingStore.decode(nil) == TypingStore())
        #expect(TypingStore.decode(Data("not json".utf8)) == TypingStore())
    }
}
