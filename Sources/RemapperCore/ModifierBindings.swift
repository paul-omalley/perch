import Foundation

/// What a control does while modifier keys are held. Kept in its own `modifierBindings` list rather than on `ButtonBinding`,
/// so a build that does not know it does not run it as a plain click.
public struct ModifierBinding: Codable, Equatable, Sendable {
    public var trigger: Trigger
    /// control, option, shift, command.
    public var modifiers: [String]
    public var action: ActionSpec
    /// For a chord: the button that must already be held. Such an entry has no modifiers.
    public var hold: Trigger?
    public var device: DeviceKind?
    public var app: String?

    /// An action this build cannot read, kept as it was so saving does not lose it.
    private var unknownAction: JSONValue?

    public init(trigger: Trigger, modifiers: [String], action: ActionSpec, device: DeviceKind? = nil, app: String? = nil, hold: Trigger? = nil) {
        self.hold = hold
        self.trigger = trigger; self.modifiers = modifiers; self.action = action; self.device = device; self.app = app
    }

    private enum CodingKeys: String, CodingKey { case trigger, modifiers, action, device, app, hold }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trigger = try c.decode(Trigger.self, forKey: .trigger)
        modifiers = try c.decode([String].self, forKey: .modifiers)
        device = try c.decodeIfPresent(DeviceKind.self, forKey: .device)
        app = try c.decodeIfPresent(String.self, forKey: .app)
        hold = try c.decodeIfPresent(Trigger.self, forKey: .hold)
        if let known = try? c.decode(ActionSpec.self, forKey: .action) { action = known }
        else { action = ActionSpec(.none); unknownAction = try c.decode(JSONValue.self, forKey: .action) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(trigger, forKey: .trigger)
        try c.encode(modifiers, forKey: .modifiers)
        try c.encodeIfPresent(device, forKey: .device)
        try c.encodeIfPresent(app, forKey: .app)
        try c.encodeIfPresent(hold, forKey: .hold)
        if let unknownAction { try c.encode(unknownAction, forKey: .action) } else { try c.encode(action, forKey: .action) }
    }

    var isReadable: Bool { unknownAction == nil }

    public static let names = ["control", "option", "shift", "command"]
}

public extension AppConfig {
    /// The entries that could apply to this device and app.
    private func inScope(device: DeviceKind?, app: String?) -> [ModifierBinding] {
        (modifierBindings ?? []).filter { $0.isReadable && ($0.device == nil || $0.device == device)
            && ($0.app == nil || ($0.app == app && profiles.contains { p in p.app == app })) }
    }

    /// The entries that apply now, weakest first: a chord beats a modifier entry, then the narrower scope wins.
    private func matching(device: DeviceKind?, app: String?, modifiers held: Set<String>, holding: Set<Trigger>) -> [ModifierBinding] {
        func rank(_ b: ModifierBinding) -> Int { (b.hold != nil ? 4 : 0) + (b.app != nil ? 2 : 0) + (b.device != nil ? 1 : 0) }
        return inScope(device: device, app: app).filter { b in
            if let hold = b.hold { return b.modifiers.isEmpty && hold != b.trigger && holding.contains(hold) }
            return !held.isEmpty && Set(b.modifiers) == held
        }.sorted { rank($0) < rank($1) }
    }

    /// The held button whose chord `trigger` completes right now, or nil.
    func chordHold(for trigger: Trigger, device: DeviceKind?, app: String?, holding: Set<Trigger>) -> Trigger? {
        matching(device: device, app: app, modifiers: [], holding: holding).last { $0.trigger == trigger }?.hold
    }

    /// The buttons that start a chord here. Their own action waits for the release, so the second button can be pressed.
    func chordStarters(device: DeviceKind?, app: String?) -> Set<Trigger> {
        Set(inScope(device: device, app: app).filter { $0.modifiers.isEmpty && $0.hold != $0.trigger }.compactMap(\.hold))
    }

    /// The bindings in force with these modifiers and chord buttons held: the plain ones, with any matching entry laid over
    /// them. Device and app together beat the app, which beats the device, which beats everywhere.
    func resolved(device: DeviceKind?, app: String?, modifiers held: Set<String>, holding: Set<Trigger> = []) -> ResolvedBindings {
        var map = resolved(device: device, app: app).byTrigger
        // A starter with no action of its own still has to be taken over, so it replays its ordinary click when let go alone.
        for s in chordStarters(device: device, app: app) where s.kind == .hidBit && map[s] == nil {
            map[s] = ButtonBinding(s, ActionSpec(.mouseClick, button: s.value))
        }
        for m in matching(device: device, app: app, modifiers: held, holding: holding) {
            if m.action.kind == .passthrough { map.removeValue(forKey: m.trigger) }
            else { map[m.trigger] = ButtonBinding(m.trigger, m.action) }
        }
        return ResolvedBindings(byTrigger: map)
    }
}
