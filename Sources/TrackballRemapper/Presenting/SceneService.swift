import AppKit
import Combine
import Foundation
import RemapperCore

/// Runs reversible Scenes on the main thread: snapshots the live state before entering a scene, applies only the actions that differ,
/// restores everything touched on exit (never closing Workspace apps), and runs opt-in app-triggered activation every 3 seconds when enabled.
@MainActor
final class SceneService: ObservableObject {
    static let shared = SceneService()

    @Published private(set) var status = SceneStatus(active: false)

    private weak var store: SettingsStore?
    private var isPaused: () -> Bool = { false }
    private var flash: (String) -> Void = { _ in }
    private let engine = SceneEngine()
    private let triggerMachine = SceneTriggerMachine()
    private var triggerTimer: Timer?

    private init() {}

    func attach(store: SettingsStore, isPaused: @escaping () -> Bool, flash: @escaping (String) -> Void) {
        self.store = store
        self.isPaused = isPaused
        self.flash = flash
        refreshConfig()
    }

    func refreshConfig() {
        let scenes = store?.config.scenes ?? []
        let needTimer = scenes.contains { $0.autoActivate && !$0.triggerApps.isEmpty } ||
            engine.active?.activatedBy == "auto"
        if needTimer && triggerTimer == nil {
            let timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluateTriggers() }
            }
            triggerTimer = timer
        } else if !needTimer, let timer = triggerTimer {
            timer.invalidate()
            triggerTimer = nil
        }
    }

    /// Why the last scene change could not cover the screen, shown with its message.
    private var coverProblem: String?
    private func withCoverProblem(_ message: String) -> String { coverProblem.map { "\(message). \($0)" } ?? message }

    func captureLive() -> SceneLiveState {
        let menu = AudioRuntime.controller?.menuModel() ?? AudioMenuModel()
        let rows = AudioRuntime.controller?.deviceRows() ?? []

        var outputs: [SceneAudioEndpoint] = []
        var seenOut: Set<String> = []
        for r in menu.outputs where seenOut.insert(r.uid).inserted { outputs.append(SceneAudioEndpoint(uid: r.uid, title: r.title)) }
        for r in rows where r.connected && r.hasOutput && seenOut.insert(r.uid).inserted { outputs.append(SceneAudioEndpoint(uid: r.uid, title: r.name)) }

        var inputs: [SceneAudioEndpoint] = []
        var seenIn: Set<String> = []
        for r in menu.inputs where seenIn.insert(r.uid).inserted { inputs.append(SceneAudioEndpoint(uid: r.uid, title: r.title, muted: r.isMuted)) }
        for r in rows where r.connected && r.hasInput && seenIn.insert(r.uid).inserted { inputs.append(SceneAudioEndpoint(uid: r.uid, title: r.name, muted: r.isMutedInput)) }

        let defOut = menu.outputs.first(where: \.isDefault)?.uid
        let defInRow = menu.inputs.first(where: \.isDefault)
        let defIn = defInRow?.uid
        var defInMuted = defInRow?.isMuted ?? false
        if let defIn, defInRow == nil {
            defInMuted = rows.first(where: { $0.uid == defIn })?.isMutedInput ?? false
        }

        return SceneLiveState(
            keepAwake: KeepAwakeService.shared.isOn,
            hideDesktop: DesktopService.shared.desktopHidden,
            focusDim: DesktopService.shared.dimOn,
            mirror: MirrorService.shared.isOn,
            cursorRing: store?.config.ring.alwaysOn ?? false,
            keystrokes: store?.config.keystrokes.enabled ?? false,
            cursorWrap: store?.config.pointerTools.wrapEnabled ?? false,
            autoHideCursor: store?.config.pointerTools.hideEnabled ?? false,
            spotlight: store?.config.pointerTools.spotlightEnabled ?? false,
            teleprompter: TeleprompterService.shared.isShowing,
            audioOutputUid: defOut,
            audioInputUid: defIn,
            audioInputMuted: defInMuted,
            outputs: outputs,
            inputs: inputs,
            keepAwakeSession: KeepAwakeService.shared.sceneSession,
            coverBoxes: ZoomToolsService.shared.cover.coversOn
        )
    }

    @discardableResult
    func activate(_ idOrName: String, by: String = "manual") -> Result<String, AutomationError> {
        let scenes = store?.config.scenes ?? []
        let scene: PerchScene
        switch SceneNames.find(idOrName, in: scenes) {
        case .success(let found): scene = found
        case .failure(let error): return .failure(error)
        }
        let transition = engine.activate(scene, live: captureLive(), by: by)
        coverProblem = nil
        apply(transition.actions, restoringKeepAwake: scene.keepAwake == nil)
        status = engine.status
        refreshConfig()
        if !transition.alreadyActive {
            flash(withCoverProblem(transition.message))
        }
        return .success(withCoverProblem(transition.message))
    }

    @discardableResult
    func deactivate(manual: Bool = true) -> String {
        let wasActive = engine.active
        if manual, let active = wasActive {
            triggerMachine.suppressManualExit(sceneId: active.sceneId, activatedBy: active.activatedBy)
        }
        let transition = engine.deactivate(live: captureLive())
        coverProblem = nil
        apply(transition.actions, restoringKeepAwake: true)
        status = engine.status
        refreshConfig()
        if wasActive != nil {
            flash(withCoverProblem(transition.message))
        }
        return withCoverProblem(transition.message)
    }

    @discardableResult
    func toggle(_ idOrName: String) -> Result<String, AutomationError> {
        let scenes = store?.config.scenes ?? []
        let scene: PerchScene
        switch SceneNames.find(idOrName, in: scenes) {
        case .success(let found): scene = found
        case .failure(let error): return .failure(error)
        }
        if let cur = engine.active, cur.sceneId.caseInsensitiveCompare(scene.id) == .orderedSame {
            return .success(deactivate(manual: true))
        }
        return activate(scene.id, by: "manual")
    }

    /// `restoringKeepAwake`: an "off" among the actions puts an earlier state back; the scene itself did not ask for it.
    private func apply(_ actions: [SceneAction], restoringKeepAwake: Bool, quitting: Bool = false) {
        guard !actions.isEmpty else { return }
        for action in actions {
            switch action {
            case .setKeepAwake(let on, let minutes):
                if on { KeepAwakeService.shared.turnOn(minutes: minutes) }
                else if restoringKeepAwake { KeepAwakeService.shared.endForScene(startSchedules: !quitting) }
                else if KeepAwakeService.shared.isOn { KeepAwakeService.shared.turnOff() }
            case .restoreKeepAwake(let session):
                KeepAwakeService.shared.restore(session)
            case .setHideDesktop(let on):
                if on { DesktopService.shared.hideDesktop() }
                else { DesktopService.shared.showDesktop() }
            case .setFocusDim(let on):
                if on { DesktopService.shared.dimOnNow() }
                else { DesktopService.shared.dimOff() }
            case .setMirror(let on):
                if on { MirrorService.shared.show() }
                else { MirrorService.shared.hide() }
            case .setCursorRing(let on):
                store?.config.ring.alwaysOn = on
            case .setKeystrokes(let on):
                if on, let current = store?.config.keystrokes {
                    store?.config.keystrokes = current.switchedOn
                } else {
                    store?.config.keystrokes.enabled = false
                }
            case .setCursorWrap(let on):
                store?.config.pointerTools.wrapEnabled = on
            case .setAutoHideCursor(let on):
                store?.config.pointerTools.hideEnabled = on
            case .setSpotlight(let on):
                store?.config.pointerTools.spotlightEnabled = on
            case .setTeleprompter(let on):
                if on { TeleprompterService.shared.show() }
                else { TeleprompterService.shared.hide() }
            case .setCoverBoxes(let on):
                // A scene that could not cover what it promised must say so.
                if ZoomToolsService.shared.cover.coversOn != on, let problem = ZoomToolsService.shared.cover.setCovers(on) { coverProblem = problem }
            case .setAudioOutput(let uid):
                _ = AudioRuntime.controller?.chooseDefault(uid: uid, scope: .output)
            case .setAudioInput(let uid):
                _ = AudioRuntime.controller?.chooseDefault(uid: uid, scope: .input)
            case .setAudioInputMute(let uid, let muted):
                _ = AudioRuntime.controller?.setMuted(muted, uid: uid, scope: .input)
            case .runWorkspace(let wsId):
                if !WorkspaceService.shared.isRunning,
                   let workspace = store?.config.workspaces.first(where: { $0.id.caseInsensitiveCompare(wsId) == .orderedSame }) {
                    WorkspaceService.shared.run(workspace)
                }
            }
        }
    }

    private func evaluateTriggers() {
        guard !isPaused(), let store else { return }
        let running = NSWorkspace.shared.runningApplications.compactMap(\.localizedName)
        let decision = triggerMachine.evaluate(scenes: store.config.scenes, runningApps: running, active: engine.status)
        if decision.deactivate {
            deactivate(manual: false)
        } else if let nextID = decision.activateSceneId {
            activate(nextID, by: "auto")
        }
    }

    func shutdown() {
        triggerTimer?.invalidate()
        triggerTimer = nil
        if engine.active != nil {
            let transition = engine.deactivate(live: captureLive())
            apply(transition.actions, restoringKeepAwake: true, quitting: true)
            status = engine.status
        }
    }
}
