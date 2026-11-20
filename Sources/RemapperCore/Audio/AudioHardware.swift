import Foundation

// The seam between the audio controller and the system. The app's CoreAudio layer is the only real implementation; tests use a fake,
// so nothing in RemapperCore ever touches a real audio device. Main thread only.

/// The system's audio devices: what is connected, the defaults, each key's level, and the writes Perch makes.
public protocol AudioHardware: AnyObject {
    /// The connected devices, in the system's order.
    func devices() -> [AudioDevice]
    /// The UID of the default device for the scope, if there is one.
    func defaultUID(_ scope: AudioScope) -> String?
    /// Makes the device the default for the scope. False when the system refused.
    func setDefault(uid: String, scope: AudioScope) -> Bool
    /// What the system reports for the key right now.
    func level(_ key: AudioKey) -> AudioLevel
    /// False when the system refused, or when it accepted the write and the device ignored it (the level read back did not move).
    func setMuted(_ muted: Bool, key: AudioKey) -> Bool
    /// False when the system refused, or when it accepted the write and the device ignored it (the level read back did not move).
    func setVolume(_ volume: Float, key: AudioKey) -> Bool
    /// Fires on the main queue for any change to the device list, the defaults, or a mute or volume property.
    var onChange: (() -> Void)? { get set }
}

/// What Perch remembers about devices that is not a setting (R-A2): the volume saved by the volume-only fallback, and last-seen names.
public protocol AudioStash: AnyObject {
    func volume(_ key: AudioKey) -> Float?
    /// `nil` forgets the saved volume.
    func setVolume(_ v: Float?, for key: AudioKey)
    func name(uid: String) -> String?
    func setName(_ name: String, uid: String)
    /// Keys the person unmuted while their device was unplugged. Each is given back once, when its device next connects.
    var pendingReleases: Set<AudioKey> { get set }
}
