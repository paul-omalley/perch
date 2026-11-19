import AppKit
import RemapperCore
import SwiftUI

// MARK: - Macros page

struct KeyboardMacrosPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = KeyboardPictures.board(for: kind, service) {
            BoardMacros(board: board)
        } else {
            KeyboardStatusPage.unplugged("its macros")
        }
    }
}

/// One step while it is being edited. The id keeps a row steady as steps move.
private struct DraftMacroStep: Identifiable, Equatable {
    let id = UUID()
    var action: MacroAction
}

private struct BoardMacros: View {
    @ObservedObject var board: KeyboardBoard
    @State private var stacked = false
    @State private var drafts: [[DraftMacroStep]] = []
    @State private var selected = KeyboardPictures.macroSlot ?? 0
    @State private var message: String?
    @State private var recording = false
    @State private var keepTiming = false
    @State private var recorder = MacroRecorder()
    @State private var monitor: Any?
    @State private var startTime = Date()
    /// A wait is being typed and not yet committed: Save is available (it commits it first).
    @State private var typing = false

    private var current: [MacroAction] { drafts.indices.contains(selected) ? drafts[selected].map(\.action) : [] }
    private var draftActions: [[MacroAction]] { drafts.map { $0.map(\.action) } }
    private var dirty: Bool { draftActions != board.macros }
    private var bytesUsed: Int { VIAMacros.bytesUsed(by: draftActions) }
    private var fits: Bool { VIAMacros.buffer(for: draftActions, bufferSize: board.macroBufferSize) != nil }

    var body: some View {
        MaterialSettingsPage(column: .wide) {
            if board.loading { MaterialLinearProgress(value: board.progress, label: "Reading the macros").frame(maxWidth: 200) }
            if let problem = board.problem { PageNoticeCard(text: problem) }
            if board.isVial { VialStatusCard(board: board) }
            if let block = board.macroEditingBlock { SystemStatusCard(tone: .quiet, symbol: "info.circle", title: "Shown, not changed", message: block) }
            if (board.macroCount == 0 || board.macroBufferSize == 0), !board.loading, board.problem == nil {
                SystemStatusCard(tone: .quiet, symbol: "info.circle", title: "No macro memory",
                                 message: "This keyboard reported no macro memory (\(board.macroCount) macros, \(board.macroBufferSize) bytes), so Perch cannot edit macros on it. Its firmware may have been built without them, or it did not answer that question.")
            } else if !drafts.isEmpty {
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 28)) : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                layout {
                    slotList.frame(width: stacked ? nil : 250)
                    editor.frame(maxWidth: .infinity, alignment: .leading)
                }
                memoryBar
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 780 } action: { stacked = $0 }
        .onAppear(perform: syncFromBoard)
        .onChange(of: board.macros) { _, _ in if !dirty || drafts.isEmpty { syncFromBoard() } }
        .onDisappear { stopRecording() }
    }

    private func syncFromBoard() {
        let macros = board.macros
        guard !macros.isEmpty else { return }
        drafts = macros.map { $0.map { DraftMacroStep(action: $0) } }
        selected = min(selected, drafts.count - 1)
    }

    // MARK: The list of slots

    private var slotList: some View {
        MaterialSettingsSection("Macros", footer: "A macro is a short script the keyboard runs when you press a key that holds it. Put one on a key from the Keys page, under Macros.") {
            ForEach(drafts.indices, id: \.self) { i in
                MaterialListItem(headline: "M\(i)", supporting: KeyboardMacroText.summary(drafts[i].map(\.action)), isSelected: selected == i,
                                 action: { stopRecording(); selected = i }, trailing: {
                    if let keys = KeyboardMacroText.keys(keysUsing(i)) { Text(keys).font(.system(size: 12)).accessibilityHidden(true) }
                })
                .spokenValue([KeyboardMacroText.summary(drafts[i].map(\.action)), KeyboardMacroText.keys(keysUsing(i)).map { "on \($0)" }].compactMap { $0 }.joined(separator: ", "))
            }
        }
    }

    private func keysUsing(_ macro: Int) -> Int {
        guard let map = board.keymap else { return 0 }
        let code = QMKKeycode.macroBase + UInt16(macro)
        return map.codes.filter { $0 == code }.count
    }

    // MARK: The editor

    @ViewBuilder private var editor: some View {
        MaterialSettingsSection("Macro M\(selected)") {
            MaterialListBlock(spacing: 10) {
                ChipFlow(spacing: 8, lineSpacing: 8) {
                    MaterialActionMenuButton(look: .tonal(title: "Add Step", systemImage: "plus"), label: "Add Step to M\(selected)",
                                             entries: { [.item(id: "text", title: "Type text"), .item(id: "tap", title: "Press a key"), .item(id: "down", title: "Hold a key down"),
                                                         .item(id: "up", title: "Let a key go"), .item(id: "wait", title: "Wait")] },
                                             choose: { id in
                        switch id {
                        case "text": add(.text(""))
                        case "tap": add(.tap(0x04))
                        case "down": add(.down(0xE1))
                        case "up": add(.up(0xE1))
                        default: add(.delay(100))
                        }
                    })
                    MaterialButton(title: "Clear", systemImage: "trash", style: .text, size: .small, isDestructive: true) { drafts[selected] = [] }
                        .accessibilityLabel("Clear M\(selected)")
                        .disabled(drafts[selected].isEmpty)
                        .fixedSize()
                }
                recordBar
            }

            if drafts[selected].isEmpty {
                MaterialNoteItem(text: "Nothing here yet. Add a step, or press Record and type what you want it to do.")
            } else {
                // Drag a step by its handle to put the steps in order.
                MaterialListBlock(spacing: 0) {
                    ReorderableColumn(items: drafts[selected], spacing: 0, dividers: true,
                                      name: { step in "Step \((drafts[selected].firstIndex { $0.id == step.id } ?? 0) + 1)" },
                                      move: { from, to in drafts[selected] = ReorderMath.moved(drafts[selected], from: from, to: to) }) { item in
                        StepRow(step: stepBinding(item.id), number: (drafts[selected].firstIndex { $0.id == item.id } ?? 0) + 1, typing: { typing = $0 }) { drafts[selected].removeAll { $0.id == item.id } }
                            .padding(.vertical, 4)
                    }
                }
            }

            MaterialListBlock(spacing: 8) {
                ChipFlow(spacing: 8, lineSpacing: 8) {
                    // A wait typed and not yet committed (a click does not take focus) is committed first.
                    MaterialButton(title: "Save to Keyboard", style: .filled, size: .small) {
                        TypedEdits.commitPending()
                        // A typed wait that turned out to be the value there was changes nothing: nothing is sent.
                        DispatchQueue.main.async { if dirty { save() } }
                    }
                        .disabled(!(dirty || typing) || !fits || board.macrosSaving || board.macroEditingBlock != nil || board.writesAreLocked)
                        .fixedSize()
                    MaterialButton(title: "Revert", style: .tonal, size: .small) { syncFromBoard(); message = nil }.disabled(!dirty).fixedSize()
                    if board.macrosSaving { MaterialCircularProgress(value: nil, label: "Saving").frame(height: 40) }
                }
                if board.writesAreLocked { MaterialRowNote(text: "Unlock the keyboard first.", warning: true) }
                if !fits { MaterialRowNote(text: "Too big for the keyboard's macro memory, or it holds text the keyboard cannot type.", warning: true) }
                else if let message { MaterialRowNote(text: message) }
            }
        }
    }

    /// Record is ONE button whose words follow what it is doing (Record, then Stop Recording), so keyboard focus stays on it.
    private var recordBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChipFlow(spacing: 12, lineSpacing: 8) {
                MaterialButton(title: recording ? "Stop Recording" : "Record", systemImage: recording ? "stop.circle.fill" : "record.circle",
                               style: .tonal, size: .small, isDestructive: recording) {
                    recording ? stopRecording(commit: true) : startRecording()
                }
                .fixedSize()
                KeyboardCheckItem(title: "Keep my timing", isOn: $keepTiming).disabled(recording)
            }
            if recording { MaterialRowNote(text: "Type now. Everything you press is captured, nothing is sent to other apps.") }
        }
    }

    private var memoryBar: some View {
        MaterialSettingsSection("Macro memory") {
            MaterialListBlock(spacing: 8) {
                MaterialLinearProgress(value: min(Double(bytesUsed) / Double(max(board.macroBufferSize, 1)), 1), label: "Macro memory used")
                MaterialRowNote(text: "\(bytesUsed) of \(board.macroBufferSize) bytes of macro memory used, shared by all \(board.macroCount) macros.", warning: !fits)
            }
        }
    }

    // MARK: Actions

    private func add(_ action: MacroAction) { drafts[selected].append(DraftMacroStep(action: action)) }

    /// A step by its name, so a row keeps its own data when the steps are moved.
    private func stepBinding(_ id: UUID) -> Binding<DraftMacroStep> {
        Binding(get: { drafts.indices.contains(selected) ? (drafts[selected].first { $0.id == id } ?? DraftMacroStep(action: .delay(0))) : DraftMacroStep(action: .delay(0)) },
                set: { new in if drafts.indices.contains(selected), let i = drafts[selected].firstIndex(where: { $0.id == id }) { drafts[selected][i].action = new.action } })
    }

    private func save() {
        message = nil
        board.saveMacros(draftActions) { failure in
            message = failure ?? "Saved to the keyboard."
        }
    }

    // MARK: Recording

    private func startRecording() {
        recorder = MacroRecorder()
        startTime = Date()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
            capture(event)
            return nil          // swallow it, so recording never presses buttons in Perch
        }
    }

    private func stopRecording(commit: Bool = false) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording else { return }
        recording = false
        guard commit, !recorder.isEmpty else { return }
        for a in recorder.actions(keepTiming: keepTiming) { add(a) }
    }

    private func capture(_ event: NSEvent) {
        guard let usage = MacKeys.usage(forMacKeyCode: event.keyCode) else { return }
        let time = event.timestamp - ProcessInfo.processInfo.systemUptime + Date().timeIntervalSince(startTime)
        switch event.type {
        case .keyDown: recorder.record(usage: usage, isDown: true, at: time)
        case .keyUp: recorder.record(usage: usage, isDown: false, at: time)
        case .flagsChanged:
            // The raw flags say which side's modifier it is.
            let mask: UInt = [0xE0: 0x1, 0xE4: 0x2000, 0xE1: 0x2, 0xE5: 0x4, 0xE2: 0x20, 0xE6: 0x40, 0xE3: 0x8, 0xE7: 0x10][usage] ?? 0
            if usage == 0x39 { recorder.record(usage: usage, isDown: event.modifierFlags.contains(.capsLock), at: time) }
            else if mask != 0 { recorder.record(usage: usage, isDown: event.modifierFlags.rawValue & mask != 0, at: time) }
        default: break
        }
    }
}

// MARK: - One step

private struct StepRow: View {
    @Binding var step: DraftMacroStep
    /// Its place in the macro, so its controls are named for it ("Step 2, text to type").
    let number: Int
    /// Told when a number starts being typed (true) and when it is committed (false).
    var typing: (Bool) -> Void = { _ in }
    let remove: () -> Void
    @PerchTypeface private var interfaceFont
    /// A wait's number while it is being typed: kept as typed, then read and clamped on Return or when focus leaves (nil: the step's own value).
    @State private var waitTyped: String?
    @State private var editID = UUID()

    private func commitWait() {
        TypedEdits.done(editID)
        typing(false)
        guard let text = waitTyped else { return }
        waitTyped = nil
        // Only while the step is still a wait: a late commit (the field going away) must not turn a step of another kind into a wait.
        guard case .delay = step.action else { return }
        if let n = Int(text.filter(\.isNumber)) { step.action = .delay(min(max(n, 0), VIAMacros.maxDelay)) }
    }

    var body: some View {
        HStack(spacing: 10) {
            ReorderGrip()
            content
            Spacer(minLength: 0)
            MaterialIconButton(systemImage: "xmark.circle.fill", label: "Remove step \(number)", style: .standard, size: .small, action: remove)
                .help("Remove this step")
        }
        .padding(.vertical, 2)
    }

    private func word(_ text: String) -> some View {
        Text(text).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant)).frame(width: 64, alignment: .leading).accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch step.action {
        case .text(let s):
            word("Type")
            MaterialTextField(text: Binding(get: { s }, set: { step.action = .text(String($0.filter(VIAMacros.isTypable))) }),
                              label: "Step \(number), text to type")
        case .tap(let kc): keyRow(kc, verb: "Press") { .tap($0) }
        case .down(let kc): keyRow(kc, verb: "Hold") { .down($0) }
        case .up(let kc): keyRow(kc, verb: "Release") { .up($0) }
        case .delay(let ms):
            word("Wait")
            MaterialTextField(text: Binding(get: { waitTyped ?? "\(ms)" }, set: { waitTyped = $0; typing(true); TypedEdits.register(editID) { commitWait() } }), label: "Step \(number), wait in ms")
                .onFocusChange { if !$0 { commitWait() } }
                .onSubmit { commitWait() }
                .onDisappear { commitWait() }
                .frame(width: 140)
            Text("ms").font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant)).accessibilityHidden(true)
        case .raw(let bytes):
            Text("Something Perch doesn't understand (\(bytes.count) bytes). It is kept as it is.").font(interfaceFont.materialFont(.bodyMedium))
                .foregroundStyle(.material(.onSurfaceVariant))
        }
    }

    private func keyRow(_ kc: UInt16, verb: String, make: @escaping (UInt16) -> MacroAction) -> some View {
        HStack(spacing: 10) {
            MaterialMenu(label: "Step \(number), what it does", items: ["Press", "Hold", "Release"].map { MaterialMenuItem(id: $0, title: $0) },
                         selection: Binding(get: { verb }, set: { v in
                step.action = v == "Press" ? .tap(kc) : v == "Hold" ? .down(kc) : .up(kc)
            }), width: 150)
            MacroKeyButton(code: kc, name: "Step \(number), key") { step.action = make($0) }
        }
    }
}

/// A key in a macro: a tonal button that shows its name, and opens a grid of keys to change it (a popover with a search field).
struct MacroKeyButton: View {
    let code: UInt16
    /// What the key is for ("Step 2, key"), said before the key's name. Nil: the name alone.
    var name: String? = nil
    let pick: (UInt16) -> Void
    @State private var open = false
    @State private var search = ""

    init(code: UInt16, name: String? = nil, pick: @escaping (UInt16) -> Void) { self.code = code; self.name = name; self.pick = pick }

    private static let items: [QMKKeycode.Item] = QMKKeycode.groups(layers: 1, macros: 0, custom: [])
        .filter { ["Letters", "Numbers and symbols", "Editing", "Navigation", "Function keys", "Modifiers"].contains($0.title) }
        .flatMap(\.items).filter { $0.code > 0 && $0.code <= 0xFF }

    var body: some View {
        let shown = QMKKeycode.label(code).main
        MaterialButton(title: shown, style: .tonal, size: .small) { open = true }
            .accessibilityLabel(name.map { "\($0), \(shown)" } ?? shown)
            .frame(minWidth: 70)
            .fixedSize()
            .popover(isPresented: $open) {
                VStack(spacing: 10) {
                    MaterialTextField(text: $search, label: "Search keys", leadingSystemImage: "magnifyingglass")
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64, maximum: 92), spacing: 6)], spacing: 6) {
                            ForEach(filtered) { item in
                                KeyChoiceButton(title: item.label, help: item.detail, isSelected: item.code == code) { pick(item.code); open = false }
                            }
                        }
                    }
                }
                .padding(14).frame(width: 440, height: 380)
                .background(.material(PerchRoles.sheet))
            }
    }

    private var filtered: [QMKKeycode.Item] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? Self.items : Self.items.filter { $0.label.lowercased().contains(q) || $0.detail.lowercased().contains(q) }
    }
}
