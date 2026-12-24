import Foundation

// The Actions Ring: hold a button, flick towards a bubble, release to run it. This file is the pure part, the slot
// choice from the pointer's offset, the hover ticks and cancelling, so it can be tested on a fake clock. The window
// that draws it, the pointer tap and the haptic request all live in the app.
//
// "Actions Ring" is spelled out on every type because `AppConfig.ring`, `RingSettings` and `--ring-demo` already
// mean the ring around the cursor.
//
// Geometry is AppKit's: y points up. Slot 0 is centred at the top and the slots run clockwise.

/// What the ring offers: up to eight actions, clockwise from the top. An empty slot is `.none`.
public struct ActionsRingSpec: Codable, Equatable, Sendable {
    public static let maxSlots = 8

    public var slots: [ActionSpec]

    /// Keeps at most `maxSlots`.
    public init(slots: [ActionSpec]) {
        self.slots = Array(slots.prefix(Self.maxSlots))
    }

    private enum CodingKeys: String, CodingKey { case slots }

    /// A file with more than eight slots keeps the first eight; one with no `slots` key falls back to the defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try c.decodeIfPresent([ActionSpec].self, forKey: .slots)
        self.init(slots: decoded ?? Self.optionsPlusDefaults.slots)
    }

    /// Cut, Copy, Paste, Forward, Back, Undo, Redo and Open Finder, clockwise from the top. Each is the catalogue's own
    /// action for that id, so re-keying one there carries through.
    public static let optionsPlusDefaults = ActionsRingSpec(slots: [
        "cut", "copy", "paste", "navForward", "navBack", "undo", "redo", "openFinder",
    ].map { ActionCatalog.entry($0)?.spec ?? ActionSpec(.none) })

    /// "Actions Ring, 3 actions": how the ring is named in a list, a snapshot and the API. `actions` counts the slots that do something.
    public static func summary(actions: Int) -> String { "Actions Ring, \(actions) action\(actions == 1 ? "" : "s")" }
    public var summary: String { Self.summary(actions: slots.filter { $0.kind != .none }.count) }

    /// Whether an action may sit in a slot. A slot runs when the button is released, so anything that holds, or
    /// decides between a short and a long press, makes no sense in one, and a ring inside a ring never would.
    public static func allowedInSlot(_ kind: ActionSpec.Kind) -> Bool {
        switch kind {
        case .gesture, .press, .passthrough, .ring:
            return false
        default:
            return true
        }
    }

    /// Whether a ring can open from this trigger: it opens on a press and closes on the release, so a wheel or tilt notch, the thumb
    /// wheel's steps and a trackpad gesture (each over in an instant) have nothing to hold. The settings picker does not offer Ring there.
    public static func canOpen(from trigger: Trigger) -> Bool {
        switch trigger.kind {
        case .wheel, .gesture: return false
        case .control: return trigger.value != LogitechControls.thumbLeft && trigger.value != LogitechControls.thumbRight
        case .hidBit, .key: return true
        }
    }

    /// The action a slot runs, as one instant press and release, or nil when the slot does nothing (empty, or a kind a
    /// slot may not hold). Effects, slow pointer, scroll mode and the cursor-ring magnifier would otherwise begin a hold that nothing ever ends, so
    /// they run as a toggle: one slot turns them on, running it again turns them off.
    public static func oneShot(_ action: ActionSpec) -> ActionSpec? {
        guard action.kind != .none, allowedInSlot(action.kind) else { return nil }
        var a = action
        if [.effects, .pointerSpeed, .scrollMode].contains(a.kind) { a.mode = .toggle }
        // The hold magnifier would open and close at once as one press and release, so a slot runs the toggle one.
        if a.kind == .system, a.systemAction == "ringLens" { a.systemAction = "ringLensToggle" }
        if a.kind == .system, a.systemAction == "cheatSheet" { a.systemAction = "cheatSheetToggle" }
        return a
    }
}

/// Where the bubbles sit and which one a pointer offset is on.
public struct ActionsRingGeometry: Equatable, Sendable {
    public var slotCount: Int
    /// Distance from the centre to a bubble's centre, in points.
    public var radius: Double = 110
    /// Inside this distance from the centre nothing is highlighted, so releasing there cancels.
    public var deadZone: Double = 28
    /// How far past a boundary the pointer must go, in degrees, before the highlight leaves its slot.
    public var hysteresisDegrees: Double = 6
    /// Room kept clear around a bubble's centre when placing the ring (the bubble's half size and a margin).
    public static let bubbleClearance: Double = 40

    public init(slotCount: Int) { self.slotCount = slotCount }

    /// Angle between neighbouring slots, in degrees.
    private var width: Double { 360 / Double(max(slotCount, 1)) }

    /// The slot the offset from the ring's centre is on, or nil in the dead zone. `previous` is the slot that was
    /// highlighted: it keeps the highlight until the pointer is `hysteresisDegrees` past its edge, so a hand sitting on a
    /// boundary does not flicker between two bubbles.
    public func slot(dx: Double, dy: Double, previous: Int?) -> Int? {
        guard slotCount > 0, hypot(dx, dy) >= deadZone else { return nil }
        // Clockwise from straight up, 0 to under 360.
        var angle = atan2(dx, dy) * 180 / .pi
        if angle < 0 { angle += 360 }
        if let previous, previous >= 0, previous < slotCount {
            let away = abs((angle - Double(previous) * width + 540).truncatingRemainder(dividingBy: 360) - 180)
            if away <= width / 2 + hysteresisDegrees { return previous }
        }
        return Int(((angle + width / 2) / width).rounded(.down)) % slotCount
    }

    /// A bubble's centre as an offset from the ring's centre.
    public func bubbleCentre(_ slot: Int) -> CGPoint {
        let angle = Double(slot) * width * .pi / 180
        return CGPoint(x: radius * sin(angle), y: radius * cos(angle))
    }

    /// The ring's centre for a press, moved only as far as it takes for every bubble, plus `bubbleClearance` around
    /// it, to sit inside `visible`. A frame too small for that gets the ring in its middle.
    public func centre(press: CGPoint, visible: CGRect) -> CGPoint {
        let offsets = (0..<slotCount).map(bubbleCentre)
        let reach = Self.bubbleClearance
        func clamp(_ value: Double, _ low: Double, _ high: Double, extent: [Double]) -> Double {
            guard let lowest = extent.min(), let highest = extent.max() else { return value }
            let lower = low - lowest + reach
            let upper = high - highest - reach
            return lower > upper ? (low + high) / 2 : min(max(value, lower), upper)
        }
        return CGPoint(
            x: clamp(Double(press.x), Double(visible.minX), Double(visible.maxX), extent: offsets.map { Double($0.x) }),
            y: clamp(Double(press.y), Double(visible.minY), Double(visible.maxY), extent: offsets.map { Double($0.y) }))
    }
}

public enum ActionsRingEvent: Equatable, Sendable {
    /// The highlighted slot changed (nil: it left every slot).
    case highlight(Int?)
    /// Play this haptic pattern now.
    case tick(waveform: Int)
}

public enum ActionsRingOutcome: Equatable, Sendable {
    case run(slot: Int, action: ActionSpec)
    case cancelled
}

public enum ActionsRingHaptics {
    /// The pattern played when the highlight moves to a bubble.
    public static let hoverWaveform = 4
    /// Ticks closer together than this are dropped: the mouse cannot play them apart and a flick would buzz.
    public static let minimumGap: TimeInterval = 0.03

    /// Whether hover ticks may play: the mouse can (`deviceHasHaptics`) and neither it (`deviceReports`, what it last said) nor the Devices
    /// page setting (`setting`) has haptic feedback off. Unknown (nil) is not off.
    public static func ticksAllowed(deviceHasHaptics: Bool, deviceReports: Bool?, setting: Bool?) -> Bool {
        deviceHasHaptics && deviceReports != false && setting != false
    }
}

/// One press of the ring's button, from opening to release. Feed it the pointer's position (AppKit coordinates) and the
/// time; it says what to highlight and when to tick.
///
/// The slot is chosen by how far the pointer has travelled from the press point, like a marking menu, not by where it is
/// on screen. So a ring moved in from a screen edge still starts neutral (nothing highlighted until the pointer has
/// travelled past the dead zone) and a flick up from the press chooses slot 0 wherever the ring is drawn.
public struct ActionsRingSession {
    public let spec: ActionsRingSpec
    public let geometry: ActionsRingGeometry
    public let startedAt: TimeInterval
    /// Where the ring is drawn: the press, moved in from the screen's edge if need be. Only for drawing: the choice is
    /// measured from the press point, never from here.
    public private(set) var centre: CGPoint
    /// Where the button went down. Slot choice measures travel from here.
    public let origin: CGPoint
    /// The slot under the pointer now, if any. Cleared by `interrupt()`.
    public private(set) var highlighted: Int?
    private let haptics: Bool
    private var lastTickAt: TimeInterval?
    private var interrupted = false

    /// `press` is where the button went down: slots are chosen from travel away from it. `centre` is where to draw the ring.
    public init(spec: ActionsRingSpec, press: CGPoint, visible: CGRect, startedAt: TimeInterval, haptics: Bool) {
        self.spec = spec
        self.geometry = ActionsRingGeometry(slotCount: spec.slots.count)
        self.startedAt = startedAt
        self.haptics = haptics
        self.origin = press
        self.centre = geometry.centre(press: press, visible: visible)
    }

    /// The pointer moved. The slot is chosen from the pointer's displacement from the press point (`origin`), so with the
    /// pointer still at the press nothing is highlighted, even when the ring has been drawn moved in from an edge. A change to another slot is a `highlight`; a change onto a bubble also ticks, unless haptics
    /// are off or the last tick was under `minimumGap` ago (that change highlights quietly). Moving within a slot, or
    /// within the dead zone, says nothing. A session that was interrupted says nothing at all.
    public mutating func move(to point: CGPoint, at time: TimeInterval) -> [ActionsRingEvent] {
        guard !interrupted else { return [] }
        let now = geometry.slot(dx: Double(point.x - origin.x), dy: Double(point.y - origin.y), previous: highlighted)
        guard now != highlighted else { return [] }
        highlighted = now
        var events: [ActionsRingEvent] = [.highlight(now)]
        if haptics, now != nil, lastTickAt.map({ time - $0 >= ActionsRingHaptics.minimumGap }) ?? true {
            lastTickAt = time
            events.append(.tick(waveform: ActionsRingHaptics.hoverWaveform))
        }
        return events
    }

    /// Something else took over (the button's device went away): the release that follows cancels.
    public mutating func interrupt() {
        interrupted = true
        highlighted = nil
    }

    /// The button came up: run the highlighted slot, unless it is empty, there is none, or the session was interrupted.
    public mutating func release() -> ActionsRingOutcome {
        guard !interrupted, let slot = highlighted, spec.slots.indices.contains(slot), spec.slots[slot].kind != .none else {
            return .cancelled
        }
        return .run(slot: slot, action: spec.slots[slot])
    }
}

/// The open ring as the engine holds it: which control opened it and on which device, so a second press, or another
/// control's release or interruption, leaves it alone.
public struct ActionsRingHold {
    public private(set) var session: ActionsRingSession?
    public private(set) var owner: Trigger?
    /// The device whose button opened the ring: its hover ticks play there.
    public private(set) var device: DeviceKind?

    public init() {}

    public var isOpen: Bool { session != nil }

    /// Opens the ring for `owner`. While one is open this does nothing and says false.
    public mutating func open(_ session: ActionsRingSession, owner: Trigger, device: DeviceKind?) -> Bool {
        guard self.session == nil else { return false }
        self.session = session
        self.owner = owner
        self.device = device
        return true
    }

    /// The pointer moved: what the open ring says about it (nothing when none is open).
    public mutating func move(to point: CGPoint, at time: TimeInterval) -> [ActionsRingEvent] {
        session?.move(to: point, at: time) ?? []
    }

    /// The owner's press was cut short (its device went away): the release that follows cancels. False for any other control.
    public mutating func interrupt(owner: Trigger) -> Bool {
        guard session != nil, self.owner == owner else { return false }
        session?.interrupt()
        return true
    }

    /// The owner came up: the ring closes and says what to run. Nil, and nothing changes, for any other control or none open.
    public mutating func release(owner: Trigger) -> ActionsRingOutcome? {
        guard var s = session, self.owner == owner else { return nil }
        let outcome = s.release()
        _ = close()
        return outcome
    }

    /// Closes the ring without running anything. False when none was open.
    public mutating func close() -> Bool {
        guard session != nil else { return false }
        session = nil
        owner = nil
        device = nil
        return true
    }
}
