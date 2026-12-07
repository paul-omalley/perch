import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterRunTests {
    private func pacing(at position: Double = 0) -> TeleprompterRun {
        var run = TeleprompterRun()
        run.setMode(.pace)
        run.loadScript(position: position)
        run.play()
        return run
    }

    @Test func freshScriptStartsPausedAtGivenPosition() {
        var run = TeleprompterRun()
        #expect(run.position == 0)
        #expect(run.isRunning == false)
        #expect(run.mode == .manual)
        run.setMode(.pace)
        run.play()
        run.loadScript(position: 42)
        #expect(run.isRunning == false)
        #expect(run.position == 42)
        run.loadScript(position: 0)
        #expect(run.position == 0)
        #expect(run.isRunning == false)
    }

    @Test func playRunsPaceAndPauseFreezesIt() {
        var run = pacing()
        run.advance(dt: 10, wpm: 150, wordCount: 1000)
        #expect(run.position == 25.0)
        run.pause()
        run.advance(dt: 10, wpm: 150, wordCount: 1000)
        #expect(run.position == 25.0)
        run.togglePlay()
        #expect(run.isRunning)
        run.advance(dt: 4, wpm: 150, wordCount: 1000)
        #expect(run.position == 35.0)
        run.togglePlay()
        #expect(run.isRunning == false)
    }

    @Test func pauseDoesNotBlockNudge() {
        var run = pacing(at: 20)
        run.pause()
        run.nudge(by: 5, wordCount: 100)
        #expect(run.position == 25)
        run.nudge(by: -10, wordCount: 100)
        #expect(run.position == 15)
        #expect(run.isRunning == false)
        // And in voice mode too.
        run.setMode(.voice)
        run.nudge(by: 3, wordCount: 100)
        #expect(run.position == 18)
    }

    @Test func manualModeNeverAutoAdvances() {
        var run = TeleprompterRun()
        run.loadScript(position: 5)
        run.play()
        #expect(run.isRunning)
        run.advance(dt: 60, wpm: 300, wordCount: 1000)
        #expect(run.position == 5)
        #expect(run.isRunning)
        run.nudge(by: 2, wordCount: 1000)
        #expect(run.position == 7)
    }

    @Test func voiceModeNeverAutoAdvances() {
        var run = TeleprompterRun()
        run.setMode(.voice)
        run.play()
        run.advance(dt: 60, wpm: 300, wordCount: 1000)
        #expect(run.position == 0)
    }

    @Test func endOfScriptStopsRunning() {
        var run = pacing(at: 95)
        run.advance(dt: 10, wpm: 150, wordCount: 100)
        #expect(run.position == 100)
        #expect(run.isRunning == false)
        // Another tick changes nothing.
        run.advance(dt: 10, wpm: 150, wordCount: 100)
        #expect(run.position == 100)
    }

    @Test func hugeDtAfterSleepClampsAtEndAndStops() {
        var run = pacing()
        run.advance(dt: 1e12, wpm: 300, wordCount: 500)
        #expect(run.position == 500)
        #expect(run.isRunning == false)

        var overflow = pacing()
        overflow.advance(dt: Double.greatestFiniteMagnitude, wpm: 300, wordCount: 500)
        #expect(overflow.position == 500)
        #expect(overflow.isRunning == false)
    }

    @Test func toggleVoiceRemembersPreviousMode() {
        var run = TeleprompterRun()
        run.setMode(.pace)
        run.toggleVoice()
        #expect(run.mode == .voice)
        #expect(run.modeBeforeVoice == .pace)
        run.toggleVoice()
        #expect(run.mode == .pace)

        // Manual first launch goes back to manual.
        var fresh = TeleprompterRun()
        fresh.toggleVoice()
        #expect(fresh.mode == .voice)
        fresh.toggleVoice()
        #expect(fresh.mode == .manual)

        // Choosing voice directly remembers the mode too, and picking voice twice does not overwrite it with voice.
        var direct = TeleprompterRun()
        direct.setMode(.pace)
        direct.setMode(.voice)
        direct.setMode(.voice)
        direct.toggleVoice()
        #expect(direct.mode == .pace)
    }

    @Test func zeroWordsNeverDividesOrAdvances() {
        var run = pacing()
        run.advance(dt: 10, wpm: 150, wordCount: 0)
        #expect(run.position == 0)
        #expect(run.position.isFinite)
        run.nudge(by: 5, wordCount: 0)
        #expect(run.position == 0)
        run.seek(to: 7, wordCount: 0)
        #expect(run.position == 0)
        run.advance(dt: 10, wpm: 150, wordCount: -3)
        #expect(run.position == 0)
    }

    @Test func positionClampedBothEnds() {
        var run = TeleprompterRun()
        run.nudge(by: -50, wordCount: 100)
        #expect(run.position == 0)
        run.nudge(by: 500, wordCount: 100)
        #expect(run.position == 100)
        run.seek(to: -5, wordCount: 100)
        #expect(run.position == 0)
        run.seek(to: 250, wordCount: 100)
        #expect(run.position == 100)
        run.seek(to: 37.5, wordCount: 100)
        #expect(run.position == 37.5)
        run.loadScript(position: -9)
        #expect(run.position == 0)
    }

    @Test func badNumbersNeverCorruptPosition() {
        var run = pacing(at: 10)
        run.advance(dt: -5, wpm: 150, wordCount: 100)
        #expect(run.position == 10)
        run.advance(dt: .nan, wpm: 150, wordCount: 100)
        #expect(run.position == 10)
        run.advance(dt: .infinity, wpm: 150, wordCount: 100)
        #expect(run.position == 10)
        run.advance(dt: -.infinity, wpm: 150, wordCount: 100)
        #expect(run.position == 10)
        #expect(run.isRunning)

        run.nudge(by: .nan, wordCount: 100)
        #expect(run.position == 10)
        run.nudge(by: .infinity, wordCount: 100)
        #expect(run.position == 10)
        run.seek(to: .nan, wordCount: 100)
        #expect(run.position == 10)
        run.seek(to: .infinity, wordCount: 100)
        #expect(run.position == 10)
        run.loadScript(position: .nan)
        #expect(run.position == 0)
    }

    @Test func wpmIsClampedInsideAdvance() {
        var slow = pacing()
        slow.advance(dt: 60, wpm: 0, wordCount: 1000)
        #expect(slow.position == 60)   // clamped up to 60 WPM
        var negative = pacing()
        negative.advance(dt: 60, wpm: -500, wordCount: 1000)
        #expect(negative.position == 60)
        var fast = pacing()
        fast.advance(dt: 60, wpm: 10_000, wordCount: 1000)
        #expect(fast.position == 300)  // clamped down to 300 WPM
        var extreme = pacing()
        extreme.advance(dt: 60, wpm: Int.max, wordCount: 1000)
        #expect(extreme.position == 300)
        var lowest = pacing()
        lowest.advance(dt: 60, wpm: Int.min, wordCount: 1000)
        #expect(lowest.position == 60)
    }

    @Test func wpmForFinishingIn() {
        #expect(TeleprompterRun.wpm(forFinishingIn: 2, words: 300) == 150)
        #expect(TeleprompterRun.wpm(forFinishingIn: 10, words: 10) == 60)
        #expect(TeleprompterRun.wpm(forFinishingIn: 1, words: 5000) == 300)
        #expect(TeleprompterRun.wpm(forFinishingIn: 0, words: 300) == 300)
        #expect(TeleprompterRun.wpm(forFinishingIn: -4, words: 300) == 60)
        #expect(TeleprompterRun.wpm(forFinishingIn: 2, words: 0) == 60)
        #expect(TeleprompterRun.wpm(forFinishingIn: 2, words: -10) == 60)
        #expect(TeleprompterRun.wpm(forFinishingIn: .nan, words: 300) == 150)
        #expect(TeleprompterRun.wpm(forFinishingIn: .infinity, words: 300) == 60)
        #expect(TeleprompterRun.wpm(forFinishingIn: 1e-300, words: Int.max) == 300)
    }

    @Test func steppedClamps() {
        #expect(TeleprompterRun.stepped(295, by: 3) == 300)
        #expect(TeleprompterRun.stepped(65, by: -3) == 60)
        #expect(TeleprompterRun.stepped(150, by: 1) == 155)
        #expect(TeleprompterRun.stepped(150, by: -2) == 140)
        #expect(TeleprompterRun.stepped(150, by: 0) == 150)
        #expect(TeleprompterRun.stepped(150, by: Int.max) == 300)
        #expect(TeleprompterRun.stepped(150, by: Int.min) == 60)
        #expect(TeleprompterRun.stepped(Int.max, by: 1) == 300)
        #expect(TeleprompterRun.stepped(1000, by: -1) == 300)
    }

    @Test func runIsEquatable() {
        #expect(TeleprompterRun() == TeleprompterRun())
        var a = TeleprompterRun()
        a.nudge(by: 1, wordCount: 10)
        #expect(a != TeleprompterRun())
    }
}
