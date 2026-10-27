import Foundation

/// A tier is the legacy `AutomationSafety` with `destructive` added (docs/cli-api-v2.md section 4).
public typealias Tier = AutomationSafety

extension AutomationSafety: Comparable {
    public var rank: Int { switch self { case .safe: return 0; case .guarded: return 1; case .destructive: return 2 } }
    public static func < (a: AutomationSafety, b: AutomationSafety) -> Bool { a.rank < b.rank }
}

/// Who is asking. `token` is the HTTP server; `link` is a perch:// URL; `shortcut` is an Apple Shortcuts action.
public enum AutomationChannel: String, Sendable, Codable {
    case token, link, shortcut
}

/// The per-computer switches in Settings, Automation.
public struct AutomationSwitches: Equatable, Sendable, Codable {
    /// "Allow automation": the master switch.
    public var enabled: Bool
    /// "Allow perch:// links".
    public var links: Bool
    /// "Let links run any command".
    public var linksAny: Bool
    public init(enabled: Bool = true, links: Bool = true, linksAny: Bool = false) { self.enabled = enabled; self.links = links; self.linksAny = linksAny }
}

public enum TierDecision: Equatable, Sendable {
    case allowed
    /// A destructive request without `confirm: true`, or a shortcut running a guarded command without its own confirmation.
    case needsConfirmation
    case denied(Failure)
}

/// The one place the three tiers are enforced for all channels (routes, links, shortcuts).
public enum TierPolicy {
    public static func decide(tier: Tier, channel: AutomationChannel, switches: AutomationSwitches, confirm: Bool = false, dryRun: Bool = false) -> TierDecision {
        switch channel {
        case .token:
            if tier == .destructive && !confirm && !dryRun { return .needsConfirmation }
            return .allowed
        case .link:
            guard switches.enabled else { return .denied(Failure(.permissionDenied, "Automation is switched off in Perch's settings.", details: ["permission": "automation", "reason": "automation-off"], hint: "Turn on Allow automation in Settings, Automation.")) }
            guard switches.links else { return .denied(Failure(.permissionDenied, "Perch links are switched off.", details: ["permission": "links", "reason": "links-off"], hint: "Turn on Allow perch:// links in Settings, Automation.")) }
            switch tier {
            case .safe: return .allowed
            case .guarded:
                return switches.linksAny ? .allowed : .denied(Failure(.tierDenied, "Perch links may not run that command.", details: ["tier": "guarded", "channel": "link"], hint: "Links run safe commands only. Use the perch tool, or turn on Let links run any command."))
            case .destructive:
                return .denied(Failure(.tierDenied, "A link can never run a destructive command.", details: ["tier": "destructive", "channel": "link"], hint: "Use the perch tool with --yes."))
            }
        case .shortcut:
            guard switches.enabled else { return .denied(Failure(.permissionDenied, "Automation is switched off in Perch's settings (Automation, Allow automation).", details: ["permission": "automation", "reason": "automation-off"])) }
            switch tier {
            case .safe: return .allowed
            case .guarded: return switches.linksAny || confirm ? .allowed : .needsConfirmation
            case .destructive:
                return .denied(Failure(.tierDenied, "A shortcut can never run a destructive command.", details: ["tier": "destructive", "channel": "shortcut"], hint: "Use the perch tool with --yes."))
            }
        }
    }
}
