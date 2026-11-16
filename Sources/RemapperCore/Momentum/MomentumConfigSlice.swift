import Foundation

// Momentum: which parts of the config the service reacts to, and whether the trackpad is wanted at all. Pure, so each has a test.

/// The parts of the config momentum reads, so unrelated edits do not restart anything. Equal slices mean nothing for momentum
/// has changed; the service re-applies its drivers only when they differ.
///
/// The wheel flywheel builds on Smooth scrolling (Distance, Acceleration, Tag scrolls, Glide), so the smooth scroll settings are
/// part of the slice, but only while some mouse has the flywheel on: with it off they are left out, so editing Smooth scrolling
/// alone touches nothing and nothing runs.
public struct MomentumInputs: Equatable, Sendable {
    public var devices: [String: MomentumSettings]
    public var shared: MomentumSettings?
    /// The trackpad's Inertia scrolling follows the shared settings, so the trackpad driver has to re-read when this changes.
    public var sharedOnTrackpad: Bool
    /// Each device's own smooth scroll settings, and the shared wheel's. Empty/nil unless the flywheel is on somewhere.
    public var smoothDevices: [String: SmoothScrollSettings]
    public var sharedSmooth: SmoothScrollSettings?

    public init(_ config: AppConfig) {
        devices = config.deviceSettings.compactMapValues(\.momentum)
        shared = config.sharedWheel.momentum
        sharedOnTrackpad = config.followsSharedInertia
        if WheelFlywheelRules.anyEnabled(in: config) {
            smoothDevices = config.deviceSettings.compactMapValues(\.smoothScroll)
            sharedSmooth = config.sharedWheel.smoothScroll
        } else {
            smoothDevices = [:]
            sharedSmooth = nil
        }
    }
}

public enum MomentumPadRules {
    /// Whether the trackpad's own Coast or Inertia scrolling is on, so the pad has to be read even with no gesture bound.
    public static func momentumWantsPad(_ config: AppConfig) -> Bool {
        let m = config.momentum(for: .trackpad)
        return m.cursor.enabled || m.scroll.enabled
    }

    /// Whether anything at all wants the pad read: a bound gesture, Coast or Inertia scrolling.
    public static func padWanted(_ config: AppConfig) -> Bool {
        !config.boundTrackpadGestures.isEmpty || momentumWantsPad(config)
    }
}
