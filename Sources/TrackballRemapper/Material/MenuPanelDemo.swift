import AppKit
import RemapperCore
import SwiftUI

/// The menu bar panel with MADE-UP state (Task 16), for the pictures and the check. Nothing here reads or changes this Mac: the state is a
/// `MenuPanelState` fixture held in memory, and every row's action is written to `recorded` and applied to that fixture (a switch flips, a device is
/// chosen), so the panel redraws as it would. No audio device, Keep Awake assertion, workspace, presenting tool, file, Keychain item, login item or
/// preference is touched, and no app icon is looked up.
@MainActor
final class MenuPanelDemo {
    var state: MenuPanelState
    private(set) var recorded: [String] = []
    private(set) var host: MenuPanelHost!

    init(_ state: MenuPanelState = .fixtureFull) {
        self.state = state
        host = MenuPanelHost(model: MenuPanelModel.make(state), perform: { [weak self] in self?.perform($0) }, appIcon: { _ in nil })
    }

    /// Change the made-up state from outside, as the services would while the panel is open, and redraw.
    func change(_ edit: (inout MenuPanelState) -> Void) {
        edit(&state)
        host.update(MenuPanelModel.make(state))
    }

    func clearRecorded() { recorded = [] }

    private func perform(_ action: MenuPanelAction) {
        recorded.append("\(action)")
        switch action {
        case .toggleEnabled: state.enabled.toggle()
        case .toggleRing: state.ringOn.toggle()
        case .toggleKeystrokes: state.keystrokesOn.toggle()
        case .toggleHideDesktop: state.hideDesktop.toggle()
        case .toggleFocusDim: state.focusDim.toggle()
        case .toggleMirror: state.mirror.toggle()
        case .toggleKeepAwakeDisplaySleep: state.keepAwakeDisplaySleep.toggle()
        case .toggleSlowPointer: state.slowPointerOn.toggle()
        case .toggleProbe: state.probing.toggle()
        case .stopAllMacros: state.macrosRunning = false
        case .chooseAudio(let uid, let scope):
            if scope == .output { for i in state.audio.outputs.indices { state.audio.outputs[i].isDefault = state.audio.outputs[i].uid == uid } }
            else { for i in state.audio.inputs.indices { state.audio.inputs[i].isDefault = state.audio.inputs[i].uid == uid } }
        case .setAudioMuted(let uid, let scope, let muted):
            if scope == .output { for i in state.audio.outputs.indices where state.audio.outputs[i].uid == uid { state.audio.outputs[i].isMuted = muted } }
            else { for i in state.audio.inputs.indices where state.audio.inputs[i].uid == uid { state.audio.inputs[i].isMuted = muted } }
        default: break
        }
        host.update(MenuPanelModel.make(state))
    }

    /// A 40 character output device name, chosen, for the truncation picture and check.
    static let longDeviceName = "Studio Display Speakers, Conference Room"

    static var longNameState: MenuPanelState {
        var s = MenuPanelState.fixtureFull
        s.audio.outputs.append(AudioMenuRow(uid: "long", title: longDeviceName, isDefault: false, isMuted: false, muteControl: .mute))
        for i in s.audio.outputs.indices { s.audio.outputs[i].isDefault = s.audio.outputs[i].uid == "long" }
        return s
    }

    // MARK: Pictures

    /// `--material-snapshot-menu <folder>`: the panel at its real width, light and dark, Vivid and Soft, Increase Contrast, a drilled-in page (Output
    /// Device with a 40 character name), Keep Awake, Advanced, the empty and disabled states, a focused row, and a short display (it scrolls). The same
    /// rules as `MaterialSnapshot`: nothing starts, nothing is read or written outside `folder`.
    static func runPictures(into folder: URL, fontFile: URL?) -> Int32 {
        Log.writesToFile = false
        InterfaceFontStore.forced = .system
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        MaterialFonts.register(from: fontFile)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            print("cannot make \(folder.path): \(error.localizedDescription)")
            return 1
        }
        struct Screen { let name: String; let state: MenuPanelState; var path: [String] = []; var focus: String? = nil; var maxHeight: CGFloat = 1400 }
        var alternate = MenuPanelState.fixtureAlternate
        alternate.workspaceRunning = true
        let screens = [
            Screen(name: "top", state: .fixtureFull),
            Screen(name: "top-focus", state: .fixtureFull, focus: "ring"),
            Screen(name: "output-long-name", state: longNameState, path: ["audio.output"], focus: "audio.output.device.long"),
            Screen(name: "keep-awake", state: .fixtureFull, path: ["keepAwake"]),
            Screen(name: "advanced", state: .fixtureFull, path: ["advanced"]),
            Screen(name: "empty", state: .fixtureEmpty),
            Screen(name: "workspaces-empty", state: .fixtureEmpty, path: ["workspaces"]),
            Screen(name: "workspaces-running", state: alternate, path: ["workspaces"]),
            Screen(name: "input-no-devices", state: .fixtureAlternate, path: ["audio.input"]),
            Screen(name: "short-display", state: .fixtureFull, maxHeight: 460),
        ]
        var failures = 0
        for screen in screens {
            var looks: [MaterialSnapshot.Variant] = []
            for dark in [false, true] {
                looks.append(.init(dark: dark, width: MenuPanelMetrics.width + 24, height: 0))
                looks.append(.init(dark: dark, contrast: .high, width: MenuPanelMetrics.width + 24, height: 0))
                if ["top", "output-long-name", "keep-awake"].contains(screen.name) { looks.append(.init(dark: dark, width: MenuPanelMetrics.width + 24, height: 0, style: .soft)) }
            }
            if MaterialSnapshot.largestTextOnly { looks = [.init(dark: false, width: MenuPanelMetrics.width + 24, height: 0, largestText: true)] }
            for look in looks {
                let demo = MenuPanelDemo(screen.state)
                for id in screen.path { demo.host.open(id) }
                demo.host.maxHeight = screen.maxHeight
                demo.host.focusRequest = nil      // a picture shows only the focus it asks for (`pictureFocus`)
                let url = folder.appendingPathComponent("menu-\(screen.name)-\(look.suffix).png")
                let view = MenuPanelView(host: demo.host, pictureFocus: screen.focus).padding(12)
                if MaterialSnapshot.write(view, variant: look, sheet: true, to: url) { print(url.path) } else { failures += 1 }
            }
        }
        if !MaterialFonts.isAvailable { print("note: Roboto Flex was not loaded, so the pictures are in San Francisco") }
        return failures == 0 ? 0 : 1
    }
}
