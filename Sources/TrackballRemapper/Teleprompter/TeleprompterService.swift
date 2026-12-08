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
    let library = ScriptLibrary(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TrackballRemapper/Teleprompter", isDirectory: true))

    var isShowing: Bool { panel?.isVisible ?? false }
    /// Running, or counting in to run.
    var isRunning: Bool { run.isRunning || countdownStart != nil }
    var mode: TeleprompterMode { run.mode }
    var currentScript: StoredScript? { script }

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
            // The one place recents are pruned: once, as Perch starts.
            library.pruneRecents(now: Date())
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
        if old.cleaner != settings.cleaner, script != nil {
            // The words change with the rules, so the place is carried to the same words, as Use raw text does.
            let oldWords = spokenWords, oldPosition = run.position
            rebuildBlocks()
            run.seek(to: PositionCarry.position(afterReloading: oldWords, new: spokenWords, oldPosition: oldPosition), wordCount: wordCount)
            voiceMoved()
        }
        // A different model or microphone: let go of the old follower; if Voice is running, the refresh below starts the new one.
        if old.voiceModel != settings.voiceModel || old.microphoneID != settings.microphoneID { releaseFollower() }
        applyToWindow()
        refresh()
    }

    /// Perch is quitting: save the place and leave nothing on screen.
    func shutdown() {
        reloads.invalidate()
        stopMoving()
        releaseFollower()
        savePosition()
        driver.invalidate()
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        panel?.orderOut(nil)
        panel = nil
    }

    // MARK: Entry points (hot keys, the menu, automation and button actions)

    /// Shows the window on the display with the pointer, opening the most recent script if none is open.
    func show() {
        if script == nil, let recent = library.list().first { open(recent, showing: false) }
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
        refresh()
    }

    func toggle() { isShowing ? hide() : show() }

    /// Starts the script: in Pace, after the 3-2-1 count when that is on and the script has not run since it was opened. In Manual it only
    /// changes the badge and what the clicker means. With nothing to read it does nothing.
    func play() {
        guard wordCount > 0 else { flash?("Nothing to read"); return }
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
        refresh()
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

    func open(scriptID: String) {
        guard let s = library.load(id: scriptID) else { flash?("That script is not in the library"); return }
        open(script: s)
    }

    func open(script: StoredScript) { open(script, showing: true) }

    /// Loads pasted or given text as a new library script (a "recent", with no source file) and shows it.
    func load(text: String, title: String?) {
        let given = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let s = StoredScript(title: given.isEmpty ? Self.title(for: text, options: settings.cleaner) : given, raw: text)
        open(s, showing: true)
    }

    /// Automation's `teleprompter.open`: finds a library script by id or name and shows it. The library is read on the importer's queue (never the
    /// main thread, where the event tap runs); the script is opened and `completion` called on the main thread. The open script is just shown.
    func openScript(name: String?, id: String?, completion: @escaping (Result<StoredScript, AutomationError>) -> Void) {
        let library = self.library
        ScriptImporter.queue.async {
            let found = TeleprompterAutomation.match(library.list(), name: name, id: id)
            DispatchQueue.main.async { [weak self] in
                if let self, case .success(let s) = found {
                    if self.script?.id == s.id { self.show() } else { self.open(script: s) }
                }
                completion(found)
            }
        }
    }

    /// Automation's `teleprompter.load --file`: reads the file with the importer's asynchronous call and opens it as a library script that remembers
    /// its file (as the page's Import does), with `title` in place of the file's own when one is given. `completion` runs on the main thread.
    func load(file url: URL, title: String?, completion: @escaping (Result<Void, Error>) -> Void) {
        let file = url.standardizedFileURL
        // The time is taken before the read, so a file that changes while it is read is read again the next time it is opened.
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        let given = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        ScriptImporter.importFile(file) { [weak self] result in
            if let self, case .success(let imported) = result {
                self.openImported(title: given.isEmpty ? imported.title : given, raw: imported.raw, sourcePath: file.path, sourceModified: modified)
            }
            completion(result.map { _ in () })
        }
    }

    // MARK: Opening a script

    private func open(_ incoming: StoredScript, showing: Bool) {
        stopMoving()
        savePosition()
        var s = incoming
        // Every open takes a ticket, so a re-import still running for an earlier script can never be applied to this one.
        let ticket = reloads.begin(scriptID: s.id)
        var reload: (path: String, modified: Date)?
        if let path = s.sourcePath {
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            if let modified {
                if ScriptLibrary.needsReload(s, fileModified: modified), reimport != nil { reload = (path, modified) }
            } else {
                flash?("The script's file is missing, so the stored copy is shown")
            }
        }
        s.lastOpened = Date()
        script = s
        countedInSinceLoad = false
        rebuildBlocks()
        // loadScript only clamps at 0; seek clamps to the end too.
        run.loadScript(position: s.position)
        run.seek(to: s.position, wordCount: wordCount)
        voiceMoved()
        persist(position: run.position)
        if showing { show() } else { refresh() }
        // The stored copy is on screen now; the file is read again in the background and swapped in when it is ready.
        if let reload { startReload(ticket, path: reload.path, modified: reload.modified) }
    }

    private func startReload(_ ticket: ReloadTracker.Ticket, path: String, modified: Date) {
        guard let reimport else { return }
        ScriptImporter.queue.async { [weak self] in
            let result = Result { try reimport(URL(fileURLWithPath: path)) }
            DispatchQueue.main.async { self?.finishReload(ticket, modified: modified, result) }
        }
    }

    /// Main thread. Applies a finished re-import if its script is still the open one and nothing else was opened since; the place is
    /// carried to the same words in the new text from wherever it is now (the script may have moved while the file was being read).
    private func finishReload(_ ticket: ReloadTracker.Ticket, modified: Date, _ result: Result<String, Error>) {
        guard reloads.accepts(ticket, openScriptID: script?.id), var s = script else { return }
        switch result {
        case .failure(let error):
            let reason = (error as? LocalizedError)?.errorDescription ?? "the file could not be read"
            flash?("Could not read the script's file again, so the stored copy is shown (\(reason))")
        case .success(let raw):
            let oldWords = ScriptStats.spokenWords(TeleprompterBlocks.blocks(raw: s.raw, useRaw: s.useRaw, options: settings.cleaner).blocks)
            let newWords = ScriptStats.spokenWords(TeleprompterBlocks.blocks(raw: raw, useRaw: s.useRaw, options: settings.cleaner).blocks)
            let carried = PositionCarry.position(afterReloading: oldWords, new: newWords, oldPosition: run.position)
            s.raw = raw
            s.sourceModified = modified
            script = s
            rebuildBlocks()
            run.seek(to: carried, wordCount: wordCount)
            voiceMoved()
            persist(position: run.position)
            refresh()
        }
    }

    // MARK: The library, from the settings page

    /// A file the page imported (on `ScriptImporter.queue`): a library script that remembers its file and its modification time, shown at once.
    /// Importing a file already in the library updates that entry (its title, pin and Use raw text stay) and carries the place by matching text.
    func openImported(title: String, raw: String, sourcePath: String, sourceModified: Date?) {
        var s = StoredScript(title: title, raw: raw, sourcePath: sourcePath, sourceModified: sourceModified)
        let existing = script?.sourcePath == sourcePath ? script : library.list().first { $0.sourcePath == sourcePath }
        if let existing {
            s.id = existing.id; s.title = existing.title; s.pinned = existing.pinned; s.useRaw = existing.useRaw
            let old = existing.id == script?.id ? spokenWords : Self.words(existing.raw, useRaw: existing.useRaw, options: settings.cleaner)
            let place = existing.id == script?.id ? run.position : existing.position
            s.position = PositionCarry.position(afterReloading: old, new: Self.words(raw, useRaw: s.useRaw, options: settings.cleaner), oldPosition: place)
        }
        open(s, showing: true)
    }

    /// Changes a library script in place (rename, pin, Use raw text). The open script is changed in memory too; when Use raw text changes, its
    /// blocks are rebuilt and the place is carried to the same words.
    func updateScript(id: String, _ change: (inout StoredScript) -> Void) {
        if var s = script, s.id == id {
            let useRawBefore = s.useRaw
            change(&s)
            script = s
            if s.useRaw != useRawBefore {
                let oldWords = spokenWords, oldPosition = run.position
                rebuildBlocks()
                run.seek(to: PositionCarry.position(afterReloading: oldWords, new: spokenWords, oldPosition: oldPosition), wordCount: wordCount)
                voiceMoved()
            }
            persist(position: run.position)
            refresh()
        } else if var s = library.load(id: id) {
            change(&s)
            do { try library.save(s) } catch { Log.info("teleprompter: could not save a script (\(type(of: error)))") }
            onLibraryChange?()
        }
    }

    /// Deletes a library script. When it is the one open, it is closed first (and nothing still running for it, a re-import or a save, can
    /// bring it back).
    func deleteScript(id: String) {
        if script?.id == id {
            reloads.invalidate()
            stopMoving()
            script = nil
            rebuildBlocks()
            refresh()
        }
        library.delete(id: id)
        onLibraryChange?()
    }

    /// Reads a sourced script's file again now ("Reload from file"), changed or not, off the main thread. The open script swaps in the new
    /// text when it arrives with its place carried by matching text; another script is updated in the library the same way.
    func reloadFromFile(id: String) {
        guard let s = script?.id == id ? script : library.load(id: id), let path = s.sourcePath else { return }
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else {
            flash?("The script's file is missing, so the stored copy is kept")
            return
        }
        if script?.id == id {
            startReload(reloads.begin(scriptID: id), path: path, modified: modified)
            return
        }
        ScriptImporter.importFile(URL(fileURLWithPath: path)) { [weak self] result in
            guard let self, self.script?.id != id, var stored = self.library.load(id: id) else { return }
            switch result {
            case .failure(let error):
                self.flash?("Could not read the script's file, so the stored copy is kept (\((error as? LocalizedError)?.errorDescription ?? "the file could not be read"))")
            case .success(let imported):
                let options = self.settings.cleaner
                stored.position = PositionCarry.position(afterReloading: Self.words(stored.raw, useRaw: stored.useRaw, options: options),
                                                         new: Self.words(imported.raw, useRaw: stored.useRaw, options: options), oldPosition: stored.position)
                stored.raw = imported.raw
                stored.sourceModified = modified
                do { try self.library.save(stored) } catch { Log.info("teleprompter: could not save a script (\(type(of: error)))") }
                self.onLibraryChange?()
            }
        }
    }

    /// The spoken words of the open script (for the page's word count, time estimate and "finish in" pace).
    var openWordCount: Int { wordCount }

    private static func words(_ raw: String, useRaw: Bool, options: CleanerOptions) -> [String] {
        ScriptStats.spokenWords(TeleprompterBlocks.blocks(raw: raw, useRaw: useRaw, options: options).blocks)
    }

    /// Tells the page and the menu bar when what they show changed. Cheap enough for every frame: it compares a few values.
    private func publishState() {
        let now = PublishedState(showing: isShowing, running: isRunning, mode: run.mode, scriptID: script?.id, title: script?.title,
                                 useRaw: script?.useRaw ?? false, pinned: script?.pinned ?? false, words: wordCount)
        guard now != published else { return }
        let listChanged = now.listed != published?.listed
        published = now
        onStateChange?()
        if listChanged { onLibraryChange?() }
    }

    private func rebuildBlocks() {
        if let s = script {
            blocks = TeleprompterBlocks.blocks(raw: s.raw, useRaw: s.useRaw, options: settings.cleaner).blocks
        } else {
            blocks = []
        }
        // The aligner takes the raw spoken words, so its indices are the run's positions (wordCount is the same count).
        spokenWords = ScriptStats.spokenWords(blocks)
        wordCount = spokenWords.count
        sentenceStops = ScriptNavigation.sentenceStarts(blocks)
        paragraphStops = ScriptNavigation.paragraphStarts(blocks)
        sections = ScriptNavigation.sections(blocks)
        run.seek(to: run.position, wordCount: wordCount)
        voiceTarget = nil
        applyVoice(voice.load(scriptWords: spokenWords, position: Int(run.position)))
        panel?.scriptView.setScript(blocks, sections: sections)
    }

    private static func title(for text: String, options: CleanerOptions) -> String {
        let r = TeleprompterBlocks.blocks(raw: text, useRaw: false, options: options)
        if let t = r.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        let words = ScriptStats.spokenWords(r.blocks).prefix(6)
        return words.isEmpty ? "Untitled script" : words.joined(separator: " ")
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
        publishState()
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
            setVoiceStatus(.preparing("Waiting for permission to use the microphone"))
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.microphoneRequestPending = false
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
        flash?(message)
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
        do { try library.save(s) } catch { Log.info("teleprompter: could not save the script's place (\(type(of: error)))") }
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
        case .section(let i): if sections.indices.contains(i) { seek(Double(sections[i].word)) }
        case .nudge(let words): nudge(words)
        }
    }
}
