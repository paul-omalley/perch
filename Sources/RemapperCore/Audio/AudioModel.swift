import Foundation

// The audio device switcher's plain value types (Mac). No CoreAudio and no AppKit here: the CoreAudio layer fills these in,
// and the menu model and the enforcement rules read them. A device is named by its stable UID, never by its numeric id.

/// The two halves of a device. A headset has both an output and an input, and each has its own mute.
public enum AudioScope: String, Codable, Sendable { case output, input }

/// How a device can be silenced in one scope: a real mute switch, a volume control only (set it to 0), or neither.
public enum MuteControl: Sendable, Equatable { case mute, volumeOnly, none }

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
