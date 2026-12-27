import Foundation

// The audio device switcher's settings (Mac): whether it is on, whether Perch keeps a muted device muted, and the devices it hides or keeps muted.
// Devices are named by their stable CoreAudio UID, never by their volatile numeric id. Mute is per scope (a headset has an output and an input),
// so there are two lists. Nothing here is a runtime state: what is playing now is read from the system.

public struct AudioSettings: Codable, Equatable, Sendable {
    /// The audio switcher in the menu, and everything that follows from it.
    public var enabled: Bool
    /// Keep a device muted when it comes back (replugged, reconnected, or the Mac wakes), for the devices in the two muted lists.
    public var keepMuted: Bool
    /// UIDs of devices the menu leaves out, in both the output and the input list.
    public var hiddenDevices: [String]
    /// UIDs of output devices Perch keeps muted.
    public var mutedOutputs: [String]
    /// UIDs of input devices Perch keeps muted.
    public var mutedInputs: [String]
    /// The MIC LIVE / MUTED corner pill.
    public var micPill = false
    /// Optional held shortcuts for push-to-talk and push-to-mute.
    public var talkKeyCode: Int?
    public var talkModifiers: [String] = []
    public var muteKeyCode: Int?
    public var muteModifiers: [String] = []

    public init(enabled: Bool = true, keepMuted: Bool = true, hiddenDevices: [String] = [], mutedOutputs: [String] = [], mutedInputs: [String] = []) {
        self.enabled = enabled; self.keepMuted = keepMuted
        self.hiddenDevices = hiddenDevices; self.mutedOutputs = mutedOutputs; self.mutedInputs = mutedInputs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AudioSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        enabled = get(.enabled, d.enabled); keepMuted = get(.keepMuted, d.keepMuted)
        hiddenDevices = get(.hiddenDevices, d.hiddenDevices); mutedOutputs = get(.mutedOutputs, d.mutedOutputs); mutedInputs = get(.mutedInputs, d.mutedInputs)
        micPill = get(.micPill, false); talkModifiers = get(.talkModifiers, []); muteModifiers = get(.muteModifiers, [])
        talkKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .talkKeyCode)) ?? nil
        muteKeyCode = (try? c.decodeIfPresent(Int.self, forKey: .muteKeyCode)) ?? nil
    }

    /// The same settings with no empty UID and no repeated UID (the first of each stays, in its place).
    public var clamped: AudioSettings {
        func clean(_ uids: [String]) -> [String] {
            var seen = Set<String>()
            return uids.filter { !$0.isEmpty && seen.insert($0).inserted }
        }
        var s = self
        s.hiddenDevices = clean(hiddenDevices); s.mutedOutputs = clean(mutedOutputs); s.mutedInputs = clean(mutedInputs)
        return s
    }
}
