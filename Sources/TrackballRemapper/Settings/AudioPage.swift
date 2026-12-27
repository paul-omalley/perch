import RemapperCore
import SwiftUI

// MARK: - Audio

/// Audio: the Output and Input menus, which devices they list, and which devices Perch keeps muted. It reads the one running controller
/// (`AudioRuntime`) for the device rows, and writes the two switches and the hidden list through the settings store like any other page.
/// A mute goes through the controller, which lists the device, mutes it now and keeps it muted from then on.
///
/// Refreshing: the controller has no change feed of its own for the page, so the rows are read again when the page appears, after each
/// change made here or in the config, and every two seconds while the page is open (a plug or unplug shows up within that).
struct AudioPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @State private var rows: [AudioPageRow]?
    @State private var notice: String?

    private func binding<Value>(_ keyPath: WritableKeyPath<AudioSettings, Value>) -> Binding<Value> {
        Binding(get: { store.config.audio[keyPath: keyPath] }, set: { store.config.audio[keyPath: keyPath] = $0 })
    }

    private var controllerRunning: Bool { PresentingPictures.audioAvailable ?? (AudioRuntime.controller != nil) }

    var body: some View {
        let s = store.config.audio
        let connected = (rows ?? []).filter(\.connected)
        let remembered = (rows ?? []).filter { !$0.connected }
        MaterialSettingsPage {
            if !controllerRunning {
                SystemStatusCard(tone: .quiet, symbol: "speaker.slash", title: "Audio switching isn't available right now",
                                 message: "Perch's audio part is not running, so the Output and Input menus are not shown. Quit and reopen Perch, then come back to this page.")
            } else {
                if let notice { PageNoticeCard(text: notice) }

                MaterialSettingsSection(nil, footer: Self.statusLine(for: s)) {
                    MaterialSwitchItem("Show Output and Input in the menu bar", isOn: binding(\.enabled), anchor: "audio.enabled")
                    MaterialSwitchItem("Keep muted devices muted", isOn: binding(\.keepMuted), anchor: "audio.keepMuted").disabled(!s.enabled)
                }

                MaterialSettingsSection("Push-to-talk and push-to-mute", footer: "Bind them to a button on the Buttons page, or hold a shortcut. A lost release leaves the microphone muted.") {
                    MaterialSwitchItem("Show the MIC LIVE / MUTED pill", isOn: binding(\.micPill), anchor: "audio.micPill")
                    MaterialShortcutItem(title: "Push-to-talk", keyCode: binding(\.talkKeyCode), modifiers: binding(\.talkModifiers))
                    MaterialShortcutItem(title: "Push-to-mute", keyCode: binding(\.muteKeyCode), modifiers: binding(\.muteModifiers))
                }

                if rows != nil && connected.isEmpty {
                    MaterialSettingsSection("Devices") {
                        MaterialNoteItem(text: "No audio devices found. When you plug in or switch on a speaker, headphones or microphone, it appears here.")
                            .searchAnchor("audio.show")
                    }
                }
                ForEach(Array(connected.enumerated()), id: \.element.uid) { index, row in
                    deviceSection(row, first: index == 0)
                }

                if !remembered.isEmpty {
                    MaterialSettingsSection("Remembered",
                                            footer: "These devices are not connected. Perch keeps their settings so they are muted or hidden again when they come back. Forget one to clear it: a muted device is unmuted the next time it connects.") {
                        ForEach(remembered) { row in rememberedRow(row) }
                    }
                }
            }
        }
        .pageHeader("Audio", detail: "Switch the speaker and microphone from the menu bar, hide devices you never use, and keep a device muted.", nav: nav)
        .onAppear(perform: reload)
        .onChange(of: store.config.audio) { _, _ in reload() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                reload()
            }
        }
    }

    // MARK: Parts

    /// One connected device: whether it is in the menu, and a mute for each half it has.
    @ViewBuilder private func deviceSection(_ row: AudioPageRow, first: Bool) -> some View {
        MaterialSettingsSection(row.name) {
            MaterialListItem(headline: "Show in menu",
                             supporting: row.isHidden ? "Hidden from the menu. If it is the device in use, the menu still says so on a line of its own." : nil,
                             leading: { MaterialListIcon(systemImage: Self.symbol(row)) }, trailing: {
                MaterialSwitch(isOn: Binding(get: { !row.isHidden }, set: { setHidden(!$0, uid: row.uid) }), label: "Show in menu, \(row.name)")
                    .help("Leave this device out of the Output and Input menus when this is off")
            })
            .searchAnchor(first ? "audio.show" : nil)
            if row.hasOutput { muteItem(row, scope: .output) }
            if row.hasInput { muteItem(row, scope: .input) }
        }
    }

    @ViewBuilder private func muteItem(_ row: AudioPageRow, scope: AudioScope) -> some View {
        let control = scope == .output ? row.outputMute : row.inputMute
        let muted = scope == .output ? row.isMutedOutput : row.isMutedInput
        let title = scope == .output ? "Mute output" : "Mute input"
        // A device Perch cannot silence (no control, one the device ignores, or a Wave device while Wave Link is not running) cannot be
        // muted, but one that is already listed can still be cleared.
        let supporting: String? = control == .volumeOnly ? "Muting sets the volume to 0" : control.unavailableReason
        MaterialListItem(headline: title, supporting: supporting, trailing: {
            MaterialSwitch(isOn: Binding(get: { muted }, set: { setMuted($0, row, scope) }), label: "\(title), \(row.name)")
                .disabled(!control.canSilence && !muted)
                .accessibilityHint(supporting ?? "")
        })
    }

    /// A device that is not connected but is still hidden or kept muted: what is remembered, and a button to forget it. Nothing here can be
    /// switched or muted (there is nothing to write to), so there are no mute toggles.
    private func rememberedRow(_ row: AudioPageRow) -> some View {
        MaterialListItem(headline: row.name, supporting: Self.summary(row), trailing: {
            MaterialIconButton(systemImage: "xmark.circle", label: "Forget \(row.name)") { forget(row) }
        })
    }

    // MARK: Words

    /// One line under the two switches that says what is happening now.
    static func statusLine(for s: AudioSettings) -> String {
        if !s.enabled {
            return "Off. The menu bar panel shows no Output or Input page and Perch keeps nothing muted. Your choices below are kept."
        }
        if !s.keepMuted {
            return "A device you mute here is muted now, but Perch will not mute it again if macOS or an app unmutes it."
        }
        return "A device you mute here stays muted: when you unplug your headphones and the Mac falls back to its speakers, or an app unmutes it, Perch mutes it again."
    }

    /// What Perch remembers about a device that is not connected.
    static func summary(_ row: AudioPageRow) -> String {
        var parts: [String] = []
        if row.isMutedOutput { parts.append("Output muted") }
        if row.isMutedInput { parts.append("Input muted") }
        if row.isHidden { parts.append("Hidden from the menu") }
        return parts.isEmpty ? "Not connected" : parts.joined(separator: ", ")
    }

    private static func symbol(_ row: AudioPageRow) -> String {
        switch (row.hasOutput, row.hasInput) {
        case (true, true): return "headphones"
        case (false, true): return "mic"
        default: return "speaker.wave.2"
        }
    }

    // MARK: Actions

    private func reload() {
        guard let next = PresentingPictures.audioRows ?? AudioRuntime.controller?.deviceRows(), next != rows else { return }
        rows = next
    }

    private func setHidden(_ hidden: Bool, uid: String) {
        var audio = store.config.audio
        var list = audio.clamped.hiddenDevices
        if hidden { if !list.contains(uid) { list.append(uid) } } else { list.removeAll { $0 == uid } }
        audio.hiddenDevices = list
        store.config.audio = audio
        // Made-up rows (pictures and the accessibility check) have no controller to read the hidden list back, so they follow it here.
        if PresentingPictures.active, var rows = PresentingPictures.audioRows, let i = rows.firstIndex(where: { $0.uid == uid }) { rows[i].isHidden = hidden; PresentingPictures.audioRows = rows }
        reload()
    }

    private func setMuted(_ muted: Bool, _ row: AudioPageRow, _ scope: AudioScope) {
        // Pictures and the accessibility check: the made-up rows change in memory and nothing reaches an audio device.
        if PresentingPictures.active, var list = PresentingPictures.audioRows {
            PresentingPictures.recorded.append("audio.mute \(scope == .output ? "output" : "input") \(muted) \(row.uid)")
            if let i = list.firstIndex(where: { $0.uid == row.uid }) { if scope == .output { list[i].isMutedOutput = muted } else { list[i].isMutedInput = muted } }
            PresentingPictures.audioRows = list
            reload()
            return
        }
        guard let controller = AudioRuntime.controller else { return }
        let text = controller.setMuted(muted, uid: row.uid, scope: scope)
        if AudioController.isFailure(text) {
            let s = store.config.audio
            let tryAgain = s.enabled && s.keepMuted ? "It is saved as muted, and Perch tries again when the device changes." : "Check it is connected, then try again."
            // A device found to ignore the write (or to need Wave Link) was taken off the muted list, so there is nothing to try again.
            let now = AudioRuntime.controller?.deviceRows().first { $0.uid == row.uid }
            let reason = (scope == .output ? now?.outputMute : now?.inputMute)?.unavailableReason
            if muted, let reason {
                notice = "Perch could not mute \(row.name). \(reason)."
            } else {
                notice = muted ? "Perch could not mute \(row.name) just now. \(tryAgain)" : "Perch could not unmute \(row.name). Check it is connected, then try again."
            }
            ToastCenter.shared.show("Could not change \(row.name)", symbol: "exclamationmark.triangle")
        } else {
            notice = nil
            ToastCenter.shared.show(text, symbol: muted ? "speaker.slash" : "speaker.wave.2")
        }
        reload()
    }

    /// Takes a remembered device off both lists. Acts at once and offers Undo, which puts back exactly what was there.
    private func forget(_ row: AudioPageRow) {
        if PresentingPictures.active, var list = PresentingPictures.audioRows {
            PresentingPictures.recorded.append("audio.forget \(row.uid)")
            list.removeAll { $0.uid == row.uid }
            PresentingPictures.audioRows = list
            reload()
            return
        }
        guard let controller = AudioRuntime.controller else { return }
        if row.isMutedOutput { _ = controller.setMuted(false, uid: row.uid, scope: .output) }
        if row.isMutedInput { _ = controller.setMuted(false, uid: row.uid, scope: .input) }
        if row.isHidden { setHidden(false, uid: row.uid) }
        notice = nil
        reload()
        ToastCenter.shared.offerUndo("Forgot \(row.name)", symbol: "xmark.circle") {
            guard let controller = AudioRuntime.controller else { return }
            if row.isMutedOutput { _ = controller.setMuted(true, uid: row.uid, scope: .output) }
            if row.isMutedInput { _ = controller.setMuted(true, uid: row.uid, scope: .input) }
            if row.isHidden { setHidden(true, uid: row.uid) }
            reload()
        }
    }
}
