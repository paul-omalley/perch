import Foundation

// Talk Timer & Haptic Pacing Coach: a countdown timer built for live talks, demos and workshops. Fires configurable haptic waveforms on
// compatible Logitech devices (Spotlight 2, MX Master 4) at halfway, warning thresholds, time's up and optional overtime repeats, and shows
// an optional screen-share-excluded floating pill. Shared with Windows as global/talkTimer (windows/src/Perch.Pointer.Core/TalkTimer.cs).

public enum TalkTimerPosition: String, Codable, CaseIterable, Sendable {
    case topCentre
    case topLeft
    case topRight
    case bottomCentre
    case bottomLeft
    case bottomRight

    public var title: String {
        switch self {
        case .topCentre: return "Top centre"
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomCentre: return "Bottom centre"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch raw {
        case "topLeft": self = .topLeft
        case "topRight": self = .topRight
        case "bottomCentre", "bottomCenter": self = .bottomCentre
        case "bottomLeft": self = .bottomLeft
        case "bottomRight": self = .bottomRight
        default: self = .topCentre
        }
    }
}

public enum TalkTimerHapticTarget: String, Codable, CaseIterable, Sendable {
    case all
    case spotlight2
    case mxMaster4
    case off

    public var title: String {
        switch self {
        case .all: return "All haptic devices"
        case .spotlight2: return "Spotlight 2"
        case .mxMaster4: return "MX Master 4"
        case .off: return "Off"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self = TalkTimerHapticTarget(rawValue: raw) ?? .all
    }
}

public enum TalkTimerPhase: String, Codable, Equatable, Sendable {
    case idle
    case running
    case paused
    case overtime

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = TalkTimerPhase(rawValue: raw) ?? .idle
    }
}

public enum TalkTimerUrgency: String, Codable, Equatable, Sendable {
    case normal
    case halfway
    case warning
    case critical
    case overtime

    public init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
        self = TalkTimerUrgency(rawValue: raw) ?? .normal
    }
}

public enum TalkTimerCueKind: String, Codable, Equatable, Sendable {
    case halfway
    case warning
    case overtime
    case overtimeRepeat
}

public struct TalkTimerCue: Equatable, Sendable {
    public var kind: TalkTimerCueKind
    public var waveform: Int
    public var label: String
    public var deviceKind: DeviceKind?
    public var minutesRemaining: Int?

    public init(kind: TalkTimerCueKind, waveform: Int, label: String, deviceKind: DeviceKind?, minutesRemaining: Int?) {
        self.kind = kind
        self.waveform = waveform
        self.label = label
        self.deviceKind = deviceKind
        self.minutesRemaining = minutesRemaining
    }
}

public struct TalkTimerHapticChoice: Equatable, Identifiable, Sendable {
    public var id: Int
    public var title: String
    public init(id: Int, title: String) { self.id = id; self.title = title }
}

public struct TalkTimerSettings: Codable, Equatable, Sendable {
    public static let minDurationMinutes = 1
    public static let maxDurationMinutes = 240
    public static let minWaveform = 0
    public static let maxWaveform = 27
    public static let defaultHalfwayWaveform = 12   // Knock knock
    public static let defaultWarningWaveform = 18   // Timer beeps
    public static let defaultEndWaveform = 11       // Rattle
    public static let maxOvertimeRepeatMinutes = 30
    public static let minOpacity = 0.4
    public static let maxOpacity = 1.0

    public static let presets: [Int] = [5, 10, 15, 20, 30, 45, 60]
    public static let defaultWarningMinutes: [Int] = [5, 2, 1]

    public static let hapticChoices: [TalkTimerHapticChoice] = [
        TalkTimerHapticChoice(id: 12, title: "Knock knock"),
        TalkTimerHapticChoice(id: 18, title: "Timer beeps"),
        TalkTimerHapticChoice(id: 11, title: "Rattle"),
        TalkTimerHapticChoice(id: 1, title: "Soft click"),
        TalkTimerHapticChoice(id: 4, title: "Light tap"),
        TalkTimerHapticChoice(id: 9, title: "Wave"),
        TalkTimerHapticChoice(id: 8, title: "Steady buzz"),
        TalkTimerHapticChoice(id: 6, title: "Angry alert"),
        TalkTimerHapticChoice(id: 7, title: "Completed"),
    ]

    public var durationMinutes: Int = 30
    public var halfwayCue: Bool = true
    public var halfwayWaveform: Int = TalkTimerSettings.defaultHalfwayWaveform
    public var warningMinutes: [Int] = TalkTimerSettings.defaultWarningMinutes
    public var warningWaveform: Int = TalkTimerSettings.defaultWarningWaveform
    public var endWaveform: Int = TalkTimerSettings.defaultEndWaveform
    public var overtimeRepeatMinutes: Int = 0
    public var hapticTarget: TalkTimerHapticTarget = .all
    public var showPill: Bool = true
    public var excludeFromCapture: Bool = true
    public var pillPosition: TalkTimerPosition = .topCentre
    public var pillOpacity: Double = 0.92
    public var syncWithTeleprompter: Bool = false
    /// Settings added by another platform or a newer version, kept untouched on save and sync.
    public var extra: [String: JSONValue] = [:]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case durationMinutes, halfwayCue, halfwayWaveform, warningMinutes, warningWaveform, endWaveform, overtimeRepeatMinutes
        case hapticTarget, showPill, excludeFromCapture, pillPosition, pillOpacity, syncWithTeleprompter
    }

    public init(
        durationMinutes: Int = 30,
        halfwayCue: Bool = true,
        halfwayWaveform: Int = TalkTimerSettings.defaultHalfwayWaveform,
        warningMinutes: [Int] = TalkTimerSettings.defaultWarningMinutes,
        warningWaveform: Int = TalkTimerSettings.defaultWarningWaveform,
        endWaveform: Int = TalkTimerSettings.defaultEndWaveform,
        overtimeRepeatMinutes: Int = 0,
        hapticTarget: TalkTimerHapticTarget = .all,
        showPill: Bool = true,
        excludeFromCapture: Bool = true,
        pillPosition: TalkTimerPosition = .topCentre,
        pillOpacity: Double = 0.92,
        syncWithTeleprompter: Bool = false
    ) {
        self.durationMinutes = durationMinutes
        self.halfwayCue = halfwayCue
        self.halfwayWaveform = halfwayWaveform
        self.warningMinutes = warningMinutes
        self.warningWaveform = warningWaveform
        self.endWaveform = endWaveform
        self.overtimeRepeatMinutes = overtimeRepeatMinutes
        self.hapticTarget = hapticTarget
        self.showPill = showPill
        self.excludeFromCapture = excludeFromCapture
        self.pillPosition = pillPosition
        self.pillOpacity = pillOpacity
        self.syncWithTeleprompter = syncWithTeleprompter
    }

    public init(from decoder: Decoder) throws {
        let d = TalkTimerSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        durationMinutes = (try? c.decodeIfPresent(Int.self, forKey: .durationMinutes)) ?? d.durationMinutes
        halfwayCue = (try? c.decodeIfPresent(Bool.self, forKey: .halfwayCue)) ?? d.halfwayCue
        halfwayWaveform = (try? c.decodeIfPresent(Int.self, forKey: .halfwayWaveform)) ?? d.halfwayWaveform
        if let arr = try? c.decodeIfPresent([Int].self, forKey: .warningMinutes) {
            warningMinutes = TalkTimerSettings.normalizeWarningMinutes(arr)
        } else {
            warningMinutes = d.warningMinutes
        }
        warningWaveform = (try? c.decodeIfPresent(Int.self, forKey: .warningWaveform)) ?? d.warningWaveform
        endWaveform = (try? c.decodeIfPresent(Int.self, forKey: .endWaveform)) ?? d.endWaveform
        overtimeRepeatMinutes = (try? c.decodeIfPresent(Int.self, forKey: .overtimeRepeatMinutes)) ?? d.overtimeRepeatMinutes
        hapticTarget = (try? c.decodeIfPresent(TalkTimerHapticTarget.self, forKey: .hapticTarget)) ?? d.hapticTarget
        showPill = (try? c.decodeIfPresent(Bool.self, forKey: .showPill)) ?? d.showPill
        excludeFromCapture = (try? c.decodeIfPresent(Bool.self, forKey: .excludeFromCapture)) ?? d.excludeFromCapture
        pillPosition = (try? c.decodeIfPresent(TalkTimerPosition.self, forKey: .pillPosition)) ?? d.pillPosition
        pillOpacity = (try? c.decodeIfPresent(Double.self, forKey: .pillOpacity)) ?? d.pillOpacity
        syncWithTeleprompter = (try? c.decodeIfPresent(Bool.self, forKey: .syncWithTeleprompter)) ?? d.syncWithTeleprompter
        let all = try decoder.container(keyedBy: AnyKey.self)
        for key in all.allKeys where CodingKeys(stringValue: key.stringValue) == nil {
            if let value = try? all.decode(JSONValue.self, forKey: key) { extra[key.stringValue] = value }
        }
        self = self.normalized()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(durationMinutes, forKey: .durationMinutes)
        try c.encode(halfwayCue, forKey: .halfwayCue)
        try c.encode(halfwayWaveform, forKey: .halfwayWaveform)
        try c.encode(warningMinutes, forKey: .warningMinutes)
        try c.encode(warningWaveform, forKey: .warningWaveform)
        try c.encode(endWaveform, forKey: .endWaveform)
        try c.encode(overtimeRepeatMinutes, forKey: .overtimeRepeatMinutes)
        try c.encode(hapticTarget, forKey: .hapticTarget)
        try c.encode(showPill, forKey: .showPill)
        try c.encode(excludeFromCapture, forKey: .excludeFromCapture)
        try c.encode(pillPosition, forKey: .pillPosition)
        try c.encode(pillOpacity, forKey: .pillOpacity)
        try c.encode(syncWithTeleprompter, forKey: .syncWithTeleprompter)
        var rest = encoder.container(keyedBy: AnyKey.self)
        for (key, value) in extra { try rest.encode(value, forKey: AnyKey(key)) }
    }

    public func normalized() -> TalkTimerSettings {
        var s = self
        s.durationMinutes = min(max(s.durationMinutes, Self.minDurationMinutes), Self.maxDurationMinutes)
        s.halfwayWaveform = min(max(s.halfwayWaveform, Self.minWaveform), Self.maxWaveform)
        s.warningWaveform = min(max(s.warningWaveform, Self.minWaveform), Self.maxWaveform)
        s.endWaveform = min(max(s.endWaveform, Self.minWaveform), Self.maxWaveform)
        s.overtimeRepeatMinutes = min(max(s.overtimeRepeatMinutes, 0), Self.maxOvertimeRepeatMinutes)
        let op = s.pillOpacity.isFinite ? s.pillOpacity : 0.92
        s.pillOpacity = min(max(op, Self.minOpacity), Self.maxOpacity)
        s.warningMinutes = Self.normalizeWarningMinutes(s.warningMinutes)
        return s
    }

    public static func normalizeWarningMinutes(_ raw: [Int]) -> [Int] {
        Array(Set(raw.filter { $0 >= 1 && $0 < maxDurationMinutes })).sorted(by: >)
    }

    public static func parseWarningMinutes(_ text: String) -> [Int] {
        let separators = CharacterSet(charactersIn: ",; \t\r\n")
        let parts = text.components(separatedBy: separators).filter { !$0.isEmpty }
        let values = parts.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { $0 >= 1 && $0 < maxDurationMinutes }
        return normalizeWarningMinutes(values)
    }

    public static func formatWarningMinutes(_ minutes: [Int]) -> String {
        normalizeWarningMinutes(minutes).map(String.init).joined(separator: ", ")
    }

    public static func hapticLabel(_ id: Int) -> String {
        if let choice = hapticChoices.first(where: { $0.id == id }) {
            return "\(choice.title) (\(choice.id))"
        }
        return "Pattern \(id)"
    }
}

public struct TalkTimerStatus: Codable, Equatable, Sendable {
    public var phase: TalkTimerPhase
    public var remainingSeconds: Double
    public var overtimeSeconds: Double
    public var totalSeconds: Double
    public var progress: Double
    public var urgency: TalkTimerUrgency
    public var clockText: String
    public var displayText: String

    public var isActive: Bool { phase != .idle }

    public static let idle = TalkTimerStatus(
        phase: .idle,
        remainingSeconds: 0,
        overtimeSeconds: 0,
        totalSeconds: 0,
        progress: 0,
        urgency: .normal,
        clockText: "0:00",
        displayText: "Off"
    )

    public init(
        phase: TalkTimerPhase,
        remainingSeconds: Double,
        overtimeSeconds: Double,
        totalSeconds: Double,
        progress: Double,
        urgency: TalkTimerUrgency,
        clockText: String,
        displayText: String
    ) {
        self.phase = phase
        self.remainingSeconds = remainingSeconds
        self.overtimeSeconds = overtimeSeconds
        self.totalSeconds = totalSeconds
        self.progress = progress
        self.urgency = urgency
        self.clockText = clockText
        self.displayText = displayText
    }
}

/// Talk timer state machine with no clock of its own: callers pass a monotonic timestamp in seconds so every cue, pause, adjustment
/// and overtime repeat can be tested deterministically without waiting.
public final class TalkTimerEngine {
    public private(set) var phase: TalkTimerPhase = .idle
    public var isActive: Bool { phase != .idle }

    private var endsAt: Double = 0
    private var totalSeconds: Double = 0
    private var pausedRemaining: Double = 0
    private var halfwayFired: Bool = false
    private var firedWarnings: Set<Int> = []
    private var overtimeRepeatIndex: Int = 0

    public init() {}

    public static func deviceKind(for target: TalkTimerHapticTarget) -> DeviceKind? {
        switch target {
        case .spotlight2: return .spotlight2
        case .mxMaster4: return .mxMaster4
        case .all, .off: return nil
        }
    }

    public func start(minutes: Int? = nil, settings: TalkTimerSettings, now: Double) {
        let s = settings.normalized()
        let m = min(max(minutes ?? s.durationMinutes, TalkTimerSettings.minDurationMinutes), TalkTimerSettings.maxDurationMinutes)
        totalSeconds = Double(m) * 60.0
        endsAt = now + totalSeconds
        pausedRemaining = 0
        halfwayFired = false
        firedWarnings.removeAll()
        overtimeRepeatIndex = 0
        phase = .running
    }

    @discardableResult
    public func pause(now: Double) -> Bool {
        guard phase == .running else { return false }
        pausedRemaining = max(0, endsAt - now)
        phase = .paused
        return true
    }

    @discardableResult
    public func resume(now: Double) -> Bool {
        guard phase == .paused else { return false }
        endsAt = now + pausedRemaining
        phase = .running
        return true
    }

    @discardableResult
    public func togglePause(now: Double) -> Bool? {
        if phase == .running { pause(now: now); return false }
        if phase == .paused { resume(now: now); return true }
        return nil
    }

    public func stop() {
        phase = .idle
        endsAt = 0
        totalSeconds = 0
        pausedRemaining = 0
        halfwayFired = false
        firedWarnings.removeAll()
        overtimeRepeatIndex = 0
    }

    @discardableResult
    public func adjust(minutes: Int, settings: TalkTimerSettings, now: Double) -> Bool {
        guard phase != .idle, minutes != 0 else { return false }
        let s = settings.normalized()
        if phase == .overtime {
            guard minutes > 0 else { return false }
            start(minutes: minutes, settings: s, now: now)
            return true
        }

        let left = phase == .paused ? pausedRemaining : max(0, endsAt - now)
        let wanted = left + Double(minutes) * 60.0
        let maxSeconds = Double(TalkTimerSettings.maxDurationMinutes) * 60.0
        var next = minutes > 0 ? min(wanted, maxSeconds) : max(wanted, min(left, 60.0))
        if minutes > 0 && next < left { next = left }

        let delta = next - left
        totalSeconds = max(next, totalSeconds + delta)
        if phase == .paused {
            pausedRemaining = next
        } else {
            endsAt = now + next
        }

        if next > totalSeconds / 2.0 { halfwayFired = false }
        firedWarnings = firedWarnings.filter { next <= Double($0) * 60.0 }
        // Adding time can make the talk longer than a warning that was skipped as too long for it; with less left than that, it is past.
        if minutes > 0 { firedWarnings.formUnion(s.warningMinutes.filter { Double($0) * 60.0 >= next }) }
        return true
    }

    public func tick(settings: TalkTimerSettings, now: Double) -> [TalkTimerCue] {
        guard phase == .running || phase == .overtime else { return [] }
        let s = settings.normalized()
        let kind = Self.deviceKind(for: s.hapticTarget)

        if phase == .running {
            let remaining = endsAt - now
            if remaining <= 0 {
                phase = .overtime
                overtimeRepeatIndex = 0
                return [TalkTimerCue(kind: .overtime, waveform: s.endWaveform, label: "Time's up", deviceKind: kind, minutesRemaining: 0)]
            }

            var crossedWarning: Int?
            for w in s.warningMinutes {
                let threshold = Double(w) * 60.0
                guard threshold < totalSeconds, !firedWarnings.contains(w) else { continue }
                if remaining <= threshold {
                    firedWarnings.insert(w)
                    crossedWarning = w
                }
            }

            var crossedHalfway = false
            if s.halfwayCue && !halfwayFired && totalSeconds >= 120.0 && remaining <= totalSeconds / 2.0 {
                halfwayFired = true
                crossedHalfway = true
            }

            if let warnMin = crossedWarning {
                return [TalkTimerCue(kind: .warning, waveform: s.warningWaveform, label: "\(warnMin) min left", deviceKind: kind, minutesRemaining: warnMin)]
            } else if crossedHalfway {
                return [TalkTimerCue(kind: .halfway, waveform: s.halfwayWaveform, label: "Halfway", deviceKind: kind, minutesRemaining: nil)]
            }
            return []
        }

        if s.overtimeRepeatMinutes > 0 {
            let elapsed = max(0, now - endsAt)
            let bucket = Int(floor(elapsed / (Double(s.overtimeRepeatMinutes) * 60.0)))
            if bucket > overtimeRepeatIndex {
                overtimeRepeatIndex = bucket
                let overMins = bucket * s.overtimeRepeatMinutes
                return [TalkTimerCue(kind: .overtimeRepeat, waveform: s.endWaveform, label: "\(overMins) min over", deviceKind: kind, minutesRemaining: 0)]
            }
        }
        return []
    }

    public func status(settings: TalkTimerSettings, now: Double) -> TalkTimerStatus {
        guard phase != .idle else { return .idle }
        let s = settings.normalized()
        if phase == .overtime {
            let over = max(0, now - endsAt)
            let clock = Self.clockUp(over)
            return TalkTimerStatus(
                phase: .overtime,
                remainingSeconds: 0,
                overtimeSeconds: over,
                totalSeconds: totalSeconds,
                progress: 1.0,
                urgency: .overtime,
                clockText: clock,
                displayText: "\(clock) over"
            )
        }

        let remaining = phase == .paused ? pausedRemaining : max(0, endsAt - now)
        let progress = totalSeconds > 0 ? min(max(1.0 - remaining / totalSeconds, 0.0), 1.0) : 0.0
        let urgency = Self.urgency(remaining: remaining, total: totalSeconds, settings: s)
        let clock = Self.clock(remaining)
        let display = phase == .paused ? "Paused \(clock)" : "\(clock) left"
        return TalkTimerStatus(
            phase: phase,
            remainingSeconds: remaining,
            overtimeSeconds: 0,
            totalSeconds: totalSeconds,
            progress: progress,
            urgency: urgency,
            clockText: clock,
            displayText: display
        )
    }

    public static func clock(_ seconds: Double) -> String {
        BreakTimer.format(seconds: Int(ceil(max(0, seconds) - 1e-9)))
    }

    public static func clockUp(_ seconds: Double) -> String {
        BreakTimer.format(seconds: Int(floor(max(0, seconds) + 1e-9)))
    }

    private static func urgency(remaining: Double, total: Double, settings: TalkTimerSettings) -> TalkTimerUrgency {
        if total > 120.0 && remaining <= 60.0 { return .critical }
        if let maxWarn = settings.warningMinutes.first(where: { Double($0) * 60.0 < total }), remaining <= Double(maxWarn) * 60.0 {
            return .warning
        }
        if settings.halfwayCue && total >= 120.0 && remaining <= total / 2.0 {
            return .halfway
        }
        return .normal
    }
}
