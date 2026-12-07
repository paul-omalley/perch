import Foundation

/// What the speech follower is doing, for the window's flash messages and the Voice section of the page.
enum SpeechFollowerStatus: Equatable {
    case idle
    /// Getting ready (loading the model, opening the microphone), with words for the page.
    case preparing(String)
    case listening
    /// Stopped by a problem that needs Paul (no permission, no microphone, the model did not load, the device went away).
    case failed(String)
}

/// Listens to the microphone and reports what it hears as a rolling hypothesis: the text of the last few seconds, sent again
/// (revised) every fraction of a second. Main thread only: every method is called on the main thread and both callbacks arrive on
/// it. `stop` closes the microphone at once (the macOS indicator goes off) and nothing is reported after it. Audio and text are
/// never logged or written to disk.
protocol SpeechFollower: AnyObject {
    var onTranscript: ((String) -> Void)? { get set }
    /// Status changes. A `.failed` arriving while listening means the follower has already stopped itself.
    var onStatus: ((SpeechFollowerStatus) -> Void)? { get set }
    /// Opens the microphone (a CoreAudio device UID; empty for the system default) and starts listening. Throws when it cannot;
    /// throws `SpeechFollowerError.cancelled` when `stop` was called before it finished.
    func start(microphoneID: String) async throws
    func stop()
    /// Keeps listening but throws away the audio heard so far and any hypothesis in flight, so nothing said before a manual
    /// move can be reported after it.
    func clearHypothesis()
}

struct SpeechFollowerError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }

    static let cancelled = SpeechFollowerError(message: "Stopped")
    static let needsAppleSilicon = SpeechFollowerError(message: "Voice mode needs a Mac with Apple silicon")
    static let noMicrophone = SpeechFollowerError(message: "No microphone was found for Voice mode")
    static let microphoneMissing = SpeechFollowerError(message: "The microphone chosen for Voice mode is not connected")
    static let microphoneStopped = SpeechFollowerError(message: "The microphone stopped (it may have been unplugged), so Voice mode paused")
    static func microphoneFailed(_ reason: String) -> SpeechFollowerError {
        SpeechFollowerError(message: "The microphone could not be opened (\(reason))")
    }
    static func modelFailed(_ reason: String) -> SpeechFollowerError {
        SpeechFollowerError(message: "The speech model could not be loaded (\(reason)). Try downloading it again.")
    }
}
