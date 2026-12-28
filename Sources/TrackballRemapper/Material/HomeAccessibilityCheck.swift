import AppKit
import RemapperCore
import SwiftUI

/// Home's part of `--material-a11y-check` (Task 12): the real shell on Home with the demo data (`HomeDemo.pictures`: nine devices, tiles lit, two attention
/// cards), drawn in process in a key window that is never on screen. It checks what VoiceOver is told (a lit tile is a toggle that says "on" and its state
/// line, an off one "off", an action tile is a button with its line, the attention cards' words and buttons, the hub cards, Pause, Search, Edit), that the tile
/// grid and each hub card's chips are ONE Tab stop each while the other controls are one stop each, that the arrows rove inside the grid (Right one tile,
/// Down one row) and along the chips, that Space and Return on a tile run its command, that Return on a chip opens its page and a press on a hub card opens
/// the hub, and that Edit opens the Quick actions sheet. Commands go to a recording stand-in for `AutomationService.execute` (put back afterwards), so nothing
/// runs. Tab outside a text field is `selectNextKeyView` (what the Tab key ends in; see SettingsShellAccessibilityCheck), the other keys are real key events.
@MainActor
enum HomeAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("home (Task 12; the real Home with demo data, real key events):")
        var ran: [String] = []
        let oldExecute = AutomationService.shared.execute
        AutomationService.shared.execute = { invocation in ran.append(invocation.command); return .failure(AutomationError("not run")) }
        defer { AutomationService.shared.execute = oldExecute; HomeDemo.pictures = nil }

        for width in [CGFloat(640), 1280] { tour(width: width, ran: { ran }, clear: { ran.removeAll() }, check: check) }
        return failures
    }

    // MARK: Helpers

    private static func window(_ view: AnyView, width: CGFloat, height: CGFloat = 1500) -> (NSWindow, NSHostingView<AnyView>) {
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

    private static func key(_ window: NSWindow, _ chars: String, _ code: UInt16, function: Bool = false, shift: Bool = false) {
        var flags: NSEvent.ModifierFlags = function ? [.function, .numericPad] : []
        if shift { flags.insert(.shift) }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: chars, charactersIgnoringModifiers: shift && code == 48 ? "\t" : chars, isARepeat: false, keyCode: code) {
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }
    private static func arrow(_ window: NSWindow, _ fn: Int, _ code: UInt16) { key(window, String(UnicodeScalar(UInt32(fn))!), code, function: true) }

    private static func tab(_ window: NSWindow, back: Bool = false) {
        if back { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    }

    private static func nodes(_ host: NSView) -> [MaterialAccessibilityCheck.Node] { MaterialAccessibilityCheck.walk(host, limit: 6000) }
    private static func focused(_ host: NSView) -> String {
        let flagged = nodes(host).filter { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }
        if ProcessInfo.processInfo.environment["PERCH_HOME_CHECK_DEBUG"] != nil { print("    focused: \(flagged.map(\.label)) fr=\(String(describing: host.window?.firstResponder))") }
        return flagged.first?.label ?? "-"
    }

    /// Tabs until `done` says yes (at most `limit` presses); returns whether it got there.
    private static func tab(until done: (String) -> Bool, _ window: NSWindow, _ host: NSView, limit: Int = 60) -> Bool {
        for _ in 0..<limit {
            if done(focused(host)) { return true }
            tab(window); settle(host, 1, 0.06)
        }
        return done(focused(host))
    }

    // MARK: The tour

    private static func tour(width: CGFloat, ran: () -> [String], clear: () -> Void, check: (Bool, String) -> Void) {
        let w = Int(width)
        let fixture = MaterialSnapshot.shellFixture(.homeDemo, width: width)
        let nav = fixture.nav
        let (window, host) = window(fixture.view, width: width)
        defer { window.contentView = nil; window.close(); HomeDemo.pictures = nil }
        let all = nodes(host)
        func node(_ label: String) -> MaterialAccessibilityCheck.Node? { all.first { $0.label == label } }

        // The title bar strip (double-click an empty spot at the top to zoom) is there: the title bar's height, along the very top of the window. Which clicks reach
        // it, and the double-click itself, are not exercised here (events sent to an offscreen window do not make SwiftUI recognise a tap).
        func anchors(_ v: NSView) -> [NSView] { (String(describing: type(of: v)).hasSuffix("Anchor") ? [v] : []) + v.subviews.flatMap(anchors) }
        let stripFrames = anchors(host).map { host.convert($0.bounds, from: $0) }
        let atTop = { (f: NSRect) in abs((host.isFlipped ? f.minY : host.bounds.height - f.maxY)) < 0.5 }
        check(stripFrames.contains { abs($0.height - TitleBarDoubleClick.stripHeight) < 0.5 && $0.width >= width - 0.5 && atTop($0) },
              "\(w): the title bar double-click strip is \(Int(TitleBarDoubleClick.stripHeight)) points tall along the very top (\(stripFrames.map(\.integral)))")

        // What VoiceOver is told.
        let keepAwake = all.first { $0.label == "Keep Awake" && $0.subrole == "AXToggle" }
        check(keepAwake?.value.hasPrefix("on") == true && keepAwake?.value.contains("17:00") == true,
              "\(w): a lit tile is a toggle that says on and its state line (Keep Awake: \(keepAwake.map { "\($0.role)/\($0.subrole) \($0.value)" } ?? "missing"))")
        let focusDim = node("Focus Dim")
        check(focusDim?.subrole == "AXToggle" && focusDim?.value == "off", "\(w): an off tile is a toggle that says off (Focus Dim: \(focusDim.map { "\($0.subrole) \($0.value)" } ?? "missing"))")
        let zoom = node("Zoom")
        check(zoom?.role == "AXButton" && zoom?.subrole != "AXToggle" && zoom?.value == "Magnify", "\(w): an action tile is a plain button with its line (Zoom: \(zoom.map { "\($0.role)/\($0.subrole) \($0.value)" } ?? "missing"))")
        check(all.contains { ($0.label + $0.value).contains("ELECOM Mouse Assistant is running") } && node("Quit Mouse Assistant")?.role == "AXButton",
              "\(w): an attention card's words are read, and its button is a button of its own (\(all.filter { $0.label.contains("ELECOM") || $0.label.contains("Quit") || $0.value.contains("ELECOM") }.map { "\($0.role) \($0.label.prefix(40)) | \($0.value.prefix(30))" }))")
        check(node("Pause Perch")?.role == "AXButton" && node("Edit quick actions")?.role == "AXButton", "\(w): Pause Perch and Edit quick actions are named buttons")
        let searches = all.filter { $0.role == "AXButton" && $0.label == "Search" }
        check(searches.count == 1, "\(w): exactly one button called Search (the navigation's), not a second one on Home (\(searches.count))")
        check(all.contains { $0.role == "AXButton" && $0.label.hasPrefix("Presenting. ") }, "\(w): a hub card is one button named with its status")
        check(all.contains { $0.role == "AXGroup" && $0.label == "Quick actions" } && all.contains { $0.label == "Your devices shortcuts" },
              "\(w): the tile grid and the chips are named groups")
        check(all.contains { $0.label.hasPrefix("MX Master 3S, connected, battery 82 percent") }, "\(w): a device chip says connected and its battery in words")

        clear()
        if let tile = focusDim { _ = MaterialAccessibilityCheck.performPress(tile); settle(host, 3) }
        check(ran() == ["focus-dim.toggle"], "\(w): pressing a tile (VoiceOver's press) runs its command (ran \(ran()))")

        // One Tab stop each: walk the whole loop twice over and count the stops that are tiles and chips.
        let tileNames: Set<String> = ["Focus Dim", "Hide Desktop", "Auto Hide", "Zoom", "Draw", "Break Timer", "Mouse Jump", "Conference talk", "Coding"]
        let chipNames: Set<String> = ["Pointer", "Wheel", "Pointer tools", "Keyboard", "Macros"]
        var stops: [String] = []
        for _ in 0..<70 { tab(window); settle(host, 1, 0.05); stops.append(focused(host)) }
        check(stops.filter { tileNames.contains($0) }.count <= 2 && Set(stops.filter { tileNames.contains($0) }).count <= 1,
              "\(w): the tile grid is one Tab stop (tiles reached by Tab: \(Set(stops.filter { tileNames.contains($0) }).sorted()))")
        check(Set(stops.filter { chipNames.contains($0) }).count <= 1, "\(w): the Mouse & keyboard chips are one Tab stop (\(Set(stops.filter { chipNames.contains($0) }).sorted()))")
        for name in ["Pause Perch", "Search", "Edit quick actions", "Quit Mouse Assistant", "Open Settings"] {
            check(stops.contains(name), "\(w): Tab reaches \(name)")
        }
        check(stops.contains { $0.hasPrefix("Your devices. ") }, "\(w): Tab reaches the hub cards")
        check(Array(zip(stops, stops.dropFirst())).allSatisfy { $0.0 != $0.1 || $0.0 == "-" }, "\(w): every Tab moves focus (none is stuck)")

        // Into the grid; its stop is the first tile (Keep Awake). Right goes one along, Down a row.
        let page = width - ShellLayout.navigationWidth(for: ShellLayout.mode(forWidth: width), textScale: 1)
        let columns = HomeTileMetrics.columns(forWidth: min(ShellLayout.contentMaxWidth(for: .hub), page - 2 * (page < 560 ? 16 : 24)))
        let tiles = HomeCatalog.tiles(fixture.store.config.home, workspaces: fixture.store.config.workspaces).map(\.title)
        // The stop after Edit is the grid (a chip on the Presenting card is also called Keep Awake, so find the grid by its place in the order).
        let onEdit = tab(until: { $0 == "Edit quick actions" }, window, host)
        tab(window); settle(host, 2)
        let inGrid = onEdit && tiles.contains(focused(host))
        check(inGrid && focused(host) == tiles[0], "\(w): Tab lands on the grid's first tile (\(focused(host)))")
        clear(); key(window, " ", 49); settle(host, 3)
        check(ran() == ["keep-awake.toggle"], "\(w): Space on the first tile runs it (ran \(ran()))")
        arrow(window, NSRightArrowFunctionKey, 124); settle(host, 3)
        check(focused(host) == tiles[1], "\(w): Right moves to the next tile (\(focused(host)))")
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 3)
        check(focused(host) == tiles[1 + columns], "\(w): Down moves a row down, \(columns) across (\(focused(host)), expected \(tiles[1 + columns]))")
        arrow(window, NSEndFunctionKey, 119); settle(host, 3)
        check(focused(host) == tiles.last, "\(w): End goes to the last tile (\(focused(host)))")
        arrow(window, NSHomeFunctionKey, 115); settle(host, 3)
        check(focused(host) == tiles[0], "\(w): Home goes to the first (\(focused(host)))")
        clear()
        key(window, " ", 49); settle(host, 3)
        arrow(window, NSRightArrowFunctionKey, 124); settle(host, 3)
        key(window, "\r", 36); settle(host, 3)
        check(ran().starts(with: ["keep-awake.toggle", "focus-dim.toggle"]), "\(w): Space and Return on a tile run its command (ran \(ran()))")
        // The grid remembers where you were: Tab out and Shift-Tab back lands on the same tile.
        // The grid's Tab stop moves with the arrows: take focus away, Tab round to the grid again, and it lands on the tile you left (Focus Dim), not the first.
        window.makeFirstResponder(nil); settle(host, 2)
        _ = tab(until: { $0 == "Edit quick actions" }, window, host)
        tab(window); settle(host, 2)
        check(focused(host) == tiles[1], "\(w): Tab back into the grid lands on the tile you left (\(focused(host)), expected \(tiles[1]))")

        // The chips: one stop, the arrows move along, Return opens that page.
        let onChips = tab(until: { chipNames.contains($0) }, window, host)
        check(onChips && focused(host) == "Pointer", "\(w): Tab lands on the Mouse & keyboard chips at the first (\(focused(host)))")
        arrow(window, NSRightArrowFunctionKey, 124); settle(host, 3)
        check(focused(host) == "Wheel", "\(w): Right moves along the chips (\(focused(host)))")
        key(window, "\r", 36); settle(host, 8)
        check(nav.screen != .home, "\(w): Return on a chip opens its page (\(nav.screen))")
    }

    /// Also on Home: a press on a hub card opens the hub, and Edit opens the Quick actions sheet (a real native sheet, offscreen).
    static func cardsAndSheet() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        let fixture = MaterialSnapshot.shellFixture(.homeDemo, width: 900)
        let (window, host) = window(fixture.view, width: 900)
        defer { window.contentView = nil; window.close(); HomeDemo.pictures = nil }
        if let edit = nodes(host).first(where: { $0.label == "Edit quick actions" }) { _ = MaterialAccessibilityCheck.performPress(edit) }
        settle(host, 10)
        check(window.attachedSheet != nil, "900: Edit opens the Quick actions sheet")
        if let sheet = window.attachedSheet { window.endSheet(sheet); settle(host, 6) }
        if let card = nodes(host).first(where: { $0.role == "AXButton" && $0.label.hasPrefix("Presenting. ") }) { _ = MaterialAccessibilityCheck.performPress(card) }
        settle(host, 8)
        check(fixture.nav.screen == .hub(.presenting), "900: a press on the Presenting card opens the hub (\(fixture.nav.screen))")
        return failures
    }
}
