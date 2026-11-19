import AppKit
import RemapperCore
import SwiftUI

/// The app's own pages' part of `--material-a11y-check` (Task 15b): Automation, Backup & Sync (and its sheets), Perch Settings, Macros, the Typing Test
/// and the Welcome window, the real pages in the real shell (or, for the sheets and the Welcome window, in their stand-in) with MADE-UP state only
/// (`AutomationPagesDemo`), drawn in process in a key window that is never on screen. Nothing reaches the automation server, the Keychain, a backup file, the
/// sync server, login items, a saved preference, the macro player or System Settings: every button that would writes a line in `AutomationPictures.recorded`
/// instead, and the check reads those lines back.
///
/// It checks what VoiceOver is told (every control named, per row where a page has many of a kind), that each control is ONE Tab stop (a full turn of Tab
/// meets it once; a set of choice cards is one stop), that every Tab stop has a name, Label in Name, that real keys work (Space and Return; the arrows in
/// the choice cards move focus without choosing), that keyboard focus stays on a control whose words change under it, that typed numbers are read only when
/// committed, the confirmations that guard Disconnect and Reset, every sheet's buttons, the focus ring probe, and the high contrast scheme with Reduce Motion.
/// Tab outside a text field is `selectNextKeyView` (see SettingsShellAccessibilityCheck); the other keys are real key events.
@MainActor
enum AutomationAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
    private static let highScheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: true)
    typealias Node = MaterialAccessibilityCheck.Node
    typealias Check = (Bool, String) -> Void

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("the app's own pages (Task 15b; the real pages with made-up state, real key events, nothing reaches a server, the Keychain, a file, a preference or System Settings):")
        ToastCenter.shared.undoFeedback = {}
        // PERCH_A11Y_PAGE=automation,backup (names below) runs only those parts, while working on a page.
        let only = ProcessInfo.processInfo.environment["PERCH_A11Y_PAGE"].map { Set($0.split(separator: ",").map(String.init)) }
        func part(_ name: String, _ body: () -> Void) { if only == nil || only!.contains(name) { body() } }
        part("automation") { automation(check: check) }
        part("backup") { backup(check: check); backupStates(check: check); backupNumber(check: check) }
        part("sheets") { backupSheets(check: check) }
        part("settings") { perchSettings(check: check); perchSettingsMissing(check: check) }
        part("macros") { macros(check: check); macroStepEdits(check: check) }
        part("typing") { typing(check: check) }
        part("welcome") { welcome(check: check) }
        part("rings") { focusRings(check: check) }
        part("contrast") { contrast(check: check) }
        AutomationPictures.reset()
        PresentingPictures.reset()
        return failures
    }

    // MARK: Helpers (as PresentingAccessibilityCheck)

    private static func window(_ view: AnyView, width: CGFloat, height: CGFloat, high: Bool = false, root: (AnyView) -> AnyView = { $0 }) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: root(AnyView(view.perchWindowRoot(scheme: high ? highScheme : scheme))))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = KeyCapableWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        settle(host, 8)
        return (window, host)
    }

    private static func settle(_ host: NSView?, _ times: Int = 5, _ gap: TimeInterval = 0.08) {
        for _ in 0..<times { host?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(gap)) }
    }

    private static func key(_ window: NSWindow, _ chars: String, _ code: UInt16) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }
    private static func space(_ w: NSWindow) { key(w, " ", 49) }
    private static func enter(_ w: NSWindow) { key(w, "\r", 36) }
    private static func escape(_ w: NSWindow) { key(w, "\u{1B}", 53) }
    private static func right(_ w: NSWindow) { key(w, String(UnicodeScalar(NSRightArrowFunctionKey)!), 124) }
    private static func down(_ w: NSWindow) { key(w, String(UnicodeScalar(NSDownArrowFunctionKey)!), 125) }
    private static func tab(_ w: NSWindow) {
        if w.firstResponder is NSTextView { key(w, "\t", 48) } else { w.selectNextKeyView(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    }

    private static var lastWalk: [Node] = []
    private static func nodes(_ host: NSView) -> [Node] { lastWalk = MaterialAccessibilityCheck.walk(host, limit: 15000); return lastWalk }
    /// The name of the element with keyboard focus ("-" when none, or it has no name: an unnamed stop fails the checks that read it).
    private static func focused(_ host: NSView) -> String {
        // The deepest element that says it has focus (a column that holds it says so too, and comes first in the walk).
        let hit = MaterialAccessibilityCheck.walk(host, limit: 15000).last { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }
        return hit?.label ?? "-"
    }
    private static func focusedIn(_ view: NSView?) -> [String] {
        guard let view else { return [] }
        // The deepest element that says it has focus (the groups that hold it say so too).
        return MaterialAccessibilityCheck.walk(view, limit: 2000).last { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }.map { [$0.label] } ?? []
    }
    @discardableResult
    private static func tab(until done: (String) -> Bool, _ window: NSWindow, _ host: NSView, limit: Int = 90) -> Bool {
        for _ in 0..<limit {
            if done(focused(host)) { return true }
            tab(window); settle(host, 1, 0.05)
        }
        return done(focused(host))
    }
    /// One full turn of Tab: the names of the stops in order. It ends when the first three stops come round again together (a name can repeat), or at `limit`
    /// (which a page here never reaches: the check says so when it does, so a cap cannot hide stops).
    private static func cycle(_ window: NSWindow, _ host: NSView, limit: Int = 160, check: Check = { _, _ in }, what: String = "") -> [String] {
        var seen: [String] = []
        var closed = false
        for _ in 0..<limit {
            tab(window); settle(host, 1, 0.04)
            seen.append(focused(host))
            if seen.count > 6, Array(seen.suffix(3)) == Array(seen.prefix(3)) { seen.removeLast(3); closed = true; break }
        }
        check(closed, "\(what): a full turn of Tab comes round (\(seen.count) stops, under the cap of \(limit))")
        return seen
    }
    private static func button(_ all: [Node], _ name: String) -> Node? { all.first { $0.role == "AXButton" && $0.label == name } }
    private static func isSwitch(_ n: Node) -> Bool { n.subrole == "AXSwitch" || n.role == "AXCheckBox" }
    private static func control(_ all: [Node], _ name: String) -> Node? { all.first { $0.label == name && $0.role != "AXStaticText" && $0.role != "AXHeading" && $0.role != "AXGroup" } }
    private static func says(_ all: [Node], _ text: String) -> Bool { all.contains { ($0.label + " " + $0.value + " " + $0.valueDescription).contains(text) } }
    private static func recorded(_ prefix: String) -> Int { AutomationPictures.recorded.filter { $0.hasPrefix(prefix) }.count }
    private static func switchIsOn(_ all: [Node], _ name: String) -> Bool? {
        guard let n = all.first(where: { $0.label == name && isSwitch($0) }) else { return nil }
        return n.value == "1" || n.value.lowercased() == "on" || n.value.lowercased() == "true"
    }

    private static func fixture(_ screen: MaterialSnapshot.ShellScreen, width: CGFloat = 900, height: CGFloat = 2600, high: Bool = false,
                                root: (AnyView) -> AnyView = { $0 }) -> (window: NSWindow, host: NSHostingView<AnyView>, store: SettingsStore) {
        let f = MaterialSnapshot.shellFixture(screen, width: width)
        AutomationPictures.recorded = []
        let (w, h) = window(f.view, width: width, height: height, high: high, root: root)
        return (w, h, f.store)
    }

    /// Every named control appears once in a full turn of Tab (so it is ONE stop), none is unnamed, and these are all reached.
    private static func tabStops(_ seen: [String], names: [String], what: String, check: Check) {
        check(!seen.isEmpty && !seen.contains("-") && !seen.contains(""), "\(what): every Tab stop has a name (\(seen.filter { $0 == "-" || $0.isEmpty }.count) unnamed of \(seen.count))")
        var bad = seen.contains("-") || seen.contains("")
        for name in names {
            let n = seen.filter { $0 == name }.count
            if n != 1 { bad = true }
            check(n == 1, "\(what): \(name) is exactly one Tab stop (\(n))")
        }
        if bad { MaterialAccessibilityCheck.say("  info: the Tab stops in order: \(seen)") }
    }

    /// The field editor of the text field named `label`, with keyboard focus and everything in it selected.
    private static func editor(_ label: String, window: NSWindow, host: NSView) -> NSTextView? {
        func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        let all = fields(host)
        // By its name on the AppKit view, else by its place among the text fields VoiceOver sees (SwiftUI may not have put the name on the view itself).
        let axFields = nodes(host).filter { $0.role == "AXTextField" }
        let byPlace = axFields.firstIndex { $0.label == label }.flatMap { all.indices.contains($0) && all.count == axFields.count ? all[$0] : nil }
        guard let field = all.first(where: { $0.accessibilityLabel() == label }) ?? (axFields.first { $0.label == label }?.element as? NSTextField) ?? byPlace,
              window.makeFirstResponder(field),
              let editor = field.currentEditor() as? NSTextView else { return nil }
        editor.selectAll(nil)
        return editor
    }
    /// Types `text` one character at a time into the field named `label` (everything in it replaced).
    private static func type(_ text: String, into label: String, window: NSWindow, host: NSView) -> NSTextView? {
        guard let ed = editor(label, window: window, host: host) else { return nil }
        ed.deleteBackward(nil); settle(host, 2)
        for ch in text { ed.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host, 2) }
        return ed
    }

    /// WCAG 2.5.3 (Label in Name): for each Material button, the words it shows (its accessibility identifier is its title) must be in its accessible name.
    /// Returns how many were examined, and fails when fewer than `minimum` were (so it cannot pass by looking at nothing).
    @discardableResult
    private static func labelsHoldVisibleWords(_ all: [Node], what: String, minimum: Int, check: Check) -> Int {
        var examined = 0
        var bad: [String] = []
        for control in all where control.role == "AXButton" {
            guard let shown = MaterialAccessibilityCheck.object(control.element, "accessibilityIdentifier") as? String, !shown.isEmpty,
                  NSImage(systemSymbolName: shown, accessibilityDescription: nil) == nil else { continue }
            examined += 1
            if !normalised(control.label).contains(normalised(shown)) { bad.append("\(control.label) shows \"\(shown)\"") }
        }
        check(bad.isEmpty, "\(what): every button's name holds the words it shows, Label in Name (\(bad.isEmpty ? "\(examined) examined" : bad.joined(separator: "; ")))")
        check(examined >= minimum, "\(what): and the check looked at the buttons' words (\(examined) of at least \(minimum))")
        return examined
    }
    private static func normalised(_ t: String) -> String { t.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.split(separator: " ").joined(separator: " ") }

    /// A question that guards something (Disconnect, Reset): Space opens it, nothing has run, Escape closes it without running, then Tab to the confirming
    /// button and Space runs it exactly once.
    private static func confirmFlow(button name: String, confirm: String, headline: String, ran: String, window: NSWindow, host: NSView, what: String, check: Check) {
        let before = recorded(ran)
        tab(until: { $0 == name }, window, host)
        space(window); settle(host, 10, 0.1)
        guard let sheet = window.attachedSheet else { check(false, "\(what): Space on \(name) opens a confirmation (none did)"); return }
        let inSheet = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 400)
        check(inSheet.contains { $0.role == "AXHeading" && $0.label == headline }, "\(what): the confirmation asks \"\(headline)\"")
        check(button(inSheet, confirm) != nil && button(inSheet, "Cancel") != nil, "\(what): it has Cancel and \(confirm), both buttons")
        check(recorded(ran) == before, "\(what): nothing has run while the question is open")
        escape(sheet); settle(host, 10, 0.1)
        check(window.attachedSheet == nil && recorded(ran) == before, "\(what): Escape closes it and runs nothing (\(recorded(ran) - before) runs)")
        tab(until: { $0 == name }, window, host)
        space(window); settle(host, 10, 0.1)
        guard let again = window.attachedSheet else { check(false, "\(what): it opens again"); return }
        for _ in 0..<5 where focusedIn(again.contentView) != [confirm] { again.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
        space(again); settle(host, 10, 0.1)
        check(window.attachedSheet == nil && recorded(ran) == before + 1, "\(what): Tab to \(confirm) and Space runs it once and closes (\(recorded(ran) - before) of 1)")
    }

    /// Tabs inside a sheet (real Tab keys in a text field, as a person would) until `name` has focus.
    @discardableResult
    private static func tab(in sheet: NSWindow, until name: String, limit: Int = 16) -> Bool {
        for _ in 0..<limit {
            if focusedIn(sheet.contentView) == [name] { return true }
            tab(sheet); settle(sheet.contentView, 1, 0.05)
        }
        return focusedIn(sheet.contentView) == [name]
    }

    // MARK: Automation

    private static func automation(check: Check) {
        let (window, host, _) = fixture(.automation, height: 3200)
        defer { window.contentView = nil; window.close() }
        var all = nodes(host)
        for n in ["Allow automation", "Allow perch:// links", "Let links run any command"] { check(all.contains { $0.label == n && isSwitch($0) }, "automation: \(n) is a named switch") }
        let copies = all.filter { $0.role == "AXButton" && $0.label.hasPrefix("Copy ") }.map(\.label)
        check(copies.count >= 15 && Set(copies).count == copies.count, "automation: every example has its own Copy button, named for its line (\(copies.count), \(Set(copies).count) distinct)")
        check(copies.contains("Copy perch state") && copies.contains("Copy perch://mirror/toggle, for Open URLs"), "automation: a Copy button says the line it copies")
        for n in ["Make perch available in Terminal", "Open Shortcuts", "Copy token", "Make a new token", "Copy the tool's path"] { check(button(all, n) != nil, "automation: \(n) is a named button") }
        check(all.contains { $0.role == "AXButton" && $0.label == "Every command" && $0.value.contains("Hidden") }, "automation: Every command is a disclosure that says it is closed")
        check(says(all, "Not running") == false && says(all, "47210"), "automation: the port is read out")
        labelsHoldVisibleWords(all, what: "automation", minimum: 5, check: check)
        let seen = cycle(window, host, check: check, what: "automation")
        tabStops(seen, names: ["Allow automation", "Allow perch:// links", "Let links run any command", "Make perch available in Terminal", "Copy perch state", "Copy token", "Every command"], what: "automation", check: check)
        // Space on a Copy button copies its own line (into the recorder: the pasteboard is not touched).
        tab(until: { $0 == "Copy perch focus-dim toggle" }, window, host)
        enter(window); settle(host, 3)
        check(AutomationPictures.recorded.last == "automation.copy perch focus-dim toggle", "automation: Return on Copy perch focus-dim toggle copies exactly that line (\(AutomationPictures.recorded.last ?? "-"))")
        tab(until: { $0 == "Make perch available in Terminal" }, window, host)
        space(window); settle(host, 3)
        check(recorded("automation.installTool") == 1 && says(nodes(host), "Done: type perch in Terminal."), "automation: Space on Make perch available makes the link once and says how it went (recorded, nothing is written)")
        tab(until: { $0 == "Let links run any command" }, window, host)
        space(window); settle(host, 4)
        check(AutomationPictures.recorded.last == "automation.linksAny true" && says(nodes(host), "A link can run any button action or macro too."), "automation: Space on Let links run any command turns it on and the words under it say what that means")
        tab(until: { $0 == "Every command" }, window, host)
        space(window); settle(host, 6)
        all = nodes(host)
        check(all.contains { $0.label == "Every command" && $0.value.contains("Shown") } && says(all, "workspace.run") && says(all, "Guarded"), "automation: Space on Every command shows the list, a guarded one says so in words")
        check(focused(host) == "Every command", "automation: focus stays on Every command as the list opens (\(focused(host)))")
        // Allow automation switches every section below it away and back; the switch itself is the same control, so focus stays on it.
        tab(until: { $0 == "Allow automation" }, window, host)
        for (n, on) in [(1, false), (2, true)] {
            space(window); settle(host, 6)
            check(focused(host) == "Allow automation" && switchIsOn(nodes(host), "Allow automation") == on, "automation: focus stays on Allow automation after Space \(n) turns it \(on ? "on" : "off") (\(focused(host)))")
        }
        check(AutomationPictures.recorded.suffix(2) == ["automation.enabled false", "automation.enabled true"], "automation: and each press is handed on once (\(AutomationPictures.recorded.suffix(2)))")

        let (w2, h2, _) = fixture(.automationOff, height: 900)
        defer { w2.contentView = nil; w2.close() }
        let off = nodes(h2)
        check(switchIsOn(off, "Allow automation") == false && says(off, "Automation is off: links, the perch tool"), "automation off: the switch is off and the page says what that means")
        check(!off.contains { $0.role == "AXButton" && $0.label.hasPrefix("Copy ") }, "automation off: no example is offered")
    }

    // MARK: Backup & Sync

    private static func backup(check: Check) {
        let (window, host, _) = fixture(.backup, height: 2600)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        let buttons = ["Change the backup folder…", "Show the backup folder", "Change the passphrase…", "Forget the passphrase", "Back up now", "Restore from file…",
                       "Decrease backups kept", "Increase backups kept", "Edit the connection…", "Sync now", "Disconnect…",
                       "See changes for QK Alice Duo", "Apply to keyboard: QK Alice Duo", "Keep keyboard as it is: QK Alice Duo"]
        for n in buttons { check(button(all, n) != nil, "backup: \(n) is a named button") }
        let restores = all.filter { $0.role == "AXButton" && $0.label.hasPrefix("Restore the backup of ") }.map(\.label)
        check(restores.count == 4 && Set(restores).count == 4, "backup: each recent backup has its own Restore button, named for its date (\(restores))")
        for n in ["Include keyboard macros in Perch backups, sealed with a passphrase", "Back up automatically once a day", "Sync this Mac"] {
            check(all.contains { $0.label == n && isSwitch($0) }, "backup: \(n) is a named switch")
        }
        check(all.contains { $0.label == "Keep the latest automatic backups" && $0.role == "AXTextField" && $0.value == "14" }, "backup: the number of backups kept is a field named with its visible words, Keep the latest automatic backups, that says 14")
        check(says(all, "Synced 2 minutes ago") && says(all, "Up to date"), "backup: the summary says where sync stands")
        check(all.contains { $0.role == "AXButton" && $0.label == "What is backed up and synced" }, "backup: What is backed up is a named disclosure")
        labelsHoldVisibleWords(all, what: "backup", minimum: 15, check: check)
        let seen = cycle(window, host, check: check, what: "backup")
        tabStops(seen, names: buttons + restores.prefix(2) + ["Include keyboard macros in Perch backups, sealed with a passphrase", "Keep the latest automatic backups", "Sync this Mac", "What is backed up and synced"],
                 what: "backup", check: check)
        // Back up now goes to the service once, with the saved passphrase.
        tab(until: { $0 == "Back up now" }, window, host)
        space(window); settle(host, 4)
        check(AutomationPictures.recorded == ["backup.now saved"], "backup: Space on Back up now backs up once, with the saved passphrase (\(AutomationPictures.recorded))")
        // See changes: ONE button whose words follow, so focus stays on it as the list opens and closes.
        tab(until: { $0 == "See changes for QK Alice Duo" }, window, host)
        space(window); settle(host, 6)
        check(focused(host) == "Hide changes for QK Alice Duo" && says(nodes(host), "Layer 0: Q is now Esc"), "backup: Space on See changes shows them and focus stays on the button, now Hide changes (\(focused(host)))")
        space(window); settle(host, 6)
        check(focused(host) == "See changes for QK Alice Duo" && !says(nodes(host), "Layer 0: Q is now Esc"), "backup: Space again hides them and focus is still on it (\(focused(host)))")
        tab(until: { $0 == "Apply to keyboard: QK Alice Duo" }, window, host)
        space(window); settle(host, 8)
        check(recorded("backup.applyWaiting keyboard:4F57:4110") == 1 && says(nodes(host), "Wrote 2 keys and read them back."), "backup: Space on Apply to keyboard applies it once and says how it went (recorded)")
        // A recent backup: Restore opens the preview sheet, Escape closes it without restoring; again, Tab to Restore and Space restores once.
        let first = restores.first ?? "-"
        tab(until: { $0 == first }, window, host)
        space(window); settle(host, 12, 0.1)
        if let sheet = window.attachedSheet {
            let inSheet = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 900)
            check(button(inSheet, "Restore") != nil && button(inSheet, "Cancel") != nil && says(inSheet, "1 changed") && says(inSheet, "1 added") && says(inSheet, "1 removed"),
                  "backup: \(first) opens the preview, with what would change, Cancel and Restore")
            check(recorded("backup.restore") == 0, "backup: nothing is restored while the preview is open")
            escape(sheet); settle(host, 10, 0.1)
            check(window.attachedSheet == nil && recorded("backup.restore") == 0, "backup: Escape closes the preview and restores nothing")
        } else { check(false, "backup: \(first) opens the restore preview (none opened)") }
        tab(until: { $0 == first }, window, host)
        enter(window); settle(host, 12, 0.1)
        if let sheet = window.attachedSheet {
            for _ in 0..<6 where focusedIn(sheet.contentView) != ["Restore"] { sheet.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
            space(sheet); settle(host, 10, 0.1)
            check(window.attachedSheet == nil && recorded("backup.restore nopass") == 1, "backup: Return opens it again, Tab to Restore and Space restores once and closes (\(recorded("backup.restore")))")
        } else { check(false, "backup: Return on \(first) opens the preview again") }
        // Disconnect asks first.
        confirmFlow(button: "Disconnect…", confirm: "Disconnect", headline: "Disconnect from the synced copy?", ran: "sync.disconnect", window: window, host: host, what: "backup", check: check)
        // Edit opens the connection sheet with the connection there is; Save is held back until a test works.
        tab(until: { $0 == "Edit the connection…" }, window, host)
        space(window); settle(host, 12, 0.1)
        if let sheet = window.attachedSheet {
            let inSheet = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 900)
            check(inSheet.contains { $0.label == "Folder address" && $0.value == "https://sync.example.com/perch-sync" } && inSheet.contains { $0.label == "Username" && $0.value == "perch" },
                  "backup: the connection sheet opens with the folder and the username there are")
            check(inSheet.contains { $0.label == "Password" && $0.subrole == "AXSecureTextField" }, "backup: the password field hides what is typed (\(inSheet.filter { $0.label == "Password" }.map { $0.role + "/" + $0.subrole }))")
            check(button(inSheet, "Save and turn on sync")?.enabled == false, "backup: Save is held back until a test works")
            check(tab(in: sheet, until: "Test connection"), "backup: Tab in the connection sheet reaches Test connection (\(focusedIn(sheet.contentView)))")
            space(sheet); settle(sheet.contentView, 12, 0.1)
            let after = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 900)
            check(recorded("sync.test https://sync.example.com/perch-sync perch") == 1 && says(after, "Works") && button(after, "Save and turn on sync")?.enabled == true,
                  "backup: Space on Test connection tests once, says it works and lets Save be pressed (\(AutomationPictures.recorded.suffix(2)))")
            escape(sheet); settle(host, 10, 0.1)
            check(window.attachedSheet == nil && recorded("sync.save") == 0, "backup: Escape closes the connection sheet and saves nothing")
        } else { check(false, "backup: Space on Edit opens the connection sheet (none opened)") }
        // The switches hand each change on.
        for (name, line) in [("Include keyboard macros in Perch backups, sealed with a passphrase", "backup.includeMacros false"), ("Back up automatically once a day", "backup.automatic false"),
                             ("Sync this Mac", "sync.enabled false")] {
            tab(until: { $0 == name }, window, host)
            space(window); settle(host, 4)
            check(AutomationPictures.recorded.last == line, "backup: Space on \(name) hands it on (\(AutomationPictures.recorded.last ?? "-"))")
        }
        tab(until: { $0 == "Increase backups kept" }, window, host)
        space(window); settle(host, 3)
        check(AutomationPictures.recorded.last == "backup.keep 15", "backup: Increase backups kept asks for 15 (\(AutomationPictures.recorded.last ?? "-"))")
        passphraseFocus(window: window, host: host, check: check)
    }

    /// Whether keyboard focus is in the text field VoiceOver names `label`: the field editor's text field is that one, by its place among the text fields
    /// (the element the walk sees focused for a secure field is an unnamed group round it in this harness).
    private static func fieldFocus(_ label: String, window: NSWindow, host: NSView) -> (ok: Bool, what: String) {
        let editorField = (window.firstResponder as? NSTextView)?.delegate as? NSTextField
        func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        let all = fields(host), axFields = nodes(host).filter { $0.role == "AXTextField" }
        let place = editorField.flatMap { f in all.firstIndex { $0 === f } }
        let named = axFields.firstIndex { $0.label == label }
        return (all.count == axFields.count && place != nil && place == named, "field \(place.map(String.init) ?? "-") of \(all.count), \(label) is \(named.map(String.init) ?? "-")")
    }

    /// Review fix I2: the passphrase item changes what it holds (saved, or a field to type one). Keyboard focus must land on a named control each time:
    /// Change… puts it in the new passphrase field, Cancel and Save in Keychain put it back on Change….
    private static func passphraseFocus(window: NSWindow, host: NSView, check: Check) {
        tab(until: { $0 == "Change the passphrase…" }, window, host)
        space(window); settle(host, 8)
        // A secure field's own element is what holds focus: the field editor's text field is the one named New passphrase. (The element the walk sees as
        // focused is an unnamed group round it in this harness: a VoiceOver hand check.)
        let editorField = (window.firstResponder as? NSTextView)?.delegate as? NSTextField
        func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        let all = fields(host), axFields = nodes(host).filter { $0.role == "AXTextField" }
        let place = editorField.flatMap { f in all.firstIndex { $0 === f } }
        let named = axFields.firstIndex { $0.label == "New passphrase" }
        check(all.count == axFields.count && place != nil && place == named,
              "backup passphrase: Space on Change… puts focus in the New passphrase field (field \(place.map(String.init) ?? "-") of \(all.count), New passphrase is \(named.map(String.init) ?? "-"))")
        tab(until: { $0 == "Cancel changing the passphrase" }, window, host)
        space(window); settle(host, 8)
        check(focused(host) == "Change the passphrase…", "backup passphrase: Cancel puts focus back on Change… (\(focused(host)))")
        tab(until: { $0 == "Change the passphrase…" }, window, host)
        space(window); settle(host, 8)
        _ = type("open sesame", into: "New passphrase", window: window, host: host)
        tab(until: { $0 == "Save in Keychain" }, window, host)
        space(window); settle(host, 8)
        check(AutomationPictures.recorded.last == "backup.savePassphrase 11" && focused(host) == "Change the passphrase…", "backup passphrase: Save in Keychain saves it and puts focus back on Change… (\(focused(host)))")
        tab(until: { $0 == "Forget the passphrase" }, window, host)
        // Before Forget the passphrase is saved: no field to type one, and focus is on Forget (final review: the step must be able to fail).
        let before = nodes(host)
        check(AutomationPictures.backup?.hasSavedPassphrase == true && focused(host) == "Forget the passphrase" && !before.contains { $0.role == "AXTextField" && $0.label == "Passphrase to seal macros" },
              "backup passphrase: before Forget it is saved, there is no Passphrase to seal macros field, and focus is on Forget (\(focused(host)))")
        space(window); settle(host, 8)
        // The demo's Forget clears the saved passphrase, as the real one does, so the item swaps to the field for a new one: focus follows into it.
        let forget = fieldFocus("Passphrase to seal macros", window: window, host: host)
        check(AutomationPictures.recorded.last == "backup.forgetPassphrase" && AutomationPictures.backup?.hasSavedPassphrase == false && forget.ok,
              "backup passphrase: Forget clears the saved flag and focus is in the Passphrase to seal macros field that appears (\(forget.what))")
        // Focus goes into the field only because Forget asked for it: the field coming back later (macros off, then on, the switch in focus) leaves focus
        // where it is. A field that always took focus as it appeared would pass the step above and fail this one.
        tab(until: { $0 == "Include keyboard macros in Perch backups, sealed with a passphrase" }, window, host)
        let switchName = focused(host)
        AutomationPictures.backup?.includeMacros = false; settle(host, 8)
        AutomationPictures.backup?.includeMacros = true; settle(host, 12, 0.1)
        let again = fieldFocus("Passphrase to seal macros", window: window, host: host)
        check(switchName == "Include keyboard macros in Perch backups, sealed with a passphrase" && !again.ok && focused(host) == switchName
              && nodes(host).contains { $0.role == "AXTextField" && $0.label == "Passphrase to seal macros" },
              "backup passphrase: the field coming back (macros off and on) does not take focus from the switch (\(focused(host)); \(again.what))")
    }

    /// The other states: nothing set up, a failure, conflicts (the sheet opens by itself, as before).
    private static func backupStates(check: Check) {
        do {
            let (window, host, _) = fixture(.backupNew, height: 1600)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(says(all, "No backup yet") && says(all, "Sync off"), "backup new: the summary says there is no backup yet and sync is off")
            check(button(all, "Set up the connection…") != nil && !all.contains { $0.label == "Sync this Mac" }, "backup new: sync offers Set up the connection, and no switch yet")
            check(!all.contains { $0.label.hasPrefix("Restore the backup of") }, "backup new: no recent backups are listed")
            tab(until: { $0 == "Set up the connection…" }, window, host)
            space(window); settle(host, 12, 0.1)
            if let sheet = window.attachedSheet {
                let inSheet = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 900)
                check(inSheet.contains { $0.label == "Folder address" && $0.value.isEmpty } && button(inSheet, "Test connection")?.enabled == false,
                      "backup new: the connection sheet opens empty and Test connection waits for an address and a name")
                escape(sheet); settle(host, 10, 0.1)
                check(window.attachedSheet == nil, "backup new: Escape closes it")
            } else { check(false, "backup new: Space on Set up the connection opens the sheet") }
        }
        do {
            let (window, host, _) = fixture(.backupFailed, height: 2400)
            defer { window.contentView = nil; window.close() }
            var all = nodes(host)
            check(says(all, "Sync needs attention") && says(all, "five times in a row"), "backup failed: the card says sync needs attention and what went wrong")
            check(says(all, "The last automatic backup could not be written"), "backup failed: the last backup's failure is read out")
            check(all.contains { $0.label == "Passphrase to seal macros" && $0.subrole == "AXSecureTextField" }, "backup failed: with no saved passphrase there is a secure field for one")
            check(button(all, "Back up now")?.enabled == false, "backup failed: Back up now waits for a passphrase (macros are included)")
            if type("hunter2", into: "Passphrase to seal macros", window: window, host: host) != nil {
                all = nodes(host)
                check(button(all, "Back up now")?.enabled == true && button(all, "Save in Keychain")?.enabled == true, "backup failed: with one typed, Back up now and Save in Keychain can be pressed")
                tab(until: { $0 == "Back up now" }, window, host)
                space(window); settle(host, 4)
                check(AutomationPictures.recorded.last == "backup.now typed", "backup failed: Space on Back up now backs up with the typed passphrase (\(AutomationPictures.recorded.last ?? "-"))")
                tab(until: { $0 == "Save in Keychain" }, window, host)
                space(window); settle(host, 4)
                check(AutomationPictures.recorded.last == "backup.savePassphrase 7", "backup failed: Save in Keychain saves the passphrase typed (\(AutomationPictures.recorded.last ?? "-"))")
            } else { check(false, "backup failed: the passphrase field can be typed in") }
        }
        do {
            let (window, host, _) = fixture(.backupConflicts, height: 1800)
            defer { window.contentView = nil; window.close() }
            settle(host, 10, 0.1)
            if let sheet = window.attachedSheet {
                let inSheet = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 1200)
                check(inSheet.contains { $0.role == "AXGroup" && $0.label == "Which to keep for Keep Awake" } && inSheet.contains { $0.role == "AXGroup" && $0.label == "Which to keep for Scroll mode (all mice)" },
                      "backup conflicts: the sheet opens by itself, each conflict a named choice (\(inSheet.filter { $0.role == "AXGroup" && $0.label.hasPrefix("Which") }.map(\.label)))")
                check(button(inSheet, "Apply choices")?.enabled == false, "backup conflicts: Apply choices waits for a choice for each")
                tab(in: sheet, until: "Keep all of this Mac's")
                space(sheet); settle(sheet.contentView, 6)
                check(button(MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 1200), "Apply choices")?.enabled == true, "backup conflicts: Keep all of this Mac's chooses for each, and Apply can be pressed")
                tab(in: sheet, until: "Apply choices")
                space(sheet); settle(host, 10, 0.1)
                check(AutomationPictures.recorded.last == "sync.resolve global/keepAwake=mine,global/scroll=mine" && window.attachedSheet == nil,
                      "backup conflicts: Apply hands every choice on once and closes (\(AutomationPictures.recorded.last ?? "-"))")
            } else { check(false, "backup conflicts: the conflicts sheet opens by itself, as before (none did)") }
            let all = nodes(host)
            check(says(all, "Two Macs changed the same thing") && button(all, "Review the conflicts") != nil, "backup conflicts: the card says so and Review opens the sheet again")
            tab(until: { $0 == "Review the conflicts" }, window, host)
            space(window); settle(host, 10, 0.1)
            check(window.attachedSheet != nil, "backup conflicts: Space on Review opens the sheet")
            if let sheet = window.attachedSheet { escape(sheet); settle(host, 10, 0.1) }
        }
    }

    /// The number of backups kept is typed: kept exactly as typed one character at a time, read only on Return or when focus leaves, then clamped.
    private static func backupNumber(check: Check) {
        let (window, host, _) = fixture(.backup, height: 2600)
        defer { window.contentView = nil; window.close() }
        guard let ed = type("", into: "Keep the latest automatic backups", window: window, host: host) else { check(false, "typed number: the Backups kept field can be focused"); return }
        check(ed.string == "" && recorded("backup.keep") == 0, "typed number: deleting every digit leaves the field empty and hands nothing on (\"\(ed.string)\")")
        for ch in ["3", "0"] { ed.insertText(ch, replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host, 2) }
        check(ed.string == "30" && recorded("backup.keep") == 0, "typed number: 3 then 0 typed one at a time read 30 and nothing is handed on yet (\"\(ed.string)\")")
        enter(window); settle(host, 3)
        check(AutomationPictures.recorded == ["backup.keep 30"], "typed number: Return hands on 30 once (\(AutomationPictures.recorded))")
        guard let ed2 = type("0", into: "Keep the latest automatic backups", window: window, host: host) else { return }
        check(ed2.string == "0", "typed number: 0, below the least, stays 0 while it is typed (\"\(ed2.string)\")")
        enter(window); settle(host, 3)
        check(AutomationPictures.recorded == ["backup.keep 30", "backup.keep 1"], "typed number: Return clamps it to the least, 1 (\(AutomationPictures.recorded))")
        guard type("999", into: "Keep the latest automatic backups", window: window, host: host) != nil else { return }
        window.makeFirstResponder(nil); settle(host, 4)
        check(AutomationPictures.recorded == ["backup.keep 30", "backup.keep 1", "backup.keep 365"], "typed number: 999 then leaving the field hands on 365, the most (\(AutomationPictures.recorded))")
        guard type("12", into: "Keep the latest automatic backups", window: window, host: host) != nil else { return }
        escape(window); window.makeFirstResponder(nil); settle(host, 4)
        check(AutomationPictures.recorded.count == 4 && AutomationPictures.recorded.last == "backup.keep 12", "typed number: leaving the field also commits (\(AutomationPictures.recorded))")
        // Review fix I4: a click on a button does not take focus on macOS, so a number typed and not yet committed must be committed by the action itself.
        guard type("42", into: "Keep the latest automatic backups", window: window, host: host) != nil, let backUp = button(nodes(host), "Back up now") else { check(false, "typed number: Back up now can be pressed"); return }
        _ = MaterialAccessibilityCheck.performPress(backUp); settle(host, 6)
        // In this order: 42 is handed on BEFORE the backup runs (Task 17: the order assertion the review found missing; `contains` passed either way).
        check(AutomationPictures.recorded.suffix(2) == ["backup.keep 42", "backup.now saved"],
              "typed number: a click on Back up now with 42 typed (no Return) commits 42 first, then backs up (\(AutomationPictures.recorded.suffix(2)))")
        // Review fixes 2: the plus beside the field steps from what is typed, not from the value before it.
        if type("40", into: "Keep the latest automatic backups", window: window, host: host) != nil, let plus = button(nodes(host), "Increase backups kept") {
            _ = MaterialAccessibilityCheck.performPress(plus); settle(host, 6)
            check(AutomationPictures.recorded.last == "backup.keep 41", "typed number: 40 typed (no Return), then a click on Increase, asks for 41 (\(AutomationPictures.recorded.suffix(2)))")
        } else { check(false, "typed number: the plus beside Backups kept can be pressed") }
    }

    // MARK: The sheets (their stand-ins)

    private static func backupSheets(check: Check) {
        do {
            let (window, host, _) = fixture(.backupFirstSync, width: 520, height: 520)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(says(all, "The server has 21 items, last written by MacBook Air"), "first sync: the sheet says what each side has")
            for n in ["Merge both", "Use the synced copy", "Use this Mac", "Decide later"] { check(button(all, n) != nil, "first sync: \(n) is a named button") }
            tabStops(cycle(window, host, check: check, what: "first sync"), names: ["Merge both", "Use the synced copy", "Use this Mac", "Decide later"], what: "first sync", check: check)
            tab(until: { $0 == "Use the synced copy" }, window, host)
            space(window); settle(host, 3)
            check(AutomationPictures.recorded == ["sync.first useSyncedCopy"], "first sync: Space on Use the synced copy answers once with it (\(AutomationPictures.recorded))")
        }
        do {
            let (window, host, _) = fixture(.backupRestore, width: 600, height: 640)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(says(all, "Made on MacBook Air") && says(all, "1 changed") && says(all, "Keep Awake") && says(all, "Mirror"), "restore sheet: what the backup is and what would change are read out")
            labelsHoldVisibleWords(all, what: "restore sheet", minimum: 2, check: check)
            tab(until: { $0 == "Restore" }, window, host)
            space(window); settle(host, 3)
            check(AutomationPictures.recorded == ["backup.restore nopass"], "restore sheet: Space on Restore restores once (\(AutomationPictures.recorded))")
        }
        do {
            let (window, host, _) = fixture(.backupConnection, width: 560, height: 660)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            for n in ["Folder address", "Username", "Password"] { check(all.contains { $0.label == n && ($0.role == "AXTextField") }, "connection sheet: \(n) is a named field") }
            check(all.contains { $0.role == "AXButton" && $0.label == "Custom headers (for a proxy in front of the server)" }, "connection sheet: the headers are behind a named disclosure")
            tabStops(cycle(window, host, check: check, what: "connection sheet"), names: ["Folder address", "Username", "Password", "Test connection", "Cancel"], what: "connection sheet", check: check)
        }
        do {
            let (window, host, _) = fixture(.backupConflictSheet, width: 640, height: 600)
            defer { window.contentView = nil; window.close() }
            let seen = cycle(window, host, check: check, what: "conflict sheet")
            let members = ["Keep this Mac's", "Use the synced copy"]
            check(seen.filter { members.contains($0) }.count == 2, "conflict sheet: each conflict's choice is ONE Tab stop (\(seen.filter { members.contains($0) }.count) for 2 conflicts)")
            tab(until: { members.contains($0) }, window, host)
            right(window); settle(host, 3)
            check(focused(host) == "Use the synced copy" && button(nodes(host), "Apply choices")?.enabled == false, "conflict sheet: the right arrow moves to Use the synced copy without choosing")
            space(window); settle(host, 3)
            check(nodes(host).contains { $0.label == "Use the synced copy" && $0.selected }, "conflict sheet: Space chooses it")
        }
    }

    // MARK: Perch Settings

    private static func perchSettings(check: Check) {
        let (window, host, _) = fixture(.perchSettings, height: 2800)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        if ProcessInfo.processInfo.environment["PERCH_A11Y_DEBUG"] != nil { MaterialAccessibilityCheck.say("  debug groups: \(all.filter { $0.role == "AXGroup" || $0.role.contains("List") || $0.role.contains("Radio") }.map { $0.role + ":" + $0.label })") }
        let groups = ["Appearance", "Menu bar picture", "When Keep Awake is on", "Colour theme", "Palette style", "Font"]
        for g in groups { check(all.contains { $0.role == "AXGroup" && $0.label == g }, "perch settings: \(g) is a named group") }
        for n in ["Show Perch in the Dock while its window is open", "Haptic feedback", "Open Perch at login"] { check(all.contains { $0.label == n && isSwitch($0) }, "perch settings: \(n) is a named switch") }
        for n in ["Open in editor: the configuration file", "Show in Finder: the configuration file", "Reset everything to defaults…"] { check(button(all, n) != nil, "perch settings: \(n) is a named button") }
        check(all.contains { $0.label == "Perch green" && $0.selected } && all.contains { $0.label == "Roboto Flex (Material)" && $0.selected }, "perch settings: the chosen colour and font say they are selected")
        check(all.contains { $0.label == "Keep Awake icon: \(AwakeIconStyle.allCases[1].title)" }, "perch settings: a Keep Awake picture is named for what it is")
        check(says(all, "Granted"), "perch settings: a granted permission says so in words")
        labelsHoldVisibleWords(all, what: "perch settings", minimum: 3, check: check)
        let seen = cycle(window, host, check: check, what: "perch settings")
        // Each set of choices is ONE Tab stop: the stop lands on its chosen member, and no other member of it is a stop.
        let colours = ColourSeed.allCases.map(\.title), fonts = InterfaceFont.pickerChoices.map(\.title), icons = MenuBarIcon.allCases.map(\.title)
        check(seen.filter { colours.contains($0) } == ["Perch green"], "perch settings: the colours are ONE Tab stop, on the chosen one (\(seen.filter { colours.contains($0) }))")
        check(seen.filter { fonts.contains($0) } == ["Roboto Flex (Material)"], "perch settings: the fonts are ONE Tab stop (\(seen.filter { fonts.contains($0) }))")
        check(seen.filter { icons.contains($0) }.count == 1, "perch settings: the menu bar pictures are ONE Tab stop (\(seen.filter { icons.contains($0) }))")
        tabStops(seen, names: ["Show Perch in the Dock while its window is open", "Haptic feedback", "Open Perch at login", "Reset everything to defaults…", "Perch green", "Vivid"], what: "perch settings", check: check)
        // The arrows move focus without choosing; Space chooses the one in focus.
        tab(until: { $0 == "Perch green" }, window, host)
        right(window); settle(host, 4)
        check(focused(host) == "System accent" && AutomationPictures.recorded.isEmpty, "perch settings: the right arrow moves focus to System accent and chooses nothing (\(focused(host)), \(AutomationPictures.recorded))")
        right(window); settle(host, 4)
        space(window); settle(host, 4)
        check(AutomationPictures.recorded == ["settings.colour violet"] && nodes(host).contains { $0.label == "Violet" && $0.selected }, "perch settings: Space chooses Violet, once, and it says it is selected (\(AutomationPictures.recorded))")
        tab(until: { $0 == "Roboto Flex (Material)" }, window, host)
        down(window); settle(host, 4)
        enter(window); settle(host, 4)
        check(AutomationPictures.recorded.last?.hasPrefix("settings.font ") == true && AutomationPictures.recorded.last != "settings.font robotoFlex", "perch settings: Down then Return chooses the next font (\(AutomationPictures.recorded.last ?? "-"))")
        tab(until: { icons.contains($0) }, window, host)
        right(window); settle(host, 4)
        space(window); settle(host, 4)
        check(AutomationPictures.recorded.last == "settings.menuBarIcon \(MenuBarIcon.allCases[1].rawValue)", "perch settings: Right then Space chooses the second menu bar picture (\(AutomationPictures.recorded.last ?? "-"))")
        for (name, line) in [("Show Perch in the Dock while its window is open", "settings.dock false"), ("Haptic feedback", "settings.haptics false")] {
            tab(until: { $0 == name }, window, host)
            space(window); settle(host, 4)
            check(AutomationPictures.recorded.last == line, "perch settings: Space on \(name) hands it on (\(AutomationPictures.recorded.last ?? "-"))")
        }
        tab(until: { $0 == "Open in editor: the configuration file" }, window, host)
        space(window); settle(host, 3)
        check(AutomationPictures.recorded.last == "settings.openConfig", "perch settings: Space on Open in editor opens the file (recorded)")
        confirmFlow(button: "Reset everything to defaults…", confirm: "Reset", headline: "Reset all settings and buttons?", ran: "settings.reset", window: window, host: host, what: "perch settings", check: check)
    }

    /// Missing permissions, another app running, and open at login waiting for approval; the login switch keeps focus as that line comes and goes.
    private static func perchSettingsMissing(check: Check) {
        let (window, host, _) = fixture(.perchSettingsMissing, height: 2800)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(says(all, "Logi Options+ is running and may handle the same buttons."), "perch settings missing: the other app is named on a card")
        for n in ["Open Settings for Input Monitoring", "Open Settings for Screen Recording"] { check(button(all, n) != nil, "perch settings missing: \(n) is a named button") }
        check(button(all, "Open Settings for Accessibility") == nil, "perch settings missing: a granted permission offers no button")
        check(says(all, "Not granted"), "perch settings missing: a missing permission says so in words")
        check(switchIsOn(all, "Open Perch at login") == true && says(all, "macOS needs you to approve this in Login Items.") && button(all, "Open Login Items") != nil,
              "perch settings missing: login waiting for approval says so, with Open Login Items")
        tab(until: { $0 == "Open Settings for Input Monitoring" }, window, host)
        space(window); settle(host, 3)
        check(AutomationPictures.recorded == ["settings.permission inputMonitoring"], "perch settings missing: Space opens that permission's pane (recorded, System Settings does not open) (\(AutomationPictures.recorded))")
        tab(until: { $0 == "Open Login Items" }, window, host)
        enter(window); settle(host, 3)
        check(AutomationPictures.recorded.last == "settings.loginItems", "perch settings missing: Return on Open Login Items opens them (recorded)")
        tab(until: { $0 == "Open Perch at login" }, window, host)
        space(window); settle(host, 6)
        check(focused(host) == "Open Perch at login" && switchIsOn(nodes(host), "Open Perch at login") == false && button(nodes(host), "Open Login Items") == nil,
              "perch settings missing: Space turns login off, the approval line goes, and focus stays on the switch (\(focused(host)))")
        space(window); settle(host, 6)
        check(focused(host) == "Open Perch at login" && AutomationPictures.recorded.suffix(2) == ["settings.login false", "settings.login true"],
              "perch settings missing: Space again turns it on and focus is still on it (\(focused(host)), \(AutomationPictures.recorded.suffix(2)))")
    }

    // MARK: Macros

    private static func macros(check: Check) {
        let (window, host, store) = fixture(.macros, height: 3000)
        defer { window.contentView = nil; window.close() }
        var all = nodes(host)
        for n in ["Sign-off", "Zoom mute", "Paste three times"] { check(button(all, n) != nil, "macros: \(n) is a named item in the list") }
        check(all.contains { $0.label == "Sign-off" && $0.selected }, "macros: the macro being edited says it is selected")
        let buttons = ["New macro", "Duplicate Sign-off", "Delete Sign-off", "Add Step to Sign-off", "Clear the steps of Sign-off", "Record into Sign-off", "Test Sign-off",
                       "Remove step 1", "Add a step below step 1", "Capture the key for step 3", "Stop All Macros"]
        for n in buttons { check(button(all, n) != nil, "macros: \(n) is a named button") }
        check(button(all, "Stop All Macros")?.enabled == false, "macros: Stop All Macros is held back while nothing plays")
        for n in ["Name", "Step 1, text to type", "Step 2, wait in ms"] { check(all.contains { $0.label == n && $0.role == "AXTextField" }, "macros: \(n) is a named field") }
        for n in ["When used", "If it is already playing", "Step 1, type", "Step 3, key action"] { check(control(all, n) != nil, "macros: \(n) is named (\(control(all, n)?.role ?? "-"))") }
        check(button(all, "Step 3, key, A") != nil, "macros: a step's key button says the step and the key (\(all.filter { $0.label.hasPrefix("Step 3, key") }.map(\.label)))")
        check(all.contains { $0.label == "Keep my timing" && isSwitch($0) }, "macros: Keep my timing is a named checkbox")
        labelsHoldVisibleWords(all, what: "macros", minimum: 10, check: check)
        let seen = cycle(window, host, check: check, what: "macros")
        tabStops(seen, names: buttons.filter { $0 != "Stop All Macros" } + ["Sign-off", "Zoom mute", "Name", "When used", "Step 1, type", "Step 2, wait in ms", "Keep my timing"], what: "macros", check: check)
        // Record and Test: ONE button each whose words follow; focus stays on it.
        tab(until: { $0 == "Record into Sign-off" }, window, host)
        space(window); settle(host, 6)
        check(focused(host) == "Stop recording into Sign-off" && AutomationPictures.recorded == ["macro.record Sign-off"], "macros: Space on Record starts it (recorded, no key is heard) and focus stays on it, now Stop (\(focused(host)))")
        space(window); settle(host, 6)
        check(focused(host) == "Record into Sign-off" && AutomationPictures.recorded.last == "macro.stopRecording Sign-off", "macros: Space again stops it and focus is still on Record (\(focused(host)))")
        tab(until: { $0 == "Test Sign-off" }, window, host)
        space(window); settle(host, 4)
        check(focused(host).hasPrefix("Starting in ") && focused(host).hasSuffix("Cancel the test of Sign-off"), "macros: Space on Test counts down and focus stays on it (\(focused(host)))")
        space(window); settle(host, 4)
        check(focused(host) == "Test Sign-off" && recorded("macro.play") == 0, "macros: Space again cancels it, nothing plays, focus is still on Test (\(focused(host)))")
        // A wait is typed one character at a time and read on Return (and on leaving the field), then clamped.
        func wait(_ i: Int) -> Int? { if case .wait(let ms) = store.config.macroList[0].steps[i].content { return ms }; return nil }
        if let ed = type("25", into: "Step 2, wait in ms", window: window, host: host) {
            ed.insertText("0", replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host, 3)
            check(ed.string == "250" && wait(1) == 100, "macros: 2, 5, 0 typed one at a time read 250 and the step still waits 100 (\"\(ed.string)\", \(wait(1) ?? -1))")
            enter(window); settle(host, 4)
            check(wait(1) == 250, "macros: Return keeps 250 ms (\(wait(1) ?? -1))")
        } else { check(false, "macros: the wait field can be typed in") }
        if type("1", into: "Step 2, wait in ms", window: window, host: host) != nil {
            window.makeFirstResponder(nil); settle(host, 4)
            check(wait(1) == MacroLimits.minWaitMilliseconds, "macros: 1, below the least, is clamped to \(MacroLimits.minWaitMilliseconds) ms when focus leaves (\(wait(1) ?? -1))")
        }
        // The Add Step menus: every kind, and a step added below a given one lands there.
        if let add = PresentingPictures.menus["Add Step to Sign-off"] {
            let ids = add.entries().flattenedIDs()
            check(ids == ["key", "text", "wait", "mouse", "scroll", "action"], "macros: Add Step offers the six kinds (\(ids))")
            let before = store.config.macroList[0].steps.count
            for id in ids { add.choose(id) }
            settle(host, 6)
            let kinds = store.config.macroList[0].steps.suffix(6).map { "\($0.content)".prefix(4) }
            check(store.config.macroList[0].steps.count == before + 6, "macros: choosing each adds that step at the end (\(before) to \(store.config.macroList[0].steps.count), \(kinds))")
        } else { check(false, "macros: the Add Step menu registered itself") }
        if let below = PresentingPictures.menus["Add a step below step 1"] {
            below.choose("wait"); settle(host, 6)
            check(wait(1) == 100, "macros: Add a step below step 1, Wait, puts a 100 ms wait second")
        } else { check(false, "macros: a step's Add below menu registered itself") }
        // Choosing another macro, New, and Delete with its Undo.
        tab(until: { $0 == "Zoom mute" }, window, host)
        space(window); settle(host, 6)
        all = nodes(host)
        check(all.contains { $0.label == "Zoom mute" && $0.selected } && button(all, "Test Zoom mute") != nil, "macros: Space on Zoom mute opens it in the editor")
        let count = store.config.macroList.count
        tab(until: { $0 == "New macro" }, window, host)
        space(window); settle(host, 6)
        check(store.config.macroList.count == count + 1 && nodes(host).contains { $0.label == "New macro" && $0.selected && $0.role == "AXButton" && $0.value.contains("not used") },
              "macros: Space on New makes one and opens it (\(count) to \(store.config.macroList.count))")
        let list = store.config.macroList
        tab(until: { $0 == "Delete New macro" }, window, host)
        space(window); settle(host, 6)
        check(store.config.macroList.count == list.count - 1, "macros: Space on Delete removes it (\(list.count) to \(store.config.macroList.count))")
        ToastCenter.shared.snackbars.performAction(); settle(host, 6)
        check(store.config.macroList == list, "macros: the snackbar's Undo puts it back as it was")
        // The repeat count is a typed number too.
        tab(until: { $0 == "Paste three times" }, window, host)
        space(window); settle(host, 6)
        if type("7", into: "Times to repeat, times", window: window, host: host) != nil {
            check(store.config.macroList[2].repeatCount == 3, "macros: the repeat count is not changed while it is typed")
            enter(window); settle(host, 4)
            check(store.config.macroList[2].repeatCount == 7, "macros: Return keeps 7 (\(store.config.macroList[2].repeatCount))")
        } else { check(false, "macros: the repeat count can be typed in") }
        check(button(nodes(host), "Increase times to repeat") != nil, "macros: the repeat count has a named minus and plus")
        // Review fix I4: a typed repeat count not yet committed is committed when another macro is clicked (and by a click on Test).
        if type("9", into: "Times to repeat, times", window: window, host: host) != nil, let other = button(nodes(host), "Sign-off") {
            _ = MaterialAccessibilityCheck.performPress(other); settle(host, 8)
            check(store.config.macroList[2].repeatCount == 9, "macros: 9 typed (no Return), then a click on another macro, keeps 9 (\(store.config.macroList[2].repeatCount))")
        } else { check(false, "macros: the repeat count can be typed and another macro clicked") }
        if type("320", into: "Step 2, wait in ms", window: window, host: host) != nil, let test = button(nodes(host), "Test Sign-off") {
            _ = MaterialAccessibilityCheck.performPress(test); settle(host, 6)
            check(wait(1) == 320, "macros: 320 typed (no Return), then a click on Test, is the wait the test plays (\(wait(1) ?? -1))")
            if let cancel = nodes(host).first(where: { $0.role == "AXButton" && $0.label.hasSuffix("Cancel the test of Sign-off") }) { _ = MaterialAccessibilityCheck.performPress(cancel); settle(host, 4) }
        } else { check(false, "macros: the wait can be typed and Test clicked") }

        let (w2, h2, _) = fixture(.macrosRunning, height: 3000)
        defer { w2.contentView = nil; w2.close() }
        let run = nodes(h2)
        check(button(run, "Stop All Macros")?.enabled == true && says(run, "Playing"), "macros playing: Stop All Macros can be pressed and the playing one says so")
        check(button(run, "Stop Sign-off") != nil && says(run, "Accessibility permission is needed to send keys and clicks."), "macros playing: Test is Stop, and the missing permission is said")
        tab(until: { $0 == "Stop All Macros" }, w2, h2)
        space(w2); settle(h2, 3)
        check(AutomationPictures.recorded == ["macro.stopAll"], "macros playing: Space on Stop All Macros stops them (recorded, nothing was playing) (\(AutomationPictures.recorded))")

        let (w3, h3, _) = fixture(.macrosEmpty, height: 1000)
        defer { w3.contentView = nil; w3.close() }
        let none = nodes(h3)
        check(says(none, "No macros yet") && button(none, "Duplicate")?.enabled == false && button(none, "Delete")?.enabled == false, "macros empty: the page says how to make one, Duplicate and Delete are held back")
    }

    /// Review fixes 2 (R1): a number being typed in a step belongs to THAT step. Removing or moving the step, or deleting the macro, while a number in it is
    /// typed and not committed (a click does not take focus) must never write it into another step.
    private static func macroStepEdits(check: Check) {
        do {
            let (window, host, store) = fixture(.macros, height: 3000)
            defer { window.contentView = nil; window.close() }
            let before = store.config.macroList[0].steps
            if type("77", into: "Step 2, wait in ms", window: window, host: host) != nil, let remove = button(nodes(host), "Remove step 2") {
                _ = MaterialAccessibilityCheck.performPress(remove); settle(host, 8)
                window.makeFirstResponder(nil); settle(host, 4)
                let now = store.config.macroList[0].steps
                check(now.count == 2 && now[0] == before[0] && now[1] == before[2], "step edits: 77 typed in step 2, then a click on Remove step 2, removes it and leaves step 3 as it was (\(now.map { "\($0.content)" }))")
            } else { check(false, "step edits: the wait can be typed and Remove clicked") }
        }
        do {
            let (window, host, store) = fixture(.macros, height: 3000)
            defer { window.contentView = nil; window.close() }
            let before = store.config.macroList[0].steps
            if type("88", into: "Step 2, wait in ms", window: window, host: host) != nil,
               // The row's Move up and Move down (VoiceOver's actions) are carried by each control of the row: take them from its type menu.
               let row = nodes(host).first(where: { $0.label == "Step 2, type" }),
               let actions = MaterialAccessibilityCheck.object(row.element, "accessibilityCustomActions") as? [NSAccessibilityCustomAction],
               let down = actions.first(where: { $0.name == "Move down" }) {
                _ = down.handler?() ?? (down.target.map { _ = $0.perform(down.selector, with: down) } != nil)
                settle(host, 8)
                window.makeFirstResponder(nil); settle(host, 4)
                let now = store.config.macroList[0].steps
                var moved = false
                if now.count == 3, case .wait(let ms) = now[2].content { moved = ms == 88 }
                check(now.count == 3 && now[0] == before[0] && now[1] == before[2] && moved, "step edits: 88 typed in step 2, then Move down, moves that wait (with 88) under the key and leaves the key as it was (\(now.map { "\($0.content)" }))")
            } else { check(false, "step edits: the wait can be typed and step 2 moved down (\(nodes(host).filter { MaterialAccessibilityCheck.object($0.element, "accessibilityCustomActions") is [NSAccessibilityCustomAction] && !((MaterialAccessibilityCheck.object($0.element, "accessibilityCustomActions") as? [NSAccessibilityCustomAction]) ?? []).isEmpty }.map { $0.role + ":" + $0.label }))") }
        }
        do {
            let (window, host, store) = fixture(.macros, height: 3000)
            defer { window.contentView = nil; window.close() }
            // The macro after Sign-off gets a wait as its step 2 too, so a stray "step 2 is a 66 ms wait" has somewhere to land (final review: the step
            // must be able to fail; the demo's other macros have no wait).
            store.config.macroList[1].steps[1] = .wait(500); settle(host, 4)
            let others = Array(store.config.macroList.dropFirst())
            func waits(_ list: [PerchMacro]) -> [Int] { list.flatMap(\.steps).compactMap { if case .wait(let ms) = $0.content { return ms }; return nil } }
            if type("66", into: "Step 2, wait in ms", window: window, host: host) != nil, let delete = button(nodes(host), "Delete Sign-off") {
                _ = MaterialAccessibilityCheck.performPress(delete); settle(host, 8)
                window.makeFirstResponder(nil); settle(host, 4)
                let now = store.config.macroList
                check(now.map(\.id) == others.map(\.id) && zip(now, others).allSatisfy { $0 == $1 },
                      "step edits: 66 typed, then a click on Delete Sign-off, leaves the other macros exactly as they were (\(now.map { "\($0.name): \($0.steps.map { "\($0.content)" })" }))")
                check(!waits(now).contains(66) && waits(now) == waits(others), "step edits: the 66 typed into the deleted macro landed nowhere else (waits now \(waits(now)), before \(waits(others)))")
            } else { check(false, "step edits: the wait can be typed and Delete clicked") }
        }
        // Task 17 (15b review): a wait typed and not committed, then the step's type changed with its menu (a click, which does not take focus), must not
        // turn the step back into a wait when the field goes away.
        do {
            let (window, host, store) = fixture(.macros, height: 3000)
            defer { window.contentView = nil; window.close() }
            MaterialPopupWindow.screenOverride = CGRect(x: -20000, y: -20000, width: 1440, height: 900)
            defer { MaterialPopupWindow.screenOverride = nil; for p in MaterialPopupWindow.open { p.close() } }
            if type("99", into: "Step 2, wait in ms", window: window, host: host) != nil, let menu = nodes(host).first(where: { $0.label == "Step 2, type" }) {
                _ = MaterialAccessibilityCheck.performPress(menu); settle(host, 6)
                if let content = MaterialPopupWindow.open.first?.panel.contentView,
                   let item = MaterialAccessibilityCheck.walk(content).first(where: { $0.label == "Press a key" && $0.role == NSAccessibility.Role.button.rawValue }) {
                    _ = MaterialAccessibilityCheck.performPress(item); settle(host, 8)
                    window.makeFirstResponder(nil); settle(host, 4)
                    let content = store.config.macroList[0].steps[1].content
                    var isKey = false
                    if case .key = content { isKey = true }
                    check(isKey, "step edits: 99 typed in step 2's wait, then its type changed to Press a key with the menu, the step stays a key (\(content))")
                } else { check(false, "step edits: step 2's type menu opens its list with Press a key (\(MaterialPopupWindow.open.count) open)") }
            } else { check(false, "step edits: the wait can be typed and step 2's type menu found") }
        }
    }

    // MARK: Typing Test

    private static func typing(check: Check) {
        let defaultsBefore = UserDefaults.standard.data(forKey: "typingTest.options"), keyboardBefore = UserDefaults.standard.object(forKey: "typingTest.showKeyboard") as? Bool
        let (window, host, _) = fixture(.typing, height: 2200)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        for g in ["Time", "Words"] { check(all.contains { $0.role == "AXGroup" && $0.label == g }, "typing: \(g) is a named group") }
        for n in ["Numbers", "Punctuation", "Symbols", "Adaptive", "Show keyboard"] { check(all.contains { $0.label == n && isSwitch($0) }, "typing: \(n) is a named checkbox") }
        check(button(all, "New test") != nil, "typing: New test is a named button")
        check(says(all, "Time left"), "typing: the live numbers are read out")
        // The page shows nine buttons with words here: New test, and the four members each of the Time and Words button groups (whose members carry
        // their shown words since MX4 Task 14). The start button is shown only while the test has no focus, and it has it.
        check(labelsHoldVisibleWords(all, what: "typing", minimum: 1, check: check) == 9, "typing: and that is every button with words on the page (New test and the 8 group members)")
        // Review fix I3: the passage itself reaches VoiceOver (its words are the name or the value of the element that draws it).
        let passage = String((AutomationPictures.typing?.windowText ?? []).prefix(24))
        check(passage.count == 24 && all.contains { $0.label.contains(passage) || $0.value.contains(passage) }, "typing: VoiceOver reads the passage (\"\(passage)\")")
        let seen = cycle(window, host, check: check, what: "typing")
        let times = ["15 s", "30 s", "60 s", "120 s"], words = ["10", "25", "50", "100"]
        check(seen.filter { times.contains($0) }.count == 1 && seen.filter { words.contains($0) }.count == 1, "typing: each limit group is ONE Tab stop (\(seen.filter { times.contains($0) || words.contains($0) }))")
        tabStops(seen, names: ["Numbers", "Show keyboard", "New test"], what: "typing", check: check)
        // Tab is not a trap: with the test holding focus, Tab moves on to a named control.
        func catcher(_ v: NSView) -> NSView? { if String(describing: Swift.type(of: v)).contains("CatcherView") { return v }; for s in v.subviews { if let c = catcher(s) { return c } }; return nil }
        if let c = catcher(host), window.makeFirstResponder(c) {
            settle(host, 3)
            key(window, "\t", 48); settle(host, 4)
            check(window.firstResponder !== c && focused(host) != "-" && focused(host) != "Content", "typing: Tab while the test has focus moves keyboard focus on, to \(focused(host)) (the test is not a keyboard trap)")
        } else { check(false, "typing: the test's key view can take focus") }
        // The time limits: Right moves, Space chooses.
        tab(until: { times.contains($0) }, window, host)
        right(window); settle(host, 3)
        space(window); settle(host, 4)
        check(AutomationPictures.typing?.options.limit == .seconds60, "typing: Right then Space in Time chooses 60 s (\(String(describing: AutomationPictures.typing?.options.limit)))")
        tab(until: { $0 == "Numbers" }, window, host)
        space(window); settle(host, 4)
        check(AutomationPictures.typing?.options.numbers == true, "typing: Space on Numbers ticks it")
        check(focused(host) == "Numbers", "typing: and keyboard focus stays on Numbers (an option does not pull focus into the test) (\(focused(host)))")
        check(UserDefaults.standard.data(forKey: "typingTest.options") == defaultsBefore && (UserDefaults.standard.object(forKey: "typingTest.showKeyboard") as? Bool) == keyboardBefore,
              "typing: a demo test writes none of the saved options")

        let (w2, h2, _) = fixture(.typingResults, height: 2600)
        defer { w2.contentView = nil; w2.close() }
        let done = nodes(h2)
        labelsHoldVisibleWords(done, what: "typing results", minimum: 3, check: check)
        check(says(done, "WPM") && says(done, "Accuracy") && button(done, "Next test") != nil && says(done, "Keys you missed"), "typing results: the result, its keys and Next test are read out")
        check(done.contains { $0.label.contains("words a minute") }, "typing results: each test in the history is one line VoiceOver reads whole")
        tab(until: { $0 == "Clear history" }, w2, h2)
        space(w2); settle(h2, 4)
        check(AutomationPictures.typing?.store.history.isEmpty == true, "typing results: Clear history empties it (in the demo, nothing is written)")
        tab(until: { $0 == "Next test" }, w2, h2)
        enter(w2); settle(h2, 4)
        check(AutomationPictures.typing?.phase == .ready, "typing results: Return on Next test starts a new one")
    }

    // MARK: Welcome

    private static func welcome(check: Check) {
        let (window, host, _) = fixture(.welcome, width: 540, height: 760)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(all.contains { $0.role == "AXHeading" && $0.label == "Welcome to Perch" }, "welcome: the title is a heading")
        for n in ["Allow… for Input Monitoring", "Allow… for Screen Recording", "Start Using Perch"] { check(button(all, n) != nil, "welcome: \(n) is a named button") }
        check(button(all, "Allow… for Accessibility") == nil && says(all, "Granted"), "welcome: a granted permission says so and offers no button")
        check(all.contains { $0.label == "Start at login" && isSwitch($0) }, "welcome: Start at login is a named switch")
        labelsHoldVisibleWords(all, what: "welcome", minimum: 3, check: check)
        tabStops(cycle(window, host, check: check, what: "welcome"), names: ["Allow… for Input Monitoring", "Allow… for Screen Recording", "Start at login", "Start Using Perch"], what: "welcome", check: check)
        tab(until: { $0 == "Allow… for Input Monitoring" }, window, host)
        space(window); settle(host, 3)
        check(AutomationPictures.recorded == ["welcome.allow inputMonitoring"], "welcome: Space on Allow asks for that permission (recorded, macOS is not asked) (\(AutomationPictures.recorded))")
        tab(until: { $0 == "Start at login" }, window, host)
        space(window); settle(host, 4)
        check(AutomationPictures.recorded.last == "welcome.login false" && focused(host) == "Start at login", "welcome: Space on Start at login hands it on, focus stays (\(AutomationPictures.recorded.last ?? "-"))")
        tab(until: { $0 == "Start Using Perch" }, window, host)
        enter(window); settle(host, 3)
        check(AutomationPictures.recorded.last == "welcome.done", "welcome: Return on Start Using Perch closes the window (recorded)")

        let (w2, h2, _) = fixture(.welcomeMissing, width: 540, height: 760)
        defer { w2.contentView = nil; w2.close() }
        let missing = nodes(h2)
        check(button(missing, "Continue Without Accessibility") != nil && says(missing, "Without Accessibility, Perch cannot remap anything.") && button(missing, "Allow… for Accessibility") != nil,
              "welcome missing: the button says it goes on without Accessibility, and why it matters")
        check(says(missing, "Logi Options+ is running"), "welcome missing: Logi Options+ running is said on a card")
    }

    // MARK: Focus rings

    private static func screenFrame(_ node: Node) -> NSRect? {
        let sel = NSSelectorFromString("accessibilityFrame")
        guard node.element.responds(to: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSRect
        return unsafeBitCast(node.element.method(for: sel), to: Getter.self)(node.element, sel)
    }

    private static func picture(_ node: Node, window: NSWindow, host: NSView) -> (width: Int, height: Int, pixels: [UInt8])? {
        guard let screen = screenFrame(node) else { return nil }
        let inWindow = window.convertFromScreen(screen)
        let frame = CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height).insetBy(dx: -10, dy: -10)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        let x0 = max(Int(frame.minX * scale), 0), x1 = min(Int(frame.maxX * scale), rep.pixelsWide - 1)
        let y0 = max(Int(frame.minY * scale), 0), y1 = min(Int(frame.maxY * scale), rep.pixelsHigh - 1)
        guard x1 > x0, y1 > y0 else { return nil }
        var out: [UInt8] = []
        for y in y0...y1 {
            for x in x0...x1 {
                let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                out.append(UInt8((c?.redComponent ?? 0) * 255)); out.append(UInt8((c?.greenComponent ?? 0) * 255)); out.append(UInt8((c?.blueComponent ?? 0) * 255))
            }
        }
        return (x1 - x0 + 1, y1 - y0 + 1, out)
    }

    /// Tabs to the control named `name` and counts the pixels around it that change a long way in colour as it takes real keyboard focus (the ring is a 3
    /// point line against the surface; a state layer only tints).
    private static func ringMoved(_ name: String, in window: NSWindow, host: NSView) -> Int? {
        func target() -> Node? { nodes(host).first { $0.label == name && $0.role != "AXStaticText" && $0.role != "AXGroup" } }
        guard let before = target(), let was = picture(before, window: window, host: host) else { return nil }
        guard tab(until: { $0 == name }, window, host) else { return nil }
        settle(host, 4)
        guard let now = target(), let with = picture(now, window: window, host: host), with.width == was.width, with.height == was.height else { return nil }
        var moved = 0
        for i in stride(from: 0, to: with.pixels.count, by: 3) {
            let d = abs(Int(with.pixels[i]) - Int(was.pixels[i])) + abs(Int(with.pixels[i + 1]) - Int(was.pixels[i + 1])) + abs(Int(with.pixels[i + 2]) - Int(was.pixels[i + 2]))
            if d > 120 { moved += 1 }
        }
        return moved
    }

    private static func ringDrawn(_ name: String, in window: NSWindow, host: NSView, what: String, check: Check) {
        let moved = ringMoved(name, in: window, host: host)
        check((moved ?? 0) >= 150, "\(what): the focus ring of \(name) is drawn with real keyboard focus (\(moved.map(String.init) ?? "not reached") pixels changed a long way)")
    }

    private static func focusRings(check: Check) {
        // The probe must be able to fail: a focusable control with no ring moves almost nothing.
        let probe = VStack(spacing: 24) {
            Button("No ring here") {}.buttonStyle(.plain).focusEffectDisabled().padding(10)
            MaterialButton(title: "Ring here", style: .tonal) {}
        }.padding(40)
        let (pw, ph) = window(AnyView(probe), width: 320, height: 240)
        let none = ringMoved("No ring here", in: pw, host: ph), some = ringMoved("Ring here", in: pw, host: ph)
        pw.contentView = nil; pw.close()
        check(none != nil && (none ?? 999) < 150, "ring probe: a focusable control with no ring is told apart (\(none.map(String.init) ?? "not reached") pixels changed)")
        check((some ?? 0) >= 150, "ring probe: and a Material button with its ring is seen (\(some.map(String.init) ?? "not reached"))")
        do {
            let (window, host, _) = fixture(.automation, height: 3200)
            defer { window.contentView = nil; window.close() }
            for n in ["Allow automation", "Copy perch state", "Make perch available in Terminal", "Every command"] { ringDrawn(n, in: window, host: host, what: "automation", check: check) }
        }
        do {
            let (window, host, _) = fixture(.backup, height: 2600)
            defer { window.contentView = nil; window.close() }
            for n in ["Back up now", "See changes for QK Alice Duo", "Increase backups kept", "Keep the latest automatic backups", "What is backed up and synced"] { ringDrawn(n, in: window, host: host, what: "backup", check: check) }
        }
        do {
            let (window, host, _) = fixture(.perchSettings, height: 2800)
            defer { window.contentView = nil; window.close() }
            for n in ["Perch green", "Roboto Flex (Material)", MenuBarIcon.allCases[0].title, "Open Perch at login"] { ringDrawn(n, in: window, host: host, what: "perch settings", check: check) }
        }
        do {
            let (window, host, _) = fixture(.macros, height: 3000)
            defer { window.contentView = nil; window.close() }
            for n in ["Sign-off", "Record into Sign-off", "Test Sign-off", "Step 1, type", "Remove step 1", "Step 2, wait in ms"] { ringDrawn(n, in: window, host: host, what: "macros", check: check) }
        }
        do {
            let (window, host, _) = fixture(.typing, height: 2200)
            defer { window.contentView = nil; window.close() }
            for n in ["Numbers", "New test"] { ringDrawn(n, in: window, host: host, what: "typing", check: check) }
        }
        do {
            let (window, host, _) = fixture(.welcome, width: 540, height: 760)
            defer { window.contentView = nil; window.close() }
            for n in ["Start Using Perch", "Allow… for Input Monitoring", "Start at login"] { ringDrawn(n, in: window, host: host, what: "welcome", check: check) }
        }
    }

    // MARK: Increase Contrast and Reduce Motion

    private static func contrast(check: Check) {
        check(highScheme[.onSurfaceVariant] != scheme[.onSurfaceVariant] && highScheme[.outline] != scheme[.outline], "contrast: the scheme these pages are drawn with here is the high contrast one")
        for (screen, label, minimum) in [(MaterialSnapshot.ShellScreen.automation, "automation", 5), (.backup, "backup", 15), (.perchSettings, "perch settings", 3), (.macros, "macros", 10), (.typingResults, "typing results", 3)] {
            let (window, host, _) = fixture(screen, height: 3200, high: true) { view in
                AnyView(view.environment(\.materialReduceMotionOverride, true).environment(\._colorSchemeContrast, .increased))
            }
            defer { window.contentView = nil; window.close() }
            let seen = cycle(window, host, check: check, what: "\(label) (high contrast)")
            check(!seen.contains("-") && seen.count > 6, "\(label), Reduce Motion and Increase Contrast (high scheme): lays out, and every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed of \(seen.count))")
            labelsHoldVisibleWords(nodes(host), what: "\(label) (high contrast)", minimum: minimum, check: check)
            if screen == .backup { ringDrawn("Back up now", in: window, host: host, what: "backup (high contrast)", check: check) }
            if screen == .perchSettings { ringDrawn("Perch green", in: window, host: host, what: "perch settings (high contrast)", check: check) }
        }
    }
}
