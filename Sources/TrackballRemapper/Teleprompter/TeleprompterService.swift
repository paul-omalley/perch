import AppKit
import AVFoundation
import QuartzCore
import RemapperCore

/// The teleprompter: the hot keys, the menu, automation and button entry points, the one floating window, and the run state behind it
/// (`TeleprompterRun`: the mode and whether it is running, and the reading position as a spoken-word index). Nothing runs while the window
/// is hidden, and the window never takes the focus from the app in front.
/// Voice mode: a `SpeechFollower` (WhisperKit) listens while Voice mode is running and the window shows; its rolling hypothesis goes through
/// `VoiceFollowCore` (cleaning, the aligner) and the window glides to the matched place (`VoiceEase`). The microphone is asked for only
/// when Voice mode first starts; Pause, leaving Voice mode, hiding and quitting close it. Every manual move re-anchors the aligner and
/// clears the pending hypothesis. A failure pauses with a message and leaves the microphone closed.
/// The position is saved per script in the library while it moves (at most every few seconds) and whenever it pauses, hides or changes script.
///
/// The main thread never touches the library or a script's file (Perch's event tap shares the main run loop, so a slow read there stalls the
/// mouse and keyboard system-wide; a source on an unmounted share or a stuck File Provider can hang a `stat` for seconds). Opening a script
/// (the Show hot key, the page, automation, a link or a Shortcut) picks and reads it on `work`, cleans it and builds its words there
/// (`BuiltScript`), and applies the result here only while its ticket is still the latest (`opens`), so a late result never lands on another
/// script and a delete or quitting drops it. The source file is checked afterwards on another background queue and re-read on
/// `ScriptImporter.queue`; saves go through `writer`, which coalesces them on its own serial queue. Only the text layout is done here.
final class TeleprompterService {
    static let shared = TeleprompterService()

    private(set) var settings = TeleprompterSettings()

    /// Shows a short message on screen. Set by the app.
    var flash: ((String) -> Void)?
    /// A setting was changed from here (the speed, the mode, click-through). Set by the app, which saves it into the configuration.
    var onSettingsChange: ((TeleprompterSettings) -> Void)?
    /// Called on the main thread when the window shows or hides, starts or stops, changes mode, or the open script changes. Cheap for the
    /// receiver: it must not touch the library (a hot key press during a talk lands here). Set by the settings page while it is on screen.
    var onStateChange: (() -> Void)?
    /// Called on the main thread when the library's list may have changed: another script opened, the open one renamed, pinned or switched
    /// to raw text, or a library script changed or deleted. The receiver reads the library off the main thread.
    var onLibraryChange: (() -> Void)?
    private struct PublishedState: Equatable {
        var showing, running: Bool
        var mode: TeleprompterMode
        var scriptID, title: String?
        var useRaw, pinned: Bool
        var words: Int
        /// The place, in whole percent: the page's "Resume at 42%" follows it.
        var percent: Int
        /// What the library list shows of the open script.
        var listed: [String?] { [scriptID, title, useRaw ? "raw" : nil, pinned ? "pinned" : nil] }
    }
    private var published: PublishedState?
    /// Reads a script's source file again as raw text, for a sourced script whose file changed. Set by the importer; with none, the stored copy is used.
    /// It runs on `ScriptImporter.queue` (never the main thread, where Perch's event tap also runs), and the result is applied when it arrives.
    var reimport: ((URL) throws -> String)?

    private var run = TeleprompterRun()
    private var script: StoredScript?
    private var blocks: [ScriptBlock] = []
    private var wordCount = 0
    private var sentenceStops: [Int] = []
    private var paragraphStops: [Int] = []
    private var sections: [ScriptNavigation.Section] = []
    /// Tickets for opens being read on `work`: only the latest may be applied.
    private var opens = ReloadTracker()
    /// An open is being read; the window says "Loading…" while no script is shown.
    private var openPending = false
    /// Bumped whenever the open script's text or how it is built changes, so a rebuild started before is dropped.
    private var contentVersion = 0
    private var panel: TeleprompterPanel?
    private let driver = ScrollDriver()
    private var countdownStart: CFTimeInterval?
    private var countedInSinceLoad = false
    private var saver = PositionSaveDebounce(saved: 0, at: 0)
    private var applied = false
    private var reloads = ReloadTracker()
    private var observers: [NSObjectProtocol] = []

    // Voice mode
    /// The downloaded speech models.
    let models = WhisperModelStore.shared
    /// Makes the follower for an installed model (id and folder). Replaceable so the wiring can be driven without a microphone.
    var makeFollower: (String, URL) -> SpeechFollower = { id, folder in
        WhisperKitFollower(modelID: id, modelFolder: folder, tokenizerBase: WhisperModelStore.shared.tokenizerBase)
    }
    /// What Voice mode is doing, for the page's status line and its "Download a speech model first" prompt.
    private(set) var voiceStatus: SpeechFollowerStatus = .idle
    /// Called on the main thread whenever `voiceStatus` changes. Set by the page.
    var onVoiceStatus: ((SpeechFollowerStatus) -> Void)?
    private var spokenWords: [String] = []
    private var voice = VoiceFollowCore(scriptWords: [], position: 0)
    private var follower: SpeechFollower?
    private var followerKey: String?           // model id and microphone the follower was made for
    private var voiceSession = 0               // bumped whenever the follower is stopped, so a late start failure is ignored
    private var voiceTarget: Double?           // where the window is gliding to after a match
    private var microphoneRequestPending = false

    /// The scripts, one file each in Application Support (not synced: they can be large).
    let library: ScriptLibrary
    /// Every save and delete goes through here, off the main thread.
    let writer: ScriptLibraryWriter
    /// Library reads and building scripts (cleaning, word lists). Never a source file: those are read on `ScriptImporter.queue`, so a
    /// stuck file cannot hold up opening a library script.
    private let work = DispatchQueue(label: "au.trackballremapper.teleprompter.library", qos: .userInitiated)

    init() {
        library = ScriptLibrary(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrackballRemapper/Teleprompter", isDirectory: true))
        writer = ScriptLibraryWriter(library: library)
    }

    var isShowing: Bool { panel?.isVisible ?? false }
    /// Running, or counting in to run.
    var isRunning: Bool { run.isRunning || countdownStart != nil }
    var hasScript: Bool { wordCount > 0 }
    /// Running changed. The second value is true when it stopped because a pause or hide was asked for, and not by itself.
    var onRunningChanged: ((Bool, Bool) -> Void)?
    private var stopAsked = false
    private var lastRunning = false
    var mode: TeleprompterMode { run.mode }
    var currentScript: StoredScript? { script }
    /// The open script's place, a spoken-word index (for the page's "Resume at 42%").
    var position: Double { run.position }

    /// The window's frame, level, Spaces behaviour and sharing type while it is on screen, for the "Test capture" check; `nil` when hidden.
    var liveWindow: (frame: CGRect, level: NSWindow.Level, collectionBehavior: NSWindow.CollectionBehavior, sharingType: NSWindow.SharingType)? {
        guard let panel, panel.isVisible else { return nil }
        return (panel.frame, panel.level, panel.collectionBehavior, panel.sharingType)
    }

    // MARK: Settings

    func apply(_ new: TeleprompterSettings) {
        let old = settings
        settings = new.clamped
        if !applied {
            applied = true
            run = TeleprompterRun(mode: settings.mode)
            if reimport == nil { reimport = { try ScriptImporter.importFile($0).raw } }
            // The one place recents are pruned: once, as Perch starts, on `work` (ahead of any open there).
            let library = self.library
            work.async { library.pruneRecents(now: Date()) }
            models.warm()
        } else if old.mode != settings.mode {
            countdownStart = nil      // a count in belongs to the old mode; it must not set the new one running
            run.setMode(settings.mode)
        }
        let keys = settings.keys
        func bind(_ hotKey: GlobalHotKey, _ name: String, _ action: @escaping () -> Void) {
            hotKey.onPress = action
            hotKey.register(keyCode: keys[name]?.keyCode, modifiers: keys[name]?.modifiers ?? [])
        }
        bind(GlobalHotKey.teleprompterShow, "show") { [weak self] in self?.toggle() }
        bind(GlobalHotKey.teleprompterPlayPause, "playPause") { [weak self] in self?.togglePlay() }
        bind(GlobalHotKey.teleprompterFaster, "faster") { [weak self] in self?.faster() }
        bind(GlobalHotKey.teleprompterSlower, "slower") { [weak self] in self?.slower() }
        bind(GlobalHotKey.teleprompterBack, "back") { [weak self] in self?.jump(sentences: -1) }
        bind(GlobalHotKey.teleprompterNextSection, "nextSection") { [weak self] in self?.jump(sections: 1) }
        bind(GlobalHotKey.teleprompterVoice, "voice") { [weak self] in self?.toggleVoice() }
        bind(GlobalHotKey.teleprompterClickThrough, "clickThrough") { [weak self] in self?.toggleClickThrough() }
        // The words change with the rules: rebuilt off the main thread, the place carried to the same words when it arrives.
        if old.cleaner != settings.cleaner, script != nil { requestRebuild() }
        // A different model or microphone: let go of the old follower; if Voice is running, the refresh below starts the new one.
        if old.voiceModel != settings.voiceModel || old.microphoneID != settings.microphoneID { releaseFollower() }
        applyToWindow()
        refresh()
    }

    /// Perch is quitting: save the place and leave nothing on screen.
    func shutdown() {
        reloads.invalidate()
        opens.invalidate()
        openPending = false
        contentVersion += 1
        stopMoving()
        releaseFollower()
        savePosition()
        // The one wait on the main thread: the last place must be on disk before the process ends (a write of at most 1 MB).
        writer.waitUntilWritten()
        driver.invalidate()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        panel?.orderOut(nil)
        panel = nil
    }

    // MARK: Entry points (hot keys, the menu, automation and button actions)

    /// Shows the window on the display with the pointer at once. With no script open, the most recent one is read in the background and
    /// arrives a moment later (the window says "Loading…" until then); an empty library leaves "Nothing to read".
    func show() {
        if script == nil, !openPending { request(.pick(.mostRecent), showing: false) }
        let p = ensurePanel()
        if !p.isVisible {
            guard let screen = TeleprompterScreens.pointerScreen() else { return }      // no display at all: nothing to show on
            p.present(on: screen)
            p.rememberFrame()
        }
        refresh()
    }

    /// Hides the window. Anything moving stops (nothing scrolls unseen) and the place is saved.
    func hide() {
        stopMoving()
        savePosition()
        panel?.orderOut(nil)      // ordering out gives up key status, so the keys go back to the app in front
        stopAsked = true
        refresh()
        stopAsked = false
    }

    func toggle() { isShowing ? hide() : show() }

    /// Starts the script: in Pace, after the 3-2-1 count when that is on and the script has not run since it was opened. In Manual it only
    /// changes the badge and what the clicker means. With nothing to read it does nothing.
    func play() {
        guard wordCount > 0 else { flash?(openPending && script == nil ? "The script is still loading" : "Nothing to read"); return }
        if !isShowing { show() }
        guard !isRunning else { return }
        if run.mode == .voice {
            // Where the aligner follows from is decided when listening starts (`VoiceFollowCore.update(_:anchor:)`).
            guard prepareVoice() else { return }
            countedInSinceLoad = true
            run.play()
            refresh()
            return
        }
        if run.mode == .pace, run.position >= Double(wordCount) { run.seek(to: 0, wordCount: wordCount) }     // at the end: from the top
        if run.mode == .pace, settings.countdown, !countedInSinceLoad {
            countedInSinceLoad = true
            countdownStart = CACurrentMediaTime()
        } else {
            countedInSinceLoad = true
            run.play()
        }
        refresh()
    }

    /// Pause during the 3-2-1 count cancels it. `countedInSinceLoad` stays true, so the next Play starts at once without counting again.
    func pause() {
        stopMoving()
        savePosition()
        stopAsked = true
        refresh()
        stopAsked = false
    }

    func togglePlay() { isRunning ? pause() : play() }

    func setSpeed(wpm: Int) {
        var s = settings
        s.wpm = min(max(wpm, TeleprompterSettings.wpmRange.lowerBound), TeleprompterSettings.wpmRange.upperBound)
        guard s.wpm != settings.wpm else { panel?.scriptView.showToast("\(s.wpm) words a minute"); return }
        commit(s)
        panel?.scriptView.showToast("\(s.wpm) words a minute")
    }

    func faster() { setSpeed(wpm: TeleprompterRun.stepped(settings.wpm, by: 1)) }
    func slower() { setSpeed(wpm: TeleprompterRun.stepped(settings.wpm, by: -1)) }

    /// Back (negative) or forward by whole sentences.
    func jump(sentences: Int) {
        guard wordCount > 0 else { return }
        seek(ScriptNavigation.target(from: run.position, stops: sentenceStops, steps: sentences, wordCount: wordCount))
    }

    /// A clicker's step back (negative) or forward: a sentence or a paragraph, as "A clicker press moves" says (`clickerStepsBySentence`).
    func step(by steps: Int) {
        guard wordCount > 0 else { return }
        seek(ScriptNavigation.target(from: run.position, stops: settings.clickerStepsBySentence ? sentenceStops : paragraphStops, steps: steps, wordCount: wordCount))
    }

    /// Back (negative) or forward by sections (headings).
    func jump(sections steps: Int) {
        guard wordCount > 0 else { return }
        let stops = Array(Set(sections.map(\.word).filter { $0 < wordCount })).sorted()
        seek(ScriptNavigation.target(from: run.position, stops: stops, steps: steps, wordCount: wordCount))
        slide = SlideFollow.chosen(sections, position: run.position)      // jumping by section also corrects the slide count
    }

    /// "Start from the top" (the window's section menu, the page's open script row, the Home key). A reopened script carries on from its
    /// saved place; this is the way back to the start. The mode and whether it runs stay as they are.
    func startFromTop() {
        guard wordCount > 0 else { return }
        seek(TeleprompterRun.top)
        slide = SlideFollow.at(sections, position: run.position)
    }

    /// The End key: the end of the script.
    func goToEnd() {
        guard wordCount > 0 else { return }
        seek(TeleprompterRun.end(wordCount: wordCount))
    }

    func setMode(_ new: TeleprompterMode) {
        let enteringVoice = new == .voice && run.mode != .voice
        // With no speech model, Voice mode is not entered: the page shows the prompt, and nothing is ever downloaded unasked.
        if enteringVoice, let problem = voiceUnavailable() { reportVoice(problem); return }
        let wasRunning = isRunning
        var s = settings
        s.mode = new
        // A count in belongs to the old mode: without this, a Pace count would finish and set Manual "running". Asking for the
        // mode already in use changes nothing, so the count carries on.
        if new != run.mode { countdownStart = nil }
        // Running into Voice goes through Play, which checks the model and the microphone before anything listens.
        if enteringVoice { stopMoving() }
        run.setMode(new)
        commit(s)
        if enteringVoice, wasRunning { play() }
    }

    func toggleVoice() { setMode(run.mode == .voice ? run.modeBeforeVoice : .voice) }

    func toggleClickThrough() {
        var s = settings
        s.clickThrough.toggle()
        commit(s)
        flash?(s.clickThrough ? "Teleprompter: clicks now pass through. Press the shortcut again to use the window." : "Teleprompter: the window takes clicks again")
    }

    /// Opens the library script with this id (read off the main thread) and shows it. `completion` (main thread) says why not, or nil.
    func open(scriptID: String, completion: ((String?) -> Void)? = nil) {
        request(.pick(.id(scriptID)), showing: true) { [weak self] result in
            guard case .failure(let error) = result else { completion?(nil); return }
            let message = Self.message(error)
            if let completion { completion(message) } else { self?.flash?(message) }
        }
    }

    /// Shows a script already in hand (built off the main thread first).
    func open(script: StoredScript) { request(.script(script), showing: true) }

    /// Loads pasted or given text as a new library script (a "recent", with no source file) and shows it. Text over the one cap is refused.
    func load(text: String, title: String?, completion: ((String?) -> Void)? = nil) {
        request(.text(text, title: title), showing: true) { [weak self] result in
            guard case .failure(let error) = result else { completion?(nil); return }
            if let completion { completion(Self.message(error)) } else { self?.flash?(Self.message(error)) }
        }
    }

    /// The clipboard's text as a new pasted script (the page's Paste, Command-V in the window). `completion` (main thread) gets the
    /// message to show when there is nothing to paste or the text is over the cap, or nil once it is on its way.
    func pasteClipboard(completion: @escaping (String?) -> Void) {
        let text: String?
        do { text = try ScriptImporter.clipboardText() } catch { completion(Self.message(error)); return }
        guard let text else { completion("There is no text on the clipboard to paste"); return }
        request(.pasted(text), showing: true) { result in
            if case .failure(let error) = result { completion(Self.message(error)) } else { completion(nil) }
        }
    }

    /// Reads a file (the page's Import or a drop on the page or the window) on the importer's queue and opens it as a library script that
    /// remembers its file. `completion` (main thread) gets the importer's message on failure, or nil once it is open.
    func importFile(_ url: URL, completion: @escaping (String?) -> Void) {
        request(.file(url, title: nil), showing: true) { result in
            if case .failure(let error) = result { completion(Self.message(error)) } else { completion(nil) }
        }
    }

    /// Automation's `teleprompter.open`: finds a library script by id or name off the main thread and shows it. The open script is just
    /// shown. `completion` runs on the main thread.
    func openScript(name: String?, id: String?, completion: @escaping (Result<StoredScript, AutomationError>) -> Void) {
        request(.pick(.match(name: name, id: id)), showing: true) { result in
            completion(result.mapError { error in
                if case .pick(.automation(let e))? = error as? OpenError { return e }
                return AutomationError(Self.message(error), kind: .failed)
            })
        }
    }

    /// Automation's `teleprompter.load --file`: reads the file off the main thread (checking it is there first, also off the main thread)
    /// and opens it as a library script that remembers its file, with `title` in place of the file's own when one is given. `completion`
    /// runs on the main thread; a missing file fails with `OpenError.noFile`.
    func load(file url: URL, title: String?, completion: @escaping (Result<Void, Error>) -> Void) {
        request(.file(url, title: title), showing: true) { result in completion(result.map { _ in () }) }
    }

    // MARK: Opening a script

    /// Why an open did not happen. The words are what the person sees.
    enum OpenError: LocalizedError, Equatable {
        case pick(ScriptOpening.PickError)
        case noFile
        case superseded
        case tooLong

        var errorDescription: String? {
            switch self {
            case .pick(.empty): return "The teleprompter's library is empty"
            case .pick(.notFound): return "That script is not in the library"
            case .pick(.automation(let e)): return e.message
            case .noFile: return "There is no file at that path"
            case .superseded: return "Another script was opened first"
            case .tooLong: return ScriptLimits.tooLongMessage
            }
        }
    }

    private static func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "That script could not be opened"
    }

    /// What an open starts from.
    private enum OpenSource {
        /// A library script, chosen on `work`.
        case pick(ScriptOpening.Pick)
        /// A script value already in hand.
        case script(StoredScript)
        /// New text (`teleprompter.load --text`, a drop of text), titled from the note or its first words.
        case text(String, title: String?)
        /// The clipboard's text, titled from its first line.
        case pasted(String)
        /// A file to read on the importer's queue (Import, a drop, `teleprompter.load --file`).
        case file(URL, title: String?)
    }

    /// A script ready to show, built on a background queue.
    private struct Prepared {
        var script: StoredScript
        var built: BuiltScript
        /// Chosen from the library: when it is the script already open, it is only shown (the open copy is newer than the stored one).
        var picked: Bool
        /// An import of the open script's own file: the place is carried from where the open script is when this arrives.
        var carryFromOpen: Bool
    }

    /// Starts an open. Main thread. The old script's place is saved first (the writer keeps the order, and the read waits for it), then
    /// the script is chosen, read and built in the background and `finishOpen` applies it if nothing else was opened meanwhile.
    private func request(_ source: OpenSource, showing: Bool, completion: ((Result<StoredScript, Error>) -> Void)? = nil) {
        savePosition()
        let ticket = opens.begin(scriptID: "")
        openPending = true
        let options = settings.cleaner
        let openScript = script
        let library = self.library, writer = self.writer
        let finish: (Result<Prepared, Error>) -> Void = { [weak self] result in
            DispatchQueue.main.async { self?.finishOpen(ticket, result, showing: showing, completion: completion) }
        }
        if case .file(let url, let title) = source {
            // The file is checked and read on the importer's queue (PDFKit and the document readers live there), then matched with
            // the library entry it updates there too.
            ScriptImporter.queue.async {
                let file = url.standardizedFileURL
                guard FileManager.default.fileExists(atPath: file.path) else { finish(.failure(OpenError.noFile)); return }
                // The time is taken before the read, so a file that changes while it is read is read again the next time it is opened.
                let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
                finish(Result {
                    let imported = try ScriptImporter.importFile(file)
                    let given = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    writer.waitUntilWritten()
                    return Self.prepareImported(title: given.isEmpty ? imported.title : given, raw: imported.raw, sourcePath: file.path,
                                                sourceModified: modified, open: openScript, library: library, options: options)
                })
            }
            return
        }
        work.async {
            finish(Result {
                writer.waitUntilWritten()
                return try Self.prepare(source, library: library, options: options)
            })
        }
    }

    /// On `work`.
    private static func prepare(_ source: OpenSource, library: ScriptLibrary, options: CleanerOptions) throws -> Prepared {
        func ready(_ s: StoredScript, picked: Bool = false) -> Prepared {
            Prepared(script: s, built: BuiltScript.build(raw: s.raw, useRaw: s.useRaw, options: options), picked: picked, carryFromOpen: false)
        }
        switch source {
        case .pick(.id(let id)):
            // One file, not the whole library.
            guard let s = library.load(id: id) else { throw OpenError.pick(.notFound) }
            return ready(s, picked: true)
        case .pick(let pick):
            switch ScriptOpening.pick(pick, from: library.list()) {
            case .success(let s): return ready(s, picked: true)
            case .failure(let e): throw OpenError.pick(e)
            }
        case .script(let s):
            return ready(s)
        case .text(let text, let title):
            if ScriptLimits.problem(text) != nil { throw OpenError.tooLong }
            let given = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ready(StoredScript(title: given.isEmpty ? BuiltScript.title(for: text, options: options) : given, raw: text))
        case .pasted(let text):
            if ScriptLimits.problem(text) != nil { throw OpenError.tooLong }
            return ready(StoredScript(title: ImportText.title(fromText: text), raw: text))
        case .file:
            preconditionFailure("files are read on the importer's queue")
        }
    }

    /// A file just read (on `ScriptImporter.queue`): a library script that remembers its file and its modification time. Importing a file
    /// already in the library updates that entry (its title, pin and Use raw text stay) and carries the place by matching text.
    private static func prepareImported(title: String, raw: String, sourcePath: String, sourceModified: Date?, open: StoredScript?,
                                        library: ScriptLibrary, options: CleanerOptions) -> Prepared {
        var s = StoredScript(title: title, raw: raw, sourcePath: sourcePath, sourceModified: sourceModified)
        let fromOpen = open?.sourcePath == sourcePath
        guard let existing = fromOpen ? open : ScriptOpening.existing(sourcePath: sourcePath, in: library.list()) else {
            return Prepared(script: s, built: BuiltScript.build(raw: raw, useRaw: false, options: options), picked: false, carryFromOpen: false)
        }
        s.id = existing.id; s.title = existing.title; s.pinned = existing.pinned; s.useRaw = existing.useRaw
        let built = BuiltScript.build(raw: raw, useRaw: s.useRaw, options: options)
        if !fromOpen {
            let old = BuiltScript.build(raw: existing.raw, useRaw: existing.useRaw, options: options).spokenWords
            s.position = PositionCarry.position(afterReloading: old, new: built.spokenWords, oldPosition: existing.position)
        }
        return Prepared(script: s, built: built, picked: false, carryFromOpen: fromOpen)
    }

    /// Main thread. Applies a finished open if its ticket is still the latest (nothing else was opened, deleted or quit since).
    private func finishOpen(_ ticket: ReloadTracker.Ticket, _ result: Result<Prepared, Error>, showing: Bool,
                            completion: ((Result<StoredScript, Error>) -> Void)?) {
        guard opens.isLatest(ticket) else { completion?(.failure(OpenError.superseded)); return }
        openPending = false
        switch result {
        case .failure(let error):
            refresh()
            completion?(.failure(error))
        case .success(let prepared):
            if prepared.picked, let open = script, open.id == prepared.script.id {
                if showing { show() } else { refresh() }
                completion?(.success(open))
                return
            }
            apply(prepared)
            if showing { show() } else { refresh() }
            completion?(.success(prepared.script))
            if let s = script { checkSource(s) }
        }
    }

    /// Main thread: puts a prepared script on screen at its place. Only the text layout happens here.
    private func apply(_ prepared: Prepared) {
        stopMoving()
        savePosition()
        var s = prepared.script
        if prepared.carryFromOpen, let open = script, open.id == s.id {
            s.position = PositionCarry.position(afterReloading: spokenWords, new: prepared.built.spokenWords, oldPosition: run.position)
        }
        s.lastOpened = Date()
        script = s
        reloads.invalidate()          // a re-import still running for the previous script must not land on this one
        contentVersion += 1
        countedInSinceLoad = false
        install(prepared.built)
        // loadScript only clamps at 0; seek clamps to the end too.
        run.loadScript(position: s.position)
        run.seek(to: s.position, wordCount: wordCount)
        voiceMoved()
        persist(position: run.position)
        // The rules changed while it was being built: build it again with the new ones.
        if prepared.built.options != settings.cleaner { requestRebuild() }
    }

    /// After an open: checks the script's source file off the main thread (a `stat` on a dead share can take seconds) and, when it
    /// changed, reads it again on the importer's queue. The stored copy stays on screen until then.
    private func checkSource(_ s: StoredScript) {
        guard let path = s.sourcePath else { return }
        let ticket = reloads.begin(scriptID: s.id)
        let canReimport = reimport != nil
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            switch ScriptOpening.sourceCheck(s, fileModified: modified, canReimport: canReimport) {
            case .current:
                return
            case .missing:
                DispatchQueue.main.async {
                    guard let self, self.reloads.accepts(ticket, openScriptID: self.script?.id) else { return }
                    self.flash?("The script's file is missing, so the stored copy is shown")
                }
            case .reload:
                guard let modified else { return }
                DispatchQueue.main.async { self?.startReload(ticket, path: path, modified: modified) }
            }
        }
    }

    /// Main thread. Reads the file again on the importer's queue and builds it there once; `finishReload` applies it.
    private func startReload(_ ticket: ReloadTracker.Ticket, path: String, modified: Date) {
        guard let reimport, reloads.accepts(ticket, openScriptID: script?.id), let s = script else { return }
        let useRaw = s.useRaw, options = settings.cleaner
        ScriptImporter.queue.async { [weak self] in
            let result = Result { () -> (raw: String, built: BuiltScript) in
                let raw = try reimport(URL(fileURLWithPath: path))
                return (raw, BuiltScript.build(raw: raw, useRaw: useRaw, options: options))
            }
            DispatchQueue.main.async { self?.finishReload(ticket, modified: modified, result) }
        }
    }

    /// Main thread. Applies a finished re-import if its script is still the open one and nothing else was opened since; the place is
    /// carried to the same words in the new text from wherever it is now (the script may have moved while the file was being read).
    private func finishReload(_ ticket: ReloadTracker.Ticket, modified: Date, _ result: Result<(raw: String, built: BuiltScript), Error>) {
        guard reloads.accepts(ticket, openScriptID: script?.id), var s = script else { return }
        switch result {
        case .failure(let error):
            flash?("Could not read the script's file again, so the stored copy is shown (\(Self.message(error)))")
        case .success(let new):
            s.raw = new.raw
            s.sourceModified = modified
            script = s
            contentVersion += 1           // a rebuild of the old text must not land
            if new.built.useRaw == s.useRaw, new.built.options == settings.cleaner {
                let carried = PositionCarry.position(afterReloading: spokenWords, new: new.built.spokenWords, oldPosition: run.position)
                install(new.built)
                run.seek(to: carried, wordCount: wordCount)
                voiceMoved()
            } else {
                requestRebuild()
            }
            persist(position: run.position)
            refresh()
        }
    }

    /// Main thread: builds the open script again on `work` (the cleaner's rules or Use raw text changed) and swaps it in when it arrives,
    /// with the place carried to the same words from wherever it is then.
    private func requestRebuild() {
        guard let s = script else { return }
        contentVersion += 1
        let version = contentVersion, id = s.id, raw = s.raw, useRaw = s.useRaw, options = settings.cleaner
        work.async { [weak self] in
            let built = BuiltScript.build(raw: raw, useRaw: useRaw, options: options)
            DispatchQueue.main.async {
                guard let self, version == self.contentVersion, self.script?.id == id else { return }
                let carried = PositionCarry.position(afterReloading: self.spokenWords, new: built.spokenWords, oldPosition: self.run.position)
                self.install(built)
                self.run.seek(to: carried, wordCount: self.wordCount)
                self.voiceMoved()
                self.savePosition()
                self.refresh()
            }
        }
    }

    // MARK: The library, from the settings page

    /// Changes a library script in place (rename, pin, Use raw text). The open script is changed in memory and saved in the background; when
    /// Use raw text changes, it is rebuilt off the main thread and the place carried to the same words. Another script is read, changed and
    /// saved on `work`.
    func updateScript(id: String, _ change: @escaping (inout StoredScript) -> Void) {
        if var s = script, s.id == id {
            let useRawBefore = s.useRaw
            change(&s)
            script = s
            persist(position: run.position)
            if s.useRaw != useRawBefore { requestRebuild() }
            refresh()
            return
        }
        let library = self.library, writer = self.writer
        work.async { [weak self] in
            writer.waitUntilWritten()
            guard var s = library.load(id: id) else { return }
            change(&s)
            writer.save(s)
            DispatchQueue.main.async { self?.onLibraryChange?() }
        }
    }

    /// Deletes a library script. When it is the one open, it is closed first, and nothing still running for it (a re-import, a save, an open
    /// being read) can bring it back.
    func deleteScript(id: String) {
        if script?.id == id {
            reloads.invalidate()
            stopMoving()
            script = nil
            contentVersion += 1
            install(.empty)
        }
        // An open still being read may be this script; it is dropped (its caller hears "Another script was opened first").
        if openPending { opens.invalidate(); openPending = false }
        writer.delete(id: id)
        refresh()
        onLibraryChange?()
    }

    /// Reads a sourced script's file again now ("Reload from file"), changed or not, off the main thread. The open script swaps in the new
    /// text when it arrives with its place carried by matching text; another script is updated in the library the same way.
    func reloadFromFile(id: String) {
        if let s = script, s.id == id {
            guard let path = s.sourcePath else { return }
            let ticket = reloads.begin(scriptID: id)
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
                DispatchQueue.main.async {
                    guard let self, self.reloads.accepts(ticket, openScriptID: self.script?.id) else { return }
                    guard let modified else { self.flash?("The script's file is missing, so the stored copy is kept"); return }
                    self.startReload(ticket, path: path, modified: modified)
                }
            }
            return
        }
        let library = self.library, writer = self.writer, options = settings.cleaner
        ScriptImporter.queue.async { [weak self] in
            writer.waitUntilWritten()
            guard var stored = library.load(id: id), let path = stored.sourcePath else { return }
            let outcome: Result<StoredScript, Error>
            if let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date {
                outcome = Result {
                    let raw = try ScriptImporter.importFile(URL(fileURLWithPath: path)).raw
                    stored.position = PositionCarry.position(
                        afterReloading: BuiltScript.build(raw: stored.raw, useRaw: stored.useRaw, options: options).spokenWords,
                        new: BuiltScript.build(raw: raw, useRaw: stored.useRaw, options: options).spokenWords, oldPosition: stored.position)
                    stored.raw = raw
                    stored.sourceModified = modified
                    return stored
                }
            } else {
                outcome = .failure(OpenError.noFile)
            }
            DispatchQueue.main.async {
                guard let self, self.script?.id != id else { return }      // opened meanwhile: the open copy wins
                switch outcome {
                case .failure(let error) where (error as? OpenError) == .noFile:
                    self.flash?("The script's file is missing, so the stored copy is kept")
                case .failure(let error):
                    self.flash?("Could not read the script's file, so the stored copy is kept (\(Self.message(error)))")
                case .success(let updated):
                    self.writer.save(updated)
                    self.onLibraryChange?()
                }
            }
        }
    }

    /// The spoken words of the open script (for the page's word count, time estimate and "finish in" pace).
    var openWordCount: Int { wordCount }

    /// Tells the page and the menu bar when what they show changed. Cheap enough for every frame: it compares a few values.
    private func publishState() {
        let now = PublishedState(showing: isShowing, running: isRunning, mode: run.mode, scriptID: script?.id, title: script?.title,
                                 useRaw: script?.useRaw ?? false, pinned: script?.pinned ?? false, words: wordCount,
                                 percent: wordCount > 0 ? Int(run.position / Double(wordCount) * 100) : 0)
        guard now != published else { return }
        let listChanged = now.listed != published?.listed
        published = now
        onStateChange?()
        if listChanged { onLibraryChange?() }
    }

    /// Main thread: puts a built script in place (or `.empty` for none) and lays its text out, the one step that has to be here.
    private func install(_ built: BuiltScript) {
        blocks = built.blocks
        // The aligner takes the raw spoken words, so its indices are the run's positions (wordCount is the same count).
        spokenWords = built.spokenWords
        wordCount = built.wordCount
        sentenceStops = built.sentenceStops
        paragraphStops = built.paragraphStops
        sections = built.sections
        slideStale = true       // the caller sets the position after this
        run.seek(to: run.position, wordCount: wordCount)
        voiceTarget = nil
        applyVoice(voice.load(scriptWords: spokenWords, position: Int(run.position)))
        panel?.scriptView.setScript(blocks, sections: sections)
    }

    // MARK: Following slides

    private var slideMonitor: Any?
    private var slide = 1
    private var slideStale = false

    private func countFromPosition() {
        guard slideStale else { return }
        slideStale = false
        slide = SlideFollow.at(sections, position: run.position)
    }

    /// Watch the slide keys only while the option is on, the window shows and the script has slide headings. A global monitor sees only
    /// other apps' keys and cannot block them (it needs the Accessibility permission Perch already has).
    private func syncSlideMonitor() {
        let wanted = settings.followSlides && isShowing && sections.contains { SlideFollow.number($0.title) != nil }
        if wanted { countFromPosition() }
        if wanted, slideMonitor == nil {
            slide = SlideFollow.at(sections, position: run.position)
            slideMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return }
                switch event.keyCode {
                case 121, 124, 125: self?.followSlide(1)          // Page Down, Right, Down
                case 116, 123, 126: self?.followSlide(-1)         // Page Up, Left, Up
                default: break
                }
            }
        } else if !wanted, let monitor = slideMonitor {
            NSEvent.removeMonitor(monitor)
            slideMonitor = nil
        }
    }

    private func followSlide(_ delta: Int) {
        countFromPosition()
        let next = SlideFollow.step(slide: slide, delta: delta)
        guard next != slide else { return }
        slide = next
        if let word = SlideFollow.word(sections, slide: next) { seek(Double(word)) }
    }

    // MARK: Moving

    private func seek(_ target: Double) {
        run.seek(to: target, wordCount: wordCount)
        voiceMoved()
        refresh()
    }

    private func nudge(_ words: Double) {
        guard words.isFinite, words != 0 else { return }
        run.nudge(by: words, wordCount: wordCount)
        voiceMoved()
        refresh()
    }

    private func stopMoving() {
        countdownStart = nil
        run.pause()
    }

    private func tick(_ dt: Double) {
        if let start = countdownStart, TeleprompterCountdown.value(elapsed: CACurrentMediaTime() - start) == nil {
            countdownStart = nil
            run.play()
        }
        let wasRunning = run.isRunning
        run.advance(dt: dt, wpm: settings.wpm, wordCount: wordCount)
        if wasRunning, !run.isRunning { savePosition() }          // reached the end
        if let target = voiceTarget {
            if run.mode == .voice, run.isRunning, target > run.position {
                run.seek(to: VoiceEase.step(from: run.position, to: target, dt: dt), wordCount: wordCount)
                if run.position >= target { voiceTarget = nil }
            } else {
                voiceTarget = nil
            }
        }
        refresh()
    }

    /// Pushes the state to the window, starts or stops the frame clock, and saves the position now and then while it moves.
    private func refresh() {
        syncVoice()
        let gliding = voiceTarget != nil && run.isRunning && run.mode == .voice
        let moving = isShowing && (countdownStart != nil || (run.isRunning && run.mode == .pace) || gliding)
        driver.setRunning(moving)
        syncSlideMonitor()
        publishState()
        let runningNow = isRunning
        if runningNow != lastRunning {
            lastRunning = runningNow
            onRunningChanged?(runningNow, stopAsked)
        }
        guard let panel else { return }
        let total = TeleprompterProgress.totalSeconds(wordCount: wordCount, wpm: settings.wpm)      // cached count: runs every frame
        var d = TeleprompterDisplay()
        d.position = run.position
        d.isRunning = isRunning
        d.mode = run.mode
        d.wpm = settings.wpm
        d.countdown = countdownStart.flatMap { TeleprompterCountdown.value(elapsed: CACurrentMediaTime() - $0) }
        d.progress = TeleprompterProgress(position: run.position, wordCount: wordCount, totalSeconds: total)
        d.hasWords = wordCount > 0
        d.loading = openPending && script == nil
        panel.scriptView.update(d)
        if saver.shouldSave(position: run.position, now: CACurrentMediaTime()) { persist(position: run.position, markSaved: false) }
    }

    // MARK: Voice

    /// Why Voice mode cannot run on this Mac or with these models, or nil when it can.
    private func voiceUnavailable() -> String? {
        #if arch(x86_64)
        return SpeechFollowerError.needsAppleSilicon.message
        #else
        return WhisperModelCatalog.modelToRun(setting: settings.voiceModel, installed: models.installed) == nil
            ? VoiceFollowCore.needsModelMessage : nil
        #endif
    }

    /// Makes sure a follower for the chosen model exists and the microphone may be used. Returns false (with a message, or a
    /// permission request under way that plays once allowed) when Voice mode cannot listen yet. The microphone is asked for here
    /// only: when Voice mode first starts, never at launch or in Manual or Pace.
    private func prepareVoice() -> Bool {
        if let problem = voiceUnavailable(), problem != VoiceFollowCore.needsModelMessage { reportVoice(problem); return false }
        let model = WhisperModelCatalog.modelToRun(setting: settings.voiceModel, installed: models.installed)
        switch VoiceFollowCore.startStep(modelToRun: model, microphone: Self.microphoneAccess()) {
        case .fail(let message):
            reportVoice(message)
            return false
        case .requestMicrophone:
            guard !microphoneRequestPending else { return false }
            microphoneRequestPending = true
            // The system's prompt opens near the top of the screen, where the window snaps: the window steps down below it until
            // the answer comes, whatever the answer.
            panel?.yieldToSystemPrompts(true)
            setVoiceStatus(.preparing("Waiting for permission to use the microphone"))
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.microphoneRequestPending = false
                    self.panel?.yieldToSystemPrompts(false)
                    if granted {
                        self.setVoiceStatus(.idle)
                        if self.run.mode == .voice, self.isShowing, !self.isRunning { self.play() }
                    } else {
                        self.reportVoice(VoiceFollowCore.microphoneDeniedMessage)
                    }
                }
            }
            return false
        case .start(let id):
            let key = id + "\n" + settings.microphoneID
            if follower == nil || followerKey != key {
                releaseFollower()
                guard let folder = models.path(for: id) else { reportVoice(VoiceFollowCore.needsModelMessage); return false }
                let f = makeFollower(id, folder)
                f.onTranscript = { [weak self] text in self?.heard(text) }
                f.onStatus = { [weak self] status in self?.followerStatus(status) }
                follower = f
                followerKey = key
            }
            return true
        }
    }

    private static func microphoneAccess() -> VoiceFollowCore.MicrophoneAccess {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .authorised
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    /// Brings the microphone in line with the mode, the run state and the window. Runs on every refresh, so it must stay cheap.
    private func syncVoice() {
        func conditions() -> VoiceFollowCore.Conditions {
            VoiceFollowCore.Conditions(mode: run.mode, isRunning: run.isRunning, isShowing: isShowing, hasWords: wordCount > 0)
        }
        // Running in Voice with no follower (the mode came from the settings, or the model or microphone changed): set one up,
        // or pause when that is not possible yet.
        if VoiceFollowCore.shouldListen(conditions()), !voice.isListening, follower == nil, !prepareVoice() { stopMoving() }
        // Every route into listening (Play, a switch into Voice while running, a restart after a settings change) anchors the
        // aligner at the run's place, since Pace and other movers never re-anchor it while they run.
        applyVoice(voice.update(conditions(), anchor: Int(run.position)))
        // Out of Voice mode or hidden: let the model go (it holds a few hundred megabytes); Pause keeps it for a quick resume.
        if follower != nil, run.mode != .voice || !isShowing { releaseFollower() }
    }

    private func applyVoice(_ command: VoiceFollowCore.Command?) {
        guard let command else { return }
        switch command {
        case .start:
            guard let follower else { voice.failed(); return }
            voiceSession += 1
            let session = voiceSession
            let microphone = settings.microphoneID
            voiceTarget = nil
            Task { @MainActor [weak self] in
                do { try await follower.start(microphoneID: microphone) } catch { self?.voiceStartFailed(error, session: session) }
            }
        case .stop:
            voiceSession += 1
            voiceTarget = nil
            follower?.stop()
        case .clear:
            follower?.clearHypothesis()
        }
    }

    /// Stops listening and lets the follower go.
    private func releaseFollower() {
        applyVoice(voice.stopAll())
        voiceSession += 1
        follower?.stop()
        follower = nil
        followerKey = nil
    }

    /// Paul moved the place by hand: the aligner follows him there, and the hypothesis so far is thrown away while listening.
    private func voiceMoved() {
        voiceTarget = nil
        applyVoice(voice.moved(to: Int(run.position)))
    }

    /// The latest hypothesis (main thread). Text and transcripts are never logged.
    private func heard(_ text: String) {
        guard run.mode == .voice, run.isRunning, let matched = voice.hear(text) else { return }
        let target = VoiceEase.target(matched: matched, wordCount: wordCount)
        guard target > run.position else { return }
        voiceTarget = target
        refresh()
    }

    private func followerStatus(_ status: SpeechFollowerStatus) {
        if case .failed(let message) = status {
            if voice.isListening { voiceFailed(message) } else { setVoiceStatus(status) }
            return
        }
        setVoiceStatus(status)
    }

    private func voiceStartFailed(_ error: Error, session: Int) {
        guard session == voiceSession, (error as? SpeechFollowerError) != .cancelled else { return }   // stopped meanwhile
        voiceFailed((error as? LocalizedError)?.errorDescription ?? "Voice mode could not start")
    }

    /// Something went wrong while listening or starting: close the microphone, pause, and say what happened. Manual and Pace keep working.
    private func voiceFailed(_ message: String) {
        voice.failed()
        voiceSession += 1
        voiceTarget = nil
        follower?.stop()
        stopMoving()
        savePosition()
        reportVoice(message)
        refresh()
    }

    /// A speech model was downloaded: the "Download a speech model first" prompt no longer applies.
    func clearNeedsModelPrompt() {
        if voiceStatus == .failed(VoiceFollowCore.needsModelMessage) { setVoiceStatus(.idle) }
    }

    private func reportVoice(_ message: String) {
        setVoiceStatus(.failed(message))
        // On screen, away from the page, the prompt also says where the models are.
        flash?(message == VoiceFollowCore.needsModelMessage ? VoiceFollowCore.needsModelFlash : message)
    }

    private func setVoiceStatus(_ status: SpeechFollowerStatus) {
        guard status != voiceStatus else { return }
        voiceStatus = status
        onVoiceStatus?(status)
    }

    // MARK: Saving

    /// Saves the position now when it changed since the script was last written.
    private func savePosition() {
        guard let s = script, abs(s.position - run.position) > 0.001 else { return }
        persist(position: run.position)
    }

    private func persist(position: Double, markSaved: Bool = true) {
        guard var s = script else { return }
        s.position = position
        script = s
        if markSaved { saver.markSaved(position: position, now: CACurrentMediaTime()) }
        // Encoded and written on the writer's queue, never here: the 5 second saves while Pace runs rewrite the whole script.
        writer.save(s)
    }

    // MARK: Settings from here

    private func commit(_ s: TeleprompterSettings) {
        settings = s.clamped
        applyToWindow()
        refresh()
        onSettingsChange?(settings)
    }

    // MARK: The window

    private func applyToWindow() {
        panel?.apply(settings)
        panel?.scriptView.apply(settings)
    }

    @discardableResult
    private func ensurePanel() -> TeleprompterPanel {
        if let panel { return panel }
        let p = TeleprompterPanel()
        panel = p
        if microphoneRequestPending { p.yieldToSystemPrompts(true) }
        p.apply(settings)
        p.scriptView.apply(settings)
        p.scriptView.setScript(blocks, sections: sections)
        p.scriptView.onAction = { [weak self] action in self?.handle(action) }
        driver.attach(to: p.scriptView)
        driver.onTick = { [weak self] dt in self?.tick(dt) }
        let centre = NotificationCenter.default
        // A display was added, removed or rearranged: keep the window on a connected display.
        observers.append(centre.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            panel.ensureOnScreen()
            panel.rememberFrame()
        })
        // However the window moved or changed size, remember it for its display.
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observers.append(centre.addObserver(forName: name, object: p, queue: .main) { [weak p] _ in p?.rememberFrame() })
        }
        return p
    }

    private func handle(_ action: TeleprompterAction) {
        switch action {
        case .playPause: togglePlay()
        case .slower: slower()
        case .faster: faster()
        case .close: hide()
        case .mode(let m): setMode(m)
        case .section(let i):
            if sections.indices.contains(i) {
                seek(Double(sections[i].word))
                slide = SlideFollow.chosen(sections, position: run.position)
            }
        case .nudge(let words): nudge(words)
        case .top: startFromTop()
        case .end: goToEnd()
        case .paste: pasteClipboard { [weak self] message in if let message { self?.flash?(message) } }
        case .importFile(let url): importFile(url) { [weak self] message in if let message { self?.flash?(message) } }
        case .loadText(let text): load(text: text, title: nil)
        }
    }
}
