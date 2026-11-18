import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive dialog: a raised container (surface container high, extra large corners) with an optional icon, a headline, a message
// and one or two text buttons at the bottom trailing edge, over a scrim. Sizes and colours are in RemapperCore (MaterialOverlayControls.swift).
//
// Keyboard: focus is TRAPPED in the dialog. It opens with focus on the default button (Confirm, or Cancel when the dialog is destructive); Tab and
// Shift-Tab go round the buttons and never reach the page behind it (two invisible guards at the ends send focus back in, and the page takes
// no click while the dialog shows). Escape cancels (it presses Cancel; a dialog with only one button, Escape presses that); Return presses the
// DEFAULT button whatever has focus; Space presses the focused one. When the dialog closes, keyboard focus goes back to what had it before.
// VoiceOver: the dialog is a modal group named by its title, with the title as a heading, the message, and the two buttons; the page behind is hidden.
// Reduce Motion: the dialog fades in without scaling.
//
// Two ways of showing it (Task 10). `.materialDialog` is the in-window overlay above. A dialog in Perch's settings window is shown instead in a NATIVE
// window that has the dialog as its content (`inNativeWindow`): a SwiftUI `.sheet` (`materialNativeDialog`) for a question a page asks, or a small panel
// run modally (`MaterialAlert`) for the questions that are asked from code that has no view. A native window is window-modal (or app-modal), so the
// sidebar, toolbar and every other control of the window really are out of reach, VoiceOver is held inside it, and focus goes back where it was when it
// closes; none of that is true of an overlay inside one pane of a split-view window. The window supplies the shape and the shadow then, so the
// dialog fills it edge to edge and draws neither.

/// Sizes a dialog the way Material says (as wide as its content wants, between 280 and 560, never wider than the room) AND measures its height at that width.
/// A frame with a minimum and maximum width, then `fixedSize`, does not do the second part: asked for its ideal size (which is what a native sheet window does
/// to find its own size) it measures the text on one line, then clamps the width, and the wrapped text spills out of the height it measured. Found by drawing
/// a dialog with a long title in a native-window stand-in (Task 10).
private struct MaterialDialogWidthLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let natural = content.sizeThatFits(.unspecified).width
        // Never under the minimum width, whatever is proposed: a window asks for the content's MINIMUM size with a proposal of zero, and a dialog squeezed to
        // zero wide wraps every word onto its own line (a 11 thousand point tall panel; found by the long-message check).
        let width = max(MaterialDialogMetrics.minWidth, MaterialDialogMetrics.width(content: natural, available: proposal.width ?? .infinity))
        return CGSize(width: width, height: content.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private struct MaterialDialogWidth: ViewModifier {
    func body(content: Content) -> some View { MaterialDialogWidthLayout { content } }
}

/// A message that is longer than the screen allows: a scroll view with its bar showing, a Tab stop, and the keys that move it (Up, Down, Page Up, Page Down, Home,
/// End), written out here because a focusable SwiftUI scroll view does not scroll on its own keys (found by sending them in the check).
private struct MaterialDialogScrollingMessage<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var position = ScrollPosition(edge: .top)
    @State private var metrics = (offset: CGFloat(0), viewport: CGFloat(0), content: CGFloat(0))

    var body: some View {
        ScrollView { content() }
            .scrollPosition($position)
            .scrollIndicators(.visible)
            .onScrollGeometryChange(for: ScrollMetrics.self, of: { ScrollMetrics(offset: $0.contentOffset.y, viewport: $0.containerSize.height, content: $0.contentSize.height) }) { _, new in
                metrics = (new.offset, new.viewport, new.content)
            }
            .focusable()
            .onKeyPress(keys: [.downArrow, .upArrow, .pageDown, .pageUp, .home, .end], phases: .down) { press in
                let key: MaterialDialogScroll.Key
                switch press.key {
                case .downArrow: key = .down
                case .upArrow: key = .up
                case .pageDown: key = .pageDown
                case .pageUp: key = .pageUp
                case .home: key = .home
                default: key = .end
                }
                position.scrollTo(y: MaterialDialogScroll.target(key, offset: metrics.offset, viewport: metrics.viewport, content: metrics.content))
                return .handled
            }
            .accessibilityLabel("Message")
    }

    private struct ScrollMetrics: Equatable { let offset: CGFloat, viewport: CGFloat, content: CGFloat }
}

struct MaterialDialogAction {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void = {}) { self.title = title; self.action = action }
}

struct MaterialDialog: View {
    let title: String
    var message: String?
    var systemImage: String?
    let confirm: MaterialDialogAction
    var dismiss: MaterialDialogAction?
    var isDestructive = false
    /// Called after either button has run (the presenter closes the dialog here).
    var onFinish: (() -> Void)?
    /// For pictures only: the button drawn as focused (see `MaterialForcedState`).
    var forcedFocus: MaterialDialogButton?
    /// For pictures only: false takes no focus on appearing.
    var takesFocus = true
    /// Something between the message and the buttons: a text field for a name or a time (`MaterialAlert`). It does not take focus here; the presenter says
    /// which control starts focused.
    var accessory: AnyView?
    /// True when a native SHEET window supplies the container: no shape, no shadow, no Increase Contrast edge of its own. (A panel that holds only the dialog,
    /// `MaterialAlert`, draws its own shape and shadow, so it leaves this false.)
    var inNativeWindow = false
    /// Whether the dialog keeps Tab inside itself with invisible guard stops. Right for the overlay, where a page behind shares the key loop; WRONG in a window
    /// that holds only the dialog (a native sheet or the alert panel), where the window's own loop goes round (the text field, Cancel, confirm) and the guards
    /// sent Tab the wrong way at the ends. Apart from `inNativeWindow` on purpose: the panel wants its own chrome and no guards.
    var trapsFocus = true
    /// With an accessory, whether the buttons are the focus on appearing (false leaves focus on the accessory, which asked for it).
    var startsOnButtons = true

    init(title: String, message: String? = nil, systemImage: String? = nil, confirm: MaterialDialogAction, dismiss: MaterialDialogAction? = nil,
         isDestructive: Bool = false, onFinish: (() -> Void)? = nil, forcedFocus: MaterialDialogButton? = nil, takesFocus: Bool = true,
         accessory: AnyView? = nil, inNativeWindow: Bool = false, startsOnButtons: Bool = true, trapsFocus: Bool = true) {
        self.title = title; self.message = message; self.systemImage = systemImage; self.confirm = confirm; self.dismiss = dismiss
        self.isDestructive = isDestructive; self.onFinish = onFinish; self.forcedFocus = forcedFocus; self.takesFocus = takesFocus
        self.accessory = accessory; self.inNativeWindow = inNativeWindow; self.startsOnButtons = startsOnButtons; self.trapsFocus = trapsFocus
    }

    private enum Slot: Hashable { case startGuard, dismiss, confirm, endGuard }

    @FocusState private var focus: Slot?
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @Environment(\.colorSchemeContrast) private var contrast

    private var hasDismiss: Bool { dismiss != nil }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: inNativeWindow ? 0 : MaterialDialogMetrics.corner.radius(forHeight: 0), style: .circular)
        VStack(alignment: .leading, spacing: 0) {
            // The guards: invisible stops before and after the buttons, so Tab and Shift-Tab go round inside the dialog.
            guardView(.startGuard)
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: MaterialDialogMetrics.iconSize))
                    .foregroundStyle(material.color(MaterialDialogMetrics.icon))
                    .frame(width: MaterialDialogMetrics.iconSize, height: MaterialDialogMetrics.iconSize)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, MaterialDialogMetrics.iconBottomSpace)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(interfaceFont.materialFont(MaterialDialogMetrics.titleRole))
                .foregroundStyle(material.color(MaterialDialogMetrics.title))
                .multilineTextAlignment(systemImage == nil ? .leading : .center)
                .frame(maxWidth: .infinity, alignment: systemImage == nil ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, MaterialDialogMetrics.titleBottomSpace)
                .accessibilityAddTraits(.isHeader)
            if let message {
                messageView(message)
                    .padding(.bottom, accessory == nil ? MaterialDialogMetrics.bodyBottomSpace : 16)
            }
            if let accessory {
                accessory
                    .padding(.bottom, MaterialDialogMetrics.bodyBottomSpace)
            }
            HStack(spacing: MaterialDialogMetrics.actionSpace) {
                Spacer(minLength: 0)
                if let dismiss {
                    MaterialButton(title: dismiss.title, style: .text, forcedState: forcedState(.dismiss), activatesOnReturn: false) { finish(.dismiss) }
                        .focused($focus, equals: .dismiss)
                }
                MaterialButton(title: confirm.title, style: .text, isDestructive: isDestructive, forcedState: forcedState(.confirm), activatesOnReturn: false) { finish(.confirm) }
                    .focused($focus, equals: .confirm)
            }
            guardView(.endGuard)
        }
        .padding(MaterialDialogMetrics.padding)
        .modifier(MaterialDialogWidth())
        .background(shape.fill(material.color(MaterialDialogMetrics.container)))
        .overlay { if contrast == .increased && !inNativeWindow { shape.strokeBorder(material.color(MaterialDialogMetrics.strongEdge), lineWidth: 1.5) } }
        .materialElevation(inNativeWindow ? 0 : MaterialDialogMetrics.elevation)
        .onKeyPress(keys: [.escape, .return], phases: .down) { press in
            let key: MaterialDialogLogic.Key = press.key == .escape ? .escape : .return
            guard case .press(let button) = MaterialDialogLogic.outcome(for: key, focused: focusedButton, isDestructive: isDestructive, hasDismiss: hasDismiss) else { return .ignored }
            finish(button)
            return .handled
        }
        .onChange(of: focus) { _, slot in
            // Focus that reaches a guard is sent back in: past the end to the first button, before the start to the last.
            guard let slot, let redirected = redirect(slot) else { return }
            DispatchQueue.main.async { focus = redirected }
        }
        .onAppear {
            guard forcedFocus == nil, takesFocus, startsOnButtons else { return }
            // A moment later, so the dialog is in its window before it asks for focus; asked again a few times, since the page it covers can be
            // taking focus back at the same moment (it does when a dialog is opened right after another closed).
            let wanted: Slot = MaterialDialogLogic.defaultButton(isDestructive: isDestructive, hasDismiss: hasDismiss) == .confirm ? .confirm : .dismiss
            for delay in [0.03, 0.12, 0.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { if focus == nil || (focus != wanted && delay < 0.2) { focus = wanted } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    /// The message: plain text, or inside a scroll view when it is long (`MaterialDialogMetrics.scrollsMessage`), so a dialog that lists what it will change
    /// stays smaller than the window and its buttons are never pushed off the bottom.
    @ViewBuilder private func messageView(_ message: String) -> some View {
        let text = Text(message)
            .font(interfaceFont.materialFont(MaterialDialogMetrics.messageRole))
            .foregroundStyle(material.color(MaterialDialogMetrics.message))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 800
        if MaterialDialogMetrics.scrollsMessage(message, screenHeight: screenHeight) {
            // Only a message longer than 60 percent of the screen scrolls. It then shows its scroll bar and is a Tab stop, so the keyboard can read the rest
            // (arrow keys and Page Down scroll a focused scroll view).
            MaterialDialogScrollingMessage { text }
                .frame(height: MaterialDialogMetrics.maxMessageHeight(screenHeight: screenHeight))
        } else {
            text
        }
    }

    private var focusedButton: MaterialDialogButton? {
        switch focus {
        case .dismiss: return .dismiss
        case .confirm: return .confirm
        default: return nil
        }
    }

    private func forcedState(_ button: MaterialDialogButton) -> MaterialForcedState? { forcedFocus == button ? .focus : nil }

    private func finish(_ button: MaterialDialogButton) {
        switch button {
        case .confirm: confirm.action()
        case .dismiss: (dismiss ?? confirm).action()
        }
        onFinish?()
    }

    private func redirect(_ slot: Slot) -> Slot? {
        let buttons = MaterialDialogLogic.buttons(hasDismiss: hasDismiss)
        let focusSlot: MaterialFocusSlot
        switch slot {
        case .startGuard: focusSlot = .startGuard
        case .endGuard: focusSlot = .endGuard
        default: return nil
        }
        guard let index = MaterialFocusTrap.redirect(from: focusSlot, elementCount: buttons.count), buttons.indices.contains(index) else { return nil }
        return buttons[index] == .confirm ? .confirm : .dismiss
    }

    /// The invisible stops that keep Tab inside an overlay dialog. In a window that holds only the dialog (`trapsFocus` false: a native sheet, the alert panel) they are left out: the window holds nothing else, so
    /// the system's own loop already goes round the buttons, and with the guards in it the loop went the wrong way round at the ends (found by pressing Tab
    /// sixteen times in a real sheet: forward from the last button landed on the start guard, which sent focus back to the last button, so Tab never
    /// reached Cancel again).
    @ViewBuilder private func guardView(_ slot: Slot) -> some View {
        if trapsFocus {
            Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
                .focusable()
                .focusEffectDisabled()
                .focused($focus, equals: slot)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Shows a dialog over this view while `isPresented`: a scrim, the dialog in the middle, the page behind out of reach of the pointer and hidden from VoiceOver,
    /// and keyboard focus given back when it closes. Apply it to the content at the root of a window. Either button closes it after running.
    func materialDialog(isPresented: Binding<Bool>, title: String, message: String? = nil, systemImage: String? = nil, confirm: MaterialDialogAction,
                        dismiss: MaterialDialogAction? = nil, isDestructive: Bool = false) -> some View {
        materialModal(isPresented: isPresented, dismissesOnScrimClick: false) {
            MaterialDialogPresentation(title: title, message: message, systemImage: systemImage, confirm: confirm, dismiss: dismiss,
                                       isDestructive: isDestructive) { isPresented.wrappedValue = false }
        }
    }
}

private struct MaterialDialogPresentation: View {
    let title: String
    let message: String?
    let systemImage: String?
    let confirm: MaterialDialogAction
    let dismiss: MaterialDialogAction?
    let isDestructive: Bool
    let finish: () -> Void

    var body: some View {
        MaterialDialog(title: title, message: message, systemImage: systemImage, confirm: confirm, dismiss: dismiss, isDestructive: isDestructive, onFinish: finish)
    }
}
