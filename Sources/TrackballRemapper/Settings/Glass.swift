import SwiftUI

/// Liquid Glass belongs to the layer of controls that floats above content, so it is used
/// sparingly: the system's own sidebar, inspector and toolbar, and the pins over the mouse.
/// The app targets macOS 26 and later, so there is no fallback path.
///
/// Material 3 Expressive has no glass: the shared helpers in Design.swift are solid surfaces now. This one container is kept
/// only because the pins over the mouse diagram (MouseDiagram.swift) still use it; it goes when the Buttons page is restyled.
///
/// Apple's guidance (Adopting Liquid Glass) followed here:
/// - prefer the system button styles over hand-built glass,
/// - keep custom backgrounds off split views, forms and toolbars,
/// - group neighbouring glass in one container so it blends and renders efficiently,
/// - use system colours for tint, and sparingly,
/// - give every icon-only control an accessibility label.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        if GlassPictures.off { content() } else { GlassEffectContainer(spacing: spacing) { content() } }
    }
}

/// For pictures only (`--material-snapshot-shell`): Liquid Glass needs the window server to draw, and in a window that is never on screen it draws
/// a white haze over the whole page, so the pictures leave it out (here and on the mouse diagram's pins). Never set in the app.
enum GlassPictures {
    nonisolated(unsafe) static var off = false
}
