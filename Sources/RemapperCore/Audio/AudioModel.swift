import Foundation

// The audio device switcher's plain value types (Mac). No CoreAudio and no AppKit here: the CoreAudio layer fills these in,
// and the menu model and the enforcement rules read them. A device is named by its stable UID, never by its numeric id.

/// The two halves of a device. A headset has both an output and an input, and each has its own mute.
public enum AudioScope: String, Codable, Sendable { case output, input }

/// How a device can be silenced in one scope: a real mute switch, a volume control only (set it to 0), or neither.
/// `ignored` is a control the system advertises but the device does not obey (a write is accepted and the level never moves), found by
/// reading a write back. `needsWaveLink` is a Wave device whose real mute lives in Wave Link's own API, which is not reachable right now.
public enum MuteControl: Sendable, Equatable {
    case mute, volumeOnly, none, ignored, needsWaveLink

    /// Whether Perch can silence this scope now: only a real mute switch or a volume control that works.
    public var canSilence: Bool { self == .mute || self == .volumeOnly }

    /// Why Perch cannot silence this scope, in the words the Audio page shows; `nil` when it can. One place, so the page, its accessibility
    /// hint and the accessibility check read the same text.
    public var unavailableReason: String? {
        switch self {
        case .none: "This device has no mute control"
        case .ignored: "macOS can't mute this device: it ignores the change"
        case .needsWaveLink: "Open Wave Link to mute this device"
        case .mute, .volumeOnly: nil
        }
    }
}

public struct AudioDevice: Identifiable, Sendable, Equatable {
    public var uid: String
    public var name: String
    public var hasOutput: Bool
    public var hasInput: Bool
    public var outputMute: MuteControl
    public var inputMute: MuteControl
    public var id: String { uid }

    public init(uid: String, name: String, hasOutput: Bool, hasInput: Bool, outputMute: MuteControl, inputMute: MuteControl) {
        self.uid = uid; self.name = name; self.hasOutput = hasOutput; self.hasInput = hasInput
        self.outputMute = outputMute; self.inputMute = inputMute
    }

    /// How this device can be silenced in the given scope.
    public func muteControl(for scope: AudioScope) -> MuteControl {
        scope == .output ? outputMute : inputMute
    }

    /// Whether the device has the given scope at all.
    public func has(_ scope: AudioScope) -> Bool {
        scope == .output ? hasOutput : hasInput
    }
}

/// One half of one device: the unit that is muted, listed and written.
public struct AudioKey: Hashable, Sendable {
    public var uid: String
    public var scope: AudioScope
    public init(uid: String, scope: AudioScope) { self.uid = uid; self.scope = scope }
}

/// What the system reports for a key right now. `nil` means the device did not say.
public struct AudioLevel: Sendable, Equatable {
    public var muted: Bool?
    public var volume: Float?
    public init(muted: Bool?, volume: Float?) { self.muted = muted; self.volume = volume }
}
