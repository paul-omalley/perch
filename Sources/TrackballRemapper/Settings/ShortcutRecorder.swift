import AppKit
import SwiftUI

/// Click, then press the key combination you want. Esc cancels.
struct ShortcutRecorder: View {
    @Binding var keyCode: Int?
    @Binding var modifiers: [String]
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Button(recording ? "Press a key combination…" : KeyNames.description(keyCode: keyCode, modifiers: modifiers)) {
                recording ? stop() : start()
            }
            .frame(minWidth: 170)
            if keyCode != nil && !recording {
                Button("Clear") { keyCode = nil; modifiers = [] }
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {            // Esc cancels
                stop()
                return nil
            }
            keyCode = Int(event.keyCode)
            modifiers = KeyNames.modifierNames(from: event.modifierFlags)
            stop()
            return nil                          // swallow it so it does not also type
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
