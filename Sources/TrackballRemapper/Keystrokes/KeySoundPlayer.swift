import AVFoundation
import RemapperCore

/// Plays the sound of a keyboard as keys go down and up. A pack is a folder of recordings (`<n>-down.wav`, `<n>-up.wav`) with an index
/// (`packs.json`) in the app's KeyboardSounds folder. Each key always uses the same recording, panned toward its side of the keyboard, and
/// a few voices play at once so fast typing never cuts a sound short.
final class KeySoundPlayer {
    static let shared = KeySoundPlayer()

    private struct Loaded { var name: String; var pack: KeyboardSoundPacks.Pack; var down: [Int: AVAudioPCMBuffer]; var up: [Int: AVAudioPCMBuffer] }

    private let engine = AVAudioEngine()
    private var voices: [AVAudioPlayerNode] = []
    private var next = 0
    private var loaded: Loaded?
    private var loading: String?
    private var started = false
    private let queue = DispatchQueue(label: "perch.keysounds", qos: .userInitiated)
    private let voiceCount = 10

    /// The folder the packs live in: the app's resources, or the repository's own folder when running from a build folder.
    private lazy var root: URL? = {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("KeyboardSounds"), FileManager.default.fileExists(atPath: url.path) { return url }
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/KeyboardSounds")
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }()

    private lazy var index: [String: KeyboardSoundPacks.Pack] = {
        guard let root, let data = try? Data(contentsOf: root.appendingPathComponent("packs.json")),
              let packs = try? JSONDecoder().decode([String: KeyboardSoundPacks.Pack].self, from: data) else { return [:] }
        return packs
    }()

    /// The typewriter bell Klack plays on Return: `ding-down` and `ding-up`, shared by every pack. Loaded the first time it is wanted.
    private lazy var bell: (down: AVAudioPCMBuffer?, up: AVAudioPCMBuffer?) = {
        guard let root else { return (nil, nil) }
        return (Self.read(root.appendingPathComponent("ding-down.wav")), Self.read(root.appendingPathComponent("ding-up.wav")))
    }()

    /// Whether the bell recordings are there (they are not when running from a build with no sound packs).
    var hasBell: Bool { bell.down != nil }

    /// The packs that can be chosen, by name.
    var packNames: [String] { index.keys.sorted() }

    /// Make a pack ready (loading its recordings in the background the first time). Cheap to call again with the same name.
    func use(pack name: String) {
        guard loaded?.name != name, loading != name, let pack = index[name], let root else { return }
        loading = name
        let folder = root.appendingPathComponent(name)
        queue.async { [weak self] in
            var down: [Int: AVAudioPCMBuffer] = [:], up: [Int: AVAudioPCMBuffer] = [:]
            for n in pack.keys {
                down[n] = Self.read(folder.appendingPathComponent("\(n)-down.wav"))
                up[n] = Self.read(folder.appendingPathComponent("\(n)-up.wav"))
            }
            DispatchQueue.main.async {
                guard let self, self.loading == name else { return }
                self.loaded = Loaded(name: name, pack: pack, down: down, up: up)
                self.loading = nil
            }
        }
    }

    private static func read(_ url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else { return nil }
        do { try file.read(into: buffer) } catch { return nil }
        return buffer
    }

    /// Start the audio engine (when Keystrokes sounds are wanted) and stop it when they are not.
    func setRunning(_ on: Bool) {
        if on { startIfNeeded() } else { stop() }
    }

    private func startIfNeeded() {
        guard !started else { return }
        started = true
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 1, interleaved: false)!
        for _ in 0..<voiceCount {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            voices.append(node)
        }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, self.started else { return }
            try? self.engine.start()
            self.voices.forEach { $0.play() }
        }
        engine.prepare()
        do { try engine.start(); voices.forEach { $0.play() } } catch { Log.info("keyboard sounds could not start the audio engine: \(error.localizedDescription)"); started = false }
    }

    private func stop() {
        guard started else { return }
        started = false
        voices.forEach { $0.stop(); engine.detach($0) }
        voices = []
        engine.stop()
    }

    /// Testing only: the loudest sample the engine sends to the speakers while `body` plays sounds.
    func peakLevel(whilePlaying body: () -> Void) async -> Float {
        var peak: Float = 0
        voices.forEach { $0.stop(); $0.play() }
        try? await Task.sleep(nanoseconds: 300_000_000)
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            for c in 0..<Int(buffer.format.channelCount) { for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[c][i])) } }
        }
        body()
        try? await Task.sleep(nanoseconds: 700_000_000)
        engine.mainMixerNode.removeTap(onBus: 0)
        return peak
    }

    /// Testing only: how many recordings the loaded pack holds, and whether the engine is running.
    var statusLine: String { "pack \(loaded?.name ?? "none"): \(loaded?.down.values.filter { $0 != nil }.count ?? 0) down, \(loaded?.up.count ?? 0) up; engine \(engine.isRunning ? "running" : "stopped"); \(voices.count) voices" }

    /// A copy of a recording at a different level.
    private static func scaled(_ buffer: AVAudioPCMBuffer, by gain: Float) -> AVAudioPCMBuffer {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength),
              let from = buffer.floatChannelData, let to = copy.floatChannelData else { return buffer }
        copy.frameLength = buffer.frameLength
        for c in 0..<Int(buffer.format.channelCount) {
            for i in 0..<Int(buffer.frameLength) { to[c][i] = from[c][i] * gain }
        }
        return copy
    }

    /// Ring the bell for Return going down or up, in the middle of the stereo picture.
    func playBell(down: Bool, volume: Double) {
        guard started, !voices.isEmpty, let buffer = down ? bell.down : bell.up else { return }
        schedule(buffer, pan: 0, volume: volume, down: down)
    }

    /// Play one key going down or up.
    func play(keyCode: Int, down: Bool, volume: Double, spread: Double) {
        guard started, let loaded, let n = KeyboardSoundPacks.sound(forKeyCode: keyCode, in: loaded.pack),
              let buffer = (down ? loaded.down[n] : loaded.up[n]) else { return }
        schedule(buffer, pan: KeyboardSoundPacks.pan(forKeyCode: keyCode, spread: spread), volume: volume, down: down)
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, pan: Double, volume: Double, down: Bool) {
        guard !voices.isEmpty else { return }
        let node = voices[next % voices.count]
        next += 1
        node.pan = Float(pan)
        // A touch of difference each time, so a run of the same key does not sound like one recording on repeat.
        // The level is applied to the samples themselves: the player node's own volume did not change what came out of the speakers.
        let gain = Float(min(max(volume, 0), 1) * Double.random(in: 0.88...1.0) * (down ? 1 : 0.8))
        guard gain > 0.001 else { return }
        node.scheduleBuffer(Self.scaled(buffer, by: gain), at: nil, options: .interrupts, completionHandler: nil)
        if !node.isPlaying { node.play() }
    }
}
