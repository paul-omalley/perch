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
private final class KeyCapableWindow: NSWindow { override var canBecomeKey: Bool { true } }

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
            }
            .padding(20)
        }
    }

    /// What one accessibility element says.
    struct Node {
        let element: NSObject
        let role: String, subrole: String, label: String, value: String, enabled: Bool, selected: Bool
    }

    // SwiftUI's accessibility nodes are plain NSObjects that answer the NSAccessibility selectors at run time without declaring the
    // Swift protocol, so they are asked through the Objective-C runtime: object results with `perform`, BOOL results through the method's
    // implementation (calling `perform` for a BOOL would read garbage).
    private static func object(_ o: NSObject, _ name: String) -> AnyObject? {
        let sel = NSSelectorFromString(name)
        guard o.responds(to: sel) else { return nil }
        return o.perform(sel)?.takeUnretainedValue()
    }

    private static func flag(_ o: NSObject, _ name: String) -> Bool {
        let sel = NSSelectorFromString(name)
        guard o.responds(to: sel) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(o.method(for: sel), to: Getter.self)(o, sel)
    }

    private static func describe(_ element: NSObject) -> Node {
        Node(element: element,
             role: (object(element, "accessibilityRole") as? String) ?? "-",
             subrole: (object(element, "accessibilitySubrole") as? String) ?? "-",
             label: (object(element, "accessibilityLabel") as? String) ?? "-",
             value: object(element, "accessibilityValue").map { "\($0)" } ?? "-",
             enabled: flag(element, "isAccessibilityEnabled"),
             selected: flag(element, "isAccessibilitySelected"))
    }

    private static func children(_ e: NSObject) -> [NSObject] {
        ((object(e, "accessibilityChildren") as? [Any]) ?? []).compactMap { $0 as? NSObject }
    }

    /// Every element under `root`, depth first, to a depth of 10 and at most 400 elements (so a surprise cannot make it loop).
    private static func walk(_ root: NSObject) -> [Node] {
        var out: [Node] = []
        var seen = 0
        func visit(_ e: NSObject, _ depth: Int) {
            guard depth <= 10, seen < 400 else { return }
            seen += 1
            for child in children(e) {
                out.append(describe(child))
                visit(child, depth + 1)
            }
        }
        visit(root, 0)
        return out
    }

    private static func performPress(_ n: Node) -> Bool { flag(n.element, "accessibilityPerformPress") }

    /// How many Tab stops a view has: the key view loop is walked with `selectNextKeyView` (the call Tab makes) until it comes back to
    /// where it started, counting distinct focus targets. Offscreen the window is not key, but SwiftUI still moves its focus proxy.
    private static func tabStops<V: View>(_ view: V) -> Int {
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

    private static func say(_ text: String) { print(text); fflush(stdout) }

    static func run(fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)

        // SwiftUI builds its accessibility tree only once an assistive client is attached. Asking the app, in process, for the same
        // "manual accessibility" switch Electron and Chromium flip (the app's own AXManualAccessibility and AXEnhancedUserInterface
        // attributes) turns it on for this process only; nothing outside it is contacted.
        NSApp.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXManualAccessibility"))
        NSApp.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))

        let counts = Counts()
        let scheme = MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false)
        let host = NSHostingView(rootView: Root(c: counts).perchWindowRoot(scheme: scheme))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 520)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 420, height: 520), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        func settle() { for _ in 0..<5 { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.08)) } }
        settle()

        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; say("  \(ok ? "ok  " : "FAIL") \(what)") }

        let nodes = walk(host)
        say("accessibility elements found (role | subrole | label | value | enabled | selected):")
        for n in nodes { say("  \(n.role) | \(n.subrole) | \(n.label) | \(n.value) | enabled=\(n.enabled) | selected=\(n.selected)") }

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

        say("Tab stops (key view loop walked with selectNextKeyView, as Tab does):")
        let one = tabStops(MaterialButton(title: "Save changes", style: .filled) {})
        check(one == 1, "one MaterialButton is \(one) Tab stop (wanted 1)")
        let group = tabStops(MaterialButtonGroup(label: "Range", items: [.init(id: 0, title: "Day"), .init(id: 1, title: "Week"), .init(id: 2, title: "Month")],
                                                  selection: .constant([1]), mode: .single))
        check(group == 1, "a three member button group is \(group) Tab stop (wanted 1: roving focus)")
        let toggles = tabStops(HStack { MaterialToggleButton(isOn: .constant(true), title: "Bold"); MaterialIconButton(systemImage: "gearshape", label: "Settings") {}
                                        MaterialFAB(systemImage: "plus", label: "New") {} })
        check(toggles == 3, "a toggle, an icon button and a FAB are \(toggles) Tab stops (wanted 3)")
        let native = tabStops(Button("Native control") {})
        say("  info: a native SwiftUI Button is \(native) Tab stop(s) in the same window (it follows the system's Full Keyboard Access setting)")

        window.contentView = nil
        window.close()
        say(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
        return failures == 0 ? 0 : 1
    }
}
