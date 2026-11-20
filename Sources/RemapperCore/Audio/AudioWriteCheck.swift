import Foundation

// Whether a mute or volume write took effect, judged from reading the level back. Some devices (the Elgato Wave XLR is one) advertise a
// settable mute and volume, accept a write with no error, and ignore it. The CoreAudio layer does the reading; the verdict is here so it is
// tested without a device.

public enum AudioWriteCheck {
    /// How close a volume read back must be to the one written. Devices round to their own steps, so an exact match is too strict.
    public static let volumeTolerance: Float = 0.02

    /// True when the write took: the mute read back is the one written, or the device did not say (it cannot be checked, so it is trusted).
    public static func muteStuck(wanted: Bool, read: Bool?) -> Bool {
        guard let read else { return true }
        return read == wanted
    }

    /// True when the write took: the volume read back is within `volumeTolerance` of the one written, or it moved from where it was
    /// before the write (a device with coarse steps lands near the target, not on it). A volume that cannot be read back counts as stuck,
    /// the same as for a mute. A level that did not move and is off target is a device ignoring the write.
    public static func volumeStuck(wanted: Float, read: Float?, before: Float? = nil) -> Bool {
        guard let read else { return true }
        // A hair over the tolerance so a value exactly one tolerance away, which Float cannot hold exactly, still counts.
        if abs(read - wanted) <= volumeTolerance + 1e-5 { return true }
        if let before, abs(read - before) > 1e-4 { return true }
        return false
    }
}
