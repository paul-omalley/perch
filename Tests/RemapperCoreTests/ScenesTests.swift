import Foundation
import Testing
@testable import RemapperCore

@Suite("Reversible scenes")
struct ScenesTests {
    private let outputs = [
        SceneAudioEndpoint(uid: "out-spk", title: "Studio Speakers"),
        SceneAudioEndpoint(uid: "out-hp", title: "Sony Headphones"),
    ]
    private let inputs = [
        SceneAudioEndpoint(uid: "in-built", title: "Built-in Mic"),
        SceneAudioEndpoint(uid: "in-xlr", title: "Wave XLR"),
    ]

    private func baseline(
        keepAwake: Bool = false,
        hideDesktop: Bool = false,
        focusDim: Bool = false,
        mirror: Bool = false,
        ring: Bool = false,
        keystrokes: Bool = false,
        wrap: Bool = false,
        autoHide: Bool = false,
        spotlight: Bool = false,
        teleprompter: Bool = false,
        outUid: String? = "out-spk",
        inUid: String? = "in-built",
        muted: Bool = false
    ) -> SceneLiveState {
        SceneLiveState(
            keepAwake: keepAwake, hideDesktop: hideDesktop, focusDim: focusDim, mirror: mirror,
            cursorRing: ring, keystrokes: keystrokes, cursorWrap: wrap, autoHideCursor: autoHide,
            spotlight: spotlight, teleprompter: teleprompter,
            audioOutputUid: outUid, audioInputUid: inUid, audioInputMuted: muted,
            outputs: outputs, inputs: inputs
        )
    }

    @Test func tolerantJsonPreservesUnknownFieldsAndFiltersBadTypes() throws {
        let json = """
        {
          "id": "SCENE-1",
          "name": "Stage",
          "icon": "video",
          "keepAwake": true,
          "keepAwakeMinutes": 9999,
          "hideDesktop": "not-a-bool",
          "audioOutput": "  Studio Speakers  ",
          "triggerApps": ["Zoom", "zoom", "  ", "OBS"],
          "autoActivate": true,
          "futureFlag": {"nested": 42}
        }
        """
        let scene = try JSONDecoder().decode(PerchScene.self, from: Data(json.utf8))
        #expect(scene.id == "scene-1")
        #expect(scene.name == "Stage")
        #expect(scene.safeIcon == "video")
        #expect(scene.keepAwake == true)
        #expect(scene.keepAwakeMinutes == 1440)
        #expect(scene.hideDesktop == nil)
        #expect(scene.audioOutput == "Studio Speakers")
        #expect(scene.triggerApps == ["Zoom", "OBS"])
        #expect(scene.autoActivate == true)
        #expect(scene.extras["futureFlag"] == .object(["nested": .number(42)]))

        let roundTrip = try JSONDecoder().decode(PerchScene.self, from: JSONEncoder().encode(scene))
        #expect(roundTrip == scene)
    }

    @Test func engineActivatesOnlyChangedFieldsAndRestoresOnDeactivate() {
        let engine = SceneEngine()
        let scene = PerchScene(
            id: "demo", name: "Live Demo",
            keepAwake: true, keepAwakeMinutes: 60,
            hideDesktop: true, cursorRing: false,
            audioOutput: "headphones", audioInput: "xlr", audioInputMute: true
        )

        let start = engine.activate(scene, live: baseline())
        #expect(!start.alreadyActive)
        #expect(engine.status == SceneStatus(active: true, id: "demo", name: "Live Demo", activatedBy: "manual"))
        #expect(start.actions.contains(.setKeepAwake(on: true, minutes: 60)))
        #expect(start.actions.contains(.setHideDesktop(true)))
        #expect(!start.actions.contains(.setCursorRing(false)))
        #expect(start.actions.contains(.setAudioOutput(uid: "out-hp")))
        #expect(start.actions.contains(.setAudioInput(uid: "in-xlr")))
        #expect(start.actions.contains(.setAudioInputMute(uid: "in-xlr", muted: true)))

        let repeatAct = engine.activate(scene, live: baseline(keepAwake: true, hideDesktop: true, outUid: "out-hp", inUid: "in-xlr", muted: true))
        #expect(repeatAct.alreadyActive && repeatAct.actions.isEmpty)

        let exit = engine.deactivate(live: baseline(keepAwake: true, hideDesktop: true, outUid: "out-hp", inUid: "in-xlr", muted: true))
        #expect(!engine.status.active)
        #expect(exit.actions.contains(.setKeepAwake(on: false)))
        #expect(exit.actions.contains(.setHideDesktop(false)))
        #expect(exit.actions.contains(.setAudioOutput(uid: "out-spk")))
        #expect(exit.actions.contains(.setAudioInput(uid: "in-built")))
        #expect(exit.actions.contains(.setAudioInputMute(uid: "in-built", muted: false)))
    }

    @Test func switchingSceneAToSceneBKeepsOriginalBaseline() {
        let engine = SceneEngine()
        let a = PerchScene(id: "a", name: "A", hideDesktop: true, cursorRing: true)
        let b = PerchScene(id: "b", name: "B", hideDesktop: true, focusDim: true)

        _ = engine.activate(a, live: baseline())
        let toB = engine.activate(b, live: baseline(hideDesktop: true, ring: true))
        #expect(toB.actions.contains(.setCursorRing(false)))
        #expect(toB.actions.contains(.setFocusDim(true)))
        #expect(!toB.actions.contains(.setHideDesktop(true)))

        let exitB = engine.deactivate(live: baseline(hideDesktop: true, focusDim: true))
        #expect(exitB.actions.contains(.setHideDesktop(false)))
        #expect(exitB.actions.contains(.setFocusDim(false)))
        #expect(!exitB.actions.contains(.setCursorRing(false)))
    }

    @Test func exitPutsBackTheMicrophoneTheSceneSwitchedTo() {
        let engine = SceneEngine()
        let mics = [SceneAudioEndpoint(uid: "in-built", title: "Built-in Mic"), SceneAudioEndpoint(uid: "in-xlr", title: "Wave XLR", muted: true)]
        var live = SceneLiveState(audioInputUid: "in-built", inputs: mics)
        let scene = PerchScene(id: "talk", name: "Talk", audioInput: "xlr", audioInputMute: false)
        #expect(engine.activate(scene, live: live).actions.contains(.setAudioInputMute(uid: "in-xlr", muted: false)))

        live.audioInputUid = "in-xlr"
        live.inputs[1].muted = false
        live.audioInputMuted = false
        let exit = engine.deactivate(live: live)
        #expect(exit.actions.contains(.setAudioInput(uid: "in-built")))
        #expect(exit.actions.contains(.setAudioInputMute(uid: "in-xlr", muted: true)))
    }

    @Test func switchingToASceneWithAnotherMicrophonePutsTheFirstOneBack() {
        let engine = SceneEngine()
        let mics = [SceneAudioEndpoint(uid: "in-built", title: "Built-in Mic"), SceneAudioEndpoint(uid: "in-xlr", title: "Wave XLR", muted: true)]
        var live = SceneLiveState(audioInputUid: "in-built", inputs: mics)
        _ = engine.activate(PerchScene(id: "a", name: "A", audioInput: "xlr", audioInputMute: false), live: live)

        live.audioInputUid = "in-xlr"
        live.inputs[1].muted = false
        let toB = engine.activate(PerchScene(id: "b", name: "B", audioInput: "built-in", audioInputMute: true), live: live)
        #expect(toB.actions.contains(.setAudioInputMute(uid: "in-xlr", muted: true)))
        #expect(toB.actions.contains(.setAudioInputMute(uid: "in-built", muted: true)))
    }

    @Test func exitDoesNotUnmuteAMicrophoneTheSceneNeverChanged() {
        let engine = SceneEngine()
        var live = SceneLiveState(audioInputUid: "in-built",
                                  inputs: [SceneAudioEndpoint(uid: "in-built", title: "Built-in Mic"), SceneAudioEndpoint(uid: "in-xlr", title: "Wave XLR")])
        _ = engine.activate(PerchScene(id: "talk", name: "Talk", audioInput: "xlr", audioInputMute: true), live: live)

        live.audioInputUid = "in-xlr"
        live.audioInputMuted = true
        live.inputs[0].muted = true      // muted by hand while the scene was on
        live.inputs[1].muted = true
        #expect(!engine.deactivate(live: live).actions.contains(.setAudioInputMute(uid: "in-built", muted: false)))
    }

    @Test func exitLeavesAMicMutedByHandMutedWhenTheDefaultWasChangedBetweenScenes() {
        let engine = SceneEngine()
        var live = SceneLiveState(audioInputUid: "in-built",
                                  inputs: [SceneAudioEndpoint(uid: "in-built", title: "Built-in Mic"), SceneAudioEndpoint(uid: "in-xlr", title: "Wave XLR")])
        _ = engine.activate(PerchScene(id: "a", name: "A", audioInputMute: true), live: live)

        live.audioInputUid = "in-xlr"     // the default is changed by hand, to a mic already muted by hand
        live.audioInputMuted = true
        live.inputs[1].muted = true
        live.inputs[0].muted = true
        _ = engine.activate(PerchScene(id: "b", name: "B", audioInputMute: true), live: live)
        live.inputs[0].muted = false      // switching scenes put the first mic back

        #expect(!engine.deactivate(live: live).actions.contains(.setAudioInputMute(uid: "in-xlr", muted: false)))
    }

    @Test func exitLeavesAMicNoSceneSetAloneWhenItWasPickedByHand() {
        let engine = SceneEngine()
        var live = SceneLiveState(audioInputUid: "in-built", audioInputMuted: true,
                                  inputs: [SceneAudioEndpoint(uid: "in-built", title: "Built-in Mic", muted: true), SceneAudioEndpoint(uid: "in-xlr", title: "Wave XLR")])
        _ = engine.activate(PerchScene(id: "a", name: "A", audioInputMute: false), live: live)

        live.audioInputUid = "in-xlr"     // picked by hand, and not muted
        live.audioInputMuted = false
        live.inputs[0].muted = false
        #expect(!engine.deactivate(live: live).actions.contains(.setAudioInputMute(uid: "in-xlr", muted: true)))
    }

    @Test func exitRestoresTheKeepAwakeSessionNotJustOn() {
        let engine = SceneEngine()
        let scene = PerchScene(id: "demo", name: "Demo", keepAwake: true, keepAwakeMinutes: 120)
        _ = engine.activate(scene, live: SceneLiveState(keepAwake: true, keepAwakeSession: .untilOff))
        let timed = SceneLiveState(keepAwake: true, keepAwakeSession: .until(Date(timeIntervalSince1970: 7200)))
        #expect(engine.deactivate(live: timed).actions == [.restoreKeepAwake(.untilOff)])

        // A session the scene never replaced is left alone.
        _ = engine.activate(PerchScene(id: "on", name: "On", keepAwake: true), live: SceneLiveState(keepAwake: true, keepAwakeSession: .untilOff))
        #expect(engine.deactivate(live: SceneLiveState(keepAwake: true, keepAwakeSession: .untilOff)).actions.isEmpty)
    }

    @Test func exitingASceneTurnedOnByHandStaysExitedWhileItsAppRuns() {
        let machine = SceneTriggerMachine()
        let scenes = [PerchScene(id: "call", name: "Call", triggerApps: ["Zoom"], autoActivate: true)]
        machine.suppressManualExit(sceneId: "call", activatedBy: "manual")
        #expect(machine.evaluate(scenes: scenes, runningApps: ["Zoom"], active: SceneStatus(active: false)).activateSceneId == nil)
        _ = machine.evaluate(scenes: scenes, runningApps: [], active: SceneStatus(active: false))
        #expect(machine.evaluate(scenes: scenes, runningApps: ["Zoom"], active: SceneStatus(active: false)).activateSceneId == "call")
    }

    @Test func audioResolutionAndTriggerMachineWork() {
        #expect(SceneEngine.resolveAudio("out-hp", in: outputs) == "out-hp")
        #expect(SceneEngine.resolveAudio("studio speakers", in: outputs) == "out-spk")
        #expect(SceneEngine.resolveAudio("xlr", in: inputs) == "in-xlr")
        #expect(SceneEngine.resolveAudio("missing", in: outputs) == nil)

        let machine = SceneTriggerMachine()
        let scenes = [PerchScene(id: "call", name: "Call", triggerApps: ["Zoom.exe"], autoActivate: true)]
        #expect(machine.evaluate(scenes: scenes, runningApps: ["zoom"], active: SceneStatus(active: false)).activateSceneId == "call")
        #expect(machine.evaluate(scenes: scenes, runningApps: ["Zoom"], active: SceneStatus(active: true, id: "other", name: "Other", activatedBy: "manual")) == .init())

        machine.suppressManualExit(sceneId: "call", activatedBy: "auto")
        #expect(machine.evaluate(scenes: scenes, runningApps: ["Zoom"], active: SceneStatus(active: false)).activateSceneId == nil)
        #expect(machine.evaluate(scenes: scenes, runningApps: [], active: SceneStatus(active: false)).activateSceneId == nil)
        #expect(machine.evaluate(scenes: scenes, runningApps: ["Zoom.app"], active: SceneStatus(active: false)).activateSceneId == "call")
        #expect(machine.evaluate(scenes: scenes, runningApps: [], active: SceneStatus(active: true, id: "call", name: "Call", activatedBy: "auto")).deactivate)
    }

    @Test func namesPresetsHomeSearchUndoAndAutomationWork() {
        var list: [PerchScene] = []
        let live = ScenePresets.liveDemo(existing: list)
        list.append(live)
        list.append(ScenePresets.recording(existing: list))
        list.append(ScenePresets.focus(existing: list))
        #expect(SceneNames.unique("Live Demo", existing: list) == "Live Demo 2")
        if case .success(let found) = SceneNames.find("live demo", in: list) { #expect(found.id == live.id) }
        else { Issue.record("Expected to find Live Demo") }

        let tile = HomeCatalog.sceneAction(live)
        #expect(tile.id == "scene:\(live.id)")
        let state = AutomationState(
            version: "2.16.0", platform: "mac", paused: false,
            features: .init(keepAwake: .init(on: false), focusDim: .init(on: false), hideDesktop: .init(on: false),
                            mirror: .init(on: false), keystrokes: .init(on: false), cursorRing: .init(on: false)),
            scene: SceneStatus(active: true, id: live.id, name: live.name, activatedBy: "manual"),
            settings: [:]
        )
        let status = HomeCatalog.state(of: tile, in: state, formatTime: { _ in "" })
        #expect(status.on && status.line == "Active")

        let search = SearchCatalog.sceneEntries([live])
        #expect(search.count == 2)
        #expect(search[0].destination == .command("scene.toggle", args: ["id": live.id]))
        #expect(search[1].anchor == "scene:\(live.id)")

        var config = AppConfig(bindings: [])
        config.scenes = list
        let undo = ConfigEdits.deleteScene(live.id, in: &config)
        #expect(undo != nil && config.scenes.count == 2)
        undo?.restore(into: &config)
        #expect(config.scenes.count == 3)

        let parsed = Automation.fromArguments(["scene", "toggle", "Live", "Demo"])
        #expect(parsed?.command == "scene.toggle" && parsed?.string("name") == "Live Demo")
        #expect(parsed.flatMap { Automation.problem(with: $0) } == nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "scene.on")) != nil)
        #expect(Automation.problem(with: AutomationInvocation(command: "scene.off")) == nil)
    }
}
