import RemapperCore
import SwiftUI

/// Voice: the speech model (each with its download size shown before anything is fetched, and a Download button: never automatic), the
/// microphone, and what Voice mode is doing. Nothing here opens the microphone or asks for it: the microphones are listed from CoreAudio's
/// device list (no permission needed), and the permission is asked for only when Voice mode first starts.
struct TeleprompterVoiceSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var state: TeleprompterPageState
    @State private var microphones: [(uid: String, name: String)] = []

    var body: some View {
        let s = store.config.teleprompter
        MaterialSettingsSection("Voice", footer: "Speech is turned into text on this Mac. Audio is never saved or sent anywhere. Downloading a model is the only time Voice mode uses the internet.") {
            MaterialNoteItem(text: statusLine, warning: isProblem)
            #if arch(x86_64)
            MaterialNoteItem(text: "Voice mode needs a Mac with Apple silicon. Manual and Pace work on this Mac.", warning: true)
            #endif
            MaterialPickItem(title: "Speech model", supporting: "Small is the best balance of accuracy and speed. Base is a third of the size if Small falls behind.",
                             options: WhisperModelCatalog.models.map { ($0.id, $0.displayName) },
                             selection: Binding(get: { TeleprompterModelText.chosen(setting: store.config.teleprompter.voiceModel) },
                                                set: { store.config.teleprompter.voiceModel = $0 }))
            ForEach(WhisperModelCatalog.models, id: \.id) { model in modelRow(model) }
            if let message = state.downloadMessage { MaterialNoteItem(text: message, warning: true) }
            MaterialPickItem(title: "Microphone", options: microphoneOptions(s.microphoneID),
                             selection: Binding(get: { store.config.teleprompter.microphoneID }, set: { store.config.teleprompter.microphoneID = $0 }))
        }
        .onAppear { microphones = Self.inputDevices() }
    }

    private var isProblem: Bool { if case .failed = state.voiceStatus { return true } else { return false } }

    private var statusLine: String {
        switch state.voiceStatus {
        case .preparing(let words): return words
        case .listening: return "Listening"
        case .failed(let message): return message
        case .idle:
            let chosen = TeleprompterModelText.chosen(setting: store.config.teleprompter.voiceModel)
            if state.installed.isEmpty { return "Download a speech model to use Voice mode. Nothing is downloaded until you press Download." }
            if !state.installed.contains(chosen) { return "The chosen model is not downloaded yet. Download it below, or choose one you have." }
            return "Ready. Voice mode listens only while it is playing; the microphone is asked for the first time it starts."
        }
    }

    @ViewBuilder private func modelRow(_ model: WhisperModel) -> some View {
        let installed = state.installed.contains(model.id)
        let progress = state.progress[model.id]
        MaterialListItem(headline: model.displayName,
                         supporting: TeleprompterModelText.supporting(model, installed: installed, installedSize: state.installedSizes[model.id], progress: progress),
                         trailing: {
                             if let progress {
                                 MaterialLinearProgress(value: progress, label: "Downloading \(model.displayName)").frame(width: 140)
                             } else if installed {
                                 MaterialButton(title: "Remove", style: .text, size: .small) { state.remove(model.id) }
                                     .accessibilityLabel("Remove \(model.displayName)")
                             } else {
                                 MaterialButton(title: "Download", systemImage: "arrow.down.circle", style: .tonal, size: .small) { state.download(model.id) }
                                     .accessibilityLabel("Download \(model.displayName), \(WhisperModelCatalog.sizeDescription(megabytes: model.approximateMegabytes) ?? "")")
                             }
                         })
    }

    private func microphoneOptions(_ saved: String) -> [(value: String, title: String)] {
        var out: [(value: String, title: String)] = [("", "System default")] + microphones.map { ($0.uid, $0.name) }
        if !saved.isEmpty, !microphones.contains(where: { $0.uid == saved }) { out.append((saved, "Saved microphone (not connected)")) }
        return out
    }

    /// The input devices, by name and CoreAudio UID: a read of the device list, which needs no permission and opens nothing.
    private static func inputDevices() -> [(uid: String, name: String)] {
        if let rows = AudioRuntime.controller?.deviceRows() {
            return rows.filter { $0.hasInput && $0.connected }.map { ($0.uid, $0.name) }
        }
        return CoreAudioHardware().devices().filter(\.hasInput).map { ($0.uid, $0.name) }
    }
}
