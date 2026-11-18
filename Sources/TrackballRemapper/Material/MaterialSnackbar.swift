import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive snackbar: a short message on the inverse surface with an optional action (an Undo, say) and an optional close button,
// at the bottom of the window. One shows at a time; the rest wait their turn (`SnackbarQueue` in RemapperCore, which holds the queue, the timing
// and the same-id rule). `MaterialSnackbarCenter` runs that queue against the real clock and `materialSnackbarHost` draws it.
//
// VoiceOver: when a snackbar appears it is ANNOUNCED (an accessibility announcement, `NSAccessibility.post` with `.announcementRequested`),
// which speaks it without moving keyboard focus or the VoiceOver cursor; it also says how long an Undo lasts. The snackbar itself is a group
// containing the message and real buttons for the action and Dismiss.
// Keyboard: a snackbar never takes focus; its buttons are reached with Tab when Full Keyboard Access is on, like any button. While the pointer is
// over it, its clock is stopped, so the Undo cannot vanish under the mouse.
// Reduce Motion: it fades, without sliding.
// No per-frame clock runs: the centre sleeps until the next time something has to happen.

/// Runs a `SnackbarQueue` against the real clock.
@MainActor
final class MaterialSnackbarCenter: ObservableObject {
    @Published private(set) var current: SnackbarQueue.Showing?
    private var queue: SnackbarQueue
    private var wake: Task<Void, Never>?

    /// Seconds on a monotonic clock. Replaced in checks.
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// How an announcement is made. Replaced in checks, which note what it was given.
    var announce: (String) -> Void = { text in
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
    /// What the last announcement said (for the checks).
    private(set) var lastAnnouncement: String?
    /// Whether a screen reader is running. Replaced in checks.
    var assistiveTechnologyRunning: () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }
    /// Told when a snackbar leaves, and why.
    var onOutcome: (SnackbarOutcome) -> Void = { _ in }

    init() { queue = SnackbarQueue() }

    /// Adds a message to the line (see `SnackbarQueue.enqueue`).
    func show(_ item: SnackbarItem) { mutate { $0.enqueue(item, now: $1) } }

    /// Shows a message now, over the one showing (see `SnackbarQueue.present`). A deletion's Undo uses this, as the toast it replaces did.
    func present(_ item: SnackbarItem) { mutate { $0.present(item, now: $1) } }

    func dismiss() { mutate { $0.dismissCurrent(now: $1) } }

    /// The action button was used: the snackbar goes, and its action runs.
    func performAction() {
        var handed: SnackbarAction?
        mutate { queue, now in
            let result = queue.performAction(now: now)
            handed = result.action
            return result.outcomes
        }
        handed?.handler()
    }

    private var hold = SnackbarHold()

    /// The pointer is on the snackbar, or keyboard focus is on one of its buttons: the clock stops while either is, and runs again when both let go.
    func setPointerInside(_ inside: Bool) { hold.setPointerInside(inside); applyHold() }
    func setFocusInside(_ inside: Bool) { hold.setFocusInside(inside); applyHold() }
    func pause() { setPointerInside(true) }
    func resume() { setPointerInside(false) }
    /// For the checks: does what the timer does when it wakes.
    func checkTimeouts() { mutate { $0.advance(to: $1) } }

    private func applyHold() {
        let held = hold.isHeld
        mutate { $0.setHeld(held, now: $1); return [] }
    }

    func removeAll() { mutate { $0.removeAll(now: $1) } }

    private func mutate(_ change: (inout SnackbarQueue, TimeInterval) -> [SnackbarOutcome]) {
        let before = queue.current?.serial
        queue.assistiveTechnology = assistiveTechnologyRunning()
        let outcomes = change(&queue, clock())
        current = queue.current
        // A different snackbar is on screen (or none): the old view went without its pointer or focus callbacks, so its hold must not outlive it.
        hold.showingChanged(from: before, to: queue.current?.serial)
        for outcome in outcomes { onOutcome(outcome) }
        if let showing = queue.current, showing.serial != before {
            let text = showing.item.announcement(assistiveTechnology: queue.assistiveTechnology)
            lastAnnouncement = text
            announce(text)
        }
        schedule()
    }

    /// Sleeps until the queue next has something to do (a timeout), then does it.
    private func schedule() {
        wake?.cancel()
        wake = nil
        guard let when = queue.nextWake else { return }
        let delay = max(0, when - clock())
        wake = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000) + 5_000_000)
            guard !Task.isCancelled else { return }
            self?.mutate { $0.advance(to: $1) }
        }
    }
}

/// The snackbar itself.
struct MaterialSnackbar: View {
    let message: String
    var systemImage: String?
    var action: SnackbarAction?
    var showsDismiss = false
    var onAction: () -> Void = {}
    var onDismiss: () -> Void = {}
    /// For pictures only: the action drawn in a state (see `MaterialForcedState`).
    var forcedActionState: MaterialForcedState?
    /// Told when keyboard focus arrives on, or leaves, the snackbar's buttons (the centre stops the clock while it is on one).
    var onFocusWithin: (Bool) -> Void = { _ in }

    init(message: String, systemImage: String? = nil, action: SnackbarAction? = nil, showsDismiss: Bool = false,
         forcedActionState: MaterialForcedState? = nil, onAction: @escaping () -> Void = {}, onDismiss: @escaping () -> Void = {},
         onFocusWithin: @escaping (Bool) -> Void = { _ in }) {
        self.message = message; self.systemImage = systemImage; self.action = action; self.showsDismiss = showsDismiss
        self.forcedActionState = forcedActionState; self.onAction = onAction; self.onDismiss = onDismiss; self.onFocusWithin = onFocusWithin
    }

    @State private var actionFocused = false
    @State private var dismissFocused = false

    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialSnackbarMetrics.corner.radius(forHeight: MaterialSnackbarMetrics.singleLineHeight), style: .circular)
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: MaterialSnackbarMetrics.iconSize - 4))
                    .foregroundStyle(material.color(MaterialSnackbarMetrics.icon))
                    .frame(width: MaterialSnackbarMetrics.iconSize, height: MaterialSnackbarMetrics.iconSize)
                    .accessibilityHidden(true)
            }
            Text(message)
                .font(interfaceFont.materialFont(MaterialSnackbarMetrics.messageRole))
                .foregroundStyle(material.color(MaterialSnackbarMetrics.message))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                MaterialSnackbarButton(title: action.title, forced: forcedActionState, action: onAction, focused: $actionFocused)
            }
            if showsDismiss {
                MaterialSnackbarDismiss(action: onDismiss, focused: $dismissFocused)
            }
        }
        .onChange(of: actionFocused || dismissFocused) { _, now in onFocusWithin(now) }
        .padding(.leading, MaterialSnackbarMetrics.horizontalSpace)
        .padding(.trailing, action == nil && !showsDismiss ? MaterialSnackbarMetrics.horizontalSpace : MaterialSnackbarMetrics.actionSideSpace)
        .padding(.vertical, 4)
        .frame(minHeight: MaterialSnackbarMetrics.singleLineHeight)
        .frame(maxWidth: MaterialSnackbarMetrics.maxWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background(shape.fill(material.color(MaterialSnackbarMetrics.container)))
        .overlay { if contrast == .increased { shape.strokeBorder(material.color(.outline), lineWidth: 1.5) } }
        .materialElevation(MaterialSnackbarMetrics.elevation)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message)
    }
}

/// The action: a text button in the snackbar's own colours.
private struct MaterialSnackbarButton: View {
    let title: String
    var forced: MaterialForcedState?
    let action: () -> Void
    @Binding var focused: Bool
    @FocusState private var focus: Bool

    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont

    var body: some View {
        Button(action: action) { Text(title) }
            .buttonStyle(MaterialStatefulButtonStyle(forced: forced) { state in
                Text(title)
                    .font(interfaceFont.materialFont(MaterialSnackbarMetrics.actionTextRole))
                    .foregroundStyle(material.color(MaterialSnackbarMetrics.actionRole(in: material)))
                    .padding(.horizontal, 12)
                    .frame(minHeight: MaterialButtonMetrics.minimumHitTarget)
                    .background(Capsule().fill(material.color(MaterialSnackbarMetrics.actionLayer)).opacity(state.layerOpacity))
                    // Perch's own: the focus ring is inverse-primary here, because the usual secondary ring is the colour of the page, not of this container.
                    .overlay { if state.focused { MaterialFocusRingInverse(shape: RoundedRectangle(cornerRadius: MaterialButtonMetrics.minimumHitTarget / 2 + MaterialControlMetrics.ringPad, style: .circular)) } }
                    .materialEffects(.fastEffects, value: state.interaction)
            })
            .materialKeyboardActivation(action: action, focus: $focus)
            .onChange(of: focus) { _, now in focused = now }
            .materialAccessibility(.button(label: title))
    }
}

private struct MaterialSnackbarDismiss: View {
    let action: () -> Void
    @Binding var focused: Bool
    @FocusState private var focus: Bool
    @Environment(\.material) private var material

    var body: some View {
        Button(action: action) { Image(systemName: "xmark") }
            .buttonStyle(MaterialStatefulButtonStyle { state in
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(material.color(MaterialSnackbarMetrics.icon))
                    .frame(width: MaterialButtonMetrics.minimumHitTarget, height: MaterialButtonMetrics.minimumHitTarget)
                    .background(Circle().fill(material.color(MaterialSnackbarMetrics.iconLayer)).opacity(state.layerOpacity))
                    .overlay { if state.focused { MaterialFocusRingInverse(shape: Circle()) } }
                    .materialEffects(.fastEffects, value: state.interaction)
            })
            .materialKeyboardActivation(action: action, focus: $focus)
            .onChange(of: focus) { _, now in focused = now }
            .materialAccessibility(.button(label: "Dismiss"))
    }
}

/// A focus ring in inverse-primary, for controls drawn on the inverse surface.
private struct MaterialFocusRingInverse<S: InsettableShape>: View {
    let shape: S
    @Environment(\.material) private var material

    var body: some View {
        shape.strokeBorder(material.color(.inversePrimary), lineWidth: MaterialStateLayer.focusRingThickness)
            .padding(-MaterialControlMetrics.ringPad)
            .allowsHitTesting(false)
    }
}

/// Draws the centre's snackbar at the bottom of the view it is applied to.
private struct MaterialSnackbarHost: ViewModifier {
    @ObservedObject var center: MaterialSnackbarCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let showing = center.current {
                    MaterialSnackbar(message: showing.item.message, systemImage: showing.item.systemImage, action: showing.item.action,
                                     showsDismiss: showing.item.showsDismiss, onAction: { center.performAction() }, onDismiss: { center.dismiss() },
                                     onFocusWithin: { center.setFocusInside($0) })
                        .padding(MaterialSnackbarMetrics.outerSpace)
                        .padding(.bottom, 4)
                        .onHover { center.setPointerInside($0) }
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .id(showing.serial)
                }
            }
            .animation(reduceMotion ? PerchMotion.reducedFade : PerchMotion.animation(.defaultSpatial), value: center.current?.serial)
    }
}

extension View {
    /// Draws the snackbars of `center` at the bottom of this view. Apply it to the content at the root of a window.
    func materialSnackbarHost(_ center: MaterialSnackbarCenter) -> some View { modifier(MaterialSnackbarHost(center: center)) }
}
