import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive sheet: a raised container with a title and a Close button over a scrim, that holds a page's detail or a form. It replaces
// the native `.sheet` plus `presentationBackground(...)` Perch used before (the retired `perchSheetBackground`): the container, its corners, its elevation and its
// scrim are drawn here, so a sheet looks like the rest of the app and can also be a SIDE sheet (the inspector at compact and medium widths,
// `MaterialInspectorPresentation`) or a BOTTOM sheet. Sizes, corners and colours are in RemapperCore (MaterialOverlayControls.swift).
//
// Kinds: `.side` comes in from the trailing edge, full height (the container is surface container low, the two leading corners large); `.bottom`
// from the bottom edge with a drag handle (the top corners extra large); `.centred` is a raised panel in the middle, what a native sheet was, on
// the dialog container (all four corners extra large).
//
// Keyboard: focus is trapped like a dialog's, with one limit. Tab past the last control goes round to the Close button (an invisible guard sends it
// there), and the page behind takes no click while the sheet shows. Shift-Tab before the first control also goes to the Close button, not to the last
// control, because the sheet's content is arbitrary and does not say how many controls it has. Escape closes. A sheet has no default button.
// Focus starts on the Close button unless the content takes it first (`startsOnClose: false`), and goes back to where it was when the sheet closes.
// VoiceOver: a modal group named by its title, whose title is a heading; the page behind is hidden. Reduce Motion: it fades in without sliding.
//
// A page's form sheets are shown in a NATIVE sheet window with this as its content (`inNativeWindow`, used through `materialNativeSheet`): a native sheet
// is window-modal and needs no focus guards. The window then supplies the shape and the shadow, so the sheet fills it edge to edge and draws neither; the
// title, the Close button and Escape are the same. The settings shell (one SwiftUI root) uses the overlay above for the chosen control's side sheet, where
// the guards keep Tab and Shift-Tab inside it (checked with the real shell by `--material-a11y-check`).

struct MaterialSheet<Content: View>: View {
    let title: String
    var kind: MaterialSheetKind = .centred
    var onClose: () -> Void
    /// False when the content moves focus into itself (a form that focuses its first field): the sheet then leaves focus alone.
    var startsOnClose = true
    /// For pictures only: no focus is taken.
    var takesFocus = true
    /// True when a native sheet window is the container: no shape, shadow or edge of its own (see the note at the top).
    var inNativeWindow = false
    /// False when the caller keeps everything behind the sheet out of the window's key view loop itself (the settings shell disables its page while the side
    /// sheet shows): then the window's own Tab loop goes round the sheet, native controls included, and the guards are left out. The guards move only
    /// SwiftUI's focus, so they skip a native control inside the sheet (a form's pop-up button) and cannot stop Tab reaching a native control behind it
    /// (found by the shell check, Task 11 fix round 1).
    var trapsFocus = true
    @ViewBuilder let content: () -> Content

    private enum Slot: Hashable { case startGuard, close, endGuard }

    @FocusState private var focus: Slot?
    @State private var viewBox = MaterialViewBox()
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let corners = MaterialSheetMetrics.corners(kind: kind)
        let radius = { (c: MaterialCorner) in inNativeWindow ? 0 : c.radius(forHeight: 0) }
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: radius(corners.topLeading), bottomLeading: radius(corners.bottomLeading),
                                                              bottomTrailing: radius(corners.bottomTrailing), topTrailing: radius(corners.topTrailing)), style: .circular)
        VStack(alignment: .leading, spacing: 0) {
            guardView(.startGuard)
            if kind == .bottom {
                Capsule()
                    .fill(material.color(.onSurfaceVariant).opacity(MaterialSheetMetrics.handleOpacity))
                    .frame(width: MaterialSheetMetrics.handleWidth, height: MaterialSheetMetrics.handleHeight)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 8) {
                Text(title)
                    .font(interfaceFont.materialFont(MaterialSheetMetrics.titleRole))
                    .foregroundStyle(material.color(.onSurface))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                MaterialIconButton(systemImage: "xmark", label: "Close", style: .standard, size: .small, action: onClose)
                    .focused($focus, equals: .close)
            }
            .padding(.leading, MaterialSheetMetrics.padding)
            .padding(.trailing, 12)
            .frame(minHeight: MaterialSheetMetrics.headerHeight)
            content()
                .frame(maxWidth: .infinity, maxHeight: kind == .centred ? nil : .infinity, alignment: .topLeading)
            guardView(.endGuard)
        }
        .background(shape.fill(material.color(MaterialSheetMetrics.container(kind: kind))))
        .clipShape(shape)
        .overlay { if contrast == .increased && !inNativeWindow { shape.strokeBorder(material.color(PerchRoles.strongEdge), lineWidth: 1.5) } }
        .materialElevation(inNativeWindow ? 0 : MaterialSheetMetrics.elevation(kind: kind))
        .onKeyPress(.escape) { onClose(); return .handled }
        .onChange(of: focus) { _, slot in
            // Past either end of the sheet goes to the Close button, the one control the sheet knows it has.
            guard let slot, slot != .close else { return }
            let target = MaterialFocusTrap.redirect(from: slot == .startGuard ? .startGuard : .endGuard, elementCount: nil)
            if target != nil { DispatchQueue.main.async { focus = .close } }
        }
        .background(MaterialViewReader(box: viewBox).allowsHitTesting(false))
        .onAppear {
            guard takesFocus, startsOnClose else { return }
            if inNativeWindow {
                // A form that has a text field opens with the cursor in it (the key picker's search, the connection address, a name), as a native sheet does; the
                // first version always started on Close, so typing went nowhere and Return on a form whose Save was disabled pressed Close and lost the input
                // (review I4). A sheet with no text field (a list of choices) still starts on Close.
                focusFirstFieldOrClose(attempt: 0)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { if focus == nil { focus = .close } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    /// Puts the cursor in the sheet's first editable text field once SwiftUI has made it (a few tries, since the sheet's window and fields arrive a moment
    /// after `onAppear`); with none, Close takes focus.
    private func focusFirstFieldOrClose(attempt: Int) {
        func firstField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable, !field.isHidden { return field }
            for sub in view.subviews { if let found = firstField(in: sub) { return found } }
            return nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.1 : 0.06)) {
            if let window = viewBox.window, let content = window.contentView, let field = firstField(in: content) {
                if !(window.firstResponder is NSText) { window.makeFirstResponder(field) }
            } else if attempt < 4 {
                focusFirstFieldOrClose(attempt: attempt + 1)
            } else if focus == nil {
                focus = .close
            }
        }
    }

    /// The invisible stops that send Tab back to Close in an overlay sheet. Left out in a native window (`inNativeWindow`), where the window's own loop goes round
    /// (see `MaterialDialog.guardView`).
    @ViewBuilder private func guardView(_ slot: Slot) -> some View {
        if !inNativeWindow && trapsFocus {
            Color.clear.frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .focusable()
                .focusEffectDisabled()
                .focused($focus, equals: slot)
                .accessibilityHidden(true)
        }
    }
}

/// Places a sheet in the window by its kind and gives it its size.
private struct MaterialSheetPlacement<Content: View>: View {
    let title: String
    let kind: MaterialSheetKind
    let width: CGFloat?
    let startsOnClose: Bool
    var trapsFocus = true
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let w = MaterialSheetMetrics.width(kind: kind, requested: width, available: proxy.size.width)
            let sheet = MaterialSheet(title: title, kind: kind, onClose: close, startsOnClose: startsOnClose, trapsFocus: trapsFocus, content: content)
            switch kind {
            case .side:
                HStack(spacing: 0) { Spacer(minLength: 0); sheet.frame(width: w) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            case .bottom:
                VStack(spacing: 0) { Spacer(minLength: 0); sheet.frame(width: w, height: min(proxy.size.height * 0.6, 520)) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            case .centred:
                sheet.frame(width: w).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

extension View {
    /// Shows a sheet over this view while `isPresented`: a scrim (a click on it closes the sheet), the sheet by its kind, the page behind out of reach of the pointer and
    /// hidden from VoiceOver, Escape and the Close button closing it, and keyboard focus given back when it closes. Apply it to the content at the root
    /// of a window.
    func materialSheet<Content: View>(isPresented: Binding<Bool>, kind: MaterialSheetKind = .centred, title: String, width: CGFloat? = nil,
                                      startsOnClose: Bool = true, trapsFocus: Bool = true, @ViewBuilder content: @escaping () -> Content) -> some View {
        materialModal(isPresented: isPresented, dismissesOnScrimClick: true, transition: { reduceMotion in
            if reduceMotion { return .opacity }
            switch kind {
            case .side: return .move(edge: .trailing)
            case .bottom: return .move(edge: .bottom)
            case .centred: return .scale(scale: 0.92).combined(with: .opacity)
            }
        }) {
            MaterialSheetPlacement(title: title, kind: kind, width: width, startsOnClose: startsOnClose, trapsFocus: trapsFocus, close: { isPresented.wrappedValue = false }, content: content)
        }
    }
}
