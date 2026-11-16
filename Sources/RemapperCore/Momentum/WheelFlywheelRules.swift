import Foundation

// Momentum: the decisions the wheel flywheel driver makes around `WheelFlywheel`. Each is pure (the event arrives as plain values,
// time as an argument), so the driver keeps only the timer and the posting, and every rule here has its own test.

/// What the driver reads off a scroll event to decide whether it is a plain mouse-wheel click.
public struct WheelEventTraits: Equatable, Sendable {
    /// Perch posted it (it carries `ActionRunner.sourceTag`).
    public var isOurs: Bool
    /// A pixel-precise scroll, as a trackpad or Magic Mouse sends, not a notched wheel's lines.
    public var isContinuous: Bool
    /// `scrollWheelEventScrollPhase`, 0 when the event has none.
    public var scrollPhase: Int64
    /// `scrollWheelEventMomentumPhase`, 0 when the event has none.
    public var momentumPhase: Int64
    /// Command, Control, Option or Shift is held (zoom and horizontal scroll take the wheel then).
    public var hasModifiers: Bool

    public init(isOurs: Bool, isContinuous: Bool, scrollPhase: Int64, momentumPhase: Int64, hasModifiers: Bool) {
        self.isOurs = isOurs; self.isContinuous = isContinuous
        self.scrollPhase = scrollPhase; self.momentumPhase = momentumPhase; self.hasModifiers = hasModifiers
    }

    /// The same test `Engine.smoothScrollIfWanted` applies: a mouse wheel's own click, nothing Perch or the system synthesised.
    public var isPlainWheel: Bool {
        !isOurs && !isContinuous && scrollPhase == 0 && momentumPhase == 0 && !hasModifiers
    }
}

/// What the flywheel needs to run one click: the smooth scroll settings it builds on and the momentum settings it adds.
public struct WheelFlywheelPlan: Equatable, Sendable {
    public var smooth: SmoothScrollSettings
    public var momentum: ScrollMomentum
    public init(smooth: SmoothScrollSettings, momentum: ScrollMomentum) { self.smooth = smooth; self.momentum = momentum }
}

public enum WheelFlywheelRules {
    /// Whether any mouse (the trackpad's own scroll inertia is a different driver) or the shared wheel default has the flywheel on.
    /// Cheap and generous: the driver stays idle, with no timer, until a click actually needs it.
    public static func anyEnabled(in config: AppConfig) -> Bool {
        if config.sharedWheel.momentum?.scroll.enabled == true { return true }
        let trackpadKey = DeviceKind.trackpad.rawValue
        return config.deviceSettings.contains { $0.key != trackpadKey && $0.value.momentum?.scroll.enabled == true }
    }

    /// Whether the flywheel takes this click, and with which settings. Nil means leave it to `SmoothScroller` (or to nobody).
    ///
    /// The attribution is `smoothScrollIfWanted`'s own: the click is the active device's if that device did something within
    /// `attributionWindow` seconds (`deviceAge`), and it must be a plain wheel click. On top of that the device must be a mouse
    /// (never the trackpad, whose scroll inertia is another driver), have the flywheel on, and the app in front must not be on its
    /// off list. When the flywheel is on it replaces smooth scrolling for that mouse; it works whether or not smooth scrolling is.
    public static func plan(config: AppConfig, device: DeviceKind?, deviceAge: TimeInterval, attributionWindow: TimeInterval,
                            event: WheelEventTraits, frontmostApp: String?) -> WheelFlywheelPlan? {
        guard let device, !device.isTrackpad, deviceAge < attributionWindow, event.isPlainWheel else { return nil }
        let momentum = config.momentum(for: device)
        guard momentum.scroll.enabled, !MomentumAppList.contains(frontmostApp, in: momentum.disabledApps) else { return nil }
        return WheelFlywheelPlan(smooth: config.smoothScroll(for: device) ?? SmoothScrollSettings(), momentum: momentum.scroll.clamped)
    }

    /// The click in lines, with whatever acceleration macOS already applied: the fixed point amount (it keeps the fraction) if there
    /// is one, else the whole line count.
    public static func lines(fixed: Double, whole: Int64) -> Double {
        fixed.isFinite && fixed != 0 ? fixed : Double(whole)
    }

    /// Whether a button press ends the glide. Only a real press, only while something is moving, and only if the setting says so.
    public static func shouldBrakeOnButton(isOurs: Bool, isActive: Bool, momentum: ScrollMomentum) -> Bool {
        !isOurs && isActive && momentum.stopOnClick
    }

    /// Whether a scroll event ends the glide: a real, untagged scroll that carries a scroll phase (a hand on a trackpad or Magic
    /// Mouse), while something is moving. The mouse wheel's own clicks have no phase and are the flywheel's business (they feed
    /// it), Perch's own never brake, and a native momentum tail (no scroll phase) is not a new hand on the pad.
    public static func shouldBrakeOnScroll(isOurs: Bool, isActive: Bool, scrollPhase: Int64) -> Bool {
        !isOurs && isActive && scrollPhase != 0
    }
}
