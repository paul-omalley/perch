import AppKit
import CoreGraphics
import Foundation
import RemapperCore

/// Plays macros for real. The scheduling (what a press does to a macro already playing, the loop modes, the 10 minute cap, letting go
/// of everything at the end) is `MacroScheduler` in the core; this gives it a runner that posts real input and a way to tell the
/// settings window what is running.
///
/// Macros play on their own tasks, never on the thread that reads input, so a long macro cannot hold up a mouse. Every event a macro
/// posts goes through `ActionRunner`, which tags it so Perch's own tap ignores it (a macro cannot trigger a binding, so it cannot
/// start another macro). Nothing about a macro's steps is ever logged: only that one started, finished or stopped, by the first
/// eight characters of its id.
final class MacroPlayer: ObservableObject {
    static let shared = MacroPlayer()

    /// The macros playing now (lower-case ids).
    @Published private(set) var running: Set<String> = []

    /// Whether Perch is acting on input right now (not paused, not probing). Set by the app. While it is false nothing starts.
    var isAllowed: () -> Bool = { true }

    /// What makes the runner for each run. The self-test swaps in one that only writes things down, so it can check a macro
    /// without sending any input.
    nonisolated(unsafe) static var runnerFactory: () -> MacroRunner = { MacroEventRunner() }

    private var scheduler: MacroScheduler!

    private init() {
        scheduler = MacroScheduler(
            makeRunner: { MacroPlayer.runnerFactory() },
            log: { Log.info($0) },
            onChange: { [weak self] in
                DispatchQueue.main.async { guard let self else { return }; self.running = self.scheduler.runningIDs }
            })
        // Everything held is let go when the Mac sleeps, the session goes to another user, or Perch quits.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willPowerOffNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.stopAll() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopAll()
        }
    }

    func isRunning(_ id: String) -> Bool { running.contains(id.lowercased()) }

    /// What is playing right now (lower-case ids), straight from the scheduler. `running` follows it a moment later, on the main thread.
    var runningNow: Set<String> { scheduler.runningIDs }

    /// A control bound to `macro` went down or fired. `owner` names the control so letting go of it ends a held loop.
    @discardableResult
    func start(_ macro: PerchMacro, owner: String?, instant: Bool) -> MacroStart {
        guard isAllowed() else { return .ignored }
        return scheduler.press(macro, owner: owner, instant: instant)
    }

    /// Whether Perch will start a macro now (it is not paused). The API checks this before it makes a job.
    var canStart: Bool { isAllowed() }

    /// The API runs a macro as a job: no control owns it, so it plays once as a wheel notch would, and `observer` hears which step is playing and how it ended.
    @discardableResult
    func start(_ macro: PerchMacro, observer: MacroRunObserver) -> MacroStart {
        guard isAllowed() else { return .ignored }
        return scheduler.press(macro, owner: nil, instant: true, observer: observer)
    }

    /// The control `owner` was let go.
    func release(owner: String) { scheduler.release(owner: owner) }

    func stop(_ id: String) { scheduler.stop(macroID: id) }

    /// Stop every macro now, and let go of every key and button they hold, before this returns.
    func stopAll() { scheduler.stopAll() }
}

/// Posts the operations of one run as real events. One of these is made for each run, so the modifier keys a macro holds are its own.
final class MacroEventRunner: MacroRunner {
    /// The modifier usages (0xE0 to 0xE7) this run is holding, so Shift stays on until both Shift keys are up.
    private var heldModifiers = Set<Int>()

    func perform(_ op: MacroOp) {
        switch op {
        case .key(let usage, let down): key(usage, down: down)
        case .text(let text): ActionRunner.typeText(text)
        case .mouse(let button, let down, let clickState):
            ActionRunner.postMouseClick(button: button.number, down: down, clickState: clickState)
        case .scroll(let x, let y): ActionRunner.postScrollLines(x: x, y: y)
        case .action(let spec): run(spec)
        case .wait: break
        }
    }

    private var modifierFlags: CGEventFlags {
        var f: CGEventFlags = []
        for usage in heldModifiers {
            switch usage {
            case 0xE0, 0xE4: f.insert(.maskControl)
            case 0xE1, 0xE5: f.insert(.maskShift)
            case 0xE2, 0xE6: f.insert(.maskAlternate)
            case 0xE3, 0xE7: f.insert(.maskCommand)
            default: break
            }
        }
        return f
    }

    private func key(_ usage: Int, down: Bool) {
        // Caps Lock is a switch, not a key that can be held, so a synthetic press of it does nothing useful.
        guard usage != 0x39, let code = MacKeys.macKeyCode(forUsage: usage) else { return }
        let isModifier = MacKeys.isModifier(UInt16(usage))
        if isModifier { if down { heldModifiers.insert(usage) } else { heldModifiers.remove(usage) } }
        ActionRunner.postKey(keyCode: Int(code), flags: modifierFlags, down: down, modifierKey: isModifier)
    }

    /// An ordinary Perch action as one step. Only the kinds a macro may run; anything else is ignored here too, so even a
    /// hand-edited file cannot make a macro run a shell command or another macro.
    private func run(_ spec: ActionSpec) {
        guard MacroPlanner.isPlayable(spec) else { return }
        let spec = spec.translatedForMac
        switch spec.kind {
        case .shortcut:
            guard let code = spec.keyCode else { return }
            ActionRunner.postKey(keyCode: code, modifiers: spec.modifiers, down: true)
            ActionRunner.postKey(keyCode: code, modifiers: spec.modifiers, down: false)
        case .mouseClick:
            let button = spec.button ?? 0
            if spec.clickCount == 2 {
                ActionRunner.postDoubleClick(button: button)
            } else {
                ActionRunner.postMouseClick(button: button, down: true)
                ActionRunner.postMouseClick(button: button, down: false)
            }
        case .media:
            if let key = spec.mediaKey { ActionRunner.postMediaKey(key) }
        case .typeText:
            if let text = spec.target { ActionRunner.typeText(text) }
        case .scrollStep:
            if let direction = spec.direction { ActionRunner.postScrollStep(direction) }
        // These two touch the main thread's own state (windows, the workspace), so they are handed to it and the macro goes on.
        // Add a wait after one if the next step depends on it having finished.
        case .system:
            if let name = spec.systemAction { DispatchQueue.main.async { SystemActions.run(name) } }
        case .launch:
            if let target = spec.target { DispatchQueue.main.async { ActionRunner.open(target) } }
        default:
            break
        }
    }
}
