import CoreGraphics
import Foundation
import Testing
@testable import RemapperCore

@Suite struct WorkspacesApiTests {
    let bi = WorkspaceDisplay(id: "a", info: DisplayInfo(name: "Built-in", index: 0, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), usable: CGRect(x: 0, y: 25, width: 1440, height: 800), isMain: true))
    let sd = WorkspaceDisplay(id: "b", info: DisplayInfo(name: "Studio", index: 1, frame: CGRect(x: 1440, y: 0, width: 2560, height: 1440), usable: CGRect(x: 1440, y: 25, width: 2560, height: 1415)))
    var displays: [WorkspaceDisplay] { [bi, sd] }

    func item(_ name: String, bundle: String? = nil, display: WorkspaceDisplayRef? = nil, frame: WorkspaceFrame? = nil, launch: Bool = true) -> WorkspaceItem {
        WorkspaceItem(id: "id-\(name)", appName: name, mac: (bundle ?? "com.\(name.lowercased())").isEmpty ? nil : WorkspaceMacApp(bundleID: bundle ?? "com.\(name.lowercased())"), display: display, frame: frame, launchIfClosed: launch)
    }

    // MARK: Layouts, frames, displays

    @Test func layoutNamesAndWords() {
        #expect(WorkspaceLayouts.named("leftHalf")?.name == "left-half" && WorkspaceLayouts.named("Left half")?.name == "left-half" && WorkspaceLayouts.named("nope") == nil)
        #expect(WorkspaceLayouts.words(WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1)) == "Left half")
        #expect(WorkspaceLayouts.words(WorkspaceFrame(x: 0.1, y: 0.2, w: 0.45, h: 0.5)) == "45% wide, 50% tall, at 10%, 20%")
        #expect(WorkspaceLayouts.percent(0.125) == 13)
    }

    @Test func framesAreCheckedStrictly() throws {
        #expect(try WorkspaceFrames.parse("0, 0, 0.5, 1").get() == WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1))
        for bad: JSONValue in ["0,0,2,1", "a,b,c,d", ["x": 0, "y": 0, "w": 0.01, "h": 1], ["x": 0.8, "y": 0, "w": 0.5, "h": 1], 5] { #expect((try? WorkspaceFrames.parse(bad).get()) == nil) }
    }

    @Test func displayRefs() throws {
        #expect(try WorkspaceDisplayRefs.resolve("main", in: displays).get().0.id == "a")
        #expect(try WorkspaceDisplayRefs.resolve("2", in: displays).get().0.id == "b")
        #expect(try WorkspaceDisplayRefs.resolve("stud", in: displays).get().1 == .prefix)
        #expect(try WorkspaceDisplayRefs.resolve("B", in: displays).get().1 == .id)
        #expect((try? WorkspaceDisplayRefs.resolve("9", in: displays).get()) == nil)
    }

    // MARK: Normaliser

    @Test func normaliserRepairsAndReports() throws {
        let raw: JSONValue = ["name": "  ", "items": [3, ["appName": "A", "frame": ["x": 0.9, "w": 0.5, "h": 2], "launchTimeoutSeconds": 500, "titleContains": "  "]]]
        let n = try #require(WorkspaceNormaliser.normalise(raw, makeId: { "new" }))
        #expect(n.repaired == ["name defaulted", "item 2: id assigned", "item 2: title rule cleared", "item 2: frame clamped", "item 2: launch timeout clamped"])
        #expect(n.problems == ["item 1 is not an object"])
        let w = try #require(WorkspaceNormaliser.decode(n.json))
        #expect(w.name == "Workspace" && w.items.count == 1 && w.items[0].launchTimeoutSeconds == 120 && w.items[0].titleContains == nil)
        #expect(WorkspaceNormaliser.normalise(5, makeId: { "x" }) == nil)
    }

    // MARK: Plan

    @Test func planFallbackMissingAndClamped() {
        let ws = Workspace(id: "w", name: "W", items: [
            item("Safari", display: WorkspaceDisplayRef(index: 0, name: "Built-in"), frame: WorkspaceFrame(x: 0, y: 0, w: 0.5, h: 1)),
            item("Mail", display: WorkspaceDisplayRef(index: 5, name: "Gone"), frame: WorkspaceFrame(x: 0.9, y: 0, w: 0.5, h: 1)),
            item("Pages", bundle: "", frame: WorkspaceFrame(x: 0, y: 0, w: 1, h: 1)),
            item("Notes", launch: false),
            item("Term"), item("Figma", frame: WorkspaceFrame(x: 0, y: 0, w: 1, h: 1))])
        let plan = WorkspacePlanApi.make(workspace: ws, displays: displays, running: [RunningAppInfo(bundleID: "com.safari", name: "Safari", pid: 1), RunningAppInfo(bundleID: "com.term", name: "Term", pid: 2)],
                                         isInstalled: { $0 == "com.figma" ? false : nil }, missingPermissions: ["accessibility"])
        #expect(plan.entries.map(\.action) == ["move", "launch", "skip", "skip", "unchanged", "skip"])
        #expect(plan.entries.map(\.reason) == [nil, nil, WorkspaceReason.noTarget, WorkspaceReason.notRunningLaunchOff, WorkspaceReason.noPlaceSaved, WorkspaceReason.notInstalled])
        #expect(plan.entries[0].rect == CGRect(x: 0, y: 25, width: 720, height: 800) && !plan.entries[0].fallback)
        #expect(plan.entries[1].fallback && plan.entries[1].missing && plan.entries[1].clamped && plan.entries[1].display?.id == "a")
        #expect(plan.missingDisplays == ["Gone"] && plan.needs == ["accessibility"] && plan.counts == ["launch": 1, "move": 1, "unchanged": 1, "skip": 3])
        #expect(plan.entries[0].whereText == "0,25 720x800 on Built-in")
        let none = WorkspacePlanApi.make(workspace: ws, displays: [], running: [], isInstalled: { _ in nil }, missingPermissions: ["accessibility"])
        #expect(none.entries[0].reason == WorkspaceReason.noDisplays)
        #expect(WorkspacePlanApi.make(workspace: Workspace(name: "E"), displays: displays, running: [], isInstalled: { _ in nil }, missingPermissions: ["accessibility"]).needs == [])
    }

    // MARK: Import and export

    func list() -> [Workspace] {
        [Workspace(id: "W1", name: "One", items: [item("A")], createdAt: "t"), Workspace(id: "W2", name: "Two", items: [])]
    }

    @Test func exportRedactsAndRoundTrips() throws {
        var l = list(); l[0].items[0].titleContains = "secret"
        let red = WorkspaceImportExport.exportFile(l, includeSensitive: false, appVersion: "1", platform: "mac", exportedAt: "t")
        #expect(red["redacted"]?.asBool == true && red["containsSensitive"]?.asBool == false)
        #expect(red["items"]?.asArray?[0]["items"]?.asArray?[0]["titleContains"] == .null)
        let full = WorkspaceImportExport.exportFile(l, includeSensitive: true, appVersion: "1", platform: "mac", exportedAt: "t")
        #expect(full["containsSensitive"]?.asBool == true)
        // A round trip into an empty list gives back the same workspaces.
        let plan = try WorkspaceImportExport.plan(file: full, existing: [], onConflict: "skip", allowRedacted: false, makeId: { "x" }, now: "t").get()
        #expect(plan.result == l && plan.entries.allSatisfy { $0.action == "create" })
    }

    @Test func conflictPolicies() throws {
        let file = WorkspaceImportExport.exportFile(list(), includeSensitive: true, appVersion: "1", platform: "mac", exportedAt: "t")
        var n = 0
        let ids = { n += 1; return "new\(n)" }
        let skip = try WorkspaceImportExport.plan(file: file, existing: list(), onConflict: "skip", allowRedacted: false, makeId: ids, now: "t").get()
        #expect(skip.entries.allSatisfy { $0.action == "skip" } && !skip.changes && skip.replaced.isEmpty)
        let replace = try WorkspaceImportExport.plan(file: file, existing: list(), onConflict: "replace", allowRedacted: false, makeId: ids, now: "t").get()
        #expect(replace.replaced == ["One", "Two"] && replace.changes)
        let rename = try WorkspaceImportExport.plan(file: file, existing: list(), onConflict: "rename", allowRedacted: false, makeId: ids, now: "t").get()
        #expect(rename.entries.map(\.newName) == ["One 2", "Two 2"] && rename.result.count == 4 && rename.result[2].id != "W1")
        #expect(rename.summary["rename"]?.asInt == 2)
    }

    @Test func redactedItemsAreRefusedAndNeverOverwrite() throws {
        var l = list(); l[0].items[0].titleContains = "secret"
        let red = WorkspaceImportExport.exportFile(l, includeSensitive: false, appVersion: "1", platform: "mac", exportedAt: "t")
        #expect((try? WorkspaceImportExport.plan(file: red, existing: l, onConflict: "replace", allowRedacted: false, makeId: { "x" }, now: "t").get()) == nil)
        let p = try WorkspaceImportExport.plan(file: red, existing: l, onConflict: "replace", allowRedacted: true, makeId: { "x" }, now: "t").get()
        #expect(p.result[0].items[0].titleContains == "secret")
        let fresh = try WorkspaceImportExport.plan(file: red, existing: [], onConflict: "skip", allowRedacted: true, makeId: { "x" }, now: "t").get()
        #expect(fresh.result[0].items[0].titleContains == nil && fresh.result[0].items[0].extras["_redacted"] == nil)
    }

    @Test func badFilesAndBadItems() throws {
        #expect((try? WorkspaceImportExport.plan(file: ["format": "perch.export", "version": 2, "kind": "macros", "items": []], existing: [], onConflict: "skip", allowRedacted: false, makeId: { "x" }, now: "t").get()) == nil)
        let p = try WorkspaceImportExport.plan(file: ["format": "perch.export", "version": 1, "kind": "workspaces", "items": [7, ["name": "Ok"]]], existing: [], onConflict: "skip", allowRedacted: false, makeId: { "x" }, now: "t").get()
        #expect(p.entries[0].invalid && !p.entries[1].invalid && p.summary["invalid"]?.asInt == 1 && p.result.count == 1)
    }

    // MARK: Lookup

    @Test func workspaceLookupRule() {
        let l = [Workspace(id: "1", name: "Morning setup"), Workspace(id: "2", name: "Mornings"), Workspace(id: "3", name: "Evening")]
        let c = WorkspaceApi.candidates(l)
        func how(_ s: String, _ o: RefOptions = RefOptions()) -> String { switch Ref.resolve(kind: "workspace", ref: s, in: c, options: o) { case .success(let (x, m)): return "\(x.id):\(m.rawValue)"; case .failure(let f): return f.code.rawValue } }
        #expect(how("evening") == "3:name" && how("Morning s") == "1:prefix" && how("Morning") == "ambiguous" && how("ning") == "not-found" && how("ning", RefOptions(fuzzy: true)) == "ambiguous" && how("setup", RefOptions(fuzzy: true)) == "1:contains" && how("2") == "2:id")
    }

    // MARK: Run results

    @Test func resultsAggregateAndPartialRule() {
        let ok = [WorkspaceRunItemResult(outcome: "moved"), WorkspaceRunItemResult(outcome: "skipped", note: "A has no Mac app", reason: WorkspaceReason.noTarget), WorkspaceRunItemResult(outcome: "unchanged")]
        #expect(WorkspaceRunResults.status(ok) == "ok" && WorkspaceRunResults.summary(ok) == "Moved 1, unchanged 1, skipped 1: A has no Mac app")
        #expect(WorkspaceRunResults.status(ok + [WorkspaceRunItemResult(outcome: "failed")]) == "partial")
        #expect(WorkspaceRunResults.status(ok + [WorkspaceRunItemResult(outcome: "skipped", reason: WorkspaceReason.notInstalled)]) == "partial")
        #expect(WorkspaceRunResults.summary([]) == "Nothing to do")
        let o = WorkspaceOutcome(itemName: "x", kind: .skipped, note: "n", reason: WorkspaceReason.noPlaceSaved)
        #expect(WorkspaceRunResults.from(o, displays: displays).outcome == "unchanged")
        let moved = WorkspaceOutcome(itemName: "x", kind: .moved, frame: CGRect(x: 1, y: 2, width: 3, height: 4), displayIndex: 1)
        #expect(WorkspaceRunResults.from(moved, displays: displays).displayId == "b")
    }

    @Test func cancelStopsBeforeTheNextItemAndKeepsWhatIsDone() {
        let jobs = JobRegistry()
        let handle = try! jobs.begin(kind: "workspace.run", singleton: true).get()
        let ws = Workspace(id: "w", name: "W", items: [item("A", frame: WorkspaceFrame(x: 0, y: 0, w: 1, h: 1)), item("B"), item("C")])
        let plan = WorkspacePlanApi.make(workspace: ws, displays: displays, running: [], isInstalled: { _ in nil }, missingPermissions: [])
        let run = WorkspaceRunJob(handle: handle, plan: plan)
        let hooks = run.hooks()
        hooks.begin(3); hooks.step(0, "A"); hooks.item(0, WorkspaceRunItemResult(outcome: "launched"))
        #expect(!hooks.shouldCancel())
        _ = jobs.cancel(handle.id)
        #expect(hooks.shouldCancel())
        hooks.end()
        let job = jobs.job(handle.id)!
        #expect(job.state == .cancelled)
        let items = job.json(AutomationClock())["result"]?["items"]?.asArray ?? []
        #expect(items.map { $0["outcome"]?.asString } == ["launched", "stopped", "stopped"])
        // A cancel that arrives after every item ran is not a cancel.
        let h2 = try! jobs.begin(kind: "workspace.run").get()
        h2.start(); let r2 = WorkspaceRunJob(handle: h2, plan: plan).hooks()
        for i in 0..<3 { r2.item(i, WorkspaceRunItemResult(outcome: "launched")) }
        _ = jobs.cancel(h2.id); r2.end()
        #expect(jobs.job(h2.id)!.state == .succeeded)
    }

    // MARK: Events and edits

    @Test func changeEvents() {
        let a = Workspace(id: "1", name: "A"), b = Workspace(id: "2", name: "B")
        #expect(WorkspaceChangeEvents.diff(old: [a], new: [a, b]).map(\.action) == ["create"])
        #expect(WorkspaceChangeEvents.diff(old: [a, b], new: [a]).map(\.action) == ["delete"])
        var r = a; r.name = "A2"
        #expect(WorkspaceChangeEvents.diff(old: [a], new: [r]).map(\.action) == ["rename"])
        var u = a; u.items = [item("X")]
        #expect(WorkspaceChangeEvents.diff(old: [a], new: [u]).map(\.action) == ["update"])
        #expect(WorkspaceChangeEvents.diff(old: [a, b], new: [b, a]).map(\.action) == ["reorder"])
        #expect(WorkspaceChangeEvents.diff(old: [a], new: [a]).isEmpty)
    }

    @Test func itemEdits() throws {
        let base = item("A")
        let f = try WorkspaceItemEdits.parse(["display": "Studio", "layout": "right-half", "launchIfClosed": false], adding: false).get()
        let out = try WorkspaceItemEdits.apply(f, to: base, displays: displays).get()
        #expect(out.display == WorkspaceDisplayRef(index: 1, name: "Studio") && out.frame == WorkspaceFrame(x: 0.5, y: 0, w: 0.5, h: 1) && !out.launchIfClosed)
        let onlyDisplay = try WorkspaceItemEdits.apply(WorkspaceItemEdits.parse(["display": "main"], adding: false).get(), to: base, displays: displays).get()
        #expect(onlyDisplay.frame == WorkspaceFrame(x: 0, y: 0, w: 1, h: 1))
        for bad: JSONValue in [["layout": "x", "frame": "0,0,1,1"], ["launchTimeoutSeconds": 0], ["minimised": "yes"], [:]] { #expect((try? WorkspaceItemEdits.parse(bad, adding: false).get()) == nil) }
        let items = [item("A"), item("B"), item("C")]
        #expect(WorkspaceItemEdits.move(items, id: "id-C", to: 1)?.map(\.appName) == ["C", "A", "B"] && WorkspaceItemEdits.move(items, id: "id-C", to: 4) == nil)
    }
}
