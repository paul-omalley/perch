import Foundation

// Teleprompter run state: two independent settings, the mode (manual, pace or voice) and whether the script is running or paused.
// `position` is a fractional index into `ScriptStats.spokenWords`. No clocks or system calls here: the window feeds in `dt`, so it is all testable.
//
// In manual mode Play and Pause only change the badge and what the clicker means; nothing moves by itself. In pace and voice, Pause freezes
// the automatic movement. A manual nudge or seek always works, whatever the state.

public struct TeleprompterRun: Equatable, Sendable {
    public private(set) var mode: TeleprompterMode
    public private(set) var isRunning: Bool
    /// The mode that toggling voice off returns to (manual until another mode has been used before voice).
    public private(set) var modeBeforeVoice: TeleprompterMode
    /// Fractional word index into the spoken words, from 0 to the word count.
    public private(set) var position: Double

    public init(mode: TeleprompterMode = .manual) {
        self.mode = mode
        self.isRunning = false
        self.modeBeforeVoice = mode == .voice ? .manual : mode
        self.position = 0
    }

    // MARK: Run state

    /// A freshly loaded script starts paused at the given position (0 for a new script). A bad number lands at the top.
    public mutating func loadScript(position: Double) {
        isRunning = false
        self.position = position.isFinite ? max(0, position) : 0
    }

    public mutating func play() { isRunning = true }
    public mutating func pause() { isRunning = false }
    public mutating func togglePlay() { isRunning.toggle() }

    // MARK: Mode

    /// Sets the mode. Entering voice from another mode remembers that mode; asking for voice while already in it changes nothing.
    public mutating func setMode(_ newMode: TeleprompterMode) {
        if newMode == .voice, mode != .voice { modeBeforeVoice = mode }
        mode = newMode
    }

    /// Voice off returns to the mode used before voice (manual by default); any other mode goes to voice and is remembered.
    public mutating func toggleVoice() {
        setMode(mode == .voice ? modeBeforeVoice : .voice)
    }

    // MARK: Movement

    /// One tick of the steady pace. Moves only when running in pace mode. `dt` is seconds: a negative or non-finite value counts as 0.
    /// `wpm` is clamped to 60...300. Stops running when it reaches the end (a long gap after sleep lands there too). A script with no words
    /// has no end to reach beyond the start, so it sits at 0 and stops.
    public mutating func advance(dt: Double, wpm: Int, wordCount: Int) {
        guard isRunning, mode == .pace else { return }
        guard wordCount > 0 else {
            position = 0
            isRunning = false
            return
        }
        let seconds = dt.isFinite && dt > 0 ? dt : 0
        let rate = Double(min(max(wpm, TeleprompterSettings.wpmRange.lowerBound), TeleprompterSettings.wpmRange.upperBound))
        let end = Double(wordCount)
        // A huge `seconds` can overflow to infinity here; the clamp below still lands on the end.
        position = Self.clamp(position + seconds * rate / 60, to: end)
        if position >= end { isRunning = false }
    }

    /// Moves by a number of words (negative goes back). Works in every state. A non-finite amount does nothing.
    public mutating func nudge(by words: Double, wordCount: Int) {
        guard words.isFinite else { position = Self.clamp(position, to: Double(max(wordCount, 0))); return }
        position = Self.clamp(position + words, to: Double(max(wordCount, 0)))
    }

    /// Jumps to a position (the aligner and the jump list use this), clamped to the script. A non-finite target does nothing.
    public mutating func seek(to target: Double, wordCount: Int) {
        guard target.isFinite else { position = Self.clamp(position, to: Double(max(wordCount, 0))); return }
        position = Self.clamp(target, to: Double(max(wordCount, 0)))
    }

    private static func clamp(_ x: Double, to end: Double) -> Double {
        guard !x.isNaN else { return 0 }
        return min(max(x, 0), end)
    }

    // MARK: Pace maths

    /// The WPM that finishes `words` in `minutes`, rounded and clamped to 60...300. A NaN time gives the default 150.
    public static func wpm(forFinishingIn minutes: Double, words: Int) -> Int {
        let range = TeleprompterSettings.wpmRange
        guard !minutes.isNaN else { return 150 }
        let raw = Double(max(words, 0)) / minutes
        guard !raw.isNaN else { return range.lowerBound }    // 0 words in 0 minutes
        let rounded = raw.rounded()
        if rounded >= Double(range.upperBound) { return range.upperBound }   // includes +infinity (no time at all)
        if rounded <= Double(range.lowerBound) { return range.lowerBound }   // includes a negative time
        return Int(rounded)
    }

    /// Steps the WPM by 5 per step (negative steps go down), clamped to 60...300.
    /// The top of a script ("Start from the top", the Home key).
    public static let top = 0.0
    /// The end of a script of `wordCount` spoken words (the End key).
    public static func end(wordCount: Int) -> Double { Double(max(wordCount, 0)) }

    public static func stepped(_ wpm: Int, by steps: Int) -> Int {
        let range = TeleprompterSettings.wpmRange
        // Step first, then clamp; the step count is held to a sane size and the add reports overflow instead of trapping.
        let delta = min(max(steps, -1000), 1000) * 5
        let (sum, overflowed) = wpm.addingReportingOverflow(delta)
        let stepped = overflowed ? (delta > 0 ? range.upperBound : range.lowerBound) : sum
        return min(max(stepped, range.lowerBound), range.upperBound)
    }
}
