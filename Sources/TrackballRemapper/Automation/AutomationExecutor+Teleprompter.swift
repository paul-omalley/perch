import Foundation
import RemapperCore

/// The `teleprompter.*` commands (docs/teleprompter.md). The executor runs on the main thread, which is where `TeleprompterService` (not main-actor
/// isolated) must be used. Opening a library script and loading a file read from disk, so they run in the background (`runInBackground`) and reply
/// when they are done; `run` starts them and says so. Replies never repeat script text.
extension AutomationExecutor {
    func teleprompter(_ verb: String, _ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        let t = TeleprompterService.shared
        func ok(_ text: String) -> Result<AutomationReply, AutomationError> { .success(AutomationReply(text)) }
        switch verb {
        case "show":
            t.show()
            return t.isShowing ? ok("Teleprompter shown") : .failure(AutomationError("There is no display to show the teleprompter on."))
        case "hide":
            guard t.isShowing else { return ok("The teleprompter is not showing") }
            t.hide()
            return ok("Teleprompter hidden")
        case "toggle":
            return teleprompter(t.isShowing ? "hide" : "show", inv)
        case "play":
            return teleprompterPlay()
        case "pause":
            guard t.isRunning else { return ok("The teleprompter is already paused") }
            t.pause()
            return ok("Teleprompter paused")
        case "toggle-play":
            return teleprompter(t.isRunning ? "pause" : "play", inv)
        case "speed":
            guard let wpm = TeleprompterAutomation.wpm(inv) else { return .failure(AutomationError("wpm is a number of words a minute (60 to 300).", kind: .validation)) }
            t.setSpeed(wpm: wpm)
            return ok("Teleprompter pace set to \(t.settings.wpm) words a minute")
        case "jump":
            guard let jump = TeleprompterAutomation.jump(inv) else { return .failure(AutomationError("Give one of sentences or sections, as a whole number.", kind: .validation)) }
            if let problem = teleprompterNothingToRead() { return .failure(problem) }
            switch jump {
            case .sentences(let n): t.jump(sentences: n); return ok("Teleprompter moved \(Self.moved(n, "sentence"))")
            case .sections(let n): t.jump(sections: n); return ok("Teleprompter moved \(Self.moved(n, "section"))")
            }
        case _ where TeleprompterAutomation.runsInBackground(inv):
            // Open, and load with a file (a link or a shortcut; the server waits instead, in HostBridge): say it has started, and show what went
            // wrong if it does.
            runInBackground(inv) { [flash] result in if case .failure(let e) = result { flash(e.message) } }
            return ok(verb == "open" ? "Opening the script in the teleprompter" : "Reading the file into the teleprompter")
        case "load":
            guard let text = inv.string("text"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .failure(AutomationError("text is empty: there is nothing to read.", kind: .validation))
            }
            // Callers check this first (problem(with:)); it is held here too (the one size cap). The script is built and saved off the
            // main thread.
            if let problem = Automation.problem(with: inv) { return .failure(AutomationError(problem, kind: .validation)) }
            // A new library entry with no source file: a "recent", pruned after 30 days unless it is pinned.
            t.load(text: text, title: inv.string("title"))
            return ok("Loaded the text into the teleprompter as a new script")
        default:
            return .failure(AutomationError("Unknown command \"\(inv.command)\".", kind: .notFound))
        }
    }

    /// Opens a library script (`teleprompter.open`) or reads a file (`teleprompter.load --file`) off the main thread, then calls `completion` on the
    /// main thread with what happened. The file is checked and read off the main thread, never here: the event tap shares the main run loop
    /// (even `fileExists` can hang for seconds on a path on a disconnected share).
    func runInBackground(_ inv: AutomationInvocation, completion: @escaping (Result<AutomationReply, AutomationError>) -> Void) {
        if inv.command.hasPrefix("desk-kvm.") {
            let verb = String(inv.command.dropFirst("desk-kvm.".count))
            Task { @MainActor in completion(await self.performDeskKvm(verb, inv)) }
            return
        }
        let t = TeleprompterService.shared
        if inv.command == "teleprompter.open" {
            t.openScript(name: inv.string("name"), id: inv.string("id")) { result in
                completion(result.map { _ in AutomationReply("Opened the script in the teleprompter") })
            }
            return
        }
        guard inv.command == "teleprompter.load", let path = TeleprompterAutomation.filePath(inv) else {
            completion(.failure(AutomationError("file needs the full path of the file, for example ~/Documents/talk.md.", kind: .validation)))
            return
        }
        t.load(file: URL(fileURLWithPath: path), title: inv.string("title")) { result in
            switch result {
            case .success: completion(.success(AutomationReply("Opened the file in the teleprompter")))
            case .failure(let error) where (error as? TeleprompterService.OpenError) == .noFile:
                completion(.failure(AutomationError("There is no file at that path.", kind: .notFound)))
            case .failure(let error): completion(.failure(AutomationError((error as? LocalizedError)?.errorDescription ?? "That file could not be read", kind: .invalid)))
            }
        }
    }

    private func teleprompterPlay() -> Result<AutomationReply, AutomationError> {
        let t = TeleprompterService.shared
        if let problem = teleprompterNothingToRead() { return .failure(problem) }
        if t.isRunning { return .success(AutomationReply("The teleprompter is already running")) }
        t.play()
        if t.isRunning {
            return .success(AutomationReply(t.mode == .manual ? "Teleprompter running (in Manual mode it moves only when you move it)" : "Teleprompter running"))
        }
        if case .failed(let message) = t.voiceStatus { return .failure(AutomationError(message)) }
        return .success(AutomationReply("The teleprompter starts as soon as Voice mode is ready"))
    }

    private func teleprompterNothingToRead() -> AutomationError? {
        let t = TeleprompterService.shared
        guard t.currentScript != nil else {
            return AutomationError("There is no script open in the teleprompter. Open one first, for example with perch teleprompter open --name.", kind: .invalid)
        }
        return t.openWordCount == 0 ? AutomationError("The open script has nothing to read.", kind: .invalid) : nil
    }

    private static func moved(_ n: Int, _ unit: String) -> String {
        if n == 0 { return "nowhere" }
        return "\(n < 0 ? "back" : "forward") \(abs(n)) \(unit)\(abs(n) == 1 ? "" : "s")"
    }
}
