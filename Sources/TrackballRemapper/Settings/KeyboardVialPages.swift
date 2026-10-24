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
                    Label("The keyboard isn't connected over USB. Plug it in by cable and its settings appear here.", systemImage: "cable.connector").foregroundStyle(.secondary)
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
                    Label("The keyboard isn't connected over USB. Plug it in by cable and its advanced settings appear here.", systemImage: "cable.connector").foregroundStyle(.secondary)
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
                        .perchFont(.caption).foregroundStyle(.secondary)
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
            if let reason { Text(reason).perchFont(.caption).foregroundStyle(.secondary) }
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
                    Label("The keyboard isn't connected over USB. Plug it in by cable and its tap dance, combos and key overrides appear here.", systemImage: "cable.connector").foregroundStyle(.secondary)
                } header: { Text(kind.title) }
            }
            .formStyle(.grouped)
        }
    }
}

private struct EditingSlot: Identifiable { let kind: VialDynamicKind; let index: Int; var id: String { "\(kind.rawValue)-\(index)" } }

private struct BoardVialDynamic: View {
    @ObservedObject var board: KeyboardBoard
    @State private var selectedKind: VialDynamicKind = .tapDance
    @State private var showEmpty = false
    @State private var editing: EditingSlot?

    private var kinds: [VialDynamicKind] { board.dynamicKinds }
    private var kindNow: VialDynamicKind { kinds.contains(selectedKind) ? selectedKind : (kinds.first ?? .tapDance) }

    private func summary(_ entry: VialDynamicEntry) -> String { entry.summary(label: { board.label($0, layer: 0).main.replacingOccurrences(of: "\n", with: " ") }, naming: board.naming) }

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
                    Label("This keyboard has no tap dance, combo, key override or alt repeat slots.", systemImage: "info.circle").foregroundStyle(.secondary)
                } else {
                    if kinds.count > 1 {
                        Picker("Kind", selection: Binding(get: { kindNow }, set: { selectedKind = $0 })) {
                            ForEach(kinds) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 460)
                    }
                    if let note = board.dynamicNote { Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    Text(blurb(kindNow)).perchFont(.caption).foregroundStyle(.secondary)
                    list(kindNow)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 900, alignment: .leading).frame(maxWidth: .infinity)
        }
        // Only the tab on show is read, and only once: the slots of the other tabs are not asked for until they are opened.
        // The slot count arrives after the page opens, so it is part of the id: reading starts as soon as there is something to read.
        .task(id: "\(kindNow.rawValue)-\(board.dynamicSlotCount(kindNow))") { if board.dynamicEntries[kindNow] == nil { board.loadDynamicEntries(kindNow) } }
        .sheet(item: $editing) { slot in
            DynamicEntryEditor(board: board, kind: slot.kind, index: slot.index) { editing = nil }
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
        let rows = (0..<count).filter { showEmpty || !(entries[$0]?.isEmpty ?? true) }
        let firstEmpty = (0..<count).first { entries[$0]?.isEmpty ?? false }
        HStack {
            Toggle("Show empty slots", isOn: $showEmpty).toggleStyle(.checkbox)
            Spacer()
            Button("New \(kind.singular)…") { if let firstEmpty { editing = EditingSlot(kind: kind, index: firstEmpty) } }
                .disabled(firstEmpty == nil || board.writesAreLocked)
                .help(board.writesAreLocked ? "Unlock the keyboard first" : "Use the first empty slot")
        }
        if rows.isEmpty {
            Text(board.dynamicLoading.contains(kind) || board.dynamicEntries[kind] == nil ? "Reading the slots… \(entries.count) of \(count) so far" : "No \(kind.title.lowercased()) set up yet. \(count) slots are free.").foregroundStyle(.secondary)
        }
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { i in
                let entry = entries[i]
                HStack(spacing: 12) {
                    Text("\(i)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                    Text(entry.map(summary) ?? "…").foregroundStyle(entry?.isEmpty == false ? .primary : .secondary).lineLimit(1)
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
        _draft = State(initialValue: EntryDraft(entry)); _original = State(initialValue: entry)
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
    private var changed: Bool { draft.entry != original }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(kind.title): slot \(index)").perchFont(.headline)
                Spacer()
                Text(draft.entry.summary(label: { board.label($0, layer: 0).main }, naming: board.naming)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(16)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(fields.indices, id: \.self) { i in
                        HStack {
                            Text(fields[i]).frame(width: 190, alignment: .leading)
                            Button(name(draft.codes[i])) { pickingField = i }.frame(minWidth: 90)
                            if draft.codes[i] != 0 { Button { draft.codes[i] = 0 } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Clear this key") }
                            Spacer()
                        }
                    }
                    if kind == .tapDance {
                        Stepper(value: $draft.term, in: 0...5000, step: 10) { Text("Tapping term: \(draft.term == 0 ? "the keyboard's default" : "\(draft.term) ms")") }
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
                Button("Clear this slot", role: .destructive) { board.clearDynamicEntry(kind, index: index); done() }
                    .disabled(board.writesAreLocked || (original.isEmpty && original.bytes.allSatisfy { $0 == 0 }))
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Save") { board.saveDynamicEntry(draft.entry, index: index); done() }
                    .buttonStyle(.borderedProminent).disabled(board.writesAreLocked || !changed)
            }
            .padding(16)
        }
        .frame(width: 600, height: kind == .keyOverride ? 700 : 460)
        .sheet(isPresented: Binding(get: { pickingField != nil }, set: { if !$0 { pickingField = nil } })) {
            if let field = pickingField {
                KeycodePicker(board: board, layer: 0, row: 0, col: 0, current: draft.codes[field], title: "\(kind.title), slot \(index): \(fields[field])",
                              onPick: { draft.codes[field] = $0 }) { pickingField = nil }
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
            Text(title).perchFont(.caption).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                ForEach(0..<8, id: \.self) { bit in
                    Toggle((bit < 4 ? "" : "R ") + names[bit % 4], isOn: Binding(get: { mask & (1 << UInt8(bit)) != 0 }, set: { if $0 { mask |= 1 << UInt8(bit) } else { mask &= ~(1 << UInt8(bit)) } }))
                        .toggleStyle(.checkbox).font(.caption)
                }
            }
        }
    }
}
