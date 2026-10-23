import Testing
import Foundation
import CoreGraphics
@testable import RemapperCore

@Suite struct WorkspaceTests {
    // A laptop screen and a bigger one to its right, as the accessibility API sees them (top left origin, usable area below the menu bar).
    let laptop = DisplayInfo(name: "Built-in Retina Display", index: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), usable: CGRect(x: 0, y: 25, width: 1440, height: 800), isMain: true)
    let studio = DisplayInfo(name: "Studio Display", index: 1, frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440), usable: CGRect(x: 1440, y: 25, width: 2560, height: 1415))

    private func item(_ name: String = "Safari", bundle: String? = "com.apple.Safari", display: WorkspaceDisplayRef? = WorkspaceDisplayRef(index: 0, name: "Built-in Retina Display"),
                      frame: WorkspaceFrame? = WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1), launch: Bool = true) -> WorkspaceItem {
        WorkspaceItem(appName: name, mac: bundle.map { WorkspaceMacApp(bundleID: $0) }, display: display, frame: frame, launchIfClosed: launch)
    }

    // MARK: Model and JSON

    @Test func theDocumentedJSONReads() throws {
        let json = #"""
        { "id": "uuid", "name": "Morning setup",
          "items": [ { "appName": "Safari", "mac": {"bundleID": "com.apple.Safari"}, "windows": {"exe": "C:\\Program Files\\Edge\\msedge.exe"},
            "titleContains": null, "display": {"index": 0, "name": "Built-in Retina Display"}, "frame": {"x": 0.0, "y": 0.0, "w": 0.5, "h": 1.0},
            "launchIfClosed": true, "launchTimeoutSeconds": 15, "minimised": false } ],
          "createdAt": "2026-10-24T09:00:00Z" }
        """#
        let w = try JSONDecoder().decode(Workspace.self, from: Data(json.utf8))
        #expect(w.id == "uuid" && w.name == "Morning setup" && w.createdAt == "2026-10-24T09:00:00Z")
        #expect(w.items.count == 1 && w.items[0].mac?.bundleID == "com.apple.Safari" && w.items[0].titleContains == nil)
        #expect(w.items[0].windowsExe == "C:\\Program Files\\Edge\\msedge.exe")
        #expect(w.items[0].frame == WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1) && w.items[0].display?.name == "Built-in Retina Display")
    }

    @Test func roundTripKeepsWhatItDoesNotKnow() throws {
        let json = #"{"id":"a","name":"X","createdAt":"t","colour":"red","items":[{"appName":"Foo","windows":{"exe":"foo.exe","args":["-x"]},"launchIfClosed":false,"hotkey":42}]}"#
        let w = try JSONDecoder().decode(Workspace.self, from: Data(json.utf8))
        #expect(w.extras["colour"] == .string("red") && w.items[0].extras["hotkey"] == .number(42))
        let again = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(w))
        #expect(again == w)
        // The Windows entry is passed on whole.
        #expect(again.items[0].windows == .object(["exe": .string("foo.exe"), "args": .array([.string("-x")])]))
        // A whole config round trip too.
        var config = AppConfig.default; config.workspaces = [w]
        #expect(try ConfigStore.decode(ConfigStore.encode(config)).workspaces == [w])
    }

    @Test func oddJSONIsTolerated() throws {
        let w = try JSONDecoder().decode(Workspace.self, from: Data(#"{"items":[5,{"appName":"Ok","frame":{"x":"bad","w":2},"launchTimeoutSeconds":9999}, "text"]}"#.utf8))
        #expect(w.name == "Workspace" && !w.id.isEmpty && w.items.count == 1)
        #expect(w.items[0].appName == "Ok" && w.items[0].launchTimeoutSeconds == 120 && w.items[0].launchIfClosed)
        #expect(w.items[0].frame?.x == 0 && w.items[0].frame?.w == 2)
        let empty = try JSONDecoder().decode(Workspace.self, from: Data("{}".utf8))
        #expect(empty.items.isEmpty)
        let blankTitle = try JSONDecoder().decode(WorkspaceItem.self, from: Data(#"{"appName":"A","titleContains":"  "}"#.utf8))
        #expect(blankTitle.titleContains == nil)
    }

    @Test func aBadWorkspaceListKeepsTheConfigLoading() throws {
        let data = try ConfigStore.encode(AppConfig.default)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["workspaces"] = "nonsense"
        #expect(try ConfigStore.decode(JSONSerialization.data(withJSONObject: object)).workspaces.isEmpty)
    }

    @Test func framesInWords() {
        #expect(WorkspaceFrame(x: 0, y: 0, w: 1, h: 1).words == "Fills the display")
        #expect(WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1).words == "Left half" && WorkspaceFrame(x: 0.5, y: 0, w: 0.5, h: 1).words == "Right half")
        #expect(WorkspaceFrame(x: 0, y: 0, w: 1, h: 0.5).words == "Top half" && WorkspaceFrame(x: 0, y: 0.5, w: 1, h: 0.5).words == "Bottom half")
        #expect(WorkspaceFrame(x: 0.5, y: 0.5, w: 0.5, h: 0.5).words == "Bottom right" && WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 0.5).words == "Top left")
        #expect(WorkspaceFrame(x: 0.1, y: 0.2, w: 0.3, h: 0.4).words == "30% wide, 40% tall, at 10%, 20%")
    }

    @Test func summaryLine() {
        #expect(Workspace(name: "A").summary == "No apps yet")
        #expect(Workspace(name: "A", items: [item()]).summary == "1 app")
        #expect(Workspace(name: "A", items: [item(), item("Mail", bundle: "com.apple.mail", display: WorkspaceDisplayRef(index: 1, name: "Studio Display"))]).summary == "2 apps on 2 displays")
    }

    @Test func syncItemRoundTrip() {
        var config = AppConfig.default
        config.workspaces = [Workspace(name: "One", items: [item()]), Workspace(name: "Two")]
        let items = SyncItems.items(config: config, registry: [:], keyboards: [:])
        #expect(items["global/workspaces"] != nil && SyncItems.globalKeys.contains("global/workspaces"))
        var other = AppConfig.default
        SyncItems.apply(items, to: &other)
        #expect(other.workspaces == config.workspaces)
        // A sync that arrives with an empty list empties it (the other Mac deleted them all).
        var emptied = AppConfig.default; emptied.workspaces = []
        SyncItems.apply(SyncItems.items(config: emptied, registry: [:], keyboards: [:]), to: &other)
        #expect(other.workspaces.isEmpty)
        #expect(SyncItems.title("global/workspaces", deviceName: { $0 }) == "Workspaces")
    }

    // MARK: Layout

    @Test func fractionsBecomePointsOnTheNamedDisplay() {
        let p = WorkspaceLayout.resolve(item: item(display: WorkspaceDisplayRef(index: 1, name: "Studio Display"), frame: WorkspaceFrame(x: 0.5, y: 0, w: 0.5, h: 0.5)), displays: [laptop, studio])
        #expect(p?.display.name == "Studio Display" && p?.usedFallback == false)
        #expect(p?.rect == CGRect(x: 1440 + 1280, y: 25, width: 1280, height: 708))     // 1415 / 2 = 707.5, rounded outwards
    }

    @Test func nameBeatsIndex() {
        // The item says display 0 but names the studio display: the name wins.
        let p = WorkspaceLayout.resolve(item: item(display: WorkspaceDisplayRef(index: 0, name: "Studio Display")), displays: [laptop, studio])
        #expect(p?.display.name == "Studio Display")
    }

    @Test func aMissingDisplayFallsBackByIndexThenMain() {
        let byIndex = WorkspaceLayout.resolve(item: item(display: WorkspaceDisplayRef(index: 1, name: "Gone Display")), displays: [laptop, studio])
        #expect(byIndex?.display.name == "Studio Display" && byIndex?.usedFallback == true)
        let toMain = WorkspaceLayout.resolve(item: item(display: WorkspaceDisplayRef(index: 5, name: "Gone Display")), displays: [laptop, studio])
        #expect(toMain?.display.name == "Built-in Retina Display" && toMain?.usedFallback == true)
        // One display only: everything lands on it.
        let one = WorkspaceLayout.resolve(item: item(display: WorkspaceDisplayRef(index: 1, name: "Studio Display")), displays: [laptop])
        #expect(one?.display.name == "Built-in Retina Display")
        // No display named at all is not a fallback.
        #expect(WorkspaceLayout.resolve(item: item(display: nil), displays: [laptop, studio])?.usedFallback == false)
    }

    @Test func twoDisplaysWithTheSameNameAreToldApartByPosition() {
        let a = DisplayInfo(name: "DELL", index: 0, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), isMain: true)
        let b = DisplayInfo(name: "DELL", index: 1, frame: CGRect(x: 1000, y: 0, width: 1000, height: 800))
        #expect(WorkspaceLayout.resolve(item: item(display: WorkspaceDisplayRef(index: 1, name: "DELL")), displays: [a, b])?.display.index == 1)
        #expect(WorkspaceLayout.resolve(item: item(display: WorkspaceDisplayRef(index: 7, name: "dell")), displays: [a, b])?.display.index == 0)
    }

    @Test func framesAreClampedInsideTheDisplay() {
        let p = WorkspaceLayout.resolve(item: item(frame: WorkspaceFrame(x: 0.9, y: -1, w: 0.6, h: 5)), displays: [laptop])
        #expect(p?.rect == CGRect(x: 576, y: 25, width: 864, height: 800))
        let tiny = WorkspaceLayout.resolve(item: item(frame: WorkspaceFrame(x: 0, y: 0, w: 0, h: 0)), displays: [laptop])
        #expect(tiny!.rect.width >= 72 && tiny!.rect.height >= 40)
        #expect(WorkspaceLayout.resolve(item: item(frame: nil), displays: [laptop]) == nil)
        #expect(WorkspaceLayout.resolve(item: item(), displays: []) == nil)
    }

    @Test func aWorkspaceSurvivesADifferentResolution() {
        let it = item(frame: WorkspaceFrame(x: 0.5, y: 0, w: 0.5, h: 1))
        let small = DisplayInfo(name: "Built-in Retina Display", index: 0, frame: CGRect(x: 0, y: 0, width: 1280, height: 800), usable: CGRect(x: 0, y: 25, width: 1280, height: 700), isMain: true)
        #expect(WorkspaceLayout.resolve(item: it, displays: [small])?.rect == CGRect(x: 640, y: 25, width: 640, height: 700))
    }

    @Test func capturingAWindowGivesItsDisplayAndFractions() {
        let r = WorkspaceLayout.capture(CGRect(x: 1440 + 256, y: 25 + 141.5, width: 1280, height: 707.5), displays: [laptop, studio])
        #expect(r?.display == WorkspaceDisplayRef(index: 1, name: "Studio Display"))
        #expect(r?.frame == WorkspaceFrame(x: 0.1, y: 0.1, w: 0.5, h: 0.5))
        // Mostly on the laptop.
        #expect(WorkspaceLayout.displayHolding(CGRect(x: 1000, y: 100, width: 600, height: 400), in: [laptop, studio])?.index == 0)
        // Nowhere: the nearest.
        #expect(WorkspaceLayout.displayHolding(CGRect(x: 9000, y: 100, width: 100, height: 100), in: [laptop, studio])?.index == 1)
        #expect(WorkspaceLayout.capture(CGRect(x: 0, y: 0, width: 10, height: 10), displays: []) == nil)
    }

    @Test func captureThenResolveGivesTheSameRectangle() {
        let original = CGRect(x: 120, y: 80, width: 700, height: 500)
        let c = WorkspaceLayout.capture(original, displays: [laptop, studio])!
        let back = WorkspaceLayout.resolve(item: WorkspaceItem(appName: "A", display: c.display, frame: c.frame), displays: [laptop, studio])
        #expect(abs(back!.rect.minX - original.minX) <= 1 && abs(back!.rect.width - original.width) <= 1 && abs(back!.rect.height - original.height) <= 1)
    }

    // MARK: Plan

    private let safari = RunningAppInfo(bundleID: "com.apple.Safari", name: "Safari", pid: 10)

    @Test func planSaysWhichToLaunchMoveAndSkip() {
        let ws = Workspace(name: "W", items: [
            item("Safari"),
            item("Mail", bundle: "com.apple.mail"),
            item("Notes", bundle: "com.apple.Notes", launch: false),
            item("Foo", bundle: nil),
        ])
        let plan = WorkspacePlan.make(workspace: ws, running: [safari])
        #expect(plan.map(\.action) == [.move, .launch, .skip("Notes is not open"), .skip("Foo has no Mac app")])
        #expect(plan[0].app == safari && plan[1].app == nil)
        #expect(plan.map(\.itemIndex) == [0, 1, 2, 3])
    }

    @Test func bundleIdsMatchWithoutCareForCase() {
        let ws = Workspace(name: "W", items: [item("Safari", bundle: "COM.APPLE.SAFARI")])
        #expect(WorkspacePlan.make(workspace: ws, running: [safari]).first?.action == .move)
        #expect(WorkspacePlan.make(workspace: Workspace(name: "E"), running: [safari]).isEmpty)
        #expect(WorkspacePlan.make(workspace: Workspace(name: "W", items: [item("X", bundle: "")]), running: []).first?.action == .skip("X has no Mac app"))
    }

    @Test func titleMatching() {
        var it = item(); #expect(WorkspacePlan.titleMatches("Anything", item: it))
        it.titleContains = "inbox"
        #expect(WorkspacePlan.titleMatches("Inbox (3) - Mail", item: it) && !WorkspacePlan.titleMatches("Drafts", item: it))
    }

    @Test func summaries() {
        let o: [WorkspaceOutcome] = [.init(itemName: "A", kind: .launched), .init(itemName: "B", kind: .launched), .init(itemName: "C", kind: .launched), .init(itemName: "D", kind: .moved), .init(itemName: "E", kind: .moved),
                                     .init(itemName: "Foo", kind: .skipped, note: "Foo has no Mac app")]
        #expect(WorkspaceSummary.text(o) == "Launched 3, moved 2, skipped 1: Foo has no Mac app")
        #expect(WorkspaceSummary.text([.init(itemName: "A", kind: .moved)]) == "Moved 1")
        #expect(WorkspaceSummary.text([]) == "Nothing to do")
        let many: [WorkspaceOutcome] = (1...4).map { .init(itemName: "\($0)", kind: .skipped, note: "n\($0)") }
        #expect(WorkspaceSummary.text(many) == "Skipped 4: n1; n2 and 2 more")
        #expect(WorkspaceSummary.text([.init(itemName: "A", kind: .failed, note: "A opened but no window appeared")]) == "Could not place 1: A opened but no window appeared")
    }

    // MARK: Capture

    private func w(_ id: Int, _ app: String, title: String = "Window", pid: Int32 = 50, layer: Int = 0, frame: CGRect = CGRect(x: 100, y: 100, width: 700, height: 500)) -> OpenWindow {
        OpenWindow(id: id, pid: pid, appName: app, bundleID: "com.example.\(app)", title: title, layer: layer, frame: frame)
    }

    @Test func captureFilterRules() {
        var minimised = w(5, "Min"); minimised.isMinimised = true
        var hidden = w(6, "Hid"); hidden.isAppHidden = true
        var helper = w(7, "Helper"); helper.isRegularApp = false
        var faint = w(8, "Faint"); faint.alpha = 0
        var offscreen = w(9, "Off"); offscreen.isOnScreen = false
        var panel = w(10, "Panel"); panel.isStandard = false
        let list = [
            w(1, "Safari", title: "Home"), w(2, "Perch", title: "Perch", pid: 999), w(3, "Dock", title: "Dock"), w(4, "Menu", layer: 24),
            minimised, hidden, helper, faint, offscreen, panel,
            w(11, "Untitled", title: ""), w(12, "Tiny", frame: CGRect(x: 0, y: 0, width: 50, height: 50)), w(13, "Mail", title: "Inbox"),
        ]
        #expect(WorkspaceCapture.candidates(from: list, ownPID: 999).map(\.appName) == ["Safari", "Mail"])
        // Without Screen Recording there are no titles to ask for.
        #expect(WorkspaceCapture.candidates(from: list, ownPID: 999, requireTitle: false).map(\.appName) == ["Safari", "Untitled", "Mail"])
        // Perch is also found by its bundle id.
        #expect(WorkspaceCapture.candidates(from: [w(20, "Perch2", pid: 1)], ownPID: 999, ownBundleID: "com.example.Perch2").isEmpty)
    }

    @Test func capturedItemsCarryTheAppDisplayAndFraction() {
        let items = WorkspaceCapture.makeItems(from: [w(1, "Safari", frame: CGRect(x: 0, y: 25, width: 720, height: 800)), w(2, "Mail", frame: CGRect(x: 1440, y: 25, width: 1280, height: 1415))], displays: [laptop, studio])
        #expect(items.count == 2 && items[0].appName == "Safari" && items[0].mac?.bundleID == "com.example.Safari")
        #expect(items[0].display?.index == 0 && items[0].frame == WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1))
        #expect(items[1].display?.name == "Studio Display" && items[1].frame == WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1))
        #expect(items.allSatisfy { $0.launchIfClosed && $0.titleContains == nil })
    }

    @Test func severalWindowsOfOneAppEachGetATitle() {
        let items = WorkspaceCapture.makeItems(from: [w(1, "Safari", title: "News"), w(2, "Safari", title: "Docs"), w(3, "Mail", title: "Inbox")], displays: [laptop])
        #expect(items.map(\.titleContains) == ["News", "Docs", nil])
    }

    @Test func captureSheetNamesTheDisplayOnlyWithSeveral() {
        let win = w(1, "Safari", frame: CGRect(x: 1500, y: 100, width: 600, height: 400))
        #expect(WorkspaceCapture.displayName(for: win, displays: [laptop, studio]) == "Studio Display")
        #expect(WorkspaceCapture.displayName(for: win, displays: [laptop]) == "")
    }

    // MARK: Names and lookup

    @Test func namesAreUnique() {
        let existing = [Workspace(name: "Morning"), Workspace(name: "morning 2")]
        #expect(WorkspaceNames.unique("Morning", existing: existing) == "Morning 3")
        #expect(WorkspaceNames.unique("  Evening ", existing: existing) == "Evening")
        #expect(WorkspaceNames.unique("   ", existing: existing) == "Workspace")
        // Renaming a workspace to its own name keeps it.
        #expect(WorkspaceNames.unique("Morning", existing: existing, except: existing[0].id) == "Morning")
        #expect(WorkspaceNames.suggested(existing: []) == "Workspace 1")
        #expect(WorkspaceNames.suggested(existing: [Workspace(name: "Workspace 2")]) == "Workspace 3")
    }

    @Test func findByIdNameOrPart() throws {
        let list = [Workspace(id: "id-1", name: "Morning setup"), Workspace(id: "id-2", name: "Presenting"), Workspace(id: "id-3", name: "Presenting at home")]
        #expect(try WorkspaceNames.find("id-2", in: list).get().name == "Presenting")
        #expect(try WorkspaceNames.find("morning SETUP", in: list).get().id == "id-1")
        #expect(try WorkspaceNames.find("morn", in: list).get().id == "id-1")
        #expect(try WorkspaceNames.find("Presenting", in: list).get().id == "id-2")      // exact beats partial
        if case .failure(let e) = WorkspaceNames.find("pres", in: list) { #expect(e.message.contains("fits 2")) } else { Issue.record("should be ambiguous") }
        if case .failure(let e) = WorkspaceNames.find("nothing", in: list) { #expect(e.message.contains("no workspace")) } else { Issue.record("should not be found") }
        if case .failure = WorkspaceNames.find("  ", in: list) {} else { Issue.record("blank is no name") }
        let twins = [Workspace(id: "a", name: "Same"), Workspace(id: "b", name: "same")]
        if case .failure(let e) = WorkspaceNames.find("same", in: twins) { #expect(e.message.contains("id")) } else { Issue.record("twins are ambiguous") }
    }

    // MARK: Automation

    @Test func workspaceRunIsGuardedAndNeedsAnIdOrName() {
        #expect(Automation.safety(of: "workspace.run") == .guarded)
        #expect(Automation.problem(with: AutomationInvocation(command: "workspace.run")) == "workspace.run needs an id or a name.")
        #expect(Automation.problem(with: AutomationInvocation(command: "workspace.run", args: ["name": .string("Morning")])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "workspace.run", args: ["id": .string("abc")])) == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "workspace.run", args: ["name": .string("  ")])) != nil)
    }

    @Test func workspaceLinksFollowTheGuardedRule() {
        let link = Automation.fromURL(URL(string: "perch://workspace/run?name=Morning%20setup")!)
        #expect(link?.command == "workspace.run" && link?.string("name") == "Morning setup")
        #expect(!Automation.linkMayRun(link!, allowAny: false))
        #expect(Automation.linkMayRun(link!, allowAny: true))
    }

    @Test func workspaceOnTheCommandLine() {
        let a = Automation.fromArguments(["workspace", "run", "Morning", "setup"])
        #expect(a?.command == "workspace.run" && a?.string("name") == "Morning setup")
        let b = Automation.fromArguments(["workspace", "run", "--name", "Morning"])
        #expect(b?.command == "workspace.run" && b?.string("name") == "Morning")
        #expect(Automation.commands.contains { $0.id == "workspace.run" && $0.args == ["id", "name"] })
    }
}

@Suite struct PlacementCheckTests {
    let target = CGRect(x: 0, y: 0, width: 2293, height: 1440)

    @Test func aWindowWhereItWasToldToGoIsDone() {
        #expect(!PlacementCheck.needsAnotherTry(now: target, target: target))
        #expect(!PlacementCheck.needsAnotherTry(now: CGRect(x: 1, y: 2, width: 2292, height: 1439), target: target))
    }

    @Test func aHeightLeftAtTheOldDisplaysSizeTriesAgain() {
        #expect(PlacementCheck.needsAnotherTry(now: CGRect(x: 0, y: 0, width: 2293, height: 1055), target: target))
    }

    @Test func aWidthOrPositionThatMissedTriesAgain() {
        #expect(PlacementCheck.needsAnotherTry(now: CGRect(x: 0, y: 0, width: 1920, height: 1440), target: target))
        #expect(PlacementCheck.needsAnotherTry(now: CGRect(x: 1920, y: 0, width: 2293, height: 1440), target: target))
    }
}
