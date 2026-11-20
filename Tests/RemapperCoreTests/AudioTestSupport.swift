import Foundation
@testable import RemapperCore

/// A fake of the system's audio devices. It records every write, applies it to its own state, then fires `onChange` the way CoreAudio
/// reports Perch's own writes back. A test simulates plugging, unplugging, a default change or an external unmute by changing the
/// state with the helpers below, each of which fires `onChange`. Never touches a real device.
final class FakeAudioHardware: AudioHardware {
    enum Write: Equatable {
        case setDefault(String, AudioScope)
        case setMuted(AudioKey, Bool)
        case setVolume(AudioKey, Float)
    }

    var connected: [AudioDevice]
    var defaults: [AudioScope: String] = [:]
    var levels: [AudioKey: AudioLevel] = [:]
    /// Every write Perch asked for, in order, including refused ones.
    private(set) var writes: [Write] = []
    /// UIDs whose writes the system refuses.
    var refusing: Set<String> = []
    /// Keys whose device accepts a write and ignores it, as the Wave XLR does. The write returns false and the key's control turns to
    /// `.ignored` afterwards, with a change reported, the way `CoreAudioHardware` finds it out by reading the write back.
    var ignoring: Set<AudioKey> = []
    /// After a mute or volume write, how many reads of that key still report the old level (the system catching up late).
    var staleReadsAfterWrite = 0
    private var stale: [AudioKey: (level: AudioLevel, reads: Int)] = [:]
    var onChange: (() -> Void)?

    init(_ devices: [AudioDevice] = []) { connected = devices }

    /// The mute and volume writes only.
    var levelWrites: [Write] { writes.filter { if case .setDefault = $0 { return false } else { return true } } }

    // MARK: AudioHardware

    func devices() -> [AudioDevice] { connected }
    func defaultUID(_ scope: AudioScope) -> String? { defaults[scope] }

    func level(_ key: AudioKey) -> AudioLevel {
        if let s = stale[key], s.reads > 0 {
            stale[key] = (s.level, s.reads - 1)
            return s.level
        }
        return levels[key] ?? AudioLevel(muted: nil, volume: nil)
    }

    func setDefault(uid: String, scope: AudioScope) -> Bool {
        writes.append(.setDefault(uid, scope))
        guard !refusing.contains(uid), connected.contains(where: { $0.uid == uid }) else { return false }
        defaults[scope] = uid
        onChange?()
        return true
    }

    func setMuted(_ muted: Bool, key: AudioKey) -> Bool {
        writes.append(.setMuted(key, muted))
        guard !refusing.contains(key.uid) else { return false }
        guard !noteIgnored(key) else { return false }
        write(key) { $0.muted = muted }
        return true
    }

    func setVolume(_ volume: Float, key: AudioKey) -> Bool {
        writes.append(.setVolume(key, volume))
        guard !refusing.contains(key.uid) else { return false }
        guard !noteIgnored(key) else { return false }
        write(key) { $0.volume = volume }
        return true
    }

    private func noteIgnored(_ key: AudioKey) -> Bool {
        guard ignoring.contains(key), let i = connected.firstIndex(where: { $0.uid == key.uid }) else { return false }
        if key.scope == .output { connected[i].outputMute = .ignored } else { connected[i].inputMute = .ignored }
        onChange?()
        return true
    }

    private func write(_ key: AudioKey, _ change: (inout AudioLevel) -> Void) {
        let old = levels[key] ?? AudioLevel(muted: nil, volume: nil)
        if staleReadsAfterWrite > 0 { stale[key] = (old, staleReadsAfterWrite) }
        var new = old
        change(&new)
        levels[key] = new
        onChange?()
    }

    // MARK: Simulated changes from outside Perch

    func plug(_ device: AudioDevice, output: AudioLevel? = nil, input: AudioLevel? = nil) {
        connected.append(device)
        if let output { levels[AudioKey(uid: device.uid, scope: .output)] = output }
        if let input { levels[AudioKey(uid: device.uid, scope: .input)] = input }
        onChange?()
    }

    func unplug(_ uid: String, newDefaultOutput: String? = nil) {
        connected.removeAll { $0.uid == uid }
        if let newDefaultOutput { defaults[.output] = newDefaultOutput }
        onChange?()
    }

    func externally(_ key: AudioKey, _ level: AudioLevel) {
        levels[key] = level
        onChange?()
    }

    func externallyChangeDefault(_ uid: String, scope: AudioScope) {
        defaults[scope] = uid
        onChange?()
    }

    func fireChange() { onChange?() }
}

/// The non-synced store of saved volumes and last-seen names, in memory.
final class InMemoryAudioStash: AudioStash {
    var volumes: [AudioKey: Float] = [:]
    var names: [String: String] = [:]
    var pendingReleases: Set<AudioKey> = []

    func volume(_ key: AudioKey) -> Float? { volumes[key] }
    func setVolume(_ v: Float?, for key: AudioKey) { volumes[key] = v }
    func name(uid: String) -> String? { names[uid] }
    func setName(_ name: String, uid: String) { names[uid] = name }
}

/// A clock the test moves by hand, and the scheduler it drives: work scheduled with `after` runs, in time order, when `advance` passes it.
final class TestClock {
    var date = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var scheduled: [(at: Date, seq: Int, work: () -> Void)] = []
    private var seq = 0
    /// How many scheduled jobs are still waiting.
    var pendingCount: Int { scheduled.count }

    func after(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        seq += 1
        scheduled.append((date.addingTimeInterval(delay), seq, work))
    }

    func advance(_ seconds: TimeInterval) {
        let end = date.addingTimeInterval(seconds)
        while let next = scheduled.filter({ $0.at <= end }).min(by: { ($0.at, $0.seq) < ($1.at, $1.seq) }) {
            scheduled.removeAll { $0.seq == next.seq }
            date = max(date, next.at)
            next.work()
        }
        date = end
    }
}

/// A fake Wave Link. A test sets `reachable` and `snapshot` by hand; `setMuted` records the write and, when allowed, applies it to the
/// snapshot like Wave Link does. Never opens a socket.
final class FakeWaveLink: WaveLinkService {
    struct Write: Equatable { var muted: Bool; var deviceID: String; var inputID: String }

    var reachable = false
    var snapshot: [WaveLinkInput] = []
    /// When true, `setMuted` returns false and changes nothing.
    var refusingWrites = false
    private(set) var writes: [Write] = []
    /// Every value `wantsConnection` was set to, in order.
    private(set) var wantsHistory: [Bool] = []
    var onChange: (() -> Void)?

    var isReachable: Bool { reachable }
    var inputs: [WaveLinkInput] { reachable ? snapshot : [] }
    var wantsConnection = false { didSet { wantsHistory.append(wantsConnection) } }

    func setMuted(_ muted: Bool, deviceID: String, inputID: String) -> Bool {
        writes.append(Write(muted: muted, deviceID: deviceID, inputID: inputID))
        guard reachable, !refusingWrites, let i = snapshot.firstIndex(where: { $0.deviceID == deviceID && $0.inputID == inputID }) else { return false }
        snapshot[i].isMuted = muted
        onChange?()
        return true
    }

    // MARK: Simulated changes from outside Perch

    func setReachable(_ value: Bool) { reachable = value; onChange?() }
    func externally(deviceID: String, inputID: String, muted: Bool) {
        if let i = snapshot.firstIndex(where: { $0.deviceID == deviceID && $0.inputID == inputID }) { snapshot[i].isMuted = muted }
        onChange?()
    }
}
