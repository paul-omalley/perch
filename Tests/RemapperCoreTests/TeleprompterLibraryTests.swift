import Testing
import Foundation
@testable import RemapperCore

@Suite struct TeleprompterLibraryTests {
    // Every test works in its own temporary folder. Nothing here touches the real Application Support directory.
    private func withLibrary(_ body: (ScriptLibrary, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("perch-teleprompter-library-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(ScriptLibrary(directory: dir), dir)
    }

    private func script(
        id: String = UUID().uuidString, title: String = "Talk", raw: String = "Hello there",
        sourcePath: String? = nil, sourceModified: Date? = nil, useRaw: Bool = false,
        position: Double = 0, pinned: Bool = false, lastOpened: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> StoredScript {
        StoredScript(id: id, title: title, raw: raw, sourcePath: sourcePath, sourceModified: sourceModified,
                     useRaw: useRaw, position: position, pinned: pinned, lastOpened: lastOpened)
    }

    private func words(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }

    // MARK: Storage

    @Test func saveListLoadDelete() throws {
        try withLibrary { library, dir in
            #expect(library.list().isEmpty)   // folder does not exist yet

            let older = script(title: "Older", raw: "one two three", lastOpened: Date(timeIntervalSince1970: 1_800_000_000))
            let newer = script(title: "Newer", raw: "four five six", sourcePath: "/tmp/talk.md",
                               sourceModified: Date(timeIntervalSince1970: 1_800_000_123.5), useRaw: true,
                               position: 12.5, pinned: true, lastOpened: Date(timeIntervalSince1970: 1_800_086_400.25))
            try library.save(older)
            try library.save(newer)

            #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(older.id).json").path))
            #expect(library.list() == [newer, older])   // most recent first, nothing lost in the round trip
            #expect(library.load(id: newer.id) == newer)

            var edited = older
            edited.position = 7
            try library.save(edited)   // same id replaces the file
            #expect(library.list().count == 2)
            #expect(library.load(id: older.id)?.position == 7)

            library.delete(id: older.id)
            #expect(library.load(id: older.id) == nil)
            #expect(library.list() == [newer])

            // Missing ids are safe.
            library.delete(id: older.id)
            library.delete(id: UUID().uuidString)
            #expect(library.load(id: UUID().uuidString) == nil)
            #expect(library.list() == [newer])
        }
    }

    @Test func twoScriptsWithTheSameTitleAreBothKept() throws {
        try withLibrary { library, _ in
            let a = script(title: "Keynote", raw: "first version")
            let b = script(title: "Keynote", raw: "second version")
            try library.save(a)
            try library.save(b)
            #expect(Set(library.list().map(\.id)) == [a.id, b.id])
            #expect(library.load(id: a.id)?.raw == "first version")
            #expect(library.load(id: b.id)?.raw == "second version")
        }
    }

    @Test func listIsNewestFirstWithAStableOrderForTies() throws {
        try withLibrary { library, _ in
            let same = Date(timeIntervalSince1970: 1_800_000_000)
            let a = script(id: "00000000-0000-0000-0000-00000000000A", title: "A", lastOpened: same)
            let b = script(id: "00000000-0000-0000-0000-00000000000B", title: "B", lastOpened: same)
            let c = script(id: "00000000-0000-0000-0000-00000000000C", title: "C", lastOpened: same.addingTimeInterval(5))
            for s in [b, c, a] { try library.save(s) }
            #expect(library.list().map(\.title) == ["C", "A", "B"])
        }
    }

    @Test func corruptFileIsSkipped() throws {
        try withLibrary { library, dir in
            let good = script(title: "Good")
            try library.save(good)

            let junk: [(String, Data)] = [
                ("not-json", Data("this is not json".utf8)),
                ("empty", Data()),
                ("truncated", Data(#"{"id":"\#(UUID().uuidString)","title":"Half writ"#.utf8)),
                ("no-id", Data(#"{"title":"No id","raw":"x"}"#.utf8)),
                ("array", Data("[1,2,3]".utf8)),
                ("wrong-title-type", Data(#"{"id":"\#(UUID().uuidString)","title":42}"#.utf8)),
                ("bad-id", Data(#"{"id":"../escape","title":"Crafted"}"#.utf8)),
                ("mismatch", Data(#"{"id":"\#(UUID().uuidString)","title":"Wrong file name"}"#.utf8)),
            ]
            for (name, data) in junk { try data.write(to: dir.appendingPathComponent("\(name).json")) }
            try Data("ignored".utf8).write(to: dir.appendingPathComponent("notes.txt"))

            #expect(library.list() == [good])
            #expect(library.load(id: "not-json") == nil)

            // Nothing that could not be parsed was deleted, and pruning leaves it alone too.
            library.pruneRecents(now: Date.distantFuture)
            for (name, _) in junk {
                #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(name).json").path))
            }
            #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("notes.txt").path))
        }
    }

    @Test func idsCannotEscapeTheFolder() throws {
        try withLibrary { library, dir in
            let outside = dir.deletingLastPathComponent().appendingPathComponent("escape-\(UUID().uuidString).json")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(#"{"id":"x"}"#.utf8).write(to: outside)
            defer { try? FileManager.default.removeItem(at: outside) }
            let outsideStem = outside.deletingPathExtension().lastPathComponent

            for bad in ["", "..", "../\(outsideStem)", "a/b", "a\\b", "/etc/passwd", "not-a-uuid", "\(UUID().uuidString)/..",
                        "\(UUID().uuidString).json", " \(UUID().uuidString)", "\(UUID().uuidString)\n"] {
                #expect(!ScriptLibrary.isValidID(bad), "\(bad.debugDescription) should be rejected")
                #expect(throws: ScriptLibraryError.self) { try library.save(script(id: bad)) }
                #expect(library.load(id: bad) == nil)
                library.delete(id: bad)
            }
            #expect(FileManager.default.fileExists(atPath: outside.path))   // delete(id:) never reached outside the folder
            #expect(ScriptLibrary.isValidID(UUID().uuidString))
            #expect(ScriptLibrary.isValidID(UUID().uuidString.lowercased()))
            #expect(library.list().isEmpty)
        }
    }

    // MARK: Tolerant decoding

    @Test func minimalAndNewerFilesStillOpen() throws {
        try withLibrary { library, dir in
            let id = UUID().uuidString
            let json = #"""
            {"id":"\#(id)","title":"From a newer build","schemaVersion":9,"futureThing":{"a":[1,2]},
             "lastOpened":"2026-12-01T10:00:00Z"}
            """#
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(json.utf8).write(to: dir.appendingPathComponent("\(id).json"))

            let loaded = try #require(library.load(id: id))
            #expect(loaded.title == "From a newer build")
            #expect(loaded.raw == "")
            #expect(loaded.sourcePath == nil)
            #expect(loaded.sourceModified == nil)
            #expect(loaded.useRaw == false)
            #expect(loaded.position == 0)
            #expect(loaded.pinned == false)
            #expect(loaded.lastOpened == Date(timeIntervalSince1970: 1_796_119_200))
            #expect(library.list().count == 1)
        }
    }

    @Test func datesAreWrittenAsIso8601AndOddValuesFallBackToDefaults() throws {
        let stored = script(sourceModified: Date(timeIntervalSince1970: 1_800_000_000.5), lastOpened: Date(timeIntervalSince1970: 1_800_000_000))
        let text = String(decoding: try JSONEncoder().encode(stored), as: UTF8.self)
        #expect(text.contains("2027-01-15T08:00:00.500Z"))
        #expect(text.contains("2027-01-15T08:00:00.000Z"))

        let id = UUID().uuidString
        let odd = #"{"id":"\#(id)","position":"far","useRaw":3,"sourceModified":"yesterday"}"#
        let loaded = try JSONDecoder().decode(StoredScript.self, from: Data(odd.utf8))
        #expect(loaded.position == 0)
        #expect(loaded.pinned == false)   // a missing key is still unpinned and unsourced
        #expect(loaded.useRaw == false)
        #expect(loaded.sourceModified == nil)
        #expect(loaded.sourcePath == nil)

        // A pinned or sourcePath key that is present but unreadable is treated as protected (pinned), never as unpinned.
        for bad in [#""pinned":"yes""#, #""pinned":{"v":2}"#, #""sourcePath":7"#, #""sourcePath":{"p":"/x"}"#] {
            let protected = try JSONDecoder().decode(StoredScript.self, from: Data(#"{"id":"\#(id)",\#(bad)}"#.utf8))
            #expect(protected.pinned, "\(bad) should decode as protected")
        }
        // null counts as missing.
        let nulls = try JSONDecoder().decode(StoredScript.self, from: Data(#"{"id":"\#(id)","pinned":null,"sourcePath":null}"#.utf8))
        #expect(!nulls.pinned && nulls.sourcePath == nil)

        let negative = try JSONDecoder().decode(StoredScript.self, from: Data(#"{"id":"\#(id)","position":-4}"#.utf8))
        #expect(negative.position == 0)
    }

    // MARK: Recents

    @Test func recentsPrunedAfter30DaysUnlessPinnedOrSourced() throws {
        try withLibrary { library, _ in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let day: TimeInterval = 86_400
            let stale = script(title: "stale", lastOpened: now - 31 * day)
            let pinned = script(title: "pinned", pinned: true, lastOpened: now - 90 * day)
            let sourced = script(title: "sourced", sourcePath: "/tmp/talk.md", lastOpened: now - 90 * day)
            let fresh = script(title: "fresh", lastOpened: now - 29 * day)
            let boundary = script(title: "boundary", lastOpened: now - 30 * day)
            for s in [stale, pinned, sourced, fresh, boundary] { try library.save(s) }

            library.pruneRecents(now: now)
            #expect(Set(library.list().map(\.title)) == ["pinned", "sourced", "fresh", "boundary"])
            #expect(library.load(id: stale.id) == nil)

            library.pruneRecents(now: now + 2 * day)   // boundary is now 32 days old, fresh is 31
            #expect(Set(library.list().map(\.title)) == ["pinned", "sourced"])
        }
    }

    @Test func pruneNeverDeletesAFileWhosePinnedOrSourceKeyWasUnreadable() throws {
        try withLibrary { library, dir in
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let wrongTyped = [#""pinned":{"v":2}"#, #""pinned":"yes""#, #""sourcePath":7"#, #""sourcePath":["/x"]"#]
            var ids: [String] = []
            for field in wrongTyped {
                let id = UUID().uuidString
                ids.append(id)
                let json = #"{"id":"\#(id)","raw":"keep me",\#(field),"lastOpened":"2026-01-01T00:00:00Z"}"#
                try Data(json.utf8).write(to: dir.appendingPathComponent("\(id).json"))
            }
            // A genuinely old, unpinned, unsourced file (missing keys) is still pruned.
            let plain = UUID().uuidString
            try Data(#"{"id":"\#(plain)","lastOpened":"2026-01-01T00:00:00Z"}"#.utf8).write(to: dir.appendingPathComponent("\(plain).json"))

            library.pruneRecents(now: now)
            for id in ids { #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(id).json").path)) }
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(plain).json").path))

            // Loading and saving such a script keeps it protected.
            var reloaded = try #require(library.load(id: ids[0]))
            reloaded.title = "Renamed"
            try library.save(reloaded)
            library.pruneRecents(now: now + 400 * 86_400)
            #expect(library.load(id: ids[0])?.pinned == true)
        }
    }

    // MARK: Source link

    @Test func needsReloadOnlyWhenFileIsNewer() {
        let saved = Date(timeIntervalSince1970: 1_800_000_000)
        let sourced = script(sourcePath: "/tmp/talk.md", sourceModified: saved)
        #expect(ScriptLibrary.needsReload(sourced, fileModified: saved.addingTimeInterval(1)))
        #expect(!ScriptLibrary.needsReload(sourced, fileModified: saved))
        #expect(!ScriptLibrary.needsReload(sourced, fileModified: saved.addingTimeInterval(0.0004)))   // below the stored precision
        #expect(ScriptLibrary.needsReload(sourced, fileModified: saved.addingTimeInterval(-60)))   // restored from backup: older mtime
        #expect(ScriptLibrary.needsReload(sourced, fileModified: saved.addingTimeInterval(-0.01)))
        #expect(!ScriptLibrary.needsReload(sourced, fileModified: saved.addingTimeInterval(-0.0004)))
        #expect(!ScriptLibrary.needsReload(sourced, fileModified: nil))   // file is gone: keep the stored copy

        let pasted = script(sourcePath: nil, sourceModified: saved)
        #expect(!ScriptLibrary.needsReload(pasted, fileModified: saved.addingTimeInterval(100)))

        let unknownBaseline = script(sourcePath: "/tmp/talk.md", sourceModified: nil)
        #expect(ScriptLibrary.needsReload(unknownBaseline, fileModified: saved))
        #expect(!ScriptLibrary.needsReload(unknownBaseline, fileModified: nil))
    }

    // MARK: Position carry

    @Test func positionCarriedByMatchingText() {
        let old = words("alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa")
        let inserted = words("an entirely new paragraph has landed above where we were reading from before")
        let new = Array(old.prefix(4)) + inserted + Array(old.dropFirst(4))

        // Reading at "golf" (index 6); the new copy has it inserted.count words later.
        let carried = PositionCarry.position(afterReloading: old, new: new, oldPosition: 6)
        #expect(carried == Double(6 + inserted.count))
        #expect(new[Int(carried)] == "golf")

        // The fraction through a word survives.
        #expect(PositionCarry.position(afterReloading: old, new: new, oldPosition: 6.4) == Double(6 + inserted.count) + 0.4)

        // Removing text above works the same way.
        let trimmed = Array(old.dropFirst(3))
        #expect(PositionCarry.position(afterReloading: old, new: trimmed, oldPosition: 8) == 5)

        // Case and punctuation do not matter.
        let reworded = words("ALPHA, bravo! Charlie; delta... echo foxtrot (golf) hotel india juliet kilo lima mike november oscar papa")
        #expect(PositionCarry.position(afterReloading: old, new: reworded, oldPosition: 6) == 6)
    }

    @Test func positionCarryPicksTheNearestOfRepeatedRuns() {
        let phrase = words("this phrase is repeated verbatim")
        let filler = (0..<40).map { "w\($0)" }
        let old = phrase + filler + phrase + filler
        let new = ["intro"] + old
        // Reading in the second copy of the phrase.
        let at = phrase.count + filler.count + 1
        #expect(PositionCarry.position(afterReloading: old, new: new, oldPosition: Double(at)) == Double(at + 1))
    }

    @Test func positionCarryFallsBackToFraction() {
        let old = (0..<100).map { "old\($0)" }
        let new = (0..<200).map { "fresh\($0)" }   // nothing in common
        #expect(PositionCarry.position(afterReloading: old, new: new, oldPosition: 25) == 50)
        #expect(PositionCarry.position(afterReloading: old, new: new, oldPosition: 0) == 0)
        #expect(PositionCarry.position(afterReloading: old, new: new, oldPosition: 100) == 200)
        #expect(PositionCarry.position(afterReloading: old, new: new, oldPosition: 250) == 200)   // clamped
        #expect(PositionCarry.position(afterReloading: old, new: new, oldPosition: -3) == 0)
        #expect(PositionCarry.position(afterReloading: old, new: new, oldPosition: .nan) == 0)
    }

    @Test func positionCarryHandlesEmptyAndShortScripts() {
        #expect(PositionCarry.position(afterReloading: [], new: words("a b c"), oldPosition: 5) == 0)
        #expect(PositionCarry.position(afterReloading: words("a b c"), new: [], oldPosition: 2) == 0)
        // Fewer than five words on either side: the same fraction of the script.
        let carried = PositionCarry.position(afterReloading: words("a b c d"), new: words("a b c d e f g h"), oldPosition: 2)
        #expect(carried == 4)
        // Exactly the same script keeps the place.
        let same = words("one two three four five six seven eight nine ten")
        #expect(PositionCarry.position(afterReloading: same, new: same, oldPosition: 9.5) == 9.5)
    }

    @Test func positionCarryIsFastOnLongScripts() {
        // Worst case for a naive scan: almost every word is the same, so first-word matches are everywhere.
        let old = (0..<10_000).map { $0 % 7 == 0 ? "unique\($0)" : "the" }
        let new = ["added"] + old
        let start = Date()
        var carried = 0.0
        for _ in 0..<20 { carried = PositionCarry.position(afterReloading: old, new: new, oldPosition: 7_000) }
        let elapsed = Date().timeIntervalSince(start)
        #expect(carried == 7_001)
        #expect(elapsed < 2.0, "20 carries over 10,000 words took \(elapsed)s")

        // No match at all still returns quickly.
        let strangers = (0..<10_000).map { "stranger\($0)" }
        let t0 = Date()
        let fraction = PositionCarry.position(afterReloading: old, new: strangers, oldPosition: 5_000)
        #expect(fraction == 5_000)
        #expect(Date().timeIntervalSince(t0) < 1.0)
    }
}
