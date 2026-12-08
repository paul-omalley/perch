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

    /// The text worth giving the aligner, or nil for silence, tags only or a silence hallucination. Also tidied:
    /// - a run of 3 or more identical words (a decoding loop, "the the the") becomes one; two stay ("very very");
    /// - a sign-off Whisper invents at the end of a window ("Thank you for watching this video", "Please subscribe") is cut from
    ///   the end, after at least one real word. Never from the middle of speech.
    /// `keepSignOff` gets a sign-off's words (lower case, letters only) and returns true when the script itself says them near
    /// the current place (a genuine "...and thank you"): such a phrase is kept, at the end or as the whole hypothesis.
    /// A lone "you" is always dropped.
    public static func speech(from hypothesis: String, keepSignOff: ([String]) -> Bool = { _ in false }) -> String? {
        var words = collapsingLoops(clean(hypothesis).split(separator: " ").map(String.init))
        var stripped = true
        while stripped {
            stripped = false
            let keys = words.map(key)
            for phrase in signOffs where phrase.count < keys.count && Array(keys.suffix(phrase.count)) == phrase && !keepSignOff(phrase) {
                words.removeLast(phrase.count)
                while let last = words.last, key(last).isEmpty { words.removeLast() }
                stripped = true
                break
            }
        }
        let text = words.joined(separator: " ")
        guard !text.isEmpty else { return nil }
        let keys = words.map(key).filter { !$0.isEmpty }
        if silencePhrases.contains(keys.joined(separator: " ")), keys != ["you"], keepSignOff(keys) { return text }
        return isSilenceHallucination(text) ? nil : text
    }

    /// A word for comparing: lower case, letters only.
    static func key(_ word: String) -> String {
        String(word.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) }.map(Character.init))
    }

    /// Runs of 3 or more words that are the same (ignoring case and punctuation) kept once, as first written.
    static func collapsingLoops(_ words: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < words.count {
            var j = i + 1
            let k = key(words[i])
            while j < words.count, !k.isEmpty, key(words[j]) == k { j += 1 }
            out.append(contentsOf: j - i >= 3 ? [words[i]] : Array(words[i..<j]))
            i = j
        }
        return out
    }

    static let silencePhrases: Set<String> = [
        "you", "thank you", "thanks for watching", "thank you for watching", "thank you so much for watching",
        "please subscribe", "thank you for watching this video",
    ]

    /// Sign-offs cut from the end of a hypothesis, longest first so the whole phrase goes.
    static let signOffs: [[String]] = [
        "thank you so much for watching", "thank you for watching this video", "thank you for watching", "thanks for watching",
        "like and subscribe", "please subscribe", "thank you",
    ].map { $0.split(separator: " ").map(String.init) }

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
    /// The same, flashed on screen (from the Voice hot key, say), where it must also say where the models are.
    public static let needsModelFlash = "Download a speech model first (Teleprompter settings, Voice)."
    public static let microphoneDeniedMessage = "Voice mode needs the microphone. Allow Perch in System Settings > Privacy & Security > Microphone."

    private var aligner: ScriptAligner
    private var scriptKeys: [String]
    public private(set) var isListening = false

    /// The aligner's place: the index of the next spoken word to be read.
    public var position: Int { aligner.position }

    /// `scriptWords` are the raw spoken words (`ScriptStats.spokenWords`), so indices match `TeleprompterRun.position`.
    public init(scriptWords: [String], position: Int) {
        aligner = ScriptAligner(scriptWords: scriptWords, startIndex: position)
        scriptKeys = scriptWords.map(VoiceTranscript.key)
    }

    /// Script words around the place checked for a sign-off the script really says (behind too: it may just have been read).
    static let signOffBehind = 12
    static let signOffAhead = 30

    public static func shouldListen(_ c: Conditions) -> Bool {
        c.mode == .voice && c.isRunning && c.isShowing && c.hasWords
    }

    /// The command that brings the microphone in line with the conditions, or nil when it already is. `anchor` is the run's
    /// place (whole words): on every start (Play, a switch into Voice while running, any other route) the aligner follows from
    /// there, unless the run is only up to `VoiceEase.lookAheadWords` past the aligner (the window's own glide after the last
    /// match), so Pause then Play skips nothing. Pace and other movers never re-anchor while they run, which is why this is needed.
    public mutating func update(_ c: Conditions, anchor: Int? = nil) -> Command? {
        let want = Self.shouldListen(c)
        guard want != isListening else { return nil }
        isListening = want
        if want, let anchor {
            let ahead = anchor - aligner.position
            if !(0...VoiceEase.lookAheadWords).contains(ahead) { aligner.reanchor(at: anchor) }
        }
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
        guard isListening, let text = VoiceTranscript.speech(from: hypothesis, keepSignOff: scriptSays) else { return nil }
        return aligner.hear(text)
    }

    /// True when the script has these words, in order, near the aligner's place.
    private func scriptSays(_ phrase: [String]) -> Bool {
        guard !phrase.isEmpty else { return false }
        let lo = max(0, aligner.position - Self.signOffBehind)
        let hi = min(scriptKeys.count, aligner.position + Self.signOffAhead)
        guard hi - lo >= phrase.count else { return false }
        for start in lo...(hi - phrase.count) where Array(scriptKeys[start..<(start + phrase.count)]) == phrase { return true }
        return false
    }

    /// Paul moved the place by hand (a nudge, a sentence or section jump, a seek). Always re-anchors the aligner there, even at
    /// the place it already holds (that refreshes the fence over the words heard so far), and while listening asks for the
    /// hypothesis to be cleared. Only manual moves come here; the window's glide after a match never does.
    public mutating func moved(to index: Int) -> Command? {
        aligner.reanchor(at: index)
        return isListening ? .clear : nil
    }

    /// A new or reloaded script: a fresh aligner at the given place.
    public mutating func load(scriptWords: [String], position: Int) -> Command? {
        aligner = ScriptAligner(scriptWords: scriptWords, startIndex: position)
        scriptKeys = scriptWords.map(VoiceTranscript.key)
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
