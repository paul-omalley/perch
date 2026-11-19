import AppKit
import RemapperCore
import SwiftUI

/// The device pages' part of `--material-a11y-check` (Task 13 part 1): the real shell on the Buttons page, Your devices (with a new mouse found) and a device's
/// Settings page, demo data only, drawn in process in a key window that is never on screen. It checks what VoiceOver is told (the control list is a group of
/// buttons named by control with what each does and which is chosen; the pins name their control; device cards say how they are connected; the new-device
/// card's words and its three buttons; the settings rows' switches, sliders and button group are named by their rows), that the control list and a button group
/// are ONE Tab stop each while every other control is one, that Up, Down, Home and End choose controls, that a VoiceOver press on a row chooses it, and that
/// Space on a switch and on a card's button does its job (into the in-memory store: nothing is saved and no device is written). Tab outside a text field is
/// `selectNextKeyView` (see SettingsShellAccessibilityCheck); the other keys are real key events.
@MainActor
enum DevicesAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("device pages (Task 13 part 1; the real pages with demo data, real key events):")
        VendorArt.useRepositoryArt()
        for width in [CGFloat(640), 1280] { buttons(width: width, check: check) }
        devices(check: check)
        settings(check: check)
        mouseSetup(check: check)
        HomeDemo.pictures = nil
        return failures
    }

    // MARK: Helpers

    private static func window(_ view: AnyView, width: CGFloat, height: CGFloat = 1100) -> (NSWindow, NSHostingView<AnyView>) {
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

    private static func key(_ window: NSWindow, _ chars: String, _ code: UInt16, function: Bool = false) {
        let flags: NSEvent.ModifierFlags = function ? [.function, .numericPad] : []
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }
    private static func arrow(_ window: NSWindow, _ fn: Int, _ code: UInt16) { key(window, String(UnicodeScalar(UInt32(fn))!), code, function: true) }
    private static func tab(_ window: NSWindow) { window.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }

    private static func nodes(_ host: NSView) -> [MaterialAccessibilityCheck.Node] { MaterialAccessibilityCheck.walk(host, limit: 6000) }
    private static func focused(_ host: NSView) -> String {
        let node = nodes(host).first { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }
        if ProcessInfo.processInfo.environment["PERCH_DEVICES_CHECK_DEBUG"] != nil, node == nil || node?.label == "-" {
            let title = node.flatMap { $0.element.responds(to: NSSelectorFromString("accessibilityTitle")) ? $0.element.perform(NSSelectorFromString("accessibilityTitle"))?.takeUnretainedValue() as? String : nil } ?? "?"
            MaterialAccessibilityCheck.say("    focused: \(node.map { "\($0.role)|\($0.value)|title=\(title)|help=\($0.help)" } ?? "none") fr=\(String(describing: host.window?.firstResponder))")
        }
        return node?.label ?? "-"
    }

    private static func tab(until done: (String) -> Bool, _ window: NSWindow, _ host: NSView, limit: Int = 60) -> Bool {
        for _ in 0..<limit {
            if done(focused(host)) { return true }
            tab(window); settle(host, 1, 0.06)
        }
        return done(focused(host))
    }

    private static func stops(_ window: NSWindow, _ host: NSView, count: Int) -> [String] {
        (0..<count).map { _ in tab(window); settle(host, 1, 0.05); return focused(host) }
    }

    // MARK: The Buttons page

    private static func buttons(width: CGFloat, check: (Bool, String) -> Void) {
        let w = Int(width)
        let fixture = MaterialSnapshot.shellFixture(.buttons, width: width)
        let nav = fixture.nav
        let (window, host) = window(fixture.view, width: width)
        defer { window.contentView = nil; window.close() }
        let controls = fixture.store.layout.controls
        let names = Set(controls.map(\.name))
        let all = nodes(host)

        check(all.contains { $0.role == "AXGroup" && $0.label == "Controls" }, "\(w): the control list is a group named Controls")
        let rows = all.filter { $0.role == "AXButton" && names.contains($0.label) }
        check(rows.count >= controls.count, "\(w): every control is a button in the list (\(rows.count) of \(controls.count))")
        let chosen = controls.first { $0.trigger == nav.selected }?.name ?? ""
        let chosenRow = rows.first { $0.label == chosen }
        check(chosenRow?.selected == true && chosenRow?.value.contains("default") == true,
              "\(w): the chosen row says it is selected and what it does (\(chosen): \(chosenRow.map { "\($0.selected) \($0.value)" } ?? "missing"))")
        check(rows.filter(\.selected).count == 1, "\(w): only one row is selected (\(rows.filter(\.selected).map(\.label)))")
        if width >= 900 {
            check(all.contains { $0.label == chosen && $0.role != "AXButton" && !$0.value.isEmpty }, "\(w): the pins name their control and what it does")
        } else {
            MaterialAccessibilityCheck.say("  skip \(w): the pins' names (the stage is under the list at this width; checked at 1280)")
        }
        check(all.contains { $0.label.hasPrefix("Logitech MX Master 3S") || $0.label == "Logitech MX Master 3S" }, "\(w): the device's name is read at the top of the stage")

        // A VoiceOver press on another row chooses it.
        let first = controls[0]
        if let row = rows.first(where: { $0.label == first.name }) { _ = MaterialAccessibilityCheck.performPress(row); settle(host, 4) }
        check(nav.selected == first.trigger, "\(w): pressing a row (VoiceOver's press) chooses that control (\(nav.selected))")

        // One Tab stop for the list; the arrows choose.
        let seen = stops(window, host, count: 40)
        let rowStops = Set(seen.filter { names.contains($0) })
        check(rowStops.count == 1, "\(w): the control list is one Tab stop (rows reached by Tab: \(rowStops.sorted()))")
        check(seen.contains("Back to Your devices") && seen.contains("Buttons"), "\(w): Tab also reaches the top app bar's back button and the navigation (\(Set(seen).sorted().prefix(14)))")
        let picker = nodes(host).first { $0.label == "App" }
        check(seen.contains("App") && picker?.role == "AXButton" && picker?.value == "All Apps",
              "\(w): Tab reaches the top app bar's app picker, a button named App whose value is the app (\(picker.map { "\($0.role) \($0.value)" } ?? "missing"))")
        check(!seen.contains("-"), "\(w): every Tab stop on the Buttons page has a name (\(seen.filter { $0 == "-" }.count) unnamed)")
        let onList = tab(until: { names.contains($0) }, window, host)
        check(onList && focused(host) == first.name, "\(w): Tab lands on the chosen control's row (\(focused(host)))")
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 4)
        check(nav.selected == controls[1].trigger && focused(host) == controls[1].name, "\(w): Down chooses the next control and moves focus to it (\(focused(host)))")
        arrow(window, NSEndFunctionKey, 119); settle(host, 4)
        check(nav.selected == controls.last?.trigger, "\(w): End chooses the last control")
        arrow(window, NSHomeFunctionKey, 115); settle(host, 4)
        check(nav.selected == controls[0].trigger, "\(w): Home chooses the first")
        arrow(window, NSUpArrowFunctionKey, 126); settle(host, 4)
        check(nav.selected == controls[0].trigger, "\(w): Up at the first stays there")

        if width >= 1200 {
            // The supporting pane: the Action picker is named, Restore Default is not offered until the control is changed.
            let pane = nodes(host)
            check(pane.contains { $0.label == "Action" }, "\(w): the detail's Action picker is named")
            check(!pane.contains { $0.label == "Restore Default" }, "\(w): Restore Default is offered only once the control is changed")
            check(pane.contains { $0.label.hasPrefix("\(controls[0].name), Default") }, "\(w): the detail's top says which control and whether it is changed")
        }
    }

    // MARK: Your devices

    private static func devices(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.devices, width: 1280)
        let store = fixture.store
        let (window, host) = window(fixture.view, width: 1280, height: 1500)
        defer { window.contentView = nil; window.close(); HomeDemo.pictures = nil }
        let all = nodes(host)
        check(all.contains { $0.role == "AXButton" && $0.label.hasPrefix("MX Master 3S, Connected over Bolt, battery 82 percent") },
              "1280: a device card is one button that says how it is connected and its battery in words")
        check(all.contains { ($0.label + $0.value).contains("Rodent 3 Pro") }, "1280: the new mouse card's words are read")
        for name in ["Set Up…", "Not Now", "Ignore"] { check(all.contains { $0.role == "AXButton" && $0.label == name }, "1280: the new mouse card's \(name) is a button") }
        let seen = stops(window, host, count: 40)
        for name in ["Set Up…", "Not Now", "Ignore"] { check(seen.contains(name), "1280: Tab reaches \(name)") }
        check(seen.contains { $0.hasPrefix("IST Pro, ") }, "1280: Tab reaches the device cards (\(Set(seen).sorted()))")
        _ = tab(until: { $0 == "Not Now" }, window, host)
        key(window, " ", 49); settle(host, 6)
        check(store.dismissedMice.contains(ShellScreenPending.kind) && store.pendingMice.isEmpty, "1280: Space on Not Now puts the card away for now")
    }

    // MARK: A device's Settings page

    private static func settings(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.deviceSettings, width: 1280)
        let store = fixture.store
        let (window, host) = window(fixture.view, width: 1280, height: 1500)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        for name in ["SmartShift", "Reverse the thumb wheel direction"] {
            check(all.contains { $0.label == name && ($0.subrole == "AXSwitch" || $0.role == "AXCheckBox") }, "1280: the \(name) switch is named by its row")
        }
        check(all.contains { $0.label == "Pointer resolution" && $0.role == "AXSlider" && $0.value.contains("1600") }, "1280: the resolution slider is named and says its value")
        check(all.contains { $0.role == "AXGroup" && $0.label == "Scroll wheel" }, "1280: the scroll wheel choice is a named group")
        check(all.contains { $0.label == "Report rate" }, "1280: the report rate menu is named")
        let seen = stops(window, host, count: 40)
        let group = Set(seen.filter { $0 == "Ratchet (clicks)" || $0 == "Free spin" })
        check(group.count == 1, "1280: the scroll wheel button group is reached and is one Tab stop (members reached: \(group.sorted()))")
        for name in ["SmartShift", "Reverse the thumb wheel direction", "Pointer resolution", "Report rate"] {
            check(seen.contains(name), "1280: Tab reaches \(name) (\(name))")
        }
        let before = store.config.deviceSettings(for: .mxMaster3S).invertThumbWheel ?? false
        _ = tab(until: { $0 == "Reverse the thumb wheel direction" }, window, host)
        key(window, " ", 49); settle(host, 4)
        check((store.config.deviceSettings(for: .mxMaster3S).invertThumbWheel ?? false) != before, "1280: Space on a switch changes the setting (in memory only)")
    }
}

extension DevicesAccessibilityCheck {
    // MARK: The mouse set-up sheet (its stand-in)

    /// The set-up form for a new mouse (final review F2): a full turn of Tab finds only named stops, the button count's minus and plus are each a stop named
    /// with the visible word, and Space on them changes the count (the button name fields follow it). Nothing is saved: Save is never pressed.
    fileprivate static func mouseSetup(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.mouseSetup, width: 520)
        let (window, host) = window(fixture.view, width: 520, height: 700)
        defer { window.contentView = nil; window.close() }
        func fields() -> [String] { nodes(host).filter { $0.role == "AXTextField" && $0.label.hasPrefix("Button ") }.map(\.label) }
        // The deepest element that says it has focus (the section around it says so too), and Tab as a person presses it (a text field's editor takes a
        // real Tab key; elsewhere it is `selectNextKeyView`).
        func focusedHere() -> String { nodes(host).last { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }?.label ?? "-" }
        func press() {
            if window.firstResponder is NSTextView { key(window, "\t", 48) } else { window.selectNextKeyView(nil) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.08)); settle(host, 1, 0.05)
        }
        func stops(_ count: Int) -> [String] { (0..<count).map { _ in press(); return focusedHere() } }
        func tab(until name: String) -> Bool {
            for _ in 0..<60 where focusedHere() != name { press() }
            return focusedHere() == name
        }
        let start = fields().count
        check(start == 6, "set-up sheet: the demo mouse's 6 buttons each have a name field (\(start))")
        check(nodes(host).contains { $0.label == "6" || $0.value == "6" }, "set-up sheet: the button count is read out (6)")
        let seen = stops(30)
        let unnamed = seen.filter { $0 == "-" || $0.isEmpty }.count
        check(seen.count == 30 && Set(seen).count > 5 && unnamed == 0, "set-up sheet: every Tab stop has a name (\(unnamed) unnamed of \(seen.count), \(Set(seen).count) different)")
        for name in ["Increase buttons", "Decrease buttons"] {
            check(Set(seen).contains(name), "set-up sheet: Tab reaches \(name) (\(Set(seen).sorted().prefix(12)))")
        }
        guard tab(until: "Increase buttons") else { check(false, "set-up sheet: Tab lands on Increase buttons"); return }
        key(window, " ", 49); settle(host, 4)
        check(fields().count == 7, "set-up sheet: Space on Increase buttons makes 7 buttons (\(fields().count) name fields)")
        guard tab(until: "Decrease buttons") else { check(false, "set-up sheet: Tab lands on Decrease buttons"); return }
        key(window, " ", 49); settle(host, 4)
        key(window, " ", 49); settle(host, 4)
        check(fields().count == 5, "set-up sheet: Space twice on Decrease buttons makes 5 (\(fields().count) name fields)")
    }
}

/// The demo mouse's kind, for the checks.
private enum ShellScreenPending {
    static var kind: DeviceKind { MaterialSnapshot.ShellScreen.pendingMouse.kind }
}
