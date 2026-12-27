import Foundation

/// What a control does while modifier keys are held. Kept in its own `modifierBindings` list rather than on `ButtonBinding`,
/// so a build that does not know it does not run it as a plain click.
public struct ModifierBinding: Codable, Equatable, Sendable {
    public var trigger: Trigger
    /// control, option, shift, command.
    public var modifiers: [String]
    public var action: ActionSpec
    public var device: DeviceKind?
    public var app: String?

    /// An action this build cannot read, kept as it was so saving does not lose it.
    private var unknownAction: JSONValue?

    public init(trigger: Trigger, modifiers: [String], action: ActionSpec, device: DeviceKind? = nil, app: String? = nil) {
        self.trigger = trigger; self.modifiers = modifiers; self.action = action; self.device = device; self.app = app
    }

    private enum CodingKeys: String, CodingKey { case trigger, modifiers, action, device, app }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trigger = try c.decode(Trigger.self, forKey: .trigger)
        modifiers = try c.decode([String].self, forKey: .modifiers)
        device = try c.decodeIfPresent(DeviceKind.self, forKey: .device)
        app = try c.decodeIfPresent(String.self, forKey: .app)
        if let known = try? c.decode(ActionSpec.self, forKey: .action) { action = known }
        else { action = ActionSpec(.none); unknownAction = try c.decode(JSONValue.self, forKey: .action) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(trigger, forKey: .trigger)
        try c.encode(modifiers, forKey: .modifiers)
        try c.encodeIfPresent(device, forKey: .device)
        try c.encodeIfPresent(app, forKey: .app)
        if let unknownAction { try c.encode(unknownAction, forKey: .action) } else { try c.encode(action, forKey: .action) }
    }

    var isReadable: Bool { unknownAction == nil }

    public static let names = ["control", "option", "shift", "command"]
}

public extension AppConfig {
    /// The bindings in force with these modifiers held: the plain ones, with any modifier entry laid over them. Device and app
    /// together beat the app, which beats the device, which beats everywhere.
    func resolved(device: DeviceKind?, app: String?, modifiers held: Set<String>) -> ResolvedBindings {
        var result = resolved(device: device, app: app)
        guard !held.isEmpty else { return result }
        let matches = (modifierBindings ?? [])
            .filter { $0.isReadable && Set($0.modifiers) == held && ($0.device == nil || $0.device == device)
                && ($0.app == nil || ($0.app == app && profiles.contains { p in p.app == app })) }
        func rank(_ b: ModifierBinding) -> Int { (b.app != nil ? 2 : 0) + (b.device != nil ? 1 : 0) }
        var map = result.byTrigger
        for m in matches.sorted(by: { rank($0) < rank($1) }) {
            if m.action.kind == .passthrough { map.removeValue(forKey: m.trigger) }
            else { map[m.trigger] = ButtonBinding(m.trigger, m.action) }
        }
        result = ResolvedBindings(byTrigger: map)
        return result
    }
}
