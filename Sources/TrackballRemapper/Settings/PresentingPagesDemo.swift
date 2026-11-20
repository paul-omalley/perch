import AppKit
import RemapperCore
import SwiftUI

/// Made-up state for the presenting pages (Keep Awake, Hide Desktop and Focus Dim, Mirror, Pointer tools, Always On Top, Zoom and Draw, Keystrokes,
/// Workspaces and its sheets, Audio), for the pictures (`--material-snapshot-shell`) and the accessibility check only. Everything is plain values in memory:
/// no camera, no screen overlay, no sound, no pinned window, no workspace run and no audio device is touched, and a page's buttons write a line in
/// `PresentingPictures.recorded` instead of running. Nothing in the app calls any of this.
@MainActor
enum PresentingPagesDemo {
    enum Scene: String, CaseIterable {
        case awake, awakeOff = "awake-off"
        case desktop
        case mirror, mirrorNoCamera = "mirror-nocamera"
        case pointerTools = "pointer-tools"
        case pin, pinPermission = "pin-permission"
        case zoom, zoomPermission = "zoom-permission"
        case keystrokes
        case workspaces, workspacesOrder = "workspaces-order", workspacesRunning = "workspaces-running", workspacesEmpty = "workspaces-empty", workspacesPermission = "workspaces-permission"
        case workspaceCapture = "workspace-capture", workspaceAdd = "workspace-add", workspaceRedesign = "workspace-redesign", workspaceAddApp = "workspace-addapp"
        case audio, audioEmpty = "audio-empty", audioUnavailable = "audio-unavailable"
        case hyper, hyperFailed = "hyper-failed", hyperOff = "hyper-off"
        case hyperCapsLock = "hyper-capslock", hyperCapsLockStale = "hyper-capslock-stale", hyperShortcut = "hyper-shortcut"

        /// The page this scene opens (nil for a sheet drawn on its own).
        var page: PresentingPage? {
            switch self {
            case .awake, .awakeOff: return .keepAwake
            case .desktop: return .desktop
            case .mirror, .mirrorNoCamera: return .mirror
            case .pointerTools: return .pointerTools
            case .pin, .pinPermission: return .alwaysOnTop
            case .zoom, .zoomPermission: return .zoomDraw
            case .workspaces, .workspacesOrder, .workspacesRunning, .workspacesEmpty, .workspacesPermission: return .workspaces
            case .audio, .audioEmpty, .audioUnavailable: return .audio
            case .hyper, .hyperFailed, .hyperOff, .hyperCapsLock, .hyperCapsLockStale, .hyperShortcut: return .keyboard
            case .keystrokes, .workspaceCapture, .workspaceAdd, .workspaceRedesign, .workspaceAddApp: return nil
            }
        }
        var isSheet: Bool { self == .workspaceCapture || self == .workspaceAdd || self == .workspaceRedesign || self == .workspaceAddApp }
    }

    /// Fills the store and `PresentingPictures` for one scene. The page is opened by the caller (`MaterialSnapshot.shellFixture`).
    static func apply(_ scene: Scene, to store: SettingsStore) {
        PresentingPictures.reset()
        PresentingPictures.active = true
        PresentingPictures.screenRecording = true
        PresentingPictures.accessibility = true
        PresentingPictures.sampleWindows = true
        switch scene {
        case .awake:
            PresentingPictures.keepAwake = .init(isOn: true, status: "until 15:30, 42 min left")
            PresentingPictures.openApps = ["Keynote", "Slack", "Zoom"]
            store.config.keepAwake.schedules = [KeepAwakeSchedules.parse("Monday to Friday from 09:00 to 17:00"), KeepAwakeSchedules.parse("weekends 10:00 to 12:00")].compactMap { $0 }
            if store.config.keepAwake.schedules.count > 1 { store.config.keepAwake.schedules[1].enabled = false }
            store.config.keepAwake.stopOnLowBattery = true
        case .awakeOff:
            PresentingPictures.keepAwake = .init(isOn: false, status: "")
            PresentingPictures.openApps = []
        case .desktop:
            PresentingPictures.desktop = .init(hidden: true, dim: true)
            store.config.desktop.dimStyle = .dimAndBlur
        case .mirror:
            PresentingPictures.mirror = .init(isOn: true, message: nil, cameras: [("a", "FaceTime HD Camera"), ("b", "Studio Display Camera")],
                                              formats: [.init(width: 1280, height: 720, maxFrameRate: 30), .init(width: 1920, height: 1080, maxFrameRate: 60), .init(width: 3840, height: 2160, maxFrameRate: 30)],
                                              live: "1920 x 1080 at 30 fps")
            store.config.mirror.cameraID = "b"
            store.config.mirror.borderWidth = 4
            store.config.mirror.fadesOnHover = true
        case .mirrorNoCamera:
            PresentingPictures.mirror = .init(isOn: false, message: "The camera could not start: another app is using it. Close that app, then show the Mirror again.", cameras: [], formats: [], live: nil)
        case .pointerTools:
            PresentingPictures.screenRecording = false
            store.config.pointerTools.wrapEnabled = true
            store.config.pointerTools.hideEnabled = true
            store.config.pointerTools.spotlightEnabled = true
            store.config.pointerTools.jumpEnabled = true
            store.config.pointerTools.jumpPreviews = true
        case .pin:
            PresentingPictures.pins = [.init(id: 1, name: "Keynote: Quarterly review"), .init(id: 2, name: "Safari")]
            store.config.windowTools.pinBorder = true
        case .pinPermission:
            PresentingPictures.screenRecording = false
            PresentingPictures.pins = []
            PresentingPictures.pinMessage = "There is no other window to pin. Bring the window you want to the front first."
        case .zoom:
            store.config.zoomTools.breakSound = true
        case .zoomPermission:
            PresentingPictures.screenRecording = false
        case .keystrokes:
            store.config.keystrokes = store.config.keystrokes.switchedOn
            store.config.keystrokes.showKeys = true
            store.config.keystrokes.soundEnabled = true
            PresentingPictures.soundPacks = ["Cherry MX Blue", "Holy Panda", "Topre"]
            store.config.keystrokes.soundPack = "Holy Panda"
        case .workspaces, .workspacesOrder, .workspacesRunning, .workspacesPermission, .workspaceCapture, .workspaceAdd, .workspaceRedesign, .workspaceAddApp:
            store.config.workspaces = workspaces
            if scene == .workspacesOrder { PresentingPictures.orderOpen = true }
            if scene == .workspacesRunning { PresentingPictures.workspace = .init(runningID: "demo-2", progress: "Running Coding: placing Terminal (2 of 2)", result: nil) }
            if scene == .workspacesPermission { PresentingPictures.accessibility = false }
        case .workspacesEmpty:
            store.config.workspaces = []
        case .audio:
            PresentingPictures.audioAvailable = true
            PresentingPictures.audioRows = audioRows
            store.config.audio.enabled = true
            store.config.audio.keepMuted = true
        case .audioEmpty:
            PresentingPictures.audioAvailable = true
            PresentingPictures.audioRows = []
        case .audioUnavailable:
            PresentingPictures.audioAvailable = false
            PresentingPictures.audioRows = []
        case .hyper:
            store.config.hyperKey = HyperKeySettings(enabled: true, source: .capsLock, tapAction: .escape)
            PresentingPictures.hyperStatus = .active(keyboards: 3)
            PresentingPictures.karabiner = true
        case .hyperFailed:
            store.config.hyperKey = HyperKeySettings(enabled: true, source: .key(usage: 0x3A), tapAction: .nothing)
            store.config.bindings.append(ButtonBinding(Trigger(.key, 122), ActionSpec(.none)))
            PresentingPictures.hyperStatus = .failed("a keyboard did not take the change")
            PresentingPictures.karabiner = false
            PresentingPictures.accessibility = false
        case .hyperCapsLock:
            store.config.hyperKey = HyperKeySettings(enabled: true, source: .capsLock, tapAction: .capsLock)
            PresentingPictures.hyperStatus = .active(keyboards: 2)
            PresentingPictures.karabiner = false
        case .hyperCapsLockStale:
            // Caps Lock was chosen for the tap, and then another key was made Hyper: the tap does nothing, and the page says so.
            store.config.hyperKey = HyperKeySettings(enabled: true, source: .rightShift, tapAction: .capsLock)
            PresentingPictures.hyperStatus = .active(keyboards: 2)
            PresentingPictures.karabiner = false
        case .hyperShortcut:
            store.config.hyperKey = HyperKeySettings(enabled: true, source: .capsLock, tapAction: .shortcut, tapKeyCode: 15, tapModifiers: ["control", "option", "shift", "command"])
            PresentingPictures.hyperStatus = .active(keyboards: 2)
            PresentingPictures.karabiner = false
        case .hyperOff:
            PresentingPictures.hyperStatus = .off
            PresentingPictures.karabiner = false
        }
    }

    // MARK: Workspaces

    static let displayRef = WorkspaceDisplayRef(index: 0, name: "Studio Display")
    private static let display = DisplayInfo(name: "Studio Display", index: 0, frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), isMain: true)

    private static func item(_ name: String, _ bundle: String, _ preset: WorkspacePreset?, title: String? = nil, minimised: Bool = false, openIfClosed: Bool = true) -> WorkspaceItem {
        var item = WorkspaceEdit.item(appName: name, bundleID: bundle, display: display, preset: preset)
        item.titleContains = title
        item.minimised = minimised
        item.launchIfClosed = openIfClosed
        return item
    }

    /// Three workspaces: a talk (four apps, one only opened, one with a title rule, one minimised), a coding layout, and a call with an app from another platform.
    static var workspaces: [Workspace] {
        var talk = Workspace(id: "demo-1", name: "Conference talk")
        talk.items = [item("Keynote", "com.apple.iWork.Keynote", .wholeDisplay), item("Zoom", "us.zoom.xos", .rightHalf, minimised: true), item("Safari", "com.apple.Safari", nil),
                      item("Notes", "com.apple.Notes", .firstThird, title: "Talk notes", openIfClosed: false)]
        var coding = Workspace(id: "demo-2", name: "Coding")
        coding.items = [item("Xcode", "com.apple.dt.Xcode", .firstTwoThirds), item("Terminal", "com.apple.Terminal", .lastThird)]
        var call = Workspace(id: "demo-3", name: "Video call")
        call.items = [item("Zoom", "us.zoom.xos", .centreHalf), WorkspaceItem(appName: "Teams", mac: nil)]
        return [talk, coding, call]
    }

    // MARK: Audio

    static var audioRows: [AudioPageRow] {
        [AudioPageRow(uid: "speakers", name: "MacBook Pro Speakers", connected: true, hasOutput: true, hasInput: false, outputMute: .mute, inputMute: .none, isHidden: false, isMutedOutput: false, isMutedInput: false),
         AudioPageRow(uid: "display", name: "Studio Display", connected: true, hasOutput: true, hasInput: false, outputMute: .volumeOnly, inputMute: .none, isHidden: false, isMutedOutput: true, isMutedInput: false),
         AudioPageRow(uid: "airpods", name: "AirPods Max", connected: true, hasOutput: true, hasInput: true, outputMute: .mute, inputMute: .mute, isHidden: false, isMutedOutput: false, isMutedInput: false),
         AudioPageRow(uid: "zoom", name: "Zoom Audio Device", connected: true, hasOutput: true, hasInput: true, outputMute: .none, inputMute: .none, isHidden: true, isMutedOutput: false, isMutedInput: false),
         AudioPageRow(uid: "wavemic", name: "Wave XLR", connected: true, hasOutput: false, hasInput: true, outputMute: .none, inputMute: .needsWaveLink, isHidden: false, isMutedOutput: false, isMutedInput: false),
         AudioPageRow(uid: "usbmic", name: "USB Microphone", connected: true, hasOutput: false, hasInput: true, outputMute: .none, inputMute: .ignored, isHidden: false, isMutedOutput: false, isMutedInput: false),
         AudioPageRow(uid: "soundcore", name: "Soundcore Q30", connected: false, hasOutput: true, hasInput: false, outputMute: .none, inputMute: .none, isHidden: true, isMutedOutput: true, isMutedInput: false)]
    }

    // MARK: Sheets

    /// A workspace sheet drawn in a stand-in for its window (as the mouse set-up form is), with sample windows and nothing real read.
    static func sheetView(_ scene: Scene, store: SettingsStore) -> (view: AnyView, width: CGFloat) {
        let first = store.config.workspaces.first?.id ?? "demo-1"
        switch scene {
        case .workspaceCapture:
            let sheet = MaterialSheet(title: "Capture open windows", kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                CaptureSheet(store: store, isPresented: .constant(true))
            }.background(.material(MaterialSheetMetrics.container(kind: .centred)))
            return (AnyView(sheet.frame(width: 520)), 520)
        case .workspaceAdd, .workspaceRedesign:
            let request = WorkspaceEditRequest(workspaceID: first, kind: scene == .workspaceAdd ? .add : .redesign)
            let sheet = MaterialSheet(title: request.sheetTitle(in: store.config), kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                EditWorkspaceSheet(store: store, workspaceID: first, mode: scene == .workspaceAdd ? .add : .redesign) { _ in }
            }.background(.material(MaterialSheetMetrics.container(kind: .centred)))
            return (AnyView(sheet.frame(width: 560)), 560)
        default:
            let sheet = MaterialSheet(title: "Add an app that is not open", kind: .centred, onClose: {}, takesFocus: false, inNativeWindow: true) {
                AddAppSheet(store: store, workspaceID: first) { _ in }
            }.background(.material(MaterialSheetMetrics.container(kind: .centred)))
            return (AnyView(sheet.frame(width: 480)), 480)
        }
    }

    /// How big a sheet's picture is (its own width, and tall enough for what it holds).
    static func sheetVariant(_ scene: Scene, dark: Bool, contrast: MaterialContrast) -> MaterialSnapshot.Variant {
        let size: (w: CGFloat, h: CGFloat)
        switch scene {
        case .workspaceCapture: size = (520, 680)
        case .workspaceAdd: size = (560, 560)
        case .workspaceRedesign: size = (560, 780)
        default: size = (480, 560)
        }
        return MaterialSnapshot.Variant(dark: dark, contrast: contrast, width: size.w, height: size.h)
    }
}
