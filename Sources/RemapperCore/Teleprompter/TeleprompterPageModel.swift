import Foundation

// The words and choices the Teleprompter settings page builds from plain values (Task 11): the "finish in N minutes" field, pace and time
// words, the library's groups and each script's menu, the "what was removed" summary, and the speech model rows. No system calls, so all of
// it is tested (TeleprompterPageModelTests). Australian English, no dashes standing in for punctuation.

public extension TeleprompterMode {
    /// The mode's short name, as the page's picker and the menu bar panel show it.
    var title: String {
        switch self {
        case .manual: return "Manual"
        case .pace: return "Pace"
        case .voice: return "Voice"
        }
    }
}

public enum TeleprompterPageText {
    /// The longest "finish in" time the page takes: ten hours.
    public static let maximumMinutes = 600.0

    /// Reads the "finish in" field: whole minutes ("5"), decimal minutes with a point or a comma ("4.5", "4,5"), or minutes and seconds ("4:30").
    /// A trailing "min" or "minutes" is allowed. Nil for anything else, for no time at all, and for more than ten hours.
    public static func minutes(from text: String) -> Double? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for suffix in ["minutes", "minute", "mins", "min"] where t.hasSuffix(suffix) {
            t = String(t.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        guard !t.isEmpty else { return nil }
        let value: Double
        if t.contains(":") {
            let parts = t.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let m = wholeNumber(parts[0]), let sec = wholeNumber(parts[1]), sec < 60 else { return nil }
            value = Double(m) + Double(sec) / 60
        } else {
            let normal = t.replacingOccurrences(of: ",", with: ".")
            guard normal.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }), normal.filter({ $0 == "." }).count <= 1,
                  normal.contains(where: \.isNumber), let x = Double(normal) else { return nil }
            value = x
        }
        guard value.isFinite, value > 0, value <= maximumMinutes else { return nil }
        return value
    }

    private static func wholeNumber(_ s: Substring) -> Int? {
        guard !s.isEmpty, s.count <= 4, s.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(s)
    }

    /// The pace that finishes `words` in `minutes`, and a sentence about it. When the pace would be outside 60 to 300 words a minute it is held
    /// at the limit and the sentence says how long the script then takes. Nil when there is nothing to read.
    public static func finish(minutes: Double, words: Int) -> (wpm: Int, note: String)? {
        guard words > 0 else { return nil }
        let wpm = TeleprompterRun.wpm(forFinishingIn: minutes, words: words)
        let exact = Double(words) / minutes
        let takes = duration(seconds: Double(words) / Double(wpm) * 60)
        if exact > Double(TeleprompterSettings.wpmRange.upperBound) + 0.5 {
            return (wpm, "The fastest pace is \(wpm) words a minute, so the script takes \(takes).")
        }
        if exact < Double(TeleprompterSettings.wpmRange.lowerBound) - 0.5 {
            return (wpm, "The slowest pace is \(wpm) words a minute, so the script takes \(takes).")
        }
        return (wpm, "That is \(wpm) words a minute.")
    }

    public static func wpm(_ wpm: Int) -> String { "\(wpm) words a minute" }

    /// "1 word", "1,240 words" (thousands grouped with commas, whatever the Mac's region, as the page is in Australian English).
    public static func words(_ n: Int) -> String {
        let digits = String(max(n, 0))
        var grouped = ""
        for (i, c) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { grouped.append(",") }
            grouped.append(c)
        }
        return n == 1 ? "1 word" : "\(grouped) words"
    }

    /// A rough length: "under a minute", "about 8 minutes", "about 1 hour 5 minutes". "no time" for nothing (or a value that is not a time).
    public static func duration(seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "no time" }
        if seconds < 60 { return "under a minute" }
        let minutes = Int((seconds / 60).rounded())
        func count(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s")" }
        if minutes < 60 { return "about " + count(minutes, "minute") }
        let hours = minutes / 60, rest = minutes % 60
        return "about " + count(hours, "hour") + (rest == 0 ? "" : " " + count(rest, "minute"))
    }

    /// "1,240 words, about 8 minutes at 150 words a minute", or "Nothing to read".
    public static func summary(words n: Int, wpm: Int) -> String {
        guard n > 0, wpm > 0 else { return "Nothing to read" }
        return "\(words(n)), \(duration(seconds: Double(n) / Double(wpm) * 60)) at \(self.wpm(wpm))"
    }

    // MARK: What was removed

    /// The cleaner's rules in the order `CleanerOptions` lists them, with what one and several removals are called.
    private static let rules: [(rule: String, title: String, one: String, many: String)] = [
        ("frontMatter", "Front matter", "the front matter", "the front matter"),
        ("comments", "Comment", "comment", "comments"),
        ("callouts", "Callout", "callout", "callouts"),
        ("codeAndQueries", "Code or query", "code or query block", "code or query blocks"),
        ("wikiLinks", "Embed", "embed", "embeds"),
        ("markdown", "Image or link reference", "image or link reference", "images or link references"),
        ("directions", "Stage direction", "stage direction", "stage directions"),
        ("tagsAndTasks", "Tag, task or footnote", "tag, task or footnote", "tags, tasks or footnotes"),
        ("relatedSections", "Related section", "related or links section", "related or links sections"),
        ("speakerLabels", "Speaker label", "speaker name", "speaker names"),
    ]

    /// One sentence for the cleaning report: "Removed the front matter, 3 comments and 1 callout." or "Nothing was removed."
    public static func removedSummary(_ items: [RemovedItem]) -> String {
        guard !items.isEmpty else { return "Nothing was removed." }
        var counts: [String: Int] = [:]
        for item in items { counts[item.rule, default: 0] += 1 }
        var parts: [String] = []
        for r in rules {
            guard let n = counts.removeValue(forKey: r.rule) else { continue }
            parts.append(r.rule == "frontMatter" ? r.one : "\(n) \(n == 1 ? r.one : r.many)")
        }
        let others = counts.values.reduce(0, +)
        if others > 0 { parts.append("\(others) other item\(others == 1 ? "" : "s")") }
        return "Removed " + list(parts) + "."
    }

    /// The heading for one removed item in the list.
    public static func ruleTitle(_ rule: String) -> String { rules.first { $0.rule == rule }?.title ?? "Other" }

    /// "a", "a and b", "a, b and c".
    static func list(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
    }

    /// "Script or Say", "Related, Links or References": the callout titles and headings a cleaning rule names.
    public static func orList(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "(none set)" }
        return parts.dropLast().joined(separator: ", ") + " or " + parts[parts.count - 1]
    }

    // MARK: The library

    /// Where a script came from: "Pasted text", or its file's path with the home folder as "~", saying so when the file has gone.
    public static func source(path: String?, home: String, exists: Bool) -> String {
        guard let path else { return "Pasted text" }
        var shown = path
        let homeSlash = home.hasSuffix("/") ? home : home + "/"
        if !home.isEmpty, path.hasPrefix(homeSlash) { shown = "~/" + path.dropFirst(homeSlash.count) }
        return exists ? shown : shown + " (the file is missing, so the stored copy is used)"
    }

    /// The open script's place, for the page's "Start from the top" row: "At the top", "Resume at 42%" (rounded down, never 0% or 100%
    /// in between), "At the end", or "Nothing to read".
    public static func place(position: Double, wordCount: Int) -> String {
        guard wordCount > 0 else { return "Nothing to read" }
        guard position.isFinite, position > 0 else { return "At the top" }
        if position >= Double(wordCount) { return "At the end" }
        let percent = min(max(Int((position / Double(wordCount) * 100).rounded(.down)), 1), 99)
        return "Resume at \(percent)%"
    }

    /// When an unpinned pasted script is pruned (30 days after it was last opened, checked as Perch starts).
    public static func recentNote(lastOpened: Date, now: Date) -> String {
        let left = ScriptLibrary.recentsLifetime - max(now.timeIntervalSince(lastOpened), 0)
        guard left > 0 else { return "Removed when Perch next starts unless you pin it" }
        let days = Int((left / 86_400).rounded(.up))
        return "Removed in \(days) day\(days == 1 ? "" : "s") unless you pin it"
    }
}

/// What the library list shows about one script, without its text: built on a background queue (with whether its source file is still
/// there), so the page never holds every script's text or touches the disk from a view.
public struct ScriptSummary: Equatable, Sendable {
    public var id: String
    public var title: String
    public var sourcePath: String?
    public var sourceExists: Bool
    public var pinned: Bool
    public var useRaw: Bool
    public var lastOpened: Date
    /// Words in the raw text (before cleaning), a rough size.
    public var rawWordCount: Int

    public init(_ s: StoredScript, sourceExists: Bool) {
        id = s.id; title = s.title; sourcePath = s.sourcePath; self.sourceExists = sourceExists
        pinned = s.pinned; useRaw = s.useRaw; lastOpened = s.lastOpened
        rawWordCount = s.raw.split(whereSeparator: { $0.isWhitespace }).count
    }
}

/// One group of the script library on the page.
public struct TeleprompterLibraryGroup: Equatable, Sendable {
    public var id: String
    public var title: String
    public var scripts: [ScriptSummary]
}

public enum TeleprompterLibraryGroups {
    /// Pinned scripts first, then those from files, then pasted ones (the "recents" that are pruned), each in the order given (the library's,
    /// most recently opened first). Empty groups are left out.
    public static func make(_ scripts: [ScriptSummary]) -> [TeleprompterLibraryGroup] {
        let groups = [
            TeleprompterLibraryGroup(id: "pinned", title: "Pinned", scripts: scripts.filter(\.pinned)),
            TeleprompterLibraryGroup(id: "files", title: "From files", scripts: scripts.filter { !$0.pinned && $0.sourcePath != nil }),
            TeleprompterLibraryGroup(id: "recent", title: "Pasted (recent)", scripts: scripts.filter { !$0.pinned && $0.sourcePath == nil }),
        ]
        return groups.filter { !$0.scripts.isEmpty }
    }
}

/// A library script's More menu.
public enum TeleprompterScriptMenu {
    public static func entries(_ s: ScriptSummary) -> [ActionMenuEntry] {
        var out: [ActionMenuEntry] = [.item(id: "rename", title: "Rename"), .item(id: "pin", title: s.pinned ? "Unpin" : "Pin")]
        if s.sourcePath != nil {
            out += [.item(id: "reload", title: "Reload from file"), .item(id: "reveal", title: "Show the file in Finder")]
        }
        out += [.divider, .item(id: "delete", title: "Delete…", destructive: true)]
        return out
    }
}

/// The Voice section's status line. The "Download a speech model first" failure (from choosing Voice with no model) is a prompt, not a
/// fault: once a model is installed it gives way to the install state, so it never sticks after a download.
public enum TeleprompterVoiceStatusText {
    /// The Voice follower's status, as plain values (the app's `SpeechFollowerStatus`).
    public enum Status: Equatable, Sendable { case idle, preparing(String), listening, failed(String) }

    public static let noModel = "Download a speech model to use Voice mode. Nothing is downloaded until you press Download."
    public static let chosenMissing = "The chosen model is not downloaded yet. Download it below, or choose one you have."
    public static let ready = "Ready. Voice mode listens only while it is playing; the microphone is asked for the first time it starts."

    public static func isNeedsModel(_ status: Status) -> Bool { status == .failed(VoiceFollowCore.needsModelMessage) }

    public static func line(_ status: Status, installed: Set<String>, chosen: String) -> (text: String, warning: Bool) {
        switch status {
        case .preparing(let words): return (words, false)
        case .listening: return ("Listening", false)
        case .failed(let message) where !isNeedsModel(status): return (message, true)
        case .idle, .failed:
            if installed.isEmpty { return (noModel, false) }
            if !installed.contains(chosen) { return (chosenMissing, false) }
            return (ready, false)
        }
    }
}

/// The speech model rows of the Voice section.
public enum TeleprompterModelText {
    /// What a model's row says under its name. The download size is always shown before the Download button is pressed.
    public static func supporting(_ model: WhisperModel, installed: Bool, installedSize: String?, progress: Double?) -> String {
        if let progress {
            let percent = Int((min(max(progress.isFinite ? progress : 0, 0), 1) * 100).rounded(.down))
            return "Downloading, \(percent)%"
        }
        if installed { return installedSize.map { "Installed, \($0) on disk" } ?? "Installed" }
        return "Download " + (WhisperModelCatalog.sizeDescription(megabytes: model.approximateMegabytes) ?? "the model")
    }

    /// The model the picker shows as chosen: the setting when it names a model, otherwise the recommended one (what Voice mode uses then).
    public static func chosen(setting: String) -> String {
        WhisperModelCatalog.isValid(setting) ? setting : WhisperModelCatalog.recommendedID
    }

    public static func isRecommended(_ id: String) -> Bool { id == WhisperModelCatalog.recommendedID }
}
