import AppKit
import Combine
import SwiftUI
import IOKit.hid
import RemapperCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var startInProbeMode = false
    var openSettingsOnLaunch = false
    /// `--snapshot-settings <png>`: open the settings window, capture it, and quit.
    var snapshotSettingsPath: String?
    /// `--snapshot-welcome <png>`: show the welcome window, capture it, and quit.
    var snapshotWelcomePath: String?
    /// `--snapshot-sheet <png> [--sheet setup|approval]`: render the mouse set-up sheets with sample data.
    var snapshotSheetPath: String?
    var snapshotSheetKind = "setup"
    /// `--lookup <name> <maker> <vid-hex> <pid-hex> <buttons>`: run one online lookup, log what came back, quit.
    var lookupTestArgs: [String]?
    /// `--health-test`: listen to the mice for a few seconds and report their rates.
    var healthTest = false
    /// `--sync-test`: run one real sync round against the server in PERCH_SYNC_URL (see `runSyncTest`), print the result, quit.
    var syncTest = false
    /// `--keyboard-test`: read the keyboard, change one key on the spare layer, read it back, put it back, quit.
    var keyboardTest = false
    private let welcome = WelcomeWindowController()
    var snapshotPage = "buttons"
    /// `--preview vignette|magnifier`: show the effect for 3 s, then quit. For testing.
    var previewOnLaunch: EffectKind?
    /// With `--preview`: also capture the overlay under the pointer to this PNG halfway through.
    var snapshotOverlayPath: String?
    /// With `--preview`: aim at `menubar` (always has distinctive text) instead of following the pointer.
    var previewAtMenuBar = false
    private var automation: AutomationExecutor?
    /// `--selftest`: run the action self-test (see `SelfTest`), then quit.
    var runSelfTest = false
    /// `--demo-gesture <png>`: start a gesture, roll up then right, capture the screen, quit.
    var demoGesturePath: String?
    private var demoEngine: Engine?
    private var selfTest: SelfTest?

    private var statusItem: NSStatusItem!
    /// The Material panel the status item opens (Task 16; the old NSMenu is gone).
    private var menuPanel: MenuBarPanelController?
    private var engine: Engine!
    private let hid = HIDInput()
    private let logitech = LogitechService()
    /// The Actions Ring on screen while one is open (shown, updated and hidden from `engine.onRingChanged`).
    private let ringOverlay = ActionsRingOverlay()
    private let standardMouse = StandardMouseInput(kind: .proX2Superstrike)
    private let elecom = ElecomService()
    private var signalSources: [DispatchSourceSignal] = []
    private var lastDeviceSettings: [String: DeviceSettings] = [:]
    private var deviceSettingsPending: Set<String> = []
    private var deviceSettingsWork: DispatchWorkItem?
    private var elecomKinds: Set<DeviceKind> = []
    private var logitechKinds: Set<DeviceKind> = []
    private var genericKinds: Set<DeviceKind> = []
    private var keyboardKinds: Set<DeviceKind> = []
    private let keyboards = KeyboardService.shared
    private var usbMice: [DetectedMouse] = []
    private var logitechMice: [DetectedMouse] = []
    private let mouseWatcher = MouseWatcher()
    private var badgeCancellables: Set<AnyCancellable> = []
    let tap = EventTap()
    private var healthTimer: Timer?
    private var flashTimer: Timer?
    /// The live configuration lives in the store, so the settings window and the menu
    /// always agree. Edits flow to the engine immediately and to disk shortly after.
    private var store = SettingsStore(config: AppConfig.default)
    private var config: AppConfig {
        get { store.config }
        set { store.config = newValue }
    }
    private let settingsWindow = SettingsWindowController()
    private var saveWork: DispatchWorkItem?
    private var probing = false
    private var lastPermissionLine = ""

    /// `--config-file <path>` points the app at a different file (testing), so nothing touches
    /// the real configuration.
    static let configURL: URL = {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--config-file"), i + 1 < args.count {
            return URL(fileURLWithPath: args[i + 1])
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TrackballRemapper/config.json")
    }()

    /// Apps that also remap these buttons and would double-handle events.
    private static let conflictingApps: [(bundleID: String, name: String)] = [
        ("jp.co.elecom.MouseAssistant", "ELECOM Mouse Assistant"),
        ("com.logi.cp-dev-mgr", "Logi Options+ agent"),
    ]

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        MaterialFonts.register()      // Roboto Flex; if it cannot load, San Francisco is used
        DeviceRegistryStore.load()
        if loadConfig() { migrateLogitechKinds() }      // never on a file that could not be read: that would save defaults over it
        MainActor.assumeIsolated { HomeDemo.apply(to: store) }     // only with PERCH_DEMO_HOME: made-up devices and tools for a photograph of Home
        lastDeviceSettings = store.config.deviceSettings      // devices get theirs as they connect; only later changes are re-sent
        lastDivertInputs = DivertInputs(bindings: store.config.bindings, profiles: store.config.profiles, invertThumbWheel: store.config.deviceSettings.compactMapValues { $0.invertThumbWheel })
        engine = Engine(config: config)
        MacroPlayer.shared.isAllowed = { [weak self] in self?.engine.isActive ?? false }      // nothing starts while paused or probing
        installStoreCallback()
        CursorRingService.shared.apply(config.ring)
        CursorRingService.shared.onLensBlocked = { [weak self] in self?.flash("Turn the cursor ring on to use its magnifier") }
        CursorRingService.shared.onZoomChanged = { [weak self] level in self?.config.ring.magnifierScale = level }
        engine.onMagnificationChanged = { [weak self] level, device in self?.saveMagnification(level, for: device) }
        GlobalHotKey.shared.onPress = { [weak self] in self?.toggleRing() }
        KeystrokeService.shared.apply(config.keystrokes)
        applyPresenting(config)
        // The Hyper key: map the key, or (with it off) take away anything a crash left behind. Never in the Home demo, which touches no keyboard.
        if !HomeDemo.active { HyperKeyController.shared.apply(config.hyperKey, launching: true) }
        // Wave devices (Elgato Wave XLR, Wave:3) ignore CoreAudio mute writes; their input mute goes to Wave Link's local API instead.
        AudioRuntime.controller = AudioController(hardware: RoutedAudioHardware(base: CoreAudioHardware(), waveLink: WaveLinkClient()), stash: UserDefaultsAudioStash(), settings: config.audio,
                                                  settingsChanged: { [weak self] in self?.config.audio = $0 })
        MicService.shared.flash = { [weak self] in self?.flash($0, seconds: 3) }
        MicService.shared.apply(config.audio)
        GlobalHotKey.keepAwake.onPress = { KeepAwakeService.shared.toggle() }
        GlobalHotKey.hideDesktop.onPress = { DesktopService.shared.toggleHideDesktop() }
        GlobalHotKey.focusDim.onPress = { DesktopService.shared.toggleDim() }
        GlobalHotKey.mirror.onPress = { MirrorService.shared.toggle() }
        AlwaysOnTopService.shared.flash = { [weak self] text in self?.flash(text) }
        WorkspaceService.shared.flash = { [weak self] text, seconds in self?.flash(text, seconds: seconds) }
        NotificationCenter.default.addObserver(forName: .perchKeepAwakeRestored, object: nil, queue: .main) { [weak self] n in self?.flash("Keep Awake restored (\(n.object as? String ?? "on"))") }
        NotificationCenter.default.addObserver(forName: .perchKeepAwakeStopped, object: nil, queue: .main) { [weak self] n in self?.flash("Keep Awake turned off: \(n.object as? String ?? "")") }
        NotificationCenter.default.addObserver(forName: .perchMirrorMessage, object: nil, queue: .main) { [weak self] n in self?.flash(n.object as? String ?? "") }
        GlobalHotKey.keystrokes.onPress = { [weak self] in self?.toggleKeystrokes() }
        MainActor.assumeIsolated { CheatSheetService.shared.attach(store: store) }
        GlobalHotKey.cheatSheet.onPress = { MainActor.assumeIsolated { CheatSheetService.shared.down("shortcut") } }
        GlobalHotKey.cheatSheet.onRelease = { MainActor.assumeIsolated { CheatSheetService.shared.up("shortcut") } }
        applyCheatSheetShortcut(config.cheatSheet)
        SystemActions.toggleKeystrokes = { [weak self] in self?.toggleKeystrokes() }
        SystemActions.toggleRing = { [weak self] in self?.toggleRing() }
        // History: a snapshot of every configured mouse as Perch starts, so there is always a "before".
        MainActor.assumeIsolated {
            ConfigHistory.shared.attach(store); HealthService.shared.attach(store)
            BackupService.shared.attach(store); SyncService.shared.attach(store)
            TrackpadService.shared.attach(store: store, engine: engine)
            MomentumService.shared.attach(store: store, engine: engine)      // after the trackpad: it chains onto onActiveChanged
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { ConfigHistory.shared.recordMice(reason: .connected) } }
        engine.ensurePointerAttached()   // never start with a pointer left detached by a crash
        engine.onFlash = { [weak self] text in self?.flash(text) }
        SystemActions.toggleRatchet = { [weak self] in DispatchQueue.main.async { MainActor.assumeIsolated { self?.toggleRatchet() } } }
        SystemActions.flash = { [weak self] text in DispatchQueue.main.async { self?.flash(text) } }
        ZoomToolsService.shared.flash = { [weak self] text in DispatchQueue.main.async { self?.flash(text, seconds: 4) } }
        TeleprompterService.shared.flash = { [weak self] text in DispatchQueue.main.async { self?.flash(text, seconds: 4) } }
        TeleprompterService.shared.onSettingsChange = { [weak self] settings in self?.config.teleprompter = settings }
        MainActor.assumeIsolated {
            SceneService.shared.attach(store: store, isPaused: { [weak self] in !(self?.engine.enabled ?? true) }, flash: { [weak self] text in self?.flash(text) })
            DispatchQueue.main.async { MainActor.assumeIsolated { DesktopService.shared.apply(store.config.desktop)
                // A demo, snapshot or scratch-config run must not use or replace the real switches.
                if !CommandLine.arguments.contains("--config-file") && !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("PERCH_") }) { DesktopService.shared.restoreSwitches() } } }
            TalkTimerService.shared.attach(
                store: store,
                playHaptic: { [weak self] waveform, kind in self?.logitech.playHaptic(waveform, on: kind) },
                hasHaptics: { [weak self] kind in self?.logitech.hasHaptics(on: kind) ?? false },
                flash: { [weak self] text in self?.flash(text) }
            )
            DeskKvmService.shared.store = store
            DeskKvmService.shared.logitech = logitech
        }

        // Automation: the local control server, perch:// links and the `perch` tool all run commands through one executor.
        let executor = AutomationExecutor(store: store, engine: engine, flash: { [weak self] text in self?.flash(text) })
        automation = executor
        AutomationV2.configure(store: store, executor: executor, engine: engine)      // API v2: router, jobs, events, config revision (docs/cli-api-v2.md)
        AutomationService.shared.execute = { invocation in AutomationV2.bridge?.runLocal(invocation, source: "shortcut") ?? executor.run(invocation) }
        AutomationService.shared.executeLater = { invocation, done in executor.runInBackground(invocation, completion: done) }
        AutomationService.shared.snapshot = { executor.state() }
        AutomationService.shared.workspaceNames = { [weak self] in self?.store.config.workspaces.map(\.name) ?? [] }
        AutomationService.shared.start()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        refreshMenuBarIcon()
        NotificationCenter.default.addObserver(forName: MenuBarIcon.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMenuBarIcon() }
        }
        // The menu bar picture shows when Keep Awake is on.
        KeepAwakeService.shared.$isOn
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenuBarIcon() }
            .store(in: &badgeCancellables)
        DockPresence.start()
        store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateBadge(); self?.refreshMenuPanelSoon() }
            .store(in: &badgeCancellables)
        installMenuPanel()
        ShortcutTranslationService.shared.start(isPaused: { [weak self] in !(self?.engine.enabled ?? true) })

        hid.onButton = { [weak self] bit, down, pid in
            guard let self else { return }
            if self.probing {
                Log.info(String(format: "hid button bit=%d %@ pid=0x%04X", bit, down ? "DOWN" : "UP", pid))
            }
            self.engine.noteDevice(productID: pid)
            self.engine.trigger(Trigger(.hidBit, bit), down: down)
        }
        hid.onConnectionsChanged = { [weak self] kinds in
            guard let self else { return }
            Log.info("connected ELECOM mice: \(kinds.map(\.title).sorted())")
            self.elecomKinds = kinds
            self.refreshConnected()
        }
        standardMouse.onButton = { [weak self] kind, button, down in
            guard let self else { return }
            if self.probing { Log.info("standard mouse button \(button + 1) \(down ? "DOWN" : "UP") on \(kind.title)") }
            self.engine.noteDevice(kind: kind)
            self.engine.trigger(Trigger(.hidBit, button), down: down)
        }
        standardMouse.onActivity = { [weak self] kind in self?.engine.noteDevice(kind: kind) }
        // Mice Perch learned from USB: their buttons go through the same path as the gaming mouse's.
        mouseWatcher.onButton = { [weak self] kind, button, down in
            guard let self else { return }
            if self.probing { Log.info("mouse button \(button + 1) \(down ? "DOWN" : "UP") on \(kind.title)") }
            self.engine.noteDevice(kind: kind)
            self.engine.trigger(Trigger(.hidBit, button), down: down)
        }
        mouseWatcher.onActivity = { [weak self] kind in self?.engine.noteDevice(kind: kind) }
        mouseWatcher.onMiceChanged = { [weak self] mice in
            guard let self else { return }
            Log.info("mice on this Mac: \(mice.map { "\($0.name) (\($0.kind.rawValue), \($0.buttonCount) buttons)" })")
            self.usbMice = mice
            self.refreshDetected()
        }
        logitech.onUnknownMice = { [weak self] mice in
            guard let self, mice != self.logitechMice else { return }
            Log.info("Logitech mice Perch has no built-in support for: \(mice.map(\.name))")
            self.logitechMice = mice
            self.refreshDetected()
            self.mouseWatcher.setAliases(self.logitech.buttonAliases())
        }
        store.onRegistryChanged = { [weak self] in
            guard let self else { return }
            self.mouseWatcher.setWatched(Set(DeviceCatalog.shared.registeredKinds))
            self.logitech.refreshKinds()
            self.mouseWatcher.setAliases(self.logitech.buttonAliases())
            self.refreshDetected()
        }
        engine.onHaptic = { [weak self] waveform in self?.logitech.playHapticAction(waveform) }
        // The Actions Ring ticks on the device whose button opened it, and only one that has haptics (playHaptic checks its list).
        engine.onRingTick = { [weak self] kind, waveform in self?.logitech.playHaptic(waveform, on: kind) }
        // The ring's window follows the engine: shown when a ring opens, redrawn when its highlight changes, gone when it closes by any path
        // (release, cancel, reset, a display change, quit all end in nil). The engine runs on the main thread (its tap is on the main run loop).
        ringOverlay.words = { [weak self] action in
            MainActor.assumeIsolated { ActionsRingSlotWords.words(for: action) { $0.summary(macros: self?.config.macroList ?? []) } }
        }
        engine.onRingChanged = { [weak self] session in MainActor.assumeIsolated { self?.ringOverlay.update(session) } }
        // Hover ticks follow the haptics setting too: not when the mouse says its haptics are off, nor when the Devices page has them off.
        engine.deviceHasHaptics = { [weak self] kind in
            guard let self, let kind else { return false }
            let setting = self.config.deviceSettings(for: kind).hapticsEnabled
            return self.logitech.statuses.contains {
                $0.kind == kind && ActionsRingHaptics.ticksAllowed(deviceHasHaptics: $0.hasHaptics, deviceReports: $0.hapticsEnabled, setting: setting)
            }
        }
        logitech.onControlInterrupted = { [weak self] _, cid in self?.engine.controlInterrupted(Trigger(.control, cid)) }
        logitech.settingsFor = { [weak self] kind in self?.config.deviceSettings(for: kind) ?? DeviceSettings() }
        logitech.onStatusChanged = { [weak self] statuses in self?.store.logitechStatuses = statuses }
        logitech.wanted = { [weak self] kind in self?.controlsToTakeOver(for: kind) ?? [:] }
        logitech.onControl = { [weak self] kind, cid, down in
            guard let self else { return }
            self.engine.noteDevice(kind: kind)
            self.engine.trigger(Trigger(.control, cid), down: down)
        }
        logitech.onMotion = { [weak self] kind, dx, dy in
            self?.engine.noteDevice(kind: kind)
            self?.engine.rawMotion(dx: dx, dy: dy)
        }
        logitech.onConnectionsChanged = { [weak self] kinds in
            guard let self else { return }
            Log.info("connected Logitech devices: \(kinds.map(\.title).sorted())")
            self.logitechKinds = kinds
            self.refreshConnected()
        }
        hid.onMotion = { [weak self] dx, dy, pid in
            self?.engine.noteDevice(productID: pid)
            self?.engine.rawMotion(dx: dx, dy: dy)
        }
        hid.onWheel = { [weak self] direction, pid in
            guard let self else { return }
            if self.probing { Log.info(String(format: "hid wheel %@ pid=0x%04X", direction.title, pid)) }
            self.engine.noteDevice(productID: pid)
            self.engine.wheel(direction)
        }
        tap.handler = { [weak self] type, event in self?.engine.tapEvent(type: type, event: event) ?? false }
        tap.onDisabled = { HyperKeyController.shared.tapWasDisabled() }

        logPermissions(accessibility: Permissions.accessibility, inputMonitoring: Permissions.inputMonitoring, screenRecording: Permissions.screenRecording)
        // The Home demo (PERCH_DEMO_HOME) shows made-up devices, so it opens nothing: no HID, no keyboards, no event tap.
        let demoHome = HomeDemo.active
        if !demoHome {
        hid.start()
        logitech.start()
        standardMouse.start()
        mouseWatcher.setWatched(Set(DeviceCatalog.shared.registeredKinds))
        mouseWatcher.start()
        }
        keyboards.onDiscovered = { [weak self] kind, traits in self?.store.registerKeyboard(kind, traits: traits) }
        keyboards.onBoardsChanged = { [weak self] in
            guard let self else { return }
            self.keyboardKinds = Set(self.keyboards.boards.map(\.kind)).union(self.keyboards.kinds(forWireless: self.keyboards.wirelessIDs))
            self.refreshDetected()
        }
        keyboards.onPresenceChanged = { [weak self] in self?.keyboards.onBoardsChanged?() }
        if !demoHome {
        keyboards.start()
        keyboards.startPresence()
        } else { keyboards.addDemoVelvetIfAsked() }      // the made-up Velvet only (PERCH_DEMO_VELVET): no keyboard is opened
        elecom.settingsFor = { [weak self] kind in self?.config.deviceSettings(for: kind) ?? DeviceSettings() }
        elecom.onStatusChanged = { [weak self] status in self?.store.elecomStatus = status }
        if !demoHome { elecom.start() }
        // macOS's own scroll direction changed: only mice that follow a chosen direction need rewriting.
        SystemScrolling.shared.onChange = { [weak self] _ in
            guard let self else { return }
            let affected = self.config.deviceSettings.filter { $0.value.scrollDirection.map { $0 != .followSystem } ?? false }.keys
            self.logitech.reapplySettings(only: Set(affected.map { DeviceKind($0) }))
        }
        AppearanceMode.apply()
        // A plain `kill` or Ctrl-C should still hand the Logitech controls back, so they are
        // not left dead until the device next sleeps.
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
        if !demoHome { tap.start() }

        if startInProbeMode { setProbing(true) }
        if let path = snapshotSettingsPath {
            DispatchQueue.main.async { [weak self] in self?.openSettings() }
            // PERCH_SNAPSHOT_HEIGHT makes the window taller first, to see content below the fold.
            // PERCH_SNAPSHOT_WIDTH does the same for the width (to see how a page behaves when the window is narrow or wide). Each may be given alone.
            let env = ProcessInfo.processInfo.environment
            let wantedHeight = env["PERCH_SNAPSHOT_HEIGHT"].flatMap(Double.init), wantedWidth = env["PERCH_SNAPSHOT_WIDTH"].flatMap(Double.init)
            if wantedHeight != nil || wantedWidth != nil {
                // Twice: the first resize can fold the inspector away, and only then can the window go the rest of the way down.
                for delay in [1.2, 1.9] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    if let w = NSApp.windows.first(where: { $0.title.contains("Perch") }) {
                        // The size asked for is the window's: it may go below the usual minimum, but the window never goes below its own minSize.
                        var f = w.frame
                        let h = wantedHeight ?? f.height, wd = wantedWidth ?? f.width
                        f.origin.y = max(0, f.origin.y - (h - f.height)); f.size.height = h; f.size.width = wd
                        w.setFrame(f, display: true)
                    }
                } }
            }
            // PERCH_SNAPSHOT_DELAY waits longer, for devices that take a while to answer.
            let delay = ProcessInfo.processInfo.environment["PERCH_SNAPSHOT_DELAY"].flatMap(Double.init) ?? 2.5
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                Task { @MainActor in
                    _ = await WindowSnapshot.capture(titleContains: "Perch", to: path)
                    NSApp.terminate(nil)
                }
            }
            return
        }
        if syncTest { runSyncTest(); return }
        if healthTest {
            // --health-test: listen to the mice for 8 seconds (move one), report each one's rate, and read Bluetooth batteries.
            Task { @MainActor in
                Log.info("health test: listening to every mouse for 8 seconds")
                HealthService.shared.startPollingTest(seconds: 8)
                try? await Task.sleep(for: .seconds(9.5))
                switch HealthService.shared.probe {
                case .done(let heard):
                    for r in heard { Log.info("health test: \(r.name) over \(r.transport.isEmpty ? "?" : r.transport): \(r.reports) reports, " + (r.result.map { String(format: "%.0f Hz, median %.2f ms, p99 %.1f ms, late %.0f%%", $0.hertz, $0.medianMilliseconds, $0.p99Milliseconds, $0.lateShare * 100) } ?? "too few to rate")) }
                case .failed(let why): Log.info("health test: \(why)")
                default: Log.info("health test: no result")
                }
                if let secs = CommandLine.arguments.firstIndex(of: "--keys-for").flatMap({ Int(CommandLine.arguments[$0 + 1]) }), let kb = DeviceKind.allCases.first(where: { $0.isKeyboard && $0.rawValue == "kbd-4f57-4110" }) {
                    Log.info("health test: counting presses on \(kb.title) for \(secs) s with a throwaway counter (totals only)")
                    let t = await HealthService.shared.testKeyCounting(kb, seconds: Double(secs))
                    Log.info("health test: counted \(t.presses) presses on \(t.distinct) different keys; \(t.chatter) looked like bounces")
                }
                Log.info("health test: Bluetooth batteries macOS reports: \(BluetoothBattery.readings().map { "\($0.name) \($0.percent)%" })")
                NSApp.terminate(nil)
            }
            return
        }
        if keyboardTest {
            keyboards.start()
            Task { @MainActor in
                for _ in 0..<40 where !(keyboards.boards.first.map { !$0.loading && $0.keymap != nil } ?? false) { try? await Task.sleep(for: .seconds(0.25)) }
                guard let board = keyboards.boards.first, let map = board.keymap else {
                    Log.info("keyboard test: no keyboard read (unknown=\(keyboards.unknown.count))"); NSApp.terminate(nil); return
                }
                Log.info("keyboard test: \(board.definition.name) v\(board.protocolVersion) \(map.layers) layers \(map.rows)x\(map.cols), \(board.macroCount) macros (\(board.macroBufferSize) bytes), options \(board.layoutOptions)")
                Log.info("keyboard test: layer 0 row 0: " + (0..<8).compactMap { map.code(layer: 0, row: 0, col: $0) }.map { String(format: "%04X=%@", $0, QMKKeycode.label($0, custom: board.customNames).main) }.joined(separator: " "))
                // PERCH_LAYOUT_ONLY: change nothing. Export the layout, check it reads back, and load the same file onto the
                // keyboard, which must find nothing to change. Macro text is never logged, only whether it matched.
                if ProcessInfo.processInfo.environment["PERCH_LAYOUT_ONLY"] != nil {
                    do {
                        let text = try board.layoutText(includeMacros: false)
                        let file = try VIALayoutFile.read(Data(text.utf8))
                        let unnamed = file.layers.joined().filter { $0.hasPrefix("0x") }
                        Log.info("layout test: exported \(file.layers.count) layers of \(file.layers.first?.count ?? 0) keys, \(file.encoders?.count ?? 0) knobs, \(unnamed.count) keys VIA has no name for \(Set(unnamed).sorted().prefix(6))")
                        if let path = ProcessInfo.processInfo.environment["PERCH_LAYOUT_SAVE"] { try text.write(toFile: path, atomically: true, encoding: .utf8) }
                        let fullText = try board.layoutText(includeMacros: true)
                        let full = try VIALayoutFile.read(Data(fullText.utf8))
                        let resolved = try full.resolve(vendorID: board.vendorID, productID: board.productID, current: map, macroCount: board.macroCount,
                                                        encoderCount: board.definition.encoderCount, includeMacros: true)
                        Log.info("layout test: keys read back from names identical: \(resolved.keymap == map); macros read back from their text identical: \(resolved.macros == board.macros)")
                        let plain: String = await withCheckedContinuation { c in
                            board.applyLayout(Data(text.utf8), includeMacros: false) { c.resume(returning: (try? $0.get()) ?? "failed") }
                        }
                        Log.info("layout test: loading the keys back: \(plain)")
                        let withMacros: String = await withCheckedContinuation { c in
                            board.applyLayout(Data(fullText.utf8), includeMacros: true) { c.resume(returning: (try? $0.get()) ?? "failed") }
                        }
                        Log.info("layout test: loading keys and macros back: \(withMacros)")
                    } catch { Log.info("layout test: \(error.localizedDescription)") }
                    NSApp.terminate(nil); return
                }
                // PERCH_HISTORY_ONLY: exercise the history on the real keyboard using only the spare layer 3. Save a snapshot,
                // change one key, see the difference, restore from the snapshot, and require the keyboard to read back the same.
                if ProcessInfo.processInfo.environment["PERCH_HISTORY_ONLY"] != nil {
                    for _ in 0..<120 where board.menusLoading { try? await Task.sleep(for: .seconds(0.25)) }
                    try? await Task.sleep(for: .seconds(2))
                    let history = ConfigHistory.shared, kind = board.kind
                    let existing = Set(history.snapshots(for: kind).map(\.id))
                    history.saveByHand(kind, note: "history test: before")
                    guard let mine = history.snapshots(for: kind).first(where: { $0.note == "history test: before" }), let now = history.current(for: kind) else {
                        Log.info("history test: could not save or read a snapshot"); NSApp.terminate(nil); return
                    }
                    Log.info("history test: saved a snapshot (\(history.snapshots(for: kind).count) kept); differs from now by \(SnapshotDiff.between(now, mine, naming: history.naming(for: kind)).count)")
                    let original = map.code(layer: 3, row: 0, col: 0) ?? 1
                    board.setKey(layer: 3, row: 0, col: 0, code: 0x0004)
                    try? await Task.sleep(for: .seconds(1.5))
                    let changes = SnapshotDiff.between(history.current(for: kind)!, mine, naming: history.naming(for: kind))
                    Log.info("history test: after changing one key the snapshot differs by \(changes.count): \(changes.map(\.text))")
                    let report = await history.restore(mine, kind: kind)
                    Log.info("history test: restore: \(report.summary) remaining \(report.remaining.map(\.text))")
                    Log.info(String(format: "history test: layer 3 key reads 0x%04X (was 0x%04X)", board.keymap?.code(layer: 3, row: 0, col: 0) ?? 0xFFFF, original))
                    // Leave no test snapshots behind.
                    for s in history.snapshots(for: kind) where !existing.contains(s.id) && (s.note?.hasPrefix("history test") == true || s.note?.hasPrefix("Before restoring") == true) { history.delete(s) }
                    Log.info("history test: \(history.snapshots(for: kind).count) snapshots kept after cleaning up")
                    NSApp.terminate(nil); return
                }
                let menuOnly = ProcessInfo.processInfo.environment["PERCH_MENU_ONLY"] != nil      // skip the key and macro checks
                if !menuOnly {
                // The spare layer: layer 3, first key, normally transparent. Make it an A, read it back, put it back.
                let before = map.code(layer: 3, row: 0, col: 0) ?? 1
                board.setKey(layer: 3, row: 0, col: 0, code: 0x0004)
                try? await Task.sleep(for: .seconds(1))
                board.load()
                for _ in 0..<40 where board.loading { try? await Task.sleep(for: .seconds(0.25)) }
                try? await Task.sleep(for: .seconds(1))
                Log.info(String(format: "keyboard test: after write, layer 3 key reads 0x%04X (was 0x%04X)", board.keymap?.code(layer: 3, row: 0, col: 0) ?? 0xFFFF, before))
                board.setKey(layer: 3, row: 0, col: 0, code: before)
                try? await Task.sleep(for: .seconds(1))
                board.load()
                for _ in 0..<40 where board.loading { try? await Task.sleep(for: .seconds(0.25)) }
                try? await Task.sleep(for: .seconds(1))
                Log.info(String(format: "keyboard test: restored, layer 3 key reads 0x%04X; backup %@", board.keymap?.code(layer: 3, row: 0, col: 0) ?? 0xFFFF, board.backupURL?.lastPathComponent ?? "none"))
                // Macros: put a test macro in the empty slot M1, read it back, then put everything back exactly.
                // Nothing about the macros' contents is logged, only whether they match.
                let original = board.macros
                if original.count > 1, original[1].isEmpty {
                    var changed = original
                    changed[1] = [.text("perch macro test"), .tap(0x28), .delay(300)]
                    let wrote: String? = await withCheckedContinuation { c in board.saveMacros(changed) { c.resume(returning: $0) } }
                    Log.info("keyboard test: macro write \(wrote ?? "ok"); M1 reads back as written: \(board.macros.count > 1 && board.macros[1] == changed[1]); others untouched: \(Array(board.macros.enumerated()).allSatisfy { $0.offset == 1 || $0.element == original[$0.offset] })")
                    let back: String? = await withCheckedContinuation { c in board.saveMacros(original) { c.resume(returning: $0) } }
                    Log.info("keyboard test: macros restored \(back ?? "ok"); identical to before: \(board.macros == original)")
                } else {
                    Log.info("keyboard test: skipped the macro check (slot M1 is not empty)")
                }
                }
                // The keyboard's own menus: read every value, then nudge one underglow brightness by a single step, read it
                // back and put it back.
                try? await Task.sleep(for: .seconds(1))
                for _ in 0..<120 where board.menusLoading { try? await Task.sleep(for: .seconds(0.25)) }
                let controls = board.settingControls
                Log.info("keyboard test: read \(board.menuValues.count) of \(controls.count) menu values")
                if ProcessInfo.processInfo.environment["PERCH_MENU_PROBE"] != nil {
                    Log.info("keyboard test: values " + board.menuValues.sorted { $0.key < $1.key }.map { "\($0.key.replacingOccurrences(of: "id_", with: ""))=\($0.value)" }.joined(separator: ", "))
                }
                if let control = controls.first(where: { $0.address?.name == "id_qmk_custom_rgblight_brightness" }),
                   let original = board.menuValues["id_qmk_custom_rgblight_brightness"] {
                    let nudged = original > 10 ? original - 10 : original + 10
                    if let target = ProcessInfo.processInfo.environment["PERCH_MENU_RESTORE"].flatMap(Int.init) {
                        let wrote = await board.settleMenuValue(control, target: target)
                        Log.info("keyboard test: settled the value on \(target): \(wrote == -1 ? "already reads as that, left alone" : "wrote \(wrote.map(String.init) ?? "nothing that reads back as that")")")
                        NSApp.terminate(nil); return
                    }
                    if ProcessInfo.processInfo.environment["PERCH_MENU_PROBE"] != nil {
                        let nudgeResult = await board.probeMenuWrite(control, to: nudged, save: true)
                        Log.info("keyboard test: probe nudge " + nudgeResult)
                        let restoreResult = await board.probeMenuWrite(control, to: original, save: true)
                        Log.info("keyboard test: probe restore " + restoreResult)
                        NSApp.terminate(nil); return
                    }
                    board.setMenuValue(control, nudged)
                    try? await Task.sleep(for: .seconds(1.2))
                    board.loadMenuValues()
                    for _ in 0..<120 where board.menusLoading { try? await Task.sleep(for: .seconds(0.25)) }
                    Log.info("keyboard test: menu write: original \(original), wrote \(nudged), read back \(board.menuValues["id_qmk_custom_rgblight_brightness"] ?? -1)")
                    // The keyboard scales some values a little, so put it back with a write that reads back as the original.
                    let settled = await board.settleMenuValue(control, target: original)
                    board.loadMenuValues()
                    for _ in 0..<120 where board.menusLoading { try? await Task.sleep(for: .seconds(0.25)) }
                    Log.info("keyboard test: menu value restored: \(board.menuValues["id_qmk_custom_rgblight_brightness"] == original) (\(settled == nil ? "no write found" : "ok"))")
                    board.flushMenuSaves()
                    try? await Task.sleep(for: .seconds(1))
                } else {
                    Log.info("keyboard test: no underglow brightness control to test")
                }
                NSApp.terminate(nil)
            }
            return
        }
        if let a = lookupTestArgs, a.count == 5 {
            let request = MouseLookupRequest(maker: a[1], name: a[0], vendorID: Int(a[2], radix: 16) ?? 0,
                                             productID: Int(a[3], radix: 16) ?? 0, buttonCount: Int(a[4]) ?? 5)
            Task { @MainActor in
                Log.info("lookup method: \(MouseLookupClient.availableMethod())")
                do {
                    let r = try await MouseLookupClient.lookup(request)
                    Log.info("lookup result: name=\(r.name) maker=\(r.maker) confidence=\(r.confidence) images=\(r.images.map(\.url.absoluteString)) buttons=\(r.buttonNames) summary=\(r.summary)")
                    for (i, image) in r.images.enumerated() {
                        do {
                            let d = try await MouseLookupClient.fetchImage(image.url)
                            let report = PhotoPrep.cgImage(d).map { PhotoAnalysis.analyze($0) }
                            Log.info("image \(i + 1): \(d.count) bytes, objects=\(report?.significantCount ?? -1), oneMouse=\(report?.looksLikeOneMouse ?? false) \(image.url.absoluteString)")
                            if let dir = ProcessInfo.processInfo.environment["PERCH_LOOKUP_SAVE"] {
                                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                                try? d.write(to: URL(fileURLWithPath: dir).appendingPathComponent("candidate-\(i + 1).bin"))
                            }
                        } catch { Log.info("image \(i + 1) failed: \(error.localizedDescription) \(image.url.absoluteString)") }
                    }
                } catch { Log.info("lookup failed: \(error.localizedDescription)") }
                NSApp.terminate(nil)
            }
            return
        }
        if let path = snapshotSheetPath {
            let sample = DetectedMouse(vendorID: 0x1234, productID: 0xABCD, name: "Rodent 3 Pro", maker: "Acme", buttonCount: 6,
                                       hasScrollWheel: true, transport: "USB")
            let view: AnyView
            if snapshotSheetKind == "approval" {
                let result = MouseLookupResult(name: "Acme Rodent 3 Pro", maker: "Acme", summary: "Wireless ergonomic mouse with six buttons.",
                                               confidence: "medium", images: [.init(url: URL(string: "https://example.com/a.png")!, page: URL(string: "https://example.com/p")!, note: "Top view")],
                                               buttonNames: ["Left click", "Right click", "Wheel click", "Back", "Forward", "DPI"])
                view = AnyView(MouseLookupApproval(result: result, apply: { _, _, _ in }, cancel: {}))
            } else {
                view = AnyView(MouseSetupSheet(store: store, detected: sample, editing: nil) {})
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view.perchWindowRoot()))
            window.title = "Perch Sheet Test"
            window.styleMask = [.titled, .closable]
            window.center()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Task { @MainActor in
                    _ = await WindowSnapshot.capture(titleContains: "Sheet Test", to: path)
                    NSApp.terminate(nil)
                }
            }
            return
        }
        if let path = snapshotWelcomePath {
            DispatchQueue.main.async { [weak self] in self?.welcome.show() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                Task { @MainActor in
                    _ = await WindowSnapshot.capture(titleContains: "Welcome", to: path)
                    NSApp.terminate(nil)
                }
            }
            return
        }
        if let path = demoGesturePath {
            let trigger = Trigger(.hidBit, 3)
            let spec = GestureSpec(actions: [
                "tap": ActionSpec(.mouseClick, button: 3),
                "up": ActionSpec(.system, systemAction: "missionControl"),
                "right": ActionSpec(.shortcut, keyCode: 124, modifiers: ["control"], preset: "spaceRight"),
            ])
            let e = Engine(config: AppConfig(bindings: [ButtonBinding(trigger, ActionSpec(.gesture, gesture: spec))]))
            demoEngine = e
            if let screen = NSScreen.main {
                CGWarpMouseCursorPosition(CGPoint(x: screen.frame.midX, y: screen.frame.height / 2))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                e.trigger(trigger, down: true)
                for _ in 0..<32 { e.rawMotion(dx: 5, dy: 0) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                Task { @MainActor in _ = await WindowSnapshot.captureOverlay(to: path) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                e.cancelEverything()
                NSApp.terminate(nil)
            }
            return
        }
        if runSelfTest {
            // Nothing from the real app may act on the self-test's synthetic input.
            let test = SelfTest()
            selfTest = test
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                test.run { passed, failed in
                    Log.info("selftest finished: \(passed) passed, \(failed) failed")
                    NSApp.terminate(nil)
                }
            }
            return
        }
        if openSettingsOnLaunch { DispatchQueue.main.async { [weak self] in self?.openSettings() } }
        if let kind = previewOnLaunch {
            let fixed: CGPoint? = previewAtMenuBar
                ? NSScreen.screens.first.map { CGPoint(x: $0.frame.minX + 520, y: $0.frame.maxY - 11) }
                : nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.engine.preview(kind, at: fixed) }
            if let overlayPath = snapshotOverlayPath {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    Task { @MainActor in _ = await WindowSnapshot.captureOverlay(to: overlayPath, at: fixed) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { NSApp.terminate(nil) }
        }

        if previewOnLaunch == nil, !openSettingsOnLaunch, WelcomeWindowController.shouldShowAtLaunch {
            DispatchQueue.main.async { [weak self] in self?.welcome.show() }
        }

        healthTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.health() }
        Log.info("started; config at \(AppDelegate.configURL.path)")
    }

    /// Opening Perch again (from Finder or Spotlight) while it is already running shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openSettings() }
        return true
    }

    /// A perch:// link (the "perch" scheme is in Info.plist): run it if the two switches in Settings allow it.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { MainActor.assumeIsolated { automation?.open(link: url) } }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AutomationV2.shutdown()
        AutomationService.shared.stop()
        MainActor.assumeIsolated { HealthService.shared.flush() }      // key counts, if any are being kept
        HyperKeyController.shared.shutdown()      // let go of Command, Option, Control and Shift if Hyper is held, and give Caps Lock back
        engine.cancelEverything()   // lift any held shortcut and remove overlays
        ringOverlay.hide()          // cancelEverything closes the ring, which hides it; this makes sure
        DesktopService.shared.stopRemembering()
        let sceneWasActive = SceneService.shared.status.active
        SceneService.shared.shutdown()
        // The restored settings are normally saved half a second later, which never comes while quitting.
        if sceneWasActive { saveWork?.cancel(); persistNow() }
        TalkTimerService.shared.shutdown()
        KeepAwakeService.shared.shutdown()
        PointerToolsService.shared.shutdown()
        AlwaysOnTopService.shared.shutdown()
        ZoomToolsService.shared.shutdown()
        MicService.shared.abort()
        TeleprompterService.shared.shutdown()
        engine.ensurePointerAttached()
        tap.stop()
        hid.stop()
        standardMouse.stop()
        mouseWatcher.stop()
        keyboards.stop()
        elecom.stop()
        // Hand every Logitech control back, or buttons we took over would stay dead until the
        // device next sleeps.
        logitech.stop()
    }

    /// Which Logitech controls need taking over: every one with a real binding anywhere that
    /// applies to this model. A control with a gesture also wants its raw movement.
    private func controlsToTakeOver(for kind: DeviceKind) -> [Int: Bool] {
        var plan: [Int: Bool] = [:]
        let lists = [config.bindings] + config.profiles.filter { $0.device == nil || $0.device == kind }.map(\.bindings)
        for b in lists.joined() where b.trigger.kind == .control && b.action.kind != .passthrough {
            plan[b.trigger.value] = (plan[b.trigger.value] ?? false) || b.action.kind == .gesture
        }
        return plan
    }

    /// Log permission state at launch and whenever it changes, so a missing grant
    /// shows up in the log instead of needing a guess.
    private func logPermissions(accessibility: Bool, inputMonitoring: IOHIDAccessType, screenRecording: Bool) {
        let line = "permissions: accessibility=\(accessibility ? "granted" : "NOT granted"), "
            + "inputMonitoring=\(Permissions.describe(inputMonitoring)), "
            + "screenRecording=\(screenRecording ? "granted" : "NOT granted"), "
            + "tap=\(tap.isRunning ? "running" : "not running")"
        if line != lastPermissionLine {
            lastPermissionLine = line
            Log.info(line)
        }
    }

    // What the slow checks last found. They run off the main thread (see `refreshSlowChecks`).
    private var knownAccessibility = Permissions.accessibility
    private var knownInputMonitoring = Permissions.inputMonitoring
    private var slowChecksBusy = false

    /// Checks that can take a while: looking for Options+ and G HUB (a `pgrep` process each) and asking macOS about the three permissions.
    /// The event tap runs on the main thread, so anything slow done there stalls every mouse movement (worst when the Mac is busy), and this
    /// used to run there every 3 seconds. Now it runs on a background queue and the answers are applied on the main thread.
    private func refreshSlowChecks() {
        guard !slowChecksBusy else { return }
        slowChecksBusy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let gHub = LogitechService.gHubRunning()
            let optionsPlus = LogitechService.optionsPlusRunning()
            let accessibility = Permissions.accessibility, input = Permissions.inputMonitoring, screen = Permissions.screenRecording
            DispatchQueue.main.async {
                guard let self else { return }
                self.slowChecksBusy = false
                self.knownAccessibility = accessibility; self.knownInputMonitoring = input
                self.store.gHubRunning = gHub
                if optionsPlus != self.store.optionsPlusRunning {
                    self.store.optionsPlusRunning = optionsPlus
                    if optionsPlus { Log.info("warning: Logi Options+ is running; it takes over the same Logitech buttons as Perch") }
                }
                self.logPermissions(accessibility: accessibility, inputMonitoring: input, screenRecording: screen)
            }
        }
    }

    private func health() {
        refreshSlowChecks()
        store.logitechSummaries = logitech.summaries
        let assistant = MouseAssistant.isRunning
        if assistant != store.mouseAssistantRunning {
            store.mouseAssistantRunning = assistant
            if assistant {
                Log.info("warning: ELECOM Mouse Assistant is running; it takes over the same ELECOM buttons as Perch")
                if store.connectedDevices.contains(where: \.isElecom) { flash("ELECOM Mouse Assistant is running: buttons may do two things. Quit it from the Perch menu.") }
            }
        }
        let summaries = hid.deviceSummaries
        store.deviceSummary = hid.isOpen
            ? (summaries.first.map { $0 + (summaries.count > 1 ? " (+\(summaries.count - 1) more)" : "") } ?? "No ELECOM device found")
            : "Waiting for Input Monitoring"
        if HomeDemo.active { return }      // the Home demo opens no device and starts no tap, even after the permissions are read
        if tap.isRunning {
            tap.ensureEnabled()
        } else if knownAccessibility {
            tap.stop()
            tap.start()
        }
        if !hid.isOpen, knownInputMonitoring == kIOHIDAccessTypeGranted {
            Log.info("Input Monitoring now granted; reopening HID")
            hid.restart()
        }
    }

    // MARK: Config

    /// An older "reverse the scroll wheel" switch becomes a stated direction, worked out from how macOS is
    /// set now (reversing natural scrolling is traditional scrolling, and the other way round).
    static func migrateScrollDirection(_ config: inout AppConfig) -> Bool {
        var changed = false
        for (key, var s) in config.deviceSettings where s.reverseVerticalScroll == true && s.scrollDirection == nil {
            s.scrollDirection = SystemScrolling.read() ? .traditional : .natural
            s.reverseVerticalScroll = nil
            s.reverseHorizontalScroll = nil
            config.deviceSettings[key] = s
            changed = true
            Log.info("scroll direction for \(key): the old reverse switch became \(s.scrollDirection?.rawValue ?? "")")
        }
        return changed
    }

    /// A small dot beside the menu-bar icon while a new mouse is waiting to be set up.
    /// The menu bar picture: the chosen one, with Keep Awake's mark when it is on, and a tooltip that says so.
    private func refreshMenuBarIcon() {
        let awake = KeepAwakeService.shared.isOn
        statusItem?.button?.image = MenuBarIcon.saved.image(awake: awake)
        statusItem?.button?.toolTip = awake ? "Perch: Keep Awake is on (\(KeepAwakeService.shared.statusText()))" : "Perch"
    }

    private func updateBadge() {
        let waiting = !store.pendingMice.isEmpty
        statusItem?.button?.attributedTitle = waiting
            ? NSAttributedString(string: " ●", attributes: [.foregroundColor: NSColor.controlAccentColor, .font: NSFont.systemFont(ofSize: 8)])
            : NSAttributedString(string: "")
    }

    /// Every mouse Perch could manage that is on the Mac now: from USB, plus Logitech ones found over HID++.
    /// USB vendor-product keys of everything that is a keyboard: VIA boards plugged in now, and any Perch has registered.
    private var allKeyboardIDs: Set<String> {
        var ids = keyboards.viaIDs
        for kind in DeviceCatalog.shared.registeredKinds where kind.isKeyboard {
            if let t = kind.traits { ids.insert(KeyboardDefinitions.key(t.vendorID, t.productID)) }
        }
        return ids
    }

    /// The same, without the keyboards with a trackball built in (the Keyball61): the pointer is a real mouse, so its mouse side stays one.
    private var keyboardIDs: Set<String> { allKeyboardIDs.filter { !Self.hasTrackball(key: $0) } }

    /// Does the board with this "vvvv-pppp" key have a trackball built in?
    private static func hasTrackball(key: String) -> Bool {
        let parts = key.split(separator: "-").compactMap { Int($0, radix: 16) }
        return parts.count == 2 && VIADefinition.hasPointingDevice(vendorID: parts[0], productID: parts[1])
    }

    private func refreshDetected() {
        // A keyboard with mouse keys also presents a mouse interface. It is a keyboard, so it is never offered as a mouse.
        let ids = keyboardIDs
        // The trackball of a keyboard like that is named for what it is, so it is not mistaken for the keyboard's own card.
        let mice = usbMice.filter { !ids.contains(KeyboardDefinitions.key($0.vendorID, $0.productID)) }.map { mouse -> DetectedMouse in
            guard VIADefinition.hasPointingDevice(vendorID: mouse.vendorID, productID: mouse.productID) else { return mouse }
            var named = mouse
            named.name = "\(VIADefinition.displayName(vendorID: mouse.vendorID, productID: mouse.productID, definitionName: mouse.name)) trackball"
            return named
        }
        // The trackball of a keyboard Perch knows is part of that keyboard's device, which has no card to set it up from,
        // so it is set up as soon as it is seen (and an earlier "Ignore" of it no longer applies).
        let boards = allKeyboardIDs
        store.forgetIgnoredKeyboards(ids: boards)
        for mouse in mice where DeviceCatalog.shared.traits(for: mouse.kind) == nil {
            guard let keyboard = LinkedDevices.keyboard(of: mouse.kind), boards.contains(String(keyboard.rawValue.dropFirst(4))) else { continue }
            Log.info("\(mouse.name) is the trackball of its keyboard: set up with it")
            store.register(mouse)
        }
        store.detectedMice = mice + logitechMice
        // Registered Logitech mice found over HID++ count as connected through the Logitech service.
        genericKinds = Set(mice.map(\.kind).filter { DeviceCatalog.shared.traits(for: $0) != nil })
        refreshConnected()
    }

    /// One launch's worth of sync, headless: PERCH_SYNC_URL / _USER (password in PERCH_SYNC_PASSWORD), optionally PERCH_SYNC_CHOICE
    /// (merge, synced, mine) for a first sync and PERCH_SYNC_RESOLVE (mine, theirs) for conflicts. State is kept under
    /// PERCH_REGISTRY_DIR, so running it again behaves like the next launch of the same Mac.
    private func runSyncTest() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(6))      // let the keyboards be read first
            let env = ProcessInfo.processInfo.environment
            let sync = SyncService.shared
            // Backups first (PERCH_BACKUP_DIR, PERCH_BACKUP_NOW, PERCH_BACKUP_PASSPHRASE, PERCH_RESTORE_FILE, PERCH_RESTORE_PASSPHRASE).
            let backup = BackupService.shared
            if let dir = env["PERCH_BACKUP_DIR"] { backup.setFolder(URL(fileURLWithPath: dir, isDirectory: true)) }
            // Passphrase and macro switches: PERCH_TEST_FAKE_MACROS plants a keyboard with a macro in History, PERCH_BACKUP_INCLUDE_MACROS
            // turns the setting on, _SAVE_PASSPHRASE keeps one in the Keychain (use PERCH_KEYCHAIN_SUFFIX so the real item is untouched),
            // _FORGET_PASSPHRASE removes it, and PERCH_BACKUP_AUTO runs the daily backup.
            if env["PERCH_TEST_FAKE_MACROS"] != nil {
                let kind = DeviceKind("kbd-4f57-4110")
                DeviceCatalog.shared.register(DeviceTraits(name: "Test Keyboard", vendorID: 0x4F57, productID: 0x4110, family: .keyboard), as: kind)
                let state = KeyboardState(vendorID: 0x4F57, productID: 0x4110, protocolVersion: 12, layers: 1, rows: 1, cols: 2, codes: [4, 5], macroCount: 1, macros: Data("hunter2 password".utf8))
                ConfigHistory.shared.record(DeviceSnapshot(deviceID: kind.rawValue, deviceName: "Test Keyboard", reason: .manual, keyboard: state), force: true)
                DeviceRegistryStore.save()       // a real keyboard stays registered between launches, so the next launch knows it from the start
            }
            if env["PERCH_BACKUP_INCLUDE_MACROS"] != nil { backup.setIncludeMacros(true) }
            if let phrase = env["PERCH_BACKUP_SAVE_PASSPHRASE"] { print("SYNC-TEST passphrase saved=\(backup.savePassphrase(phrase))") }
            if env["PERCH_BACKUP_FORGET_PASSPHRASE"] != nil { backup.forgetPassphrase(); print("SYNC-TEST passphrase forgotten, saved=\(backup.hasSavedPassphrase)") }
            if env["PERCH_BACKUP_AUTO"] != nil {
                backup.setAutomatic(true)       // runs the daily backup if today has none
                print("SYNC-TEST automatic backup error=\(backup.lastError ?? "none") files=\(backup.files.map(\.name))")
            }
            if env["PERCH_BACKUP_NOW"] != nil {
                do { let url = try backup.backUp(passphrase: env["PERCH_BACKUP_PASSPHRASE"]); print("SYNC-TEST backup wrote \(url.lastPathComponent)") }
                catch { print("SYNC-TEST backup FAILED \(error.localizedDescription)") }
            }
            if let file = env["PERCH_RESTORE_FILE"] {
                do {
                    let inspection = try backup.inspect(URL(fileURLWithPath: file))
                    print("SYNC-TEST restore preview changed=\(inspection.preview.count(.changed)) added=\(inspection.preview.count(.added)) removed=\(inspection.preview.count(.removed)) hasMacros=\(inspection.bundle.hasMacros) keys=\(inspection.preview.entries.map(\.key))")
                    let applied = try backup.restore(inspection, passphrase: env["PERCH_RESTORE_PASSPHRASE"])
                    print("SYNC-TEST restore applied settingsChanged=\(applied.settingsChanged) names=\(applied.names) keyboardsWaiting=\(applied.keyboardsWaiting)")
                } catch { print("SYNC-TEST restore FAILED \(error.localizedDescription)") }
            }
            guard let url = env["PERCH_SYNC_URL"], let user = env["PERCH_SYNC_USER"] else {
                try? await Task.sleep(for: .seconds(1.5)); NSApp.terminate(nil); return
            }
            let report = await sync.test(address: url, user: user, password: "", headers: env["PERCH_SYNC_HEADERS"] ?? "")
            for step in report.steps { print("SYNC-TEST step \(step.ok ? "ok  " : "FAIL") \(step.title): \(step.detail)") }
            print("SYNC-TEST connection ok=\(report.ok) conditional=\(report.supportsConditionalWrites) summary=\(report.summary)")
            guard report.ok else { NSApp.terminate(nil); return }
            sync.saveConnection(folder: url, username: user, headers: env["PERCH_SYNC_HEADERS"] ?? "", password: nil, conditionalWrites: report.supportsConditionalWrites)
            sync.setEnabled(true, runNow: false)
            let choice: FirstSyncChoice? = ["merge": .merge, "synced": .useSyncedCopy, "mine": .useThisMac][env["PERCH_SYNC_CHOICE"] ?? ""]
            await sync.syncNow(choice: choice)
            if sync.status == .conflicts, let pick = ["mine": SyncChoice.mine, "theirs": .theirs][env["PERCH_SYNC_RESOLVE"] ?? ""] {
                await sync.syncNow(resolutions: Dictionary(uniqueKeysWithValues: sync.conflicts.map { ($0.key, pick) }))
            }
            print("SYNC-TEST status=\(sync.status) detail=\(sync.detail ?? "-") conflicts=\(sync.conflicts.map(\.key)) waitingKeyboards=\(PendingKeyboards.shared.items.keys.sorted())")
            try? await Task.sleep(for: .seconds(1.5))     // the config file is written half a second after a change
            NSApp.terminate(nil)
        }
    }

    private func refreshConnected() {
        store.connectedDevices = elecomKinds.union(logitechKinds).union(genericKinds).union(keyboardKinds)
    }

    /// False when the file could not be read and this run is on defaults (the file is left as it was).
    @discardableResult
    private func loadConfig() -> Bool {
        do {
            let raw = try ConfigStore.loadOrCreate(at: AppDelegate.configURL)
            var loaded = raw.removingRedundantBindings().migratedToPerDevice()
            let migratedScroll = Self.migrateScrollDirection(&loaded)
            store.onChange = nil              // loading is not an edit: do not save or re-apply
            store.config = loaded
            reattachStoreCallback()
            if migratedScroll { persistNow() }
            if loaded.version != raw.version {
                // The file moved to the per-device format. Keep the old one beside it, once.
                let backup = AppDelegate.configURL.deletingLastPathComponent().appendingPathComponent("config.before-per-device.json")
                if !FileManager.default.fileExists(atPath: backup.path) {
                    try? FileManager.default.copyItem(at: AppDelegate.configURL, to: backup)
                }
                persistNow()
                Log.info("settings moved to per-device profiles (the old file is kept as \(backup.lastPathComponent))")
            }
            return true
        } catch {
            // A syntax error must not overwrite the user's file. The first edit would save over it, so a copy is put
            // aside first (once per run), and the log says where.
            let url = AppDelegate.configURL
            if FileManager.default.fileExists(atPath: url.path) {
                let f = DateFormatter(); f.locale = Locale(identifier: "en_AU_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
                let aside = url.deletingLastPathComponent().appendingPathComponent("config.invalid-\(f.string(from: Date())).json")
                if (try? FileManager.default.copyItem(at: url, to: aside)) != nil { Log.info("config error: the unreadable file is kept as \(aside.lastPathComponent)") }
            }
            Log.info("config error, using defaults for this run: \(error)")
            store.onChange = nil
            store.config = AppConfig.default.migratedToPerDevice()
            reattachStoreCallback()
            flash("Config error, see log")
            return false
        }
    }

    /// A Logitech mouse registered by the name it reports before Perch knew it by heart (the MX Master 4 as `logi-mx-master-4`) is now
    /// shadowed by the built-in kind, so its settings and bindings move across, once. Before anything changes the file is copied aside
    /// (as `config.before-per-device.json` is) and a pinned History snapshot is taken; if either fails nothing moves this run. Then the
    /// config is saved, the registry entry is forgotten (its photo file is kept) and the move is offered for Undo.
    private func migrateLogitechKinds() {
        let registryBefore = DeviceCatalog.shared.snapshot()
        let registered = Dictionary(uniqueKeysWithValues: registryBefore.entries.map { (DeviceKind($0.key), $0.value) })
        let before = store.config
        // A move the person undid once stays undone: skipped here, before any backup or pinned snapshot is taken.
        guard let outcome = LogitechKindMigration.migrate(before, registered: registered, declined: LogitechMigrationDeclines.kinds) else { return }
        let names = outcome.forget.map(\.rawValue).joined(separator: ", ")

        let backup = AppDelegate.configURL.deletingLastPathComponent().appendingPathComponent("config.before-mx-master-4.json")
        if !FileManager.default.fileExists(atPath: backup.path) {
            do { try FileManager.default.copyItem(at: AppDelegate.configURL, to: backup) } catch {
                Log.info("\(names) not moved to the built-in kind: the config file could not be copied aside first (\(error.localizedDescription))")
                return
            }
        }
        for kind in outcome.forget {
            let snapshot = DeviceSnapshot(deviceID: kind.rawValue, deviceName: kind.title, reason: .manual,
                                          note: "Before Perch moved it to the built-in MX Master 4", mouse: MouseState(config: before, device: kind))
            guard ConfigHistory.shared.record(snapshot, force: true) != nil else {
                Log.info("\(names) not moved to the built-in kind: the History snapshot of \(kind.rawValue) could not be saved")
                return
            }
        }

        store.config = outcome.config         // the store callback is not attached yet, so this is saved here, not re-applied
        persistNow()                          // the config first: if Perch stopped before the registry was saved, the next launch moves nothing twice
        for kind in outcome.forget { DeviceRegistryStore.forgetKeepingPhoto(kind) }
        Log.info("\(names) moved to the built-in kind (the old file is kept as \(backup.lastPathComponent))")
        if !outcome.dropped.isEmpty { Log.info("not moved on purpose: \(outcome.dropped.joined(separator: "; "))") }
        if !outcome.unmapped.isEmpty { Log.info("not moved, no matching control on the built-in kind: \(outcome.unmapped.joined(separator: "; "))") }

        let undo = outcome.undo, forgotten = outcome.forget
        let toastText = LogitechKindMigration.toastText(for: outcome)
        let undoMove: () -> Void = { [weak self] in
            self?.pendingMigrationUndo = nil
            LogitechMigrationDeclines.add(forgotten)      // remembered first, so the next launch never moves it back over later edits
            guard let self else { return }
            var restored = self.store.config
            undo.restore(into: &restored)
            self.store.config = restored
            // The registry back as it was if nothing else changed meanwhile, else just these entries (as forgetting a mouse does).
            let now = DeviceCatalog.shared.snapshot()
            var expected = registryBefore.entries
            for kind in forgotten { expected[kind.rawValue] = nil }
            if now.entries == expected {
                DeviceCatalog.shared.load(registryBefore.entries, order: registryBefore.order, ignored: registryBefore.ignored)
            } else {
                for kind in forgotten { if let traits = registryBefore.entries[kind.rawValue] { DeviceCatalog.shared.register(traits, as: kind) } }
            }
            DeviceRegistryStore.save()
            self.store.registryRevision += 1
            self.store.onRegistryChanged?()
            Log.info("\(names): the move to the built-in kind was undone, and will not be offered again")
        }
        ToastCenter.shared.offerUndo(toastText, symbol: "arrow.uturn.backward", undo: undoMove)
        // This runs at launch, usually with no window open, so the toast above may go unseen. Say so in the menu bar too, naming the backup,
        // and offer the same Undo again when Settings first opens, as long as nothing has been changed since the move.
        pendingMigrationUndo = (config: store.config, text: toastText, undo: undoMove)
        flash("Settings moved to the MX Master 4 model. Backup: \(backup.lastPathComponent). Undo is in Settings.", seconds: 8)
    }

    /// The migration's Undo, waiting for Settings to open (see `migrateLogitechKinds`). `config` is the file as the move left it.
    private var pendingMigrationUndo: (config: AppConfig, text: String, undo: () -> Void)?

    /// Offers the move's Undo once more when Settings opens, unless the config has changed since (Undo would then take later edits with it).
    private func offerPendingMigrationUndo() {
        guard let pending = pendingMigrationUndo else { return }
        pendingMigrationUndo = nil
        guard store.config == pending.config else { return }
        // After the window has come up, so its toast host is there to draw it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            ToastCenter.shared.offerUndo(pending.text, symbol: "arrow.uturn.backward", undo: pending.undo)
        }
    }

    /// Write device settings only when they changed, and a moment after the last change so a
    /// slider being dragged does not send a write for every pixel.
    private func deviceSettingsMayHaveChanged(_ cfg: AppConfig) {
        // Only what is written to a device counts, and only for the device it changed on. Software-only settings (smooth scrolling,
        // the wheel-flip switches) never reach the hardware: a mouse that is rewritten for nothing can click, buzz or beep.
        let changed = DeviceSettings.devicesNeedingHardwareUpdate(from: lastDeviceSettings, to: cfg.deviceSettings)
        lastDeviceSettings = cfg.deviceSettings
        guard !changed.isEmpty else { return }
        deviceSettingsPending.formUnion(changed)
        deviceSettingsWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let kinds = Set(self.deviceSettingsPending.map { DeviceKind($0) })
            self.deviceSettingsPending = []
            Log.info("device settings changed for \(kinds.map(\.rawValue).sorted().joined(separator: ", ")): sending them to those devices only")
            self.logitech.reapplySettings(only: kinds)
            if kinds.contains(.istPro) || kinds.contains(.huge) { self.elecom.apply() }
        }
        deviceSettingsWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// What decides which Logitech controls Perch takes over: the buttons you bound, and the thumb wheel's setting. Only a change to
    /// those needs the devices told again, not every slider drag.
    private struct DivertInputs: Equatable {
        var bindings: [ButtonBinding]
        var profiles: [BindingProfile]
        var invertThumbWheel: [String: Bool]
    }
    private var lastDivertInputs: DivertInputs?

    private func reapplyDivertsIfNeeded(_ cfg: AppConfig) {
        let inputs = DivertInputs(bindings: cfg.bindings, profiles: cfg.profiles, invertThumbWheel: cfg.deviceSettings.compactMapValues { $0.invertThumbWheel })
        guard inputs != lastDivertInputs else { return }
        lastDivertInputs = inputs
        logitech.reapply()
    }

    private func reattachStoreCallback() {
        guard engine != nil else { return }
        installStoreCallback()
    }

    /// What an edit sets off, wherever the edit came from (the settings window, a sync, a restore, "Reload config").
    private func installStoreCallback() {
        store.onChange = { [weak self] cfg in
            self?.engine.apply(config: cfg)
            CursorRingService.shared.apply(cfg.ring)
            KeystrokeService.shared.apply(cfg.keystrokes)
            self?.applyCheatSheetShortcut(cfg.cheatSheet)
            self?.applyPresenting(cfg)
            if !HomeDemo.active { HyperKeyController.shared.apply(cfg.hyperKey) }
            self?.reapplyDivertsIfNeeded(cfg)
            self?.deviceSettingsMayHaveChanged(cfg)
            self?.scheduleSave()
            MainActor.assumeIsolated { ConfigHistory.shared.configChanged(); SyncService.shared.configChanged() }
        }
    }

    private var cheatSheetShortcut: CheatSheetSettings?

    /// Register only when it changed: re-registering while the shortcut is held would lose its release.
    private func applyCheatSheetShortcut(_ s: CheatSheetSettings) {
        guard s != cheatSheetShortcut else { return }
        cheatSheetShortcut = s
        GlobalHotKey.cheatSheet.register(keyCode: s.keyCode, modifiers: s.modifiers)
    }

    /// Write to disk half a second after the last edit, so dragging a slider does
    /// not rewrite the file on every tick.
    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persistNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func persistNow() {
        do {
            try FileManager.default.createDirectory(
                at: AppDelegate.configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ConfigStore.encode(config).write(to: AppDelegate.configURL, options: .atomic)
        } catch {
            Log.info("could not save config: \(error)")
        }
    }

    // MARK: Menu bar panel

    /// A left click opens the Material panel (`MenuBarPanelController`); a right click or a Control-click shows a small native menu with Settings… and
    /// Quit Perch only, the way out if the panel ever misbehaves.
    private func installMenuPanel() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        let panel = MenuBarPanelController(readState: { [weak self] in self?.menuPanelState() ?? MenuPanelState() },
                                           perform: { [weak self] action in self?.perform(action) },
                                           anchor: { [weak self] in self?.statusItemAnchor() })
        panel.onOpenChanged = { [weak self] open in self?.statusItem?.button?.highlight(open) }
        menuPanel = panel
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            showEscapeHatchMenu()
        } else {
            menuPanel?.toggle()
        }
    }

    @objc private func checkForUpdates() { Updates.check() }
    @objc private func toggleShortcutTranslation() { ShortcutTranslationService.isEnabled.toggle() }

    private func showEscapeHatchMenu() {
        menuPanel?.close(.otherMenu)
        let menu = NSMenu()
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let updates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updates.target = self
        menu.addItem(updates)
        let translate = NSMenuItem(title: "Windows-style shortcuts", action: #selector(toggleShortcutTranslation), keyEquivalent: "")
        translate.target = self
        translate.state = ShortcutTranslationService.isEnabled ? .on : .off
        menu.addItem(translate)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit Perch", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        // Shown by the status item itself, so it sits where a menu bar menu belongs; taken away again at once so a left click opens the panel.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func statusItemAnchor() -> MenuBarPanelController.Anchor? {
        guard let button = statusItem?.button, let window = button.window else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screens = NSScreen.screens.map { MenuPanelPlacement.Screen($0) }
        let screen = window.screen.map { MenuPanelPlacement.Screen($0) } ?? MenuPanelPlacement.screen(for: rect, among: screens)
        guard let screen else { return nil }
        return .init(rect: rect, screen: screen, statusWindow: window)
    }

    private var menuPanelRefreshQueued = false
    /// The store changed: redraw the panel once this turn of the run loop is done (a burst of changes is one redraw).
    private func refreshMenuPanelSoon() {
        guard menuPanel?.isOpen == true, !menuPanelRefreshQueued else { return }
        menuPanelRefreshQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.menuPanelRefreshQueued = false
            self?.menuPanel?.refresh()
        }
    }

    /// What the panel shows, read from the services: the same state the old menu read each time it opened.
    private func menuPanelState() -> MenuPanelState {
        var s = MenuPanelState()
        let logi = store.logitechStatuses
        let others = LinkedDevices.homeDevices(DeviceKind.allCases.filter { !$0.isLogitech && store.connectedDevices.contains($0) })
        s.devices = others.map { .init(id: $0.rawValue, title: $0.isBuiltIn ? "ELECOM \($0.title)" : $0.title, symbol: $0.symbol) }
        s.logitech = logi.map { .init(id: $0.id, name: $0.name, symbol: $0.kind?.symbol ?? "computermouse", batteryPercent: $0.batteryPercent, charging: $0.charging) }
        s.optionsPlusWarning = store.optionsPlusRunning && !logi.isEmpty
        s.mouseAssistantWarning = store.mouseAssistantRunning && store.connectedDevices.contains(where: \.isElecom)
        s.pendingMice = store.pendingMice.map { .init(id: $0.kind.rawValue, name: $0.name) }
        s.enabled = engine.enabled
        s.hasMacros = !config.macroList.isEmpty
        s.macrosRunning = !MacroPlayer.shared.running.isEmpty
        s.scenes = config.scenes.map { .init(id: $0.id, name: $0.name) }
        let sceneStatus = SceneService.shared.status
        s.activeSceneID = sceneStatus.active ? sceneStatus.id : nil
        s.activeSceneName = sceneStatus.active ? sceneStatus.name : nil
        s.workspaces = config.workspaces.map { .init(id: $0.id, name: $0.name) }
        s.workspaceRunning = WorkspaceService.shared.isRunning
        let pinned = AlwaysOnTopService.shared
        s.pinOn = pinned.isOn; s.pinDetail = pinned.detail; s.pinCount = pinned.count
        let z = ZoomToolsService.shared, zs = z.settings
        s.liveDraw = z.liveMode
        s.coversOn = z.cover.coversOn
        s.curtainOn = z.cover.curtainOn
        s.coverShortcut = zs.coverKeyCode.map { KeyNames.description(keyCode: $0, modifiers: zs.coverModifiers) }
        s.curtainShortcut = zs.curtainKeyCode.map { KeyNames.description(keyCode: $0, modifiers: zs.curtainModifiers) }
        s.liveShortcut = zs.liveKeyCode.map { KeyNames.description(keyCode: $0, modifiers: zs.liveModifiers) }
        s.liveThroughShortcut = zs.liveThroughKeyCode.map { KeyNames.description(keyCode: $0, modifiers: zs.liveThroughModifiers) }
        s.zoomShowing = z.isZoomShowing; s.drawShowing = z.isDrawShowing; s.breakRunning = z.isBreakRunning; s.breakMinutes = zs.breakMinutes
        s.zoomShortcut = zs.zoomKeyCode.map { KeyNames.description(keyCode: $0, modifiers: zs.zoomModifiers) }
        s.drawShortcut = zs.drawKeyCode.map { KeyNames.description(keyCode: $0, modifiers: zs.drawModifiers) }
        s.breakShortcut = zs.breakKeyCode.map { KeyNames.description(keyCode: $0, modifiers: zs.breakModifiers) }
        let t = TeleprompterService.shared, tk = t.settings.keys
        s.teleprompterShowing = t.isShowing; s.teleprompterRunning = t.isRunning; s.teleprompterMode = t.mode
        s.teleprompterScript = t.currentScript?.title
        s.teleprompterShowShortcut = tk["show"]?.keyCode.map { KeyNames.description(keyCode: $0, modifiers: tk["show"]?.modifiers ?? []) }
        s.teleprompterPlayShortcut = tk["playPause"]?.keyCode.map { KeyNames.description(keyCode: $0, modifiers: tk["playPause"]?.modifiers ?? []) }
        s.talkTimer = TalkTimerService.shared.status
        s.talkTimerMinutes = config.talkTimer.durationMinutes
        s.deskKvmPresets = config.deskKvm.presets.map { .init(id: $0.id, name: $0.name) }
        s.deskKvmMonitorCount = DeskKvmService.shared.monitors.filter(\.ddcSupported).count
        s.ringOn = config.ring.alwaysOn
        s.keystrokesOn = config.keystrokes.enabled
        let awake = KeepAwakeService.shared
        s.keepAwakeOn = awake.isOn
        s.keepAwakeStatus = awake.isOn ? awake.statusText() : ""
        s.keepAwakeDisplaySleep = config.keepAwake.allowScreenSaver
        s.openApps = KeepAwakeService.openApps().map { .init(pid: $0.processIdentifier, name: $0.localizedName ?? "App") }
        s.audio = AudioRuntime.controller?.menuModel() ?? AudioMenuModel()
        s.hideDesktop = DesktopService.shared.desktopHidden
        s.focusDim = DesktopService.shared.dimOn
        s.mirror = MirrorService.shared.isOn
        s.accessibilityGranted = Permissions.accessibility
        s.inputMonitoringGranted = Permissions.inputMonitoring == kIOHIDAccessTypeGranted
        s.inputMonitoringState = Permissions.describe(Permissions.inputMonitoring)
        s.screenRecordingGranted = Permissions.screenRecording
        s.tapRunning = tap.isRunning
        s.hidOpen = hid.isOpen
        s.hidInterfaces = hid.deviceCount
        s.hidSummaries = hid.deviceSummaries
        s.conflicts = runningConflicts().filter { $0 != "ELECOM Mouse Assistant" }
        s.mouseAssistantRunning = MouseAssistant.isRunning
        s.slowPointerPercent = Int((config.pointerSpeed.factor * 100).rounded())
        s.slowPointerOn = engine.isSlow
        s.probing = probing
        return s
    }

    /// What a row of the panel does: the same calls the old menu items made. The panel has already closed for the rows that close it.
    private func perform(_ action: MenuPanelAction) {
        switch action {
        case .setUpNewMouse, .openSettings: openSettings()
        case .quitMouseAssistant: quitMouseAssistant()
        case .toggleEnabled: engine.enabled.toggle()
        case .stopAllMacros: stopAllMacros()
        case .toggleScene(let id):
            if case .failure(let err) = SceneService.shared.toggle(id) { flash(err.message) }
        case .exitScene: SceneService.shared.deactivate(manual: true)
        case .openScenes: openScenesPage()
        case .startTalkTimer(let minutes):
            if case .failure(let err) = TalkTimerService.shared.start(minutes: minutes) { flash(err.message) }
        case .stopTalkTimer: TalkTimerService.shared.stop()
        case .pauseTalkTimer: TalkTimerService.shared.pause()
        case .resumeTalkTimer: TalkTimerService.shared.resume()
        case .adjustTalkTimer(let minutes):
            if case .failure(let err) = TalkTimerService.shared.adjust(minutes: minutes) { flash(err.message) }
        case .openTalkTimer: openTalkTimerPage()
        case .runDeskKvmPreset(let id):
            Task { @MainActor in
                if case .failure(let err) = await DeskKvmService.shared.runPreset(id) { self.flash(err.message) }
            }
        case .deskKvmBrightness(let value):
            Task { @MainActor in
                if case .failure(let err) = await DeskKvmService.shared.setBrightness(value, display: "all") { self.flash(err.message) }
            }
        case .openDeskKvm: openDeskKvmPage()
        case .runWorkspace(let id): if let w = config.workspaces.first(where: { $0.id == id }) { WorkspaceService.shared.run(w) }
        case .openWorkspaces: openWorkspacesPage()
        case .togglePin: AlwaysOnTopService.shared.toggleFront()
        case .unpinAll: AlwaysOnTopService.shared.unpinAll(); flash("Unpinned every window")
        // The panel has closed; these start a moment later, once the pointer's display is the one you were using.
        case .toggleZoom: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.toggleZoom() }
        case .toggleDraw: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.toggleDraw() }
        case .toggleCovers: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleCovers()) }
        case .editCovers: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleEdit()) }
        case .toggleCurtain: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleCurtain()) }
        case .toggleLiveDraw: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.toggleLive() }
        case .toggleLiveThrough: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.toggleLiveThrough() }
        case .toggleBreak: DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.toggleBreak() }
        case .startBreak(let minutes): DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { ZoomToolsService.shared.startBreak(minutes: minutes) }
        case .toggleTeleprompter: TeleprompterService.shared.toggle()
        case .toggleTeleprompterPlay: TeleprompterService.shared.togglePlay()
        case .toggleRing: toggleRing()
        case .toggleKeystrokes: toggleKeystrokes()
        case .keepAwakeFor(let minutes):
            KeepAwakeService.shared.turnOn(minutes: minutes)
            flash("Keep Awake on for \(KeepAwakeSettings.title(minutes: minutes))")
        case .keepAwakeUntil: if let message = KeepAwakePrompt.askUntil() { flash(message) }
        case .keepAwakeWhileOpen(let pid):
            guard let app = NSRunningApplication(processIdentifier: pid) else { return }
            KeepAwakeService.shared.turnOn(whileOpen: app)
            flash("Keep Awake on while \(app.localizedName ?? "that app") is open")
        case .toggleKeepAwakeDisplaySleep:
            config.keepAwake.allowScreenSaver.toggle()
            flash(config.keepAwake.allowScreenSaver ? "Keep Awake: the display can sleep" : "Keep Awake: the display stays on")
        case .toggleKeepAwake:
            KeepAwakeService.shared.toggle()
            flash(KeepAwakeService.shared.isOn ? "Keep Awake on" : "Keep Awake off")
        case .chooseAudio(let uid, let scope): flash(AudioRuntime.controller?.chooseDefault(uid: uid, scope: scope) ?? "")
        case .setAudioMuted(let uid, let scope, let muted): flash(AudioRuntime.controller?.setMuted(muted, uid: uid, scope: scope) ?? "")
        case .toggleHideDesktop:
            DesktopService.shared.toggleHideDesktop()
            flash(DesktopService.shared.desktopHidden ? "Desktop hidden" : "Desktop shown")
        case .toggleFocusDim:
            DesktopService.shared.toggleDim()
            flash(DesktopService.shared.dimOn ? "Focus Dim on" : "Focus Dim off")
        case .toggleMirror: MirrorService.shared.toggle()
        case .openPermissions: welcome.show()        // the welcome window doubles as the permissions checklist
        case .toggleSlowPointer: engine.toggleSlowForTesting()
        case .previewEffect(let kind): engine.preview(kind)
        case .toggleProbe: setProbing(!probing)
        case .openConfig: openConfig()
        case .reloadConfig: reloadConfig()
        case .openLogs: NSWorkspace.shared.open(Log.directory)
        case .quit: quit()
        }
        // What changed is drawn at once where it is known now (the rest follows within half a second).
        if !action.closesPanel { menuPanel?.refresh() }
    }

    private func runningConflicts() -> [String] {
        AppDelegate.conflictingApps.compactMap { app in
            NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty ? nil : app.name
        }
    }

    // MARK: Actions

    private func quitMouseAssistant() {
        MouseAssistant.quit()
        flash("Asked ELECOM Mouse Assistant to quit")
    }

    /// Stops every macro that is playing and lets go of every key and button they hold.
    private func stopAllMacros() {
        MacroPlayer.shared.stopAll()
        flash("Macros stopped")
    }

    /// The wheel changed the magnifier's zoom: keep it as the setting. A mouse that already has effect settings of its own keeps it there;
    /// otherwise it goes to the shared ones, so using the wheel never gives a mouse a copy of its own.
    private func saveMagnification(_ level: Double, for device: DeviceKind?) {
        if let device, config.deviceOverrides[device.rawValue]?.effects != nil {
            config.updateEffects(for: device) { $0.magnification = level }
        } else {
            config.effects.magnification = level
        }
    }

    private func applyPresenting(_ cfg: AppConfig) {
        KeepAwakeService.shared.apply(cfg.keepAwake)
        DesktopService.shared.apply(cfg.desktop)
        MirrorService.shared.apply(cfg.mirror)
        PointerToolsService.shared.apply(cfg.pointerTools)
        AlwaysOnTopService.shared.apply(cfg.windowTools)
        ZoomToolsService.shared.apply(cfg.zoomTools)
        TeleprompterService.shared.apply(cfg.teleprompter)
        TalkTimerService.shared.applySettings()
        AudioRuntime.controller?.apply(settings: cfg.audio)
        MicService.shared.apply(cfg.audio)
        SceneService.shared.refreshConfig()
    }

    /// Opens Settings on the Scenes page.
    private func openScenesPage() {
        openSettings()
        settingsWindow.openPresenting(.scenes)
    }

    /// Opens Settings on the Talk Timer page.
    private func openTalkTimerPage() {
        openSettings()
        settingsWindow.openPresenting(.talkTimer)
    }

    /// Opens Settings on the Desk KVM page.
    private func openDeskKvmPage() {
        openSettings()
        settingsWindow.openPresenting(.deskKvm)
    }

    /// Opens Settings on the Workspaces page.
    private func openWorkspacesPage() {
        openSettings()
        settingsWindow.openPresenting(.workspaces)
    }

    private func toggleKeystrokes() {
        if config.keystrokes.enabled { config.keystrokes.enabled = false } else { config.keystrokes = config.keystrokes.switchedOn }     // back on, with key caps and sounds if both had been switched off
        flash(config.keystrokes.enabled ? "Keystrokes on" : "Keystrokes off")
    }

    private func toggleRing() {
        config.ring.alwaysOn.toggle()
        flash(config.ring.alwaysOn ? "Cursor ring on" : "Cursor ring off")
    }

    @objc private func openSettings() {
        offerPendingMigrationUndo()
        settingsWindow.show(store: store, actions: SettingsActions(
            preview: { [weak self] kind in self?.engine.preview(kind) },
            playHaptic: { [weak self] pattern in self?.logitech.playHaptic(pattern) },
            sendResolution: { [weak self] in self?.elecom.apply(force: true) },
            saveOnboard: { [weak self] kind, save in
                guard let self else { return .init(succeeded: false, lines: ["Perch is shutting down."]) }
                return await self.logitech.updateOnboardProfile(for: kind) { profile in
                    profile.buttons = save.buttons
                    if let rate = save.reportRateIndex { profile.reportRateIndex = rate }
                    if let dpi = save.dpi {
                        var steps = profile.steps
                        let i = min(profile.defaultStep, steps.count - 1)
                        steps[i].x = dpi; steps[i].y = dpi
                        profile.steps = steps
                    }
                }
            },
            testSlowPointer: { [weak self] in self?.engine.toggleSlowForTesting() },
            openConfigFile: { [weak self] in self?.openConfig() },
            revealConfigFile: {
                NSWorkspace.shared.activateFileViewerSelecting([AppDelegate.configURL])
            },
            resetToDefaults: { [weak self] in
                self?.engine.cancelEverything()
                self?.config = AppConfig.default
            }))
    }

    private func setProbing(_ on: Bool) {
        probing = on
        engine.mode = on ? .probe : .run
        engine.cancelEverything()
        hid.onReport = on ? { pid, name, reportID, bytes in
            let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            Log.info(String(format: "hid report pid=0x%04X %@ id=%d [%@]", pid, name, reportID, hex))
        } : nil
        Log.info("probe mode \(on ? "ON: logging reports, remapping paused" : "OFF")")
        flash(on ? "Probe on" : "Probe off")
    }

    private func openConfig() {
        _ = try? ConfigStore.loadOrCreate(at: AppDelegate.configURL)
        NSWorkspace.shared.open(AppDelegate.configURL)
    }

    private func reloadConfig() {
        loadConfig()
        deviceSettingsMayHaveChanged(config)       // what the reloaded file changed on a device is sent, and nothing else
        engine.update(config: config)
        flash("Config reloaded")
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Ratchet and free spin

    /// Flips every connected mouse that has a ratchet, saved as its wheel mode like a choice on the Devices page.
    @MainActor private func toggleRatchet() {
        let mice = logitech.statuses.filter { $0.hasSmartShift && $0.kind != nil }
        guard !mice.isEmpty else { flash("No ratchet to switch", seconds: 3); return }
        var done: Set<DeviceKind> = []                 // two of a kind share one setting: flipping it twice would undo it
        for mouse in mice {
            guard let kind = mouse.kind, done.insert(kind).inserted else { continue }
            var settings = config.deviceSettings(for: kind)
            let next: DeviceSettings.WheelMode = (mouse.wheelMode ?? settings.wheelMode ?? .ratchet) == .freeSpin ? .ratchet : .freeSpin
            settings.wheelMode = next
            config.setDeviceSettings(settings, for: kind)
            flash(next == .freeSpin ? "Free spin" : "Ratchet")
        }
    }

    // MARK: Status flash

    private func flash(_ text: String, seconds: TimeInterval = 1.5) {
        statusItem?.button?.title = " " + text
        flashTimer?.invalidate()
        flashTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.statusItem?.button?.title = ""
        }
    }
}
