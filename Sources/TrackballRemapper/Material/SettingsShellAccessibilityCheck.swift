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

    private static func sideSheet(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.buttons, width: 640)
        let nav = fixture.nav
        let (window, host) = window(fixture.view, width: 640)
        defer { window.contentView = nil; window.close() }
        check(nodes(host).contains { $0.label == "Edit the chosen control" }, "640: the Buttons page's top app bar has the button that opens the detail")
        if let opener = nodes(host).first(where: { $0.label == "Edit the chosen control" }) { _ = MaterialAccessibilityCheck.performPress(opener) }
        settle(host, 10)
        check(nav.detailOpen, "640: it opens the chosen control's detail as a side sheet")
        let outside: Set<String> = ["Search", "Buttons", "Home", "Back to Your devices", "Edit the chosen control"]
        let forward = walkTab(window, host, count: 12).flatMap { $0 }
        let backward = walkTab(window, host, count: 12, back: true).flatMap { $0 }
        check(outside.isDisjoint(with: forward) && outside.isDisjoint(with: backward),
              "640: twelve Tabs and twelve Shift-Tabs stay inside the side sheet (outside reached: \(outside.intersection(forward + backward).sorted()))")
        check(forward.contains("Close") && backward.contains("Close"), "640: Tab and Shift-Tab both come round to the sheet's Close button")
        check(Set(forward).count >= 2, "640: and Tab reaches the detail's own controls, not only Close (\(Set(forward).sorted()))")
        key(window, escape.0, escape.1); settle(host, 8)
        check(!nav.detailOpen, "640: Escape closes the side sheet")
    }

    // MARK: The supporting pane (1280)

    private static func supportingPane(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.buttons, width: 1280)
        let nav = fixture.nav
        let (window, host) = window(fixture.view, width: 1280)
        defer { window.contentView = nil; window.close() }
        check(nodes(host).contains { $0.role == "AXGroup" && $0.label == "Control details" }, "1280: the supporting pane is a group named Control details")
        let seen = walkTab(window, host, count: 30).flatMap { $0 }
        check(seen.contains("Hide the control's details"), "1280: Tab reaches the supporting pane")
        if let hide = nodes(host).first(where: { $0.label == "Hide the control's details" }) { _ = MaterialAccessibilityCheck.performPress(hide) }
        settle(host, 8)
        check(nav.paneHidden && !nodes(host).contains { $0.label == "Control details" }, "1280: Hide puts the pane away")
        check(nodes(host).contains { $0.label == "Show the control's details" }, "1280: and the top app bar offers to show it again")
    }
}
