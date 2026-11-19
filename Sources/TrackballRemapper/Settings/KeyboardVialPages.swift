import RemapperCore
import SwiftUI

// MARK: - Keyboard settings (from the definition's `settings`)

struct VialSettingsPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = KeyboardPictures.board(for: kind, service), board.isVial {
            BoardVialSettings(board: board, kind: kind)
        } else {
            KeyboardStatusPage.unplugged("its settings")
        }
    }
}

/// Vial's standard QMK settings, for the ones the keyboard says it has.
struct VialAdvancedPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = KeyboardPictures.board(for: kind, service), board.isVial {
            BoardVialSettings(board: board, kind: kind, advanced: true)
        } else {
            KeyboardStatusPage.unplugged("its advanced settings")
        }
    }
}

private struct BoardVialSettings: View {
    @ObservedObject var board: KeyboardBoard
    let kind: DeviceKind
    var advanced = false

    private var groups: [VialExtras.SettingsGroup] { advanced ? board.advancedGroups : (board.vial?.extras.settings ?? []) }

    var body: some View {
        MaterialSettingsPage {
            if board.settingsLoading { MaterialLinearProgress(value: nil, label: "Reading the settings").frame(maxWidth: 200) }
            VialStatusCard(board: board)
            if let note = board.settingsNote { PageNoticeCard(text: note) }
            ForEach(groups, id: \.name) { group in
                MaterialSettingsSection(group.name) {
                    ForEach(Array(group.fields.enumerated()), id: \.offset) { _, field in SettingRow(board: board, field: field) }
                }
            }
            if groups.isEmpty && !board.settingsLoading {
                SystemStatusCard(tone: .quiet, symbol: "slider.horizontal.3", title: advanced ? "No standard settings" : "No settings",
                                 message: advanced ? "This keyboard's firmware has none of Vial's standard QMK settings, or it did not say which it has."
                                                   : "This keyboard's definition lists no settings of its own.")
            }
            KeyboardPageNote(text: advanced ? "These are Vial's standard QMK settings, shown for the ones this keyboard's firmware has. Each change is sent when you make it, and read back to check the keyboard kept it. They need the keyboard unlocked."
                                            : "These are the settings the keyboard's firmware keeps. Each change is sent when you make it, and read back to check the keyboard kept it. They need the keyboard unlocked.")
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
        switch field.kind {
        case .boolean:
            MaterialSwitchItem(field.title, supporting: reason, isOn: Binding(
                get: { if case .flag(let on)? = value { return on } else { return false } },
                set: { board.setVialSetting(field, .flag($0)) }))
                .disabled(!enabled)
        case .select(let variants):
            MaterialListItem(headline: field.title, supporting: reason, trailing: {
                MaterialMenu(label: field.title, items: variants.indices.map { MaterialMenuItem(id: $0, title: variants[$0]) }, selection: Binding(
                    get: { if case .choice(let i)? = value { return i } else { return 0 } },
                    set: { board.setVialSetting(field, .choice($0)) }))
            })
            .disabled(!enabled)
        case .integer(let lo, let hi, _):
            IntegerSettingRow(title: field.title, range: lo...hi, stored: { if case .number(let n)? = value { return n } else { return nil } }(), enabled: enabled, reason: reason) {
                board.setVialSetting(field, .number($0))
            }
        }
    }
}

/// A number: the headline, its typeable value and a stepper on one line, and (when the range is short enough to slide) the slider under them. It is sent
/// once: when the slider is let go, the stepper is used, a typed number is entered, or the arrow keys or VoiceOver move the slider a step.
struct IntegerSettingRow: View {
    let title: String
    let range: ClosedRange<Int>
    let stored: Int?
    let enabled: Bool
    var reason: String?
    let commit: (Int) -> Void
    @State private var draft: Double = 0
    @State private var editing = false
    /// The last value sent, so one change is sent once (a typed number also moves the slider); cleared when the keyboard's own value comes back.
    @State private var lastSent: Int?
    /// What is in the number field (a long range): kept exactly as typed until Return or leaving the field, then read, clamped and sent.
    @State private var typed = ""
    @State private var typing = false

    private var slides: Bool { range.count <= 300 }

    /// Return, or focus leaving the field: the typed number, clamped to the range, is sent and shown. Nothing typed puts back the value there was.
    private func commitTyped() {
        // Read as every typed number in the app is (`TypedNumber.read`: "1.5" is 1, a minus only where the range has negatives).
        guard let value = TypedNumber.read(typed, range: range) else { typed = "\(Int(draft.rounded()))"; return }
        draft = Double(value); typed = "\(value)"
        send(value)
    }

    private func send(_ value: Int) {
        guard value != lastSent else { return }
        lastSent = value
        commit(value)
    }

    var body: some View {
        MaterialListBlock(spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                if slides {
                    // Typing a number is the same as letting go of the slider: it is sent once.
                    TypeableValue(title: title, value: draft, range: Double(range.lowerBound)...Double(range.upperBound), step: 1, format: "%.0f", width: TypeableValue.fixedWidth) {
                        draft = $0
                        send(Int($0.rounded()))
                    }
                } else {
                    MaterialTextField(text: $typed, label: title)
                        .onFocusChange { now in typing = now; if !now { commitTyped() } }
                        .frame(width: 120)
                        .onSubmit { commitTyped() }
                }
                // A long range has no slider: its steps are the minus and plus (a short one's are the slider's arrow keys).
                if !slides {
                    KeyboardNumberSteps(label: title, value: Int(draft.rounded()), range: range, step: max(1, range.count / 200)) { draft = Double($0); send($0) }
                }
            }
            if slides {
                MaterialSlider(value: $draft, in: Double(range.lowerBound)...Double(range.upperBound), step: 1, label: title, valueLabel: { String(format: "%.0f", $0) })
                    .onEditingChanged { now in editing = now; if !now { send(Int(draft.rounded())) } }
            }
            if let reason { MaterialRowNote(text: reason) }
        }
        .disabled(!enabled)
        .onAppear { if let stored { draft = Double(stored) }; typed = "\(Int(draft.rounded()))" }
        .onChange(of: stored) { _, new in lastSent = nil; if let new, !editing { draft = Double(new) } }
        // A step from the keyboard or VoiceOver (not a drag, which is sent once when let go) is sent as it is made, unless it is the stored value coming back.
        .onChange(of: draft) { _, new in
            if !typing { typed = "\(Int(new.rounded()))" }
            if !editing, slides, Int(new.rounded()) != stored { send(Int(new.rounded())) }
        }
    }
}

/// Words at the foot of a page, under its last section (what a native form's last caption was).
struct KeyboardPageNote: View {
    let text: String
    @PerchTypeface private var interfaceFont
    var body: some View {
        Text(text).font(interfaceFont.materialFont(.bodySmall)).foregroundStyle(.material(.onSurfaceVariant))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, MaterialListMetrics.leadingSpace)
    }
}

// MARK: - Tap dance, combos, key overrides, alt repeat

struct VialDynamicPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = KeyboardPictures.board(for: kind, service), board.isVial {
            BoardVialDynamic(board: board)
        } else {
            KeyboardStatusPage.unplugged("its tap dance, combos and key overrides")
        }
    }
}

private struct EditingSlot: Identifiable { let kind: VialDynamicKind; let index: Int; var id: String { "\(kind.rawValue)-\(index)" } }

private struct BoardVialDynamic: View {
    @ObservedObject var board: KeyboardBoard
    @State private var selectedKind: VialDynamicKind = KeyboardPictures.dynamicKind ?? VialDynamicKind(rawValue: ProcessInfo.processInfo.environment["PERCH_DEMO_KIND"] ?? "") ?? .tapDance
    @State private var showEmpty = false
    @State private var editing: EditingSlot?

    private var kinds: [VialDynamicKind] { board.dynamicKinds }
    private var kindNow: VialDynamicKind { kinds.contains(selectedKind) ? selectedKind : (kinds.first ?? .tapDance) }

    private func summary(_ kind: VialDynamicKind, _ index: Int, _ entry: VialDynamicEntry) -> String { board.dynamicSummary(kind, index: index, entry: entry) }

    var body: some View {
        MaterialSettingsPage {
            if board.dynamicLoading.contains(kindNow) { MaterialLinearProgress(value: nil, label: "Reading the slots").frame(maxWidth: 200) }
            VialStatusCard(board: board)
            if kinds.isEmpty {
                SystemStatusCard(tone: .quiet, symbol: "info.circle", title: "Nothing to set up here",
                                 message: "This keyboard has no tap dance, combo, key override or alt repeat slots.")
            } else {
                if kinds.count > 1 {
                    MaterialSettingsSection(nil) {
                        MaterialChoiceItem(title: "Show", choices: kinds.map { ($0, $0.title) }, selection: Binding(get: { kindNow }, set: { selectedKind = $0 }))
                    }
                }
                if let note = board.dynamicNote { PageNoticeCard(text: note) }
                list(kindNow)
            }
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

    /// The slots of one kind: the empty ones only when asked for, each a button that opens its editor, and New (the page's one filled action) on the first
    /// empty slot.
    @ViewBuilder private func list(_ kind: VialDynamicKind) -> some View {
        let count = board.dynamicSlotCount(kind)
        let entries = board.dynamicEntries[kind] ?? [:]
        let rows = (0..<count).filter { showEmpty || !(entries[$0] == nil || board.dynamicSlotIsEmpty(kind, index: $0)) }
        let firstEmpty = (0..<count).first { entries[$0] != nil && board.dynamicSlotIsEmpty(kind, index: $0) }
        MaterialSettingsSection(kind.title, footer: blurb(kind)) {
            MaterialListBlock {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { emptyToggle; Spacer(minLength: 8); newButton(kind, firstEmpty: firstEmpty) }
                    VStack(alignment: .leading, spacing: 10) { emptyToggle; newButton(kind, firstEmpty: firstEmpty) }
                }
            }
            if rows.isEmpty {
                MaterialNoteItem(text: board.dynamicLoading.contains(kind) || board.dynamicEntries[kind] == nil
                                 ? "Reading the slots… \(entries.count) of \(count) so far" : "No \(kind.title.lowercased()) set up yet. \(count) slots are free.")
            }
            ForEach(rows, id: \.self) { i in
                let entry = entries[i]
                let empty = entry == nil || board.dynamicSlotIsEmpty(kind, index: i)
                MaterialListItem(headline: "Slot \(i)", supporting: entry.map { empty ? "Empty" : summary(kind, i, $0) } ?? "Reading…",
                                 action: { editing = EditingSlot(kind: kind, index: i) }, trailing: {
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                })
                .disabled(entry == nil)
            }
        }
    }

    private var emptyToggle: some View { KeyboardCheckItem(title: "Show empty slots", isOn: $showEmpty) }

    private func newButton(_ kind: VialDynamicKind, firstEmpty: Int?) -> some View {
        MaterialButton(title: "New \(kind.singular)…", systemImage: "plus", style: .filled, size: .small) {
            if let firstEmpty { editing = EditingSlot(kind: kind, index: firstEmpty) }
        }
        .disabled(firstEmpty == nil || board.writesAreLocked)
        .help(board.writesAreLocked ? "Unlock the keyboard first" : "Use the first empty slot")
        .fixedSize()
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
    @PerchTypeface private var interfaceFont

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
                Text(board.dynamicSummary(kind, index: index, entry: draft.entry)).font(interfaceFont.materialFont(.bodyMedium))
                    .foregroundStyle(.material(.onSurfaceVariant)).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 24).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(fields.indices, id: \.self) { i in
                        HStack(spacing: 10) {
                            Text(fields[i]).font(interfaceFont.materialFont(.bodyLarge)).frame(width: 190, alignment: .leading).accessibilityHidden(true)
                            MaterialButton(title: fieldName(i), style: .tonal, size: .small) { pickingField = i }
                                .accessibilityLabel("\(fields[i]): \(fieldName(i))")
                                .frame(minWidth: 90)
                            if let native = nativeNow(i) {
                                SystemChip(text: "native", tone: .quiet).help(native.detail(naming: board.naming))
                            }
                            if draft.codes[i] != 0 || nativeNow(i) != nil {
                                MaterialIconButton(systemImage: "xmark.circle.fill", label: "Clear \(fields[i])", style: .standard, size: .small) {
                                    draft.codes[i] = 0; draft.natives[i] = nil; if target(i) != nil { draft.plain.insert(i) }
                                }
                                .help("Clear this key")
                            }
                            Spacer()
                        }
                    }
                    if kind == .tapDance {
                        HStack(spacing: 10) {
                            Text("Tapping term").font(interfaceFont.materialFont(.bodyLarge)).frame(width: 190, alignment: .leading).accessibilityHidden(true)
                            Text(draft.term == 0 ? "the keyboard's default" : "\(draft.term) ms").font(interfaceFont.materialFont(.bodyLarge)).monospacedDigit()
                                .frame(minWidth: 150, alignment: .leading)
                            KeyboardNumberSteps(label: "Tapping term", value: draft.term, range: 0...5000, step: 10, largeStep: 100) { draft.term = $0 }
                            Spacer()
                        }
                    }
                    if kind == .combo, board.canEditComboLayers {
                        HStack(spacing: 10) {
                            Text("Works on").font(interfaceFont.materialFont(.bodyLarge)).frame(width: 190, alignment: .leading).accessibilityHidden(true)
                            MaterialMenu(label: "Works on",
                                         items: [MaterialMenuItem(id: -1, title: "Every layer")]
                                            + (0..<max(1, board.keymap?.layers ?? 16)).map { MaterialMenuItem(id: $0, title: "Layer \($0) only") },
                                         selection: Binding(get: { draft.comboLayer ?? -1 }, set: { draft.comboLayer = $0 < 0 ? nil : $0 }))
                            Spacer()
                        }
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
                .padding(.horizontal, 24).padding(.vertical, 12)
            }
            Rectangle().fill(.material(.outlineVariant)).frame(height: 1)
            HStack(spacing: 8) {
                if board.writesAreLocked { MaterialRowNote(text: "Unlock the keyboard first", warning: true).fixedSize() }
                Spacer()
                MaterialButton(title: "Clear this slot", style: .text, isDestructive: true) { board.clearDynamicEntry(kind, index: index); done() }
                    .disabled(board.writesAreLocked || (original.isEmpty && original.bytes.allSatisfy { $0 == 0 } && board.dynamicSlotIsEmpty(kind, index: index)))
                MaterialButton(title: "Cancel", style: .text, action: done).keyboardShortcut(.cancelAction)
                MaterialButton(title: "Save", style: .filled) { save() }
                    .disabled(board.writesAreLocked || !changed)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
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
        VStack(alignment: .leading, spacing: 2) {
            ForEach(list, id: \.0) { bit, title in
                KeyboardCheckItem(title: title, isOn: Binding(get: { draft.options & bit != 0 }, set: { if $0 { draft.options |= bit } else { draft.options &= ~bit } }))
            }
        }
    }

    private var layersEditor: some View {
        VStack(alignment: .leading, spacing: 2) {
            KeyboardCheckItem(title: "On every layer", isOn: Binding(get: { draft.layers == 0xFFFF }, set: { draft.layers = $0 ? 0xFFFF : 0x0001 }))
            if draft.layers != 0xFFFF {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 4)], alignment: .leading, spacing: 2) {
                    ForEach(0..<min(16, max(1, board.keymap?.layers ?? 16)), id: \.self) { l in
                        KeyboardCheckItem(title: "\(l)", isOn: Binding(get: { draft.layers & (1 << UInt16(l)) != 0 }, set: { if $0 { draft.layers |= 1 << UInt16(l) } else { draft.layers &= ~(1 << UInt16(l)) } }),
                                          spoken: "Layer \(l)")
                    }
                }
            }
        }
    }
}

/// Left and right Ctrl, Shift, Alt and Gui, as the mask the keyboard stores: a checkbox for each, named for the mask it is in.
private struct ModMask: View {
    let title: String
    @Binding var mask: UInt8
    private let names = ["Ctrl", "Shift", "Alt", "Cmd/Win"]
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(.material(.onSurfaceVariant)).accessibilityAddTraits(.isHeader)
            ChipFlow(spacing: 10, lineSpacing: 0) {
                ForEach(0..<8, id: \.self) { bit in
                    let name = (bit < 4 ? "" : "R ") + names[bit % 4]
                    KeyboardCheckItem(title: name, isOn: Binding(get: { mask & (1 << UInt8(bit)) != 0 }, set: { if $0 { mask |= 1 << UInt8(bit) } else { mask &= ~(1 << UInt8(bit)) } }),
                                      spoken: "\(title), \(name)")
                }
            }
        }
    }
}

/// The key override editor on a slot, for the pictures (`KeyboardPagesDemo`) only.
struct DynamicEntryEditorPicture: View {
    let board: KeyboardBoard
    var body: some View { DynamicEntryEditor(board: board, kind: .keyOverride, index: 0) {} }
}
