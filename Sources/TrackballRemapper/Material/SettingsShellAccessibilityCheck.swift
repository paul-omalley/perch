import AppKit
import RemapperCore
import SwiftUI

/// The settings shell's part of `--material-a11y-check` (Task 11): the real `SettingsShell` with demo data, drawn in process in a key window that is never on
/// screen, driven with real key events (Tab, Shift-Tab, the arrows, Return, Escape), at the widths 640, 900, 1280 and 1700. It checks the three columns are
/// named groups for VoiceOver, that the navigation is one Tab stop whose arrows rove without choosing, that Return chooses and the back button goes back, that
/// Command-K's search view keeps focus in its field (Tab and Shift-Tab stay there) and gives it back when Escape closes it, that the side sheet (640) keeps Tab
/// and Shift-Tab inside itself in both directions, and that the supporting pane (1280) is reachable. Same isolation as the rest of the check: a throwaway
/// store with no file behind it, inert actions, nothing started, nothing written.
@MainActor
enum SettingsShellAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
    private static let tab = ("\t", UInt16(48)), escape = ("\u{1B}", UInt16(53)), returnKey = ("\r", UInt16(36))

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("settings shell (Task 11; the real shell, real key events):")
        GlassPictures.off = true
        defer { GlassPictures.off = false }
        for width in MaterialSnapshot.shellWidths { landmarksAndRoving(width: width, check: check) }
        searchView(check: check)
        sideSheet(check: check)
        supportingPane(check: check)
        observation(check: check)
        return failures
    }

    // MARK: Helpers

    private static func window(_ view: AnyView, width: CGFloat, height: CGFloat = 800) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: AnyView(view.perchWindowRoot(scheme: scheme)))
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

    private static func key(_ window: NSWindow, _ chars: String, _ code: UInt16, shift: Bool = false, function: Bool = false) {
        var flags: NSEvent.ModifierFlags = function ? [.function, .numericPad] : []
        if shift { flags.insert(.shift) }
        let typed = shift && code == 48 ? "\u{19}" : chars        // Shift-Tab is backtab
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: typed, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }

    /// Tab as a person presses it, the way the dialog check does it: in a text field the field's editor takes the real key (so the search view's trap is
    /// what is tested); elsewhere the window moves to the next key view, the call a Tab key makes (a Tab key event sent to a window that is never on screen
    /// is not turned into that call, so sending one there proves nothing).
    private static func press(tab window: NSWindow, back: Bool) {
        if window.firstResponder is NSText { key(window, tab.0, tab.1, shift: back) }
        else { if back { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }; RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
    }

    private static func nodes(_ host: NSView) -> [MaterialAccessibilityCheck.Node] { MaterialAccessibilityCheck.walk(host, limit: 4000) }
    private static func focused(_ host: NSView) -> [String] { nodes(host).filter { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }.map(\.label) }

    /// Presses Tab (or Shift-Tab) `count` times and returns the focused labels seen after each press, in order.
    private static func walkTab(_ window: NSWindow, _ host: NSView, count: Int, back: Bool = false) -> [[String]] {
        var seen: [[String]] = []
        for _ in 0..<count {
            press(tab: window, back: back)
            settle(host, 1, 0.06)
            seen.append(focused(host))
        }
        return seen
    }

    // MARK: Columns, Tab order and the navigation's keys

    private static func landmarksAndRoving(width: CGFloat, check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.presenting, width: width)
        let nav = fixture.nav
        let (window, host) = window(fixture.view, width: width)
        defer { window.contentView = nil; window.close() }
        let mode = ShellLayout.mode(forWidth: width)
        let all = nodes(host)
        let groups = Set(all.filter { $0.role == "AXGroup" }.map(\.label))
        check(groups.contains("Navigation") && groups.contains("Content"), "\(Int(width)) (\(mode)): the columns are groups named Navigation and Content (\(groups.intersection(["Navigation", "Content", "Control details"]).sorted()))")

        // Thirty Tabs from the page's back button (the window's first focus) go round the window: the page's controls, then Search, then the navigation as ONE
        // stop (its lit item, Presenting), then the page's back button again.
        let itemTitles = Set(nav.shellItems.map(\.title))
        let sequence = walkTab(window, host, count: 30).map { $0.first ?? "-" }
        let navStops = sequence.filter { itemTitles.contains($0) }
        check(!navStops.isEmpty && Set(navStops) == ["Presenting"], "\(Int(width)): the navigation is one Tab stop, its lit item (stops seen: \(Set(navStops).sorted()))")
        let pairs = Array(zip(sequence, sequence.dropFirst()))
        check(pairs.contains { $0 == ("Search", "Presenting") }, "\(Int(width)): Search is a Tab stop, just before the navigation")
        check(pairs.allSatisfy { $0.0 != "Presenting" || $0.1 == "Back to Home" }, "\(Int(width)): after the navigation comes the page's top app bar (back button)")
        check(pairs.allSatisfy { $0.0 != $0.1 }, "\(Int(width)): every press moves focus (none is stuck)")

        // Back onto the navigation; Down moves focus without choosing; Return chooses.
        for _ in 0..<12 where !focused(host).contains("Presenting") { press(tab: window, back: true); settle(host, 1, 0.06) }
        check(focused(host).contains("Presenting"), "\(Int(width)): Shift-Tab comes back to the navigation (\(focused(host)))")
        key(window, String(UnicodeScalar(UInt32(NSDownArrowFunctionKey))!), 125, function: true); settle(host, 2)
        check(focused(host).contains("Shared settings") && nav.screen == .hub(.presenting), "\(Int(width)): Down moves focus to Shared settings and does not choose (\(focused(host)), \(nav.screen))")
        key(window, returnKey.0, returnKey.1); settle(host, 6)
        check(nav.screen == .hub(.shared), "\(Int(width)): Return chooses it (\(nav.screen))")
        // The back stack: Back returns to Presenting, as Command-[ does (the Go menu calls the same `back()`).
        if let back = nodes(host).first(where: { $0.label == "Back to Presenting" }) {
            _ = MaterialAccessibilityCheck.performPress(back); settle(host, 6)
            check(nav.screen == .hub(.presenting), "\(Int(width)): the top app bar's back button goes back to where you were (\(nav.screen))")
        } else {
            check(false, "\(Int(width)): the top app bar names its back button for where it goes (Back to Presenting)")
        }
    }

    // MARK: Command-K

    private static func searchView(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.presenting, width: 900)
        let nav = fixture.nav
        let (window, host) = window(fixture.view, width: 900)
        defer { window.contentView = nil; window.close() }
        // Focus on the page's back button first, so there is somewhere to give focus back to.
        for _ in 0..<8 where !focused(host).contains("Back to Home") { press(tab: window, back: false); settle(host, 1, 0.06) }
        let before = window.firstResponder
        nav.openPalette(); settle(host, 8)
        func inField() -> Bool { (window.firstResponder as? NSTextView)?.delegate is NSTextField }
        check(inField(), "Command-K's search view puts the cursor in its field")
        var stayed = true
        for back in [false, true] { for _ in 0..<5 { press(tab: window, back: back); settle(host, 1, 0.06); stayed = stayed && inField() } }
        check(stayed, "five Tabs and five Shift-Tabs keep focus in the search field (nothing behind the view takes it)")
        check(!nodes(host).contains { $0.label == "Navigation" && $0.role == "AXGroup" }, "the shell behind the search view is hidden from VoiceOver")
        key(window, escape.0, escape.1); settle(host, 8)
        check(!nav.paletteOpen, "Escape closes the search view")
        check(window.firstResponder === before || focused(host).contains("Back to Home"), "and focus goes back to where it was (\(focused(host)))")
    }

    // MARK: The side sheet (640)

    /// What has keyboard focus, by name: the SwiftUI element the accessibility tree flags, or, for a native control (a SwiftUI picker in a form is an
    /// AppKit pop-up button, which SwiftUI does not flag), the first responder's own accessibility label. "-" when neither names anything.
    private static func focusName(_ window: NSWindow, _ host: NSView) -> String {
        let flagged = nodes(host).filter { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }
        if let node = flagged.first {
            if node.label != "-", !node.label.isEmpty { return node.label }
            // An element with no label of its own (a SwiftUI menu picker in a form names itself by its value): its role and value.
            if ProcessInfo.processInfo.environment["PERCH_SHELL_CHECK_DEBUG"] != nil { return "-[\(node.role)|\(node.subrole)|\(node.value)|\(node.help)]" }
            if node.role == NSAccessibility.Role.popUpButton.rawValue { return "pop-up \(node.value)" }
        }
        // A SwiftUI menu picker is not flagged in the tree walk; the application's focused element names it.
        if let element = NSApp.accessibilityApplicationFocusedUIElement() as? NSObject, element !== host, element !== window {
            let label = (element.responds(to: #selector(NSAccessibilityProtocol.accessibilityLabel)) ? element.perform(#selector(NSAccessibilityProtocol.accessibilityLabel))?.takeUnretainedValue() as? String : nil) ?? ""
            if !label.isEmpty { return label }
        }
        if let view = window.firstResponder as? NSView, view !== host {
            let label = view.accessibilityLabel() ?? ""
            if !label.isEmpty { return label }
            if let popup = view as? NSPopUpButton { return "pop-up \(popup.titleOfSelectedItem ?? "")" }
            return String(describing: type(of: view))
        }
        if ProcessInfo.processInfo.environment["PERCH_SHELL_CHECK_DEBUG"] != nil {
            let element = NSApp.accessibilityApplicationFocusedUIElement()
            return "- [\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil") | \(element.map { String(describing: $0) }?.prefix(160) ?? "nil")]"
        }
        return "-"
    }

    private static func tabNames(_ window: NSWindow, _ host: NSView, count: Int, back: Bool = false) -> [String] {
        (0..<count).map { _ in press(tab: window, back: back); settle(host, 1, 0.06); return focusName(window, host) }
    }

    private static func sideSheet(check: (Bool, String) -> Void) {
        // The haptic previews inside the inspector play through `playHaptic` from the environment; record what reaches the sheet.
        var played: [String: [Int]] = [:]
        var actions = MaterialSnapshot.inertActions
        actions.playHaptic = { played["actions", default: []].append($0) }
        ShellEnvironmentProbe.inspect = { place, environment in if place == "side sheet" { environment.playHaptic(7) } }
        defer { ShellEnvironmentProbe.inspect = nil }
        let fixture = MaterialSnapshot.shellFixture(.buttons, width: 640, actions: actions)
        let nav = fixture.nav
        let (window, host) = window(fixture.view, width: 640)
        defer { window.contentView = nil; window.close() }
        check(nodes(host).contains { $0.label == "Edit the chosen control" }, "640: the Buttons page's top app bar has the button that opens the detail")
        // Everything the shell's Tab loop reaches before the sheet opens: the navigation, Search, the top app bar and the Buttons page's own controls behind
        // the sheet (they stay enabled and focusable under it; only the sheet's guards keep focus in).
        // Plus the AppKit key views behind it that SwiftUI's own focus order never lands on but the window's loop does (the control list, SwiftUI's key view
        // proxies): those were where Tab escaped to in the first version of this sheet.
        let behind = Set(tabNames(window, host, count: 40) + tabNames(window, host, count: 40, back: true)).subtracting(["-"])
            .union(["SwiftUIOutlineListView", "KeyViewProxy"])
        check(behind.count >= 6, "640: the shell behind the sheet has its own Tab stops to escape to (\(behind.sorted()))")
        // Open it from the keyboard: Tab to the top app bar's button and press Space, so there is a focused opener for focus to come back to.
        for _ in 0..<20 where focusName(window, host) != "Edit the chosen control" { press(tab: window, back: false); settle(host, 1, 0.06) }
        check(focusName(window, host) == "Edit the chosen control", "640: Tab reaches the button that opens the detail")
        key(window, " ", 49); settle(host, 10)
        check(nav.detailOpen, "640: Space on it opens the chosen control's detail as a side sheet")
        check(played["actions"] == [7], "640: the side sheet's inspector plays haptics through the real closure (played \(played["actions"] ?? []))")
        let forward = tabNames(window, host, count: 16)
        let backward = tabNames(window, host, count: 16, back: true)
        let reached = Set(forward + backward)
        check(behind.isDisjoint(with: reached),
              "640: sixteen Tabs and sixteen Shift-Tabs never reach any of the shell's other stops (reached \(reached.sorted()); escaped to \(behind.intersection(reached).sorted()))")
        check(forward.contains("Close") && backward.contains("Close"), "640: Tab and Shift-Tab both come round to the sheet's Close button")
        check(forward.contains("Action"), "640: Tab reaches the inspector's Action picker inside the sheet (forward: \(forward))")
        // Escape from the Action picker (a native control) as well as from Close.
        for _ in 0..<8 where focusName(window, host) != "Action" { press(tab: window, back: false); settle(host, 1, 0.06) }
        let escapeFrom = focusName(window, host)
        key(window, escape.0, escape.1); settle(host, 10)
        check(!nav.detailOpen, "640: Escape closes the side sheet (pressed with focus on \(escapeFrom))")
        settle(host, 6, 0.1)
        check(focusName(window, host) == "Edit the chosen control", "640: and focus goes back to the button that opened it (\(focusName(window, host)))")
    }

    /// The drawer's device card and the device's top app bar observe the keyboard service, so "Connected over Bluetooth" follows a keyboard's transport live.
    private static func observation(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.buttons, width: 1280)
        func observes<V>(_ view: V) -> Bool { Mirror(reflecting: view).children.contains { $0.value is ObservedObject<KeyboardService> } }
        check(observes(ShellDeviceCard(kind: .mxMaster3S, store: fixture.store)), "the drawer's device card observes KeyboardService")
        check(observes(DeviceTopBar(kind: .mxMaster3S, nav: fixture.nav, store: fixture.store, detail: nil)), "the device's top app bar observes KeyboardService")
    }

    // MARK: The supporting pane (1280)

    private static func supportingPane(check: (Bool, String) -> Void) {
        var played: [Int] = []
        var actions = MaterialSnapshot.inertActions
        actions.playHaptic = { played.append($0) }
        ShellEnvironmentProbe.inspect = { place, environment in if place == "supporting pane" { environment.playHaptic(9) } }
        defer { ShellEnvironmentProbe.inspect = nil }
        let fixture = MaterialSnapshot.shellFixture(.buttons, width: 1280, actions: actions)
        let nav = fixture.nav
        let (window, host) = window(fixture.view, width: 1280)
        defer { window.contentView = nil; window.close() }
        check(played == [9], "1280: the supporting pane's inspector plays haptics through the real closure (played \(played))")
        check(nodes(host).contains { $0.role == "AXGroup" && $0.label == "Control details" }, "1280: the supporting pane is a group named Control details")
        let seen = walkTab(window, host, count: 30).flatMap { $0 }
        check(seen.contains("Hide the control's details"), "1280: Tab reaches the supporting pane")
        if let hide = nodes(host).first(where: { $0.label == "Hide the control's details" }) { _ = MaterialAccessibilityCheck.performPress(hide) }
        settle(host, 8)
        check(nav.paneHidden && !nodes(host).contains { $0.label == "Control details" }, "1280: Hide puts the pane away")
        check(nodes(host).contains { $0.label == "Show the control's details" }, "1280: and the top app bar offers to show it again")
    }
}
