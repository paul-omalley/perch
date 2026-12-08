import Foundation
@testable import RemapperCore
import Testing

// Pure parts of the windows area (docs/cli-api-v2.md section 9): display ids and refs, window ids, targeting and its ambiguity rules, the action
// descriptors, layout geometry, and the routes against a fake desktop. No test moves a real window.

private func fixtureHost() -> FakeWindowsHost {
    FakeWindowsHost(fixture: Conformance.fixture("windows", patch: nil)["windows"] ?? [:])
}

private func rig(_ patch: JSONValue? = nil) -> (TestRig, FakeWindowsHost) {
    let fx = Conformance.fixture("windows", patch: patch)
    let windows = FakeWindowsHost(fixture: fx["windows"] ?? [:])
    let host = FakeHost()
    host.permissionMap = fx["permissions"]?.asObject?.compactMapValues { $0.asString.flatMap { PermissionState(rawValue: $0) } } ?? host.permissionMap
    return (TestRig(host: host, windowsHost: windows), windows)
}

@Suite("windows area: ids and refs")
struct WindowsIdTests {
    @Test func macDisplayIdsAreTheLowerCaseUuid() {
        #expect(DisplayIds.mac(uuid: "37D8832A-2D66-02CA-B9F7-8F30A301B230") == "37d8832a-2d66-02ca-b9f7-8f30a301b230")
        #expect(DisplayIds.mac(uuid: " 37D8832A-2D66-02CA-B9F7-8F30A301B230\n") == "37d8832a-2d66-02ca-b9f7-8f30a301b230")
    }

    @Test func aDisplayWithNoUuidGetsAnIdFromItsMakeModelAndSerial() {
        #expect(DisplayIds.macFallback(vendor: 0x10ac, model: 0xd0b8, serial: 0x1234abcd, index: 0) == "m-10acd0b81234abcd")
        // No serial: the index keeps two identical monitors apart.
        #expect(DisplayIds.macFallback(vendor: 0x10ac, model: 0xd0b8, serial: 0, index: 1) == "m-10acd0b800000000-1")
        #expect(DisplayIds.macFallback(vendor: 0x10ac, model: 0xd0b8, serial: 0, index: 2) != DisplayIds.macFallback(vendor: 0x10ac, model: 0xd0b8, serial: 0, index: 1))
    }

    @Test func windowIdsAcceptTheWAndTheBareNumber() {
        #expect(WindowIds.normalise("w4182") == "w4182")
        #expect(WindowIds.normalise("W4182") == "w4182")
        #expect(WindowIds.normalise(" 4182 ") == "w4182")
        #expect(WindowIds.normalise("w") == nil)
        #expect(WindowIds.normalise("Safari") == nil)
        #expect(WindowIds.normalise("w12a") == nil)
        #expect(WindowIds.normalise("") == nil)
    }

    @Test func displaysAreNumberedLeftToRightThenTopToBottom() {
        let a = DisplayRecord(id: "a", name: "A", main: false, frame: WRect(x: 1000, y: 0, w: 800, h: 600))
        let b = DisplayRecord(id: "b", name: "B", main: true, frame: WRect(x: 0, y: 0, w: 1000, h: 700))
        let c = DisplayRecord(id: "c", name: "C", main: false, frame: WRect(x: 0, y: 700, w: 1000, h: 500))
        let numbered = DisplayCatalog.number([a, b, c])
        #expect(numbered.map(\.id) == ["b", "c", "a"])
        #expect(numbered.map(\.index) == [1, 2, 3])
    }

    @Test func aWindowBelongsToTheDisplayHoldingMostOfIt() {
        let displays = DisplayCatalog.number(fixtureHost().displayList)
        #expect(DisplayCatalog.holding(WRect(x: 1400, y: 100, w: 400, h: 300), in: displays)?.index == 2)       // 112 points on display 1, 288 on display 2
        #expect(DisplayCatalog.holding(WRect(x: 1400, y: 100, w: 200, h: 300), in: displays)?.index == 1)
        #expect(DisplayCatalog.holding(WRect(x: 9000, y: 9000, w: 100, h: 100), in: displays)?.index == 2)     // off every display: the nearest
    }

    @Test func displayRefsFollowTheOneLookupRule() throws {
        let displays = DisplayCatalog.number(fixtureHost().displayList)
        func index(_ ref: String, _ options: RefOptions = RefOptions()) -> Int? { if case .success(let (d, _)) = DisplayCatalog.resolve(ref, in: displays, options: options) { return d.index }; return nil }
        #expect(index("main") == 1 && index("PRIMARY") == 1)
        #expect(index("2") == 2 && index("3") == nil && index("0") == nil)
        #expect(index("dell u2720q") == 2 && index("Dell") == 2)
        #expect(index("Retina") == nil && index("Retina", RefOptions(fuzzy: true)) == 1)
        #expect(index("5A1F0C9E-7B3D-4E21-8C64-2F9D1B0A7E55") == 2)
        #expect(index("") == nil && index("   ") == nil)
        // A name beats a number: a monitor called "2".
        let odd = DisplayCatalog.number([DisplayRecord(id: "x", name: "2", main: true, frame: WRect(x: 0, y: 0, w: 10, h: 10)), DisplayRecord(id: "y", name: "Other", main: false, frame: WRect(x: 10, y: 0, w: 10, h: 10))])
        if case .success(let (d, how)) = DisplayCatalog.resolve("2", in: odd) { #expect(d.id == "x" && how == .name) } else { Issue.record("expected the display called 2") }
        // Two identical monitors: ambiguous by name, fine by id.
        let twins = DisplayCatalog.number([DisplayRecord(id: "t1", name: "Twin", main: true, frame: WRect(x: 0, y: 0, w: 10, h: 10)), DisplayRecord(id: "t2", name: "Twin", main: false, frame: WRect(x: 10, y: 0, w: 10, h: 10))])
        if case .failure(let f) = DisplayCatalog.resolve("Twin", in: twins) { #expect(f.code == .ambiguous) } else { Issue.record("expected ambiguous") }
        if case .success(let (d, _)) = DisplayCatalog.resolve("t2", in: twins) { #expect(d.index == 2) } else { Issue.record("expected t2") }
    }
}

@Suite("windows area: targeting")
struct WindowsTargetingTests {
    let host = fixtureHost()
    var displays: [NumberedDisplay] { DisplayCatalog.number(host.displayList) }

    func resolve(_ t: TargetSpec, front: String? = "w101", options: RefOptions = RefOptions()) -> Result<ResolvedWindow, Failure> {
        WindowTargeting.resolve(t, windows: host.windowList, displays: displays, frontId: front, options: options)
    }
    func id(_ t: TargetSpec, front: String? = "w101") -> String? { if case .success(let r) = resolve(t, front: front) { return r.window.id }; return nil }
    func code(_ t: TargetSpec, front: String? = "w101") -> ApiErrorCode? { if case .failure(let f) = resolve(t, front: front) { return f.code }; return nil }

    @Test func noTargetIsTheFrontWindow() throws {
        let r = try resolve(TargetSpec()).get()
        #expect(r.window.id == "w101" && r.matched == "front")
        #expect(code(TargetSpec(), front: nil) == .notFound)
        #expect(code(TargetSpec(), front: "w999") == .notFound)
    }

    @Test func aWindowIdBeatsEverythingElse() throws {
        let r = try resolve(TargetSpec(window: "w103", app: "Safari", display: "1")).get()
        #expect(r.window.id == "w103" && r.matched == "window")
        #expect(id(TargetSpec(window: "103")) == "w103")
        // An id can name a window that is not an ordinary one.
        #expect(id(TargetSpec(window: "w106")) == "w106")
        #expect(code(TargetSpec(window: "w999")) == .notFound)
    }

    @Test func windowTextThatIsNotAnIdIsATitle() throws {
        let r = try resolve(TargetSpec(window: "zsh")).get()
        #expect(r.window.id == "w103" && r.matched == "title")
        #expect(code(TargetSpec(window: "no such title")) == .notFound)
        #expect(code(TargetSpec(window: "e")) == .ambiguous)         // Perch, Docs - Reference, Untitled? (several contain an e)
    }

    @Test func anAppGivesItsFrontOrdinaryWindow() throws {
        #expect(id(TargetSpec(app: "Safari")) == "w101")
        #expect(id(TargetSpec(app: "com.apple.terminal")) == "w103")        // a bundle id, any case
        #expect(id(TargetSpec(app: "Not")) == "w104")                       // a unique prefix
        #expect(code(TargetSpec(app: "Te")) == .ambiguous)                  // Terminal, TextEdit
        #expect(code(TargetSpec(app: "Nope")) == .notFound)
        #expect(id(TargetSpec(app: "Mail")) == "w105")                      // only a minimised window: still found
        // The panel is not an ordinary window, so it is never picked by app.
        #expect(id(TargetSpec(app: "Safari")) != "w106")
    }

    @Test func aTitleNarrowsAnApp() throws {
        let r = try resolve(TargetSpec(app: "Safari", title: "DOCS")).get()
        #expect(r.window.id == "w102" && r.matched == "app-title")
        #expect(code(TargetSpec(app: "Safari", title: "e")) == .ambiguous)  // two Safari windows contain an e
        #expect(code(TargetSpec(app: "Safari", title: "zzz")) == .notFound)
        // Only app-and-title is ambiguous: an app alone is always its front window.
        #expect(id(TargetSpec(app: "Safari")) == "w101")
    }

    @Test func aDisplayGivesItsFrontWindowAndNarrowsAnApp() throws {
        let r = try resolve(TargetSpec(display: "2")).get()
        #expect(r.window.id == "w103" && r.matched == "display-front")
        #expect(id(TargetSpec(display: "1")) == "w101")
        #expect(id(TargetSpec(app: "Terminal", display: "DELL")) == "w103")
        #expect(code(TargetSpec(app: "Safari", display: "2")) == .notFound)
        #expect(code(TargetSpec(display: "9")) == .notFound)
        #expect(code(TargetSpec(display: "")) == .invalidArgument)
    }

    @Test func fuzzyAndExactChangeHowAnAppIsFound() {
        #expect(code(TargetSpec(app: "fari")) == .notFound)
        if case .success(let r) = resolve(TargetSpec(app: "fari"), options: RefOptions(fuzzy: true)) { #expect(r.window.id == "w101") } else { Issue.record("fuzzy should find Safari") }
        if case .failure(let f) = resolve(TargetSpec(app: "Saf"), options: RefOptions(exact: true)) { #expect(f.code == .notFound) } else { Issue.record("exact stops after the whole name") }
    }

    @Test func ambiguityListsCandidatesWithIdsAndNames() throws {
        guard case .failure(let f) = resolve(TargetSpec(app: "Safari", title: "e")) else { Issue.record("expected ambiguous"); return }
        let candidates = try #require(f.details?["candidates"]?.asArray)
        #expect(candidates.compactMap { $0["id"]?.asString } == ["w101", "w102"])
        #expect(candidates[0]["name"]?.asString == "Safari: Perch")
    }

    @Test func aTargetIsParsedFromTheBodyAndTheQueryAndTheBodyWins() throws {
        let both = try TargetSpec.parse(body: ["target": ["app": "Notes"]], query: ["app": "Safari", "display": "2"]).get()
        #expect(both == TargetSpec(app: "Notes", display: "2"))
        #expect(try TargetSpec.parse(body: [:], query: [:]).get().isEmpty)
        #expect(try TargetSpec.parse(body: .null, query: ["window": "w1"]).get() == TargetSpec(window: "w1"))
        if case .failure(let f) = TargetSpec.parse(body: ["target": ["colour": "red"]], query: [:]) { #expect(f.details?["member"]?.asString == "target.colour") } else { Issue.record("unknown member") }
        if case .failure(let f) = TargetSpec.parse(body: ["target": ["app": "  "]], query: [:]) { #expect(f.details?["reason"]?.asString == "empty-ref") } else { Issue.record("empty") }
        if case .failure = TargetSpec.parse(body: ["target": "Safari"], query: [:]) {} else { Issue.record("a string target") }
        if case .failure = TargetSpec.parse(body: [:], query: ["app": ""]) {} else { Issue.record("an empty query value") }
        // A number is fine where a ref is expected.
        #expect(try TargetSpec.parse(body: ["target": ["display": 2]], query: [:]).get().display == "2")
    }
}

@Suite("windows area: actions and layouts")
struct WindowsActionTests {
    let all = ActionTable.all()

    @Test func theDescriptorsCoverTheWholeCatalogue() {
        #expect(all.map(\.id) == ActionCatalog.entries.map(\.id))
        #expect(all.count == 155)
        #expect(Set(all.map(\.id)).count == all.count)
    }

    @Test func windowsLacksTheEightTheContractNamesAndTheActionsRing() {
        let missing = Set(all.filter { !$0.windowsAvailable }.map(\.id))
        #expect(missing == ["appExpose", "nextWindow", "previousWindow", "hideApp", "hideOthers", "toggleDock", "lookUp", "screenshotTimer", "ring",
                            "teleprompterToggle", "teleprompterPlayPause", "teleprompterFaster", "teleprompterSlower", "teleprompterBack", "teleprompterForward",
                            "teleprompterPrevSection", "teleprompterNextSection"])
        #expect(all.allSatisfy { $0.macAvailable })
        #expect(all.filter { !$0.windowsAvailable }.allSatisfy { $0.windowsReason?.isEmpty == false })
    }

    @Test func twelveEntriesCannotRunOnTheirOwnAndEachSaysWhy() {
        let stuck = all.filter { !$0.runnable }
        #expect(stuck.map(\.id) == ["highlighter", "slowPointer", "scrollMode", "gesture", "press", "ring", "haptic", "shortcut", "launch", "shell", "text", "macro"])
        #expect(Set(stuck.prefix(7).compactMap(\.notRunnableReason)) == ["needs-held-button"])
        #expect(Set(stuck.dropFirst(7).prefix(4).compactMap(\.notRunnableReason)) == ["needs-parameter"])
        #expect(stuck.last?.notRunnableReason == "use-macro-run")
        #expect(stuck.allSatisfy { !$0.parameters.isEmpty })
        #expect(all.filter(\.runnable).allSatisfy { $0.parameters.isEmpty && $0.notRunnableReason == nil })
    }

    @Test func theTargetableActionsAreTheLayoutsPlusMinimiseAndPin() {
        let targetable = Set(all.filter(\.targetable).map(\.id))
        #expect(targetable == Set(ActionTable.layoutByAction.keys).union(["minimise", "toggleAlwaysOnTop"]))
        #expect(targetable.count == 30)
        // A targetable action is always one the catalogue can run.
        #expect(all.filter { $0.targetable }.allSatisfy { $0.runnable })
        #expect(Set(ActionTable.layoutByAction.keys).isSubset(of: Set(all.map(\.id))))
    }

    @Test func everyReadableAliasIsARealRowThatRunsThatAction() throws {
        let table = CliTable.standard
        for (id, cli) in ActionTable.cli {
            #expect(all.contains { $0.id == id }, "\(id) is not in the catalogue")
            let words = cli.split(separator: " ").map(String.init)
            let command = try #require(table.command(at: Array(words.dropFirst(0))), "\(cli) is not a command")
            if let route = command.request?.route, route.hasPrefix("/v2/actions/") { #expect(route == "/v2/actions/\(id)/run", "\(cli) runs \(route)") }
            else { #expect(["window pin"].contains(cli), "\(cli) has no action route") }
        }
        // Every action row in the window group points at a catalogue id, and is targetable.
        for c in table.commands where c.path.first == "window" {
            guard let route = c.request?.route, route.hasPrefix("/v2/actions/") else { continue }
            let id = String(route.dropFirst("/v2/actions/".count).dropLast("/run".count))
            let info = try #require(all.first { $0.id == id }, "\(c.name) runs unknown action \(id)")
            #expect(info.targetable && info.cli == c.name, "\(c.name) vs \(info.cli ?? "no alias")")
        }
    }

    @Test func layoutNamesAcceptTheWordsTheIdsAndTheKebabForm() {
        #expect(LayoutNames.normalise("leftHalf") == "leftHalf")
        #expect(LayoutNames.normalise("LEFT-HALF") == "leftHalf")
        #expect(LayoutNames.normalise("snapLeft") == "leftHalf")
        #expect(LayoutNames.normalise("centreWindow") == "centre")
        #expect(LayoutNames.normalise("first-two-thirds") == "firstTwoThirds")
        #expect(LayoutNames.normalise("restore-window") == "restoreWindow")
        #expect(LayoutNames.normalise("upside-down") == nil)
        // Every layout the shortcuts have is named, and has an action.
        #expect(Set(LayoutNames.all) == Set(WindowLayout.allCases.map(\.rawValue)))
        for name in LayoutNames.all { #expect(LayoutNames.action(for: name) != nil, "\(name) has no action") }
        #expect(LayoutNames.kebab("firstTwoThirds") == "first-two-thirds")
    }

    @Test func layoutRectanglesOnADisplay() throws {
        let area = WRect(x: 1512, y: 0, w: 2560, h: 1415)
        func r(_ name: String, _ cur: WRect = WRect(x: 1700, y: 100, w: 800, h: 600)) -> WRect? { LayoutMath.target(name, in: area, current: cur) }
        #expect(r("leftHalf") == WRect(x: 1512, y: 0, w: 1280, h: 1415))
        #expect(r("rightHalf") == WRect(x: 2792, y: 0, w: 1280, h: 1415))
        #expect(r("topLeft") == WRect(x: 1512, y: 0, w: 1280, h: 707.5))
        #expect(r("bottomRight") == WRect(x: 2792, y: 707.5, w: 1280, h: 707.5))
        #expect(r("centreHalf") == WRect(x: 2152, y: 0, w: 1280, h: 1415))
        #expect(r("maximise") == area)
        #expect(r("centre") == WRect(x: 2392, y: 407.5, w: 800, h: 600))
        #expect(r("almostMaximise") == WRect(x: 1512 + 64, y: 35.375, w: 2432, h: 1344.25))
        #expect(r("maximiseHeight") == WRect(x: 1700, y: 0, w: 800, h: 1415))
        #expect(r("moveRight") == WRect(x: 1828, y: 100, w: 800, h: 600))
        // The thirds meet with no gap and no overlap, whatever the width.
        let odd = WRect(x: 0, y: 0, w: 1001, h: 500)
        let first = try #require(LayoutMath.target("firstTwoThirds", in: odd, current: odd)), last = try #require(LayoutMath.target("lastThird", in: odd, current: odd))
        #expect(abs((first.x + first.w) - last.x) < 0.000001 && abs(last.x + last.w - 1001) < 0.000001)
        #expect(LayoutMath.target("nextDisplay", in: area, current: area) == nil && LayoutMath.target("restoreWindow", in: area, current: area) == nil)
    }

    @Test func aWindowMovedToAnotherDisplayKeepsItsPlaceAndShapeAndStaysInside() {
        let from = WRect(x: 0, y: 25, w: 1512, h: 957), to = WRect(x: 1512, y: 0, w: 2560, h: 1415)
        let moved = LayoutMath.moved(WRect(x: 756, y: 25, w: 756, h: 957), from: from, to: to)
        #expect(moved.x == 1512 + 1280 && moved.y == 0)
        #expect(abs(moved.w - 1280) < 0.0001 && abs(moved.h - 1415) < 0.0001)
        // Too big for the new display: shrunk to fit.
        let big = LayoutMath.moved(WRect(x: 0, y: 25, w: 1512, h: 957), from: WRect(x: 0, y: 25, w: 1512, h: 957), to: WRect(x: 1512, y: 0, w: 800, h: 600))
        #expect(big == WRect(x: 1512, y: 0, w: 800, h: 600))
    }

    @Test func rectanglesRoundToTwoDecimalsInJSON() {
        let r = WRect(x: 1.0 / 3, y: 2.0 / 3, w: 1.005, h: 100)
        #expect(r.json["x"]?.asDouble == 0.33 && r.json["y"]?.asDouble == 0.67 && r.json["h"]?.asDouble == 100)
        #expect(WRect.parse("1, 2, 3, 4") == WRect(x: 1, y: 2, w: 3, h: 4))
        #expect(WRect.parse("1,2,3") == nil && WRect.parse("a,b,c,d") == nil)
        #expect(WRect.parse(["x": 1, "y": 2, "width": 3, "height": 4]) == WRect(x: 1, y: 2, w: 3, h: 4))
    }
}

@Suite("windows area: routes against a fake desktop")
struct WindowsRouteTests {
    @Test func withoutAHostTheModuleIsAStubThatSaysSo() throws {
        let stub = WindowsModule.descriptor()
        #expect(stub.routes.isEmpty)
        let caps = stub.capabilities(TestRig().services)
        #expect(caps.area.available == false)
        #expect(caps.features["windowTargeting"]?.available == false)
    }

    @Test func aPausedPerchRefusesToRunAnAction() throws {
        let (rig, _) = rig()
        rig.host.state.paused = true
        let r = rig.request("POST", "/v2/actions/snapLeft/run", body: [:])
        #expect(r.status == 409 && r.json?["error"]?["code"]?.asString == "busy" && r.json?["error"]?["message"]?.asString == "Perch is paused.")
        let check = rig.request("POST", "/v2/actions/copy/check", body: [:])
        #expect(check.json?["data"]?["canRun"]?.asBool == false && check.json?["data"]?["reasons"]?.asArray?.first?["code"]?.asString == "paused")
    }

    @Test func aRunMovesTheFakeWindowAndNothingElse() throws {
        let (rig, desk) = rig()
        let r = rig.request("POST", "/v2/actions/snapLeft/run", body: ["target": ["app": "Terminal"]])
        #expect(r.status == 200)
        #expect(desk.calls == ["layout:leftHalf:w103"])
        #expect(desk.windowList.first { $0.id == "w103" }?.frame == WRect(x: 1512, y: 0, w: 1280, h: 1415))
        #expect(desk.windowList.first { $0.id == "w101" }?.frame == WRect(x: 0, y: 25, w: 900, h: 700))
    }

    @Test func aDryRunAsksTheHostForNothing() {
        let (rig, desk) = rig()
        for path in ["/v2/actions/snapLeft/run?dryRun=true", "/v2/windows/w101/place?dryRun=true"] {
            let r = rig.request("POST", path, body: path.contains("place") ? ["layout": "leftHalf"] : [:])
            #expect(r.status == 200)
        }
        #expect(desk.calls.isEmpty)
    }

    @Test func theDisplayChangedEventCarriesDisplaysAndNoTitles() throws {
        let data = WindowsModule.displayChangedData(fixtureHost().displayList.reversed())
        #expect(data["count"]?.asInt == 2)
        let list = try #require(data["displays"]?.asArray)
        #expect(list.compactMap { $0["index"]?.asInt } == [1, 2])
        #expect(list[0]["id"]?.asString == "37d8832a-2d66-02ca-b9f7-8f30a301b230" && list[0]["windows"] == nil)
        #expect(!data.jsonText.contains("title") && !data.jsonText.contains("Perch"))
    }

    @Test func thePinnedListFollowsTheHost() {
        let (rig, desk) = rig()
        _ = rig.request("POST", "/v2/windows/w102/pin", body: [:])
        #expect(desk.pinned == ["w104", "w102"])
        let list = rig.request("GET", "/v2/windows:pinned")
        #expect(list.json?["data"]?["items"]?.asArray?.compactMap { $0["id"]?.asString } == ["w104", "w102"])
    }

    @Test func titlesAreLeftOutWhenThePlatformCannotReadThem() {
        let (rig, desk) = rig()
        desk.titlesAvailable = false
        let r = rig.request("GET", "/v2/windows")
        #expect(r.json?["data"]?["items"]?.asArray?.allSatisfy { $0["title"]?.asString == "" } == true)
        #expect(r.json?["meta"]?["warnings"]?.asArray?.first?.asString?.contains("Screen Recording") == true)
    }
}
