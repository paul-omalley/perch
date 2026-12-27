import Foundation

// Reversible Scenes: named bundles of presenting tools, audio choices and an optional workspace. Turning a scene on snapshots the live state
// so turning it off puts every setting it touched back the way it was. Apps launched by a workspace are never closed on exit. Shared with Windows
// as `global/scenes` (`windows/src/Perch.Pointer.Core/Scenes.cs`), so decoding is tolerant and unknown fields survive a save.

/// A reversible bundle of presenting settings, audio devices and an optional workspace.
public struct PerchScene: Codable, Equatable, Sendable, Identifiable {
    public static let defaultIcon = "sparkles"
    public static let curatedIcons = [
        "sparkles", "video", "mic", "moon", "cup.and.saucer", "play.rectangle", "bolt", "headphones",
    ]

    public var id: String
    public var name: String
    public var icon: String

    public var keepAwake: Bool?
    public var keepAwakeMinutes: Int?
    public var hideDesktop: Bool?
    public var focusDim: Bool?
    public var mirror: Bool?
    public var cursorRing: Bool?
    public var keystrokes: Bool?
    public var cursorWrap: Bool?
    public var autoHideCursor: Bool?
    public var spotlight: Bool?
    public var teleprompter: Bool?
    public var coverBoxes: Bool?

    public var audioOutput: String?
    public var audioInput: String?
    public var audioInputMute: Bool?

    public var workspaceId: String?

    public var triggerApps: [String]
    public var autoActivate: Bool

    /// Fields added by another platform or newer version, preserved untouched on save.
    public var extras: [String: JSONValue]

    private static let knownKeys: Set<String> = [
        "id", "name", "icon", "keepAwake", "keepAwakeMinutes", "hideDesktop", "focusDim", "mirror",
        "cursorRing", "keystrokes", "cursorWrap", "autoHideCursor", "spotlight", "teleprompter", "coverBoxes",
        "audioOutput", "audioInput", "audioInputMute", "workspaceId", "triggerApps", "autoActivate",
    ]

    public var clampedKeepAwakeMinutes: Int? { keepAwakeMinutes.map { min(max($0, 1), 1440) } }
    public var safeIcon: String { Self.curatedIcons.contains(icon) ? icon : Self.defaultIcon }

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String = "New Scene",
        icon: String = PerchScene.defaultIcon,
        keepAwake: Bool? = nil,
        keepAwakeMinutes: Int? = nil,
        hideDesktop: Bool? = nil,
        focusDim: Bool? = nil,
        mirror: Bool? = nil,
        cursorRing: Bool? = nil,
        keystrokes: Bool? = nil,
        cursorWrap: Bool? = nil,
        autoHideCursor: Bool? = nil,
        spotlight: Bool? = nil,
        teleprompter: Bool? = nil,
        coverBoxes: Bool? = nil,
        audioOutput: String? = nil,
        audioInput: String? = nil,
        audioInputMute: Bool? = nil,
        workspaceId: String? = nil,
        triggerApps: [String] = [],
        autoActivate: Bool = false,
        extras: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.keepAwake = keepAwake
        self.keepAwakeMinutes = keepAwakeMinutes
        self.hideDesktop = hideDesktop
        self.focusDim = focusDim
        self.mirror = mirror
        self.cursorRing = cursorRing
        self.keystrokes = keystrokes
        self.cursorWrap = cursorWrap
        self.autoHideCursor = autoHideCursor
        self.spotlight = spotlight
        self.teleprompter = teleprompter
        self.coverBoxes = coverBoxes
        self.audioOutput = audioOutput
        self.audioInput = audioInput
        self.audioInputMute = audioInputMute
        self.workspaceId = workspaceId
        self.triggerApps = triggerApps
        self.autoActivate = autoActivate
        self.extras = extras
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        func optBool(_ key: String) -> Bool? { (try? c.decodeIfPresent(Bool.self, forKey: AnyKey(key))) ?? nil }
        func optString(_ key: String) -> String? {
            guard let raw = (try? c.decodeIfPresent(String.self, forKey: AnyKey(key))) ?? nil else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        func optMinutes(_ key: String) -> Int? {
            if let i = (try? c.decodeIfPresent(Int.self, forKey: AnyKey(key))) ?? nil { return min(max(i, 1), 1440) }
            if let d = (try? c.decodeIfPresent(Double.self, forKey: AnyKey(key))) ?? nil, d.isFinite {
                return min(max(Int(d.rounded()), 1), 1440)
            }
            return nil
        }

        let rawID = (try? c.decodeIfPresent(String.self, forKey: AnyKey("id"))) ?? nil
        id = (rawID?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0.lowercased() } ?? UUID().uuidString.lowercased()
        name = ((try? c.decodeIfPresent(String.self, forKey: AnyKey("name"))) ?? nil) ?? "New Scene"
        icon = optString("icon") ?? Self.defaultIcon

        keepAwake = optBool("keepAwake")
        keepAwakeMinutes = optMinutes("keepAwakeMinutes")
        hideDesktop = optBool("hideDesktop")
        focusDim = optBool("focusDim")
        mirror = optBool("mirror")
        cursorRing = optBool("cursorRing")
        keystrokes = optBool("keystrokes")
        cursorWrap = optBool("cursorWrap")
        autoHideCursor = optBool("autoHideCursor")
        spotlight = optBool("spotlight")
        teleprompter = optBool("teleprompter")
        coverBoxes = optBool("coverBoxes")

        audioOutput = optString("audioOutput")
        audioInput = optString("audioInput")
        audioInputMute = optBool("audioInputMute")
        workspaceId = optString("workspaceId")
        autoActivate = optBool("autoActivate") ?? false

        if let rawApps = (try? c.decodeIfPresent([String].self, forKey: AnyKey("triggerApps"))) ?? nil {
            var dedup: [String] = []
            for a in rawApps {
                let t = a.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && !dedup.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) {
                    dedup.append(t)
                }
            }
            triggerApps = dedup
        } else {
            triggerApps = []
        }

        var extra: [String: JSONValue] = [:]
        for key in c.allKeys where !Self.knownKeys.contains(key.stringValue) {
            if let v = try? c.decode(JSONValue.self, forKey: key) { extra[key.stringValue] = v }
        }
        extras = extra
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(id, forKey: AnyKey("id"))
        try c.encode(name, forKey: AnyKey("name"))
        try c.encode(icon, forKey: AnyKey("icon"))
        if let keepAwake { try c.encode(keepAwake, forKey: AnyKey("keepAwake")) }
        if let keepAwakeMinutes { try c.encode(keepAwakeMinutes, forKey: AnyKey("keepAwakeMinutes")) }
        if let hideDesktop { try c.encode(hideDesktop, forKey: AnyKey("hideDesktop")) }
        if let focusDim { try c.encode(focusDim, forKey: AnyKey("focusDim")) }
        if let mirror { try c.encode(mirror, forKey: AnyKey("mirror")) }
        if let cursorRing { try c.encode(cursorRing, forKey: AnyKey("cursorRing")) }
        if let keystrokes { try c.encode(keystrokes, forKey: AnyKey("keystrokes")) }
        if let cursorWrap { try c.encode(cursorWrap, forKey: AnyKey("cursorWrap")) }
        if let autoHideCursor { try c.encode(autoHideCursor, forKey: AnyKey("autoHideCursor")) }
        if let spotlight { try c.encode(spotlight, forKey: AnyKey("spotlight")) }
        if let teleprompter { try c.encode(teleprompter, forKey: AnyKey("teleprompter")) }
        if let coverBoxes { try c.encode(coverBoxes, forKey: AnyKey("coverBoxes")) }
        if let audioOutput { try c.encode(audioOutput, forKey: AnyKey("audioOutput")) }
        if let audioInput { try c.encode(audioInput, forKey: AnyKey("audioInput")) }
        if let audioInputMute { try c.encode(audioInputMute, forKey: AnyKey("audioInputMute")) }
        if let workspaceId { try c.encode(workspaceId, forKey: AnyKey("workspaceId")) }
        try c.encode(triggerApps, forKey: AnyKey("triggerApps"))
        try c.encode(autoActivate, forKey: AnyKey("autoActivate"))
        for (k, v) in extras { try c.encode(v, forKey: AnyKey(k)) }
    }

    public var summary: String {
        var parts: [String] = []
        func tool(_ v: Bool?, _ label: String) {
            if v == true { parts.append(label) }
            else if v == false { parts.append("\(label) off") }
        }
        if keepAwake == true {
            if let m = clampedKeepAwakeMinutes { parts.append("Keep Awake (\(KeepAwakeSettings.title(minutes: m)))") }
            else { parts.append("Keep Awake") }
        } else if keepAwake == false {
            parts.append("Keep Awake off")
        }
        tool(hideDesktop, "Hide Desktop")
        tool(focusDim, "Focus Dim")
        tool(mirror, "Mirror")
        tool(cursorRing, "Cursor ring")
        tool(keystrokes, "Keystrokes")
        tool(cursorWrap, "Cursor Wrap")
        tool(autoHideCursor, "Auto Hide Cursor")
        tool(spotlight, "Find my pointer")
        tool(teleprompter, "Teleprompter")
        tool(coverBoxes, "Cover boxes")
        if let out = audioOutput, !out.isEmpty { parts.append("Output: \(out)") }
        if let inp = audioInput, !inp.isEmpty { parts.append("Input: \(inp)") }
        if audioInputMute == true { parts.append("Mute mic") }
        else if audioInputMute == false { parts.append("Unmute mic") }
        if let ws = workspaceId, !ws.isEmpty { parts.append("Workspace") }
        if autoActivate, !triggerApps.isEmpty { parts.append("Auto (\(triggerApps.joined(separator: ", ")))") }
        return parts.isEmpty ? "Nothing configured yet" : parts.joined(separator: ", ")
    }
}

public enum SceneField: String, Codable, Equatable, Sendable, CaseIterable {
    case keepAwake, hideDesktop, focusDim, mirror, cursorRing, keystrokes, cursorWrap, autoHideCursor, spotlight, teleprompter, coverBoxes
    case audioOutput, audioInput, audioInputMute
}

public struct SceneAudioEndpoint: Equatable, Sendable {
    public var uid: String
    public var title: String
    /// Whether this microphone is muted now, so exiting can put a mic the scene muted or unmuted back.
    public var muted: Bool
    public init(uid: String, title: String, muted: Bool = false) { self.uid = uid; self.title = title; self.muted = muted }
}

/// How Keep Awake was on, so exiting a scene puts back the same session and not only "on".
public enum SceneKeepAwakeSession: Equatable, Sendable {
    case untilOff
    case until(Date)
    case whileOpen(String)
    case schedule
}

public struct SceneLiveState: Equatable, Sendable {
    public var keepAwake: Bool
    public var hideDesktop: Bool
    public var focusDim: Bool
    public var mirror: Bool
    public var cursorRing: Bool
    public var keystrokes: Bool
    public var cursorWrap: Bool
    public var autoHideCursor: Bool
    public var spotlight: Bool
    public var teleprompter: Bool
    public var coverBoxes: Bool
    public var audioOutputUid: String?
    public var audioInputUid: String?
    public var audioInputMuted: Bool
    public var outputs: [SceneAudioEndpoint]
    public var inputs: [SceneAudioEndpoint]
    public var keepAwakeSession: SceneKeepAwakeSession?

    public init(
        keepAwake: Bool = false,
        hideDesktop: Bool = false,
        focusDim: Bool = false,
        mirror: Bool = false,
        cursorRing: Bool = false,
        keystrokes: Bool = false,
        cursorWrap: Bool = false,
        autoHideCursor: Bool = false,
        spotlight: Bool = false,
        teleprompter: Bool = false,
        audioOutputUid: String? = nil,
        audioInputUid: String? = nil,
        audioInputMuted: Bool = false,
        outputs: [SceneAudioEndpoint] = [],
        inputs: [SceneAudioEndpoint] = [],
        keepAwakeSession: SceneKeepAwakeSession? = nil,
        coverBoxes: Bool = false
    ) {
        self.keepAwake = keepAwake; self.hideDesktop = hideDesktop; self.focusDim = focusDim; self.mirror = mirror
        self.cursorRing = cursorRing; self.keystrokes = keystrokes; self.cursorWrap = cursorWrap; self.autoHideCursor = autoHideCursor
        self.spotlight = spotlight; self.teleprompter = teleprompter
        self.audioOutputUid = audioOutputUid; self.audioInputUid = audioInputUid; self.audioInputMuted = audioInputMuted
        self.outputs = outputs; self.inputs = inputs
        self.keepAwakeSession = keepAwakeSession
        self.coverBoxes = coverBoxes
    }
}

public enum SceneAction: Equatable, Sendable {
    case setKeepAwake(on: Bool, minutes: Int? = nil)
    case restoreKeepAwake(SceneKeepAwakeSession)
    case setHideDesktop(Bool)
    case setFocusDim(Bool)
    case setMirror(Bool)
    case setCursorRing(Bool)
    case setKeystrokes(Bool)
    case setCursorWrap(Bool)
    case setAutoHideCursor(Bool)
    case setSpotlight(Bool)
    case setTeleprompter(Bool)
    case setCoverBoxes(Bool)
    case setAudioOutput(uid: String)
    case setAudioInput(uid: String)
    case setAudioInputMute(uid: String, muted: Bool)
    case runWorkspace(id: String)
}

public struct SceneStatus: Codable, Equatable, Sendable {
    public var active: Bool
    public var id: String?
    public var name: String?
    public var activatedBy: String?
    public init(active: Bool, id: String? = nil, name: String? = nil, activatedBy: String? = nil) {
        self.active = active; self.id = id; self.name = name; self.activatedBy = activatedBy
    }
}

public struct SceneTransition: Equatable, Sendable {
    public var actions: [SceneAction]
    public var message: String
    public var alreadyActive: Bool
    public var warnings: [String]
    public init(actions: [SceneAction], message: String, alreadyActive: Bool = false, warnings: [String] = []) {
        self.actions = actions; self.message = message; self.alreadyActive = alreadyActive; self.warnings = warnings
    }
}

/// Pure reversible scene engine. Switching directly from Scene A to Scene B preserves the original baseline from before A.
public final class SceneEngine {
    public struct ActiveSceneState: Equatable, Sendable {
        public var sceneId: String
        public var sceneName: String
        public var activatedBy: String
        public var baseline: SceneLiveState
        public var touched: Set<SceneField>
        /// Each microphone a scene set to muted or unmuted, with how it was before.
        public var mutedBefore: [String: Bool]
    }

    public private(set) var active: ActiveSceneState?

    public init() {}

    public var status: SceneStatus {
        guard let a = active else { return SceneStatus(active: false) }
        return SceneStatus(active: true, id: a.sceneId, name: a.sceneName, activatedBy: a.activatedBy)
    }

    public func activate(_ scene: PerchScene, live: SceneLiveState, by: String = "manual") -> SceneTransition {
        if let cur = active, cur.sceneId.caseInsensitiveCompare(scene.id) == .orderedSame {
            return SceneTransition(actions: [], message: "\(scene.name) is already active", alreadyActive: true)
        }

        let baseline = active?.baseline ?? live
        let prevTouched = active?.touched ?? []
        var nextTouched = prevTouched
        var actions: [SceneAction] = []
        var warnings: [String] = []
        var mutedBefore = active?.mutedBefore ?? [:]

        /// Put back every microphone an earlier scene changed, except `keep`.
        func restoreMics(except keep: String?) {
            for uid in mutedBefore.keys.sorted() where uid != keep {
                guard let mic = live.inputs.first(where: { $0.uid == uid }), let was = mutedBefore[uid] else { continue }
                mutedBefore[uid] = nil
                if Self.isMuted(mic, live: live) != was { actions.append(.setAudioInputMute(uid: uid, muted: was)) }
            }
        }

        func boolField(_ field: SceneField, _ desired: Bool?, _ currentVal: Bool, _ baseVal: Bool, _ make: (Bool) -> SceneAction) {
            if let want = desired {
                nextTouched.insert(field)
                if currentVal != want { actions.append(make(want)) }
            } else if prevTouched.contains(field), currentVal != baseVal {
                actions.append(make(baseVal))
            }
        }

        if let kaWant = scene.keepAwake {
            nextTouched.insert(.keepAwake)
            if live.keepAwake != kaWant || (kaWant && scene.clampedKeepAwakeMinutes != nil) {
                actions.append(.setKeepAwake(on: kaWant, minutes: kaWant ? scene.clampedKeepAwakeMinutes : nil))
            }
        } else if prevTouched.contains(.keepAwake), let restore = Self.restoreKeepAwake(live: live, baseline: baseline) {
            actions.append(restore)
        }

        boolField(.hideDesktop, scene.hideDesktop, live.hideDesktop, baseline.hideDesktop, { .setHideDesktop($0) })
        boolField(.focusDim, scene.focusDim, live.focusDim, baseline.focusDim, { .setFocusDim($0) })
        boolField(.mirror, scene.mirror, live.mirror, baseline.mirror, { .setMirror($0) })
        boolField(.cursorRing, scene.cursorRing, live.cursorRing, baseline.cursorRing, { .setCursorRing($0) })
        boolField(.keystrokes, scene.keystrokes, live.keystrokes, baseline.keystrokes, { .setKeystrokes($0) })
        boolField(.cursorWrap, scene.cursorWrap, live.cursorWrap, baseline.cursorWrap, { .setCursorWrap($0) })
        boolField(.autoHideCursor, scene.autoHideCursor, live.autoHideCursor, baseline.autoHideCursor, { .setAutoHideCursor($0) })
        boolField(.spotlight, scene.spotlight, live.spotlight, baseline.spotlight, { .setSpotlight($0) })
        boolField(.teleprompter, scene.teleprompter, live.teleprompter, baseline.teleprompter, { .setTeleprompter($0) })
        boolField(.coverBoxes, scene.coverBoxes, live.coverBoxes, baseline.coverBoxes, { .setCoverBoxes($0) })

        if let outQuery = scene.audioOutput, !outQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            if let resolved = Self.resolveAudio(outQuery, in: live.outputs) {
                nextTouched.insert(.audioOutput)
                if live.audioOutputUid != resolved { actions.append(.setAudioOutput(uid: resolved)) }
            } else {
                warnings.append("Audio output \"\(outQuery)\" is not connected.")
            }
        } else if prevTouched.contains(.audioOutput), let baseOut = baseline.audioOutputUid, live.audioOutputUid != baseOut {
            if live.outputs.contains(where: { $0.uid == baseOut }) { actions.append(.setAudioOutput(uid: baseOut)) }
        }

        var targetInputUid = live.audioInputUid
        if let inQuery = scene.audioInput, !inQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            if let resolved = Self.resolveAudio(inQuery, in: live.inputs) {
                targetInputUid = resolved
                nextTouched.insert(.audioInput)
                if live.audioInputUid != resolved { actions.append(.setAudioInput(uid: resolved)) }
            } else {
                warnings.append("Audio input \"\(inQuery)\" is not connected.")
            }
        } else if prevTouched.contains(.audioInput), let baseIn = baseline.audioInputUid, live.audioInputUid != baseIn {
            if live.inputs.contains(where: { $0.uid == baseIn }) {
                targetInputUid = baseIn
                actions.append(.setAudioInput(uid: baseIn))
            }
        }

        if let muteWant = scene.audioInputMute {
            if let uid = targetInputUid, !uid.isEmpty {
                restoreMics(except: uid)
                if mutedBefore[uid] == nil, let mic = live.inputs.first(where: { $0.uid == uid }) {
                    mutedBefore[uid] = Self.isMuted(mic, live: live)
                }
                nextTouched.insert(.audioInputMute)
                let switchingMic = uid != live.audioInputUid
                if switchingMic || live.audioInputMuted != muteWant {
                    actions.append(.setAudioInputMute(uid: uid, muted: muteWant))
                }
            } else {
                warnings.append("No active microphone to mute or unmute.")
            }
        } else if prevTouched.contains(.audioInputMute) {
            restoreMics(except: nil)
        }

        if let ws = scene.workspaceId, !ws.trimmingCharacters(in: .whitespaces).isEmpty {
            actions.append(.runWorkspace(id: ws))
        }

        active = ActiveSceneState(sceneId: scene.id, sceneName: scene.name, activatedBy: by, baseline: baseline, touched: nextTouched,
                                  mutedBefore: mutedBefore)
        let msg = warnings.isEmpty ? "Scene \(scene.name) on" : "Scene \(scene.name) on (\(warnings[0]))"
        return SceneTransition(actions: actions, message: msg, warnings: warnings)
    }

    public func deactivate(live: SceneLiveState) -> SceneTransition {
        guard let cur = active else {
            return SceneTransition(actions: [], message: "No scene is active")
        }
        var actions: [SceneAction] = []
        let b = cur.baseline

        func restoreBool(_ field: SceneField, _ currentVal: Bool, _ baseVal: Bool, _ make: (Bool) -> SceneAction) {
            if cur.touched.contains(field), currentVal != baseVal { actions.append(make(baseVal)) }
        }

        if cur.touched.contains(.keepAwake), let restore = Self.restoreKeepAwake(live: live, baseline: b) { actions.append(restore) }
        restoreBool(.hideDesktop, live.hideDesktop, b.hideDesktop, { .setHideDesktop($0) })
        restoreBool(.focusDim, live.focusDim, b.focusDim, { .setFocusDim($0) })
        restoreBool(.mirror, live.mirror, b.mirror, { .setMirror($0) })
        restoreBool(.cursorRing, live.cursorRing, b.cursorRing, { .setCursorRing($0) })
        restoreBool(.keystrokes, live.keystrokes, b.keystrokes, { .setKeystrokes($0) })
        restoreBool(.cursorWrap, live.cursorWrap, b.cursorWrap, { .setCursorWrap($0) })
        restoreBool(.autoHideCursor, live.autoHideCursor, b.autoHideCursor, { .setAutoHideCursor($0) })
        restoreBool(.spotlight, live.spotlight, b.spotlight, { .setSpotlight($0) })
        restoreBool(.teleprompter, live.teleprompter, b.teleprompter, { .setTeleprompter($0) })
        restoreBool(.coverBoxes, live.coverBoxes, b.coverBoxes, { .setCoverBoxes($0) })

        if cur.touched.contains(.audioOutput), let baseOut = b.audioOutputUid, live.audioOutputUid != baseOut {
            if live.outputs.contains(where: { $0.uid == baseOut }) { actions.append(.setAudioOutput(uid: baseOut)) }
        }
        if cur.touched.contains(.audioInput), let baseIn = b.audioInputUid, live.audioInputUid != baseIn {
            if live.inputs.contains(where: { $0.uid == baseIn }) { actions.append(.setAudioInput(uid: baseIn)) }
        }
        if cur.touched.contains(.audioInputMute), let baseIn = b.audioInputUid, !baseIn.isEmpty {
            let muteTarget = cur.touched.contains(.audioInput) ? baseIn : (live.audioInputUid ?? baseIn)
            // The default mic may have been changed by hand since, so a mic a scene set goes back to its own earlier state.
            let wanted = cur.mutedBefore[muteTarget] ?? b.audioInputMuted
            if let mic = live.inputs.first(where: { $0.uid == muteTarget }),
               // A mic picked by hand that no scene set is left alone, and so is one muted by hand since.
               cur.mutedBefore[muteTarget] != nil || (muteTarget == baseIn && (b.audioInputMuted || !Self.isMuted(mic, live: live))) {
                if live.audioInputMuted != wanted || muteTarget != live.audioInputUid {
                    actions.append(.setAudioInputMute(uid: muteTarget, muted: wanted))
                }
            }
        }

        // A mic the scene switched to keeps its own earlier state, even though it is no longer the default.
        for uid in cur.mutedBefore.keys.sorted() {
            guard let mic = live.inputs.first(where: { $0.uid == uid }), let was = cur.mutedBefore[uid], Self.isMuted(mic, live: live) != was else { continue }
            let alreadyRestored = actions.contains {
                if case .setAudioInputMute(let done, _) = $0 { return done == uid }
                return false
            }
            if !alreadyRestored { actions.append(.setAudioInputMute(uid: uid, muted: was)) }
        }

        active = nil
        let n = actions.count
        let message: String
        if n == 0 { message = "Exited \(cur.sceneName)" }
        else if n == 1 { message = "Exited \(cur.sceneName) and restored 1 setting" }
        else { message = "Exited \(cur.sceneName) and restored \(n) settings" }
        return SceneTransition(actions: actions, message: message)
    }

    private static func isMuted(_ mic: SceneAudioEndpoint, live: SceneLiveState) -> Bool {
        mic.uid == live.audioInputUid ? live.audioInputMuted : mic.muted
    }

    /// What puts Keep Awake back as it was, or nil when it already is.
    private static func restoreKeepAwake(live: SceneLiveState, baseline: SceneLiveState) -> SceneAction? {
        guard baseline.keepAwake else { return live.keepAwake ? .setKeepAwake(on: false) : nil }
        if let session = baseline.keepAwakeSession {
            return live.keepAwake && sameSession(live.keepAwakeSession, session) ? nil : .restoreKeepAwake(session)
        }
        return live.keepAwake ? nil : .setKeepAwake(on: true)
    }

    /// A restart of the running session (a settings change) rounds its end time, so allow a few seconds.
    private static func sameSession(_ a: SceneKeepAwakeSession?, _ b: SceneKeepAwakeSession) -> Bool {
        if case .until(let x)? = a, case .until(let y) = b { return abs(x.timeIntervalSince(y)) < 5 }
        return a == b
    }

    public static func resolveAudio(_ query: String, in endpoints: [SceneAudioEndpoint]) -> String? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !endpoints.isEmpty else { return nil }
        if let byUID = endpoints.first(where: { $0.uid == q }) { return byUID.uid }
        let exact = endpoints.filter { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(q) == .orderedSame }
        if exact.count == 1 { return exact[0].uid }
        let sub = endpoints.filter { $0.title.range(of: q, options: .caseInsensitive) != nil }
        return sub.count == 1 ? sub[0].uid : nil
    }
}

public enum SceneNames {
    public static func find(_ query: String, in scenes: [PerchScene]) -> Result<PerchScene, AutomationError> {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return .failure(AutomationError("Give a scene id or name.", kind: .validation)) }
        guard !scenes.isEmpty else { return .failure(AutomationError("There are no scenes saved yet.", kind: .notFound)) }
        if let byID = scenes.first(where: { $0.id.caseInsensitiveCompare(q) == .orderedSame }) { return .success(byID) }
        let exact = scenes.filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(q) == .orderedSame }
        if exact.count == 1 { return .success(exact[0]) }
        if exact.count > 1 { return .failure(AutomationError("More than one scene is named \"\(q)\". Use its id instead.", kind: .invalid)) }
        let partial = scenes.filter { $0.name.range(of: q, options: .caseInsensitive) != nil }
        if partial.count == 1 { return .success(partial[0]) }
        if partial.count > 1 { return .failure(AutomationError("\"\(q)\" matches \(partial.count) scenes. Be more specific or use an id.", kind: .invalid)) }
        return .failure(AutomationError("There is no scene named \"\(q)\".", kind: .notFound))
    }

    public static func unique(_ desired: String, existing: [PerchScene]) -> String {
        let base = desired.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = base.isEmpty ? "New Scene" : base
        if !existing.contains(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(root) == .orderedSame }) {
            return root
        }
        for i in 2..<1000 {
            let candidate = "\(root) \(i)"
            if !existing.contains(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(candidate) == .orderedSame }) {
                return candidate
            }
        }
        return "\(root) \(String(UUID().uuidString.prefix(4)).lowercased())"
    }
}

public enum ScenePresets {
    public static func all(existing: [PerchScene]) -> [PerchScene] {
        [liveDemo(existing: existing), recording(existing: existing), focus(existing: existing)]
    }

    public static func liveDemo(existing: [PerchScene]) -> PerchScene {
        PerchScene(
            name: SceneNames.unique("Live Demo", existing: existing),
            icon: "play.rectangle",
            keepAwake: true, keepAwakeMinutes: 120,
            hideDesktop: true, cursorRing: true, keystrokes: true, autoHideCursor: false
        )
    }

    public static func recording(existing: [PerchScene]) -> PerchScene {
        PerchScene(
            name: SceneNames.unique("Recording", existing: existing),
            icon: "video",
            keepAwake: true, keepAwakeMinutes: 120,
            hideDesktop: true, mirror: true, teleprompter: true, audioInputMute: false
        )
    }

    public static func focus(existing: [PerchScene]) -> PerchScene {
        PerchScene(
            name: SceneNames.unique("Focus", existing: existing),
            icon: "moon",
            keepAwake: true, keepAwakeMinutes: 90,
            focusDim: true, autoHideCursor: true
        )
    }
}

/// Opt-in app-triggered scene state machine. Never overrides a manually active scene; suppresses re-activation after manual exit
/// while matching trigger apps remain running.
public final class SceneTriggerMachine {
    public struct Decision: Equatable, Sendable {
        public var activateSceneId: String?
        public var deactivate: Bool
        public init(activateSceneId: String? = nil, deactivate: Bool = false) {
            self.activateSceneId = activateSceneId; self.deactivate = deactivate
        }
    }

    private var suppressedSceneIds: Set<String> = []

    public init() {}

    public func suppressManualExit(sceneId: String?, activatedBy: String?) {
        // However it was turned on: `evaluate` forgets this as soon as the scene's trigger apps are not running.
        if let id = sceneId, !id.isEmpty {
            suppressedSceneIds.insert(id.lowercased())
        }
    }

    public func evaluate(scenes: [PerchScene], runningApps: [String], active: SceneStatus) -> Decision {
        var matching: [PerchScene] = []
        for s in scenes {
            if s.autoActivate, !s.triggerApps.isEmpty, Self.matchesAny(triggerApps: s.triggerApps, runningApps: runningApps) {
                matching.append(s)
            } else {
                suppressedSceneIds.remove(s.id.lowercased())
            }
        }

        if active.active {
            if active.activatedBy == "manual" { return Decision() }
            if active.activatedBy == "auto" {
                let id = (active.id ?? "").lowercased()
                let stillMatched = matching.contains { $0.id.lowercased() == id }
                return stillMatched ? Decision() : Decision(deactivate: true)
            }
            return Decision()
        }

        if let next = matching.first(where: { !suppressedSceneIds.contains($0.id.lowercased()) }) {
            return Decision(activateSceneId: next.id)
        }
        return Decision()
    }

    public static func matchesAny(triggerApps: [String], runningApps: [String]) -> Bool {
        for raw in triggerApps {
            let trigger = normalise(raw)
            guard !trigger.isEmpty else { continue }
            for app in runningApps {
                let candidate = normalise(app)
                guard !candidate.isEmpty else { continue }
                if candidate.caseInsensitiveCompare(trigger) == .orderedSame ||
                    candidate.range(of: trigger, options: .caseInsensitive) != nil {
                    return true
                }
            }
        }
        return false
    }

    private static func normalise(_ name: String) -> String {
        var t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasSuffix(".exe") { t = String(t.dropLast(4)) }
        if t.lowercased().hasSuffix(".app") { t = String(t.dropLast(4)) }
        return t
    }
}
