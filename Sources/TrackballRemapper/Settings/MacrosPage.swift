import AppKit
import RemapperCore
import SwiftUI

/// Macros: named lists of steps that a button, wheel notch or gesture plays. They belong to Perch, not to a device, so they are made
/// here and chosen from any control's action list ("Run a macro"). The format is shared with Perch for Windows
/// (docs/perch-macros-format.md).
struct MacrosPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var player = MacroPlayer.shared
    @State private var stacked = false
    @State private var selectedID: String?

    private var macros: [PerchMacro] { store.config.macroList }
    private var selected: PerchMacro? { selectedID.flatMap { store.config.macro(withID: $0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                passwordWarning
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18)) : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
                layout {
                    list.frame(width: stacked ? nil : 250, height: stacked ? 230 : nil)
                    Group {
                        if let macro = selected {
                            MacroEditor(macro: binding(for: macro.id), store: store).id(macro.id)
                        } else {
                            Text(macros.isEmpty ? "No macros yet. Choose New to make one, then choose it on a button or gesture with the action Run a macro."
                                                : "Choose a macro on the left to edit it.")
                                .foregroundStyle(.perchSecondary).frame(maxWidth: .infinity, minHeight: 160)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 18)
            .frame(maxWidth: ShellLayout.contentMaxWidth(for: .wide), alignment: .leading).frame(maxWidth: .infinity)
        }
        .pageHeader("Macros", detail: "Lists of keys, text, waits and clicks that a button, wheel notch or gesture can play.", nav: nav, column: ShellLayout.headerColumn(for: .wide, side: 28), side: 56) {
            Button(role: .destructive) { player.stopAll() } label: { Label("Stop All Macros", systemImage: "stop.circle") }
                .disabled(player.running.isEmpty)
                .help("Stops every macro that is playing and lets go of every key and button it holds")
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 780 } action: { stacked = $0 }
        .onAppear { if selectedID == nil || selected == nil { selectedID = macros.first?.id } }
    }

    private var passwordWarning: some View {
        Label("Do not put passwords in macros: text is stored in plain text in your config and in backups.", systemImage: "exclamationmark.triangle.fill")
            .perchFont(.callout).foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The list

    private var list: some View {
        VStack(spacing: 8) {
            ForEach(macros) { m in
                Button { selectedID = m.id } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.name).perchFont(.headline).lineLimit(1)
                            Text(rowSubtitle(m)).perchFont(.caption).foregroundStyle(.perchSecondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if player.isRunning(m.id) { ProgressView().controlSize(.small).help("Playing now") }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selectedID == m.id ? Color.material(PerchRoles.accent).opacity(0.22) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .perchPress(radius: 10, scale: false)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selectedID == m.id ? .isSelected : [])
                .perchInsertRemove()
            }
            HStack {
                Button { newMacro() } label: { Label("New", systemImage: "plus") }
                Button { duplicateSelected() } label: { Label("Duplicate", systemImage: "plus.square.on.square") }.disabled(selected == nil)
                Button(role: .destructive) { deleteSelected() } label: { Label("Delete", systemImage: "trash") }.disabled(selected == nil)
            }
            .labelStyle(.iconOnly).buttonStyle(.bordered)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("New, duplicate or delete a macro")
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
        let m = PerchMacro(name: uniqueName("New macro"))
        store.config.macroList += [m]
        selectedID = m.id
    }

    private func duplicateSelected() {
        guard var copy = selected else { return }
        copy.id = PerchMacro.newID()
        copy.name = uniqueName("\(copy.name) copy")
        store.config.macroList += [copy]
        selectedID = copy.id
    }

    private func deleteSelected() {
        guard let id = selectedID, let macro = selected else { return }
        player.stop(id)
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
    @ObservedObject private var player = MacroPlayer.shared
    @StateObject private var recording = MacroRecordingSession()
    @State private var keepTiming = true
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var notice: String?
    /// A name for each step that stays with it when steps are moved, so a row that is dragged is the same row before and after.
    @State private var stepIDs: [Int] = []
    @State private var nextStepID = 1

    private var running: Bool { player.isRunning(macro.id) }
    private var playable: Bool { !MacroPlanner.pass(macro).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            settings
            stepsHeader
            recordBar
            stepList
            testBar
            let problems = macro.problems
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(problems, id: \.self) { Label($0, systemImage: "info.circle").perchFont(.caption).foregroundStyle(.perchSecondary) }
                }
            }
        }
        .onDisappear { recording.cancel(); countdownTask?.cancel() }
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: $macro.name).textFieldStyle(.roundedBorder).perchFont(.title3, .semibold)

            LabeledContent("When used") {
                Picker("When used", selection: $macro.mode) {
                    ForEach(MacroMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            Text(modeHelp).perchFont(.caption).foregroundStyle(.perchSecondary)

            if macro.mode == .repeatCount {
                LabeledContent("Repeat") {
                    HStack {
                        TextField("Times", value: Binding(get: { macro.repeatCount }, set: { macro.repeatCount = min(max($0, 1), MacroLimits.maxRepeatCount) }), format: .number)
                            .textFieldStyle(.roundedBorder).frame(width: 70)
                        Stepper("", value: $macro.repeatCount, in: 1...MacroLimits.maxRepeatCount).labelsHidden()
                        Text("times")
                    }
                }
            }
            if macro.mode != .once {
                LabeledContent("Pause between repeats") {
                    HStack {
                        TextField("ms", value: Binding(get: { macro.gapMs }, set: { macro.gapMs = min(max($0, 0), MacroLimits.maxGapMilliseconds) }), format: .number)
                            .textFieldStyle(.roundedBorder).frame(width: 80)
                        Text("ms")
                    }
                }
                Text("Never less than 10 ms, so a loop cannot spin. A run always ends after 10 minutes.").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
            LabeledContent("If it is already playing") {
                Picker("If it is already playing", selection: $macro.ifRunning) {
                    ForEach(MacroIfRunning.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
                .disabled(macro.mode == .toggle)
            }
            if macro.mode == .toggle {
                Text("A macro that starts and stops with each press always stops when pressed again.").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .perchCard()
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

    private var stepsHeader: some View {
        HStack {
            Text("Steps").perchFont(.headline)
            Text("\(macro.steps.count) of \(MacroLimits.maxSteps)").perchFont(.caption).foregroundStyle(.perchSecondary)
            Spacer()
            Menu {
                ForEach(StepKind.allCases) { kind in Button(kind.title) { addStep(kind.newStep()) } }
            } label: { Label("Add Step", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(macro.steps.count >= MacroLimits.maxSteps)
            Button(role: .destructive) { macro.steps = []; stepIDs = [] } label: { Label("Clear", systemImage: "trash") }
                .disabled(macro.steps.isEmpty)
        }
    }

    @ViewBuilder private var stepList: some View {
        if macro.steps.isEmpty {
            Text("Nothing here yet. Add a step, or press Record and type what you want it to do.")
                .foregroundStyle(.perchSecondary).frame(maxWidth: .infinity, minHeight: 100)
        } else {
            // The steps can be dragged by their handle; the step numbers follow the new order.
            ReorderableColumn(items: stepItems, spacing: 0, dividers: true, label: "steps", name: { "Step \($0.index + 1)" },
                              move: { from, to in moveStep(from: from, to: to) }) { item in
                MacroStepRow(step: stepBinding(item.index), number: item.index + 1,
                             canAdd: macro.steps.count < MacroLimits.maxSteps,
                             addBelow: { kind in insertStep(kind.newStep(), at: min(item.index + 1, macro.steps.count)) },
                             remove: { removeStep(at: item.index) })
                    .padding(.horizontal, 10).padding(.vertical, 4)
            }
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onAppear(perform: reconcileStepIDs)
            .onChange(of: macro.steps.count) { _, _ in reconcileStepIDs() }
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

    private func moveStep(from: Int, to: Int) {
        reconcileStepIDs()
        macro.steps = ReorderMath.moved(macro.steps, from: from, to: to)
        stepIDs = ReorderMath.moved(stepIDs, from: from, to: to)
    }

    private func insertStep(_ step: MacroStep, at index: Int) {
        reconcileStepIDs()
        guard macro.steps.count < MacroLimits.maxSteps else { return }
        macro.steps.insert(step, at: index)
        stepIDs.insert(nextStepID, at: min(index, stepIDs.count)); nextStepID += 1
    }

    private func removeStep(at index: Int) {
        reconcileStepIDs()
        guard macro.steps.indices.contains(index) else { return }
        macro.steps.remove(at: index)
        stepIDs.remove(at: index)
    }

    private func stepBinding(_ i: Int) -> Binding<MacroStep> {
        Binding(get: { macro.steps.indices.contains(i) ? macro.steps[i] : MacroStep.wait(10) },
                set: { if macro.steps.indices.contains(i) { macro.steps[i] = $0 } })
    }

    private func addStep(_ step: MacroStep) {
        guard macro.steps.count < MacroLimits.maxSteps else { return }
        macro.steps.append(step)
    }

    // MARK: Recording

    private var recordBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button {
                    if recording.isRecording { stopRecording() } else { startRecording() }
                } label: {
                    Label(recording.isRecording ? "Stop" : "Record", systemImage: recording.isRecording ? "stop.circle.fill" : "record.circle")
                        .foregroundStyle(recording.isRecording ? .red : .primary)
                }
                .disabled(!recording.isRecording && (running || countdown != nil))
                Toggle("Keep my timing", isOn: $keepTiming).toggleStyle(.checkbox).disabled(recording.isRecording)
                if recording.isRecording {
                    HStack(spacing: 6) {
                        Circle().fill(recording.isPaused ? Color.orange : Color.red).frame(width: 8, height: 8)
                        Text(recording.isPaused ? "Paused: a password field has the focus" : "Recording… \(recording.heard) keys heard, \(recording.secondsLeft) s left")
                            .perchFont(.callout, .semibold)
                            .foregroundStyle(recording.isPaused ? Color.orange : Color.red)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if recording.isRecording {
                Text(recording.hearsEverything
                     ? "Press the keys you want. They are captured, not sent to other apps, and nothing is saved until you press Stop. It stops by itself after 2 minutes."
                     : "Perch has no Accessibility permission, so it only hears keys pressed while this window is in front, and not system shortcuts such as Command-Space. Nothing is saved until you press Stop.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            } else {
                Text(keepTiming ? "Waits are the real pauses, rounded to 10 ms." : "Every step is 50 ms after the one before.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }
            if let notice { Text(notice).perchFont(.caption).foregroundStyle(.perchSecondary) }
        }
        .onAppear { recording.onTimeUp = { stopRecording() } }
    }

    private func startRecording() {
        notice = nil
        recording.onTimeUp = { stopRecording() }
        recording.start()
    }

    private func stopRecording() {
        let steps = recording.finish(keepTiming: keepTiming)
        guard !steps.isEmpty else { notice = "Nothing was recorded."; return }
        let room = MacroLimits.maxSteps - macro.steps.count
        macro.steps += steps.prefix(max(room, 0))
        notice = steps.count > room ? "Added \(max(room, 0)) steps. A macro holds at most \(MacroLimits.maxSteps), so the rest were left out."
                                    : "Added \(steps.count) step\(steps.count == 1 ? "" : "s") to the end. You can edit them below."
    }

    // MARK: Test

    private var testBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                if running {
                    Button { player.stop(macro.id) } label: { Label("Running… Stop", systemImage: "stop.fill") }
                        .buttonStyle(.borderedProminent).tint(.red)
                } else if let countdown {
                    Button { countdownTask?.cancel(); self.countdown = nil } label: { Label("Starting in \(countdown)… Cancel", systemImage: "xmark.circle") }
                } else {
                    Button { beginTest() } label: { Label("Test", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                        .disabled(!playable || recording.isRecording)
                }
                if !Permissions.accessibility {
                    Label("Accessibility permission is needed to send keys and clicks.", systemImage: "exclamationmark.triangle.fill")
                        .perchFont(.caption).foregroundStyle(.orange)
                }
            }
            Text("Test waits 3 seconds so you can switch to the app you want to try it in, then plays the macro once for real. A repeat-while-held macro plays once in a test; a start-and-stop macro keeps going until you stop it.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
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

/// The action kinds a step cannot be: the ones that are held or toggled, a gesture, a shell command or another macro.
private let actionStepHidden: Set<String> = [
    ActionCatalog.none, ActionCatalog.highlighter, ActionCatalog.slowPointer, ActionCatalog.scrollMode, ActionCatalog.gesture,
    ActionCatalog.press, ActionCatalog.haptic, ActionCatalog.shell, ActionCatalog.macro, ActionCatalog.disable,
]

private struct MacroStepRow: View {
    @Binding var step: MacroStep
    let number: Int
    let canAdd: Bool
    let addBelow: (StepKind) -> Void
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ReorderGrip().padding(.top, 1)
            Text("\(number)").monospacedDigit().foregroundStyle(.perchSecondary).frame(width: 26, alignment: .trailing).padding(.top, 4)
            VStack(alignment: .leading, spacing: 6) {
                if let kind = step.content.kind {
                    // On one line when there is room; in a narrow window the fields drop under the type, so the row never forces the page wider.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { typePicker(kind); fields }
                        VStack(alignment: .leading, spacing: 6) { typePicker(kind); HStack(spacing: 8) { fields } }
                    }
                } else {
                    Text("A step this version of Perch does not understand. It is kept as it is, and skipped when the macro plays.")
                        .foregroundStyle(.perchSecondary).padding(.top, 4)
                }
                if case .action = step.content { actionEditor }
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Menu {
                    ForEach(StepKind.allCases) { kind in Button(kind.title) { addBelow(kind) } }
                } label: { Image(systemName: "plus.circle") }
                    .menuStyle(.borderlessButton).fixedSize().disabled(!canAdd).help("Add a step below")
                Button(role: .destructive, action: remove) { Image(systemName: "xmark.circle.fill") }.help("Remove this step")
            }
            .perchPress(radius: 6).foregroundStyle(.perchSecondary).padding(.top, 4)
        }
        .padding(.vertical, 2)
    }

    private func typePicker(_ kind: StepKind) -> some View {
        Picker("Step type", selection: Binding(get: { kind }, set: { if $0 != kind { step.content = $0.newStep().content } })) {
            ForEach(StepKind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
        }
        .labelsHidden().pickerStyle(.menu).frame(width: 170)
    }

    // MARK: Fields for each type

    @ViewBuilder private var fields: some View {
        switch step.content {
        case .key(let usage, let action):
            Picker("Key action", selection: Binding(get: { action }, set: { step.content = .key(usage: usage, action: $0) })) {
                ForEach(MacroKeyAction.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).frame(width: 90)
            MacroKeyField(usage: Binding(get: { usage }, set: { step.content = .key(usage: $0, action: action) }))
        case .text(let text):
            TextField("Text to type", text: Binding(get: { text }, set: { step.content = .text($0) })).textFieldStyle(.roundedBorder)
        case .wait(let ms):
            TextField("ms", value: Binding(get: { ms }, set: { step.content = .wait(ms: min(max($0, MacroLimits.minWaitMilliseconds), MacroLimits.maxWaitMilliseconds)) }), format: .number)
                .textFieldStyle(.roundedBorder).frame(width: 80)
            Text("ms").foregroundStyle(.perchSecondary)
        case .mouse(let button, let action, let count):
            Picker("Button", selection: Binding(get: { button }, set: { step.content = .mouse(button: $0, action: action, count: count) })) {
                ForEach(MacroMouseButton.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).frame(width: 100)
            Picker("Mouse action", selection: Binding(get: { action }, set: { step.content = .mouse(button: button, action: $0, count: count) })) {
                ForEach(MacroMouseAction.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).frame(width: 90)
            if action == .click {
                Stepper("\(count) click\(count == 1 ? "" : "s")", value: Binding(get: { count }, set: { step.content = .mouse(button: button, action: action, count: $0) }),
                        in: 1...MacroLimits.maxClickCount)
                    .fixedSize()
            }
        case .scroll(let x, let y):
            Text("Up").foregroundStyle(.perchSecondary)
            TextField("lines", value: Binding(get: { y }, set: { step.content = .scroll(x: x, y: $0) }), format: .number).textFieldStyle(.roundedBorder).frame(width: 60)
            Text("Right").foregroundStyle(.perchSecondary)
            TextField("lines", value: Binding(get: { x }, set: { step.content = .scroll(x: $0, y: y) }), format: .number).textFieldStyle(.roundedBorder).frame(width: 60)
            Text("lines").foregroundStyle(.perchSecondary).help("Negative numbers scroll down and left")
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

    @ViewBuilder private var actionEditor: some View {
        // The same choices and fields as a button's action list, without the ones a step cannot be.
        VStack(alignment: .leading, spacing: 6) {
            ActionPicker(row: actionRow, defaultID: "", title: "Action", hidden: actionStepHidden)
            ParameterEditor(row: actionRow, globalSlowPercent: 30)
            if case .action(let spec) = step.content, !MacroPlanner.isPlayable(spec) {
                Text("Fill this in. Until you do, this step is skipped.").perchFont(.caption).foregroundStyle(.orange)
            }
            if actionRow.wrappedValue.actionID != ActionCatalog.none, case .action(let spec) = step.content, spec.kind == .system || spec.kind == .launch {
                Text("The macro does not wait for this to finish. Add a Wait step after it if the next step depends on it.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .padding(.leading, 4)
    }
}

// MARK: - A key to press

/// Shows the key a step uses. Click Press, then press the key to set it, or pick it from the list.
private struct MacroKeyField: View {
    @Binding var usage: Int
    @State private var capturing = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            MacroKeyButton(code: UInt16(clamping: usage)) { usage = Int($0) }
            Button(capturing ? "Press the key…" : "Capture") { capturing ? stop() : start() }
                .help("Click, then press the key you want")
        }
        .onDisappear { stop() }
    }

    private func start() {
        capturing = true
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
        if macros.isEmpty {
            Text("There are no macros yet. Make one on the Macros page, which is on Home.").perchFont(.caption).foregroundStyle(.perchSecondary)
        } else if !target.isEmpty, match == nil {
            Label("Macro not found. It may have been deleted, or not have reached this Mac yet. Choose another.", systemImage: "exclamationmark.triangle.fill")
                .perchFont(.caption).foregroundStyle(.orange)
        }
    }
}
