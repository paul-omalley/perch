import Foundation

// When Perch's own window gives a light tap on a Force Touch trackpad. It is sparing on purpose: a tap means "that landed" and nothing else, so
// it is never given to every tick of a slider. The rules are here so they are the same on every platform and can be tested; the part that
// touches the hardware is `Haptics` in Settings/Haptics.swift.

/// The few moments that earn a tap.
public enum HapticMoment: String, CaseIterable, Sendable {
    /// A typed or dragged value was moved to the nearest step the device really has.
    case snapToStep
    /// A value reached its default.
    case snapToDefault
    /// A command finished: a quick action switched on or off.
    case commandCompleted
    /// Undo put something back.
    case undo
}

/// The two feels the Mac offers: a light alignment tick, and a firmer level change.
public enum HapticFeel: Sendable { case tick, snap }

public enum HapticRules {
    /// The key the preference is saved under, and its default (on).
    public static let defaultsKey = "hapticFeedback"
    public static let defaultEnabled = true

    /// Two taps closer than this are one: a burst of changes (a slider crossing its default twice) gives one tap.
    public static let minimumGap: TimeInterval = 0.12

    /// What each moment feels like. Landing on a value is the firmer snap; finishing a command or undoing is the light tick.
    public static func feel(for moment: HapticMoment) -> HapticFeel {
        switch moment {
        case .snapToStep, .snapToDefault: return .snap
        case .commandCompleted, .undo: return .tick
        }
    }

    /// Whether a tap should be given now.
    public static func shouldFire(enabled: Bool, lastFired: Date?, now: Date = Date()) -> Bool {
        guard enabled else { return false }
        guard let lastFired else { return true }
        return now.timeIntervalSince(lastFired) >= minimumGap
    }

    /// A value has just arrived at its default (it was not on it a moment ago). Sliders move on a grid that includes the default, so arriving
    /// means landing exactly on it; sitting on it and being nudged to the same value gives nothing.
    public static func arrivedAtDefault(old: Double, new: Double, default value: Double, tolerance: Double = 1e-9) -> Bool {
        abs(new - value) <= tolerance && abs(old - value) > tolerance
    }

    /// A settings slider (`SliderRow`, and the Material `MaterialSliderItem`) arrived at its default: one light tap, within half a step of it, never
    /// on every tick and never when it was already there. One rule so the native and the Material slider can't drift apart.
    public static func sliderArrivedAtDefault(old: Double, new: Double, default value: Double?, step: Double) -> Bool {
        guard let value else { return false }
        return arrivedAtDefault(old: old, new: new, default: value, tolerance: step / 2)
    }

    /// A typed number was not one the device has, so it was moved to the nearest that it does have.
    public static func snappedToStep(typed: Double, landed: Double, tolerance: Double = 1e-9) -> Bool {
        abs(typed - landed) > tolerance
    }

    /// Whether a switch changed state, so the command is known to have completed (the quick action's tile lit or unlit).
    public static func completed(wasOn: Bool, isOn: Bool) -> Bool { wasOn != isOn }
}
