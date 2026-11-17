import AppKit
import RemapperCore
import SwiftUI

/// How Perch moves: Material 3 Expressive springs. Which spring each motion uses is `PerchMotionTokens` in RemapperCore, and the
/// springs are the official Expressive motion tokens (`MaterialSpring`): spatial springs for movement and shape, which overshoot a
/// little and settle, and effects springs for colour and opacity, which never overshoot. Springs are the default because they can be
/// interrupted: a new value takes over from where the old one had got to, with the same velocity.
///
///     state     default spatial (stiffness 380, damping 0.8)   any change of state that moves: a tile lit, a group opened, a row moved
///     momentum  fast spatial (800, 0.6)                        only after a drag released with speed (the hand threw it)
///     morph     fast spatial (800, 0.6)                        a pressed surface changing shape and springing back
///     page      default spatial (380, 0.8)                     moving between pages
///     quick     fast effects (3800, 1.0)                       hover, and the release of a press's state layer
///     effects   default effects (1600, 1.0)                    any other colour or opacity change
///
/// With Reduce Motion on, `perchAnimation`, `perchTransition` and `perchWithAnimation` take every movement away (a change just
/// happens, or cross-fades), so nothing bounces and nothing morphs.
enum PerchMotion {
    static let state = animation(PerchMotionTokens.state)
    static let momentum = animation(PerchMotionTokens.momentum)
    static let quick = animation(PerchMotionTokens.quick)
    static let effects = animation(PerchMotionTokens.effects)
    static let page = animation(PerchMotionTokens.page)
    static let morph = animation(PerchMotionTokens.morph)
    /// What replaces any movement when Reduce Motion is on: a short cross-fade.
    static let reducedFade = Animation.easeOut(duration: PerchMotionTokens.reducedFadeSeconds)

    /// A Material spring as a SwiftUI animation: the same stiffness and damping, for a unit mass.
    static func animation(_ token: MaterialMotionToken) -> Animation {
        let spring = MaterialSpring.spring(token)
        return .spring(Spring(mass: 1, stiffness: spring.stiffness, damping: 2 * spring.dampingRatio * spring.stiffness.squareRoot()))
    }
}

private struct PerchAnimationModifier<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V

    func body(content: Content) -> some View {
        // With Reduce Motion on, nothing moves; a change just happens (opacity changes are cross-faded by the transitions below).
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

/// A transition that slides when it can and cross-fades when Reduce Motion is on.
private struct PerchTransitionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let motion: AnyTransition

    func body(content: Content) -> some View { content.transition(reduceMotion ? .opacity : motion) }
}

extension View {
    /// `.animation(_, value:)` that returns no animation when Reduce Motion is on.
    func perchAnimation<V: Equatable>(_ animation: Animation = PerchMotion.state, value: V) -> some View {
        modifier(PerchAnimationModifier(animation: animation, value: value))
    }

    /// A transition that becomes an opacity cross-fade when Reduce Motion is on.
    func perchTransition(_ transition: AnyTransition) -> some View { modifier(PerchTransitionModifier(motion: transition)) }

    /// The usual way for something to appear and go in a list or group: it fades and settles in from slightly smaller.
    func perchInsertRemove() -> some View {
        perchTransition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
    }
}

extension AnyTransition {
    /// A banner or toast arriving from an edge.
    static func perchEdge(_ edge: Edge) -> AnyTransition { .move(edge: edge).combined(with: .opacity) }
}

/// `withAnimation` that is skipped when Reduce Motion is on. For code paths that change state outside a view body (a button action).
@MainActor
func perchWithAnimation<T>(_ animation: Animation = PerchMotion.state, _ body: () throws -> T) rethrows -> T {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return try body() }
    return try withAnimation(animation, body)
}

// MARK: - Page transitions

private struct PerchPageWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 800 }

extension EnvironmentValues {
    /// The width of the content pane, so a page that slides knows how far to go.
    var perchPageWidth: CGFloat {
        get { self[PerchPageWidthKey.self] }
        set { self[PerchPageWidthKey.self] = newValue }
    }
}

/// One end of a page slide. Going forward the new page comes in from the trailing edge while the old one drifts a little toward the leading
/// edge and fades. Going back is the same path run the other way: the page being left goes out to the trailing edge, and the one before it
/// comes back from the leading side. It reads the direction while it runs (the page that is leaving was drawn before the move was decided).
private struct PageSlide: ViewModifier {
    enum Role { case arriving, leaving }
    let role: Role
    let displaced: Bool
    let direction: NavDirection
    @Environment(\.perchPageWidth) private var width

    func body(content: Content) -> some View {
        let forward = direction.forward
        let drift = width * CGFloat(PerchMotionTokens.pageParallax)
        var x: CGFloat = 0
        var opacity = 1.0
        if displaced {
            switch (role, forward) {
            case (.arriving, true): x = width
            case (.leaving, true): x = -drift; opacity = 0
            case (.arriving, false): x = -drift; opacity = 0
            case (.leaving, false): x = width
            }
        }
        return content.offset(x: x).opacity(opacity)
    }
}

extension AnyTransition {
    /// The slide between pages, which becomes a cross-fade when Reduce Motion is on (use `perchTransition` semantics: pass `reduceMotion`).
    static func perchPage(_ direction: NavDirection, reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .modifier(active: PageSlide(role: .arriving, displaced: true, direction: direction),
                                 identity: PageSlide(role: .arriving, displaced: false, direction: direction)),
            removal: .modifier(active: PageSlide(role: .leaving, displaced: true, direction: direction),
                               identity: PageSlide(role: .leaving, displaced: false, direction: direction)))
    }
}
