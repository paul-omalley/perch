import Foundation
@testable import RemapperCore
import Testing

/// The teleprompter's automation: the tiers, the link rule, argument checks, the button actions, the state feature and the Home tile (docs/teleprompter.md).
@Suite("Teleprompter automation")
struct TeleprompterAutomationTests {
    static let safe = ["teleprompter.show", "teleprompter.hide", "teleprompter.toggle", "teleprompter.play", "teleprompter.pause",
                       "teleprompter.toggle-play", "teleprompter.speed", "teleprompter.jump", "teleprompter.open"]

    private func problem(_ command: String, _ args: [String: JSONValue] = [:]) -> String? {
        Automation.problem(with: AutomationInvocation(command: command, args: args))
    }

    @Test func theNineCommandsAreSafeAndLoadIsGuarded() {
        for id in Self.safe { #expect(Automation.safety(of: id) == .safe, "\(id)") }
        #expect(Automation.safety(of: "teleprompter.load") == .guarded)
        #expect(Automation.commands.filter { $0.id.hasPrefix("teleprompter.") }.count == 10)
        #expect(Automation.info("teleprompter.speed")?.args == ["wpm"])
        #expect(Automation.info("teleprompter.jump")?.args == ["sentences", "sections"])
        #expect(Automation.info("teleprompter.open")?.args == ["name", "id"])
        #expect(Automation.info("teleprompter.load")?.args == ["file", "text", "title"])
    }

    @Test func aLinkMayOpenAScriptButLoadOnlyWhenLinksMayRunAnything() throws {
        let open = try #require(Automation.fromURL(URL(string: "perch://teleprompter/open?name=Keynote%20talk")!))
        #expect(open == AutomationInvocation(command: "teleprompter.open", args: ["name": .string("Keynote talk")]))
        #expect(Automation.linkMayRun(open, allowAny: false))
        let load = try #require(Automation.fromURL(URL(string: "perch://teleprompter/load?file=/Users/me/Notes/talk.md")!))
        #expect(load.command == "teleprompter.load")
        #expect(!Automation.linkMayRun(load, allowAny: false))
        #expect(Automation.linkMayRun(load, allowAny: true))
        #expect(Automation.linkMayRun(AutomationInvocation(command: "teleprompter.toggle-play"), allowAny: false))
    }

    @Test func theWordsOfTheToolBecomeTheCommands() {
        #expect(Automation.fromArguments(["teleprompter", "toggle-play"])?.command == "teleprompter.toggle-play")
        #expect(Automation.fromArguments(["teleprompter", "speed", "--wpm", "180"]) == AutomationInvocation(command: "teleprompter.speed", args: ["wpm": .number(180)]))
        #expect(Automation.fromArguments(["teleprompter", "jump", "--sentences", "-2"])?.args["sentences"] == .number(-2))
    }

    @Test func speedIsHeldToItsRange() {
        func wpm(_ v: JSONValue) -> Int? { TeleprompterAutomation.wpm(AutomationInvocation(command: "teleprompter.speed", args: ["wpm": v])) }
        #expect(wpm(.number(180)) == 180)
        #expect(wpm(.number(500)) == 300)
        #expect(wpm(.number(10)) == 60)
        #expect(wpm(.number(151)) == 151, "steps of one are allowed")
        #expect(wpm(.string("200")) == 200)
        #expect(wpm(.string("fast")) == nil)
        #expect(problem("teleprompter.speed", ["wpm": .number(500)]) == nil, "out of range is clamped, not refused")
        #expect(problem("teleprompter.speed") != nil)
        #expect(problem("teleprompter.speed", ["wpm": .string("fast")]) != nil)
        #expect(problem("teleprompter.speed", ["wpm": .number(.infinity)]) != nil)
    }

    @Test func jumpTakesExactlyOneOfSentencesOrSections() {
        func jump(_ args: [String: JSONValue]) -> TeleprompterAutomation.Jump? { TeleprompterAutomation.jump(AutomationInvocation(command: "teleprompter.jump", args: args)) }
        #expect(jump(["sentences": .number(-2)]) == .sentences(-2))
        #expect(jump(["sections": .number(1)]) == .sections(1))
        #expect(jump(["sentences": .number(1_000_000)]) == .sentences(TeleprompterAutomation.jumpLimit))
        #expect(jump(["sections": .number(-1_000_000)]) == .sections(-TeleprompterAutomation.jumpLimit))
        #expect(jump(["sentences": .number(1), "sections": .number(1)]) == nil)
        #expect(jump([:]) == nil)
        #expect(problem("teleprompter.jump", ["sentences": .number(-1)]) == nil)
        #expect(problem("teleprompter.jump", ["sections": .string("2")]) == nil)
        #expect(problem("teleprompter.jump") != nil)
        #expect(problem("teleprompter.jump", ["sentences": .number(1), "sections": .number(1)]) != nil)
        #expect(problem("teleprompter.jump", ["sentences": .number(1.5)]) != nil, "a whole number")
        #expect(problem("teleprompter.jump", ["sentences": .string("back")]) != nil)
    }

    @Test func openNeedsANameOrAnId() {
        #expect(problem("teleprompter.open") != nil)
        #expect(problem("teleprompter.open", ["name": .string("  ")]) != nil)
        #expect(problem("teleprompter.open", ["name": .string("Keynote talk")]) == nil)
        #expect(problem("teleprompter.open", ["id": .string("3F2A")]) == nil)
    }

    @Test func loadTakesAFullPathOrText() {
        #expect(problem("teleprompter.load") != nil)
        #expect(problem("teleprompter.load", ["file": .string("/Users/me/talk.md")]) == nil)
        #expect(problem("teleprompter.load", ["file": .string("~/talk.md")]) == nil)
        #expect(problem("teleprompter.load", ["file": .string("talk.md")]) != nil, "a relative path would be read from the app's folder")
        #expect(problem("teleprompter.load", ["text": .string("Good morning, everyone.")]) == nil)
        #expect(problem("teleprompter.load", ["text": .string("  \n")]) != nil)
        #expect(problem("teleprompter.load", ["text": .string("Hello"), "file": .string("/a.md")]) != nil)
        #expect(problem("teleprompter.load", ["text": .string("Hello"), "title": .string(String(repeating: "t", count: 201))]) != nil)
        #expect(TeleprompterAutomation.filePath(AutomationInvocation(command: "teleprompter.load", args: ["file": .string("~/talk.md")]))
                == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("talk.md").path)
    }

    @Test func textIsCappedAtOneMegabyteOfUTF8() {
        let limit = TeleprompterAutomation.textLimitBytes
        #expect(limit == 1_000_000)
        #expect(problem("teleprompter.load", ["text": .string(String(repeating: "a", count: limit))]) == nil)
        let tooLong = problem("teleprompter.load", ["text": .string(String(repeating: "a", count: limit + 1))])
        #expect(tooLong == "That text is too long to load (the limit is 1 MB). Save it to a file and use --file instead.")
        // Bytes, not characters: "\u{00E9}" is two bytes, so 500,000 of them fit and one more does not.
        #expect(problem("teleprompter.load", ["text": .string(String(repeating: "\u{00E9}", count: limit / 2))]) == nil)
        #expect(problem("teleprompter.load", ["text": .string(String(repeating: "\u{00E9}", count: limit / 2) + "a")]) != nil)
        // Every path checks it: the strict /v2 check, links and Shortcuts all go through `problem(with:)`.
        let big = String(repeating: "b", count: limit + 1)
        if case .success = Automation.strictInvocation(command: "teleprompter.load", args: ["text": .string(big)]) { Issue.record("/v2 accepted it") }
        if case .refused(let why) = Automation.shortcutDecision(for: AutomationInvocation(command: "teleprompter.load", args: ["text": .string(big)]),
                                                                 automationEnabled: true, linksMayRunAnything: true) {
            #expect(!why.contains("bbbb"))
        } else { Issue.record("a shortcut was not refused") }
    }

    @Test func theProblemsNeverRepeatTheScriptText() {
        let secret = "Our numbers for the quarter are"
        for p in [problem("teleprompter.load", ["text": .string(secret), "file": .string("/a.md")]),
                  problem("teleprompter.load", ["text": .string(secret), "title": .string(String(repeating: "t", count: 300))])] {
            #expect(p != nil && !(p ?? "").contains(secret))
        }
    }

    @Test func onlyOpenAndLoadingAFileWorkInTheBackground() {
        #expect(TeleprompterAutomation.runsInBackground(AutomationInvocation(command: "teleprompter.open", args: ["name": .string("a")])))
        #expect(TeleprompterAutomation.runsInBackground(AutomationInvocation(command: "teleprompter.load", args: ["file": .string("/a.md")])))
        #expect(!TeleprompterAutomation.runsInBackground(AutomationInvocation(command: "teleprompter.load", args: ["text": .string("a")])))
        #expect(!TeleprompterAutomation.runsInBackground(AutomationInvocation(command: "teleprompter.play")))
    }

    @Test func aScriptIsFoundByIdOrByName() throws {
        let a = StoredScript(title: "Keynote talk", raw: "x"), b = StoredScript(title: "Keynote talk (long)", raw: "y"), c = StoredScript(title: "Team update", raw: "z")
        let list = [a, b, c]
        #expect(try TeleprompterAutomation.match(list, name: nil, id: c.id).get().id == c.id)
        #expect(try TeleprompterAutomation.match(list, name: "keynote TALK", id: nil).get().id == a.id, "an exact name wins over a longer one")
        #expect(try TeleprompterAutomation.match(list, name: "team", id: nil).get().id == c.id, "a part of one name")
        switch TeleprompterAutomation.match(list, name: "Keynote", id: nil) {
        case .failure(let e): #expect(e.kind == .ambiguous && !e.message.contains("Keynote talk"))
        case .success: Issue.record("two scripts start with Keynote")
        }
        switch TeleprompterAutomation.match(list, name: "Budget", id: nil) {
        case .failure(let e): #expect(e.kind == .notFound && !e.message.contains("Team update") && !e.message.contains("Keynote"))
        case .success: Issue.record("no script is called Budget")
        }
        switch TeleprompterAutomation.match(list, name: nil, id: "nope") {
        case .failure(let e): #expect(e.kind == .notFound)
        case .success: Issue.record("no script has that id")
        }
    }

    @Test func theStateFeatureHasItsShape() {
        let on = TeleprompterAutomation.stateFeature(showing: true, running: true, mode: .pace, script: "Keynote talk")
        #expect(on == ["showing": true, "running": true, "mode": "pace", "script": "Keynote talk"])
        let off = TeleprompterAutomation.stateFeature(showing: false, running: false, mode: .manual, script: nil)
        #expect(off == ["showing": false, "running": false, "mode": "manual"])
    }

    @Test func theEightButtonActionsAreSystemActions() {
        let ids = ["teleprompterToggle", "teleprompterPlayPause", "teleprompterFaster", "teleprompterSlower", "teleprompterBack", "teleprompterForward",
                   "teleprompterPrevSection", "teleprompterNextSection"]
        for id in ids {
            let entry = ActionCatalog.entry(id)
            #expect(entry?.category == .tools, "\(id)")
            #expect(entry?.spec == ActionSpec(.system, systemAction: id), "\(id)")
            #expect(!(entry?.title.contains("\u{2014}") ?? true), "\(id)")
        }
        // Right after the Zoom entries, in that order.
        let all = ActionCatalog.entries.map(\.id)
        let start = all.firstIndex(of: "teleprompterToggle")
        #expect(start.map { Array(all[$0..<min($0 + ids.count, all.count)]) } == ids)
        #expect(start.map { all[$0 - 1] } == "breakTimer")
    }

    /// Windows holds its Home catalogue to the Mac's id for id and has no list of Mac-only tiles, so there is no Teleprompter tile until Windows
    /// has a teleprompter (docs/teleprompter.md).
    @Test func homeHasNoTeleprompterTileYet() {
        #expect(!HomeCatalog.actions.contains { $0.id == "teleprompter" || $0.command.hasPrefix("teleprompter.") })
    }

    @Test func searchFindsThePageAndItsSettingsButDoesNotRunCommandsThatNeedArguments() {
        #expect(SearchCatalog.all.contains { $0.id == "page:teleprompter" && $0.destination == .page("teleprompter") })
        #expect(SearchCatalog.settings.filter { $0.destination == .page("teleprompter") }.count >= 5)
        let runnable = SearchCatalog.runnableCommands().map(\.id)
        #expect(runnable.contains("teleprompter.toggle-play"))
        for id in ["teleprompter.speed", "teleprompter.jump", "teleprompter.open", "teleprompter.load"] { #expect(!runnable.contains(id), "\(id)") }
    }

    @Test func aParagraphStepStopsAtEachSpokenBlock() {
        let blocks: [ScriptBlock] = [.heading(level: 1, text: "Intro"), .spoken(text: "One two. Three."), .direction(text: "pause"), .spoken(text: "Four five six.")]
        #expect(ScriptNavigation.paragraphStarts(blocks) == [0, 3])
        #expect(ScriptNavigation.sentenceStarts(blocks) == [0, 2, 3])
    }
}
