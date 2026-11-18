import AppKit
import RemapperCore
import SwiftUI

// Part of `--material-a11y-check` (run from `MaterialContainerAccessibilityCheck.run`): the hosts the dialogs, sheets and toasts moved to in Task 10.
// It does not repeat what the Task 8 check proves about the dialog, sheet and snackbar views themselves (focus trap, Escape, Return, VoiceOver names);
// it proves what is new: the toast API drives a snackbar with the toast's own lengths and behaviour, a real native sheet presents the Material dialog and the
// Material sheet and answers Escape, Return and Tab, an alert panel (what NSAlert was) does the same and takes a typed answer, and a dialog is as tall as
// its wrapped text. Everything is offscreen (windows parked at -20000), nothing is written, and no haptic is played (the undo tap is replaced).

@MainActor
enum MaterialDialogMigrationCheck {
    typealias Node = MaterialAccessibilityCheck.Node

    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
    private static let escape = ("\u{1B}", UInt16(53)), returnKey = ("\r", UInt16(36)), space = (" ", UInt16(49))

    private final class State: ObservableObject {
        @Published var open = false
        var opener = 0, confirmed = 0, cancelled = 0, closed = 0, done = 0
    }

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("dialogs, sheets and toasts in their hosts (Task 10):")
        toastChecks(check: check)
        dialogWidthChecks(check: check)
        nativeDialogChecks(check: check)
        nativeSheetChecks(check: check)
        formSheetChecks(check: check)
        alertPanelChecks(check: check)
        longMessageChecks(check: check)
        return failures
    }

    // MARK: Helpers

    private static func settle(_ host: NSView?, _ times: Int = 5, _ gap: TimeInterval = 0.08) {
        for _ in 0..<times { host?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(gap)) }
    }

    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    private static func keyWindow<V: View>(_ view: V, width: CGFloat = 420, height: CGFloat = 300) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: AnyView(view.perchWindowRoot(scheme: scheme)))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = KeyWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        settle(host)
        return (window, host)
    }

    private static func key(_ window: NSWindow, _ chars: String, _ code: UInt16, shift: Bool = false, function: Bool = false) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: shift ? [.shift] : (function ? [.function, .numericPad] : []), timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }

    private static func tree(_ view: NSView?) -> [Node] { view.map { MaterialAccessibilityCheck.walk($0) } ?? [] }

    private static func focusedLabels(_ host: NSView?) -> [String] {
        tree(host).filter { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }.map(\.label)
    }

    /// An element's frame on the screen (NSAccessibility's `accessibilityFrame`, y up).
    private static func screenFrame(_ node: Node) -> NSRect? {
        let sel = NSSelectorFromString("accessibilityFrame")
        guard node.element.responds(to: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSRect
        return unsafeBitCast(node.element.method(for: sel), to: Getter.self)(node.element, sel)
    }

    // MARK: Toasts

    private static func toastChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("the toast API (ToastCenter) driving a snackbar centre; an injected clock, no sleeping:")
        var now = 0.0
        var spoken: [String] = []
        let center = MaterialSnackbarCenter()
        center.clock = { now }
        center.announce = { spoken.append($0) }
        center.assistiveTechnologyRunning = { false }
        let toasts = ToastCenter(snackbars: center)
        var taps = 0
        toasts.undoFeedback = { taps += 1 }
        func timeout(_ c: MaterialSnackbarCenter) -> Double? { c.current?.item.duration.timeout(assistiveTechnology: false) }

        toasts.show("Backed up", symbol: "arrow.down.doc")
        check(center.current?.item.message == "Backed up" && center.current?.item.action == nil && timeout(center) == 2.5, "a plain toast is 2.5 s with no action (\(timeout(center) ?? -1))")
        check(spoken == ["Backed up"], "and is announced as it was (\(spoken))")
        check(center.current?.item.systemImage == "arrow.down.doc", "it keeps its symbol")

        toasts.show("Backed up to Drive", actionTitle: "Show") {}
        check(timeout(center) == 6 && center.current?.item.action?.title == "Show" && center.current?.item.action?.isUndo == false, "a toast with an action is 6 s (\(timeout(center) ?? -1)) and its action is not an Undo")
        check(center.current?.item.message == "Backed up to Drive" && spoken.count == 2, "a newer toast REPLACES the one showing (it does not queue behind it)")

        var undone = 0
        toasts.offerUndo("Deleted Coding") { undone += 1 }
        check(timeout(center) == PerchMotionTokens.undoSeconds && timeout(center) == 10, "an Undo toast is 10 s (\(timeout(center) ?? -1))")
        check(center.current?.item.action?.isUndo == true && center.current?.item.action?.title == "Undo", "its button is the Undo")
        check(spoken.last == "Deleted Coding. Undo is available for 10 seconds.", "VoiceOver hears the same words as before (\(spoken.last ?? "-"))")
        toasts.show("Something newer")
        check(center.current?.item.message == "Something newer" && undone == 0, "a newer toast takes the Undo away without running it: the change stays and the chance goes")
        toasts.offerUndo("Deleted Coding") { undone += 1 }
        center.performAction()
        check(undone == 1 && taps == 1 && center.current == nil, "using Undo runs it once (\(undone)), gives its tap once (\(taps)) and dismisses")
        toasts.show("Opened", actionTitle: "Show") {}
        center.performAction()
        check(taps == 1, "an action that is not an Undo gets no tap (\(taps))")
        // The restore-a-backup and sync toasts offer their Undo through `show(actionTitle: "Undo")` (BackupSyncPage, SyncService): it is an Undo too.
        var restored = 0
        toasts.show("Restored", symbol: "arrow.uturn.backward.circle", actionTitle: "Undo") { restored += 1 }
        check(center.current?.item.action?.isUndo == true && timeout(center) == 6, "show(actionTitle: \"Undo\") is an Undo of 6 s (\(timeout(center) ?? -1))")
        center.performAction()
        check(restored == 1 && taps == 2, "using it runs it once and gives the Undo tap (\(restored), taps \(taps))")
        now = 100
        toasts.show("Timed")
        now = 102.4; center.checkTimeouts()
        check(center.current != nil, "a plain toast is still there at 2.4 s")
        now = 102.6; center.checkTimeouts()
        check(center.current == nil, "and gone by 2.6 s")
        center.assistiveTechnologyRunning = { true }
        toasts.offerUndo("Deleted Coding") {}
        check(center.current?.item.duration.timeout(assistiveTechnology: true) == 20, "with VoiceOver running an Undo lasts 20 s, twice as long (Perch's call, see SnackbarDuration)")
        check(spoken.last == "Deleted Coding. Undo is available for 20 seconds.", "and says so (\(spoken.last ?? "-"))")
        center.removeAll()

        // The host: the toast shows as a snackbar in a window, takes no focus, and Undo is a button.
        let shown = MaterialSnackbarCenter()
        shown.announce = { _ in }
        shown.assistiveTechnologyRunning = { false }
        let shownToasts = ToastCenter(snackbars: shown)
        shownToasts.undoFeedback = {}
        let state = State()
        let (window, host) = keyWindow(VStack { MaterialButton(title: "Field", style: .tonal) { state.opener += 1 } }.frame(width: 420, height: 200).materialSnackbarHost(shown), width: 420, height: 200)
        window.selectNextKeyView(nil); settle(host, 2)
        let focused = window.firstResponder
        shownToasts.offerUndo("Forgot MX Master 3S") { state.done += 1 }
        settle(host, 5)
        let nodes = tree(host)
        check(nodes.contains { $0.label == "Forgot MX Master 3S" }, "the toast is drawn as a snackbar named for its message")
        check(nodes.first { $0.label == "Undo" }?.role == NSAccessibility.Role.button.rawValue, "with an Undo button")
        check(window.firstResponder === focused, "showing it does not take keyboard focus")
        if let undo = nodes.first(where: { $0.label == "Undo" }) { _ = MaterialAccessibilityCheck.performPress(undo) }
        settle(host, 3)
        check(state.done == 1 && shown.current == nil, "pressing Undo runs it once and the snackbar goes (\(state.done))")
        window.contentView = nil; window.close()
    }

    // MARK: Dialog width

    private static func dialogWidthChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("a dialog is as tall as its wrapped text (found by drawing it in a native-window stand-in):")
        let specs: [(String, MaterialDialogSpec)] = [
            ("a short question", .confirmation("Reset all settings?", message: "This replaces your button bindings and every setting.", confirmTitle: "Reset", isDestructive: true) {}),
            ("a long title and a long button", .confirmation("Put Keychron Q1 Pro Special Edition into update mode?",
                                                            message: "The keyboard stops working as a keyboard until it is updated or unplugged and plugged in again.",
                                                            confirmTitle: "Save a Snapshot and Enter Update Mode", isDestructive: true) {}),
            ("a long message", .confirmation("Make the Windows layers match the Mac ones?", message: MaterialDialogSnapshots.longMirrorMessage, confirmTitle: "Change 24") {}),
        ]
        for (name, spec) in specs {
            let dialog = spec.dialog(inNativeWindow: true, takesFocus: false)
            let controller = NSHostingController(rootView: AnyView(dialog.perchWindowRoot(scheme: scheme, fillsSurface: false)))
            let size = controller.sizeThatFits(in: CGSize(width: 4000, height: 4000))
            let (window, host) = keyWindow(dialog, width: size.width, height: size.height)
            let frame = window.frame
            let outside = tree(host).filter { n in
                guard let f = screenFrame(n), f.width > 0, f.height > 0, n.role != NSAccessibility.Role.group.rawValue, n.role != "AXScrollArea" else { return false }
                return f.minY < frame.minY - 1 || f.maxY > frame.maxY + 1 || f.minX < frame.minX - 1 || f.maxX > frame.maxX + 1
            }
            check(size.width >= MaterialDialogMetrics.minWidth && size.width <= MaterialDialogMetrics.maxWidth, "\(name): the width is Material's, 280 to 560 (\(Int(size.width)))")
            check(outside.isEmpty, "\(name): every element is inside the \(Int(size.width)) x \(Int(size.height)) window it was measured for (outside: \(outside.map(\.label)))")
            window.contentView = nil; window.close()
        }
    }

    // MARK: A native sheet holding a dialog

    private struct DialogHost: View {
        @ObservedObject var state: State
        let destructive: Bool
        var body: some View {
            VStack { MaterialButton(title: "Opener", style: .tonal) { state.opener += 1 } }
                .frame(width: 420, height: 300)
                .materialNativeDialog(isPresented: Binding(get: { state.open }, set: { state.open = $0 }), .confirmation(
                    "Reset all settings and buttons?", message: "This replaces your button bindings and every setting with the defaults.",
                    confirmTitle: "Reset", isDestructive: destructive) { state.confirmed += 1 })
        }
    }

    private static func nativeDialogChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("a Material dialog in a real native sheet (real key events; the parent has a focused button):")
        for destructive in [true, false] {
            let s = State()
            let (window, host) = keyWindow(DialogHost(state: s, destructive: destructive))
            window.selectNextKeyView(nil); settle(host, 2)
            s.open = true; settle(host, 10, 0.1)
            guard let sheet = window.attachedSheet else {
                check(false, "\(destructive ? "destructive" : "plain"): a native sheet is attached to the window (none was)")
                window.contentView = nil; window.close(); continue
            }
            let sheetHost = sheet.contentView
            let nodes = tree(sheetHost)
            let name = destructive ? "destructive" : "plain"
            check(true, "\(name): a native sheet window is attached, so the parent window is modal to it")
            check(sheet.frame.width >= 280 && sheet.frame.width <= 600 && sheet.frame.height > 100 && sheet.frame.height < 400, "\(name): the sheet window is dialog sized (\(Int(sheet.frame.width)) x \(Int(sheet.frame.height)))")
            check(nodes.contains { $0.label == "Reset all settings and buttons?" && $0.role != "AXHeading" } && nodes.contains { $0.role == "AXHeading" && $0.label == "Reset all settings and buttons?" },
                  "\(name): the dialog is a group named for its title, whose title is a heading")
            check(nodes.first { $0.label == "Reset" }?.role == NSAccessibility.Role.button.rawValue && nodes.first { $0.label == "Cancel" }?.role == NSAccessibility.Role.button.rawValue,
                  "\(name): Cancel and Reset are buttons")
            let wanted = destructive ? ["Cancel"] : ["Reset"]
            check(focusedLabels(sheetHost) == wanted, "\(name): it opens with focus on \(wanted[0]) (\(focusedLabels(sheetHost)))")
            // Tab goes round the two buttons and stays in the sheet.
            var presses: [[String]] = []
            for _ in 0..<8 { sheet.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)); presses.append(focusedLabels(sheetHost)) }
            for _ in 0..<8 { sheet.selectPreviousKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)); presses.append(focusedLabels(sheetHost)) }
            let visited = presses.flatMap { $0 }
            check(Set(visited) == ["Cancel", "Reset"], "\(name): sixteen Tab and Shift-Tab presses visit only the two buttons (\(Set(visited).sorted()))")
            check(zip(presses, presses.dropFirst()).allSatisfy { $0 != $1 || $0.isEmpty }, "\(name): one Tab stop per button (no press leaves focus where it was: \(presses.map { $0.first ?? "-" }))")
            key(sheet, returnKey.0, returnKey.1); settle(host, 10, 0.1)
            check(window.attachedSheet == nil && !s.open, "\(name): Return closes the sheet")
            check(destructive ? s.confirmed == 0 : s.confirmed == 1, "\(name): and pressed \(destructive ? "Cancel, the safe default" : "Reset, the default") (confirmed \(s.confirmed))")
            let before = s.opener
            key(window, space.0, space.1); settle(host, 4)
            check(s.opener == before + 1, "\(name): focus is back on the button that had it (Space pressed it: \(s.opener - before) of 1)")
            s.open = true; settle(host, 10, 0.1)
            if let sheet2 = window.attachedSheet {
                key(sheet2, escape.0, escape.1); settle(host, 10, 0.1)
                check(window.attachedSheet == nil && !s.open, "\(name): Escape closes it")
                check(s.confirmed == (destructive ? 0 : 1), "\(name): without running Reset (confirmed \(s.confirmed))")
            } else { check(false, "\(name): reopened") }
            // Confirm by Tab and Space.
            s.open = true; settle(host, 10, 0.1)
            if let sheet3 = window.attachedSheet {
                let h = sheet3.contentView
                for _ in 0..<4 where focusedLabels(h) != ["Reset"] { sheet3.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
                let before = s.confirmed
                key(sheet3, space.0, space.1); settle(host, 10, 0.1)
                check(s.confirmed == before + 1 && window.attachedSheet == nil, "\(name): Tab to Reset and Space confirms once and closes (\(s.confirmed - before) of 1)")
            }
            window.contentView = nil; window.close()
        }
    }

    // MARK: A native sheet holding a Material sheet

    private struct SheetHost: View {
        @ObservedObject var state: State
        let store: SettingsStore
        var body: some View {
            VStack { MaterialButton(title: "Opener", style: .tonal) { state.opener += 1 } }
                .frame(width: 420, height: 300)
                .materialNativeSheet(isPresented: Binding(get: { state.open }, set: { if !$0 { state.closed += 1 }; state.open = $0 }), title: "Quick actions") {
                    QuickActionsEditSheet(store: store) { state.done += 1; state.open = false }
                }
        }
    }

    private static func nativeSheetChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("a Material sheet in a real native sheet (Home's Quick actions form, an in-memory store):")
        let s = State()
        let store = SettingsStore(config: .default)
        let (window, host) = keyWindow(SheetHost(state: s, store: store))
        window.selectNextKeyView(nil); settle(host, 2)
        s.open = true; settle(host, 12, 0.1)
        guard let sheet = window.attachedSheet else {
            check(false, "a native sheet is attached to the window (none was)")
            window.contentView = nil; window.close(); return
        }
        let h = sheet.contentView
        let nodes = tree(h)
        check(true, "a native sheet window is attached, so the settings window is modal to it")
        check(nodes.contains { $0.label == "Quick actions" && $0.role != "AXHeading" } && nodes.contains { $0.role == "AXHeading" && $0.label == "Quick actions" }, "the sheet is a group named for its title, and the title is a heading")
        check(nodes.first { $0.label == "Close" }?.role == NSAccessibility.Role.button.rawValue && nodes.first { $0.label == "Done" }?.role == NSAccessibility.Role.button.rawValue, "Close and Done are buttons")
        check(nodes.first { $0.label == "Reset to the usual set" }?.enabled == false, "Reset to the usual set is disabled while Home is already the usual set")
        check(focusedLabels(h) == ["Close"], "it opens with focus on Close (\(focusedLabels(h)))")
        var presses: [[String]] = []
        for _ in 0..<40 { sheet.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.05)); presses.append(focusedLabels(h)) }
        let visited = presses.flatMap { $0 }
        let stuck = zip(presses, presses.dropFirst()).filter { $0 == $1 && !$0.isEmpty }.map { $0.0 }
        check(visited.contains("Close") && visited.contains("Done"), "Tab reaches Close and Done (\(Set(visited).count) distinct stops)")
        check(stuck.isEmpty, "one Tab stop per control: no press leaves focus where it was (\(stuck))")
        key(sheet, escape.0, escape.1); settle(host, 10, 0.1)
        check(window.attachedSheet == nil && !s.open && s.closed >= 1, "Escape closes it")
        s.open = true; settle(host, 12, 0.1)
        if let again = window.attachedSheet, let close = tree(again.contentView).first(where: { $0.label == "Close" }) {
            let closedBefore = s.closed
            _ = MaterialAccessibilityCheck.performPress(close); settle(host, 10, 0.1)
            check(window.attachedSheet == nil && s.closed == closedBefore + 1, "pressing Close closes it once (\(s.closed - closedBefore) of 1)")
        } else { check(false, "reopened with a Close button") }
        s.open = true; settle(host, 12, 0.1)
        if let third = window.attachedSheet, let done = tree(third.contentView).first(where: { $0.label == "Done" }) {
            _ = MaterialAccessibilityCheck.performPress(done); settle(host, 10, 0.1)
            check(s.done == 1 && window.attachedSheet == nil, "pressing Done runs the form's own action once and closes (\(s.done))")
        } else { check(false, "reopened with a Done button") }
        let before = s.opener
        key(window, space.0, space.1); settle(host, 4)
        check(s.opener == before + 1, "focus is back on the button that had it (Space pressed it: \(s.opener - before) of 1)")
        window.contentView = nil; window.close()
    }

    // MARK: A form sheet with a text field

    private final class FormModel: ObservableObject { @Published var name = "" }

    private struct FormHost: View {
        @ObservedObject var state: State
        @ObservedObject var model: FormModel
        var body: some View {
            VStack { MaterialButton(title: "Opener", style: .tonal) { state.opener += 1 } }
                .frame(width: 420, height: 300)
                .materialNativeSheet(isPresented: Binding(get: { state.open }, set: { if !$0 { state.closed += 1 }; state.open = $0 }), title: "Capture open windows") {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Name", text: $model.name).textFieldStyle(.roundedBorder)
                        HStack {
                            Spacer()
                            MaterialButton(title: "Cancel", style: .text) { state.cancelled += 1; state.open = false }.keyboardShortcut(.cancelAction)
                            MaterialButton(title: "Save workspace", style: .filled) { state.done += 1; state.open = false }
                                .keyboardShortcut(.defaultAction).disabled(model.name.isEmpty)
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 20).frame(width: 420)
                }
        }
    }

    /// A key sent the way the app sends it: key equivalents (a default button's Return) first, then the responder chain.
    private static func appKey(_ window: NSWindow, _ chars: String, _ code: UInt16) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                if type == .keyDown, window.performKeyEquivalent(with: e) { RunLoop.main.run(until: Date().addingTimeInterval(0.06)); continue }
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }

    private static func formSheetChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("a form sheet with a text field (the key picker's search, the connection address and the Name fields work the same way):")
        let s = State()
        let model = FormModel()
        let (window, host) = keyWindow(FormHost(state: s, model: model))
        window.selectNextKeyView(nil); settle(host, 2)
        s.open = true; settle(host, 14, 0.1)
        guard let sheet = window.attachedSheet else {
            check(false, "a native sheet is attached (none was)")
            window.contentView = nil; window.close(); return
        }
        check((sheet.firstResponder as? NSText)?.delegate is NSTextField, "it opens with the cursor in the Name field, not on Close (\(String(describing: sheet.firstResponder).prefix(40)))")
        check(!focusedLabels(sheet.contentView).contains("Close"), "and Close does not have keyboard focus")
        appKey(sheet, returnKey.0, returnKey.1); settle(host, 6, 0.1)
        check(window.attachedSheet != nil && s.done == 0 && s.closed == 0, "Return with the default button disabled does nothing: the sheet stays (done \(s.done), closed \(s.closed))")
        (sheet.firstResponder as? NSTextView)?.insertText("Coding", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle(host, 4, 0.1)
        check(model.name == "Coding", "typing goes straight into the field (\"\(model.name)\")")
        appKey(sheet, returnKey.0, returnKey.1); settle(host, 10, 0.1)
        check(s.done == 1 && window.attachedSheet == nil && model.name == "Coding", "Return with it enabled runs the default button once and closes (done \(s.done))")
        let before = s.opener
        key(window, space.0, space.1); settle(host, 4)
        check(s.opener == before + 1, "focus is back on the page's button afterwards")
        s.open = true; settle(host, 14, 0.1)
        if let again = window.attachedSheet {
            key(again, escape.0, escape.1); settle(host, 10, 0.1)
            check(window.attachedSheet == nil && !s.open, "Escape with the cursor in the field closes the sheet")
        } else { check(false, "reopened") }
        window.contentView = nil; window.close()
    }

    // MARK: The alert panel

    private static func alertPanelChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("the alert panel (what NSAlert was), parked off screen:")
        MaterialAlert.originOverride = NSPoint(x: -20000, y: -20000)
        defer { MaterialAlert.originOverride = nil }
        let ask = MaterialDialogSpec.confirmation("Keep the Mac awake until when?", message: "Type a time such as 5pm, 5:30 pm or 17:30.", confirmTitle: "Keep Awake") {}

        // With a field: it starts in the field; typing and Return answer yes.
        let field = MaterialAlertField(label: "Until", placeholder: "5pm")
        var answer: Bool?
        let session = MaterialAlert.present(ask, field: field, scheme: scheme) { answer = $0 }
        let panel = session.panel
        for _ in 0..<20 where !(panel.firstResponder is NSText) { settle(panel.contentView, 1, 0.05) }
        let nodes = tree(panel.contentView)
        check(panel.isKeyWindow || panel.canBecomeKey, "the panel can take the keyboard")
        check(nodes.contains { $0.label == "Keep the Mac awake until when?" && $0.role != "AXHeading" } && nodes.contains { $0.role == "AXHeading" && $0.label == "Keep the Mac awake until when?" },
              "it is a group named for its question, whose question is a heading")
        check(nodes.first { $0.label == "Until" }?.role == NSAccessibility.Role.textField.rawValue, "the field is a text field with its label (\(nodes.first { $0.label == "Until" }?.role ?? "-"))")
        check(nodes.first { $0.label == "Cancel" }?.role == NSAccessibility.Role.button.rawValue && nodes.first { $0.label == "Keep Awake" }?.role == NSAccessibility.Role.button.rawValue, "Cancel and Keep Awake are buttons")
        check((panel.firstResponder as? NSText)?.delegate is NSTextField, "it opens with the cursor in the field, as NSAlert's did for this question")
        // Tab and Shift-Tab in a window that holds only the dialog and a field: round the field, Cancel and the confirm button, both ways, never stuck, never out.
        // (The alert used to keep the overlay's focus guards, which sent forward Tab back to the last control: review I1.)
        var presses: [[String]] = []
        func focusNow() -> String {
            if panel.firstResponder is NSText { return "field" }
            return focusedLabels(panel.contentView).first { $0 == "Cancel" || $0 == "Keep Awake" } ?? "-"
        }
        // Tab as a person presses it: in the text field the field's editor takes the key; on a button the window moves to the next key view (the call Tab makes).
        func tab(back: Bool) {
            if panel.firstResponder is NSText { key(panel, back ? "\u{19}" : "\t", 48, shift: back) }
            else { if back { panel.selectPreviousKeyView(nil) } else { panel.selectNextKeyView(nil) }; RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        }
        for _ in 0..<9 { tab(back: false); presses.append([focusNow()]) }
        let forward = presses.map { $0[0] }
        for _ in 0..<9 { tab(back: true); presses.append([focusNow()]) }
        let backward = presses.dropFirst(9).map { $0[0] }
        check(Set(forward) == ["field", "Cancel", "Keep Awake"], "with a field: forward Tab visits the field, Cancel and Keep Awake and nothing else (\(forward))")
        check(forward.prefix(3) == ["Cancel", "Keep Awake", "field"] || forward.prefix(3) == ["Cancel", "Keep Awake", "-"], "and goes round in order, wrapping from the last button back to the field (\(forward.prefix(4)))")
        check(Set(backward) == ["field", "Cancel", "Keep Awake"] && backward.first == "Keep Awake", "Shift-Tab goes the other way round the same three (\(backward.prefix(4)))")
        check(zip(presses, presses.dropFirst()).allSatisfy { $0 != $1 }, "one Tab stop per control: no press leaves focus where it was")
        for _ in 0..<6 where !(panel.firstResponder is NSText) { tab(back: false) }
        check(panel.firstResponder is NSText, "Tab comes back round to the text field")
        (panel.firstResponder as? NSTextView)?.insertText("5pm", replacementRange: NSRange(location: NSNotFound, length: 0))
        settle(panel.contentView, 3)
        check(field.text == "5pm", "typing reaches the field's text (\(field.text))")
        key(panel, returnKey.0, returnKey.1); settle(panel.contentView, 3)
        check(answer == true && !panel.isVisible, "Return in the field answers yes and closes (\(answer.map(String.init) ?? "nil"))")
        check(field.text == "5pm", "and the typed text is still there to read")

        // Escape cancels.
        let field2 = MaterialAlertField(label: "Until", placeholder: "5pm")
        var answer2: Bool?
        let s2 = MaterialAlert.present(ask, field: field2, scheme: scheme) { answer2 = $0 }
        for _ in 0..<20 where !(s2.panel.firstResponder is NSText) { settle(s2.panel.contentView, 1, 0.05) }
        key(s2.panel, escape.0, escape.1); settle(s2.panel.contentView, 3)
        check(answer2 == false && !s2.panel.isVisible, "Escape in the field cancels (\(answer2.map(String.init) ?? "nil"))")

        // Without a field and destructive: focus starts on Cancel and Return keeps the safe default.
        let danger = MaterialDialogSpec.confirmation("Erase the keyboard's saved settings?", message: "It goes back to the firmware's defaults.", confirmTitle: "Erase", isDestructive: true) {}
        var answer3: Bool?
        let s3 = MaterialAlert.present(danger, scheme: scheme) { answer3 = $0 }
        settle(s3.panel.contentView, 8, 0.1)
        check(focusedLabels(s3.panel.contentView) == ["Cancel"], "a destructive alert opens on Cancel (\(focusedLabels(s3.panel.contentView)))")
        key(s3.panel, returnKey.0, returnKey.1); settle(s3.panel.contentView, 3)
        check(answer3 == false, "and Return answers no (\(answer3.map(String.init) ?? "nil"))")

        // One button: Escape answers it.
        var answer4: Bool?
        let s4 = MaterialAlert.present(.notice("The Windows layers already match", message: "Nothing needs changing."), scheme: scheme) { answer4 = $0 }
        settle(s4.panel.contentView, 6, 0.1)
        check(tree(s4.panel.contentView).filter { $0.role == NSAccessibility.Role.button.rawValue }.map(\.label) == ["OK"], "a notice has the one button")
        key(s4.panel, escape.0, escape.1); settle(s4.panel.contentView, 3)
        check(answer4 != nil && !s4.panel.isVisible, "and closes on Escape")

        // The blocking form, as the Keep Awake prompt and the keyboard confirmations call it. A timer sends the keys; a watchdog ends it if they do not arrive.
        var panelFound = false
        let typed = MaterialAlertField(label: "Until", placeholder: "5pm")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let p = NSApp.windows.last(where: { $0 is MaterialAlertPanel && $0.isVisible }) {
                panelFound = true
                (p.firstResponder as? NSTextView)?.insertText("6:15pm", replacementRange: NSRange(location: NSNotFound, length: 0))
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                key(p, returnKey.0, returnKey.1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if NSApp.modalWindow != nil { NSApp.stopModal() } }
        let confirmed = MaterialAlert.run(ask, field: typed)
        check(panelFound, "run(...) showed a panel while it blocked")
        check(confirmed && typed.text == "6:15pm", "run(...) returned yes with what was typed (\(confirmed), \"\(typed.text)\")")
        var panelFound2 = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if let p = NSApp.windows.last(where: { $0 is MaterialAlertPanel && $0.isVisible }) { panelFound2 = true; key(p, escape.0, escape.1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if NSApp.modalWindow != nil { NSApp.stopModal() } }
        let cancelled = MaterialAlert.run(ask)
        check(panelFound2 && !cancelled, "run(...) returns no on Escape (\(cancelled))")
        check(NSApp.windows.first(where: { $0 is MaterialAlertPanel && $0.isVisible }) == nil, "no alert panel is left open")
    }

    // MARK: A long message

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        var out: [NSScrollView] = []
        if let s = view as? NSScrollView { out.append(s) }
        for sub in view.subviews { out += scrollViews(in: sub) }
        return out
    }

    private static func longMessageChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("a long dialog message (the keyboard layout question lists every key it will change):")
        MaterialAlert.originOverride = NSPoint(x: -20000, y: -20000)
        defer { MaterialAlert.originOverride = nil }
        let screen = NSScreen.main?.visibleFrame.height ?? 800
        let mirror = MaterialDialogSpec.confirmation("Make the Windows layers match the Mac ones?", message: MaterialDialogSnapshots.longMirrorMessage, confirmTitle: "Change 24") {}
        let s = MaterialAlert.present(mirror, scheme: scheme) { _ in }
        settle(s.panel.contentView, 8, 0.1)
        let nodes = tree(s.panel.contentView)
        let frame = s.panel.frame
        let outside = nodes.filter { n in
            guard let f = screenFrame(n), f.width > 0, f.height > 0, n.role != NSAccessibility.Role.group.rawValue else { return false }
            return f.minY < frame.minY - 1 || f.maxY > frame.maxY + 1
        }
        check(scrollViews(in: s.panel.contentView!).isEmpty, "the layer-copy question (22 lines) is not in a scroll view on this \(Int(screen)) point screen: the whole message and its warning are shown")
        check(outside.isEmpty && frame.height < screen, "every element is inside the panel and the panel (\(Int(frame.height))) fits the screen (\(Int(screen))) (outside: \(outside.map(\.label)))")
        check(nodes.contains { $0.value.contains("The two sets differ") || $0.label.contains("The two sets differ") }, "the warning at the end of the message is in the tree")
        s.end(false)

        // A message far past a screen still scrolls, shows its bar, is a Tab stop, and the keyboard scrolls it.
        let huge = MaterialDialogSpec.confirmation("Change all of these?", message: (1...120).map { "Layer 2, row \($0) column 2: Win to Opt" }.joined(separator: "\n"), confirmTitle: "Change 120") {}
        let h = MaterialAlert.present(huge, scheme: scheme) { _ in }
        settle(h.panel.contentView, 8, 0.1)
        let scrollers = scrollViews(in: h.panel.contentView!)
        check(scrollers.count == 1 && scrollers.first?.hasVerticalScroller == true && h.panel.frame.height < screen, "a message past the cap scrolls inside the dialog, which still fits the screen (\(Int(h.panel.frame.height)) of \(Int(screen)))")
        // Tab goes round three stops: the scrolling message (it has no accessibility focus flag of its own: the key view is on it and no button is flagged), Cancel and
        // the confirm button.
        var stops: [String] = []
        for _ in 0..<4 { h.panel.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.1)); stops.append(focusedLabels(h.panel.contentView).first { $0 == "Cancel" || $0 == "Change 120" } ?? "message") }
        check(Set(stops) == ["message", "Cancel", "Change 120"], "Tab reaches the scrolling message as a stop of its own, among the two buttons (\(stops))")
        while !(stops.last == "message") { h.panel.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.1)); stops.append(focusedLabels(h.panel.contentView).first { $0 == "Cancel" || $0 == "Change 120" } ?? "message"); if stops.count > 12 { break } }
        let before = scrollers.first?.contentView.bounds.origin.y ?? 0
        key(h.panel, String(UnicodeScalar(UInt32(NSPageDownFunctionKey))!), 121, function: true)
        settle(h.panel.contentView, 4, 0.1)
        var after = scrollers.first?.contentView.bounds.origin.y ?? 0
        var how = "Page Down"
        if after == before {
            key(h.panel, String(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!), 125, function: true); settle(h.panel.contentView, 4, 0.1)
            after = scrollers.first?.contentView.bounds.origin.y ?? 0; how = "Down arrow"
        }
        if after == before {
            key(h.panel, " ", 49); settle(h.panel.contentView, 4, 0.1)
            after = scrollers.first?.contentView.bounds.origin.y ?? 0; how = "Space"
        }
        check(after != before, "the keyboard scrolls it (\(how): offset \(Int(before)) to \(Int(after)))")
        h.end(false)
    }
}
