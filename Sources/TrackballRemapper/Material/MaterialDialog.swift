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

    init(title: String, message: String? = nil, systemImage: String? = nil, confirm: MaterialDialogAction, dismiss: MaterialDialogAction? = nil,
         isDestructive: Bool = false, onFinish: (() -> Void)? = nil, forcedFocus: MaterialDialogButton? = nil, takesFocus: Bool = true) {
        self.title = title; self.message = message; self.systemImage = systemImage; self.confirm = confirm; self.dismiss = dismiss
        self.isDestructive = isDestructive; self.onFinish = onFinish; self.forcedFocus = forcedFocus; self.takesFocus = takesFocus
    }

    private enum Slot: Hashable { case startGuard, dismiss, confirm, endGuard }

    @FocusState private var focus: Slot?
    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont
    @Environment(\.colorSchemeContrast) private var contrast

    private var hasDismiss: Bool { dismiss != nil }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialDialogMetrics.corner.radius(forHeight: 0), style: .circular)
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
                Text(message)
                    .font(interfaceFont.materialFont(MaterialDialogMetrics.messageRole))
                    .foregroundStyle(material.color(MaterialDialogMetrics.message))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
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
        .frame(minWidth: MaterialDialogMetrics.minWidth, maxWidth: MaterialDialogMetrics.maxWidth)
        .fixedSize(horizontal: true, vertical: true)
        .background(shape.fill(material.color(MaterialDialogMetrics.container)))
        .overlay { if contrast == .increased { shape.strokeBorder(material.color(MaterialDialogMetrics.strongEdge), lineWidth: 1.5) } }
        .materialElevation(MaterialDialogMetrics.elevation)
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
            guard forcedFocus == nil, takesFocus else { return }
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

    private func guardView(_ slot: Slot) -> some View {
        Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: slot)
            .accessibilityHidden(true)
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
