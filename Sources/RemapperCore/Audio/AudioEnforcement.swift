import Foundation

// The keep-muted rules, as plans. Nothing here touches the system: the controller reads the levels, asks for a plan, then performs it.

public enum AudioAction: Sendable, Equatable {
    case setMuted(AudioKey, Bool)
    case setVolume(AudioKey, Float)
}

public enum AudioEnforcement {
    /// What to write so every listed, connected device is silent. Devices are planned in the order given, output before input.
    /// A level the device did not report is left alone: nothing is written on a guess. A scope that cannot be silenced (no control, a control
    /// the device ignores, or a Wave device while Wave Link is away) gets no write.
    public static func mutePlan(devices: [AudioDevice], levels: [AudioKey: AudioLevel], settings: AudioSettings) -> [AudioAction] {
        guard settings.enabled, settings.keepMuted else { return [] }
        let s = settings.clamped
        let listed: [AudioScope: Set<String>] = [.output: Set(s.mutedOutputs), .input: Set(s.mutedInputs)]
        var plan: [AudioAction] = []
        for d in devices {
            for scope in [AudioScope.output, .input] where d.has(scope) && listed[scope]?.contains(d.uid) == true {
                let key = AudioKey(uid: d.uid, scope: scope)
                guard let level = levels[key] else { continue }
                switch d.muteControl(for: scope) {
                case .mute:
                    if level.muted == false { plan.append(.setMuted(key, true)) }
                case .volumeOnly:
                    if let v = level.volume, v > 0 { plan.append(.setVolume(key, 0)) }
                case .none, .ignored, .needsWaveLink:
                    break
                }
            }
        }
        return plan
    }

    /// What to write when a device stops being kept muted. A real mute is cleared. A volume-only device gets its saved volume back,
    /// but only while it is still at 0, so a volume the person has since set is never overwritten.
    public static func releasePlan(key: AudioKey, device: AudioDevice, level: AudioLevel, saved: Float?) -> [AudioAction] {
        switch device.muteControl(for: key.scope) {
        case .mute:
            return [.setMuted(key, false)]
        case .volumeOnly:
            if let saved, level.volume == 0 { return [.setVolume(key, saved)] }
            return []
        case .none, .ignored, .needsWaveLink:
            return []
        }
    }
}

/// Remembers Perch's own writes so the change notification they cause is not mistaken for the person changing the device.
public struct AudioEchoGuard: Sendable {
    /// How long after a write a change on that key counts as its echo.
    public static let window: TimeInterval = 0.4
    private var writes: [AudioKey: Date] = [:]

    public init() {}

    public mutating func noteWrite(_ key: AudioKey, at date: Date) { writes[key] = date }

    public func isEcho(_ key: AudioKey, at date: Date) -> Bool {
        guard let last = writes[key] else { return false }
        let elapsed = date.timeIntervalSince(last)
        return elapsed >= 0 && elapsed <= Self.window
    }
}
