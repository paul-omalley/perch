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
    @Published var showKeyboard: Bool { didSet { UserDefaults.standard.set(showKeyboard, forKey: "typingTest.showKeyboard") } }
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
        let saved = UserDefaults.standard.data(forKey: Self.optionsKey).flatMap { try? JSONDecoder().decode(TypingOptions.self, from: $0) } ?? TypingOptions()
        options = saved
        showKeyboard = UserDefaults.standard.object(forKey: "typingTest.showKeyboard") as? Bool ?? true
        store = TypingStore.decode(try? Data(contentsOf: Self.storeURL))
        session = TypingSession(text: "", options: saved)
        newTest()
        if let demo { runDemo(demo) }
    }

    deinit { ticker?.cancel() }

    private func saveOptions() {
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
            case 53, 48, 36, 76: owner.onRestart()                             // Esc, Tab, Return, Enter: a new test
            default:
                guard let s = event.characters, s.count == 1, let c = s.first, !c.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return }
                owner.onCharacter(c)
            }
        }
        override func keyUp(with event: NSEvent) {}
    }
}

// MARK: - Page

struct TypingTestPage: View {
    @ObservedObject var nav: SettingsNavigation
    @StateObject private var model = TypingTestModel()
    @State private var focused = false
    @State private var focusToken = 0
    @State private var showAllHistory = false
    @Environment(\.material) private var material      // an AttributedString takes a concrete Color

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                optionsCard
                if model.phase == .finished, let r = model.result { resultsCard(r) } else { testCard }
                if model.showKeyboard { keyboardCard }
                historyCard
                privacyNote
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
            .frame(maxWidth: 940, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(
            TypingKeyCatcher(focusToken: focusToken,
                             onCharacter: { model.type($0) }, onBackspace: { model.backspace() },
                             onRestart: { model.newTest(); focusToken += 1 }, onFocusChange: { focused = $0 })
                .frame(width: 1, height: 1)
        )
    }

    // MARK: Header and options

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Typing Test").perchFont(.title2, .bold)
            Spacer()
            Button { model.newTest(); focusToken += 1 } label: { Label("New test", systemImage: "arrow.clockwise") }
                .help("A new text (also Esc or Tab)")
        }
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Time").perchFont(.caption).foregroundStyle(.perchSecondary)
                    limitPicker([.seconds15, .seconds30, .seconds60, .seconds120], suffix: "s")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Words").perchFont(.caption).foregroundStyle(.perchSecondary)
                    limitPicker([.words10, .words25, .words50, .words100], suffix: "")
                }
                Spacer()
            }
            HStack(spacing: 18) {
                Toggle("Numbers", isOn: bind(\.numbers))
                Toggle("Punctuation", isOn: bind(\.punctuation))
                Toggle("Symbols", isOn: bind(\.symbols)).help("Brackets, operators and snake_case or camelCase names, for programmers")
                Toggle("Adaptive", isOn: bind(\.adaptive)).help("Picks more words with the keys you miss most, from the counts kept in Perch")
                Spacer()
                Toggle("Show keyboard", isOn: $model.showKeyboard)
                    .searchAnchor("typing.keyboard")
            }
            .toggleStyle(.checkbox)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).perchCardSurface()
    }

    private func bind(_ path: WritableKeyPath<TypingOptions, Bool>) -> Binding<Bool> {
        Binding(get: { model.options[keyPath: path] }, set: { model.options[keyPath: path] = $0; focusToken += 1 })
    }

    private func limitPicker(_ limits: [TypingLimit], suffix: String) -> some View {
        HStack(spacing: 6) {
            ForEach(limits, id: \.self) { l in
                let on = model.options.limit == l
                Button { model.options.limit = l; focusToken += 1 } label: {
                    Text(l.title + suffix).monospacedDigit().frame(minWidth: 38).padding(.vertical, 5).padding(.horizontal, 6)
                        .background(on ? Color.material(PerchRoles.accent) : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(on ? Color.white : Color.primary)
                }
                .perchPress(radius: 7)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    // MARK: The test

    private var testCard: some View {
        let live = model.liveResult
        return VStack(alignment: .leading, spacing: 12) {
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
                if !focused {
                    Button { focusToken += 1 } label: {
                        Label("Click here to start typing", systemImage: "cursorarrow.click").perchFont(.headline)
                            .padding(.horizontal, 14).padding(.vertical, 8).perchMaterial(.thinMaterial, in: Capsule())
                    }
                    .perchPress(radius: 18)
                    .frame(maxWidth: .infinity, minHeight: 130)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { focusToken += 1 }
            Text(model.phase == .ready ? "The clock starts with your first key. Backspace fixes a slip, Esc or Tab starts a new text." : "Esc or Tab starts a new text.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).perchCardSurface()
    }

    /// The text with right keys in the normal colour, wrong ones red, the rest dimmed, and the caret as a highlight on the next character.
    private func attributed() -> AttributedString {
        var out = AttributedString()
        let chars = model.windowText
        let start = model.windowStart
        for (i, ch) in chars.enumerated() {
            let index = start + i
            var piece = AttributedString(String(ch))
            switch model.session.state(at: index) {
            case .correct: piece.foregroundColor = .primary
            case .wrong:
                piece.foregroundColor = .red
                if ch == " " { piece.backgroundColor = Color.red.opacity(0.35) }
            case .untyped: piece.foregroundColor = Color.secondary.opacity(0.75)
            }
            if index == model.session.caret { piece.backgroundColor = material.color(PerchRoles.accent).opacity(0.4) }
            out.append(piece)
        }
        return out
    }

    private func stat(_ title: String, _ value: String, big: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).perchFont(.caption).foregroundStyle(.perchSecondary)
            Text(value).font(.system(size: big ? 30 : 17, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1)
        }
    }

    // MARK: Results

    private func resultsCard(_ r: TypingResult) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("WPM").perchFont(.caption).foregroundStyle(.perchSecondary)
                    Text(String(format: "%.0f", r.wpm)).font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Accuracy").perchFont(.caption).foregroundStyle(.perchSecondary)
                    Text(String(format: "%.1f%%", r.accuracy)).font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
                }
                Spacer()
                Button { model.newTest(); focusToken += 1 } label: { Label("Next test", systemImage: "arrow.clockwise") }
            }
            HStack(spacing: 30) {
                stat("Raw WPM", String(format: "%.0f", r.rawWpm))
                stat("Consistency", String(format: "%.0f%%", r.consistency))
                stat("Time", String(format: "%.0f s", r.seconds))
                stat("Characters", "\(r.correctChars) right of \(r.typedChars)")
                stat("Missed keys", "\(r.wrongKeystrokes) of \(r.keystrokes)")
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Keys you missed").perchFont(.headline)
                let worst = r.worstKeys
                if worst.isEmpty {
                    Text("None. A clean run.").foregroundStyle(.perchSecondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(Array(worst.prefix(16).enumerated()), id: \.offset) { _, k in
                            HStack(spacing: 8) {
                                Text(k.key == " " ? "space" : String(k.key)).font(.system(size: 15, weight: .semibold, design: .monospaced)).frame(minWidth: 40)
                                    .padding(.vertical, 3).padding(.horizontal, 6).background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                                Text("\(k.errors) missed of \(k.strokes)").monospacedDigit().foregroundStyle(.perchSecondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).perchCardSurface()
    }

    // MARK: Keyboard

    private var keyboardCard: some View {
        VStack(spacing: 6) {
            TypingKeyboard(next: model.phase == .finished ? nil : model.nextCharacter, errors: model.phase == .finished ? (model.result?.errorsByKey ?? [:]) : [:])
            if model.phase == .finished, model.result?.worstKeys.isEmpty == false {
                Text("Keys you missed are shaded red.").perchFont(.caption).foregroundStyle(.perchSecondary)
            }
        }
        .padding(14).frame(maxWidth: .infinity).perchCardSurface()
    }

    // MARK: History

    private var historyCard: some View {
        let all = model.store.history
        let shown = showAllHistory ? all : Array(all.prefix(8))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("History").perchFont(.headline)
                Text("last \(TypingStore.maxHistory) tests").perchFont(.caption).foregroundStyle(.perchSecondary)
                Spacer()
                if all.count > 8 { Button(showAllHistory ? "Show fewer" : "Show all \(all.count)") { showAllHistory.toggle() } }
                if !all.isEmpty { Button("Clear history") { model.clearHistory() } }
            }
            if all.isEmpty {
                Text("Finished tests are listed here with their date, mode, words a minute and accuracy.").foregroundStyle(.perchSecondary)
            } else {
                HStack {
                    Text("When").frame(width: 150, alignment: .leading)
                    Text("Mode").frame(maxWidth: .infinity, alignment: .leading)
                    Text("WPM").frame(width: 60, alignment: .trailing)
                    Text("Accuracy").frame(width: 80, alignment: .trailing)
                }
                .perchFont(.caption).foregroundStyle(.perchSecondary)
                ForEach(shown) { e in
                    HStack {
                        Text(e.when.formatted(date: .abbreviated, time: .shortened)).frame(width: 150, alignment: .leading)
                        Text(e.label).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                        Text(String(format: "%.0f", e.wpm)).frame(width: 60, alignment: .trailing)
                        Text(String(format: "%.0f%%", e.accuracy)).frame(width: 80, alignment: .trailing)
                    }
                    .monospacedDigit()
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).perchCardSurface()
    }

    private var privacyNote: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Perch only sees keys typed in this window while the test has focus. It never records what you type: only the result numbers and how often each key was missed are saved, on this Mac, in the typing-history file in Perch's data folder. The adaptive mode uses those counts.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
            if let note = model.loadNote { Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).perchFont(.caption) }
            if !model.store.errors.isEmpty { Button("Forget the key counts") { model.clearKeyCounts() }.perchFont(.caption) }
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
        if let t = target, t.key == c { return Color.material(PerchRoles.accent) }
        if let e = errors[c], e > 0 { return Color.red.opacity(0.25 + 0.55 * Double(e) / Double(maxErrors)) }
        return Color.primary.opacity(0.08)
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

    private var shiftKey: some View { cap("⇧", width: 46, fill: target?.shift == true ? Color.material(PerchRoles.accent).opacity(0.55) : Color.primary.opacity(0.08), lit: target?.shift == true) }

    private func cap(_ label: String, width: CGFloat, fill: Color, lit: Bool) -> some View {
        Text(label).font(.system(size: 13, weight: .medium, design: .rounded))
            .foregroundStyle(lit ? Color.white : Color.primary)
            .frame(width: width, height: 34)
            .background(fill, in: RoundedRectangle(cornerRadius: 7))
    }
}
