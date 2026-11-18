import AppKit
import RemapperCore
import SwiftUI

/// The device system pages' part of `--material-a11y-check` (Task 13 part 3): the real shell on Firmware, Health and History, MADE-UP state only
/// (`SystemPagesDemo`), drawn in process in a key window that is never on screen. Nothing is read from a keyboard or a mouse, no file panel opens, no
/// snapshot is saved, restored or deleted, and above all no firmware is checked, entered or written: every button of these pages writes a line in
/// `SystemPagesPictures.recorded` instead, and the check reads those lines back. It checks what VoiceOver is told (each button, switch and group named;
/// the status words; the step headings; the chart's summary; a snapshot's value says how many things differ), that every Tab stop has a name, that the
/// snapshot list and the period buttons are ONE Tab stop, and that real keys work: Tab to a button and Space or Return, the confirmation sheets that guard
/// entering update mode, writing the firmware and restoring (Escape does nothing, confirming does it once), and Up and Down along the snapshot list.
/// Tab outside a text field is `selectNextKeyView` (see SettingsShellAccessibilityCheck); the other keys are real key events.
@MainActor
enum SystemPagesAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("firmware, health and history pages (Task 13 part 3; the real pages with made-up state, real key events, nothing reaches a device):")
        firmwareReady(check: check)
        firmwareDoubt(check: check)
        firmwareWrite(check: check)
        firmwareStates(check: check)
        health(check: check)
        healthStates(check: check)
        history(check: check)
        plainSectionRing(check: check)
        historyStates(check: check)
        motionAndContrast(check: check)
        SystemPagesPictures.reset()
        HomeDemo.pictures = nil
        return failures
    }

    // MARK: Helpers (as PointerAccessibilityCheck)

    private static func window(_ view: AnyView, width: CGFloat, height: CGFloat = 1500, root: (AnyView) -> AnyView = { $0 }) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: root(AnyView(view.perchWindowRoot(scheme: scheme))))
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
    private static func space(_ window: NSWindow) { key(window, " ", 49) }
    private static func enter(_ window: NSWindow) { key(window, "\r", 36) }
    private static func escape(_ window: NSWindow) { key(window, "\u{1B}", 53) }
    private static func tab(_ window: NSWindow) { window.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }

    private static func nodes(_ host: NSView) -> [MaterialAccessibilityCheck.Node] { MaterialAccessibilityCheck.walk(host, limit: 9000) }
    private static func focused(_ host: NSView) -> String {
        nodes(host).first { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }?.label ?? "-"
    }
    private static func focusedLabels(_ host: NSView?) -> [String] {
        guard let host else { return [] }
        return MaterialAccessibilityCheck.walk(host, limit: 400).filter { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }.map(\.label)
    }
    @discardableResult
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
    private static func isSwitch(_ n: MaterialAccessibilityCheck.Node) -> Bool { n.subrole == "AXSwitch" || n.role == "AXCheckBox" }
    private static func button(_ all: [MaterialAccessibilityCheck.Node], _ name: String) -> MaterialAccessibilityCheck.Node? {
        all.first { $0.role == "AXButton" && $0.label == name }
    }
    private static func says(_ all: [MaterialAccessibilityCheck.Node], _ text: String) -> Bool { all.contains { ($0.label + " " + $0.value + " " + $0.valueDescription).contains(text) } }
    private static func recorded(_ prefix: String) -> Int { SystemPagesPictures.recorded.filter { $0.hasPrefix(prefix) }.count }

    private static func screenFrame(_ node: MaterialAccessibilityCheck.Node) -> NSRect? {
        let sel = NSSelectorFromString("accessibilityFrame")
        guard node.element.responds(to: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSRect
        return unsafeBitCast(node.element.method(for: sel), to: Getter.self)(node.element, sel)
    }

    /// Draws the window and reads the pixels where the focus ring's band crosses the corners' diagonals and the middle of the top and bottom edges of the
    /// row `label` (in its place `index` of `count` in its section, `selected` or not): every one must be the focus ring's colour, so the shared section draws
    /// the ring whole on a row that holds REAL keyboard focus (Tab, not a forced picture state).
    private static func ringWhole(row label: String, index: Int, count: Int, selected: Bool, window: NSWindow, host: NSView) -> (ok: Bool, missing: [String]) {
        guard let node = nodes(host).first(where: { $0.role == "AXButton" && $0.label == label }), let screen = screenFrame(node) else { return (false, ["no frame"]) }
        let inWindow = window.convertFromScreen(screen)
        let frame = CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)      // top left origin, points
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return (false, ["no bitmap"]) }
        host.cacheDisplay(in: host.bounds, to: rep)
        let ring = scheme[PerchRoles.focusRing]
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        func isRing(_ x: CGFloat, _ y: CGFloat) -> Bool {
            guard let c = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) else { return false }
            return abs(c.redComponent - ring.r) < 0.12 && abs(c.greenComponent - ring.g) < 0.12 && abs(c.blueComponent - ring.b) < 0.12
        }
        let band = MaterialStateLayer.focusRingOffset + MaterialStateLayer.focusRingThickness / 2
        let corners = MaterialListMetrics.corners(index: index, count: count, selected: selected)
        let h1 = MaterialListMetrics.minimumHeight(lines: 1)
        var missing: [String] = []
        for (corner, radius) in [("top", corners.top.radius(forHeight: h1)), ("bottom", corners.bottom.radius(forHeight: h1))] {
            let r = max(radius - band, 0)
            let d = radius - r * 0.7071
            let y = corner == "top" ? frame.minY + d : frame.maxY - d
            if !isRing(frame.minX + d, y) { missing.append("\(corner) left") }
            if !isRing(frame.maxX - d, y) { missing.append("\(corner) right") }
        }
        if !isRing(frame.midX, frame.minY + band) { missing.append("top edge") }
        if !isRing(frame.midX, frame.maxY - band) { missing.append("bottom edge") }
        return (missing.isEmpty, missing)
    }

    private static func fixture(_ screen: MaterialSnapshot.ShellScreen, width: CGFloat, height: CGFloat = 1500) -> (NSWindow, NSHostingView<AnyView>) {
        SystemPagesPictures.recorded = []
        let f = MaterialSnapshot.shellFixture(screen, width: width)
        return window(f.view, width: width, height: height)
    }

    /// Opens the sheet a button asks with Space, and answers it: Escape (nothing runs), then again and Tab to the confirming button and Space (it runs once).
    private static func confirmFlow(button name: String, confirm: String, headline: String, ran: String, window: NSWindow, host: NSView, name what: String,
                                    check: (Bool, String) -> Void) {
        let before = recorded(ran)
        tab(until: { $0 == name }, window, host)
        space(window); settle(host, 10, 0.1)
        guard let sheet = window.attachedSheet else { check(false, "\(what): Space on \(name) opens a confirmation sheet (none did)"); return }
        let inSheet = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 400)
        check(inSheet.contains { $0.role == "AXHeading" && $0.label == headline }, "\(what): the sheet asks \"\(headline)\"")
        check(button(inSheet, confirm) != nil && button(inSheet, "Cancel") != nil, "\(what): the sheet has Cancel and \(confirm), both buttons")
        check(recorded(ran) == before, "\(what): nothing has run while the question is open")
        escape(sheet); settle(host, 10, 0.1)
        check(window.attachedSheet == nil && recorded(ran) == before, "\(what): Escape closes it and does not run it (\(recorded(ran) - before) runs)")
        tab(until: { $0 == name }, window, host)
        space(window); settle(host, 10, 0.1)
        guard let again = window.attachedSheet else { check(false, "\(what): it opens again"); return }
        for _ in 0..<5 where focusedLabels(again.contentView) != [confirm] { again.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
        space(again); settle(host, 10, 0.1)
        check(window.attachedSheet == nil && recorded(ran) == before + 1, "\(what): Tab to \(confirm) and Space runs it once and closes (\(recorded(ran) - before) of 1)")
    }

    // MARK: Firmware

    private static func firmwareReady(check: (Bool, String) -> Void) {
        let (window, host) = fixture(.firmware, width: 900)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(says(all, "v1.0.5"), "firmware: the firmware the keyboard runs is read out (v1.0.5)")
        check(says(all, "A newer file is on Keychron's GitHub"), "firmware: the chip that says a newer file is on Keychron's GitHub is read out")
        for name in ["Download Keychron's File", "Choose a File…", "Keychron's firmware pages", "Enter Update Mode…", "I Did It Myself: Look for It", "Check Only", "Write the Firmware…"] {
            check(button(all, name) != nil, "firmware: \(name) is a named button")
        }
        check(button(all, "Enter Update Mode…")?.enabled == true, "firmware: Enter Update Mode is available once a newer file is chosen")
        check(button(all, "Check Only")?.enabled == false && button(all, "Write the Firmware…")?.enabled == false, "firmware: Check Only and Write are held back until the keyboard is in update mode")
        for (n, title) in [(1, "A firmware file"), (2, "Update mode"), (3, "Check, then write")] {
            check(all.contains { $0.label == "Step \(n), \(title)" }, "firmware: step \(n), \(title), is one heading that says where it stands (\(all.first { $0.label == "Step \(n), \(title)" }?.value ?? "-"))")
        }
        let seen = stops(window, host, count: 16)
        check(!seen.contains("-"), "firmware: every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed)")
        for name in ["Download Keychron's File", "Choose a File…", "Enter Update Mode…", "I Did It Myself: Look for It"] { check(seen.contains(name), "firmware: Tab reaches \(name)") }
        tab(until: { $0 == "Choose a File…" }, window, host)
        space(window); settle(host, 3)
        check(recorded("firmware.chooseFile") == 1, "firmware: Space on Choose a File runs it (into the recorder, no file panel) (\(recorded("firmware.chooseFile")))")
        tab(until: { $0 == "Download Keychron's File" }, window, host)
        enter(window); settle(host, 3)
        check(recorded("firmware.download") == 1, "firmware: Return on Download Keychron's File runs it (\(recorded("firmware.download")))")
        tab(until: { $0 == "I Did It Myself: Look for It" }, window, host)
        space(window); settle(host, 3)
        check(recorded("firmware.lookForUpdateMode") == 1, "firmware: Space on I Did It Myself runs it")
        confirmFlow(button: "Enter Update Mode…", confirm: "Save a Snapshot and Enter Update Mode", headline: "Put Keychron Q1 Pro into update mode?",
                    ran: "firmware.enterUpdateMode", window: window, host: host, name: "firmware", check: check)
        check(recorded("firmware.flash") == 0 && recorded("firmware.check") == 0, "firmware: nothing was checked or written (\(SystemPagesPictures.recorded))")
    }

    private static func firmwareDoubt(check: (Bool, String) -> Void) {
        let (window, host) = fixture(.firmwareDoubt, width: 900)
        defer { window.contentView = nil; window.close() }
        var all = nodes(host)
        let ack = "I know this file is the right one for Keychron Q1 Pro and I want to install it"
        check(says(all, "older than the firmware on the keyboard"), "firmware doubt: the warning about an older file is read out")
        check(all.contains { $0.label == ack && isSwitch($0) }, "firmware doubt: the \"I know\" switch is named in full")
        check(button(all, "Enter Update Mode…")?.enabled == false, "firmware doubt: Enter Update Mode is held back until the switch is on")
        let seen = stops(window, host, count: 14)
        check(!seen.contains("-"), "firmware doubt: every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed)")
        tab(until: { $0 == ack }, window, host)
        space(window); settle(host, 4)
        all = nodes(host)
        check(button(all, "Enter Update Mode…")?.enabled == true, "firmware doubt: Space on the switch lets Enter Update Mode through")
    }

    private static func firmwareWrite(check: (Bool, String) -> Void) {
        let (window, host) = fixture(.firmwareWrite, width: 900, height: 1700)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(says(all, "A keyboard is in update mode"), "firmware write: that the keyboard is in update mode is read out")
        check(says(all, "Checked: 98,304 bytes, 48 pages to erase, 24 writes."), "firmware write: what the check found is read out")
        check(button(all, "Leave Update Mode Without Changing Anything") != nil, "firmware write: Leave Update Mode is a named button")
        check(button(all, "Check Only")?.enabled == true && button(all, "Write the Firmware…")?.enabled == true, "firmware write: Check Only and Write are available (checked, in update mode)")
        let seen = stops(window, host, count: 14)
        check(!seen.contains("-"), "firmware write: every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed)")
        tab(until: { $0 == "Check Only" }, window, host)
        space(window); settle(host, 3)
        check(recorded("firmware.check") == 1, "firmware write: Space on Check Only runs it (recorded, nothing is checked)")
        tab(until: { $0 == "Leave Update Mode Without Changing Anything" }, window, host)
        space(window); settle(host, 3)
        check(recorded("firmware.leave") == 1, "firmware write: Space on Leave Update Mode runs it (recorded)")
        confirmFlow(button: "Write the Firmware…", confirm: "Write the Firmware", headline: "Write this firmware to Keychron Q1 Pro?",
                    ran: "firmware.flash", window: window, host: host, name: "firmware write", check: check)
        check(recorded("firmware.flash") == 1, "firmware write: the write ran exactly once, and only into the recorder")
    }

    private static func firmwareStates(check: (Bool, String) -> Void) {
        do {
            let (window, host) = fixture(.firmwareFailed, width: 900, height: 1700)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(all.contains { $0.role == "AXHeading" && $0.label == "That did not work" } && says(all, "The keyboard stopped answering during the write"), "firmware failed: the failure is a heading with its reason")
            check(says(all, "Erasing has started"), "firmware failed: the warning that the keyboard has no complete firmware is read out")
            check(button(all, "Leave Update Mode Without Changing Anything") == nil, "firmware failed: Leave Update Mode is not offered once erasing has started")
            check(!stops(window, host, count: 14).contains("-"), "firmware failed: every Tab stop has a name")
        }
        do {
            let (window, host) = fixture(.firmwareFlashing, width: 900, height: 1700)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(all.contains { ($0.role == "AXProgressIndicator" || $0.role == "AXValueIndicator") && $0.label.contains("Writing the firmware") }, "firmware flashing: the progress is named and has a value (\(all.filter { $0.role == "AXProgressIndicator" }.map { $0.label + "=" + $0.value }))")
            check(button(all, "Check Only")?.enabled == false && button(all, "Write the Firmware…")?.enabled == false, "firmware flashing: nothing else can start while it writes")
        }
        do {
            let (window, host) = fixture(.firmwareFinished, width: 900, height: 1700)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(all.contains { $0.role == "AXHeading" && $0.label.contains("The firmware was written and read back") }, "firmware finished: the result is a heading")
            check(says(all, "A copy of the old firmware is saved: Keychron-Q1-Pro-v1.0.5-2026-11-18.bin"), "firmware finished: where the old firmware was saved is read out")
            check(button(all, "Show in Finder") != nil && button(all, "Put My Keys and Settings Back") != nil, "firmware finished: Show in Finder and Put My Keys and Settings Back are named buttons")
            tab(until: { $0 == "Put My Keys and Settings Back" }, window, host)
            space(window); settle(host, 3)
            check(recorded("firmware.putKeysBack") == 1, "firmware finished: Space on Put My Keys and Settings Back runs it (recorded)")
            check(!stops(window, host, count: 14).contains("-"), "firmware finished: every Tab stop has a name")
        }
        do {
            let (window, host) = fixture(.firmwareOther, width: 900, height: 900)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            let guide = "QwertyKeys' firmware guide for the QK Alice Duo"
            check(button(all, guide) != nil && button(all, "Enter Update Mode…") == nil, "firmware other: a keyboard Perch does not flash offers the maker's guide and no update steps")
            check(says(all, "Perch does not write firmware to this keyboard"), "firmware other: why Perch does not write to it is read out")
            check(says(all, "This keyboard is on v1.0.6"), "firmware other: that the maker's updater will run from this Mac is read out")
            tab(until: { $0 == guide }, window, host)
            space(window); settle(host, 3)
            check(recorded("firmware.open https://qwertykeys") == 1, "firmware other: Space on the guide opens it (recorded, no browser)")
        }
        do {
            let (window, host) = fixture(.firmwareUnavailable, width: 900, height: 800)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(all.contains { $0.role == "AXHeading" && $0.label == "Firmware not available yet" } && says(all, "Plug the keyboard in by cable to read its firmware."), "firmware unavailable: a heading and the words say to plug it in")
        }
        do {
            let (window, host) = fixture(.firmwareChecking, width: 900, height: 800)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(says(all, "Reading the firmware"), "firmware checking: that Perch is reading the firmware is read out (\(all.filter { $0.role == "AXProgressIndicator" }.count) progress indicator)")
        }
    }

    // MARK: Health

    private static func health(check: (Bool, String) -> Void) {
        let (window, host) = fixture(.health, width: 900, height: 1300)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(says(all, "Battery 82 percent"), "health: the battery now is read out as one thing (Battery 82 percent)")
        check(says(all, "Running down by about 3.5% a day"), "health: the estimate is read out")
        check(all.contains { $0.label == "Battery over time" && $0.valueDescription.contains("82 percent now") }, "health: the chart has a name and says where the battery is")
        check(all.contains { $0.role == "AXGroup" && $0.label == "Battery period" }, "health: the period choice is a named group")
        check(says(all, "1000 Hz") && says(all, "A report every 1.00 ms"), "health: the report rate result is read out")
        check(button(all, "Test Again") != nil, "health: Test Again is a named button")
        let seen = stops(window, host, count: 14)
        let members = Set(seen.filter { ["7 days", "30 days", "90 days"].contains($0) })
        check(members.count == 1, "health: the period buttons are one Tab stop (members reached: \(members.sorted()))")
        check(!seen.contains("-"), "health: every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed)")
        tab(until: { $0 == "Test Again" }, window, host)
        space(window); settle(host, 3)
        check(recorded("health.testAgain") == 1, "health: Space on Test Again runs it (recorded, no mouse is listened to)")

        let (kw, kh) = fixture(.healthKeyboard, width: 900, height: 1500)
        defer { kw.contentView = nil; kw.close() }
        let keys = nodes(kh)
        let sw = "Count my key presses on Keychron Q1 Pro"
        check(keys.contains { $0.label == sw && isSwitch($0) }, "health keyboard: the key use switch is named in full")
        check(keys.contains { $0.role == "AXGroup" && $0.label == "Key use period" }, "health keyboard: the period choice is a named group")
        check(says(keys, "184,000 presses over 41 days"), "health keyboard: the total is read out")
        check(keys.contains { $0.label.hasPrefix("Space: 18,400 presses") }, "health keyboard: each ranked key reads as one thing (Space: 18,400 presses, 10.0 percent)")
        check(keys.contains { $0.role == "AXHeading" && $0.label == "2 keys may be typing twice" } && says(keys, "D: 31 suspected double-types"), "health keyboard: the switch that types twice is a heading with its numbers")
        check(button(keys, "Open Lighting & Settings") != nil && button(keys, "Open Keys") != nil, "health keyboard: Open Lighting & Settings and Open Keys are named buttons")
        let kseen = stops(kw, kh, count: 14)
        check(!kseen.contains("-"), "health keyboard: every Tab stop has a name (\(kseen.filter { $0 == "-" }.count) unnamed)")
        tab(until: { $0 == "Open Lighting & Settings" }, kw, kh)
        space(kw); settle(kh, 3)
        check(recorded("health.openLighting") == 1, "health keyboard: Space on Open Lighting & Settings runs it")
        tab(until: { $0 == "Open Keys" }, kw, kh)
        enter(kw); settle(kh, 3)
        check(recorded("health.openKeys") == 1, "health keyboard: Return on Open Keys runs it")
        tab(until: { $0 == sw }, kw, kh)
        space(kw); settle(kh, 3)
        check(SystemPagesPictures.recorded.contains("health.keyUse false"), "health keyboard: Space on the key use switch asks to turn it off (recorded as `health.keyUse false`, nothing is counted)")
    }

    private static func healthStates(check: (Bool, String) -> Void) {
        do {
            let (window, host) = fixture(.healthLow, width: 900, height: 1300)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(all.contains { $0.role == "AXHeading" && $0.label == "The battery is low" } && says(all, "is at 14% and is not charging"), "health low: the low battery is a heading with its number")
            check(says(all, "Battery 14 percent") && says(all, ", low"), "health low: the battery now says it is low")
            check(all.contains { $0.role == "AXHeading" && $0.label == "The test heard nothing" } && says(all, "none sent anything"), "health low: the failed test is a heading with its reason")
            check(button(all, "Try Again") != nil, "health low: Try Again is a named button")
            tab(until: { $0 == "Try Again" }, window, host)
            space(window); settle(host, 3)
            check(recorded("health.testAgain") == 1, "health low: Space on Try Again runs it")
        }
        do {
            let (window, host) = fixture(.healthEmpty, width: 900, height: 800)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(all.contains { $0.role == "AXHeading" && $0.label == "No battery readings yet" } && says(all, "A wired keyboard or mouse has none."), "health empty: no readings is a heading with the reason")
            check(button(all, "Test…") != nil, "health empty: Test is a named button")
            tab(until: { $0 == "Test…" }, window, host)
            space(window); settle(host, 3)
            check(recorded("health.test") == 1, "health empty: Space on Test runs it")
        }
        do {
            let (window, host) = fixture(.healthTesting, width: 900, height: 1100)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(button(all, "Testing…")?.enabled == false, "health testing: the button says it is testing and cannot be pressed again")
            check(says(all, "Move the mouse now… (4 seconds)"), "health testing: the instruction and the seconds left are read out")
        }
        do {
            let (window, host) = fixture(.healthKeyboardEmpty, width: 900, height: 800)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
                check(all.contains { $0.role == "AXHeading" && $0.label == "Nothing counted yet" } && says(all, "Type as usual and come back."), "health keyboard empty: nothing counted yet is a heading with what to do")
        }
        do {
            let (window, host) = fixture(.healthKeyboardOff, width: 900, height: 800)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(all.contains { $0.label == "Count my key presses on Keychron Q1 Pro" && isSwitch($0) } && !says(all, "Most pressed"), "health keyboard off: the switch is there and no results are")
        }
    }

    // MARK: History

    private static func history(check: (Bool, String) -> Void) {
        let entries = SystemPagesDemo.history(.entries).entries
        func name(_ id: String) -> String { entries.first { $0.id == id }!.date.formatted(date: .abbreviated, time: .shortened) }
        let (window, host) = fixture(.history, width: 900, height: 1500)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        let labels = Set(entries.map { $0.date.formatted(date: .abbreviated, time: .shortened) })
        let rows = all.filter { $0.role == "AXButton" && labels.contains($0.label) }
        check(rows.count == entries.count, "history: every snapshot is a button named by its date (\(rows.count) of \(entries.count))")
        check(rows.filter(\.selected).map(\.label) == [name("c")], "history: one is selected, the chosen snapshot")
        check(rows.first { $0.label == name("c") }?.value.contains("Saved by you · Layout I like. 5 different from now") == true,
              "history: a snapshot says what it is and how many things differ (\(rows.first { $0.label == name("c") }?.value ?? "-"))")
        check(rows.first { $0.label == name("a") }?.value.hasSuffix("Same as now") == true, "history: the newest says it is the same as now")
        check(all.contains { $0.role == "AXGroup" && $0.label == "Snapshots" }, "history: the list is a group named Snapshots")
        check(all.contains { $0.role == "AXHeading" && $0.label == "5 snapshots kept" }, "history: the summary is a heading")
        for button in ["Save a Snapshot…", "Restore This…", "Delete", "Show in Finder"] {
            check(Self.button(all, button) != nil, "history: \(button) is a named button")
        }
        check(says(all, "Brightness: 120 → 200"), "history: what restoring would change is read out")
        let names = Set(entries.map { $0.date.formatted(date: .abbreviated, time: .shortened) })
        let seen = stops(window, host, count: 14)
        let rowStops = Set(seen.filter { names.contains($0) })
        check(rowStops == [name("c")], "history: the snapshot list is one Tab stop, on the chosen one (\(rowStops.sorted()))")
        check(!seen.contains("-"), "history: every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed)")
        tab(until: { $0 == name("c") }, window, host)
        settle(host, 4)
        let ring = ringWhole(row: name("c"), index: 2, count: 5, selected: true, window: window, host: host)
        check(ring.ok, "history: the focus ring is whole at all four corners and both edges of the chosen row, with real keyboard focus (missing: \(ring.missing))")
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 4)
        let ring2 = ringWhole(row: name("d"), index: 3, count: 5, selected: false, window: window, host: host)
        check(ring2.ok, "history: and on a row that is not chosen, once focus has moved to it (missing: \(ring2.missing))")
        arrow(window, NSUpArrowFunctionKey, 126); settle(host, 4)
        tab(until: { $0 == "Save a Snapshot…" }, window, host)
        space(window); settle(host, 3)
        check(recorded("history.save") == 1, "history: Space on Save a Snapshot runs it (recorded, nothing is saved)")
        tab(until: { $0 == name("c") }, window, host)
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 4)
        check(focused(host) == name("d"), "history: Down moves focus to the next snapshot (\(focused(host)))")
        check(nodes(host).filter { $0.role == "AXButton" && $0.label == name("c") }.first?.selected == true, "history: and does not choose it")
        arrow(window, NSEndFunctionKey, 119); settle(host, 4)
        check(focused(host) == name("e"), "history: End goes to the last (\(focused(host)))")
        arrow(window, NSHomeFunctionKey, 115); settle(host, 4)
        check(focused(host) == name("a"), "history: Home goes to the first (\(focused(host)))")
        space(window); settle(host, 4)
        check(nodes(host).filter { $0.role == "AXButton" && labels.contains($0.label) && $0.selected }.map(\.label) == [name("a")],
              "history: Space chooses the focused snapshot")
        // Restore asks first, as before: Escape does nothing, confirming restores once.
        // Return chooses too (it puts b away, then again chooses it).
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 3)
        enter(window); settle(host, 4)
        check(nodes(host).filter { $0.role == "AXButton" && labels.contains($0.label) && $0.selected }.map(\.label) == [name("b")], "history: Return chooses the focused snapshot too")
        enter(window); settle(host, 4)
        space(window); settle(host, 4)          // choose b
        confirmFlow(button: "Restore This…", confirm: "Restore", headline: "Put Keychron Q1 Pro back the way it was?", ran: "history.restore", window: window, host: host, name: "history", check: check)
        check(SystemPagesPictures.recorded.contains("history.restore b"), "history: it restored the chosen snapshot (\(SystemPagesPictures.recorded.filter { $0.hasPrefix("history.restore") }))")
        check(nodes(host).contains { $0.role == "AXHeading" && $0.label == "Restored" }, "history: the report is a heading (Restored)")
        tab(until: { $0 == "Delete" }, window, host)
        space(window); settle(host, 4)
        check(recorded("history.delete b") == 1 && !nodes(host).contains { $0.label == "Delete" }, "history: Space on Delete deletes the chosen one (recorded) and puts its detail away")
    }

    /// A section of plain list items (no roving wrapper at all) with REAL keyboard focus on the first: is the ring drawn? (The base the History rows are
    /// compared with.)
    private static func plainSectionRing(check: (Bool, String) -> Void) {
        let probe = VStack(alignment: .leading) {
            MaterialListSection { MaterialListItem(headline: "First", action: {}); MaterialListItem(headline: "Second", action: {}) }
        }.frame(width: 400).padding(20)
        let (window, host) = window(AnyView(probe), width: 440, height: 300)
        defer { window.contentView = nil; window.close() }
        tab(until: { $0 == "First" }, window, host)
        settle(host, 4)
        let ring = ringWhole(row: "First", index: 0, count: 2, selected: false, window: window, host: host)
        check(ring.ok, "a plain section item with real keyboard focus draws its ring whole (missing: \(ring.missing))")
    }

    private static func historyStates(check: (Bool, String) -> Void) {
        do {
            let (window, host) = fixture(.historyEmpty, width: 900, height: 800)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(all.contains { $0.role == "AXHeading" && $0.label == "Nothing has been saved yet" } && says(all, "The first snapshot appears a few seconds after Keychron Q1 Pro connects."), "history empty: nothing saved is a heading with when the first appears")
            check(button(all, "Save a Snapshot…")?.enabled == true, "history empty: Save a Snapshot is available")
        }
        do {
            let (window, host) = fixture(.historyOffline, width: 900, height: 1500)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(button(all, "Save a Snapshot…")?.enabled == false, "history offline: Save a Snapshot is held back while the keyboard is not on a cable")
            check(!all.contains { $0.role == "AXButton" && $0.value.contains("different from now") }, "history offline: no snapshot claims a difference it cannot know")
        }
        do {
            let (window, host) = fixture(.historyList, width: 900, height: 1500)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(button(all, "Save a Snapshot…")?.enabled == true && all.contains { $0.role == "AXHeading" && $0.label == "5 snapshots kept" } && says(all, "Perch keeps a copy of MX Master 3S's settings"), "history list: a mouse's history draws, with its own name")
        }
        do {
            let (window, host) = fixture(.historyRestored, width: 900, height: 1500)
            defer { window.contentView = nil; window.close() }
            check(nodes(host).contains { $0.role == "AXHeading" && $0.label == "Restored" } , "history restored: a clean restore is a heading")
        }
    }

    // MARK: Reduce Motion and Increase Contrast

    /// The pages drawn with Reduce Motion forced on and Increase Contrast on: they lay out whole and every control keeps its name.
    private static func motionAndContrast(check: (Bool, String) -> Void) {
        for (screen, label) in [(MaterialSnapshot.ShellScreen.firmwareFlashing, "firmware flashing"), (.healthTesting, "health testing"), (.healthKeyboard, "health keyboard"), (.history, "history")] {
            SystemPagesPictures.recorded = []
            let f = MaterialSnapshot.shellFixture(screen, width: 900)
            let (window, host) = window(f.view, width: 900, height: 1700) { view in
                AnyView(view.environment(\.materialReduceMotionOverride, true).environment(\._colorSchemeContrast, .increased))
            }
            defer { window.contentView = nil; window.close() }
            let seen = stops(window, host, count: 14)
            check(!seen.contains("-") && !nodes(host).isEmpty, "\(label), Reduce Motion and Increase Contrast: lays out, and every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed)")
        }
    }
}
