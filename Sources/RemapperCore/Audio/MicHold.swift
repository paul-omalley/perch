import Foundation

public enum MicHoldKind: Sendable { case talk, mute }

/// Push-to-talk and push-to-mute as rules only: each call says whether the microphone should now be muted (true), live (false)
/// or left alone (nil). A held push-to-mute wins over talk. Anything uncertain ends muted.
public struct MicHold: Sendable {
    public static let maxHoldSeconds = 300.0

    private var holds: [String: (kind: MicHoldKind, since: Double)] = [:]
    private var mutedBefore = false
    /// Push-to-talk has been used, so the microphone rests muted.
    public private(set) var talkUsed = false
    public var holding: Bool { !holds.isEmpty }

    public init() {}

    public mutating func down(_ kind: MicHoldKind, holder: String, currentlyMuted: Bool, now: Double) -> Bool? {
        if holds.isEmpty { mutedBefore = currentlyMuted }
        holds[holder] = (kind, now)
        if kind == .talk { talkUsed = true }
        return wanted
    }

    /// The default microphone changed between holds: talk use belonged to the old one.
    public mutating func forget() { if !holding { talkUsed = false } }

    public mutating func up(holder: String) -> Bool? { holds.removeValue(forKey: holder) == nil ? nil : wanted }

    /// A release may never come (lock, sleep, pause, quit, a lost device): mute if anything is held or talk has been used.
    public mutating func abort() -> Bool? {
        let mute = holding || talkUsed
        holds.removeAll()
        return mute ? true : nil
    }

    public mutating func tick(now: Double) -> Bool? {
        holds.values.contains { now - $0.since > Self.maxHoldSeconds } ? abort() : nil
    }

    private var wanted: Bool {
        if holds.values.contains(where: { $0.kind == .mute }) { return true }
        if holding { return false }
        return talkUsed || mutedBefore
    }
}
