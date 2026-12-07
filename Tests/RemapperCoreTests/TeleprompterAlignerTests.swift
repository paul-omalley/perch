import Testing
import Foundation
@testable import RemapperCore

// Voice follow: scripted transcripts stand in for WhisperKit's rolling hypothesis (the latest text each time, not deltas).

@Suite struct TeleprompterAlignerTests {
    static let fixture = """
    Good morning everyone, and welcome to today's enablement session. Over the next 15 minutes we will walk through how \
    observability helps teams find problems before customers notice them. Let's start with a simple question: what happens \
    when a checkout page slows down at two in the morning? Most teams find out from an angry email, a support ticket, or a \
    sudden drop in revenue. By then the damage is done, and that is why it matters. Monitoring tells you that something is \
    wrong. Observability helps you understand why it is wrong, where it started, and who needs to fix it. Think of metrics, \
    traces and logs as three views of the same story. Metrics show the shape of the problem over time. Traces follow a single \
    request as it moves between services. Logs capture the detail that explains each step. When those three views are \
    connected, an engineer can jump from a spike on a dashboard straight to the slow database call that caused it. That saves \
    hours of guessing, and that is why it matters. Now let's look at a real example from a retail customer in Melbourne. \
    Their mobile app had a latency problem that only appeared on weekends. The team had dashboards everywhere but nothing tied \
    them together. After they connected their traces to their logs, they found a background job competing with shoppers for \
    the same database. The fix took twenty minutes once they could see it. Before that, the problem had been open for three \
    months. Here is the part I want you to remember. Tools alone do not solve problems. People solve problems when they can \
    see the whole picture quickly. Our job in the field is to help customers build that habit, one service at a time. In the \
    next section we will practise telling this story in your own words, so grab a partner and pick one example from your \
    accounts. Remember that every customer is different, so listen first, ask what keeps their engineers awake at night, and \
    only then show the part of the platform that answers it. Thanks for your time, and let's get started.
    """

    static let words = ScriptStats.spokenWords([.spoken(text: fixture)])

    /// What Whisper tends to hand back: lower case, no punctuation.
    static func spoken(_ range: Range<Int>) -> String {
        words[range].map { $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" } }.joined(separator: " ")
    }

    /// Index of the first occurrence of a phrase (normalised) at or after `from`.
    static func index(of phrase: String, from: Int = 0) -> Int? {
        let target = phrase.split(separator: " ").map { ScriptAligner.normalise(String($0)) }
        let norm = words.map(ScriptAligner.normalise)
        guard target.count <= norm.count else { return nil }
        for i in from...(norm.count - target.count) where Array(norm[i..<(i + target.count)]) == target { return i }
        return nil
    }

    /// Feeds the cumulative transcript `base` + each word of `range` in turn, checking the position never goes backwards.
    @discardableResult
    static func read(_ aligner: inout ScriptAligner, base: String = "", _ range: Range<Int>) -> [Int?] {
        var results: [Int?] = []
        var last = aligner.position
        for end in (range.lowerBound + 1)...range.upperBound {
            let text = [base, spoken(range.lowerBound..<end)].filter { !$0.isEmpty }.joined(separator: " ")
            results.append(aligner.hear(text))
            #expect(aligner.position >= last)
            last = aligner.position
        }
        return results
    }

    @Test func fixtureIsAboutThreeHundredWords() {
        #expect(Self.words.count >= 300)
    }

    @Test func steadyReadingAdvancesMonotonically() {
        let words = Self.words
        var aligner = ScriptAligner(scriptWords: words)
        var last = 0
        for i in 0...(words.count + 2) {
            let heard = max(0, min(words.count, i - 2))   // the recogniser lags two words behind
            let moved = aligner.hear(Self.spoken(0..<heard))
            #expect(aligner.position >= last)
            #expect(aligner.position <= heard, "never ahead of what has been said")
            if heard >= 4 { #expect(aligner.position >= heard - 3, "keeps up with steady reading") }
            if let moved { #expect(moved == aligner.position && moved > last) }
            last = aligner.position
        }
        #expect(aligner.position >= words.count - 3)
    }

    @Test func skippedSentenceWithinWindowRecovers() {
        var aligner = ScriptAligner(scriptWords: Self.words)
        Self.read(&aligner, 0..<40)
        #expect(aligner.position == 40)
        // Paul skips the next ten words and carries on reading from 50.
        let results = Self.read(&aligner, base: Self.spoken(0..<40), 50..<56)
        #expect(aligner.position == 56)
        #expect(results.prefix(4).contains { $0 != nil }, "recovers within four words")
        // A short skip (two words) recovers straight away once two words line up.
        Self.read(&aligner, base: Self.spoken(0..<40) + " " + Self.spoken(50..<56), 58..<62)
        #expect(aligner.position == 62)
    }

    @Test func adLibThenReturnHolds() {
        var aligner = ScriptAligner(scriptWords: Self.words)
        Self.read(&aligner, 0..<30)
        #expect(aligner.position == 30)
        var text = Self.spoken(0..<30)
        for word in ["oops", "hang", "on", "a", "sec"] {
            text += " " + word
            #expect(aligner.hear(text) == nil)
            #expect(aligner.position == 30)
        }
        Self.read(&aligner, base: text, 30..<36)
        #expect(aligner.position == 36)
    }

    @Test func repeatedPhraseDoesNotJumpToLaterOccurrence() throws {
        let phrase = "and that is why it matters"
        let first = try #require(Self.index(of: phrase))
        let second = try #require(Self.index(of: phrase, from: first + 1))
        #expect(second - first < 110, "both occurrences sit inside the forward window")

        // Reading up to the phrase with context, then the phrase: lands on the first occurrence.
        var reading = ScriptAligner(scriptWords: Self.words)
        Self.read(&reading, 0..<(first + 6))
        #expect(reading.position == first + 6)

        // A fresh hypothesis holding only the phrase: still the nearest forward occurrence.
        var fresh = ScriptAligner(scriptWords: Self.words, startIndex: first - 3)
        #expect(fresh.hear(phrase) == first + 6)

        // Saying the phrase again once past the first occurrence does not hop to the second.
        let base = Self.spoken(0..<(first + 6))
        #expect(reading.hear(base + " " + phrase) == nil)
        #expect(reading.position == first + 6)
    }

    @Test func longJumpNeedsFourConsecutiveWords() throws {
        let target = try #require(Self.index(of: "background job competing with"))
        var aligner = ScriptAligner(scriptWords: Self.words, startIndex: target - 30)
        #expect(aligner.hear(Self.spoken(target..<(target + 2))) == nil)
        #expect(aligner.hear(Self.spoken(target..<(target + 3))) == nil)
        #expect(aligner.position == target - 30)
        #expect(aligner.hear(Self.spoken(target..<(target + 4))) == target + 4)
    }

    @Test func mediumJumpNeedsThreeWords() throws {
        let target = try #require(Self.index(of: "background job competing with"))
        var aligner = ScriptAligner(scriptWords: Self.words, startIndex: target - 8)
        #expect(aligner.hear(Self.spoken(target..<(target + 2))) == nil)
        #expect(aligner.hear(Self.spoken(target..<(target + 3))) == target + 3)
    }

    @Test func neverMovesBackwardsOnItsOwn() {
        var aligner = ScriptAligner(scriptWords: Self.words)
        Self.read(&aligner, 0..<120)
        #expect(aligner.position == 120)
        #expect(aligner.hear(Self.spoken(100..<112)) == nil)   // an earlier passage inside the window
        #expect(aligner.hear(Self.spoken(20..<40)) == nil)     // an earlier passage outside it
        #expect(aligner.position == 120)
    }

    @Test func reanchorMovesBackwards() {
        var aligner = ScriptAligner(scriptWords: Self.words)
        Self.read(&aligner, 0..<100)
        aligner.reanchor(at: 10)
        #expect(aligner.position == 10)
        // The same rolling text (still full of words from around 100) must not drag it forward again.
        #expect(aligner.hear(Self.spoken(0..<100)) == nil)
        #expect(aligner.position == 10)
        Self.read(&aligner, base: Self.spoken(0..<100), 10..<16)
        #expect(aligner.position == 16)

        aligner.reanchor(at: -5)
        #expect(aligner.position == 0)
        aligner.reanchor(at: 100_000)
        #expect(aligner.position == Self.words.count)
    }

    @Test func reanchorSurvivesSilenceFillersAndTags() {
        var aligner = ScriptAligner(scriptWords: Self.words)
        Self.read(&aligner, 0..<100)
        aligner.reanchor(at: 10)
        // Pause stops the mic, so empty, filler-only and tag hypotheses around a nudge are normal.
        #expect(aligner.hear("um") == nil)
        #expect(aligner.hear("") == nil)
        #expect(aligner.hear("[BLANK_AUDIO]") == nil)
        #expect(aligner.isFenced)
        #expect(aligner.hear(Self.spoken(0..<100)) == nil)
        #expect(aligner.position == 10)
    }

    @Test func reanchorToleratesTwoRevisedWords() {
        var aligner = ScriptAligner(scriptWords: Self.words)
        Self.read(&aligner, 0..<100)
        aligner.reanchor(at: 10)
        let revised = Self.spoken(0..<98) + " the spikes"   // Whisper rewrote the last two words after the nudge
        #expect(aligner.hear(revised) == nil)
        #expect(aligner.position == 10)
        Self.read(&aligner, base: revised, 10..<16)
        #expect(aligner.position == 16)
    }

    @Test func readingAfterNudgeAdvancesAndFenceExpires() {
        var aligner = ScriptAligner(scriptWords: Self.words)
        Self.read(&aligner, 0..<100)
        aligner.reanchor(at: 10)
        #expect(aligner.isFenced)
        let results = Self.read(&aligner, base: Self.spoken(0..<100), 10..<30)
        #expect(results.prefix(3).contains { $0 != nil }, "advances within a few words of the nudge")
        #expect(aligner.position == 30)
        #expect(aligner.isFenced == false, "the fence expires once the old words roll out")
    }

    static let vendorScript = ScriptStats.spokenWords([.spoken(text: "We checked the logs first. The vendor said it was fine and then we found the leak in the cache layer.")])

    @Test func functionWordAdLibDoesNotRaceAhead() {
        for heard in ["and then we", "we checked the logs first and then we", "so and then we went"] {
            var aligner = ScriptAligner(scriptWords: Self.vendorScript, startIndex: 5)
            #expect(aligner.hear(heard) == nil, "\(heard)")
            #expect(aligner.position == 5)
        }
        let others = [
            ("Start here. Our team reviewed every alert before one of the outages hit.", "one of the"),
            ("Start here. Our team reviewed every alert because it is a busy week.", "it is a"),
        ]
        for (text, heard) in others {
            var aligner = ScriptAligner(scriptWords: ScriptStats.spokenWords([.spoken(text: text)]), startIndex: 2)
            #expect(aligner.hear(heard) == nil, "\(heard)")
            #expect(aligner.position == 2)
        }
    }

    @Test func mediumJumpWithARareWordStillMoves() {
        var aligner = ScriptAligner(scriptWords: Self.vendorScript, startIndex: 5)
        #expect(aligner.hear("it was fine") == 11)
    }

    static let functionWordScript = ScriptStats.spokenWords([.spoken(text: "Our story starts here. It is one of the things that we do and then we go on to what it is that they do, and so it is that we are here now with all of them in the room.")])

    /// Feeds the cumulative transcript in chunks of `step` words and returns the lag (words said minus position) after each update.
    static func chunkedLags(_ script: [String], step: Int) -> (lags: [Int], final: Int) {
        let spoken = script.map { $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" } }
        var aligner = ScriptAligner(scriptWords: script)
        var said = 0
        var lags: [Int] = []
        while said < script.count {
            said = min(script.count, said + step)
            _ = aligner.hear(spoken[0..<said].joined(separator: " "))
            lags.append(said - aligner.position)
        }
        return (lags, aligner.position)
    }

    @Test func fiveWordChunksThroughFunctionWordsKeepUp() {
        let result = Self.chunkedLags(Self.functionWordScript, step: 5)
        #expect(result.lags.allSatisfy { $0 == 0 }, "lags \(result.lags)")
        #expect(result.final == Self.functionWordScript.count)
    }

    @Test func sixWordChunksThroughFunctionWordsKeepUp() {
        let result = Self.chunkedLags(Self.functionWordScript, step: 6)
        #expect(result.lags.allSatisfy { $0 == 0 }, "lags \(result.lags)")
        #expect(result.final == Self.functionWordScript.count)
    }

    @Test func fortyWordSkipRecoversOnFourthWord() {
        var aligner = ScriptAligner(scriptWords: Self.words)
        Self.read(&aligner, 0..<40)
        let results = Self.read(&aligner, base: Self.spoken(0..<40), 80..<86)
        #expect(results.prefix(3).allSatisfy { $0 == nil })
        #expect(results[3] == 84)
        #expect(aligner.position == 86)
    }

    @Test func multiWordNumberKeepsAlignment() {
        let script = ScriptStats.spokenWords([.spoken(text: "We moved one thousand two hundred and fifty hosts in two days across three regions")])
        var aligner = ScriptAligner(scriptWords: script)
        #expect(aligner.hear("we moved 1250") == 8)
        #expect(aligner.hear("we moved 1250 hosts") == 9)
        #expect(aligner.hear("we moved 1250 hosts in") == 10)
        #expect(aligner.hear("we moved 1250 hosts in two days") == 12)
    }

    @Test func fourWordNumberKeepsAlignment() {
        let script = ScriptStats.spokenWords([.spoken(text: "Latency dropped from three hundred and forty milliseconds to 85")])
        var aligner = ScriptAligner(scriptWords: script)
        #expect(aligner.hear("latency dropped from 340") == 7)
        #expect(aligner.hear("latency dropped from 340 milliseconds") == 8)
    }

    @Test func numbersAndPunctuationNormalise() {
        #expect(ScriptAligner.normalise("15") == ScriptAligner.normalise("fifteen"))
        #expect(ScriptAligner.normalise("Fifteen,") == "15")
        #expect(ScriptAligner.normalise("twenty-five") == "25")
        #expect(ScriptAligner.normalise("ninety-nine") == "99")
        #expect(ScriptAligner.normalise("zero") == "0")
        #expect(ScriptAligner.normalise("1,000") == "1000")
        #expect(ScriptAligner.normalise("thousand") == "1000")
        #expect(ScriptAligner.normalise("hundred") == "100")
        #expect(ScriptAligner.normalise("Datadog's") == "datadogs")
        #expect(ScriptAligner.normalise("\u{201C}Hello!\u{201D}") == "hello")
        #expect(ScriptAligner.normalise("Caf\u{E9}") == "cafe")
        #expect(ScriptAligner.normalise("well-known") == "wellknown")
        #expect(ScriptAligner.normalise("\u{2014}") == "")

        let script = ScriptStats.spokenWords([.spoken(text: "We moved 15 services and 1,200 hosts in twenty-five days, about 120 a week.")])
        var aligner = ScriptAligner(scriptWords: script)
        let heard = "we moved fifteen services and one thousand two hundred hosts in 25 days about one hundred and twenty a week"
        #expect(aligner.hear(heard) == script.count)
    }

    @Test func spokenNumberPhrasesMatchDigits() {
        let script = ScriptStats.spokenWords([.spoken(text: "Latency dropped from three hundred and forty milliseconds to 85 in 2 weeks.")])
        var aligner = ScriptAligner(scriptWords: script)
        #expect(aligner.hear("latency dropped from 340 milliseconds to eighty-five in two weeks") == script.count)
    }

    @Test func fillerWordsAreIgnored() {
        let script = ScriptStats.spokenWords([.spoken(text: "So we cut our costs by half last year.")])
        var aligner = ScriptAligner(scriptWords: script)
        #expect(aligner.hear("um so we uh cut our costs erm by half last year") == script.count)
    }

    @Test func misheardNameStillFollows() {
        let script = ScriptStats.spokenWords([.spoken(text: "Thanks to Siobhan Nguyen and the Melbourne team for the demo today.")])
        var aligner = ScriptAligner(scriptWords: script)
        #expect(aligner.hear("thanks to shivon win and the melbourne team for the demo today") == script.count)
    }

    @Test func mergedAndSplitWordsMatch() {
        let script = ScriptStats.spokenWords([.spoken(text: "Log in to the Datadog dashboard and open the service map.")])
        var aligner = ScriptAligner(scriptWords: script)
        // "Log in" heard as one word, "Datadog" heard as two.
        #expect(aligner.hear("login to the data dog dashboard and open the service map") == script.count)
    }

    @Test func repeatedLastWordsDoNotRaceAhead() {
        let script = ScriptStats.spokenWords([.spoken(text: "The team had dashboards everywhere but nothing tied them together.")])
        var aligner = ScriptAligner(scriptWords: script)
        #expect(aligner.hear("the team had") == 3)
        #expect(aligner.hear("the team had the team had") == nil)
        #expect(aligner.position == 3)
        #expect(aligner.hear("the team had the team had dashboards everywhere") == 5)
    }

    @Test func revisedHypothesisNeverMovesBackAndRepeatsAreIdempotent() {
        let script = ScriptStats.spokenWords([.spoken(text: "The team had dashboards everywhere but nothing tied them together.")])
        var aligner = ScriptAligner(scriptWords: script)
        #expect(aligner.hear("the team had dashboards everywhere") == 5)
        #expect(aligner.hear("the team had dashboards everywhere") == nil)   // same text again
        #expect(aligner.hear("the team had dashboard") == nil)               // tail revised and shortened
        #expect(aligner.position == 5)
        #expect(aligner.hear("the team had dashboards everywhere but nothing") == 7)
    }

    @Test func emptyScriptAndEmptyTranscriptAreSafe() {
        var empty = ScriptAligner(scriptWords: [])
        #expect(empty.position == 0)
        #expect(empty.hear("hello there") == nil)
        #expect(empty.hear("") == nil)
        empty.reanchor(at: 5)
        #expect(empty.position == 0)

        var aligner = ScriptAligner(scriptWords: Self.words)
        #expect(aligner.hear("") == nil)
        #expect(aligner.hear("   \n\t ") == nil)
        #expect(aligner.hear("um uh") == nil)
        #expect(aligner.hear("[BLANK_AUDIO]") == nil)
        #expect(aligner.position == 0)

        var punctuationOnly = ScriptAligner(scriptWords: ["\u{2014}", "...", "!"])
        #expect(punctuationOnly.hear("hello") == nil)
        #expect(punctuationOnly.position == 0)
    }

    @Test func scriptShorterThanWindow() {
        let script = ScriptStats.spokenWords([.spoken(text: "Thanks everyone, see you next week.")])
        var aligner = ScriptAligner(scriptWords: script)
        #expect(aligner.hear("thanks everyone") == 2)
        #expect(aligner.hear("thanks everyone see you next week") == 6)
        #expect(aligner.hear("thanks everyone see you next week bye") == nil)
        #expect(ScriptAligner(scriptWords: script, startIndex: 99).position == 6)
        #expect(ScriptAligner(scriptWords: script, startIndex: -3).position == 0)
    }

    @Test func tenThousandWordScriptStaysFast() {
        var script: [String] = []
        while script.count < 10_000 { script += Self.words }
        script = Array(script.prefix(10_000))
        let spoken = script.map { $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" } }
        var aligner = ScriptAligner(scriptWords: [])
        let elapsed = ContinuousClock().measure {
            aligner = ScriptAligner(scriptWords: script)
            for call in 0..<1_000 {
                let end = (call + 1) * 10
                _ = aligner.hear(spoken[max(0, end - 30)..<end].joined(separator: " "))
            }
        }
        #expect(elapsed < .milliseconds(500), "took \(elapsed)")
        #expect(aligner.position >= 9_990)
    }
}
