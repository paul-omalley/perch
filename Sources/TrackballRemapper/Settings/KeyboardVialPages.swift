import RemapperCore
import SwiftUI

// MARK: - Keyboard settings (from the definition's `settings`)

struct VialSettingsPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = service.board(for: kind), board.isVial {
            BoardVialSettings(board: board, kind: kind)
        } else {
            Form {
                Section {
                    Label("The keyboard isn't connected over USB. Plug it in by cable and its settings appear here.", systemImage: "cable.connector").foregroundStyle(.perchSecondary)
                } header: { Text(kind.title) }
            }
            .formStyle(.grouped)
        }
    }
}

/// Vial's standard QMK settings, for the ones the keyboard says it has.
struct VialAdvancedPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = service.board(for: kind), board.isVial {
            BoardVialSettings(board: board, kind: kind, title: "Advanced", advanced: true)
        } else {
            Form {
                Section {
                    Label("The keyboard isn't connected over USB. Plug it in by cable and its advanced settings appear here.", systemImage: "cable.connector").foregroundStyle(.perchSecondary)
                } header: { Text(kind.title) }
            }
            .formStyle(.grouped)
        }
    }
}

private struct BoardVialSettings: View {
    @ObservedObject var board: KeyboardBoard
    let kind: DeviceKind
    var title = "Keyboard Settings"
    var advanced = false

    private var groups: [VialExtras.SettingsGroup] { advanced ? board.advancedGroups : (board.vial?.extras.settings ?? []) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(title).perchFont(.title2, .bold)
                Spacer()
                if board.settingsLoading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 8)
            VialStatusCard(board: board).padding(.horizontal, 28).padding(.bottom, 8)
            Form {
                if let note = board.settingsNote { Section { Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
                ForEach(groups, id: \.name) { group in
                    Section(group.name) {
                        ForEach(Array(group.fields.enumerated()), id: \.offset) { _, field in SettingRow(board: board, field: field) }
                    }
                }
                Section {
                    Text(advanced ? "These are Vial's standard QMK settings, shown for the ones this keyboard's firmware has. Each change is sent when you make it, and read back to check the keyboard kept it. They need the keyboard unlocked."
                                  : "These are the settings the keyboard's firmware keeps. Each change is sent when you make it, and read back to check the keyboard kept it. They need the keyboard unlocked.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                }
            }
            .formStyle(.grouped)
        }
        .task { board.loadVialSettings() }
    }
}

private struct SettingRow: View {
    @ObservedObject var board: KeyboardBoard
    let field: VialExtras.SettingField

    private var value: VialSettingValue? { board.settingValues[field.qsid].map { VialSettingsModel.value(of: field, raw: $0) } }
    private var enabled: Bool { value != nil && !board.writesAreLocked }
    private var reason: String? {
        if board.writesAreLocked { return "Unlock the keyboard first" }
        return value == nil ? (board.settingsLoading ? "Reading…" : "Not available") : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            control
            if let reason { Text(reason).perchFont(.caption).foregroundStyle(.perchSecondary) }
        }
    }

    @ViewBuilder private var control: some View {
        switch field.kind {
        case .boolean:
            Toggle(field.title, isOn: Binding(
                get: { if case .flag(let on)? = value { return on } else { return false } },
                set: { board.setVialSetting(field, .flag($0)) })).disabled(!enabled)
        case .select(let variants):
            Picker(field.title, selection: Binding(
                get: { if case .choice(let i)? = value { return i } else { return 0 } },
                set: { board.setVialSetting(field, .choice($0)) })) {
                ForEach(variants.indices, id: \.self) { Text(variants[$0]).tag($0) }
            }.disabled(!enabled)
        case .integer(let lo, let hi, _):
            IntegerSettingRow(title: field.title, range: lo...hi, stored: { if case .number(let n)? = value { return n } else { return nil } }(), enabled: enabled) {
                board.setVialSetting(field, .number($0))
            }
        }
    }
}

/// A number. Every row has the same shape so the controls line up from row to row: the label takes what is left, then a slider (when the range is short enough
/// to slide), the value, and a stepper, each at a fixed width. It is sent once, when the slider is let go, the stepper is used or a typed number is entered.
private struct IntegerSettingRow: View {
    let title: String
    let range: ClosedRange<Int>
    let stored: Int?
    let enabled: Bool
    let commit: (Int) -> Void
    @State private var draft: Double = 0
    @State private var editing = false

    private var slides: Bool { range.count <= 300 }

    var body: some View {
        HStack(spacing: 10) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if slides {
                    Slider(value: $draft, in: Double(range.lowerBound)...Double(range.upperBound), step: 1) { editing = $0; if !$0 { commit(Int(draft)) } }
                        .accessibilityLabel(title).accessibilityValue("\(Int(draft))")
                } else {
                    Color.clear
                }
            }
            .frame(width: 180)
            if slides {
                // Typing a number is the same as letting go of the slider: it is sent once.
                TypeableValue(title: title, value: draft, range: Double(range.lowerBound)...Double(range.upperBound), step: 1, format: "%.0f", width: TypeableValue.fixedWidth) {
                    draft = $0
                    commit(Int($0))
                }
            } else {
                TextField("", value: Binding(get: { Int(draft) }, set: { draft = Double(min(max($0, range.lowerBound), range.upperBound)) }), format: .number.grouping(.never))
                    .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).frame(width: 72).monospacedDigit()
                    .onSubmit { commit(Int(draft)) }
            }
            Stepper("", value: Binding(get: { Int(draft) }, set: { draft = Double($0); commit($0) }), in: range, step: slides ? 1 : max(1, range.count / 200))
                .labelsHidden().frame(width: 20)
        }
        .disabled(!enabled)
        .onAppear { if let stored { draft = Double(stored) } }
        .onChange(of: stored) { _, new in if let new, !editing { draft = Double(new) } }
    }
}

// MARK: - Tap dance, combos, key overrides, alt repeat

struct VialDynamicPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = service.board(for: kind), board.isVial {
            BoardVialDynamic(board: board)
        } else {
            Form {
                Section {
                    Label("The keyboard isn't connected over USB. Plug it in by cable and its tap dance, combos and key overrides appear here.", systemImage: "cable.connector").foregroundStyle(.perchSecondary)
                } header: { Text(kind.title) }
            }
            .formStyle(.grouped)
        }
    }
}

private struct EditingSlot: Identifiable { let kind: VialDynamicKind; let index: Int; var id: String { "\(kind.rawValue)-\(index)" } }

private struct BoardVialDynamic: View {
    @ObservedObject var board: KeyboardBoard
    @State private var selectedKind: VialDynamicKind = VialDynamicKind(rawValue: ProcessInfo.processInfo.environment["PERCH_DEMO_KIND"] ?? "") ?? .tapDance
    @State private var showEmpty = false
    @State private var editing: EditingSlot?

    private var kinds: [VialDynamicKind] { board.dynamicKinds }
    private var kindNow: VialDynamicKind { kinds.contains(selectedKind) ? selectedKind : (kinds.first ?? .tapDance) }

    private func summary(_ kind: VialDynamicKind, _ index: Int, _ entry: VialDynamicEntry) -> String { board.dynamicSummary(kind, index: index, entry: entry) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Combos & More").perchFont(.title2, .bold)
                    Spacer()
                    if board.dynamicLoading.contains(kindNow) { ProgressView().controlSize(.small) }
                }
                VialStatusCard(board: board)
                if kinds.isEmpty {
                    Label("This keyboard has no tap dance, combo, key override or alt repeat slots.", systemImage: "info.circle").foregroundStyle(.perchSecondary)
                } else {
                    if kinds.count > 1 {
                        Picker("Kind", selection: Binding(get: { kindNow }, set: { selectedKind = $0 })) {
                            ForEach(kinds) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 460)
                    }
                    if let note = board.dynamicNote { Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    Text(blurb(kindNow)).perchFont(.caption).foregroundStyle(.perchSecondary)
                    list(kindNow)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        // Only the tab on show is read, and only once: the slots of the other tabs are not asked for until they are opened.
        // The slot count arrives after the page opens, so it is part of the id: reading starts as soon as there is something to read.
        .task(id: "\(kindNow.rawValue)-\(board.dynamicSlotCount(kindNow))") {
            if board.dynamicEntries[kindNow] == nil { board.loadDynamicEntries(kindNow) }
            if kindNow == .combo { board.loadComboLayers() }
        }
        .materialNativeSheet(item: $editing, title: { "\($0.kind.title): slot \($0.index)" }) { slot in
            DynamicEntryEditor(board: board, kind: slot.kind, index: slot.index) { editing = nil }
        }
        .task {
            // PERCH_DEMO_EDIT=<kind>:<slot> opens that slot's editor (for a photograph of the demo keyboard).
            let spec = (ProcessInfo.processInfo.environment["PERCH_DEMO_EDIT"] ?? "").split(separator: ":")
            if spec.count == 2, let kind = VialDynamicKind(rawValue: String(spec[0])), let slot = Int(spec[1]) {
                try? await Task.sleep(for: .seconds(1.2))
                editing = EditingSlot(kind: kind, index: slot)
            }
        }
    }

    private func blurb(_ kind: VialDynamicKind) -> String {
        switch kind {
        case .tapDance: return "A tap dance key does a different thing when tapped, held, tapped twice, or tapped then held. Put one on a key from the Keys page, under Tap dance."
        case .combo: return "A combo types a key when several keys are pressed together."
        case .keyOverride: return "A key override changes what a key does when certain modifiers are held (for example Shift and Delete sending Forward Delete)."
        case .altRepeat: return "An alt repeat entry sets what the Alt Repeat key sends after a given key."
        }
    }

    @ViewBuilder private func list(_ kind: VialDynamicKind) -> some View {
        let count = board.dynamicSlotCount(kind)
        let entries = board.dynamicEntries[kind] ?? [:]
        let rows = (0..<count).filter { showEmpty || !(entries[$0] == nil || board.dynamicSlotIsEmpty(kind, index: $0)) }
        let firstEmpty = (0..<count).first { entries[$0] != nil && board.dynamicSlotIsEmpty(kind, index: $0) }
        HStack {
            Toggle("Show empty slots", isOn: $showEmpty).toggleStyle(.checkbox)
            Spacer()
            Button("New \(kind.singular)…") { if let firstEmpty { editing = EditingSlot(kind: kind, index: firstEmpty) } }
                .disabled(firstEmpty == nil || board.writesAreLocked)
                .help(board.writesAreLocked ? "Unlock the keyboard first" : "Use the first empty slot")
        }
        if rows.isEmpty {
            Text(board.dynamicLoading.contains(kind) || board.dynamicEntries[kind] == nil ? "Reading the slots… \(entries.count) of \(count) so far" : "No \(kind.title.lowercased()) set up yet. \(count) slots are free.").foregroundStyle(.perchSecondary)
        }
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { i in
                let entry = entries[i]
                HStack(spacing: 12) {
                    Text("\(i)").monospacedDigit().foregroundStyle(.perchSecondary).frame(width: 28, alignment: .trailing)
                    Text(entry.map { summary(kind, i, $0) } ?? "…").foregroundStyle(entry != nil && !board.dynamicSlotIsEmpty(kind, index: i) ? Color.primary : Color.perchSecondary).lineLimit(1)
                    Spacer()
                    Button("Edit…") { editing = EditingSlot(kind: kind, index: i) }.disabled(entry == nil)
                }
                .padding(.vertical, 7).padding(.horizontal, 12)
                Divider()
            }
        }
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: Editor

/// What the editor holds while it is open, for every kind at once, so the fields bind simply.
private struct EntryDraft: Equatable {
    var kind: VialDynamicKind
    var codes: [UInt16] = [0, 0, 0, 0, 0]
    var term: Int = 0
    var layers: UInt16 = 0xFFFF
    var triggerMods: UInt8 = 0, negativeMods: UInt8 = 0, suppressedMods: UInt8 = 0
    var options: UInt8 = 0
    /// Native actions chosen in this editor, by field (not written until Save).
    var natives: [Int: RMK.KeyAction] = [:]
    /// Fields given an ordinary key in this editor: any native action there is replaced by it.
    var plain: Set<Int> = []
    /// For a combo: the one layer it works on (nil: every layer).
    var comboLayer: Int?

    init(_ entry: VialDynamicEntry) {
        kind = entry.kind
        let fresh = entry.isEmpty
        switch entry.value {
        case .tapDance(let a, let b, let c, let d, let t): codes = [a, b, c, d, 0]; term = Int(t)
        case .combo(let keys, let out): codes = Array((keys + [0, 0, 0, 0]).prefix(4)) + [out]
        case .keyOverride(let t, let r, let l, let tm, let nm, let sm, let o):
            codes = [t, r, 0, 0, 0]; layers = l; triggerMods = tm; negativeMods = nm; suppressedMods = sm
            options = fresh ? 0x87 : o               // a new override starts switched on, acting when the trigger and a required modifier go down
        case .altRepeat(let k, let a, let m, let o): codes = [k, a, 0, 0, 0]; triggerMods = m; options = fresh ? VialDynamicEntry.altRepeatEnabledBit : o
        }
    }

    var entry: VialDynamicEntry {
        switch kind {
        case .tapDance: return VialDynamicEntry(kind: kind, value: .tapDance(onTap: codes[0], onHold: codes[1], onDoubleTap: codes[2], onTapHold: codes[3], tappingTerm: UInt16(min(max(term, 0), 65535))))
        case .combo: return VialDynamicEntry(kind: kind, value: .combo(keys: Array(codes[0..<4]), output: codes[4]))
        case .keyOverride: return VialDynamicEntry(kind: kind, value: .keyOverride(trigger: codes[0], replacement: codes[1], layers: layers, triggerMods: triggerMods, negativeModMask: negativeMods, suppressedMods: suppressedMods, options: options))
        case .altRepeat: return VialDynamicEntry(kind: kind, value: .altRepeat(keycode: codes[0], altKeycode: codes[1], allowedMods: triggerMods, options: options))
        }
    }
}

private struct DynamicEntryEditor: View {
    @ObservedObject var board: KeyboardBoard
    let kind: VialDynamicKind
    let index: Int
    let done: () -> Void
    @State private var draft: EntryDraft
    @State private var original: VialDynamicEntry
    @State private var pickingField: Int?

    init(board: KeyboardBoard, kind: VialDynamicKind, index: Int, done: @escaping () -> Void) {
        self.board = board; self.kind = kind; self.index = index; self.done = done
        let entry = board.dynamicEntries[kind]?[index] ?? kind.blank
        var draft = EntryDraft(entry)
        draft.comboLayer = board.comboLayers[index]
        _draft = State(initialValue: draft); _original = State(initialValue: entry)
    }

    private var fields: [String] {
        switch kind {
        case .tapDance: return ["Tap", "Hold", "Double tap", "Tap, then hold"]
        case .combo: return ["Key 1", "Key 2", "Key 3", "Key 4", "Sends"]
        case .keyOverride: return ["When this key is pressed", "Send this instead"]
        case .altRepeat: return ["After this key", "Alt repeat sends"]
        }
    }

    private var overrideOptions: [(UInt8, String)] {
        [(0x80, "Switched on"), (0x01, "Act when the trigger key goes down"), (0x02, "Act when a required modifier goes down"), (0x04, "Act when a negative modifier goes up"),
         (0x08, "Any one of the trigger modifiers is enough"), (0x10, "Do not press the trigger again afterwards"), (0x20, "Stay active when another key is pressed")]
    }
    private var altRepeatOptions: [(UInt8, String)] {
        [(0x08, "Switched on"), (0x01, "Use this as the default alt key"), (0x02, "Works in both directions"), (0x04, "Ignore which side the modifier is on")]
    }

    private func name(_ code: UInt16) -> String { code == 0 ? "None" : board.label(code, layer: 0).main.replacingOccurrences(of: "\n", with: " ") }
    private var originalComboLayer: Int? { board.comboLayers[index] }
    private var changed: Bool { draft.entry != original || !draft.natives.isEmpty || !draft.plain.isEmpty || (kind == .combo && board.canEditComboLayers && draft.comboLayer != originalComboLayer) }

    /// Where a native action for this field would go on the keyboard: a tap dance's four fields, a combo's output (field 4).
    private func target(_ field: Int) -> Ergohaven.DynamicTarget? {
        switch kind {
        case .tapDance: return Ergohaven.DynamicTarget.Field(rawValue: field).map { .morse(index: index, field: $0) }
        case .combo: return field == 4 ? .comboOutput(index: index) : nil
        default: return nil
        }
    }
    /// The native action a field holds or is about to hold, unless an ordinary key replaces it.
    private func nativeNow(_ field: Int) -> RMK.KeyAction? {
        if draft.plain.contains(field) { return nil }
        if let pending = draft.natives[field] { return pending }
        return target(field).flatMap { board.dynamicNative($0) }
    }
    private func fieldName(_ field: Int) -> String { nativeNow(field).map { $0.summary(naming: board.naming) } ?? name(draft.codes[field]) }

    /// Write the slot, then the native actions its fields hold. The ordinary entry is written first, and the native fields that stay are written again after
    /// it so the entry write cannot lose them (the ordinary entry and a native action are two views of the same field).
    private func save() {
        board.saveDynamicEntry(draft.entry, index: index)
        for field in 0..<5 {
            guard let t = target(field), let action = nativeNow(field) else { continue }
            board.setDynamicNative(t, action: action)
        }
        if kind == .combo, board.canEditComboLayers, draft.comboLayer != originalComboLayer { board.setComboLayer(index: index, layer: draft.comboLayer) }
        done()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(board.dynamicSummary(kind, index: index, entry: draft.entry)).foregroundStyle(.perchSecondary).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 24).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(fields.indices, id: \.self) { i in
                        HStack {
                            Text(fields[i]).frame(width: 190, alignment: .leading)
                            Button(fieldName(i)) { pickingField = i }.frame(minWidth: 90)
                            if nativeNow(i) != nil {
                                Text("native").perchFont(.caption).foregroundStyle(.perchSecondary)
                                    .help(nativeNow(i)?.detail(naming: board.naming) ?? "")
                            }
                            if draft.codes[i] != 0 || nativeNow(i) != nil {
                                Button { draft.codes[i] = 0; draft.natives[i] = nil; if target(i) != nil { draft.plain.insert(i) } } label: { Image(systemName: "xmark.circle.fill") }
                                    .perchPress(radius: 6).foregroundStyle(.perchSecondary).help("Clear this key")
                            }
                            Spacer()
                        }
                    }
                    if kind == .tapDance {
                        Stepper(value: $draft.term, in: 0...5000, step: 10) { Text("Tapping term: \(draft.term == 0 ? "the keyboard's default" : "\(draft.term) ms")") }
                    }
                    if kind == .combo, board.canEditComboLayers {
                        Picker("Works on", selection: $draft.comboLayer) {
                            Text("Every layer").tag(Int?.none)
                            ForEach(0..<max(1, board.keymap?.layers ?? 16), id: \.self) { Text("Layer \($0) only").tag(Int?.some($0)) }
                        }
                        .frame(maxWidth: 320)
                    }
                    if kind == .keyOverride {
                        ModMask(title: "Trigger modifiers (held to activate)", mask: $draft.triggerMods)
                        ModMask(title: "Negative modifiers (must not be held)", mask: $draft.negativeMods)
                        ModMask(title: "Modifiers not sent with the replacement", mask: $draft.suppressedMods)
                        layersEditor
                        optionToggles(overrideOptions)
                    }
                    if kind == .altRepeat {
                        ModMask(title: "Modifiers that must be held", mask: $draft.triggerMods)
                        optionToggles(altRepeatOptions)
                    }
                }
                .padding(16)
            }
            Divider()
            HStack {
                if board.writesAreLocked { Label("Unlock the keyboard first", systemImage: "lock").foregroundStyle(.orange) }
                Spacer()
                MaterialButton(title: "Clear this slot", style: .text, isDestructive: true) { board.clearDynamicEntry(kind, index: index); done() }
                    .disabled(board.writesAreLocked || (original.isEmpty && original.bytes.allSatisfy { $0 == 0 } && board.dynamicSlotIsEmpty(kind, index: index)))
                MaterialButton(title: "Cancel", style: .text, action: done).keyboardShortcut(.cancelAction)
                MaterialButton(title: "Save", style: .filled) { save() }
                    .disabled(board.writesAreLocked || !changed)
            }
            .padding(16)
        }
        .frame(width: 600, height: kind == .keyOverride ? 640 : 400)       // the sheet around it adds the 64 point title row
        .materialNativeSheet(isPresented: Binding(get: { pickingField != nil }, set: { if !$0 { pickingField = nil } }),
                             title: pickingField.map { "\(kind.title), slot \(index): \(fields[$0])" } ?? "Choose a key") {
            if let field = pickingField {
                KeycodePicker(board: board, layer: 0, row: 0, col: 0, current: draft.codes[field],
                              onPick: { draft.codes[field] = $0; draft.natives[field] = nil; if target(field) != nil { draft.plain.insert(field) } },
                              nativeTarget: target(field), currentNative: nativeNow(field),
                              onPickNative: { draft.natives[field] = $0; draft.plain.remove(field) }) { pickingField = nil }
            }
        }
    }

    private func optionToggles(_ list: [(UInt8, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(list, id: \.0) { bit, title in
                Toggle(title, isOn: Binding(get: { draft.options & bit != 0 }, set: { if $0 { draft.options |= bit } else { draft.options &= ~bit } })).toggleStyle(.checkbox)
            }
        }
    }

    private var layersEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("On every layer", isOn: Binding(get: { draft.layers == 0xFFFF }, set: { draft.layers = $0 ? 0xFFFF : 0x0001 })).toggleStyle(.checkbox)
            if draft.layers != 0xFFFF {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 4)], alignment: .leading, spacing: 4) {
                    ForEach(0..<min(16, max(1, board.keymap?.layers ?? 16)), id: \.self) { l in
                        Toggle("\(l)", isOn: Binding(get: { draft.layers & (1 << UInt16(l)) != 0 }, set: { if $0 { draft.layers |= 1 << UInt16(l) } else { draft.layers &= ~(1 << UInt16(l)) } }))
                            .toggleStyle(.checkbox)
                    }
                }
            }
        }
    }
}

/// Left and right Ctrl, Shift, Alt and Gui, as the mask the keyboard stores.
private struct ModMask: View {
    let title: String
    @Binding var mask: UInt8
    private let names = ["Ctrl", "Shift", "Alt", "Cmd/Win"]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).perchFont(.caption).foregroundStyle(.perchSecondary)
            HStack(spacing: 14) {
                ForEach(0..<8, id: \.self) { bit in
                    Toggle((bit < 4 ? "" : "R ") + names[bit % 4], isOn: Binding(get: { mask & (1 << UInt8(bit)) != 0 }, set: { if $0 { mask |= 1 << UInt8(bit) } else { mask &= ~(1 << UInt8(bit)) } }))
                        .toggleStyle(.checkbox).perchFont(.caption)
                }
            }
        }
    }
}
