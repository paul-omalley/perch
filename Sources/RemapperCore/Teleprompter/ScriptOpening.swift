import Foundation

// The pure parts of opening and saving teleprompter scripts off the main thread (Perch's event tap shares the main run loop, so the app
// reads the library, checks source files, cleans and saves on background queues and only applies the results on the main thread):
// the one size cap for every way in, a script built once (blocks, spoken words, stops and sections), which script an open means,
// whether a sourced script's file is read again, and the coalescing writer's order. Script text is never logged here.

/// The one cap on a script's text, for every way in: a file import (after the text is taken out of the file), the clipboard, Paste,
/// `teleprompter.load --text` and `--file`, a reload from the file, and a PDF's text.
public enum ScriptLimits {
    /// The most text a script may have, in bytes of UTF-8 (about 170,000 words).
    public static let maximumTextBytes = 1_000_000
    /// The one message for a script over the cap. Callers add a full stop where it ends a sentence.
    public static let tooLongMessage = "That script is too long to load (the limit is 1 MB of text)"

    /// The message when `text` is over the cap, else nil.
    public static func problem(_ text: String) -> String? {
        text.utf8.count > maximumTextBytes ? tooLongMessage : nil
    }
}

/// A script's text built once for the window: the blocks, the spoken words (the run's positions index them), the sentence, paragraph
/// and section stops. Made on a background queue and handed to the main thread whole, so nothing is cleaned or split twice.
public struct BuiltScript: Equatable, Sendable {
    public var blocks: [ScriptBlock]
    public var spokenWords: [String]
    public var sentenceStops: [Int]
    public var paragraphStops: [Int]
    public var sections: [ScriptNavigation.Section]
    /// What it was built with, so a result built before a setting changed can be told apart.
    public var useRaw: Bool
    public var options: CleanerOptions

    public var wordCount: Int { spokenWords.count }

    public static let empty = BuiltScript(blocks: [], useRaw: false, options: CleanerOptions())

    public init(blocks: [ScriptBlock], useRaw: Bool, options: CleanerOptions) {
        self.blocks = blocks
        spokenWords = ScriptStats.spokenWords(blocks)
        sentenceStops = ScriptNavigation.sentenceStarts(blocks)
        paragraphStops = ScriptNavigation.paragraphStarts(blocks)
        sections = ScriptNavigation.sections(blocks)
        self.useRaw = useRaw
        self.options = options
    }

    /// Cleans `raw` (or keeps it as it is with Use raw text) and works out everything the window needs. Call it off the main thread.
    public static func build(raw: String, useRaw: Bool, options: CleanerOptions) -> BuiltScript {
        BuiltScript(blocks: TeleprompterBlocks.blocks(raw: raw, useRaw: useRaw, options: options).blocks, useRaw: useRaw, options: options)
    }

    /// A pasted or loaded script's name: the note's own title, else its first six spoken words, else "Untitled script".
    public static func title(for text: String, options: CleanerOptions) -> String {
        let r = TeleprompterBlocks.blocks(raw: text, useRaw: false, options: options)
        if let t = r.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        let words = ScriptStats.spokenWords(r.blocks).prefix(6)
        return words.isEmpty ? "Untitled script" : words.joined(separator: " ")
    }
}

/// Which script an open means, and whether its file is read again.
public enum ScriptOpening {
    /// What to open from the library.
    public enum Pick: Equatable, Sendable {
        /// The most recently opened script (the Show hot key with nothing open).
        case mostRecent
        /// The script with this id (the page's Open button, a link).
        case id(String)
        /// `teleprompter.open`'s name or id, as `TeleprompterAutomation.match` reads them.
        case match(name: String?, id: String?)
    }

    public enum PickError: Error, Equatable, Sendable {
        /// The library is empty.
        case empty
        /// No script has that id.
        case notFound
        /// What `TeleprompterAutomation.match` said.
        case automation(AutomationError)
    }

    /// The script `pick` means among `scripts` (the library's order: most recently opened first).
    public static func pick(_ pick: Pick, from scripts: [StoredScript]) -> Result<StoredScript, PickError> {
        switch pick {
        case .mostRecent:
            return scripts.first.map { .success($0) } ?? .failure(.empty)
        case .id(let id):
            return scripts.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }.map { .success($0) } ?? .failure(.notFound)
        case .match(let name, let id):
            return TeleprompterAutomation.match(scripts, name: name, id: id).mapError { .automation($0) }
        }
    }

    /// The library entry an import of the file at `sourcePath` updates (its title, pin, Use raw text and place stay), if there is one.
    public static func existing(sourcePath: String, in scripts: [StoredScript]) -> StoredScript? {
        scripts.first { $0.sourcePath == sourcePath }
    }

    public enum SourceCheck: Equatable, Sendable {
        /// Show the stored copy: it is up to date, it has no file, or nothing can read the file again.
        case current
        /// The file changed since it was stored: read it again.
        case reload
        /// The file is gone: show the stored copy and say so.
        case missing
    }

    /// What to do about a script's source file, given its modification time now (nil when the file is missing).
    public static func sourceCheck(_ s: StoredScript, fileModified: Date?, canReimport: Bool) -> SourceCheck {
        guard s.sourcePath != nil else { return .current }
        guard let fileModified else { return .missing }
        return canReimport && ScriptLibrary.needsReload(s, fileModified: fileModified) ? .reload : .current
    }
}

/// The library writes waiting for the background writer: a save of a script replaces that script's earlier waiting save (latest wins) and
/// keeps its place in the queue; a delete drops the script's waiting save and is queued in order, so a save made after a delete is written
/// after it. The app holds one behind a lock and drains it on one serial queue, so writes reach the disk in the order they were made.
public struct PendingLibraryWrites: Sendable {
    public enum Write: Equatable, Sendable {
        case save(StoredScript)
        case delete(String)
    }

    private var writes: [Write] = []
    private var drainAsked = false

    public init() {}

    public var isEmpty: Bool { writes.isEmpty }

    /// Queues a save. True when the caller must ask for a drain (none is waiting yet).
    public mutating func save(_ s: StoredScript) -> Bool {
        if let i = writes.lastIndex(where: { if case .save(let w) = $0 { return w.id == s.id } else { return false } }),
           !writes[i...].contains(.delete(s.id)) {
            writes[i] = .save(s)
        } else {
            writes.append(.save(s))
        }
        return askDrain()
    }

    /// Queues a delete, dropping the script's waiting saves. True when the caller must ask for a drain.
    public mutating func delete(id: String) -> Bool {
        writes.removeAll { if case .save(let w) = $0 { return w.id == id } else { return false } }
        writes.append(.delete(id))
        return askDrain()
    }

    /// Everything waiting, in order; the next write asks for a drain again.
    public mutating func take() -> [Write] {
        defer { writes = []; drainAsked = false }
        return writes
    }

    private mutating func askDrain() -> Bool {
        guard !drainAsked else { return false }
        drainAsked = true
        return true
    }
}
