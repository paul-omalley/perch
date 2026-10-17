import Foundation

/// A short press and a long press that do different things, as on the Logitech Spotlight's
/// buttons. The long press fires as soon as the button has been held long enough, without
/// waiting for the release; a release before that is a short press.
public struct PressSpec: Codable, Equatable, Sendable {
    public static let shortKey = "short"
    public static let longKey = "long"
    public static let defaultLongPress: Double = 0.45

    /// How long, in seconds, the button must be held to count as a long press.
    public var longPressSeconds: Double
    public var actions: [String: ActionSpec]

    public init(longPressSeconds: Double = PressSpec.defaultLongPress, actions: [String: ActionSpec] = [:]) {
        self.longPressSeconds = longPressSeconds
        self.actions = actions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        longPressSeconds = try c.decodeIfPresent(Double.self, forKey: .longPressSeconds) ?? PressSpec.defaultLongPress
        actions = try c.decodeIfPresent([String: ActionSpec].self, forKey: .actions) ?? [:]
    }

    public var shortAction: ActionSpec? { actions[PressSpec.shortKey] }
    public var longAction: ActionSpec? { actions[PressSpec.longKey] }
}
