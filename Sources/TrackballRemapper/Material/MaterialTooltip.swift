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

/// The bubble.
struct MaterialTooltipBubble: View {
    let text: String

    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialTooltipMetrics.corner.radius(forHeight: MaterialTooltipMetrics.minHeight), style: .circular)
        Text(text)
            .font(interfaceFont.materialFont(MaterialTooltipMetrics.textRole))
            .foregroundStyle(material.color(MaterialTooltipMetrics.text))
            .multilineTextAlignment(.leading)
            .padding(.horizontal, MaterialTooltipMetrics.horizontalPadding)
            .padding(.vertical, MaterialTooltipMetrics.verticalPadding)
            .frame(minHeight: MaterialTooltipMetrics.minHeight)
            .frame(maxWidth: MaterialTooltipMetrics.maxWidth)
            .fixedSize(horizontal: false, vertical: true)
            .background(shape.fill(material.color(MaterialTooltipMetrics.container)))
            .accessibilityHidden(true)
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
        let content = AnyView(MaterialTooltipBubble(text: text)
            .environment(\.colorScheme, dark)
            .environment(\._colorSchemeContrast, increased == .increased ? .increased : .standard)
            .perchWindowRoot(scheme: scheme, fillsSurface: false))
        let size = NSHostingView(rootView: content.fixedSize()).fittingSize      // `content` has perchWindowRoot(scheme:) on it
        window = MaterialPopupWindow(content: content, size: size, anchor: anchor, parent: parent, takesKey: false, gap: MaterialTooltipMetrics.anchorGap) {
            window = nil
        }
    }
}

extension View {
    /// A Material plain tooltip with `text` on this view (see `MaterialTooltipModifier`).
    func materialTooltip(_ text: String) -> some View { modifier(MaterialTooltipModifier(text: text)) }
}
