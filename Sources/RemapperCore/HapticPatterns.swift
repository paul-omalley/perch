import Foundation

/// The vibration patterns a Logitech haptic device (Spotlight 2, MX Master 4) can play.
///
/// The numbers and Logitech's own names come from the capability list Logi Options+ keeps for the
/// Spotlight 2 (`supportedWaveforms`). Everything else is ours: friendlier titles, what each one
/// suits, and a *schematic* of its shape for the picker. The shapes are drawn from the names and
/// from how the patterns feel, not measured off the motor, so treat them as a guide.
public struct HapticPattern: Identifiable, Equatable, Sendable {
    public enum Category: String, CaseIterable, Sendable {
        case taps, alerts, effects, breathing, timer

        public var title: String {
            switch self {
            case .taps: return "Taps and clicks"
            case .alerts: return "Alerts"
            case .effects: return "Effects"
            case .breathing: return "Breathing"
            case .timer: return "Timer"
            }
        }
    }

    /// How a burst of vibration builds and fades.
    public enum Envelope: String, Sendable {
        /// Full strength straight away, then dying away: a tap or a knock.
        case fall
        /// Builds up to full strength and stops: a swell into something.
        case rise
        /// Builds up and fades away again: breathing in and out.
        case swell
        /// Steady for the whole burst: a buzz.
        case flat
    }

    /// One burst of vibration, with its start and length as fractions of the whole pattern.
    public struct Burst: Equatable, Sendable {
        public var start: Double
        public var length: Double
        public var strength: Double
        public var envelope: Envelope

        public init(_ start: Double, _ length: Double, _ strength: Double, _ envelope: Envelope) {
            self.start = start; self.length = length; self.strength = strength; self.envelope = envelope
        }
    }

    /// The number the device is sent.
    public let id: Int
    /// Logitech's name for it, as it appears in their configuration.
    public let logiName: String
    public let title: String
    /// What it is good for.
    public let suits: String
    public let category: Category
    public let bursts: [Burst]

    /// How strong the pattern is overall, 0...1, for sorting and for the picker's strength dots.
    public var intensity: Double { bursts.map(\.strength).max() ?? 0 }
}

extension HapticPattern {
    public static let all: [HapticPattern] = [
        HapticPattern(id: 0, logiName: "sharp_state_change", title: "Sharp click",
                      suits: "A crisp confirmation, like a switch flipping.", category: .taps,
                      bursts: [Burst(0.10, 0.07, 1.0, .fall)]),
        HapticPattern(id: 1, logiName: "damp_state_change", title: "Soft click",
                      suits: "A gentle confirmation that won't startle.", category: .taps,
                      bursts: [Burst(0.10, 0.16, 0.55, .fall)]),
        HapticPattern(id: 2, logiName: "sharp_collision", title: "Sharp bump",
                      suits: "Hitting a hard edge or limit.", category: .taps,
                      bursts: [Burst(0.10, 0.07, 1.0, .fall), Burst(0.28, 0.05, 0.4, .fall)]),
        HapticPattern(id: 3, logiName: "damp_collision", title: "Soft thud",
                      suits: "Landing on something, a soft bump.", category: .taps,
                      bursts: [Burst(0.10, 0.22, 0.7, .fall)]),
        HapticPattern(id: 4, logiName: "subtle_collision", title: "Light tap",
                      suits: "The faintest nudge, for hovering or a small cue.", category: .taps,
                      bursts: [Burst(0.10, 0.05, 0.35, .fall)]),

        HapticPattern(id: 5, logiName: "happy_alert", title: "Happy alert",
                      suits: "Good news: three taps that climb.", category: .alerts,
                      bursts: [Burst(0.08, 0.10, 0.40, .flat), Burst(0.30, 0.10, 0.65, .flat), Burst(0.52, 0.22, 0.95, .fall)]),
        HapticPattern(id: 6, logiName: "angry_alert", title: "Angry alert",
                      suits: "Something is wrong: three hard, heavy pulses.", category: .alerts,
                      bursts: [Burst(0.05, 0.22, 1.0, .flat), Burst(0.38, 0.22, 1.0, .flat), Burst(0.70, 0.25, 1.0, .fall)]),
        HapticPattern(id: 7, logiName: "completed", title: "Completed",
                      suits: "A job is done: two taps and a longer finish.", category: .alerts,
                      bursts: [Burst(0.08, 0.08, 0.6, .fall), Burst(0.28, 0.08, 0.6, .fall), Burst(0.50, 0.32, 0.9, .fall)]),

        HapticPattern(id: 8, logiName: "square", title: "Steady buzz",
                      suits: "One firm, even vibration to get your attention.", category: .effects,
                      bursts: [Burst(0.10, 0.80, 0.8, .flat)]),
        HapticPattern(id: 9, logiName: "wave", title: "Wave",
                      suits: "Two soft swells rolling through.", category: .effects,
                      bursts: [Burst(0.05, 0.45, 0.8, .swell), Burst(0.50, 0.45, 0.8, .swell)]),
        HapticPattern(id: 10, logiName: "firework", title: "Firework",
                      suits: "A celebration: it builds, bursts, then crackles.", category: .effects,
                      bursts: [Burst(0.05, 0.35, 0.9, .rise), Burst(0.45, 0.09, 1.0, .fall), Burst(0.60, 0.04, 0.5, .fall),
                               Burst(0.71, 0.04, 0.4, .fall), Burst(0.82, 0.04, 0.3, .fall)]),
        HapticPattern(id: 11, logiName: "mad", title: "Rattle",
                      suits: "Urgent, insistent: rapid hard bursts. Good for time's up.", category: .effects,
                      bursts: (0..<6).map { Burst(0.04 + Double($0) * 0.16, 0.10, 1.0, .flat) }),
        HapticPattern(id: 12, logiName: "knock", title: "Knock knock",
                      suits: "Two solid knocks, like someone at the door.", category: .effects,
                      bursts: [Burst(0.12, 0.08, 0.9, .fall), Burst(0.38, 0.08, 0.9, .fall)]),
        HapticPattern(id: 13, logiName: "jingle", title: "Jingle",
                      suits: "A playful run of little taps.", category: .effects,
                      bursts: zip([0.05, 0.20, 0.35, 0.50, 0.63, 0.80], [0.5, 0.7, 0.5, 0.7, 0.9, 0.6]).map { Burst($0, 0.06, $1, .fall) }),
        HapticPattern(id: 14, logiName: "ringing", title: "Ringing",
                      suits: "Like a phone ringing: pulses that die away.", category: .effects,
                      bursts: zip([0.05, 0.25, 0.45, 0.65, 0.85], [0.9, 0.8, 0.7, 0.5, 0.3]).map { Burst($0, 0.12, $1, .fall) }),

        HapticPattern(id: 15, logiName: "simple_breathing", title: "Simple breath",
                      suits: "One slow swell and release. Calm.", category: .breathing,
                      bursts: [Burst(0.05, 0.90, 0.7, .swell)]),
        HapticPattern(id: 16, logiName: "box_breathing", title: "Box breathing",
                      suits: "In, hold, out: a breathing guide you can feel.", category: .breathing,
                      bursts: [Burst(0.02, 0.22, 0.8, .rise), Burst(0.26, 0.22, 0.8, .flat), Burst(0.50, 0.22, 0.8, .fall)]),
        HapticPattern(id: 17, logiName: "belly_breathing", title: "Deep breath",
                      suits: "Long, slow swells. The one Logitech uses for its breathing exercise.", category: .breathing,
                      bursts: [Burst(0.05, 0.42, 0.9, .swell), Burst(0.52, 0.42, 0.9, .swell)]),

        HapticPattern(id: 18, logiName: "timer", title: "Timer beeps",
                      suits: "Three even beeps. Logitech's own presentation timer alert.", category: .timer,
                      bursts: [Burst(0.08, 0.14, 0.85, .flat), Burst(0.38, 0.14, 0.85, .flat), Burst(0.68, 0.14, 0.85, .flat)]),

        // Number 27 is in the MX Master 4's capability mask (bit 27), well past the 0 to 18 Logitech's Spotlight 2 list stops at.
        // It sits last so the numbers stay in order; the picker groups by category, so it still shows with the taps.
        HapticPattern(id: 27, logiName: "whisper_collision", title: "Whisper tap",
                      suits: "Barely there: a tap you notice only if you are listening for it.", category: .taps,
                      bursts: [Burst(0.10, 0.04, 0.2, .fall)]),
    ]

    /// The pattern with that number, if it is one the device is known to have.
    public static func named(_ id: Int) -> HapticPattern? { all.first { $0.id == id } }

    /// A short description for lists: "Deep breath (17)".
    public static func label(for id: Int) -> String {
        named(id).map { "\($0.title) (\($0.id))" } ?? "Pattern \(id)"
    }

    public static func patterns(in category: Category) -> [HapticPattern] { all.filter { $0.category == category } }

    /// The pattern used when none has been chosen and no device has said what it can play.
    public static let defaultID = 17

    /// The patterns the devices can play: what any one of them can. This is the one to use. A device that gave no mask
    /// (`waveformMask == nil`, which includes a zero mask) plays everything, so it makes the whole catalogue available;
    /// a masked device is never allowed to narrow the offer past a mask-less one. With no devices, every pattern.
    public static func offered(capabilities: [HIDPPHapticCapabilities]) -> [HapticPattern] {
        guard !capabilities.isEmpty else { return all }
        guard capabilities.allSatisfy({ $0.waveformMask != nil }) else { return all }
        return offered(masks: capabilities.compactMap(\.waveformMask))
    }

    /// The patterns any of the capability masks (bit n is pattern n) says it can play. With no masks, every pattern, and a
    /// zero mask counts as "did not say" (everything), the way the service reads one. Take care: this only sees the masks it is
    /// given, so a caller must not drop a device that has no mask (`compactMap` over `waveformMask` does exactly that, and
    /// narrows the offer wrongly). Prefer `offered(capabilities:)`, which cannot make that mistake.
    public static func offered(masks: [UInt32]) -> [HapticPattern] {
        guard !masks.isEmpty, !masks.contains(0) else { return all }
        return all.filter { pattern in
            guard (0..<32).contains(pattern.id) else { return false }
            return masks.contains { $0 & (1 << UInt32(pattern.id)) != 0 }
        }
    }

    /// The patterns the connected haptic devices can play, one entry per device: nil is a device whose capabilities have not been read yet, which
    /// may play anything, so it offers everything (as a device that gave no mask does). With no devices, every pattern.
    public static func offered(devices: [HIDPPHapticCapabilities?]) -> [HapticPattern] {
        guard !devices.contains(where: { $0 == nil }) else { return all }
        return offered(capabilities: devices.compactMap { $0 })
    }

    /// The pattern a Haptic pulse plays on one device: its own when it chose one (kept as chosen; the service skips a device that lacks it),
    /// else the device's starting pattern among the ones it can play (Light tap on an MX Master 4, which has no 17).
    public static func playable(_ waveform: Int?, capabilities: HIDPPHapticCapabilities?) -> Int {
        if let waveform { return waveform }
        return defaultID(offered: offered(capabilities: capabilities.map { [$0] } ?? []))
    }

    /// The pattern the Haptic pulse editor starts on when the action is chosen: the row's pattern when it is offered, else the starting one.
    public static func startingID(current: Int, offered: [HapticPattern]) -> Int {
        offered.contains { $0.id == current } ? current : defaultID(offered: offered)
    }

    /// The pattern to start from among those offered: Deep breath (17) when offered, else Light tap (4), else the first.
    public static func defaultID(offered: [HapticPattern]) -> Int {
        if offered.contains(where: { $0.id == 17 }) { return 17 }
        if offered.contains(where: { $0.id == 4 }) { return 4 }
        return offered.first?.id ?? defaultID
    }
}
