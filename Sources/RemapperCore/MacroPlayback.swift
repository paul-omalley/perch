import Foundation

// How a macro plays, as logic with no input in it. A macro becomes a list of primitive operations (`MacroOp`); `MacroLoop` says what
// happens after each pass; `MacroScheduler` runs several at once, off the input thread, through a runner and a clock it is given.
// The app's runner posts real events; the tests' runner writes down what it was asked to do, so no test ever types or clicks.

/// One primitive thing a macro does. Everything a step can be is built from these.
public enum MacroOp: Equatable, Sendable {
    /// A raw key going down or up, by USB keyboard usage.
    case key(usage: Int, down: Bool)
    case text(String)
    /// A mouse button going down or up. `clickState` is which click of a double or triple click this is (1 for a lone press).
    case mouse(MacroMouseButton, down: Bool, clickState: Int)
    case scroll(x: Int, y: Int)
    /// One of Perch's ordinary actions, run as a press and release.
    case action(ActionSpec)
    case wait(ms: Int)
}

/// What a macro is holding down right now, so it can always be let go.
struct MacroHeld: Equatable {
    enum Item: Equatable { case key(Int), mouse(MacroMouseButton) }
    private(set) var items: [Item] = []

    var isEmpty: Bool { items.isEmpty }

    mutating func note(_ op: MacroOp) {
        switch op {
        case .key(let usage, let down):
            items.removeAll { $0 == .key(usage) }
            if down { items.append(.key(usage)) }
        case .mouse(let button, let down, _):
            items.removeAll { $0 == .mouse(button) }
            if down { items.append(.mouse(button)) }
        default: break
        }
    }

    /// The operations that let go of everything held, last pressed first.
    func releaseOps() -> [MacroOp] {
        items.reversed().map { item in
            switch item {
            case .key(let usage): return .key(usage: usage, down: false)
            case .mouse(let button): return .mouse(button, down: false, clickState: 1)
            }
        }
    }

    mutating func clear() { items.removeAll() }
}

/// A moment in a planned run.
public struct MacroTimedOp: Equatable, Sendable {
    public var atMs: Int
    public var op: MacroOp
    public init(atMs: Int, op: MacroOp) { self.atMs = atMs; self.op = op }
}

/// What the control that started the macro is doing, for planning a run without a real button.
public enum MacroControl: Equatable, Sendable {
    /// A wheel notch or gesture: pressed and gone. Nothing is held.
    case instant
    /// Pressed at 0 and let go at `releasedAtMs` (nil: never let go).
    case held(releasedAtMs: Int?)
}

public enum MacroPlanner {
    /// Whether an action can be a step: one of the allowed kinds, with what it needs filled in.
    public static func isPlayable(_ spec: ActionSpec) -> Bool {
        guard MacroStep.allowedActionKinds.contains(spec.kind) else { return false }
        func filled(_ s: String?) -> Bool { !(s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        switch spec.kind {
        case .shortcut: return spec.translatedForMac.keyCode != nil
        case .system: return filled(spec.systemAction)
        case .media: return filled(spec.mediaKey)
        case .launch, .typeText: return filled(spec.target)
        case .mouseClick: return true
        case .scrollStep: return ["up", "down", "left", "right"].contains(spec.direction ?? "")
        default: return false
        }
    }

    /// The operations for one step. A step Perch does not understand, or cannot play, gives none.
    public static func ops(for step: MacroStep) -> [MacroOp] {
        switch step.content {
        case .key(let usage, let action):
            guard MacroLimits.usageRange.contains(usage) else { return [] }
            switch action {
            case .tap: return [.key(usage: usage, down: true), .key(usage: usage, down: false)]
            case .down: return [.key(usage: usage, down: true)]
            case .up: return [.key(usage: usage, down: false)]
            }
        case .text(let text):
            return text.isEmpty ? [] : [.text(text)]
        case .wait(let ms):
            return [.wait(ms: min(max(ms, MacroLimits.minWaitMilliseconds), MacroLimits.maxWaitMilliseconds))]
        case .mouse(let button, let action, let count):
            switch action {
            case .click:
                let n = min(max(count, 1), MacroLimits.maxClickCount)
                return (1...n).flatMap { [MacroOp.mouse(button, down: true, clickState: $0), .mouse(button, down: false, clickState: $0)] }
            case .down: return [.mouse(button, down: true, clickState: 1)]
            case .up: return [.mouse(button, down: false, clickState: 1)]
            }
        case .scroll(let x, let y):
            let limit = MacroLimits.maxScrollLines
            let cx = min(max(x, -limit), limit), cy = min(max(y, -limit), limit)
            return cx == 0 && cy == 0 ? [] : [.scroll(x: cx, y: cy)]
        case .action(let spec):
            return isPlayable(spec) ? [.action(spec)] : []
        case .unknown:
            return []
        }
    }

    /// The same operations as `pass`, each with the (zero-based) number of the step it came from, so a caller can say which step is playing.
    public static func passSteps(_ macro: PerchMacro) -> [(step: Int, op: MacroOp)] {
        macro.steps.prefix(MacroLimits.maxSteps).enumerated().flatMap { index, step in ops(for: step).map { (step: index, op: $0) } }
    }

    /// One pass through the steps, exactly as written. Anything a pass leaves held stays held through the next passes of the same
    /// run; it is let go, last pressed first, only when the whole run ends or is cancelled (see `MacroHeld` and `MacroRun`).
    public static func pass(_ macro: PerchMacro) -> [MacroOp] {
        macro.steps.prefix(MacroLimits.maxSteps).flatMap { ops(for: $0) }
    }

    /// The whole run laid out in time, without playing anything: every operation and when it happens, from the press at 0. A second
    /// press at `stopAtMs` (a toggle's next press, or a press with "if running: stop") ends it there. The loop rules, the 10 ms
    /// floor, the 10 minute cap and the final release all come out here exactly as they do in `MacroScheduler`.
    public static func timeline(_ macro: PerchMacro, control: MacroControl = .instant, stopAtMs: Int? = nil) -> [MacroTimedOp] {
        let cap = MacroLimits.maxRunMilliseconds
        let ops = pass(macro)
        guard !ops.isEmpty else { return [] }
        var out: [MacroTimedOp] = []
        var held = MacroHeld()
        var loop = MacroLoop(macro)
        var t = 0

        func controlHeld(at time: Int) -> Bool {
            switch control {
            case .instant: return false
            case .held(let released): return released.map { time < $0 } ?? true
            }
        }
        /// Spend `ms`; false if the run ended before it was over (a stop or the cap), with `t` at the moment it ended.
        func spend(_ ms: Int) -> Bool {
            var end = t + ms
            if end > cap { end = cap }
            if let stop = stopAtMs, end > stop { t = max(stop, t); return false }
            t = end
            return t < cap
        }
        func emit(_ op: MacroOp) { out.append(MacroTimedOp(atMs: t, op: op)); held.note(op) }

        run: while true {
            for op in ops {
                if t >= cap || (stopAtMs.map { t >= $0 } ?? false) { break run }
                if case .wait(let ms) = op { if !spend(ms) { break run } } else { emit(op) }
            }
            switch loop.passFinished(elapsedMs: t, controlHeld: controlHeld(at: t)) {
            case .finished: break run
            case .again(let gap): if !spend(gap) { break run }
            }
        }
        for op in held.releaseOps() { out.append(MacroTimedOp(atMs: t, op: op)) }
        return out
    }
}

/// What happens after each pass of a macro: another pass after a pause, or the end.
public struct MacroLoop: Equatable, Sendable {
    public enum Ending: String, Equatable, Sendable { case completed, timeLimit }
    public enum Next: Equatable, Sendable {
        case again(gapMs: Int)
        case finished(Ending)
    }

    private let mode: MacroMode
    private let repeatCount: Int
    private let gapMs: Int
    public private(set) var passes = 0

    public init(_ macro: PerchMacro) {
        mode = macro.mode
        repeatCount = min(max(macro.repeatCount, 1), MacroLimits.maxRepeatCount)
        gapMs = min(max(macro.gapMs, 0), MacroLimits.maxGapMilliseconds)
    }

    /// A pass has just finished, `elapsedMs` into the run. `controlHeld` is whether the control that started it is still held.
    /// `once` stops. `repeatWhileHeld` goes again while held, so letting go finishes the pass it is in. `toggle` goes on until it is
    /// stopped from outside. `repeatCount` plays its count. The pause between passes is never under 10 ms, and a run never
    /// goes past 10 minutes.
    public mutating func passFinished(elapsedMs: Int, controlHeld: Bool) -> Next {
        passes += 1
        if elapsedMs >= MacroLimits.maxRunMilliseconds { return .finished(.timeLimit) }
        let gap = max(gapMs, MacroLimits.minLoopGapMilliseconds)
        switch mode {
        case .once: return .finished(.completed)
        case .repeatWhileHeld: return controlHeld ? .again(gapMs: gap) : .finished(.completed)
        case .toggle: return .again(gapMs: gap)
        case .repeatCount: return passes >= repeatCount ? .finished(.completed) : .again(gapMs: gap)
        }
    }
}

// MARK: - Playing

/// Does the real work of one operation. The app's runner posts input events; a test's runner just records them. One runner is made
/// for each run, so it can keep what only that run needs (such as which modifier keys it holds).
public protocol MacroRunner: AnyObject {
    func perform(_ op: MacroOp)
}

/// Time, so a test can run a ten-minute macro in an instant.
public protocol MacroClock: Sendable {
    var nowMs: Int { get }
    func sleep(milliseconds: Int) async throws
}

public struct SystemMacroClock: MacroClock {
    public init() {}
    public var nowMs: Int { Int(ProcessInfo.processInfo.systemUptime * 1000) }
    public func sleep(milliseconds: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(milliseconds, 0)) * 1_000_000)
    }
}

/// What pressing a macro's control did.
public enum MacroStart: Equatable, Sendable {
    case started
    /// It was playing; it began again from the top.
    case restarted
    /// It was playing, and this press stopped it.
    case stopped
    /// It was playing, and this press was ignored.
    case ignored
    /// None of its steps can play.
    case empty
    /// Eight macros are already playing.
    case busy
}

/// How a run ended.
public enum MacroEnding: String, Equatable, Sendable {
    /// It played to the end (its mode said it was done).
    case completed
    /// Something stopped it: the Stop button, a second press, Pause, sleep, a restart, or an API cancel.
    case stopped
    /// It reached the 10 minute cap.
    case timeLimit
}

/// What a finished run says about itself. Never anything about its steps.
public struct MacroRunSummary: Equatable, Sendable {
    public var ending: MacroEnding
    /// Whole passes through the steps.
    public var passes: Int
    public var durationMs: Int
    public init(ending: MacroEnding, passes: Int, durationMs: Int) { self.ending = ending; self.passes = passes; self.durationMs = durationMs }
}

/// Listens to one run: which step is playing, and how it ended. The API's macro jobs use it. `onEnd` is called once, after the run has let go of
/// everything it held, on the run's own task (never on the thread that reads input), so it may be slow but must not block for long.
public final class MacroRunObserver: @unchecked Sendable {
    /// `step` is 1-based, `of` the number of steps, `type` the step's type word (`key`, `wait`...): never its contents.
    public let onStep: (_ step: Int, _ of: Int, _ type: String) -> Void
    public let onEnd: (MacroRunSummary) -> Void
    public init(onStep: @escaping (Int, Int, String) -> Void = { _, _, _ in }, onEnd: @escaping (MacroRunSummary) -> Void) { self.onStep = onStep; self.onEnd = onEnd }
}

/// One macro playing. Holds what it has pressed, so cancelling it can let go of that straight away, from any thread.
final class MacroRun: @unchecked Sendable {
    let token = UUID()
    let macro: PerchMacro
    let owner: String?
    let runner: MacroRunner
    let observer: MacroRunObserver?

    private let lock = NSLock()
    private var running: Task<Void, Never>?
    private var held = MacroHeld()
    private var cancelled = false
    private var controlDown: Bool

    init(macro: PerchMacro, owner: String?, controlHeld: Bool, runner: MacroRunner, observer: MacroRunObserver? = nil) {
        self.macro = macro; self.owner = owner; self.controlDown = controlHeld; self.runner = runner; self.observer = observer
    }

    var task: Task<Void, Never>? {
        get { lock.lock(); defer { lock.unlock() }; return running }
        set { lock.lock(); running = newValue; lock.unlock() }
    }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    var controlHeld: Bool { lock.lock(); defer { lock.unlock() }; return controlDown }
    func controlReleased() { lock.lock(); controlDown = false; lock.unlock() }

    /// Do one operation, unless the run has been cancelled. Done under the lock, so a cancel can never let go of a key
    /// before the press that it is letting go of has been sent.
    func perform(_ op: MacroOp) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { return false }
        runner.perform(op)
        held.note(op)
        return true
    }

    /// Stop now, from any thread: let go of everything held, before this returns, and wake the task if it is waiting.
    func cancel() {
        lock.lock()
        if !cancelled {
            cancelled = true
            for op in held.releaseOps() { runner.perform(op) }
            held.clear()
        }
        let waiting = running
        lock.unlock()
        waiting?.cancel()
    }
}

/// Plays macros: up to eight at once, each on its own task and never on the thread that reads input. It decides what a press does to
/// a macro that is already playing, loops it by `MacroLoop`, ends it after ten minutes, and lets go of everything it pressed
/// however the run ends. The only thing it knows about the real world is the runner and the clock it is given.
///
/// What it logs is only that a macro started, finished or stopped, with the first eight characters of its id. Never a step, a key
/// or a piece of text.
public final class MacroScheduler: @unchecked Sendable {
    private let clock: MacroClock
    private let makeRunner: () -> MacroRunner
    private let log: (String) -> Void
    private let onChange: () -> Void
    private let lock = NSLock()
    private var runs: [String: MacroRun] = [:]

    public init(clock: MacroClock = SystemMacroClock(), makeRunner: @escaping () -> MacroRunner,
                log: @escaping (String) -> Void = { _ in }, onChange: @escaping () -> Void = {}) {
        self.clock = clock; self.makeRunner = makeRunner; self.log = log; self.onChange = onChange
    }

    private func key(_ id: String) -> String { id.lowercased() }

    public var runningIDs: Set<String> { lock.lock(); defer { lock.unlock() }; return Set(runs.keys) }
    public func isRunning(_ id: String) -> Bool { lock.lock(); defer { lock.unlock() }; return runs[key(id)] != nil }

    /// The control bound to `macro` went down (or, for a wheel notch or gesture, fired). `owner` names the control, so letting go of
    /// it can end a repeat-while-held loop; `instant` is for controls that are never held.
    @discardableResult
    public func press(_ macro: PerchMacro, owner: String?, instant: Bool, observer: MacroRunObserver? = nil) -> MacroStart {
        guard !MacroPlanner.pass(macro).isEmpty else { return .empty }
        let id = key(macro.id)
        var outcome = MacroStart.started
        var previous: MacroRun?
        let run = MacroRun(macro: macro, owner: owner, controlHeld: owner != nil && !instant, runner: makeRunner(), observer: observer)

        lock.lock()
        if let existing = runs[id] {
            if macro.mode == .toggle || macro.ifRunning == .stop {
                runs[id] = nil
                lock.unlock()
                existing.cancel()
                log("macro stopped \(macro.shortID)")
                onChange()
                return .stopped
            }
            if macro.ifRunning == .ignore { lock.unlock(); return .ignored }
            previous = existing
            outcome = .restarted
        } else if runs.count >= MacroLimits.maxConcurrent {
            lock.unlock()
            log("macro \(macro.shortID) not started: \(MacroLimits.maxConcurrent) are already playing")
            return .busy
        }
        runs[id] = run
        let before = previous?.task
        run.task = Task.detached { [self] in await execute(run, id: id, after: before) }
        lock.unlock()

        previous?.cancel()
        onChange()
        return outcome
    }

    /// The control `owner` was let go. A repeat-while-held macro it started finishes the pass it is in and ends.
    public func release(owner: String) {
        lock.lock(); let mine = runs.values.filter { $0.owner == owner }; lock.unlock()
        for run in mine { run.controlReleased() }
    }

    /// Stop one macro now.
    public func stop(macroID: String) {
        lock.lock(); let run = runs.removeValue(forKey: key(macroID)); lock.unlock()
        guard let run else { return }
        run.cancel()
        log("macro stopped \(run.macro.shortID)")
        onChange()
    }

    /// Stop everything now, and let go of every key and button before this returns. Used by Pause, sleep, quit and "Stop all macros".
    public func stopAll() {
        lock.lock(); let all = Array(runs.values); runs.removeAll(); lock.unlock()
        guard !all.isEmpty else { return }
        for run in all { run.cancel(); log("macro stopped \(run.macro.shortID)") }
        onChange()
    }

    /// Wait until nothing is playing. For tests.
    public func waitUntilIdle() async {
        while true {
            let (tasks, empty) = snapshot()
            if empty { return }
            for task in tasks { await task.value }
            await Task.yield()
        }
    }

    private func snapshot() -> ([Task<Void, Never>], Bool) {
        lock.lock(); defer { lock.unlock() }
        return (runs.values.compactMap(\.task), runs.isEmpty)
    }

    /// Take a finished run out of the list, unless a restart has already put a newer one in its place.
    private func remove(_ run: MacroRun, id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard runs[id]?.token == run.token else { return false }
        runs[id] = nil
        return true
    }

    // MARK: One run

    private func execute(_ run: MacroRun, id: String, after previous: Task<Void, Never>?) async {
        if let previous { await previous.value }     // a restart waits for the old run to have let go of everything
        let cap = MacroLimits.maxRunMilliseconds
        let planned = MacroPlanner.passSteps(run.macro)
        let stepCount = min(run.macro.steps.count, MacroLimits.maxSteps)
        var loop = MacroLoop(run.macro)
        var timedOut = false
        let start = clock.nowMs
        func elapsed() -> Int { clock.nowMs - start }
        if !run.isCancelled { log("macro started \(run.macro.shortID)") }
        var announced = -1                              // the step last reported to the observer

        play: while !run.isCancelled {
            announced = -1
            for (stepIndex, op) in planned {
                if run.isCancelled { break play }
                if elapsed() >= cap { timedOut = true; break play }
                if stepIndex != announced, let observer = run.observer {
                    announced = stepIndex
                    observer.onStep(stepIndex + 1, stepCount, MacroScheduler.typeWord(run.macro.steps[stepIndex]))
                }
                if case .wait(let ms) = op {
                    do { try await clock.sleep(milliseconds: min(ms, cap - elapsed())) } catch { break play }
                } else if case .text(let text) = op, text.count > MacroLimits.textChunk {
                    // Long text goes in pieces, so stopping the macro never has to wait for all of it to be typed.
                    var rest = Substring(text)
                    while !rest.isEmpty {
                        let piece = rest.prefix(MacroLimits.textChunk)
                        rest = rest.dropFirst(MacroLimits.textChunk)
                        if !run.perform(.text(String(piece))) { break play }
                    }
                } else if !run.perform(op) { break play }
            }
            switch loop.passFinished(elapsedMs: elapsed(), controlHeld: run.controlHeld) {
            case .finished(let ending):
                timedOut = ending == .timeLimit
                break play
            case .again(let gap):
                do { try await clock.sleep(milliseconds: min(gap, max(cap - elapsed(), 0))) } catch { break play }
            }
        }

        let stopped = run.isCancelled
        run.cancel()          // lets go of anything still held (the end of the run: lets go of whatever is still held, last pressed first)

        let removed = remove(run, id: id)
        if !stopped { log(timedOut ? "macro stopped \(run.macro.shortID) (time limit)" : "macro finished \(run.macro.shortID)") }
        if removed { onChange() }
        // Told last, so a listener knows every key and button is up.
        run.observer?.onEnd(MacroRunSummary(ending: timedOut ? .timeLimit : (stopped ? .stopped : .completed), passes: loop.passes, durationMs: elapsed()))
    }

    /// The type word of a step for progress (`key`, `wait`...): never its contents.
    static func typeWord(_ step: MacroStep) -> String {
        switch step.content {
        case .key: return "key"
        case .text: return "text"
        case .wait: return "wait"
        case .mouse: return "mouse"
        case .scroll: return "scroll"
        case .action: return "action"
        case .unknown: return "unknown"
        }
    }
}
