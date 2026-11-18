import Foundation

// Which system properties switching a default writes, and which of those writes decides whether the switch worked. Pure, so the rule is
// tested here; the CoreAudio layer performs the writes.

public enum AudioDefaultWrite {
    public enum Target: Hashable, Sendable {
        case defaultOutput
        /// Where alerts and sound effects play. Best effort: some devices (a Multi-Output aggregate, for one) refuse it.
        case systemOutput
        case defaultInput
    }

    /// The writes in order. The output also moves the system output so alerts follow, but only when the device can be the system
    /// default; a device that does not say (`nil`) is taken as able.
    public static func plan(scope: AudioScope, canBeSystemDefault: Bool?) -> [Target] {
        guard scope == .output else { return [.defaultInput] }
        return canBeSystemDefault == false ? [.defaultOutput] : [.defaultOutput, .systemOutput]
    }

    /// Whether the switch worked: only the default write counts, so a refused system-output write never reports a failure for a
    /// switch that in fact moved the sound.
    public static func succeeded(_ results: [Target: Bool]) -> Bool {
        results[.defaultOutput] ?? results[.defaultInput] ?? false
    }
}
