import Foundation
import Testing
@testable import RemapperCore

@Suite struct SearchTests {
    private let workspaces = [Workspace(id: "w1", name: "Coding"), Workspace(id: "w2", name: "Video call")]
    private var index: [SearchEntry] { SearchCatalog.all + SearchCatalog.commandEntries() + SearchCatalog.workspaceEntries(workspaces) }

    private func titles(_ query: String, limit: Int = 8, recents: [String] = []) -> [String] {
        SearchEngine.search(query, in: index, recents: recents, limit: limit).map(\.entry.title)
    }

    // MARK: Words

    @Test func normalisingFoldsCaseAccentsAndPunctuation() {
        #expect(SearchText.normalise("Wheel & Scrolling") == "wheel scrolling")
        #expect(SearchText.normalise("  Caf\u{00E9}   Au  Lait ") == "cafe au lait")
        #expect(SearchText.normalise("It\u{2019}s Perch's") == "its perchs")
        #expect(SearchText.normalise("perch://links") == "perch links")
    }

    @Test func editDistanceCountsASwapAsOne() {
        #expect(SearchText.editDistance("pointer", "pointer") == 0)
        #expect(SearchText.editDistance("pointer", "piontre") == 2)
        #expect(SearchText.editDistance("awake", "awkae") == 1)
        #expect(SearchText.editDistance("", "abc") == 3)
    }

    // MARK: The catalogue itself

    @Test func idsAreUniqueAndEverySettingHasAnAnchor() {
        let ids = index.map(\.id)
        #expect(Set(ids).count == ids.count)
        for s in SearchCatalog.settings { #expect(s.anchor != nil, "\(s.id) has no anchor") }
        // A row that only shows while its switch is on sends you to the switch.
        #expect(SearchCatalog.settings.first { $0.id == "setting:find.size" }?.anchor == "find.toggle")
        #expect(SearchCatalog.settings.first { $0.id == "setting:ring.size" }?.anchor == "ring.size")
        #expect(SearchCatalog.settings.count >= 60)
        #expect(SearchCatalog.pages.count >= 20)
    }

    @Test func noEmDashesAndNoEmptyWords() {
        for e in index {
            for text in [e.title] + e.keywords + e.breadcrumb { #expect(!text.contains("\u{2014}"), "\(e.id) has an em dash") }
            #expect(!e.title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    @Test func spotlightIsCalledFindMyPointerInTheUI() {
        for e in SearchCatalog.commandEntries() where e.id.hasPrefix("command:spotlight") { #expect(e.title.contains("Find my pointer")) }
        #expect(SearchCatalog.settings.first { $0.anchor == "find.toggle" }?.title == "Find my pointer")
        #expect(titles("spotlight").contains { $0.contains("Find my pointer") })      // the old name still finds it
    }

    @Test func commandsAreTheHarmlessOnesWithoutTheScriptingPair() {
        let ids = SearchCatalog.commandEntries().map(\.id)
        #expect(ids.contains("command:keep-awake.toggle"))
        #expect(!ids.contains("command:setting.set") && !ids.contains("command:action.run") && !ids.contains("command:workspace.run"))
        for e in SearchCatalog.commandEntries() { if case .command = e.destination {} else { Issue.record("not a command: \(e.id)") } }
    }

    @Test func workspacesGetRunAndOpenEntries() {
        let entries = SearchCatalog.workspaceEntries(workspaces)
        #expect(entries.count == 4)
        #expect(entries.first?.title == "Run Coding")
        if case .command("workspace.run", let args)? = entries.first?.destination { #expect(args["id"] == "w1") } else { Issue.record("wrong destination") }
        #expect(SearchCatalog.workspaceEntries([]).isEmpty)
    }

    @Test func automationKeysFindTheirSettings() {
        #expect(SearchEngine.search("focus-dim.strength", in: index).first?.entry.anchor == "dim.strength")
        #expect(SearchEngine.search("scroll.direction", in: index).first?.entry.anchor == "wheel.direction")
    }

    // MARK: The pages carry the anchors

    /// Every anchor the catalogue names is attached to a row somewhere in the app's source, so renaming or removing a row cannot quietly break a result.
    @Test func everyAnchorIsAttachedToARow() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent("Sources/TrackballRemapper")
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { Issue.record("no source folder"); return }
        var source = ""
        for case let url as URL in files where url.pathExtension == "swift" { source += (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        for anchor in Set(SearchCatalog.settings.compactMap(\.anchor)) {
            let attached = source.contains("searchAnchor(\"\(anchor)\")") || source.contains("anchor: \"\(anchor)\"")
            #expect(attached, "no row carries the anchor \(anchor)")
        }
    }

    @Test func everyPageNamedInTheCatalogueCanBeOpened() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let router = try String(contentsOf: root.appendingPathComponent("Sources/TrackballRemapper/Settings/SearchIndex.swift"), encoding: .utf8)
        for e in SearchCatalog.all {
            if case .page(let name) = e.destination { #expect(router.contains("case \"\(name)\":"), "the router cannot open \(name)") }
            if case .hub(let name) = e.destination { #expect(["presenting", "shared", "devices"].contains(name)) }
        }
    }

    // MARK: Matching

    @Test func dpiFindsPointerSpeedAndCPI() {
        let found = titles("dpi", limit: 6)
        #expect(found.contains("Pointer Speed"))
        #expect(found.contains("Pointer resolution (DPI or CPI)"))
        #expect(found.contains("Slow pointer speed"))
    }

    @Test func zoomFindsZoomAndDrawAndTheMagnifier() {
        let found = titles("zoom", limit: 10)
        #expect(found.contains("Zoom and Draw"))
        #expect(found.contains("Magnifier effect") || found.contains("Magnifier zoom level"))
        #expect(found.contains("Cursor ring magnifier"))
    }

    @Test func wrapFindsCursorWrapFirst() {
        #expect(titles("wrap").first == "Cursor Wrap")
    }

    @Test func everyWordMustMatch() {
        let both = titles("keep awake schedules")
        #expect(both.first == "Keep Awake schedules")
        #expect(titles("zzzz qqqq").isEmpty)
        #expect(titles("keep banana").isEmpty)
    }

    @Test func exactTitleBeatsAKeyword() {
        #expect(titles("mirror").first == "Mirror")
        #expect(titles("macros").first == "Macros")
        #expect(titles("typing test").first == "Typing Test")
    }

    @Test func typosAndStartsOfWordsStillFind() {
        #expect(titles("keep awak").first == "Keep Awake")
        #expect(titles("pointr speed").contains("Pointer Speed"))
        #expect(titles("scrol").contains("Wheel & Scrolling"))
        #expect(titles("mirorr").contains("Mirror"))
    }

    @Test func letterShortcutsFindWhenTheWordsAreShort() {
        #expect(titles("ptr spd").contains("Pointer Speed"))
    }

    @Test func accentsAndCaseDoNotMatter() {
        #expect(titles("MIRROR") == titles("mirror"))
        #expect(titles("  Keep   Awake ") == titles("keep awake"))
    }

    @Test func synonymsReachWhatPeopleMeanToFind() {
        #expect(titles("webcam").contains("Mirror"))
        #expect(titles("sleep").contains("Keep Awake"))
        #expect(titles("dark mode").contains("Appearance: light or dark"))
        #expect(titles("lost cursor").contains("Find my pointer"))
        #expect(titles("vibration").contains("Haptic feedback"))
        #expect(titles("stream deck").contains("Automation"))
        #expect(titles("startup").contains("Open Perch at login"))
    }

    @Test func aSynonymCountsLessThanTheWordItself() {
        // "mirror" typed exactly outranks "webcam", which only reaches the Mirror through a synonym or keyword.
        let direct = SearchEngine.search("mirror", in: index).first { $0.entry.title == "Mirror" }!.score
        let viaSynonym = SearchEngine.search("selfie", in: index).first { $0.entry.title == "Mirror" }!.score
        #expect(direct > viaSynonym)
    }

    @Test func aPageRanksAboveItsSettingsForItsOwnName() {
        let r = SearchEngine.search("keystrokes", in: index, limit: 5)
        #expect(r.first?.entry.title == "Keystrokes")
        #expect(r.first?.entry.kind == .page)
    }

    @Test func breadcrumbWordsFindTheThingsInsideAPlace() {
        let found = titles("presenting mirror", limit: 12)
        #expect(found.contains("Show the Mirror"))
        #expect(!found.contains("Wheel direction"))
    }

    @Test func limitIsRespected() {
        #expect(SearchEngine.search("a", in: index, limit: 5).count <= 5)
        #expect(SearchEngine.search("pointer", in: index, limit: 3).count == 3)
        #expect(SearchEngine.search("pointer", in: index, limit: 0).isEmpty)
    }

    @Test func aSingleLetterIsHeldBackFromSubstringNoise() {
        // One letter only matches the start of a word, so it does not match half the list.
        let found = SearchEngine.search("w", in: index, limit: 100)
        #expect(found.count < index.count / 2)
    }

    // MARK: Empty query and recents

    @Test func anEmptyQueryShowsRecentsThenPages() {
        let r = SearchEngine.search("", in: index, recents: ["setting:ring.size", "page:mirror"], limit: 6)
        #expect(r.map(\.entry.id).prefix(2) == ["setting:ring.size", "page:mirror"])
        #expect(r.dropFirst(2).allSatisfy { $0.entry.kind == .page })
        let none = SearchEngine.search("   ", in: index, recents: [], limit: 4)
        #expect(none.count == 4 && none.allSatisfy { $0.entry.kind == .page })
    }

    @Test func aRecentChoiceRisesButOnlyAmongMatches() {
        let plain = titles("size", limit: 20)
        let boosted = titles("size", limit: 20, recents: ["setting:keys.size"])
        #expect(boosted.firstIndex(of: "Key cap size")! <= plain.firstIndex(of: "Key cap size")!)
        #expect(!titles("mirror", recents: ["setting:keys.size"]).contains("Key cap size"))
    }

    @Test func recentsKeepNewestFirstWithoutRepeatsAndStaySmall() {
        var r = SearchRecents()
        for i in 0..<12 { r.record("a\(i)") }
        #expect(r.ids.count == SearchRecents.limit)
        #expect(r.ids.first == "a11")
        r.record("a5")
        #expect(r.ids.first == "a5" && r.ids.filter { $0 == "a5" }.count == 1)
        r.remove("a5")
        #expect(!r.ids.contains("a5"))
    }

    @Test func recentsRoundTripThroughTextAndDropGhosts() {
        let r = SearchRecents(ids: ["page:mirror", "workspace:gone", "page:mirror", "setting:ring.size"])
        #expect(r.ids == ["page:mirror", "workspace:gone", "setting:ring.size"])
        #expect(SearchRecents(encoded: r.encoded) == r)
        #expect(SearchRecents(encoded: nil).ids.isEmpty)
        #expect(r.existing(in: index) == ["page:mirror", "setting:ring.size"])
    }

    // MARK: Highlights

    @Test func highlightsMarkWhereTheWordsAre() {
        #expect(SearchEngine.highlights(for: "keep", in: "Keep Awake schedules") == [0..<4])
        #expect(SearchEngine.highlights(for: "awake keep", in: "Keep Awake") == [0..<4, 5..<10])
        #expect(SearchEngine.highlights(for: "kee", in: "Keep Awake") == [0..<3])
        #expect(SearchEngine.highlights(for: "caf\u{00E9}", in: "Cafe time") == [0..<4])
        #expect(SearchEngine.highlights(for: "zzz", in: "Keep Awake").isEmpty)
    }
}
