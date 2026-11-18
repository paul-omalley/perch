import AppKit
import RemapperCore
import SwiftUI

// MARK: - Content pane: the mouse and a list of its controls

struct ButtonsContent: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation

    /// Below this width the picture and the list stack, so neither is squeezed.
    @State private var compact = false
    private static let compactBelow: CGFloat = 640

    private func stage(_ layout: DeviceLayout) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DeviceHeader(name: layout.name, summary: store.headerSummary,
                         connected: store.connectedDevices.contains(store.scope.device ?? .istPro))
            if store.optionsPlusRunning, layout.isLogitech { OptionsPlusWarning() }
            if store.mouseAssistantRunning, (store.scope.device ?? .istPro).isElecom { MouseAssistantWarning() }
            MouseDiagram(layout: layout, store: store, selected: nav.selected)
        }
        .padding(compact ? 16 : 24)
        .frame(maxWidth: .infinity)
        // The stage runs up under the toolbar, so its glass has something to refract.
        .background { StageBackdrop().ignoresSafeArea() }
    }

    private func controlList(_ layout: DeviceLayout) -> some View {
        VStack(spacing: 0) {
            ControlListHeader(layout: layout, store: store)
            List(layout.controls, selection: Binding<Trigger?>(
                get: { nav.selected },
                set: { if let t = $0 { nav.selected = t } })) { c in
                ControlListRow(control: c, store: store)
                    .tag(c.trigger)
            }
            .listStyle(.inset)
            // The list is an AppKit outline view, which stays in the window's key view loop even when disabled; while the chosen control's side sheet
            // shows over the page (a narrow window), it leaves the loop so Tab stays in the sheet (Task 11 fix round 1, found by the shell check).
            .modifier(OutOfKeyLoop(active: nav.detailOpen))
        }
    }

    var body: some View {
        let layout = store.layout
        Group {
            if compact {
                // A narrow window: the picture on top (it keeps its size), the list under it, and the page scrolls.
                ScrollView {
                    VStack(spacing: 0) {
                        stage(layout).frame(height: 420)
                        Divider()
                        controlList(layout).frame(height: CGFloat(layout.controls.count) * 46 + 64)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    stage(layout)
                    Divider()
                    controlList(layout).frame(width: 300)
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < Self.compactBelow } action: { compact = $0 }
        // A different device has different controls, so pick one of its own.
        .onChange(of: layout.name) {
            if !layout.controls.contains(where: { $0.trigger == nav.selected }), let first = layout.controls.first {
                nav.selected = first.trigger
            }
        }
        .onAppear {
            if !layout.controls.contains(where: { $0.trigger == nav.selected }), let first = layout.controls.first {
                nav.selected = first.trigger
            }
        }
    }
}

/// Logi Options+ and Perch cannot both run the Logitech buttons.
private struct MouseAssistantWarning: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("ELECOM Mouse Assistant is running", systemImage: "exclamationmark.triangle.fill")
                .perchFont(.callout, .semibold)
                .foregroundStyle(.orange)
            Text("It takes the same buttons, so a press can do its action as well as Perch's (a button set to a screenshot has been seen to open 1Password's Quick Access too). Quit it to let Perch run your ELECOM mouse.")
                .perchFont(.callout)
                .foregroundStyle(.perchSecondary)
            Button("Quit Mouse Assistant") { MouseAssistant.quit() }
            Text("To stop it coming back, turn it off under System Settings > General > Login Items & Extensions > Allow in the Background.")
                .perchFont(.caption)
                .foregroundStyle(.perchSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct OptionsPlusWarning: View {
    @State private var showHow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Logi Options+ is running", systemImage: "exclamationmark.triangle.fill")
                .perchFont(.callout, .semibold)
                .foregroundStyle(.orange)
            Text("It takes over the same buttons, so each press would do both its action and Perch's. Quit it to let Perch run your Logitech devices.")
                .perchFont(.callout)
                .foregroundStyle(.perchSecondary)
            DisclosureGroup("How to stop it", isExpanded: $showHow) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quit it for now, in Terminal:")
                    Text("launchctl bootout gui/$(id -u)/com.logi.cp-dev-mgr")
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Text("To stop it starting at every login, turn off Logi Options+ under System Settings > General > Login Items & Extensions.")
                }
                .perchFont(.caption)
                .foregroundStyle(.perchSecondary)
            }
            .perchFont(.callout)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct DeviceHeader: View {
    let name: String
    let summary: String
    let connected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).perchFont(.title2, .semibold)
            HStack(spacing: 6) {
                Circle().fill(connected ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                Text(summary).perchFont(.callout).foregroundStyle(.perchSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// A soft wash of the accent colour behind the picture. It gives the glass pins, the toolbar
/// and the sidebar a little colour to bend, and ties the stage to the system accent.
private struct StageBackdrop: View {
    var body: some View {
        ZStack {
            RadialGradient(colors: [Color.material(PerchRoles.accent).opacity(0.20), .clear],
                           center: UnitPoint(x: 0.5, y: 0.55), startRadius: 0, endRadius: 560)
            RadialGradient(colors: [Color.material(PerchRoles.accent).opacity(0.10), .clear],
                           center: UnitPoint(x: 0.1, y: 0.0), startRadius: 0, endRadius: 360)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The number or symbol that names a control, here and on its pin. It fills with the accent
/// colour once the control has been changed from its default.
struct ControlBadge: View {
    let control: ControlSpec
    let customised: Bool
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            Circle().fill(customised ? AnyShapeStyle(Color.material(PerchRoles.accent)) : AnyShapeStyle(.quaternary))
            Group {
                if let l = control.label { Text(l) }
                else if let s = control.symbol { Image(systemName: s) }
            }
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(customised ? Color.white : Color.primary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct ControlListHeader: View {
    let layout: DeviceLayout
    @ObservedObject var store: SettingsStore

    var body: some View {
        let custom = layout.controls.filter { store.config.isCustomised($0.trigger, in: store.scope) }.count
        HStack {
            Text("\(layout.controls.count) controls").perchFont(.subheadline, .semibold)
            Spacer()
            Text(custom == 0 ? "All default" : "\(custom) changed")
                .perchFont(.caption, .medium)
                .foregroundStyle(custom == 0 ? Color.perchSecondary : Color.material(PerchRoles.accent))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(custom == 0 ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.material(PerchRoles.accent).opacity(0.14)), in: Capsule())
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }
}

private struct ControlListRow: View {
    let control: ControlSpec
    @ObservedObject var store: SettingsStore

    var body: some View {
        let scope = store.scope
        let row = store.config.row(for: control.trigger, in: scope)
        let custom = store.config.isCustomised(control.trigger, in: scope)
        let source = store.config.inheritedSource(for: control.trigger, in: scope)
        let summary = row.summary(macros: store.config.macroList)
        HStack(spacing: 10) {
            ControlBadge(control: control, customised: custom, size: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text(control.name).perchFont(.body)
                Text(custom ? summary
                     : source.map { "\(summary) · from \(store.name(of: $0))" } ?? "\(summary) · default")
                    .perchFont(.caption)
                    .foregroundStyle(row.macroIsMissing(in: store.config.macroList) ? Color.orange : (custom ? Color.material(PerchRoles.accent) : Color.perchSecondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Inspector: edit the selected control

struct ControlInspector: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    private var controls: [ControlSpec] { store.layout.controls }

    private var control: ControlSpec { controls.first { $0.trigger == nav.selected } ?? controls[0] }

    var body: some View {
        let trigger = control.trigger
        let row = store.row(for: trigger)
        let defaultID = ControlDefaults.actionID(for: trigger)

        Form {
            Section {
                InspectorHero(control: control, store: store)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0))

            Section {
                ActionPicker(row: row, defaultID: defaultID)

                if row.wrappedValue.supportsMode {
                    Picker("When", selection: row.mode) {
                        Text("Hold").tag(ActivationMode.hold)
                        Text("Toggle").tag(ActivationMode.toggle)
                    }
                    .pickerStyle(.segmented)
                }

                ParameterEditor(row: row, globalSlowPercent: store.config.pointerSpeed.factor * 100, macros: store.config.macroList)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let hint = hint(for: row.wrappedValue, trigger: trigger) { Text(hint) }
                    if control.isCritical && store.config.isCustomised(trigger, in: store.scope) {
                        Label("This replaces \(control.name.lowercased()) on this mouse. Keep another way to click.",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }

            if row.wrappedValue.actionID == ActionCatalog.gesture {
                GestureEditor(row: row)
            }
            if row.wrappedValue.actionID == ActionCatalog.press {
                PressEditor(row: row)
            }

            if store.config.isCustomised(trigger, in: store.scope) {
                Section {
                    Button(store.scope.app == nil ? "Restore Default" : "Use What It Inherits") {
                        store.config.clearOwn(trigger, in: store.scope)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func hint(for row: ButtonRow, trigger: Trigger) -> String? {
        if !store.config.isCustomised(trigger, in: store.scope) {
            if let source = store.config.inheritedSource(for: trigger, in: store.scope) {
                return "Inherited from \(store.name(of: source)). Choose something else to change it for \(store.name(of: store.scope))."
            }
            return "This is the standard behaviour. Choose something else to remap it."
        }
        if row.actionID == ActionCatalog.customShortcut && row.keyCode == nil {
            return "Record a shortcut below. Until you do, this button does nothing."
        }
        if [ActionCatalog.launch, ActionCatalog.shell, ActionCatalog.typeText].contains(row.actionID) && row.target.isEmpty {
            return "Fill in the field below. Until you do, this button does nothing."
        }
        if row.actionID == ActionCatalog.macro && row.target.isEmpty {
            return "Choose a macro below. Until you do, this button does nothing."
        }
        if control.isWheel {
            return "Each notch runs the action once, and the page no longer scrolls for this direction."
        }
        switch row.actionID {
        case ActionCatalog.highlighter:
            return row.mode == .hold
                ? "Hold the button and move the ball. It starts after the activation gate (Effects page). A quick double press switches effect."
                : "Click to turn on or off. Double click switches between spotlight and magnifier. The effect follows the pointer."
        case ActionCatalog.slowPointer:
            return row.mode == .hold ? "Slow while the button is held." : "Press to slow the pointer, press again to restore."
        case ActionCatalog.scrollMode:
            return row.mode == .hold ? "The ball scrolls while the button is held."
                                     : "Click to turn the ball into a scroll wheel, click again to go back."
        case ActionCatalog.gesture:
            return "Hold the button and roll the ball up, down, left or right. A quick press without rolling does the first action below."
        case ActionCatalog.press:
            return "A quick press does one thing. Holding the button for the time below does another, as soon as that time is up."
        case ActionCatalog.haptic:
            return "Buzzes the Spotlight 2 with the chosen pattern. Pick one below, or try them all on the Devices page."
        case ActionCatalog.shell:
            return "Runs with /bin/zsh as you, each time the button is pressed."
        case ActionCatalog.typeText:
            return "Types the text wherever the cursor is."
        case ActionCatalog.macro:
            return control.isWheel
                ? "Plays the macro once for each notch. Macros are made on the Macros page, which is on Home."
                : "Plays the macro when pressed. How it repeats (once, while held, or start and stop) is set in the macro. Macros are made on the Macros page, which is on Home."
        default:
            return nil
        }
    }
}

/// The top of the inspector: which control this is, and whether it has been changed.
private struct InspectorHero: View {
    let control: ControlSpec
    @ObservedObject var store: SettingsStore

    var body: some View {
        let scope = store.scope
        let custom = store.config.isCustomised(control.trigger, in: scope)
        let source = store.config.inheritedSource(for: control.trigger, in: scope)
        let status: String = custom ? "Changed for \(store.name(of: scope))"
            : source.map { "From \(store.name(of: $0))" } ?? "Default"

        HStack(spacing: 12) {
            ControlBadge(control: control, customised: custom, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(control.name).perchFont(.title3, .semibold).lineLimit(2)
                Text(status)
                    .perchFont(.caption, .medium)
                    .foregroundStyle(custom ? Color.material(PerchRoles.accent) : Color.perchSecondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(custom ? AnyShapeStyle(Color.material(PerchRoles.accent).opacity(0.14)) : AnyShapeStyle(.quaternary), in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ActionPicker: View {
    @Binding var row: ButtonRow
    let defaultID: String
    var title = "Action"
    /// The actions inside a gesture or a short/long press cannot themselves be gestures or presses, or macros (a macro must not nest).
    var nested = false
    /// Choices that make no sense for this control (a trackpad gesture is over in an instant, so it cannot be held).
    var hidden: Set<String> = []

    var body: some View {
        Picker(title, selection: $row.actionID) {
            if defaultID == ActionCatalog.none {
                Text("Nothing (default)").tag(ActionCatalog.none)
            }
            ForEach(CatalogCategory.allCases, id: \.self) { category in
                let items = ActionCatalog.entries(in: category).filter { !(nested && ($0.id == ActionCatalog.gesture || $0.id == ActionCatalog.press || $0.id == ActionCatalog.macro)) && !hidden.contains($0.id) }
                if !items.isEmpty {
                    Section(category.title) {
                        ForEach(items) { item in
                            Text(item.id == defaultID ? "\(item.title) (default)" : item.title).tag(item.id)
                        }
                    }
                }
            }
        }
        .pickerStyle(.menu)
        // The form's row title is drawn beside the pop-up but is not its accessibility label (VoiceOver and the shell check found the pop-up unnamed).
        .accessibilityLabel(title)
    }
}

struct ParameterEditor: View {
    @Binding var row: ButtonRow
    let globalSlowPercent: Double
    /// The macros there are, for the "Run a macro" choice. Left empty where a macro cannot be chosen.
    var macros: [PerchMacro] = []

    var body: some View {
        switch row.actionID {
        case ActionCatalog.customShortcut:
            LabeledContent("Shortcut") {
                ShortcutRecorder(keyCode: $row.keyCode, modifiers: $row.modifiers)
            }

        case ActionCatalog.slowPointer:
            let useGlobal = Binding<Bool>(
                get: { row.speedPercent == nil },
                set: { row.speedPercent = $0 ? nil : globalSlowPercent })
            let percent = Binding<Double>(
                get: { row.speedPercent ?? globalSlowPercent },
                set: { row.speedPercent = $0 })
            Toggle("Use the global slow speed (\(Int(globalSlowPercent))%)", isOn: useGlobal)
            if row.speedPercent != nil {
                SliderRow(title: "Speed for this control", value: percent, range: 5...100, step: 1, format: "%.0f%%")
            }

        case ActionCatalog.launch:
            HStack {
                TextField("App, file or web address", text: $row.target)
                Button("Choose…") { chooseApp() }
            }

        case ActionCatalog.shell:
            TextField("Shell command", text: $row.target)
                .font(.system(.body, design: .monospaced))

        case ActionCatalog.typeText:
            TextField("Text to type", text: $row.target)

        case ActionCatalog.haptic:
            HapticPatternChooser(waveform: $row.waveform)

        case ActionCatalog.macro:
            MacroChooser(target: $row.target, macros: macros)

        default:
            EmptyView()
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url { row.target = url.path }
    }
}

// MARK: - Summaries

extension ButtonRow {
    /// A short description for the list and for tooltips.
    var summary: String { summary(macros: []) }

    /// Whether this row plays a macro that is not there (deleted, or not synced yet).
    func macroIsMissing(in macros: [PerchMacro]) -> Bool {
        actionID == ActionCatalog.macro && !target.isEmpty && !macros.contains { $0.id.lowercased() == target.lowercased() }
    }

    /// The same, naming the macro a "Run a macro" row plays.
    func summary(macros: [PerchMacro]) -> String {
        switch actionID {
        case ActionCatalog.macro:
            if target.isEmpty { return "Run a macro (not set)" }
            return macros.first { $0.id.lowercased() == target.lowercased() }.map { "Macro: \($0.name)" } ?? MacroLookup.notFoundTitle
        case ActionCatalog.none:
            return "Nothing"
        case ActionCatalog.highlighter, ActionCatalog.slowPointer, ActionCatalog.scrollMode:
            return "\(ActionCatalog.title(for: actionID)) · \(mode == .hold ? "Hold" : "Toggle")"
        case ActionCatalog.gesture:
            let n = gesture.actions.values.filter { $0.actionID != ActionCatalog.none }.count
            return n == 0 ? "Gesture (nothing set yet)" : "Gesture · \(n) action\(n == 1 ? "" : "s")"
        case ActionCatalog.haptic:
            return "Haptic pulse · \(HapticPattern.named(waveform)?.title ?? "pattern \(waveform)")"
        case ActionCatalog.press:
            let n = press.actions.values.filter { $0.actionID != ActionCatalog.none }.count
            return n == 0 ? "Short / long press (nothing set yet)" : "Short / long press · \(n) action\(n == 1 ? "" : "s")"
        case ActionCatalog.customShortcut:
            return keyCode == nil ? "Keyboard shortcut (not set)" : KeyNames.description(keyCode: keyCode, modifiers: modifiers)
        case ActionCatalog.launch, ActionCatalog.shell, ActionCatalog.typeText:
            let kind = ActionCatalog.title(for: actionID).replacingOccurrences(of: "…", with: "")
            return target.isEmpty ? "\(kind) (not set)" : "\(kind): \(target)"
        default:
            return ActionCatalog.title(for: actionID)
        }
    }
}


// MARK: - Gesture button

/// Hold the button and swipe the ball: four directions plus a plain press, as on Logi's
/// gesture button.
private struct GestureEditor: View {
    @Binding var row: ButtonRow

    private func action(_ key: String) -> Binding<ButtonRow> {
        Binding(get: { row.gesture.row(key) }, set: { row.gesture.actions[key] = $0 })
    }

    var body: some View {
        Section {
            ActionPicker(row: action(GestureSpec.tapKey), defaultID: ActionCatalog.none, title: "Action", nested: true)
            ParameterEditor(row: action(GestureSpec.tapKey), globalSlowPercent: 30)
        } header: {
            Text("Press Without Swiping")
        } footer: {
            Text("What a quick press does. Choose Back or Forward here to keep the button's normal job.")
        }

        ForEach(GestureDirection.allCases, id: \.self) { d in
            Section("Swipe \(d.arrow) \(d.title)") {
                ActionPicker(row: action(d.rawValue), defaultID: ActionCatalog.none, title: "Action", nested: true)
                ParameterEditor(row: action(d.rawValue), globalSlowPercent: 30)
            }
        }

        Section {
            SliderRow(title: "Distance for a swipe", value: $row.gesture.threshold, range: 30...400, step: 5,
                      format: "%.0f counts",
                      help: "How far the ball must roll. Lower is easier to trigger.")
            Toggle("Hold the pointer still while swiping", isOn: $row.gesture.freezePointer)
            Toggle("Show the trail and what will happen", isOn: $row.gesture.showFeedback)
        } header: {
            Text("Gesture Settings")
        } footer: {
            Text(row.gesture.showFeedback
                 ? "The swipe is previewed and runs when you let go. Rolling out and straight back cancels it."
                 : "The action runs the moment the swipe is long enough, without waiting for you to let go.")
        }
    }
}


// MARK: - Short press and long press

/// One control, two jobs: what a quick press does and what holding it does.
private struct PressEditor: View {
    @Binding var row: ButtonRow

    private func action(_ key: String) -> Binding<ButtonRow> {
        Binding(get: { row.press.row(key) }, set: { row.press.actions[key] = $0 })
    }

    var body: some View {
        Section("Short Press") {
            ActionPicker(row: action(PressSpec.shortKey), defaultID: ActionCatalog.none, title: "Action", nested: true)
            ParameterEditor(row: action(PressSpec.shortKey), globalSlowPercent: 30)
        }
        Section("Long Press") {
            ActionPicker(row: action(PressSpec.longKey), defaultID: ActionCatalog.none, title: "Action", nested: true)
            ParameterEditor(row: action(PressSpec.longKey), globalSlowPercent: 30)
        }
        Section {
            SliderRow(title: "Hold for", value: $row.press.longPressSeconds, range: 0.2...1.5, step: 0.05,
                      format: "%.2f s", help: "How long the button must be held to count as a long press.")
        } header: {
            Text("Press Settings")
        }
    }
}

/// Takes a view out of the keyboard's Tab loop while `active`, and leaves it exactly as it was otherwise (no extra focus wrapper).
private struct OutOfKeyLoop: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.focusable(false) } else { content }
    }
}
