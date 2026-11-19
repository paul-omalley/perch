import AppKit
import RemapperCore
import SwiftUI

/// The menu bar panel's part of `--material-a11y-check` (Task 16; `PERCH_A11Y_ONLY=menu` runs it alone, `PERCH_A11Y_PAGE=rows,tab,keys,pages,live,disabled,
/// rings,panel` runs only some parts). The real `MenuPanelView` with MADE-UP state (`MenuPanelDemo`), drawn in process in a key window that is never on
/// screen, and the real `MenuBarPanelController` with an anchor on a made-up display far off screen. Nothing reaches an audio device, Keep Awake, a
/// workspace, a presenting tool, a file or a preference: every row's action is recorded by the demo, and the controller's actions by the check.
///
/// It checks what VoiceOver is told (switch rows are switches with their value, a chosen device is selected in a group named for the choice, page rows say
/// they open a page, the Back row is named for its page, information is not a button, Label in Name), that the rows are ONE Tab stop beside Settings… and
/// Quit Perch, the keys (arrows move and wrap past disabled rows, Space and Return use a row, Right opens a page and Left goes back, Escape goes back one
/// level and then closes), that focus stays on a row whose state changes and on a page that is redrawn, the focus ring, and the panel itself: every way it
/// closes removes everything it installed, a click on the status item's own window is not an outside click, quick opening and closing keeps one panel,
/// the window that was key gets the keyboard back, it is announced, it is placed under its item on its own display, and it follows the state while open.
@MainActor
enum MenuPanelAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
    typealias Node = MaterialAccessibilityCheck.Node
    typealias Check = (Bool, String) -> Void

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("the menu bar panel (Task 16; made-up state, real key events, a real panel off screen, nothing reaches a device, a service, a file or a preference):")
        let only = ProcessInfo.processInfo.environment["PERCH_A11Y_PAGE"].map { Set($0.split(separator: ",").map(String.init)) }
        func part(_ name: String, _ body: () -> Void) { if only == nil || only!.contains(name) { body() } }
        part("rows") { rows(check: check) }
        part("tab") { tabStops(check: check) }
        part("keys") { keys(check: check) }
        part("pages") { pages(check: check) }
        part("live") { live(check: check) }
        part("disabled") { disabled(check: check) }
        part("rings") { rings(check: check) }
        part("panel") { panel(check: check) }
        return failures
    }

    // MARK: Helpers (as AutomationAccessibilityCheck)

    private static func fixture(_ demo: MenuPanelDemo, height: CGFloat = 1500) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: AnyView(MenuPanelView(host: demo.host).perchWindowRoot(scheme: scheme, fillsSurface: false)))
        let width = MenuPanelMetrics.width
        demo.host.maxHeight = height
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = KeyCapableWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        settle(host, 10)
        return (window, host)
    }

    /// A demo whose panel has just opened (focus asked for on the first row).
    private static func opened(_ state: MenuPanelState = .fixtureFull) -> MenuPanelDemo {
        let demo = MenuPanelDemo(state)
        demo.host.reset()
        return demo
    }

    private static func settle(_ host: NSView?, _ times: Int = 5, _ gap: TimeInterval = 0.08) {
        for _ in 0..<times { host?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(gap)) }
    }

    private static func key(_ window: NSWindow, _ chars: String, _ code: UInt16, modifiers: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }
    private static func space(_ w: NSWindow) { key(w, " ", 49) }
    private static func enter(_ w: NSWindow) { key(w, "\r", 36) }
    private static func escape(_ w: NSWindow) { key(w, "\u{1B}", 53) }
    private static func arrow(_ w: NSWindow, _ fn: Int, _ code: UInt16) { key(w, String(UnicodeScalar(UInt16(fn))!), code, modifiers: [.function, .numericPad]) }
    private static func down(_ w: NSWindow) { arrow(w, NSDownArrowFunctionKey, 125) }
    private static func up(_ w: NSWindow) { arrow(w, NSUpArrowFunctionKey, 126) }
    private static func right(_ w: NSWindow) { arrow(w, NSRightArrowFunctionKey, 124) }
    private static func left(_ w: NSWindow) { arrow(w, NSLeftArrowFunctionKey, 123) }
    private static func home(_ w: NSWindow) { arrow(w, NSHomeFunctionKey, 115) }
    private static func end(_ w: NSWindow) { arrow(w, NSEndFunctionKey, 119) }
    private static func tab(_ w: NSWindow) { w.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }

    private static func nodes(_ host: NSView) -> [Node] { MaterialAccessibilityCheck.walk(host, limit: 6000) }
    private static func focused(_ host: NSView) -> String {
        let hit = MaterialAccessibilityCheck.walk(host, limit: 6000).last { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }
        return hit?.label ?? "-"
    }
    /// Down until `name` has focus (it wraps, so every row is reached).
    @discardableResult
    private static func arrowTo(_ name: String, _ window: NSWindow, _ host: NSView, limit: Int = 40) -> Bool {
        for _ in 0..<limit {
            if focused(host) == name { return true }
            down(window); settle(host, 1, 0.05)
        }
        return focused(host) == name
    }
    private static func control(_ all: [Node], _ name: String) -> Node? { all.first { $0.label == name && $0.role != "AXStaticText" && $0.role != "AXGroup" && $0.role != "AXHeading" } }
    private static func isSwitch(_ n: Node) -> Bool { n.subrole == "AXSwitch" || n.role == "AXCheckBox" }
    private static func isOn(_ n: Node?) -> Bool? { n.map { $0.value == "1" || $0.value.lowercased() == "on" } }
    private static func cycle(_ window: NSWindow, _ host: NSView, limit: Int = 40, check: Check, what: String) -> [String] {
        var seen: [String] = []
        var closed = false
        for _ in 0..<limit {
            tab(window); settle(host, 1, 0.04)
            seen.append(focused(host))
            if seen.count > 6, Array(seen.suffix(3)) == Array(seen.prefix(3)) { seen.removeLast(3); closed = true; break }
        }
        check(closed, "\(what): a full turn of Tab comes round (\(seen.count) stops, under the cap of \(limit))")
        // A short loop is seen more than once: keep one turn (the shortest period).
        if let p = (1...max(1, seen.count)).first(where: { p in seen.indices.allSatisfy { seen[$0] == seen[$0 % p] } }) { return Array(seen.prefix(p)) }
        return seen
    }

    /// WCAG 2.5.3 (Label in Name): every button's name holds the words it shows (its accessibility identifier). Fails when fewer than `minimum` were looked at.
    private static func labelsHoldVisibleWords(_ all: [Node], what: String, minimum: Int, check: Check) {
        var examined = 0
        var bad: [String] = []
        for control in all where control.role == "AXButton" || control.role == "AXCheckBox" {
            guard let shown = MaterialAccessibilityCheck.object(control.element, "accessibilityIdentifier") as? String, !shown.isEmpty,
                  NSImage(systemSymbolName: shown, accessibilityDescription: nil) == nil else { continue }
            examined += 1
            if !normalised(control.label).contains(normalised(shown)) { bad.append("\(control.label) shows \"\(shown)\"") }
        }
        check(bad.isEmpty, "\(what): every row's name holds the words it shows, Label in Name (\(bad.isEmpty ? "\(examined) examined" : bad.joined(separator: "; ")))")
        check(examined >= minimum, "\(what): and the check looked at the rows' words (\(examined) of at least \(minimum))")
    }
    private static func normalised(_ t: String) -> String { t.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.split(separator: " ").joined(separator: " ") }

    // MARK: What VoiceOver hears

    private static func rows(check: Check) {
        let demo = opened()
        let (window, host) = fixture(demo)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(all.contains { $0.label == "Perch menu" }, "rows: the panel's content is named Perch menu")
        let switches: [(String, Bool)] = [("Enabled", true), ("Always On Top: 2 windows", true), ("Cursor ring", true), ("Keystrokes", false), ("Hide Desktop", false),
                                          ("Focus Dim", true), ("Mirror", false)]
        for (name, on) in switches {
            let n = all.first { $0.label == name && isSwitch($0) }
            check(n != nil && isOn(n) == on, "rows: \(name) is a switch that says \(on ? "on" : "off") (\(n.map { "\($0.role)/\($0.subrole) \($0.value)" } ?? "none"))")
        }
        check(all.first { $0.label == "Always On Top: 2 windows" }?.help == PinText.explanation, "rows: Pin keeps the old tooltip as its hint")
        for name in ["Workspaces", "Zoom and Draw", "Keep Awake: on", "Output Device", "Input Device", "Advanced"] {
            let n = control(all, name)
            check(n?.role == "AXButton" && n?.help == "Opens a page", "rows: \(name) is a button that says it opens a page (\(n.map { "\($0.role), \($0.help)" } ?? "none"))")
        }
        check(control(all, "Keep Awake: on")?.value == "On for 1:05:09" && control(all, "Output Device")?.value == "MacBook Pro Speakers",
              "rows: a page row's value says what it is set to")
        for name in ["ELECOM IST PRO", "MX Master 3S  80% (charging)", "Warning: Logi Options+ is running"] {
            check(all.contains { ($0.label + $0.value).contains(name) } && !all.contains { $0.role == "AXButton" && $0.label == name }, "rows: \(name) is read out and is not a button")
        }
        check(all.contains { $0.role == "AXButton" && $0.label == "Settings…" } && all.contains { $0.role == "AXButton" && $0.label == "Quit Perch" },
              "rows: Settings… and Quit Perch are buttons")
        check(all.filter { $0.label == "Settings…" && $0.role == "AXButton" }.count == 1, "rows: Settings… is there once (the footer, not also a row)")
        labelsHoldVisibleWords(all, what: "rows", minimum: 18, check: check)
    }

    private static func tabStops(check: Check) {
        let demo = opened()
        let (window, host) = fixture(demo)
        defer { window.contentView = nil; window.close() }
        let seen = cycle(window, host, check: check, what: "tab")
        check(seen.count == 3, "tab: the rows are ONE Tab stop beside Settings… and Quit Perch (\(seen.count) stops: \(seen))")
        check(seen.filter { $0 == "Settings…" }.count == 1 && seen.filter { $0 == "Quit Perch" }.count == 1, "tab: Settings… and Quit Perch are one stop each")
        check(!seen.contains("-") && !seen.contains(""), "tab: every stop has a name")
    }

    // MARK: Keys

    private static func keys(check: Check) {
        let demo = opened()
        let (window, host) = fixture(demo)
        defer { window.contentView = nil; window.close() }
        let first = "ELECOM Mouse Assistant is running: quit it"
        check(focused(host) == first, "keys: on opening, focus is on the first row that can be used (\(focused(host)))")
        down(window); settle(host, 2)
        check(focused(host) == "New mouse found: Rodent 3 Pro. Set up…", "keys: Down moves to the next row (\(focused(host)))")
        end(window); settle(host, 2)
        check(focused(host) == "Advanced", "keys: End goes to the last row (\(focused(host)))")
        down(window); settle(host, 2)
        check(focused(host) == first, "keys: Down from the last row wraps to the first (\(focused(host)))")
        up(window); settle(host, 2)
        check(focused(host) == "Advanced", "keys: Up from the first wraps to the last (\(focused(host)))")
        home(window); settle(host, 2)
        check(focused(host) == first, "keys: Home goes to the first row (\(focused(host)))")
        // A switch row: Space and Return each flip it once, and focus stays on it while its state changes.
        demo.clearRecorded()
        arrowTo("Cursor ring", window, host)
        space(window); settle(host, 4)
        var all = nodes(host)
        check(demo.recorded == ["toggleRing"] && isOn(all.first { $0.label == "Cursor ring" && isSwitch($0) }) == false, "keys: Space on Cursor ring turns it off once (\(demo.recorded))")
        check(focused(host) == "Cursor ring", "keys: focus stays on Cursor ring as it changes (\(focused(host)))")
        enter(window); settle(host, 4)
        all = nodes(host)
        check(demo.recorded == ["toggleRing", "toggleRing"] && isOn(all.first { $0.label == "Cursor ring" && isSwitch($0) }) == true && focused(host) == "Cursor ring",
              "keys: Return turns it on again, focus still on it (\(demo.recorded), \(focused(host)))")
        // VoiceOver's press does the same, once.
        if let ring = all.first(where: { $0.label == "Cursor ring" && isSwitch($0) }) { _ = MaterialAccessibilityCheck.performPress(ring) }
        settle(host, 4)
        check(demo.recorded.count == 3 && isOn(nodes(host).first { $0.label == "Cursor ring" && isSwitch($0) }) == false, "keys: VoiceOver's press flips it once (\(demo.recorded))")
        // A row that opens something asks to close the panel and runs once.
        var closes = 0
        demo.host.requestClose = { _ in closes += 1 }
        demo.clearRecorded()
        arrowTo("Permissions…", window, host)
        enter(window); settle(host, 3)
        check(demo.recorded == ["openPermissions"] && closes == 1, "keys: Return on Permissions… runs it once and closes the panel (\(demo.recorded), closes \(closes))")
        // Escape at the top level closes.
        escape(window); settle(host, 3)
        check(closes == 2, "keys: Escape at the top level closes the panel (\(closes) close requests)")
    }

    // MARK: Pages

    private static func pages(check: Check) {
        let demo = opened()
        let (window, host) = fixture(demo)
        defer { window.contentView = nil; window.close() }
        var closes = 0
        demo.host.requestClose = { _ in closes += 1 }
        arrowTo("Output Device", window, host)
        enter(window); settle(host, 8)
        check(focused(host) == "Back from Output Device", "pages: Return on Output Device opens it with focus on the Back row (\(focused(host)))")
        var all = nodes(host)
        check(all.contains { $0.role == "AXGroup" && $0.label == "Output device" }, "pages: the devices are a group named Output device")
        check(all.first { $0.label == "MacBook Pro Speakers" && $0.role == "AXButton" }?.selected == true &&
              all.first { $0.label == "Studio Display Speakers" && $0.role == "AXButton" }?.selected == false, "pages: the device in use is selected, the other is not")
        check(all.first { $0.label == "Mute Studio Display Speakers" && isSwitch($0) }?.help == MenuPanelModel.volumeOnlyMuteHelp, "pages: Mute on a device with no mute switch keeps its tooltip")
        demo.clearRecorded()
        arrowTo("Studio Display Speakers", window, host)
        space(window); settle(host, 6)
        all = nodes(host)
        check(demo.recorded == ["chooseAudio(uid: \"studio\", scope: RemapperCore.AudioScope.output)"] && closes == 0, "pages: Space on a device chooses it once, and the panel stays open (\(demo.recorded))")
        check(all.first { $0.label == "Studio Display Speakers" && $0.role == "AXButton" }?.selected == true && focused(host) == "Studio Display Speakers",
              "pages: it is now selected and keeps focus (\(focused(host)))")
        escape(window); settle(host, 8)
        check(focused(host) == "Output Device" && closes == 0, "pages: Escape goes back one level, focus on the row that opened the page (\(focused(host)))")
        check(control(nodes(host), "Output Device")?.value == "Studio Display Speakers", "pages: and that row now says the device chosen")
        // Right opens, Left goes back, two levels deep.
        arrowTo("Keep Awake: on", window, host)
        right(window); settle(host, 8)
        check(focused(host) == "Back from Keep Awake: on", "pages: Right on a page row opens it (\(focused(host)))")
        arrowTo("While an app is open", window, host)
        right(window); settle(host, 8)
        check(focused(host) == "Back from While an app is open" && nodes(host).contains { $0.role == "AXButton" && $0.label == "Keynote" }, "pages: a page in a page opens (\(focused(host)))")
        left(window); settle(host, 8)
        check(focused(host) == "While an app is open", "pages: Left goes back, focus on the row that opened it (\(focused(host)))")
        escape(window); settle(host, 8)
        check(focused(host) == "Keep Awake: on" && closes == 0, "pages: Escape goes back again (\(focused(host)))")
        escape(window); settle(host, 4)
        check(closes == 1, "pages: and Escape at the top closes (\(closes))")
        // The Back row with Return, and Label in Name on a page.
        arrowTo("Advanced", window, host)
        enter(window); settle(host, 8)
        labelsHoldVisibleWords(nodes(host), what: "pages (Advanced)", minimum: 8, check: check)
        enter(window); settle(host, 8)
        check(focused(host) == "Advanced", "pages: Return on the Back row goes back to the row that opened the page (\(focused(host)))")
    }

    // MARK: Redrawn while open

    private static func live(check: Check) {
        let demo = opened()
        let (window, host) = fixture(demo, height: 460)
        defer { window.contentView = nil; window.close() }
        arrowTo("Mirror", window, host)
        let scroller = largestScrollView(in: host)
        let before = scroller?.contentView.bounds.origin.y ?? -1
        check(before > 0, "live: on a short display the rows scroll to keep the focused row in view (offset \(before))")
        // The services change things while the panel is open.
        demo.change { $0.keystrokesOn = true; $0.keepAwakeStatus = "On for 1:05:08"; $0.audio.outputs[0].isMuted = true }
        settle(host, 6)
        check(focused(host) == "Mirror", "live: focus stays on Mirror while other rows change (\(focused(host)))")
        check(isOn(nodes(host).first { $0.label == "Keystrokes" && isSwitch($0) }) == true, "live: the changed row shows its new state")
        // Found again: a redraw that made a new scroll view would start at the top.
        let now = largestScrollView(in: host)?.contentView.bounds.origin.y ?? -2
        check(abs(now - before) < 1, "live: the scroll position is kept (\(before) then \(now))")
        // A focused row that goes away hands focus to its neighbour.
        home(window); settle(host, 2)
        arrowTo("Unpin all 2 windows", window, host)
        demo.change { $0.pinCount = 1 }
        settle(host, 6)
        check(focused(host) == "Always On Top: 2 windows", "live: when Unpin all goes, focus moves to the row before it (\(focused(host)))")
        // A page stays open while redrawn; a page that goes falls back to its parent.
        arrowTo("Zoom and Draw", window, host)
        enter(window); settle(host, 6)
        arrowTo("Start a break for", window, host)
        enter(window); settle(host, 6)
        arrowTo("15 minutes", window, host)
        demo.change { $0.ringOn.toggle() }
        settle(host, 6)
        check(focused(host) == "15 minutes" && nodes(host).contains { $0.label == "Back from Start a break for" }, "live: a redraw keeps the page and focus (\(focused(host)))")
        demo.change { $0.breakRunning = true }
        settle(host, 8)
        check(focused(host) == "End the break timer" && nodes(host).contains { $0.label == "Back from Zoom and Draw" },
              "live: when a break starts, the lengths page goes and focus lands on the break row in Zoom and Draw (\(focused(host)))")
    }

    // MARK: Disabled rows

    private static func disabled(check: Check) {
        var state = MenuPanelState.fixtureFull
        state.workspaceRunning = true
        state.macrosRunning = false
        let demo = opened(state)
        let (window, host) = fixture(demo)
        defer { window.contentView = nil; window.close() }
        arrowTo("Enabled", window, host)
        down(window); settle(host, 2)
        check(focused(host) == "Workspaces", "disabled: Down from Enabled passes over Stop all macros, which is disabled (\(focused(host)))")
        demo.clearRecorded()
        if let stop = nodes(host).first(where: { $0.label == "Stop all macros" }) {
            check(!stop.enabled, "disabled: Stop all macros says it is not enabled")
            _ = MaterialAccessibilityCheck.performPress(stop); settle(host, 3)
        } else { check(false, "disabled: Stop all macros is there") }
        enter(window); settle(host, 6)
        if let morning = nodes(host).first(where: { $0.label == "Morning" }) { _ = MaterialAccessibilityCheck.performPress(morning); settle(host, 3) }
        else { check(false, "disabled: Morning is there") }
        check(demo.recorded.isEmpty, "disabled: pressing a disabled row does nothing (\(demo.recorded))")
        down(window); settle(host, 2)
        check(focused(host) == "Edit workspaces…", "disabled: Down from Back passes over the running workspaces (\(focused(host)))")
    }

    // MARK: The focus ring

    private static func rings(check: Check) {
        // The probe must be able to fail: a row drawn with no focus moves almost nothing.
        let demo = opened()
        let (window, host) = fixture(demo)
        defer { window.contentView = nil; window.close() }
        func moved(_ name: String, focus: () -> Void) -> Int? {
            func target() -> Node? { control(nodes(host), name) }
            guard let n = target(), let was = picture(n, window: window, host: host) else { return nil }
            focus(); settle(host, 4)
            guard let now = target(), let with = picture(now, window: window, host: host), with.width == was.width, with.height == was.height else { return nil }
            var count = 0
            for i in stride(from: 0, to: with.pixels.count, by: 3) {
                let d = abs(Int(with.pixels[i]) - Int(was.pixels[i])) + abs(Int(with.pixels[i + 1]) - Int(was.pixels[i + 1])) + abs(Int(with.pixels[i + 2]) - Int(was.pixels[i + 2]))
                if d > 120 { count += 1 }
            }
            return count
        }
        let none = moved("Hide Desktop") { settle(host, 1) }
        check(none != nil && (none ?? 999) < 150, "rings: a row without focus is told apart (\(none.map(String.init) ?? "not reached") pixels changed)")
        for name in ["Hide Desktop", "Keep Awake: on", "Permissions…"] {
            let m = moved(name) { home(window); settle(host, 1); arrowTo(name, window, host) }
            check((m ?? 0) >= 150, "rings: the focus ring of \(name) is drawn with real keyboard focus (\(m.map(String.init) ?? "not reached") pixels changed a long way)")
        }
        home(window); settle(host, 1)
        arrowTo("Keep Awake: on", window, host)
        enter(window); settle(host, 8)
        check(focused(host) == "Back from Keep Awake: on", "rings: opening Keep Awake puts focus on its Back row (\(focused(host)))")
        // Focus leaving the Back row takes its ring away: the difference is the ring.
        let back = moved("Back from Keep Awake: on") { down(window) }
        check((back ?? 0) >= 150, "rings: the Back row draws its ring while focused (\(back.map(String.init) ?? "not reached") pixels changed as focus left)")
    }

    private static func largestScrollView(in view: NSView) -> NSScrollView? {
        func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
        return all(view).max { $0.frame.height < $1.frame.height }
    }

    private static func screenFrame(_ node: Node) -> NSRect? {
        let sel = NSSelectorFromString("accessibilityFrame")
        guard node.element.responds(to: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSRect
        return unsafeBitCast(node.element.method(for: sel), to: Getter.self)(node.element, sel)
    }

    private static func picture(_ node: Node, window: NSWindow, host: NSView) -> (width: Int, height: Int, pixels: [UInt8])? {
        guard let screen = screenFrame(node) else { return nil }
        let inWindow = window.convertFromScreen(screen)
        let frame = CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height).insetBy(dx: -4, dy: -4)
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

    // MARK: The panel window

    private static func panel(check: Check) {
        // A made-up display far off screen, with the status item in its menu bar near the right edge.
        let display = MenuPanelPlacement.Screen(frame: CGRect(x: -30000, y: -30000, width: 1512, height: 982), visibleFrame: CGRect(x: -30000, y: -30000, width: 1512, height: 945),
                                                safeAreaTop: 0)
        let statusWindow = KeyCapableWindow(contentRect: NSRect(x: -30000 + 1480, y: -30000 + 945, width: 28, height: 37), styleMask: [.borderless], backing: .buffered, defer: false)
        statusWindow.isReleasedWhenClosed = false
        let anchor = MenuBarPanelController.Anchor(rect: statusWindow.frame, screen: display, statusWindow: statusWindow)
        var state = MenuPanelState.fixtureFull
        var performed: [MenuPanelAction] = []
        var spoken: [String] = []
        let controller = MenuBarPanelController(readState: { state }, perform: { performed.append($0) }, anchor: { anchor }, appIcon: { _ in nil },
                                                announce: { spoken.append($0) }, root: { AnyView($0.perchWindowRoot(scheme: scheme, fillsSurface: false)) })
        let p = controller.panel
        defer { if controller.isOpen { controller.close(.escape) }; statusWindow.close() }
        // The window that was key before (the Settings window, say).
        // A normal window cannot be key in this process (it is never the active app), so the stand-in is a non-activating panel, which can.
        let settings = NSPanel(contentRect: NSRect(x: -20000, y: -21000, width: 300, height: 200), styleMask: [.nonactivatingPanel, .titled], backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false
        settings.contentView = NSHostingView(rootView: Text("Settings").frame(width: 300, height: 200).perchWindowRoot(scheme: scheme))
        settings.makeKeyAndOrderFront(nil)
        settle(settings.contentView, 3)
        settings.makeKey()
        defer { settings.close() }
        settle(p.contentView)
        check(settings.isKeyWindow, "panel: the Settings stand-in is key before the panel opens")

        controller.open(); settle(p.contentView, 10)
        check(controller.isOpen && p.isVisible && p.isKeyWindow, "panel: it opens, shown and key (so the keyboard works)")
        check(p.level == .statusBar && p.styleMask.contains(.nonactivatingPanel) && p.collectionBehavior.contains(.fullScreenAuxiliary) && p.collectionBehavior.contains(.canJoinAllSpaces),
              "panel: non-activating, at the status bar level, on every space and over full-screen apps")
        check(display.visibleFrame.contains(p.frame) && p.frame.maxY <= anchor.rect.minY - MenuPanelPlacement.gap + 0.5 && p.frame.maxX <= display.visibleFrame.maxX - MenuPanelPlacement.margin + 0.5,
              "panel: placed under its item on the item's own display, inside the visible frame (\(p.frame))")
        check(p.frame.height > 300, "panel: it is as tall as its rows want, up to the display (\(p.frame.height))")
        check(spoken == ["Perch menu"], "panel: opening is announced to VoiceOver (\(spoken))")
        check(controller.installedCount == 8, "panel: while open it has its monitors, observers and refresh timer installed (\(controller.installedCount) of 8)")
        // It follows the state while open.
        state.mirror = true
        settle(p.contentView, 9, 0.1)
        check(controller.host.model.row(id: "mirror")?.kind == .toggle(true), "panel: a change made while it is open is shown within half a second")
        // Escape at the top: closed, everything removed, the Settings window key again.
        escape(p); settle(p.contentView, 4)
        check(!controller.isOpen && controller.lastClose == .escape && !p.isVisible, "panel: Escape closes it (\(controller.lastClose?.rawValue ?? "open"))")
        check(controller.installedCount == 0, "panel: closing by Escape removes everything it installed (\(controller.installedCount) left)")
        check(settings.isKeyWindow, "panel: the window that was key before has the keyboard again")
        check(spoken == ["Perch menu", "Perch menu closed"], "panel: closing is announced (\(spoken))")

        // Every other way it closes removes everything too.
        func closesBy(_ reason: MenuBarPanelController.CloseReason, _ act: () -> Void) {
            controller.open(); settle(p.contentView, 4)
            act(); settle(p.contentView, 4)
            check(!controller.isOpen && controller.lastClose == reason && controller.installedCount == 0,
                  "panel: \(reason.rawValue) closes it and removes everything (\(controller.lastClose?.rawValue ?? "still open"), \(controller.installedCount) left)")
        }
        closesBy(.statusItem) { controller.toggle() }
        closesBy(.outsideClick) { click(in: settings) }
        closesBy(.deactivated) { NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp) }
        closesBy(.otherMenu) { NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: NSMenu()) }
        closesBy(.spaceChanged) { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared) }
        closesBy(.action) {
            if let quit = MaterialAccessibilityCheck.walk(p.contentView!, limit: 6000).first(where: { $0.role == "AXButton" && $0.label == "Quit Perch" }) { _ = MaterialAccessibilityCheck.performPress(quit) }
        }
        check(performed.last == .quit, "panel: Quit Perch ran its action once the panel had closed (\(performed.map { "\($0)" }))")
        // Task 17 (review M4): a close the panel did not make itself gives the keyboard back while Perch is the active app, and not once another app took
        // over. This process is never the active app, so the controller is told which it is.
        func keyAfter(_ reason: MenuBarPanelController.CloseReason, active: Bool, _ act: () -> Void) -> Bool {
            settings.makeKey(); settle(settings.contentView, 3)
            controller.appIsActive = { active }
            controller.open(); settle(p.contentView, 4)
            let opened = p.isKeyWindow && !settings.isKeyWindow
            act(); settle(p.contentView, 4)
            controller.appIsActive = { NSApp.isActive }
            check(opened && controller.lastClose == reason, "panel: \(reason.rawValue) closed it with the panel key first (\(controller.lastClose?.rawValue ?? "still open"))")
            return settings.isKeyWindow
        }
        check(keyAfter(.spaceChanged, active: true) { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared) },
              "panel: a space change while Perch is active gives the keyboard back to the window that had it")
        check(keyAfter(.screensChanged, active: true) { NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp) },
              "panel: a display change while Perch is active gives the keyboard back")
        check(keyAfter(.otherMenu, active: true) { NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: NSMenu()) },
              "panel: another Perch menu opening gives the keyboard back")
        check(!keyAfter(.deactivated, active: false) { NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp) },
              "panel: when another app took over, no Perch window is made key")
        // Review fix: after a space change, a window left on the old Space is not made key (typing would go where nobody can see it). The stand-in is
        // told it is off the active Space, because a second Space cannot be made in this process.
        controller.isOnActiveSpace = { $0 !== settings }
        check(!keyAfter(.spaceChanged, active: true) { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared) },
              "panel: a space change does not make key a window left on the old Space")
        check(!keyAfter(.escape, active: true) { escape(p) }, "panel: nor does Escape, when the window that had the keyboard is on another Space")
        controller.isOnActiveSpace = { $0.isOnActiveSpace }
        // Command-Comma opens Settings from the panel.
        performed = []
        closesBy(.action) { key(p, ",", 43, modifiers: .command) }
        check(performed == [.openSettings], "panel: Command-Comma opens Settings (\(performed))")
        // A click on the status item's own window is the status item's (it toggles); the panel does not close itself for it.
        controller.open(); settle(p.contentView, 4)
        click(in: statusWindow); settle(p.contentView, 3)
        check(controller.isOpen, "panel: a click on the status item is not an outside click")
        click(in: p); settle(p.contentView, 3)
        check(controller.isOpen, "panel: nor is a click inside the panel")
        controller.close(.escape); settle(p.contentView, 2)
        // Opening and closing quickly: one panel, nothing left behind.
        let before = NSApp.windows.filter { $0 is MenuBarPanel }.count
        for _ in 0..<25 { controller.toggle() }
        settle(p.contentView, 3)
        check(controller.isOpen && controller.installedCount == 8, "panel: after 25 quick clicks it is open once, installed once (\(controller.installedCount))")
        controller.toggle(); settle(p.contentView, 3)
        check(!controller.isOpen && controller.installedCount == 0, "panel: and the 26th closes it with nothing left (\(controller.installedCount))")
        check(NSApp.windows.filter { $0 is MenuBarPanel }.count == before && before == 1, "panel: one panel window throughout (\(before), then \(NSApp.windows.filter { $0 is MenuBarPanel }.count))")
        // A drilled-in page closes back to the top next time.
        controller.open(); settle(p.contentView, 4)
        controller.host.open("advanced"); settle(p.contentView, 4)
        controller.close(.escape)
        controller.open(); settle(p.contentView, 4)
        check(controller.host.navigation.path.isEmpty, "panel: it opens at the top level again")
        controller.close(.escape)
    }

    private static func click(in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: 5, y: 5), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
}
