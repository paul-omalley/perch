import Foundation

// Momentum: the rules the settings screens follow when someone edits a preset, a slider or a switch. Pure, so the Trackpad page and
// every mouse's page behave the same and the rules are tested without a window.

public extension MomentumTuning {
    /// Picks a feel from the preset menu. A named preset takes its own slider values; Custom keeps the sliders where they are.
    mutating func choose(_ preset: MomentumPreset) {
        if preset == .custom { self.preset = .custom } else { self = MomentumTuning.preset(preset) }
    }

    /// Moves one slider by hand, which makes the feel Custom. A value that is not a number is ignored, one out of range is held to
    /// 0 through 1, and a slider set to the number it already has changes nothing (so it never flips a named preset to Custom).
    mutating func move(_ slider: WritableKeyPath<MomentumTuning, Double>, to value: Double) {
        guard !value.isNaN else { return }
        let v = min(max(value, 0), 1)
        guard v != self[keyPath: slider] else { return }
        self[keyPath: slider] = v
        preset = .custom
    }
}

public extension MomentumSettings {
    /// What to keep in the config for this value: nothing at all when it is exactly the default (everything off, every slider where it
    /// starts), so a device that has only ever had momentum switched on and off is not counted as having chosen anything.
    var stored: MomentumSettings? { self == MomentumSettings() ? nil : self }
}

public extension AppConfig {
    /// Edits one device's momentum, or with `kind` nil the choice every mouse starts from, and stores the result the way every screen
    /// must: the whole value is dropped when it equals the default.
    ///
    /// A mouse is the one exception. When a shared choice exists, a mouse whose own value is the default still keeps it, because
    /// dropping it would make the mouse follow the shared choice again, which is not what switching it off meant. The trackpad never
    /// follows the shared choice, so it has no such case.
    mutating func editMomentum(for kind: DeviceKind?, _ change: (inout MomentumSettings) -> Void) {
        guard let kind else {
            var value = sharedWheel.momentum ?? MomentumSettings()
            change(&value)
            sharedWheel.momentum = value.stored
            return
        }
        var value = momentum(for: kind)
        change(&value)
        var s = deviceSettings(for: kind)
        s.momentum = kind.isTrackpad || sharedWheel.momentum == nil ? value.stored : value
        setDeviceSettings(s, for: kind)
    }
}
