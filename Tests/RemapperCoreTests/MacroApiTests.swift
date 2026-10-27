import Foundation
import Testing
@testable import RemapperCore

// The pure half of the macros API (docs/cli-api-v2.md section 9): step checking, edits, naming, redaction and import planning. The Windows tests (MacroApiTests.cs) hold the
// same cases, so the two builds do the same sums on the same shapes.

private func json(_ text: String) -> JSONValue { JSONValue.parse(text)! }
private func steps(_ text: String) -> [JSONValue] { json(text).asArray! }

private func normalise(_ step: String) -> (JSONValue?, [String]) {
    var problems: [JSONValue] = []
    let out = MacroApi.normaliseStep(json(step), path: "steps[0]", problems: &problems)
    return (out, problems.map { ($0["path"]?.asString ?? "") + " " + ($0["code"]?.asString ?? "") })
}

@Suite("Macro API: steps")
struct MacroApiStepTests {
    @Test func aKeyStepGetsItsNormalForm() {
        #expect(normalise(#"{"type":"key","usage":4}"#).0 == json(#"{"type":"key","usage":4,"action":"tap"}"#))
        #expect(normalise(#"{"type":"key","usage":231,"action":"down"}"#).0 == json(#"{"type":"key","usage":231,"action":"down"}"#))
    }

    @Test func aKeyOutsideTheKeyboardUsagesIsRefusedNotClamped() {
        #expect(normalise(#"{"type":"key","usage":3}"#).1 == ["steps[0].usage out-of-range"])
        #expect(normalise(#"{"type":"key","usage":232}"#).1 == ["steps[0].usage out-of-range"])
        #expect(normalise(#"{"type":"key","usage":4.5}"#).1 == ["steps[0].usage wrong-type"])
        #expect(normalise(#"{"type":"key"}"#).1 == ["steps[0].usage missing-member"])
        #expect(normalise(#"{"type":"key","usage":4,"action":"hold"}"#).1 == ["steps[0].action not-allowed"])
    }

    @Test func waitsTakeTenToSixtyThousandMilliseconds() {
        #expect(normalise(#"{"type":"wait","ms":10}"#).0 != nil)
        #expect(normalise(#"{"type":"wait","ms":60000}"#).0 != nil)
        #expect(normalise(#"{"type":"wait","ms":9}"#).1 == ["steps[0].ms out-of-range"])
        #expect(normalise(#"{"type":"wait","ms":60001}"#).1 == ["steps[0].ms out-of-range"])
        #expect(normalise(#"{"type":"wait"}"#).1 == ["steps[0].ms missing-member"])
    }

    @Test func aMouseStepCountsOnlyForAClick() {
        #expect(normalise(#"{"type":"mouse","button":"left"}"#).0 == json(#"{"type":"mouse","button":"left","action":"click","count":1}"#))
        #expect(normalise(#"{"type":"mouse","button":"back","action":"down"}"#).0 == json(#"{"type":"mouse","button":"back","action":"down"}"#))
        #expect(normalise(#"{"type":"mouse","button":"left","action":"down","count":2}"#).1 == ["steps[0].count not-allowed"])
        #expect(normalise(#"{"type":"mouse","button":"left","count":4}"#).1 == ["steps[0].count out-of-range"])
        #expect(normalise(#"{"type":"mouse","button":"thumb"}"#).1 == ["steps[0].button not-allowed"])
    }

    @Test func aScrollStepNeedsSomewhereToScrollWithinOneHundredLines() {
        #expect(normalise(#"{"type":"scroll","y":-3}"#).0 == json(#"{"type":"scroll","x":0,"y":-3}"#))
        #expect(normalise(#"{"type":"scroll"}"#).1 == ["steps[0] empty"])
        #expect(normalise(#"{"type":"scroll","y":101}"#).1 == ["steps[0].y out-of-range"])
    }

    @Test func aTextStepNeedsText() {
        #expect(normalise(#"{"type":"text","text":"hi"}"#).0 != nil)
        #expect(normalise(#"{"type":"text","text":""}"#).1 == ["steps[0].text empty"])
        #expect(normalise(#"{"type":"text","text":5}"#).1 == ["steps[0].text wrong-type"])
    }

    @Test func anActionStepNeverRunsAShellCommandOrAnotherMacro() {
        #expect(normalise(#"{"type":"action","action":{"kind":"shortcut","keyCode":8,"modifiers":256}}"#).0 != nil)
        #expect(normalise(#"{"type":"action","action":{"kind":"shell","target":"ls"}}"#).1 == ["steps[0].action.kind not-allowed"])
        #expect(normalise(#"{"type":"action","action":{"kind":"macro","target":"x"}}"#).1 == ["steps[0].action.kind not-allowed"])
        #expect(normalise(#"{"type":"action","action":{}}"#).1 == ["steps[0].action.kind missing-member"])
        #expect(normalise(#"{"type":"action"}"#).1 == ["steps[0].action missing-member"])
    }

    @Test func unknownTypesAndMembersAreRefusedOnAWrite() {
        #expect(normalise(#"{"type":"hologram"}"#).1 == ["steps[0].type not-allowed"])
        #expect(normalise(#"{"type":"wait","ms":20,"bogus":true}"#).1 == ["steps[0].bogus unknown-member"])
        #expect(normalise(#"{"ms":20}"#).1 == ["steps[0].type missing-member"])
        #expect(normalise(#""wait""#).1 == ["steps[0] wrong-type"])
    }

    @Test func fiveHundredStepsAreTheMost() {
        var problems: [JSONValue] = []
        let wait = json(#"{"type":"wait","ms":10}"#)
        #expect(MacroApi.normaliseSteps(Array(repeating: wait, count: 500), path: "steps", problems: &problems)?.count == 500)
        #expect(MacroApi.normaliseSteps(Array(repeating: wait, count: 501), path: "steps", problems: &problems) == nil)
        #expect(problems.first?["code"]?.asString == "too-many")
    }
}

@Suite("Macro API: editing steps")
struct MacroApiOpsTests {
    private let base = steps(#"[{"type":"key","usage":4,"action":"tap"},{"type":"wait","ms":100},{"type":"text","text":"x"}]"#)

    private func apply(_ ops: String) -> ([JSONValue]?, [String]) {
        var problems: [JSONValue] = []
        let out = MacroApi.applyOps(steps(ops), to: base, problems: &problems)
        return (out, problems.map { ($0["path"]?.asString ?? "") + " " + ($0["code"]?.asString ?? "") })
    }

    @Test func addPutsAStepAtAPlaceOrAtTheEnd() {
        #expect(apply(#"[{"op":"add","step":{"type":"wait","ms":20},"at":0}]"#).0?.first == json(#"{"type":"wait","ms":20}"#))
        #expect(apply(#"[{"op":"add","step":{"type":"wait","ms":20}}]"#).0?.last == json(#"{"type":"wait","ms":20}"#))
        #expect(apply(#"[{"op":"add","step":{"type":"wait","ms":20},"at":4}]"#).1 == ["ops[0].at out-of-range"])
    }

    @Test func removeAndMoveUseStepNumbersFromZero() {
        #expect(apply(#"[{"op":"remove","at":1}]"#).0?.count == 2)
        #expect(apply(#"[{"op":"move","from":2,"to":0}]"#).0?.first == json(#"{"type":"text","text":"x"}"#))
        #expect(apply(#"[{"op":"remove","at":3}]"#).1 == ["ops[0].at out-of-range"])
        #expect(apply(#"[{"op":"move","from":0}]"#).1 == ["ops[0].to missing-member"])
    }

    @Test func editChangesMembersAndKeepsTheType() {
        #expect(apply(#"[{"op":"edit","at":1,"set":{"ms":250}}]"#).0?[1] == json(#"{"type":"wait","ms":250}"#))
        #expect(apply(#"[{"op":"edit","at":1,"set":{"type":"text"}}]"#).1 == ["ops[0].set.type not-allowed"])
        #expect(apply(#"[{"op":"edit","at":1,"set":{"ms":1}}]"#).1 == ["ops[0].set.ms out-of-range"])
    }

    @Test func editingAStepKeepsMembersItAlreadyHadThatThisVersionDoesNotDefine() {
        var problems: [JSONValue] = []
        let withExtra = [json(#"{"type":"wait","ms":100,"note":"keep me"}"#)]
        let out = MacroApi.applyOps(steps(#"[{"op":"edit","at":0,"set":{"ms":120}}]"#), to: withExtra, problems: &problems)
        #expect(out?[0] == json(#"{"type":"wait","ms":120,"note":"keep me"}"#))
    }

    @Test func aBadEditNamesItsPlaceAndNothingIsApplied() {
        let r = apply(#"[{"op":"remove","at":0},{"op":"jump"},{"op":"remove","at":7,"extra":1}]"#)
        #expect(r.0 == nil)
        #expect(r.1.contains("ops[1].op not-allowed") && r.1.contains("ops[2].extra unknown-member"))
    }
}

@Suite("Macro API: macros")
struct MacroApiMacroTests {
    @Test func uniqueNamesAddANumberIgnoringCaseAndSpaces() {
        #expect(MacroApi.uniqueName("New macro", taken: []) == "New macro")
        #expect(MacroApi.uniqueName("New macro", taken: [" new MACRO "]) == "New macro 2")
        #expect(MacroApi.uniqueName("New macro", taken: ["New macro", "New macro 2", "New macro 3"]) == "New macro 4")
    }

    @Test func aBodyBuildsAMacroWithDefaults() {
        var problems: [JSONValue] = []
        let built = MacroApi.build(body: [:], base: nil, taken: ["New macro"], id: "i", defaultName: "New macro", problems: &problems)
        #expect(built?["name"] == "New macro 2" && built?["mode"] == "once" && built?["gapMs"] == 0 && built?["ifRunning"] == "ignore" && built?["steps"] == [])
    }

    @Test func repeatCountModeGetsThreeIfNoneIsGiven() {
        var problems: [JSONValue] = []
        let built = MacroApi.build(body: ["mode": "repeatCount"], base: nil, taken: [], id: "i", defaultName: "M", problems: &problems)
        #expect(built?["repeatCount"] == 3)
    }

    @Test func aTakenNameIsRefusedButTheMacrosOwnNameIsNot() {
        var problems: [JSONValue] = []
        _ = MacroApi.build(body: ["name": "SIGN OFF"], base: nil, taken: ["Sign off"], id: "i", defaultName: "M", problems: &problems)
        #expect(problems.first?["code"] == "duplicate-name")
        problems = []
        let ok = MacroApi.build(body: ["name": "Sign off"], base: ["name": "Sign off", "mode": "once", "gapMs": 0, "ifRunning": "ignore", "steps": []], taken: [], id: "i", defaultName: "", problems: &problems)
        #expect(ok != nil)
    }

    @Test func everyFieldIsRangeChecked() {
        var problems: [JSONValue] = []
        _ = MacroApi.build(body: ["repeatCount": 0, "gapMs": -1, "ifRunning": "queue", "name": .string(String(repeating: "x", count: 201))], base: nil, taken: [], id: "i", defaultName: "M", problems: &problems)
        #expect(problems.compactMap { $0["path"]?.asString }.sorted() == ["gapMs", "ifRunning", "name", "repeatCount"])
    }

    @Test func theViewShowsOnlyTheRepeatCountThatMatters() {
        let once = MacroApi.canonical(json(#"{"id":"a","name":"A","mode":"once","repeatCount":9,"steps":[]}"#))
        #expect(once["repeatCount"] == nil)
        let counted = MacroApi.canonical(json(#"{"id":"a","name":"A","mode":"repeatCount","repeatCount":5000,"steps":[]}"#))
        #expect(counted["repeatCount"] == 1000)
    }

    @Test func theViewKeepsMembersThisVersionDoesNotKnow() {
        let o = MacroApi.canonical(json(#"{"id":"a","name":"A","future":{"x":1},"steps":[]}"#))
        #expect(o["future"] == json(#"{"x":1}"#))
    }

    @Test func problemsUseTheMacrosPageWords() {
        #expect(MacroApi.problems(json(#"{"name":"A","steps":[]}"#)) == ["This macro has no steps yet."])
        let odd = MacroApi.problems(json(#"{"name":"A","steps":[{"type":"hologram"},{"type":"action","action":{"kind":"shell","target":"x"}}]}"#))
        #expect(odd[0] == "1 step is not understood by this version of Perch. It is kept, and skipped when the macro plays.")
        #expect(odd[1].hasPrefix("1 action step uses an action a macro may not run"))
        #expect(odd.last == "None of the steps can play, so this macro does nothing.")
    }

    @Test func aStepIsUnderstoodTheWayTheAppsReaderUnderstandsIt() {
        #expect(MacroApi.knownType(json(#"{"type":"key","usage":4}"#)) == "key")
        #expect(MacroApi.knownType(json(#"{"type":"key","usage":4.5}"#)) == nil)
        #expect(MacroApi.knownType(json(#"{"type":"mouse","button":"left","count":"two"}"#)) == nil)
        #expect(MacroApi.knownType(json(#"{"type":"action","action":{"kind":"shell"}}"#)) == "action")
        #expect(MacroApi.knownType(json(#"{"type":"nope"}"#)) == nil)
    }
}

@Suite("Macro API: export and import")
struct MacroApiExchangeTests {
    private let sign = json(#"{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","mode":"once","gapMs":0,"ifRunning":"ignore","steps":[{"type":"text","text":"Cheers"},{"type":"key","usage":40,"action":"tap"},{"type":"action","action":{"kind":"launch","target":"/Applications/Safari.app"}},{"type":"action","action":{"kind":"shortcut","keyCode":8}}]}"#)

    @Test func exportRedactsTextAndLaunchTargetsAndNamesThem() {
        let item = MacroApi.exportItem(sign, includeSensitive: false)
        let s = item["steps"]!.asArray!
        #expect(s[0] == json(#"{"type":"text","text":null,"_redacted":["text"]}"#))
        #expect(s[1] == json(#"{"type":"key","usage":40,"action":"tap"}"#))
        #expect(s[2] == json(#"{"type":"action","action":{"kind":"launch","target":null},"_redacted":["action.target"]}"#))
        #expect(s[3]["_redacted"] == nil)
    }

    @Test func exportWithSensitiveContentKeepsItAndSaysSo() {
        let file = MacroApi.exportFile(items: [sign], includeSensitive: true, app: "Perch", version: "1", platform: "mac", exportedAt: "t")
        #expect(file["redacted"] == false && file["containsSensitive"] == true)
        #expect(file["items"]?.asArray?[0]["steps"]?.asArray?[0]["text"] == "Cheers")
        let plain = MacroApi.exportFile(items: [sign], includeSensitive: false, app: "Perch", version: "1", platform: "mac", exportedAt: "t")
        #expect(plain["redacted"] == true && plain["containsSensitive"] == false)
    }

    private func plan(_ items: String, _ policy: String = "skip", allowRedacted: Bool = false, existing: [JSONValue]? = nil) -> Result<MacroApi.ImportOutcome, Failure> {
        var n = 0
        return MacroApi.planImport(file: json(#"{"format":"perch.export","version":1,"kind":"macros","items":\#(items)}"#), onConflict: policy, allowRedacted: allowRedacted,
                                   existing: existing ?? [sign], newId: { n += 1; return String(format: "00000000-0000-4000-8000-%012x", n) })
    }

    @Test func aMatchingIdIsSkippedByDefaultAndAnewOneIsCreated() throws {
        let r = try plan(#"[{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","steps":[]},{"id":"11111111-2222-4333-8444-555555555555","name":"New","steps":[]}]"#).get()
        #expect(r.plan.map { $0["action"]?.asString } == ["skip", "create"])
        #expect(r.newList.count == 2 && r.replaced.isEmpty && r.wouldChange)
    }

    @Test func replaceKeepsThePlaceAndListsWhatItOverwrites() throws {
        let r = try plan(#"[{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off v2","steps":[{"type":"wait","ms":10}]}]"#, "replace").get()
        #expect(r.replaced.map(\.name) == ["Sign off"])
        #expect(r.newList.count == 1 && r.newList[0]["name"] == "Sign off v2")
    }

    @Test func renameGivesANewIdAndAUniqueName() throws {
        let r = try plan(#"[{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","steps":[]}]"#, "rename").get()
        #expect(r.plan[0]["action"] == "rename" && r.plan[0]["newName"] == "Sign off 2" && r.plan[0]["newId"] == "00000000-0000-4000-8000-000000000001")
        #expect(r.newList.count == 2 && r.newList[1]["id"] == "00000000-0000-4000-8000-000000000001")
    }

    @Test func aMalformedItemIsReportedAndTheRestStillImport() throws {
        let r = try plan(#"["x",{"name":"","steps":[]},{"name":"No steps"},{"name":"Fine","steps":[]}]"#).get()
        #expect(r.plan.map { $0["action"]?.asString } == ["invalid", "invalid", "invalid", "create"])
        #expect(r.summary["invalid"] == 3 && r.summary["create"] == 1)
    }

    @Test func numbersAreRepairedAndSaid() throws {
        let r = try plan(#"[{"name":"A","gapMs":99999,"repeatCount":0,"mode":"sideways","steps":[{"type":"wait","ms":1},{"type":"mouse","button":"left","count":9}]}]"#, existing: []).get()
        let repaired = r.plan[0]["repaired"]?.asArray?.compactMap(\.asString) ?? []
        #expect(repaired.contains("a new id was made") && repaired.contains("gapMs was clamped to 0 to 60000") && repaired.contains("repeatCount was clamped to 1 to 1000"))
        #expect(repaired.contains("the mode was not understood, so it is once") && repaired.contains("step 1: the wait was clamped to 10 to 60000 ms"))
        #expect(r.newList[0]["mode"] == "once")
    }

    @Test func aRedactedFileIsRefusedUnlessAllowed() {
        let item = #"[{"name":"S","steps":[{"type":"text","text":null,"_redacted":["text"]}]}]"#
        guard case .failure(let f) = plan(item) else { Issue.record("expected a refusal"); return }
        #expect(f.code == .validationFailed && f.details?["problems"]?.asArray?[0]["path"] == "file.items[0].steps[0].text")
        #expect((try? plan(item, allowRedacted: true).get()) != nil)
    }

    @Test func aReplaceNeverOverwritesAFieldWithARedactedOne() throws {
        let r = try plan(#"[{"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","steps":[{"type":"text","text":null,"_redacted":["text"]},{"type":"action","action":{"kind":"launch","target":null},"_redacted":["action.target"]}]}]"#, "replace", allowRedacted: true).get()
        let steps = r.newList[0]["steps"]?.asArray ?? []
        #expect(steps[0] == json(#"{"type":"text","text":"Cheers"}"#))
        // The second step is a different type from the original's second step, so it comes in empty rather than taking an unrelated field.
        #expect(steps[1]["_redacted"] == nil)
    }

    @Test func aFileThatIsNotAMacroExportIsRefused() {
        let bad = MacroApi.planImport(file: json(#"{"format":"x","version":2,"kind":"workspaces","items":[]}"#), onConflict: "skip", allowRedacted: false, existing: [], newId: { "i" })
        guard case .failure(let f) = bad else { Issue.record("expected a refusal"); return }
        #expect(f.details?["problems"]?.asArray?.compactMap { $0["path"]?.asString } == ["file.format", "file.version", "file.kind"])
    }
}

@Suite("Keyboard macros")
struct KeyboardMacroApiTests {
    private let board = KeyboardBoardInfo(id: "kbd-1-2", name: "Test", vendorId: 1, productId: 2, macrosRead: true, macroCount: 2, macroBufferSize: 512,
                                          slots: [[KeyboardMacroAction(type: "text", text: "pw"), KeyboardMacroAction(type: "tap", keycode: 40, key: "Enter")], []])

    @Test func slotsSayWhichAreEmptyAndWhichHoldText() {
        let list = KeyboardMacroApi.slotList(board)
        #expect(list["writable"] == false)
        #expect(list["items"]?.asArray?[0]["containsSensitive"] == true && list["items"]?.asArray?[1]["empty"] == true)
    }

    @Test func exportRedactsTypedTextNotKeys() {
        let f = KeyboardMacroApi.exportFile(board, slots: nil, includeSensitive: false, version: "1", platform: "mac", exportedAt: "t")
        let actions = f["items"]?.asArray?[0]["actions"]?.asArray ?? []
        #expect(actions[0] == json(#"{"type":"text","text":null,"_redacted":["text"]}"#))
        #expect(actions[1] == json(#"{"type":"tap","keycode":40,"key":"Enter"}"#))
        #expect(f["items"]?.asArray?.count == 1)          // the empty slot is left out when no slots are asked for
    }
}

@Suite("Macro changes (macro.changed for edits the API did not make)")
struct MacroChangesTests {
    private func m(_ id: String, _ name: String, steps: [MacroStep] = [.wait(10)]) -> PerchMacro { PerchMacro(id: id, name: name, steps: steps) }

    @Test func aNewAGoneAndAChangedMacroAreSaidSo() {
        let old = [m("a", "A"), m("b", "B"), m("c", "C")]
        let new = [m("a", "A"), m("b", "B", steps: [.wait(20)]), m("d", "D")]
        #expect(MacroChanges.diff(old: old, new: new) == [.init(id: "b", action: "update", name: "B"), .init(id: "c", action: "delete", name: "C"), .init(id: "d", action: "create", name: "D")])
    }

    @Test func aChangeOfNameAloneIsARename() {
        #expect(MacroChanges.diff(old: [m("a", "A")], new: [m("a", "Alpha")]) == [.init(id: "a", action: "rename", name: "Alpha")])
        #expect(MacroChanges.diff(old: [m("a", "A")], new: [m("a", "Alpha", steps: [.wait(99)])]) == [.init(id: "a", action: "update", name: "Alpha")])
    }

    @Test func nothingChangedIsNothing() {
        #expect(MacroChanges.diff(old: [m("a", "A")], new: [m("a", "A")]).isEmpty)
        #expect(MacroChanges.diff(old: [m("A", "A")], new: [m("a", "A")]).isEmpty)       // ids are compared in lower case
    }

    @Test func aCreateThatIsThenEditedStaysACreateAndADeleteWins() {
        let created = MacroChanges.Change(id: "a", action: "create", name: "New")
        #expect(MacroChanges.merge(created, .init(id: "a", action: "rename", name: "Named")) == .init(id: "a", action: "create", name: "Named"))
        #expect(MacroChanges.merge(created, .init(id: "a", action: "delete", name: "Named")).action == "delete")
        #expect(MacroChanges.merge(.init(id: "a", action: "update", name: "A"), .init(id: "a", action: "update", name: "A")).action == "update")
    }
}
