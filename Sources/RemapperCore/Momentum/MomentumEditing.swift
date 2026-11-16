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
        // The trackpad edits its own record, never what it shows while following the shared settings, so following writes nothing into it.
        var value = kind.isTrackpad ? trackpadOwnMomentum : momentum(for: kind)
        change(&value)
        var s = deviceSettings(for: kind)
        s.momentum = kind.isTrackpad || sharedWheel.momentum == nil ? value.stored : value
        setDeviceSettings(s, for: kind)
    }
}

public extension AppConfig {
    /// Turns "Also use these on the trackpad" on or off, storing nil rather than false so a switch that was only ever flipped on and
    /// back off leaves no trace. The trackpad's own record is untouched either way.
    mutating func setMomentumOnTrackpad(_ on: Bool) {
        sharedWheel.momentumOnTrackpad = on ? true : nil
    }
}

public extension AppConfig {
    /// The momentum a settings section shows: the device's own (or the shared wheel's, for a mouse that has none), or with `kind` nil
    /// the shared wheel's choice. The same value `editMomentum` starts from.
    func momentumShown(for kind: DeviceKind?) -> MomentumSettings {
        guard let kind else { return sharedWheel.momentum ?? MomentumSettings() }
        return momentum(for: kind)
    }
}

/// An app that can be added to a "don't glide in these apps" list: a running app with a bundle id.
public struct RunningAppChoice: Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public init(bundleID: String, name: String) { self.bundleID = bundleID; self.name = name }
}

public extension MomentumAppList {
    /// `list` with `bundleID` added at the end. A blank id, or one already on the list (ignoring case and surrounding spaces, the way
    /// `contains` matches), changes nothing. The id is stored trimmed.
    static func adding(_ bundleID: String, to list: [String]) -> [String] {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !contains(id, in: list) else { return list }
        return list + [id]
    }

    /// `list` without `bundleID` (ignoring case and surrounding spaces), every copy of it. Order of the rest is kept.
    static func removing(_ bundleID: String, from list: [String]) -> [String] {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return list }
        return list.filter { !contains($0, in: [id]) }
    }

    /// The running apps the "Add app" menu offers: not already on `list`, one entry per bundle id, those without an id left out,
    /// sorted by name (ignoring case). A blank name falls back to the bundle id.
    static func choices(running: [RunningAppChoice], excluding list: [String]) -> [RunningAppChoice] {
        var seen: [String] = []
        var out: [RunningAppChoice] = []
        for app in running {
            let id = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !contains(id, in: list), !contains(id, in: seen) else { continue }
            seen.append(id)
            let name = app.name.trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(RunningAppChoice(bundleID: id, name: name.isEmpty ? id : name))
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
