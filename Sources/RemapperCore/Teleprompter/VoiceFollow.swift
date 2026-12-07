import Foundation

// Voice mode's decisions, kept pure so they are tested: what counts as speech in a Whisper hypothesis, the rolling audio
// buffer the follower transcribes from, and when the service starts, stops or clears the microphone stream.
// The app side (WhisperKitFollower, TeleprompterService) only carries these out. Nothing here logs text.

// MARK: - Hypothesis text

public enum VoiceTranscript {
    /// The hypothesis with Whisper's non-speech output removed: special tokens (`<|en|>`), bracketed tags (`[BLANK_AUDIO]`,
    /// `(music)`, `[ Silence ]`), starred sound effects (`*coughs*`) and speaker-change markers (`>>`). Spaces are collapsed.
    /// A bracket that never closes is left alone, so its words still reach the aligner.
    public static func clean(_ hypothesis: String) -> String {
        var s = hypothesis
        for pattern in patterns {
            s = pattern.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        }
        return s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// True when the whole hypothesis is one of the phrases Whisper is known to invent over silence. A phrase that is only
    /// part of the hypothesis ("Thank you, and I am happy to take questions") is real speech and is kept.
    public static func isSilenceHallucination(_ hypothesis: String) -> Bool {
        let letters = clean(hypothesis).lowercased().unicodeScalars.map { CharacterSet.letters.contains($0) ? Character($0) : " " }
        let phrase = String(letters).split(separator: " ").joined(separator: " ")
        return silencePhrases.contains(phrase)
    }

    /// The text worth giving the aligner, or nil for silence, tags only or a silence hallucination.
    public static func speech(from hypothesis: String) -> String? {
        let text = clean(hypothesis)
        guard !text.isEmpty, !isSilenceHallucination(text) else { return nil }
        return text
    }

    static let silencePhrases: Set<String> = [
        "you", "thank you", "thanks for watching", "thank you for watching", "thank you so much for watching",
    ]

    private static let patterns: [NSRegularExpression] = [
        #"<\|[^|>]{0,40}\|>"#,          // special tokens
        #"\[[^\[\]\n]{0,60}\]"#,        // [BLANK_AUDIO], [Music], [ Silence ]
        #"\([^()\n]{0,60}\)"#,          // (music), (upbeat music), (laughs)
        #"\*[^*\n]{1,40}\*"#,           // *coughs*
        #">>"#,                         // speaker change
    ].map { try! NSRegularExpression(pattern: $0) }
}

// MARK: - Rolling audio

/// The newest audio samples, at most `capacity` of them (16 kHz mono floats). The follower appends from the microphone and
/// transcribes the latest few seconds; `clear` throws the old audio away after a nudge so a stale hypothesis cannot return.
/// A value type: the follower guards it with a lock.
public struct RollingSamples: Sendable {
    public let capacity: Int
    private var storage: [Float] = []
    /// Every sample ever appended, cleared or not (the follower uses it to see whether new audio arrived).
    public private(set) var totalAppended = 0

    public init(capacity: Int) {
        self.capacity = max(capacity, 1)
        storage.reserveCapacity(self.capacity)
    }

    public var count: Int { storage.count }

    public mutating func append(_ samples: [Float]) {
        totalAppended += samples.count
        if samples.count >= capacity {
            storage = Array(samples.suffix(capacity))
            return
        }
        let overflow = storage.count + samples.count - capacity
        if overflow > 0 { storage.removeFirst(overflow) }
        storage.append(contentsOf: samples)
    }

    /// The newest `n` samples (fewer when there are not that many yet).
    public func latest(_ n: Int) -> [Float] {
        guard n > 0 else { return [] }
        return Array(storage.suffix(n))
    }

    public mutating func clear() { storage.removeAll(keepingCapacity: true) }

    /// Root mean square loudness; 0 for no samples or any sample that is not a finite number.
    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for x in samples {
            guard x.isFinite else { return 0 }
            sum += x * x
        }
        return (sum / Float(samples.count)).squareRoot()
    }
}

// MARK: - The service's voice decisions

/// When the microphone listens and what reaches the aligner. The service owns one, rebuilds it with each script, and turns the
/// commands it returns into calls on the speech follower (`start`, `stop`, and clearing the pending hypothesis).
///
/// Rules: listen only in Voice mode, while running, with the window showing and words to read (Pause, leaving Voice mode, hiding
/// and quitting all stop the microphone). Every manual move re-anchors the aligner and, while listening, clears the rolling
/// hypothesis: the aligner's fence covers only the last few words heard, so old text left in the stream could otherwise drag the
/// cursor back. Text that arrives while not listening (a decode that finished after Pause) is dropped.
public struct VoiceFollowCore {
    public struct Conditions: Equatable, Sendable {
        public var mode: TeleprompterMode
        public var isRunning: Bool
        public var isShowing: Bool
        public var hasWords: Bool

        public init(mode: TeleprompterMode, isRunning: Bool, isShowing: Bool, hasWords: Bool) {
            self.mode = mode; self.isRunning = isRunning; self.isShowing = isShowing; self.hasWords = hasWords
        }
    }

    public enum Command: Equatable, Sendable {
        /// Open the microphone and start transcribing.
        case start
        /// Close the microphone (the macOS indicator goes off).
        case stop
        /// Keep listening but throw away the audio and hypothesis so far.
        case clear
    }

    public enum MicrophoneAccess: Sendable { case notDetermined, authorised, denied }

    public enum StartStep: Equatable, Sendable {
        case start(model: String)
        /// Ask macOS for the microphone (the first time only), then come back here.
        case requestMicrophone
        case fail(String)
    }

    public static let needsModelMessage = "Download a speech model first"
    public static let microphoneDeniedMessage = "Voice mode needs the microphone. Allow Perch in System Settings > Privacy & Security > Microphone."

    private var aligner: ScriptAligner
    public private(set) var isListening = false

    /// The aligner's place: the index of the next spoken word to be read.
    public var position: Int { aligner.position }

    /// `scriptWords` are the raw spoken words (`ScriptStats.spokenWords`), so indices match `TeleprompterRun.position`.
    public init(scriptWords: [String], position: Int) {
        aligner = ScriptAligner(scriptWords: scriptWords, startIndex: position)
    }

    public static func shouldListen(_ c: Conditions) -> Bool {
        c.mode == .voice && c.isRunning && c.isShowing && c.hasWords
    }

    /// The command that brings the microphone in line with the conditions, or nil when it already is.
    public mutating func update(_ c: Conditions) -> Command? {
        let want = Self.shouldListen(c)
        guard want != isListening else { return nil }
        isListening = want
        return want ? .start : .stop
    }

    /// Quitting or tearing down: stop, whatever the conditions.
    public mutating func stopAll() -> Command? {
        guard isListening else { return nil }
        isListening = false
        return .stop
    }

    /// The follower failed (no permission, no microphone, the model did not load, the device went away). The service pauses;
    /// the next Play asks to start again.
    public mutating func failed() { isListening = false }

    /// The latest rolling hypothesis. Returns the new place when the cursor moved forward.
    public mutating func hear(_ hypothesis: String) -> Int? {
        guard isListening, let text = VoiceTranscript.speech(from: hypothesis) else { return nil }
        return aligner.hear(text)
    }

    /// Paul moved the place by hand (a nudge, a sentence or section jump, a seek). Re-anchors the aligner there.
    public mutating func moved(to index: Int) -> Command? {
        guard index != aligner.position else { return nil }
        aligner.reanchor(at: index)
        return isListening ? .clear : nil
    }

    /// A new or reloaded script: a fresh aligner at the given place.
    public mutating func load(scriptWords: [String], position: Int) -> Command? {
        aligner = ScriptAligner(scriptWords: scriptWords, startIndex: position)
        return isListening ? .clear : nil
    }

    /// What starting Voice mode does first. The microphone is only ever asked for once there is a model to listen with.
    public static func startStep(modelToRun: String?, microphone: MicrophoneAccess) -> StartStep {
        guard let model = modelToRun else { return .fail(needsModelMessage) }
        switch microphone {
        case .authorised: return .start(model: model)
        case .notDetermined: return .requestMicrophone
        case .denied: return .fail(microphoneDeniedMessage)
        }
    }
}

// MARK: - Easing

/// How the window follows the voice: each match sets a target and the place glides towards it frame by frame instead of jumping,
/// so the read-along line moves like a steady scroll. The target sits a couple of words past the last matched word, which hides
/// some of the recogniser's lag (about a second) without running ahead when Paul stops.
public enum VoiceEase {
    /// Seconds for the remaining distance to shrink by a factor of e (so about 98 percent of a move is done in a second).
    public static let timeConstant = 0.25
    /// Closer than this (in words) counts as there.
    public static let snapDistance = 0.01
    /// Words ahead of the last matched word that the window aims for.
    public static let lookAheadWords = 2

    /// The place one frame of `dt` seconds later. Independent of the frame rate; never overshoots; a bad frame or target does nothing.
    public static func step(from current: Double, to target: Double, dt: Double) -> Double {
        guard dt.isFinite, dt > 0, current.isFinite, target.isFinite else { return current }
        let remaining = (target - current) * exp(-dt / timeConstant)
        return abs(remaining) < snapDistance ? target : target - remaining
    }

    /// The place to glide to after the aligner matched up to `matched`, within the script.
    public static func target(matched: Int, wordCount: Int) -> Double {
        Double(min(max(matched + lookAheadWords, 0), max(wordCount, 0)))
    }
}
