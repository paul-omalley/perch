import SwiftUI

/// Liquid Glass belongs to the layer of controls that floats above content, so it is used
/// sparingly: the system's own sidebar, inspector and toolbar, and the pins over the mouse.
/// The app targets macOS 26 and later, so there is no fallback path.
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
        GlassEffectContainer(spacing: spacing) { content() }
    }
}
