import Testing
import Foundation
import CoreGraphics
@testable import RemapperCore

@Suite struct WorkspaceEditTests {
    let laptop = DisplayInfo(name: "Built-in Retina Display", index: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), usable: CGRect(x: 0, y: 25, width: 1440, height: 800), isMain: true)
    let studio = DisplayInfo(name: "Studio Display", index: 1, frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440), usable: CGRect(x: 1440, y: 25, width: 2560, height: 1415))
    var displays: [DisplayInfo] { [laptop, studio] }

    private func window(_ id: Int, _ app: String, bundle: String?, title: String = "", frame: CGRect = CGRect(x: 100, y: 100, width: 700, height: 500)) -> OpenWindow {
        OpenWindow(id: id, pid: Int32(id), appName: app, bundleID: bundle, title: title.isEmpty ? app : title, frame: frame)
    }

    private func item(_ name: String, bundle: String?, title: String? = nil, frame: WorkspaceFrame? = WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1), launch: Bool = true, minimised: Bool = false, id: String? = nil) -> WorkspaceItem {
        WorkspaceItem(id: id ?? UUID().uuidString, appName: name, mac: bundle.map { WorkspaceMacApp(bundleID: $0) }, titleContains: title,
                      display: WorkspaceDisplayRef(index: 0, name: "Built-in Retina Display"), frame: frame, launchIfClosed: launch, minimised: minimised)
    }

    // MARK: Presets

    @Test func presetFractionsAreRightAndInsideTheDisplay() {
        #expect(WorkspacePreset.wholeDisplay.frame == WorkspaceFrame(x: 0, y: 0, w: 1, h: 1))
        #expect(WorkspacePreset.leftHalf.frame == WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1))
        #expect(WorkspacePreset.rightHalf.frame == WorkspaceFrame(x: 0.5, y: 0, w: 0.5, h: 1))
        #expect(WorkspacePreset.centreHalf.frame == WorkspaceFrame(x: 0.25, y: 0, w: 0.5, h: 1))
        #expect(WorkspacePreset.bottomRight.frame == WorkspaceFrame(x: 0.5, y: 0.5, w: 0.5, h: 0.5))
        #expect(WorkspacePreset.firstTwoThirds.frame == WorkspaceFrame(x: 0, y: 0, w: 0.6667, h: 1))
        #expect(WorkspacePreset.lastTwoThirds.frame == WorkspaceFrame(x: 0.3333, y: 0, w: 0.6667, h: 1))
        for p in WorkspacePreset.allCases {
            let f = p.frame
            #expect(f == f.clamped, "\(p) stays inside the display")
            #expect(f.x + f.w <= 1.0001 && f.y + f.h <= 1.0001)
        }
    }

    @Test func presetsTileTheDisplayWithoutGapsOrOverlap() {
        func covers(_ parts: [WorkspacePreset]) -> Bool {
            let area = parts.reduce(0.0) { $0 + $1.frame.w * $1.frame.h }
            return abs(area - 1) < 0.001
        }
        #expect(covers([.leftHalf, .rightHalf]))
        #expect(covers([.firstThird, .centreThird, .lastThird]))
        #expect(covers([.firstTwoThirds, .lastThird]))
        #expect(covers([.firstThird, .lastTwoThirds]))
        #expect(covers([.topLeft, .topRight, .bottomLeft, .bottomRight]))
        // The thirds sit edge to edge.
        #expect(abs(WorkspacePreset.firstThird.frame.w + WorkspacePreset.centreThird.frame.w + WorkspacePreset.lastThird.frame.w - 1) < 0.001)
        #expect(abs(WorkspacePreset.centreThird.frame.x - WorkspacePreset.firstThird.frame.w) < 0.001)
        #expect(abs(WorkspacePreset.lastThird.frame.x - (1 - WorkspacePreset.lastThird.frame.w)) < 0.001)
    }

    @Test func everyPresetIsInTheMenuOnceAndHasATitle() {
        let all = WorkspacePreset.groups.flatMap { $0 }
        #expect(Set(all) == Set(WorkspacePreset.allCases) && all.count == WorkspacePreset.allCases.count)
        #expect(WorkspacePreset.allCases.allSatisfy { !$0.title.isEmpty })
    }

    @Test func aFrameIsRecognisedAsAPreset() {
        #expect(WorkspacePreset.matching(WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1)) == .leftHalf)
        #expect(WorkspacePreset.matching(WorkspaceFrame(x: 0.5, y: 0, w: 0.5, h: 1)) == .rightHalf)
        #expect(WorkspacePreset.matching(WorkspaceFrame(x: 0.1, y: 0.1, w: 0.3, h: 0.3)) == nil)
        #expect(WorkspacePreset.matching(nil) == nil)
        for p in WorkspacePreset.allCases { #expect(WorkspacePreset.matching(p.frame) == p) }
    }

    @Test func aPresetResolvesToTheRightPointsOnADisplay() throws {
        let it = WorkspaceEdit.item(appName: "Notes", bundleID: "com.apple.Notes", display: studio, preset: .rightHalf)
        let p = try #require(WorkspaceLayout.resolve(item: it, displays: displays))
        #expect(p.display.name == "Studio Display" && !p.usedFallback)
        #expect(p.rect == CGRect(x: 1440 + 1280, y: 25, width: 1280, height: 1415))
    }

    // MARK: Items from an app and a preset

    @Test func anItemFromAnAppAndAPreset() {
        let it = WorkspaceEdit.item(appName: "Notes", bundleID: "com.apple.Notes", display: laptop, preset: .leftHalf)
        #expect(it.appName == "Notes" && it.mac?.bundleID == "com.apple.Notes")
        #expect(it.frame == WorkspacePreset.leftHalf.frame && it.display == WorkspaceDisplayRef(index: 0, name: "Built-in Retina Display"))
        #expect(it.launchIfClosed && it.titleContains == nil && !it.minimised)
    }

    @Test func justOpenItSavesNoPlace() {
        let it = WorkspaceEdit.item(appName: "Notes", bundleID: "com.apple.Notes", display: studio, preset: nil)
        #expect(it.frame == nil && it.display == nil && it.launchIfClosed)
        #expect(WorkspaceLayout.resolve(item: it, displays: displays) == nil)
        // A run only launches or leaves it.
        let plan = WorkspacePlan.make(workspace: Workspace(name: "W", items: [it]), running: [])
        #expect(plan[0].action == .launch)
    }

    @Test func changingOneItemsPlaceKeepsEverythingElse() {
        var base = item("Safari", bundle: "com.apple.Safari", title: "Docs", launch: false, minimised: true)
        base.windows = .object(["exe": .string("msedge.exe")])
        base.extras = ["hotkey": .number(3)]
        let placed = WorkspaceEdit.placing(base, preset: .lastThird, display: studio)
        #expect(placed.frame == WorkspacePreset.lastThird.frame && placed.display?.name == "Studio Display")
        var expected = base; expected.frame = placed.frame; expected.display = placed.display
        #expect(placed == expected)
        // No display given: it stays on the one it has.
        #expect(WorkspaceEdit.placing(base, preset: .topLeft).display == base.display)
    }

    @Test func movingToAnotherDisplayKeepsTheFractionsOrFillsTheDisplay() {
        let placed = item("A", bundle: "a", frame: WorkspaceFrame(x: 0.25, y: 0.1, w: 0.5, h: 0.6))
        let moved = WorkspaceEdit.moving(placed, to: studio)
        #expect(moved.frame == placed.frame && moved.display?.name == "Studio Display" && moved.display?.index == 1)
        let unplaced = WorkspaceEdit.moving(item("B", bundle: "b", frame: nil), to: studio)
        #expect(unplaced.frame == WorkspacePreset.wholeDisplay.frame)
        #expect(WorkspaceEdit.notPlacing(placed).frame == nil)
    }

    @Test func typedPercentsBecomeAClampedFraction() {
        let base = item("A", bundle: "a")
        #expect(WorkspaceEdit.placing(base, percentX: 25, y: 10, width: 50, height: 60).frame == WorkspaceFrame(x: 0.25, y: 0.1, w: 0.5, h: 0.6))
        // Too far right and too big: pulled inside, never smaller than 5 percent.
        #expect(WorkspaceEdit.placing(base, percentX: 90, y: -5, width: 40, height: 400).frame == WorkspaceFrame(x: 0.6, y: 0, w: 0.4, h: 1))
        #expect(WorkspaceEdit.placing(base, percentX: 0, y: 0, width: 0, height: 1).frame == WorkspaceFrame(x: 0, y: 0, w: 0.05, h: 0.05))
        #expect(WorkspaceEdit.placing(base, percentX: .nan, y: 0, width: 50, height: 50).frame?.x == 0)
        let p = WorkspaceEdit.percents(WorkspaceFrame(x: 0.3333, y: 0, w: 0.6667, h: 1))
        #expect(p.x == 33 && p.y == 0 && p.w == 67 && p.h == 100)
    }

    @Test func movingAnItemUpOrDown() {
        let a = item("A", bundle: "a", id: "a"), b = item("B", bundle: "b", id: "b"), c = item("C", bundle: "c", id: "c")
        #expect(WorkspaceEdit.moved([a, b, c], id: "b", by: -1).map(\.id) == ["b", "a", "c"])
        #expect(WorkspaceEdit.moved([a, b, c], id: "b", by: 1).map(\.id) == ["a", "c", "b"])
        #expect(WorkspaceEdit.moved([a, b, c], id: "a", by: -1).map(\.id) == ["a", "b", "c"])
        #expect(WorkspaceEdit.moved([a, b, c], id: "c", by: 1).map(\.id) == ["a", "b", "c"])
        #expect(WorkspaceEdit.moved([a, b, c], id: "zzz", by: 1).map(\.id) == ["a", "b", "c"])
    }

    // MARK: Duplicate

    @Test func duplicatingMakesANewWorkspaceWithNewIdsAndAFreeName() throws {
        var w = Workspace(id: "w1", name: "Morning setup", items: [item("A", bundle: "a", id: "ia"), item("B", bundle: "b", id: "ib")], createdAt: "2020-01-01T00:00:00Z", extras: ["colour": .string("red")])
        w.items[0].windows = .object(["exe": .string("a.exe")])
        let copy = WorkspaceEdit.duplicate(w, existing: [w])
        #expect(copy.name == "Morning setup copy" && copy.id != w.id && copy.createdAt != w.createdAt)
        #expect(copy.items.count == 2 && Set(copy.items.map(\.id)).isDisjoint(with: ["ia", "ib"]) && copy.items[0].id != copy.items[1].id)
        #expect(copy.items.map(\.appName) == ["A", "B"] && copy.items[0].windows == w.items[0].windows && copy.items[0].frame == w.items[0].frame)
        #expect(copy.extras["colour"] == .string("red"))
        // The next copy gets a number.
        let again = WorkspaceEdit.duplicate(w, existing: [w, copy])
        #expect(again.name == "Morning setup copy 2")
        // The original is unchanged.
        #expect(w.items.map(\.id) == ["ia", "ib"])
    }

    // MARK: Matching windows to items

    @Test func aWindowMatchesAnItemByBundleAndTitleRule() {
        let plain = item("Safari", bundle: "com.apple.Safari")
        let docs = item("Safari", bundle: "com.apple.Safari", title: "docs")
        let safari = window(1, "Safari", bundle: "com.apple.Safari", title: "Perch Docs - Home")
        #expect(WorkspaceEdit.matches(plain, safari) && WorkspaceEdit.matches(docs, safari))
        #expect(!WorkspaceEdit.matches(item("Safari", bundle: "com.apple.Safari", title: "mail"), safari))
        #expect(WorkspaceEdit.matches(plain, window(2, "Safari", bundle: "COM.APPLE.SAFARI")))
        #expect(!WorkspaceEdit.matches(plain, window(3, "Notes", bundle: "com.apple.Notes")))
        #expect(!WorkspaceEdit.matches(plain, window(4, "Safari", bundle: nil)))
        #expect(!WorkspaceEdit.matches(item("Edge", bundle: nil), safari))        // a Windows only item matches nothing here
    }

    @Test func rowsListItemsInOrderThenNewWindows() {
        let safari = item("Safari", bundle: "com.apple.Safari", id: "i1"), mail = item("Mail", bundle: "com.apple.mail", id: "i2"), winOnly = item("Edge", bundle: nil, id: "i3")
        let w = Workspace(name: "W", items: [safari, mail, winOnly])
        let rows = WorkspaceEdit.rows(for: w, windows: [window(10, "Notes", bundle: "com.apple.Notes"), window(11, "Safari", bundle: "com.apple.Safari", title: "Home")])
        #expect(rows.map(\.id) == ["item:i1", "item:i2", "item:i3", "window:10"])
        #expect(rows.map(\.state) == [.inWorkspace, .notOpen, .notOpen, .newWindow])
        #expect(rows[0].window?.id == 11 && rows[1].window == nil && rows[3].itemID == nil)
        #expect(rows[2].detail == "Windows only")
        #expect(rows.map(\.startsTicked) == [true, true, true, false])
    }

    @Test func oneWindowBelongsToOneItemAndTitleRulesGoFirst() {
        let plain = item("Safari", bundle: "com.apple.Safari", id: "plain"), docs = item("Safari", bundle: "com.apple.Safari", title: "docs", id: "docs")
        let w = Workspace(name: "W", items: [plain, docs])
        let home = window(1, "Safari", bundle: "com.apple.Safari", title: "Home"), docsWin = window(2, "Safari", bundle: "com.apple.Safari", title: "Perch docs")
        let rows = WorkspaceEdit.rows(for: w, windows: [docsWin, home])
        #expect(rows.first { $0.itemID == "docs" }?.window?.id == 2)      // not taken by the plain item, though it is first in the list
        #expect(rows.first { $0.itemID == "plain" }?.window?.id == 1)
        #expect(rows.filter { $0.state == .newWindow }.isEmpty)
        // Only the docs window is open: the plain item must not steal it.
        let onlyDocs = WorkspaceEdit.rows(for: w, windows: [docsWin])
        #expect(onlyDocs.first { $0.itemID == "docs" }?.state == .inWorkspace)
    }

    @Test func theAddSheetListsOnlyWindowsNotInTheWorkspace() {
        let w = Workspace(name: "W", items: [item("Safari", bundle: "com.apple.Safari")])
        let open = [window(1, "Safari", bundle: "com.apple.Safari"), window(2, "Notes", bundle: "com.apple.Notes"), window(3, "Mail", bundle: "com.apple.mail")]
        #expect(WorkspaceEdit.windowsNotInWorkspace(w, windows: open).map(\.id) == [2, 3])
        #expect(WorkspaceEdit.windowsNotInWorkspace(Workspace(name: "Empty"), windows: open).count == 3)
    }

    // MARK: Add

    @Test func addingAppendsNewItemsAndLeavesTheRestAlone() {
        var safari = item("Safari", bundle: "com.apple.Safari", title: "docs", launch: false, minimised: true, id: "i1")
        safari.windows = .object(["exe": .string("msedge.exe")])
        let mail = item("Mail", bundle: "com.apple.mail", id: "i2")
        let w = Workspace(id: "w", name: "W", items: [safari, mail], createdAt: "t", extras: ["x": .bool(true)])
        let notes = window(5, "Notes", bundle: "com.apple.Notes", frame: CGRect(x: 1440 + 640, y: 25, width: 1280, height: 1415))
        let out = WorkspaceEdit.adding([notes], to: w, displays: displays)
        #expect(Array(out.items.prefix(2)) == [safari, mail])                       // existing items are exactly as they were
        #expect(out.items.count == 3 && out.id == "w" && out.name == "W" && out.createdAt == "t" && out.extras == w.extras)
        let n = out.items[2]
        #expect(n.appName == "Notes" && n.mac?.bundleID == "com.apple.Notes" && n.launchIfClosed && n.titleContains == nil)
        #expect(n.display == WorkspaceDisplayRef(index: 1, name: "Studio Display"))
        #expect(n.frame == WorkspaceFrame(x: 0.25, y: 0, w: 0.5, h: 1))
    }

    @Test func addingNothingChangesNothing() {
        let w = Workspace(name: "W", items: [item("A", bundle: "a")])
        #expect(WorkspaceEdit.adding([], to: w, displays: displays) == w)
    }

    @Test func addingASecondWindowOfAnAppTheWorkspaceHasGivesItATitleRule() {
        let w = Workspace(name: "W", items: [item("Safari", bundle: "com.apple.Safari")])
        let second = window(7, "Safari", bundle: "com.apple.Safari", title: "Perch docs")
        let out = WorkspaceEdit.adding([second], to: w, displays: displays)
        #expect(out.items[1].titleContains == "Perch docs")
        // Two new windows of a new app each get their own title.
        let two = WorkspaceEdit.adding([window(8, "Notes", bundle: "com.apple.Notes", title: "Shopping"), window(9, "Notes", bundle: "com.apple.Notes", title: "Ideas")], to: Workspace(name: "E"), displays: displays)
        #expect(two.items.map(\.titleContains) == ["Shopping", "Ideas"])
        // A single window of a new app has none.
        #expect(WorkspaceEdit.adding([window(8, "Notes", bundle: "com.apple.Notes", title: "Shopping")], to: Workspace(name: "E"), displays: displays).items[0].titleContains == nil)
    }

    // MARK: Redesign

    private func redesignFixture() -> (Workspace, [OpenWindow]) {
        var safari = item("Safari", bundle: "com.apple.Safari", title: "docs", launch: false, minimised: true, id: "i1")
        safari.windows = .object(["exe": .string("msedge.exe")])
        safari.extras = ["hotkey": .number(1)]
        let mail = item("Mail", bundle: "com.apple.mail", id: "i2")
        let slack = item("Slack", bundle: "com.tinyspeck.slackmacgap", id: "i3")      // closed
        let w = Workspace(id: "w", name: "Work", items: [safari, mail, slack], createdAt: "t", extras: ["x": .number(1)])
        let open = [window(1, "Safari", bundle: "com.apple.Safari", title: "Perch docs", frame: CGRect(x: 720, y: 25, width: 720, height: 800)),
                    window(2, "Mail", bundle: "com.apple.mail", frame: CGRect(x: 0, y: 25, width: 720, height: 400)),
                    window(3, "Notes", bundle: "com.apple.Notes", frame: CGRect(x: 0, y: 425, width: 720, height: 400))]
        return (w, open)
    }

    @Test func redesignWithNothingChangedKeepsEveryItem() {
        let (w, open) = redesignFixture()
        let rows = WorkspaceEdit.rows(for: w, windows: open)
        let ticked = Set(rows.filter(\.startsTicked).map(\.id))
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: ticked, displays: displays)
        #expect(r.workspace.items.map(\.id) == ["i1", "i2", "i3"] && r.added == 0 && r.removed.isEmpty)
        // The closed app is untouched; the open ones take the windows' places.
        #expect(r.workspace.items[2] == w.items[2])
        #expect(r.workspace.items[0].frame == WorkspaceFrame(x: 0.5, y: 0, w: 0.5, h: 1) && r.workspace.items[1].frame == WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 0.5))
        #expect(r.refreshed == 2 && r.summary == "Updated 2")
    }

    @Test func redesignKeepsTheItemsOtherSettingsAndTheWindowsEntry() {
        let (w, open) = redesignFixture()
        let rows = WorkspaceEdit.rows(for: w, windows: open)
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: Set(rows.filter(\.startsTicked).map(\.id)), displays: displays)
        let s = r.workspace.items[0]
        #expect(s.id == "i1" && s.titleContains == "docs" && !s.launchIfClosed && s.minimised)
        #expect(s.windows == .object(["exe": .string("msedge.exe")]) && s.extras["hotkey"] == .number(1))
        #expect(r.workspace.id == "w" && r.workspace.createdAt == "t" && r.workspace.extras == w.extras)
    }

    @Test func redesignDropsUntickedItemsAndAddsTickedNewWindows() {
        let (w, open) = redesignFixture()
        let rows = WorkspaceEdit.rows(for: w, windows: open)
        // Untick Mail (open) and Slack (not open); tick the new Notes window.
        let ticked: Set<String> = ["item:i1", "window:3"]
        #expect(WorkspaceEdit.removals(rows: rows, ticked: ticked, workspace: w).map(\.id) == ["i2", "i3"])
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: ticked, displays: displays)
        #expect(r.workspace.items.map(\.appName) == ["Safari", "Notes"])
        #expect(r.added == 1 && r.removed.map(\.id) == ["i2", "i3"] && r.summary == "Updated 1, added 1, removed 2")
        #expect(r.workspace.items[1].frame == WorkspaceFrame(x: 0, y: 0.5, w: 0.5, h: 0.5))
    }

    @Test func aNewWindowLeftUntickedIsNotAdded() {
        let (w, open) = redesignFixture()
        let rows = WorkspaceEdit.rows(for: w, windows: open)
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: Set(rows.filter(\.startsTicked).map(\.id)), displays: displays)
        #expect(!r.workspace.items.contains { $0.appName == "Notes" })
    }

    @Test func closedAppsSurviveUnlessUntickedAndAreNeverRefreshed() {
        let (w, open) = redesignFixture()
        let rows = WorkspaceEdit.rows(for: w, windows: open)
        let closed = rows.first { $0.itemID == "i3" }!
        #expect(closed.state == .notOpen && closed.startsTicked)
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: Set(rows.filter(\.startsTicked).map(\.id)), displays: displays)
        #expect(r.workspace.items.contains { $0.id == "i3" })
        // With every window gone, a redesign with the defaults changes nothing at all.
        let none = WorkspaceEdit.rows(for: w, windows: [])
        let same = WorkspaceEdit.redesign(w, rows: none, ticked: Set(none.map(\.id)), displays: displays)
        #expect(same.workspace == w && same.summary == "Nothing changed")
    }

    @Test func redesignCanRenameAndKeepsTheNameUnique() {
        let (w, open) = redesignFixture()
        let rows = WorkspaceEdit.rows(for: w, windows: open)
        let ticked = Set(rows.filter(\.startsTicked).map(\.id))
        let other = Workspace(name: "Evening")
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: ticked, name: "  Evening ", all: [w, other], displays: displays)
        #expect(r.workspace.name == "Evening 2" && r.summary.contains("renamed"))
        #expect(WorkspaceEdit.redesign(w, rows: rows, ticked: ticked, name: "Work", all: [w, other], displays: displays).workspace.name == "Work")
        #expect(WorkspaceEdit.redesign(w, rows: rows, ticked: ticked, name: "   ", all: [w, other], displays: displays).workspace.name == "Work")
    }

    @Test func redesignOrderIsKeptWhenAnItemInTheMiddleGoes() {
        let a = item("A", bundle: "a", id: "a"), b = item("B", bundle: "b", id: "b"), c = item("C", bundle: "c", id: "c")
        let w = Workspace(name: "W", items: [a, b, c])
        let rows = WorkspaceEdit.rows(for: w, windows: [])
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: ["item:a", "item:c"], displays: displays)
        #expect(r.workspace.items.map(\.id) == ["a", "c"])
    }

    @Test func cancellingIsJustNotApplyingTheResult() {
        // The sheet only calls redesign on Save, and redesign never changes its input.
        let (w, open) = redesignFixture()
        let copy = w
        _ = WorkspaceEdit.redesign(w, rows: WorkspaceEdit.rows(for: w, windows: open), ticked: [], displays: displays)
        #expect(w == copy)
    }

    @Test func aWindowWithoutALocationOnAnyDisplayKeepsTheItemsPlace() {
        let a = item("A", bundle: "a", id: "a")
        let w = Workspace(name: "W", items: [a])
        let rows = WorkspaceEdit.rows(for: w, windows: [window(1, "A", bundle: "a")])
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: ["item:a"], displays: [])
        #expect(r.workspace.items[0] == a && r.refreshed == 0)
    }

    @Test func theEditedWorkspaceStillRoundTripsThroughJSON() throws {
        let (w, open) = redesignFixture()
        let rows = WorkspaceEdit.rows(for: w, windows: open)
        let r = WorkspaceEdit.redesign(w, rows: rows, ticked: Set(rows.map(\.id)), displays: displays)
        let again = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(r.workspace))
        #expect(again == r.workspace)
        #expect(again.items[0].windows == .object(["exe": .string("msedge.exe")]))
    }
}
