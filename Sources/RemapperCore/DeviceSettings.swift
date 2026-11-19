import Foundation

/// Settings that live on a device itself rather than in a button binding: its sensor
/// resolution, how its wheel feels, haptics. A value of nil means "leave it as the device has
/// it", so Perch never changes anything you have not chosen to change.
public struct DeviceSettings: Codable, Equatable, Sendable {
    public enum WheelMode: String, Codable, Sendable, CaseIterable {
        /// Clicks into notches.
        case ratchet
        /// Spins freely.
        case freeSpin
    }

    /// Pointer sensor resolution, in dots per inch.
    public var dpi: Int?
    public var wheelMode: WheelMode?
    /// SmartShift: a fast flick of the wheel switches it from ratchet to free spin.
    public var smartShift: Bool?
    /// How hard the flick must be, 1 (easiest) to 50.
    public var smartShiftThreshold: Int?
    /// MX Master 4: how much force the wheel's ratchet takes to turn, 1 (light) to 100 (heavy). Mice without a tunable ratchet ignore it.
    public var scrollForce: Int?
    public var invertScroll: Bool?
    public var invertThumbWheel: Bool?
    public var hapticsEnabled: Bool?
    /// Haptic strength, 0 to 100.
    public var hapticLevel: Int?
    /// MX Master 4: turn haptics off at 10 % battery. Mice that cannot switch it ignore it. Nil leaves the mouse's own choice alone.
    public var hapticPowerSave: Bool?
    /// MX Master 4: how firmly the haptic panel must be pressed to click. Mice without a force-sensing panel ignore it. Nil leaves the mouse's own force alone.
    public var panelPress: PanelPressLevel?
    /// Gaming mice: report rate as Logitech's extended index (0 is 125 Hz ... 6 is 8000 Hz).
    public var reportRate: Int?
    /// Gaming mice: lift-off distance, 0 low, 1 medium, 2 high.
    public var liftOffDistance: Int?
    /// PRO X2 Superstrike: left then right button. Actuation point 1 (hair trigger) to 10 (deep).
    public var triggerActuation: [Int]?
    /// Rapid trigger level 1 (fastest) to 5.
    public var triggerRapid: [Int]?
    /// Click haptics 0 (off) to 5.
    public var triggerHaptics: [Int]?
    /// Gaming mice: true runs the profile stored on the mouse (no software needed); false has the
    /// mouse follow Perch. Nil leaves the mouse in whichever mode it is in.
    public var runOnMouse: Bool?
    /// Flip this mouse's wheel (up becomes down) as its events pass through Perch, for mice that
    /// cannot do it themselves. Trackpads and Magic Mice are never touched.
    public var reverseVerticalScroll: Bool?
    public var reverseHorizontalScroll: Bool?
    /// IST Pro: the three resolution stages the button on the mouse cycles through, in CPI.
    public var cpiStages: [Int]?
    /// Which way this mouse's wheel should go, whatever macOS's own natural-scrolling setting is.
    public var scrollDirection: ScrollDirectionPreference?
    /// Turn this mouse's line-by-line wheel clicks into a smooth glide, like a free-spinning wheel. Nil leaves the wheel as it is.
    public var smoothScroll: SmoothScrollSettings?
    /// The trackpad: how its gestures are judged (taps, swipes, corners). Only ever set on the `trackpad` device.
    public var trackpad: TrackpadGestureSettings?
    /// Cursor coast and inertia scrolling for this device. Nil means it uses the shared wheel choice (mice) or none (trackpad).
    /// Software only, so callers store nil rather than an all-default value (an all-default value would make the device count as
    /// having chosen something). The one exception: a mouse that opts out of a non-default shared value keeps an explicit all-default
    /// record, so it does not silently follow the shared choice again (see `AppConfig.editMomentum`).
    public var momentum: MomentumSettings?

    public init(dpi: Int? = nil, wheelMode: WheelMode? = nil, smartShift: Bool? = nil,
                smartShiftThreshold: Int? = nil, invertScroll: Bool? = nil, invertThumbWheel: Bool? = nil,
                hapticsEnabled: Bool? = nil, hapticLevel: Int? = nil, reportRate: Int? = nil,
                liftOffDistance: Int? = nil, triggerActuation: [Int]? = nil, triggerRapid: [Int]? = nil,
                triggerHaptics: [Int]? = nil, runOnMouse: Bool? = nil,
                reverseVerticalScroll: Bool? = nil, reverseHorizontalScroll: Bool? = nil, cpiStages: [Int]? = nil,
                scrollDirection: ScrollDirectionPreference? = nil, smoothScroll: SmoothScrollSettings? = nil,
                trackpad: TrackpadGestureSettings? = nil, momentum: MomentumSettings? = nil, scrollForce: Int? = nil,
                hapticPowerSave: Bool? = nil, panelPress: PanelPressLevel? = nil) {
        self.dpi = dpi; self.wheelMode = wheelMode; self.smartShift = smartShift
        self.smartShiftThreshold = smartShiftThreshold; self.invertScroll = invertScroll
        self.invertThumbWheel = invertThumbWheel; self.hapticsEnabled = hapticsEnabled
        self.hapticLevel = hapticLevel; self.reportRate = reportRate; self.liftOffDistance = liftOffDistance
        self.triggerActuation = triggerActuation; self.triggerRapid = triggerRapid; self.triggerHaptics = triggerHaptics; self.runOnMouse = runOnMouse
        self.reverseVerticalScroll = reverseVerticalScroll; self.reverseHorizontalScroll = reverseHorizontalScroll; self.cpiStages = cpiStages; self.scrollDirection = scrollDirection
        self.smoothScroll = smoothScroll; self.trackpad = trackpad; self.momentum = momentum; self.scrollForce = scrollForce
        self.hapticPowerSave = hapticPowerSave; self.panelPress = panelPress
    }

    /// The settings that are written to the device itself. The rest (smooth scrolling, and the software switches that flip a wheel
    /// as its events pass through Perch) never leave the Mac, so changing them must not touch the hardware: a wheel, haptic
    /// motor or ratchet that gets rewritten for nothing can click, buzz or beep.
    public var hardwareSettings: DeviceSettings {
        var h = self
        h.smoothScroll = nil; h.trackpad = nil; h.momentum = nil
        h.reverseVerticalScroll = nil; h.reverseHorizontalScroll = nil
        return h
    }

    /// Which devices have a hardware setting to send after `old` became `new`: only those whose hardware-relevant settings changed
    /// and are not now empty (an empty one means "leave the device as it is", so there is nothing to write).
    public static func devicesNeedingHardwareUpdate(from old: [String: DeviceSettings], to new: [String: DeviceSettings]) -> Set<String> {
        var out: Set<String> = []
        for (id, settings) in new {
            let hardware = settings.hardwareSettings
            if hardware.isEmpty { continue }
            if hardware != (old[id]?.hardwareSettings ?? DeviceSettings()) { out.insert(id) }
        }
        return out
    }

    /// The report rates a gaming mouse can offer, by Logitech's extended index.
    public static let reportRateHertz = [125, 250, 500, 1000, 2000, 4000, 8000]

    /// Nothing chosen: the device is left alone.
    public var isEmpty: Bool { self == DeviceSettings() }
}

/// The wheel choices every mouse starts from. A mouse that has made its own choice keeps it.
public struct SharedWheelSettings: Codable, Equatable, Sendable {
    public var scrollDirection: ScrollDirectionPreference?
    public var smoothScroll: SmoothScrollSettings?
    /// Inertia scrolling every mouse starts from. Callers store nil rather than an all-default value.
    public var momentum: MomentumSettings?
    /// The trackpad's Inertia scrolling follows `momentum` (its scroll settings and the don't-glide list) instead of its own. Coast
    /// stays the trackpad's own. Nil means off: callers store nil rather than false.
    public var momentumOnTrackpad: Bool?
    public init(scrollDirection: ScrollDirectionPreference? = nil, smoothScroll: SmoothScrollSettings? = nil, momentum: MomentumSettings? = nil,
                momentumOnTrackpad: Bool? = nil) {
        self.scrollDirection = scrollDirection; self.smoothScroll = smoothScroll; self.momentum = momentum; self.momentumOnTrackpad = momentumOnTrackpad
    }

    /// Every field reads as before; only the switch is tolerant, so a value of the wrong type is dropped rather than failing the record.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scrollDirection = try c.decodeIfPresent(ScrollDirectionPreference.self, forKey: .scrollDirection)
        smoothScroll = try c.decodeIfPresent(SmoothScrollSettings.self, forKey: .smoothScroll)
        momentum = try c.decodeIfPresent(MomentumSettings.self, forKey: .momentum)
        momentumOnTrackpad = (try? c.decodeIfPresent(Bool.self, forKey: .momentumOnTrackpad)) ?? nil
    }
    public var isEmpty: Bool { self == SharedWheelSettings() }
}

public extension AppConfig {
    /// The wheel direction that applies to a mouse: its own choice, else the shared one. The trackpad is never touched.
    func scrollDirection(for kind: DeviceKind) -> ScrollDirectionPreference? {
        if let own = deviceSettings(for: kind).scrollDirection { return own }
        return kind.isTrackpad ? nil : sharedWheel.scrollDirection
    }

    /// Smooth scrolling for a mouse: its own settings, else the shared ones.
    func smoothScroll(for kind: DeviceKind) -> SmoothScrollSettings? {
        if let own = deviceSettings(for: kind).smoothScroll { return own }
        return kind.isTrackpad ? nil : sharedWheel.smoothScroll
    }

    /// Momentum for a device: its own settings, else the shared wheel ones for a mouse, else everything off.
    ///
    /// The trackpad does not inherit the shared wheel's value, with one exception: while `sharedWheel.momentumOnTrackpad` is on, its
    /// Inertia scrolling is the shared one (shared defaults, so off, if the shared wheel has no record) and its don't-glide list also
    /// carries the shared apps. Coast is always its own. This is the one place that rule is applied, so every driver and screen follows;
    /// the trackpad's stored record is never rewritten by it.
    func momentum(for kind: DeviceKind) -> MomentumSettings {
        guard kind.isTrackpad else { return deviceSettings(for: kind).momentum ?? sharedWheel.momentum ?? MomentumSettings() }
        var m = deviceSettings(for: kind).momentum ?? MomentumSettings()
        guard followsSharedInertia else { return m }
        let shared = sharedWheel.momentum ?? MomentumSettings()
        m.scroll = shared.scroll
        m.disabledApps = shared.disabledApps.reduce(m.disabledApps) { MomentumAppList.adding($1, to: $0) }
        return m
    }

    /// What the trackpad has stored for itself, whether or not it follows the shared Inertia scrolling right now.
    var trackpadOwnMomentum: MomentumSettings { deviceSettings(for: .trackpad).momentum ?? MomentumSettings() }

    /// Whether the trackpad's Inertia scrolling follows the shared settings.
    var followsSharedInertia: Bool { sharedWheel.momentumOnTrackpad == true }

    /// Settings for one device (empty if none have been chosen).
    func deviceSettings(for kind: DeviceKind) -> DeviceSettings {
        deviceSettings[kind.rawValue] ?? DeviceSettings()
    }

    mutating func setDeviceSettings(_ settings: DeviceSettings, for kind: DeviceKind) {
        if settings.isEmpty { deviceSettings.removeValue(forKey: kind.rawValue) }
        else { deviceSettings[kind.rawValue] = settings }
    }
}

/// What a mouse's wheel should do, stated outright rather than relative to macOS's setting.
public enum ScrollDirectionPreference: String, Codable, CaseIterable, Sendable {
    /// Leave the wheel as macOS has it.
    case followSystem
    /// Natural: the page moves the way the wheel does, like a phone. Rolling toward you moves the page down.
    case natural
    /// Traditional: rolling toward you goes down the page.
    case traditional

    /// Whether the wheel has to be flipped for this preference, given whether macOS's natural scrolling is on.
    public func needsFlip(systemIsNatural: Bool) -> Bool {
        switch self {
        case .followSystem: return false
        case .natural: return !systemIsNatural
        case .traditional: return systemIsNatural
        }
    }
}

/// Effect, slow-pointer and scroll-mode settings that belong to one mouse. A mouse has none until
/// you change something for it, and then it has its own copy; until then it uses the shared ones.
public struct DeviceOverrides: Codable, Equatable, Sendable {
    public var effects: EffectSettings?
    public var pointerSpeed: PointerSpeedSettings?
    public var scroll: ScrollSettings?
    /// How a held button starts an effect (distance, hold time). The counts depend on the mouse.
    public var gate: GateConfig?

    public init(effects: EffectSettings? = nil, pointerSpeed: PointerSpeedSettings? = nil, scroll: ScrollSettings? = nil,
                gate: GateConfig? = nil) {
        self.effects = effects; self.pointerSpeed = pointerSpeed; self.scroll = scroll; self.gate = gate
    }

    public var isEmpty: Bool { effects == nil && pointerSpeed == nil && scroll == nil && gate == nil }
}

public extension AppConfig {
    /// The effect settings that apply to a mouse: its own if it has them, else the shared ones.
    func effects(for device: DeviceKind?) -> EffectSettings {
        device.flatMap { deviceOverrides[$0.rawValue]?.effects } ?? effects
    }

    func pointerSpeed(for device: DeviceKind?) -> PointerSpeedSettings {
        device.flatMap { deviceOverrides[$0.rawValue]?.pointerSpeed } ?? pointerSpeed
    }

    func scroll(for device: DeviceKind?) -> ScrollSettings {
        device.flatMap { deviceOverrides[$0.rawValue]?.scroll } ?? scroll
    }

    func gate(for device: DeviceKind?) -> GateConfig {
        device.flatMap { deviceOverrides[$0.rawValue]?.gate } ?? gate
    }

    mutating func updateGate(for device: DeviceKind?, _ change: (inout GateConfig) -> Void) {
        guard let device else { change(&gate); return }
        var o = deviceOverrides[device.rawValue] ?? DeviceOverrides()
        var value = o.gate ?? gate
        change(&value)
        o.gate = value
        deviceOverrides[device.rawValue] = o
    }

    func hasOwnSettings(_ device: DeviceKind) -> Bool { !(deviceOverrides[device.rawValue]?.isEmpty ?? true) }

    /// Change the effect settings for one mouse. The first change gives it its own copy of what it was using.
    mutating func updateEffects(for device: DeviceKind?, _ change: (inout EffectSettings) -> Void) {
        guard let device else { change(&effects); return }
        var o = deviceOverrides[device.rawValue] ?? DeviceOverrides()
        var value = o.effects ?? effects
        change(&value)
        o.effects = value
        deviceOverrides[device.rawValue] = o
    }

    mutating func updatePointerSpeed(for device: DeviceKind?, _ change: (inout PointerSpeedSettings) -> Void) {
        guard let device else { change(&pointerSpeed); return }
        var o = deviceOverrides[device.rawValue] ?? DeviceOverrides()
        var value = o.pointerSpeed ?? pointerSpeed
        change(&value)
        o.pointerSpeed = value
        deviceOverrides[device.rawValue] = o
    }

    mutating func updateScroll(for device: DeviceKind?, _ change: (inout ScrollSettings) -> Void) {
        guard let device else { change(&scroll); return }
        var o = deviceOverrides[device.rawValue] ?? DeviceOverrides()
        var value = o.scroll ?? scroll
        change(&value)
        o.scroll = value
        deviceOverrides[device.rawValue] = o
    }

    /// Back to the shared settings for one mouse.
    mutating func clearOwnSettings(for device: DeviceKind) { deviceOverrides.removeValue(forKey: device.rawValue) }
}
