import Foundation
import RemapperCore

#if arch(arm64)
import AudioToolbox
import AVFoundation
import CoreAudio
import WhisperKit

/// The speech follower: WhisperKit on the device. Audio from the chosen input device goes into a rolling buffer; every
/// `step` seconds the newest `window` seconds are transcribed and the text is sent as the latest hypothesis (the aligner reads
/// only its last dozen words, so short frequent updates suit it better than a long growing transcript). The model is loaded once
/// and kept across Pause and Play; only the audio engine is torn down on `stop`, which turns the macOS microphone indicator off.
///
/// Threads: the public methods run on the main thread and the callbacks are delivered there. The audio engine is set up and torn
/// down on a private serial queue; the tap appends samples under a lock; transcription runs in a detached task. A generation
/// number, bumped by `stop` and `clearHypothesis`, makes sure a decode that started before either is never reported.
/// `@unchecked Sendable` because of that split: the callbacks are only touched on the main thread, `engine` and `configObserver`
/// only on `audioQueue`, and everything else is immutable or behind `Shared`'s lock.
final class WhisperKitFollower: SpeechFollower, @unchecked Sendable {
    var onTranscript: ((String) -> Void)?
    var onStatus: ((SpeechFollowerStatus) -> Void)?

    /// Seconds of audio in each hypothesis (about 20 words at a reading pace; the aligner looks at the last 12).
    static let windowSeconds = 8.0
    /// Seconds between hypotheses (the benchmarked setting: small.en needs 0.25 to 0.33 s of work for each).
    static let stepSeconds = 1.0
    /// Seconds of audio kept in memory (the window plus some slack). Nothing is ever written to disk.
    static let bufferSeconds = 12.0
    /// Below this loudness (RMS) the window is taken as silence and not transcribed (saves work and avoids invented text).
    static let silenceRMS: Float = 0.002
    static let sampleRate = Double(WhisperKit.sampleRate)

    let modelID: String
    private let modelFolder: URL
    private let tokenizerBase: URL
    private let model: ModelHolder
    private let shared = Shared(capacity: Int(bufferSeconds * sampleRate))
    private let audioQueue = DispatchQueue(label: "Perch.teleprompter.voice-audio")
    private var engine: AVAudioEngine?                // audioQueue only
    private var configObserver: NSObjectProtocol?     // audioQueue only
    private var restarts: [Date] = []                 // audioQueue only: recent rebuilds after a configuration change

    /// Rebuilds allowed after configuration changes within `restartWindow` seconds before giving up.
    static let maxRestarts = 3
    static let restartWindow: TimeInterval = 10

    init(modelID: String, modelFolder: URL, tokenizerBase: URL) {
        self.modelID = modelID
        self.modelFolder = modelFolder
        self.tokenizerBase = tokenizerBase
        self.model = ModelHolder(modelFolder: modelFolder, tokenizerBase: tokenizerBase)
    }

    deinit {
        shared.endSession()
        let queue = audioQueue
        let engine = engine
        let observer = configObserver
        queue.async { Self.tearDown(engine, observer) }
    }

    // MARK: SpeechFollower

    func start(microphoneID: String) async throws {
        let session = shared.beginSession()
        await deliver(.preparing("Loading the speech model"), session: session)
        let whisper: LoadedModel
        do { whisper = try await model.get() } catch {
            guard shared.isCurrent(session) else { throw SpeechFollowerError.cancelled }
            Log.info("teleprompter: speech model did not load (\(type(of: error)))")
            throw SpeechFollowerError.modelFailed((error as NSError).localizedDescription)
        }
        guard shared.isCurrent(session) else { throw SpeechFollowerError.cancelled }
        await deliver(.preparing("Opening the microphone"), session: session)
        try await openMicrophone(uid: microphoneID, session: session)
        guard shared.isCurrent(session) else { throw SpeechFollowerError.cancelled }
        startLoop(whisper, session: session)
        await deliver(.listening, session: session)
    }

    func stop() {
        shared.endSession()
        audioQueue.async { [weak self] in
            guard let self else { return }
            Self.tearDown(self.engine, self.configObserver)
            self.engine = nil
            self.configObserver = nil
        }
        onStatus?(.idle)
    }

    func clearHypothesis() { shared.clear() }

    // MARK: Microphone

    private func openMicrophone(uid: String, session: Int) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            audioQueue.async { [weak self] in
                guard let self else { done.resume(throwing: SpeechFollowerError.cancelled); return }
                guard self.shared.isCurrent(session) else { done.resume(throwing: SpeechFollowerError.cancelled); return }
                do {
                    try self.setUpEngine(uid: uid, session: session)
                    done.resume()
                } catch {
                    Self.tearDown(self.engine, self.configObserver)
                    self.engine = nil
                    self.configObserver = nil
                    done.resume(throwing: error)
                }
            }
        }
    }

    /// audioQueue. Builds a fresh engine on the chosen device, converting whatever it delivers to 16 kHz mono.
    private func setUpEngine(uid: String, session: Int) throws {
        Self.tearDown(engine, configObserver)
        engine = nil
        configObserver = nil
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if !uid.isEmpty {
            guard var device = Self.deviceID(uid: uid) else { throw SpeechFollowerError.microphoneMissing }
            guard let unit = input.audioUnit,
                  AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &device, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
            else { throw SpeechFollowerError.microphoneMissing }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechFollowerError.noMicrophone }
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: mono)
        else { throw SpeechFollowerError.microphoneFailed("unsupported audio format") }
        converter.downmix = true
        let shared = self.shared
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { buffer, _ in
            guard shared.isCurrent(session), let samples = Self.convert(buffer, with: converter, to: mono) else { return }
            shared.append(samples)
        }
        // The engine stops itself when its device changes: the device went away, the default input changed, or a Bluetooth
        // headset switched profile as its microphone opened. Rebuild it on the same choice; when that fails (the chosen device is
        // gone) or keeps happening, stop and report it so the service pauses.
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) {
            [weak self] _ in
            guard let self else { return }
            self.audioQueue.async { self.engineChanged(uid: uid, session: session) }
        }
        self.engine = engine
        engine.prepare()
        do { try engine.start() } catch {
            Log.info("teleprompter: microphone did not start (\(type(of: error)))")
            throw SpeechFollowerError.microphoneFailed((error as NSError).localizedDescription)
        }
    }

    /// audioQueue.
    private func engineChanged(uid: String, session: Int) {
        guard shared.isCurrent(session) else { return }
        let now = Date()
        restarts = restarts.filter { now.timeIntervalSince($0) < Self.restartWindow } + [now]
        if restarts.count <= Self.maxRestarts, (try? setUpEngine(uid: uid, session: session)) != nil { return }
        Self.tearDown(engine, configObserver)
        engine = nil
        configObserver = nil
        guard shared.isCurrent(session) else { return }
        shared.endSession()
        DispatchQueue.main.async { self.onStatus?(.failed(SpeechFollowerError.microphoneStopped.message)) }
    }

    private static func tearDown(_ engine: AVAudioEngine?, _ observer: NSObjectProtocol?) {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> [Float]? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if fed { inputStatus.pointee = .noDataNow; return nil }
            fed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil, let channel = out.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
    }

    /// The live device with this CoreAudio UID (the id changes on every replug, the UID does not).
    private static func deviceID(uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var cfUID = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &cfUID) { pointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout<CFString>.size), pointer, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    // MARK: Transcribing

    private func startLoop(_ loaded: LoadedModel, session: Int) {
        let shared = self.shared
        let previous = shared.takeLoop()
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            await previous?.value      // never two decodes at once on the same model
            let options = Self.decodingOptions
            let window = Int(Self.windowSeconds * Self.sampleRate)
            var lastTotal = -1
            while !Task.isCancelled, shared.isCurrent(session) {
                let began = Date()
                let (samples, total, generation) = shared.snapshot(window)
                if total != lastTotal, samples.count >= Int(Self.sampleRate / 2) {
                    lastTotal = total
                    var text = ""
                    if RollingSamples.rms(samples) >= Self.silenceRMS {
                        let results = (try? await loaded.whisper.transcribe(audioArray: samples, decodeOptions: options)) ?? []
                        text = results.map(\.text).joined(separator: " ")
                    }
                    guard let self else { return }
                    let hypothesis = text
                    await MainActor.run {
                        guard shared.isCurrent(session), shared.generation == generation else { return }
                        self.onTranscript?(hypothesis)
                    }
                }
                let wait = Self.stepSeconds - Date().timeIntervalSince(began)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            }
        }
        shared.setLoop(task)
    }

    /// Greedy English decoding with no retries (speed matters more than a second try on a few seconds of audio). The log
    /// probability thresholds are off: with them on, about a third of the windows that start mid-word came back empty in the
    /// benchmark, which left the cursor still for seconds at a time. WhisperKit's no-speech threshold does not help here: its
    /// text decoder never fills in the no-speech probability (it stays 0), so the threshold never fires. The real defences
    /// against silence and noise are the loudness gate (quiet windows are never transcribed) and the hallucination guard
    /// (`VoiceTranscript`: sign-offs cut from the end, decoding loops collapsed).
    static let decodingOptions = DecodingOptions(
        task: .transcribe, language: "en", temperature: 0, temperatureFallbackCount: 0, sampleLength: 96,
        usePrefillPrompt: true, skipSpecialTokens: true, withoutTimestamps: true, suppressBlank: true,
        logProbThreshold: nil, firstTokenLogProbThreshold: nil
    )

    // MARK: Main thread delivery

    private func deliver(_ status: SpeechFollowerStatus, session: Int) async {
        await MainActor.run {
            guard self.shared.isCurrent(session) else { return }
            self.onStatus?(status)
        }
    }
}

/// A loaded model. `@unchecked Sendable`: it is used by one transcription loop at a time (each new loop waits for the last).
private final class LoadedModel: @unchecked Sendable {
    let whisper: WhisperKit
    init(_ whisper: WhisperKit) { self.whisper = whisper }
}

/// Loads the model once, on first use, and keeps it.
private actor ModelHolder {
    private let modelFolder: URL
    private let tokenizerBase: URL
    private var loaded: LoadedModel?
    private var loading: Task<LoadedModel, Error>?

    init(modelFolder: URL, tokenizerBase: URL) {
        self.modelFolder = modelFolder
        self.tokenizerBase = tokenizerBase
    }

    func get() async throws -> LoadedModel {
        if let loaded { return loaded }
        if let loading { return try await loading.value }
        let folder = modelFolder.path, tokenizer = tokenizerBase
        let task = Task<LoadedModel, Error> {
            // verbose off: WhisperKit logs nothing (it could otherwise print transcriptions). download off: never the network.
            LoadedModel(try await WhisperKit(WhisperKitConfig(modelFolder: folder, tokenizerFolder: tokenizer, verbose: false,
                                                              logLevel: .none, prewarm: false, load: true, download: false)))
        }
        loading = task
        do {
            let whisper = try await task.value
            loaded = whisper
            loading = nil
            return whisper
        } catch {
            loading = nil
            throw error
        }
    }
}

/// State shared between the main thread, the audio tap and the transcription task, under one lock.
private final class Shared: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: RollingSamples
    private var session = 0
    private var active = false
    private var currentGeneration = 0
    private var loop: Task<Void, Never>?

    init(capacity: Int) { samples = RollingSamples(capacity: capacity) }

    func beginSession() -> Int {
        lock.withLock {
            session += 1
            active = true
            currentGeneration += 1
            samples.clear()
            return session
        }
    }

    /// Stops reporting: the running session ends, its audio is thrown away and the transcription loop is cancelled.
    func endSession() {
        let task: Task<Void, Never>? = lock.withLock {
            session += 1
            active = false
            currentGeneration += 1
            samples.clear()
            return loop
        }
        task?.cancel()
    }

    func isCurrent(_ s: Int) -> Bool { lock.withLock { active && s == session } }

    var generation: Int { lock.withLock { currentGeneration } }

    func clear() {
        lock.withLock {
            currentGeneration += 1
            samples.clear()
        }
    }

    func append(_ new: [Float]) { lock.withLock { samples.append(new) } }

    func snapshot(_ n: Int) -> (samples: [Float], total: Int, generation: Int) {
        lock.withLock { (samples.latest(n), samples.totalAppended, currentGeneration) }
    }

    func takeLoop() -> Task<Void, Never>? { lock.withLock { loop } }
    func setLoop(_ task: Task<Void, Never>) { lock.withLock { loop = task } }
}

#else

/// Intel Macs: WhisperKit's models need Apple silicon, so Voice mode reports that instead of starting.
final class WhisperKitFollower: SpeechFollower {
    var onTranscript: ((String) -> Void)?
    var onStatus: ((SpeechFollowerStatus) -> Void)?
    let modelID: String

    init(modelID: String, modelFolder: URL, tokenizerBase: URL) { self.modelID = modelID }

    func start(microphoneID: String) async throws { throw SpeechFollowerError.needsAppleSilicon }
    func stop() { onStatus?(.idle) }
    func clearHypothesis() {}
}

#endif
