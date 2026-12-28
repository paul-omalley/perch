import AppKit
import RemapperCore

/// Does what an automation command says, against the real services. Runs on the main thread.
@MainActor
final class AutomationExecutor {
    private let store: SettingsStore
    private let engine: Engine
    let flash: (String) -> Void

    init(store: SettingsStore, engine: Engine, flash: @escaping (String) -> Void) {
        self.store = store; self.engine = engine; self.flash = flash
    }

    // MARK: Links

    /// A perch:// link: checked against the two switches, run, and the result shown briefly.
    func open(link url: URL) {
        guard AutomationService.linksAllowed else { flash("Perch links are switched off"); return }
        guard let invocation = Automation.fromURL(url) else { flash("Perch could not read that link"); return }
        guard Automation.linkMayRun(invocation, allowAny: AutomationService.linksMayRunAnything) else {
            flash(Automation.info(invocation.command) == nil ? "Perch does not know that command" : "Perch links may not run that command")
            return
        }
        if let problem = Automation.problem(with: invocation) { flash(problem); return }
        switch AutomationV2.bridge?.runLocal(invocation, source: "link") ?? run(invocation) {
        case .success(let reply): flash(reply.message)
        case .failure(let error): flash(error.message)
        }
    }

    // MARK: Commands

    func run(_ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        let parts = inv.command.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return .failure(AutomationError("Unknown command \"\(inv.command)\".", kind: .notFound)) }
        let (feature, verb) = (parts[0], parts[1])
        switch feature {
        case "keep-awake": return keepAwake(verb, inv)
        case "focus-dim": return toggle("Focus Dim", verb, isOn: DesktopService.shared.dimOn, on: { DesktopService.shared.dimOnNow() }, off: { DesktopService.shared.dimOff() })
        case "hide-desktop": return toggle("Hide Desktop", verb, isOn: DesktopService.shared.desktopHidden, on: { DesktopService.shared.hideDesktop() }, off: { DesktopService.shared.showDesktop() })
        case "mirror": return toggle("Mirror", verb, isOn: MirrorService.shared.isOn, on: { MirrorService.shared.show() }, off: { MirrorService.shared.hide() })
        case "keystrokes": return toggle("Keystrokes", verb, isOn: store.config.keystrokes.enabled, on: { self.store.config.keystrokes = self.store.config.keystrokes.switchedOn }, off: { self.store.config.keystrokes.enabled = false })
        case "key-caps": return toggle("Key Caps", verb, isOn: store.config.keystrokes.enabled && store.config.keystrokes.showKeys, on: { self.store.config.keystrokes.showKeys = true; self.store.config.keystrokes.enabled = true }, off: { self.store.config.keystrokes.showKeys = false })
        case "key-sound": return toggle("Keyboard Sound", verb, isOn: store.config.keystrokes.enabled && store.config.keystrokes.soundEnabled, on: { self.store.config.keystrokes.soundEnabled = true; self.store.config.keystrokes.enabled = true }, off: { self.store.config.keystrokes.soundEnabled = false })
        case "cursor-ring": return toggle("The cursor ring", verb, isOn: store.config.ring.alwaysOn, on: { self.store.config.ring.alwaysOn = true }, off: { self.store.config.ring.alwaysOn = false })
        case "cursor-wrap": return toggle("Cursor Wrap", verb, isOn: store.config.pointerTools.wrapEnabled, on: { self.store.config.pointerTools.wrapEnabled = true }, off: { self.store.config.pointerTools.wrapEnabled = false })
        case "auto-hide-cursor": return toggle("Auto Hide Cursor", verb, isOn: store.config.pointerTools.hideEnabled, on: { self.store.config.pointerTools.hideEnabled = true }, off: { self.store.config.pointerTools.hideEnabled = false })
        case "spotlight" where verb == "show":
            PointerToolsService.shared.showSpotlight(); return .success(AutomationReply("Spotlight shown"))
        case "spotlight": return toggle("Spotlight", verb, isOn: store.config.pointerTools.spotlightEnabled, on: { self.store.config.pointerTools.spotlightEnabled = true }, off: { self.store.config.pointerTools.spotlightEnabled = false })
        case "mouse-jump" where verb == "show":
            PointerToolsService.shared.showJump(); return .success(AutomationReply("Mouse Jump shown"))
        case "zoom" where verb == "show": return zoomMode(.zoom)
        case "draw" where verb == "show": return zoomMode(.draw)
        case "cover" where verb == "toggle":
            if let problem = ZoomToolsService.shared.cover.toggleCovers() { return .failure(AutomationError(problem, kind: .unsupported)) }
            return .success(AutomationReply(ZoomToolsService.shared.cover.coversOn ? "Cover boxes on" : "Cover boxes off"))
        case "cover" where verb == "edit":
            if let problem = ZoomToolsService.shared.cover.toggleEdit() { return .failure(AutomationError(problem, kind: .busy)) }
            return .success(AutomationReply("Cover boxes editor"))
        case "cover" where verb == "curtain":
            if let problem = ZoomToolsService.shared.cover.toggleCurtain() { return .failure(AutomationError(problem, kind: .unsupported)) }
            return .success(AutomationReply(ZoomToolsService.shared.cover.curtainOn ? "Curtain up" : "Curtain down"))
        case "draw" where verb == "live":
            if let problem = ZoomToolsService.shared.toggleLive() { return .failure(AutomationError(problem, kind: .busy)) }
            return .success(AutomationReply(ZoomToolsService.shared.liveMode == .off ? "Live draw ended" : "Live draw"))
        case "draw" where verb == "through":
            if let problem = ZoomToolsService.shared.toggleLiveThrough() { return .failure(AutomationError(problem, kind: .busy)) }
            return .success(AutomationReply(ZoomToolsService.shared.liveMode == .clickThrough ? "Live draw: click-through" : "Live draw"))
        case "break" where verb == "start": return startBreak(inv)
        case "break" where verb == "stop":
            guard ZoomToolsService.shared.isBreakRunning else { return .success(AutomationReply("The break timer is not running")) }
            ZoomToolsService.shared.stopBreak(); return .success(AutomationReply("Break timer ended"))
        case "always-on-top": return alwaysOnTop(verb)
        case "teleprompter": return teleprompter(verb, inv)
        case "scene": return runScene(verb, inv)
        case "talk-timer": return runTalkTimer(verb, inv)
        case "audio":
            guard let audio = AudioRuntime.controller else { return .failure(AutomationError("Audio is not available.", kind: .unsupported)) }
            return audio.command(verb, device: inv.string("device"), scope: inv.string("scope"))
        case "desk-kvm": return runDeskKvm(verb, inv)
        case "workspace" where verb == "run": return runWorkspace(inv)
        case "perch": return pause(verb)
        case "setting": return verb == "get" ? getSetting(inv) : setSetting(inv)
        case "action":
            if let problem = engine.runCatalogAction(id: inv.string("id") ?? "") { return .failure(AutomationError(problem, kind: Self.kind(ofProblem: problem))) }
            return .success(AutomationReply("Ran \(ActionCatalog.entry(inv.string("id") ?? "")?.title ?? "the action")"))
        case "macro":
            if let problem = engine.runMacro(named: inv.string("id") ?? "") { return .failure(AutomationError(problem, kind: Self.kind(ofProblem: problem))) }
            return .success(AutomationReply("Started the macro \(inv.string("id") ?? "")"))
        default: return .failure(AutomationError("Unknown command \"\(inv.command)\".", kind: .notFound))
        }
    }

    /// What kind of mistake an engine's reason in words is, so /v1 can say 400 and /v2 can say which code.
    private static func kind(ofProblem text: String) -> AutomationError.Kind {
        if text.hasPrefix("Unknown action") || text.hasPrefix("There is no macro") { return .notFound }
        if text.contains("is paused") || text.hasPrefix("Too many macros") { return .busy }
        return .invalid
    }

    private func toggle(_ name: String, _ verb: String, isOn: Bool, on: () -> Void, off: () -> Void) -> Result<AutomationReply, AutomationError> {
        let want: Bool
        switch verb { case "on": want = true; case "off": want = false; case "toggle": want = !isOn; default: return .failure(AutomationError("Unknown command.", kind: .notFound)) }
        if want == isOn { return .success(AutomationReply("\(name) is already \(want ? "on" : "off")")) }
        want ? on() : off()
        return .success(AutomationReply("\(name) \(want ? "on" : "off")"))
    }

    /// Zoom or Draw: shows it on the pointer's display, or leaves it if it is showing already (what the shortcut does).
    private func zoomMode(_ mode: ZoomSession.Mode) -> Result<AutomationReply, AutomationError> {
        let service = ZoomToolsService.shared
        let name = mode == .zoom ? "Zoom" : "Draw"
        if service.isSessionShowing {
            mode == .zoom ? service.toggleZoom() : service.toggleDraw()
            return .success(AutomationReply(service.isSessionShowing ? "\(name) shown" : "\(name) ended"))
        }
        if let problem = service.problem() { return .failure(AutomationError(problem, kind: .permission)) }
        mode == .zoom ? service.toggleZoom() : service.toggleDraw()
        return .success(AutomationReply("\(name) shown"))
    }

    /// The break timer, for the minutes asked or the length in Settings. Starting it while it runs starts it again with the new length.
    private func startBreak(_ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        let minutes = inv.number("minutes").map { Int($0.rounded()) } ?? store.config.zoomTools.breakMinutes
        ZoomToolsService.shared.startBreak(minutes: minutes)
        return .success(AutomationReply("Break timer started for \(minutes) minute\(minutes == 1 ? "" : "s")"))
    }

    /// Always On Top: on pins the front window, off unpins every window, toggle pins or unpins the front window.
    private func alwaysOnTop(_ verb: String) -> Result<AutomationReply, AutomationError> {
        let service = AlwaysOnTopService.shared
        switch verb {
        case "off":
            if !service.isOn { return .success(AutomationReply("Always On Top is already off")) }
            service.unpinAll(); return .success(AutomationReply("Unpinned every window"))
        case "on":
            let before = service.count
            let text = service.pinFront()
            return service.count > before || text.contains("already pinned") ? .success(AutomationReply(text)) : .failure(AutomationError(text, kind: .invalid))
        case "toggle":
            let before = service.count
            let text = service.toggleFront()
            return service.count != before ? .success(AutomationReply(text)) : .failure(AutomationError(text, kind: .invalid))
        default: return .failure(AutomationError("Unknown command.", kind: .notFound))
        }
    }

    /// Run a workspace by its id or name. It runs in the background, so this says only that it has started.
    private func runWorkspace(_ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        switch WorkspaceNames.find(inv.string("id") ?? inv.string("name") ?? "", in: store.config.workspaces) {
        case .failure(let e): return .failure(e)
        case .success(let workspace):
            if WorkspaceService.shared.isRunning { return .failure(AutomationError("A workspace is already running.", kind: .busy)) }
            guard Permissions.accessibility else { return .failure(AutomationError("Workspaces needs Accessibility permission to move windows.", kind: .permission, details: ["permission": "accessibility", "pane": "macos:Privacy_Accessibility"])) }
            WorkspaceService.shared.run(workspace)
            return .success(AutomationReply("Running \(workspace.name)"))
        }
    }

    private func runScene(_ verb: String, _ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        switch verb {
        case "off":
            return .success(AutomationReply(SceneService.shared.deactivate(manual: true)))
        case "on":
            let which = inv.string("id") ?? inv.string("name") ?? ""
            return SceneService.shared.activate(which, by: "manual").map { AutomationReply($0) }
        case "toggle":
            let which = inv.string("id") ?? inv.string("name") ?? ""
            return SceneService.shared.toggle(which).map { AutomationReply($0) }
        default:
            return .failure(AutomationError("Scenes have no \"\(verb)\".", kind: .notFound))
        }
    }

    private func runTalkTimer(_ verb: String, _ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        let minutes = inv.number("minutes").map { Int($0.rounded()) }
        switch verb {
        case "start":
            return TalkTimerService.shared.start(minutes: minutes).map { AutomationReply($0) }
        case "stop":
            return .success(AutomationReply(TalkTimerService.shared.stop()))
        case "pause":
            return .success(AutomationReply(TalkTimerService.shared.pause()))
        case "resume":
            return .success(AutomationReply(TalkTimerService.shared.resume()))
        case "toggle":
            return TalkTimerService.shared.toggle(minutes: minutes).map { AutomationReply($0) }
        case "adjust":
            guard let adj = minutes else {
                return .failure(AutomationError("talk-timer.adjust needs minutes.", kind: .invalid))
            }
            return TalkTimerService.shared.adjust(minutes: adj).map { AutomationReply($0) }
        default:
            return .failure(AutomationError("Talk Timer has no \"\(verb)\".", kind: .notFound))
        }
    }

    /// A Desk KVM command from a caller that cannot wait (a link, a Shortcut): it is checked now, run after, and a failure is flashed.
    private func runDeskKvm(_ verb: String, _ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        if let problem = deskKvmProblem(verb, inv) { return .failure(problem) }
        let flash = self.flash
        Task { @MainActor in
            switch await self.performDeskKvm(verb, inv) {
            case .failure(let error): flash(error.message)
            case .success(let reply): if verb == "read" { flash(reply.message) }     // reading changes nothing you can see
            }
        }
        return .success(AutomationReply("Sent to Desk KVM"))
    }

    /// What is wrong with the command before anything is sent to a monitor or a mouse, or nil.
    private func deskKvmProblem(_ verb: String, _ inv: AutomationInvocation) -> AutomationError? {
        switch verb {
        case "read":
            return nil
        case "brightness", "contrast":
            return inv.number("value") == nil ? AutomationError("value is a number.", kind: .validation) : nil
        case "input":
            guard let source = inv.string("source"), DdcInputs.parse(source) != nil else {
                return AutomationError("source must be a valid DDC/CI input (for example hdmi1, dp1, usbc, or 0x11).", kind: .validation)
            }
            return nil
        case "host":
            guard let ch = inv.number("channel"), ch == ch.rounded(), (1...3).contains(ch) else {
                return AutomationError("channel is a whole number from 1 to 3.", kind: .validation)
            }
            return store.config.deskKvm.allowHostSwitch ? nil : AutomationError("Easy-Switch host switching is turned off in Desk KVM settings.", kind: .validation)
        case "preset":
            let which = (inv.string("id") ?? inv.string("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if which.isEmpty { return AutomationError("desk-kvm.preset needs an id or a name.", kind: .validation) }
            return DeskKvmNames.find(which, in: store.config.deskKvm.presets) == nil
                ? AutomationError("No Desk KVM preset matched \"\(which)\".", kind: .notFound) : nil
        default:
            return AutomationError("Desk KVM has no \"\(verb)\".", kind: .notFound)
        }
    }

    /// Run a Desk KVM command and answer with what the monitors and devices did.
    func performDeskKvm(_ verb: String, _ inv: AutomationInvocation) async -> Result<AutomationReply, AutomationError> {
        if let problem = deskKvmProblem(verb, inv) { return .failure(problem) }
        let service = DeskKvmService.shared
        let display = inv.string("display")
        let result: Result<String, AutomationError>
        switch verb {
        case "read":
            await service.refreshMonitors()
            let count = service.monitors.filter(\.ddcSupported).count
            return .success(AutomationReply("\(count) DDC/CI \(count == 1 ? "monitor" : "monitors") detected"))
        case "brightness": result = await service.setBrightness(Int((inv.number("value") ?? 0).rounded()), display: display)
        case "contrast": result = await service.setContrast(Int((inv.number("value") ?? 0).rounded()), display: display)
        case "input": result = await service.setInput(inv.string("source") ?? "", display: display)
        case "host": result = await service.switchHost(channel: Int(inv.number("channel") ?? 0), deviceKind: inv.string("device"))
        default: result = await service.runPreset(inv.string("id") ?? inv.string("name") ?? "")
        }
        return result.map { AutomationReply($0) }
    }

    private func keepAwake(_ verb: String, _ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        let service = KeepAwakeService.shared
        switch verb {
        case "off":
            if !service.isOn { return .success(AutomationReply("Keep Awake is already off")) }
            service.turnOff(); return .success(AutomationReply("Keep Awake off"))
        case "toggle" where service.isOn:
            service.turnOff(); return .success(AutomationReply("Keep Awake off"))
        case "on", "toggle":
            if let minutes = inv.number("minutes") {
                service.turnOn(minutes: Int(minutes))
                return .success(AutomationReply("Keep Awake on for \(KeepAwakeSettings.title(minutes: Int(minutes)))"))
            }
            if let text = inv.string("until") {
                guard let date = KeepAwakeSchedules.parseTime(text), service.turnOn(until: date) else { return .failure(AutomationError("\"\(text)\" is not a time Perch understands.", kind: .validation)) }
                return .success(AutomationReply("Keep Awake on until \(date.formatted(date: .omitted, time: .shortened))"))
            }
            if let name = inv.string("app") {
                let apps = KeepAwakeService.openApps()
                guard let app = apps.first(where: { ($0.localizedName ?? "").lowercased() == name.lowercased() }) ?? apps.first(where: { ($0.localizedName ?? "").lowercased().contains(name.lowercased()) }) else {
                    return .failure(AutomationError("There is no open app called \"\(name)\".", kind: .notFound))
                }
                service.turnOn(whileOpen: app)
                return .success(AutomationReply("Keep Awake on while \(app.localizedName ?? name) is open"))
            }
            service.turnOn()
            return .success(AutomationReply("Keep Awake on"))
        default: return .failure(AutomationError("Unknown command.", kind: .notFound))
        }
    }

    private func pause(_ verb: String) -> Result<AutomationReply, AutomationError> {
        switch verb {
        case "pause": engine.enabled = false
        case "resume": engine.enabled = true
        case "toggle": engine.enabled.toggle()
        default: return .failure(AutomationError("Unknown command.", kind: .notFound))
        }
        return .success(AutomationReply(engine.enabled ? "Perch resumed" : "Perch paused"))
    }

    // MARK: Settings

    func value(of key: String) -> JSONValue? { value(of: key, in: store.config) }

    func value(of key: String, in c: AppConfig) -> JSONValue? {
        switch key {
        case "scroll.direction":
            switch c.sharedWheel.scrollDirection { case .natural?: return .string("natural"); case .traditional?: return .string("traditional"); default: return .string("system") }
        case "scroll.smooth": return .bool(c.sharedWheel.smoothScroll?.enabled ?? false)
        case "pointer.slowFactor": return .number(c.pointerSpeed.factor)
        case "keep-awake.allowScreenSaver": return .bool(c.keepAwake.allowScreenSaver)
        case "focus-dim.mode": return .string(c.desktop.dimMode == .activeWindow ? "activeWindow" : "allWindows")
        case "focus-dim.strength": return .number(c.desktop.dimStrength)
        case "keystrokes.showKeys": return .bool(c.keystrokes.showKeys)
        case "keystrokes.sound": return .bool(c.keystrokes.soundEnabled)
        case "keystrokes.volume": return .number(c.keystrokes.soundVolume)
        case "keystrokes.returnBell": return .bool(c.keystrokes.returnBell)
        default: return nil
        }
    }

    private func getSetting(_ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        guard let key = inv.string("key"), let v = value(of: key) else { return .failure(AutomationError("Unknown setting.", kind: .notFound)) }
        return .success(AutomationReply("\(key) is \(text(v))", value: v))
    }

    private func setSetting(_ inv: AutomationInvocation) -> Result<AutomationReply, AutomationError> {
        guard let key = inv.string("key"), let raw = inv.args["value"] else { return .failure(AutomationError("setting.set needs a key and a value.", kind: .invalid)) }
        let checked: JSONValue
        switch Automation.checkedSetting(key: key, value: raw) { case .success(let v): checked = v; case .failure(let e): return .failure(e) }
        func bool() -> Bool { if case .bool(let b) = checked { return b }; return false }
        func number() -> Double { if case .number(let n) = checked { return n }; return 0 }
        func string() -> String { if case .string(let s) = checked { return s }; return "" }
        switch key {
        case "scroll.direction":
            store.config.sharedWheel.scrollDirection = ["natural": .natural, "traditional": .traditional][string()] ?? .followSystem
        case "scroll.smooth":
            if store.config.sharedWheel.smoothScroll == nil { store.config.sharedWheel.smoothScroll = SmoothScrollSettings(enabled: bool()) } else { store.config.sharedWheel.smoothScroll?.enabled = bool() }
        case "pointer.slowFactor": store.config.pointerSpeed.factor = number()
        case "keep-awake.allowScreenSaver": store.config.keepAwake.allowScreenSaver = bool()
        case "focus-dim.mode": store.config.desktop.dimMode = string() == "activeWindow" ? .activeWindow : .allWindowsOfActiveApp
        case "focus-dim.strength": store.config.desktop.dimStrength = number()
        case "keystrokes.showKeys": store.config.keystrokes.showKeys = bool()
        case "keystrokes.sound": store.config.keystrokes.soundEnabled = bool()
        case "keystrokes.volume": store.config.keystrokes.soundVolume = number()
        case "keystrokes.returnBell": store.config.keystrokes.returnBell = bool()
        default: return .failure(AutomationError("Unknown setting \"\(key)\".", kind: .notFound))
        }
        return .success(AutomationReply("\(key) set to \(text(checked))", value: checked))
    }

    private func text(_ v: JSONValue) -> String {
        switch v { case .string(let s): return s; case .bool(let b): return b ? "on" : "off"; case .number(let n): return n == n.rounded() ? String(Int(n)) : String(format: "%.2f", n); default: return "" }
    }

    // MARK: State

    func state() -> AutomationState {
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        let awake = KeepAwakeService.shared
        func feature(_ on: Bool) -> AutomationState.Feature { .init(on: on) }
        var settings: [String: JSONValue] = [:]
        for s in Automation.settings { if let v = value(of: s.key) { settings[s.key] = v } }
        return AutomationState(
            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "", platform: "mac", paused: !engine.enabled,
            features: .init(keepAwake: .init(on: awake.isOn, detail: awake.isOn ? awake.statusText() : "", endsAt: awake.endsAt.map { iso.string(from: $0) }),
                            focusDim: feature(DesktopService.shared.dimOn), hideDesktop: feature(DesktopService.shared.desktopHidden),
                            mirror: feature(MirrorService.shared.isOn), keystrokes: feature(store.config.keystrokes.enabled), cursorRing: feature(store.config.ring.alwaysOn),
                            cursorWrap: feature(store.config.pointerTools.wrapEnabled), autoHideCursor: feature(store.config.pointerTools.hideEnabled), spotlight: feature(store.config.pointerTools.spotlightEnabled),
                            alwaysOnTop: .init(on: AlwaysOnTopService.shared.isOn, detail: AlwaysOnTopService.shared.isOn ? AlwaysOnTopService.shared.detail : nil)),
            scene: SceneService.shared.status,
            talkTimer: TalkTimerService.shared.status,
            deskKvm: DeskKvmService.shared.status,
            settings: settings)
    }
}
