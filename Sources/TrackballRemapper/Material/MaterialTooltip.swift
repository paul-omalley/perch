import AppKit
import RemapperCore
import SwiftUI

// The Material 3 plain tooltip: a small inverse-surface label with the body small type, under a control, after the pointer has rested on it for half
// a second. Sizes and colours are in RemapperCore (MaterialOverlayControls.swift). It is drawn in its own small window (see `MaterialPopupWindow`),
// which takes no focus and ignores the pointer, so it can never be clicked, never steals a key, and is not clipped by the window it is over.
//
// Pointer: it shows after `MaterialTooltipMetrics.showDelay` of hovering, and goes when the pointer leaves, when the control is pressed, or when the
// control goes away. It does not come back until the pointer has left and returned.
// VoiceOver and keyboard: the control keeps its own accessibility label, and the tooltip's text is added as its HINT, so it is spoken to anyone
// who cannot hover. The tooltip is not shown for keyboard focus (hover only): a keyboard user gets the hint from VoiceOver, and the buttons already
// name themselves. Say so if that is not enough.
// Reduce Motion: it appears with no animation at all.

/// The bubble. `width` is the width it is drawn at (including its padding); nil lets it take its text's own width (use `size` to find the width and height
/// to draw a text at, which holds it to the 200 point limit). The text wraps
/// at that width and the container is as tall as the wrapped text, so a long text is never outside it.
struct MaterialTooltipBubble: View {
    let text: String
    var width: CGFloat?

    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialTooltipMetrics.corner.radius(forHeight: MaterialTooltipMetrics.minHeight), style: .circular)
        Text(text)
            .font(interfaceFont.materialFont(MaterialTooltipMetrics.textRole))
            .foregroundStyle(material.color(MaterialTooltipMetrics.text))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, MaterialTooltipMetrics.horizontalPadding)
            .padding(.vertical, MaterialTooltipMetrics.verticalPadding)
            .frame(width: width, alignment: .leading)
            .frame(minHeight: MaterialTooltipMetrics.minHeight)
            .background(shape.fill(material.color(MaterialTooltipMetrics.container)))
            .accessibilityHidden(true)
    }

    /// The size a bubble for `text` needs, measured in the environment `root` builds: its text's own width when that is under the limit, else the limit
    /// and the height of the text wrapped to it.
    @MainActor
    static func size<Root: View>(_ text: String, root: (MaterialTooltipBubble) -> Root) -> CGSize {
        let limit = MaterialTooltipMetrics.maxWidth
        let huge = CGFloat.greatestFiniteMagnitude
        func fit(width: CGFloat?) -> CGSize {
            NSHostingController(rootView: root(MaterialTooltipBubble(text: text, width: width))).sizeThatFits(in: CGSize(width: width ?? huge, height: huge))      // `root` applies perchWindowRoot(scheme:)
        }
        let natural = fit(width: nil)
        if natural.width <= limit { return CGSize(width: ceil(natural.width), height: ceil(natural.height)) }
        let wrapped = fit(width: limit)
        return CGSize(width: limit, height: ceil(wrapped.height))
    }
}

private struct MaterialTooltipModifier: ViewModifier {
    let text: String

    @Environment(\.material) private var material
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var box = MaterialViewBox()
    @State private var window: MaterialPopupWindow?
    @State private var pending: Task<Void, Never>?
    @State private var hovering = false
    @State private var dismissed = false

    func body(content: Content) -> some View {
        content
            .background(MaterialViewReader(box: box).allowsHitTesting(false))
            .onHover { inside in
                hovering = inside
                if !inside { dismissed = false }
                update()
            }
            // A press on the control dismisses it (a simultaneous gesture, so the control still gets the click).
            .simultaneousGesture(TapGesture().onEnded { dismissed = true; update() })
            .accessibilityHint(text)
            .onDisappear { hovering = false; update() }
    }

    private func update() {
        let wanted = MaterialTooltipLogic.shouldShow(hovering: hovering, focused: false, dismissed: dismissed, hasText: !text.isEmpty)
        if !wanted {
            pending?.cancel(); pending = nil
            window?.close(); window = nil
            return
        }
        guard window == nil, pending == nil else { return }
        pending = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(MaterialTooltipMetrics.showDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            pending = nil
            show()
        }
    }

    private func show() {
        guard window == nil, let parent = box.window, let anchor = box.screenFrame else { return }
        let scheme = material, dark = colorScheme, increased = contrast, text = text
        func root(_ bubble: MaterialTooltipBubble) -> some View {
            bubble.environment(\.colorScheme, dark)
                .environment(\._colorSchemeContrast, increased == .increased ? .increased : .standard)
                .perchWindowRoot(scheme: scheme, fillsSurface: false)
        }
        let size = MaterialTooltipBubble.size(text, root: root)
        let content = AnyView(root(MaterialTooltipBubble(text: text, width: size.width)).frame(width: size.width, height: size.height))
        window = MaterialPopupWindow(content: content, size: size, anchor: anchor, parent: parent, takesKey: false, gap: MaterialTooltipMetrics.anchorGap) {
            window = nil
        }
    }
}

extension View {
    /// A Material plain tooltip with `text` on this view (see `MaterialTooltipModifier`).
    func materialTooltip(_ text: String) -> some View { modifier(MaterialTooltipModifier(text: text)) }
}
