import AppKit
import RemapperCore
import SwiftUI

/// The presenting pages' part of `--material-a11y-check` (Task 14): Keep Awake, Hide Desktop and Focus Dim, Mirror, Pointer tools, Always On Top, Zoom and
/// Draw, Keystrokes, Workspaces (and its sheets) and Audio, the real pages in the real shell (or, for the sheets, in their stand-in) with MADE-UP state only
/// (`PresentingPagesDemo`), drawn in process in a key window that is never on screen. Nothing starts a camera, an overlay, a sound, a pin, a workspace run or an
/// audio change: every button that would writes a line in `PresentingPictures.recorded` instead, and the check reads those lines back.
///
/// It checks what VoiceOver is told (each switch, button, slider, menu and checkbox named; the sheets' rows; the notices and cards), that each control is ONE
/// Tab stop (a full turn of Tab meets it once), that every Tab stop has a name, that real keys work (Space and Return on switches and buttons), that the focus ring
/// is DRAWN (the probe reads the pixels around a control before and after it takes real keyboard focus, and fails when the ring is not there), and that the menus
/// the pages open hold what they should (built as the page builds them, never opened: an `NSMenu` runs its own event loop). Tab outside a text field is
/// `selectNextKeyView` (see SettingsShellAccessibilityCheck); the other keys are real key events.
@MainActor
enum PresentingAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
    typealias Node = MaterialAccessibilityCheck.Node
    typealias Check = (Bool, String) -> Void

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("presenting, workspaces and audio pages (Task 14; the real pages with made-up state, real key events, nothing reaches a camera, overlay, sound, window or audio device):")
        // PERCH_A11Y_PAGE=awake,audio (names below) runs only those parts, while working on a page.
        let only = ProcessInfo.processInfo.environment["PERCH_A11Y_PAGE"].map { Set($0.split(separator: ",").map(String.init)) }
        func part(_ name: String, _ body: () -> Void) { if only == nil || only!.contains(name) { body() } }
        part("awake") { keepAwake(check: check); keepAwakeFocus(check: check) }
        part("desktop") { desktop(check: check) }
        part("mirror") { mirror(check: check) }
        part("pointer") { pointerTools(check: check) }
        part("pin") { alwaysOnTop(check: check) }
        part("zoom") { zoomDraw(check: check) }
        part("keys") { keystrokes(check: check) }
        part("workspaces") { workspaces(check: check) }
        part("sheets") { workspaceSheets(check: check) }
        part("audio") { audio(check: check) }
        part("hyper") { hyperKey(check: check) }
        part("menus") { menus(check: check); menuPaths(check: check) }
        part("rings") { focusRings(check: check) }
        part("motion") { motionAndContrast(check: check) }
        PresentingPictures.reset()
        return failures
    }

    // MARK: Helpers (as SystemPagesAccessibilityCheck)

    private static let highScheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: true)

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
    private static func space(_ window: NSWindow) { key(window, " ", 49) }
    private static func enter(_ window: NSWindow) { key(window, "\r", 36) }
    private static func escape(_ window: NSWindow) { key(window, "\u{1B}", 53) }
    /// Tab: in a text field the field editor owns the key (a real Tab key event moves on); anywhere else it is `selectNextKeyView`.
    private static func tab(_ window: NSWindow) {
        if window.firstResponder is NSTextView { key(window, "\t", 48) } else { window.selectNextKeyView(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    }

    private static var lastWalk: [Node] = []
    private static func nodes(_ host: NSView) -> [Node] { lastWalk = MaterialAccessibilityCheck.walk(host, limit: 12000); return lastWalk }
    private static func focused(_ host: NSView) -> String {
        let hit = MaterialAccessibilityCheck.walk(host, limit: 12000).first { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }
        let debug = ProcessInfo.processInfo.environment["PERCH_A11Y_DEBUG"] != nil
        if debug, let hit, hit.label == "-" { MaterialAccessibilityCheck.say("  debug: focused node \(hit.role)|\(hit.subrole)|\(hit.value)|\(hit.help)") }
        // The one native control SwiftUI wraps in an unnamed group is the colour well: when it holds keyboard focus, its own name. Any other unnamed focus fails.
        if hit == nil || hit?.label == "-", let well = host.window?.firstResponder as? NSColorWell, let name = well.accessibilityLabel(), !name.isEmpty { return name }
        if let hit { return hit.label }
        if debug { MaterialAccessibilityCheck.say("  debug: first responder \(String(describing: host.window?.firstResponder))") }
        return "-"
    }
    @discardableResult
    private static func tab(until done: (String) -> Bool, _ window: NSWindow, _ host: NSView, limit: Int = 80) -> Bool {
        for _ in 0..<limit {
            if done(focused(host)) { return true }
            tab(window); settle(host, 1, 0.05)
        }
        return done(focused(host))
    }
    /// One full turn of Tab: the names of the stops in order. It ends when the first three stops come round again together (a name can repeat in a page, "Shortcut"
    /// or "Opacity", and so can a pair; three in a row is the turn), or at `limit`.
    private static func cycle(_ window: NSWindow, _ host: NSView, limit: Int = 90) -> [String] {
        var seen: [String] = []
        for _ in 0..<limit {
            tab(window); settle(host, 1, 0.04)
            seen.append(focused(host))
            if seen.count > 6, Array(seen.suffix(3)) == Array(seen.prefix(3)) { seen.removeLast(3); break }
        }
        return seen
    }
    private static func button(_ all: [Node], _ name: String) -> Node? { all.first { $0.role == "AXButton" && $0.label == name } }
    private static func isSwitch(_ n: Node) -> Bool { n.subrole == "AXSwitch" || n.role == "AXCheckBox" }
    private static func control(_ all: [Node], _ name: String) -> Node? { all.first { $0.label == name && $0.role != "AXStaticText" && $0.role != "AXHeading" } }
    private static func says(_ all: [Node], _ text: String) -> Bool { all.contains { ($0.label + " " + $0.value + " " + $0.valueDescription).contains(text) } }
    private static func recorded(_ prefix: String) -> Int { PresentingPictures.recorded.filter { $0.hasPrefix(prefix) }.count }
    private static func switchIsOn(_ all: [Node], _ name: String) -> Bool? {
        guard let n = all.first(where: { $0.label == name && isSwitch($0) }) else { return nil }
        return n.value == "1" || n.value.lowercased() == "on" || n.value.lowercased() == "true"
    }

    private static func fixture(_ screen: MaterialSnapshot.ShellScreen, width: CGFloat = 900, height: CGFloat = 2600, high: Bool = false,
                                root: (AnyView) -> AnyView = { $0 }) -> (window: NSWindow, host: NSHostingView<AnyView>, store: SettingsStore, nav: SettingsNavigation) {
        PresentingPictures.recorded = []
        let f = MaterialSnapshot.shellFixture(screen, width: width)
        let (w, h) = window(f.view, width: width, height: height, high: high, root: root)
        return (w, h, f.store, f.nav)
    }

    private static func screenFrame(_ node: Node) -> NSRect? {
        let sel = NSSelectorFromString("accessibilityFrame")
        guard node.element.responds(to: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSRect
        return unsafeBitCast(node.element.method(for: sel), to: Getter.self)(node.element, sel)
    }

    /// The pixels within 10 points of the control's frame, drawn now (the probe's picture of a control before and after it takes keyboard focus).
    private static func picture(_ node: Node, window: NSWindow, host: NSView) -> (width: Int, height: Int, pixels: [UInt8])? {
        guard let screen = screenFrame(node) else { return nil }
        let inWindow = window.convertFromScreen(screen)
        let frame = CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY, width: inWindow.width, height: inWindow.height).insetBy(dx: -10, dy: -10)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let dir = ProcessInfo.processInfo.environment["PERCH_A11Y_DUMP"], let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ring-\(node.label.prefix(20))-\(Int(Date().timeIntervalSince1970 * 1000) % 100000).png"))
        }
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

    /// Tabs to the control named `name` and checks its focus ring is DRAWN: the picture of the control and the 10 points around it changes where the ring goes
    /// (many pixels move a long way in colour: the ring is a 3 point line against the surface, while a state layer only tints). Fails when the ring is
    /// missing (or the control cannot be found or reached).
    private static func ringDrawn(_ name: String, in window: NSWindow, host: NSView, what: String, check: Check) {
        guard let moved = ringMoved(name, in: window, host: host, what: what, check: check) else { return }
        check(moved >= 150, "\(what): the focus ring of \(name) is drawn with real keyboard focus (\(moved) pixels changed a long way)")
    }

    private static func ringMoved(_ name: String, in window: NSWindow, host: NSView, what: String, check: Check) -> Int? {
        func target() -> Node? { nodes(host).first { $0.label == name && $0.role != "AXStaticText" && $0.role != "AXGroup" } ?? nodes(host).first { $0.label == name && $0.role != "AXStaticText" } }
        guard let before = target(), let was = picture(before, window: window, host: host) else {
            check(false, "\(what): the focus ring of \(name) can be probed (control not found or has no frame)"); return nil
        }
        guard tab(until: { $0 == name }, window, host) else { check(false, "\(what): Tab reaches \(name) for the ring probe"); return nil }
        settle(host, 4)
        guard let now = target(), let with = picture(now, window: window, host: host), with.width == was.width, with.height == was.height else {
            check(false, "\(what): the focus ring of \(name) can be probed after Tab"); return nil
        }
        var moved = 0
        for i in stride(from: 0, to: with.pixels.count, by: 3) {
            let d = abs(Int(with.pixels[i]) - Int(was.pixels[i])) + abs(Int(with.pixels[i + 1]) - Int(was.pixels[i + 1])) + abs(Int(with.pixels[i + 2]) - Int(was.pixels[i + 2]))
            if d > 120 { moved += 1 }
        }
        return moved
    }

    /// Every named control appears once in a full turn of Tab (so it is ONE stop), none is unnamed, and these are all reached.
    private static func tabStops(_ seen: [String], names: [String], what: String, check: Check) {
        check(!seen.contains("-") && !seen.contains(""), "\(what): every Tab stop has a name (\(seen.filter { $0 == "-" || $0.isEmpty }.count) unnamed of \(seen.count))")
        var bad = seen.contains("-") || seen.contains("")
        for name in names {
            let n = seen.filter { $0 == name }.count
            if n != 1 { bad = true }
            check(n == 1, "\(what): \(name) is exactly one Tab stop (\(n))")
        }
        if bad { MaterialAccessibilityCheck.say("  info: the Tab stops in order: \(seen)") }
        if bad { for n in lastWalk where n.role.contains("Color") || n.subrole.contains("Color") { MaterialAccessibilityCheck.say("  info: \(n.role)|\(n.subrole)|\(n.label)|\(n.value)|\(n.help)") } }
    }

    /// Types into the text field named `label`: gives it keyboard focus and inserts the text through its field editor, as typing would.
    private static func type(_ text: String, intoFieldNamed label: String, window: NSWindow, host: NSView) -> Bool {
        func find(_ view: NSView) -> NSTextField? {
            if let f = view as? NSTextField, f.accessibilityLabel() == label || f.accessibilityLabel()?.hasPrefix(label) == true { return f }
            for sub in view.subviews { if let f = find(sub) { return f } }
            return nil
        }
        guard let field = find(host), window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView else { return false }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        settle(host, 4)
        return true
    }

    /// WCAG 2.5.3 (Label in Name): the words a button shows must be in its accessible name, so a person who says what they see (Voice Control) reaches it.
    /// For each button and checkbox, the static texts drawn inside its frame are the words it shows; `normalised` ignores case and the punctuation a label
    /// drops ("Choose…" and "Choose how to start" agree). Returns how many controls had visible words (so the check cannot pass by looking at nothing).
    @discardableResult
    private static func labelsHoldVisibleWords(_ all: [Node], what: String, minimum: Int, check: Check) -> Int {
        var examined = 0
        var bad: [String] = []
        for control in all where control.role == "AXButton" {
            // An icon button's identifier is its symbol's name (it shows no words); a MaterialButton's is its title.
            guard let shown = MaterialAccessibilityCheck.object(control.element, "accessibilityIdentifier") as? String, !shown.isEmpty,
                  NSImage(systemSymbolName: shown, accessibilityDescription: nil) == nil else { continue }
            examined += 1
            if !normalised(control.label).contains(normalised(shown)) { bad.append("\(control.label) shows \"\(shown)\"") }
        }
        check(bad.isEmpty, "\(what): every button's name holds the words it shows, Label in Name (\(bad.isEmpty ? "\(examined) examined" : bad.joined(separator: "; ")))")
        check(examined >= minimum, "\(what): and the check looked at the buttons' words (\(examined) of at least \(minimum))")
        return examined
    }

    /// Case and the punctuation a label drops ("Choose…", "Choose how to start") do not count.
    private static func normalised(_ t: String) -> String { t.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.split(separator: " ").joined(separator: " ") }

    /// Switches and checkboxes show their words beside them (the item's headline), not inside: for these the words are given.
    private static func namesHoldWords(_ all: [Node], _ pairs: [(shown: String, role: (Node) -> Bool)], what: String, check: Check) {
        for (shown, role) in pairs {
            let found = all.filter(role)
            check(!found.isEmpty && found.allSatisfy { normalised($0.label).contains(normalised(shown)) }, "\(what): every control that shows \"\(shown)\" has a name that holds it (\(found.count): \(found.prefix(2).map(\.label)))")
        }
    }

    // MARK: Keep Awake

    private static func keepAwake(check: Check) {
        let (window, host, store, _) = fixture(.awake)
        defer { window.contentView = nil; window.close() }
        var all = nodes(host)
        let names = ["Keep the Mac awake", "Turn it on when Perch starts", "Let the screen saver and display sleep start", "Turn it off when the battery gets low"]
        for n in names { check(all.contains { $0.label == n && isSwitch($0) }, "keep awake: \(n) is a named switch") }
        check(says(all, "Keeping the Mac awake until 15:30, 42 min left"), "keep awake: the time left is read out with the switch")
        check(switchIsOn(all, "Keep the Mac awake") == true, "keep awake: the master switch says it is on")
        check(all.contains { $0.label == "Weekdays 09:00 to 17:00" && isSwitch($0) } && all.contains { $0.label == "Weekends 10:00 to 12:00" && isSwitch($0) }, "keep awake: each schedule is a named switch (\(all.filter { isSwitch($0) }.map(\.label)))")
        check(button(all, "Delete the schedule Weekdays 09:00 to 17:00") != nil && button(all, "Delete the schedule Weekends 10:00 to 12:00") != nil, "keep awake: each schedule has a Delete button named for it (\(all.filter { $0.label.hasPrefix("Delete") }.map(\.label)))")
        check(button(all, "Choose how to start Keep Awake") != nil && button(all, "Add") != nil, "keep awake: Choose how to start Keep Awake and Add are named buttons")
        check(button(all, "Add")?.enabled == false, "keep awake: Add is held back while nothing is typed")
        check(all.contains { $0.label == "Low battery is" && $0.role == "AXSlider" && ($0.value + $0.valueDescription).contains("20") }, "keep awake: the low battery slider is adjustable and says 20%")
        check(all.contains { $0.label == "Keep it on for" }, "keep awake: the duration menu is named")
        check(button(all, "Shortcut to turn it on and off, Not set") != nil, "keep awake: the shortcut recorder is a named button (\(all.filter { $0.label.hasPrefix("Shortcut") }.map { $0.role + ":" + $0.label + "=" + $0.value }))")
        check(all.contains { $0.label.hasPrefix("Add a schedule") }, "keep awake: the schedule field is named")
        labelsHoldVisibleWords(all, what: "keep awake", minimum: 3, check: check)
        let seen = cycle(window, host)
        tabStops(seen, names: names + ["Choose how to start Keep Awake", "Keep it on for", "Shortcut to turn it on and off, Not set", "Low battery is"], what: "keep awake", check: check)
        // Real keys: Space on the master switch asks to turn it off (into the recorder); Return on another.
        tab(until: { $0 == "Keep the Mac awake" }, window, host)
        space(window); settle(host, 3)
        check(recorded("awake.off") == 1, "keep awake: Space on the master switch asks to turn Keep Awake off (recorded, nothing is kept awake) (\(PresentingPictures.recorded))")
        tab(until: { $0 == "Turn it on when Perch starts" }, window, host)
        space(window); settle(host, 4)
        all = nodes(host)
        check(store.config.keepAwake.startOnLaunch == true && switchIsOn(all, "Turn it on when Perch starts") == true, "keep awake: Space on a switch changes the setting in memory (\(store.config.keepAwake.startOnLaunch))")
        // The schedule field and Add: type by setting the field's value, then Tab to Add and Space.
        let before = store.config.keepAwake.schedules.count
        if type("Mondays from 10:00 to 12:00", intoFieldNamed: "Add a schedule", window: window, host: host) {
            check(button(nodes(host), "Add")?.enabled == true, "keep awake: Add is available once something is typed")
            tab(until: { $0 == "Add" }, window, host)
            space(window); settle(host, 5)
            check(store.config.keepAwake.schedules.count == before + 1, "keep awake: Space on Add adds the schedule (\(before) to \(store.config.keepAwake.schedules.count))")
        } else { check(false, "keep awake: the schedule field can be typed in") }
        // Delete is undoable and works from the keyboard.
        let count = store.config.keepAwake.schedules.count
        tab(until: { $0 == "Delete the schedule Weekdays 09:00 to 17:00" }, window, host)
        space(window); settle(host, 5)
        check(store.config.keepAwake.schedules.count == count - 1, "keep awake: Space on Delete the schedule removes one (\(count) to \(store.config.keepAwake.schedules.count))")
        // The off state: nothing running says nothing about time.
        let (w2, h2, _, _) = fixture(.awakeOff)
        defer { w2.contentView = nil; w2.close() }
        let off = nodes(h2)
        check(switchIsOn(off, "Keep the Mac awake") == false && !says(off, "Keeping the Mac awake"), "keep awake off: the switch is off and says nothing about time")
        check(says(off, "No schedules. Add one to have Keep Awake turn itself on and off"), "keep awake off: with no schedules the page says how to add one")
    }

    /// The master switch is the same control whether Keep Awake is on or off: when its state changes under it (Space, or a timed run ending while it has
    /// focus) keyboard focus must stay on it. The made-up state is flipped and the page told to draw again, as the service's change would.
    private static func keepAwakeFocus(check: Check) {
        let (window, host, store, _) = fixture(.awake)
        defer { window.contentView = nil; window.close() }
        let name = "Keep the Mac awake"
        tab(until: { $0 == name }, window, host)
        for (n, on) in [(1, false), (2, true), (3, false)] {
            PresentingPictures.keepAwake = .init(isOn: on, status: on ? "until 15:30, 42 min left" : "")
            store.config.keepAwake.defaultMinutes = 15 * (n + 1)          // a change the page draws again for
            settle(host, 25, 0.1)
            check(focused(host) == name, "keep awake: keyboard focus is still on the master switch after it turns \(on ? "on" : "off") under it (\(focused(host)))")
            check(switchIsOn(nodes(host), name) == on, "keep awake: and it says it is \(on ? "on" : "off")")
        }
        space(window); settle(host, 3)
        check(recorded("awake.") >= 1 && focused(host) == name, "keep awake: Space on the master switch runs it and focus stays on it (\(focused(host)))")
    }

    // MARK: Hide Desktop and Focus Dim

    private static func desktop(check: Check) {
        let (window, host, _, _) = fixture(.desktop)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        labelsHoldVisibleWords(all, what: "desktop", minimum: 1, check: check)
        for n in ["Hide the desktop icons", "Dim everything but the active window", "Fade from one window to the next", "Ignore system prompts and background helpers"] {
            check(all.contains { $0.label == n && isSwitch($0) }, "desktop: \(n) is a named switch")
        }
        check(switchIsOn(all, "Hide the desktop icons") == true && switchIsOn(all, "Dim everything but the active window") == true, "desktop: the two switches say they are on")
        check(all.contains { $0.label == "How dark" && $0.role == "AXSlider" }, "desktop: How dark is an adjustable slider")
        for n in ["Keep bright", "What it does to the rest", "Dimming colour"] { check(control(all, n) != nil, "desktop: \(n) is named (\(control(all, n)?.role ?? "-"))") }
        check(all.filter { $0.role == "AXButton" && $0.label == "Shortcut, Not set" }.count == 2, "desktop: both shortcut recorders are named buttons")
        let seen = cycle(window, host)
        tabStops(seen, names: ["Hide the desktop icons", "Dim everything but the active window", "How dark", "Keep bright"], what: "desktop", check: check)
        tab(until: { $0 == "Hide the desktop icons" }, window, host)
        space(window); settle(host, 3)
        check(recorded("desktop.show") == 1, "desktop: Space on Hide the desktop icons asks to show them again (recorded, nothing is hidden)")
        tab(until: { $0 == "Dim everything but the active window" }, window, host)
        enter(window); settle(host, 3)
        check(recorded("dim.off") + recorded("dim.on") >= 1, "desktop: a key on the dim switch asks (recorded) (\(PresentingPictures.recorded))")
    }

    // MARK: Mirror

    private static func mirror(check: Check) {
        let (window, host, store, _) = fixture(.mirror, height: 3000)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        labelsHoldVisibleWords(all, what: "mirror", minimum: 2, check: check)
        check(all.contains { $0.label == "Show the Mirror" && isSwitch($0) } && switchIsOn(all, "Show the Mirror") == true, "mirror: Show the Mirror is a named switch that is on")
        for n in ["Camera", "Quality", "Frame rate", "Proportions", "Position", "On"] { check(control(all, n) != nil, "mirror: \(n) is named") }
        check(all.contains { $0.role == "AXGroup" && $0.label == "Shape" }, "mirror: Shape is a named group of buttons (\(all.filter { $0.label == "Shape" }.map(\.role)))")
        check(button(all, "Open Video effects (background blur, Studio Light)") != nil, "mirror: Video effects is a named button")
        check(says(all, "The camera reports 1920 x 1080 at 30 fps"), "mirror: what the camera reports is read out")
        for n in ["Brightness", "Contrast", "Colour", "Size", "Border", "Opacity", "Faded to"] { check(all.contains { $0.label == n && $0.role == "AXSlider" }, "mirror: \(n) is an adjustable slider") }
        let seen = cycle(window, host)
        let shape = ["Square", "Squircle", "Diamond", "Ellipse"]
        check(Set(seen.filter { shape.contains($0) }).count == 1, "mirror: the shape buttons are ONE Tab stop (\(Set(seen.filter { shape.contains($0) }).sorted()))")
        tabStops(seen, names: ["Show the Mirror", "Camera", "Brightness", "Open Video effects (background blur, Studio Light)"], what: "mirror", check: check)
        tab(until: { $0 == "Open Video effects (background blur, Studio Light)" }, window, host)
        space(window); settle(host, 3)
        check(recorded("mirror.videoEffects") == 1, "mirror: Space on Video effects runs it (recorded, nothing opens)")
        tab(until: { $0 == "Show the Mirror" }, window, host)
        space(window); settle(host, 3)
        check(recorded("mirror.hide") == 1, "mirror: Space on Show the Mirror asks to hide it (recorded, no camera)")
        _ = store

        let (w2, h2, _, _) = fixture(.mirrorNoCamera, height: 2600)
        defer { w2.contentView = nil; w2.close() }
        let bad = nodes(h2)
        check(says(bad, "The camera could not start: another app is using it."), "mirror no camera: the message is read out")
        check(says(bad, "No camera was found, so Auto is the only choice"), "mirror no camera: the quality line says Auto is the only choice")
    }

    // MARK: Pointer tools

    private static func pointerTools(check: Check) {
        let (window, host, _, _) = fixture(.pointerTools, height: 3000)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        labelsHoldVisibleWords(all, what: "pointerTools", minimum: 2, check: check)
        let switches = ["Wrap the pointer around the edges of the screens", "Left and right", "Top and bottom", "Hide the pointer when it is not moving", "Hide it as soon as I type",
                        "Tap a key twice to find the pointer", "Jump the pointer from a map of your displays", "Show a picture of each display"]
        for n in switches { check(all.contains { $0.label == n && isSwitch($0) }, "pointer tools: \(n) is a named switch") }
        for n in ["Hide after", "Circle size", "How dark", "Fade away after", "Map size"] { check(all.contains { $0.label == n && $0.role == "AXSlider" }, "pointer tools: \(n) is an adjustable slider") }
        check(says(all, "Pictures need Screen Recording permission"), "pointer tools: the picture note says why pictures need a permission")
        check(button(all, "Try it") != nil && button(all, "Show the map") != nil, "pointer tools: Try it and Show the map are named buttons")
        let seen = cycle(window, host)
        tabStops(seen, names: ["Try it", "Show the map", "Circle size"], what: "pointer tools", check: check)
        tab(until: { $0 == "Try it" }, window, host)
        space(window); settle(host, 3)
        check(recorded("find.try") == 1, "pointer tools: Space on Try it runs it (recorded, no screen dims)")
        tab(until: { $0 == "Show the map" }, window, host)
        enter(window); settle(host, 3)
        check(recorded("jump.show") == 1, "pointer tools: Return on Show the map runs it (recorded)")
    }

    // MARK: Always On Top

    private static func alwaysOnTop(check: Check) {
        let (window, host, _, _) = fixture(.pin)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        labelsHoldVisibleWords(all, what: "alwaysOnTop", minimum: 3, check: check)
        check(button(all, "Pin the front window") != nil, "always on top: Pin the front window is a named button")
        for n in ["Unpin Keynote: Quarterly review", "Unpin Safari", "Unpin all"] { check(button(all, n) != nil, "always on top: \(n) is a named button") }
        // "Unpin all" is said once, by its button (final review: the row's headline said it a second time).
        let unpinAllWords = all.filter { $0.role != "AXButton" && ($0.label == "Unpin all" || $0.value == "Unpin all") }.count
        check(unpinAllWords == 0 && all.filter { $0.role == "AXButton" && $0.label == "Unpin all" }.count == 1,
              "always on top: the words Unpin all appear once, as the button (\(unpinAllWords) other places)")
        check(all.contains { $0.label == "Opacity" && $0.role == "AXSlider" }, "always on top: Opacity is an adjustable slider")
        for n in ["Thin border around the copy", "Click through the copy", "Send clicks on the copy to the real window", "Hide the copy while the real window is in front"] {
            check(all.contains { $0.label == n && isSwitch($0) }, "always on top: \(n) is a named switch")
        }
        let seen = cycle(window, host)
        tabStops(seen, names: ["Pin the front window", "Unpin Safari", "Unpin all", "Opacity"], what: "always on top", check: check)
        tab(until: { $0 == "Pin the front window" }, window, host)
        space(window); settle(host, 3)
        check(recorded("pin.toggle") == 1, "always on top: Space on Pin the front window runs it (recorded, nothing is pinned)")
        tab(until: { $0 == "Unpin Safari" }, window, host)
        enter(window); settle(host, 3)
        check(recorded("pin.unpin 2") == 1, "always on top: Return on Unpin Safari runs it (recorded)")

        let (w2, h2, _, _) = fixture(.pinPermission)
        defer { w2.contentView = nil; w2.close() }
        let off = nodes(h2)
        check(says(off, "Screen Recording permission is off"), "always on top without permission: the permission card says so")
        check(says(off, "There is no other window to pin."), "always on top without permission: the service's message is read out")
        check(button(off, "Open Screen Recording settings") != nil, "always on top without permission: the fix is a named button")
        tab(until: { $0 == "Open Screen Recording settings" }, w2, h2)
        space(w2); settle(h2, 3)
        check(recorded("pin.permission") == 1, "always on top without permission: Space opens the settings (recorded, nothing opens)")
        check(says(off, "Nothing is pinned."), "always on top without permission: with nothing pinned the page says so")
    }

    // MARK: Zoom and Draw

    private static func zoomDraw(check: Check) {
        let (window, host, _, _) = fixture(.zoom, height: 3600)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        labelsHoldVisibleWords(all, what: "zoomDraw", minimum: 3, check: check)
        for n in ["Try zoom", "Try draw", "Start a break"] { check(button(all, n) != nil, "zoom: \(n) is a named button") }
        for n in ["Zoom, Not set", "Draw, Not set", "Break timer, Not set"] { check(button(all, n) != nil, "zoom: the \(n) shortcut recorder is a named button") }
        for n in ["Start at", "Pen width", "Highlighter strength", "Text size", "Length"] { check(all.contains { $0.label == n && $0.role == "AXSlider" }, "zoom: \(n) is an adjustable slider") }
        check(control(all, "Pen colour") != nil && control(all, "Background") != nil, "zoom: Pen colour and Background are named")
        check(button(all, "Play the sound") != nil && control(all, "Sound") != nil, "zoom: the break sound has a menu and a Play button, both named")
        check(all.contains { $0.role == "AXStaticText" && $0.value == "Mouse, Pans the zoomed picture. The point you point at stays under the pointer." }, "zoom: the key reference reads each key with what it does (the first)")
        check(all.contains { $0.role == "AXStaticText" && $0.value == "Esc or right click, Leave drawing (back to the zoom if it began there), then leave." }, "zoom: and the last")
        check(says(all, "Esc or right click"), "zoom: the last key is in the reference")
        let seen = cycle(window, host)
        tabStops(seen, names: ["Try zoom", "Try draw", "Start a break", "Start at", "Play the sound"], what: "zoom", check: check)
        for (name, line) in [("Try zoom", "zoom.tryZoom"), ("Try draw", "zoom.tryDraw"), ("Start a break", "zoom.break")] {
            tab(until: { $0 == name }, window, host)
            space(window); settle(host, 3)
            check(recorded(line) == 1, "zoom: Space on \(name) runs it (recorded, no overlay)")
        }
        tab(until: { $0 == "Play the sound" }, window, host)
        enter(window); settle(host, 3)
        check(recorded("zoom.playSound") == 1, "zoom: Return on Play the sound runs it (recorded, nothing plays)")

        let (w2, h2, _, _) = fixture(.zoomPermission, height: 3600)
        defer { w2.contentView = nil; w2.close() }
        check(says(nodes(h2), "Screen Recording permission is off") && button(nodes(h2), "Open Screen Recording settings") != nil, "zoom without permission: the permission card and its button are read out")
    }

    // MARK: Keystrokes

    private static func keystrokes(check: Check) {
        let (window, host, store, _) = fixture(.keystrokes, height: 3200)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        labelsHoldVisibleWords(all, what: "keystrokes", minimum: 2, check: check)
        for n in ["Keystrokes", "Show the keys on screen", "Play keyboard sounds", "Play the sound of a key coming back up", "Typewriter bell on Return"] {
            check(all.contains { $0.label == n && isSwitch($0) }, "keystrokes: \(n) is a named switch")
        }
        check(all.contains { $0.role == "AXGroup" && $0.label == "Style" }, "keystrokes: Style is a named group of buttons")
        for n in ["Stay on screen for", "Space between keys", "Opacity", "Volume", "Stereo spread"] { check(all.contains { $0.label == n && $0.role == "AXSlider" }, "keystrokes: \(n) is an adjustable slider") }
        for n in ["Show", "On", "Position", "Size", "Transition", "Keyboard"] { check(control(all, n) != nil, "keystrokes: \(n) is named") }
        check(button(all, "Key colour presets") != nil, "keystrokes: the colour presets button is named")
        check(button(all, "Try the keys") != nil && button(all, "Ring the bell") != nil, "keystrokes: Try the keys and Ring the bell are named buttons")
        let seen = cycle(window, host)
        tabStops(seen, names: ["Keystrokes", "Key colour presets", "Try the keys", "Ring the bell", "Volume"], what: "keystrokes", check: check)
        tab(until: { $0 == "Try the keys" }, window, host)
        space(window); settle(host, 3)
        check(recorded("keys.try") == 1, "keystrokes: Space on Try the keys runs it (recorded, no sound)")
        tab(until: { $0 == "Ring the bell" }, window, host)
        enter(window); settle(host, 3)
        check(recorded("keys.bell") == 1, "keystrokes: Return on Ring the bell runs it (recorded)")
        tab(until: { $0 == "Typewriter bell on Return" }, window, host)
        let bellWas = store.config.keystrokes.returnBell
        space(window); settle(host, 4)
        check(bellWas == false && store.config.keystrokes.returnBell == true, "keystrokes: Space on a switch changes the setting in memory (\(bellWas) to \(store.config.keystrokes.returnBell))")
    }

    // MARK: The Keyboard page (the Hyper key)

    /// The Keyboard page with made-up state: on (Active, Karabiner running), failed (a binding on the key, no Accessibility), off. Nothing here runs `hidutil`,
    /// makes an event tap or posts a key: the status is the demo's, "Try again" and the permission button write a line down, and the key menu and the
    /// recording of another key are the same system parts as elsewhere (`ShortcutCapture` is covered by the shortcut editor's check).
    private static func hyperKey(check: Check) {
        let (window, host, store, _) = fixture(.hyper, height: 1700)
        defer { window.contentView = nil; window.close() }
        var all = nodes(host)
        check(all.contains { $0.label == "Use a Hyper key" && isSwitch($0) } && switchIsOn(all, "Use a Hyper key") == true, "hyper: Use a Hyper key is a named switch and it is on")
        check(control(all, "Hyper key").map { $0.role == "AXButton" && $0.value.contains("Caps Lock") } == true, "hyper: the Hyper key menu is named and says Caps Lock (\(control(all, "Hyper key").map { $0.role + "|" + $0.value } ?? "missing"))")
        check(control(all, "When tapped on its own").map { $0.value.contains("Escape") } == true, "hyper: the tap action is named and says Escape")
        check(!all.contains { $0.label.hasPrefix("Shortcut to press") } && !says(all, "A quick tap toggles capitals"), "hyper: no shortcut editor and no Caps Lock note while the tap is Escape")
        check(says(all, "Active"), "hyper: the status says Active")
        check(says(all, "Karabiner-Elements is running. It grabs the physical keyboards before Perch does, so Hyper will not take effect. Quit Karabiner-Elements first, or remove its Caps Lock rule and then quit it."), "hyper: the Karabiner note is read out")
        check(says(all, "Hyper holds Command, Option, Control and Shift together. Caps Lock stops toggling capitals while this is on."), "hyper: the help text is read out")
        check(!all.contains { $0.label.contains("could not") }, "hyper: no failure is shown while it works")
        let seen = cycle(window, host)
        tabStops(seen, names: ["Use a Hyper key", "Hyper key", "When tapped on its own"], what: "hyper", check: check)
        tab(until: { $0 == "Use a Hyper key" }, window, host)
        space(window); settle(host, 4)
        all = nodes(host)
        check(store.config.hyperKey.enabled == false && switchIsOn(all, "Use a Hyper key") == false, "hyper: Space on the switch turns it off in memory (\(store.config.hyperKey.enabled))")
        check(says(all, "Off") && !says(all, "Active"), "hyper: and the status says Off, no longer Active")
        store.config.hyperKey.enabled = true; settle(host, 4)

        let (w2, h2, _, _) = fixture(.hyperFailed, height: 1700)
        defer { w2.contentView = nil; w2.close() }
        all = nodes(h2)
        labelsHoldVisibleWords(all, what: "hyper (failed)", minimum: 1, check: check)
        check(says(all, "Could not apply: a keyboard did not take the change"), "hyper: a failure is read out in the status")
        check(says(all, "The Hyper key could not be set up: a keyboard did not take the change"), "hyper: and in a card at the top")
        check(says(all, "F1 already has a button binding"), "hyper: a key a button binding already uses gets a plain warning")
        check(control(all, "Hyper key").map { $0.value.contains("F1") } == true, "hyper: the chosen key, F1, is the menu's value (\(control(all, "Hyper key").map(\.value) ?? "missing"))")
        check(button(all, "Open Accessibility settings") != nil && says(all, "Accessibility permission is off"), "hyper: the missing permission has its card and its button")
        check(button(all, "Try again") != nil, "hyper: Try again is a named button")
        check(!says(all, "Karabiner-Elements is running"), "hyper: no Karabiner note when it is not running")
        tab(until: { $0 == "Try again" }, w2, h2)
        space(w2); settle(h2, 3)
        check(recorded("hyper.retry") == 1, "hyper: Space on Try again runs it (recorded, nothing is applied)")

        let (w3, h3, _, _) = fixture(.hyperOff, height: 1700)
        defer { w3.contentView = nil; w3.close() }
        all = nodes(h3)
        check(switchIsOn(all, "Use a Hyper key") == false && says(all, "Off") && button(all, "Try again") == nil, "hyper (off): the switch is off, the status says Off and there is nothing to retry")
        hyperTapActions(check: check)
    }

    /// The tap actions added after Escape: Caps Lock (offered while Caps Lock is the Hyper key, and a plain note when it no longer is) and a keyboard shortcut
    /// (the shortcut editor, named for the page, bound to the settings). Made-up scenes; nothing is recorded with a real event tap and nothing is posted: the
    /// recording button is never pressed here (the shortcut editor's own check covers recording on the local monitor).
    private static func hyperTapActions(check: Check) {
        let (w4, h4, s4, _) = fixture(.hyperCapsLock, height: 1700)
        defer { w4.contentView = nil; w4.close() }
        var all = nodes(h4)
        labelsHoldVisibleWords(all, what: "hyper (Caps Lock tap)", minimum: 0, check: check)
        check(control(all, "When tapped on its own").map { $0.value.contains("Caps Lock") } == true, "hyper (Caps Lock tap): the tap action is named and says Caps Lock (\(control(all, "When tapped on its own").map(\.value) ?? "missing"))")
        check(says(all, "A quick tap toggles capitals and the keyboard light. Holding it, or pressing another key or a mouse button while it is down, is Hyper and leaves Caps Lock alone."), "hyper (Caps Lock tap): the note on how a tap and a hold differ is read out")
        check(!says(all, "Caps Lock is not the Hyper key now") && !all.contains { $0.label.hasPrefix("Shortcut to press") }, "hyper (Caps Lock tap): no warning and no shortcut editor")
        check(s4.config.hyperKey.effectiveTapAction == .capsLock, "hyper (Caps Lock tap): the tap really is Caps Lock while Caps Lock is the key")
        tabStops(cycle(w4, h4), names: ["Use a Hyper key", "Hyper key", "When tapped on its own"], what: "hyper (Caps Lock tap)", check: check)

        let (w5, h5, s5, _) = fixture(.hyperCapsLockStale, height: 1700)
        defer { w5.contentView = nil; w5.close() }
        all = nodes(h5)
        check(control(all, "When tapped on its own").map { $0.value.contains("Caps Lock") } == true, "hyper (stale Caps Lock): the picker still shows what is saved")
        check(says(all, "Caps Lock is chosen here, but Caps Lock is not the Hyper key now, so a tap does nothing. Choose another action, or make Caps Lock the Hyper key."), "hyper (stale Caps Lock): a plain note says the tap does nothing")
        check(!says(all, "A quick tap toggles capitals"), "hyper (stale Caps Lock): the toggle note is not shown")
        check(s5.config.hyperKey.tapAction == .capsLock && s5.config.hyperKey.effectiveTapAction == .nothing, "hyper (stale Caps Lock): the saved choice is kept, and the tap does nothing")

        let (w6, h6, s6, _) = fixture(.hyperShortcut, height: 1900)
        defer { w6.contentView = nil; w6.close() }
        all = nodes(h6)
        let chips = ["Control", "Option", "Shift", "Command", "Hyper"].map { "Shortcut to press, \($0)" }
        func chip(_ name: String) -> Node? { nodes(h6).first { $0.role == "AXCheckBox" && $0.label == name } }
        labelsHoldVisibleWords(all, what: "hyper (shortcut tap)", minimum: 3, check: check)
        check(control(all, "When tapped on its own").map { $0.value.contains("Keyboard shortcut") } == true, "hyper (shortcut tap): the tap action is named and says Keyboard shortcut")
        check(chips.allSatisfy { name in all.contains { $0.role == "AXCheckBox" && $0.label == name && $0.value == "on" } }, "hyper (shortcut tap): all four modifier chips and Hyper are named for the shortcut and read as on")
        check(all.contains { $0.role == "AXButton" && $0.label.hasPrefix("Shortcut to press") && $0.label.contains("R") && !$0.label.contains(", Key") && !$0.label.hasPrefix("Clear") },
              "hyper (shortcut tap): the recording button is named for the shortcut and says its keys (\(all.filter { $0.label.contains("Shortcut to press") }.map { $0.role + ":" + $0.label }))")
        check(all.contains { $0.role == "AXButton" && $0.label == "Shortcut to press, Key, R" }, "hyper (shortcut tap): the Key menu is named and says R")
        check(says(all, "A quick tap presses ⌃⌥⇧⌘R. Any of the four modifiers can be used."), "hyper (shortcut tap): the summary says what a tap presses")
        let seen = cycle(w6, h6)
        tabStops(seen, names: ["Use a Hyper key", "Hyper key", "When tapped on its own"] + chips + ["Shortcut to press, Key, R"], what: "hyper (shortcut tap)", check: check)
        let editor = seen.filter { $0.contains("hortcut to press") }
        check(editor == ["Shortcut to press, ⌃⌥⇧⌘R", "Clear Shortcut to press"] + chips + ["Shortcut to press, Key, R"], "hyper (shortcut tap): the editor is the recording button, Clear, five chips and the Key menu, each one Tab stop, in that order (\(editor))")
        // Space on a chip changes the saved modifiers in memory; Hyper clears and sets all four.
        _ = tab(until: { $0 == "Shortcut to press, Shift" }, w6, h6)
        space(w6); settle(h6, 4)
        check(s6.config.hyperKey.tapModifiers == ["control", "option", "command"] && chip("Shortcut to press, Hyper")?.value == "off", "hyper (shortcut tap): Space on Shift takes it off in the settings and Hyper reads as off (\(s6.config.hyperKey.tapModifiers))")
        _ = tab(until: { $0 == "Shortcut to press, Hyper" }, w6, h6)
        space(w6); settle(h6, 4)
        check(s6.config.hyperKey.tapModifiers == ShortcutModifiers.hyper && s6.config.hyperKey.tapKeyCode == 15, "hyper (shortcut tap): Space on Hyper sets all four and keeps the key (\(s6.config.hyperKey.tapModifiers))")
        space(w6); settle(h6, 4)
        check(s6.config.hyperKey.tapModifiers.isEmpty && s6.config.hyperKey.tapKeyCode == 15, "hyper (shortcut tap): and again clears all four, keeping the key")
        // With no key set the page says the tap does nothing.
        s6.config.hyperKey.tapKeyCode = nil; settle(h6, 4)
        all = nodes(h6)
        check(says(all, "No shortcut is set, so a tap does nothing.") && s6.config.hyperKey.hasTapShortcut == false, "hyper (shortcut tap): with no key set the page says a tap does nothing")
    }

    // MARK: Workspaces

    private static func workspaces(check: Check) {
        let (window, host, store, _) = fixture(.workspaces, height: 3000)
        defer { window.contentView = nil; window.close() }
        var all = nodes(host)
        labelsHoldVisibleWords(all, what: "workspaces", minimum: 4, check: check)
        namesHoldWords(all, [("Open it if closed", { isSwitch($0) && $0.label.hasPrefix("Open") })], what: "workspaces", check: check)
        check(button(all, "Capture open windows…") != nil, "workspaces: Capture open windows is a named button")
        for name in ["Conference talk", "Coding", "Video call"] {
            check(button(all, "Run \(name)") != nil, "workspaces: Run \(name) is a named button")
            check(button(all, "More for \(name)") != nil, "workspaces: More for \(name) is a named button")
        }
        check(button(all, "Run Coding")?.enabled == true, "workspaces: Run is available when nothing runs and the workspace has apps")
        check(all.contains { $0.label == "Open it if closed, Keynote" && isSwitch($0) }, "workspaces: each app's Open it if closed is a named checkbox")
        check(switchIsOn(all, "Open it if closed, Notes") == false, "workspaces: the app that is only opened when asked says its checkbox is off")
        check(button(all, "Remove Xcode") != nil && button(all, "More for Xcode") != nil, "workspaces: each app has a Remove and a More button, named for it")
        check(button(all, "Where Keynote goes: Fills the display on Studio Display") != nil, "workspaces: where an app goes is a named button saying where (\(all.filter { $0.label.hasPrefix("Where Keynote") }.map(\.label)))")
        check(says(all, "This item has no Mac app, so it is skipped here."), "workspaces: an item from another platform says it is skipped")
        check(says(all, "Only a window whose title contains"), "workspaces: a title rule is read out")
        check(all.contains { $0.role == "AXButton" && $0.label == "Change the order" && $0.value.contains("Hidden") }, "workspaces: Change the order is a disclosure button")
        let seen = cycle(window, host)
        tabStops(seen, names: ["Capture open windows…", "Run Conference talk", "More for Coding", "Remove Xcode", "Open it if closed, Keynote", "Change the order"], what: "workspaces", check: check)
        // Space on Run runs it (into the recorder); Run is an act and never turns on.
        tab(until: { $0 == "Run Coding" }, window, host)
        space(window); settle(host, 3)
        check(recorded("workspace.run demo-2") == 1, "workspaces: Space on Run Coding runs it (recorded, no window moves)")
        check(button(nodes(host), "Run Coding")?.selected != true, "workspaces: Run is an act: it is never lit or selected")
        // The checkbox changes the setting; Remove is undoable and removes.
        tab(until: { $0 == "Open it if closed, Keynote" }, window, host)
        space(window); settle(host, 4)
        check(store.config.workspaces[0].items[0].launchIfClosed == false, "workspaces: Space on Open it if closed, Keynote changes it in memory")
        let before = store.config.workspaces[1].items.count
        tab(until: { $0 == "Remove Terminal" }, window, host)
        space(window); settle(host, 4)
        check(store.config.workspaces[1].items.count == before - 1, "workspaces: Space on Remove Terminal removes the app (\(before) to \(store.config.workspaces[1].items.count))")
        // Capture opens its sheet (a real native sheet), Escape closes it.
        all = nodes(host)
        tab(until: { $0 == "Capture open windows…" }, window, host)
        space(window); settle(host, 10, 0.1)
        if let sheet = window.attachedSheet {
            let inSheet = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 800)
            check(inSheet.contains { $0.label == "Save workspace" } && inSheet.contains { $0.label == "Cancel" } && inSheet.contains { $0.label == "Refresh" }, "workspaces: the capture sheet has Refresh, Cancel and Save workspace")
            escape(sheet); settle(host, 10, 0.1)
            check(window.attachedSheet == nil, "workspaces: Escape closes the capture sheet")
        } else { check(false, "workspaces: Space on Capture opens the capture sheet (none opened)") }

        // The order list unfolds, and each row can be moved by keys through VoiceOver actions.
        let (w2, h2, _, _) = fixture(.workspacesOrder, height: 3000)
        defer { w2.contentView = nil; w2.close() }
        let ordered = nodes(h2)
        check(ordered.contains { $0.label == "Change the order" && ($0.value.contains("Shown")) }, "workspaces order: the disclosure says the list is shown (\(ordered.filter { $0.label == "Change the order" }.map(\.value)))")
        check(says(ordered, "4 apps") && says(ordered, "2 apps"), "workspaces order: each workspace's size is read out in the list")

        let (w3, h3, _, _) = fixture(.workspacesRunning, height: 3000)
        defer { w3.contentView = nil; w3.close() }
        let running = nodes(h3)
        check(says(running, "Running Coding: placing Terminal (2 of 2)"), "workspaces running: the progress is read out")
        check(button(running, "Running Coding")?.enabled == false && button(running, "Run Conference talk")?.enabled == false, "workspaces running: nothing else can start while one runs")

        let (w4, h4, _, _) = fixture(.workspacesEmpty, height: 900)
        defer { w4.contentView = nil; w4.close() }
        check(says(nodes(h4), "No workspaces yet."), "workspaces empty: the page says how to make one")

        let (w5, h5, _, _) = fixture(.workspacesPermission, height: 3000)
        defer { w5.contentView = nil; w5.close() }
        let perm = nodes(h5)
        check(says(perm, "Accessibility permission is off") && button(perm, "Open Accessibility settings") != nil, "workspaces without permission: the card and its button are read out")
    }

    // MARK: The workspace sheets (their stand-ins)

    private static func workspaceSheets(check: Check) {
        do {
            let (window, host, store, _) = fixture(.workspaceCapture, width: 520, height: 700)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            for n in ["Safari, Perch docs", "Notes, Shopping list", "Terminal, zsh", "Calendar"] { check(all.contains { $0.label == n && isSwitch($0) }, "capture sheet: \(n) is a named checkbox") }
            check(all.contains { $0.label == "Name" }, "capture sheet: the name field is named")
            for n in ["Refresh", "Cancel", "Save workspace"] { check(button(all, n) != nil, "capture sheet: \(n) is a named button") }
            let seen = cycle(window, host)
            tabStops(seen, names: ["Safari, Perch docs", "Calendar", "Refresh", "Cancel", "Save workspace"], what: "capture sheet", check: check)
            tab(until: { $0 == "Safari, Perch docs" }, window, host)
            space(window); settle(host, 4)
            check(switchIsOn(nodes(host), "Safari, Perch docs") == false, "capture sheet: Space un-ticks a window")
            let count = store.config.workspaces.count
            tab(until: { $0 == "Save workspace" }, window, host)
            space(window); settle(host, 4)
            check(store.config.workspaces.count == count + 1 && store.config.workspaces.last?.items.count == 3, "capture sheet: Save workspace keeps the three ticked windows (\(store.config.workspaces.last?.items.count ?? -1))")
        }
        do {
            let (window, host, store, _) = fixture(.workspaceAdd, width: 560, height: 700)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            let boxes = ["Notes, Shopping list", "Terminal, zsh", "Calendar"]
            for n in boxes { check(all.contains { $0.label == n && isSwitch($0) }, "add apps sheet: \(n) is a named checkbox (\(all.filter { isSwitch($0) }.map(\.label)))") }
            check(all.filter { isSwitch($0) }.count == 3, "add apps sheet: only the windows the workspace does not have are listed (\(all.filter { isSwitch($0) }.count))")
            check(button(all, "Add")?.enabled == false, "add apps sheet: Add is a named button and is held back while nothing is ticked")
            labelsHoldVisibleWords(all, what: "add apps sheet", minimum: 3, check: check)
            tabStops(cycle(window, host), names: boxes + ["Refresh", "Cancel"], what: "add apps sheet", check: check)
            let before = store.config.workspaces[0].items.count
            tab(until: { $0 == "Calendar" }, window, host)
            space(window); settle(host, 4)
            check(switchIsOn(nodes(host), "Calendar") == true && button(nodes(host), "Add 1 app")?.enabled == true, "add apps sheet: Space ticks a window and Add says how many (\(nodes(host).filter { $0.role == "AXButton" && $0.label.hasPrefix("Add") }.map(\.label)))")
            tab(until: { $0 == "Add 1 app" }, window, host)
            space(window); settle(host, 4)
            check(store.config.workspaces[0].items.count == before + 1 && store.config.workspaces[0].items.last?.appName == "Calendar", "add apps sheet: Space on Add adds the ticked app to the workspace (\(before) to \(store.config.workspaces[0].items.count))")
        }
        do {
            let (window, host, _, _) = fixture(.workspaceRedesign, width: 560, height: 900)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            let boxes = all.filter { isSwitch($0) }.map(\.label)
            check(boxes.contains { $0.contains("In this workspace") } && boxes.contains { $0.contains("New") }, "redesign sheet: each row's state is in its checkbox's name (\(boxes))")
            check(all.contains { $0.label == "Name" } && button(all, "Save changes") != nil, "redesign sheet: the name field and Save changes are named")
            check(!cycle(window, host).contains("-"), "redesign sheet: every Tab stop has a name")
        }
        do {
            let (window, host, store, _) = fixture(.workspaceAddApp, width: 480, height: 640)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            for n in ["Choose app…", "Layout", "Cancel", "Add"] { check(control(all, n) != nil, "add app sheet: \(n) is named") }
            check(says(all, "com.apple.iCal"), "add app sheet: the chosen app's identifier is read out")
            tab(until: { $0 == "Choose app…" }, window, host)
            space(window); settle(host, 3)
            check(recorded("workspace.chooseApp") == 1, "add app sheet: Space on Choose app runs it (recorded, no file panel)")
            let before = store.config.workspaces[0].items.count
            tab(until: { $0 == "Add" }, window, host)
            space(window); settle(host, 4)
            check(store.config.workspaces[0].items.count == before + 1, "add app sheet: Space on Add adds the app (\(before) to \(store.config.workspaces[0].items.count))")
        }
    }

    // MARK: Audio

    private static func audio(check: Check) {
        let (window, host, store, _) = fixture(.audio, height: 2400)
        defer { window.contentView = nil; window.close() }
        var all = nodes(host)
        namesHoldWords(all, [("Show in menu", { isSwitch($0) && $0.label.hasPrefix("Show") && $0.label != "Show Output and Input in the menu bar" }), ("Mute output", { isSwitch($0) && $0.label.hasPrefix("Mute output") }), ("Mute input", { isSwitch($0) && $0.label.hasPrefix("Mute input") })], what: "audio", check: check)
        for n in ["Show Output and Input in the menu bar", "Keep muted devices muted"] { check(all.contains { $0.label == n && isSwitch($0) }, "audio: \(n) is a named switch") }
        for n in ["Show in menu, MacBook Pro Speakers", "Show in menu, AirPods Max", "Show in menu, Zoom Audio Device"] { check(all.contains { $0.label == n && isSwitch($0) }, "audio: \(n) is a named switch") }
        check(switchIsOn(all, "Show in menu, Zoom Audio Device") == false, "audio: a hidden device's switch says it is off")
        for n in ["Mute output, MacBook Pro Speakers", "Mute output, Studio Display", "Mute input, AirPods Max", "Mute output, AirPods Max"] {
            check(all.contains { $0.label == n && isSwitch($0) }, "audio: \(n) is a named switch")
        }
        check(switchIsOn(all, "Mute output, Studio Display") == true, "audio: a muted device's switch says it is on")
        check(says(all, "Muting sets the volume to 0"), "audio: a device with only a volume says muting sets it to 0")
        check(all.contains { $0.label == "Mute output, Zoom Audio Device" && !$0.enabled }, "audio: a device with no mute control has its mute switch held back")
        check(says(all, "This device has no mute control"), "audio: and says why")
        check(all.contains { $0.label == "Mute input, USB Microphone" && !$0.enabled }, "audio: a device that ignores the mute has its mute switch held back")
        check(says(all, "macOS can't mute this device: it ignores the change"), "audio: and says it ignores the change")
        check(all.contains { $0.label == "Mute input, Wave XLR" && !$0.enabled }, "audio: a Wave device with Wave Link away has its mute switch held back")
        check(says(all, "Open Wave Link to mute this device"), "audio: and says to open Wave Link")
        check(button(all, "Forget Soundcore Q30") != nil, "audio: a remembered device has a named Forget button")
        check(says(all, "Output muted, Hidden from the menu"), "audio: what is remembered about it is read out")
        let seen = cycle(window, host)
        tabStops(seen, names: ["Show Output and Input in the menu bar", "Show in menu, MacBook Pro Speakers", "Mute output, MacBook Pro Speakers", "Forget Soundcore Q30"], what: "audio", check: check)
        // Mute goes through the controller path: here the made-up rows change in memory and the page says so; the switch keeps its state.
        tab(until: { $0 == "Mute output, MacBook Pro Speakers" }, window, host)
        space(window); settle(host, 5)
        all = nodes(host)
        check(recorded("audio.mute output true speakers") == 1 && switchIsOn(all, "Mute output, MacBook Pro Speakers") == true, "audio: Space on a mute switch mutes that device only (recorded; \(PresentingPictures.recorded))")
        check(switchIsOn(all, "Mute input, AirPods Max") == false, "audio: and not the others")
        tab(until: { $0 == "Show in menu, MacBook Pro Speakers" }, window, host)
        space(window); settle(host, 5)
        all = nodes(host)
        check(store.config.audio.hiddenDevices.contains("speakers") && switchIsOn(all, "Show in menu, MacBook Pro Speakers") == false, "audio: Space on Show in menu hides it, and the setting persists in the config (\(store.config.audio.hiddenDevices))")
        tab(until: { $0 == "Forget Soundcore Q30" }, window, host)
        space(window); settle(host, 5)
        check(recorded("audio.forget soundcore") == 1 && button(nodes(host), "Forget Soundcore Q30") == nil, "audio: Space on Forget removes the remembered device")

        for (screen, text, what) in [(MaterialSnapshot.ShellScreen.audioEmpty, "No audio devices found.", "audio empty"), (.audioUnavailable, "Audio switching isn't available right now", "audio unavailable")] {
            let (w, h, _, _) = fixture(screen, height: 900)
            defer { w.contentView = nil; w.close() }
            check(says(nodes(h), text), "\(what): the page says \"\(text)\"")
        }
    }

    // MARK: The menus the pages open

    /// Built as the pages build them and read, never opened (an `NSMenu` runs its own event loop): every item, its check, its enabled state and its submenu.
    private static func menus(check: Check) {
        let start = MaterialActionMenuButton.menu(for: KeepAwakeStartMenu.entries(durations: KeepAwakeSettings.durationChoices, apps: ["Keynote", "Zoom"]), choose: { _ in })
        check(start.items.map(\.title).first == "For \(KeepAwakeSettings.title(minutes: 15))" && start.items.contains { $0.title == "Until a time…" } && start.items.contains { $0.title == "Until I turn it off" }, "menus: Keep Awake's Start menu has the durations, a time and until it is turned off")
        check(start.items.first { $0.title == "While an app is open" }?.submenu?.items.map(\.title) == ["Keynote", "Zoom"], "menus: and a submenu of the apps that are open")
        check(MaterialActionMenuButton.menu(for: KeepAwakeStartMenu.entries(durations: [15], apps: []), choose: { _ in }).items.first { $0.title == "While an app is open" }?.isEnabled == false, "menus: the app submenu is off when no app is open")
        let more = MaterialActionMenuButton.menu(for: WorkspaceMoreMenu.entries(), choose: { _ in })
        check(more.items.filter { !$0.isSeparatorItem }.count == 7 && more.items.contains { $0.title == "Delete" && $0.attributedTitle != nil }, "menus: a workspace's menu has seven items and Delete is drawn in red")
        let place = MaterialActionMenuButton.menu(for: WorkspacePlaceMenu.entries(preset: .leftHalf, hasFrame: true, displays: [DisplayInfo(name: "Studio", index: 0, frame: .zero, isMain: true), DisplayInfo(name: "", index: 1, frame: .zero)],
                                                                              currentDisplayIndex: 0, currentIsFallback: false, hasDisplayRef: true), choose: { _ in })
        check(place.items.filter { $0.state == .on }.map(\.title) == ["Left half", "On Studio"], "menus: the place menu checks the layout and the display in force (\(place.items.filter { $0.state == .on }.map(\.title)))")
        var chosen: [String] = []
        let pick = MaterialActionMenuButton.menu(for: [.item(id: "x", title: "X")], choose: { chosen.append($0) })
        if let item = pick.items.first, let target = item.target, let action = item.action { _ = target.perform(action, with: item) }
        check(chosen == ["x"], "menus: choosing an item hands its id to the page")
    }

    /// Choosing an item of each menu a page opens, for every id the menu holds: the page's `choose` is called as the menu would call it (the `NSMenu` itself runs an
    /// event loop when opened, so it is not), and what it does is read back: the recorder, the in-memory store, a sheet opening, a field appearing, and Delete
    /// followed by the snackbar's Undo putting everything back.
    private static func menuPaths(check: Check) {
        ToastCenter.shared.undoFeedback = {}        // an Undo taps the trackpad; a check does not
        do {
            let (window, host, _, _) = fixture(.awake)
            defer { window.contentView = nil; window.close() }
            guard let start = PresentingPictures.menus["Choose how to start Keep Awake"] else { check(false, "menu paths: Keep Awake's Start menu registered itself"); return }
            let ids = start.entries().flattenedIDs()
            check(ids.count == KeepAwakeSettings.durationChoices.count + 1 + 3 + 1, "menu paths: Start it holds every duration, a time, the three open apps and until off (\(ids.count))")
            var want: [String] = []
            for id in ids {
                switch KeepAwakeStartChoice(id: id) {
                case .minutes(let m): want.append("awake.on \(m)")
                case .untilTime: want.append("awake.until")
                case .whileOpen(let i): want.append("awake.app \(["Keynote", "Slack", "Zoom"][i])")
                case .untilOff: want.append("awake.on forever")
                case nil: want.append("?")
                }
                start.choose(id)
            }
            settle(host, 3)
            check(PresentingPictures.recorded == want, "menu paths: choosing each Start it item does what it says, in the recorder (\(PresentingPictures.recorded.count) of \(want.count))")
        }
        do {
            let (window, host, store, _) = fixture(.workspaces, height: 3000)
            defer { window.contentView = nil; window.close() }
            guard let menu = PresentingPictures.menus["More for Coding"] else { check(false, "menu paths: a workspace's menu registered itself"); return }
            check(menu.entries().flattenedIDs() == ["add", "addApp", "redesign", "update", "rename", "duplicate", "delete"], "menu paths: a workspace's menu holds all seven ways")
            menu.choose("update"); settle(host, 3)
            check(recorded("workspace.update demo-2") == 1, "menu paths: Update positions runs it for that workspace (recorded)")
            for id in ["add", "addApp", "redesign"] {
                menu.choose(id); settle(host, 12, 0.1)
                if let sheet = window.attachedSheet {
                    let inSheet = MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 800)
                    check(inSheet.contains { $0.label == "Cancel" }, "menu paths: \(id) opens its sheet, which has Cancel")
                    escape(sheet); settle(host, 12, 0.1)
                    check(window.attachedSheet == nil, "menu paths: Escape closes the \(id) sheet")
                } else { check(false, "menu paths: \(id) opens its sheet (none opened)") }
            }
            menu.choose("rename"); settle(host, 8, 0.1)
            check(nodes(host).contains { $0.label == "Name" && $0.role != "AXStaticText" }, "menu paths: Rename turns the name into a field")
            if type("Coding 2", intoFieldNamed: "Name", window: window, host: host) {
                enter(window); settle(host, 6, 0.1)
                check(store.config.workspaces[1].name == "Coding 2", "menu paths: typing a name and Return keeps it (\(store.config.workspaces[1].name))")
            } else { check(false, "menu paths: the name field can be typed in") }
            let count = store.config.workspaces.count
            menu.choose("duplicate"); settle(host, 6, 0.1)
            check(store.config.workspaces.count == count + 1 && says(nodes(host), "Duplicated as"), "menu paths: Duplicate adds a copy and says so (\(count) to \(store.config.workspaces.count))")
            let before = store.config.workspaces
            menu.choose("delete"); settle(host, 6, 0.1)
            check(store.config.workspaces.count == before.count - 1 && !store.config.workspaces.contains { $0.id == "demo-2" }, "menu paths: Delete removes that workspace (\(before.count) to \(store.config.workspaces.count))")
            ToastCenter.shared.snackbars.performAction(); settle(host, 6, 0.1)
            check(store.config.workspaces == before, "menu paths: the snackbar's Undo puts the workspace back exactly as it was, in its place")
        }
        do {
            let (window, host, store, _) = fixture(.workspaces, height: 3000)
            defer { window.contentView = nil; window.close() }
            guard let keynote = PresentingPictures.menus["More for Keynote"], let notes = PresentingPictures.menus["More for Notes"] else { check(false, "menu paths: an app's menu registered itself"); return }
            check(keynote.entries().flattenedIDs() == ["title", "minimised", "numbers"] && notes.entries().flattenedIDs() == ["title", "anyWindow", "minimised", "numbers"], "menu paths: an app's menu offers Any window only when it has a title rule")
            keynote.choose("minimised"); settle(host, 4)
            check(store.config.workspaces[0].items[0].minimised == true, "menu paths: Minimise it after placing sets it")
            keynote.choose("numbers"); settle(host, 6, 0.1)
            check(nodes(host).contains { $0.label == "Left %" } && nodes(host).contains { $0.label == "Height %" }, "menu paths: Exact position shows the four numbers")
            keynote.choose("title"); settle(host, 6, 0.1)
            check(nodes(host).contains { $0.label == "Only a window whose title contains" && $0.role != "AXStaticText" }, "menu paths: Only a window with a title shows its field")
            notes.choose("anyWindow"); settle(host, 4)
            check(store.config.workspaces[0].items[3].titleContains == nil, "menu paths: Any window of the app clears the title rule")
            guard let place = PresentingPictures.menus.first(where: { $0.key.hasPrefix("Where Keynote goes:") })?.value else { check(false, "menu paths: the place menu registered itself"); return }
            let ids = place.entries().flattenedIDs()
            let presets = WorkspacePreset.allCases
            check(presets.allSatisfy { ids.contains("preset:\($0.rawValue)") } && ids.contains("none"), "menu paths: the place menu holds every layout and Only open it")
            for preset in presets {
                place.choose("preset:\(preset.rawValue)")
                check(store.config.workspaces[0].items[0].frame == preset.frame, "menu paths: \(preset.title) places the window there (\(String(describing: store.config.workspaces[0].items[0].frame)))")
            }
            place.choose("none")
            check(store.config.workspaces[0].items[0].frame == nil, "menu paths: Only open it, do not place it takes the place away")
            if let d = WindowList.displays().first, ids.contains("display:\(d.index)") {
                place.choose("display:\(d.index)")
                check(store.config.workspaces[0].items[0].display?.index == d.index, "menu paths: On a display moves it there")
            }
        }
    }

    // MARK: Focus rings

    /// The probe must be able to FAIL: a control that takes keyboard focus and draws no ring (a plain native button with its focus effect off) moves almost
    /// nothing, and a Material button beside it moves a lot.
    private static func ringProbeCanFail(check: Check) {
        let probe = VStack(spacing: 24) {
            Button("No ring here") {}.buttonStyle(.plain).focusEffectDisabled().padding(10)
            MaterialButton(title: "Ring here", style: .tonal) {}
        }.padding(40)
        let (window, host) = window(AnyView(probe), width: 320, height: 240)
        defer { window.contentView = nil; window.close() }
        let none = ringMoved("No ring here", in: window, host: host, what: "ring probe", check: { _, _ in })
        let some = ringMoved("Ring here", in: window, host: host, what: "ring probe", check: { _, _ in })
        check(none != nil && (none ?? 999) < 150, "ring probe: a focusable control with no ring is told apart (\(none.map(String.init) ?? "not reached") pixels changed)")
        check((some ?? 0) >= 150, "ring probe: and a Material button with its ring is seen (\(some.map(String.init) ?? "not reached") pixels changed)")
    }

    private static func focusRings(check: Check) {
        ringProbeCanFail(check: check)
        do {
            let (window, host, _, _) = fixture(.awake)
            defer { window.contentView = nil; window.close() }
            for n in ["Keep the Mac awake", "Choose how to start Keep Awake", "Delete the schedule Weekdays 09:00 to 17:00", "Keep it on for", "Shortcut to turn it on and off, Not set", "Low battery is"] {
                ringDrawn(n, in: window, host: host, what: "keep awake", check: check)
            }
        }
        do {
            let (window, host, _, _) = fixture(.workspaces, height: 3000)
            defer { window.contentView = nil; window.close() }
            for n in ["Capture open windows…", "Run Coding", "More for Coding", "Open it if closed, Keynote", "Remove Xcode", "Change the order"] {
                ringDrawn(n, in: window, host: host, what: "workspaces", check: check)
            }
        }
        do {
            let (window, host, _, _) = fixture(.audio, height: 2400)
            defer { window.contentView = nil; window.close() }
            for n in ["Show in menu, MacBook Pro Speakers", "Mute output, MacBook Pro Speakers", "Forget Soundcore Q30"] {
                ringDrawn(n, in: window, host: host, what: "audio", check: check)
            }
        }
        do {
            let (window, host, _, _) = fixture(.zoom, height: 3600)
            defer { window.contentView = nil; window.close() }
            for n in ["Try zoom", "Try draw", "Play the sound"] { ringDrawn(n, in: window, host: host, what: "zoom", check: check) }
        }
    }

    // MARK: Reduce Motion and Increase Contrast

    private static func motionAndContrast(check: Check) {
        // Increase Contrast for real: the window's colour scheme is the HIGH contrast scheme (as the real window makes it when the setting is on) as well as the
        // environment value, and Reduce Motion is forced on.
        check(highScheme[.onSurfaceVariant] != scheme[.onSurfaceVariant] || highScheme[.outline] != scheme[.outline], "contrast: the scheme these pages are drawn with here is the high contrast one")
        for (screen, label) in [(MaterialSnapshot.ShellScreen.awake, "keep awake"), (.workspaces, "workspaces"), (.audio, "audio"), (.mirror, "mirror"), (.zoom, "zoom")] {
            let (window, host, _, _) = fixture(screen, height: 3200, high: true) { view in
                AnyView(view.environment(\.materialReduceMotionOverride, true).environment(\._colorSchemeContrast, .increased))
            }
            defer { window.contentView = nil; window.close() }
            let seen = cycle(window, host, limit: 70)
            check(!seen.contains("-") && !nodes(host).isEmpty && seen.count > 6, "\(label), Reduce Motion and Increase Contrast (high scheme): lays out, and every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed of \(seen.count))")
            labelsHoldVisibleWords(nodes(host), what: "\(label) (high contrast)", minimum: 0, check: check)
            if screen == .awake { ringDrawn("Keep the Mac awake", in: window, host: host, what: "keep awake (high contrast)", check: check) }
            if screen == .workspaces { ringDrawn("Run Coding", in: window, host: host, what: "workspaces (high contrast)", check: check) }
        }
    }
}
