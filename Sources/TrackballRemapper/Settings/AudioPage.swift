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

    private func binding(_ keyPath: WritableKeyPath<AudioSettings, Bool>) -> Binding<Bool> {
        Binding(get: { store.config.audio[keyPath: keyPath] }, set: { store.config.audio[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let s = store.config.audio
        let connected = (rows ?? []).filter(\.connected)
        let remembered = (rows ?? []).filter { !$0.connected }
        Form {
            if AudioRuntime.controller == nil {
                unavailable
            } else {
                Section {
                    Toggle("Show Output and Input in the menu bar", isOn: binding(\.enabled))
                        .searchAnchor("audio.enabled")
                    Toggle("Keep muted devices muted", isOn: binding(\.keepMuted))
                        .disabled(!s.enabled)
                        .searchAnchor("audio.keepMuted")
                    Text(Self.statusLine(for: s)).perchFont(.caption).foregroundStyle(.perchSecondary)
                    if let notice {
                        Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).perchFont(.callout)
                    }
                }

                if rows != nil && connected.isEmpty {
                    Section("Devices") {
                        Text("No audio devices found. When you plug in or switch on a speaker, headphones or microphone, it appears here.")
                            .perchFont(.caption).foregroundStyle(.perchSecondary)
                            .searchAnchor("audio.show")
                    }
                }
                ForEach(Array(connected.enumerated()), id: \.element.uid) { index, row in
                    deviceSection(row, first: index == 0)
                }

                if !remembered.isEmpty {
                    Section("Remembered") {
                        ForEach(remembered) { row in rememberedRow(row) }
                        Text("These devices are not connected. Perch keeps their settings so they are muted or hidden again when they come back. Forget one to clear it: a muted device is unmuted the next time it connects.")
                            .perchFont(.caption).foregroundStyle(.perchSecondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .searchScroll()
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

    private var unavailable: some View {
        Section {
            Label("Audio switching isn't available right now", systemImage: "speaker.slash").perchFont(.callout, .semibold)
            Text("Perch's audio part is not running, so the Output and Input menus are not shown. Quit and reopen Perch, then come back to this page.")
                .perchFont(.caption).foregroundStyle(.perchSecondary)
        }
    }

    /// One connected device: whether it is in the menu, and a mute for each half it has.
    @ViewBuilder private func deviceSection(_ row: AudioPageRow, first: Bool) -> some View {
        Section {
            Toggle("Show in menu", isOn: Binding(get: { !row.isHidden }, set: { setHidden(!$0, uid: row.uid) }))
                .accessibilityLabel("Show \(row.name) in the menu")
                .help("Leave this device out of the Output and Input menus when this is off")
                .searchAnchor(first ? "audio.show" : nil)
            if row.isHidden {
                Text("Hidden from the menu. If it is the device in use, the menu still says so on a line of its own.")
                    .perchFont(.caption).foregroundStyle(.perchSecondary)
            }
            if row.hasOutput { muteToggle(row, scope: .output) }
            if row.hasInput { muteToggle(row, scope: .input) }
        } header: {
            Label(row.name, systemImage: Self.symbol(row)).accessibilityLabel(row.name)
        }
    }

    @ViewBuilder private func muteToggle(_ row: AudioPageRow, scope: AudioScope) -> some View {
        let control = scope == .output ? row.outputMute : row.inputMute
        let muted = scope == .output ? row.isMutedOutput : row.isMutedInput
        let title = scope == .output ? "Mute output" : "Mute input"
        // A device with no mute control cannot be muted, but one that is already listed can still be cleared.
        Toggle(title, isOn: Binding(get: { muted }, set: { setMuted($0, row, scope) }))
            .disabled(control == .none && !muted)
            .accessibilityLabel("\(title) for \(row.name)")
            .accessibilityHint(control == .none ? "This device has no mute control" : (control == .volumeOnly ? "Muting sets the volume to 0" : ""))
        switch control {
        case .none:
            Text("This device has no mute control").perchFont(.caption).foregroundStyle(.perchSecondary)
        case .volumeOnly:
            Text("Muting sets the volume to 0").perchFont(.caption).foregroundStyle(.perchSecondary)
        case .mute:
            EmptyView()
        }
    }

    /// A device that is not connected but is still hidden or kept muted: what is remembered, and a button to forget it. Nothing here can be
    /// switched or muted (there is nothing to write to), so there are no mute toggles.
    private func rememberedRow(_ row: AudioPageRow) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).lineLimit(1)
                Text(Self.summary(row)).perchFont(.caption).foregroundStyle(.perchSecondary)
            }
            Spacer()
            Button { forget(row) } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Forget \(row.name)")
                .help("Forget \(row.name): show it in the menu again, and unmute it when it next connects")
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Words

    /// One line under the two switches that says what is happening now.
    static func statusLine(for s: AudioSettings) -> String {
        if !s.enabled {
            return "Off. The menu bar shows no Output or Input menu and Perch keeps nothing muted. Your choices below are kept."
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
        guard let next = AudioRuntime.controller?.deviceRows(), next != rows else { return }
        rows = next
    }

    private func setHidden(_ hidden: Bool, uid: String) {
        var audio = store.config.audio
        var list = audio.clamped.hiddenDevices
        if hidden { if !list.contains(uid) { list.append(uid) } } else { list.removeAll { $0 == uid } }
        audio.hiddenDevices = list
        store.config.audio = audio
        reload()
    }

    private func setMuted(_ muted: Bool, _ row: AudioPageRow, _ scope: AudioScope) {
        guard let controller = AudioRuntime.controller else { return }
        let text = controller.setMuted(muted, uid: row.uid, scope: scope)
        if AudioController.isFailure(text) {
            let s = store.config.audio
            let tryAgain = s.enabled && s.keepMuted ? "It is saved as muted, and Perch tries again when the device changes." : "Check it is connected, then try again."
            notice = muted ? "Perch could not mute \(row.name) just now. \(tryAgain)" : "Perch could not unmute \(row.name). Check it is connected, then try again."
            ToastCenter.shared.show("Could not change \(row.name)", symbol: "exclamationmark.triangle")
        } else {
            notice = nil
            ToastCenter.shared.show(text, symbol: muted ? "speaker.slash" : "speaker.wave.2")
        }
        reload()
    }

    /// Takes a remembered device off both lists. Acts at once and offers Undo, which puts back exactly what was there.
    private func forget(_ row: AudioPageRow) {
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
