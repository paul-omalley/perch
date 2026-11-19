import AppKit
import RemapperCore
import SwiftUI

// MARK: - Model

/// One typing test at a time. Keys arrive only from Perch's own window while the test has focus (a local key view, never a global monitor). Nothing typed is
/// logged or kept: the session holds the text while the test runs, and what is saved afterwards is the result numbers and a count per key.
@MainActor
final class TypingTestModel: ObservableObject {
    enum Phase { case ready, running, finished }

    @Published var options: TypingOptions { didSet { if options != oldValue { saveOptions(); newTest() } } }
    @Published var showKeyboard: Bool { didSet { if !demo { UserDefaults.standard.set(showKeyboard, forKey: "typingTest.showKeyboard") } } }
    @Published private(set) var session: TypingSession
    @Published private(set) var phase = Phase.ready
    @Published private(set) var result: TypingResult?
    @Published private(set) var windowStart = 0
    @Published private(set) var store: TypingStore
    @Published private(set) var now: Double = TypingTestModel.clock()
    @Published private(set) var loadNote: String?

    /// Tests made by the screenshot flag are never saved.
    private let demo: Bool
    private var ticker: Task<Void, Never>?
    private static let optionsKey = "typingTest.options"

    static func clock() -> Double { ProcessInfo.processInfo.systemUptime }

    static var storeURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TrackballRemapper/typing-history.json")
    }

    init(demo: String? = ProcessInfo.processInfo.environment["PERCH_TYPING_DEMO"]) {
        self.demo = demo != nil
        // A demo test (the screenshot flag, the pictures and the accessibility check) never reads or writes the saved options or the history.
        let saved = demo != nil ? TypingOptions() : UserDefaults.standard.data(forKey: Self.optionsKey).flatMap { try? JSONDecoder().decode(TypingOptions.self, from: $0) } ?? TypingOptions()
        options = saved
        showKeyboard = demo != nil ? true : UserDefaults.standard.object(forKey: "typingTest.showKeyboard") as? Bool ?? true
        store = demo != nil ? TypingStore() : TypingStore.decode(try? Data(contentsOf: Self.storeURL))
        session = TypingSession(text: "", options: saved)
        newTest()
        if let demo { runDemo(demo) }
    }

    deinit { ticker?.cancel() }

    private func saveOptions() {
        guard !demo else { return }
        if let d = try? JSONEncoder().encode(options) { UserDefaults.standard.set(d, forKey: Self.optionsKey) }
    }

    /// A fresh text with the current options. The adaptive mode leans on the per-key counts.
    func newTest() {
        ticker?.cancel(); ticker = nil
        var rng = SystemRandomNumberGenerator()
        let weak = options.adaptive ? store.weakKeys() : [:]
        session = TypingSession(text: TypingTextBuilder.text(options, using: &rng, weakKeys: weak), options: options)
        phase = .ready
        result = nil
        windowStart = 0
        now = Self.clock()
    }

    /// The characters to draw: a window of the text that moves on as the caret does.
    var windowText: [Character] {
        let end = min(session.target.count, windowStart + 175)
        return windowStart < end ? Array(session.target[windowStart..<end]) : []
    }

    var nextCharacter: Character? { phase == .finished || session.caret >= session.target.count ? nil : session.target[session.caret] }

    // MARK: Keys

    func type(_ c: Character) {
        guard phase != .finished else { return }
        let t = Self.clock()
        session.type(c, at: t)
        afterKey(t)
    }

    func backspace() {
        guard phase != .finished else { return }
        let t = Self.clock()
        session.backspace(at: t)
        afterKey(t)
    }

    private func afterKey(_ t: Double) {
        now = t
        if phase == .ready && session.started { phase = .running; startTicker() }
        advanceWindow()
        if session.isFinished { finish() }
    }

    /// Keep the caret within the first couple of rows: once it is past about two rows, move the window on by a row, at a word start.
    private func advanceWindow() {
        let row = 56
        while session.caret - windowStart > row * 2 {
            var i = min(session.target.count - 1, windowStart + row)
            while i < session.target.count - 1 && session.target[i] != " " { i += 1 }
            let next = min(session.target.count, i + 1)
            if next <= windowStart { break }
            windowStart = next
        }
        // Backspacing past the start of the window brings it back.
        while session.caret < windowStart && windowStart > 0 {
            var i = max(0, windowStart - 2)
            while i > 0 && session.target[i - 1] != " " { i -= 1 }
            windowStart = i
        }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                let t = Self.clock()
                self.session.tick(t)
                self.now = t
                if self.session.isFinished { self.finish(); return }
            }
        }
    }

    private func finish() {
        guard phase != .finished else { return }
        ticker?.cancel(); ticker = nil
        let r = session.result()
        result = r
        phase = .finished
        guard r.typedChars > 0, !demo else { return }
        store.add(r, options: options, when: Date())
        persist()
    }

    private func persist() {
        let url = Self.storeURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = store.encoded() { try data.write(to: url, options: .atomic) }
            loadNote = nil
        } catch {
            loadNote = "The result could not be saved: \(error.localizedDescription)"
        }
    }

    func clearHistory() { store.history = []; if !demo { persist() } }
    func clearKeyCounts() { store.clearKeyCounts(); if !demo { persist() } }

    // MARK: Live numbers

    var liveResult: TypingResult { session.result() }

    var progressText: String {
        if options.isTimed { return String(format: "%.0f", session.secondsLeft(now: now).rounded(.up)) }
        let typedWords = session.target.prefix(session.caret).filter { $0 == " " }.count
        return "\(min(typedWords, options.limit.wordCount)) / \(options.limit.wordCount)"
    }

    // MARK: Screenshot flag

    private func runDemo(_ mode: String) {
        guard mode != "ready" else { return }
        var t = 100.0
        let slips: Set<Int> = [7, 19, 33, 52, 61, 80, 95]
        let chars = Array(session.target)
        let count = mode == "running" ? 90 : min(chars.count, 150)
        for i in 0..<count {
            if slips.contains(i) { session.type("#", at: t); t += 0.12; session.backspace(at: t); t += 0.1 }
            let wrongInstead = i == 40 || i == 70 || i == 110
            session.type(wrongInstead ? "q" : chars[i], at: t)
            t += 0.11 + 0.03 * Double(i % 5)
        }
        if mode == "running" { phase = .running; now = t; advanceWindow(); return }
        session.stop(at: t)
        result = session.result()
        phase = .finished
        var s = store
        if s.history.isEmpty {
            for (i, w) in [48.2, 51.0, 55.4, 53.1, 58.7].enumerated() {
                s.add(TypingResult(wpm: w, rawWpm: w + 3, accuracy: 96 + Double(i % 3), consistency: 78, seconds: 30, correctChars: 120, typedChars: 125, keystrokes: 130,
                                   wrongKeystrokes: 5, keystrokesByKey: [:], errorsByKey: [:]),
                      options: TypingOptions(limit: i % 2 == 0 ? .seconds30 : .words25), when: Date(timeIntervalSinceNow: -Double(i + 1) * 86_400))
            }
            store = s
        }
    }
}

// MARK: - Local key view

/// A view that takes the keys typed in Perch's own window while it is first responder, and nothing else. There is no global monitor: a key typed in another app
/// never gets here. Command and Control shortcuts are left to the menus.
struct TypingKeyCatcher: NSViewRepresentable {
    var focusToken: Int
    var onCharacter: (Character) -> Void
    var onBackspace: () -> Void
    var onRestart: () -> Void
    var onFocusChange: (Bool) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.owner = self
        return v
    }

    func updateNSView(_ v: CatcherView, context: Context) {
        v.owner = self
        if v.lastToken != focusToken { v.lastToken = focusToken; v.claimFocus() }
    }

    final class CatcherView: NSView {
        var owner: TypingKeyCatcher?
        var lastToken = -1
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { [weak self] in self?.claimFocus() } }
        func claimFocus() { window?.makeFirstResponder(self) }
        override func becomeFirstResponder() -> Bool { owner?.onFocusChange(true); return true }
        override func resignFirstResponder() -> Bool { owner?.onFocusChange(false); return true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }          // clicks go to the SwiftUI view above; it asks for focus

        override func keyDown(with event: NSEvent) {
            guard let owner else { return }
            if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) { super.keyDown(with: event); return }
            switch event.keyCode {
            case 51: owner.onBackspace()                                       // delete
            // Tab and Shift-Tab move keyboard focus on, as everywhere else (Tab used to start a new text, which held keyboard users in the test).
            case 48: event.modifierFlags.contains(.shift) ? window?.selectPreviousKeyView(self) : window?.selectNextKeyView(self)
            case 53, 36, 76: owner.onRestart()                                 // Esc, Return, Enter: a new test
            default:
                guard let s = event.characters, s.count == 1, let c = s.first, !c.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return }
                owner.onCharacter(c)
            }
        }
        override func keyUp(with event: NSEvent) {}
    }
}

// MARK: - Page

/// The Typing Test (Task 15b: Material). The test itself did not change: the same text, the same local key view (keys only from this window while it has
/// focus), the same numbers and what is saved (the result numbers and a count per key, never what was typed). What changed is the chrome: the options as
/// button groups (each ONE Tab stop) and checkboxes, the test, the results and the history as Material sections, the page's own top app bar, and the colours
/// from the Material scheme (`AutomationPagesMetrics`). Tab no longer starts a new text (it moves focus on, so the test is not a keyboard trap); Esc and
/// Return do.
struct TypingTestPage: View {
    @ObservedObject var nav: SettingsNavigation
    @StateObject private var model: TypingTestModel
    @State private var focused = false
    @State private var focusToken = 0
    @State private var showAllHistory = false
    @Environment(\.material) private var material      // an AttributedString takes a concrete Color
    @PerchTypeface private var interfaceFont

    init(nav: SettingsNavigation) {
        self.nav = nav
        _model = StateObject(wrappedValue: AutomationPictures.typing ?? TypingTestModel())
    }

    var body: some View {
        MaterialSettingsPage(column: .wide) {
            optionsSection
            if model.phase == .finished, let r = model.result { resultsSection(r) } else { testSection }
            if model.showKeyboard { keyboardSection }
            historySection
            privacySection
        }
        .background(
            TypingKeyCatcher(focusToken: focusToken,
                             onCharacter: { model.type($0) }, onBackspace: { model.backspace() },
                             onRestart: { model.newTest(); focusToken += 1 }, onFocusChange: { focused = $0 })
                .frame(width: 1, height: 1)
                .accessibilityHidden(true)
        )
        .pageHeader("Typing Test", detail: "Words a minute and accuracy, typed in this window. Nothing you type is kept.", nav: nav,
                    column: ShellLayout.headerColumn(for: .wide, side: 28), side: 56) {
            MaterialButton(title: "New test", systemImage: "arrow.clockwise", style: .tonal, size: .small) { model.newTest(); focusToken += 1 }
                .help("A new text (also Esc or Return while you type)")
                .fixedSize()
        }
    }

    // MARK: Options

    private static let times: [TypingLimit] = [.seconds15, .seconds30, .seconds60, .seconds120]
    private static let words: [TypingLimit] = [.words10, .words25, .words50, .words100]

    private var optionsSection: some View {
        MaterialSettingsSection("Test") {
            MaterialListBlock(spacing: 10) {
                ChipFlow(spacing: 24, lineSpacing: 12) {
                    limitGroup("Time", Self.times, suffix: " s")
                    limitGroup("Words", Self.words, suffix: "")
                }
                ChipFlow(spacing: 16, lineSpacing: 8) {
                    KeyboardCheckItem(title: "Numbers", isOn: bind(\.numbers))
                    KeyboardCheckItem(title: "Punctuation", isOn: bind(\.punctuation))
                    KeyboardCheckItem(title: "Symbols", isOn: bind(\.symbols)).help("Brackets, operators and snake_case or camelCase names, for programmers")
                    KeyboardCheckItem(title: "Adaptive", isOn: bind(\.adaptive)).help("Picks more words with the keys you miss most, from the counts kept in Perch")
                    KeyboardCheckItem(title: "Show keyboard", isOn: $model.showKeyboard).searchAnchor("typing.keyboard")
                }
            }
        }
    }

    private func bind(_ path: WritableKeyPath<TypingOptions, Bool>) -> Binding<Bool> {
        // Keyboard focus stays on the option (it used to jump into the test, so a keyboard user lost their place); a click on the text, Tab to it, or
        // New test puts it there.
        Binding(get: { model.options[keyPath: path] }, set: { model.options[keyPath: path] = $0 })
    }

    /// The time limits and the word counts are two groups of one choice between them: one Tab stop each, the arrows move, Space chooses.
    private func limitGroup(_ title: String, _ limits: [TypingLimit], suffix: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(material.color(.onSurfaceVariant)).accessibilityHidden(true)
            MaterialButtonGroup(label: title, items: limits.map { MaterialButtonGroupItem(id: $0, title: $0.title + suffix) },
                                selected: Binding(get: { limits.contains(model.options.limit) ? model.options.limit : nil },
                                                  set: { if let l = $0 { model.options.limit = l } }))
                .fixedSize()
        }
    }

    // MARK: The test

    private var testSection: some View {
        let live = model.liveResult
        return MaterialSettingsSection("Type", footer: model.phase == .ready ? "The clock starts with your first key. Backspace fixes a slip, Esc or Return starts a new text." : "Esc or Return starts a new text.") {
            MaterialListBlock(spacing: 12) {
                HStack(spacing: 28) {
                    stat(model.options.isTimed ? "Time left" : "Words", model.progressText, big: true)
                    stat("WPM", model.phase == .ready ? "0" : String(format: "%.0f", live.wpm), big: true)
                    stat("Accuracy", model.phase == .ready ? "100%" : String(format: "%.0f%%", live.accuracy), big: true)
                    Spacer()
                }
                ZStack(alignment: .topLeading) {
                    Text(attributed())
                        .font(.system(size: 22, weight: .regular, design: .monospaced))
                        .lineSpacing(10)
                        .frame(maxWidth: .infinity, minHeight: 130, maxHeight: 130, alignment: .topLeading)
                        .clipped()
                        .blur(radius: focused ? 0 : 2.5)
                        // No label of its own: VoiceOver reads the passage itself (a label replaced it, and broke Label in Name).
                    if !focused {
                        MaterialButton(title: "Click here to start typing", systemImage: "cursorarrow.click", style: .filled, size: .small) { focusToken += 1 }
                            .fixedSize()
                            .frame(maxWidth: .infinity, minHeight: 130)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { focusToken += 1 }
            }
        }
    }

    /// The text with right keys in the on-surface colour, wrong ones in the error colour, the rest in the supporting colour, and the caret as a tonal
    /// highlight on the next character.
    private func attributed() -> AttributedString {
        var out = AttributedString()
        let chars = model.windowText
        let start = model.windowStart
        let m = AutomationPagesMetrics.self
        for (i, ch) in chars.enumerated() {
            let index = start + i
            var piece = AttributedString(String(ch))
            switch model.session.state(at: index) {
            case .correct: piece.foregroundColor = material.color(m.correctText)
            case .wrong:
                piece.foregroundColor = material.color(m.wrongText)
                if ch == " " { piece.backgroundColor = material.color(m.missedKey) }
            case .untyped: piece.foregroundColor = material.color(m.untypedText)
            }
            if index == model.session.caret { piece.backgroundColor = material.color(m.caret); piece.foregroundColor = material.color(m.caretText) }
            out.append(piece)
        }
        return out
    }

    private func stat(_ title: String, _ value: String, big: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(interfaceFont.materialFont(.labelMedium)).foregroundStyle(material.color(.onSurfaceVariant))
            Text(value).font(interfaceFont.materialFont(big ? .headlineMedium : .titleMedium, emphasised: true)).monospacedDigit().lineLimit(1)
                .foregroundStyle(material.color(.onSurface))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Results

    private func resultsSection(_ r: TypingResult) -> some View {
        MaterialSettingsSection("Result") {
            MaterialListBlock(spacing: 16) {
                ChipFlow(spacing: 36, lineSpacing: 12) {
                    big("WPM", String(format: "%.0f", r.wpm))
                    big("Accuracy", String(format: "%.1f%%", r.accuracy))
                    MaterialButton(title: "Next test", systemImage: "arrow.clockwise", style: .filled, size: .small) { model.newTest(); focusToken += 1 }.fixedSize()
                }
                ChipFlow(spacing: 30, lineSpacing: 12) {
                    stat("Raw WPM", String(format: "%.0f", r.rawWpm))
                    stat("Consistency", String(format: "%.0f%%", r.consistency))
                    stat("Time", String(format: "%.0f s", r.seconds))
                    stat("Characters", "\(r.correctChars) right of \(r.typedChars)")
                    stat("Missed keys", "\(r.wrongKeystrokes) of \(r.keystrokes)")
                }
            }
            MaterialListBlock(spacing: 8) {
                Text("Keys you missed").accessibilityAddTraits(.isHeader)
                let worst = r.worstKeys
                if worst.isEmpty {
                    MaterialRowNote(text: "None. A clean run.")
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(Array(worst.prefix(16).enumerated()), id: \.offset) { _, k in
                            HStack(spacing: 8) {
                                Text(k.key == " " ? "space" : String(k.key)).font(.system(size: 15, weight: .semibold, design: .monospaced)).frame(minWidth: 40)
                                    .foregroundStyle(material.color(AutomationPagesMetrics.missedKeyText))
                                    .padding(.vertical, 3).padding(.horizontal, 6)
                                    .background(material.color(AutomationPagesMetrics.missedKey), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                Text("\(k.errors) missed of \(k.strokes)").monospacedDigit().foregroundStyle(material.color(.onSurfaceVariant))
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }

    private func big(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(material.color(.onSurfaceVariant))
            Text(value).font(interfaceFont.materialFont(.displayMedium, emphasised: true)).monospacedDigit().foregroundStyle(material.color(.onSurface))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Keyboard

    private var keyboardSection: some View {
        MaterialSettingsSection(nil, footer: model.phase == .finished && model.result?.worstKeys.isEmpty == false ? "Keys you missed are shaded in the error colour." : nil) {
            MaterialListBlock {
                // Centred when it fits; in a narrow window it scrolls sideways (it holds no control, so swapping the two loses no keyboard focus).
                let board = TypingKeyboard(next: model.phase == .finished ? nil : model.nextCharacter, errors: model.phase == .finished ? (model.result?.errorsByKey ?? [:]) : [:])
                ViewThatFits(in: .horizontal) {
                    board.fixedSize()
                    ScrollView(.horizontal, showsIndicators: false) { board.fixedSize() }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: History

    private var historySection: some View {
        let all = model.store.history
        let shown = showAllHistory ? all : Array(all.prefix(8))
        return MaterialSettingsSection("History (the last \(TypingStore.maxHistory) tests)") {
            if all.isEmpty {
                MaterialNoteItem(text: "Finished tests are listed here with their date, mode, words a minute and accuracy.")
            } else {
                MaterialListBlock(spacing: 6) {
                    HStack {
                        Text("When").frame(width: 170, alignment: .leading)
                        Text("Mode").frame(maxWidth: .infinity, alignment: .leading)
                        Text("WPM").frame(width: 60, alignment: .trailing)
                        Text("Accuracy").frame(width: 80, alignment: .trailing)
                    }
                    .font(interfaceFont.materialFont(.labelMedium)).foregroundStyle(material.color(.onSurfaceVariant))
                    .accessibilityHidden(true)
                    ForEach(shown) { e in
                        let when = e.when.formatted(date: .abbreviated, time: .shortened)
                        HStack {
                            Text(when).frame(width: 170, alignment: .leading)
                            Text(e.label).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                            Text(String(format: "%.0f", e.wpm)).frame(width: 60, alignment: .trailing)
                            Text(String(format: "%.0f%%", e.accuracy)).frame(width: 80, alignment: .trailing)
                        }
                        .monospacedDigit()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(when), \(e.label), \(String(format: "%.0f", e.wpm)) words a minute, \(String(format: "%.0f", e.accuracy)) percent accurate")
                    }
                }
                SystemActionsBlock {
                    if all.count > 8 {
                        MaterialButton(title: showAllHistory ? "Show fewer" : "Show all \(all.count)", style: .tonal, size: .small) { showAllHistory.toggle() }
                    }
                    MaterialButton(title: "Clear history", style: .text, size: .small, isDestructive: true) { model.clearHistory() }
                }
            }
        }
    }

    private var privacySection: some View {
        MaterialSettingsSection(nil) {
            MaterialNoteItem(text: "Perch only sees keys typed in this window while the test has focus. It never records what you type: only the result numbers and how often each key was missed are saved, on this Mac, in the typing-history file in Perch's data folder. The adaptive mode uses those counts.")
            if let note = model.loadNote { MaterialNoteItem(text: note, warning: true) }
            if !model.store.errors.isEmpty {
                SystemActionsBlock { MaterialButton(title: "Forget the key counts", style: .text, size: .small) { model.clearKeyCounts() } }
            }
        }
    }
}

// MARK: - On-screen keyboard

/// A plain QWERTY drawn for the typing test: the next key is lit, and after a test the keys that were missed are shaded.
struct TypingKeyboard: View {
    let next: Character?
    let errors: [Character: Int]

    private static let rows: [[Character]] = [
        Array("`1234567890-="), Array("qwertyuiop[]\\"), Array("asdfghjkl;'"), Array("zxcvbnm,./"),
    ]
    private static let indents: [CGFloat] = [0, 22, 34, 56]
    private static let shifted: [Character: Character] = [
        "~": "`", "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "-", "+": "=",
        "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "<": ",", ">": ".", "?": "/",
    ]

    /// The key under a character, and whether it needs Shift.
    static func key(for c: Character) -> (key: Character, shift: Bool) {
        if let base = shifted[c] { return (base, true) }
        if c.isUppercase { return (Character(c.lowercased()), true) }
        return (c, false)
    }

    private var target: (key: Character, shift: Bool)? { next.map { Self.key(for: $0) } }
    private var maxErrors: Int { max(1, errors.values.max() ?? 1) }

    private func fill(_ c: Character) -> Color {
        if let t = target, t.key == c { return Color.material(AutomationPagesMetrics.nextKey) }
        if let e = errors[c], e > 0 { return Color.material(AutomationPagesMetrics.missedKey).opacity(0.45 + 0.55 * Double(e) / Double(maxErrors)) }
        return Color.material(AutomationPagesMetrics.keyCap)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(Self.rows.enumerated()), id: \.offset) { r, row in
                HStack(spacing: 4) {
                    if r == 3 { shiftKey }
                    ForEach(Array(row.enumerated()), id: \.offset) { _, c in cap(String(c).uppercased(), width: 34, fill: fill(c), lit: target?.key == c) }
                    if r == 3 { shiftKey }
                }
                .padding(.leading, r == 3 ? 0 : Self.indents[r])
            }
            HStack(spacing: 4) {
                cap("space", width: 260, fill: fill(" "), lit: target?.key == " ")
            }
            .padding(.leading, 120)
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private var shiftKey: some View { cap("⇧", width: 46, fill: target?.shift == true ? Color.material(AutomationPagesMetrics.nextKey) : Color.material(AutomationPagesMetrics.keyCap), lit: target?.shift == true) }

    private func cap(_ label: String, width: CGFloat, fill: Color, lit: Bool) -> some View {
        Text(label).font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(Color.material(lit ? AutomationPagesMetrics.nextKeyText : AutomationPagesMetrics.keyCapText))
            .frame(width: width, height: 34)
            .background(fill, in: RoundedRectangle(cornerRadius: 7))
    }
}
