import AppKit
import RemapperCore
import SwiftUI

// The Buttons page in Material 3 Expressive (Task 13): the mouse on a stage (a rounded card on the low container with a soft wash of the primary
// colour behind the artwork, its pins solid badges), the controls as a roving list beside it (one Tab stop; the arrows choose; the chosen one is the
// selected item, secondary container, large corners), and the chosen control's detail in the shell's supporting pane or side sheet as Material
// sections. The colour goes where it means something: a changed control's badge (primary container), the chosen pin (primary), the selected row.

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
            if store.mouseAssistantRunning, (store.scope.device ?? .istPro).isElecom {
                ConflictCard(text: "ELECOM Mouse Assistant is running. It takes the same buttons, so a press can do its action as well as Perch's (a button set to a screenshot has been seen to open 1Password's Quick Access too). To stop it coming back, turn it off under System Settings > General > Login Items & Extensions > Allow in the Background.",
                             actionTitle: "Quit Mouse Assistant") { MouseAssistant.quit() }
            }
            MouseDiagram(layout: layout, store: store, selected: nav.selected)
        }
        .padding(compact ? 16 : 24)
        .frame(maxWidth: .infinity)
        .background { StageBackdrop() }
        .padding(compact ? 12 : 16)
    }

    private func controlList(_ layout: DeviceLayout) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ControlListHeader(layout: layout, store: store)
            ControlList(controls: layout.controls, store: store, nav: nav, scrolls: !compact)
            ModifierBindingsSection(store: store, controls: layout.controls)
        }
    }

    var body: some View {
        let layout = store.layout
        Group {
            if compact {
                // A narrow window: the picture on top (it keeps its size), the list under it, and the page scrolls.
                ScrollView {
                    VStack(spacing: 0) {
                        stage(layout).frame(height: 440)
                        controlList(layout).padding(.horizontal, 12).padding(.bottom, 16)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    stage(layout)
                    controlList(layout).frame(width: 320).padding(.trailing, 12)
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

/// Logi Options+ and Perch cannot both run the Logitech buttons. Home's tonal attention card (the conflict tone), with how to stop it under a disclosure.
/// Actions for a button or the wheel while modifier keys are held, for the page's device and app.
private struct ModifierBindingsSection: View {
    @ObservedObject var store: SettingsStore
    let controls: [ControlSpec]
    @State private var adding = false
    @State private var keys: Set<String> = []
    @State private var hold: Trigger?
    @State private var trigger = Trigger(.hidBit, 3)
    @State private var row = ButtonRow()

    private static let symbols = ["control": "⌃", "option": "⌥", "shift": "⇧", "command": "⌘"]

    // Only controls Perch sees while they keep their normal job: the rest would be dead without the keys.
    private var usable: [ControlSpec] {
        controls.filter { $0.trigger.kind == .wheel || ($0.trigger.kind == .hidBit && (2...4).contains($0.trigger.value)) }
    }

    private func here(_ b: ModifierBinding) -> Bool { b.device == store.scope.device && b.app == store.scope.app }

    private func title(_ b: ModifierBinding) -> String {
        let held = ModifierBinding.names.filter(b.modifiers.contains).compactMap { Self.symbols[$0] }.joined()
        let control = controls.first { $0.trigger == b.trigger }?.name ?? "\(b.trigger.kind) \(b.trigger.value)"
        let action = ButtonRow(action: b.action).summary(macros: store.config.macroList)
        if let hold = b.hold { return "Hold \(controls.first { $0.trigger == hold }?.name ?? "button \(hold.value + 1)") + \(control): \(action)" }
        return "\(held) \(control): \(action)"
    }

    // Either keys or a held button, never both, and a button cannot be held for itself.
    private var canSave: Bool { keys.isEmpty == (hold != nil) && hold != trigger }

    private func save() {
        var scratch = AppConfig(bindings: [])
        scratch.setRow(row, for: trigger)
        guard let action = scratch.bindings.first?.action, canSave else { return }
        var list = (store.config.modifierBindings ?? []).filter { !(here($0) && $0.trigger == trigger && Set($0.modifiers) == keys && $0.hold == hold) }
        list.append(ModifierBinding(trigger: trigger, modifiers: ModifierBinding.names.filter(keys.contains), action: action,
                                    device: store.scope.device, app: store.scope.app, hold: hold))
        store.config.modifierBindings = list
        adding = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("With modifier keys or a held button").font(.headline)
            Text("A held button does its own action only when you let it go, as a single press.").font(.caption).foregroundStyle(.secondary)
            ForEach(Array((store.config.modifierBindings ?? []).enumerated()).filter { here($0.element) }, id: \.offset) { index, binding in
                HStack {
                    Text(title(binding))
                    Spacer()
                    Button("Remove") { store.config.modifierBindings?.remove(at: index) }
                }
            }
            Button("Add…") { keys = []; hold = nil; row = ButtonRow(); trigger = usable.first?.trigger ?? trigger; adding = true }
                .disabled(usable.isEmpty)
        }
        .padding(12)
        .popover(isPresented: $adding) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ForEach(ModifierBinding.names, id: \.self) { name in
                        Toggle(Self.symbols[name] ?? name, isOn: Binding(
                            get: { keys.contains(name) },
                            set: { if $0 { keys.insert(name) } else { keys.remove(name) } }))
                            .toggleStyle(.button)
                    }
                }
                Picker("While holding", selection: $hold) {
                    Text("No button").tag(Trigger?.none)
                    ForEach(usable.filter { $0.trigger.kind == .hidBit }, id: \.trigger) { Text($0.name).tag(Trigger?.some($0.trigger)) }
                }
                Picker("Control", selection: $trigger) {
                    ForEach(usable, id: \.trigger) { Text($0.name).tag($0.trigger) }
                }
                ActionPicker(row: $row, defaultID: ActionCatalog.none, nested: true, hidden: [ActionCatalog.ring], isTrackball: store.scope.device?.isTrackball ?? true)
                if ParameterEditor.hasContent(row.actionID) {
                    ParameterEditor(row: $row, globalSlowPercent: store.config.pointerSpeed.factor * 100, macros: store.config.macroList, material: true)
                }
                Button("Save", action: save).disabled(!canSave || row.actionID == ActionCatalog.none)
            }
            .padding()
            .frame(width: 340)
        }
    }
}

private struct OptionsPlusWarning: View {
    @State private var showHow = false
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ConflictCard(text: "Logi Options+ is running. It takes over the same buttons, so each press would do both its action and Perch's. Quit it to let Perch run your Logitech devices.")
            DisclosureGroup("How to stop it", isExpanded: $showHow) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Quit it for now, in Terminal:")
                    Text("launchctl bootout gui/$(id -u)/com.logi.cp-dev-mgr")
                        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Text("To stop it starting at every login, turn off Logi Options+ under System Settings > General > Login Items & Extensions.")
                }
                .font(interfaceFont.materialFont(.bodySmall))
                .foregroundStyle(.material(.onSurfaceVariant))
            }
            .font(interfaceFont.materialFont(.labelLarge))
            .foregroundStyle(.material(.onSurface))
            .padding(.horizontal, 8)
        }
    }
}

private struct DeviceHeader: View {
    let name: String
    let summary: String
    let connected: Bool
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(interfaceFont.materialFont(.headlineSmall))
                .foregroundStyle(.material(.onSurface))
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                Circle().fill(.material(connected ? DeviceMaterialMetrics.connectedDot : DeviceMaterialMetrics.awayDot)).frame(width: 8, height: 8)
                Text(summary).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant))
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// The stage under the mouse: a rounded card on the low container, with a soft wash of the primary container behind where the artwork stands, so the
/// page has its colour without the colour sitting on any text.
struct StageBackdrop: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DeviceMaterialMetrics.stageCorner.radius(forHeight: 0), style: .continuous)
        ZStack {
            shape.fill(.material(DeviceMaterialMetrics.stage))
            RadialGradient(colors: [Color.material(.primaryContainer).opacity(0.85), Color.material(.primaryContainer).opacity(0)],
                           center: UnitPoint(x: 0.5, y: 0.62), startRadius: 0, endRadius: 340)
                .clipShape(shape)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The number or symbol that names a control, here and on its pin: the standard tone while it is its default, primary container once changed.
struct ControlBadge: View {
    let control: ControlSpec
    let customised: Bool
    var size: CGFloat = 26

    var body: some View {
        let tone: ControlBadgeTone = customised ? .changed : .standard
        ZStack {
            Circle().fill(.material(tone.container))
            Group {
                if let l = control.label { Text(l) }
                else if let s = control.symbol { Image(systemName: s) }
            }
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.material(tone.content))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct ControlListHeader: View {
    let layout: DeviceLayout
    @ObservedObject var store: SettingsStore
    @PerchTypeface private var interfaceFont

    var body: some View {
        let custom = layout.controls.filter { store.config.isCustomised($0.trigger, in: store.scope) }.count
        let chip = custom == 0 ? DeviceMaterialMetrics.defaultChip : DeviceMaterialMetrics.changedChip
        HStack {
            Text("\(layout.controls.count) controls")
                .font(interfaceFont.materialFont(.titleMedium)).foregroundStyle(.material(.onSurface))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Text(custom == 0 ? "All default" : "\(custom) changed")
                .font(interfaceFont.materialFont(.labelLarge))
                .foregroundStyle(.material(chip.label))
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(.material(chip.container), in: Capsule())
        }
        .padding(.horizontal, 8).padding(.top, 20).padding(.bottom, 12)
        .accessibilityElement(children: .combine)
    }
}

/// The controls as a Material list that is ONE Tab stop: the chosen control holds it (and its focus ring), Up and Down (and Home, End) choose the next,
/// a click chooses, as the native list did. VoiceOver reads each row as a button with the control's name, what it does, and whether it is chosen; its
/// press chooses it.
private struct ControlList: View {
    let controls: [ControlSpec]
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    let scrolls: Bool
    @FocusState private var focused: Trigger?

    private var selectedIndex: Int { controls.firstIndex { $0.trigger == nav.selected } ?? 0 }

    private func choose(_ index: Int, focus: Bool) {
        guard controls.indices.contains(index) else { return }
        nav.selected = controls[index].trigger
        if focus { DispatchQueue.main.async { focused = controls[index].trigger } }
    }

    private var rows: some View {
        VStack(spacing: MaterialListMetrics.segmentedGap) {
            ForEach(Array(controls.enumerated()), id: \.element.id) { index, control in
                ControlListRow(control: control, store: store, isSelected: control.trigger == nav.selected,
                               isFocused: focused == control.trigger, index: index, count: controls.count)
                    .id(control.trigger)
                    .contentShape(Rectangle())
                    .onTapGesture { choose(index, focus: true) }
                    // Only the chosen row is a Tab stop; while the side sheet shows over the page, none is (Tab stays in the sheet).
                    .focusable(control.trigger == nav.selected && !nav.detailOpen)
                    .focused($focused, equals: control.trigger)
                    .focusEffectDisabled()
                    .accessibilityAction { choose(index, focus: false) }
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { press in
            let from = selectedIndex
            let to: Int
            switch press.key {
            case .upArrow: to = max(from - 1, 0)
            case .downArrow: to = min(from + 1, controls.count - 1)
            case .home: to = 0
            default: to = controls.count - 1
            }
            choose(to, focus: true)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Controls")
    }

    var body: some View {
        if scrolls {
            ScrollViewReader { proxy in
                ScrollView { rows.padding(.bottom, 16) }
                    .onChange(of: nav.selected) { _, now in withAnimation(nil) { proxy.scrollTo(now) } }
            }
        } else {
            rows
        }
    }
}

private struct ControlListRow: View {
    let control: ControlSpec
    @ObservedObject var store: SettingsStore
    let isSelected: Bool
    let isFocused: Bool
    let index: Int
    let count: Int
    @State private var hovering = false
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let scope = store.scope
        let row = store.config.row(for: control.trigger, in: scope)
        let custom = store.config.isCustomised(control.trigger, in: scope)
        let source = store.config.inheritedSource(for: control.trigger, in: scope)
        let summary = row.summary(macros: store.config.macroList)
        let missing = row.macroIsMissing(in: store.config.macroList)
        let line = custom ? summary : source.map { "\(summary) · from \(store.name(of: $0))" } ?? "\(summary) · default"
        let colours = MaterialListMetrics.colours(tier: .standard, selected: isSelected, disabled: false)
        let corners = MaterialListMetrics.corners(index: index, count: count, selected: isSelected)
        let h = MaterialListMetrics.minimumHeight(lines: 2)
        let top = corners.top.radius(forHeight: h), bottom = corners.bottom.radius(forHeight: h)
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top))
        HStack(spacing: 14) {
            ControlBadge(control: control, customised: custom, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(control.name).font(interfaceFont.materialFont(.bodyLarge)).foregroundStyle(material.color(colours.headline))
                HStack(spacing: 4) {
                    if missing { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(isSelected ? material.color(colours.supporting) : material.color(DeviceMaterialMetrics.warningText)) }
                    Text(line).lineLimit(1).foregroundStyle(material.color(colours.supporting))
                }
                .font(interfaceFont.materialFont(.bodyMedium))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: h, alignment: .leading)
        .background(shape.fill(material.color(colours.container)))
        .overlay { shape.fill(material.color(colours.layer)).opacity(MaterialStateLayer.opacity(hovered: hovering, focused: isFocused, pressed: false)).allowsHitTesting(false) }
        .overlay {
            if isFocused {
                shape.inset(by: MaterialStateLayer.focusRingOffset)
                    .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
            }
        }
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : PerchMotion.animation(.fastSpatial), value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(control.name)
        .accessibilityValue(missing ? "\(line). The macro is missing" : line)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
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
        let customised = store.config.isCustomised(trigger, in: store.scope)

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                InspectorHero(control: control, store: store)

                VStack(alignment: .leading, spacing: 8) {
                    MaterialListSection(title: "What it does") {
                        MaterialListBlock(spacing: 6) {
                            Text("Action").accessibilityHidden(true)
                            // A control that is over in an instant (a wheel notch, a thumb wheel step) cannot hold a ring open, so it is not offered
                            // (unless one is already set there, which stays shown so the pop-up still has its selection).
                            let noRing: Set<String> = ActionsRingSpec.canOpen(from: trigger) || row.wrappedValue.actionID == ActionCatalog.ring ? [] : [ActionCatalog.ring]
                            // No device chosen (the everything scope) keeps today's wording: a gesture there is the ball's.
                            ActionPicker(row: row, defaultID: defaultID, hidden: noRing, showsTitle: false, isTrackball: store.scope.device?.isTrackball ?? true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if row.wrappedValue.supportsMode {
                            MaterialChoiceItem(title: "When", choices: [(ActivationMode.hold, "Hold"), (ActivationMode.toggle, "Toggle")], selection: row.mode)
                        }
                        if ParameterEditor.hasContent(row.wrappedValue.actionID) {
                            ParameterEditor(row: row, globalSlowPercent: store.config.pointerSpeed.factor * 100, macros: store.config.macroList, material: true)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if let hint = hint(for: row.wrappedValue, trigger: trigger) { MaterialRowNote(text: hint) }
                        if control.isCritical && customised {
                            MaterialRowNote(text: "This replaces \(control.name.lowercased()) on this mouse. Keep another way to click.", warning: true)
                        }
                    }
                    .padding(.horizontal, MaterialListMetrics.leadingSpace)
                }

                if row.wrappedValue.actionID == ActionCatalog.gesture {
                    GestureEditor(row: row)
                }
                if row.wrappedValue.actionID == ActionCatalog.press {
                    PressEditor(row: row)
                }
                if row.wrappedValue.actionID == ActionCatalog.ring {
                    RingEditor(row: row, store: store, trigger: trigger)
                }

                if customised {
                    MaterialButton(title: store.scope.app == nil ? "Restore Default" : "Use What It Inherits", systemImage: "arrow.uturn.backward", style: .tonal) {
                        store.config.clearOwn(trigger, in: store.scope)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
    }

    private func hint(for row: ButtonRow, trigger: Trigger) -> String? {
        if !store.config.isCustomised(trigger, in: store.scope) {
            if let source = store.config.inheritedSource(for: trigger, in: store.scope) {
                return "Inherited from \(store.name(of: source)). Choose something else to change it for \(store.name(of: store.scope))."
            }
            return "This is the standard behaviour. Choose something else to remap it."
        }
        if row.actionID == ActionCatalog.customShortcut && row.keyCode == nil {
            return "Record a shortcut above. Until you do, this button does nothing."
        }
        if [ActionCatalog.launch, ActionCatalog.shell, ActionCatalog.typeText].contains(row.actionID) && row.target.isEmpty {
            return "Fill in the field above. Until you do, this button does nothing."
        }
        if row.actionID == ActionCatalog.macro && row.target.isEmpty {
            return "Choose a macro above. Until you do, this button does nothing."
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
            return row.gesture.style == .mouse
                ? "Hold the button and move the mouse up, down, left or right. Keep moving to repeat. A quick press without moving does the first action below."
                : "Hold the button and roll the ball up, down, left or right. A quick press without rolling does the first action below."
        case ActionCatalog.press:
            return "A quick press does one thing. Holding the button for the time below does another, as soon as that time is up."
        case ActionCatalog.ring:
            return "Hold the button, move towards a slot and let go to run it. Let go in the middle to cancel."
        case ActionCatalog.haptic:
            return "Buzzes the Spotlight 2 with the chosen pattern. Pick one above, or try them all on the Devices page."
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

/// The top of the detail: the control's badge, large, and whether it has been changed (the pane's title already names it). The badge is primary container
/// once the control is changed, so the detail says it as the list and the pin do.
private struct InspectorHero: View {
    let control: ControlSpec
    @ObservedObject var store: SettingsStore
    @PerchTypeface private var interfaceFont

    var body: some View {
        let scope = store.scope
        let custom = store.config.isCustomised(control.trigger, in: scope)
        let source = store.config.inheritedSource(for: control.trigger, in: scope)
        let status: String = custom ? "Changed for \(store.name(of: scope))"
            : source.map { "From \(store.name(of: $0))" } ?? "Default"
        let summary = store.config.row(for: control.trigger, in: scope).summary(macros: store.config.macroList)
        let chip = custom ? DeviceMaterialMetrics.changedChip : DeviceMaterialMetrics.defaultChip

        HStack(spacing: 16) {
            ControlBadge(control: control, customised: custom, size: 64)
            VStack(alignment: .leading, spacing: 6) {
                Text(summary).font(interfaceFont.materialFont(.titleMedium)).foregroundStyle(.material(.onSurface)).lineLimit(2)
                Text(status)
                    .font(interfaceFont.materialFont(.labelLarge))
                    .foregroundStyle(.material(chip.label))
                    .padding(.horizontal, 12).frame(minHeight: 28)
                    .background(.material(chip.container), in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(control.name), \(status)")
        .accessibilityValue(summary)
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
    /// False where the row draws the title itself (the Buttons page's Material detail). The Trackpad and Macros pages keep the pop-up's own title.
    var showsTitle = true
    /// Whether the device this row belongs to is a trackball. Only the gesture's wording changes: a mouse holds and swipes, a trackball swipes the ball.
    var isTrackball = true
    @Environment(\.hapticOffered) private var hapticOffered

    /// What the pop-up calls a choice. The gesture is the one that reads differently by device; the catalogue's own title is the trackball's.
    static func title(of item: CatalogEntry, isTrackball: Bool) -> String {
        item.id == ActionCatalog.gesture && !isTrackball ? "Gesture (hold and swipe)…" : item.title
    }

    /// Choosing Haptic pulse starts it on a pattern a connected device can play (Light tap on an MX Master 4, which has no Deep breath).
    private var actionID: Binding<String> {
        Binding(get: { row.actionID }, set: { id in
            if id == ActionCatalog.haptic, row.actionID != id { row.waveform = HapticPattern.startingID(current: row.waveform, offered: hapticOffered) }
            // A row that has never been a ring starts it on the Options+ actions; one that was keeps what it was set to.
            if id == ActionCatalog.ring, row.ring.slots.isEmpty { row.ring = .defaults }
            // A mouse's gesture starts as Options+ sets one up (Window navigation, 120 counts, no trail). A row that already has a gesture keeps it.
            if id == ActionCatalog.gesture, row.actionID != id, !isTrackball, row.gesture == ButtonRow.GestureRows() { row.gesture = .mouseDefaults() }
            row.actionID = id
        })
    }

    /// The choices the pop-up lists under `category` (the accessibility check reads the same list, as a SwiftUI pop-up's items are not in the tree until it opens).
    static func items(in category: CatalogCategory, nested: Bool, hidden: Set<String>) -> [CatalogEntry] {
        ActionCatalog.entries(in: category).filter { !(nested && ($0.id == "pushToTalk" || $0.id == "pushToMute" || $0.id == ActionCatalog.gesture || $0.id == ActionCatalog.press || $0.id == ActionCatalog.ring || $0.id == ActionCatalog.macro)) && !hidden.contains($0.id) }
    }

    var body: some View {
        // The native pop-up stays: the catalogue is long and grouped by kind, which the Material menu has no headings for.
        Picker(showsTitle ? title : "", selection: actionID) {
            if defaultID == ActionCatalog.none {
                Text("Nothing (default)").tag(ActionCatalog.none)
            }
            ForEach(CatalogCategory.allCases, id: \.self) { category in
                let items = Self.items(in: category, nested: nested, hidden: hidden)
                if !items.isEmpty {
                    Section(category.title) {
                        ForEach(items) { item in
                            let name = Self.title(of: item, isTrackball: isTrackball)
                            Text(item.id == defaultID ? "\(name) (default)" : name).tag(item.id)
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

/// What an action needs filled in (a shortcut, a speed, an app, a command, words, a pattern, a macro). Native rows by default (the Trackpad page's
/// form and the Macros page's step editor); `material: true` draws it as one Material list item, for the Buttons page's detail.
struct ParameterEditor: View {
    @Binding var row: ButtonRow
    let globalSlowPercent: Double
    /// The macros there are, for the "Run a macro" choice. Left empty where a macro cannot be chosen.
    var macros: [PerchMacro] = []
    /// The Material item (Buttons page) instead of the native rows.
    var material = false

    /// Whether the action has anything to fill in (so a section does not get an empty item).
    static func hasContent(_ actionID: String) -> Bool {
        [ActionCatalog.customShortcut, ActionCatalog.slowPointer, ActionCatalog.launch, ActionCatalog.shell, ActionCatalog.typeText,
         ActionCatalog.haptic, ActionCatalog.macro].contains(actionID)
    }

    var body: some View {
        if material { materialBody } else { nativeBody }
    }

    @ViewBuilder private var nativeBody: some View {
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

    @ViewBuilder private var materialBody: some View {
        switch row.actionID {
        case ActionCatalog.customShortcut:
            MaterialListBlock(spacing: 6) {
                Text("Shortcut").accessibilityHidden(true)
                ShortcutRecorder(keyCode: $row.keyCode, modifiers: $row.modifiers, material: true)
            }

        case ActionCatalog.slowPointer:
            let useGlobal = Binding<Bool>(
                get: { row.speedPercent == nil },
                set: { row.speedPercent = $0 ? nil : globalSlowPercent })
            let percent = Binding<Double>(
                get: { row.speedPercent ?? globalSlowPercent },
                set: { row.speedPercent = $0 })
            MaterialListBlock(spacing: 10) {
                let title = "Use the global slow speed (\(Int(globalSlowPercent))%)"
                HStack {
                    Text(title).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    MaterialSwitch(isOn: useGlobal, label: title)
                }
                if row.speedPercent != nil {
                    HStack {
                        Text("Speed for this control")
                        Spacer()
                        TypeableValue(title: "Speed for this control", value: percent.wrappedValue, range: 5...100, step: 1, format: "%.0f%%") { percent.wrappedValue = $0 }
                    }
                    MaterialSlider(value: percent, in: 5...100, step: 1, label: "Speed for this control", valueLabel: { String(format: "%.0f%%", $0) })
                }
            }

        case ActionCatalog.launch:
            MaterialListBlock(spacing: 8) {
                MaterialTextField(text: $row.target, label: "App, file or web address", style: .outlined)
                MaterialButton(title: "Choose…", systemImage: "folder", style: .tonal) { chooseApp() }
            }

        case ActionCatalog.shell:
            MaterialListBlock { MaterialTextField(text: $row.target, label: "Shell command", style: .outlined).monospaced() }

        case ActionCatalog.typeText:
            MaterialListBlock { MaterialTextField(text: $row.target, label: "Text to type", style: .outlined) }

        case ActionCatalog.haptic:
            MaterialListBlock { HapticPatternChooser(waveform: $row.waveform) }

        case ActionCatalog.macro:
            MaterialListBlock { MacroChooser(target: $row.target, macros: macros) }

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
        case ActionCatalog.ring:
            return ActionsRingSpec.summary(actions: ring.slots.filter { $0.actionID != ActionCatalog.none && $0.actionID != ActionCatalog.disable }.count)
        case ActionCatalog.customShortcut:
            if keyCode == nil, let mac = WindowsShortcut.parse(target) { return KeyNames.description(keyCode: mac.keyCode, modifiers: mac.modifiers) }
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

/// Hold the button and swipe: four directions plus a plain press, as on Logi's gesture button. It behaves like a mouse's gesture (continuous: it
/// repeats while you keep moving, with presets and a speed) or a trackball's (one swipe at a time, judged whole, with the trail). Choosing the style
/// changes the style and nothing else, so the five actions are kept; the rows that only one style has come and go beneath the choice, and the choice
/// itself stays where it is, so keyboard focus is not disturbed.
private struct GestureEditor: View {
    @Binding var row: ButtonRow
    /// Set when Custom is chosen while a preset still matches the five actions, so the menu says what was chosen. Editing any action clears it (it is
    /// Custom then anyway).
    @State private var customChosen = false

    private func action(_ key: String) -> Binding<ButtonRow> {
        Binding(get: { row.gesture.row(key) }, set: { row.gesture.actions[key] = $0 })
    }

    private var style: Binding<GestureStyle> {
        Binding(get: { row.gesture.style }, set: { row.gesture.style = $0 })
    }

    /// The preset the five actions amount to; choosing one fills them, and editing any one of them makes it Custom (`GestureRows.preset` is worked out from the rows).
    private var preset: Binding<GesturePreset> {
        Binding(get: { customChosen ? .custom : row.gesture.preset },
                set: { chosen in customChosen = chosen == .custom; row.gesture.apply(chosen) })
    }

    /// Speed is the distance turned round (`GestureSpeed`): a longer swipe is slower.
    private var speed: Binding<Int> {
        Binding(get: { Int(row.gesture.threshold.rounded()) }, set: { row.gesture.threshold = Double($0) })
    }

    @ViewBuilder private func step(_ title: String, _ key: String, footer: String? = nil) -> some View {
        MaterialSettingsSection(title, footer: footer) {
            MaterialListBlock(spacing: 6) {
                Text("Action").accessibilityHidden(true)
                ActionPicker(row: action(key), defaultID: ActionCatalog.none, title: "Action", nested: true, showsTitle: false)
            }
            if ParameterEditor.hasContent(action(key).wrappedValue.actionID) { ParameterEditor(row: action(key), globalSlowPercent: 30, material: true) }
        }
    }

    private var settingsFooter: String {
        switch (row.gesture.style, row.gesture.showFeedback) {
        case (.mouse, false): return "The action runs as soon as you have moved far enough, and again while you keep moving."
        case (.mouse, true): return "The swipe is previewed and runs once when you let go. It does not repeat while the trail is on."
        case (.ball, true): return "The swipe is previewed and runs when you let go. Rolling out and straight back cancels it."
        case (.ball, false): return "The action runs the moment the swipe is long enough, without waiting for you to let go."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            MaterialSettingsSection(nil, footer: row.gesture.style == .mouse
                 ? "Holding and moving swipes, and keeps swiping while you keep moving."
                 : "One swipe runs one action. Roll the ball again for the next.") {
                MaterialRadioChoiceItem(title: "Behaves like",
                                        choices: [(GestureStyle.mouse, "Mouse (hold and swipe, repeats)"), (GestureStyle.ball, "Trackball (one swipe at a time)")],
                                        selection: style)
                if row.gesture.style == .mouse {
                    // Its own line under the headline: the pane is narrow and "Application navigation" does not fit beside one.
                    MaterialListBlock(spacing: 6) {
                        Text("Preset").accessibilityHidden(true)
                        MaterialMenu(label: "Preset", items: GesturePreset.allCases.map { MaterialMenuItem(id: $0, title: $0.title) }, selection: preset, width: 220)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            step("Press without swiping", GestureSpec.tapKey, footer: "What a quick press does. Choose Back or Forward here to keep the button's normal job.")
            ForEach(GestureDirection.allCases, id: \.self) { d in step("Swipe \(d.arrow) \(d.title)", d.rawValue) }
            MaterialSettingsSection("Gesture settings", footer: settingsFooter) {
                if row.gesture.style == .mouse {
                    MaterialChoiceSliderItem(title: "Speed", choices: GestureSpeed.thresholds, value: speed,
                                             help: "How far you move for one swipe. Slow needs a longer move, Fast a shorter one.",
                                             label: GestureSpeed.label(forThreshold:), spoken: GestureSpeed.label(forThreshold:))
                } else {
                    MaterialSliderItem(title: "Distance for a swipe", value: $row.gesture.threshold, range: 30...400, step: 5,
                                       format: "%.0f counts", help: "How far the ball must roll. Lower is easier to trigger.")
                }
                MaterialSwitchItem("Hold the pointer still while swiping", isOn: $row.gesture.freezePointer)
                MaterialSwitchItem("Show the trail and what will happen", isOn: $row.gesture.showFeedback)
            }
        }
        .onChange(of: row.gesture.actions) { _, _ in if row.gesture.preset == .custom { customChosen = false } }
    }
}


// MARK: - Short press and long press

/// One control, two jobs: what a quick press does and what holding it does.
private struct PressEditor: View {
    @Binding var row: ButtonRow

    private func action(_ key: String) -> Binding<ButtonRow> {
        Binding(get: { row.press.row(key) }, set: { row.press.actions[key] = $0 })
    }

    @ViewBuilder private func step(_ title: String, _ key: String) -> some View {
        MaterialSettingsSection(title) {
            MaterialListBlock(spacing: 6) {
                Text("Action").accessibilityHidden(true)
                ActionPicker(row: action(key), defaultID: ActionCatalog.none, title: "Action", nested: true, showsTitle: false)
            }
            if ParameterEditor.hasContent(action(key).wrappedValue.actionID) { ParameterEditor(row: action(key), globalSlowPercent: 30, material: true) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            step("Short press", PressSpec.shortKey)
            step("Long press", PressSpec.longKey)
            MaterialSettingsSection("Press settings") {
                MaterialSliderItem(title: "Hold for", value: $row.press.longPressSeconds, range: 0.2...1.5, step: 0.05,
                                   format: "%.2f s", help: "How long the button must be held to count as a long press.")
            }
        }
    }
}


// MARK: - Actions Ring

/// Hold the button, flick towards a slot, let go to run it (MX4 Task 19): a small picture of where the slots sit, then each slot as a section with the
/// shared action picker (the kinds a slot may not hold left out; a macro is allowed) and a Remove button, then Add Slot. A ring always keeps one slot,
/// so the last slot's Remove is held back; it holds at most `ActionsRingSpec.maxSlots`, so Add Slot is held back at eight. Remove offers Undo through the
/// snackbar, which puts the slot back in the scope it was removed from even if the scope menu has moved on since.
struct RingEditor: View {
    @Binding var row: ButtonRow
    @ObservedObject var store: SettingsStore
    let trigger: Trigger

    /// What a slot's picker leaves out: a gesture, a short and long press and a ring (which `ActionsRingSpec.allowedInSlot` refuses), and any catalogue
    /// action whose kind a slot may not hold. A macro stays: a slot runs it as the engine runs any other (`allowMacro: true`).
    static let hiddenInSlot: Set<String> = Set([ActionCatalog.gesture, ActionCatalog.press, ActionCatalog.ring, "pushToTalk", "pushToMute"]).union(ActionCatalog.entries.compactMap { e in
        e.spec.map { ActionsRingSpec.allowedInSlot($0.kind) ? nil : e.id } ?? nil
    })

    /// The ids a slot's picker lists, in order (for the accessibility check).
    static var offeredInSlot: [String] { CatalogCategory.allCases.flatMap { ActionPicker.items(in: $0, nested: false, hidden: hiddenInSlot).map(\.id) } }

    /// "Slot 1 (top)", "Slot 2": the words above each slot's picker.
    static func title(_ index: Int) -> String { index == 0 ? "Slot 1 (top)" : "Slot \(index + 1)" }

    private var count: Int { row.ring.slots.count }

    private func slot(_ index: Int) -> Binding<ButtonRow> {
        Binding(get: { row.ring.slots.indices.contains(index) ? row.ring.slots[index] : ButtonRow(actionID: ActionCatalog.disable) },
                set: { if row.ring.slots.indices.contains(index) { row.ring.slots[index] = $0 } })
    }

    /// A new slot does nothing yet. It is made as Do nothing (disable), which is what an empty slot reads back as from the file, so the editor never
    /// shows a change that is not there.
    private func addSlot() {
        guard count < ActionsRingSpec.maxSlots else { return }
        row.ring.slots.append(ButtonRow(actionID: ActionCatalog.disable))
    }

    private func remove(_ index: Int) {
        guard count > 1, row.ring.slots.indices.contains(index) else { return }
        let removed = row.ring.slots.remove(at: index)
        // The scope is taken now: `row` reads and writes whatever scope is chosen when it is used, and the scope menu sits beside the editor.
        let scope = store.scope, trigger = trigger, store = store
        ToastCenter.shared.offerUndo("Removed \(Self.title(index).lowercased())", symbol: "minus.circle") {
            var now = store.config.row(for: trigger, in: scope)
            guard store.config.isCustomised(trigger, in: scope), now.actionID == ActionCatalog.ring, now.ring.slots.count < ActionsRingSpec.maxSlots else { return }
            now.ring.slots.insert(removed, at: min(index, now.ring.slots.count))
            store.config.setRow(now, for: trigger, in: scope)
        }
    }

    @ViewBuilder private func slotSection(_ index: Int) -> some View {
        let s = slot(index)
        MaterialSettingsSection(Self.title(index)) {
            MaterialListBlock(spacing: 6) {
                HStack(spacing: 8) {
                    // Named for its slot and what it does, so eight pickers never share a name; the words above it are the section heading.
                    ActionPicker(row: s, defaultID: "", title: "\(Self.title(index)), \(s.wrappedValue.summary(macros: store.config.macroList))", hidden: Self.hiddenInSlot, showsTitle: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    MaterialButton(title: "Remove", systemImage: "minus.circle", style: .text) { remove(index) }
                        .accessibilityLabel("Remove \(Self.title(index))")
                        .disabled(count <= 1)
                }
            }
            if ParameterEditor.hasContent(s.wrappedValue.actionID) {
                ParameterEditor(row: s, globalSlowPercent: store.config.pointerSpeed.factor * 100, macros: store.config.macroList, material: true)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            MaterialSettingsSection("Actions Ring") {
                MaterialListBlock(spacing: 8) {
                    HStack(spacing: 16) {
                        RingSlotDiagram(count: count)
                        Text("\(count) of \(ActionsRingSpec.maxSlots) slots, clockwise from the top.").fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
            .searchAnchor("device.actions-ring")
            ForEach(0..<count, id: \.self) { index in slotSection(index) }
            MaterialSettingsSection(nil, footer: "Effects, pointer speed and scroll mode toggle when a slot runs.") {
                MaterialListBlock {
                    MaterialButton(title: "Add Slot", systemImage: "plus", style: .tonal) { addSlot() }
                        .disabled(count >= ActionsRingSpec.maxSlots)
                }
            }
        }
    }
}

/// Where the slots sit: a small ring with each slot's number at its place, clockwise from the top (the overlay's own geometry, scaled down). A picture
/// only, so it is one element that says what it shows and never a Tab stop.
private struct RingSlotDiagram: View {
    let count: Int
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    private static let side: CGFloat = 112, badge: CGFloat = 26

    var body: some View {
        let geometry = ActionsRingGeometry(slotCount: max(count, 1))
        let scale = (Self.side / 2 - Self.badge / 2 - 2) / CGFloat(geometry.radius)
        ZStack {
            Circle().strokeBorder(material.color(.outlineVariant), lineWidth: 2)
                .frame(width: Self.side - Self.badge, height: Self.side - Self.badge)
            ForEach(0..<count, id: \.self) { i in
                let c = geometry.bubbleCentre(i)
                ZStack {
                    Circle().fill(material.color(i == 0 ? .primaryContainer : .secondaryContainer))
                    Text("\(i + 1)")
                        .font(interfaceFont.materialFont(.labelLarge))
                        .foregroundStyle(material.color(i == 0 ? .onPrimaryContainer : .onSecondaryContainer))
                }
                .frame(width: Self.badge, height: Self.badge)
                .offset(x: c.x * scale, y: -c.y * scale)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Where the slots sit: slot 1 at the top, the others clockwise")
        .accessibilityAddTraits(.isImage)
    }
}
