import AppKit
import RemapperCore
import SwiftUI

/// The Teleprompter page (Task 11): the script and its library, reading, appearance, privacy, Voice mode, cleaning and the shortcuts. The
/// sections are split by job: `TeleprompterScriptSection` (the open script, import, the library and the cleaning report),
/// `TeleprompterReadingSection` and `TeleprompterAppearanceSection` (TeleprompterAppearanceSection.swift), `TeleprompterPrivacySection` and
/// `TeleprompterVoiceSection`. Settings are written to `store.config.teleprompter`; the app applies them to `TeleprompterService`.
///
/// Opening this page asks for nothing: no microphone, speech or screen recording prompt, and nothing is downloaded. The microphone is asked
/// for only when Voice mode first starts; Screen Recording only by the Test capture button's own "Allow" button.
struct TeleprompterPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var state = TeleprompterPageState.shared

    var body: some View {
        MaterialSettingsPage {
            MaterialSettingsSection(nil) {
                MaterialActionsBlock {
                    MaterialButton(title: state.showing ? "Hide the teleprompter" : "Show the teleprompter", systemImage: "macwindow", style: .filled, size: .small) {
                        TeleprompterService.shared.toggle()
                    }
                    MaterialButton(title: state.running ? "Pause" : "Play", systemImage: state.running ? "pause.fill" : "play.fill", style: .tonal, size: .small) {
                        TeleprompterService.shared.togglePlay()
                    }
                    .disabled(state.open == nil)
                }
            }

            TeleprompterScriptSection(store: store, state: state)
            TeleprompterReadingSection(store: store, state: state)
            TeleprompterAppearanceSection(store: store)
            TeleprompterPrivacySection(store: store, state: state)
            TeleprompterVoiceSection(store: store, state: state)
            TeleprompterCleaningSection(store: store)
            TeleprompterShortcutsSection(store: store)
        }
        .pageHeader("Teleprompter", detail: "Your script in a window over everything, at your pace or following your voice.", nav: nav)
        .onAppear { state.attach() }
        .onDisappear { state.detach() }
    }
}

// MARK: - What the page shows

/// The live state the page draws: the window, the open script, the library, Voice mode's status, the speech models, an import or a capture
/// test in progress. One for the app, wired to the service only while the page is on screen (never at launch). Live state (showing, running,
/// mode) is cheap to read; the library is read on a background queue, only when it may have changed, as summaries without the scripts' text.
@MainActor
final class TeleprompterPageState: ObservableObject {
    static let shared = TeleprompterPageState()

    @Published private(set) var showing = false
    @Published private(set) var running = false
    @Published private(set) var mode: TeleprompterMode = .manual
    @Published private(set) var open: StoredScript?
    @Published private(set) var words = 0
    /// The open script's place (a spoken-word index), for "Resume at 42%".
    @Published private(set) var position = 0.0
    @Published private(set) var scripts: [ScriptSummary] = []
    /// Whether the open script's source file is still there (worked out with the library, off the main thread).
    @Published private(set) var openSourceExists = true
    @Published private(set) var voiceStatus: SpeechFollowerStatus = .idle

    /// The name of the file being imported, while it is read.
    @Published private(set) var importing: String?
    /// Why the last import did not work, word for word from the importer.
    @Published var importMessage: String?

    @Published private(set) var installed: Set<String> = []
    @Published private(set) var installedSizes: [String: String] = [:]
    /// Downloads under way, 0 to 1.
    @Published private(set) var progress: [String: Double] = [:]
    @Published var downloadMessage: String?

    enum CaptureTest: Equatable { case idle, running, done(CaptureCheckResult) }
    @Published private(set) var capture: CaptureTest = .idle

    private let service = TeleprompterService.shared
    /// Library reads (every script file, decoded in full) and the source files' existence checks: never on the main thread, where Perch's
    /// event tap runs.
    private let libraryQueue = DispatchQueue(label: "au.trackballremapper.teleprompter.page-library", qos: .utility)
    private var libraryGeneration = 0

    /// The page came on screen: listen to the service, and read everything once.
    func attach() {
        service.onStateChange = { [weak self] in MainActor.assumeIsolated { self?.reload() } }
        service.onLibraryChange = { [weak self] in MainActor.assumeIsolated { self?.refreshLibrary() } }
        service.onVoiceStatus = { [weak self] status in MainActor.assumeIsolated { self?.voiceStatus = status } }
        clearCapture()
        reload()
        refreshLibrary()
        refreshModels()
    }

    /// The page went away (or its window closed, which may not send `onDisappear`): stop listening, so a hot key during a talk costs
    /// nothing here. Coming back to the page attaches again.
    func detach() {
        service.onStateChange = nil
        service.onLibraryChange = nil
        service.onVoiceStatus = nil
        libraryGeneration += 1
    }

    /// The live state only: a few values from the service, no disk.
    func reload() {
        showing = service.isShowing
        running = service.isRunning
        mode = service.mode
        open = service.currentScript
        words = service.openWordCount
        position = service.position
        voiceStatus = service.voiceStatus
    }

    /// Reads the library on `libraryQueue` and publishes summaries on the main thread; a later refresh wins over an earlier one.
    func refreshLibrary() {
        libraryGeneration += 1
        let generation = libraryGeneration
        let library = service.library, writer = service.writer
        let openPath = service.currentScript?.sourcePath
        libraryQueue.async { [weak self] in
            writer.waitUntilWritten()          // never an older copy than the one last saved
            let fm = FileManager.default
            let summaries = library.list().map { ScriptSummary($0, sourceExists: $0.sourcePath.map(fm.fileExists(atPath:)) ?? true) }
            let openExists = openPath.map(fm.fileExists(atPath:)) ?? true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, generation == self.libraryGeneration else { return }
                    self.scripts = summaries
                    self.openSourceExists = openExists
                }
            }
        }
    }

    /// Opens a library script; the service reads it off the main thread.
    func openScript(id: String) {
        service.open(scriptID: id) { [weak self] message in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let message { self.importMessage = message }
                self.reload()
                self.refreshLibrary()
            }
        }
    }

    /// "Exclude from screen sharing" changed: an earlier test result no longer says anything about the window.
    func clearCapture() { if capture != .running { capture = .idle } }

    // MARK: Import

    /// Reads a file on the importer's own queue (never here on the main thread, where Perch's event tap runs: not even its modification
    /// time), then opens it. On failure the open script stays as it was and the importer's message is shown.
    func importFile(_ url: URL) {
        guard importing == nil else { return }
        importing = url.lastPathComponent
        importMessage = nil
        service.importFile(url) { [weak self] message in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.importing = nil
                self.importMessage = message
                self.reload()
                self.refreshLibrary()
            }
        }
    }

    /// The clipboard's text as a new pasted script (built off the main thread).
    func paste() {
        importMessage = nil
        service.pasteClipboard { [weak self] message in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.importMessage = message
                self.reload()
                self.refreshLibrary()
            }
        }
    }

    // MARK: Capture test

    func testCapture() {
        guard capture != .running else { return }
        capture = .running
        Task { @MainActor in
            let result = await CaptureCheck.run()
            capture = .done(result)
        }
    }

    // MARK: Speech models

    func refreshModels() {
        let store = WhisperModelStore.shared
        let now = Set(store.installed)
        if now != installed { installed = now }
        // With a model on disk, choosing Voice no longer needs the "Download a speech model first" prompt.
        if !now.isEmpty {
            service.clearNeedsModelPrompt()
            voiceStatus = service.voiceStatus
        }
        for id in installed where installedSizes[id] == nil {
            Task { @MainActor in if let size = await store.sizeDescription(for: id) { installedSizes[id] = size } }
        }
    }

    /// Downloads a model, only ever from its Download button.
    func download(_ id: String) {
        guard progress[id] == nil, !WhisperModelStore.shared.isDownloading(id) else { return }
        progress[id] = 0
        downloadMessage = nil
        Task { @MainActor in
            do {
                // The page's state lives as long as the app, so holding it here is fine.
                try await WhisperModelStore.shared.download(id) { value in MainActor.assumeIsolated { self.progress[id] = value } }
            } catch {
                downloadMessage = (error as? LocalizedError)?.errorDescription ?? "The download did not finish. Check the internet connection and try again."
            }
            progress[id] = nil
            installedSizes[id] = nil
            refreshModels()
        }
    }

    func remove(_ id: String) {
        do { try WhisperModelStore.shared.remove(id) } catch { downloadMessage = "The model could not be removed" }
        installedSizes[id] = nil
        refreshModels()
    }
}

// MARK: - Cleaning

/// The cleaner's rules, for every script. Changing one rebuilds the open script at once (the service does it when the settings arrive).
struct TeleprompterCleaningSection: View {
    @ObservedObject var store: SettingsStore

    private func rule(_ keyPath: WritableKeyPath<CleanerOptions, Bool>) -> Binding<Bool> {
        Binding(get: { store.config.teleprompter.cleaner[keyPath: keyPath] }, set: { store.config.teleprompter.cleaner[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let c = store.config.teleprompter.cleaner
        MaterialSettingsSection("Cleaning",
                                footer: "These apply to every script, and the open script is rebuilt as soon as you change one. To read a script exactly as it was imported, turn on Use raw text for that script under Script.") {
            MaterialSwitchItem("Remove the properties at the top", supporting: "The --- block of a note (its title can become the script's name)", isOn: rule(\.frontMatter))
            MaterialSwitchItem("Remove comments", supporting: "%% Obsidian comments %% and <!-- HTML comments -->", isOn: rule(\.comments))
            MaterialSwitchItem("Remove callouts", supporting: "Except callouts titled \(TeleprompterPageText.orList(c.scriptCalloutTitles)), which are kept as script", isOn: rule(\.callouts))
            MaterialSwitchItem("Remove code, Dataview and Tasks blocks", isOn: rule(\.codeAndQueries))
            MaterialSwitchItem("Turn wiki links into words", supporting: "[[Note|Alias]] reads as Alias; embeds are removed", isOn: rule(\.wikiLinks))
            MaterialSwitchItem("Strip Markdown formatting", supporting: "Bold, lists, quotes, tables, links and images become plain words", isOn: rule(\.markdown))
            MaterialSwitchItem("Show [square bracket] notes as stage directions", supporting: "Dimmed, not read in Voice mode and not counted in the pace", isOn: rule(\.directions))
            MaterialSwitchItem("Remove tags, task boxes and footnotes", isOn: rule(\.tagsAndTasks))
            MaterialSwitchItem("Remove sections headed \(TeleprompterPageText.orList(c.relatedHeadings))", isOn: rule(\.relatedSections))
            MaterialSwitchItem("Remove speaker names from transcripts", supporting: "Strips the \"Name:\" at the start of each speaker's turn (only names that repeat)", isOn: rule(\.speakerLabels))
        }
    }
}

// MARK: - Shortcuts

/// The eight teleprompter shortcuts, recorded as Zoom and Draw's are. None are set to start with.
struct TeleprompterShortcutsSection: View {
    @ObservedObject var store: SettingsStore

    static let titles: [String: String] = [
        "show": "Show or hide the window", "playPause": "Play or pause", "faster": "Faster", "slower": "Slower",
        "back": "Back a sentence", "nextSection": "Next section", "voice": "Turn Voice mode on or off", "clickThrough": "Turn click-through on or off",
    ]

    private func keyCode(_ name: String) -> Binding<Int?> {
        Binding(get: { store.config.teleprompter.keys[name]?.keyCode },
                set: { code in
                    if let code {
                        var k = store.config.teleprompter.keys[name] ?? TeleprompterKey()
                        k.keyCode = code
                        store.config.teleprompter.keys[name] = k
                    } else {
                        store.config.teleprompter.keys[name] = nil
                    }
                })
    }

    private func modifiers(_ name: String) -> Binding<[String]> {
        Binding(get: { store.config.teleprompter.keys[name]?.modifiers ?? [] },
                set: { mods in if store.config.teleprompter.keys[name] != nil { store.config.teleprompter.keys[name]?.modifiers = mods } })
    }

    var body: some View {
        MaterialSettingsSection("Keyboard shortcuts",
                                footer: "None are set to start with. They work from any app, so you can pause during a question without leaving your slides. Back a sentence and Next section move the script in every mode.") {
            ForEach(TeleprompterSettings.keyNames, id: \.self) { name in
                MaterialShortcutItem(title: Self.titles[name] ?? name, keyCode: keyCode(name), modifiers: modifiers(name))
            }
        }
        .searchAnchor("teleprompter.shortcuts")
    }
}
