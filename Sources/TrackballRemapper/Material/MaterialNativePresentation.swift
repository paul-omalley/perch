import AppKit
import RemapperCore
import SwiftUI

// How Perch's dialogs and sheets are PRESENTED (Task 10). The look is `MaterialDialog` and `MaterialSheet`; this file is the window they are in.
//
// Why a native window and not the in-window overlay (`.materialDialog`, `.materialSheet`): Perch's settings window is a split view of three panes (sidebar,
// page, inspector), each its own SwiftUI root, with a toolbar above. An overlay can only cover the pane it is applied to, so the sidebar, the toolbar,
// Command-K and the other pane would stay within reach of the pointer, Tab and VoiceOver while a "Write this firmware?" question is open. A native window is
// modal in the way the system means it: a sheet blocks its window, a modal panel blocks the app; keyboard focus is held inside; VoiceOver stays inside; focus goes
// back to where it was when it closes; Escape is the window's own cancel. So the mechanism stays native and the CONTENT is Material:
//   - `materialNativeSheet`   a SwiftUI `.sheet` whose content is a `MaterialSheet` (title, Close button, the page's form) on the dialog container;
//   - `materialNativeDialog`  a SwiftUI `.sheet` whose content is a `MaterialDialog` (headline, message, one or two text buttons);
//   - `MaterialAlert`         a small borderless panel run modally with a `MaterialDialog` in it, for the questions asked from code that has no view
//                             (the Keep Awake "until when?" prompt, a name for a snapshot, the keyboard layout confirmations), what `NSAlert` was.
// Native sheet windows draw their own corners and shadow, so inside one the Material container fills the window and draws neither (`inNativeWindow`).
// A panel is clear and borderless, so the dialog draws its own shape and shadow there. The adaptive shell (Task 11) replaces the split view; the two
// `materialNative...` functions below are the only places that would change to use the overlays.
//
// Not replaced, on purpose: NSOpenPanel and NSSavePanel (file choosing is the system's), the photo picker, and the system's permission prompts.

// MARK: - What a dialog says

/// A dialog's words and buttons, kept apart from where it is shown so a page can describe it once.
struct MaterialDialogSpec {
    var title: String
    var message: String?
    var systemImage: String?
    var confirm: MaterialDialogAction
    var dismiss: MaterialDialogAction?
    var isDestructive = false

    /// A question with a Cancel: Perch's old confirmation dialogs. `isDestructive` is what the old button's `.destructive` role meant: the confirm is drawn in
    /// the error colour and Cancel is the default (Return and the first focus).
    static func confirmation(_ title: String, message: String? = nil, systemImage: String? = nil, confirmTitle: String, isDestructive: Bool = false,
                             cancelTitle: String = "Cancel", onConfirm: @escaping () -> Void) -> MaterialDialogSpec {
        MaterialDialogSpec(title: title, message: message, systemImage: systemImage, confirm: MaterialDialogAction(confirmTitle, action: onConfirm),
                           dismiss: MaterialDialogAction(cancelTitle), isDestructive: isDestructive)
    }

    /// Something to read, with one button: Perch's old alerts ("That didn't work").
    static func notice(_ title: String, message: String? = nil, systemImage: String? = nil, buttonTitle: String = "OK", onClose: @escaping () -> Void = {}) -> MaterialDialogSpec {
        MaterialDialogSpec(title: title, message: message, systemImage: systemImage, confirm: MaterialDialogAction(buttonTitle, action: onClose))
    }

    func dialog(onFinish: (() -> Void)? = nil, inNativeWindow: Bool, accessory: AnyView? = nil, startsOnButtons: Bool = true,
                forcedFocus: MaterialDialogButton? = nil, takesFocus: Bool = true) -> MaterialDialog {
        // `trapsFocus: false` always: a dialog made from a spec is in a window of its own (a native sheet or the alert panel), whose own Tab loop goes round
        // (see `MaterialDialog.trapsFocus`). `inNativeWindow` is only about the chrome: true for a sheet (the system draws it), false for the panel (the dialog does).
        MaterialDialog(title: title, message: message, systemImage: systemImage, confirm: confirm, dismiss: dismiss, isDestructive: isDestructive,
                       onFinish: onFinish, forcedFocus: forcedFocus, takesFocus: takesFocus, accessory: accessory, inNativeWindow: inNativeWindow,
                       startsOnButtons: startsOnButtons, trapsFocus: false)
    }
}

// MARK: - Native sheets

/// Paints a native sheet window in its Material container's colour (a native sheet draws its own background; this is what it draws instead).
private struct MaterialNativeWindowBackground: ViewModifier {
    let role: MaterialRole
    @Environment(\.material) private var material

    func body(content: Content) -> some View { content.presentationBackground(material.color(role)) }
}

extension View {
    /// Presents `content` in a native sheet as a Material sheet: `title` as its heading, a Close button, Escape to close, focus held inside, and the dialog
    /// container behind it. The form inside keeps its own Cancel and Save. `startsOnClose` false lets a form that focuses its own first field keep focus there.
    func materialNativeSheet<Content: View>(isPresented: Binding<Bool>, title: String, startsOnClose: Bool = true,
                                            @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented) {
            MaterialSheet(title: title, kind: .centred, onClose: { isPresented.wrappedValue = false }, startsOnClose: startsOnClose, inNativeWindow: true, content: content)
                .modifier(MaterialNativeWindowBackground(role: MaterialSheetMetrics.container(kind: .centred)))
        }
    }

    /// The same for a sheet that is about a value (a mouse, a workspace to edit): shown while `item` is not nil, closed by setting it nil.
    func materialNativeSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, title: @escaping (Item) -> String, startsOnClose: Bool = true,
                                                                @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        sheet(item: item) { value in
            MaterialSheet(title: title(value), kind: .centred, onClose: { item.wrappedValue = nil }, startsOnClose: startsOnClose, inNativeWindow: true) { content(value) }
                .modifier(MaterialNativeWindowBackground(role: MaterialSheetMetrics.container(kind: .centred)))
        }
    }

    /// Asks a question in a native sheet as a Material dialog. Either button closes it after running its action; Escape is Cancel (or the one button).
    func materialNativeDialog(isPresented: Binding<Bool>, _ spec: @autoclosure @escaping () -> MaterialDialogSpec) -> some View {
        sheet(isPresented: isPresented) {
            spec().dialog(onFinish: { isPresented.wrappedValue = false }, inNativeWindow: true)
                .modifier(MaterialNativeWindowBackground(role: MaterialDialogMetrics.container))
        }
    }

    /// The same for a question about a value, whose words depend on it (the keyboard's restart, update-mode and erase questions): shown while `item` is not nil.
    func materialNativeDialog<Item: Identifiable>(item: Binding<Item?>, _ spec: @escaping (Item) -> MaterialDialogSpec) -> some View {
        sheet(item: item) { value in
            spec(value).dialog(onFinish: { item.wrappedValue = nil }, inNativeWindow: true)
                .modifier(MaterialNativeWindowBackground(role: MaterialDialogMetrics.container))
        }
    }
}

// MARK: - A dialog asked from code

/// A text field in an alert (a name for a snapshot, a time).
@MainActor
final class MaterialAlertField: ObservableObject {
    let label: String
    let placeholder: String?
    @Published var text: String
    /// Shown under the field in the error colour (a time Perch did not understand).
    @Published var error: String?

    init(label: String, placeholder: String? = nil, text: String = "", error: String? = nil) {
        self.label = label; self.placeholder = placeholder; self.text = text; self.error = error
    }
}

/// The panel a `MaterialAlert` is in: borderless and clear (the dialog draws its own shape and shadow), able to become key so it takes the keyboard.
final class MaterialAlertPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// Escape, when nothing in the dialog took it (focus was on nothing or in the text field's editor).
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// One alert that is open. Hold on to it while it is; `close` ends it with "cancelled" if it has not ended yet.
@MainActor
final class MaterialAlertSession {
    let panel: MaterialAlertPanel
    private(set) var result: Bool?
    private var completion: ((Bool) -> Void)?
    private var previousKey: NSWindow?

    fileprivate init(panel: MaterialAlertPanel, previousKey: NSWindow?, completion: @escaping (Bool) -> Void) {
        self.panel = panel; self.previousKey = previousKey; self.completion = completion
        panel.onCancel = { [weak self] in self?.end(false) }
    }

    /// Ends the alert with this answer (the first call wins), closes its window and gives the keyboard back to the window it came from.
    func end(_ confirmed: Bool) {
        guard result == nil else { return }
        result = confirmed
        panel.orderOut(nil)
        previousKey?.makeKeyAndOrderFront(nil)
        // The button that ended it is still running inside the panel's view: let it return before the view goes.
        let panel = panel
        DispatchQueue.main.async { panel.contentViewController = nil }
        let done = completion
        completion = nil
        done?(confirmed)
    }
}

/// Perch's own `NSAlert`: a Material dialog in a small panel of its own. `run` blocks until it is answered (the way `NSAlert.runModal` did), so code that asks a
/// question and then goes on keeps its shape; `present` does not block (the accessibility check uses it).
@MainActor
enum MaterialAlert {
    /// The room round the dialog for its shadow.
    static let shadowPad: CGFloat = 16
    /// For the checks only: where the panel's lower left corner goes, so one never lands on a screen (nil is in front of the window it came from).
    static var originOverride: NSPoint?

    /// Asks and waits. Returns true when the confirm button was pressed. `field` adds a text field above the buttons, which starts focused.
    @discardableResult
    static func run(_ spec: MaterialDialogSpec, field: MaterialAlertField? = nil) -> Bool {
        var session: MaterialAlertSession?
        var answered = false
        session = present(spec, field: field) { _ in answered = true; NSApp.stopModal() }
        guard let panel = session?.panel else { return false }
        NSApp.runModal(for: panel)        // returns when `stopModal` runs, or at once if the answer came before it started
        if !answered { session?.end(false) }
        return session?.result ?? false
    }

    /// Shows the alert and returns at once; `completion` runs once, with the answer. `scheme` is for pictures and checks (nil is the app's own theme).
    @discardableResult
    static func present(_ spec: MaterialDialogSpec, field: MaterialAlertField? = nil, scheme: MaterialScheme? = nil, makeKey: Bool = true,
                        completion: @escaping (Bool) -> Void) -> MaterialAlertSession {
        let panel = MaterialAlertPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        let previousKey = NSApp.keyWindow
        let session = MaterialAlertSession(panel: panel, previousKey: previousKey, completion: completion)
        var confirmed = false
        var submit: () -> Void = {}
        let root = AlertRoot(spec: spec, field: field, onConfirmed: { confirmed = true }, onFinish: { [weak session] in session?.end(confirmed) }, submit: { submit() })
        // The theme's root, as every hosting site Perch makes has it (a picture or a check gives its own scheme).
        let controller: NSHostingController<AnyView>
        if let scheme { controller = NSHostingController(rootView: AnyView(root.perchWindowRoot(scheme: scheme, fillsSurface: false))) }
        else { controller = NSHostingController(rootView: AnyView(root.perchWindowRoot(fillsSurface: false))) }
        let size = controller.sizeThatFits(in: CGSize(width: 2000, height: 2000))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.level = .modalPanel
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.appearance = NSApp.effectiveAppearance
        panel.contentViewController = controller
        panel.setContentSize(size)
        panel.setAccessibilityLabel(spec.title)
        // In front of the window it came from (a settings page), or in the middle of the screen when it came from the menu bar.
        if let origin = originOverride {
            panel.setFrameOrigin(origin)
        } else if let parent = previousKey, parent.isVisible {
            panel.setFrameOrigin(NSPoint(x: parent.frame.midX - size.width / 2, y: parent.frame.midY - size.height / 2 + parent.frame.height * 0.08))
        } else {
            panel.center()
        }
        // Return in the text field is the confirm button; the dialog's own Return handling cannot see a key the field took.
        submit = { [weak session] in if let session, session.result == nil { confirmed = true; session.end(true) } }
        if makeKey {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            if field != nil { focusTextField(in: panel) }
        } else {
            panel.orderFront(nil)
        }
        return session
    }

    /// Puts the cursor in the alert's text field once SwiftUI has made it (the field is a system text field inside the Material one).
    private static func focusTextField(in panel: NSPanel, attempt: Int = 0) {
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        if let content = panel.contentView, let field = find(content), panel.makeFirstResponder(field) { return }
        guard attempt < 10 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focusTextField(in: panel, attempt: attempt + 1) }
    }

    /// The view in the panel: the dialog, with room round it for its shadow.
    struct AlertRoot: View {
        let spec: MaterialDialogSpec
        let field: MaterialAlertField?
        let onConfirmed: () -> Void
        let onFinish: () -> Void
        let submit: () -> Void
        /// For pictures only: false takes no focus.
        var takesFocus = true

        var body: some View {
            // The buttons' actions are wrapped to note which one ended it, then the dialog's own `onFinish` closes the panel.
            var wrapped = spec
            wrapped.confirm = MaterialDialogAction(spec.confirm.title) { spec.confirm.action(); onConfirmed() }
            return wrapped.dialog(onFinish: onFinish, inNativeWindow: false,
                                  accessory: field.map { AnyView(AlertField(field: $0, submit: submit)) }, startsOnButtons: field == nil, takesFocus: takesFocus)
                .padding(MaterialAlert.shadowPad)
        }
    }

    private struct AlertField: View {
        @ObservedObject var field: MaterialAlertField
        let submit: () -> Void

        var body: some View {
            MaterialTextField(text: $field.text, label: field.label, error: field.error, style: .outlined, placeholder: field.placeholder)
                .frame(width: 320)
                .onSubmit(submit)
        }
    }
}
