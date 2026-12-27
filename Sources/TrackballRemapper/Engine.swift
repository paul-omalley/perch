import AppKit
import RemapperCore

/// Ties everything together. All entry points run on the main thread (HID
/// callbacks, the event tap and the timer are all scheduled on the main run
/// loop), so there is no locking.
///
/// Flow for an `effects` binding, which mirrors Logi's Spotlight Effects:
///
///   button down -> gate starts, pointer freezes (highlightFirst)
///   moved > 20 counts, or held > 0.5 s -> gate opens, effect starts
///   every 20 ms -> queued raw motion is applied and the effect moves
///   button up -> fade out (or freeze), or if it never opened: click / double press
///   double press -> cycle to the next selected effect
final class Engine {
    enum Mode { case run, probe }

    var mode: Mode = .run {
        didSet { if mode != oldValue { onActiveChanged?() } }
    }
    var enabled = true {
        didSet {
            if !enabled { cancelEverything() }
            if enabled != oldValue { onActiveChanged?() }
        }
    }
    /// Whether Perch is acting on input (not paused, not probing) changed. The trackpad reader starts and stops with it.
    var onActiveChanged: (() -> Void)?
    /// Perch is paused or probing: bindings are not run.
    var isActive: Bool { mode == .run && enabled }
    /// Shown briefly in the menu bar (effect name, warnings).
    var onFlash: ((String) -> Void)?

    private(set) var config: AppConfig {
        didSet { resolvedCache.removeAll(); refreshEffective() }
    }

    // The effect, slow-pointer and scroll-mode settings for the mouse in use: its own if it has
    // them, else the shared ones. Kept ready, since some are read for every movement.
    private var effects = EffectSettings()
    private var pointerSpeedSettings = PointerSpeedSettings()
    private var scrollSettings = ScrollSettings()

    private func refreshEffective() {
        effects = config.effects(for: activeDevice)
        pointerSpeedSettings = config.pointerSpeed(for: activeDevice)
        scrollSettings = config.scroll(for: activeDevice)
        // How a held button starts an effect, for this mouse. Never changed in the middle of a press.
        if !gate.isDown {
            gate.config = config.gate(for: activeDevice)
            toggle.window = gate.config.toggleClickWindow
        }
    }

    // Which bindings apply right now: those for the mouse that last sent something, in the
    // app that is in front. Looked up per event, so cached per context.
    private(set) var activeDevice: DeviceKind? { didSet { if activeDevice != oldValue { refreshEffective() } } }
    /// When the active device last did something. A scroll counts as its own only shortly after.
    private var lastDeviceActivity: TimeInterval = 0
    var frontmostApp: String? = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
        didSet { resolvedCache.removeAll(keepingCapacity: true) }
    }
    /// A mouse button we are holding down on the user's behalf (a button remapped to a click).
    /// Real movement while it is held has to arrive as drags, or dragging would not work.
    private var heldSyntheticButton: Int?
    private var resolvedCache: [BindingScope: ResolvedBindings] = [:]
    /// The binding each held control went down with, so its release (and a held shortcut's
    /// key-up) runs the same action even if the app in front changed in between.
    private var pressedBindings: [Trigger: ButtonBinding] = [:]
    /// Chord-starting buttons that are down, and whether a second button has used them. Their own action waits for the release.
    private var waitingStarters: [Trigger: (binding: ButtonBinding, used: Bool, modified: Bool)] = [:]
    /// Mouse buttons whose press we swallowed, so the matching release is swallowed too.
    private var swallowedDown: Set<Int> = []
    private let gate: ActivationGate
    /// Toggle mode: one click on/off, double click cycles the effect.
    private let toggle: ToggleClickDetector
    private var motion = MotionAccumulator()
    private var timer: DispatchSourceTimer?

    /// The effects trigger currently held, if any.
    private var activeTrigger: Trigger?
    private var heldShortcuts: [Trigger: ActionSpec] = [:]
    private var effectIndex = 0
    private var session: OverlaySession?
    private var captureToken = 0
    private var position = CGPoint.zero

    private(set) var frozen = false

    // Slow-pointer ("sniper") mode: the tap swallows each pointer move and re-posts it
    // scaled down, carrying the fractional remainder so slow movement never stalls.
    private(set) var slowFactor = 1.0
    var isSlow: Bool { slowFactor < 1 }
    private var slow = SlowPointer()
    private var lastElecomMotion: TimeInterval = 0

    // Scroll mode: the ball scrolls instead of moving the pointer.
    private(set) var scrollModeActive = false
    private var scrollConverter = ScrollConverter()
    private var scrollHeld = false
    private var lastBallMove: TimeInterval = 0
    private var scrollCounts = MotionAccumulator()
    private var scrollTimer: DispatchSourceTimer?
    private var scrollPhaseOpen = false
    private var lastScrollOutput: TimeInterval = 0
    private var displayRects: [CGRect] = []
    private var slowOffDebug = 0
    /// Diagnostics for the slow-pointer path: logs the first events of each slow period.
    private var slowDebugBudget = 0
    private var ownMovesSeen = 0
    /// Only slow movement that closely follows a raw report from an ELECOM device.
    /// The tap cannot tell which device moved, and this keeps slow mode from also
    /// slowing a trackpad or another mouse.
    private static let deviceCorrelationWindow: TimeInterval = 0.15
    private var frozenAt: TimeInterval = 0

    /// Keys that dismiss a frozen effect, the same set Logi registers as hotkeys:
    /// Return, Space, Esc, Delete and the four arrows.
    private static let freezeDismissKeys: Set<Int> = [36, 49, 53, 51, 123, 124, 125, 126]

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // Probe-mode motion statistics: raw counts from the mouse versus how far the
    // cursor was told to move, so the effect of a pointer-speed change is a number.
    private var statCounts = 0.0
    private var statCursor = 0.0
    private var statSince: TimeInterval = 0

    /// F13, F14, F15, F16, F17, F18, F19, F20.
    private static let probeKeyCodes: Set<Int> = [105, 107, 113, 106, 64, 79, 80, 90]

    /// The magnifier's zoom was changed with the wheel while it was up, for the mouse (or trackpad) in use: the app saves it as that setting.
    var onMagnificationChanged: ((Double, DeviceKind?) -> Void)?

    var currentEffect: EffectKind {
        let list = effects.cycle(ringAlwaysOn: config.ring.alwaysOn)
        return list[effectIndex % list.count]
    }

    /// The bindings in force for the current device and frontmost app.
    private var current: ResolvedBindings {
        let scope = BindingScope(device: activeDevice, app: frontmostApp)
        if config.modifierBindings?.isEmpty == false {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            var held: Set<String> = []
            if flags.contains(.maskControl) { held.insert("control") }
            if flags.contains(.maskAlternate) { held.insert("option") }
            if flags.contains(.maskShift) { held.insert("shift") }
            if flags.contains(.maskCommand) { held.insert("command") }
            // Looked up each time rather than cached: the keys and buttons held change between presses.
            return config.resolved(device: activeDevice, app: frontmostApp, modifiers: held, holding: Set(waitingStarters.keys))
        }
        if let hit = resolvedCache[scope] { return hit }
        let r = config.resolved(device: activeDevice, app: frontmostApp)
        resolvedCache[scope] = r
        return r
    }

    /// Called for every report from an ELECOM device: remember which mouse is in use.
    func noteDevice(productID: Int) {
        lastDeviceActivity = now
        let device = DeviceKind.from(productID: productID)
        MomentumService.pointerDeviceActivity(device, from: self)
        if device != activeDevice {
            activeDevice = device
            Log.info("active device: \(device?.title ?? String(format: "unknown 0x%04X", productID))")
        }
    }

    /// Play a Haptic pulse's pattern on the devices that can. Set by the app, which owns the devices. Nil is an action that left the pattern to
    /// Perch: each device then plays one it has (`HapticPattern.playable`), not a fixed 17 an MX Master 4 cannot play.
    var onHaptic: ((Int?) -> Void)?

    func noteDevice(kind: DeviceKind) {
        lastDeviceActivity = now
        MomentumService.pointerDeviceActivity(kind, from: self)
        if kind != activeDevice {
            activeDevice = kind
            Log.info("active device: \(kind.title)")
        }
    }

    init(config: AppConfig) {
        self.config = config
        self.gate = ActivationGate(config: config.gate)
        self.toggle = ToggleClickDetector(window: config.gate.toggleClickWindow)
        refreshEffective()
        refreshDisplays()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.screensChanged() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.frontmostApp = app?.bundleIdentifier
            self?.resolvedCache.removeAll(keepingCapacity: true)
            // Another app came forward (Command-Tab mid-hold): the ring is no longer about the app it opened over.
            if app?.bundleIdentifier != Bundle.main.bundleIdentifier { self?.closeRing("another app came forward") }
        }
        // A held button's release can be lost across sleep, so start clean.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Log.info("woke from sleep; resetting state")
            self?.cancelEverything()
        }
    }

    /// Apply edited settings without disturbing anything currently running (an
    /// effect on screen, slow mode, scroll mode), unless the bindings themselves
    /// changed, in which case state is reset so nothing is left half-active.
    func apply(config newConfig: AppConfig) {
        let bindingsChanged = newConfig.bindings != config.bindings || newConfig.profiles != config.profiles
        if bindingsChanged { cancelEverything() }
        config = newConfig
        effectIndex = min(effectIndex, max(effects.cycle(ringAlwaysOn: newConfig.ring.alwaysOn).count - 1, 0))
    }

    /// Replace the whole configuration and reset all state (used by "Reload config").
    func update(config newConfig: AppConfig) {
        cancelEverything()
        config = newConfig
        gate.config = newConfig.gate
        toggle.window = newConfig.gate.toggleClickWindow
        effectIndex = 0
    }

    // MARK: Triggers (from HID, and from the tap for key triggers)

    func trigger(_ trigger: Trigger, down: Bool) {
        guard mode == .run, enabled else { return }
        if !down, let waiting = waitingStarters.removeValue(forKey: trigger) {
            if !waiting.used {
                ActionRunner.ignoreHeldModifiers = waiting.modified
                perform(waiting.binding.action, trigger: trigger, down: true); perform(waiting.binding.action, trigger: trigger, down: false)
                ActionRunner.ignoreHeldModifiers = false
            }
            return
        }
        let binding: ButtonBinding
        if down {
            guard let b = current.binding(for: trigger) ?? Engine.defaultBinding(for: trigger) else { return }
            // A button that completes a chord runs at once, even if it also starts another.
            if let hold = config.chordHold(for: trigger, device: activeDevice, app: frontmostApp, holding: Set(waitingStarters.keys)) {
                waitingStarters[hold]?.used = true
            } else if trigger.kind == .hidBit, config.chordStarters(device: activeDevice, app: frontmostApp).contains(trigger) {
                waitingStarters[trigger] = (b, false, config.resolved(device: activeDevice, app: frontmostApp).binding(for: trigger)?.action != b.action
                    && config.modifierBindings?.contains(where: { $0.trigger == trigger && $0.action == b.action }) == true)
                return
            }
            pressedBindings[trigger] = b
            binding = b
        } else {
            guard let b = pressedBindings.removeValue(forKey: trigger) ?? current.binding(for: trigger)
                    ?? Engine.defaultBinding(for: trigger) else { return }
            binding = b
        }
        Log.info("button \(trigger.kind) \(trigger.value) \(down ? "down" : "up") -> \(binding.action.kind.rawValue)")
        // An action from a modifier entry is not sent with the keys that chose it.
        if down, config.modifierBindings?.contains(where: { $0.trigger == trigger && $0.action == binding.action }) == true,
           config.resolved(device: activeDevice, app: frontmostApp).binding(for: trigger)?.action != binding.action {
            ActionRunner.ignoreHeldModifiers = true
        }
        perform(binding.action, trigger: trigger, down: down)
        ActionRunner.ignoreHeldModifiers = false
    }

    /// A Logitech control that has been taken over (diverted) but has no binding in the
    /// current app still has to do its normal job, so it is replayed as the ordinary click.
    private static func defaultBinding(for trigger: Trigger) -> ButtonBinding? {
        guard trigger.kind == .control,
              let spec = ActionCatalog.entry(ControlDefaults.actionID(for: trigger))?.spec,
              spec.kind != .none else { return nil }
        return ButtonBinding(trigger, spec)
    }

    /// Carry out one action for a press (`down`) or release of `trigger`.
    private func perform(_ action: ActionSpec, trigger: Trigger, down: Bool) {
        let action = action.translatedForMac
        switch action.kind {
        case .effects:
            if (action.mode ?? .hold) == .toggle {
                if down { toggleClicked() }
            } else {
                down ? effectsDown(trigger) : effectsUp(trigger)
            }
        case .shortcut:
            guard let keyCode = action.keyCode else { return }
            if down, heldShortcuts[trigger] == nil {
                heldShortcuts[trigger] = action
                ActionRunner.postKey(keyCode: keyCode, modifiers: action.modifiers, down: true)
            } else if !down, let action = heldShortcuts.removeValue(forKey: trigger) {
                ActionRunner.postKey(keyCode: keyCode, modifiers: action.modifiers, down: false)
            }
        case .pointerSpeed:
            let factor = action.speedFactor ?? pointerSpeedSettings.factor
            switch action.mode ?? .hold {
            case .hold:
                setSlow(down ? factor : nil)
            case .toggle:
                if down { setSlow(isSlow ? nil : factor) }
            }
        case .scrollMode:
            switch action.mode ?? .hold {
            case .hold: setScrollMode(down); scrollHeld = down
            case .toggle: if down { setScrollMode(!scrollModeActive) }
            }
        case .system:
            switch action.systemAction {
            case "ringLens": DispatchQueue.main.async { down ? CursorRingService.shared.lensDown(from: trigger) : CursorRingService.shared.lensUp(from: trigger) }
            case "ringLensToggle": if down { DispatchQueue.main.async { CursorRingService.shared.lensToggle() } }
            case "cheatSheet":
                // A wheel notch has no release, so there it opens and closes.
                let holder = "\(trigger.kind.rawValue):\(trigger.value)", instant = !ActionsRingSpec.canOpen(from: trigger)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if instant { if down { CheatSheetService.shared.toggle() } }
                        else if down { CheatSheetService.shared.down(holder) }
                        else { CheatSheetService.shared.up(holder) }
                    }
                }
            case "cheatSheetToggle": if down { DispatchQueue.main.async { MainActor.assumeIsolated { CheatSheetService.shared.toggle() } } }
            case "pushToTalk", "pushToMute":
                let kind: MicHoldKind = action.systemAction == "pushToMute" ? .mute : .talk
                let holder = "\(trigger.kind.rawValue):\(trigger.value)"
                DispatchQueue.main.async { MainActor.assumeIsolated { down ? MicService.shared.down(kind, holder: holder) : MicService.shared.up(holder) } }
            default: if down, let name = action.systemAction { SystemActions.run(name) }
            }
        case .mouseClick:
            let button = action.button ?? 0
            if action.clickCount == 2 {
                if down { ActionRunner.postDoubleClick(button: button) }
            } else {
                heldSyntheticButton = down ? button : nil
                ActionRunner.postMouseClick(button: button, down: down)
            }
        case .media:
            if down, let key = action.mediaKey { ActionRunner.postMediaKey(key) }
        case .launch:
            if down, let target = action.target, !target.isEmpty { ActionRunner.open(target) }
        case .shell:
            if down, let command = action.target, !command.isEmpty { ActionRunner.runShell(command) }
        case .typeText:
            if down, let text = action.target, !text.isEmpty { ActionRunner.typeText(text) }
        case .scrollStep:
            if down, let direction = action.direction { ActionRunner.postScrollStep(direction) }
        case .gesture:
            if down { beginGesture(trigger, action.gesture ?? GestureSpec()) } else { endGesture(trigger) }
        case .press:
            if down { beginPress(trigger, action.press ?? PressSpec()) } else { endPress(trigger) }
        case .haptic:
            if down { onHaptic?(action.waveform) }
        case .macro:
            // A wheel notch has no release, so it is over as soon as it starts.
            runMacro(action, owner: trigger, down: down, instant: trigger.kind == .wheel)
        case .ring:
            if down { beginRing(trigger, action.ring ?? .optionsPlusDefaults) } else { endRing(trigger) }
        case .none, .passthrough:
            break
        }
    }

    // MARK: Macros

    /// A control bound to a macro. Going down starts it; letting go ends a repeat-while-held loop (it finishes the pass it is in).
    /// Controls that are never held (a wheel notch, a gesture) pass `instant`, and then there is no release to wait for. The macro
    /// plays on its own task, never here, so this returns at once.
    private func runMacro(_ action: ActionSpec, owner: Trigger?, down: Bool, instant: Bool) {
        let key = owner.map { "\($0.kind.rawValue):\($0.value)" }
        if !down {
            if let key, !instant { MacroPlayer.shared.release(owner: key) }
            return
        }
        switch config.resolveMacro(action) {
        case .found(let macro):
            if MacroPlayer.shared.start(macro, owner: instant ? nil : key, instant: instant) == .busy { onFlash?("Too many macros running") }
        case .notFound(let id):
            Log.info("macro not found (\(id.prefix(8)))")
            onFlash?(MacroLookup.notFoundTitle)
        case .unset:
            break
        }
    }

    // MARK: Actions Ring

    /// The ring that is open, the control holding it and the device it ticks on. At most one at a time.
    private var ringHold = ActionsRingHold()
    /// Play a hover tick (a haptic pattern) on the device whose button opened the ring. Set by the app, which owns the devices.
    var onRingTick: ((DeviceKind?, Int) -> Void)?
    /// The ring opened or its highlight changed (the session as it is now), or it closed (nil). For the window that draws it.
    var onRingChanged: ((ActionsRingSession?) -> Void)?
    /// Whether a device can play haptics, so a trackball's ring does not try to tick. Set by the app.
    var deviceHasHaptics: ((DeviceKind?) -> Bool)?

    /// The ring's button went down: open a ring at the pointer, on that screen. The pointer is not frozen or moved; slots
    /// are chosen by how far it travels from here. A second ring press while one is open is ignored.
    private func beginRing(_ trigger: Trigger, _ spec: ActionsRingSpec) {
        guard !ringHold.isOpen else { Log.info("actions ring: already open, this press is ignored"); return }
        let press = NSEvent.mouseLocation
        let visible = (OverlaySession.screen(containing: press) ?? NSScreen.main)?.visibleFrame
            ?? CGRect(x: press.x - 500, y: press.y - 500, width: 1000, height: 1000)
        let device = activeDevice
        let session = ActionsRingSession(spec: spec, press: press, visible: visible, startedAt: now,
                                         haptics: deviceHasHaptics?(device) ?? false)
        _ = ringHold.open(session, owner: trigger, device: device)
        Log.info("actions ring: opened (\(spec.slots.count) slots)")
        onRingChanged?(session)
    }

    /// The pointer moved while the ring is open. Watches only: the move itself is left alone.
    private func ringMoved(to point: CGPoint) {
        let events = ringHold.move(to: point, at: now)
        guard !events.isEmpty else { return }
        for event in events {
            switch event {
            case .highlight(let slot):
                // The slot and its kind only: a slot's contents (typed text, a command) may be private.
                let kind = slot.flatMap { s in ringHold.session.map { $0.spec.slots[s].kind.rawValue } } ?? "none"
                Log.info("actions ring: \(slot.map { "slot \($0) (\(kind))" } ?? "no slot")")
            case .tick(let waveform):
                onRingTick?(ringHold.device, waveform)
            }
        }
        onRingChanged?(ringHold.session)
    }

    /// The ring's button came up: close the ring, then run the highlighted slot as an instant press and release.
    private func endRing(_ trigger: Trigger) {
        // The tap sees a move before the cursor has made it, so the highlight can be one event behind: read where the pointer is now,
        // once, so the slot chosen is the one under it. Nothing is read when no ring is open or another control's ring is.
        if ringHold.isOpen, ringHold.owner == trigger { ringMoved(to: NSEvent.mouseLocation) }
        guard let outcome = ringHold.release(owner: trigger) else { return }
        onRingChanged?(nil)
        switch outcome {
        case .cancelled:
            Log.info("actions ring: cancelled")
        case .run(let slot, let action):
            guard let oneShot = ActionsRingSpec.oneShot(action) else {
                Log.info("actions ring: slot \(slot) (\(action.kind.rawValue)) cannot run from a ring")
                return
            }
            Log.info("actions ring: runs slot \(slot) (\(action.kind.rawValue))")
            fire(oneShot, allowMacro: true)
        }
    }

    /// A control's press was cut short (its device went away) and its release follows at once. If it holds the ring, that
    /// release cancels.
    func controlInterrupted(_ trigger: Trigger) {
        guard ringHold.interrupt(owner: trigger) else { return }
        Log.info("actions ring: its button's device went away")
        onRingChanged?(ringHold.session)
    }

    /// Close an open ring without running anything.
    private func closeRing(_ reason: String) {
        guard ringHold.close() else { return }
        Log.info("actions ring: closed (\(reason))")
        onRingChanged?(nil)
    }

    // MARK: Short and long press

    private struct PendingPress {
        var spec: PressSpec
        var longFired = false
        var timer: DispatchWorkItem
    }
    private var pendingPresses: [Trigger: PendingPress] = [:]

    private func beginPress(_ trigger: Trigger, _ spec: PressSpec) {
        guard pendingPresses[trigger] == nil else { return }
        // The long press runs as soon as the button has been held long enough, not on release.
        let timer = DispatchWorkItem { [weak self] in
            guard let self, var p = self.pendingPresses[trigger] else { return }
            p.longFired = true
            self.pendingPresses[trigger] = p
            Log.info("long press on \(trigger.value)")
            if let action = spec.longAction { self.fire(action) }
        }
        pendingPresses[trigger] = PendingPress(spec: spec, timer: timer)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(spec.longPressSeconds, 0.1), execute: timer)
    }

    private func endPress(_ trigger: Trigger) {
        guard let p = pendingPresses.removeValue(forKey: trigger) else { return }
        p.timer.cancel()
        guard !p.longFired else { return }
        Log.info("short press on \(trigger.value)")
        if let action = p.spec.shortAction { fire(action) }
    }

    private func cancelPresses() {
        for p in pendingPresses.values { p.timer.cancel() }
        pendingPresses.removeAll()
    }

    // MARK: Gestures

    /// The gesture button currently held, with its settings.
    private var gesture: (trigger: Trigger, spec: GestureSpec)?
    private var recognizer = GestureRecognizer()
    private var feedback: GestureFeedback?

    /// True once a swipe has run in the immediate (no trail) mode, so letting go afterwards
    /// is not mistaken for a tap. Each run re-arms the recogniser, so you can keep the button
    /// held and swipe again.
    private var gestureFired = false
    /// The direction that last ran, and when the ball last moved. Rolling on in the same
    /// direction does not run it again; a different direction does, and so does a pause.
    private var gestureLastDirection: GestureDirection?
    private var gestureLastMotion: TimeInterval = 0
    private static let gestureRepeatPause: TimeInterval = 0.25

    /// A mouse gesture without the trail reads its movement continuously: a swipe runs the moment it is long enough and keeps
    /// running at a steady pace while the movement goes on. Nil for a ball gesture, and for a mouse gesture with the trail
    /// (that one keeps the recogniser and runs on release).
    private var gestureStepper: GestureStepper?
    /// When the gesture button went down, so a mouse gesture can drop the click's own shift (the settle window).
    private var gestureBegan: TimeInterval = 0
    /// The device whose button is held: its haptic tick plays there, the same device rule the Actions Ring uses.
    private var gestureDevice: DeviceKind?

    private func beginGesture(_ trigger: Trigger, _ spec: GestureSpec) {
        guard gesture == nil else { return }
        gesture = (trigger, spec)
        gestureFired = false
        gestureLastDirection = nil
        let pressed = now
        gestureBegan = pressed
        gestureDevice = activeDevice
        recognizer = GestureRecognizer(threshold: spec.threshold)
        feedback = spec.showFeedback ? GestureFeedback(at: NSEvent.mouseLocation) : nil
        if spec.style == .mouse && !spec.showFeedback {
            var stepper = GestureStepper(threshold: spec.threshold)
            stepper.begin(at: pressed)
            gestureStepper = stepper
        } else {
            gestureStepper = nil
        }
        refreshPointerFreeze()
        if spec.style == .mouse {
            Log.info("gesture started (mouse, threshold \(Int(spec.threshold)), \(spec.showFeedback ? "on release" : "continuous"))")
        } else {
            Log.info("gesture started (threshold \(Int(spec.threshold)), \(spec.showFeedback ? "on release" : "immediate"))")
        }
    }

    private func gestureMoved(dx: Double, dy: Double) {
        guard let g = gesture else { return }
        let t = now
        if var stepper = gestureStepper {
            // The stepper drops the click's shift itself. A direction back means a swipe is due: run it, and tick once.
            let direction = stepper.move(dx: dx, dy: dy, at: t)
            gestureStepper = stepper
            guard let d = direction else { return }
            let action = g.spec.action(for: d)
            Log.info("gesture swipe \(d.rawValue) -> \(action?.kind.rawValue ?? "none") (continuous)")
            if let action {
                fire(action)
                gestureTick()
            }
            return
        }
        // A mouse gesture that keeps the trail still ignores the click's own shift: it is not part of the trail or the swipe.
        if g.spec.style == .mouse, t - gestureBegan < GestureStepper.defaultSettle { return }
        feedback?.addMovement(dx: dx, dy: dy)
        if t - gestureLastMotion > Engine.gestureRepeatPause { gestureLastDirection = nil }
        gestureLastMotion = t
        guard recognizer.move(dx: dx, dy: dy) else { return }
        let direction = recognizer.direction
        if g.spec.showFeedback {
            // Preview what letting go would do. It runs on release.
            let action = direction.flatMap { g.spec.action(for: $0) }
            feedback?.update(direction: direction, title: direction == nil ? nil : (title(of: action) ?? "No action"))
        } else if let d = direction {
            // No trail: run it the moment the swipe is long enough, like Logi's gesture button,
            // then start measuring afresh so the next swipe can follow without letting go.
            recognizer.reset()
            if d == gestureLastDirection { return }   // still rolling the same way: not again
            gestureLastDirection = d
            gestureFired = true
            Log.info("gesture swipe \(d.rawValue) -> \(g.spec.action(for: d)?.kind.rawValue ?? "none") (immediate)")
            if let action = g.spec.action(for: d) { fire(action) }
        }
    }

    /// One hover tick for a swipe that ran. It goes through exactly what the Actions Ring's tick does: the app's haptics gate
    /// (the mouse can, it does not say its haptics are off, the Devices page has them on) and the ring's play call, on the device
    /// whose button is held. A mouse without haptics, or with them off, gets nothing at all.
    private func gestureTick() {
        guard deviceHasHaptics?(gestureDevice) ?? false else { return }
        onRingTick?(gestureDevice, ActionsRingHaptics.hoverWaveform)
    }

    private func endGesture(_ trigger: Trigger) {
        guard let g = gesture, g.trigger == trigger else { return }
        if let stepper = gestureStepper {
            // Continuous: whatever fired has already run. Letting go with nothing fired and the pointer barely moved is a tap.
            gesture = nil
            gestureStepper = nil
            refreshPointerFreeze()
            if stepper.hasFired {
                Log.info("gesture ended: no swipe (already ran)")
            } else if stepper.isTap(at: now) {
                let action = g.spec.tapAction
                Log.info("gesture ended: tap \(action?.kind.rawValue ?? "none")")
                if let action { fire(action) }
            } else {
                Log.info("gesture ended: no swipe")
            }
            return
        }
        let outcome = recognizer.outcome(for: g.spec)
        gesture = nil
        refreshPointerFreeze()
        let alreadyRan = gestureFired
        gestureFired = false
        Log.info("gesture ended: \(describe(outcome))\(alreadyRan ? " (already ran)" : "")")
        if alreadyRan { return }

        if let feedback {
            if case .cancelled = outcome {
                feedback.update(direction: nil, title: nil, cancelled: true)
                feedback.finish(labelLinger: 0.25)
            } else if case .swipe(let d, let action) = outcome {
                feedback.update(direction: d, title: title(of: action) ?? "No action")
                feedback.finish(labelLinger: action == nil ? 0.25 : 0.4)
            } else {
                feedback.finish(labelLinger: 0)
            }
        }
        feedback = nil
        if let action = outcome.action { fire(action) }
    }

    private func describe(_ outcome: GestureOutcome) -> String {
        switch outcome {
        case .tap(let a): return "tap \(a?.kind.rawValue ?? "none")"
        case .swipe(let d, let a): return "swipe \(d.rawValue) \(a?.kind.rawValue ?? "none")"
        case .cancelled: return "cancelled"
        }
    }

    private func title(of action: ActionSpec?) -> String? {
        guard let action else { return nil }
        return ButtonRow(action: action).summary
    }

    /// Run a gesture's action as an instant press and release. Effects, slow pointer and
    /// scroll mode have no "held" state here, so they act as toggles.
    /// Run a catalogue action by id, as automation asks. Returns why it could not, or nil when it ran.
    func runCatalogAction(id: String) -> String? {
        guard let entry = ActionCatalog.entry(id) else { return "Unknown action \"\(id)\"." }
        guard let spec = entry.spec else { return "\(entry.title) needs a button to hold or toggle it, so it cannot run on its own." }
        guard isActive else { return "Perch is paused." }
        fire(spec)
        return nil
    }

    /// Run a macro by its id or its name, as automation asks. Returns why it could not, or nil when it started.
    func runMacro(named name: String) -> String? {
        let needle = name.lowercased()
        guard let macro = config.macroList.first(where: { $0.id == needle || $0.name.lowercased() == needle }) else { return "There is no macro called \"\(name)\"." }
        guard isActive else { return "Perch is paused." }
        // The same start a bound control makes (an instant press, no owner), but its answer is kept so a full player is reported, not "Started".
        if MacroPlayer.shared.start(macro, owner: nil, instant: true) == .busy {
            onFlash?("Too many macros running")
            return "Too many macros are running."
        }
        return nil
    }

    private func fire(_ action: ActionSpec, allowMacro: Bool = false) {
        let action = action.translatedForMac
        // A macro is never inside a gesture or a short/long press, so a macro cannot start a chain of them.
        if action.kind == .macro {
            if allowMacro { runMacro(action, owner: nil, down: true, instant: true) } else { Log.info("a macro cannot run inside a gesture or press; ignored") }
            return
        }
        var a = action
        if [.effects, .pointerSpeed, .scrollMode].contains(a.kind) { a.mode = .toggle }
        // The same for the cheat sheet: held for an instant it would only flash.
        if a.kind == .system, a.systemAction == "cheatSheet" { a.systemAction = "cheatSheetToggle" }
        let scratch = Trigger(.key, -1)
        perform(a, trigger: scratch, down: true)
        perform(a, trigger: scratch, down: false)
    }

    // MARK: Trackpad

    /// A gesture the trackpad reader recognised. It runs whatever is bound to it for the front app, as an instant press and
    /// release like a gesture button's swipe. Perch only watches the pad, so a gesture with no binding does nothing here
    /// and macOS's own gestures are never blocked.
    func trackpadGesture(_ gesture: TrackpadGesture) {
        guard isActive else { return }
        guard let binding = config.trackpadBinding(for: gesture, app: frontmostApp) else { return }
        // A gesture button's swipes and a short/long press are held states, which an instant gesture cannot have.
        guard binding.action.kind != .gesture, binding.action.kind != .press else { return }
        activeDevice = .trackpad            // its effect, pointer-speed and scroll settings apply to what the gesture starts
        Log.info("trackpad \(gesture.title) -> \(binding.action.kind.rawValue)")
        fire(binding.action, allowMacro: true)
    }

    // MARK: Wheel and tilt

    /// While a bound wheel or tilt notch is arriving, its native scroll event has to be
    /// swallowed, or the page would scroll as well as running the action. The HID report
    /// arrives just before the scroll event, so remember it briefly.
    private var swallowVerticalUntil: TimeInterval = 0
    private var swallowHorizontalUntil: TimeInterval = 0
    private static let scrollSwallowWindow: TimeInterval = 0.12

    /// A wheel or tilt notch from the ELECOM mouse. Fires the binding once, as an
    /// instant press and release.
    func wheel(_ direction: WheelDirection) {
        guard mode == .run, enabled else { return }
        let trigger = Trigger(.wheel, direction.rawValue)
        guard current.binding(for: trigger) != nil else { return }
        if direction.isVertical {
            swallowVerticalUntil = now + Engine.scrollSwallowWindow
        } else {
            swallowHorizontalUntil = now + Engine.scrollSwallowWindow
        }
        self.trigger(trigger, down: true)
        self.trigger(trigger, down: false)
    }

    /// Turn the ball into a scroll wheel (or back into a pointer).
    ///
    /// Scroll amounts come from the raw mouse counts, which have no position and so
    /// no screen edges to run into. The pointer is held still meanwhile by detaching
    /// it from the mouse (`refreshPointerFreeze`), so nothing integrates the movement
    /// and there is no drift or jump when scrolling ends.
    ///
    /// `mayGlide` is false when scroll mode is being torn down rather than released (a pause, a settings reset): no momentum glide
    /// then.
    func setScrollMode(_ on: Bool, mayGlide: Bool = true) {
        guard on != scrollModeActive else { return }
        scrollModeActive = on
        scrollHeld = false
        scrollConverter.reset()
        scrollCounts.clear()
        Log.info("scroll mode \(on ? "ON" : "OFF")")
        onFlash?(on ? "Scroll mode" : "Pointer mode")
        if on {
            MomentumService.scrollModeBegan(from: self)          // a glide from the last session ends
            startScrollTimer()
        } else {
            // A momentum glide launched by the release takes over the open gesture and ends it; else the gesture ends here.
            let handedOver = mayGlide && MomentumService.ballReleased(device: activeDevice, gestureOpen: scrollPhaseOpen && scrollSettings.smoothPhases,
                                                                      phases: scrollSettings.smoothPhases, from: self)
            if handedOver { scrollPhaseOpen = false } else { endScrollGesture() }
            stopScrollTimer()
        }
        refreshPointerFreeze()
    }

    private func startScrollTimer() {
        stopScrollTimer()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(8), repeating: .milliseconds(8))   // about 125 Hz
        t.setEventHandler { [weak self] in self?.scrollTick() }
        t.resume()
        scrollTimer = t
    }

    private func stopScrollTimer() {
        scrollTimer?.cancel()
        scrollTimer = nil
    }

    private func scrollTick() {
        let d = scrollCounts.drain()
        if d.dx != 0 || d.dy != 0 {
            // A toggled scroll mode has no release to free the axis lock, so a rest does.
            if !scrollHeld && now - lastBallMove > 0.6 { scrollConverter.unlock() }
            lastBallMove = now
        }
        let out = scrollConverter.convert(dx: d.dx, dy: d.dy, settings: scrollSettings)
        if out.horizontal != 0 || out.vertical != 0 {
            // Reported first: a momentum glide this ball started ends (with its `ended`) before this output's `began`.
            MomentumService.ballScrolled(horizontal: out.horizontal, vertical: out.vertical, from: self)
            postScroll(horizontal: out.horizontal, vertical: out.vertical,
                       phase: scrollPhaseOpen ? Engine.phaseChanged : Engine.phaseBegan)
            scrollPhaseOpen = true
            lastScrollOutput = now
        } else if scrollPhaseOpen, now - lastScrollOutput > 0.06 {
            // The ball has stopped. A momentum glide may launch and take the gesture over (it ends it); else close the gesture,
            // as a trackpad would.
            let handedOver = MomentumService.ballQuiet(device: activeDevice, gestureOpen: scrollPhaseOpen && scrollSettings.smoothPhases,
                                                       phases: scrollSettings.smoothPhases, from: self)
            if handedOver { scrollPhaseOpen = false } else { endScrollGesture() }
        }
    }

    private func endScrollGesture() {
        guard scrollPhaseOpen else { return }
        scrollPhaseOpen = false
        postScroll(horizontal: 0, vertical: 0, phase: Engine.phaseEnded)
    }

    // NSEvent.Phase raw values.
    private static let phaseBegan: Int64 = 1
    private static let phaseChanged: Int64 = 4
    private static let phaseEnded: Int64 = 8

    private func postScroll(horizontal: Int, vertical: Int, phase: Int64) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                              wheel1: Int32(vertical), wheel2: Int32(-horizontal), wheel3: 0) else { return }
        // wheel2 is negated: CGEvent's second axis treats positive as scrolling left, so
        // feeding it "ball moved right" made the content move the wrong way. Confirmed
        // on the IST Pro in Google Sheets. Vertical needs no flip.
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if scrollSettings.smoothPhases {
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        }
        e.setIntegerValueField(.eventSourceUserData, value: ActionRunner.sourceTag)
        e.post(tap: .cghidEventTap)
    }

    // MARK: Pointer freeze

    /// True when the real pointer must not move: scroll mode, or the hold-mode
    /// highlighter in Logi's default "highlight first" mode while its button is held.
    private var wantsPointerFrozen: Bool {
        scrollModeActive || (gesture?.spec.freezePointer == true)
            || (effects.pointerMode == .highlightFirst && gate.isDown)
    }

    private(set) var pointerFrozen = false
    private var freezeOffDebug = 0

    /// Freeze the pointer by detaching it from the mouse. The earlier approach, posting
    /// a "stay here" move for every ball movement, left the system's internal position
    /// drifting (the pointer jumped on release) and flooded apps such as Chrome with
    /// hover events. Detached, nothing integrates the movement, so there is nothing
    /// to drift or jump back to.
    private func refreshPointerFreeze() {
        let want = wantsPointerFrozen
        guard want != pointerFrozen else { return }
        pointerFrozen = want
        if want {
            CGAssociateMouseAndMouseCursorPosition(0)
        } else {
            resyncAndAttach()
            freezeOffDebug = 14
        }
        Log.info("pointer \(want ? "FROZEN (detached)" : "released (re-attached)")")
    }

    /// While detached, the system keeps integrating the ball's movement internally
    /// even though the cursor does not move, so on re-attaching the cursor would
    /// jump to wherever it would have got to (we saw it land on a screen edge). A real
    /// change of cursor position makes the system resync to the true cursor, which is
    /// what games rely on when they hand the cursor back. A "move to where you
    /// already are" is a no-op and does not resync, so nudge by a pixel and back.
    private func resyncAndAttach() {
        if let p = CGEvent(source: nil)?.location {
            CGWarpMouseCursorPosition(CGPoint(x: p.x + 1, y: p.y))
            CGWarpMouseCursorPosition(p)
        }
        // Re-attaching also cancels the short input freeze that a warp causes.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Never leave the pointer detached.
    func ensurePointerAttached() {
        pointerFrozen = false
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Keep the virtual cursor in step with whether slow mode needs it.
    private func refreshVirtualCursor() {
        if isSlow {
            if !slow.isActive { slow.begin(at: CGEvent(source: nil)?.location) }
        } else {
            slow.end()
        }
    }

    /// Switch slow-pointer mode on (a factor below 1) or off (nil).
    func setSlow(_ factor: Double?) {
        let new = min(max(factor ?? 1, 0.01), 1)
        guard new != slowFactor else { return }
        slowFactor = new
        MomentumService.slowPointerChanged(from: self)
        slowDebugBudget = (isSlow && mode == .probe) ? 40 : 0
        slowOffDebug = (!isSlow && mode == .probe) ? 12 : 0
        ownMovesSeen = 0
        refreshVirtualCursor()
        Log.info(isSlow ? String(format: "slow pointer ON (%.0f%%)", new * 100) : "slow pointer OFF")
        onFlash?(isSlow ? String(format: "Slow %.0f%%", new * 100) : "Normal speed")
    }

    /// Menu test: flip slow mode without needing a bound button.
    /// It switches itself off after 15 s, so a test never leaves you steering a
    /// slowed pointer back to the menu.
    private var testRevert: DispatchWorkItem?
    func toggleSlowForTesting() {
        testRevert?.cancel()
        if isSlow {
            setSlow(nil)
            return
        }
        setSlow(pointerSpeedSettings.factor)
        let revert = DispatchWorkItem { [weak self] in
            guard let self, self.isSlow else { return }
            Log.info("slow pointer test timed out; restoring normal speed")
            self.setSlow(nil)
        }
        testRevert = revert
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: revert)
    }

    /// Raw movement counts from the HID report, used for the gate and for
    /// driving the effect in highlightFirst mode.
    func rawMotion(dx: Double, dy: Double) {
        if mode == .probe { recordStats(counts: hypot(dx, dy), cursor: 0) }
        lastElecomMotion = now
        MomentumService.ballMoved(from: self)                // a fresh touch of the ball ends a momentum glide
        if mode == .run, enabled, gesture != nil { gestureMoved(dx: dx, dy: dy) }
        if mode == .run, enabled, scrollModeActive {
            scrollCounts.add(dx: dx, dy: dy)
            return
        }
        guard mode == .run, enabled, activeTrigger != nil else { return }
        if gate.motion(dx: dx, dy: dy, at: now) {
            gateOpened()
        } else if gate.isActive {
            let s = effects.motionScale
            motion.add(dx: dx * s, dy: dy * s)
        }
    }

    // MARK: Toggle mode (click on/off, double click cycles)

    private func toggleClicked() {
        switch toggle.click(at: now) {
        case .turnOn:
            startToggleEffect()
        case .cycle:
            cycleEffect()
            restartToggleEffect()
        case .turnOff, .none:
            break   // a turn-off is deferred; the timer will fire it
        }
        if toggle.isOn || toggle.hasPendingOff { startTimerIfNeeded() }
    }

    private func startToggleEffect() {
        position = NSEvent.mouseLocation
        beginEffect(currentEffect)
    }

    /// Switch to the newly selected effect while staying on.
    private func restartToggleEffect() {
        captureToken += 1
        if let s = session {
            session = nil
            s.dismissNow()
        }
        position = NSEvent.mouseLocation
        beginEffect(currentEffect)
    }

    private func stopToggleEffect() {
        captureToken += 1
        if let s = session {
            session = nil
            s.fadeOut()
        }
        if !gate.isDown { stopTimer() }
    }

    // MARK: Effects trigger

    private func effectsDown(_ trigger: Trigger) {
        guard activeTrigger == nil else { return }
        if frozen { dismissFrozen() }
        activeTrigger = trigger
        motion.clear()
        gate.buttonDown(at: now)
        refreshPointerFreeze()
        startTimer()
    }

    private func effectsUp(_ trigger: Trigger) {
        guard activeTrigger == trigger else { return }
        activeTrigger = nil
        stopTimer()
        let release = gate.buttonUp(at: now)
        refreshPointerFreeze()
        switch release {
        case .active:
            finishActive()
        case .click:
            Log.info("short press (click)")
        case .doublePress:
            cycleEffect()
        case .none:
            break
        }
    }

    private func gateOpened() {
        let start = startPosition()
        if effects.centerOnStart { warpPointer(toAppKit: start) }
        position = start
        beginEffect(currentEffect)
    }

    private func startPosition() -> CGPoint {
        let mouse = NSEvent.mouseLocation
        guard effects.centerOnStart else { return mouse }
        let screen = OverlaySession.screen(containing: mouse) ?? NSScreen.main ?? NSScreen.screens[0]
        return Geometry.centre(of: screen.frame)
    }

    /// Toggle mode, or hold mode with "pointer moves, effect follows", tracks the real pointer.
    /// Only hold mode with the pointer frozen drives the effect from raw movement instead.
    private var effectFollowsPointer: Bool {
        if previewFixedPoint != nil { return false }
        return toggle.isOn || effects.pointerMode == .cursorFirst
    }

    private func beginEffect(_ kind: EffectKind) {
        Log.info("effect start: \(kind.rawValue) at (\(Int(position.x)), \(Int(position.y)))")
        switch kind {
        case .vignette:
            let s = OverlaySession.vignette(settings: effects, pointer: position)
            session = s
            s.show(at: position)
            if effectFollowsPointer { s.startFollowingPointer() }

        case .ring:
            let s = OverlaySession.ring(settings: config.ring, fadeDuration: effects.fadeDuration)
            session = s
            s.show(at: position)
            if effectFollowsPointer { s.startFollowingPointer() }

        case .magnifier:
            guard Permissions.screenRecording else {
                Log.info("magnifier needs Screen Recording; open the menu and choose Request permissions")
                onFlash?("Magnifier needs Screen Recording")
                return
            }
            captureToken += 1
            let token = captureToken
            let targets = ScreenSnapshot.targets()
            Task { @MainActor [weak self] in
                let images = await ScreenSnapshot.captureAll(targets)
                guard let self, token == self.captureToken else { return }
                guard let s = OverlaySession.magnifier(settings: self.effects, images: images) else {
                    Log.info("magnifier: no snapshots, nothing to show")
                    return
                }
                self.session = s
                s.onZoomed = { [weak self] level in self.map { $0.onMagnificationChanged?(level, $0.activeDevice) } }
                s.show(at: self.position)
                if self.effectFollowsPointer { s.startFollowingPointer() }
            }
        }
    }

    private func finishActive() {
        guard let s = session else {
            captureToken += 1   // released before the snapshot arrived: abandon it
            return
        }
        if effects.freeze {
            frozen = true
            frozenAt = now
            Log.info("effect frozen")
        } else {
            session = nil
            s.fadeOut()
        }
    }

    private func dismissFrozen() {
        guard frozen else { return }
        frozen = false
        if let s = session {
            session = nil
            s.fadeOut()
        }
    }

    private func cycleEffect() {
        let count = effects.cycle(ringAlwaysOn: config.ring.alwaysOn).count
        effectIndex = (effectIndex + 1) % count
        Log.info("double press: effect is now \(currentEffect.rawValue)")
        onFlash?(currentEffect.rawValue.capitalized)
    }

    // MARK: 20 ms timer (the same cadence Logi uses)

    private func startTimer() {
        stopTimer()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func startTimerIfNeeded() {
        if timer == nil { startTimer() }
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        // Toggle mode: the effect follows the real pointer, and a deferred turn-off
        // fires once the double-click window has passed.
        if toggle.isOn || toggle.hasPendingOff {
            if toggle.tick(at: now) == .turnOff {
                stopToggleEffect()
                return
            }
            position = NSEvent.mouseLocation
            session?.move(to: position)
        }

        if gate.tick(at: now) { gateOpened() }
        guard gate.isActive else { return }

        let d = motion.drain()
        switch effects.pointerMode {
        case .highlightFirst:
            // The real pointer is frozen. The effect moves by raw counts:
            // 1 count = 1 point, up is positive in AppKit so dy is inverted.
            position.x += d.dx
            position.y -= d.dy
            position = Geometry.clamp(position, to: allowedFrames())
        case .cursorFirst:
            // The real pointer moves normally and the effect follows it.
            position = NSEvent.mouseLocation
        }
        session?.move(to: position)
    }

    private func allowedFrames() -> [CGRect] {
        if effects.boxing {
            let screen = OverlaySession.screen(containing: position) ?? NSScreen.main ?? NSScreen.screens[0]
            return [screen.frame]
        }
        return NSScreen.screens.map(\.frame)
    }

    // MARK: Preview

    private var previewTimer: Timer?

    /// Show an effect for a few seconds, following the real pointer, with no
    /// button involved. For tuning how it looks and for checking the render path
    /// without any hardware.
    /// Test aid: aim the preview at a fixed point instead of following the pointer.
    private(set) var previewFixedPoint: CGPoint?

    func preview(_ kind: EffectKind, seconds: TimeInterval = 3, at fixed: CGPoint? = nil) {
        guard session == nil, activeTrigger == nil, !frozen else { return }
        previewFixedPoint = fixed
        position = fixed ?? NSEvent.mouseLocation
        beginEffect(kind)
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.position = self.previewFixedPoint ?? NSEvent.mouseLocation
            self.session?.move(to: self.position)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.previewFixedPoint = nil
            guard let self else { return }
            self.previewTimer?.invalidate()
            self.previewTimer = nil
            self.captureToken += 1
            if let s = self.session {
                self.session = nil
                s.fadeOut()
            }
        }
    }

    // MARK: Event tap

    /// Return true to swallow the event.
    func tapEvent(type: CGEventType, event: CGEvent) -> Bool {
        // The Hyper key's trigger (F19) is taken first, whatever else is going on: it is never passed on, and it works with Perch paused. Events Perch
        // posted itself (the modifiers it holds down for Hyper) are not its business.
        if HyperKeyController.shared.isRouting, !ActionRunner.isOurs(event), HyperKeyController.shared.tapEvent(type: type, event: event) { return true }
        MomentumService.observe(type: type, event: event, from: self)       // watches only; it never swallows
        if ringHold.isOpen, Engine.isMove(type) { ringMoved(to: NSEvent.mouseLocation) }   // watches only too: the pointer moves as normal
        if ActionRunner.isOurs(event) {
            if isSlow, Engine.isMove(type) {
                ownMovesSeen += 1
                slow.ownMoveSeen(at: event.location)
            }
            return false
        }

        if mode == .probe {
            if Engine.isMove(type) {
                // The slow-pointer test works in probe mode too, so its effect shows
                // up in the stats. Otherwise just record how far the cursor moved.
                if scaleMove(type: type, event: event) { return true }
                let dx = Double(event.getIntegerValueField(.mouseEventDeltaX))
                let dy = Double(event.getIntegerValueField(.mouseEventDeltaY))
                recordStats(counts: 0, cursor: hypot(dx, dy))
            }
            logProbe(type: type, event: event)
            return false
        }
        guard enabled else { return false }

        switch type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            let isDown = type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
            if frozen, isDown { dismissFrozen() }          // the click itself passes through
            if isDown {
                let swallow = current.swallowedMouseButtons.contains(button)
                if swallow { swallowedDown.insert(button) }
                return swallow
            }
            return swallowedDown.remove(button) != nil     // a release goes the way its press did

        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            // We swallow the press of a bound button, so macOS never sees it go down, but the
            // mouse still reports it as held. While a button is held the system reports
            // movement as drags of that button. Swallowing those drags (as this code once
            // did) froze the pointer for as long as a hold-mode button was held. Instead,
            // turn each one into an ordinary move and let it through.
            var type = type
            if let held = Engine.heldButton(of: type, event: event),
               swallowedDown.contains(held) {
                event.type = .mouseMoved
                event.setIntegerValueField(.mouseEventButtonNumber, value: 0)
                type = .mouseMoved
                if !loggedDragConversion {
                    loggedDragConversion = true
                    Log.info("converting drags of held, remapped button \(held) into plain moves")
                }
            }
            if let button = heldSyntheticButton, type == .mouseMoved {
                let dragged: CGEventType = button == 0 ? .leftMouseDragged : (button == 1 ? .rightMouseDragged : .otherMouseDragged)
                event.type = dragged
                event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
                type = dragged
            }
            if freezeOffDebug > 0, !pointerFrozen {
                freezeOffDebug -= 1
                let cur = CGEvent(source: nil)?.location ?? .zero
                Log.info(String(format: "freeze-off dbg: evLoc=(%.2f,%.2f) cursor=(%.2f,%.2f)",
                                event.location.x, event.location.y, cur.x, cur.y))
            }
            if pointerFrozen {
                // The pointer is detached. Swallow the ELECOM mouse's moves so apps
                // see no mouse events from the ball (no hover churn in Chrome).
                return now - lastElecomMotion < Engine.deviceCorrelationWindow
            }
            if frozen {
                let moved = event.getIntegerValueField(.mouseEventDeltaX) != 0
                    || event.getIntegerValueField(.mouseEventDeltaY) != 0
                // Ignore the tail of the motion that was happening at release.
                if moved, now - frozenAt > 0.15 { dismissFrozen() }
                return false
            }
            return scaleMove(type: type, event: event)

        case .scrollWheel:
            if CursorRingService.shared.handleScroll(event) { return true }
            // While the lens is up, the wheel changes its zoom instead of scrolling the page behind it.
            if let s = session, s.kind == .magnifier, effects.magnifierScrollMode.takes(shift: event.flags.contains(.maskShift)) {
                let steps = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
                if steps != 0 { s.zoomBy(steps: steps) }
                return true
            }
            // Trackpad inertia scrolling, where it is on, drops the native momentum of a gesture it glides for.
            if MomentumService.trackpadScroll(event, from: self) { return true }
            reverseScrollIfWanted(event)
            let vertical = event.getIntegerValueField(.scrollWheelEventDeltaAxis1) != 0
                || event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) != 0
            let horizontal = event.getIntegerValueField(.scrollWheelEventDeltaAxis2) != 0
                || event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) != 0
            if vertical, now < swallowVerticalUntil { return true }
            if horizontal, now < swallowHorizontalUntil { return true }
            // The wheel flywheel, where a mouse has it on, takes the click in place of smooth scrolling.
            if MomentumService.wheelClick(event, device: activeDevice, deviceAge: now - lastDeviceActivity, from: self) { return true }
            return smoothScrollIfWanted(event)

        case .keyDown, .keyUp:
            let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if frozen, Engine.freezeDismissKeys.contains(key) {
                if type == .keyDown { dismissFrozen() }
                return true                                  // Logi's hotkeys swallow the key
            }
            if current.swallowedKeys.contains(key) {
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    trigger(Trigger(.key, key), down: type == .keyDown)
                }
                return true
            }
            return false

        default:
            return false
        }
    }

    /// How soon after a mouse last did anything a scroll still counts as coming from it.
    static let scrollAttributionWindow: TimeInterval = 1.5
    static let debugScroll = ProcessInfo.processInfo.environment["PERCH_DEBUG_SCROLL"] == "1"

    /// Flip the wheel of mice set to have it flipped. Only a mouse wheel: trackpads and Magic Mice
    /// send scroll phases and are left alone, as is anything Perch sent itself. Which mouse a scroll
    /// came from is not in the event, so it is the one that was last seen active.
    func reverseScrollIfWanted(_ event: CGEvent) {
        if Engine.debugScroll {       // PERCH_DEBUG_SCROLL=1: say what every scroll looked like and what became of it
            Log.info(String(format: "scroll: device=%@ age=%.2fs ours=%@ phase=%lld momentum=%lld continuous=%lld dY=%lld pointY=%lld fixedY=%.2f dX=%lld  reverse=%@",
                            activeDevice?.title ?? "none", now - lastDeviceActivity, ActionRunner.isOurs(event) ? "yes" : "no",
                            event.getIntegerValueField(.scrollWheelEventScrollPhase), event.getIntegerValueField(.scrollWheelEventMomentumPhase),
                            event.getIntegerValueField(.scrollWheelEventIsContinuous),
                            event.getIntegerValueField(.scrollWheelEventDeltaAxis1), event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
                            event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1), event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
                            activeDevice.map { "v=\(config.deviceSettings(for: $0).reverseVerticalScroll.map(String.init) ?? "nil") h=\(config.deviceSettings(for: $0).reverseHorizontalScroll.map(String.init) ?? "nil")" } ?? "-"))
        }
        guard let device = activeDevice, now - lastDeviceActivity < Engine.scrollAttributionWindow else { return }
        let s = config.deviceSettings(for: device)
        // The mouse's chosen direction against what macOS is doing; older settings said "reverse" outright.
        var flipVertical = s.reverseVerticalScroll == true, flipHorizontal = s.reverseHorizontalScroll == true
        if let preference = config.scrollDirection(for: device), preference != .followSystem {
            let flip = preference.needsFlip(systemIsNatural: SystemScrolling.isNaturalNow)
            flipVertical = flip; flipHorizontal = flip
        }
        guard flipVertical || flipHorizontal else { return }
        guard !ActionRunner.isOurs(event),
              event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 else { return }

        // Read all three amounts before changing any: setting one makes macOS recalculate the others
        // from it, so flipping them one after another would flip some of them back.
        func flip(_ axis: Int) {
            let line: CGEventField = axis == 1 ? .scrollWheelEventDeltaAxis1 : .scrollWheelEventDeltaAxis2
            let point: CGEventField = axis == 1 ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2
            let fixed: CGEventField = axis == 1 ? .scrollWheelEventFixedPtDeltaAxis1 : .scrollWheelEventFixedPtDeltaAxis2
            let l = event.getIntegerValueField(line), p = event.getIntegerValueField(point), f = event.getDoubleValueField(fixed)
            event.setIntegerValueField(line, value: -l)
            event.setIntegerValueField(point, value: -p)
            event.setDoubleValueField(fixed, value: -f)
        }
        let before = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        if flipVertical { flip(1) }
        if flipHorizontal { flip(2) }
        if Engine.debugScroll {
            Log.info("scroll: flipped, pointY \(before) -> \(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)), "
                + "lineY now \(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)), fixedY now \(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))")
        }
    }

    // MARK: Smooth wheel

    private var smoother = SmoothScroller()
    private var smoothSettings = SmoothScrollSettings()
    private var smoothTimer: Timer?
    private var smoothLastTick: TimeInterval = 0

    /// Take over a mouse wheel's line-by-line click and glide it out as small pixel scrolls instead. Only for a mouse that has it
    /// switched on, only a plain wheel (not a trackpad or Magic Mouse, which already scroll smoothly; not Perch's own scrolls;
    /// not while a modifier is held, so zoom and horizontal scroll behave as before). Returns true to swallow the original click.
    func smoothScrollIfWanted(_ event: CGEvent) -> Bool {
        guard let device = activeDevice, now - lastDeviceActivity < Engine.scrollAttributionWindow,
              let s = config.smoothScroll(for: device), s.enabled else { return false }
        guard !ActionRunner.isOurs(event),
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0,
              event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 else { return false }
        guard event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift]).isEmpty else { return false }
        // The click in lines, with whatever acceleration macOS already applied (fixed point keeps the fraction).
        func lines(_ line: CGEventField, _ fixed: CGEventField) -> Double {
            let f = event.getDoubleValueField(fixed)
            return f != 0 ? f : Double(event.getIntegerValueField(line))
        }
        let v = lines(.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1)
        let h = lines(.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2)
        guard v != 0 || h != 0 else { return false }
        smoothSettings = s
        smoother.addClick(vertical: v, horizontal: h, at: now, settings: s)
        startSmoothTimer()
        return true
    }

    private func startSmoothTimer() {
        guard smoothTimer == nil else { return }
        smoothLastTick = now
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.smoothTick() }
        RunLoop.main.add(timer, forMode: .common)
        smoothTimer = timer
    }

    private func smoothTick() {
        let t = now
        let dt = min(t - smoothLastTick, 0.05)       // a stalled main thread slows the glide rather than lurching it
        smoothLastTick = t
        if let step = smoother.tick(dt: dt, settings: smoothSettings) { postSmooth(step) }
        if !smoother.isActive { smoothTimer?.invalidate(); smoothTimer = nil }
    }

    private func postSmooth(_ step: SmoothScroller.Step) {
        if step.phase == .ended && !smoothSettings.usePhases { return }      // nothing to say without phases
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                              wheel1: Int32(step.dy), wheel2: Int32(step.dx), wheel3: 0) else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if smoothSettings.usePhases {
            let phase: Int64 = step.phase == .began ? Engine.phaseBegan : (step.phase == .changed ? Engine.phaseChanged : Engine.phaseEnded)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        }
        e.setIntegerValueField(.eventSourceUserData, value: ActionRunner.sourceTag)
        e.post(tap: .cghidEventTap)
    }

    // MARK: Probe

    private var loggedDragConversion = false

    /// Which button a drag event belongs to, or nil if it is not a drag.
    private static func heldButton(of type: CGEventType, event: CGEvent) -> Int? {
        switch type {
        case .leftMouseDragged: return 0
        case .rightMouseDragged: return 1
        case .otherMouseDragged: return Int(event.getIntegerValueField(.mouseEventButtonNumber))
        default: return nil
        }
    }

    private static func isMove(_ type: CGEventType) -> Bool {
        type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged || type == .otherMouseDragged
    }

    /// Slow-pointer mode: swallow the original move and post a scaled one in its
    /// place. Returns true if the original was swallowed.
    private func scaleMove(type: CGEventType, event: CGEvent) -> Bool {
        // After slow mode ends, log how the first passthrough events compare with the
        // real cursor, to confirm there is no jump.
        if slowOffDebug > 0, !isSlow {
            slowOffDebug -= 1
            let cur = CGEvent(source: nil)?.location ?? .zero
            Log.info(String(format: "slow-off dbg: evLoc=(%.2f,%.2f) cursor=(%.2f,%.2f)",
                            event.location.x, event.location.y, cur.x, cur.y))
        }
        guard isSlow else { return false }

        // Movement that did not come from the ELECOM mouse (trackpad, another mouse) is
        // not scaled. It passes through and moves the real cursor, so resync to it.
        guard now - lastElecomMotion < Engine.deviceCorrelationWindow else {
            slow.passthrough(at: event.location)
            return false
        }

        // Scale the change in event *location* (exact, fractional), not the integer
        // delta fields, which round most trackball movement to zero.
        let before = slow.position
        let result = slow.apply(eventLocation: event.location, factor: slowFactor, bounds: displayRects)
        if mode == .probe, let b = before {
            recordStats(counts: 0, cursor: hypot(result.target.x - b.x, result.target.y - b.y))
        }
        if slowDebugBudget > 0 {
            slowDebugBudget -= 1
            let real = CGEvent(source: nil)?.location ?? .zero
            Log.info(String(format: "slow dbg: evLoc=(%.2f,%.2f) target=(%.2f,%.2f) real=(%.2f,%.2f) delta=(%d,%d) ownSeen=%d",
                            event.location.x, event.location.y, result.target.x, result.target.y,
                            real.x, real.y, result.delta.dx, result.delta.dy, ownMovesSeen))
        }

        let button: CGMouseButton = (type == .rightMouseDragged) ? .right : (type == .otherMouseDragged ? .center : .left)
        guard let moved = CGEvent(mouseEventSource: nil, mouseType: type,
                                  mouseCursorPosition: result.target, mouseButton: button) else { return false }
        moved.setIntegerValueField(.mouseEventDeltaX, value: Int64(result.delta.dx))
        moved.setIntegerValueField(.mouseEventDeltaY, value: Int64(result.delta.dy))
        moved.setIntegerValueField(.mouseEventButtonNumber, value: event.getIntegerValueField(.mouseEventButtonNumber))
        moved.setIntegerValueField(.eventSourceUserData, value: ActionRunner.sourceTag)
        moved.flags = event.flags
        moved.post(tap: .cghidEventTap)
        return true
    }

    private func refreshDisplays() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        displayRects = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }

    private func recordStats(counts: Double, cursor: Double) {
        statCounts += counts
        statCursor += cursor
        let t = now
        if statSince == 0 { statSince = t }
        guard t - statSince >= 1 else { return }
        if statCounts > 30 {
            Log.info(String(format: "motion stats 1s: rawCounts=%.0f cursorDelta=%.0f ratio=%.3f",
                            statCounts, statCursor, statCursor / statCounts))
        }
        statCounts = 0; statCursor = 0; statSince = t
    }

    private func logProbe(type: CGEventType, event: CGEvent) {
        switch type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            Log.info("tap \(Engine.name(of: type)) button=\(event.getIntegerValueField(.mouseEventButtonNumber))")
        case .keyDown, .keyUp:
            // Only the function keys a button might be macro'd to (F13 to F20).
            // Never log ordinary typing: the tap sees every keyboard.
            let key = Int(event.getIntegerValueField(.keyboardEventKeycode))
            if Engine.probeKeyCodes.contains(key) {
                Log.info("tap \(Engine.name(of: type)) keyCode=\(key)")
            }
        default:
            break   // motion would flood the log
        }
    }

    private static func name(of type: CGEventType) -> String {
        switch type {
        case .leftMouseDown: return "leftDown"
        case .leftMouseUp: return "leftUp"
        case .rightMouseDown: return "rightDown"
        case .rightMouseUp: return "rightUp"
        case .otherMouseDown: return "otherDown"
        case .otherMouseUp: return "otherUp"
        case .keyDown: return "keyDown"
        case .keyUp: return "keyUp"
        default: return "type\(type.rawValue)"
        }
    }

    // MARK: State resets

    private func screensChanged() {
        refreshDisplays()
        guard session != nil || gate.isDown || frozen || toggle.isOn || ringHold.isOpen else { return }
        Log.info("display configuration changed; dismissing effect")
        cancelEverything(fast: true)
    }

    func cancelEverything(fast: Bool = false) {
        stopTimer()
        gate.reset()
        toggle.reset()
        if scrollModeActive { setScrollMode(false, mayGlide: false) }
        motion.clear()
        activeTrigger = nil
        frozen = false
        slowFactor = 1
        slow.end()
        scrollPhaseOpen = false
        ensurePointerAttached()
        captureToken += 1
        for (trigger, action) in heldShortcuts {
            if let key = action.keyCode {
                ActionRunner.postKey(keyCode: key, modifiers: action.modifiers, down: false)
            }
            _ = trigger
        }
        heldShortcuts.removeAll()
        if let button = heldSyntheticButton {          // never leave a click held down
            ActionRunner.postMouseClick(button: button, down: false)
            heldSyntheticButton = nil
        }
        pressedBindings.removeAll()
        waitingStarters.removeAll()
        MacroPlayer.shared.stopAll()        // lets go of every key and button a macro holds, before this returns
        cancelPresses()
        closeRing("reset")
        DispatchQueue.main.async { MainActor.assumeIsolated { CheatSheetService.shared.close(); MicService.shared.abort() } }
        gesture = nil
        gestureStepper = nil
        feedback?.finish(labelLinger: 0)
        feedback = nil
        if let s = session {
            session = nil
            fast ? s.dismissNow() : s.fadeOut()
        }
    }

    // MARK: Pointer warp

    /// Move the real pointer to a point given in AppKit coordinates.
    private func warpPointer(toAppKit p: CGPoint) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cg = CGPoint(x: p.x, y: primaryHeight - p.y)
        CGWarpMouseCursorPosition(cg)
        // A warp makes macOS drop pointer motion for ~0.25 s. The old fix,
        // CGSetLocalEventsSuppressionInterval(0), is unavailable in current SDKs;
        // re-associating the mouse and cursor cancels the suppression. Untested on
        // macOS 26 with these devices (spike list in the research guide).
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
