import AppKit
import RemapperCore

/// `--selftest`: fires every kind of action for real and checks what the system actually
/// receives, using a listen-only event tap, plus a small window to absorb the clicks and
/// keystrokes so they land nowhere else. It needs the same permissions as the app.
///
/// It drives fresh `Engine` instances with made-up configs, so it never touches the real
/// configuration. Results go to the log and to `~/Library/Logs/TrackballRemapper/selftest.txt`.
@MainActor
final class SelfTest {
    struct Rec {
        var type: CGEventType
        var keyCode = 0
        var flags: CGEventFlags = []
        var button = 0
        var clickState = 0
        var scrollV = 0
        var scrollH = 0
        var text = ""
        var mediaKey: Int?
        var mediaDown = false
        var ours = false
    }

    private var recs: [Rec] = []
    private var port: CFMachPort?
    private var results: [(name: String, ok: Bool, detail: String)] = []
    private var window: NSWindow?

    // ANSI virtual key codes.
    private let kJ = 38, kK = 40, kL = 37, kLeftArrow = 123

    // MARK: Run

    func run(finished: @escaping (_ passed: Int, _ failed: Int) -> Void) {
        Task { @MainActor in
            guard startRecording() else {
                Log.info("selftest: could not start the listening tap (is Accessibility granted?)")
                finished(0, 1)
                return
            }
            openAbsorbingWindow()
            try? await Task.sleep(nanoseconds: 500_000_000)
            await runAll()
            window?.close()
            if let port { CGEvent.tapEnable(tap: port, enable: false) }

            let passed = results.filter(\.ok).count
            let failed = results.count - passed
            let text = results.map { "\($0.ok ? "PASS" : "FAIL")  \($0.name)\($0.detail.isEmpty ? "" : "  [\($0.detail)]")" }
                .joined(separator: "\n") + "\n\n\(passed) passed, \(failed) failed\n"
            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/TrackballRemapper/selftest.txt")
            try? text.write(to: url, atomically: true, encoding: .utf8)
            text.split(separator: "\n").forEach { Log.info("selftest: \($0)") }
            finished(passed, failed)
        }
    }

    private func runAll() async {
        await shortcuts()
        await mouseClicks()
        await scrolling()
        await media()
        await typing()
        await shell()
        await launching()
        await wheelBindings()
        await scrollDirection()
        await smoothScrolling()
        await buttonSwallowing()
        await profiles()
        await gestures()
        await pressStyles()
        await trackpad()
        await momentum()
        await wheelFlywheel()
        await scrollGlide()
        await trackpadScroll()
        await macros()
        await incomplete()
    }

    // MARK: Helpers

    private func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        results.append((name, ok, ok ? "" : detail))
    }

    // MARK: Momentum

    /// Cursor coast's lifecycle, on a service of its own: it never takes the real pad's contact feed, so the app's own service is
    /// untouched, and every event is handed to it directly, so nothing is posted and the real pointer stays put. With no pad being
    /// read a flick must not launch; switching coast off, or pausing Perch, must stop it at once.
    private func momentum() async {
        let off = config([])
        var on = off
        var settings = MomentumSettings()
        settings.cursor.enabled = true
        on.setDeviceSettings(DeviceSettings(momentum: settings), for: .trackpad)
        let e = Engine(config: on)
        let service = MomentumService()
        service.cursor.padReaderRunning = { false }            // no pad present
        service.bind(engine: e)

        service.apply(off)
        check("Momentum: off by default, nothing runs", !service.isListening && !service.cursor.isRunning && !service.cursor.isGliding)

        service.apply(on)
        check("Momentum: cursor coast starts when it is switched on", service.isListening && service.cursor.isRunning)

        // A hard flick to the right, 4 ms apart, lifted while still moving.
        service.cursor.contactFrame(fingers: 1)
        for i in 0..<12 {
            let p = CGPoint(x: 200 + Double(i) * 40, y: 300)
            if let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left) {
                move.setIntegerValueField(.mouseEventDeltaX, value: 40)
                service.route(type: .mouseMoved, event: move, from: e)
            }
            try? await Task.sleep(nanoseconds: 4_000_000)
        }
        service.cursor.contactFrame(fingers: 0)
        try? await Task.sleep(nanoseconds: 250_000_000)       // longer than the launch retries after a lift
        check("Momentum: with no pad being read, a flick does not launch a glide", !service.cursor.isGliding)

        e.enabled = false
        check("Momentum: pausing Perch stops cursor coast", !service.cursor.isRunning && !service.isListening)
        e.enabled = true
        check("Momentum: resuming starts it again", service.cursor.isRunning)

        let began = ProcessInfo.processInfo.systemUptime
        service.apply(off)
        let took = ProcessInfo.processInfo.systemUptime - began
        check("Momentum: switching it off stops it cleanly and at once", !service.isListening && !service.cursor.isRunning
              && !service.cursor.isGliding && took < 0.3, String(format: "took %.3f s", took))
    }

    /// The wheel flywheel's lifecycle, on a service of its own. Nothing is posted: only clicks the flywheel must leave alone are
    /// fed in, and the one it would take is never sent (it would scroll whatever is under the pointer). Off, it takes nothing and
    /// owns no timer; on, it only waits; pausing or switching it off stops it at once.
    private func wheelFlywheel() async {
        func wheel(_ lines: Int32, flags: CGEventFlags = []) -> CGEvent? {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: lines, wheel2: 0, wheel3: 0)
            e?.flags = flags
            return e
        }
        let off = config([])
        var on = off
        var settings = MomentumSettings()
        settings.scroll.enabled = true
        on.setDeviceSettings(DeviceSettings(momentum: settings), for: .proX2Superstrike)
        let e = Engine(config: on)
        let service = MomentumService()
        service.bind(engine: e)
        let driver = service.wheel
        func offer(_ ev: CGEvent?, device: DeviceKind? = .proX2Superstrike, age: TimeInterval = 0.1) -> Bool {
            guard let ev else { return false }
            return service.wheelClick(ev, device: device, deviceAge: age, from: e)
        }

        service.apply(off)
        check("Wheel flywheel: off by default, nothing runs", !driver.isRunning && !driver.isTicking && !driver.isGliding && !service.isListening)
        check("Wheel flywheel: off, it takes no click", !offer(wheel(1)))

        service.apply(on)
        check("Wheel flywheel: switched on, it waits and owns no timer", driver.isRunning && service.isListening && !driver.isTicking && !driver.isGliding)
        check("Wheel flywheel: a modifier held leaves the click alone", !offer(wheel(1, flags: .maskCommand)))
        let continuous = wheel(1)
        continuous?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        check("Wheel flywheel: a scroll that is already smooth is left alone", !offer(continuous))
        let ours = wheel(1)
        ours?.setIntegerValueField(.eventSourceUserData, value: ActionRunner.sourceTag)
        check("Wheel flywheel: Perch's own scroll is never taken", !offer(ours))
        check("Wheel flywheel: a mouse that has not got it on is left alone", !offer(wheel(1), device: .istPro))
        check("Wheel flywheel: the trackpad is never taken", !offer(wheel(1), device: .trackpad))
        check("Wheel flywheel: with no mouse in use it takes nothing", !offer(wheel(1), device: nil))
        check("Wheel flywheel: a mouse that has gone quiet takes nothing", !offer(wheel(1), age: Engine.scrollAttributionWindow + 1))
        check("Wheel flywheel: none of that started a glide or a timer", !driver.isGliding && !driver.isTicking)

        e.enabled = false
        check("Wheel flywheel: pausing Perch stops it", !driver.isRunning && !service.isListening && !driver.isTicking)
        e.enabled = true
        check("Wheel flywheel: resuming starts it again", driver.isRunning)

        service.apply(off)
        check("Wheel flywheel: switching it off stops it cleanly", !driver.isRunning && !service.isListening && !driver.isTicking && !driver.isGliding)
    }

    /// The trackball scroll glide's lifecycle, on a service of its own. Nothing is posted: only releases that must not launch are
    /// fed in (nothing measured, a slow drift, a flick that went stale, a ball with the glide off), and a launch is never made, as
    /// it would scroll whatever is under the pointer. Off, it measures nothing and owns no timer; on, it only waits; pausing or
    /// switching it off stops it at once.
    private func scrollGlide() async {
        let off = config([])
        var on = off
        var settings = MomentumSettings()
        settings.scroll.enabled = true
        on.setDeviceSettings(DeviceSettings(momentum: settings), for: .istPro)
        let e = Engine(config: on)
        let service = MomentumService()
        service.bind(engine: e)
        let driver = service.scrollGlide
        func release(_ device: DeviceKind? = .istPro) -> Bool { service.ballReleased(device: device, gestureOpen: true, phases: true, from: e) }
        func roll(_ vertical: Int, times: Int, every ms: UInt64) async {
            for _ in 0..<times {
                service.ballScrolled(horizontal: 0, vertical: vertical, from: e)
                try? await Task.sleep(nanoseconds: ms * 1_000_000)
            }
        }

        service.apply(off)
        service.ballScrolled(horizontal: 0, vertical: 40, from: e)
        check("Scroll glide: off by default, nothing runs", !driver.isRunning && !driver.isTicking && !driver.isActive && !service.isListening)
        await roll(40, times: 12, every: 8)
        check("Scroll glide: off, a release launches nothing", !release() && !driver.isActive && !driver.isTicking)

        service.apply(on)
        check("Scroll glide: switched on, it waits and owns no timer", driver.isRunning && service.isListening && !driver.isTicking && !driver.isActive)
        check("Scroll glide: a release with nothing measured launches nothing", !release())

        await roll(2, times: 8, every: 20)                           // about 100 px/s: reading speed, not a flick
        check("Scroll glide: a slow drift launches nothing", !release() && !driver.isActive)

        await roll(40, times: 12, every: 8)                          // about 5000 px/s
        try? await Task.sleep(nanoseconds: 250_000_000)
        check("Scroll glide: a flick that went stale before the release launches nothing", !release() && !driver.isActive)

        await roll(40, times: 12, every: 8)
        check("Scroll glide: a ball that has not got it on glides no further", !release(.proX2Superstrike) && !driver.isActive)
        await roll(40, times: 12, every: 8)
        check("Scroll glide: the trackpad's scroll is another driver's", !release(.trackpad) && !release(nil) && !driver.isActive)
        service.ballMoved(from: e)
        service.scrollModeBegan(from: e)
        check("Scroll glide: none of that started a glide or a timer", !driver.isActive && !driver.isTicking)

        e.enabled = false
        check("Scroll glide: pausing Perch stops it", !driver.isRunning && !service.isListening && !driver.isTicking)
        e.enabled = true
        check("Scroll glide: resuming starts it again", driver.isRunning)

        service.apply(off)
        check("Scroll glide: switching it off stops it cleanly", !driver.isRunning && !service.isListening && !driver.isTicking && !driver.isActive)
    }

    /// Trackpad inertia scrolling's lifecycle and pass-through, on a service of its own: it never takes the real pad's contact feed,
    /// so no scroll here is ever the pad's, and every event is handed to the hook directly (built, never posted). A fast gesture and
    /// its native momentum must all go through untouched with nothing launched, Perch's own scrolls too; off, the hook does nothing.
    private func trackpadScroll() async {
        let off = config([])
        var on = off
        var settings = MomentumSettings()
        settings.scroll.enabled = true
        on.setDeviceSettings(DeviceSettings(momentum: settings), for: .trackpad)
        let e = Engine(config: on)
        let service = MomentumService()
        service.bind(engine: e)
        let driver = service.trackpadScroll
        func event(phase: Int64 = 0, momentum: Int64 = 0, vertical: Int32 = 40, ours: Bool = false) -> CGEvent? {
            guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: vertical, wheel2: 0, wheel3: 0) else { return nil }
            ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            ev.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            ev.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            if ours { ev.setIntegerValueField(.eventSourceUserData, value: ActionRunner.sourceTag) }
            return ev
        }
        /// A fast two-finger scroll and its native momentum; how many of them the hook dropped.
        func flick(ours: Bool = false) async -> Int {
            var dropped = 0
            func feed(_ ev: CGEvent?) { if let ev, service.trackpadScroll(ev, from: e) { dropped += 1 } }
            feed(event(phase: TrackpadScrollPhase.mayBegin, vertical: 0, ours: ours))
            feed(event(phase: TrackpadScrollPhase.began, ours: ours))
            for _ in 0..<12 {
                feed(event(phase: TrackpadScrollPhase.changed, ours: ours))
                try? await Task.sleep(nanoseconds: 8_000_000)
            }
            feed(event(phase: TrackpadScrollPhase.ended, vertical: 0, ours: ours))
            feed(event(momentum: TrackpadMomentumPhase.begin, ours: ours))
            for _ in 0..<5 { feed(event(momentum: TrackpadMomentumPhase.continue, ours: ours)) }
            feed(event(momentum: TrackpadMomentumPhase.end, vertical: 0, ours: ours))
            return dropped
        }

        service.apply(off)
        let droppedOff = await flick()
        check("Trackpad scroll: off by default, nothing runs and nothing is dropped",
              !driver.isRunning && !service.isListening && droppedOff == 0 && !service.scrollGlide.isActive)

        service.apply(on)
        check("Trackpad scroll: switched on, it and the glide emitter wait", driver.isRunning && service.scrollGlide.isRunning
              && service.isListening && !service.scrollGlide.isTicking)
        let droppedUnseen = await flick()
        check("Trackpad scroll: a gesture the pad did not see goes through untouched, momentum and all",
              droppedUnseen == 0 && !driver.isSwallowingMomentum && !service.scrollGlide.isActive && !service.scrollGlide.isTicking,
              "\(droppedUnseen) dropped")
        let droppedOurs = await flick(ours: true)
        check("Trackpad scroll: Perch's own scrolls are never dropped", droppedOurs == 0 && !service.scrollGlide.isActive)
        service.noteActivity(.istPro, from: e)
        let droppedMouse = await flick()
        check("Trackpad scroll: with a mouse in use nothing is dropped", droppedMouse == 0 && !service.scrollGlide.isActive)

        e.enabled = false
        check("Trackpad scroll: pausing Perch stops it", !driver.isRunning && !service.scrollGlide.isRunning && !service.isListening)
        e.enabled = true
        check("Trackpad scroll: resuming starts it again", driver.isRunning && service.scrollGlide.isRunning)

        service.apply(off)
        let droppedAfter = await flick()
        check("Trackpad scroll: switching it off stops it cleanly", !driver.isRunning && !service.scrollGlide.isRunning
              && !service.isListening && droppedAfter == 0)
    }

    // MARK: Smooth scrolling

    private func smoothScrolling() async {
        await parkPointer()
        func wheel(_ lines: Int32, flags: CGEventFlags = []) -> CGEvent? {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: lines, wheel2: 0, wheel3: 0)
            e?.flags = flags
            return e
        }
        var on = config([])
        on.setDeviceSettings(DeviceSettings(smoothScroll: SmoothScrollSettings(enabled: true, smoothness: 0.2, distance: 1, acceleration: 0)), for: .proX2Superstrike)
        let e = Engine(config: on)

        // One click on a mouse that has it on: the click itself is swallowed and a glide of pixel scrolls arrives instead.
        e.noteDevice(kind: .proX2Superstrike)
        if let ev = wheel(1) {
            var swallowed = false
            let r = await collect(1.2) { swallowed = e.tapEvent(type: .scrollWheel, event: ev) }.filter { $0.type == .scrollWheel && $0.ours }
            let total = r.map(\.scrollV).reduce(0, +)
            check("Smooth scroll: the original wheel click is swallowed", swallowed)
            check("Smooth scroll: one click becomes many small scrolls", r.count > 8, "\(r.count) events")
            check("Smooth scroll: the glide adds up to one click's distance (60 px)", abs(total - 60) <= 1, "\(total) px")
            check("Smooth scroll: it only ever moves the way the wheel went", r.allSatisfy { $0.scrollV >= 0 && $0.scrollH == 0 }, "\(r.map(\.scrollV))")
            check("Smooth scroll: it eases out (the first step is larger than the last)", (r.first?.scrollV ?? 0) > (r.dropLast().last?.scrollV ?? 99), "\(r.first?.scrollV ?? -1) vs \(r.dropLast().last?.scrollV ?? -1)")
        }
        // Down is the other way.
        e.noteDevice(kind: .proX2Superstrike)
        if let ev = wheel(-2) {
            let r = await collect(1.5) { _ = e.tapEvent(type: .scrollWheel, event: ev) }.filter { $0.type == .scrollWheel && $0.ours }
            check("Smooth scroll: two clicks down travel 120 px down", abs(r.map(\.scrollV).reduce(0, +) + 120) <= 1, "\(r.map(\.scrollV).reduce(0, +))")
        }
        // Things that must be left alone.
        if let ev = wheel(1, flags: .maskCommand) {
            e.noteDevice(kind: .proX2Superstrike)
            check("Smooth scroll: a wheel click with a modifier held passes straight through", !e.tapEvent(type: .scrollWheel, event: ev))
        }
        if let ev = wheel(1) {
            e.noteDevice(kind: .proX2Superstrike)
            ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            check("Smooth scroll: a scroll that is already smooth (trackpad, free spin) is left alone", !e.tapEvent(type: .scrollWheel, event: ev))
        }
        if let ev = wheel(1) {
            e.noteDevice(kind: .istPro)          // a mouse that has not got it on
            check("Smooth scroll: another mouse is left alone", !e.tapEvent(type: .scrollWheel, event: ev))
        }
        if let ev = wheel(1) {
            let plain = Engine(config: config([]))
            plain.noteDevice(kind: .proX2Superstrike)
            check("Smooth scroll: off by default", !plain.tapEvent(type: .scrollWheel, event: ev))
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    // MARK: Scroll direction

    private func scrollDirection() async {
        func wheel(_ v: Int32, _ h: Int32 = 0) -> CGEvent? {
            CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: v, wheel2: h, wheel3: 0)
        }
        func vertical(_ e: CGEvent) -> Int64 { e.getIntegerValueField(.scrollWheelEventDeltaAxis1) }
        func horizontal(_ e: CGEvent) -> Int64 { e.getIntegerValueField(.scrollWheelEventDeltaAxis2) }

        var cfg = config([])
        cfg.setDeviceSettings(DeviceSettings(reverseVerticalScroll: true), for: .proX2Superstrike)
        let e = Engine(config: cfg)

        if let ev = wheel(3) {
            e.noteDevice(kind: .proX2Superstrike)
            _ = e.tapEvent(type: .scrollWheel, event: ev)
            check("Scroll direction: a reversed mouse's wheel is flipped", vertical(ev) == -3, "\(vertical(ev))")
            let point = ev.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), fixed = ev.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
            check("Scroll direction: the pixel and fixed-point amounts flip too (apps read those)", point < 0 && fixed < 0, "point \(point) fixed \(fixed)")
        }
        if let ev = wheel(3, 2) {
            e.noteDevice(kind: .proX2Superstrike)
            _ = e.tapEvent(type: .scrollWheel, event: ev)
            check("Scroll direction: only the chosen axis is flipped", vertical(ev) == -3 && horizontal(ev) == 2, "\(vertical(ev)) \(horizontal(ev))")
        }
        if let ev = wheel(3) {
            e.noteDevice(kind: .istPro)          // a different mouse is in use
            _ = e.tapEvent(type: .scrollWheel, event: ev)
            check("Scroll direction: another mouse is left alone", vertical(ev) == 3, "\(vertical(ev))")
        }
        if let ev = wheel(3) {
            e.noteDevice(kind: .proX2Superstrike)
            ev.setIntegerValueField(.scrollWheelEventScrollPhase, value: 4)     // a trackpad-style gesture
            _ = e.tapEvent(type: .scrollWheel, event: ev)
            check("Scroll direction: trackpad-style scrolling is left alone", vertical(ev) == 3, "\(vertical(ev))")
        }
        // Turned off, nothing changes.
        var off = config([])
        off.setDeviceSettings(DeviceSettings(reverseVerticalScroll: false), for: .proX2Superstrike)
        let plain = Engine(config: off)
        if let ev = wheel(3) {
            plain.noteDevice(kind: .proX2Superstrike)
            _ = plain.tapEvent(type: .scrollWheel, event: ev)
            check("Scroll direction: unchanged when not reversed", vertical(ev) == 3, "\(vertical(ev))")
        }
    }

    private func config(_ bindings: [ButtonBinding], profiles: [BindingProfile] = []) -> AppConfig {
        AppConfig(bindings: bindings, profiles: profiles)
    }

    private func bind(_ trigger: Trigger, _ spec: ActionSpec) -> ButtonBinding { ButtonBinding(trigger, spec) }

    /// Run `body`, wait, and return what our own actions posted meanwhile.
    private func collect(_ wait: Double = 0.3, _ body: () -> Void) async -> [Rec] {
        recs.removeAll()
        body()
        try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        return recs
    }

    private func press(_ engine: Engine, _ trigger: Trigger) {
        engine.trigger(trigger, down: true)
        engine.trigger(trigger, down: false)
    }

    private func keyDowns(_ r: [Rec]) -> [Int] { r.filter { $0.type == .keyDown && $0.ours }.map(\.keyCode) }
    private func keyUps(_ r: [Rec]) -> [Int] { r.filter { $0.type == .keyUp && $0.ours }.map(\.keyCode) }

    private let bit5 = Trigger(.hidBit, 5)
    private let bit3 = Trigger(.hidBit, 3)

    private func centreOfWindow() -> CGPoint {
        let f = window?.frame ?? .zero
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGPoint(x: f.midX, y: primaryHeight - f.midY)
    }

    private func parkPointer() async {
        CGWarpMouseCursorPosition(centreOfWindow())
        CGAssociateMouseAndMouseCursorPosition(1)
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    private func mouseEvent(_ type: CGEventType, button: Int) -> CGEvent? {
        let cg: CGMouseButton = button == 0 ? .left : (button == 1 ? .right : .center)
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: centreOfWindow(), mouseButton: cg)
        e?.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
        return e
    }

    // MARK: Tests

    private func shortcuts() async {
        let mods = ["command", "option", "shift"]
        let e = Engine(config: config([bind(bit5, ActionSpec(.shortcut, keyCode: kK, modifiers: mods))]))
        let r = await collect { press(e, bit5) }
        let unknown = ActionCatalog.entries.compactMap { $0.spec?.kind == .system ? $0.spec?.systemAction : nil }
            .filter { !SystemActions.handled.contains($0) }
        check("Catalogue: every system action is implemented", unknown.isEmpty, "missing \(unknown)")
        check("Shortcut: key goes down then up", keyDowns(r) == [kK] && keyUps(r) == [kK], "\(r.map(\.keyCode))")
        let want: CGEventFlags = [.maskCommand, .maskAlternate, .maskShift]
        check("Shortcut: carries Cmd+Option+Shift", r.first(where: { $0.type == .keyDown })?.flags.isSuperset(of: want) == true)

        // Held shortcut: stays down while the button is down.
        let held = await collect {
            e.trigger(bit5, down: true)
        }
        check("Shortcut: held button holds the key", keyDowns(held) == [kK] && keyUps(held).isEmpty)
        let released = await collect { e.trigger(bit5, down: false) }
        check("Shortcut: releasing lifts the key", keyUps(released) == [kK])

        let arrows = Engine(config: config([bind(bit5, ActionSpec(.shortcut, keyCode: kLeftArrow, modifiers: ["option", "shift"]))]))
        let a = await collect { press(arrows, bit5) }
        check("Shortcut: arrow keys carry the Fn flag", a.first(where: { $0.type == .keyDown })?.flags.contains(.maskSecondaryFn) == true)
    }

    private func mouseClicks() async {
        await parkPointer()
        let names = ["left", "right", "middle", "back", "forward"]
        let downs: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .otherMouseDown, .otherMouseDown]
        let ups: [CGEventType] = [.leftMouseUp, .rightMouseUp, .otherMouseUp, .otherMouseUp, .otherMouseUp]
        for b in 0...4 {
            let e = Engine(config: config([bind(bit5, ActionSpec(.mouseClick, button: b))]))
            let r = await collect { press(e, bit5) }.filter(\.ours)
            let ok = r.count == 2 && r[0].type == downs[b] && r[1].type == ups[b] && r[0].button == b && r[0].clickState == 1
            check("Mouse click: \(names[b]) button", ok, "\(r.map { "\($0.type.rawValue)/b\($0.button)/c\($0.clickState)" })")
        }

        let dbl = Engine(config: config([bind(bit5, ActionSpec(.mouseClick, button: 0, clickCount: 2))]))
        let r = await collect { dbl.trigger(bit5, down: true); dbl.trigger(bit5, down: false) }.filter(\.ours)
        check("Mouse click: double click sends click states 1,1,2,2",
              r.map(\.clickState) == [1, 1, 2, 2], "\(r.map(\.clickState))")

        // Holding the remapped button must turn real movement into drags, or dragging fails.
        let drag = Engine(config: config([bind(bit5, ActionSpec(.mouseClick, button: 0))]))
        drag.trigger(bit5, down: true)
        if let move = mouseEvent(.mouseMoved, button: 0) {
            _ = drag.tapEvent(type: .mouseMoved, event: move)
            check("Mouse click: movement while held becomes a drag", move.type == .leftMouseDragged, "type \(move.type.rawValue)")
        }
        drag.trigger(bit5, down: false)
        if let move = mouseEvent(.mouseMoved, button: 0) {
            _ = drag.tapEvent(type: .mouseMoved, event: move)
            check("Mouse click: movement after release is a plain move", move.type == .mouseMoved, "type \(move.type.rawValue)")
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }

    private func scrolling() async {
        await parkPointer()
        let expectations: [(String, Bool, Int)] = [("up", true, 1), ("down", true, -1), ("left", false, 1), ("right", false, -1)]
        for (dir, vertical, sign) in expectations {
            let e = Engine(config: config([bind(bit5, ActionSpec(.scrollStep, direction: dir))]))
            let r = await collect { press(e, bit5) }.filter { $0.type == .scrollWheel }
            let value = vertical ? r.first?.scrollV : r.first?.scrollH
            check("Scroll step: \(dir)", (value ?? 0) * sign > 0, "got \(String(describing: value))")
        }
    }

    private func media() async {
        let volumeBefore = systemVolume()
        let sequence: [(String, Int)] = [("volumeUp", 0), ("volumeDown", 1), ("mute", 7), ("mute", 7),
                                         ("brightnessUp", 2), ("brightnessDown", 3)]
        var volumeAfterUp: Int?
        for (name, key) in sequence {
            let e = Engine(config: config([bind(bit5, ActionSpec(.media, mediaKey: name))]))
            let r = await collect(0.4) { press(e, bit5) }.filter { $0.mediaKey != nil }
            check("Media key: \(name)", r.count == 2 && r[0].mediaKey == key && r[0].mediaDown && !r[1].mediaDown,
                  "\(r.map { "\($0.mediaKey ?? -1)/\($0.mediaDown)" })")
            if name == "volumeUp" { volumeAfterUp = systemVolume() }
        }
        if let before = volumeBefore, let up = volumeAfterUp, before < 100 {
            check("Media key: volume up really raised the system volume", up > before, "\(before) -> \(up)")
        }
        if let before = volumeBefore, let after = systemVolume() {
            check("Media keys: the volume ended where it started", after == before, "\(before) -> \(after)")
        }
    }

    private func systemVolume() -> Int? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "output volume of (get volume settings)"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func typing() async {
        let e = Engine(config: config([bind(bit5, ActionSpec(.typeText, target: "héllo"))]))
        let r = await collect(0.5) { press(e, bit5) }
        let typed = r.filter { $0.type == .keyDown && $0.ours }.map(\.text).joined()
        check("Type text: sends the text, accents included", typed == "héllo", "typed '\(typed)'")
    }

    private func shell() async {
        let path = NSTemporaryDirectory() + "trackball-selftest-\(UUID().uuidString)"
        let e = Engine(config: config([bind(bit5, ActionSpec(.shell, target: "touch '\(path)'"))]))
        press(e, bit5)
        try? await Task.sleep(nanoseconds: 800_000_000)
        let ok = FileManager.default.fileExists(atPath: path)
        try? FileManager.default.removeItem(atPath: path)
        check("Shell command: runs", ok)
    }

    private func launching() async {
        let bundle = "com.apple.calculator"
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).forEach { $0.terminate() }
        try? await Task.sleep(nanoseconds: 500_000_000)
        let e = Engine(config: config([bind(bit5, ActionSpec(.launch, target: "/System/Applications/Calculator.app"))]))
        press(e, bit5)
        var launched = false
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty { launched = true; break }
        }
        check("Open app: launches the app", launched)
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).forEach { $0.terminate() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func wheelBindings() async {
        let tiltLeft = Trigger(.wheel, WheelDirection.tiltLeft.rawValue)
        let e = Engine(config: config([bind(tiltLeft, ActionSpec(.shortcut, keyCode: kLeftArrow, modifiers: ["option", "shift"]))]))
        let r = await collect { e.wheel(.tiltLeft) }
        check("Tilt binding: one notch runs the action once", keyDowns(r) == [kLeftArrow] && keyUps(r) == [kLeftArrow], "\(r.map(\.keyCode))")

        func scrollEvent(vertical: Int32, horizontal: Int32) -> CGEvent? {
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0)
        }
        if let h = scrollEvent(vertical: 0, horizontal: 30), let v = scrollEvent(vertical: 30, horizontal: 0) {
            e.wheel(.tiltLeft)
            check("Tilt binding: its native sideways scroll is swallowed", e.tapEvent(type: .scrollWheel, event: h))
            check("Tilt binding: vertical scrolling is left alone", !e.tapEvent(type: .scrollWheel, event: v))
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
        if let h = scrollEvent(vertical: 0, horizontal: 30) {
            check("Tilt binding: swallowing stops after the notch", !e.tapEvent(type: .scrollWheel, event: h))
        }
        let none = await collect { e.wheel(.tiltRight) }
        check("Tilt binding: an unbound direction does nothing", none.filter(\.ours).isEmpty)
    }

    private func buttonSwallowing() async {
        let bit4 = Trigger(.hidBit, 4)
        let e = Engine(config: config([bind(bit3, ActionSpec(.shortcut, keyCode: kK))]))
        e.noteDevice(productID: 0x01A9)
        func tap(_ type: CGEventType, _ button: Int, _ engine: Engine) -> Bool {
            guard let ev = mouseEvent(type, button: button) else { return false }
            return engine.tapEvent(type: type, event: ev)
        }
        check("Button binding: the bound button's press is swallowed", tap(.otherMouseDown, 3, e))
        check("Button binding: and so is its release", tap(.otherMouseUp, 3, e))
        check("Button binding: an unbound button passes through", !tap(.otherMouseDown, 4, e) && !tap(.otherMouseUp, 4, e))
        check("Button binding: the main button passes through", !tap(.leftMouseDown, 0, e) && !tap(.leftMouseUp, 0, e))
        _ = bit4
    }

    private func profiles() async {
        let appID = "com.example.selftest"
        let cfg = config(
            [bind(bit5, ActionSpec(.shortcut, keyCode: kK)), bind(bit3, ActionSpec(.shortcut, keyCode: kK))],
            profiles: [
                BindingProfile(device: .huge, bindings: [
                    bind(bit5, ActionSpec(.shortcut, keyCode: kJ)),
                    ButtonBinding(bit3, ActionSpec(.passthrough)),
                ]),
                BindingProfile(app: appID, appName: "Self Test", bindings: [bind(bit5, ActionSpec(.shortcut, keyCode: kL))]),
            ])
        let e = Engine(config: cfg)

        func which(_ pid: Int, app: String?) async -> [Int] {
            e.noteDevice(productID: pid)
            e.frontmostApp = app
            return keyDowns(await collect(0.2) { press(e, bit5) })
        }
        let ist = 0x01A9, huge = 0x010D
        check("Profiles: the base applies to the IST Pro", await which(ist, app: nil) == [kK])
        check("Profiles: the HUGE profile overrides it", await which(huge, app: nil) == [kJ])
        check("Profiles: an app profile beats the device profile", await which(huge, app: appID) == [kL])
        check("Profiles: and applies on the IST Pro too", await which(ist, app: appID) == [kL])
        check("Profiles: leaving the app returns to the device's own", await which(huge, app: "com.other") == [kJ])

        // Passthrough: the HUGE leaves Back alone; the IST Pro still remaps it.
        e.frontmostApp = nil
        e.noteDevice(productID: huge)
        let hugeBack = keyDowns(await collect(0.2) { press(e, bit3) })
        var swallowed = false
        if let ev = mouseEvent(.otherMouseDown, button: 3) { swallowed = e.tapEvent(type: .otherMouseDown, event: ev) }
        check("Profiles: a passthrough leaves the button alone on that mouse", hugeBack.isEmpty && !swallowed, "keys \(hugeBack) swallowed \(swallowed)")
        e.noteDevice(productID: ist)
        let istBack = keyDowns(await collect(0.2) { press(e, bit3) })
        check("Profiles: and the other mouse still remaps it", istBack == [kK], "\(istBack)")

        // A release runs the action its press started, even if the app in front changed.
        e.noteDevice(productID: ist)
        e.frontmostApp = nil
        _ = await collect(0.1) { e.trigger(bit5, down: true) }
        e.frontmostApp = appID
        let up = await collect(0.2) { e.trigger(bit5, down: false) }
        check("Profiles: a release matches its press even after switching app", keyUps(up) == [kK], "\(keyUps(up))")
    }

    /// Trackpad gestures. Nothing here touches the pad: the framework's functions are looked up, synthetic frames go through the
    /// recogniser, and a recognised gesture goes through the same binding lookup and action runner as a mouse button.
    private func trackpad() async {
        let found = MultitouchAPI.requiredSymbols.filter { dlsym(dlopen(MultitouchAPI.path, RTLD_NOW), $0) == nil }
        check("Trackpad: the multitouch framework and the functions Perch needs are there", found.isEmpty, "missing \(found)")

        var recogniser = TrackpadGestureRecognizer()
        var events: [TrackpadGesture] = []
        func frame(_ t: Double, _ fingers: [(Int, Double)]) {
            events += recogniser.process(TrackpadFrame(time: t, fingers: fingers.map { TrackpadFinger(id: $0.0, x: $0.1, y: 0.5, state: 4) })).map(\.gesture)
        }
        for i in 0..<10 { frame(Double(i) * 0.008, [(1, 0.4), (2, 0.5), (3, 0.6)]) }
        frame(0.1, [])
        check("Trackpad: synthetic frames of a three-finger tap are recognised as one", events == [.threeFingerTap], "\(events)")
        events = []
        for i in 0..<30 {
            let shift = 0.01 * Double(i)
            frame(1 + Double(i) * 0.008, [(1, 0.4 + shift), (2, 0.5 + shift), (3, 0.6 + shift)])
        }
        frame(1.3, [])
        check("Trackpad: synthetic frames of a three-finger swipe right are recognised as one", events == [.threeFingerSwipeRight], "\(events)")

        let tap = TrackpadGesture.threeFingerTap.trigger
        let swipe = TrackpadGesture.threeFingerSwipeLeft.trigger
        let appID = "com.example.selftest"
        var cfg = config([])
        cfg.setOwnBindings([bind(tap, ActionSpec(.shortcut, keyCode: kJ)), bind(swipe, ActionSpec(.shortcut, keyCode: kK))], in: BindingScope(device: .trackpad))
        cfg.setOwnBindings([bind(tap, ActionSpec(.shortcut, keyCode: kL)), ButtonBinding(swipe, ActionSpec(.passthrough))],
                           in: BindingScope(device: .trackpad, app: appID), appName: "Self Test")
        let e = Engine(config: cfg)
        e.frontmostApp = nil
        let plain = await collect(0.2) { e.trackpadGesture(.threeFingerTap) }
        check("Trackpad: a bound gesture runs its action", keyDowns(plain) == [kJ] && keyUps(plain) == [kJ], "\(keyDowns(plain))")
        let unbound = await collect(0.2) { e.trackpadGesture(.fourFingerTap) }
        check("Trackpad: a gesture with no binding does nothing", unbound.filter(\.ours).isEmpty)
        e.frontmostApp = appID
        let inApp = await collect(0.2) { e.trackpadGesture(.threeFingerTap) }
        check("Trackpad: an app's own binding beats the trackpad's", keyDowns(inApp) == [kL], "\(keyDowns(inApp))")
        let left = await collect(0.2) { e.trackpadGesture(.threeFingerSwipeLeft) }
        check("Trackpad: a passthrough in an app leaves the gesture alone there", left.filter(\.ours).isEmpty)
        e.frontmostApp = nil
        e.enabled = false
        let paused = await collect(0.2) { e.trackpadGesture(.threeFingerTap) }
        check("Trackpad: nothing runs while Perch is paused", paused.filter(\.ours).isEmpty)
    }

    /// Roll the ball by `counts` in one direction, in reports of about 5 counts.
    private func roll(_ e: Engine, dx: Double = 0, dy: Double = 0, counts: Double) {
        let n = max(Int(counts / 5), 1)
        for _ in 0..<n { e.rawMotion(dx: dx * 5, dy: dy * 5) }
    }

    /// Short press and long press on a Logitech-style control.
    private func pressStyles() async {
        let t = Trigger(.control, LogitechControls.holdNext)
        let spec = PressSpec(longPressSeconds: 0.2, actions: [
            PressSpec.shortKey: ActionSpec(.shortcut, keyCode: kJ),
            PressSpec.longKey: ActionSpec(.shortcut, keyCode: kK),
        ])
        let e = Engine(config: config([ButtonBinding(t, ActionSpec(.press, press: spec))]))
        let short = await collect(0.4) {
            e.trigger(t, down: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { e.trigger(t, down: false) }
        }
        check("Press: a quick press runs the short action", keyDowns(short) == [kJ], "got \(keyDowns(short))")
        let long = await collect(0.8) {
            e.trigger(t, down: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { e.trigger(t, down: false) }
        }
        check("Press: holding runs the long action, and only that", keyDowns(long) == [kK], "got \(keyDowns(long))")
        let early = await collect(0.35) { e.trigger(t, down: true) }
        check("Press: the long action runs while the button is still held", keyDowns(early) == [kK], "got \(keyDowns(early))")
        e.trigger(t, down: false)
        e.cancelEverything()
    }

    private func gestures() async {
        let back = bit3
        let actions: [String: ActionSpec] = [
            "tap": ActionSpec(.shortcut, keyCode: kJ),
            "up": ActionSpec(.shortcut, keyCode: kK),
            "right": ActionSpec(.shortcut, keyCode: kL),
        ]
        var spec = GestureSpec(threshold: 100, showFeedback: false, actions: actions)
        let e = Engine(config: config([bind(back, ActionSpec(.gesture, gesture: spec))]))

        // No trail: the action runs as soon as the swipe is long enough, while the button is
        // still held. Nothing more runs on release.
        func gesture(_ name: String, _ expect: [Int], _ move: () -> Void) async {
            let r = await collect(0.3) {
                e.trigger(back, down: true)
                move()
                e.trigger(back, down: false)
            }
            check("Gesture (immediate): \(name)", keyDowns(r) == expect, "got \(keyDowns(r))")
        }
        await gesture("a quick press runs the tap action", [kJ]) { roll(e, dx: 1, counts: 10) }
        await gesture("swipe up", [kK]) { roll(e, dy: -1, counts: 160) }
        await gesture("swipe right", [kL]) { roll(e, dx: 1, counts: 160) }
        await gesture("an unassigned direction does nothing", []) { roll(e, dx: -1, counts: 160) }
        await gesture("a diagonal does nothing", []) { roll(e, dx: 1, dy: -1, counts: 200) }
        await gesture("rolling on the same way runs it once", [kK]) { roll(e, dy: -1, counts: 450) }
        await gesture("a second swipe in another direction runs while still held", [kK, kL]) {
            roll(e, dy: -1, counts: 160); roll(e, dx: 1, counts: 160)
        }
        await gesture("the same swipe again after a pause runs again", [kK, kK]) {
            roll(e, dy: -1, counts: 160)
            Thread.sleep(forTimeInterval: 0.35)
            roll(e, dy: -1, counts: 160)
        }

        let held = await collect(0.3) {
            e.trigger(back, down: true)
            roll(e, dy: -1, counts: 160)
        }
        check("Gesture (immediate): it runs before the button is let go", keyDowns(held) == [kK], "got \(keyDowns(held))")
        let afterRelease = await collect(0.3) { e.trigger(back, down: false) }
        check("Gesture (immediate): letting go afterwards runs nothing more", keyDowns(afterRelease).isEmpty,
              "got \(keyDowns(afterRelease))")

        // Trail on: the swipe is previewed and runs when the button is let go.
        let p = Engine(config: config([bind(back, ActionSpec(.gesture, gesture: GestureSpec(
            threshold: 100, showFeedback: true, actions: actions)))]))
        let early = await collect(0.3) {
            p.trigger(back, down: true)
            roll(p, dy: -1, counts: 160)
        }
        check("Gesture (preview): nothing runs while the button is held", keyDowns(early).isEmpty, "got \(keyDowns(early))")
        let onRelease = await collect(0.3) { p.trigger(back, down: false) }
        check("Gesture (preview): it runs on release", keyDowns(onRelease) == [kK], "got \(keyDowns(onRelease))")
        let cancelled = await collect(0.3) {
            p.trigger(back, down: true)
            roll(p, dy: -1, counts: 160); roll(p, dy: 1, counts: 160)
            p.trigger(back, down: false)
        }
        check("Gesture (preview): out and back cancels", keyDowns(cancelled).isEmpty, "got \(keyDowns(cancelled))")
        p.cancelEverything()

        e.trigger(back, down: true)
        let frozen = e.pointerFrozen
        e.trigger(back, down: false)
        check("Gesture: the pointer is held still during it, then released", frozen && !e.pointerFrozen,
              "frozen \(frozen) after \(e.pointerFrozen)")

        spec.freezePointer = false
        let loose = Engine(config: config([bind(back, ActionSpec(.gesture, gesture: spec))]))
        loose.trigger(back, down: true)
        let looseFrozen = loose.pointerFrozen
        loose.trigger(back, down: false)
        check("Gesture: the pointer is left alone when freezing is off", !looseFrozen)

        // A swipe that leads to a toggle action (scroll mode) must flip it once, not hold it.
        let toggle = Engine(config: config([bind(back, ActionSpec(.gesture, gesture: GestureSpec(
            showFeedback: false, actions: ["up": ActionSpec(.scrollMode, mode: .hold)])))]))
        toggle.trigger(back, down: true)
        roll(toggle, dy: -1, counts: 160)
        toggle.trigger(back, down: false)
        check("Gesture: a swipe turns scroll mode on (as a toggle)", toggle.scrollModeActive)
        toggle.cancelEverything()
        e.cancelEverything()
        loose.cancelEverything()
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    // MARK: Macros

    /// Stands in for the real runner, so these checks send no input at all: they see what a macro asked for, not what it did.
    private final class WrittenDownMacroRunner: MacroRunner {
        private let lock = NSLock()
        private var all: [MacroOp] = []
        func perform(_ op: MacroOp) { lock.lock(); all.append(op); lock.unlock() }
        var ops: [MacroOp] { lock.lock(); defer { lock.unlock() }; return all }
        func clear() { lock.lock(); all.removeAll(); lock.unlock() }
    }

    private func macros() async {
        let runner = WrittenDownMacroRunner()
        MacroPlayer.runnerFactory = { runner }
        defer { MacroPlayer.shared.stopAll(); MacroPlayer.runnerFactory = { MacroEventRunner() } }
        func settle(_ seconds: Double = 0.4) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

        // The model: a macro with a step and a member this version does not know comes out of the config file as it went in.
        let unknown = (try? JSONDecoder().decode(MacroStep.self, from: Data(#"{"type":"zoom","by":2}"#.utf8))) ?? .wait(10)
        let spotlight = PerchMacro(id: "selftest-spotlight", name: "Spotlight calc", ifRunning: .restart, steps: [
            .key(0xE3, .down), .key(0x2C), .key(0xE3, .up), .wait(20), .text("calc"), .key(0x28), unknown])
        var cfg = config([bind(bit3, ActionSpec(.macro, target: spotlight.id))])
        cfg.macroList = [spotlight]
        let reread = (try? ConfigStore.decode(ConfigStore.encode(cfg))) ?? AppConfig(bindings: [])
        check("Macros: a macro, with a step Perch does not know, survives the config file", reread == cfg && !reread.macroList[0].steps[6].isKnown)

        // The planner.
        let expected: [MacroOp] = [.key(usage: 0xE3, down: true), .key(usage: 0x2C, down: true), .key(usage: 0x2C, down: false), .key(usage: 0xE3, down: false),
                                   .wait(ms: 20), .text("calc"), .key(usage: 0x28, down: true), .key(usage: 0x28, down: false)]
        check("Macros: the steps become the operations they say, and the step Perch does not know is skipped", MacroPlanner.pass(spotlight) == expected)
        check("Macros: a binding finds its macro, and a missing one is 'Macro not found'",
              cfg.resolveMacro(cfg.bindings[0].action).macro?.id == spotlight.id
                && cfg.resolveMacro(ActionSpec(.macro, target: "gone")).title == "Macro not found")

        // A button bound to it, through the engine, with the fake runner.
        let e = Engine(config: cfg)
        e.frontmostApp = nil
        runner.clear()
        e.trigger(bit3, down: true); e.trigger(bit3, down: false)
        await settle()
        check("Macros: a bound button plays its macro through the runner", runner.ops == expected.filter { if case .wait = $0 { return false } else { return true } },
              "\(runner.ops)")

        // One that is not there.
        var flashed = ""
        var lost = config([bind(bit3, ActionSpec(.macro, target: "gone"))])
        lost.macroList = [spotlight]
        let missing = Engine(config: lost)
        missing.onFlash = { flashed = $0 }
        runner.clear()
        missing.trigger(bit3, down: true); missing.trigger(bit3, down: false)
        await settle(0.2)
        check("Macros: a binding whose macro is missing plays nothing and says so", runner.ops.isEmpty && flashed == "Macro not found", "\(flashed)")

        // Repeat while held: loops while the button is down, finishes the pass when it is let go, and holds nothing.
        let loop = PerchMacro(id: "selftest-loop", name: "Loop", mode: .repeatWhileHeld, steps: [.key(0xE1, .down), .key(0x04), .wait(40), .key(0xE1, .up)])
        var held = config([bind(bit3, ActionSpec(.macro, target: loop.id))])
        held.macroList = [loop]
        let h = Engine(config: held)
        runner.clear()
        h.trigger(bit3, down: true)
        await settle(0.3)
        h.trigger(bit3, down: false)
        await settle(0.3)
        let heldOps = runner.ops
        let downs = heldOps.filter { $0 == .key(usage: 0x04, down: true) }.count
        check("Macros: a repeat-while-held macro loops while the button is down", downs >= 3, "\(downs) passes")
        await settle(0.2)
        check("Macros: letting go ends the loop at the end of a pass, with nothing held",
              runner.ops.count == heldOps.count && runner.ops.last == .key(usage: 0xE1, down: false) && !MacroPlayer.shared.isRunning(loop.id))

        // Pause stops it and lets go.
        let sticky = PerchMacro(id: "selftest-toggle", name: "Toggle", mode: .toggle, steps: [.key(0xE1, .down), .wait(60_000)])
        var tog = config([bind(bit3, ActionSpec(.macro, target: sticky.id))])
        tog.macroList = [sticky]
        let t = Engine(config: tog)
        runner.clear()
        t.trigger(bit3, down: true); t.trigger(bit3, down: false)
        await settle(0.2)
        check("Macros: a toggle macro starts on one press", MacroPlayer.shared.isRunning(sticky.id) && runner.ops == [.key(usage: 0xE1, down: true)])
        t.enabled = false
        check("Macros: pausing Perch stops it and lets go of what it held, at once",
              runner.ops.last == .key(usage: 0xE1, down: false))
        await settle(0.2)
        check("Macros: nothing is left running after a pause", !MacroPlayer.shared.isRunning(sticky.id))
        runner.clear()
        t.trigger(bit3, down: true)
        await settle(0.2)
        check("Macros: nothing starts while Perch is paused", runner.ops.isEmpty)

        // A wheel notch and a trackpad gesture have no held, so a repeat-while-held macro plays once.
        var notch = config([bind(Trigger(.wheel, WheelDirection.up.rawValue), ActionSpec(.macro, target: loop.id))])
        notch.macroList = [loop]
        let w = Engine(config: notch)
        runner.clear()
        w.wheel(.up)
        await settle(0.4)
        check("Macros: a wheel notch plays a repeat-while-held macro once", runner.ops.filter { $0 == .key(usage: 0x04, down: true) }.count == 1, "\(runner.ops)")
        var pad = config([])
        pad.setOwnBindings([bind(TrackpadGesture.threeFingerTap.trigger, ActionSpec(.macro, target: loop.id))], in: BindingScope(device: .trackpad))
        pad.macroList = [loop]
        let p = Engine(config: pad)
        p.frontmostApp = nil
        runner.clear()
        p.trackpadGesture(.threeFingerTap)
        await settle(0.4)
        check("Macros: a trackpad gesture plays its macro, once", runner.ops.filter { $0 == .key(usage: 0x04, down: true) }.count == 1, "\(runner.ops)")

        // A macro never runs inside a gesture button's swipe or a short/long press, so macros cannot chain.
        var nested = config([bind(bit3, ActionSpec(.gesture, gesture: GestureSpec(showFeedback: false, actions: ["tap": ActionSpec(.macro, target: spotlight.id)])))])
        nested.macroList = [spotlight]
        let n = Engine(config: nested)
        runner.clear()
        n.trigger(bit3, down: true); n.trigger(bit3, down: false)
        await settle(0.3)
        check("Macros: a macro inside a gesture button does not run", runner.ops.isEmpty, "\(runner.ops)")

        // Never a shell command, whatever the file says.
        let sneaky = PerchMacro(id: "selftest-sneaky", name: "Sneaky", steps: [.action(ActionSpec(.shell, target: "touch /tmp/perch-selftest-should-not-exist")), .action(ActionSpec(.macro, target: spotlight.id)), .key(0x04)])
        var sn = config([bind(bit3, ActionSpec(.macro, target: sneaky.id))])
        sn.macroList = [sneaky]
        let s = Engine(config: sn)
        runner.clear()
        s.trigger(bit3, down: true); s.trigger(bit3, down: false)
        await settle(0.3)
        check("Macros: a shell command or another macro as a step is never run",
              runner.ops == [.key(usage: 0x04, down: true), .key(usage: 0x04, down: false)], "\(runner.ops)")
    }

    private func incomplete() async {
        let e = Engine(config: config([
            bind(bit5, ActionSpec(.shortcut, keyCode: nil)),
            bind(bit3, ActionSpec(.launch, target: "")),
        ]))
        let r = await collect(0.2) { press(e, bit5); press(e, bit3) }
        check("Half-finished bindings do nothing", r.filter(\.ours).isEmpty)
    }

    // MARK: Recording tap and the window that absorbs input

    private func startRecording() -> Bool {
        var mask: CGEventMask = 0
        let types: [CGEventType] = [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .scrollWheel]
        for t in types { mask |= CGEventMask(1) << CGEventMask(t.rawValue) }
        mask |= CGEventMask(1) << 14                       // NX_SYSDEFINED: media and display keys
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
            callback: { _, type, event, info in
                if let info {
                    let me = Unmanaged<SelfTest>.fromOpaque(info).takeUnretainedValue()
                    MainActor.assumeIsolated { me.record(type: type, event: event) }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: context) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        return true
    }

    private func record(type: CGEventType, event: CGEvent) {
        var r = Rec(type: type)
        r.ours = ActionRunner.isOurs(event)
        r.flags = event.flags
        switch type {
        case .keyDown, .keyUp:
            r.keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            var length = 0
            var buffer = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &buffer)
            r.text = String(utf16CodeUnits: buffer, count: length)
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            r.button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            r.clickState = Int(event.getIntegerValueField(.mouseEventClickState))
        case .scrollWheel:
            r.scrollV = Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
            r.scrollH = Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
        default:
            if let ns = NSEvent(cgEvent: event), ns.type == .systemDefined, ns.subtype.rawValue == 8 {
                r.mediaKey = (ns.data1 & 0xFFFF0000) >> 16
                r.mediaDown = ((ns.data1 & 0xFF00) >> 8) == 0xA
            }
        }
        recs.append(r)
    }

    private func openAbsorbingWindow() {
        let w = AbsorbingWindow(contentRect: NSRect(x: 200, y: 200, width: 360, height: 220),
                                styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = .floating
        w.backgroundColor = .windowBackgroundColor
        w.contentView = AbsorbingView(frame: NSRect(x: 0, y: 0, width: 360, height: 220))
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
}

// MARK: Audio (read-only)

extension SelfTest {
    /// `--selftest-audio`: what the CoreAudio layer sees, with a few sanity checks. Strictly read-only: it lists devices, the two
    /// defaults and each level, and never calls `setDefault`, `setMuted` or `setVolume`. It runs on its own, not as part of `--selftest`,
    /// because the full self-test fires real media keys. The output names local hardware, so it stays out of commits.
    static func audioReport() -> String {
        let hardware = CoreAudioHardware()
        var lines: [String] = []
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            if !ok { failures += 1 }
            lines.append("\(ok ? "PASS" : "FAIL")  \(name)")
        }
        func describe(_ m: MuteControl) -> String {
            switch m { case .mute: "mute"; case .volumeOnly: "volume only"; case .none: "none"; case .ignored: "ignored"; case .needsWaveLink: "needs Wave Link" }
        }
        func describe(_ l: AudioLevel) -> String {
            let muted = l.muted.map { $0 ? "muted" : "not muted" } ?? "mute unknown"
            let volume = l.volume.map { String(format: "volume %.2f", $0) } ?? "volume unknown"
            return "\(muted), \(volume)"
        }

        let devices = hardware.devices()
        let defaultOutput = hardware.defaultUID(.output), defaultInput = hardware.defaultUID(.input)
        lines.append("Devices: \(devices.count)")
        for d in devices {
            let scopes = [d.hasOutput ? "output" : nil, d.hasInput ? "input" : nil].compactMap { $0 }.joined(separator: " + ")
            lines.append("- \(d.name)  [\(d.uid)]  \(scopes)")
            for scope in [AudioScope.output, .input] where d.has(scope) {
                let level = hardware.level(AudioKey(uid: d.uid, scope: scope))
                lines.append("    \(scope.rawValue): control \(describe(d.muteControl(for: scope))); \(describe(level))")
            }
        }
        func named(_ uid: String?) -> String {
            guard let uid else { return "none" }
            return devices.first { $0.uid == uid }.map { "\($0.name) [\(uid)]" } ?? "[\(uid)] (not listed)"
        }
        lines.append("Default output: \(named(defaultOutput))")
        lines.append("Default input: \(named(defaultInput))")

        check("every device has a UID", devices.allSatisfy { !$0.uid.isEmpty })
        check("UIDs are unique", Set(devices.map(\.uid)).count == devices.count)
        check("every device has an output or an input", devices.allSatisfy { $0.hasOutput || $0.hasInput })
        check("a scope a device lacks has no mute control",
              devices.allSatisfy { ($0.hasOutput || $0.outputMute == .none) && ($0.hasInput || $0.inputMute == .none) })
        check("the default output is a listed output", defaultOutput.map { u in devices.contains { $0.uid == u && $0.hasOutput } } ?? true)
        check("the default input is a listed input", defaultInput.map { u in devices.contains { $0.uid == u && $0.hasInput } } ?? true)
        lines.append("\n\(failures == 0 ? "All checks passed" : "\(failures) checks failed"). Nothing was written.")
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: Wave Link (read-only)

extension SelfTest {
    /// `--wavelink-probe`: connects the real `WaveLinkClient`, waits for the first snapshot, and prints it with the routing Perch would use
    /// for each CoreAudio input. Strictly read-only: the client only ever sends `getApplicationInfo` and `getInputDevices` here, nothing
    /// calls `setMuted`, and the CoreAudio side is only listed. The output names local hardware (and serial numbers), so it stays out of commits.
    static func waveLinkProbeReport() -> String {
        var lines: [String] = []
        let client = WaveLinkClient()
        let hardware = RoutedAudioHardware(base: CoreAudioHardware(), waveLink: client)
        func describe(_ m: MuteControl) -> String {
            switch m { case .mute: "mute"; case .volumeOnly: "volume only"; case .none: "none"; case .ignored: "ignored"; case .needsWaveLink: "needs Wave Link" }
        }
        // `wantsConnection` is only true when a Wave device is connected; the probe asks for a connection either way.
        client.wantsConnection = true
        let deadline = Date().addingTimeInterval(8)
        while !client.isReachable, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        lines.append("Origin sent: \(WaveLinkClient.origin)")
        lines.append("Reachable: \(client.isReachable)\(client.port.map { " (port \($0))" } ?? "")")
        lines.append("Inputs that report a mute: \(client.inputs.count)")
        for i in client.inputs {
            lines.append("- \(i.deviceID)  input \(i.inputID)  \(i.isWaveDevice ? "Wave device" : "mirrors macOS")  \(i.isMuted ? "muted" : "not muted")")
        }
        lines.append("CoreAudio inputs as Perch would route them:")
        for d in hardware.devices() where d.hasInput {
            let key = AudioKey(uid: d.uid, scope: .input)
            let level = hardware.level(key)
            let muted = level.muted.map { $0 ? "muted" : "not muted" } ?? "mute unknown"
            let wave = WaveLinkMatch.looksLikeWaveDevice(uid: d.uid, name: d.name) ? "Wave device" : "not a Wave device"
            lines.append("- \(d.name)  [\(d.uid)]  \(wave)  control \(describe(d.inputMute))  \(muted)")
        }
        lines.append("A Wave device is connected: \(hardware.devices().contains { WaveLinkMatch.looksLikeWaveDevice(uid: $0.uid, name: $0.name) })")
        lines.append("\nNothing was written.")
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Takes the self-test's synthetic clicks and keys so nothing else receives them, and
/// swallows them quietly (no error beep).
private final class AbsorbingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

private final class AbsorbingView: NSView {
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {}
    override func keyUp(with event: NSEvent) {}
    override func flagsChanged(with event: NSEvent) {}
    override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        ("Self-test running: do not touch the keyboard or mouse" as NSString)
            .draw(at: NSPoint(x: 16, y: 100), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
    }
}
