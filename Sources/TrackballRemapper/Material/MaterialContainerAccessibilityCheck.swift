import AppKit
import RemapperCore
import SwiftUI

/// The container and navigation part of `--material-a11y-check` (see MaterialAccessibilityCheck): the same in-process, offscreen, nothing-on-screen
/// rules. It draws the top app bar, search bar, navigation rail and drawer, snackbar, dialog, menu, tooltip and sheet, reads the accessibility tree and
/// checks role, label, value, enabled state and actions; then sends real key events to a key window to check the dialog, sheet, menu and navigation
/// keyboard behaviour (focus trapped, Escape, Return, focus given back), runs the snackbar centre on the real clock, and compares pictures for
/// Reduce Motion. A popup (the menu's list) is kept off screen by `MaterialPopupWindow.screenOverride`.
@MainActor
enum MaterialContainerAccessibilityCheck {
    typealias Node = MaterialAccessibilityCheck.Node

    final class Counts: ObservableObject {
        @Published var rail: String? = "home"
        @Published var drawer: String? = "mouse"
        @Published var back = 0
        @Published var search = 0
        @Published var more = 0
        @Published var undo = 0
        @Published var dismissed = 0
        @Published var snackAction = 0
        @Published var confirm = 0
        @Published var cancel = 0
        @Published var finished = 0
        @Published var sheetClosed = 0
        @Published var menu = "medium"
        @Published var query = ""
        @Published var searchBarText = ""
        @Published var searchActivated = 0
        @Published var up = 0
        @Published var down = 0
        @Published var enter = 0
        @Published var escape = 0
        @Published var opener = 0
        @Published var dialogOpen = false
        @Published var sheetOpen = false
        @Published var scroll: CGFloat = 0
    }

    private static let railItems: [NavigationItem<String>] = [
        NavigationItem(id: "home", title: "Home", systemImage: "house"),
        NavigationItem(id: "mouse", title: "Mouse", systemImage: "computermouse", badge: .count(3)),
        NavigationItem(id: "audio", title: "Audio", systemImage: "speaker.wave.2", isEnabled: false),
        NavigationItem(id: "keys", title: "Keyboard", systemImage: "keyboard", badge: .dot),
    ]
    private static let drawerItems: [NavigationItem<String>] = [
        NavigationItem(id: "home", title: "Home page", systemImage: "house"),
        NavigationItem(id: "mouse", title: "Mouse page", systemImage: "computermouse", badge: .count(3), section: "Devices"),
        NavigationItem(id: "audio", title: "Audio page", systemImage: "speaker.wave.2", section: "Devices", isEnabled: false),
        NavigationItem(id: "keys", title: "Keyboard page", systemImage: "keyboard", section: "Tools"),
    ]
    private static let menuItems: [MaterialMenuItem<String>] = [
        MaterialMenuItem(id: "slow", title: "Slow"), MaterialMenuItem(id: "medium", title: "Medium"),
        MaterialMenuItem(id: "fast", title: "Fast"), MaterialMenuItem(id: "turbo", title: "Turbo", isEnabled: false),
    ]

    private static var scheme: MaterialScheme { MaterialScheme.make(seed: .perchGreen, systemAccent: nil, dark: false, increaseContrast: false) }

    // MARK: The tree

    private struct Root: View {
        @ObservedObject var c: Counts
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                MaterialTopAppBar(title: "Pointer settings", subtitle: "Speed and momentum",
                                  navigationIcon: MaterialAppBarAction(systemImage: "chevron.backward", label: "Back") { c.back += 1 },
                                  actions: [MaterialAppBarAction(systemImage: "magnifyingglass", label: "Search page") { c.search += 1 },
                                            MaterialAppBarAction(systemImage: "ellipsis", label: "More actions", isEnabled: false) { c.more += 1 }],
                                  style: .medium, scrollOffset: 0).frame(width: 460)
                MaterialTopAppBar(title: "Scrolled title", style: .large, scrollOffset: 200).frame(width: 460)
                HStack(alignment: .top, spacing: 12) {
                    MaterialNavigationRail(items: MaterialContainerAccessibilityCheck.railItems, selection: Binding(get: { c.rail }, set: { c.rail = $0 }), label: "Rail navigation")
                        .frame(height: 360)
                    MaterialNavigationDrawer(items: MaterialContainerAccessibilityCheck.drawerItems, selection: Binding(get: { c.drawer }, set: { c.drawer = $0 }),
                                             label: "Drawer navigation", width: 300).frame(height: 360)
                }
                MaterialSnackbar(message: "Deleted Coding", action: .undo {}, showsDismiss: true, onAction: { c.snackAction += 1 }, onDismiss: { c.dismissed += 1 }).frame(width: 440)
                MaterialDialog(title: "Reset pointer settings?", message: "They go back to how Perch ships them.", confirm: MaterialDialogAction("Reset") { c.confirm += 1 },
                               dismiss: MaterialDialogAction("Keep") { c.cancel += 1 }, takesFocus: false)
                MaterialMenu(label: "Pointer speed", items: MaterialContainerAccessibilityCheck.menuItems, selection: Binding(get: { c.menu }, set: { c.menu = $0 }), width: 160)
                MaterialMenu(label: "Locked speed", items: MaterialContainerAccessibilityCheck.menuItems, selection: Binding(get: { c.menu }, set: { c.menu = $0 }), width: 160).disabled(true)
                MaterialSearchBar(text: Binding(get: { c.searchBarText }, set: { c.searchBarText = $0 }), placeholder: "Find a setting", label: "Find in settings").frame(width: 360)
                MaterialSearchBar(text: .constant(""), placeholder: "Search everything", label: "Open search", shortcutHint: "\u{2318}K",
                                  onActivate: { c.searchActivated += 1 }).frame(width: 360)
                MaterialIconButton(systemImage: "gearshape", label: "Settings gear") {}.materialTooltip("Open the settings")
                MaterialSheet(title: "Inspector", kind: .side, onClose: { c.sheetClosed += 1 }, takesFocus: false) {
                    Text("Details").padding()
                }.frame(width: 300, height: 140)
            }
            .padding(12)
        }
    }

    // MARK: Run

    static func run() -> Int {
        var failures = 0
        func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; MaterialAccessibilityCheck.say("  \(ok ? "ok  " : "FAIL") \(what)") }
        MaterialPopupWindow.screenOverride = CGRect(x: -20000, y: -20000, width: 1440, height: 900)
        defer { MaterialPopupWindow.screenOverride = nil }

        MaterialAccessibilityCheck.say("containers and navigation (Task 8):")
        treeChecks(check: check)
        focusVisibleChecks(check: check)
        railKeyboard(check: check)
        dialogKeyboard(check: check)
        sheetKeyboard(check: check)
        menuChecks(check: check)
        searchViewKeys(check: check)
        snackbarChecks(check: check)
        motionChecks(check: check)
        tooltipChecks(check: check)
        failures += MaterialDialogMigrationCheck.run()
        return failures
    }

    private static func settle(_ host: NSView?, _ times: Int = 5, _ gap: TimeInterval = 0.08) {
        for _ in 0..<times { host?.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(gap)) }
    }

    private static func keyWindow<V: View>(_ view: V, width: CGFloat = 480, height: CGFloat = 360, ordered: Bool = true) -> (NSWindow, NSHostingView<AnyView>) {
        let host = NSHostingView(rootView: AnyView(view.perchWindowRoot(scheme: scheme)))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = MaterialAccessibilityCheck_KeyWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: height))
        window.contentView = host
        if ordered { window.makeKeyAndOrderFront(nil) } else { window.makeKey() }
        settle(host)
        return (window, host)
    }

    private static func key(_ window: NSWindow, _ chars: String, _ code: UInt16, function: Bool = false) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: function ? [.function, .numericPad] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                window.sendEvent(e)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
    }
    private static func arrow(_ f: Int) -> String { String(UnicodeScalar(UInt32(f))!) }
    private static let escape = ("\u{1B}", UInt16(53)), returnKey = ("\r", UInt16(36)), space = (" ", UInt16(49))

    private static func tree(_ host: NSView) -> [Node] { MaterialAccessibilityCheck.walk(host) }

    /// The labels of the elements that have keyboard focus. SwiftUI keeps its focus inside the hosting view, so the window's first responder says
    /// little; the accessibility tree says which element has it.
    private static func focusedLabels(_ host: NSView) -> [String] {
        tree(host).filter { MaterialAccessibilityCheck.flag($0.element, "isAccessibilityFocused") }.map(\.label)
    }

    private static func treeChecks(check: (Bool, String) -> Void) {
        let c = Counts()
        NSApp.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXManualAccessibility"))
        let host = NSHostingView(rootView: Root(c: c).perchWindowRoot(scheme: scheme))
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 1500)
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 800, height: 1500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        settle(host)
        func nodes() -> [Node] { tree(host) }
        func node(_ label: String, role: String? = nil) -> Node? { nodes().first { $0.label == label && (role == nil || $0.role == role) } }
        func press(_ label: String) { if let n = node(label) { _ = MaterialAccessibilityCheck.performPress(n) }; settle(host) }
        let button = NSAccessibility.Role.button.rawValue
        MaterialAccessibilityCheck.say("top app bar (role, label, enabled, heading, press):")
        check(node("Back")?.role == button && node("Search page")?.role == button, "the navigation icon and an action are buttons")
        check(node("More actions")?.enabled == false && node("Search page")?.enabled == true, "a disabled action is not enabled")
        press("Back"); press("Search page"); press("More actions")
        check(c.back == 1 && c.search == 1 && c.more == 0, "press runs the action once; a disabled action does not run (\(c.back), \(c.search), \(c.more))")
        let headings = nodes().filter { $0.role == "AXHeading" }.map(\.label)
        check(headings.filter { $0 == "Pointer settings" }.count == 1, "an expanded bar has its title as ONE heading (\(headings))")
        check(headings.filter { $0 == "Scrolled title" }.count == 1, "a collapsed bar has its title as ONE heading too")

        MaterialAccessibilityCheck.say("navigation rail and drawer:")
        for l in ["Rail navigation", "Drawer navigation"] { check(nodes().filter { $0.label == l }.count == 1, "one group labelled \"\(l)\"") }
        check(["Home", "Mouse", "Audio", "Keyboard"].allSatisfy { node($0)?.role == button }, "rail items are buttons")
        check(node("Home")?.selected == true && node("Mouse")?.selected == false, "the chosen rail item is selected, another is not")
        check(node("Audio")?.enabled == false && node("Mouse")?.enabled == true, "a disabled rail item is not enabled")
        check(node("Mouse")?.value == "3 new" && node("Keyboard")?.value == "new activity", "badges are spoken as values (\(node("Mouse")?.value ?? "-"), \(node("Keyboard")?.value ?? "-"))")
        press("Mouse")
        check(c.rail == "mouse" && node("Mouse")?.selected == true && node("Home")?.selected == false, "press chooses a rail item (\(c.rail ?? "nil"))")
        press("Audio")
        check(c.rail == "mouse", "press on a disabled rail item changes nothing")
        check(["Home page", "Mouse page", "Audio page", "Keyboard page"].allSatisfy { node($0)?.role == button }, "drawer items are buttons")
        check(node("Mouse page")?.selected == true && node("Home page")?.selected == false, "the chosen drawer item is selected")
        check(nodes().contains { $0.role == "AXHeading" && $0.label == "Devices" } && nodes().contains { $0.role == "AXHeading" && $0.label == "Tools" }, "drawer sections have headings")
        press("Keyboard page")
        check(c.drawer == "keys" && node("Keyboard page")?.selected == true, "press chooses a drawer item (\(c.drawer ?? "nil"))")
        check(node("Audio page")?.enabled == false, "a disabled drawer item is not enabled")

        MaterialAccessibilityCheck.say("snackbar, dialog, menu, search and sheet:")
        check(nodes().contains { $0.label == "Deleted Coding" }, "the snackbar is a group named for its message")
        check(node("Undo")?.role == button && node("Dismiss")?.role == button, "the snackbar's action and Dismiss are buttons")
        press("Undo"); press("Dismiss")
        check(c.snackAction == 1 && c.dismissed == 1, "pressing Undo and Dismiss runs each once (\(c.snackAction), \(c.dismissed))")
        check(nodes().contains { $0.label == "Reset pointer settings?" && $0.role != "AXHeading" }, "the dialog is a group named for its title")
        check(nodes().contains { $0.role == "AXHeading" && $0.label == "Reset pointer settings?" }, "the dialog title is a heading")
        check(node("Reset")?.role == button && node("Keep")?.role == button, "the dialog buttons are buttons")
        press("Keep")
        check(c.cancel == 1 && c.confirm == 0, "pressing the dialog's Cancel runs it once")
        press("Reset")
        check(c.confirm == 1, "pressing Confirm runs it once")
        check(node("Pointer speed")?.role == button && node("Pointer speed")?.value == "Medium", "the menu button is a button saying the chosen item (\(node("Pointer speed")?.value ?? "-"))")
        check(node("Pointer speed")?.help == "Opens a list of choices", "and has a hint (\(node("Pointer speed")?.help ?? "-"))")
        check(node("Locked speed")?.enabled == false && node("Pointer speed")?.enabled == true, "a disabled menu button is not enabled")
        check(node("Find in settings")?.role == NSAccessibility.Role.textField.rawValue, "an editable search bar is a text field (\(node("Find in settings")?.role ?? "-"))")
        check(node("Open search")?.role == button, "a search bar that opens something is a button")
        check(nodes().contains { $0.label == "Open search" && $0.value.contains("Search everything") }, "and says its placeholder and shortcut (\(node("Open search")?.value ?? "-"))")
        press("Open search")
        check(c.searchActivated == 1, "pressing it runs its action once")
        check(nodes().contains { $0.label == "Settings gear" && $0.help.contains("Open the settings") }, "a tooltip adds its text as the control's hint (\(node("Settings gear")?.help ?? "-"))")
        check(nodes().contains { $0.label == "Inspector" } && nodes().contains { $0.role == "AXHeading" && $0.label == "Inspector" }, "the sheet is a group with its title as a heading")
        press("Close")
        check(c.sheetClosed == 1 && node("Close")?.role == button, "the sheet's Close button runs once")
        window.contentView = nil
        window.close()
    }

    // MARK: Focus is drawn

    /// A control with real keyboard focus must LOOK focused. Each control is drawn in a key window with `materialFocusReport` set, Tab is pressed
    /// (`selectNextKeyView`, as Tab does, with Full Keyboard Access on), and the chrome must have decided it is focused (the broken version never told it so): that decision is what its ring and
    /// focus layer are drawn from, and it is what went missing when the Button was made not a Tab stop. (A picture of a window that is never shown does not
    /// update, so pictures cannot tell; the gallery forces the focused look, so it cannot either.) 
    private static func focusVisibleChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("keyboard focus reaches what is drawn (the chrome's own focused state after Tab):")
        final class Seen: @unchecked Sendable { var reports: [Bool] = [] }
        func shows<V: View>(_ name: String, _ view: V, width: CGFloat = 340, height: CGFloat = 200) {
            let seen = Seen()
            let (window, host) = keyWindow(view.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.materialFocusReport) { seen.reports.append($0) }, width: width, height: height)
            settle(host, 6, 0.1)
            // A key window already gives the first control focus; Tab is pressed anyway, and a second Tab and Shift-Tab go round, so the last thing the chrome
            // was told is what the ring is drawn from after real focus moves, and focus must have come back to this control by the end.
            window.selectNextKeyView(nil)
            settle(host, 8, 0.1)
            let focusedNow = seen.reports.last == true
            check(focusedNow, "\(name): with real keyboard focus the control draws itself focused (\(focusedNow ? "focused" : "NOT focused"); reports \(seen.reports); AX focus \(focusedLabels(host)))")
            window.contentView = nil; window.close()
        }
        shows("button", MaterialButton(title: "Save", style: .filled) {})
        shows("text button", MaterialButton(title: "Save", style: .text) {})
        shows("icon button", MaterialIconButton(systemImage: "gearshape", label: "Settings") {})
        shows("FAB", MaterialFAB(systemImage: "plus", label: "New") {})
        shows("toggle button", MaterialToggleButton(isOn: .constant(true), title: "Bold"))
        shows("switch", MaterialSwitch(isOn: .constant(true), label: "Wi-Fi"))
        shows("checkbox", MaterialCheckbox(isOn: .constant(false), label: "Launch"))
        shows("chip", MaterialChip(kind: .filter, label: "Favourites", isSelected: false, action: {}))
        shows("list item", MaterialListItem(headline: "Keep Awake", supporting: "Stops sleeping", action: {}))
        shows("radio group", MaterialRadioGroup(label: "Speed", items: [.init(id: 0, title: "Slow"), .init(id: 1, title: "Fast")], selection: .constant(0)))
        shows("button group", MaterialButtonGroup(label: "Range", items: [.init(id: 0, title: "Day"), .init(id: 1, title: "Week")], selection: .constant([0]), mode: .single))
        shows("navigation rail", MaterialNavigationRail(items: railItems, selection: .constant("mouse"), label: "Rail").frame(height: 150), height: 260)
        shows("navigation drawer", MaterialNavigationDrawer(items: drawerItems, selection: .constant("mouse"), label: "Drawer", width: 280), width: 340, height: 460)
        shows("menu button", MaterialMenu(label: "Speed", items: menuItems, selection: .constant("medium"), width: 160))
        shows("search bar (button)", MaterialSearchBar(text: .constant(""), placeholder: "Search", shortcutHint: "\u{2318}K", onActivate: {}).frame(width: 280))
        shows("snackbar action", MaterialSnackbar(message: "Deleted", action: .undo {}), width: 400, height: 120)
        shows("dialog button", MaterialDialog(title: "Reset?", confirm: MaterialDialogAction("Reset"), dismiss: MaterialDialogAction("Cancel"), takesFocus: false), width: 360, height: 220)
    }

    // MARK: Navigation keys

    private static func railKeyboard(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("rail keyboard (real key events):")
        let c = Counts()
        let (window, host) = keyWindow(LiveView(c: c) { c in
            MaterialNavigationRail(items: railItems, selection: Binding(get: { c.rail }, set: { c.rail = $0 }), label: "Keys rail").frame(height: 340)
        })
        window.selectNextKeyView(nil); settle(host, 2)
        key(window, arrow(NSDownArrowFunctionKey), 125, function: true)
        check(c.rail == "home", "Down moves focus but does not choose (selection \(c.rail ?? "nil"))")
        key(window, returnKey.0, returnKey.1)
        check(c.rail == "mouse", "Return then chooses the focused item (\(c.rail ?? "nil"))")
        key(window, arrow(NSDownArrowFunctionKey), 125, function: true)
        key(window, space.0, space.1)
        check(c.rail == "keys", "Down skips the disabled Audio; Space chooses (\(c.rail ?? "nil"))")
        key(window, arrow(NSDownArrowFunctionKey), 125, function: true)
        key(window, returnKey.0, returnKey.1)
        check(c.rail == "home", "Down wraps from the last item to the first (\(c.rail ?? "nil"))")
        key(window, arrow(NSEndFunctionKey), 119, function: true)
        key(window, returnKey.0, returnKey.1)
        check(c.rail == "keys", "End goes to the last enabled item (\(c.rail ?? "nil"))")
        window.contentView = nil; window.close()
        let stops = tabStops(MaterialNavigationRail(items: railItems, selection: .constant("home"), label: "Stops"))
        check(stops == 1, "a four item rail is \(stops) Tab stop (wanted 1: roving focus)")
        let drawerStops = tabStops(MaterialNavigationDrawer(items: drawerItems, selection: .constant("mouse"), label: "Stops", width: 300))
        check(drawerStops == 1, "a drawer with sections is \(drawerStops) Tab stop (wanted 1)")
    }

    /// Wraps a view that reads a `Counts` so it redraws when the counts change.
    private struct LiveView<V: View>: View {
        @ObservedObject var c: Counts
        let content: (Counts) -> V
        var body: some View { content(c) }
    }

    private static func tabStops<V: View>(_ view: V) -> Int {
        let (window, host) = keyWindow(view.padding(20), width: 420, height: 400)
        var seen: [ObjectIdentifier] = []
        for _ in 0..<30 {
            window.selectNextKeyView(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            guard let responder = window.firstResponder, responder !== window, responder !== host else { continue }
            let id = ObjectIdentifier(responder)
            if seen.contains(id) { break }
            seen.append(id)
        }
        window.contentView = nil; window.close()
        return seen.count
    }

    // MARK: Dialog

    private struct DialogPage: View {
        @ObservedObject var c: Counts
        var destructive = false
        var hasDismiss = true
        var body: some View {
            VStack { MaterialButton(title: "Opener", style: .tonal) { c.opener += 1 } }
                .frame(width: 420, height: 300)
                .materialDialog(isPresented: Binding(get: { c.dialogOpen }, set: { c.dialogOpen = $0 }), title: "Delete the profile?", message: "It goes straight away.",
                                confirm: MaterialDialogAction("Delete") { c.confirm += 1 }, dismiss: hasDismiss ? MaterialDialogAction("Cancel") { c.cancel += 1 } : nil,
                                isDestructive: destructive)
        }
    }

    /// Opens a modal over a page whose only control has focus, runs `body`, and returns what it learned. `open` flips the page's presented flag.
    private static func withOpener<V: View>(_ view: V, c: Counts, _ body: (NSWindow, NSHostingView<AnyView>, NSResponder) -> Void) {
        let (window, host) = keyWindow(view, width: 420, height: 300)
        window.selectNextKeyView(nil); settle(host, 2)
        if let opener = window.firstResponder, opener !== window, opener !== host { body(window, host, opener) } else { MaterialAccessibilityCheck.say("  FAIL could not focus the opener control"); c.opener = -999 }
        window.contentView = nil; window.close()
    }

    private static func dialogKeyboard(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("dialog keyboard (real key events; the page behind has a focused button):")
        // Standard dialog.
        let c = Counts()
        withOpener(DialogPage(c: c), c: c) { window, host, opener in
            c.dialogOpen = true; settle(host, 6)
            check(focusedLabels(host) == ["Delete"], "opening moves focus to the default button (\(focusedLabels(host)))")
            var visited: [String] = []
            for _ in 0..<10 { window.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)); visited += focusedLabels(host) }
            for _ in 0..<10 { window.selectPreviousKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)); visited += focusedLabels(host) }
            check(!visited.contains("Opener"), "twenty Tab and Shift-Tab presses never reach the page behind (focus visited \(Set(visited).sorted()))")
            check(Set(visited).isSuperset(of: ["Cancel", "Delete"]), "Tab does move between the dialog's two buttons")
            key(window, returnKey.0, returnKey.1)
            settle(host, 4)
            check(c.confirm == 1 && c.cancel == 0 && !c.dialogOpen, "Return presses the default (Delete) whatever has focus, and closes (confirm \(c.confirm), cancel \(c.cancel))")
            settle(host, 6, 0.1)
            let beforeSpace = c.opener
            key(window, space.0, space.1)
            check(c.opener == beforeSpace + 1, "closing gives focus back to the button that had it (Space pressed it: \(c.opener - beforeSpace) of 1)")
            c.dialogOpen = true; settle(host, 6)
            key(window, escape.0, escape.1); settle(host, 4)
            check(c.cancel == 1 && !c.dialogOpen, "Escape cancels (Cancel ran \(c.cancel)) and closes")
            settle(host, 6, 0.1)
            let beforeSpace2 = c.opener
            key(window, space.0, space.1)
            check(c.opener == beforeSpace2 + 1, "and gives focus back after Escape too (Space pressed it: \(c.opener - beforeSpace2) of 1)")
        }
        // Destructive: the default is Cancel.
        let d = Counts()
        withOpener(DialogPage(c: d, destructive: true), c: d) { window, host, _ in
            d.dialogOpen = true; settle(host, 6)
            check(focusedLabels(host) == ["Cancel"], "a destructive dialog opens on Cancel (\(focusedLabels(host)))")
            key(window, returnKey.0, returnKey.1); settle(host, 4)
            check(d.cancel == 1 && d.confirm == 0, "a destructive dialog: Return presses Cancel, the safe default (cancel \(d.cancel), confirm \(d.confirm))")
            settle(host, 10, 0.1)       // let the first dialog finish leaving before the next arrives
            d.dialogOpen = true; settle(host, 10)
            check(focusedLabels(host) == ["Cancel"], "a second dialog opens on its default button too (\(focusedLabels(host)))")
            key(window, space.0, space.1); settle(host, 4)
            check(d.cancel == 2 && d.confirm == 0, "Space presses the focused button, which opens on Cancel (cancel \(d.cancel))")
        }
        // One button.
        let e = Counts()
        withOpener(DialogPage(c: e, hasDismiss: false), c: e) { window, host, _ in
            e.dialogOpen = true; settle(host, 6)
            key(window, escape.0, escape.1); settle(host, 4)
            check(e.confirm == 1 && !e.dialogOpen, "a dialog with one button: Escape presses it (\(e.confirm))")
        }
    }

    // MARK: Sheet

    private struct SheetPage: View {
        @ObservedObject var c: Counts
        var body: some View {
            VStack { MaterialButton(title: "Opener", style: .tonal) { c.opener += 1 } }
                .frame(width: 420, height: 300)
                .materialSheet(isPresented: Binding(get: { c.sheetOpen }, set: { if !$0 { c.sheetClosed += 1 }; c.sheetOpen = $0 }), kind: .side, title: "Inspector") {
                    VStack(alignment: .leading) { MaterialButton(title: "Apply", style: .filled) { c.confirm += 1 } }.padding()
                }
        }
    }

    private static func sheetKeyboard(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("sheet keyboard (real key events; the page behind has a focused button):")
        let c = Counts()
        withOpener(SheetPage(c: c), c: c) { window, host, opener in
            c.sheetOpen = true; settle(host, 8)
            check(focusedLabels(host) == ["Close"], "opening moves focus into the sheet, to its Close button (\(focusedLabels(host)))")
            var visited: [String] = []
            for _ in 0..<12 { window.selectNextKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)); visited += focusedLabels(host) }
            for _ in 0..<12 { window.selectPreviousKeyView(nil); RunLoop.main.run(until: Date().addingTimeInterval(0.08)); visited += focusedLabels(host) }
            check(!visited.contains("Opener"), "twenty-four Tab and Shift-Tab presses never reach the page behind (focus visited \(Set(visited).sorted()))")
            check(visited.contains("Apply"), "Tab does reach the sheet's own controls")
            key(window, escape.0, escape.1); settle(host, 4)
            check(!c.sheetOpen && c.sheetClosed >= 1, "Escape closes the sheet")
            settle(host, 6, 0.1)
            let beforeSpace = c.opener
            key(window, space.0, space.1)
            check(c.opener == beforeSpace + 1, "and gives focus back to the button that had it (Space pressed it: \(c.opener - beforeSpace) of 1)")
        }
    }

    // MARK: Menu

    private struct MenuPage: View {
        @ObservedObject var c: Counts
        var body: some View {
            MaterialMenu(label: "Speed", items: MaterialContainerAccessibilityCheck.menuItems, selection: Binding(get: { c.menu }, set: { c.menu = $0 }), width: 160).padding(20)
        }
    }

    private static func menuChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("menu (the list in its own window, kept off screen; real key events):")
        let c = Counts()
        let (window, host) = keyWindow(MenuPage(c: c), width: 300, height: 200)
        NSApp.accessibilitySetValue(true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXManualAccessibility"))
        window.selectNextKeyView(nil); settle(host, 2)
        func anchorNode() -> Node? { tree(host).first { $0.label == "Speed" } }
        // Type to select on the closed button.
        key(window, "s", 1)
        check(c.menu == "slow" && MaterialPopupWindow.open.isEmpty, "typing \"s\" on the closed button chooses Slow without opening (\(c.menu))")
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))       // a pause of a second forgets what was typed
        key(window, "f", 3)
        check(c.menu == "fast", "typing \"f\" chooses Fast (\(c.menu))")
        // Open it with the keyboard.
        key(window, arrow(NSDownArrowFunctionKey), 125, function: true)
        settle(host, 4)
        check(MaterialPopupWindow.open.count == 1, "Down opens the list (\(MaterialPopupWindow.open.count) open)")
        guard let popup = MaterialPopupWindow.open.first else { window.contentView = nil; window.close(); return }
        let panel = popup.panel
        check(MaterialPopupWindow.screenOverride?.contains(panel.frame) == true, "the list is placed inside the (off screen) screen it was given")
        check(panel.parent === window, "the list is a child window of the button's window")
        settle(panel.contentView, 6)
        let content = panel.contentView
        let popupNodes = content.map { MaterialAccessibilityCheck.walk($0) } ?? []
        check(popupNodes.contains { $0.label == "Speed" } && ["Slow", "Medium", "Fast", "Turbo"].allSatisfy { l in popupNodes.contains { $0.label == l && $0.role == NSAccessibility.Role.button.rawValue } },
              "the list is a group named for the picker whose items are buttons")
        check(popupNodes.first { $0.label == "Fast" }?.selected == true && popupNodes.first { $0.label == "Turbo" }?.enabled == false, "the chosen item is selected and the disabled one is not enabled")
        check(popupNodes.first { $0.label == "Speed" }?.value == "Fast", "the group's value is the highlighted item, so it is spoken as the highlight moves (\(popupNodes.first { $0.label == "Speed" }?.value ?? "-"))")
        key(panel, arrow(NSUpArrowFunctionKey), 126, function: true)
        let afterUp = content.map { MaterialAccessibilityCheck.walk($0) }?.first { $0.label == "Speed" }?.value
        check(afterUp == "Medium", "Up moves the highlight to Medium (\(afterUp ?? "-"))")
        key(panel, "s", 1)
        let afterType = content.map { MaterialAccessibilityCheck.walk($0) }?.first { $0.label == "Speed" }?.value
        check(afterType == "Slow", "typing \"s\" moves the highlight to Slow (\(afterType ?? "-"))")
        key(panel, arrow(NSEndFunctionKey), 119, function: true)
        let afterEnd = content.map { MaterialAccessibilityCheck.walk($0) }?.first { $0.label == "Speed" }?.value
        check(afterEnd == "Fast", "End goes to the last enabled item, skipping the disabled Turbo (\(afterEnd ?? "-"))")
        key(panel, escape.0, escape.1); settle(host, 4)
        check(MaterialPopupWindow.open.isEmpty && c.menu == "fast", "Escape closes the list and keeps the choice (\(c.menu))")
        settle(host, 10, 0.1)
        // Open again and choose.
        key(window, " ", 49); settle(host, 4)
        check(MaterialPopupWindow.open.count == 1, "Space opens it again")
        if let p = MaterialPopupWindow.open.first?.panel {
            key(p, arrow(NSUpArrowFunctionKey), 126, function: true)
            key(p, returnKey.0, returnKey.1); settle(host, 4)
            check(MaterialPopupWindow.open.isEmpty && c.menu == "medium", "Up then Return chooses Medium and closes (\(c.menu))")
        }
        // Press through accessibility.
        if let n = anchorNode() { _ = MaterialAccessibilityCheck.performPress(n) }
        settle(host, 4)
        check(MaterialPopupWindow.open.count == 1, "a VoiceOver press on the button opens the list")
        MaterialPopupWindow.open.first?.close()
        settle(host, 2)
        check(MaterialPopupWindow.open.isEmpty, "closing it leaves no window behind")
        window.contentView = nil; window.close()
    }

    // MARK: Search view

    private static func searchViewKeys(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("search view (the field hands the palette's keys to its owner):")
        let c = Counts()
        let (window, host) = keyWindow(LiveView(c: c) { c in
            MaterialSearchView(query: Binding(get: { c.query }, set: { c.query = $0 }), placeholder: "Search settings", label: "Search all settings",
                               onMoveUp: { c.up += 1 }, onMoveDown: { c.down += 1 }, onSubmit: { c.enter += 1 }, onCancel: { c.escape += 1 }, takesFocus: false) {
                Text("Result rows go here").padding()
            }.frame(width: 420)
        }, width: 460, height: 260)
        func field(_ v: NSView) -> NSTextField? {
            if let f = v as? NSTextField, f.isEditable { return f }
            for s in v.subviews { if let f = field(s) { return f } }
            return nil
        }
        guard let f = field(host) else { check(false, "found the AppKit field"); window.contentView = nil; window.close(); return }
        let tv = NSTextView()
        _ = f.delegate?.control?(f, textView: tv, doCommandBy: #selector(NSResponder.moveUp(_:)))
        _ = f.delegate?.control?(f, textView: tv, doCommandBy: #selector(NSResponder.moveDown(_:)))
        _ = f.delegate?.control?(f, textView: tv, doCommandBy: #selector(NSResponder.moveDown(_:)))
        let handledReturn = f.delegate?.control?(f, textView: tv, doCommandBy: #selector(NSResponder.insertNewline(_:))) ?? false
        _ = f.delegate?.control?(f, textView: tv, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        check(c.up == 1 && c.down == 2 && c.enter == 1 && c.escape == 1 && handledReturn, "Up, Down, Return and Escape go to the owner and are not handled by the field (up \(c.up), down \(c.down), return \(c.enter), escape \(c.escape))")
        check(f.accessibilityLabel() == "Search all settings", "the field has its accessibility label (\(f.accessibilityLabel() ?? "-"))")
        check(f.delegate?.control?(f, textView: tv, doCommandBy: #selector(NSResponder.deleteBackward(_:))) != true, "other keys are left to the field")
        window.contentView = nil; window.close()
    }

    // MARK: Snackbar centre

    private static func snackbarChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("snackbar centre (the real clock; nothing runs per frame):")
        var spoken: [String] = []
        var outcomes: [SnackbarOutcome] = []
        let center = MaterialSnackbarCenter()
        center.announce = { spoken.append($0) }
        center.assistiveTechnologyRunning = { false }
        center.onOutcome = { outcomes.append($0) }
        final class Box: @unchecked Sendable { var n = 0 }
        let undone = Box()
        let c = Counts()
        let (window, host) = keyWindow(LiveView(c: c) { _ in
            VStack { MaterialButton(title: "Field", style: .tonal) {}.padding() }.frame(width: 500, height: 200).materialSnackbarHost(center)
        }, width: 500, height: 200)
        window.selectNextKeyView(nil); settle(host, 2)
        let focused = window.firstResponder
        center.show(SnackbarItem(id: "a", message: "Backed up", duration: .seconds(0.35)))
        center.show(SnackbarItem(id: "undo", message: "Deleted Coding", action: .undo { undone.n += 1 }, duration: .seconds(5)))
        settle(host, 4)
        check(spoken == ["Backed up"], "the first snackbar is announced to VoiceOver (\(spoken))")
        check(window.firstResponder === focused, "announcing does not take keyboard focus")
        check(tree(host).contains { $0.label == "Backed up" }, "it is on screen as a group named for its message")
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        settle(host, 3)
        check(center.current?.item.id == "undo" && outcomes.first == SnackbarOutcome(id: "a", reason: .timeout), "it times out by itself and the next one shows (\(center.current?.item.id ?? "nil"))")
        check(spoken.count == 2 && spoken[1].contains("Deleted Coding") && spoken[1].contains("Undo is available for 5 seconds"), "the next is announced too, with how long Undo lasts (\(spoken.last ?? "-"))")
        check(window.firstResponder === focused, "still no focus taken")
        if let undo = tree(host).first(where: { $0.label == "Undo" }) { _ = MaterialAccessibilityCheck.performPress(undo) }
        settle(host, 3)
        check(undone.n == 1 && center.current == nil && outcomes.last == SnackbarOutcome(id: "undo", reason: .action), "pressing Undo runs the hook once and dismisses (\(undone.n))")
        center.show(SnackbarItem(id: "p", message: "Paused", duration: .seconds(0.3)))
        center.pause()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        check(center.current?.item.id == "p", "while paused it does not time out")
        center.resume()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        check(center.current == nil, "after resuming it does")
        window.contentView = nil; window.close()
        // Keyboard focus on a snackbar button holds its clock (an injected clock: nothing waits).
        var now = 0.0
        let held = MaterialSnackbarCenter()
        held.clock = { now }
        held.announce = { _ in }
        held.assistiveTechnologyRunning = { false }
        held.show(SnackbarItem(id: "h", message: "Deleted Coding", action: .undo {}, duration: .seconds(4)))
        now = 3; held.setFocusInside(true)
        now = 300; held.checkTimeouts()
        check(held.current?.item.id == "h", "keyboard focus on a snackbar button holds its clock (300 seconds later it is still there)")
        held.setPointerInside(true); held.setFocusInside(false); now = 400; held.checkTimeouts()
        check(held.current != nil, "the pointer alone still holds it")
        held.setPointerInside(false); now = 400.5; held.checkTimeouts()
        check(held.current != nil, "after both let go it has the second that was left (half of it gone)")
        now = 401.1; held.checkTimeouts()
        check(held.current == nil, "and then it goes")
        // A real Tab onto the Undo button reaches the centre as focus inside.
        let focusCenter = MaterialSnackbarCenter()
        focusCenter.announce = { _ in }
        focusCenter.assistiveTechnologyRunning = { false }
        focusCenter.show(SnackbarItem(id: "f", message: "Deleted Coding", action: .undo {}, duration: .seconds(0.4)))
        let (fw, fh) = keyWindow(VStack { Spacer() }.frame(width: 500, height: 200).materialSnackbarHost(focusCenter), width: 500, height: 200)
        settle(fh, 4)
        fw.selectNextKeyView(nil); settle(fh, 4)
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        check(focusCenter.current?.item.id == "f", "with Tab on its Undo button a snackbar outlives its 0.4 second duration (focus held it)")
        fw.contentView = nil; fw.close()
        // The real announcement call, once, must not disturb anything.
        let real = MaterialSnackbarCenter()
        real.show(SnackbarItem(id: "r", message: "Real announcement", duration: .seconds(0.1)))
        check(real.lastAnnouncement == "Real announcement", "the default announcer posts without trouble")
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    }

    // MARK: Tooltip size

    private static func tooltipChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("tooltip bubble size (the window it is drawn in is sized from this):")
        func size(_ text: String) -> CGSize { MaterialTooltipBubble.size(text) { $0.perchWindowRoot(scheme: scheme, fillsSurface: false) } }
        let short = size("Open settings"), long = size("Turns Keep Awake on for as long as the display stays on, and off again when you close the lid.")
        let lineHeight = MaterialTextStyle.style(MaterialTooltipMetrics.textRole).lineHeight + 2 * MaterialTooltipMetrics.verticalPadding
        check(short.width < MaterialTooltipMetrics.maxWidth && short.height <= lineHeight + 4, "a short text is one line, as wide as its text (\(short))")
        check(long.width == MaterialTooltipMetrics.maxWidth, "a long text is held to the 200 point limit (\(long))")
        check(long.height >= 2 * lineHeight, "and its container is as tall as the wrapped text, not one line (\(long.height) against one line of \(lineHeight))")
    }

    // MARK: Reduce Motion

    private static func motionChecks(check: (Bool, String) -> Void) {
        MaterialAccessibilityCheck.say("Reduce Motion (the top app bar):")
        func picture<V: View>(_ view: V) -> Data? {
            let host = NSHostingView(rootView: view.frame(width: 300).perchWindowRoot(scheme: scheme))
            host.frame = NSRect(x: 0, y: 0, width: 300, height: 180)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            settle(host, 3, 0.05)
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplay(in: host.bounds, to: rep)
            window.contentView = nil; window.close()
            return rep.representation(using: .png, properties: [:])
        }
        func bar(_ offset: CGFloat, _ reduce: Bool) -> Data? { picture(MaterialTopAppBar(title: "Pointer", style: .medium, scrollOffset: offset, forcedReduceMotion: reduce)) }
        check(bar(0, true) == bar(20, true), "Reduce Motion: 20 points into a 48 point collapse is still the expanded bar")
        check(bar(30, true) == bar(48, true), "Reduce Motion: past half way it is the collapsed bar, with no cross-fade")
        check(bar(20, true) != bar(30, true), "Reduce Motion: it does switch at half way")
        check(bar(0, false) != bar(20, false), "motion allowed: 20 points in is a partly collapsed bar")
        check(bar(24, false) != bar(30, false), "motion allowed: it interpolates (24 and 30 points differ)")
    }
}

/// A borderless window that can take keyboard focus.
private final class MaterialAccessibilityCheck_KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }

    convenience init(contentRect: NSRect) {
        self.init(contentRect: contentRect, styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
    }
}
