import Foundation
import Testing
@testable import RemapperCore

// The run observer the API's macro jobs use: which step is playing, and how a run ended (completed, stopped, time limit), told only after every key and button is up.
// Uses the fake clock and the recording runner of MacroTests.swift: nothing here types or clicks.

private func macro(_ steps: [MacroStep], mode: MacroMode = .once, repeatCount: Int = 3, gapMs: Int = 0, ifRunning: MacroIfRunning = .ignore, id: String = "5b0b0d4e-0c1a-4d7e-9a77-6b4f0f9a2c11") -> PerchMacro {
    PerchMacro(id: id, name: "Test", mode: mode, repeatCount: repeatCount, gapMs: gapMs, ifRunning: ifRunning, steps: steps)
}

/// What an observer heard, with what the runner had been asked to do at the moment the run ended.
final class ObserverLog: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var steps: [String] = []
    private(set) var summaries: [MacroRunSummary] = []
    private(set) var opsWhenEnded: [[MacroOp]] = []
    let runner: RecordingRunner
    init(runner: RecordingRunner) { self.runner = runner }
    func observer() -> MacroRunObserver {
        MacroRunObserver(onStep: { [self] step, of, type in lock.withLock { steps.append("\(step)/\(of) \(type)") } },
                         onEnd: { [self] s in lock.withLock { summaries.append(s); opsWhenEnded.append(runner.plain) } })
    }
}

/// A stop removes the run at once and lets go of everything straight away, but the run's own task tells its observer a moment later: wait for that.
func settle(_ what: @autoclosure () -> Bool) async {
    for _ in 0..<400 { if what() { return }; try? await Task.sleep(nanoseconds: 5_000_000) }
}

@Suite("Macro run observer")
struct MacroRunObserverTests {
    private func rig() -> (clock: FakeClock, runner: RecordingRunner, scheduler: MacroScheduler, log: ObserverLog) {
        let clock = FakeClock()
        let runner = RecordingRunner(clock: clock)
        return (clock, runner, MacroScheduler(clock: clock, makeRunner: { runner }), ObserverLog(runner: runner))
    }

    @Test func aRunReportsEachStepAndEndsCompleted() async {
        let r = rig()
        r.scheduler.press(macro([.key(4), .wait(100), .text("hi"), .mouse(.left)]), owner: nil, instant: true, observer: r.log.observer())
        await r.scheduler.waitUntilIdle()
        #expect(r.log.steps == ["1/4 key", "2/4 wait", "3/4 text", "4/4 mouse"])
        #expect(r.log.summaries == [MacroRunSummary(ending: .completed, passes: 1, durationMs: 100)])
    }

    @Test func aRepeatingRunCountsItsPassesAndReportsTheStepsAgainEachPass() async {
        let r = rig()
        r.scheduler.press(macro([.key(4), .wait(10)], mode: .repeatCount, repeatCount: 3), owner: nil, instant: true, observer: r.log.observer())
        await r.scheduler.waitUntilIdle()
        #expect(r.log.summaries.first?.passes == 3 && r.log.summaries.first?.ending == .completed)
        #expect(r.log.steps.count == 6 && r.log.steps.first == "1/2 key")
    }

    @Test func stoppingLetsGoOfEverythingBeforeTheObserverIsTold() async {
        let r = rig()
        let m = macro([.key(0xE1, .down), .mouse(.left, .down), .wait(1000), .key(0xE1, .up)])
        r.clock.at(100) { r.scheduler.stop(macroID: m.id) }
        r.scheduler.press(m, owner: nil, instant: true, observer: r.log.observer())
        await r.scheduler.waitUntilIdle()
        #expect(r.log.summaries.map(\.ending) == [.stopped])
        // Last pressed first: the mouse button, then Shift.
        #expect(r.log.opsWhenEnded.first?.suffix(2) == [.mouse(.left, down: false, clickState: 1), .key(usage: 0xE1, down: false)])
    }

    @Test func stopAllEndsEveryRunStoppedWithEverythingUp() async {
        let runner = RecordingRunner(clock: SystemMacroClock())
        let real = MacroScheduler(makeRunner: { runner })
        let log = ObserverLog(runner: runner)
        real.press(macro([.key(0xE1, .down), .wait(30_000)], id: "aaaaaaaa-0000-4000-8000-000000000001"), owner: nil, instant: true, observer: log.observer())
        real.press(macro([.key(0xE0, .down), .wait(30_000)], id: "aaaaaaaa-0000-4000-8000-000000000002"), owner: nil, instant: true, observer: log.observer())
        await settle(runner.plain.count == 2)
        real.stopAll()
        // Everything is let go before stopAll returns, not when the tasks notice.
        #expect(runner.plain.suffix(2).allSatisfy { if case .key(_, false) = $0 { return true } else { return false } })
        await settle(log.summaries.count == 2)
        #expect(log.summaries.map(\.ending) == [.stopped, .stopped])
    }

    @Test func aRunThatHitsTheTenMinuteCapEndsWithTheTimeLimit() async {
        let r = rig()
        r.scheduler.press(macro([.key(4), .wait(50_000)], mode: .toggle, id: "bbbbbbbb-0000-4000-8000-000000000001"), owner: nil, instant: true, observer: r.log.observer())
        await r.scheduler.waitUntilIdle()
        #expect(r.log.summaries.map(\.ending) == [.timeLimit])
        #expect((r.log.summaries.first?.durationMs ?? 0) >= MacroLimits.maxRunMilliseconds)
    }

    @Test func aRestartEndsTheOldRunStoppedAndTheNewOneCompletes() async {
        let r = rig()
        let m = macro([.key(0xE1, .down), .wait(200), .key(0xE1, .up)], ifRunning: .restart)
        r.clock.at(100) { _ = r.scheduler.press(m, owner: nil, instant: true, observer: r.log.observer()) }
        r.scheduler.press(m, owner: nil, instant: true, observer: r.log.observer())
        await r.scheduler.waitUntilIdle()
        #expect(r.log.summaries.map(\.ending) == [.stopped, .completed])
    }

    @Test func aRefusedPressTellsNoObserver() async {
        let r = rig()
        #expect(r.scheduler.press(macro([.text("")]), owner: nil, instant: true, observer: r.log.observer()) == .empty)
        await r.scheduler.waitUntilIdle()
        #expect(r.log.summaries.isEmpty)
    }

    @Test func theNinthMacroIsBusyAndTheEightAreAllStoppedWithTheirObservers() async {
        let real = MacroScheduler(makeRunner: { RecordingRunner(clock: SystemMacroClock()) })
        let log = ObserverLog(runner: RecordingRunner(clock: SystemMacroClock()))
        for n in 1...8 {
            let id = String(format: "cccccccc-0000-4000-8000-%012x", n)
            #expect(real.press(macro([.key(0xE1, .down), .wait(30_000)], id: id), owner: nil, instant: true, observer: log.observer()) == .started)
        }
        #expect(real.press(macro([.wait(100)], id: "cccccccc-0000-4000-8000-0000000000ff"), owner: nil, instant: true, observer: log.observer()) == .busy)
        #expect(real.runningIDs.count == 8)
        real.stopAll()
        await settle(log.summaries.count == 8)
        #expect(log.summaries.count == 8 && log.summaries.allSatisfy { $0.ending == .stopped })
    }

    @Test func thePlannerTellsEachOperationWhichStepItCameFrom() {
        let m = macro([.key(4), .text(""), .mouse(.left, .click, count: 2), .wait(10)])
        #expect(MacroPlanner.passSteps(m).map(\.step) == [0, 0, 2, 2, 2, 2, 3])
        #expect(MacroPlanner.passSteps(m).map(\.op) == MacroPlanner.pass(m))
    }
}
