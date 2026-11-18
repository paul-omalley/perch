import AppKit
import RemapperCore
import SwiftUI

// What the selection, input, list and progress components share: a colour for a `MaterialPaint`, the state a control is drawn in (hover,
// focus, press and disabled, gathered once), a button style that supplies that state to a control's drawing, and the focus ring.
//
// The controls here are all a SwiftUI `Button` underneath (a click, Space and Return all activate it, and a disabled one is skipped) whose
// style draws the whole control; the sliders, steppers, text fields and progress indicators are their own views. Accessibility is never
// the Button's: each control says what it is through the native control it stands in for (`accessibilityRepresentation`), or, where
// there is none, through `materialAccessibility`.

extension MaterialScheme {
    /// A role at an opacity as a SwiftUI colour.
    func color(_ paint: MaterialPaint) -> Color { color(paint.role).opacity(paint.opacity) }
}

/// Whether the focusable view that owns a control's keyboard focus has it. A control is a SwiftUI Button (which, with Full Keyboard Access on, is a Tab
/// stop of its own) inside a `.focusable()` view; the Button is made not focusable so there is ONE stop, which leaves `@Environment(\.isFocused)`, read
/// inside the Button's style, always false. The outer view's own focus is passed in through this value instead, and the chromes read both.
private struct MaterialFocusedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var materialFocused: Bool {
        get { self[MaterialFocusedKey.self] }
        set { self[MaterialFocusedKey.self] = newValue }
    }
}

/// For the in-process check only: told whenever a control's resolved focus (the thing its ring and focus layer are drawn from) changes. A picture of a
/// window that is never shown does not update, so the check asks the chrome itself whether a control with real keyboard focus decided it is focused.
private struct MaterialFocusReportKey: EnvironmentKey { static let defaultValue: (@Sendable (Bool) -> Void)? = nil }

extension EnvironmentValues {
    var materialFocusReport: (@Sendable (Bool) -> Void)? {
        get { self[MaterialFocusReportKey.self] }
        set { self[MaterialFocusReportKey.self] = newValue }
    }
}

/// What a control is going through right now, resolved once for its drawing.
struct MaterialControlState: Equatable {
    var interaction: MaterialInteraction
    var disabled: Bool

    var hovered: Bool { interaction == .hovered }
    var focused: Bool { interaction == .focused }
    var pressed: Bool { interaction == .pressed }
    /// The state layer's opacity (none while disabled).
    var layerOpacity: Double { disabled ? 0 : interaction.layerOpacity }
}

/// Draws a whole control from its state. The Button's own label is not drawn; `visual` is. It also makes the click area at least
/// `minimumHit` (40 by 40 on the Mac) and tracks the pointer, which a plain Button does not report.
struct MaterialStatefulButtonStyle<Visual: View>: ButtonStyle {
    var forced: MaterialForcedState?
    var minimumHit = CGSize(width: MaterialButtonMetrics.minimumHitTarget, height: MaterialButtonMetrics.minimumHitTarget)
    let visual: (MaterialControlState) -> Visual

    func makeBody(configuration: Configuration) -> some View {
        MaterialStatefulBody(configuration: configuration, forced: forced, minimumHit: minimumHit, visual: visual)
    }
}

private struct MaterialStatefulBody<Visual: View>: View {
    let configuration: ButtonStyleConfiguration
    let forced: MaterialForcedState?
    let minimumHit: CGSize
    let visual: (MaterialControlState) -> Visual

    @Environment(\.isFocused) private var isFocused
    @Environment(\.materialFocused) private var materialFocused
    @Environment(\.materialFocusReport) private var focusReport
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let pressed = forced?.pressed ?? (configuration.isPressed && enabled)
        let hovered = (forced?.hovered ?? hovering) && enabled
        let focused = (forced?.focused ?? (isFocused || materialFocused)) && enabled
        visual(MaterialControlState(interaction: .resolve(hovered: hovered, focused: focused, pressed: pressed), disabled: !enabled))
            .frame(minWidth: minimumHit.width, minHeight: minimumHit.height)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onChange(of: focused) { _, now in focusReport?(now) }
    }
}

/// The focus ring: 3 points of the focus colour, 2 outside the shape. `shape` is the control's outline already grown by `ringPad`, so a
/// rounded shape keeps its corners concentric with the control's.
struct MaterialFocusRing<S: InsettableShape>: View {
    let shape: S
    @Environment(\.material) private var material

    var body: some View {
        shape.strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
            .padding(-MaterialControlMetrics.ringPad)
            .allowsHitTesting(false)
    }
}

enum MaterialControlMetrics {
    /// How far the focus ring sticks out past a control: its offset and its thickness.
    static let ringPad = MaterialStateLayer.focusRingOffset + MaterialStateLayer.focusRingThickness
}

extension View {
    /// A Material spatial spring for a control's movement or morph, or nothing with Reduce Motion on (the state just changes).
    func materialSpatial<V: Equatable>(_ token: MaterialMotionToken = .fastSpatial, value: V, reduceMotion: Bool) -> some View {
        animation(reduceMotion ? nil : PerchMotion.animation(token), value: value)
    }

    /// A Material effects spring for a colour or an opacity.
    func materialEffects<V: Equatable>(_ token: MaterialMotionToken = .defaultEffects, value: V) -> some View {
        animation(PerchMotion.animation(token), value: value)
    }
}

// MARK: - Reduce Motion, readable and forceable

private struct MaterialReduceMotionOverrideKey: EnvironmentKey { static let defaultValue: Bool? = nil }

extension EnvironmentValues {
    /// Reduce Motion as a picture asks for it. SwiftUI's own `accessibilityReduceMotion` is read only, so a picture of the look with Reduce
    /// Motion on (`MaterialSnapshot`) sets this; nothing in the app does. nil means "what the system says".
    var materialReduceMotionOverride: Bool? {
        get { self[MaterialReduceMotionOverrideKey.self] }
        set { self[MaterialReduceMotionOverrideKey.self] = newValue }
    }
}

/// Whether the component should drop its bounce, morph and movement: the system's Reduce Motion setting, or the override a picture sets. Every
/// Material component reads this instead of `accessibilityReduceMotion`.
@propertyWrapper
struct MaterialReduceMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @Environment(\.materialReduceMotionOverride) private var forced

    var wrappedValue: Bool { forced ?? system }
}
