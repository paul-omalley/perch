import AppKit
import RemapperCore
import SwiftUI

/// The keyboard pages' part of `--material-a11y-check` (Task 15a, `PERCH_A11Y_ONLY=keyboard`; `PERCH_A11Y_PAGE=keys,lock,picker,settings,combos,lighting,
/// macros,tester,keytester,rings,contrast` runs only some parts): Keys, the key picker, Keyboard Settings, Combos & More, Lighting & Settings, Macros and the
/// two key testers, the real pages in the real shell on PRETEND keyboards (`KeyboardPagesDemo`: real `KeyboardBoard`s on `ErgohavenSimulator`, made with
/// `isPicture`, so nothing reaches hardware and nothing is written outside them). What a page sends to the keyboard is read back from the simulator; a file
/// panel or a modal question goes into `KeyboardPictures.recorded`.
///
/// It checks the names VoiceOver is told; that each control is ONE Tab stop over a full turn of Tab and every stop is named; Label in Name for every button
/// (`MaterialButton` puts its title in its identifier); real keys (Space, Return, the arrows, typing) and what they send; that keyboard focus stays on the
/// lock button and the Record button when their state changes under them; every menu's choose path with its effect read back; the focus ring drawn (pixels
/// before and after real keyboard focus); and the same with the high contrast scheme and Reduce Motion. Tab outside a text field is `selectNextKeyView`.
@MainActor
enum KeyboardAccessibilityCheck {
    private static let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
    private static let highScheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: true)
    typealias Node = MaterialAccessibilityCheck.Node
    typealias Check = (Bool, String) -> Void

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialAccessibilityCheck.say("keyboard pages (Task 15a; the real pages on pretend keyboards, real key events, nothing reaches a keyboard or a file):")
        let only = ProcessInfo.processInfo.environment["PERCH_A11Y_PAGE"].map { Set($0.split(separator: ",").map(String.init)) }
        func part(_ name: String, _ body: () -> Void) { if only == nil || only!.contains(name) { body() } }
        part("keys") { keys(check: check); layerRows(check: check); keysAlice(check: check); mirror(check: check); states(check: check); numberSteps(check: check) }
        part("lock") { lockFocus(check: check) }
        part("picker") { picker(check: check) }
        part("settings") { settings(check: check); typedNumber(check: check) }
        part("combos") { combos(check: check) }
        part("lighting") { lighting(check: check) }
        part("macros") { macros(check: check); recordFocus(check: check) }
        part("tester") { tester(check: check) }
        part("keytester") { keyTester(check: check) }
        part("rings") { focusRings(check: check) }
        part("contrast") { contrast(check: check) }
        KeyboardPictures.reset(); PresentingPictures.reset(); KeyboardPagesDemo.simulators = [:]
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
        settle(host, 10)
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
    private static func up(_ w: NSWindow) { key(w, String(UnicodeScalar(NSUpArrowFunctionKey)!), 126) }
    private static func tab(_ w: NSWindow) {
        if w.firstResponder is NSTextView { key(w, "\t", 48) } else { w.selectNextKeyView(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    }

    private static var lastWalk: [Node] = []
    private static func nodes(_ host: NSView) -> [Node] { lastWalk = MaterialAccessibilityCheck.walk(host, limit: 15000); return lastWalk }
    private static func focused(_ host: NSView) -> String {
        let hit = MaterialAccessibilityCheck.walk(host, limit: 15000).first { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }
        // The one native control SwiftUI wraps in an unnamed group is the colour well: when it holds keyboard focus, its own name. Any other unnamed focus fails.
        if hit == nil || hit?.label == "-", let well = host.window?.firstResponder as? NSColorWell, let name = well.accessibilityLabel(), !name.isEmpty { return name }
        return hit?.label ?? "-"
    }
    @discardableResult
    private static func tab(until done: (String) -> Bool, _ window: NSWindow, _ host: NSView, limit: Int = 90) -> Bool {
        for _ in 0..<limit {
            if done(focused(host)) { return true }
            tab(window); settle(host, 1, 0.05)
        }
        return done(focused(host))
    }
    /// One full turn of Tab: it ends when the first three stops come round again together.
    private static func cycle(_ window: NSWindow, _ host: NSView, limit: Int = 120) -> [String] {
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
    private static func control(_ all: [Node], _ name: String) -> Node? { all.first { $0.label == name && $0.role != "AXStaticText" && $0.role != "AXHeading" && $0.role != "AXGroup" } }
    private static func says(_ all: [Node], _ text: String) -> Bool { all.contains { ($0.label + " " + $0.value + " " + $0.valueDescription).contains(text) } }
    /// The words, ignoring case and punctuation (a combined element reads "Presses, 9").
    private static func saysWords(_ all: [Node], _ text: String) -> Bool { all.contains { normalised($0.label + " " + $0.value).contains(normalised(text)) } }
    private static func switchIsOn(_ all: [Node], _ name: String) -> Bool? {
        guard let n = all.first(where: { $0.label == name && isSwitch($0) }) else { return nil }
        return n.value == "1" || n.value.lowercased() == "on" || n.value.lowercased() == "true"
    }
    private static func recorded(_ name: String) -> Int { KeyboardPictures.recorded.filter { $0 == name }.count }

    private static func fixture(_ screen: MaterialSnapshot.ShellScreen, width: CGFloat = 900, height: CGFloat = 2600, high: Bool = false,
                                root: (AnyView) -> AnyView = { $0 }) -> (window: NSWindow, host: NSHostingView<AnyView>, store: SettingsStore) {
        let f = MaterialSnapshot.shellFixture(screen, width: width)
        let (w, h) = window(f.view, width: width, height: height, high: high, root: root)
        return (w, h, f.store)
    }

    private static func tabStops(_ seen: [String], names: [String], what: String, check: Check) {
        // The walk must have found stops at all, and more than one (focus that never moves would show one name over and over): an empty or stuck walk
        // would otherwise pass (final review).
        let found = Set(seen).count
        check(found >= max(2, names.count) && !seen.contains("-") && !seen.contains(""),
              "\(what): every Tab stop has a name (\(seen.filter { $0 == "-" || $0.isEmpty }.count) unnamed of \(seen.count), \(found) different stops found, at least \(max(2, names.count)) wanted)")
        var bad = seen.contains("-")
        for name in names {
            let n = seen.filter { $0 == name }.count
            if n != 1 { bad = true }
            check(n == 1, "\(what): \(name) is exactly one Tab stop (\(n))")
        }
        if bad { MaterialAccessibilityCheck.say("  info: the Tab stops in order: \(seen)") }
    }

    private static func normalised(_ t: String) -> String { t.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.split(separator: " ").joined(separator: " ") }

    /// WCAG 2.5.3 (Label in Name): each Material button's name holds the words it shows (its identifier is its title). Fails on fewer than `minimum` examined.
    private static func labelsHoldVisibleWords(_ all: [Node], what: String, minimum: Int, check: Check) {
        var examined = 0
        var bad: [String] = []
        for control in all where control.role == "AXButton" {
            guard let shown = MaterialAccessibilityCheck.object(control.element, "accessibilityIdentifier") as? String, !shown.isEmpty,
                  NSImage(systemSymbolName: shown, accessibilityDescription: nil) == nil else { continue }
            examined += 1
            let words = normalised(shown).isEmpty ? shown : normalised(shown)          // a key shown as a symbol alone ("▽") is compared as it is
            if !(normalised(shown).isEmpty ? control.label : normalised(control.label)).contains(words) { bad.append("\(control.label) shows \"\(shown)\"") }
        }
        check(bad.isEmpty, "\(what): every button's name holds the words it shows, Label in Name (\(bad.isEmpty ? "\(examined) examined" : bad.joined(separator: "; ")))")
        check(examined >= minimum, "\(what): and the check looked at the buttons' words (\(examined) of at least \(minimum))")
    }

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

    private static func wait(_ host: NSView, _ seconds: Double = 3, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if done() { return true }; settle(host, 1, 0.05) }
        return done()
    }

    // MARK: Keys

    private static func keys(check: Check) {
        let (window, host, _) = fixture(.kbKeys, height: 2200)
        defer { window.contentView = nil; window.close() }
        guard let board = KeyboardPictures.boards[KeyboardPagesDemo.velvet], let sim = KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet] else {
            check(false, "keys: the pretend Velvet was made (run from the repository)"); return
        }
        var all = nodes(host)
        let switches = ["Right trackball instead of key", "Include this keyboard's macros in layout files"]
        for n in switches { check(all.contains { $0.label == n && isSwitch($0) }, "keys: \(n) is a named switch") }
        for n in ["Lock", "Change… Esc", "Save Keys to a File…", "Restore Keys from a File…", "Save Layout…", "Load Layout…", "Undo Last Change", "Card picture for Home"] {
            check(button(all, n) != nil, "keys: \(n) is a named button")
        }
        check(button(all, "Undo Last Change")?.enabled == false, "keys: Undo Last Change is held back until something changed")
        check(all.first { $0.label == "Card picture for Home" }?.help.contains("Opens a menu") == true, "keys: Card picture says it opens a menu")
        check(control(all, "Layer") != nil && !all.contains { $0.label == "Layers 0 to 7" }, "keys: at 900 the sixteen layers do not fit two rows, so they are one menu named Layer")
        check(says(all, "Vial 6") && says(all, "Unlocked") && says(all, "Left half battery 85 percent"), "keys: the lock section says the firmware, that it is unlocked and each half's battery")
        check(says(all, "Layer 0, row 0, column 0") && says(all, "native action"), "keys: the chosen key's details are read out")
        let keysOnPicture = all.filter { $0.role == "AXButton" && ["Q", "W", "Tab"].contains($0.label) }
        check(keysOnPicture.count == 3, "keys: the picture's keys are buttons VoiceOver can press (\(keysOnPicture.map(\.label)))")
        labelsHoldVisibleWords(all, what: "keys", minimum: 8, check: check)
        let seen = cycle(window, host)
        tabStops(seen, names: switches + ["Lock", "Change… Esc", "Save Keys to a File…", "Restore Keys from a File…", "Save Layout…", "Load Layout…", "Card picture for Home",
                                          "Layer"], what: "keys", check: check)
        // Real keys: Space and Return on the file buttons go to the recorder (no panel opens).
        tab(until: { $0 == "Save Layout…" }, window, host); space(window); settle(host, 3)
        tab(until: { $0 == "Load Layout…" }, window, host); enter(window); settle(host, 3)
        check(recorded("keys.save-layout") == 1 && recorded("keys.load-layout") == 1, "keys: Space on Save Layout… and Return on Load Layout… run them once each (recorded, no panel) (\(KeyboardPictures.recorded))")
        // VoiceOver presses a key on the picture (layer 0): the picker opens on it; choosing A puts A on the key, on the board and the keyboard; Undo takes it back.
        all = nodes(host)
        guard let w = all.first(where: { $0.role == "AXButton" && $0.label == "W" }) else { check(false, "keys: the W key is on the picture"); return }
        let place = (0..<sim.rows).flatMap { r in (0..<sim.cols).map { (r, $0) } }.first { board.keyLabel(layer: 0, row: $0.0, col: $0.1)?.main == "W" }
        check(MaterialAccessibilityCheck.performPress(w), "keys: VoiceOver can press a key on the picture")
        settle(host, 12, 0.1)
        guard let place, let sheet = window.attachedSheet, let content = sheet.contentView else { check(false, "keys: pressing a key opens the key picker (no sheet)"); return }
        check(MaterialAccessibilityCheck.walk(content, limit: 6000).contains { $0.role == "AXButton" && $0.label == "A" }, "keys: the key picker opens, with the keys as named buttons")
        tab(until: { $0 == "A" }, sheet, content)
        space(sheet); settle(host, 12, 0.1)
        check(window.attachedSheet == nil && board.code(layer: 0, row: place.0, col: place.1) == 0x04, "keys: Space on A in the picker closes it and puts A on the W key")
        check(wait(host) { sim.codes[sim.flat(layer: 0, row: place.0, col: place.1)] == 0x04 }, "keys: and the keyboard holds A there now (read back from the pretend keyboard)")
        check(button(nodes(host), "Undo Last Change")?.enabled == true, "keys: Undo Last Change is available after the change")
        tab(until: { $0 == "Undo Last Change" }, window, host); space(window)
        check(wait(host) { board.code(layer: 0, row: place.0, col: place.1) != 0x04 && sim.codes[sim.flat(layer: 0, row: place.0, col: place.1)] != 0x04 }, "keys: Space on Undo Last Change puts the key back, on the keyboard too")
        // The layer group: one stop, Right moves, Space chooses; the details follow the layer.
        // The layout switch is sent to the keyboard: the layout options change on the board and on the pretend keyboard.
        let options = sim.layoutOptions
        tab(until: { $0 == "Right trackball instead of key" }, window, host)
        space(window)
        check(wait(host) { sim.layoutOptions != options && board.layoutOptions.first == 0 }, "keys: Space on the layout switch sends the new layout to the keyboard (\(options) to \(sim.layoutOptions))")
        tab(until: { $0 == "Include this keyboard's macros in layout files" }, window, host); space(window); settle(host, 3)
        check(switchIsOn(nodes(host), "Include this keyboard's macros in layout files") == true, "keys: Space on Include macros turns it on")
        // The card picture's menu: its choices, and what each does (no panel opens).
        if let menu = PresentingPictures.menus["Card picture for Home"] {
            check(menu.entries().flattenedIDs() == ["choose"], "keys: the card picture menu offers Choose Photo… (no photo yet, so no Use the Drawing Instead)")
            menu.choose("choose"); check(recorded("keys.card-photo") == 1, "keys: Choose Photo… runs it (recorded, no panel)")
        } else { check(false, "keys: the card picture menu registered itself") }
    }

    /// At 1280 the sixteen layers are two rows of eight, each a group: one Tab stop a row (its chosen member, or its first), Right moves, Space chooses.
    private static func layerRows(check: Check) {
        let (window, host, _) = fixture(.kbKeys, width: 1280, height: 1600)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(all.contains { $0.label == "Layers 0 to 7" } && all.contains { $0.label == "Layers 8 to 15" }, "keys at 1280: the sixteen layers are two named groups of eight")
        let seen = cycle(window, host)
        tabStops(seen, names: ["Layer 0", "Layer 8"], what: "keys at 1280", check: check)
        check(!seen.contains("Layer 1") && !seen.contains("Layer 9"), "keys at 1280: only one member of each row is a Tab stop")
        tab(until: { $0 == "Layer 0" }, window, host); right(window); space(window); settle(host, 4)
        check(says(nodes(host), "Layer 1, row 0, column 0"), "keys at 1280: Right then Space in the row chooses layer 1, and the chosen key's details say so")
    }

    /// The QK Alice: the Windows and macOS switch section, and its one switch.
    private static func keysAlice(check: Check) {
        let (window, host, _) = fixture(.kbKeysAlice, height: 2000)
        defer { window.contentView = nil; window.close() }
        let all = nodes(host)
        check(all.contains { $0.label == "Use the same layout at both switch positions" && isSwitch($0) }, "keys (Alice): the Windows and macOS switch is a named switch")
        check(says(all, "The switch is at macOS"), "keys (Alice): it says which way the switch is")
        check(all.contains { $0.label == "Layer" }, "keys (Alice): four layers are one group named Layer")
        tab(until: { $0 == "Use the same layout at both switch positions" }, window, host); space(window); settle(host, 4)
        check(switchIsOn(nodes(host), "Use the same layout at both switch positions") == true, "keys (Alice): Space turns it on (kept in the pretend board, not in your preferences)")
        check(UserDefaults.standard.object(forKey: "perch.keyboardKeepLayoutOnMac.\(KeyboardPagesDemo.alice.rawValue)") == nil, "keys (Alice): nothing was written to the app's preferences")
    }

    /// The Mac and Windows layer copies ask first (a modal question, recorded here instead): each button asks once, with its source and how many keys.
    private static func mirror(check: Check) {
        let (window, host, _) = fixture(.kbKeysAlice, height: 2400)
        defer { window.contentView = nil; window.close() }
        guard let board = KeyboardPictures.boards[KeyboardPagesDemo.alice] else { check(false, "mirror: the pretend Alice was made"); return }
        board.pictureOSLayers = true; board.objectWillChange.send(); settle(host, 6)
        let plan0 = board.mirrorPlan(from: 0).count, plan2 = board.mirrorPlan(from: 2).count
        tab(until: { $0 == "Make Windows match Mac…" }, window, host); space(window); settle(host, 3)
        tab(until: { $0 == "Make Mac match Windows…" }, window, host); enter(window); settle(host, 3)
        check(KeyboardPictures.recorded.filter { $0.hasPrefix("keys.mirror") } == ["keys.mirror 0 \(plan0)", "keys.mirror 2 \(plan2)"], "mirror: each copy asks once, with its source and count (\(KeyboardPictures.recorded))")
        // A key the layout leaves off the picture opens the picker too.
        tab(until: { $0 == "Row 0, column 14: Del" }, window, host); space(window); settle(host, 12, 0.1)
        check(window.attachedSheet != nil, "hidden keys: Space on Row 0, column 14 opens the key picker")
        if let sheet = window.attachedSheet { escape(sheet); settle(host, 8, 0.1) }
    }

    /// The minus and plus are held back at the ends of the range.
    private static func numberSteps(check: Check) {
        for (value, what) in [(0, "at the least"), (10, "at the most")] {
            let (window, host) = window(AnyView(KeyboardNumberSteps(label: "Term", value: value, range: 0...10, largeStep: 5) { _ in }.padding(20)), width: 320, height: 100)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            let down = [button(all, "Decrease Term")?.enabled, button(all, "Decrease Term by 5")?.enabled], up = [button(all, "Increase Term")?.enabled, button(all, "Increase Term by 5")?.enabled]
            check(value == 0 ? (down == [false, false] && up == [true, true]) : (down == [true, true] && up == [false, false]), "number steps \(what): the buttons past the end are held back (down \(down), up \(up))")
        }
    }

    /// The states with nothing to edit: not connected, being read, read only.
    private static func states(check: Check) {
        for (screen, text) in [(MaterialSnapshot.ShellScreen.kbKeysUnplugged, "Plug it in by cable"), (.kbKeysReading, "Reading the keyboard's own definition"), (.kbKeysOffline, "so this is read only")] {
            let (window, host, _) = fixture(screen, height: 1100)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(says(all, text), "\(screen.rawValue): says \"\(text)\"")
            if screen == .kbKeysReading {
                // Both must hold: a progress indicator, and that one named (final review: either alone passed).
                check(all.contains { $0.role == "AXProgressIndicator" && $0.label == "Reading the keyboard" },
                      "kb-keys-reading: the progress is a progress indicator named Reading the keyboard (\(all.filter { $0.role == "AXProgressIndicator" || $0.label == "Reading the keyboard" }.map { "\($0.role) \($0.label)" }))")
            }
            if screen == .kbKeysOffline { check(all.contains { $0.label == "Layer" }, "kb-keys-offline: the layers can still be looked through (Layer group)") }
        }
    }

    /// The lock button is ONE control: through Unlock, Cancel (an unlock under way), Unlock again, then Lock once the keyboard opens, keyboard focus stays on
    /// it. The pretend keyboard is told how long the unlock takes, so each state is held long enough to be seen.
    private static func lockFocus(check: Check) {
        let (window, host, _) = fixture(.kbKeysLocked, height: 2200)
        defer { window.contentView = nil; window.close() }
        guard let board = KeyboardPictures.boards[KeyboardPagesDemo.velvet], let sim = KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet] else { check(false, "lock: the locked Velvet was made"); return }
        check(says(nodes(host), "Locked") && button(nodes(host), "Unlock") != nil, "lock: a locked keyboard says Locked and offers Unlock")
        guard tab(until: { $0 == "Unlock" }, window, host) else { check(false, "lock: Tab reaches Unlock"); return }
        sim.unlockPollsNeeded = 100_000                       // the keys are "held" for as long as the check wants
        space(window)
        check(wait(host) { board.vial?.unlock.isBusy == true } && focused(host) == "Cancel", "lock: Space on Unlock starts it; focus is on the same button, now Cancel (\(focused(host)))")
        space(window)
        check(wait(host) { board.vial?.unlock.isBusy == false } && focused(host) == "Unlock", "lock: Space on Cancel stops it; focus stays, Unlock again (\(focused(host)))")
        sim.unlockPollsNeeded = 1
        space(window)
        check(wait(host, 5) { board.vial?.isUnlocked == true } && wait(host) { focused(host) == "Lock" }, "lock: Space on Unlock and the keyboard opens; focus stays, now Lock (\(focused(host)))")
        space(window)
        check(wait(host) { board.vial?.isLocked == true } && wait(host) { focused(host) == "Unlock" }, "lock: Space on Lock locks it again; focus stays, Unlock (\(focused(host)))")
    }

    // MARK: The key picker

    private static func picker(check: Check) {
        let (window, host, _) = fixture(.kbPicker, width: 640, height: 640)
        defer { window.contentView = nil; window.close() }
        guard let board = KeyboardPictures.boards[KeyboardPagesDemo.velvet] else { check(false, "picker: the pretend Velvet was made"); return }
        let all = nodes(host)
        check(all.contains { $0.label == "Show" } && button(all, "A") != nil && button(all, "Use") != nil && button(all, "Cancel") != nil, "picker: the Show group, the keys, Use and Cancel are named")
        check(control(all, "Search keys") != nil && control(all, "Keycode in hex") != nil, "picker: the search and hex fields are named")
        labelsHoldVisibleWords(all, what: "picker", minimum: 43, check: check)
        check(button(all, "Use")?.enabled == false, "picker: Use is held back until a code is typed")
        guard type("F12", intoFieldNamed: "Search keys", window: window, host: host) else { check(false, "picker: the search can be typed in"); return }
        let found = nodes(host).filter { $0.role == "AXButton" && $0.label.hasPrefix("F1") }.map(\.label)
        check(found.contains("F12") && button(nodes(host), "A") == nil, "picker: typing F12 leaves only the keys it matches (\(found.prefix(4)))")
        guard type("0x0045", intoFieldNamed: "Keycode in hex", window: window, host: host) else { check(false, "picker: the hex field can be typed in"); return }
        check(button(nodes(host), "Use")?.enabled == true, "picker: Use is available once a code is typed")
        tab(until: { $0 == "Use" }, window, host); space(window)
        check(wait(host) { board.code(layer: 0, row: 0, col: 0) == 0x0045 }, "picker: Space on Use puts 0x0045 on the key, stored as typed")
        // The build-a-combination checkboxes are named, one stop each.
        _ = type("", intoFieldNamed: "Search keys", window: window, host: host)
        let seen = cycle(window, host, limit: 200)
        tabStops(seen, names: ["Keys", "Search keys", "⌃ Ctrl", "⇧ Shift", "Right-hand", "Key", "Keycode in hex", "Cancel"], what: "picker", check: check)
    }

    // MARK: Keyboard Settings and Advanced

    private static func settings(check: Check) {
        let (window, host, _) = fixture(.kbSettings, height: 2600)
        defer { window.contentView = nil; window.close() }
        guard let sim = KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet] else { check(false, "settings: the pretend Velvet was made"); return }
        let all = nodes(host)
        for n in ["Trackball enabled", "Acceleration", "Auto layer in Normal"] { check(all.contains { $0.label == n && isSwitch($0) }, "settings: \(n) is a named switch") }
        check(switchIsOn(all, "Trackball enabled") == true, "settings: the switch says what the keyboard holds (on)")
        check(all.contains { $0.label == "Ball DPI" && ($0.value + $0.valueDescription).contains("1600") }, "settings: the DPI menu is named and says 1600")
        check(all.contains { $0.label == "Scroll sens" && $0.role == "AXSlider" && ($0.value + $0.valueDescription).contains("32") }, "settings: Scroll sens is an adjustable slider at 32")
        check(!all.contains { $0.label == "Increase Scroll sens" }, "settings: a short range has no minus and plus (its slider's arrow keys step it)")
        labelsHoldVisibleWords(all, what: "settings", minimum: 1, check: check)
        let seen = cycle(window, host, limit: 140)
        tabStops(seen, names: ["Trackball enabled", "Mode", "Ball DPI", "Scroll sens", "Scroll sens, 32", "Sticky mode", "Auto layer timeout", "Lock"], what: "settings", check: check)
        tab(until: { $0 == "Trackball enabled" }, window, host); space(window)
        check(wait(host) { sim.settings[334] == 0 }, "settings: Space on Trackball enabled sends it off to the keyboard (\(String(describing: sim.settings[334])))")
        tab(until: { $0 == "Scroll sens" && focusedRole(host) == "AXSlider" }, window, host); up(window)
        check(wait(host) { sim.settings[128] == 33 }, "settings: Up on the slider sends one step (\(String(describing: sim.settings[128])))")
        up(window)
        check(wait(host) { sim.settings[128] == 34 }, "settings: Up again sends one more (\(String(describing: sim.settings[128])))")
        let writes = sim.writes.filter { $0.count > 2 && $0[0] == Vial.prefix && $0[1] == Vial.Command.settingsSet && $0[2] == 128 }.count
        check(writes == 2, "settings: each step was sent once (\(writes) writes)")
        // Advanced: the standard settings the keyboard says it has.
        let (w2, h2, _) = fixture(.kbAdvanced, height: 1600)
        defer { w2.contentView = nil; w2.close() }
        let adv = nodes(h2)
        check(adv.contains { $0.label == "Tapping Term" && $0.role == "AXSlider" } == false && adv.contains { $0.label == "Tapping Term" }, "advanced: Tapping Term is named (typed, not slid: its range is long)")
        check(adv.contains { $0.label == "Permissive Hold" && isSwitch($0) } && switchIsOn(adv, "Permissive Hold") == true, "advanced: Permissive Hold is a switch that says on")
        check(button(adv, "Increase Tapping Term") != nil && button(adv, "Decrease Tapping Term") != nil, "advanced: a long range has a named minus and plus")
        if type("250", intoFieldNamed: "Tapping Term", window: w2, host: h2) {
            enter(w2)
            check(wait(h2) { KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet]?.settings[7] == 250 }, "advanced: typing 250 and Return sends it (\(String(describing: KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet]?.settings[7])))")
            tab(until: { $0 == "Increase Tapping Term" }, w2, h2); space(w2)
            check(wait(h2) { KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet]?.settings[7] == 300 }, "advanced: Space on Increase adds a step of 50 (\(String(describing: KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet]?.settings[7])))")
        } else { check(false, "advanced: the Tapping Term field can be typed in") }
    }


    // MARK: Typing a number one key at a time

    /// The field editor of the text field named `label`, focused, with its text all chosen (as a click and Command-A would leave it).
    private static func editor(_ label: String, window: NSWindow, host: NSView) -> NSTextView? {
        func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        let all = fields(host)
        // By its name, or the one field there is (a field drawn on its own may not have its name on the AppKit view yet).
        guard let field = all.first(where: { $0.accessibilityLabel() == label }) ?? (all.count == 1 ? all[0] : nil),
              window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView else { return nil }
        editor.selectAll(nil)
        return editor
    }

    /// Typing is kept as typed until Return: a number below the least is not snapped up while it is being typed, the last digit can be deleted, and only
    /// Return sends (clamped then). A long range (no slider) whose least is above 0: 10 to 5000.
    private static func typedNumber(check: Check) {
        final class Sent { var values: [Int] = [] }
        let sent = Sent()
        let row = MaterialListSection(title: "Typed") { IntegerSettingRow(title: "Typed delay", range: 10...5000, stored: 50, enabled: true) { sent.values.append($0) } }
        let (window, host) = window(AnyView(row.padding(30)), width: 520, height: 200)
        defer { window.contentView = nil; window.close() }
        guard let ed = editor("Typed delay", window: window, host: host) else { check(false, "typed number: the field can be focused"); return }
        ed.deleteBackward(nil); settle(host, 3)
        check(ed.string == "" && sent.values.isEmpty, "typed number: deleting every digit leaves the field empty and sends nothing (\"\(ed.string)\", \(sent.values))")
        for ch in ["5", "0", "7"] { ed.insertText(ch, replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host, 2) }
        check(ed.string == "507" && sent.values.isEmpty, "typed number: 5, 0, 7 typed one at a time read 507 and nothing is sent yet (\"\(ed.string)\", \(sent.values))")
        enter(window); settle(host, 3)
        check(sent.values == [507], "typed number: Return sends 507 once (\(sent.values))")
        guard let ed2 = editor("Typed delay", window: window, host: host) else { return }
        ed2.insertText("3", replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host, 2)
        check(ed2.string == "3", "typed number: 3, below the least, stays 3 while it is typed (\"\(ed2.string)\")")
        enter(window); settle(host, 3)
        check(sent.values == [507, 10] && (editor("Typed delay", window: window, host: host)?.string ?? "") == "10", "typed number: Return clamps it to 10, sends 10 and shows 10 (\(sent.values))")
        // Leaving the field counts as Return: what was typed is sent (clamped), and the field then shows what was sent, never a value nobody sent.
        guard let ed3 = editor("Typed delay", window: window, host: host) else { return }
        for ch in ["9", "9", "9", "9", "9"] { ed3.insertText(ch, replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host, 2) }
        window.makeFirstResponder(nil); settle(host, 4)
        func shown() -> String {
            func fields(_ v: NSView) -> [NSTextField] { ((v as? NSTextField).map { [$0] } ?? []) + v.subviews.flatMap(fields) }
            return fields(host).first?.stringValue ?? "-"
        }
        check(sent.values == [507, 10, 5000] && shown() == "5000", "typed number: 99999 then leaving the field sends it clamped to 5000 and shows 5000 (\(sent.values), shows \(shown()))")
    }

    private static func focusedRole(_ host: NSView) -> String {
        MaterialAccessibilityCheck.walk(host, limit: 15000).first { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }?.role ?? "-"
    }

    // MARK: Combos & More

    private static func combos(check: Check) {
        let (window, host, _) = fixture(.kbCombos, height: 1400)
        defer { window.contentView = nil; window.close() }
        var all = nodes(host)
        check(all.contains { $0.label == "Show" } && button(all, "New tap dance…") != nil && all.contains { $0.label == "Show empty slots" }, "combos: Show, New tap dance… and Show empty slots are named")
        check(button(all, "Slot 4") != nil && says(all, "hold Repeat"), "combos: the tap dance is a button named Slot 4 that says what it does")
        labelsHoldVisibleWords(all, what: "combos", minimum: 2, check: check)
        let seen = cycle(window, host)
        tabStops(seen, names: ["Tap dance", "Show empty slots", "New tap dance…", "Slot 4", "Lock"], what: "combos", check: check)
        check(!seen.contains("Combos"), "combos: the Show group is one stop (its chosen member)")
        let slots = all.filter { $0.role == "AXButton" && $0.label.hasPrefix("Slot ") }.count
        tab(until: { $0 == "Show empty slots" }, window, host); space(window); settle(host, 4)
        all = nodes(host)
        check(all.filter { $0.role == "AXButton" && $0.label.hasPrefix("Slot ") }.count > slots, "combos: Space on Show empty slots shows them")
        tab(until: { $0 == "Tap dance" }, window, host); right(window); space(window)
        check(wait(host, 5) { says(nodes(host), "A + S") }, "combos: Right then Space in Show shows the combos")
        tab(until: { $0 == "Slot 0" }, window, host); space(window); settle(host, 12, 0.1)
        if let sheet = window.attachedSheet, let content = sheet.contentView {
            let inSheet = MaterialAccessibilityCheck.walk(content, limit: 2000)
            check(inSheet.contains { $0.label.hasPrefix("Key 1:") } && inSheet.contains { $0.label == "Works on" } && inSheet.contains { $0.label == "Save" }, "combos: Space on a slot opens its editor, with each key and Works on named")
            escape(sheet); settle(host, 10, 0.1)
            check(window.attachedSheet == nil, "combos: Escape closes the editor")
        } else { check(false, "combos: Space on a slot opens its editor (no sheet)") }
        // The tap dance editor: a bigger step on the tapping term, and Save writes the slot to the keyboard.
        let (w3, h3, _) = fixture(.kbCombos, height: 1400)
        defer { w3.contentView = nil; w3.close() }
        if let sim = KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet] {
            tab(until: { $0 == "Slot 4" }, w3, h3); space(w3); settle(h3, 12, 0.1)
            if let sheet = w3.attachedSheet, let content = sheet.contentView {
                tab(until: { $0 == "Increase Tapping term by 100" }, sheet, content); space(sheet); settle(h3, 3)
                tab(until: { $0 == "Save" }, sheet, content); space(sheet)
                let term = { () -> Int in let b = sim.entries[.tapDance]?[4] ?? []; return b.count >= 10 ? Int(b[8]) | Int(b[9]) << 8 : -1 }
                check(wait(h3, 5) { term() == 100 } && w3.attachedSheet == nil, "combos: +100 on the tapping term and Space on Save write it to the keyboard (term \(term()))")
            } else { check(false, "combos: Slot 4 opens its editor") }
        }
        // The key override editor: every modifier checkbox is named for its mask.
        let (w2, h2, _) = fixture(.kbComboEditor, width: 600, height: 720)
        defer { w2.contentView = nil; w2.close() }
        let ed = nodes(h2)
        for n in ["Trigger modifiers (held to activate), Ctrl", "Negative modifiers (must not be held), R Shift", "On every layer", "Switched on", "Layer 3"] {
            check(control(ed, n) != nil, "override editor: \(n) is a named checkbox")
        }
        labelsHoldVisibleWords(ed, what: "override editor", minimum: 5, check: check)
    }

    // MARK: Lighting & Settings

    private static func lighting(check: Check) {
        do {
            let (window, host, _) = fixture(.kbLighting, height: 1700)
            defer { window.contentView = nil; window.close() }
            guard let sim = KeyboardPagesDemo.simulators[KeyboardPagesDemo.alice] else { check(false, "lighting: the pretend Alice was made"); return }
            let all = nodes(host)
            check(all.contains { $0.label == "Menu" }, "lighting: the menus are one group named Menu")
            check(all.contains { $0.label == "Underglow, Brightness" && $0.role == "AXSlider" && ($0.value + $0.valueDescription).contains("180") }, "lighting: Brightness is a slider at what the keyboard holds (180)")
            check(all.contains { $0.label == "Underglow, Effect" && ($0.value + $0.valueDescription).contains("Rainbow Mood 1") }, "lighting: Effect is a menu named for its section (Underglow, Effect) that says Rainbow Mood 1")
            check(all.filter { $0.label.hasSuffix("Effect") && $0.role != "AXStaticText" }.map(\.label).sorted() == ["Pod Lighting, Effect", "Underglow, Effect"], "lighting: the two Effect menus have different names")
            check(control(all, "Underglow, Color") != nil && control(all, "Pod Lighting, Color") != nil, "lighting: each colour is named for its section")
            let seen = cycle(window, host)
            tabStops(seen, names: ["Lighting", "Underglow, Brightness", "Underglow, Effect", "Underglow, Color", "Pod Lighting, Effect", "Pod Lighting, Underglow Brightness"], what: "lighting", check: check)
            tab(until: { $0 == "Underglow, Brightness" && focusedRole(host) == "AXSlider" }, window, host); up(window)
            // A range of 255 slides freely (as every long Material slider): Up moves it a hundredth, and that is what is sent.
            check(wait(host) { (sim.menuValues[[21, 1]]?.first ?? 0) > 180 && Int(sim.menuValues[[21, 1]]?.first ?? 0) == KeyboardPictures.boards[KeyboardPagesDemo.alice]?.menuValues["id_qmk_rgblight_brightness"] },
                  "lighting: Up on Brightness sends the new value to the keyboard (\(String(describing: sim.menuValues[[21, 1]])))")
        }
        do {
            let (window, host, _) = fixture(.kbLightingConfig, height: 2400)
            defer { window.contentView = nil; window.close() }
            guard let sim = KeyboardPagesDemo.simulators[KeyboardPagesDemo.alice] else { return }
            var all = nodes(host)
            for n in ["Restart…", "Update Mode…", "Erase Settings…", "QwertyKeys' firmware guide for the QK Alice Duo"] { check(button(all, n) != nil, "config: \(n) is a named button") }
            check(all.contains { $0.label == "Magic, Toggle N-key rollover" && isSwitch($0) } && switchIsOn(all, "Magic, Toggle N-key rollover") == true, "config: N-key rollover is a named switch that says on")
            check(button(all, "SOCD, -- Bind 1 Key A, A") != nil, "config: a key setting is a button named for it and its key (\(all.filter { $0.label.hasPrefix("-- Bind") }.map(\.label)))")
            labelsHoldVisibleWords(all, what: "config", minimum: 6, check: check)
            // A dropdown: Space opens its Material menu, Up and Return choose Default, and it is sent.
            let before = Set(NSApp.windows.map(ObjectIdentifier.init))
            tab(until: { $0 == "Features, Debounce Mode" }, window, host); space(window); settle(host, 6, 0.1)
            if let popup = NSApp.windows.first(where: { !before.contains(ObjectIdentifier($0)) && $0.isVisible }) {
                up(popup); enter(popup); settle(host, 6, 0.1)
                check(wait(host) { sim.menuValues[[17, 6]]?.first == 0 }, "config: Space opens the Debounce Mode menu, Up and Return choose Default, and it is sent (\(String(describing: sim.menuValues[[17, 6]])))")
            } else { check(false, "config: Space on Debounce Mode opens its menu") }
            tab(until: { $0 == "Magic, Toggle N-key rollover" }, window, host); space(window)
            check(wait(host) { sim.menuValues[[19, 1]]?.first == 0 }, "config: Space on the switch sends it off to the keyboard")
            // Restart asks first: Escape runs nothing; Space on its confirm runs it once.
            let restarts = { sim.writes.filter { $0.count > 3 && $0[0] == VIA.Command.customSet && $0[1] == 16 && $0[2] == 3 && $0[3] == 1 }.count }
            tab(until: { $0 == "Restart…" }, window, host); space(window); settle(host, 12, 0.1)
            if let sheet = window.attachedSheet {
                check(says(MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 600), "Restart the keyboard?"), "config: Restart… asks first")
                escape(sheet); settle(host, 10, 0.1)
                check(window.attachedSheet == nil && restarts() == 0, "config: Escape closes the question and nothing is sent")
            } else { check(false, "config: Restart… asks first (no dialog)") }
            tab(until: { $0 == "Restart…" }, window, host); space(window); settle(host, 12, 0.1)
            if let sheet = window.attachedSheet, let content = sheet.contentView {
                tab(until: { $0 == "Restart" }, sheet, content); space(sheet); settle(host, 12, 0.1)
                check(wait(host) { restarts() == 1 } && says(nodes(host), "The keyboard is restarting"), "config: Space on Restart sends it once and the page says so (\(restarts()))")
            } else { check(false, "config: the second Restart… asks again") }
            tab(until: { $0 == "Erase Settings…" }, window, host); space(window); settle(host, 12, 0.1)
            if let sheet = window.attachedSheet {
                check(says(MaterialAccessibilityCheck.walk(sheet.contentView!, limit: 600), "Erase the keyboard's saved settings?"), "config: Erase Settings… asks first")
                escape(sheet); settle(host, 10, 0.1)
            } else { check(false, "config: Erase Settings… asks first") }
            all = nodes(host)
            // The key menu's choose path: every group is offered, and choosing B sends it.
            if let menu = PresentingPictures.menus["SOCD, -- Bind 1 Key A, A"] {
                let ids = menu.entries().flattenedIDs()
                check(ids.contains("5") && ids.contains("4") && ids.count > 100, "config: the key menu offers the keys, by group (\(ids.count))")
                menu.choose("5")
                check(wait(host) { sim.menuValues[[23, 5]]?.prefix(2) == [0, 5] }, "config: choosing B sends B to the keyboard (\(String(describing: sim.menuValues[[23, 5]])))")
            } else { check(false, "config: the key menu registered itself") }
            menuGuide(check: check)
        }
        do {
            let (window, host, _) = fixture(.kbLightingKeychron, height: 2000)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(says(all, "v1.0.2 (sample)"), "keychron: the firmware is read out")
            for n in ["Method", "Debounce time", "Pair 1, what is sent", "Turn the backlight off after", "Go to sleep after"] { check(control(all, n) != nil, "keychron: \(n) is named") }
            check(button(all, "Pair 1, first key, A") != nil && button(all, "Pair 1, second key, D") != nil, "keychron: a pair's keys are named for the pair (\(all.filter { $0.label.hasPrefix("Pair 1") }.map(\.label)))")
            labelsHoldVisibleWords(all, what: "keychron", minimum: 4, check: check)
            let seen = cycle(window, host)
            tabStops(seen, names: ["Keychron", "Method", "Debounce time", "Pair 1, what is sent", "Pair 1, first key, A", "Go to sleep after"], what: "keychron", check: check)
            guard let board = KeyboardPictures.boards[KeyboardPagesDemo.alice], let sim = KeyboardPagesDemo.simulators[KeyboardPagesDemo.alice] else { return }
            let sends = { sim.requests.filter { $0.count > 1 && $0[0] == 0xA7 && $0[1] == 0x06 }.count }
            tab(until: { $0 == "Debounce time" && focusedRole(host) == "AXSlider" }, window, host); up(window); settle(host, 3); up(window)
            check(wait(host) { board.keychron?.debounce?.milliseconds == 22 } && sends() == 2, "keychron: Up twice on Debounce time sends 21 then 22, once each (\(sends()) sends, now \(String(describing: board.keychron?.debounce?.milliseconds)))")
        }
    }

    private static func menuGuide(check: Check) {
        let (window, host, _) = fixture(.kbLightingConfig, height: 2400)
        defer { window.contentView = nil; window.close() }
        tab(until: { $0 == "QwertyKeys' firmware guide for the QK Alice Duo" }, window, host); enter(window); settle(host, 3)
        check(recorded("menus.guide") == 1, "config: Return on the firmware guide opens it once (recorded, no browser)")
    }

    // MARK: Macros

    private static func macros(check: Check) {
        let (window, host, _) = fixture(.kbMacros, height: 2400)
        defer { window.contentView = nil; window.close() }
        guard let sim = KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet] else { check(false, "macros: the pretend Velvet was made"); return }
        var all = nodes(host)
        check((0..<16).allSatisfy { i in button(all, "M\(i)") != nil }, "macros: each of the sixteen macros is a button named for it")
        check(button(all, "M0").map { ($0.value + $0.valueDescription).contains("Types 16 characters") } == true, "macros: a macro's words say what it does, not what it types")
        for n in ["Add Step to M1", "Clear M1", "Record", "Save to Keyboard", "Revert", "Remove step 1", "Step 1, key, ⌘"] { check(button(all, n) != nil, "macros: \(n) is a named button") }
        check(control(all, "Keep my timing") != nil && control(all, "Step 1, what it does") != nil, "macros: the timing checkbox and the step's menu are named")
        check(button(all, "Save to Keyboard")?.enabled == false, "macros: Save to Keyboard waits until something changed")
        labelsHoldVisibleWords(all, what: "macros", minimum: 9, check: check)
        let seen = cycle(window, host, limit: 160)
        tabStops(seen, names: ["M0", "M1", "M15", "Add Step to M1", "Clear M1", "Record", "Keep my timing", "Step 1, what it does", "Remove step 3"], what: "macros", check: check)
        // The Add Step menu's choose path: each adds its kind of step.
        guard let menu = PresentingPictures.menus["Add Step to M1"] else { check(false, "macros: the Add Step menu registered itself"); return }
        check(menu.entries().flattenedIDs() == ["text", "tap", "down", "up", "wait"], "macros: Add Step offers its five kinds")
        for id in ["text", "tap", "down", "up", "wait"] { menu.choose(id) }
        settle(host, 6)
        all = nodes(host)
        check(button(all, "Remove step 8") != nil && control(all, "Step 4, text to type") != nil && control(all, "Step 8, wait in ms") != nil,
              "macros: each choice added its step (text at 4, wait at 8)")
        guard type("ok", intoFieldNamed: "Step 4, text to type", window: window, host: host) else { check(false, "macros: the text step can be typed in"); return }
        // The wait is kept as typed: empty while its digits are deleted (and back to what it was if left empty), then 2, 5, 0 one at a time, kept when focus leaves.
        func waitField() -> NSTextField? {
            func fields(_ v: NSView) -> [NSTextField] { ((v as? NSTextField).map { [$0] } ?? []) + v.subviews.flatMap(fields) }
            return fields(host).first { $0.accessibilityLabel() == "Step 8, wait in ms" }
        }
        if let ed = editor("Step 8, wait in ms", window: window, host: host) {
            ed.deleteBackward(nil); settle(host, 2)
            window.makeFirstResponder(nil); settle(host, 4)
            check(waitField()?.stringValue == "100", "macros: a wait left empty goes back to what it was, 100 (\(waitField()?.stringValue ?? "-"))")
            if let ed2 = editor("Step 8, wait in ms", window: window, host: host) {
                ed2.deleteBackward(nil)
                for ch in ["2", "5", "0"] { ed2.insertText(ch, replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host, 2) }
                check(ed2.string == "250", "macros: 2, 5, 0 typed one at a time read 250 (\"\(ed2.string)\")")
                window.makeFirstResponder(nil); settle(host, 4)
                check(waitField()?.stringValue == "250", "macros: and 250 is kept when focus leaves (\(waitField()?.stringValue ?? "-"))")
            }
        } else { check(false, "macros: the wait field can be focused") }
        check(button(nodes(host), "Save to Keyboard")?.enabled == true, "macros: Save to Keyboard is available after a change")
        tab(until: { $0 == "Save to Keyboard" }, window, host); space(window)
        let saved = { VIAMacros.decode(sim.macroBuffer, count: 16)[1] }
        check(wait(host, 5) { saved().count == 8 }, "macros: Space on Save to Keyboard writes M1 to the keyboard (\(saved().count) steps read back)")
        if saved().count == 8, case .text(let t) = saved()[3] { check(t == "ok", "macros: and the typed text is in it") } else { check(false, "macros: the typed text step was written") }
        if saved().count == 8, case .delay(let ms) = saved()[7] { check(ms == 250, "macros: and the wait typed is 250 ms (\(ms))") } else { check(false, "macros: the wait step was written") }
        // Task 15b review fix I4: a wait typed and not committed (no Return, focus not moved) is committed by a click on Save to Keyboard.
        if let ed3 = editor("Step 8, wait in ms", window: window, host: host) {
            ed3.deleteBackward(nil)
            for ch in ["7", "5"] { ed3.insertText(ch, replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host, 2) }
            if let save = button(nodes(host), "Save to Keyboard") { _ = MaterialAccessibilityCheck.performPress(save) }
            let got: () -> Int? = { if saved().count == 8, case .delay(let ms) = saved()[7] { return ms }; return nil }
            check(wait(host, 5) { got() == 75 }, "macros: 75 typed, then a click on Save to Keyboard, writes 75 ms (\(got().map(String.init) ?? "-"))")
        } else { check(false, "macros: the wait can be typed again") }
        tab(until: { $0 == "M2" }, window, host); space(window); settle(host, 4)
        check(button(nodes(host), "Add Step to M2") != nil, "macros: Space on M2 opens its editor")
        tab(until: { $0 == "Clear M2" }, window, host); space(window); settle(host, 4)
        check(says(nodes(host), "Nothing here yet"), "macros: Space on Clear M2 empties it")
    }

    /// Record is ONE button: when recording starts and stops under it, keyboard focus stays on it.
    private static func recordFocus(check: Check) {
        let (window, host, _) = fixture(.kbMacros, height: 2400)
        defer { window.contentView = nil; window.close() }
        guard tab(until: { $0 == "Record" }, window, host) else { check(false, "record: Tab reaches Record"); return }
        space(window); settle(host, 4)
        check(focused(host) == "Stop Recording", "record: after Space starts recording, focus is on the same button, now Stop Recording (\(focused(host)))")
        check(says(nodes(host), "Type now"), "record: and the page says to type now")
        space(window); settle(host, 4)
        check(focused(host) == "Record", "record: after Space stops it, focus is still on it, Record again (\(focused(host)))")
    }

    // MARK: The testers

    private static func tester(check: Check) {
        let (window, host, _) = fixture(.kbTester, height: 1200)
        defer { window.contentView = nil; window.close() }
        guard let board = KeyboardPictures.boards[KeyboardPagesDemo.velvet] else { check(false, "tester: the pretend Velvet was made"); return }
        var all = nodes(host)
        check(says(all, "2 down") && says(all, "keys tried"), "tester: the figures are read out (2 down, keys tried)")
        check(button(all, "Reset") != nil, "tester: Reset is a named button")
        labelsHoldVisibleWords(all, what: "tester", minimum: 1, check: check)
        tabStops(cycle(window, host), names: ["Reset"], what: "tester", check: check)
        KeyboardPagesDemo.simulators[KeyboardPagesDemo.velvet]?.pressed = []
        tab(until: { $0 == "Reset" }, window, host); space(window); settle(host, 6)
        all = nodes(host)
        check(board.matrix.seen.isEmpty && says(all, "0 down"), "tester: Space on Reset clears what was tried")
    }

    private static func keyTester(check: Check) {
        do {
            let (window, host, _) = fixture(.keyTester, height: 1600)
            defer { window.contentView = nil; window.close() }
            guard let monitor = KeyboardPictures.keyTester else { check(false, "key tester: the watcher was made"); return }
            var all = nodes(host)
            check(saysWords(all, "Presses 9") && saysWords(all, "Bounces 1"), "key tester: the figures are read out (9 presses, 1 bounce)")
            check(all.contains { $0.label.hasPrefix("S, code 1, with ⌘") }, "key tester: a row of the log is one element that says the key, code and modifiers")
            check(button(all, "Clear the keys pressed") != nil, "key tester: Clear is named, holding its words")
            labelsHoldVisibleWords(all, what: "key tester", minimum: 1, check: check)
            // Typed input: a key pressed goes into the log.
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 9, windowNumber: 0, context: nil,
                                            characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12) { monitor.receive(e) }
            }
            settle(host, 4)
            all = nodes(host)
            check(saysWords(all, "Presses 10") && all.contains { $0.label.hasPrefix("Q, code 12") }, "key tester: a key typed is counted and logged")
            tab(until: { $0 == "Clear the keys pressed" }, window, host); space(window); settle(host, 4)
            check(says(nodes(host), "Waiting for a key"), "key tester: Space on Clear empties the log")
        }
        do {
            let (window, host, _) = fixture(.keyTesterPermission, height: 1600)
            defer { window.contentView = nil; window.close() }
            let all = nodes(host)
            check(button(all, "Ask for Input Monitoring") != nil && button(all, "Open System Settings") != nil, "key tester: without Input Monitoring both fixes are named buttons")
            tab(until: { $0 == "Ask for Input Monitoring" }, window, host); space(window); settle(host, 3)
            tab(until: { $0 == "Open System Settings" }, window, host); enter(window); settle(host, 3)
            check(recorded("tester.ask") == 1 && recorded("tester.settings") == 1, "key tester: Space and Return run them once each (recorded) (\(KeyboardPictures.recorded))")
        }
    }

    // MARK: Focus rings

    private static func screenFrame(_ node: Node) -> NSRect? {
        let sel = NSSelectorFromString("accessibilityFrame")
        guard node.element.responds(to: sel) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSRect
        return unsafeBitCast(node.element.method(for: sel), to: Getter.self)(node.element, sel)
    }

    private static func picture(_ node: Node, window: NSWindow, host: NSView) -> [UInt8]? {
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
        for y in y0...y1 { for x in x0...x1 {
            let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
            out += [UInt8((c?.redComponent ?? 0) * 255), UInt8((c?.greenComponent ?? 0) * 255), UInt8((c?.blueComponent ?? 0) * 255)]
        } }
        return out
    }

    /// How many pixels round a control change a long way when it takes real keyboard focus (the ring is a 3 point line; a state layer only tints).
    private static func ringMoved(_ name: String, in window: NSWindow, host: NSView) -> Int? {
        // The control itself (a section can be headed with the same words: "Lock").
        let controls: Set<String> = ["AXButton", "AXCheckBox", "AXSlider", "AXPopUpButton", "AXMenuButton", "AXRadioGroup", "AXTextField", "AXIncrementor"]
        func target() -> Node? { nodes(host).first { $0.label == name && controls.contains($0.role) } }
        if focused(host) == name { tab(window); settle(host, 3) }          // start with the ring off
        guard let before = target(), let was = picture(before, window: window, host: host) else { return nil }
        guard tab(until: { $0 == name }, window, host, limit: 260) else { return nil }
        settle(host, 4)
        guard let now = target(), let with = picture(now, window: window, host: host), with.count == was.count else { return nil }
        var moved = 0
        for i in stride(from: 0, to: with.count, by: 3) {
            if abs(Int(with[i]) - Int(was[i])) + abs(Int(with[i + 1]) - Int(was[i + 1])) + abs(Int(with[i + 2]) - Int(was[i + 2])) > 120 { moved += 1 }
        }
        return moved
    }

    private static func ringDrawn(_ name: String, in window: NSWindow, host: NSView, what: String, check: Check) {
        let moved = ringMoved(name, in: window, host: host)
        check((moved ?? 0) >= 150, "\(what): the focus ring of \(name) is drawn with real keyboard focus (\(moved.map(String.init) ?? "not reached") pixels changed a long way)")
    }

    private static func focusRings(check: Check) {
        // The probe can fail: a focusable control with its ring off moves almost nothing.
        let probe = VStack(spacing: 24) { Button("No ring here") {}.buttonStyle(.plain).focusEffectDisabled().padding(10); MaterialButton(title: "Ring here", style: .tonal) {} }.padding(40)
        let (pw, ph) = window(AnyView(probe), width: 320, height: 240)
        let none = ringMoved("No ring here", in: pw, host: ph)
        check(none != nil && (none ?? 999) < 150, "ring probe: a focusable control with no ring is told apart (\(none.map(String.init) ?? "not reached"))")
        pw.contentView = nil; pw.close()
        do {
            let (window, host, _) = fixture(.kbKeys, height: 2200)
            defer { window.contentView = nil; window.close() }
            for n in ["Card picture for Home", "Lock", "Layer", "Change… Esc", "Right trackball instead of key", "Save Layout…"] { ringDrawn(n, in: window, host: host, what: "keys", check: check) }
        }
        do {
            let (window, host, _) = fixture(.kbCombos, height: 1400)
            defer { window.contentView = nil; window.close() }
            for n in ["Show empty slots", "New tap dance…", "Slot 4"] { ringDrawn(n, in: window, host: host, what: "combos", check: check) }
        }
        do {
            let (window, host, _) = fixture(.kbMacros, height: 2400)
            defer { window.contentView = nil; window.close() }
            for n in ["M1", "Add Step to M1", "Step 1, key, ⌘", "Remove step 1"] { ringDrawn(n, in: window, host: host, what: "macros", check: check) }
        }
        do {
            let (window, host, _) = fixture(.kbPicker, width: 640, height: 640)
            defer { window.contentView = nil; window.close() }
            for n in ["A", "Keys", "Cancel"] { ringDrawn(n, in: window, host: host, what: "picker", check: check) }
        }
    }

    // MARK: Increase Contrast and Reduce Motion

    private static func contrast(check: Check) {
        // The high contrast pass really draws differently: a still keyboard section drawn three times, twice with the standard scheme (which must match:
        // the control) and once with the high contrast one (which must not).
        do {
            let sample = AnyView(MaterialSettingsPage { MaterialSettingsSection("Lock", footer: "Words under it.") {
                MaterialListItem(headline: "Vial 6", trailing: { SystemChip(text: "Locked", systemImage: "lock", tone: .quiet) })
                MaterialSwitchItem("Use the same layout", supporting: "Supporting words", isOn: .constant(true))
            } }.frame(width: 400, height: 300))
            func bitmap(high: Bool) -> NSBitmapImageRep? {
                let (w, h) = window(sample, width: 400, height: 300, high: high)
                defer { w.contentView = nil; w.close() }
                let r = h.bitmapImageRepForCachingDisplay(in: h.bounds); if let r { h.cacheDisplay(in: h.bounds, to: r) }; return r
            }
            func differ(_ a: NSBitmapImageRep?, _ b: NSBitmapImageRep?) -> Int {
                guard let a, let b, a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return -1 }
                var n = 0
                for y in stride(from: 0, to: a.pixelsHigh, by: 2) { for x in stride(from: 0, to: a.pixelsWide, by: 2) where a.colorAt(x: x, y: y) != b.colorAt(x: x, y: y) { n += 1 } }
                return n
            }
            let one = bitmap(high: false), two = bitmap(high: false), high = bitmap(high: true)
            check(differ(one, two) == 0, "contrast: the same section drawn twice in the standard scheme is the same (\(differ(one, two)) pixels)")
            check(differ(one, high) > 500, "contrast: and drawn with the high contrast scheme it differs (\(differ(one, high)) sampled pixels)")
        }
        for (screen, ring) in [(MaterialSnapshot.ShellScreen.kbKeys, "Lock"), (.kbLightingConfig, "Restart…"), (.kbMacros, "Record"), (.kbSettings, "Trackball enabled"), (.keyTester, "Clear the keys pressed")] {
            let (window, host, _) = fixture(screen, height: 2400, high: true) { view in
                AnyView(view.environment(\.materialReduceMotionOverride, true).environment(\._colorSchemeContrast, .increased))
            }
            defer { window.contentView = nil; window.close() }
            let seen = cycle(window, host, limit: 120)
            check(!seen.contains("-") && seen.count > 3, "\(screen.rawValue), Reduce Motion and Increase Contrast (high scheme): lays out, and every Tab stop has a name (\(seen.filter { $0 == "-" }.count) unnamed of \(seen.count))")
            let least: [MaterialSnapshot.ShellScreen: Int] = [.kbKeys: 8, .kbLightingConfig: 6, .kbMacros: 9, .kbSettings: 1, .keyTester: 1]
            labelsHoldVisibleWords(nodes(host), what: "\(screen.rawValue) (high contrast)", minimum: least[screen] ?? 1, check: check)
            ringDrawn(ring, in: window, host: host, what: "\(screen.rawValue) (high contrast)", check: check)
        }
    }
}
