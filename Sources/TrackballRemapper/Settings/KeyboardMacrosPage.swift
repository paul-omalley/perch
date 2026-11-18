import AppKit
import RemapperCore
import SwiftUI

// MARK: - Macros page

struct KeyboardMacrosPage: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let board = service.board(for: kind) {
            BoardMacros(board: board)
        } else {
            Form {
                Section {
                    Label("The keyboard isn't connected over USB. Plug it in by cable and its macros appear here.", systemImage: "cable.connector")
                        .foregroundStyle(.perchSecondary)
                } header: { Text(kind.title) }
            }
            .formStyle(.grouped)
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
    @State private var selected = 0
    @State private var message: String?
    @State private var recording = false
    @State private var keepTiming = false
    @State private var recorder = MacroRecorder()
    @State private var monitor: Any?
    @State private var startTime = Date()

    private var current: [MacroAction] { drafts.indices.contains(selected) ? drafts[selected].map(\.action) : [] }
    private var draftActions: [[MacroAction]] { drafts.map { $0.map(\.action) } }
    private var dirty: Bool { draftActions != board.macros }
    private var bytesUsed: Int { VIAMacros.bytesUsed(by: draftActions) }
    private var fits: Bool { VIAMacros.buffer(for: draftActions, bufferSize: board.macroBufferSize) != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Macros").perchFont(.title2, .bold)
                    Spacer()
                    if board.loading { ProgressView(value: board.progress).frame(width: 120) }
                }
                if let problem = board.problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if board.isVial { VialStatusCard(board: board) }
                if let block = board.macroEditingBlock { Label(block, systemImage: "info.circle").foregroundStyle(.perchSecondary) }
                if (board.macroCount == 0 || board.macroBufferSize == 0), !board.loading, board.problem == nil {
                    Label("This keyboard reported no macro memory (\(board.macroCount) macros, \(board.macroBufferSize) bytes), so Perch cannot edit macros on it. Its firmware may have been built without them, or it did not answer that question.",
                          systemImage: "info.circle").foregroundStyle(.perchSecondary)
                } else if !drafts.isEmpty {
                    Text("A macro is a short script the keyboard runs when you press a key that holds it. Put one on a key from the Keys page, under Macros.")
                        .perchFont(.caption).foregroundStyle(.perchSecondary)
                    let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18)) : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                    layout {
                        slotList.frame(width: stacked ? nil : 230)
                        editor.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    memoryBar
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: ShellLayout.contentMaxWidth(for: .wide), alignment: .leading).frame(maxWidth: .infinity)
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
        VStack(spacing: 6) {
            ForEach(drafts.indices, id: \.self) { i in
                Button { stopRecording(); selected = i } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("M\(i)").perchFont(.headline)
                            Text(summary(of: i)).perchFont(.caption).foregroundStyle(.perchSecondary).lineLimit(1)
                        }
                        Spacer()
                        let n = keysUsing(i)
                        if n > 0 { Text("\(n) key\(n == 1 ? "" : "s")").perchFont(.caption2).foregroundStyle(.perchTertiary) }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected == i ? Color.material(PerchRoles.accent).opacity(0.22) : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .perchPress(radius: 10, scale: false)
            }
        }
    }

    /// What a macro does in a few words. Typed text is not shown here: it may be a password.
    private func summary(of i: Int) -> String {
        let steps = drafts[i].map(\.action)
        if steps.isEmpty { return "Empty" }
        if steps.count == 1, case .text(let s) = steps[0] { return "Types \(s.count) characters" }
        return "\(steps.count) steps"
    }

    private func keysUsing(_ macro: Int) -> Int {
        guard let map = board.keymap else { return 0 }
        let code = QMKKeycode.macroBase + UInt16(macro)
        return map.codes.filter { $0 == code }.count
    }

    // MARK: The editor

    @ViewBuilder private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Macro M\(selected)").perchFont(.headline)
                Spacer()
                Menu {
                    Button("Type text") { add(.text("")) }
                    Button("Press a key") { add(.tap(0x04)) }
                    Button("Hold a key down") { add(.down(0xE1)) }
                    Button("Let a key go") { add(.up(0xE1)) }
                    Button("Wait") { add(.delay(100)) }
                } label: { Label("Add Step", systemImage: "plus") }
                    .menuStyle(.borderlessButton).fixedSize()
                Button(role: .destructive) { drafts[selected] = [] } label: { Label("Clear", systemImage: "trash") }
                    .disabled(drafts[selected].isEmpty)
            }

            recordBar

            if drafts[selected].isEmpty {
                Text("Nothing here yet. Add a step, or press Record and type what you want it to do.")
                    .foregroundStyle(.perchSecondary).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                // Drag a step by its handle to put the steps in order.
                ReorderableColumn(items: drafts[selected], spacing: 0, dividers: true,
                                  name: { step in "Step \((drafts[selected].firstIndex { $0.id == step.id } ?? 0) + 1)" },
                                  move: { from, to in drafts[selected] = ReorderMath.moved(drafts[selected], from: from, to: to) }) { item in
                    StepRow(step: stepBinding(item.id)) { drafts[selected].removeAll { $0.id == item.id } }
                        .padding(.horizontal, 10).padding(.vertical, 4)
                }
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            HStack {
                Button("Save to Keyboard") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!dirty || !fits || board.macrosSaving || board.macroEditingBlock != nil || board.writesAreLocked)
                Button("Revert") { syncFromBoard(); message = nil }.disabled(!dirty)
                if board.macrosSaving { ProgressView().controlSize(.small) }
                if board.writesAreLocked { Text("Unlock the keyboard first.").perchFont(.caption).foregroundStyle(.orange) }
                if !fits { Text("Too big for the keyboard's macro memory, or it holds text the keyboard cannot type.")
                    .perchFont(.caption).foregroundStyle(.orange) }
                else if let message { Text(message).perchFont(.caption).foregroundStyle(.perchSecondary) }
            }
        }
    }

    private var recordBar: some View {
        HStack(spacing: 12) {
            Button {
                recording ? stopRecording(commit: true) : startRecording()
            } label: {
                Label(recording ? "Stop Recording" : "Record", systemImage: recording ? "stop.circle.fill" : "record.circle")
                    .foregroundStyle(recording ? .red : .primary)
            }
            Toggle("Keep my timing", isOn: $keepTiming).toggleStyle(.checkbox).disabled(recording)
            if recording { Text("Type now. Everything you press is captured, nothing is sent to other apps.").perchFont(.caption).foregroundStyle(.perchSecondary) }
        }
    }

    private var memoryBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(min(bytesUsed, board.macroBufferSize)), total: Double(max(board.macroBufferSize, 1)))
                .tint(fits ? Color.material(PerchRoles.accent) : .orange)
            Text("\(bytesUsed) of \(board.macroBufferSize) bytes of macro memory used, shared by all \(board.macroCount) macros.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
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
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ReorderGrip()
            content
            Spacer(minLength: 0)
            Button(role: .destructive, action: remove) { Image(systemName: "xmark.circle.fill") }
                .perchPress(radius: 6).foregroundStyle(.perchSecondary).help("Remove this step")
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var content: some View {
        switch step.action {
        case .text(let s):
            Text("Type").foregroundStyle(.perchSecondary).frame(width: 64, alignment: .leading)
            TextField("Text to type", text: Binding(
                get: { s },
                set: { step.action = .text(String($0.filter(VIAMacros.isTypable))) }))
                .textFieldStyle(.roundedBorder)
        case .tap(let kc): keyRow(kc, verb: "Press") { .tap($0) }
        case .down(let kc): keyRow(kc, verb: "Hold") { .down($0) }
        case .up(let kc): keyRow(kc, verb: "Release") { .up($0) }
        case .delay(let ms):
            Text("Wait").foregroundStyle(.perchSecondary).frame(width: 64, alignment: .leading)
            TextField("ms", value: Binding(get: { ms }, set: { step.action = .delay(min(max($0, 0), VIAMacros.maxDelay)) }), format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 80)
            Text("ms").foregroundStyle(.perchSecondary)
        case .raw(let bytes):
            Text("Something Perch doesn't understand (\(bytes.count) bytes). It is kept as it is.").foregroundStyle(.perchSecondary)
        }
    }

    private func keyRow(_ kc: UInt16, verb: String, make: @escaping (UInt16) -> MacroAction) -> some View {
        HStack {
            Menu {
                Button("Press") { step.action = .tap(kc) }
                Button("Hold") { step.action = .down(kc) }
                Button("Release") { step.action = .up(kc) }
            } label: { Text(verb) }
                .menuStyle(.borderlessButton).fixedSize().frame(width: 64, alignment: .leading)
            MacroKeyButton(code: kc) { step.action = make($0) }
        }
    }
}

/// A key in a macro: shows its name, and opens a grid of keys to change it.
struct MacroKeyButton: View {
    let code: UInt16
    let pick: (UInt16) -> Void
    @State private var open = false
    @State private var search = ""

    private static let items: [QMKKeycode.Item] = QMKKeycode.groups(layers: 1, macros: 0, custom: [])
        .filter { ["Letters", "Numbers and symbols", "Editing", "Navigation", "Function keys", "Modifiers"].contains($0.title) }
        .flatMap(\.items).filter { $0.code > 0 && $0.code <= 0xFF }

    var body: some View {
        Button { open = true } label: {
            Text(QMKKeycode.label(code).main).frame(minWidth: 70)
        }
        .buttonStyle(.bordered)
        .popover(isPresented: $open) {
            VStack(spacing: 8) {
                TextField("Search keys", text: $search).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 58, maximum: 84), spacing: 6)], spacing: 6) {
                        ForEach(filtered) { item in
                            Button { pick(item.code); open = false } label: {
                                Text(item.label).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 28)
                            }
                            .buttonStyle(.bordered).help(item.detail)
                        }
                    }
                }
            }
            .padding(12).frame(width: 420, height: 360)
        }
    }

    private var filtered: [QMKKeycode.Item] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? Self.items : Self.items.filter { $0.label.lowercased().contains(q) || $0.detail.lowercased().contains(q) }
    }
}
