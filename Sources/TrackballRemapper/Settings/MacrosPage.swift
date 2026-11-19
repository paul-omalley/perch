import AppKit
import RemapperCore
import SwiftUI

// Macros: named lists of steps that a button, wheel notch or gesture plays (Task 15b: Material). They belong to Perch, not to a device, so they are made
// here and chosen from any control's action list ("Run a macro"). The format is shared with Perch for Windows (docs/perch-macros-format.md).
// What a macro is and does did not change (the same config, the same undoable Delete, the same recording session and the same three-second Test). What
// changed is the look: the macros as a list whose chosen one is the secondary container, the editor as segmented sections, each step's controls named for
// its place ("Step 2, text to type"), one layout per step at every width, the numbers typed and read only when committed, and the controls whose words
// follow what they do (Record, Test, Capture) each ONE button, so keyboard focus stays on them. While pictures are being made (`AutomationPictures.active`)
// Record, Test and Stop All write a line down instead of listening to the keyboard or playing anything.

/// Macros: named lists of steps that a button, wheel notch or gesture plays.
struct MacrosPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var player = MacroPlayer.shared
    @State private var stacked = false
    @State private var selectedID: String?

    private var macros: [PerchMacro] { store.config.macroList }
    private var selected: PerchMacro? { selectedID.flatMap { store.config.macro(withID: $0) } }
    private var running: Set<String> { AutomationPictures.macrosRunning ?? player.running }

    var body: some View {
        MaterialSettingsPage(column: .wide) {
            PageNoticeCard(text: "Do not put passwords in macros: text is stored in plain text in your config and in backups.")
            // One layout for the page's width, chosen once: side by side, or the list over the editor below 780.
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 28)) : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
            layout {
                list.frame(width: stacked ? nil : 260)
                Group {
                    if let macro = selected {
                        MacroEditor(macro: binding(for: macro.id), store: store, running: running.contains(macro.id)).id(macro.id)
                    } else {
                        SystemStatusCard(tone: .quiet, symbol: "list.bullet.rectangle", title: macros.isEmpty ? "No macros yet" : "No macro chosen",
                                         message: macros.isEmpty ? "Choose New to make one, then choose it on a button or gesture with the action Run a macro."
                                                                 : "Choose a macro in the list to edit it.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .pageHeader("Macros", detail: "Lists of keys, text, waits and clicks that a button, wheel notch or gesture can play.", nav: nav,
                    column: ShellLayout.headerColumn(for: .wide, side: 28), side: 56) {
            MaterialButton(title: "Stop All Macros", systemImage: "stop.circle", style: .tonal, size: .small, isDestructive: true) {
                AutomationPictures.perform("macro.stopAll") { player.stopAll() }
            }
            .disabled(running.isEmpty)
            .help("Stops every macro that is playing and lets go of every key and button it holds")
            .fixedSize()
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 780 } action: { stacked = $0 }
        .onAppear { if selectedID == nil || selected == nil { selectedID = macros.first?.id } }
    }

    // MARK: The list

    private var list: some View {
        MaterialSettingsSection("Macros") {
            ForEach(macros) { m in
                MaterialListItem(headline: m.name.isEmpty ? "Unnamed macro" : m.name, supporting: rowSubtitle(m), isSelected: selectedID == m.id, action: { TypedEdits.commitPending(); selectedID = m.id }, trailing: {
                    if running.contains(m.id) { SystemChip(text: "Playing", systemImage: "play.fill", tone: .good) }
                })
                .spokenValue(running.contains(m.id) ? "\(rowSubtitle(m)), Playing" : rowSubtitle(m))
                .perchInsertRemove()
            }
            if macros.isEmpty { MaterialNoteItem(text: "None yet.") }
            SystemActionsBlock {
                MaterialButton(title: "New", systemImage: "plus", style: .tonal, size: .small) { newMacro() }
                    .accessibilityLabel("New macro")
                MaterialButton(title: "Duplicate", systemImage: "plus.square.on.square", style: .text, size: .small) { duplicateSelected() }
                    .accessibilityLabel(selected.map { "Duplicate \($0.name.isEmpty ? "Unnamed macro" : $0.name)" } ?? "Duplicate")
                    .disabled(selected == nil)
                MaterialButton(title: "Delete", systemImage: "trash", style: .text, size: .small, isDestructive: true) { deleteSelected() }
                    .accessibilityLabel(selected.map { "Delete \($0.name.isEmpty ? "Unnamed macro" : $0.name)" } ?? "Delete")
                    .disabled(selected == nil)
            }
        }
    }

    private func rowSubtitle(_ m: PerchMacro) -> String {
        let uses = store.config.bindingCount(forMacro: m.id)
        return "\(m.summary) · " + (uses == 0 ? "not used yet" : "used by \(uses)")
    }

    // MARK: Changing the list

    private func binding(for id: String) -> Binding<PerchMacro> {
        Binding(get: { store.config.macro(withID: id) ?? PerchMacro(id: id, name: "") },
                set: { new in
                    var list = store.config.macroList
                    if let i = list.firstIndex(where: { $0.id.lowercased() == id.lowercased() }), list[i] != new { list[i] = new; store.config.macroList = list }
                })
    }

    private func uniqueName(_ base: String) -> String {
        let taken = Set(macros.map(\.name))
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    private func newMacro() {
        TypedEdits.commitPending()
        let m = PerchMacro(name: uniqueName("New macro"))
        store.config.macroList += [m]
        selectedID = m.id
    }

    private func duplicateSelected() {
        TypedEdits.commitPending()
        guard var copy = selected else { return }
        copy.id = PerchMacro.newID()
        copy.name = uniqueName("\(copy.name) copy")
        store.config.macroList += [copy]
        selectedID = copy.id
    }

    private func deleteSelected() {
        TypedEdits.commitPending()
        guard let id = selectedID, let macro = selected else { return }
        AutomationPictures.perform("macro.stop \(id)") { player.stop(id) }
        let index = macros.firstIndex { $0.id == id } ?? 0
        let uses = store.config.bindingCount(forMacro: id)
        let name = macro.name.isEmpty ? "the macro" : "\"\(macro.name)\""
        store.undoable("Deleted \(name)" + (uses == 0 ? "" : ", used by \(uses)"), afterUndo: { selectedID = id }) { ConfigEdits.deleteMacro(id, in: &$0) }
        let rest = store.config.macroList
        selectedID = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
    }
}

// MARK: - The editor

private struct MacroEditor: View {
    @Binding var macro: PerchMacro
    @ObservedObject var store: SettingsStore
    let running: Bool
    @StateObject private var recording = MacroRecordingSession()
    @State private var keepTiming = true
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var notice: String?
    /// Pictures and the check: Record turns into Stop without listening to the keyboard.
    @State private var pictureRecording = false
    /// A name for each step that stays with it when steps are moved, so a row that is dragged is the same row before and after.
    @State private var stepIDs: [Int] = []
    @State private var nextStepID = 1

    private var isRecording: Bool { AutomationPictures.active ? pictureRecording : recording.isRecording }
    private var playable: Bool { !MacroPlanner.pass(macro).isEmpty }
    private var name: String { macro.name.isEmpty ? "the macro" : macro.name }
    private var hasAccessibility: Bool { AutomationPictures.macroAccessibility ?? Permissions.accessibility }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            settings
            steps
            test
        }
        .onDisappear { recording.cancel(); countdownTask?.cancel() }
    }

    // MARK: Settings

    private var settings: some View {
        MaterialSettingsSection("Macro", footer: macro.mode == .toggle ? "A macro that starts and stops with each press always stops when pressed again." : nil) {
            MaterialListBlock { MaterialTextField(text: $macro.name, label: "Name") }
            MaterialPickItem(title: "When used", supporting: modeHelp, options: MacroMode.allCases.map { ($0, $0.title) }, selection: $macro.mode)
            if macro.mode == .repeatCount {
                numberItem("Times to repeat", value: macro.repeatCount, range: 1...MacroLimits.maxRepeatCount, unit: "times", steps: true) { macro.repeatCount = $0 }
            }
            if macro.mode != .once {
                numberItem("Pause between repeats", value: macro.gapMs, range: 0...MacroLimits.maxGapMilliseconds, unit: "ms",
                           note: "Never less than 10 ms, so a loop cannot spin. A run always ends after 10 minutes.") { macro.gapMs = $0 }
            }
            MaterialPickItem(title: "If it is already playing", options: MacroIfRunning.allCases.map { ($0, $0.title) }, selection: $macro.ifRunning)
                .disabled(macro.mode == .toggle)
        }
    }

    /// A number with its words: the typed field (read on Return or when focus leaves), and a minus and plus when `steps`.
    private func numberItem(_ title: String, value: Int, range: ClosedRange<Int>, unit: String, steps: Bool = false, note: String? = nil, set: @escaping (Int) -> Void) -> some View {
        MaterialListBlock(spacing: 6) {
            HStack(spacing: 8) {
                Text(title).accessibilityHidden(true).frame(maxWidth: .infinity, alignment: .leading)
                MaterialTypedNumberField(label: "\(title), \(unit)", value: value, range: range, width: 140, stepLabel: steps ? title.lowercased() : nil, commit: set)
            }
            if let note { MaterialRowNote(text: note) }
        }
    }

    private var modeHelp: String {
        switch macro.mode {
        case .once: return "Plays the steps once each time the control is used."
        case .repeatWhileHeld: return "Plays the steps again and again while a button is held, and finishes the pass it is in when you let go. A wheel notch or gesture is not held, so it plays once."
        case .toggle: return "One press starts it looping. The next press stops it."
        case .repeatCount: return "Plays the steps the number of times below each time the control is used."
        }
    }

    // MARK: Steps

    private var steps: some View {
        MaterialSettingsSection("Steps (\(macro.steps.count) of \(MacroLimits.maxSteps))", footer: macro.problems.isEmpty ? nil : macro.problems.joined(separator: " ")) {
            MaterialListBlock(spacing: 10) {
                ChipFlow(spacing: 8, lineSpacing: 8) {
                    MaterialActionMenuButton(look: .tonal(title: "Add Step", systemImage: "plus"), label: "Add Step to \(name)",
                                             entries: { StepKind.allCases.map { .item(id: $0.rawValue, title: $0.title, enabled: macro.steps.count < MacroLimits.maxSteps) } },
                                             choose: { id in if let kind = StepKind(rawValue: id) { addStep(kind.newStep()) } })
                        .disabled(macro.steps.count >= MacroLimits.maxSteps)
                    MaterialButton(title: "Clear", systemImage: "trash", style: .text, size: .small, isDestructive: true) { TypedEdits.commitPending(); macro.steps = []; stepIDs = [] }
                        .accessibilityLabel("Clear the steps of \(name)")
                        .disabled(macro.steps.isEmpty).fixedSize()
                }
                recordBar
            }
            if macro.steps.isEmpty {
                MaterialNoteItem(text: "Nothing here yet. Add a step, or press Record and type what you want it to do.")
            } else {
                // The steps can be dragged by their handle; the step numbers follow the new order.
                MaterialListBlock(spacing: 0) {
                    ReorderableColumn(items: stepItems, spacing: 0, dividers: true, label: "steps", name: { "Step \($0.index + 1)" },
                                      move: { from, to in moveStep(from: from, to: to) }) { item in
                        MacroStepRow(step: stepBinding(id: item.id), number: item.index + 1,
                                     canAdd: macro.steps.count < MacroLimits.maxSteps,
                                     addBelow: { kind in insertStep(kind.newStep(), at: min(item.index + 1, macro.steps.count)) },
                                     remove: { removeStep(at: item.index) })
                            .padding(.vertical, 6)
                    }
                }
                .onAppear(perform: reconcileStepIDs)
                .onChange(of: macro.steps.count) { _, _ in reconcileStepIDs() }
            }
        }
    }

    // MARK: Keeping a name with each step

    private struct StepItem: Identifiable { let id: Int; let index: Int }

    private var stepItems: [StepItem] {
        // A step that has no name yet gets the one `reconcileStepIDs` is about to give it, so a row keeps its identity through that.
        macro.steps.indices.map { i in StepItem(id: stepIDs.indices.contains(i) ? stepIDs[i] : nextStepID + (i - stepIDs.count), index: i) }
    }

    /// Steps can also arrive from outside (a recording, an undo): give the new ones a name and drop the ones that have gone.
    private func reconcileStepIDs() {
        while stepIDs.count < macro.steps.count { stepIDs.append(nextStepID); nextStepID += 1 }
        if stepIDs.count > macro.steps.count { stepIDs.removeLast(stepIDs.count - macro.steps.count) }
    }

    // Every change to the list first commits a number still being typed in a step (into that step), so nothing typed lands on a step that moved into
    // its place.
    private func moveStep(from: Int, to: Int) {
        TypedEdits.commitPending()
        reconcileStepIDs()
        macro.steps = ReorderMath.moved(macro.steps, from: from, to: to)
        stepIDs = ReorderMath.moved(stepIDs, from: from, to: to)
    }

    private func insertStep(_ step: MacroStep, at index: Int) {
        TypedEdits.commitPending()
        reconcileStepIDs()
        guard macro.steps.count < MacroLimits.maxSteps else { return }
        macro.steps.insert(step, at: index)
        stepIDs.insert(nextStepID, at: min(index, stepIDs.count)); nextStepID += 1
    }

    private func removeStep(at index: Int) {
        TypedEdits.commitPending()
        reconcileStepIDs()
        guard macro.steps.indices.contains(index) else { return }
        macro.steps.remove(at: index)
        stepIDs.remove(at: index)
    }

    /// A step by its stable id, not its place: a commit that arrives after the step has gone (a field's last word as its row disappears) changes nothing,
    /// instead of writing over the step that took its place.
    private func stepBinding(id: Int) -> Binding<MacroStep> {
        Binding(get: { place(of: id).map { macro.steps[$0] } ?? MacroStep.wait(10) },
                set: { new in if let i = place(of: id) { macro.steps[i] = new } })
    }

    /// Where the step with this id is now: its place among the named steps, or, for a step not named yet, the place `stepItems` gave it.
    private func place(of id: Int) -> Int? {
        let i = stepIDs.firstIndex(of: id) ?? (id >= nextStepID ? stepIDs.count + (id - nextStepID) : nil)
        return i.flatMap { macro.steps.indices.contains($0) ? $0 : nil }
    }

    private func addStep(_ step: MacroStep) {
        TypedEdits.commitPending()
        guard macro.steps.count < MacroLimits.maxSteps else { return }
        macro.steps.append(step)
    }

    // MARK: Recording

    /// Record is ONE button whose words follow what it is doing (Record, then Stop), so keyboard focus stays on it.
    private var recordBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            ChipFlow(spacing: 12, lineSpacing: 8) {
                MaterialButton(title: isRecording ? "Stop" : "Record", systemImage: isRecording ? "stop.circle.fill" : "record.circle",
                               style: .tonal, size: .small, isDestructive: isRecording) {
                    if isRecording { stopRecording() } else { startRecording() }
                }
                .accessibilityLabel(isRecording ? "Stop recording into \(name)" : "Record into \(name)")
                .disabled(!isRecording && (running || countdown != nil))
                .fixedSize()
                KeyboardCheckItem(title: "Keep my timing", isOn: $keepTiming).disabled(isRecording)
            }
            if isRecording {
                MaterialRowNote(text: recording.isPaused ? "Paused: a password field has the focus" : "Recording… \(recording.heard) keys heard, \(recording.secondsLeft) s left", warning: true)
                MaterialRowNote(text: recording.hearsEverything
                     ? "Press the keys you want. They are captured, not sent to other apps, and nothing is saved until you press Stop. It stops by itself after 2 minutes."
                     : "Perch has no Accessibility permission, so it only hears keys pressed while this window is in front, and not system shortcuts such as Command-Space. Nothing is saved until you press Stop.")
            } else {
                MaterialRowNote(text: keepTiming ? "Waits are the real pauses, rounded to 10 ms." : "Every step is 50 ms after the one before.")
            }
            if let notice { MaterialRowNote(text: notice) }
        }
        .onAppear { recording.onTimeUp = { stopRecording() } }
    }

    private func startRecording() {
        notice = nil
        if AutomationPictures.active { AutomationPictures.record("macro.record \(macro.name)"); pictureRecording = true; return }
        recording.onTimeUp = { stopRecording() }
        recording.start()
    }

    private func stopRecording() {
        if AutomationPictures.active { AutomationPictures.record("macro.stopRecording \(macro.name)"); pictureRecording = false; notice = "Nothing was recorded."; return }
        let steps = recording.finish(keepTiming: keepTiming)
        guard !steps.isEmpty else { notice = "Nothing was recorded."; return }
        let room = MacroLimits.maxSteps - macro.steps.count
        macro.steps += steps.prefix(max(room, 0))
        notice = steps.count > room ? "Added \(max(room, 0)) steps. A macro holds at most \(MacroLimits.maxSteps), so the rest were left out."
                                    : "Added \(steps.count) step\(steps.count == 1 ? "" : "s") to the end. You can edit them below."
    }

    // MARK: Test

    /// Test is ONE button whose words follow what it is doing (Test, Starting in 3… Cancel, Stop), so keyboard focus stays on it.
    private var test: some View {
        let title = running ? "Stop" : (countdown.map { "Starting in \($0)… Cancel" } ?? "Test")
        return MaterialSettingsSection("Try it", footer: "Test waits 3 seconds so you can switch to the app you want to try it in, then plays the macro once for real. A repeat-while-held macro plays once in a test; a start-and-stop macro keeps going until you stop it.") {
            MaterialListBlock(spacing: 8) {
                MaterialButton(title: title, systemImage: running ? "stop.fill" : (countdown == nil ? "play.fill" : "xmark.circle"),
                               style: running || countdown != nil ? .tonal : .filled, size: .small, isDestructive: running) {
                    if running { AutomationPictures.perform("macro.stop \(macro.id)") { MacroPlayer.shared.stop(macro.id) } }
                    else if countdown != nil { countdownTask?.cancel(); countdown = nil }
                    else { TypedEdits.commitPending(); beginTest() }
                }
                .accessibilityLabel(running ? "Stop \(name)" : countdown != nil ? "\(title) the test of \(name)" : "Test \(name)")
                .disabled(!running && countdown == nil && (!playable || isRecording))
                .fixedSize()
                if !hasAccessibility { MaterialRowNote(text: "Accessibility permission is needed to send keys and clicks.", warning: true) }
            }
        }
    }

    private func beginTest() {
        countdownTask?.cancel()
        let snapshot = macro
        countdownTask = Task { @MainActor in
            for n in stride(from: 3, to: 0, by: -1) {
                countdown = n
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { countdown = nil; return }
            }
            countdown = nil
            if AutomationPictures.active { AutomationPictures.record("macro.play \(snapshot.name)"); return }
            if MacroPlayer.shared.start(snapshot, owner: nil, instant: true) == .ignored { notice = "Perch is paused, or the macro is already playing." }
        }
    }
}

// MARK: - One step

private enum StepKind: String, CaseIterable, Identifiable {
    case key, text, wait, mouse, scroll, action
    var id: String { rawValue }

    var title: String {
        switch self {
        case .key: return "Press a key"
        case .text: return "Type text"
        case .wait: return "Wait"
        case .mouse: return "Mouse button"
        case .scroll: return "Scroll"
        case .action: return "Run a Perch action"
        }
    }

    var symbol: String {
        switch self {
        case .key: return "keyboard"
        case .text: return "textformat"
        case .wait: return "timer"
        case .mouse: return "computermouse"
        case .scroll: return "arrow.up.and.down"
        case .action: return "bolt"
        }
    }

    func newStep() -> MacroStep {
        switch self {
        case .key: return .key(0x04)
        case .text: return .text("")
        case .wait: return .wait(100)
        case .mouse: return .mouse(.left)
        case .scroll: return .scroll(y: 3)
        case .action: return .action(ActionSpec(.shortcut))
        }
    }
}

private extension MacroStep.Content {
    var kind: StepKind? {
        switch self {
        case .key: return .key
        case .text: return .text
        case .wait: return .wait
        case .mouse: return .mouse
        case .scroll: return .scroll
        case .action: return .action
        case .unknown: return nil
        }
    }
}

/// The action kinds a step cannot be: the ones that are held or toggled, a gesture, an Actions Ring, a shell command or another macro.
private let actionStepHidden: Set<String> = [
    ActionCatalog.none, ActionCatalog.highlighter, ActionCatalog.slowPointer, ActionCatalog.scrollMode, ActionCatalog.gesture,
    ActionCatalog.press, ActionCatalog.ring, ActionCatalog.haptic, ActionCatalog.shell, ActionCatalog.macro, ActionCatalog.disable,
]

/// One step: its handle, its number, its type and, under them, its fields, in the same layout at every width (a layout that swapped with the width made
/// rows differ from each other and dropped keyboard focus when the window was resized). Every control is named for the step ("Step 2, key").
private struct MacroStepRow: View {
    @Binding var step: MacroStep
    let number: Int
    let canAdd: Bool
    let addBelow: (StepKind) -> Void
    let remove: () -> Void
    @PerchTypeface private var interfaceFont

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ReorderGrip()
                Text("\(number)").monospacedDigit().foregroundStyle(.material(.onSurfaceVariant)).frame(width: 26, alignment: .trailing).accessibilityHidden(true)
                if let kind = step.content.kind {
                    MaterialMenu(label: "Step \(number), type", items: StepKind.allCases.map { MaterialMenuItem(id: $0.rawValue, title: $0.title, systemImage: $0.symbol) },
                                 selection: Binding(get: { kind.rawValue }, set: { id in
                                     guard id != kind.rawValue, let new = StepKind(rawValue: id) else { return }
                                     // A number still being typed in this step is settled first, while the step is still that kind (a click on the menu
                                     // does not take focus), so it can never land on the new kind.
                                     TypedEdits.commitPending()
                                     step.content = new.newStep().content
                                 }),
                                 width: 210)
                } else {
                    MaterialRowNote(text: "A step this version of Perch does not understand. It is kept as it is, and skipped when the macro plays.")
                }
                Spacer(minLength: 0)
                MaterialActionMenuButton(look: .icon(systemImage: "plus.circle"), label: "Add a step below step \(number)",
                                         entries: { StepKind.allCases.map { .item(id: $0.rawValue, title: $0.title) } },
                                         choose: { id in if let kind = StepKind(rawValue: id) { addBelow(kind) } })
                    .disabled(!canAdd)
                MaterialIconButton(systemImage: "xmark.circle.fill", label: "Remove step \(number)", style: .standard, size: .small, action: remove)
                    .help("Remove this step")
            }
            if step.content.kind != nil, step.content.kind != .action {
                ChipFlow(spacing: 8, lineSpacing: 8) { fields }
                    .padding(.leading, 48)
            }
            if case .action = step.content { actionEditor.padding(.leading, 48) }
        }
    }

    private func word(_ text: String) -> some View {
        Text(text).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant)).accessibilityHidden(true)
            .frame(minHeight: 40)
    }

    // MARK: Fields for each type

    @ViewBuilder private var fields: some View {
        switch step.content {
        case .key(let usage, let action):
            MaterialMenu(label: "Step \(number), key action", items: MacroKeyAction.allCases.map { MaterialMenuItem(id: $0.rawValue, title: $0.title) },
                         selection: Binding(get: { action.rawValue }, set: { if let a = MacroKeyAction(rawValue: $0) { step.content = .key(usage: usage, action: a) } }), width: 130)
            MacroKeyField(number: number, usage: Binding(get: { usage }, set: { step.content = .key(usage: $0, action: action) }))
        case .text(let text):
            MaterialTextField(text: Binding(get: { text }, set: { step.content = .text($0) }), label: "Step \(number), text to type")
                .frame(minWidth: 260)
        case .wait(let ms):
            MaterialTypedNumberField(label: "Step \(number), wait in ms", value: ms, range: MacroLimits.minWaitMilliseconds...MacroLimits.maxWaitMilliseconds, width: 160) {
                // Only while the step is still a wait: a late commit (the field going away) must not turn a step of another kind back into a wait.
                if case .wait = step.content { step.content = .wait(ms: $0) }
            }
        case .mouse(let button, let action, let count):
            MaterialMenu(label: "Step \(number), button", items: MacroMouseButton.allCases.map { MaterialMenuItem(id: $0.rawValue, title: $0.title) },
                         selection: Binding(get: { button.rawValue }, set: { if let b = MacroMouseButton(rawValue: $0) { step.content = .mouse(button: b, action: action, count: count) } }), width: 130)
            MaterialMenu(label: "Step \(number), mouse action", items: MacroMouseAction.allCases.map { MaterialMenuItem(id: $0.rawValue, title: $0.title) },
                         selection: Binding(get: { action.rawValue }, set: { if let a = MacroMouseAction(rawValue: $0) { step.content = .mouse(button: button, action: a, count: count) } }), width: 130)
            if action == .click {
                word("\(count) click\(count == 1 ? "" : "s")")
                KeyboardNumberSteps(label: "clicks for step \(number)", value: count, range: 1...MacroLimits.maxClickCount) {
                    step.content = .mouse(button: button, action: action, count: $0)
                }
            }
        case .scroll(let x, let y):
            MaterialTypedNumberField(label: "Step \(number), lines up", value: y, range: -10_000...10_000, width: 150) { if case .scroll(let x, _) = step.content { step.content = .scroll(x: x, y: $0) } }
            MaterialTypedNumberField(label: "Step \(number), lines right", value: x, range: -10_000...10_000, width: 150) { if case .scroll(_, let y) = step.content { step.content = .scroll(x: $0, y: y) } }
            word("Negative numbers scroll down and left")
        case .action, .unknown:
            EmptyView()
        }
    }

    private var actionRow: Binding<ButtonRow> {
        Binding(get: { if case .action(let spec) = step.content { return ButtonRow(action: spec) } else { return ButtonRow() } },
                set: { row in
                    if let spec = row.makeBinding(trigger: Trigger(.hidBit, 99))?.action, MacroStep.allowedActionKinds.contains(spec.kind) { step.content = .action(spec) }
                })
    }

    /// The same choices and fields as a button's action list, without the ones a step cannot be, on a tier above the step (as the Trackpad page's editor).
    @ViewBuilder private var actionEditor: some View {
        MaterialListSection(title: nil, tier: .high) {
            MaterialListBlock(spacing: 6) {
                Text("Action").accessibilityHidden(true)
                ActionPicker(row: actionRow, defaultID: "", title: "Step \(number), action", hidden: actionStepHidden, showsTitle: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if ParameterEditor.hasContent(actionRow.wrappedValue.actionID) {
                ParameterEditor(row: actionRow, globalSlowPercent: 30, material: true)
            }
            if case .action(let spec) = step.content, !MacroPlanner.isPlayable(spec) {
                MaterialNoteItem(text: "Fill this in. Until you do, this step is skipped.", warning: true)
            }
            if actionRow.wrappedValue.actionID != ActionCatalog.none, case .action(let spec) = step.content, spec.kind == .system || spec.kind == .launch {
                MaterialNoteItem(text: "The macro does not wait for this to finish. Add a Wait step after it if the next step depends on it.")
            }
        }
    }
}

// MARK: - A key to press

/// Shows the key a step uses (the key button opens the list of keys). Capture is ONE button whose words follow (Capture, Press the key…): click it, then
/// press the key to set it.
private struct MacroKeyField: View {
    let number: Int
    @Binding var usage: Int
    @State private var capturing = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            MacroKeyButton(code: UInt16(clamping: usage), name: "Step \(number), key") { usage = Int($0) }
            MaterialButton(title: capturing ? "Press the key…" : "Capture", style: .text, size: .small) { capturing ? stop() : start() }
                .accessibilityLabel(capturing ? "Step \(number), press the key…" : "Capture the key for step \(number)")
                .help("Click, then press the key you want")
                .fixedSize()
        }
        .onDisappear { stop() }
    }

    private func start() {
        capturing = true
        if AutomationPictures.active { AutomationPictures.record("macro.capture \(number)"); return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            guard let found = MacKeys.usage(forMacKeyCode: event.keyCode) else { return nil }
            if event.type == .flagsChanged {
                // Only the press of a modifier counts, not its release.
                let bits: [UInt16: UInt] = [0xE0: 0x1, 0xE4: 0x2000, 0xE1: 0x2, 0xE5: 0x4, 0xE2: 0x20, 0xE6: 0x40, 0xE3: 0x8, 0xE7: 0x10]
                guard let bit = bits[found], event.modifierFlags.rawValue & bit != 0 else { return nil }
            }
            usage = Int(found)
            stop()
            return nil
        }
    }

    private func stop() {
        capturing = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - Choosing a macro for a control

/// The macro a control plays, chosen from the ones that exist. A binding whose macro has gone says so.
struct MacroChooser: View {
    @Binding var target: String
    let macros: [PerchMacro]

    private var match: PerchMacro? { macros.first { $0.id.lowercased() == target.lowercased() } }

    var body: some View {
        Picker("Macro", selection: Binding(get: { match?.id ?? target }, set: { target = $0 })) {
            if target.isEmpty { Text("Choose a macro…").tag("") }
            else if match == nil { Text(MacroLookup.notFoundTitle).tag(target) }
            ForEach(macros) { Text($0.name).tag($0.id) }
        }
        .pickerStyle(.menu)
        .accessibilityLabel("Macro")       // a menu picker's own title is not its accessible name (the shell check found the Action picker unnamed the same way)
        if macros.isEmpty {
            Text("There are no macros yet. Make one on the Macros page, which is on Home.").perchFont(.caption).foregroundStyle(.perchSecondary)
        } else if !target.isEmpty, match == nil {
            Label("Macro not found. It may have been deleted, or not have reached this Mac yet. Choose another.", systemImage: "exclamationmark.triangle.fill")
                .perchFont(.caption).foregroundStyle(.orange)
        }
    }
}
