import AppKit
import RemapperCore
import SwiftUI

/// A check, run in process and offscreen, of what the Material buttons really tell VoiceOver and whether the press action works:
/// `TrackballRemapper --material-a11y-check` (handled at the top of main.swift, before anything else runs). It draws one of each control in
/// a window that is never shown, reads the accessibility tree with AppKit's own accessibility API (the same tree VoiceOver walks), and
/// checks the role, label, value, enabled state and that `accessibilityPerformPress()` runs the action exactly once. It prints what it
/// found and exits 0 when every check holds, 1 otherwise.
///
/// The same isolation rules as `MaterialSnapshot`: no engine, no event tap, no config, no UserDefaults writes, no log file, no window on
/// screen, and the process exits when done. It reads the tree in process, so it needs no accessibility permission and talks to nothing else.
/// A borderless window that can take keyboard focus (a plain borderless window cannot), for counting Tab stops.
final class KeyCapableWindow: NSWindow { override var canBecomeKey: Bool { true } }

@MainActor
enum MaterialAccessibilityCheck {
    final class Counts: ObservableObject {
        @Published var plain = 0
        @Published var native = 0
        @Published var disabled = 0
        @Published var icon = 0
        @Published var fab = 0
        @Published var destructive = 0
        @Published var boldOn = true
        @Published var italicOn = false
        @Published var single: Set<Int> = [1]
        @Published var multi: Set<Int> = [0]
        // Selection, input, list and progress components (Task 7).
        @Published var switchOn = true
        @Published var lockedSwitchOn = false
        @Published var check = MaterialCheckState.off
        @Published var mixed = MaterialCheckState.mixed
        @Published var radio: Int? = 1
        @Published var slider = 40.0
        @Published var lockedSlider = 40.0
        @Published var stepper = 3.0
        @Published var text = "pi5"
        @Published var assist = 0
        @Published var filterOn = true
        @Published var inputPressed = 0
        @Published var inputRemoved = 0
        @Published var suggestion = 0
        @Published var row = 0
        @Published var selectedRow = 0
    }

    private struct Root: View {
        @ObservedObject var c: Counts
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Button("Native control") { c.native += 1 }
                MaterialButton(title: "Save changes", systemImage: "square.and.arrow.down", style: .filled) { c.plain += 1 }
                MaterialButton(title: "Discard", style: .tonal) { c.disabled += 1 }.disabled(true)
                MaterialButton(title: "Delete all", systemImage: "trash", style: .text, isDestructive: true) { c.destructive += 1 }
                MaterialToggleButton(isOn: Binding(get: { c.boldOn }, set: { c.boldOn = $0 }), title: "Bold", systemImage: "bold")
                MaterialToggleButton(isOn: Binding(get: { c.italicOn }, set: { c.italicOn = $0 }), title: "Italic", systemImage: "italic")
                MaterialIconButton(systemImage: "gearshape", label: "Settings") { c.icon += 1 }
                MaterialFAB(systemImage: "plus", label: "New workspace") { c.fab += 1 }
                MaterialButtonGroup(label: "Range", items: [.init(id: 0, title: "Day"), .init(id: 1, title: "Week"), .init(id: 2, title: "Month", isEnabled: false)],
                                    selection: Binding(get: { c.single }, set: { c.single = $0 }), mode: .single)
                MaterialButtonGroup(label: "Days", items: [.init(id: 0, title: "Mon"), .init(id: 1, title: "Tue")],
                                    selection: Binding(get: { c.multi }, set: { c.multi = $0 }), mode: .multiple)
                Group {
                    MaterialSwitch(isOn: Binding(get: { c.switchOn }, set: { c.switchOn = $0 }), label: "Sync over Wi-Fi")
                    MaterialSwitch(isOn: Binding(get: { c.lockedSwitchOn }, set: { c.lockedSwitchOn = $0 }), label: "Locked switch").disabled(true)
                    MaterialCheckbox(state: Binding(get: { c.check }, set: { c.check = $0 }), label: "Launch at login")
                    MaterialCheckbox(state: Binding(get: { c.mixed }, set: { c.mixed = $0 }), label: "Select all")
                    MaterialRadioGroup(label: "Pointer speed", items: [.init(id: 0, title: "Slow"), .init(id: 1, title: "Medium"), .init(id: 2, title: "Fast"),
                                                                       .init(id: 3, title: "Turbo", isEnabled: false)],
                                       selection: Binding(get: { c.radio }, set: { c.radio = $0 }))
                    MaterialSlider(value: Binding(get: { c.slider }, set: { c.slider = $0 }), in: 0...100, step: 5, label: "Volume", valueLabel: { "\(Int($0)) percent" })
                        .frame(width: 240)
                    MaterialSlider(value: Binding(get: { c.lockedSlider }, set: { c.lockedSlider = $0 }), in: 0...100, step: 5, label: "Locked volume").frame(width: 240).disabled(true)
                    MaterialStepper(value: Binding(get: { c.stepper }, set: { c.stepper = $0 }), in: 0...10, label: "Copies")
                    HStack {
                        MaterialChip(kind: .assist, label: "Open settings", action: { c.assist += 1 })
                        MaterialChip(kind: .filter, label: "Only favourites", isSelected: c.filterOn, action: { c.filterOn.toggle() })
                        MaterialChip(kind: .input, label: "Pi 5 tag", onRemove: { c.inputRemoved += 1 }, action: { c.inputPressed += 1 })
                        MaterialChip(kind: .suggestion, label: "Try Keep Awake", action: { c.suggestion += 1 })
                    }
                    MaterialTextField(text: Binding(get: { c.text }, set: { c.text = $0 }), label: "Hostname", supporting: "Letters and digits", error: "Cannot be empty")
                        .frame(width: 240)
                    MaterialListSection(title: "Features") {
                        MaterialListItem(headline: "Keep Awake row", supporting: "Stops sleeping", action: { c.row += 1 })
                        MaterialListItem(headline: "Mirror row", isSelected: c.selectedRow == 1, action: { c.selectedRow = 1 })
                    }
                    MaterialLinearProgress(value: 0.42, label: "Upload").frame(width: 240)
                    MaterialCircularProgress(value: nil, label: "Syncing")
                    MaterialLoadingIndicator(label: "Loading profile")
                }
            }
            .padding(20)
        }
    }

    /// What one accessibility element says.
    struct Node {
        let element: NSObject
        let role: String, subrole: String, label: String, value: String, valueDescription: String, help: String, enabled: Bool, selected: Bool
    }

    // SwiftUI's accessibility nodes are plain NSObjects that answer the NSAccessibility selectors at run time without declaring the
    // Swift protocol, so they are asked through the Objective-C runtime: object results with `perform`, BOOL results through the method's
    // implementation (calling `perform` for a BOOL would read garbage).
    static func object(_ o: NSObject, _ name: String) -> AnyObject? {
        let sel = NSSelectorFromString(name)
        guard o.responds(to: sel) else { return nil }
        return o.perform(sel)?.takeUnretainedValue()
    }

    static func flag(_ o: NSObject, _ name: String) -> Bool {
        let sel = NSSelectorFromString(name)
        guard o.responds(to: sel) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(o.method(for: sel), to: Getter.self)(o, sel)
    }

    static func describe(_ element: NSObject) -> Node {
        Node(element: element,
             role: (object(element, "accessibilityRole") as? String) ?? "-",
             subrole: (object(element, "accessibilitySubrole") as? String) ?? "-",
             label: (object(element, "accessibilityLabel") as? String) ?? "-",
             value: object(element, "accessibilityValue").map { "\($0)" } ?? "-",
             valueDescription: (object(element, "accessibilityValueDescription") as? String) ?? "-",
             help: (object(element, "accessibilityHelp") as? String) ?? "-",
             enabled: flag(element, "isAccessibilityEnabled"),
             selected: flag(element, "isAccessibilitySelected"))
    }

    static func children(_ e: NSObject) -> [NSObject] {
        ((object(e, "accessibilityChildren") as? [Any]) ?? []).compactMap { $0 as? NSObject }
    }

    /// Every element under `root`, depth first, to a depth of 10 and at most 400 elements (so a surprise cannot make it loop).
    static func walk(_ root: NSObject, limit: Int = 400) -> [Node] {
        var out: [Node] = []
        var seen = 0
        func visit(_ e: NSObject, _ depth: Int) {
            guard depth <= 10, seen < limit else { return }
            seen += 1
            for child in children(e) {
                out.append(describe(child))
                visit(child, depth + 1)
            }
        }
        visit(root, 0)
        return out
    }

    static func performPress(_ n: Node) -> Bool { flag(n.element, "accessibilityPerformPress") }

    /// How many Tab stops a view has: the key view loop is walked with `selectNextKeyView` (the call Tab makes) until it comes back to
    /// where it started, counting distinct focus targets. Offscreen the window is not key, but SwiftUI still moves its focus proxy.
    static func tabStops<V: View>(_ view: V) -> Int {
        let host = NSHostingView(rootView: view.padding(20).perchWindowRoot(scheme: MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 200)
        let window = KeyCapableWindow(contentRect: NSRect(x: -20000, y: -20000, width: 420, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        for _ in 0..<5 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
        var seen: [ObjectIdentifier] = []
        for _ in 0..<30 {
            window.selectNextKeyView(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            guard let responder = window.firstResponder, responder !== window, responder !== host else { continue }
            let id = ObjectIdentifier(responder)
            if seen.contains(id) { break }
            seen.append(id)
        }
        window.contentView = nil
        window.close()
        return seen.count
    }

    /// Redraws its content when the counts change (a view built from a binding to a plain object does not), as a real window's state would.
    struct Live<V: View>: View {
        @ObservedObject var c: Counts
        let content: (Counts) -> V
        var body: some View { content(c) }
    }

    private static func performIncrement(_ n: Node) -> Bool { flag(n.element, "accessibilityPerformIncrement") }
    private static func performDecrement(_ n: Node) -> Bool { flag(n.element, "accessibilityPerformDecrement") }


    // MARK: Selection, input, list and progress components

    /// Role, label, value, enabled state and the press or adjust action of every Task 7 component, read from the accessibility tree.
    private static func inputChecks(host: NSView, counts c: Counts, nodes: () -> [Node], settle: () -> Void, check: (Bool, String) -> Void) {
        func node(_ label: String, role: String? = nil) -> Node? { nodes().first { $0.label == label && (role == nil || $0.role == role) } }
        func one(_ label: String) { check(nodes().filter { $0.label == label }.count == 1, "exactly one element is labelled \"\(label)\"") }
        let on = ["1", "on", "On"], off = ["0", "off", "Off"]

        say("switch, checkbox and radio group:")
        for l in ["Sync over Wi-Fi", "Locked switch", "Launch at login", "Select all", "Pointer speed", "Slow", "Medium", "Fast", "Turbo"] { one(l) }
        check(node("Sync over Wi-Fi")?.role == NSAccessibility.Role.checkBox.rawValue, "switch role is a native toggle (\(node("Sync over Wi-Fi")?.role ?? "-") / \(node("Sync over Wi-Fi")?.subrole ?? "-"))")
        check(on.contains(node("Sync over Wi-Fi")?.value ?? ""), "switch (on) says on (\(node("Sync over Wi-Fi")?.value ?? "-"))")
        check(node("Sync over Wi-Fi")?.enabled == true && node("Locked switch")?.enabled == false, "an enabled switch is enabled, a disabled one is not")
        if let n = node("Sync over Wi-Fi") { _ = performPress(n); settle(); check(c.switchOn == false, "press switch: model is now \(c.switchOn) (wanted false)") }
        check(off.contains(node("Sync over Wi-Fi")?.value ?? "x"), "switch now says off (\(node("Sync over Wi-Fi")?.value ?? "-"))")
        if let n = node("Locked switch") { _ = performPress(n); settle(); check(c.lockedSwitchOn == false, "press disabled switch: unchanged") }
        check(off.contains(node("Launch at login")?.value ?? "x") && node("Launch at login")?.role == NSAccessibility.Role.checkBox.rawValue, "checkbox (off) is a check box that says off")
        check(node("Select all")?.valueDescription == "mixed", "mixed checkbox says mixed (\(node("Select all")?.valueDescription ?? "-"))")
        if let n = node("Launch at login") { _ = performPress(n); settle(); check(c.check == .on, "press checkbox: off becomes on (\(c.check))") }
        if let n = node("Select all") { _ = performPress(n); settle(); check(c.mixed == .on, "press mixed checkbox: mixed becomes on (\(c.mixed))") }
        check(nodes().contains { $0.role == NSAccessibility.Role.radioGroup.rawValue && $0.label.contains("Pointer speed") }, "the radio group is a labelled radio group")
        check(["Slow", "Medium", "Fast", "Turbo"].allSatisfy { node($0)?.role == NSAccessibility.Role.radioButton.rawValue }, "every radio member is a radio button")
        check(node("Medium")?.selected == true && node("Slow")?.selected == false, "\"Medium\" is the selected radio, \"Slow\" is not")
        check(node("Turbo")?.enabled == false && node("Fast")?.enabled == true, "the disabled radio member is not enabled")
        if let n = node("Fast") { _ = performPress(n); settle(); check(c.radio == 2, "press \"Fast\": selection is now \(String(describing: c.radio)) (wanted 2)") }
        check(node("Fast")?.selected == true && node("Medium")?.selected == false, "\"Fast\" now reports selected, \"Medium\" does not")
        if let n = node("Turbo") { _ = performPress(n); settle(); check(c.radio == 2, "press the disabled \"Turbo\": selection unchanged") }

        say("slider and stepper (adjustable):")
        for l in ["Volume", "Locked volume", "Copies"] { one(l) }
        check(node("Volume")?.role == NSAccessibility.Role.slider.rawValue, "slider role is a slider")
        check(node("Volume")?.valueDescription == "40 percent", "slider says its valueLabel text (\(node("Volume")?.valueDescription ?? "-"))")
        check(node("Volume")?.enabled == true && node("Locked volume")?.enabled == false, "an enabled slider is enabled, a disabled one is not")
        if let n = node("Volume") {
            let fired = performIncrement(n); settle()
            check(c.slider == 45, "increment: performIncrement returned \(fired), value is \(c.slider) (wanted 45, one step)")
            if let again = node("Volume") { _ = performDecrement(again); _ = performDecrement(again); settle() }
            check(c.slider == 35, "decrement twice: value is \(c.slider) (wanted 35)")
        }
        if let n = node("Locked volume") { _ = performIncrement(n); settle(); check(c.lockedSlider == 40, "increment on the disabled slider: unchanged") }
        check(node("Copies")?.role == NSAccessibility.Role.incrementor.rawValue, "stepper role is an incrementor (\(node("Copies")?.role ?? "-"))")
        if let n = node("Copies") {
            _ = performIncrement(n); settle()
            check(c.stepper == 4, "stepper increment: value is \(c.stepper) (wanted 4)")
            if let again = node("Copies") { _ = performDecrement(again); _ = performDecrement(again); settle() }
            check(c.stepper == 2, "stepper decrement twice: value is \(c.stepper) (wanted 2)")
        }

        say("chips, text field, list and progress:")
        for l in ["Open settings", "Only favourites", "Pi 5 tag", "Try Keep Awake", "Hostname", "Keep Awake row", "Mirror row", "Upload", "Syncing", "Loading profile"] { one(l) }
        for l in ["Open settings", "Pi 5 tag", "Try Keep Awake", "Keep Awake row", "Mirror row"] {
            check(node(l)?.role == NSAccessibility.Role.button.rawValue, "\"\(l)\" is a button")
        }
        check(node("Only favourites")?.role == NSAccessibility.Role.checkBox.rawValue && on.contains(node("Only favourites")?.value ?? ""), "the filter chip is a toggle that says on")
        if let n = node("Open settings") { _ = performPress(n); settle(); check(c.assist == 1, "press assist chip: ran once (\(c.assist))") }
        if let n = node("Try Keep Awake") { _ = performPress(n); settle(); check(c.suggestion == 1, "press suggestion chip: ran once (\(c.suggestion))") }
        if let n = node("Pi 5 tag") { _ = performPress(n); settle(); check(c.inputPressed == 1, "press input chip: ran once (\(c.inputPressed))") }
        if let n = node("Only favourites") { _ = performPress(n); settle(); check(c.filterOn == false, "press filter chip: now off (\(c.filterOn))") }
        check(on.contains(node("Only favourites")?.value ?? "x") == false, "the filter chip now says off")
        if let n = node("Pi 5 tag") {
            let actions = (object(n.element, "accessibilityCustomActions") as? [NSAccessibilityCustomAction]) ?? []
            check(actions.contains { $0.name == "Remove" }, "the input chip offers a \"Remove\" action (\(actions.map(\.name)))")
            _ = actions.first { $0.name == "Remove" }?.handler?(); settle()
            check(c.inputRemoved == 1, "the \"Remove\" action ran the remove closure once (\(c.inputRemoved))")
        }
        check(node("Hostname")?.role == NSAccessibility.Role.textField.rawValue && node("Hostname")?.value == "pi5", "text field is a text field with its text as value")
        check(node("Hostname")?.help == "Cannot be empty", "text field hint is the error (\(node("Hostname")?.help ?? "-"))")
        check(node("Hostname")?.enabled == true, "text field is enabled")
        if let n = node("Keep Awake row") { _ = performPress(n); settle(); check(c.row == 1, "press list item: ran once (\(c.row))"); check(n.value == "Stops sleeping", "list item value is its supporting text (\(n.value))") }
        if let n = node("Mirror row") { _ = performPress(n); settle(); check(c.selectedRow == 1, "press the second list item: selected (\(c.selectedRow))") }
        check(node("Mirror row")?.selected == true && node("Keep Awake row")?.selected == false, "the chosen list item reports selected")
        check(nodes().contains { $0.role == "AXHeading" && $0.label == "Features" }, "the section title is a heading")
        check(node("Upload")?.role == NSAccessibility.Role.progressIndicator.rawValue && node("Upload")?.valueDescription == "42 percent", "linear progress says \"42 percent\" (\(node("Upload")?.valueDescription ?? "-"))")
        check(node("Syncing")?.valueDescription == "in progress" && node("Loading profile")?.valueDescription == "in progress", "indeterminate progress says \"in progress\"")
    }

    /// Reduce Motion: draws each indeterminate indicator live (its real clock, not a fixed time) with Reduce Motion forced on, and again after
    /// 0.8 seconds (half a pulse), and checks the picture changed (the fade runs) while a determinate indicator's did not. Also that with Reduce Motion
    /// off the indicators move.
    private static func motionChecks(check: (Bool, String) -> Void) {
        say("Reduce Motion (live pictures of each indicator, 0.8 seconds apart):")
        func picture<V: View>(_ view: V, wait: TimeInterval) -> (Data, Data)? {
            let host = NSHostingView(rootView: view.padding(10).perchWindowRoot(scheme: MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)))
            host.frame = NSRect(x: 0, y: 0, width: 120, height: 80)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            func shot() -> Data? {
                host.layoutSubtreeIfNeeded()
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
                host.cacheDisplay(in: host.bounds, to: rep)
                return rep.representation(using: .png, properties: [:])
            }
            for _ in 0..<3 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            let a = shot()
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            let b = shot()
            window.contentView = nil
            window.close()
            if let a, let b { return (a, b) }
            return nil
        }
        func changes<V: View>(_ name: String, _ view: V, expect: Bool, why: String) {
            guard let (a, b) = picture(view, wait: 0.8) else { check(false, "\(name): could not draw"); return }
            check((a != b) == expect, "\(name): \(why) (picture \(a != b ? "changed" : "did not change"))")
        }
        changes("linear, no value, Reduce Motion", MaterialLinearProgress(value: nil, forcedReduceMotion: true).frame(width: 100), expect: true, why: "pulses")
        changes("linear wavy, no value, Reduce Motion", MaterialLinearProgress(value: nil, wavy: true, forcedReduceMotion: true).frame(width: 100), expect: true, why: "pulses")
        changes("circular, no value, Reduce Motion", MaterialCircularProgress(value: nil, forcedReduceMotion: true), expect: true, why: "pulses")
        changes("loading indicator, Reduce Motion", MaterialLoadingIndicator(forcedReduceMotion: true), expect: true, why: "pulses")
        changes("linear 40%, Reduce Motion", MaterialLinearProgress(value: 0.4, forcedReduceMotion: true).frame(width: 100), expect: false, why: "does not move")
        changes("linear 40% wavy, Reduce Motion", MaterialLinearProgress(value: 0.4, wavy: true, forcedReduceMotion: true).frame(width: 100), expect: false, why: "wave is still")
        changes("linear, no value, motion allowed", MaterialLinearProgress(value: nil, forcedReduceMotion: false).frame(width: 100), expect: true, why: "moves")
        changes("loading indicator, motion allowed", MaterialLoadingIndicator(forcedReduceMotion: false), expect: true, why: "morphs")
    }

    /// Sends real key events to the focused control in a key window and reads the model back: Space and Return toggle, arrow keys adjust.
    private static func keyboardChecks(check: (Bool, String) -> Void) {
        say("keyboard (real key events sent to the focused control in a key window):")
        func key(_ window: NSWindow, _ chars: String, _ code: UInt16, function: Bool = false) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: function ? [.function, .numericPad] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                    window.sendEvent(e)
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            }
        }
        func arrow(_ f: Int) -> String { String(UnicodeScalar(UInt32(f))!) }
        let up = arrow(NSUpArrowFunctionKey), down = arrow(NSDownArrowFunctionKey), left = arrow(NSLeftArrowFunctionKey), right = arrow(NSRightArrowFunctionKey)
        func withFocus<V: View>(_ view: V, _ body: (NSWindow) -> Void) {
            let host = NSHostingView(rootView: view.padding(20).perchWindowRoot(scheme: MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)))
            host.frame = NSRect(x: 0, y: 0, width: 420, height: 240)
            let window = KeyCapableWindow(contentRect: NSRect(x: -20000, y: -20000, width: 420, height: 240), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            for _ in 0..<5 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
            window.selectNextKeyView(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.12))
            body(window)
            window.contentView = nil
            window.close()
        }
        let box = Counts()
        box.slider = 50; box.stepper = 5; box.radio = 0
        withFocus(Live(c: box) { box in MaterialSwitch(isOn: Binding(get: { box.boldOn }, set: { box.boldOn = $0 }), label: "Switch") }) { w in
            let start = box.boldOn
            key(w, " ", 49); check(box.boldOn != start, "Space toggles a switch (\(start) to \(box.boldOn))")
            let mid = box.boldOn
            key(w, "\r", 36); check(box.boldOn != mid, "Return toggles a switch (\(mid) to \(box.boldOn))")
        }
        withFocus(Live(c: box) { box in MaterialCheckbox(state: Binding(get: { box.check }, set: { box.check = $0 }), label: "Box") }) { w in
            key(w, " ", 49); check(box.check == .on, "Space checks a checkbox (\(box.check))")
            key(w, "\r", 36); check(box.check == .off, "Return unchecks it (\(box.check))")
        }
        withFocus(Live(c: box) { box in MaterialSlider(value: Binding(get: { box.slider }, set: { box.slider = $0 }), in: 0...100, step: 5, label: "Slider").frame(width: 200) }) { w in
            key(w, right, 124, function: true); check(box.slider == 55, "Right arrow steps a slider up (\(box.slider))")
            key(w, up, 126, function: true); check(box.slider == 60, "Up arrow steps it up (\(box.slider))")
            key(w, left, 123, function: true); check(box.slider == 55, "Left arrow steps it down (\(box.slider))")
            key(w, down, 125, function: true); check(box.slider == 50, "Down arrow steps it down (\(box.slider))")
            key(w, arrow(NSPageUpFunctionKey), 116, function: true); check(box.slider == 100, "Page Up moves ten steps (\(box.slider))")
            key(w, arrow(NSHomeFunctionKey), 115, function: true); check(box.slider == 0, "Home goes to the minimum (\(box.slider))")
            key(w, arrow(NSEndFunctionKey), 119, function: true); check(box.slider == 100, "End goes to the maximum (\(box.slider))")
        }
        withFocus(Live(c: box) { box in MaterialStepper(value: Binding(get: { box.stepper }, set: { box.stepper = $0 }), in: 0...10, label: "Stepper") }) { w in
            key(w, up, 126, function: true); check(box.stepper == 6, "Up arrow increases a stepper (\(box.stepper))")
            key(w, down, 125, function: true); key(w, down, 125, function: true); check(box.stepper == 4, "Down arrow decreases it (\(box.stepper))")
        }
        withFocus(Live(c: box) { box in MaterialRadioGroup(label: "Group", items: [.init(id: 0, title: "A"), .init(id: 1, title: "B"), .init(id: 2, title: "C", isEnabled: false)],
                                     selection: Binding(get: { box.radio }, set: { box.radio = $0 })) }) { w in
            key(w, down, 125, function: true); check(box.radio == 1, "Down arrow selects the next radio (\(String(describing: box.radio)))")
            key(w, down, 125, function: true); check(box.radio == 0, "Down arrow skips the disabled member and wraps (\(String(describing: box.radio)))")
            key(w, up, 126, function: true); check(box.radio == 1, "Up arrow wraps back, skipping the disabled one (\(String(describing: box.radio)))")
        }
        withFocus(MaterialChip(kind: .filter, label: "Chip", isSelected: false, action: { box.assist += 1 })) { w in
            let before = box.assist
            key(w, " ", 49); key(w, "\r", 36)
            check(box.assist == before + 2, "Space and Return each activate a chip (\(box.assist - before) of 2)")
        }
        withFocus(MaterialListItem(headline: "Row", action: { box.row += 1 })) { w in
            let before = box.row
            key(w, " ", 49); key(w, "\r", 36)
            check(box.row == before + 2, "Space and Return each activate a list item (\(box.row - before) of 2)")
        }
    }

    static func say(_ text: String) { print(text); fflush(stdout) }

    static func run(fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        // The Tab stop counts below depend on System Settings > Keyboard > Keyboard navigation (Full Keyboard Access), which this check never changes
        // (the setting cannot be turned on from inside a process). The counts are meant to hold either way; run it with the setting on to prove that.
        say("Full Keyboard Access (Keyboard navigation) as this process sees it: \(NSApp.isFullKeyboardAccessEnabled ? "ON" : "OFF")")

        // SwiftUI builds its accessibility tree only once an assistive client is attached. Asking the app, in process, for the same
        // "manual accessibility" switch Electron and Chromium flip (the app's own AXManualAccessibility and AXEnhancedUserInterface
        // attributes) turns it on for this process only; nothing outside it is contacted.
        NSApp.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXManualAccessibility"))
        NSApp.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        // PERCH_A11Y_ONLY=home runs only Home's block (for working on Home; the full check is still the one to run before a commit).
        if ProcessInfo.processInfo.environment["PERCH_A11Y_ONLY"] == "home" {
            let failures = HomeAccessibilityCheck.run() + HomeAccessibilityCheck.cardsAndSheet()
            say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            return failures == 0 ? 0 : 1
        }
        // PERCH_A11Y_ONLY=devices runs only the device pages' block (Task 13 part 1).
        if ProcessInfo.processInfo.environment["PERCH_A11Y_ONLY"] == "devices" {
            let failures = DevicesAccessibilityCheck.run()
            say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            return failures == 0 ? 0 : 1
        }

        // PERCH_A11Y_ONLY=pointer runs only the pointer pages' block (Task 13 part 2).
        if ProcessInfo.processInfo.environment["PERCH_A11Y_ONLY"] == "pointer" {
            let failures = PointerAccessibilityCheck.run()
            say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            return failures == 0 ? 0 : 1
        }

        // PERCH_A11Y_ONLY=system runs only the firmware, health and history pages' block (Task 13 part 3).
        if ProcessInfo.processInfo.environment["PERCH_A11Y_ONLY"] == "system" {
            let failures = SystemPagesAccessibilityCheck.run()
            say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            return failures == 0 ? 0 : 1
        }

        // PERCH_A11Y_ONLY=keyboard runs only the keyboard pages' block (Task 15a).
        if ProcessInfo.processInfo.environment["PERCH_A11Y_ONLY"] == "keyboard" {
            let failures = KeyboardAccessibilityCheck.run()
            say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            return failures == 0 ? 0 : 1
        }

        // PERCH_A11Y_ONLY=presenting runs only the presenting, workspaces and audio pages' block (Task 14).
        if ProcessInfo.processInfo.environment["PERCH_A11Y_ONLY"] == "presenting" {
            let failures = PresentingAccessibilityCheck.run()
            say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            return failures == 0 ? 0 : 1
        }

        // PERCH_A11Y_ONLY=automation runs only the app's own pages' block (Task 15b: Automation, Backup & Sync, Perch Settings, Macros, Typing Test, Welcome).
        if ProcessInfo.processInfo.environment["PERCH_A11Y_ONLY"] == "automation" {
            let failures = AutomationAccessibilityCheck.run()
            say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            return failures == 0 ? 0 : 1
        }

        // PERCH_A11Y_ONLY=menu runs only the menu bar panel's block (Task 16).
        if ProcessInfo.processInfo.environment["PERCH_A11Y_ONLY"] == "menu" {
            let failures = MenuPanelAccessibilityCheck.run()
            say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
            return failures == 0 ? 0 : 1
        }

        let counts = Counts()
        let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
        let host = NSHostingView(rootView: Root(c: counts).perchWindowRoot(scheme: scheme))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 1500)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 480, height: 1500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        func settle() { for _ in 0..<5 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) } }
        settle()

        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; say("  \(ok ? "ok  " : "FAIL") \(what)") }

        let nodes = walk(host)
        say("accessibility elements found (role | subrole | label | value | value description | help | enabled | selected):")
        for n in nodes { say("  \(n.role) | \(n.subrole) | \(n.label) | \(n.value) | \(n.valueDescription) | \(n.help) | enabled=\(n.enabled) | selected=\(n.selected)") }

        func node(_ label: String) -> Node? { nodes.first { $0.label == label } }
        let controls = ["Save changes", "Discard", "Delete all", "Bold", "Italic", "Settings", "New workspace", "Day", "Week", "Month", "Mon", "Tue"]
        for label in controls {
            let matches = nodes.filter { $0.label == label }
            check(matches.count == 1, "exactly one element is labelled \"\(label)\" (found \(matches.count))")
        }

        say("roles, values and enabled state:")
        for label in ["Save changes", "Delete all", "Settings", "New workspace", "Day", "Week", "Mon", "Tue", "Bold", "Italic", "Discard", "Month"] {
            guard let n = node(label) else { continue }
            let pressable = n.role == NSAccessibility.Role.button.rawValue || n.role == NSAccessibility.Role.checkBox.rawValue
                || n.role == NSAccessibility.Role.radioButton.rawValue
            check(pressable, "\"\(label)\" has a pressable role (\(n.role))")
        }
        check(node("Save changes")?.enabled == true, "\"Save changes\" is enabled")
        check(node("Discard")?.enabled == false, "\"Discard\" (disabled) is not enabled")
        check(node("Month")?.enabled == false, "\"Month\" (a disabled group member) is not enabled")
        check(node("Week")?.enabled == true, "\"Week\" is enabled")
        // Toggles say on or off.
        check(["1", "on", "On"].contains(node("Bold")?.value ?? ""), "\"Bold\" (on) has a value that says on (\(node("Bold")?.value ?? "-"))")
        check(["0", "off", "Off"].contains(node("Italic")?.value ?? ""), "\"Italic\" (off) has a value that says off (\(node("Italic")?.value ?? "-"))")
        check(["1", "on", "On"].contains(node("Mon")?.value ?? ""), "\"Mon\" (multi-select, on) says on (\(node("Mon")?.value ?? "-"))")
        check(["0", "off", "Off"].contains(node("Tue")?.value ?? ""), "\"Tue\" (multi-select, off) says off (\(node("Tue")?.value ?? "-"))")
        // The group.
        check(node("Week")?.selected == true && node("Day")?.selected == false, "single-select: \"Week\" is selected, \"Day\" is not")
        check(nodes.contains { $0.label == "Range" } && nodes.contains { $0.label == "Days" }, "each group is a labelled container (\"Range\", \"Days\")")

        say("press action (accessibilityPerformPress must run the action exactly once):")
        func press(_ label: String, _ read: @escaping () -> Int, expectChange: Bool = true) {
            guard let n = node(label) else { check(false, "press \"\(label)\": no element"); return }
            let before = read()
            let fired = performPress(n)
            settle()
            let delta = read() - before
            check(expectChange ? delta == 1 : delta == 0, "press \"\(label)\": performPress returned \(fired), action count changed by \(delta) (wanted \(expectChange ? 1 : 0))")
        }
        press("Native control") { counts.native }
        press("Save changes") { counts.plain }
        press("Delete all") { counts.destructive }
        press("Settings") { counts.icon }
        press("New workspace") { counts.fab }
        press("Discard", { counts.disabled }, expectChange: false)

        // Toggles and groups: the press changes the model once, and the element then reports the new value.
        func pressToggle(_ label: String, _ read: @escaping () -> Bool, expect: Bool) {
            guard let n = walk(host).first(where: { $0.label == label }) else { check(false, "press \"\(label)\": no element"); return }
            _ = performPress(n)
            settle()
            check(read() == expect, "press \"\(label)\": model is now \(read()) (wanted \(expect))")
            let after = walk(host).first { $0.label == label }
            check(["1", "on", "On"].contains(after?.value ?? "") == expect, "\"\(label)\" now says \(after?.value ?? "-")")
        }
        pressToggle("Bold", { counts.boldOn }, expect: false)
        pressToggle("Italic", { counts.italicOn }, expect: true)
        pressToggle("Tue", { counts.multi.contains(1) }, expect: true)
        if let day = walk(host).first(where: { $0.label == "Day" }) {
            _ = performPress(day)
            settle()
            let after = walk(host)
            check(counts.single == [0], "press \"Day\": the single selection is now \(counts.single.sorted()) (wanted [0])")
            check(after.first { $0.label == "Day" }?.selected == true && after.first { $0.label == "Week" }?.selected == false, "\"Day\" now reports selected, \"Week\" does not")
        }
        if let month = walk(host).first(where: { $0.label == "Month" }) {
            _ = performPress(month)
            settle()
            check(counts.single == [0], "press \"Month\" (disabled): the selection is unchanged (\(counts.single.sorted()))")
        }

        inputChecks(host: host, counts: counts, nodes: { walk(host) }, settle: settle, check: check)

        say("Tab stops (key view loop walked with selectNextKeyView, as Tab does):")
        let one = tabStops(MaterialButton(title: "Save changes", style: .filled) {})
        check(one == 1, "one MaterialButton is \(one) Tab stop (wanted 1)")
        let group = tabStops(MaterialButtonGroup(label: "Range", items: [.init(id: 0, title: "Day"), .init(id: 1, title: "Week"), .init(id: 2, title: "Month")],
                                                  selection: .constant([1]), mode: .single))
        check(group == 1, "a three member button group is \(group) Tab stop (wanted 1: roving focus)")
        let toggles = tabStops(HStack { MaterialToggleButton(isOn: .constant(true), title: "Bold"); MaterialIconButton(systemImage: "gearshape", label: "Settings") {}
                                        MaterialFAB(systemImage: "plus", label: "New") {} })
        check(toggles == 3, "a toggle, an icon button and a FAB are \(toggles) Tab stops (wanted 3)")
        let stepper = tabStops(MaterialStepper(value: .constant(3), in: 0...10, label: "Copies"))
        check(stepper == 1, "a stepper (two buttons) is \(stepper) Tab stop (wanted 1)")
        let radios = tabStops(MaterialRadioGroup(label: "Pointer", items: [.init(id: 0, title: "A"), .init(id: 1, title: "B"), .init(id: 2, title: "C")], selection: .constant(1)))
        check(radios == 1, "a three member radio group is \(radios) Tab stop (wanted 1: roving focus)")
        let sliderStops = tabStops(MaterialSlider(value: .constant(3), in: 0...10, step: 1, label: "Level").frame(width: 200))
        check(sliderStops == 1, "a slider is \(sliderStops) Tab stop (wanted 1)")
        let selection = tabStops(HStack { MaterialSwitch(isOn: .constant(true), label: "Switch"); MaterialCheckbox(isOn: .constant(false), label: "Box")
                                          MaterialChip(kind: .input, label: "Tag", onRemove: {}) })
        check(selection == 3, "a switch, a checkbox and an input chip (with its remove button) are \(selection) Tab stops (wanted 3)")
        let native = tabStops(Button("Native control") {})
        say("  info: a native SwiftUI Button is \(native) Tab stop(s) in the same window (it follows the system's Full Keyboard Access setting)")

        keyboardChecks(check: check)
        motionChecks(check: check)
        failures += MaterialContainerAccessibilityCheck.run()
        failures += MaterialGalleryAccessibilityCheck.run()
        failures += SettingsShellAccessibilityCheck.run()
        failures += HomeAccessibilityCheck.run()
        failures += HomeAccessibilityCheck.cardsAndSheet()
        failures += DevicesAccessibilityCheck.run()
        failures += PointerAccessibilityCheck.run()
        failures += SystemPagesAccessibilityCheck.run()
        failures += PresentingAccessibilityCheck.run()
        failures += KeyboardAccessibilityCheck.run()
        failures += AutomationAccessibilityCheck.run()
        failures += MenuPanelAccessibilityCheck.run()

        window.contentView = nil
        window.close()
        say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
        return failures == 0 ? 0 : 1
    }
}
