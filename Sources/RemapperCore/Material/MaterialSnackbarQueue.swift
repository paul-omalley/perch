import CoreGraphics
import Foundation

// The Material 3 snackbar's queue and timing as pure logic: one snackbar shows at a time, the rest wait in order, a message with the same id
// as one already queued takes its place, each one times out, an action dismisses it, and the clock can be paused while the pointer is on
// it. The drawing is in Sources/TrackballRemapper/Material/MaterialSnackbar.swift.
//
// Sources (read 2026-11-18):
//   - Compose Material3, github.com/androidx/androidx at androidx-main c623b7e (2026-11-18),
//     compose/material3/material3/src/commonMain/kotlin/androidx/compose/material3/SnackbarHost.kt: SnackbarHostState shows one snackbar
//     at a time and the others wait their turn in order (a mutex); the durations are Short 4000 ms, Long 10000 ms and Indefinite (until
//     dismissed or its action is used); a snackbar with an action defaults to Indefinite, one without to Short; the result is "action
//     performed" or "dismissed".
//   - Material Web design tokens, github.com/material-components/material-web (main c6e9a66),
//     tokens/versions/latest/sass/_md-comp-snackbar.scss: the container sizes and colours (see MaterialSnackbarMetrics).
//
// Perch's own calls (each is recorded in the task report): a message with the same id replaces the waiting or showing one (the toast that
// is there now does the same, "a newer toast replaces this one"); `present` interrupts the one showing and keeps the waiting ones, which is
// that same toast behaviour for a deletion's Undo; the clock stops while the pointer or keyboard focus is on the snackbar; and with a
// screen reader running a snackbar stays at least twice as long and never under 10 seconds (Compose asks the system for a longer
// timeout; macOS has no such call, so Perch scales it).
// SnackbarQueueTests checks all of it with a fake clock.

/// How long a snackbar stays.
public enum SnackbarDuration: Equatable, Sendable {
    case short, long, indefinite
    /// An exact time in seconds (Perch's toast lengths: 2.5 s, 6 s, and 10 s for an Undo).
    case seconds(Double)

    public static let shortSeconds = 4.0
    public static let longSeconds = 10.0
    /// The least a snackbar stays when a screen reader is running.
    public static let assistiveMinimumSeconds = 10.0

    /// How long this duration lasts, or nil when it never times out. With assistive technology it is doubled, and never under ten seconds.
    public func timeout(assistiveTechnology: Bool) -> TimeInterval? {
        let base: Double
        switch self {
        case .indefinite: return nil
        case .short: base = Self.shortSeconds
        case .long: base = Self.longSeconds
        case .seconds(let s): base = s.isFinite ? max(0, s) : Self.longSeconds
        }
        return assistiveTechnology ? max(base * 2, Self.assistiveMinimumSeconds) : base
    }

    /// Compose's default: a snackbar with an action stays until it is dealt with, one without is short.
    public static func standard(hasAction: Bool) -> SnackbarDuration { hasAction ? .indefinite : .short }
}

/// The button on a snackbar. `isUndo` marks the Undo that follows a deletion; the queue hands the action back when it is used, and the
/// caller runs `handler` (so an Undo hook survives the queue untouched).
public struct SnackbarAction: Sendable {
    public let title: String
    public let isUndo: Bool
    public let handler: @Sendable () -> Void

    public init(title: String, isUndo: Bool = false, handler: @escaping @Sendable () -> Void) {
        self.title = title; self.isUndo = isUndo; self.handler = handler
    }

    /// Whether an action called `title` is an Undo and earns the Undo tap. Decided by the title, as Perch's toast always did, so a toast offered with
    /// `show(actionTitle: "Undo")` (a restored backup, a sync) counts the same as one offered with `offerUndo`.
    public static func isUndoTitle(_ title: String?) -> Bool { title == "Undo" }

    /// An Undo action.
    public static func undo(_ handler: @escaping @Sendable () -> Void) -> SnackbarAction { SnackbarAction(title: "Undo", isUndo: true, handler: handler) }
}

/// One message for the queue.
public struct SnackbarItem: Identifiable, Sendable {
    /// Messages with the same id replace each other.
    public let id: String
    public var message: String
    public var systemImage: String?
    public var action: SnackbarAction?
    public var duration: SnackbarDuration
    /// Whether a close button shows (Compose's dismiss action).
    public var showsDismiss: Bool

    public init(id: String, message: String, systemImage: String? = nil, action: SnackbarAction? = nil, duration: SnackbarDuration? = nil,
                showsDismiss: Bool = false) {
        self.id = id; self.message = message; self.systemImage = systemImage; self.action = action
        self.duration = duration ?? .standard(hasAction: action != nil); self.showsDismiss = showsDismiss
    }

    /// What VoiceOver is told when it appears (the existing toast says the same, with how long an Undo lasts).
    public func announcement(assistiveTechnology: Bool) -> String {
        guard let action else { return message }
        guard let seconds = duration.timeout(assistiveTechnology: assistiveTechnology) else { return "\(message). \(action.title) is available." }
        return "\(message). \(action.title) is available for \(Int(seconds.rounded())) seconds."
    }
}

/// Why a snackbar left.
public enum SnackbarDismissal: Equatable, Sendable {
    case timeout, action, dismissed, replaced, cleared
}

/// A snackbar that has left.
public struct SnackbarOutcome: Equatable, Sendable {
    public let id: String
    public let reason: SnackbarDismissal
    public init(id: String, reason: SnackbarDismissal) { self.id = id; self.reason = reason }
}

/// The queue. Time is whatever monotonic clock the caller has, in seconds; the queue never reads a clock itself, so a test can drive it.
/// `advance` and every mutating call take `now`.
public struct SnackbarQueue: Sendable {
    /// The one on screen.
    public struct Showing: Sendable {
        public var item: SnackbarItem
        /// The number of this showing, so a view can tell a replacement from a redraw.
        public let serial: Int
        public let shownAt: TimeInterval
        /// When it leaves, or nil when it never times out. Moved later while paused.
        public var deadline: TimeInterval?
        /// When the clock was stopped, if it is.
        public var pausedAt: TimeInterval?
    }

    public private(set) var current: Showing?
    public private(set) var waiting: [SnackbarItem] = []
    /// Whether a screen reader is running (see `SnackbarDuration.timeout`).
    public var assistiveTechnology: Bool
    private var nextSerial = 1

    public init(assistiveTechnology: Bool = false) { self.assistiveTechnology = assistiveTechnology }

    public var isEmpty: Bool { current == nil && waiting.isEmpty }

    /// The time something next has to happen (the showing one times out), or nil when nothing will without a call.
    public var nextWake: TimeInterval? {
        guard let current, current.pausedAt == nil else { return nil }
        return current.deadline
    }

    /// Adds a message to the end of the line. When nothing is showing it shows at once. A message with the id of the one showing replaces
    /// it on the spot (its clock starts again); one with the id of a waiting message takes that message's place in line.
    @discardableResult
    public mutating func enqueue(_ item: SnackbarItem, now: TimeInterval) -> [SnackbarOutcome] {
        var out = advance(to: now)
        if let current, current.item.id == item.id {
            out.append(SnackbarOutcome(id: current.item.id, reason: .replaced))
            show(item, now: now)
            return out
        }
        if let i = waiting.firstIndex(where: { $0.id == item.id }) {
            waiting[i] = item
            return out
        }
        if current == nil { show(item, now: now) } else { waiting.append(item) }
        return out
    }

    /// Shows a message now, over the one showing (which leaves as replaced) and ahead of the waiting ones, which keep their order. A waiting
    /// message with the same id is dropped (it is this one).
    @discardableResult
    public mutating func present(_ item: SnackbarItem, now: TimeInterval) -> [SnackbarOutcome] {
        var out = advance(to: now)
        waiting.removeAll { $0.id == item.id }
        if let current { out.append(SnackbarOutcome(id: current.item.id, reason: .replaced)) }
        show(item, now: now)
        return out
    }

    /// Moves the clock on: a showing snackbar whose time is up leaves, and the next one shows, and so on while times are up.
    @discardableResult
    public mutating func advance(to now: TimeInterval) -> [SnackbarOutcome] {
        var out: [SnackbarOutcome] = []
        // A snackbar that was waiting starts its time when it shows (now), so a late call never uses up a message that nobody saw.
        while let shown = current, shown.pausedAt == nil, let deadline = shown.deadline, now >= deadline {
            out.append(SnackbarOutcome(id: shown.item.id, reason: .timeout))
            current = nil
            if !waiting.isEmpty { show(waiting.removeFirst(), now: now) }
        }
        return out
    }

    /// The person closed the snackbar (its close button, or Escape).
    @discardableResult
    public mutating func dismissCurrent(now: TimeInterval) -> [SnackbarOutcome] {
        var out = advance(to: now)
        guard let shown = current else { return out }
        out.append(SnackbarOutcome(id: shown.item.id, reason: .dismissed))
        current = nil
        if !waiting.isEmpty { show(waiting.removeFirst(), now: now) }
        return out
    }

    /// The action button was used: the snackbar leaves and its action is handed back for the caller to run (nil, and nothing changes, when
    /// the one showing has no action).
    public mutating func performAction(now: TimeInterval) -> (action: SnackbarAction?, outcomes: [SnackbarOutcome]) {
        var out = advance(to: now)
        guard let shown = current, let action = shown.item.action else { return (nil, out) }
        out.append(SnackbarOutcome(id: shown.item.id, reason: .action))
        current = nil
        if !waiting.isEmpty { show(waiting.removeFirst(), now: now) }
        return (action, out)
    }

    /// Removes a message wherever it is (showing or waiting).
    @discardableResult
    public mutating func remove(id: String, now: TimeInterval) -> [SnackbarOutcome] {
        var out = advance(to: now)
        waiting.removeAll { $0.id == id }
        if let shown = current, shown.item.id == id {
            out.append(SnackbarOutcome(id: id, reason: .cleared))
            current = nil
            if !waiting.isEmpty { show(waiting.removeFirst(), now: now) }
        }
        return out
    }

    /// Empties the queue.
    @discardableResult
    public mutating func removeAll(now: TimeInterval) -> [SnackbarOutcome] {
        var out = advance(to: now)
        if let shown = current { out.append(SnackbarOutcome(id: shown.item.id, reason: .cleared)) }
        current = nil
        waiting.removeAll()
        return out
    }

    /// Stops the clock (the pointer or keyboard focus is on the snackbar).
    public mutating func pause(now: TimeInterval) {
        _ = advance(to: now)
        guard var shown = current, shown.pausedAt == nil else { return }
        shown.pausedAt = now
        current = shown
    }

    /// Starts the clock again, from the time left when it stopped.
    public mutating func resume(now: TimeInterval) {
        guard var shown = current, let stopped = shown.pausedAt else { return }
        if let deadline = shown.deadline { shown.deadline = deadline + max(0, now - stopped) }
        shown.pausedAt = nil
        current = shown
    }

    private mutating func show(_ item: SnackbarItem, now: TimeInterval) {
        let deadline = item.duration.timeout(assistiveTechnology: assistiveTechnology).map { now + $0 }
        current = Showing(item: item, serial: nextSerial, shownAt: now, deadline: deadline, pausedAt: nil)
        nextSerial += 1
    }
}

/// Why a snackbar's clock is stopped: the pointer is on it, or keyboard focus is on one of its buttons. Either one holds it; it runs again when both let go
/// (so a keyboard user tabbing to Undo cannot have it vanish, WCAG 2.2.1, and moving the mouse away does not start the clock while focus is still there).
public struct SnackbarHold: Equatable, Sendable {
    public private(set) var pointerInside = false
    public private(set) var focusInside = false
    public init() {}

    public var isHeld: Bool { pointerInside || focusInside }

    public mutating func setPointerInside(_ inside: Bool) { pointerInside = inside }
    public mutating func setFocusInside(_ inside: Bool) { focusInside = inside }
    public mutating func reset() { pointerInside = false; focusInside = false }

    /// Call after every change to the queue with the serial of the snackbar that was showing before it and the one showing after. When they differ
    /// (a queued snackbar took over, a same-id message or `present` replaced it, it left, or the queue went from empty to one) the old view is gone
    /// without telling anyone that the pointer or focus left it, so what it was holding must not carry over: the hold starts clear.
    public mutating func showingChanged(from before: Int?, to after: Int?) {
        if before != after { reset() }
    }
}

public extension SnackbarQueue {
    /// Stops the clock while `held` and starts it again when it is not (the same as `pause` and `resume`, but safe to call with the same answer twice).
    mutating func setHeld(_ held: Bool, now: TimeInterval) {
        if held { pause(now: now) } else { resume(now: now) }
    }
}

public enum MaterialSnackbarMetrics {
    public static let singleLineHeight: CGFloat = 48
    public static let twoLineHeight: CGFloat = 68
    public static let iconSize: CGFloat = 24
    public static let corner: MaterialCorner = .extraSmall
    /// Level 3.
    public static let elevation: CGFloat = 6
    public static let maxWidth: CGFloat = 600
    /// Compose's spacing: 16 at the start, 8 beside the action, 12 around the snackbar.
    public static let horizontalSpace: CGFloat = 16
    public static let actionSideSpace: CGFloat = 8
    public static let outerSpace: CGFloat = 12
    public static let messageRole: MaterialTypeRole = .bodyMedium
    public static let actionTextRole: MaterialTypeRole = .labelLarge

    public static let container: MaterialRole = .inverseSurface
    public static let message: MaterialRole = .inverseOnSurface
    public static let icon: MaterialRole = .inverseOnSurface
    public static let action: MaterialRole = .inversePrimary
    /// The state layer over the container for the action, at `MaterialInteraction.layerOpacity` (inverse primary).
    public static let actionLayer: MaterialRole = .inversePrimary
    public static let iconLayer: MaterialRole = .inverseOnSurface

    /// The action's label role in a scheme: Material's inverse-primary wherever it holds 4.5 : 1 on the container under every state layer, and
    /// inverse-on-surface where it does not (the official pairing falls to about 4.4 : 1 under a hover, focus or press layer in the standard dark
    /// schemes, where the container is light and the layer darkens it). Perch's own, the same approach as the text field's error colour.
    public static func actionRole(in scheme: MaterialScheme) -> MaterialRole {
        let layers = [0, MaterialStateLayer.hover, MaterialStateLayer.focus, MaterialStateLayer.pressed]
        let holds = layers.allSatisfy { layer in
            let base = layer == 0 ? scheme[container] : MaterialStateLayer.layered(scheme[actionLayer], over: scheme[container], opacity: layer)
            return Contrast.ratio(scheme[action], on: base) >= Contrast.minimumText
        }
        return holds ? action : message
    }
}
