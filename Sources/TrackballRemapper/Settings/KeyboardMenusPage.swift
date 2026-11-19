import AppKit
import RemapperCore
import SwiftUI

// MARK: - Lighting and settings page

/// The keyboard's own menus (lighting, debounce, SOCD and so on), built from its definition. What each control is, and
/// where its value lives in the keyboard, is the definition's business; Perch only draws the controls and talks VIA.
struct KeyboardMenusPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = KeyboardPictures.board(for: kind, service) {
            BoardMenus(board: board, kind: kind)
        } else {
            KeyboardStatusPage.unplugged("its lighting and settings")
        }
    }
}

/// A restart, update mode or erase the person has asked for and not yet confirmed (an item, so the dialog keeps its words while it closes).
private struct PendingFirmwareAction: Identifiable {
    let control: VIAMenu
    let action: KeyboardBoard.FirmwareAction
    var id: String { "\(control.id)-\(action)" }
}

private struct BoardMenus: View {
    @ObservedObject var board: KeyboardBoard
    let kind: DeviceKind
    @State private var top = KeyboardPictures.menuTab ?? Int(ProcessInfo.processInfo.environment["PERCH_MENU_TAB"] ?? "") ?? 0      // the variable is for screenshots
    @State private var pending: PendingFirmwareAction?
    @State private var notice: String?

    private var menus: [VIAMenu] { board.definition.menus }
    /// The keyboard's own menus, then one for what Keychron adds when the board says it has any.
    private var tabs: [String] { menus.map(\.label) + (board.keychron?.hasSettings == true ? ["Keychron"] : []) }

    var body: some View {
        MaterialSettingsPage {
            if board.menusLoading { MaterialLinearProgress(value: nil, label: "Reading the settings").frame(maxWidth: 200) }
            // What a firmware action did: the words stay until the page is left.
            if let notice { SystemStatusCard(tone: .info, symbol: "info.circle", title: notice) }
            if tabs.count > 1 {
                MaterialSettingsSection(nil) {
                    MaterialChoiceItem(title: "Menu", choices: tabs.enumerated().map { ($0.offset, $0.element) }, selection: $top)
                }
            }
            if menus.indices.contains(top) {
                ForEach(sections(of: menus[top]), id: \.id) { group in
                    if VIAMenuCondition.isShown(group.showIf, values: board.menuValues) { GroupSection(board: board, group: group, ask: ask) }
                }
            } else if top == menus.count {
                KeychronSections(board: board)
            }
            if menus.isEmpty && board.keychron?.hasSettings != true {
                SystemStatusCard(tone: .quiet, symbol: "lightbulb", title: "No lighting or settings",
                                 message: "This keyboard's definition has no menus of its own, so there is nothing to set here.")
            }
        }
        .onDisappear { board.flushMenuSaves() }
        .materialNativeDialog(item: $pending) { request in
            .confirmation(title(for: request.action), message: message(for: request.action), confirmTitle: confirmLabel(request.action),
                          isDestructive: request.action != .reboot) { run(request) }
        }
    }

    /// A menu's groups; controls sitting directly in a menu are collected into one unnamed group.
    private func sections(of menu: VIAMenu) -> [VIAMenu] {
        menu.children.filter { $0.kind == .group }
    }

    private func ask(_ control: VIAMenu, _ action: KeyboardBoard.FirmwareAction) { pending = PendingFirmwareAction(control: control, action: action) }

    private func run(_ request: PendingFirmwareAction) {
        board.run(request.action, in: request.control)
        switch request.action {
        case .reboot: notice = "The keyboard is restarting. It reappears here in a few seconds."
        case .bootloader: notice = "The keyboard is in update mode. Unplug it and plug it back in to use it normally."
        case .clearSettings: notice = "The keyboard's settings were erased\((board.backupURL != nil ? " (a backup is in its History)" : "")) and it is restarting."
        }
    }

    private func title(for action: KeyboardBoard.FirmwareAction?) -> String {
        switch action {
        case .reboot: return "Restart the keyboard?"
        case .bootloader: return "Put the keyboard into update mode?"
        case .clearSettings: return "Erase the keyboard's saved settings?"
        case nil: return ""
        }
    }

    private func message(for action: KeyboardBoard.FirmwareAction?) -> String {
        switch action {
        case .reboot: return "It disconnects for a few seconds and comes back by itself."
        case .bootloader: return "It stops working as a keyboard until you unplug it and plug it in again, or flash new firmware. Only do this to update the firmware."
        case .clearSettings: return "This resets the keys, macros and settings stored in the keyboard to the firmware's defaults. Perch saves a backup of your keys and macros first."
        case nil: return ""
        }
    }

    private func confirmLabel(_ action: KeyboardBoard.FirmwareAction) -> String {
        switch action {
        case .reboot: return "Restart"
        case .bootloader: return "Enter Update Mode"
        case .clearSettings: return "Back Up and Erase"
        }
    }
}

/// One group of controls: a titled section. A group of firmware actions gets buttons, and a note about flashing.
private struct GroupSection: View {
    @ObservedObject var board: KeyboardBoard
    let group: VIAMenu
    let ask: (VIAMenu, KeyboardBoard.FirmwareAction) -> Void

    /// The group's controls; firmware actions run from the gentlest (restart) to the most drastic (erase).
    private var controls: [VIAMenu] {
        let order = KeyboardBoard.FirmwareAction.allCases
        return group.children.filter { $0.address != nil && $0.kind != .unsupported }.enumerated().sorted { a, b in
            let ra = KeyboardBoard.firmwareAction(a.element).flatMap { order.firstIndex(of: $0) } ?? -1
            let rb = KeyboardBoard.firmwareAction(b.element).flatMap { order.firstIndex(of: $0) } ?? -1
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }
    private var isFirmware: Bool { controls.contains { KeyboardBoard.firmwareAction($0) != nil } }

    var body: some View {
        MaterialSettingsSection(group.label) {
            ForEach(controls, id: \.id) { control in
                if VIAMenuCondition.isShown(control.showIf, values: board.menuValues) {
                    if let action = KeyboardBoard.firmwareAction(control) {
                        // Each asks first (the dialog on the page). Erase is the error role.
                        MaterialButtonItem(headline: control.label) {
                            MaterialButton(title: buttonTitle(action), style: action == .clearSettings ? .outlined : .tonal, size: .small,
                                           isDestructive: action == .clearSettings) { ask(control, action) }
                        }
                    } else {
                        ControlRow(board: board, control: control, section: group.label)
                    }
                }
            }
            if isFirmware { FirmwareNote(board: board) }
        }
    }

    private func buttonTitle(_ action: KeyboardBoard.FirmwareAction) -> String {
        switch action {
        case .reboot: return "Restart…"
        case .bootloader: return "Update Mode…"
        case .clearSettings: return "Erase Settings…"
        }
    }
}

private struct FirmwareNote: View {
    @ObservedObject var board: KeyboardBoard

    private static let aliceGuide = URL(string: "https://qwertykeys.notion.site/QK-Alice-Duo-Firmware-Upgrade-Guide-1ce3d0900942803fbdafd654f5b3aca0")!

    var body: some View {
        MaterialListBlock(spacing: 6) {
            MaterialRowNote(text: "Keyboard protocol: VIA \(board.protocolVersion). Perch doesn't flash firmware files itself: use the maker's own updater for that. \"Update Mode\" is how a keyboard is prepared for it.")
            if board.vendorID == 0x4F57 {
                MaterialButton(title: "QwertyKeys' firmware guide for the QK Alice Duo", systemImage: "arrow.up.right", style: .text, size: .small) {
                    KeyboardPictures.perform("menus.guide") { Self.aliceGuide.openInBrowser() }
                }
                .fixedSize()
            }
        }
    }
}

// MARK: - What Keychron adds

/// Debounce, snap click and wireless power saving: only the ones the keyboard says it has (see `Keychron`).
private struct KeychronSections: View {
    @ObservedObject var board: KeyboardBoard

    var body: some View {
        if let k = board.keychron {
            MaterialSettingsSection("Keychron", footer: "These settings are stored in the keyboard. The defaults named below are Keychron's, from their published firmware.") {
                MaterialValueItem(title: "Firmware", value: k.firmware ?? "unknown")
                MaterialValueItem(title: "Connections", value: ["USB", k.features.contains(.bluetooth) ? "Bluetooth" : nil, k.features.contains(.receiver24G) ? "2.4 GHz receiver" : nil]
                    .compactMap { $0 }.joined(separator: ", "))
            }
            if let debounce = k.debounce { DebounceSection(board: board, debounce: debounce) }
            if !k.snapClicks.isEmpty { SnapClickSection(board: board, pairs: k.snapClicks) }
            if let power = k.lowPower { PowerSection(board: board, power: power) }
            if let note = board.keychronNote { MaterialSettingsSection(nil) { MaterialNoteItem(text: note) } }
        }
    }
}

private struct DebounceSection: View {
    @ObservedObject var board: KeyboardBoard
    let debounce: Keychron.Debounce
    @State private var milliseconds = 0.0
    @State private var editing = false

    /// Sent once: when the slider is let go, a number is typed, or the arrow keys or VoiceOver move it a step (not the keyboard's own value coming back).
    private func send(_ ms: Int) {
        guard ms != debounce.milliseconds else { return }
        board.setDebounce(Keychron.Debounce(type: debounce.type, milliseconds: ms))
    }

    var body: some View {
        MaterialSettingsSection("Debounce", footer: "How long the keyboard waits for a switch to settle before it counts a press. Shorter is quicker, but a noisy switch can type twice. Keychron's default is Eager, per key, 20 ms. 0 turns debounce off.") {
            MaterialMenuChoiceItem(title: "Method", choices: Keychron.DebounceType.allCases.map { ($0, $0.label) },
                                   selection: Binding(get: { debounce.type }, set: { board.setDebounce(Keychron.Debounce(type: $0, milliseconds: debounce.milliseconds)) }))
            MaterialListBlock(spacing: 4) {
                HStack(spacing: 8) {
                    Text("Time")
                    Spacer()
                    // A typed number counts as letting go of the slider: it is sent to the keyboard once.
                    TypeableValue(title: "Debounce time", value: milliseconds, range: 0...50, step: 1, format: "%.0f ms", width: TypeableValue.fixedWidth) {
                        milliseconds = $0
                        send(Int($0.rounded()))
                    }
                }
                MaterialSlider(value: $milliseconds, in: 0...50, step: 1, label: "Debounce time", valueLabel: { "\(Int($0)) milliseconds" })
                    .onEditingChanged { now in editing = now; if !now { send(Int(milliseconds.rounded())) } }
            }
        }
        .onAppear { milliseconds = Double(debounce.milliseconds) }
        .onChange(of: debounce.milliseconds) { _, new in if !editing { milliseconds = Double(new) } }
        .onChange(of: milliseconds) { _, new in if !editing { send(Int(new.rounded())) } }
    }
}

private struct SnapClickSection: View {
    @ObservedObject var board: KeyboardBoard
    let pairs: [Keychron.SnapClick]

    var body: some View {
        MaterialSettingsSection("Snap click", footer: """
            Two keys that should never be held together, such as left and right in a game. When both are held, the keyboard sends only one. Regular: the key pressed last, and letting it go does not bring the other back. Last input: the key pressed last, and letting it go brings the other back. First or Second key: always that key. Neutral: neither, until one is let go. All pairs start off.
            """) {
            ForEach(pairs.indices, id: \.self) { i in
                MaterialListBlock(spacing: 8) {
                    Text("Pair \(i + 1)").accessibilityHidden(true)
                    ChipFlow(spacing: 10, lineSpacing: 8) {
                        MaterialMenu(label: "Pair \(i + 1), what is sent", items: Keychron.SnapClickType.allCases.map { MaterialMenuItem(id: $0, title: $0.label) },
                                     selection: Binding(get: { pairs[i].type }, set: { var p = pairs[i]; p.type = $0; board.setSnapClick(index: i, p) }))
                        BasicKeyMenu(board: board, code: pairs[i].first, name: "Pair \(i + 1), first key") { var p = pairs[i]; p.first = $0; board.setSnapClick(index: i, p) }
                        Text("and").accessibilityHidden(true).frame(height: 40)
                        BasicKeyMenu(board: board, code: pairs[i].second, name: "Pair \(i + 1), second key") { var p = pairs[i]; p.second = $0; board.setSnapClick(index: i, p) }
                    }
                }
            }
        }
    }
}


/// A menu of the ordinary keys (not layers, macros or lighting), for the settings that take a plain key: the system's menu of key groups behind a tonal
/// button that shows the key.
private struct BasicKeyMenu: View {
    @ObservedObject var board: KeyboardBoard
    let code: UInt8
    /// What the key is for ("Pair 1, first key"), said before the key.
    let name: String
    let choose: (UInt8) -> Void

    var body: some View {
        let groups = QMKKeycode.groups(layers: 0, macros: 0, custom: [])
            .map { QMKKeycode.Group(title: $0.title, items: $0.items.filter { $0.code > 1 && $0.code <= 0xFF }) }
            .filter { !$0.items.isEmpty }
        KeycodeMenuButton(title: code == 0 ? "Choose a key" : QMKKeycode.label(UInt16(code)).main, name: name, groups: groups) { choose(UInt8($0)) }
    }
}

/// A tonal button that shows a key and opens the system's menu of keys, a submenu for each group (`MaterialActionMenuButton`): one Tab stop, Space or
/// Return opens it, the arrows work in it. Named "<what it is for>, <the key>".
struct KeycodeMenuButton: View {
    let title: String
    let name: String
    let groups: [QMKKeycode.Group]
    let choose: (UInt16) -> Void

    var body: some View {
        MaterialActionMenuButton(look: .tonal(title: title, systemImage: nil), label: "\(name), \(title)",
                                 entries: { groups.map { g in .submenu(title: g.title, entries: g.items.map { .item(id: "\($0.code)", title: "\($0.label)  \($0.detail)") }) } },
                                 choose: { id in if let code = UInt16(id) { choose(code) } })
    }
}

private struct PowerSection: View {
    @ObservedObject var board: KeyboardBoard
    let power: Keychron.LowPower

    private static let backlightChoices = [10, 30, 60, 120, 300, 600, 1800, 3600]
    private static let sleepChoices = [300, 600, 1800, 3600, 7200, 14400, 28800]

    private static func text(_ seconds: Int) -> String {
        if seconds % 3600 == 0 { return "\(seconds / 3600) hour\(seconds == 3600 ? "" : "s")" }
        if seconds % 60 == 0 { return "\(seconds / 60) minute\(seconds == 60 ? "" : "s")" }
        return "\(seconds) seconds"
    }

    private func picker(_ title: String, current: Int, choices: [Int], set: @escaping (Int) -> Void) -> some View {
        // A value the list does not name is still shown, so it is not silently changed.
        let all = choices.contains(current) ? choices : (choices + [current]).sorted()
        return MaterialMenuChoiceItem(title: title, choices: all.map { ($0, Self.text($0)) }, selection: Binding(get: { current }, set: set))
    }

    var body: some View {
        MaterialSettingsSection("Wireless power saving", footer: "How long the keyboard sits idle over Bluetooth or the 2.4 GHz receiver before it dims and then sleeps. Keychron's defaults are 10 minutes for the backlight and 2 hours for sleep.") {
            picker("Turn the backlight off after", current: power.backlightSeconds, choices: Self.backlightChoices) {
                board.setLowPower(Keychron.LowPower(backlightSeconds: $0, sleepSeconds: power.sleepSeconds))
            }
            picker("Go to sleep after", current: power.sleepSeconds, choices: Self.sleepChoices) {
                board.setLowPower(Keychron.LowPower(backlightSeconds: power.backlightSeconds, sleepSeconds: $0))
            }
        }
    }
}

// MARK: - One control

private struct ControlRow: View {
    @ObservedObject var board: KeyboardBoard
    let control: VIAMenu
    /// The section it is in: a definition can give two controls one label ("Effect" for the underglow and for the pod), so VoiceOver hears
    /// "Underglow, Effect"; the words shown are the label alone, and the name always holds them.
    let section: String

    private var name: String { control.address?.name ?? "" }
    private var known: Int? { board.menuValues[name] }
    private var spoken: String { section.isEmpty ? control.label : "\(section), \(control.label)" }

    var body: some View {
        switch control.kind {
        case .range(let low, let high):
            // Each step of the slider, and a typed number, is sent to the keyboard (its saves are put together, see `flushMenuSaves`).
            let value = Binding<Double>(get: { Double(known ?? low) }, set: { board.setMenuValue(control, Int($0.rounded())) })
            MaterialListBlock(spacing: 4) {
                HStack(spacing: 8) {
                    Text(control.label).accessibilityHidden(true)
                    Spacer()
                    TypeableValue(title: spoken, value: value.wrappedValue, range: Double(low)...Double(high), step: 1, format: "%.0f") { value.wrappedValue = $0 }
                }
                MaterialSlider(value: value, in: Double(low)...Double(high), step: high - low > 100 ? nil : 1, label: spoken, valueLabel: { String(format: "%.0f", $0) })
            }
        case .toggle:
            MaterialListItem(headline: control.label, trailing: {
                MaterialSwitch(isOn: Binding(get: { (known ?? 0) != 0 }, set: { board.setMenuValue(control, $0 ? 1 : 0) }), label: spoken)
            })
        case .dropdown(let choices):
            // A value the definition's list does not name is still shown, so it is not silently changed.
            let current = known ?? choices.first?.value ?? 0
            let shown = choices.contains { $0.value == current } ? choices : choices + [.init(label: "Current setting (\(current))", value: current)]
            MaterialListItem(headline: control.label, trailing: {
                MaterialMenu(label: spoken, items: shown.map { MaterialMenuItem(id: $0.value, title: $0.label) }, selection: Binding(get: { current }, set: { board.setMenuValue(control, $0) }))
            })
        case .color:
            MaterialListItem(headline: control.label, trailing: {
                ColorPicker(spoken, selection: colourBinding, supportsOpacity: false).labelsHidden()
            })
        case .keycode:
            MaterialListItem(headline: control.label, trailing: { keyMenu })
        case .group, .unsupported:
            EmptyView()
        }
    }

    /// The keyboard stores a colour as hue and saturation (0 to 255 each); its brightness is a control of its own.
    private var colourBinding: Binding<Color> {
        Binding(
            get: {
                let v = known ?? 0
                return Color(hue: Double(v >> 8) / 255, saturation: Double(v & 0xFF) / 255, brightness: 1)
            },
            set: { colour in
                guard let rgb = NSColor(colour).usingColorSpace(.deviceRGB) else { return }
                var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                board.setMenuValue(control, Int((h * 255).rounded()) << 8 | Int((s * 255).rounded()))
            })
    }

    private var keyMenu: some View {
        let groups = QMKKeycode.groups(layers: board.keymap?.layers ?? 4, macros: board.macroCount,
                                       custom: (board.definition.customKeycodes ?? []).map { ($0.name, $0.shortName, $0.title) })
        return KeycodeMenuButton(title: QMKKeycode.label(UInt16(known ?? 0), custom: board.customNames).main, name: spoken, groups: groups) {
            board.setMenuValue(control, Int($0))
        }
    }
}
