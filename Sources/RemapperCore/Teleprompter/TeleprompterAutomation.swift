import Foundation

// The teleprompter's automation commands, the parts with no system calls: reading and checking their arguments, finding a library script
// by name or id, and the `teleprompter` member of /v2/state. The Mac app runs them in `AutomationExecutor`; the contract is docs/teleprompter.md.
// Replies and problems never repeat script text: a problem names the argument, never what was in it.

public enum TeleprompterAutomation {
    /// The furthest one `teleprompter.jump` moves, either way.
    public static let jumpLimit = 1000
    /// The longest title `teleprompter.load` takes.
    public static let titleLimit = 200
    /// The most text `teleprompter.load` takes, in bytes of UTF-8. The script is built and saved on the main thread, where the event tap runs.
    public static let textLimitBytes = 1_000_000

    public enum Jump: Equatable, Sendable { case sentences(Int), sections(Int) }

    /// `teleprompter.speed`'s words a minute, held to 60 to 300 (steps of one), or nil when `wpm` is missing or not a number.
    public static func wpm(_ inv: AutomationInvocation) -> Int? {
        guard let n = inv.number("wpm"), n.isFinite else { return nil }
        let range = TeleprompterSettings.wpmRange
        return Int(min(max(n.rounded(), Double(range.lowerBound)), Double(range.upperBound)))
    }

    /// `teleprompter.jump`'s move, held to `jumpLimit` either way, or nil unless exactly one of `sentences` and `sections` is a whole number.
    public static func jump(_ inv: AutomationInvocation) -> Jump? {
        let given = ["sentences", "sections"].filter { inv.args[$0] != nil }
        guard given.count == 1, let n = inv.number(given[0]), n.isFinite, n == n.rounded() else { return nil }
        let steps = Int(min(max(n, Double(-jumpLimit)), Double(jumpLimit)))
        return given[0] == "sentences" ? .sentences(steps) : .sections(steps)
    }

    /// `teleprompter.load`'s file as a full path (a leading `~` is the home folder), or nil when it is not one.
    public static func filePath(_ inv: AutomationInvocation) -> String? {
        guard let raw = inv.string("file")?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw == "~" || raw.hasPrefix("~/") {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return raw == "~" ? home : URL(fileURLWithPath: home).appendingPathComponent(String(raw.dropFirst(2))).path
        }
        return raw.hasPrefix("/") ? raw : nil
    }

    /// Commands whose work is done off the main thread (reading the library or a file): the app replies when it is done.
    public static func runsInBackground(_ inv: AutomationInvocation) -> Bool {
        inv.command == "teleprompter.open" || (inv.command == "teleprompter.load" && inv.args["file"] != nil)
    }

    /// Why a teleprompter command cannot run, or nil. Only the argument names are ever quoted.
    static func problem(with inv: AutomationInvocation) -> String? {
        switch inv.command {
        case "teleprompter.speed":
            guard inv.args["wpm"] != nil else { return "teleprompter.speed needs wpm, the words a minute (60 to 300)." }
            if wpm(inv) == nil { return "wpm is a number of words a minute (60 to 300)." }
        case "teleprompter.jump":
            let given = ["sentences", "sections"].filter { inv.args[$0] != nil }
            if given.isEmpty { return "teleprompter.jump needs sentences or sections (a whole number, negative to go back)." }
            if given.count > 1 { return "Give only one of sentences or sections." }
            if jump(inv) == nil { return "\(given[0]) is a whole number (negative to go back)." }
        case "teleprompter.open":
            let id = inv.string("id")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = inv.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if id.isEmpty && name.isEmpty { return "teleprompter.open needs the name or the id of a script in the library." }
        case "teleprompter.load":
            let hasFile = inv.args["file"] != nil, hasText = inv.args["text"] != nil
            if hasFile == hasText { return hasFile ? "Give only one of file or text." : "teleprompter.load needs a file (its full path) or some text." }
            if hasFile, filePath(inv) == nil { return "file needs the full path of the file, for example ~/Documents/talk.md." }
            if hasText, (inv.string("text") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "text is empty: there is nothing to read." }
            if hasText, (inv.string("text") ?? "").utf8.count > textLimitBytes {
                return "That text is too long to load (the limit is 1 MB). Save it to a file and use --file instead."
            }
            if let title = inv.string("title"), title.count > titleLimit { return "title is at most \(titleLimit) characters." }
        default: break
        }
        return nil
    }

    /// The library script a `teleprompter.open` means: the one with that id; else the one with that name (any case); else the one name that
    /// contains it. The messages say what went wrong without listing the library.
    public static func match(_ scripts: [StoredScript], name: String?, id: String?) -> Result<StoredScript, AutomationError> {
        if let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            if let s = scripts.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) { return .success(s) }
            return .failure(AutomationError("There is no teleprompter script with that id in the library.", kind: .notFound))
        }
        let wanted = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return .failure(AutomationError("Give the name or the id of a script in the library.", kind: .invalid)) }
        func folded(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let key = folded(wanted)
        let exact = scripts.filter { folded($0.title) == key }
        if exact.count == 1 { return .success(exact[0]) }
        let partial = exact.isEmpty ? scripts.filter { folded($0.title).contains(key) } : exact
        if partial.count == 1 { return .success(partial[0]) }
        if partial.isEmpty {
            return .failure(AutomationError("There is no teleprompter script with that name in the library.", kind: .notFound,
                                            hint: "The library is on the Teleprompter page in Perch's settings."))
        }
        return .failure(AutomationError("\(partial.count) teleprompter scripts match that name. Give more of the name, or the script's id.", kind: .ambiguous))
    }

    /// The `teleprompter` member of /v2/state: whether the window shows, whether it runs, the mode and the open script's title (never its text).
    public static func stateFeature(showing: Bool, running: Bool, mode: TeleprompterMode, script: String?) -> JSONValue {
        var o: [String: JSONValue] = ["showing": .bool(showing), "running": .bool(running), "mode": .string(mode.rawValue)]
        if let script { o["script"] = .string(script) }
        return .object(o)
    }
}
