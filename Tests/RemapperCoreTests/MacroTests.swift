import Foundation
import Testing
@testable import RemapperCore

// MARK: - Helpers

private func json(_ text: String) -> JSONValue { try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }

private func decodeStep(_ text: String) -> MacroStep { try! JSONDecoder().decode(MacroStep.self, from: Data(text.utf8)) }

private func encoded(_ value: some Encodable) -> JSONValue { try! JSONValue.of(value) }

private func macro(_ steps: [MacroStep], mode: MacroMode = .once, repeatCount: Int = 3, gapMs: Int = 0, ifRunning: MacroIfRunning = .ignore, id: String = "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11") -> PerchMacro {
    PerchMacro(id: id, name: "Test", mode: mode, repeatCount: repeatCount, gapMs: gapMs, ifRunning: ifRunning, steps: steps)
}

private let tapA = MacroStep.key(0x04)

/// Time the tests control: sleeping moves the clock on at once, and things can be scheduled for a moment on it.
final class FakeClock: MacroClock, @unchecked Sendable {
    private let lock = NSLock()
    private var time = 0
    private var due: [(at: Int, fire: () -> Void)] = []

    var nowMs: Int { lock.withLock { time } }

    /// Run `fire` when the clock reaches `ms`.
    func at(_ ms: Int, _ fire: @escaping () -> Void) { lock.withLock { due.append((ms, fire)) } }

    private func advance(to target: Int) {
        while true {
            let next: (at: Int, fire: () -> Void)? = lock.withLock {
                guard let i = due.indices.filter({ due[$0].at <= target }).min(by: { due[$0].at < due[$1].at }) else { return nil }
                let item = due.remove(at: i)
                time = max(time, item.at)
                return item
            }
            guard let next else { break }
            next.fire()
        }
        lock.withLock { time = max(time, target) }
    }

    func sleep(milliseconds: Int) async throws {
        try Task.checkCancellation()
        advance(to: nowMs + max(milliseconds, 0))
        await Task.yield()
        try Task.checkCancellation()
    }
}

/// Writes down what it is asked to do, and when. Nothing is ever posted.
final class RecordingRunner: MacroRunner, @unchecked Sendable {
    private let lock = NSLock()
    private let clock: MacroClock
    private var all: [MacroTimedOp] = []
    init(clock: MacroClock) { self.clock = clock }
    func perform(_ op: MacroOp) { lock.withLock { all.append(MacroTimedOp(atMs: clock.nowMs, op: op)) } }
    var ops: [MacroTimedOp] { lock.withLock { all } }
    var plain: [MacroOp] { ops.map(\.op) }
}

/// A scheduler wired to the fake clock and one shared recorder (a run's own runner is not needed to see what happened).
private struct Rig {
    let clock = FakeClock()
    let runner: RecordingRunner
    let scheduler: MacroScheduler
    let log = LogBox()
    init() {
        let clock = self.clock
        let runner = RecordingRunner(clock: clock)
        let box = log
        self.runner = runner
        scheduler = MacroScheduler(clock: clock, makeRunner: { runner }, log: { box.add($0) })
    }
}

final class LogBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ s: String) { lock.withLock { lines.append(s) } }
    var all: [String] { lock.withLock { lines } }
}

// MARK: - The file format

@Suite("Macros: the file format")
struct MacroFormatTests {
    @Test func aKeyStepReadsAndWritesTheSpecFields() {
        let step = decodeStep(#"{"type":"key","usage":4,"action":"down"}"#)
        #expect(step.content == .key(usage: 4, action: .down))
        #expect(encoded(step) == json(#"{"type":"key","usage":4,"action":"down"}"#))
    }

    @Test func aKeyStepWithoutAnActionIsATap() {
        #expect(decodeStep(#"{"type":"key","usage":224}"#).content == .key(usage: 0xE0, action: .tap))
    }

    @Test func numbersAreWrittenAsWholeNumbersNotWithADecimalPoint() throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let m = macro([.key(4), .wait(250), .mouse(.left, .click, count: 2), .scroll(x: -1, y: 3)], mode: .repeatCount, repeatCount: 7, gapMs: 120)
        let text = String(decoding: try encoder.encode(m), as: UTF8.self)
        #expect(text == #"{"gapMs":120,"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","ifRunning":"ignore","mode":"repeatCount","name":"Test","repeatCount":7,"steps":[{"action":"tap","type":"key","usage":4},{"ms":250,"type":"wait"},{"action":"click","button":"left","count":2,"type":"mouse"},{"type":"scroll","x":-1,"y":3}]}"#)
    }

    @Test func aTextStepRoundTrips() {
        let step = decodeStep(#"{"type":"text","text":"calc é"}"#)
        #expect(step.content == .text("calc é"))
        #expect(encoded(step) == json(#"{"type":"text","text":"calc é"}"#))
    }

    @Test func aWaitStepRoundTrips() {
        let step = decodeStep(#"{"type":"wait","ms":250}"#)
        #expect(step.content == .wait(ms: 250))
        #expect(encoded(step) == json(#"{"type":"wait","ms":250}"#))
    }

    @Test func aMouseClickKeepsItsCountAndAHoldHasNone() {
        let click = decodeStep(#"{"type":"mouse","button":"left","action":"click","count":2}"#)
        #expect(click.content == .mouse(button: .left, action: .click, count: 2))
        #expect(encoded(click) == json(#"{"type":"mouse","button":"left","action":"click","count":2}"#))
        let hold = decodeStep(#"{"type":"mouse","button":"back","action":"down"}"#)
        #expect(hold.content == .mouse(button: .back, action: .down, count: 1))
        #expect(encoded(hold) == json(#"{"type":"mouse","button":"back","action":"down"}"#))
    }

    @Test func aMouseStepWithNoActionIsAClick() {
        #expect(decodeStep(#"{"type":"mouse","button":"right"}"#).content == .mouse(button: .right, action: .click, count: 1))
    }

    @Test func aScrollStepRoundTripsWithNegativeAmounts() {
        let step = decodeStep(#"{"type":"scroll","x":-2,"y":5}"#)
        #expect(step.content == .scroll(x: -2, y: 5))
        #expect(encoded(step) == json(#"{"type":"scroll","x":-2,"y":5}"#))
    }

    @Test func anActionStepCarriesAnOrdinaryActionSpec() {
        let step = decodeStep(#"{"type":"action","action":{"kind":"shortcut","keyCode":49,"modifiers":["command"]}}"#)
        #expect(step.content == .action(ActionSpec(.shortcut, keyCode: 49, modifiers: ["command"])))
        #expect(encoded(step) == json(#"{"type":"action","action":{"kind":"shortcut","keyCode":49,"modifiers":["command"]}}"#))
    }

    @Test func anUnknownStepTypeSurvivesExactlyAsWritten() {
        let raw = #"{"type":"clipboard","text":"hi","nested":{"a":[1,2,null]}}"#
        let step = decodeStep(raw)
        #expect(step.content == .unknown(json(raw)))
        #expect(!step.isKnown)
        #expect(encoded(step) == json(raw))
    }

    @Test func unknownMembersOnAKnownStepSurvive() {
        let raw = #"{"type":"wait","ms":100,"label":"let it load","colour":{"r":1}}"#
        let step = decodeStep(raw)
        #expect(step.content == .wait(ms: 100))
        #expect(step.extras["label"] == .string("let it load"))
        #expect(encoded(step) == json(raw))
    }

    @Test func aStepWithUnusableFieldsIsKeptRawNotDropped() {
        for raw in [#"{"type":"key"}"#, #"{"type":"key","usage":"a"}"#, #"{"type":"key","usage":4,"action":"smash"}"#,
                    #"{"type":"wait"}"#, #"{"type":"text","text":5}"#, #"{"type":"mouse","button":"thumb"}"#,
                    #"{"type":"scroll","x":"up"}"#, #"{"type":"action"}"#] {
            let step = decodeStep(raw)
            #expect(!step.isKnown, "\(raw)")
            #expect(encoded(step) == json(raw), "\(raw)")
        }
    }

    @Test func aStepThatIsNotAnObjectIsKeptRaw() {
        for raw in ["7", #""wait""#, "null", "[1,2]"] {
            #expect(decodeStep(raw).content == .unknown(json(raw)))
        }
    }

    @Test func anActionWithAKindThisVersionLacksIsKeptRaw() {
        let raw = #"{"type":"action","action":{"kind":"teleport"}}"#
        #expect(decodeStep(raw).content == .unknown(json(raw)))
    }

    @Test func aNumberWrittenAsFourPointZeroReadsAsFour() {
        #expect(decodeStep(#"{"type":"key","usage":4.0}"#).content == .key(usage: 4, action: .tap))
    }

    @Test func aFractionalOrHugeNumberIsNotAWholeNumber() {
        #expect(!decodeStep(#"{"type":"wait","ms":12.5}"#).isKnown)
        #expect(!decodeStep(#"{"type":"wait","ms":1e300}"#).isKnown)
    }

    @Test func theFormatDocumentsExampleMacroReads() throws {
        let text = """
        {"id":"5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11","name":"Sign off","mode":"repeatCount","repeatCount":3,"gapMs":200,"ifRunning":"restart",
         "steps":[{"type":"key","usage":224,"action":"down"},{"type":"key","usage":4,"action":"tap"},{"type":"key","usage":224,"action":"up"},
                  {"type":"wait","ms":100},{"type":"text","text":"Thanks"}]}
        """
        let m = try JSONDecoder().decode(PerchMacro.self, from: Data(text.utf8))
        #expect(m.name == "Sign off" && m.mode == .repeatCount && m.repeatCount == 3 && m.gapMs == 200 && m.ifRunning == .restart)
        #expect(m.steps.count == 5 && m.steps.allSatisfy(\.isKnown))
        #expect(m.problems.isEmpty)
    }

    @Test func aMacroRoundTripsWithItsUnknownMembers() throws {
        let text = #"{"id":"a","name":"X","mode":"once","repeatCount":3,"gapMs":0,"ifRunning":"ignore","steps":[{"type":"zoom","by":2}],"icon":"star","tags":["a","b"]}"#
        let m = try JSONDecoder().decode(PerchMacro.self, from: Data(text.utf8))
        #expect(m.extras["icon"] == .string("star"))
        #expect(encoded(m) == json(text))
    }

    @Test func aMacroWithMissingFieldsGetsDefaults() throws {
        let m = try JSONDecoder().decode(PerchMacro.self, from: Data(#"{"id":"abc"}"#.utf8))
        #expect(m.id == "abc" && m.mode == .once && m.ifRunning == .ignore && m.steps.isEmpty && m.gapMs == 0)
    }

    @Test func aMacroWithNoIdGetsALowerCaseOne() throws {
        let m = try JSONDecoder().decode(PerchMacro.self, from: Data(#"{"name":"x"}"#.utf8))
        #expect(m.id == m.id.lowercased() && UUID(uuidString: m.id) != nil)
    }

    @Test func aModeOrIfRunningThisVersionLacksFallsBackToTheDefault() throws {
        let m = try JSONDecoder().decode(PerchMacro.self, from: Data(#"{"id":"a","mode":"pingPong","ifRunning":"queue"}"#.utf8))
        #expect(m.mode == .once && m.ifRunning == .ignore)
    }

    @Test func aMacroThatIsNotAnObjectFailsToDecode() {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(PerchMacro.self, from: Data("[1]".utf8)) }
    }

    @Test func newIdsAreLowerCaseUUIDsAndNeverRepeat() {
        let ids = (0..<50).map { _ in PerchMacro.newID() }
        #expect(Set(ids).count == 50)
        #expect(ids.allSatisfy { $0 == $0.lowercased() && UUID(uuidString: $0) != nil })
    }

    @Test func theShortIdIsTheFirstEightCharacters() {
        #expect(macro([tapA]).shortID == "5b0b0d4e")
    }
}

// MARK: - Checking and clamping

@Suite("Macros: limits")
struct MacroLimitTests {
    @Test func sanitisedBringsEveryNumberInsideTheLimits() {
        let m = macro([.wait(5), .wait(99_999), .mouse(.left, .click, count: 9), .mouse(.left, .click, count: 0), .scroll(x: 5000, y: -5000)],
                      mode: .repeatCount, repeatCount: 5000, gapMs: 99_999).sanitised()
        #expect(m.repeatCount == 1000 && m.gapMs == 60_000)
        #expect(m.steps.map(\.content) == [.wait(ms: 10), .wait(ms: 60_000), .mouse(button: .left, action: .click, count: 3),
                                           .mouse(button: .left, action: .click, count: 1), .scroll(x: 1000, y: -1000)])
        let low = macro([tapA], repeatCount: 0, gapMs: -4).sanitised()
        #expect(low.repeatCount == 1 && low.gapMs == 0)
    }

    @Test func sanitisedKeepsAtMostFiveHundredSteps() {
        let m = macro(Array(repeating: tapA, count: 700)).sanitised()
        #expect(m.steps.count == 500)
    }

    @Test func sanitisedGivesANamelessMacroAName() {
        var m = macro([tapA]); m.name = "   "
        #expect(m.sanitised().name == "Macro")
    }

    @Test func aFileWithTooManyStepsLoadsInFullButIsFlagged() throws {
        let m = macro(Array(repeating: tapA, count: 600))
        let back = try JSONDecoder().decode(PerchMacro.self, from: JSONEncoder().encode(m))
        #expect(back.steps.count == 600)
        #expect(back.problems.contains { $0.contains("500") })
    }

    @Test func anEmptyMacroSaysSo() {
        #expect(macro([]).problems == ["This macro has no steps yet."])
    }

    @Test func unknownStepsAreReportedAsKeptAndSkipped() {
        let m = macro([tapA, MacroStep(.unknown(json(#"{"type":"zoom"}"#)))])
        #expect(m.problems.contains { $0.contains("not understood") && $0.contains("skipped") })
    }

    @Test func aShellOrMacroActionStepIsReportedAndNeverPlayed() {
        let m = macro([tapA, .action(ActionSpec(.shell, target: "rm -rf /")), .action(ActionSpec(.macro, target: "other"))])
        #expect(m.problems.contains { $0.contains("shell command or another macro") })
        #expect(!MacroPlanner.pass(m).contains { if case .action = $0 { return true } else { return false } })
    }

    @Test func aMacroWhoseStepsAllFailSaysItDoesNothing() {
        let m = macro([.key(0x01), .text("")])
        #expect(m.problems.contains { $0.contains("does nothing") })
    }

    @Test func problemsNeverRepeatWhatAStepTypes() {
        let m = macro([.text("hunter2-password"), .action(ActionSpec(.shell, target: "echo hunter2-password")), MacroStep(.unknown(json(#"{"type":"x","v":"hunter2-password"}"#)))])
        #expect(!m.problems.joined().contains("hunter2"))
        #expect(!m.summary.contains("hunter2"))
    }

    @Test func aBadRepeatCountOrGapIsReported() {
        #expect(macro([tapA], mode: .repeatCount, repeatCount: 0).problems.contains { $0.contains("repeat count") })
        #expect(macro([tapA], gapMs: 70_000).problems.contains { $0.contains("pause between repeats") })
    }

    @Test func theSummaryNeverShowsText() {
        #expect(macro([.text("secret")]).summary == "1 step")
        #expect(macro([]).summary == "No steps")
    }

    @Test func theLimitsAreTheFormatDocumentsNumbers() {
        #expect(MacroLimits.maxSteps == 500 && MacroLimits.maxRepeatCount == 1000 && MacroLimits.maxGapMilliseconds == 60_000)
        #expect(MacroLimits.minWaitMilliseconds == 10 && MacroLimits.maxWaitMilliseconds == 60_000 && MacroLimits.minLoopGapMilliseconds == 10)
        #expect(MacroLimits.maxRunMilliseconds == 10 * 60 * 1000 && MacroLimits.maxConcurrent == 8 && MacroLimits.maxClickCount == 3)
    }
}

// MARK: - In the configuration

@Suite("Macros: configuration")
struct MacroConfigTests {
    private func config(macros: [PerchMacro]? = nil) -> AppConfig {
        AppConfig(bindings: [ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.macro, target: "m1"))], macros: macros)
    }

    @Test func aConfigWithNoMacrosHasNoMacrosKey() throws {
        let data = try ConfigStore.encode(AppConfig.default)
        #expect(!String(decoding: data, as: UTF8.self).contains("macros"))
        #expect(try ConfigStore.decode(data).macros == nil)
    }

    @Test func aConfigWithMacrosRoundTrips() throws {
        let c = config(macros: [macro([tapA, .text("hi")], id: "m1")])
        let back = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(back == c)
        #expect(back.macroList.count == 1)
    }

    @Test func aMacroActionRoundTripsThroughTheConfig() throws {
        let back = try ConfigStore.decode(ConfigStore.encode(config()))
        #expect(back.bindings.first?.action == ActionSpec(.macro, target: "m1"))
        #expect(ActionSpec.Kind(rawValue: "macro") == .macro)
    }

    @Test func aMacroKindIsOneMoreCaseOfTheStrictEnum() {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ActionSpec.self, from: Data(#"{"kind":"macros"}"#.utf8)) }
    }

    @Test func settingTheLastMacroAwayRemovesTheKey() {
        var c = config(macros: [macro([tapA], id: "m1")])
        c.macroList = []
        #expect(c.macros == nil)
        #expect(c.macroList.isEmpty)
    }

    @Test func aBindingResolvesToItsMacro() {
        let c = config(macros: [macro([tapA], id: "m1")])
        #expect(c.resolveMacro(ActionSpec(.macro, target: "m1")).macro?.id == "m1")
    }

    @Test func idsMatchWhateverTheirCase() {
        let c = config(macros: [macro([tapA], id: "5B0B0D4E")])
        #expect(c.resolveMacro(ActionSpec(.macro, target: "5b0b0d4e")).macro != nil)
    }

    @Test func aMissingMacroIsMacroNotFound() {
        let c = config(macros: [macro([tapA], id: "other")])
        let result = c.resolveMacro(ActionSpec(.macro, target: "m1"))
        #expect(result == .notFound("m1"))
        #expect(result.title == "Macro not found")
        #expect(config().resolveMacro(ActionSpec(.macro, target: "m1")) == .notFound("m1"))
    }

    @Test func aMacroBindingWithNothingChosenIsUnset() {
        #expect(config().resolveMacro(ActionSpec(.macro)) == .unset)
        #expect(config().resolveMacro(ActionSpec(.macro, target: "  ")) == .unset)
        #expect(MacroLookup.unset.title == "No macro chosen")
    }

    @Test func deletingAMacroLeavesTheBindingShowingNotFound() {
        var c = config(macros: [macro([tapA], id: "m1")])
        c.removeMacro(withID: "m1")
        #expect(c.macros == nil && !c.bindings.isEmpty)
        #expect(c.resolveMacro(c.bindings[0].action) == .notFound("m1"))
    }

    @Test func bindingsInEveryScopeAreCounted() {
        var c = config(macros: [macro([tapA], id: "m1")])
        c.profiles = [BindingProfile(device: .istPro, app: "com.apple.Safari", bindings: [ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.macro, target: "M1"))])]
        #expect(c.bindingCount(forMacro: "m1") == 2)
        #expect(c.macrosInUse == ["m1"])
        #expect(c.bindingCount(forMacro: "zzz") == 0)
    }

    @Test func aMacroOnlyUsedInsideARingGestureOrPressStillCountsAsUsed() {
        let inRing = ActionSpec(.ring, ring: ActionsRingSpec(slots: [ActionSpec(.none), ActionSpec(.macro, target: "M1")]))
        var c = config(macros: [macro([tapA], id: "m1")])
        c.bindings = [ButtonBinding(Trigger(.hidBit, 3), inRing)]
        #expect(c.bindingCount(forMacro: "m1") == 1)
        #expect(c.macrosInUse == ["m1"])
        // A profile's ring counts too, and so does each slot that plays the macro.
        let twice = ActionSpec(.ring, ring: ActionsRingSpec(slots: [ActionSpec(.macro, target: "m1"), ActionSpec(.macro, target: "m1")]))
        c.profiles = [BindingProfile(device: .istPro, app: "com.apple.Safari", bindings: [ButtonBinding(Trigger(.hidBit, 4), twice)])]
        #expect(c.bindingCount(forMacro: "m1") == 3)
        // Gesture and short/long press actions are nested the same way.
        let gesture = ActionSpec(.gesture, gesture: GestureSpec(actions: ["up": ActionSpec(.macro, target: "m2")]))
        let press = ActionSpec(.press, press: PressSpec(actions: [PressSpec.longKey: ActionSpec(.macro, target: "m3")]))
        c.bindings += [ButtonBinding(Trigger(.hidBit, 5), gesture), ButtonBinding(Trigger(.hidBit, 6), press)]
        #expect(c.bindingCount(forMacro: "m2") == 1 && c.bindingCount(forMacro: "m3") == 1)
        #expect(c.macrosInUse == ["m1", "m2", "m3"])
        #expect(c.bindingCount(forMacro: "zzz") == 0)
    }

    @Test func aMacroRowRoundTripsThroughTheSettingsModel() {
        let binding = ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.macro, target: "m1"))
        let row = ButtonRow(binding: binding)
        #expect(row.actionID == ActionCatalog.macro && row.target == "m1")
        #expect(row.makeBinding(trigger: Trigger(.hidBit, 3))?.action == ActionSpec(.macro, target: "m1"))
    }

    @Test func theCatalogOffersRunAMacro() {
        #expect(ActionCatalog.entry(ActionCatalog.macro)?.title == "Run a macro…")
        #expect(ActionCatalog.entry(ActionCatalog.macro)?.spec == nil)
        #expect(ActionCatalog.entry(ActionCatalog.macro)?.category == .launch)
    }

    @Test func aMacroBindingIsSavedWithTheConfigAndComesBackIdentical() throws {
        var c = AppConfig.default
        c.setRow(ButtonRow(actionID: ActionCatalog.macro, target: "m1"), for: Trigger(.hidBit, 3))
        c.macroList = [macro([tapA, MacroStep(.unknown(json(#"{"type":"zoom","by":2}"#)))], id: "m1")]
        let back = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(back == c)
        #expect(back.row(for: Trigger(.hidBit, 3)).actionID == ActionCatalog.macro)
    }

    @Test func aWindowsWrittenConfigKeepsItsMacrosAndUnknownBits() throws {
        // A real config file, with the macros and a macro binding as the Windows app would write them.
        guard case .object(var file) = encoded(AppConfig.default) else { Issue.record("a config is an object"); return }
        file["bindings"] = json(#"[{"trigger":{"kind":"gesture","value":3},"action":{"kind":"macro","target":"abc"}}]"#)
        file["macros"] = json("""
        [{"id":"abc","name":"W","mode":"toggle","gapMs":50,"ifRunning":"stop","steps":[{"type":"key","usage":4,"action":"tap","note":"x"},{"type":"focus"}]}]
        """)
        let c = try ConfigStore.decode(JSONEncoder().encode(JSONValue.object(file)))
        #expect(c.macroList.first?.mode == .toggle)
        let again = try ConfigStore.decode(ConfigStore.encode(c))
        #expect(again.macroList == c.macroList)
        #expect(again.macroList[0].steps[0].extras["note"] == .string("x"))
        #expect(again.macroList[0].steps[1].content == .unknown(json(#"{"type":"focus"}"#)))
    }
}

// MARK: - Backup and sync

@Suite("Macros: backup and sync")
struct MacroSyncTests {
    private func config() -> AppConfig {
        AppConfig(bindings: [], macros: [macro([.text("typed text")], id: "m1")])
    }

    @Test func macrosAreAnItemOfTheirOwn() {
        let items = SyncItems.items(config: config(), registry: [:], keyboards: [:])
        #expect(items["global/macros"] != nil)
        #expect(SyncItems.globalKeys.contains("global/macros"))
    }

    @Test func applyingTheItemsRestoresTheMacros() {
        let items = SyncItems.items(config: config(), registry: [:], keyboards: [:])
        var other = AppConfig(bindings: [])
        SyncItems.apply(items, to: &other)
        #expect(other.macroList == config().macroList)
    }

    @Test func anItemSetWithoutMacrosLeavesThemAlone() {
        var items = SyncItems.items(config: config(), registry: [:], keyboards: [:])
        items["global/macros"] = nil
        var mine = config()
        SyncItems.apply(items, to: &mine)
        #expect(mine.macroList.count == 1)
    }

    @Test func anEmptyMacroItemClearsThem() {
        var empty = config(); empty.macroList = []
        let items = SyncItems.items(config: empty, registry: [:], keyboards: [:])
        var mine = config()
        SyncItems.apply(items, to: &mine)
        #expect(mine.macros == nil)
    }

    @Test func theItemHasAPlainTitle() {
        #expect(SyncItems.title("global/macros", deviceName: { $0 }) == "Macros (all devices)")
    }

    @Test func aBackupHoldsMacrosInTheClearLikeTypedText() throws {
        let items = SyncItems.items(config: config(), registry: [:], keyboards: [:])
        let bundle = try PerchBundle.make(items: items, appVersion: "1", host: "h", iterations: 1000)
        #expect(!bundle.hasMacros)                                           // the sealed part is for a keyboard's own macros
        #expect(String(decoding: try bundle.data(), as: UTF8.self).contains("typed text"))
        let opened = try PerchBundle.read(bundle.data())
        var restored = AppConfig(bindings: [])
        SyncItems.apply(opened.items, to: &restored)
        #expect(restored.macroList == config().macroList)
    }

    @Test func aRestorePreviewNamesTheChangedMacros() {
        let preview = BackupRestore.preview(incoming: SyncItems.items(config: config(), registry: [:], keyboards: [:]),
                                            current: SyncItems.items(config: AppConfig(bindings: []), registry: [:], keyboards: [:]))
        #expect(preview.entries.contains { $0.key == "global/macros" && $0.kind == .changed && $0.details.isEmpty })
    }

    @Test func twoMacsThatEditedMacrosDifferentlyConflict() {
        let base = SyncItems.items(config: config(), registry: [:], keyboards: [:])
        var a = config(); a.macroList[0].name = "A"
        var b = config(); b.macroList[0].name = "B"
        let result = SyncMerge.merge(base: base, local: SyncItems.items(config: a, registry: [:], keyboards: [:]),
                                     remote: SyncItems.items(config: b, registry: [:], keyboards: [:]))
        #expect(result.conflicts.map(\.key) == ["global/macros"])
    }

    @Test func aMacroEditedOnOneMacOnlyIsTakenByTheOther() {
        let base = SyncItems.items(config: config(), registry: [:], keyboards: [:])
        var edited = config(); edited.macroList[0].steps.append(tapA)
        let result = SyncMerge.merge(base: base, local: base, remote: SyncItems.items(config: edited, registry: [:], keyboards: [:]))
        #expect(result.fromRemote == ["global/macros"] && result.conflicts.isEmpty)
    }

    @Test func unknownStepsSurviveASyncRoundTrip() {
        var c = config()
        c.macroList[0].steps.append(MacroStep(.unknown(json(#"{"type":"zoom","by":2}"#))))
        var restored = AppConfig(bindings: [])
        SyncItems.apply(SyncItems.items(config: c, registry: [:], keyboards: [:]), to: &restored)
        #expect(restored.macroList == c.macroList)
    }
}

// MARK: - Keys and recording

@Suite("Macros: keys and recording")
struct MacroKeyTests {
    @Test func everyUsageMapsBackToTheMacKeyThatMadeIt() {
        for code in UInt16(0)...UInt16(130) {
            guard let usage = MacKeys.usage(forMacKeyCode: code) else { continue }
            #expect(MacKeys.macKeyCode(forUsage: Int(usage)) == code, "key \(code)")
        }
    }

    @Test func commonKeysMapToTheRightMacCodes() {
        #expect(MacKeys.macKeyCode(forUsage: 0x04) == 0)        // A
        #expect(MacKeys.macKeyCode(forUsage: 0x28) == 36)       // Return
        #expect(MacKeys.macKeyCode(forUsage: 0x2C) == 49)       // Space
        #expect(MacKeys.macKeyCode(forUsage: 0x29) == 53)       // Escape
        #expect(MacKeys.macKeyCode(forUsage: 0xE3) == 55)       // Left Command
        #expect(MacKeys.macKeyCode(forUsage: 0xE1) == 56)       // Left Shift
        #expect(MacKeys.macKeyCode(forUsage: 0x52) == 126)      // Up arrow
    }

    @Test func theNumberPadAndFunctionKeysAboveTwelveAreKnown() {
        #expect(MacKeys.macKeyCode(forUsage: 0x59) == 83)       // keypad 1
        #expect(MacKeys.macKeyCode(forUsage: 0x58) == 76)       // keypad Enter
        #expect(MacKeys.macKeyCode(forUsage: 0x68) == 105)      // F13
        #expect(MacKeys.usage(forMacKeyCode: 105) == 0x68)
    }

    @Test func aUsageTheMacLacksHasNoCode() {
        #expect(MacKeys.macKeyCode(forUsage: 0x01) == nil)
        #expect(MacKeys.macKeyCode(forUsage: -3) == nil)
        #expect(MacKeys.macKeyCode(forUsage: 0x1_0000) == nil)
    }

    private func recorder(_ events: [(UInt16, Bool, Double)]) -> MacroRecorder {
        var r = MacroRecorder()
        for (u, d, t) in events { r.record(usage: u, isDown: d, at: t) }
        return r
    }

    @Test func recordingKeepingTimingRoundsGapsToTenMilliseconds() {
        let steps = recorder([(0x04, true, 0), (0x04, false, 0.087), (0x05, true, 0.5), (0x05, false, 0.55)]).macroSteps(keepTiming: true)
        #expect(steps.map(\.content) == [.key(usage: 4, action: .down), .wait(ms: 90), .key(usage: 4, action: .up), .wait(ms: 410),
                                         .key(usage: 5, action: .down), .wait(ms: 50), .key(usage: 5, action: .up)])
    }

    @Test func recordingWithoutTimingUsesFiftyMillisecondGaps() {
        let steps = recorder([(0x04, true, 0), (0x04, false, 3.0), (0x05, true, 9), (0x05, false, 9.001)]).macroSteps(keepTiming: false)
        #expect(steps.map(\.content) == [.key(usage: 4, action: .down), .wait(ms: 50), .key(usage: 4, action: .up), .wait(ms: 50),
                                         .key(usage: 5, action: .down), .wait(ms: 50), .key(usage: 5, action: .up)])
    }

    @Test func aGapUnderTenMillisecondsMakesNoWait() {
        let steps = recorder([(0x04, true, 0), (0x04, false, 0.004)]).macroSteps(keepTiming: true)
        #expect(steps.map(\.content) == [.key(usage: 4, action: .down), .key(usage: 4, action: .up)])
    }

    @Test func aLongPauseIsSplitIntoWaitsOfAMinuteAtMost() {
        let steps = recorder([(0x04, true, 0), (0x04, false, 150)]).macroSteps(keepTiming: true)
        let waits = steps.compactMap { s -> Int? in if case .wait(let ms) = s.content { return ms } else { return nil } }
        #expect(waits == [60_000, 60_000, 30_000])
    }

    @Test func aKeyStillHeldWhenRecordingStopsIsLetGo() {
        let steps = recorder([(0xE3, true, 0), (0x2C, true, 0.1), (0x2C, false, 0.2)]).macroSteps(keepTiming: false)
        #expect(steps.last?.content == .key(usage: 0xE3, action: .up))
    }

    @Test func aRecordingIsNeverLongerThanAMacroMayBe() {
        var r = MacroRecorder()
        for i in 0..<400 { r.record(usage: 0x04, isDown: true, at: Double(i)); r.record(usage: 0x04, isDown: false, at: Double(i) + 0.5) }
        #expect(r.macroSteps(keepTiming: true).count == 500)
    }

    @Test func recordedStepsPlayAsTheKeysWerePressed() {
        let steps = recorder([(0xE3, true, 0), (0x2C, true, 0.05), (0x2C, false, 0.1), (0xE3, false, 0.15)]).macroSteps(keepTiming: false)
        let ops = MacroPlanner.pass(macro(steps)).filter { if case .wait = $0 { return false } else { return true } }
        #expect(ops == [.key(usage: 0xE3, down: true), .key(usage: 0x2C, down: true), .key(usage: 0x2C, down: false), .key(usage: 0xE3, down: false)])
    }
}

// MARK: - The planner

@Suite("Macros: planning one pass")
struct MacroPlannerTests {
    @Test func aKeyTapIsADownThenAnUp() {
        #expect(MacroPlanner.pass(macro([tapA])) == [.key(usage: 4, down: true), .key(usage: 4, down: false)])
    }

    @Test func aKeyLeftDownStaysHeldInThePassAndIsLetGoWhenTheRunEnds() {
        let m = macro([.key(0xE1, .down), tapA])
        #expect(MacroPlanner.pass(m) == [.key(usage: 0xE1, down: true), .key(usage: 4, down: true), .key(usage: 4, down: false)])
        #expect(MacroPlanner.timeline(m).map(\.op).last == .key(usage: 0xE1, down: false))
    }

    @Test func keysLeftDownAreLetGoInReverseOrderAtTheEndOfTheRun() {
        let t = MacroPlanner.timeline(macro([.key(0xE0, .down), .key(0xE1, .down)]))
        #expect(t.map(\.op).suffix(2) == [.key(usage: 0xE1, down: false), .key(usage: 0xE0, down: false)])
    }

    @Test func aKeyThatWasLetGoIsNotReleasedTwice() {
        let ops = MacroPlanner.pass(macro([.key(0xE1, .down), .key(0xE1, .up)]))
        #expect(ops == [.key(usage: 0xE1, down: true), .key(usage: 0xE1, down: false)])
    }

    @Test func anUpWithNoDownIsStillSent() {
        #expect(MacroPlanner.pass(macro([.key(0x04, .up)])) == [.key(usage: 4, down: false)])
    }

    @Test func textBecomesOneOperationAndEmptyTextNone() {
        #expect(MacroPlanner.pass(macro([.text("calc")])) == [.text("calc")])
        #expect(MacroPlanner.pass(macro([.text("")])).isEmpty)
    }

    @Test func waitsAreClampedToTheLimits() {
        #expect(MacroPlanner.pass(macro([.wait(1), .wait(500_000)])) == [.wait(ms: 10), .wait(ms: 60_000)])
    }

    @Test func aDoubleClickIsTwoPressesWithCountingClickStates() {
        #expect(MacroPlanner.pass(macro([.mouse(.left, .click, count: 2)])) ==
                [.mouse(.left, down: true, clickState: 1), .mouse(.left, down: false, clickState: 1),
                 .mouse(.left, down: true, clickState: 2), .mouse(.left, down: false, clickState: 2)])
    }

    @Test func aMouseButtonLeftDownIsLetGoAtTheEndOfTheRun() {
        #expect(MacroPlanner.pass(macro([.mouse(.right, .down)])) == [.mouse(.right, down: true, clickState: 1)])
        #expect(MacroPlanner.timeline(macro([.mouse(.right, .down)])).map(\.op) == [.mouse(.right, down: true, clickState: 1), .mouse(.right, down: false, clickState: 1)])
    }

    @Test func whatIsHeldStaysHeldAcrossRepeatPassesAndIsLetGoOnceAtTheEnd() {
        let t = MacroPlanner.timeline(macro([.key(0xE1, .down), tapA], mode: .repeatCount, repeatCount: 3))
        #expect(t.filter { $0.op == .key(usage: 0xE1, down: false) }.map(\.atMs) == [20])
        #expect(t.filter { $0.op == .key(usage: 0xE1, down: true) }.count == 3)
        #expect(t.last?.op == .key(usage: 0xE1, down: false))
    }

    @Test func buttonsAndKeysHeldTogetherAreLetGoLastFirst() {
        let t = MacroPlanner.timeline(macro([.key(0xE1, .down), .mouse(.left, .down)]))
        #expect(t.map(\.op).suffix(2) == [.mouse(.left, down: false, clickState: 1), .key(usage: 0xE1, down: false)])
    }

    @Test func aScrollOfNothingIsSkippedAndAHugeOneClamped() {
        #expect(MacroPlanner.pass(macro([.scroll(x: 0, y: 0)])).isEmpty)
        #expect(MacroPlanner.pass(macro([.scroll(x: 1, y: 99_999)])) == [.scroll(x: 1, y: 1000)])
    }

    @Test func theAllowedActionKindsPlayAsActions() {
        let specs = [ActionSpec(.shortcut, keyCode: 36), ActionSpec(.system, systemAction: "missionControl"), ActionSpec(.media, mediaKey: "mute"),
                     ActionSpec(.launch, target: "/Applications/Calculator.app"), ActionSpec(.typeText, target: "hi"),
                     ActionSpec(.mouseClick, button: 1), ActionSpec(.scrollStep, direction: "down")]
        #expect(MacroPlanner.pass(macro(specs.map { .action($0) })) == specs.map { .action($0) })
    }

    @Test func aShellOrMacroOrEffectActionIsNeverPlayed() {
        let bad = [ActionSpec(.shell, target: "ls"), ActionSpec(.macro, target: "x"), ActionSpec(.effects), ActionSpec(.pointerSpeed),
                   ActionSpec(.scrollMode), ActionSpec(.gesture), ActionSpec(.press), ActionSpec(.haptic), ActionSpec(.none), ActionSpec(.passthrough)]
        #expect(MacroPlanner.pass(macro(bad.map { .action($0) })).isEmpty)
    }

    @Test func anActionWithNothingFilledInIsSkipped() {
        let blank = [ActionSpec(.shortcut), ActionSpec(.system), ActionSpec(.media), ActionSpec(.launch, target: " "), ActionSpec(.typeText),
                     ActionSpec(.scrollStep, direction: "sideways")]
        #expect(MacroPlanner.pass(macro(blank.map { .action($0) })).isEmpty)
    }

    @Test func unknownStepsAreSkipped() {
        #expect(MacroPlanner.pass(macro([MacroStep(.unknown(json(#"{"type":"zoom"}"#))), tapA])).count == 2)
    }

    @Test func aUsageOutsideTheKeyboardRangeIsSkipped() {
        #expect(MacroPlanner.pass(macro([.key(0), .key(3), .key(0xE8), .key(70_000), .key(-1)])).isEmpty)
        #expect(MacroPlanner.pass(macro([.key(0x04), .key(0xE7)])).count == 4)
    }

    @Test func onlyTheFirstFiveHundredStepsPlay() {
        let m = macro(Array(repeating: tapA, count: 700))
        #expect(MacroPlanner.pass(m).count == 1000)
    }

    @Test func aMacroOfNothingPlayableIsEmpty() {
        #expect(MacroPlanner.pass(macro([])).isEmpty)
    }

    @Test func theReadmeExampleIsCommandSpaceWaitCalcReturn() {
        let m = macro([.key(0xE3, .down), .key(0x2C), .key(0xE3, .up), .wait(400), .text("calc"), .key(0x28)])
        #expect(MacroPlanner.pass(m) == [.key(usage: 0xE3, down: true), .key(usage: 0x2C, down: true), .key(usage: 0x2C, down: false), .key(usage: 0xE3, down: false),
                                         .wait(ms: 400), .text("calc"), .key(usage: 0x28, down: true), .key(usage: 0x28, down: false)])
    }
}

// MARK: - The loop rules

@Suite("Macros: loop rules")
struct MacroLoopTests {
    @Test func onceFinishesAfterOnePass() {
        var loop = MacroLoop(macro([tapA]))
        #expect(loop.passFinished(elapsedMs: 0, controlHeld: true) == .finished(.completed))
    }

    @Test func repeatWhileHeldGoesAgainWhileHeldAndStopsOnRelease() {
        var loop = MacroLoop(macro([tapA], mode: .repeatWhileHeld, gapMs: 100))
        #expect(loop.passFinished(elapsedMs: 0, controlHeld: true) == .again(gapMs: 100))
        #expect(loop.passFinished(elapsedMs: 0, controlHeld: true) == .again(gapMs: 100))
        #expect(loop.passFinished(elapsedMs: 0, controlHeld: false) == .finished(.completed))
    }

    @Test func toggleKeepsGoingUntilStoppedFromOutside() {
        var loop = MacroLoop(macro([tapA], mode: .toggle))
        for _ in 0..<50 { #expect(loop.passFinished(elapsedMs: 10, controlHeld: false) == .again(gapMs: 10)) }
    }

    @Test func repeatCountPlaysItsCountThenStops() {
        var loop = MacroLoop(macro([tapA], mode: .repeatCount, repeatCount: 3, gapMs: 20))
        #expect(loop.passFinished(elapsedMs: 0, controlHeld: false) == .again(gapMs: 20))
        #expect(loop.passFinished(elapsedMs: 0, controlHeld: false) == .again(gapMs: 20))
        #expect(loop.passFinished(elapsedMs: 0, controlHeld: false) == .finished(.completed))
        #expect(loop.passes == 3)
    }

    @Test func theGapIsNeverUnderTenMilliseconds() {
        for gap in [0, 1, 9, 10] {
            var loop = MacroLoop(macro([tapA], mode: .toggle, gapMs: gap))
            #expect(loop.passFinished(elapsedMs: 0, controlHeld: true) == .again(gapMs: 10))
        }
        var wide = MacroLoop(macro([tapA], mode: .toggle, gapMs: 99_999))
        #expect(wide.passFinished(elapsedMs: 0, controlHeld: true) == .again(gapMs: 60_000))
    }

    @Test func aRunEndsAtTenMinutesWhateverTheMode() {
        for mode in [MacroMode.once, .repeatWhileHeld, .toggle, .repeatCount] {
            var loop = MacroLoop(macro([tapA], mode: mode, repeatCount: 1000))
            #expect(loop.passFinished(elapsedMs: 600_000, controlHeld: true) == .finished(.timeLimit) || mode == .once && loop.passes == 1)
        }
    }

    @Test func aRepeatCountOfZeroOrHugePlaysAtLeastOnceAndAtMostAThousand() {
        var zero = MacroLoop(macro([tapA], mode: .repeatCount, repeatCount: 0))
        #expect(zero.passFinished(elapsedMs: 0, controlHeld: false) == .finished(.completed))
        var huge = MacroLoop(macro([tapA], mode: .repeatCount, repeatCount: 5_000_000))
        var n = 1
        while case .again = huge.passFinished(elapsedMs: 0, controlHeld: false) { n += 1 }
        #expect(n == 1000)
    }
}

// MARK: - Planning a whole run

@Suite("Macros: planning a run in time")
struct MacroTimelineTests {
    private func times(_ t: [MacroTimedOp]) -> [Int] { t.map(\.atMs) }

    @Test func oncePlaysAtTheTimesTheWaitsSay() {
        let t = MacroPlanner.timeline(macro([tapA, .wait(100), .key(0x05), .wait(40), .key(0x06)]))
        #expect(times(t) == [0, 0, 100, 100, 140, 140])
    }

    @Test func repeatCountWithNoGapStillWaitsTenMillisecondsBetweenPasses() {
        let t = MacroPlanner.timeline(macro([tapA], mode: .repeatCount, repeatCount: 3, gapMs: 0))
        #expect(times(t) == [0, 0, 10, 10, 20, 20])
    }

    @Test func repeatCountUsesItsGap() {
        let t = MacroPlanner.timeline(macro([tapA, .wait(50)], mode: .repeatCount, repeatCount: 3, gapMs: 200))
        #expect(t.count == 6)
        #expect(times(t) == [0, 0, 250, 250, 500, 500])
    }

    @Test func repeatWhileHeldFinishesThePassItIsInWhenLetGo() {
        // Held for 250 ms; each pass is 100 ms of waiting plus a 10 ms pause, so passes begin at 0, 110, 220, and the one at 220 finishes.
        let t = MacroPlanner.timeline(macro([tapA, .wait(100)], mode: .repeatWhileHeld), control: .held(releasedAtMs: 250))
        #expect(t.filter { $0.op == .key(usage: 4, down: true) }.map(\.atMs) == [0, 110, 220])
        #expect(t.last?.op == .key(usage: 4, down: false))
    }

    @Test func repeatWhileHeldOnAnInstantControlPlaysOnce() {
        let t = MacroPlanner.timeline(macro([tapA, .wait(100)], mode: .repeatWhileHeld), control: .instant)
        #expect(t.count == 2)
    }

    @Test func repeatWhileHeldNeverLetGoRunsToTheTenMinuteCap() {
        let t = MacroPlanner.timeline(macro([tapA, .wait(1000)], mode: .repeatWhileHeld), control: .held(releasedAtMs: nil))
        #expect((t.map(\.atMs).max() ?? 0) <= 600_000)
        #expect(t.filter { $0.op == .key(usage: 4, down: true) }.count == 595)    // one pass is 1010 ms, 10 minutes holds 595 starts
    }

    @Test func aPassWithNoWaitsStillNeverSpinsFasterThanOncePerTenMilliseconds() {
        let t = MacroPlanner.timeline(macro([tapA], mode: .toggle), control: .instant, stopAtMs: 1000)
        #expect(t.filter { $0.op == .key(usage: 4, down: true) }.count == 100)
    }

    @Test func aToggleRunsUntilTheNextPress() {
        let t = MacroPlanner.timeline(macro([tapA, .wait(100)], mode: .toggle), control: .instant, stopAtMs: 350)
        #expect(t.filter { $0.op == .key(usage: 4, down: true) }.map(\.atMs) == [0, 110, 220, 330])
    }

    @Test func aStopInTheMiddleOfAPassLetsGoOfWhatIsHeld() {
        let t = MacroPlanner.timeline(macro([.key(0xE1, .down), .wait(500), .key(0xE1, .up)], mode: .toggle), control: .instant, stopAtMs: 200)
        #expect(t.map(\.op) == [.key(usage: 0xE1, down: true), .key(usage: 0xE1, down: false)])
        #expect(times(t) == [0, 200])
    }

    @Test func aLongWaitIsCutOffAtTheCapAndEverythingHeldIsLetGo() {
        let m = macro([.key(0xE1, .down)] + Array(repeating: MacroStep.wait(60_000), count: 20), mode: .once)
        let t = MacroPlanner.timeline(m)
        #expect(t.last == MacroTimedOp(atMs: 600_000, op: .key(usage: 0xE1, down: false)))
        #expect(t.count == 2)
    }

    @Test func aRepeatCountOfAThousandPlaysAThousandTimes() {
        let t = MacroPlanner.timeline(macro([tapA], mode: .repeatCount, repeatCount: 1000, gapMs: 10))
        #expect(t.filter { $0.op == .key(usage: 4, down: true) }.count == 1000)
    }

    @Test func aGapOfAMinuteLimitsHowManyRepeatsFitInTenMinutes() {
        let t = MacroPlanner.timeline(macro([tapA], mode: .repeatCount, repeatCount: 1000, gapMs: 60_000))
        #expect(t.filter { $0.op == .key(usage: 4, down: true) }.count == 10)        // at 0, 60 s ... 540 s; at 600 s the run is over
    }

    @Test func aMacroWithNothingToPlayHasNoTimeline() {
        #expect(MacroPlanner.timeline(macro([])).isEmpty)
    }

    @Test func everyTimelineEndsHoldingNothing() {
        let cases: [(PerchMacro, MacroControl, Int?)] = [
            (macro([.key(0xE1, .down), .mouse(.left, .down), .wait(100)], mode: .toggle), .instant, 450),
            (macro([.key(0xE1, .down), .wait(100)], mode: .repeatWhileHeld), .held(releasedAtMs: 333), nil),
            (macro([.mouse(.left, .down), .wait(100)], mode: .repeatCount, repeatCount: 4), .instant, 150),
            (macro([.key(0xE0, .down)] + Array(repeating: MacroStep.wait(60_000), count: 12)), .instant, nil),
        ]
        for (m, control, stop) in cases {
            var held = MacroHeld()
            for item in MacroPlanner.timeline(m, control: control, stopAtMs: stop) { held.note(item.op) }
            #expect(held.isEmpty)
        }
    }
}

// MARK: - Playing

@Suite("Macros: the scheduler")
struct MacroSchedulerTests {
    @Test func onceMacroPlaysItsStepsThroughTheRunner() async {
        let rig = Rig()
        let result = rig.scheduler.press(macro([.key(0xE3, .down), .key(0x2C), .key(0xE3, .up), .wait(400), .text("calc"), .key(0x28)]), owner: "k", instant: false)
        await rig.scheduler.waitUntilIdle()
        #expect(result == .started)
        #expect(rig.runner.plain == [.key(usage: 0xE3, down: true), .key(usage: 0x2C, down: true), .key(usage: 0x2C, down: false), .key(usage: 0xE3, down: false),
                                     .text("calc"), .key(usage: 0x28, down: true), .key(usage: 0x28, down: false)])
        #expect(rig.runner.ops.map(\.atMs) == [0, 0, 0, 0, 400, 400, 400])
    }

    @Test func aMacroWithNothingPlayableDoesNotStart() async {
        let rig = Rig()
        #expect(rig.scheduler.press(macro([.text("")]), owner: nil, instant: true) == .empty)
        #expect(rig.scheduler.runningIDs.isEmpty && rig.runner.ops.isEmpty)
    }

    @Test func repeatCountPlaysItsCountWithItsGaps() async {
        let rig = Rig()
        rig.scheduler.press(macro([tapA], mode: .repeatCount, repeatCount: 4, gapMs: 100), owner: nil, instant: true)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.ops.filter { $0.op == .key(usage: 4, down: true) }.map(\.atMs) == [0, 100, 200, 300])
    }

    @Test func repeatWhileHeldLoopsUntilLetGoThenFinishesThePass() async {
        let rig = Rig()
        let m = macro([tapA, .wait(100)], mode: .repeatWhileHeld)
        rig.clock.at(250) { rig.scheduler.release(owner: "btn") }
        rig.scheduler.press(m, owner: "btn", instant: false)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.ops.filter { $0.op == .key(usage: 4, down: true) }.map(\.atMs) == [0, 110, 220])
        #expect(rig.runner.plain.last == .key(usage: 4, down: false))
    }

    @Test func repeatWhileHeldOnAnInstantControlPlaysOnce() async {
        let rig = Rig()
        rig.scheduler.press(macro([tapA, .wait(100)], mode: .repeatWhileHeld), owner: nil, instant: true)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.plain.count == 2)
    }

    @Test func letGoOfAnotherControlDoesNotEndTheLoop() async {
        let rig = Rig()
        rig.clock.at(250) { rig.scheduler.release(owner: "someone else") }
        rig.clock.at(450) { rig.scheduler.release(owner: "btn") }
        rig.scheduler.press(macro([tapA, .wait(100)], mode: .repeatWhileHeld), owner: "btn", instant: false)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.ops.filter { $0.op == .key(usage: 4, down: true) }.map(\.atMs) == [0, 110, 220, 330, 440])
    }

    @Test func aToggleStartsOnOnePressAndStopsOnTheNext() async {
        let rig = Rig()
        let m = macro([.key(0xE1, .down), .wait(100), .key(0xE1, .up), .wait(100)], mode: .toggle)
        rig.clock.at(350) { _ = rig.scheduler.press(m, owner: "btn", instant: true) }
        #expect(rig.scheduler.press(m, owner: "btn", instant: true) == .started)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.scheduler.runningIDs.isEmpty)
        let downs = rig.runner.ops.filter { $0.op == .key(usage: 0xE1, down: true) }.map(\.atMs)
        #expect(downs.first == 0 && downs.count >= 2)
        #expect(rig.runner.plain.last == .key(usage: 0xE1, down: false))           // whatever it held when stopped is let go
    }

    @Test func aKeyHeldByARepeatingMacroIsLetGoOnlyWhenTheRunEnds() async {
        let rig = Rig()
        rig.scheduler.press(macro([.key(0xE1, .down), tapA], mode: .repeatCount, repeatCount: 3, gapMs: 50), owner: nil, instant: true)
        await rig.scheduler.waitUntilIdle()
        let plain = rig.runner.plain
        #expect(plain.filter { $0 == .key(usage: 0xE1, down: false) }.count == 1)
        #expect(plain.last == .key(usage: 0xE1, down: false))
    }

    @Test func aStopLetsGoOfHeldKeysBeforeItReturns() async {
        let rig = Rig()
        let m = macro([.key(0xE1, .down), .mouse(.left, .down), .wait(60_000)], mode: .toggle)
        rig.scheduler.press(m, owner: nil, instant: true)
        // The run is on its own task, so give it a moment to have pressed what it presses.
        for _ in 0..<200 where rig.runner.plain.count < 2 { try? await Task.sleep(nanoseconds: 5_000_000) }
        rig.scheduler.stopAll()
        let plain = rig.runner.plain
        #expect(plain.suffix(2) == [.mouse(.left, down: false, clickState: 1), .key(usage: 0xE1, down: false)])
        #expect(rig.scheduler.runningIDs.isEmpty)
    }

    @Test func ifRunningIgnoreDropsTheSecondPress() async {
        let rig = Rig()
        let m = macro([tapA, .wait(1000)], ifRunning: .ignore)
        rig.clock.at(500) { #expect(rig.scheduler.press(m, owner: nil, instant: true) == .ignored) }
        rig.scheduler.press(m, owner: nil, instant: true)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.plain.count == 2)
    }

    @Test func ifRunningRestartBeginsAgainFromTheTop() async {
        let rig = Rig()
        let m = macro([.key(0xE1, .down), .wait(1000), .key(0xE1, .up)], ifRunning: .restart)
        rig.clock.at(400) { #expect(rig.scheduler.press(m, owner: nil, instant: true) == .restarted) }
        rig.scheduler.press(m, owner: nil, instant: true)
        await rig.scheduler.waitUntilIdle()
        // The old run lets go before the new one presses again, so a key is never left stuck or pressed twice over.
        let plain = rig.runner.plain
        #expect(plain.prefix(3) == [.key(usage: 0xE1, down: true), .key(usage: 0xE1, down: false), .key(usage: 0xE1, down: true)])
        #expect(plain.last == .key(usage: 0xE1, down: false))
    }

    @Test func ifRunningStopEndsItAndStartsNothing() async {
        let rig = Rig()
        let m = macro([.key(0xE1, .down), .wait(1000)], ifRunning: .stop)
        rig.clock.at(300) { #expect(rig.scheduler.press(m, owner: nil, instant: true) == .stopped) }
        rig.scheduler.press(m, owner: nil, instant: true)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.plain == [.key(usage: 0xE1, down: true), .key(usage: 0xE1, down: false)])
    }

    @Test func atMostEightMacrosPlayAtOnce() async {
        let rig = Rig()
        let real = MacroScheduler(makeRunner: { RecordingRunner(clock: SystemMacroClock()) })      // real time, so they genuinely overlap
        var results: [MacroStart] = []
        for i in 0..<9 { results.append(real.press(macro([tapA, .wait(60_000)], mode: .toggle, id: "id-\(i)"), owner: nil, instant: true)) }
        #expect(results.prefix(8).allSatisfy { $0 == .started })
        #expect(results[8] == .busy)
        #expect(real.runningIDs.count == 8)
        real.stopAll()
        #expect(real.runningIDs.isEmpty)
        _ = rig
    }

    @Test func aRestartDoesNotCountAgainstTheLimit() async {
        let real = MacroScheduler(makeRunner: { RecordingRunner(clock: SystemMacroClock()) })
        for i in 0..<8 { real.press(macro([tapA, .wait(60_000)], mode: .once, ifRunning: .restart, id: "id-\(i)"), owner: nil, instant: true) }
        #expect(real.press(macro([tapA, .wait(60_000)], mode: .once, ifRunning: .restart, id: "id-3"), owner: nil, instant: true) == .restarted)
        real.stopAll()
    }

    @Test func aToggleRunsOnlyForTenMinutes() async {
        let rig = Rig()
        rig.scheduler.press(macro([tapA], mode: .toggle, gapMs: 1000), owner: nil, instant: true)
        await rig.scheduler.waitUntilIdle()
        let times = rig.runner.ops.map(\.atMs)
        #expect((times.max() ?? 0) <= 600_000)
        #expect(rig.runner.plain.filter { $0 == .key(usage: 4, down: true) }.count == 600)
        #expect(rig.log.all.contains { $0.contains("time limit") })
    }

    @Test func aHeldLoopThatIsNeverLetGoStillEndsAtTenMinutes() async {
        let rig = Rig()
        rig.scheduler.press(macro([.key(0xE1, .down), .wait(7000)], mode: .repeatWhileHeld), owner: "btn", instant: false)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.plain.last == .key(usage: 0xE1, down: false))
        #expect((rig.runner.ops.map(\.atMs).max() ?? 0) <= 600_000)
    }

    @Test func thePlayedTimesMatchThePlannedTimeline() async {
        let cases: [(PerchMacro, Bool, Int?)] = [
            (macro([tapA, .wait(100), .text("x"), .wait(25)], mode: .repeatCount, repeatCount: 5, gapMs: 30), true, nil),
            (macro([.key(0xE1, .down), .wait(80), .key(0xE1, .up)], mode: .toggle), true, 500),
            (macro([tapA, .wait(60)], mode: .repeatWhileHeld), false, 200),
            (macro([.mouse(.left, .click, count: 2), .scroll(x: 1, y: 2)]), true, nil),
        ]
        for (m, instant, stopAt) in cases {
            let rig = Rig()
            let control: MacroControl = instant ? .instant : .held(releasedAtMs: stopAt)
            let planned = MacroPlanner.timeline(m, control: control, stopAtMs: m.mode == .toggle ? stopAt : nil)
            if let stopAt {
                if m.mode == .toggle { rig.clock.at(stopAt) { _ = rig.scheduler.press(m, owner: nil, instant: true) } }
                else { rig.clock.at(stopAt) { rig.scheduler.release(owner: "b") } }
            }
            rig.scheduler.press(m, owner: instant ? nil : "b", instant: instant)
            await rig.scheduler.waitUntilIdle()
            #expect(rig.runner.ops == planned, "\(m.mode)")
        }
    }

    @Test func theLogOnlySaysStartedFinishedOrStoppedWithTheShortId() async {
        let rig = Rig()
        let secret = macro([.text("hunter2-password"), .key(0x04), .action(ActionSpec(.launch, target: "https://secret.example"))])
        rig.scheduler.press(secret, owner: nil, instant: true)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.log.all == ["macro started 5b0b0d4e", "macro finished 5b0b0d4e"])
        let stopped = macro([tapA, .wait(5000)], mode: .toggle, id: "abcdef12-0000")
        rig.scheduler.press(stopped, owner: nil, instant: true)
        rig.scheduler.stop(macroID: "abcdef12-0000")
        #expect(rig.log.all.last == "macro stopped abcdef12")
        #expect(!rig.log.all.joined().contains("hunter2") && !rig.log.all.joined().contains("secret.example"))
    }

    @Test func stopAllStopsEveryMacroAndSaysSoInTheLog() async {
        let real = MacroScheduler(makeRunner: { RecordingRunner(clock: SystemMacroClock()) }, log: { _ in })
        let changes = LogBox()
        let watched = MacroScheduler(makeRunner: { RecordingRunner(clock: SystemMacroClock()) }, log: { changes.add($0) })
        watched.press(macro([tapA, .wait(60_000)], mode: .toggle, id: "aaaaaaaa-1"), owner: nil, instant: true)
        watched.press(macro([tapA, .wait(60_000)], mode: .toggle, id: "bbbbbbbb-2"), owner: nil, instant: true)
        watched.stopAll()
        #expect(Set(changes.all.filter { $0.hasPrefix("macro stopped") }) == ["macro stopped aaaaaaaa", "macro stopped bbbbbbbb"])
        #expect(watched.runningIDs.isEmpty)
        real.stopAll()
    }

    @Test func theChangeCallbackFiresWhenMacrosStartAndEnd() async {
        let counter = LogBox()
        let clock = FakeClock()
        let runner = RecordingRunner(clock: clock)
        let s = MacroScheduler(clock: clock, makeRunner: { runner }, onChange: { counter.add("change") })
        s.press(macro([tapA]), owner: nil, instant: true)
        await s.waitUntilIdle()
        #expect(counter.all.count == 2)
    }

    @Test func aMacroIsRunningWhileItPlays() async {
        let clock = FakeClock()
        let runner = RecordingRunner(clock: clock)
        let s = MacroScheduler(clock: clock, makeRunner: { runner })
        let m = macro([tapA, .wait(100)], id: "ID-UPPER")
        clock.at(50) { #expect(s.isRunning("id-upper")) }
        s.press(m, owner: nil, instant: true)
        await s.waitUntilIdle()
        #expect(!s.isRunning("id-upper"))
    }

    @Test func eachRunGetsARunnerOfItsOwn() async {
        let clock = FakeClock()
        let made = LogBox()
        let s = MacroScheduler(clock: clock, makeRunner: { made.add("runner"); return RecordingRunner(clock: clock) })
        s.press(macro([tapA], id: "one"), owner: nil, instant: true)
        s.press(macro([tapA], id: "two"), owner: nil, instant: true)
        await s.waitUntilIdle()
        #expect(made.all.count >= 2)
    }
}

// MARK: - Binding to a control

@Suite("Macros: a bound control plays its macro")
struct MacroBindingTests {
    /// What the engine does with a macro binding, without the engine: resolve it, play it, and let go on release.
    private func press(_ config: AppConfig, _ trigger: Trigger, rig: Rig, instant: Bool = false) -> MacroStart? {
        guard let binding = config.bindings.first(where: { $0.trigger == trigger }), binding.action.kind == .macro,
              let m = config.resolveMacro(binding.action).macro else { return nil }
        return rig.scheduler.press(m, owner: instant ? nil : "\(trigger.kind.rawValue):\(trigger.value)", instant: instant)
    }

    @Test func aMouseButtonBoundToAMacroPlaysIt() async {
        let rig = Rig()
        let c = AppConfig(bindings: [ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.macro, target: "m1"))], macros: [macro([tapA], id: "m1")])
        #expect(press(c, Trigger(.hidBit, 3), rig: rig) == .started)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.plain == [.key(usage: 4, down: true), .key(usage: 4, down: false)])
    }

    @Test func aWheelNotchBoundToAMacroPlaysItOnceEvenIfItRepeatsWhileHeld() async {
        let rig = Rig()
        let c = AppConfig(bindings: [ButtonBinding(Trigger(.wheel, 0), ActionSpec(.macro, target: "m1"))],
                          macros: [macro([tapA, .wait(100)], mode: .repeatWhileHeld, id: "m1")])
        _ = press(c, Trigger(.wheel, 0), rig: rig, instant: true)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.plain.count == 2)
    }

    @Test func aMissingMacroPlaysNothing() async {
        let rig = Rig()
        let c = AppConfig(bindings: [ButtonBinding(Trigger(.hidBit, 3), ActionSpec(.macro, target: "gone"))], macros: [macro([tapA], id: "m1")])
        #expect(press(c, Trigger(.hidBit, 3), rig: rig) == nil)
        #expect(c.resolveMacro(c.bindings[0].action).title == "Macro not found")
        #expect(rig.runner.ops.isEmpty)
    }

    @Test func aTrackpadGestureBoundToAMacroResolvesThroughTheTrackpadScope() {
        var c = AppConfig(bindings: [], macros: [macro([tapA], id: "m1")])
        c.setRow(ButtonRow(actionID: ActionCatalog.macro, target: "m1"), for: TrackpadGesture.threeFingerTap.trigger, in: BindingScope(device: .trackpad))
        let binding = c.trackpadBinding(for: .threeFingerTap, app: nil)
        #expect(binding?.action.kind == .macro)
        #expect(binding.flatMap { c.resolveMacro($0.action).macro }?.id == "m1")
        #expect(c.boundTrackpadGestures.contains(.threeFingerTap))
    }

    @Test func holdingAMouseButtonLoopsAndLettingGoEndsIt() async {
        let rig = Rig()
        let c = AppConfig(bindings: [ButtonBinding(Trigger(.hidBit, 4), ActionSpec(.macro, target: "m1"))],
                          macros: [macro([tapA, .wait(100)], mode: .repeatWhileHeld, id: "m1")])
        rig.clock.at(150) { rig.scheduler.release(owner: "hidBit:4") }
        _ = press(c, Trigger(.hidBit, 4), rig: rig)
        await rig.scheduler.waitUntilIdle()
        #expect(rig.runner.ops.filter { $0.op == .key(usage: 4, down: true) }.map(\.atMs) == [0, 110])
    }

    @Test func aMacroBindingKindCannotBeConfusedWithAnotherKind() {
        #expect(ActionSpec(.macro, target: "m1") != ActionSpec(.launch, target: "m1"))
        #expect(MacroStep.allowedActionKinds.contains(.macro) == false)
        #expect(MacroStep.allowedActionKinds.contains(.shell) == false)
    }
}
