import RemapperCore
import SwiftUI

/// Privacy: keeping the window out of screen shares, and a test that shows whether it worked. The words say only what is known (Spike 1:
/// hidden from screenshots and Perch's own capture on this Mac; not yet tried in a Zoom, Meet or Teams share). Screen Recording is needed
/// for the test only, and is asked for only by the "Allow Screen Recording" button that appears when the test needs it.
struct TeleprompterPrivacySection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var state: TeleprompterPageState

    /// The Spike 1 result (docs/superpowers/specs/2026-12-08-teleprompter-design.md), in plain words.
    static let tested = "Tested on 8 December 2026 on macOS 27.2.1: with this setting on, the window was missing from a screen capture made by Perch and from a screenshot taken by the macOS screencapture tool; with it off, it showed in both. It has not yet been tried in a real Zoom, Meet or Teams share."

    var body: some View {
        MaterialSettingsSection("Privacy", footer: Self.tested) {
            MaterialSwitchItem("Exclude from screen sharing",
                               supporting: "Asks macOS to leave the window out of screenshots, recordings and shares. On this Mac it stays out of screenshots and Perch's own test capture. Other apps can behave differently, so test your own share before you present.",
                               isOn: Binding(get: { store.config.teleprompter.excludeFromCapture }, set: { store.config.teleprompter.excludeFromCapture = $0; state.clearCapture() }))
                .searchAnchor("teleprompter.capture")
            MaterialListBlock(spacing: 8) {
                HStack(spacing: 8) {
                    MaterialButton(title: state.capture == .running ? "Testing…" : "Test capture", systemImage: "camera.viewfinder", style: .tonal, size: .small) {
                        state.testCapture()
                    }
                    .disabled(state.capture == .running)
                    Spacer()
                }
                MaterialRowNote(text: "Shows a bright test strip where the window is for a second or two, captures the screen and checks whether the strip was left out. Your script is never shown in the test. Needs Screen Recording, for this test only.")
                switch state.capture {
                case .idle: EmptyView()
                case .running: MaterialLinearProgress(value: nil, label: "Testing the capture")
                case .done(let result):
                    MaterialRowNote(text: result.message, warning: result != .hidden)
                    if result == .needsScreenRecording {
                        HStack(spacing: 8) {
                            MaterialButton(title: "Allow Screen Recording", style: .tonal, size: .small) { Permissions.requestScreenRecording() }
                            MaterialButton(title: "Open Screen Recording settings", style: .text, size: .small) { Permissions.openSettings(.screenRecording) }
                        }
                    }
                }
            }
        }
    }
}
