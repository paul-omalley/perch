import Foundation
import RemapperCore

/// What Perch remembers about audio devices that is not a setting (R-A2): the volume the volume-only fallback saved, last-seen names, and
/// the keys waiting to be given back. Kept in UserDefaults under `perch.audio.`, so it stays on this Mac and is never part of the synced
/// config. Main thread only, like the controller that uses it.
final class UserDefaultsAudioStash: AudioStash {
    private enum Keys {
        static let volumes = "perch.audio.volumes"
        static let names = "perch.audio.names"
        static let pendingReleases = "perch.audio.pendingReleases"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func volume(_ key: AudioKey) -> Float? {
        (volumes()[AudioStashCoding.string(for: key)] as? NSNumber)?.floatValue
    }

    func setVolume(_ v: Float?, for key: AudioKey) {
        var all = volumes()
        all[AudioStashCoding.string(for: key)] = v.map { NSNumber(value: $0) }
        defaults.set(all, forKey: Keys.volumes)
    }

    func name(uid: String) -> String? {
        (defaults.dictionary(forKey: Keys.names) as? [String: String])?[uid]
    }

    func setName(_ name: String, uid: String) {
        var all = (defaults.dictionary(forKey: Keys.names) as? [String: String]) ?? [:]
        // The controller refreshes names on every pass; only write when one actually changed.
        guard all[uid] != name else { return }
        all[uid] = name
        defaults.set(all, forKey: Keys.names)
    }

    var pendingReleases: Set<AudioKey> {
        get { Set((defaults.stringArray(forKey: Keys.pendingReleases) ?? []).compactMap(AudioStashCoding.key(from:))) }
        set { defaults.set(newValue.map(AudioStashCoding.string(for:)).sorted(), forKey: Keys.pendingReleases) }
    }

    private func volumes() -> [String: Any] { defaults.dictionary(forKey: Keys.volumes) ?? [:] }
}
