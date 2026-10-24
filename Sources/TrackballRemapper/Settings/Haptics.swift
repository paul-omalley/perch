import AppKit
import RemapperCore

/// A light tap on a Force Touch trackpad, for the few moments that earn one: a value snapping to a step the device has or to its default, a
/// quick action that finishes, an undo. Never on every slider tick. A Mac without a Force Touch trackpad (a trackball on a Mac mini, say) just
/// feels nothing, because the system ignores the request. It follows the "Haptic feedback" setting in Perch Settings (on by default).
/// The rules for when a tap is allowed are in `HapticRules`.
@MainActor
enum Haptics {
    private static var lastFired: Date?

    /// The setting in Perch Settings. On unless it has been switched off.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: HapticRules.defaultsKey) as? Bool ?? HapticRules.defaultEnabled }
        set { UserDefaults.standard.set(newValue, forKey: HapticRules.defaultsKey) }
    }

    /// A light alignment tick: something completed or was put back.
    static func tick() { perform(.alignment) }

    /// A firmer tap: a value landed on a step or on its default.
    static func snap() { perform(.levelChange) }

    /// The tap for a named moment.
    static func fire(_ moment: HapticMoment) {
        switch HapticRules.feel(for: moment) {
        case .tick: tick()
        case .snap: snap()
        }
    }

    private static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        let now = Date()
        guard HapticRules.shouldFire(enabled: enabled, lastFired: lastFired, now: now) else { return }
        lastFired = now
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
