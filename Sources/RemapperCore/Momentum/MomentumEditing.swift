import Foundation

// Momentum: the rules the settings screens follow when someone edits a preset, a slider or a switch. Pure, so the Trackpad page and
// every mouse's page behave the same and the rules are tested without a window.

public extension MomentumPreset {
    /// The presets a menu offers. `.off` is left out on purpose: its glide of 0 is the shortest glide the physics makes, not no glide,
    /// so it would not turn anything off. The enable switch is the only off switch.
    static let choices: [MomentumPreset] = [.lightBall, .heavyBall, .silky, .custom]
}

public extension MomentumTuning {
    /// The sliders sit on a grid of hundredths. A slider's step (0.05 times a whole number) carries floating point noise (12 * 0.05 is
    /// 0.6000000000000001), which must neither make a value that looks like the default differ from it nor flip a preset to Custom.
    static func quantised(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// The preset a menu shows: the stored one, or Custom for one the menu does not offer (`.off`, set some other way). The stored
    /// value is not rewritten by showing it.
    var displayedPreset: MomentumPreset { MomentumPreset.choices.contains(preset) ? preset : .custom }

    /// Picks a preset from the menu. A named preset takes its own slider values; Custom keeps the sliders where they are.
    mutating func choose(_ preset: MomentumPreset) {
        if preset == .custom { self.preset = .custom } else { self = MomentumTuning.preset(preset) }
    }

    /// Moves one slider by hand, which makes the preset Custom. A value that is not a number is ignored, one out of range is held to
    /// 0 through 1, the result is rounded to hundredths, and a slider set to the number it already has (to that precision) changes
    /// nothing, so it never flips a named preset to Custom.
    mutating func move(_ slider: WritableKeyPath<MomentumTuning, Double>, to value: Double) {
        guard !value.isNaN else { return }
        let v = Self.quantised(min(max(value, 0), 1))
        guard v != Self.quantised(self[keyPath: slider]) else { return }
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
