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
        mx4(check: check)
        ring(check: check)
        gesture(check: check)
        shortcut(check: check)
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

extension DevicesAccessibilityCheck {
    // MARK: The MX Master 4's Settings page (MX4 Task 14)

    /// The MX Master 4 with the dump's values (`MaterialSnapshot.demoMX4Status`): Scroll force is two named stops (its typeable value and the slider); the
    /// haptic strength is ONE stop that shows the stored 40% as it is, and Left and Right move it onto the named levels ("Medium, 60%", "Low, 45%"); the panel
    /// press button group is a named group and ONE stop, the arrows move without choosing and Space chooses (the in-memory setting changes, Light shows
    /// its note); the battery saving switch is one stop and Space toggles it; the Easy-Switch items are read with their words and are never Tab stops; the
    /// pattern grid has the sixteen cards the mouse offers; and the buttons' names hold their words. Nothing is saved, nothing reaches a mouse.
    fileprivate static func mx4(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.mx4Settings, width: 1280)
        let store = fixture.store
        let (window, host) = window(fixture.view, width: 1280, height: 2900)
        defer { window.contentView = nil; window.close() }
        func stored() -> DeviceSettings { store.config.deviceSettings(for: .mxMaster4) }
        func strengthSaid() -> String { nodes(host).first { $0.role == "AXSlider" && $0.label == "Haptic strength" }?.valueDescription ?? "-" }
        let battery = "Turn haptics off at 10 % battery", levels = PanelPressLevel.allCases.map { $0 == .medium ? "Medium (default)" : $0.title }
        let all = nodes(host)

        check(all.contains { $0.role == "AXSlider" && $0.label == "Scroll force" && ($0.value + $0.valueDescription).contains("75") }, "mx4: the Scroll force slider is named and says 75%")
        let strength = all.first { $0.role == "AXSlider" && $0.label == "Haptic strength" }
        check(strength?.valueDescription == "40%", "mx4: the haptic strength says the stored 40% as it is, not a level (\(strength?.valueDescription ?? "missing"))")
        check(all.contains { $0.label == battery && ($0.subrole == "AXSwitch" || $0.role == "AXCheckBox") }, "mx4: the battery saving switch is named by its row")
        check(all.contains { $0.role == "AXGroup" && $0.label == "Panel press" }, "mx4: the panel press choice is a group named Panel press (\(all.filter { $0.role == "AXGroup" }.map(\.label).filter { !$0.isEmpty }.prefix(8)))")
        let members = all.filter { levels.contains($0.label) && ($0.role == "AXButton" || $0.role == "AXRadioButton") }
        check(Set(members.map(\.label)) == Set(levels), "mx4: each panel press level is a button named with its words (\(members.map(\.label)))")
        check(members.first { $0.selected }?.label == "Medium (default)", "mx4: the panel's Medium is the chosen level, as the mouse reports it")
        let easyWords = ["Channel 1 of 3 (Bolt)", "Studio Mac", "Travel laptop", "Channel 3"]
        for words in easyWords { check(all.contains { ($0.label + " " + $0.value).contains(words) }, "mx4: the Easy-Switch words \"\(words)\" are read") }
        check(all.contains { ($0.label + " " + $0.value).contains("Channel 1, Bolt, in use") }, "mx4: a channel says its connection and that it is in use")
        let titles = Set(HapticPattern.all.map { "\($0.title), pattern \($0.id)" })
        let cards = all.filter { $0.role == "AXButton" && titles.contains($0.label) }
        check(cards.count == 16 && !cards.contains { $0.label.hasSuffix("pattern 17") }, "mx4: the pattern grid has the sixteen cards the mouse offers (\(cards.count))")

        // One full turn of Tab, from the top app bar's back button round to it again.
        _ = tab(until: { $0 == "Back to Your devices" }, window, host)
        var turn: [String] = []
        for _ in 0..<120 { tab(window); settle(host, 1, 0.05); let f = focused(host); if f == "Back to Your devices" { break }; turn.append(f) }
        let force = turn.filter { $0 == "Scroll force" || $0.hasPrefix("Scroll force, ") }
        check(force.count == 2 && Set(force).count == 2, "mx4: Scroll force is two Tab stops, its typeable value and its slider (\(force))")
        let level = turn.filter { $0 == "Haptic strength" || $0.hasPrefix("Haptic strength, ") }
        check(level == ["Haptic strength"], "mx4: the haptic strength is one Tab stop, the slider (\(level))")
        check(turn.filter { $0 == battery }.count == 1, "mx4: the battery saving switch is one Tab stop")
        check(Set(turn.filter { levels.contains($0) }).count == 1 && turn.filter { levels.contains($0) }.count == 1,
              "mx4: the panel press group is one Tab stop (members reached: \(turn.filter { levels.contains($0) }))")
        check(!turn.contains { stop in easyWords.contains { stop.contains($0) } }, "mx4: no Easy-Switch item is a Tab stop")
        check(!turn.contains("-") && Set(turn).count >= 8, "mx4: every Tab stop has a name (\(turn.filter { $0 == "-" }.count) unnamed, \(Set(turn).count) different)")

        // The strength: Right goes to the next level up from where the slider sits (45, the nearest to 40), Left back down.
        _ = tab(until: { $0 == "Haptic strength" }, window, host)
        arrow(window, NSRightArrowFunctionKey, 124); settle(host, 4)
        check(stored().hapticLevel == 60 && strengthSaid() == "Medium, 60%", "mx4: Right moves the strength to Medium, 60% (\(strengthSaid()), stored \(stored().hapticLevel.map(String.init) ?? "nil"))")
        arrow(window, NSLeftArrowFunctionKey, 123); settle(host, 4)
        check(stored().hapticLevel == 45 && strengthSaid() == "Low, 45%", "mx4: Left moves it to Low, 45% (\(strengthSaid()))")

        // The battery switch.
        let saving = stored().hapticPowerSave ?? false
        _ = tab(until: { $0 == battery }, window, host)
        key(window, " ", 49); settle(host, 4)
        check((stored().hapticPowerSave ?? false) != saving, "mx4: Space on the battery saving switch toggles it (in memory only)")

        // The panel press group: focus lands on the chosen level, Right moves without choosing, Space chooses; Light shows its warning.
        _ = tab(until: { levels.contains($0) }, window, host)
        check(focused(host) == "Medium (default)", "mx4: Tab lands on the chosen panel level (\(focused(host)))")
        arrow(window, NSRightArrowFunctionKey, 124); settle(host, 4)
        check(focused(host) == "Hard" && stored().panelPress == nil, "mx4: Right moves to Hard without choosing it (\(focused(host)), \(stored().panelPress?.rawValue ?? "nil"))")
        key(window, " ", 49); settle(host, 4)
        check(stored().panelPress == .hard, "mx4: Space chooses Hard (\(stored().panelPress?.rawValue ?? "nil"))")
        arrow(window, NSLeftArrowFunctionKey, 123); settle(host, 3); arrow(window, NSLeftArrowFunctionKey, 123); settle(host, 3)
        key(window, " ", 49); settle(host, 4)
        check(stored().panelPress == .light && nodes(host).contains { ($0.label + " " + $0.value).contains("A light press could cause accidental clicks.") },
              "mx4: Space on Light chooses it and its note is read (\(stored().panelPress?.rawValue ?? "nil"))")

        labelsHoldVisibleWords(nodes(host), what: "mx4", minimum: 4, check: check)
    }

    fileprivate static func labelsHoldVisibleWords(_ all: [MaterialAccessibilityCheck.Node], what: String, minimum: Int, check: (Bool, String) -> Void) {
        func normalised(_ t: String) -> String { t.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }.split(separator: " ").joined(separator: " ") }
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
    }
}


extension DevicesAccessibilityCheck {
    // MARK: The Actions Ring editor (MX4 Task 19)

    /// A demo MX Master 4 with its haptic panel (0x1A0) bound to the default ring, the editor in the supporting pane at 1280: each slot's picker is ONE
    /// Tab stop named "Slot n, <action>" (slot 1 is "Slot 1 (top)", the words above it); Add Slot and each Remove are named with their words; with
    /// eight slots Add Slot is held back and neither a press nor Space on it adds one; Space on Remove for slot 3 leaves seven and the snackbar's Undo puts
    /// it back where it was; a slot added by Space on Add Slot reads back from the stored binding as it shows (Do nothing); and a ring of one slot holds
    /// its Remove back (a ring is never left empty). Everything is in memory: nothing is saved and no mouse is written.
    fileprivate static func ring(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.ringEditor, width: 1280)
        let store = fixture.store
        let (window, host) = window(fixture.view, width: 1280, height: 2600)
        defer { window.contentView = nil; window.close(); ToastCenter.shared.dismiss() }
        ToastCenter.shared.undoFeedback = {}        // an Undo taps the trackpad; a check does not
        let panel = Trigger(.control, LogitechControls.hapticPanel)
        func slots() -> [ButtonRow] { store.config.row(for: panel, in: store.scope).ring.slots }
        func stored() -> [ActionSpec] { store.config.effectiveBinding(for: panel, in: store.scope)?.action.ring?.slots ?? [] }
        func title(_ i: Int) -> String { i == 0 ? "Slot 1 (top)" : "Slot \(i + 1)" }
        func expected() -> [String] { slots().enumerated().map { "\(title($0.offset)), \($0.element.summary)" } }
        func button(_ name: String) -> MaterialAccessibilityCheck.Node? { nodes(host).first { $0.role == "AXButton" && $0.label == name } }
        func space() { key(window, " ", 49); settle(host, 6) }
        let original = slots()
        check(original == ButtonRow.RingRows.defaults.slots, "ring: the haptic panel holds the default ring of eight (\(original.map(\.summary)))")

        // Names: each slot's picker says which slot and what it does.
        let all = nodes(host)
        let pickers = all.filter { $0.role == "AXPopUpButton" && $0.label.hasPrefix("Slot ") }
        check(pickers.map(\.label) == expected(), "ring: each slot's picker is named \"Slot n, <action>\" (\(pickers.map(\.label)))")
        check(Set(pickers.map(\.label)).count == 8, "ring: no two slot pickers share a name (\(Set(pickers.map(\.label)).count) different of \(pickers.count))")
        let removes = (0..<8).map { button("Remove \(title($0))") }
        check(removes.allSatisfy { $0?.enabled == true }, "ring: each slot has a Remove button named for its slot (\(removes.compactMap { $0?.label }))")
        let add = button("Add Slot")
        check(add != nil && add?.enabled == false, "ring: Add Slot is named and held back at eight slots (\(add.map { "enabled \($0.enabled)" } ?? "missing"))")
        if let add { _ = MaterialAccessibilityCheck.performPress(add); settle(host, 4) }
        check(slots().count == 8, "ring: pressing the held-back Add Slot adds nothing (\(slots().count))")
        check(all.contains { $0.label.hasPrefix("Where the slots sit") }, "ring: the slot diagram says what it shows")
        labelsHoldVisibleWords(all, what: "ring", minimum: 9, check: check)

        // One full turn of Tab: each picker once, each Remove once, Add Slot never (it is held back).
        _ = tab(until: { $0 == "Back to Your devices" }, window, host)
        var turn: [String] = []
        for _ in 0..<160 { tab(window); settle(host, 1, 0.05); let f = focused(host); if f == "Back to Your devices" { break }; turn.append(f) }
        let pickerStops = turn.filter { $0.hasPrefix("Slot ") }
        check(pickerStops == expected(), "ring: each slot's picker is one Tab stop, in order (\(pickerStops))")
        let removeStops = turn.filter { $0.hasPrefix("Remove Slot") }
        check(removeStops == (0..<8).map { "Remove \(title($0))" }, "ring: each Remove is one Tab stop (\(removeStops))")
        check(!turn.contains("Add Slot"), "ring: the held-back Add Slot is not a Tab stop")
        check(!turn.contains("-"), "ring: every Tab stop has a name (\(turn.filter { $0 == "-" }.count) unnamed)")

        // Remove slot 3 with Space, then the snackbar's Undo.
        guard tab(until: { $0 == "Remove Slot 3" }, window, host) else { check(false, "ring: Tab lands on Remove Slot 3"); return }
        space()
        check(slots().count == 7 && slots()[2] == original[3], "ring: Space on Remove Slot 3 leaves seven, slot 3 now what slot 4 was (\(slots().count), \(slots().map(\.summary)))")
        check(nodes(host).filter { $0.role == "AXPopUpButton" && $0.label.hasPrefix("Slot ") }.map(\.label) == expected(), "ring: the pickers are renamed for their new places")
        ToastCenter.shared.snackbars.performAction(); settle(host, 6)
        check(slots() == original, "ring: the snackbar's Undo puts slot 3 back where it was (\(slots().map(\.summary)))")

        // Undo goes back to the scope the slot was removed in, even after the scope menu has moved on: the other scope is left alone.
        let deviceScope = store.scope, safari = BindingScope(device: .mxMaster4, app: "com.apple.Safari")
        _ = tab(until: { $0 == "Remove Slot 3" }, window, host)
        space()
        store.scope = safari; settle(host, 6)
        ToastCenter.shared.snackbars.performAction(); settle(host, 6)
        let deviceRing = store.config.row(for: panel, in: deviceScope).ring.slots
        check(deviceRing == original, "ring: Undo after changing scope puts slot 3 back in the scope it came from (\(deviceRing.count) slots there)")
        check(!store.config.isCustomised(panel, in: safari), "ring: and leaves the other scope untouched (Safari has \(store.config.ownBindings(in: safari).count) own bindings)")
        store.scope = deviceScope; settle(host, 6)

        // Seven slots: Add Slot comes back; Space on it adds a slot that does nothing, and reads back from the stored binding as it shows.
        _ = tab(until: { $0 == "Remove Slot 3" }, window, host)
        space()
        guard tab(until: { $0 == "Add Slot" }, window, host) else { check(false, "ring: Tab reaches Add Slot once there are seven slots"); return }
        space()
        let added = slots()
        check(added.count == 8 && added.last?.actionID == ActionCatalog.disable, "ring: Space on Add Slot adds an eighth slot that does nothing (\(added.count), \(added.last?.summary ?? "none"))")
        check(stored().count == 8 && stored().last?.kind == ActionSpec.Kind.none && ButtonRow(action: ActionSpec(.ring, ring: ActionsRingSpec(slots: stored()))).ring.slots == added,
              "ring: the new slot is stored empty and reads back exactly as the editor shows it (no phantom change)")
        check(button("Add Slot")?.enabled == false, "ring: Add Slot is held back again at eight")
        space()
        check(slots() == added, "ring: Space on the held-back Add Slot changes nothing (\(slots().count) slots)")

        // A slot can run a macro: its picker offers Run a macro, shows it chosen, and the slot's macro chooser names the macro.
        let macro = PerchMacro(id: "8d1f00aa-0000-4000-8000-0000000000aa", name: "Sign off")
        store.config.macros = [macro]
        var withMacro = store.config.row(for: panel, in: store.scope)
        withMacro.ring.slots[1] = ButtonRow(actionID: ActionCatalog.macro, target: macro.id)
        store.config.setRow(withMacro, for: panel, in: store.scope); settle(host, 6)
        let offered = RingEditor.offeredInSlot
        check(offered.contains(ActionCatalog.macro) && !offered.contains { [ActionCatalog.gesture, ActionCatalog.press, ActionCatalog.ring].contains($0) },
              "ring: a slot's picker lists Run a macro and none of gesture, press or ring (\(offered.count) choices)")
        check(offered.allSatisfy { id in ActionCatalog.entry(id)?.spec.map { ActionsRingSpec.allowedInSlot($0.kind) } ?? true },
              "ring: every fixed action a slot's picker lists is one a slot may hold")
        let named = nodes(host)
        check(named.contains { $0.role == "AXPopUpButton" && $0.label.hasPrefix("Slot 2") && $0.value == ActionCatalog.title(for: ActionCatalog.macro) },
              "ring: the macro slot's picker shows Run a macro chosen (\(named.filter { $0.role == "AXPopUpButton" && $0.label.hasPrefix("Slot 2") }.map(\.value)))")
        check(named.contains { $0.role == "AXPopUpButton" && $0.label == "Slot 2, Macro: Sign off" },
              "ring: the macro slot's picker is named for the macro (\(named.filter { $0.role == "AXPopUpButton" && $0.label.hasPrefix("Slot 2") }.map(\.label)))")
        check(named.contains { $0.role == "AXPopUpButton" && $0.label == "Macro" && $0.value == "Sign off" },
              "ring: the slot's macro chooser shows the macro's name (\(named.filter { $0.label == "Macro" }.map(\.value)))")
        check(store.config.effectiveBinding(for: panel, in: store.scope)?.action.ring?.slots[1] == ActionSpec(.macro, target: macro.id), "ring: the macro slot is stored as a macro")

        // A ring of one: its Remove is held back, so it can never be left empty.
        var one = store.config.row(for: panel, in: store.scope); one.ring.slots = [one.ring.slots[0]]
        store.config.setRow(one, for: panel, in: store.scope); settle(host, 6)
        let last = button("Remove Slot 1 (top)")
        check(last?.enabled == false, "ring: with one slot left its Remove is held back (\(last.map { "enabled \($0.enabled)" } ?? "missing"))")
        if let last { _ = MaterialAccessibilityCheck.performPress(last); settle(host, 4) }
        check(slots().count == 1, "ring: pressing it anyway leaves the one slot (\(slots().count))")
    }
}

extension DevicesAccessibilityCheck {
    // MARK: The gesture editor (mouse gesture)

    /// A demo MX Master 4 whose haptic panel is a mouse gesture on Window navigation, the editor in the supporting pane at 1280. "Behaves like" is a radio group
    /// named for its row and ONE Tab stop; the Preset menu and the Speed slider are each one stop, named with their words, and Speed says its words and the real
    /// distance ("Medium (120 counts)"); Right on the slider is faster (a shorter swipe); choosing Trackball with a press changes only the style (the five
    /// actions are kept, the Preset and Speed items go, "Distance for a swipe" comes) and keyboard focus stays on the radio group; editing a direction makes
    /// the preset read Custom; and the trackball's own editor still has its distance slider and no Preset. Everything is in memory: nothing is saved and no
    /// mouse is written. The Preset menu's list is its own window and is not opened here (the preset values are unit tested).
    fileprivate static func gesture(check: (Bool, String) -> Void) {
        let fixture = MaterialSnapshot.shellFixture(.gestureMouse, width: 1280)
        let store = fixture.store
        let (window, host) = window(fixture.view, width: 1280, height: 2600)
        defer { window.contentView = nil; window.close(); ToastCenter.shared.dismiss() }
        let panel = Trigger(.control, LogitechControls.hapticPanel)
        func spec() -> GestureSpec? { store.config.effectiveBinding(for: panel, in: store.scope)?.action.gesture }
        func node(_ role: String, _ label: String) -> MaterialAccessibilityCheck.Node? { nodes(host).first { $0.role == role && $0.label == label } }
        let mouseTitle = "Mouse (hold and swipe, repeats)", ballTitle = "Trackball (one swipe at a time)"
        func radio(_ title: String) -> MaterialAccessibilityCheck.Node? { nodes(host).first { ($0.role == "AXRadioButton" || $0.role == "AXButton") && $0.label == title } }
        let originalActions = spec()?.actions.mapValues { ButtonRow(action: $0).actionID } ?? [:]

        // Names and starting state.
        check(spec()?.style == .mouse && spec()?.threshold == 120 && spec()?.showFeedback == false, "gesture: the demo panel is a mouse gesture at 120 counts with no trail (\(String(describing: spec()?.style)))")
        let all = nodes(host)
        check(all.contains { $0.role == "AXRadioGroup" && $0.label == "Behaves like" }, "gesture: Behaves like is a radio group named for its row (\(all.filter { $0.role == "AXRadioGroup" }.map(\.label)))")
        check(radio(mouseTitle)?.selected == true && radio(ballTitle) != nil && radio(ballTitle)?.selected == false, "gesture: Mouse is the chosen style and Trackball is offered with its words")
        let menu = all.first { $0.label == "Preset" && $0.role == "AXButton" }
        check(menu?.value == GesturePreset.windowNavigation.title, "gesture: the Preset menu is named Preset and says Window navigation (\(menu?.value ?? "missing"))")
        let speed = all.first { $0.role == "AXSlider" && $0.label == "Speed" }
        check(speed != nil && (speed!.value + " " + speed!.valueDescription).contains("Medium (120 counts)"), "gesture: the Speed slider is named and says Medium (120 counts) (\(speed.map { $0.value + "|" + $0.valueDescription } ?? "missing"))")
        check(all.filter { $0.role == "AXSlider" && $0.label == "Distance for a swipe" }.isEmpty, "gesture: a mouse gesture shows Speed, not the trackball's distance")
        labelsHoldVisibleWords(all, what: "gesture", minimum: 1, check: check)

        // One full turn of Tab: each of the three once, every stop named.
        _ = tab(until: { $0 == "Back to Your devices" }, window, host)
        var turn: [String] = []
        for _ in 0..<160 { tab(window); settle(host, 1, 0.05); let f = focused(host); if f == "Back to Your devices" { break }; turn.append(f) }
        // The radio group's focus is on its native stand-in, which the walk cannot name, so its one stop reads "-" (as on the Effects page); the proof that
        // it is the group is below: Down there chooses the next style.
        check(turn.filter { $0 == "-" }.count == 1, "gesture: Behaves like is one Tab stop, the radio group (\(turn.filter { $0 == "-" }.count) unnamed stops)")
        check(turn.filter { $0 == "Preset" }.count == 1, "gesture: the Preset menu is one Tab stop (\(turn.filter { $0 == "Preset" }.count))")
        check(turn.filter { $0 == "Speed" }.count == 1, "gesture: Speed is one Tab stop, the slider (its words are not a second one) (\(turn.filter { $0 == "Speed" }.count))")
        check(turn.filter { $0 != "-" }.allSatisfy { !$0.isEmpty }, "gesture: every other Tab stop has a name (\(turn.count) stops)")

        // Right on the slider is faster: a shorter swipe, and the words follow.
        guard tab(until: { $0 == "Speed" }, window, host) else { check(false, "gesture: Tab lands on Speed"); return }
        arrow(window, NSRightArrowFunctionKey, 124); settle(host, 4)
        check(spec()?.threshold == 110, "gesture: Right on Speed is one step faster, 110 counts (\(spec()?.threshold ?? 0))")
        check(node("AXSlider", "Speed").map { ($0.value + " " + $0.valueDescription).contains("Medium (110 counts)") } == true, "gesture: and the slider says so (\(node("AXSlider", "Speed").map { $0.value + "|" + $0.valueDescription } ?? "missing"))")
        arrow(window, NSLeftArrowFunctionKey, 123); settle(host, 4)
        check(spec()?.threshold == 120, "gesture: Left puts it back to 120 (\(spec()?.threshold ?? 0))")

        // Editing a direction makes the preset Custom, and keeps the edit.
        var edited = store.config.row(for: panel, in: store.scope)
        edited.gesture.actions["up"] = ButtonRow(actionID: "copy")
        store.config.setRow(edited, for: panel, in: store.scope); settle(host, 6)
        check(node("AXButton", "Preset")?.value == GesturePreset.custom.title, "gesture: editing Swipe Up makes the Preset read Custom (\(node("AXButton", "Preset")?.value ?? "missing"))")
        check(store.config.row(for: panel, in: store.scope).gesture.row("up").actionID == "copy", "gesture: and the edit is kept")
        let edit = store.config.row(for: panel, in: store.scope).gesture.actions.mapValues(\.actionID)

        // Choosing Trackball with a press: only the style changes.
        if let ball = radio(ballTitle) { _ = MaterialAccessibilityCheck.performPress(ball); settle(host, 6) }
        check(spec()?.style == .ball, "gesture: choosing Trackball stores the ball style (\(String(describing: spec()?.style)))")
        check(store.config.row(for: panel, in: store.scope).gesture.actions.mapValues(\.actionID) == edit, "gesture: and the five actions are kept")
        check(spec()?.threshold == 120 && spec()?.freezePointer == true && spec()?.showFeedback == false, "gesture: and so is everything else")
        check(node("AXSlider", "Distance for a swipe") != nil && node("AXSlider", "Speed") == nil && node("AXButton", "Preset") == nil,
              "gesture: the trackball's editor has its distance slider and no Preset or Speed")
        check(radio(ballTitle)?.selected == true, "gesture: Trackball now reads as chosen")
        check(originalActions.count == 5, "gesture: the demo started with all five actions")

        // The keys choose within the group, and the rows under it come and go while the group itself stays where it is. (Whether SwiftUI keeps its focus
        // proxy after an arrow key is the radio group's own behaviour and is the same on the Effects page, so it is not asserted here.)
        _ = tab(until: { $0 == "Back to Your devices" }, window, host)
        guard tab(until: { $0 == "-" }, window, host, limit: 40) else { check(false, "gesture: Tab lands on the Behaves like group"); return }
        arrow(window, NSUpArrowFunctionKey, 126); settle(host, 6)
        check(spec()?.style == .mouse, "gesture: Up in the Behaves like group chooses Mouse, which proves the unnamed stop is the group (\(String(describing: spec()?.style)))")
        check(nodes(host).contains { $0.role == "AXRadioGroup" && $0.label == "Behaves like" }, "gesture: the group is still there and still named")
        check(node("AXButton", "Preset") != nil && node("AXSlider", "Speed") != nil, "gesture: the Preset and Speed items are back for a mouse")
        check(store.config.row(for: panel, in: store.scope).gesture.actions.mapValues(\.actionID) == edit, "gesture: and the actions are still the edited five")
        _ = tab(until: { $0 == "Back to Your devices" }, window, host)
        guard tab(until: { $0 == "-" }, window, host, limit: 40) else { check(false, "gesture: Tab lands on the Behaves like group again"); return }
        arrow(window, NSDownArrowFunctionKey, 125); settle(host, 6)
        check(spec()?.style == .ball, "gesture: Down chooses Trackball again (\(String(describing: spec()?.style)))")
    }
}

/// The shortcut editor's state, for the check below.
private final class ShortcutBox: ObservableObject {
    @Published var keyCode: Int?
    @Published var modifiers: [String]
    init(keyCode: Int?, modifiers: [String]) { self.keyCode = keyCode; self.modifiers = modifiers }
}

private struct ShortcutHarness: View {
    @ObservedObject var box: ShortcutBox
    var body: some View {
        VStack(alignment: .leading) { ShortcutRecorder(keyCode: $box.keyCode, modifiers: $box.modifiers, material: true) }.padding(24)
    }
}

extension DevicesAccessibilityCheck {
    // MARK: The shortcut editor (four modifiers and Hyper)

    /// The shortcut editor the Buttons page's detail shows for "Keyboard shortcut": the recording button, Clear, four modifier chips (Control, Option, Shift,
    /// Command) and Hyper. Each chip is one Tab stop named for its modifier and says whether it is on; Space on a chip changes the stored modifiers (kept in
    /// the stored order); Hyper sets all four or clears them and is on only while all four are; and recording with all four modifiers held stores all four with
    /// the key, Esc cancels, and a modifier-only press is ignored. Recording is run on the local key monitor (`ShortcutCapture.tapAllowed = false`): the
    /// check never makes a real event tap, which would swallow real key presses while it ran. Nothing is saved.
    fileprivate static func shortcut(check: (Bool, String) -> Void) {
        let box = ShortcutBox(keyCode: 15, modifiers: ["command"])
        // While a picture or a check is drawing, a menu button registers its entries (so a check can choose from it without opening a system menu).
        let wasActive = PresentingPictures.active
        PresentingPictures.active = true
        defer { PresentingPictures.active = wasActive; PresentingPictures.menus = [:] }
        let (window, host) = window(AnyView(ShortcutHarness(box: box)), width: 640, height: 260)
        defer { window.contentView = nil; window.close() }
        let chipNames = ["Control", "Option", "Shift", "Command", "Hyper"]
        func chip(_ name: String) -> MaterialAccessibilityCheck.Node? { nodes(host).first { $0.role == "AXCheckBox" && $0.label == name } }
        func on() -> [String] { chipNames.filter { chip($0)?.value == "on" } }
        func press(_ name: String) { _ = tab(until: { $0 == name }, window, host, limit: 20); key(window, " ", 49); settle(host, 4) }

        let all = nodes(host)
        check(chipNames.allSatisfy { name in all.contains { $0.role == "AXCheckBox" && $0.label == name && ($0.value == "on" || $0.value == "off") } }, "shortcut: Control, Option, Shift, Command and Hyper are each a named toggle that says on or off")
        check(on() == ["Command"], "shortcut: only Command reads as on for \u{2318}R (\(on()))")
        check(all.contains { $0.role == "AXButton" && $0.label == "Shortcut, ⌘R" } && all.contains { $0.role == "AXButton" && $0.label == "Clear Shortcut" },
              "shortcut: the recording button says the shortcut and Clear is named")
        labelsHoldVisibleWords(all, what: "shortcut", minimum: 3, check: check)
        check(all.contains { $0.role == "AXButton" && $0.label == "Key, R" }, "shortcut: the Key menu is a button named Key, R, after the key it shows")

        var turn: [String] = []
        for _ in 0..<30 { tab(window); settle(host, 1, 0.05); let f = focused(host); if turn.contains(f) && f == turn.first { break }; turn.append(f) }
        for name in chipNames + ["Clear Shortcut", "Key, R"] { check(turn.filter { $0 == name }.count == 1, "shortcut: \(name) is one Tab stop (\(turn.filter { $0 == name }.count))") }
        check(!turn.contains("-"), "shortcut: every Tab stop has a name (\(turn))")

        press("Control")
        check(box.modifiers == ["control", "command"] && on() == ["Control", "Command"], "shortcut: Space on Control adds it, in the stored order (\(box.modifiers), on: \(on()))")
        press("Shift"); press("Option")
        check(box.modifiers == ShortcutModifiers.hyper && on() == chipNames, "shortcut: with all four on, Hyper reads as on too (\(box.modifiers), on: \(on()))")
        press("Shift")
        check(box.modifiers == ["control", "option", "command"] && !on().contains("Hyper"), "shortcut: Space on Shift takes it off and Hyper goes off (\(box.modifiers))")
        press("Hyper")
        check(box.modifiers == ShortcutModifiers.hyper && box.keyCode == 15, "shortcut: Space on Hyper sets all four and keeps the key (\(box.modifiers))")
        press("Hyper")
        check(box.modifiers.isEmpty && box.keyCode == 15 && on().isEmpty, "shortcut: Space on Hyper again clears all four (\(box.modifiers))")

        // The Key menu sets the key alone: every group is offered, the key now set is ticked, and choosing F1 leaves the modifiers as they were.
        press("Command")
        if let menu = PresentingPictures.menus["Key, R"] {
            let ids = menu.entries().flattenedIDs()
            check(ids.count == KeyPickerGroups.allKeyCodes.count && ids.contains("15") && ids.contains("122") && ids.contains("80"), "shortcut: the Key menu offers every key by group (\(ids.count))")
            check(ShortcutKeyMenu.entries(current: 15).count == KeyPickerGroups.groups.count, "shortcut: and a submenu for each group")
            let ticked = ShortcutKeyMenu.entries(current: 15).flatMap { entry -> [ActionMenuEntry] in if case .submenu(_, let inner, _) = entry { return inner } else { return [] } }
                .compactMap { entry -> String? in if case .item(let id, _, true, _, _) = entry { return id } else { return nil } }
            check(ticked == ["15"], "shortcut: only the key now set is ticked (\(ticked))")
            let before = box.modifiers
            menu.choose("122"); settle(host, 4)
            check(box.keyCode == 122 && box.modifiers == before, "shortcut: choosing F1 sets the key and leaves the modifiers (\(String(describing: box.keyCode)), \(box.modifiers))")
            check(nodes(host).contains { $0.role == "AXButton" && $0.label == "Key, F1" } && nodes(host).contains { $0.role == "AXButton" && $0.label == "Shortcut, ⌘F1" },
                  "shortcut: and the menu's name and the summary both read F1")
            menu.choose("15"); settle(host, 4)
        } else { check(false, "shortcut: the Key menu registered itself") }
        box.modifiers = []; settle(host, 3)

        // Recording on the key monitor: the key and all four modifiers held, Esc, and a press of only a modifier.
        ShortcutCapture.tapAllowed = false
        defer { ShortcutCapture.tapAllowed = true }
        func send(_ code: UInt16, _ flags: NSEvent.ModifierFlags, type: NSEvent.EventType = .keyDown) {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) { NSApp.sendEvent(e) }
            settle(host, 3, 0.05)
        }
        func record() -> Bool {
            guard let button = nodes(host).first(where: { $0.role == "AXButton" && $0.label.hasPrefix("Shortcut, ") }) else { return false }
            _ = MaterialAccessibilityCheck.performPress(button); settle(host, 4)
            return nodes(host).contains { $0.role == "AXButton" && $0.label == "Shortcut, press a key combination" }
        }
        check(record(), "shortcut: pressing the recording button starts recording and says so")
        send(55, [.command, .option, .control, .shift], type: .flagsChanged)
        check(nodes(host).contains { $0.label == "Shortcut, press a key combination" } && box.modifiers.isEmpty, "shortcut: a press of only a modifier is ignored and recording goes on")
        send(15, [.command, .option, .control, .shift])
        check(box.keyCode == 15 && box.modifiers == ShortcutModifiers.hyper, "shortcut: recording with Command, Option, Control and Shift held stores all four (\(box.modifiers))")
        check(nodes(host).contains { $0.role == "AXButton" && $0.label == "Shortcut, ⌃⌥⇧⌘R" }, "shortcut: and the button shows all four symbols")
        box.keyCode = 15; box.modifiers = ["command"]; settle(host, 3)
        check(record(), "shortcut: recording starts again")
        send(53, [])
        check(box.keyCode == 15 && box.modifiers == ["command"] && nodes(host).contains { $0.label == "Shortcut, ⌘R" }, "shortcut: Esc cancels and leaves the shortcut as it was (\(box.modifiers))")
    }
}

/// The demo mouse's kind, for the checks.
private enum ShellScreenPending {
    static var kind: DeviceKind { MaterialSnapshot.ShellScreen.pendingMouse.kind }
}
