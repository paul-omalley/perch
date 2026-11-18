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
        if let board = service.board(for: kind) {
            BoardMenus(board: board, kind: kind)
        } else {
            Form {
                Section {
                    Label("The keyboard isn't connected over USB. Plug it in by cable and its lighting and settings appear here.", systemImage: "cable.connector")
                        .foregroundStyle(.perchSecondary)
                } header: { Text(kind.title) }
            }
            .formStyle(.grouped)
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
    @State private var top = Int(ProcessInfo.processInfo.environment["PERCH_MENU_TAB"] ?? "") ?? 0      // the variable is for screenshots
    @State private var pending: PendingFirmwareAction?
    @State private var notice: String?

    private var menus: [VIAMenu] { board.definition.menus }
    /// The keyboard's own menus, then one for what Keychron adds when the board says it has any.
    private var tabs: [String] { menus.map(\.label) + (board.keychron?.hasSettings == true ? ["Keychron"] : []) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("Lighting & Settings").perchFont(.title2, .bold)
                Spacer()
                if board.menusLoading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 8)
            if tabs.count > 1 {
                Picker("Menu", selection: $top) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { Text($1).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 360)
                .padding(.horizontal, 28).padding(.bottom, 6)
            }
            Form {
                if menus.indices.contains(top) {
                    ForEach(sections(of: menus[top]), id: \.id) { group in
                        if VIAMenuCondition.isShown(group.showIf, values: board.menuValues) { GroupSection(board: board, group: group, ask: ask) }
                    }
                } else if top == menus.count {
                    KeychronSections(board: board)
                }
                if let notice { Section { Label(notice, systemImage: "info.circle").foregroundStyle(.perchSecondary) } }
            }
            .formStyle(.grouped)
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
        Section {
            ForEach(controls, id: \.id) { control in
                if VIAMenuCondition.isShown(control.showIf, values: board.menuValues) {
                    if let action = KeyboardBoard.firmwareAction(control) {
                        HStack {
                            Text(control.label)
                            Spacer()
                            Button(buttonTitle(action), role: action == .clearSettings ? .destructive : nil) { ask(control, action) }
                        }
                    } else {
                        ControlRow(board: board, control: control)
                    }
                }
            }
        } header: {
            Text(group.label)
        } footer: {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Keyboard protocol: VIA \(board.protocolVersion). Perch doesn't flash firmware files itself: use the maker's own updater for that. \"Update Mode\" is how a keyboard is prepared for it.")
            if board.vendorID == 0x4F57 {
                Link("QwertyKeys' firmware guide for the QK Alice Duo", destination: URL(string: "https://qwertykeys.notion.site/QK-Alice-Duo-Firmware-Upgrade-Guide-1ce3d0900942803fbdafd654f5b3aca0")!)
            }
        }
        .perchFont(.caption).foregroundStyle(.perchSecondary)
    }
}

// MARK: - What Keychron adds

/// Debounce, snap click and wireless power saving: only the ones the keyboard says it has (see `Keychron`).
private struct KeychronSections: View {
    @ObservedObject var board: KeyboardBoard

    var body: some View {
        if let k = board.keychron {
            Section {
                LabeledContent("Firmware") { Text(k.firmware ?? "unknown").foregroundStyle(.perchSecondary) }
                LabeledContent("Connections") {
                    Text(["USB", k.features.contains(.bluetooth) ? "Bluetooth" : nil, k.features.contains(.receiver24G) ? "2.4 GHz receiver" : nil]
                        .compactMap { $0 }.joined(separator: ", ")).foregroundStyle(.perchSecondary)
                }
            } header: { Text("Keychron") } footer: {
                Text("These settings are stored in the keyboard. The defaults named below are Keychron's, from their published firmware.")
            }
            if let debounce = k.debounce { DebounceSection(board: board, debounce: debounce) }
            if !k.snapClicks.isEmpty { SnapClickSection(board: board, pairs: k.snapClicks) }
            if let power = k.lowPower { PowerSection(board: board, power: power) }
            if let note = board.keychronNote { Section { Label(note, systemImage: "info.circle").foregroundStyle(.perchSecondary) } }
        }
    }
}

private struct DebounceSection: View {
    @ObservedObject var board: KeyboardBoard
    let debounce: Keychron.Debounce
    @State private var milliseconds = 0.0

    var body: some View {
        Section {
            Picker("Method", selection: Binding(get: { debounce.type }, set: { board.setDebounce(Keychron.Debounce(type: $0, milliseconds: debounce.milliseconds)) })) {
                ForEach(Keychron.DebounceType.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            LabeledContent("Time") {
                HStack(spacing: 10) {
                    Slider(value: $milliseconds, in: 0...50, step: 1) { editing in
                        if !editing { board.setDebounce(Keychron.Debounce(type: debounce.type, milliseconds: Int(milliseconds))) }
                    }
                    .frame(width: 180)
                    .accessibilityLabel("Debounce time").accessibilityValue("\(Int(milliseconds)) milliseconds")
                    // A typed number counts as letting go of the slider: it is sent to the keyboard once.
                    TypeableValue(title: "Debounce time", value: milliseconds, range: 0...50, step: 1, format: "%.0f ms", width: TypeableValue.fixedWidth) {
                        milliseconds = $0
                        board.setDebounce(Keychron.Debounce(type: debounce.type, milliseconds: Int($0)))
                    }
                }
            }
        } header: { Text("Debounce") } footer: {
            Text("How long the keyboard waits for a switch to settle before it counts a press. Shorter is quicker, but a noisy switch can type twice. Keychron's default is Eager, per key, 20 ms. 0 turns debounce off.")
        }
        .onAppear { milliseconds = Double(debounce.milliseconds) }
        .onChange(of: debounce.milliseconds) { _, new in milliseconds = Double(new) }
    }
}

private struct SnapClickSection: View {
    @ObservedObject var board: KeyboardBoard
    let pairs: [Keychron.SnapClick]

    var body: some View {
        Section {
            ForEach(pairs.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pair \(i + 1)").foregroundStyle(.perchSecondary)
                    HStack {
                        Picker("", selection: Binding(get: { pairs[i].type }, set: { var p = pairs[i]; p.type = $0; board.setSnapClick(index: i, p) })) {
                            ForEach(Keychron.SnapClickType.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .labelsHidden().frame(width: 190)
                        BasicKeyMenu(board: board, code: pairs[i].first) { var p = pairs[i]; p.first = $0; board.setSnapClick(index: i, p) }
                        Text("and")
                        BasicKeyMenu(board: board, code: pairs[i].second) { var p = pairs[i]; p.second = $0; board.setSnapClick(index: i, p) }
                    }
                }
            }
        } header: { Text("Snap click") } footer: {
            Text("Two keys that should never be held together, such as left and right in a game. When both are held, the keyboard sends only one. Regular: the key pressed last, and letting it go does not bring the other back. Last input: the key pressed last, and letting it go brings the other back. First or Second key: always that key. Neutral: neither, until one is let go. All pairs start off.")
        }
    }
}

/// A menu of the ordinary keys (not layers, macros or lighting), for the settings that take a plain key.
private struct BasicKeyMenu: View {
    @ObservedObject var board: KeyboardBoard
    let code: UInt8
    let choose: (UInt8) -> Void

    var body: some View {
        let groups = QMKKeycode.groups(layers: 0, macros: 0, custom: [])
            .map { QMKKeycode.Group(title: $0.title, items: $0.items.filter { $0.code > 1 && $0.code <= 0xFF }) }
            .filter { !$0.items.isEmpty }
        Menu(code == 0 ? "Choose a key" : QMKKeycode.label(UInt16(code)).main) {
            ForEach(groups, id: \.title) { group in
                Menu(group.title) {
                    ForEach(group.items, id: \.code) { item in
                        Button("\(item.label)  \(item.detail)") { choose(UInt8(item.code)) }
                    }
                }
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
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
        return Picker(title, selection: Binding(get: { current }, set: set)) {
            ForEach(all, id: \.self) { Text(Self.text($0)).tag($0) }
        }
    }

    var body: some View {
        Section {
            picker("Turn the backlight off after", current: power.backlightSeconds, choices: Self.backlightChoices) {
                board.setLowPower(Keychron.LowPower(backlightSeconds: $0, sleepSeconds: power.sleepSeconds))
            }
            picker("Go to sleep after", current: power.sleepSeconds, choices: Self.sleepChoices) {
                board.setLowPower(Keychron.LowPower(backlightSeconds: power.backlightSeconds, sleepSeconds: $0))
            }
        } header: { Text("Wireless power saving") } footer: {
            Text("How long the keyboard sits idle over Bluetooth or the 2.4 GHz receiver before it dims and then sleeps. Keychron's defaults are 10 minutes for the backlight and 2 hours for sleep.")
        }
    }
}

// MARK: - One control

private struct ControlRow: View {
    @ObservedObject var board: KeyboardBoard
    let control: VIAMenu

    private var name: String { control.address?.name ?? "" }
    private var known: Int? { board.menuValues[name] }

    var body: some View {
        switch control.kind {
        case .range(let low, let high):
            LabeledContent(control.label) {
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { Double(known ?? low) }, set: { board.setMenuValue(control, Int($0.rounded())) }),
                           in: Double(low)...Double(high))
                        .frame(width: 180)
                        .accessibilityLabel(control.label).accessibilityValue("\(known ?? low)")
                    // A typed number is sent to the keyboard once, like one step of the slider.
                    TypeableValue(title: control.label, value: Double(known ?? low), range: Double(low)...Double(high), step: 1, format: "%.0f", width: TypeableValue.fixedWidth) {
                        board.setMenuValue(control, Int($0.rounded()))
                    }
                }
            }
        case .toggle:
            Toggle(control.label, isOn: Binding(get: { (known ?? 0) != 0 }, set: { board.setMenuValue(control, $0 ? 1 : 0) }))
        case .dropdown(let choices):
            // A value the definition's list does not name is still shown, so it is not silently changed.
            let current = known ?? choices.first?.value ?? 0
            let shown = choices.contains { $0.value == current } ? choices : choices + [.init(label: "Current setting (\(current))", value: current)]
            Picker(control.label, selection: Binding(get: { current }, set: { board.setMenuValue(control, $0) })) {
                ForEach(shown, id: \.value) { Text($0.label).tag($0.value) }
            }
        case .color:
            LabeledContent(control.label) {
                ColorPicker("", selection: colourBinding).labelsHidden()
            }
        case .keycode:
            LabeledContent(control.label) { keyMenu }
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
        return Menu(QMKKeycode.label(UInt16(known ?? 0), custom: board.customNames).main) {
            ForEach(groups, id: \.title) { group in
                Menu(group.title) {
                    ForEach(group.items, id: \.code) { item in
                        Button("\(item.label)  \(item.detail)") { board.setMenuValue(control, Int(item.code)) }
                    }
                }
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }
}
