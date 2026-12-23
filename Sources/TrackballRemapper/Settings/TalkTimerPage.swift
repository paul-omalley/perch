import RemapperCore
import SwiftUI

/// Talk Timer & Haptic Pacing Coach settings page using Perch's Material 3 Expressive components.
struct TalkTimerPage: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var service = TalkTimerService.shared

    @State private var warningText = ""
    @State private var warningFocused = false

    private func binding<T>(_ keyPath: WritableKeyPath<TalkTimerSettings, T>) -> Binding<T> {
        Binding(
            get: { store.config.talkTimer[keyPath: keyPath] },
            set: { value in store.config.talkTimer[keyPath: keyPath] = value }
        )
    }

    var body: some View {
        let s = store.config.talkTimer.normalized()
        let status = service.status
        let waveformOptions = TalkTimerSettings.hapticChoices.map { ($0.id, TalkTimerSettings.hapticLabel($0.id)) }
        let targetOptions = TalkTimerHapticTarget.allCases.map { ($0, $0.title) }
        let positionOptions = TalkTimerPosition.allCases.map { ($0, $0.title) }

        MaterialSettingsPage {
            MaterialSettingsSection("Timer") {
                MaterialButtonItem(
                    headline: status.isActive ? "Status: \(status.displayText)" : "Ready to start",
                    supporting: statusSupporting(status)
                ) {
                    if !status.isActive {
                        MaterialButton(title: "Start \(s.durationMinutes) min", systemImage: "play.fill", style: .filled, size: .small) {
                            _ = service.start(minutes: s.durationMinutes)
                        }
                    } else {
                        HStack(spacing: 6) {
                            if status.phase == .running {
                                MaterialButton(title: "Pause", systemImage: "pause.fill", style: .filled, size: .small) {
                                    _ = service.pause()
                                }
                            } else if status.phase == .paused {
                                MaterialButton(title: "Resume", systemImage: "play.fill", style: .filled, size: .small) {
                                    _ = service.resume()
                                }
                            }
                            MaterialButton(title: "+1m", style: .tonal, size: .small) { _ = service.adjust(minutes: 1) }
                            MaterialButton(title: "+5m", style: .tonal, size: .small) { _ = service.adjust(minutes: 5) }
                            MaterialButton(title: "-1m", style: .tonal, size: .small) { _ = service.adjust(minutes: -1) }
                            MaterialButton(title: "Stop", systemImage: "stop.fill", style: .text, size: .small) { _ = service.stop() }
                        }
                    }
                }

                MaterialActionsBlock {
                    ForEach(TalkTimerSettings.presets, id: \.self) { minutes in
                        MaterialButton(title: "\(minutes) min", style: .tonal, size: .small) {
                            _ = service.start(minutes: minutes)
                        }
                    }
                }

                MaterialSliderItem(
                    title: "Default duration",
                    value: Binding(
                        get: { Double(s.durationMinutes) },
                        set: { store.config.talkTimer.durationMinutes = Int($0.rounded()) }
                    ),
                    range: Double(TalkTimerSettings.minDurationMinutes)...Double(TalkTimerSettings.maxDurationMinutes),
                    step: 1,
                    format: "%.0f min",
                    defaultValue: 30
                )
                .searchAnchor("talk-timer.duration")
            }

            MaterialSettingsSection("Haptic pacing cues") {
                if s.hapticTarget != .off && !service.hasHapticHardware() {
                    MaterialNoteItem(text: "No compatible haptic Logitech device (Spotlight 2 or MX Master 4) is connected right now. The timer pill and on-screen cues still work.")
                }

                MaterialPickItem(
                    title: "Haptic device",
                    supporting: "Which Logitech device receives pacing vibrations.",
                    options: targetOptions,
                    selection: binding(\.hapticTarget)
                )
                .searchAnchor("talk-timer.haptics")

                MaterialSwitchItem(
                    "Halfway cue",
                    supporting: "Buzz once when half of the talk has elapsed.",
                    isOn: binding(\.halfwayCue)
                )

                waveformRow(title: "Halfway pattern", options: waveformOptions, selection: binding(\.halfwayWaveform)) {
                    service.testHaptic(s.halfwayWaveform)
                }

                MaterialListBlock {
                    MaterialTextField(
                        text: $warningText,
                        label: "Warning minutes (for example 5, 2, 1)",
                        style: .outlined
                    )
                    .onFocusChange { focused in
                        warningFocused = focused
                        if !focused {
                            let parsed = TalkTimerSettings.parseWarningMinutes(warningText)
                            store.config.talkTimer.warningMinutes = parsed
                            warningText = TalkTimerSettings.formatWarningMinutes(parsed)
                        }
                    }
                    .onSubmit {
                        let parsed = TalkTimerSettings.parseWarningMinutes(warningText)
                        store.config.talkTimer.warningMinutes = parsed
                        warningText = TalkTimerSettings.formatWarningMinutes(parsed)
                    }
                    MaterialRowNote(text: "Comma-separated minutes remaining to buzz (strictly less than the talk length).")
                }

                waveformRow(title: "Warning pattern", options: waveformOptions, selection: binding(\.warningWaveform)) {
                    service.testHaptic(s.warningWaveform)
                }

                waveformRow(title: "Time's up pattern", options: waveformOptions, selection: binding(\.endWaveform)) {
                    service.testHaptic(s.endWaveform)
                }

                MaterialSliderItem(
                    title: "Overtime repeat (0 = off)",
                    value: Binding(
                        get: { Double(s.overtimeRepeatMinutes) },
                        set: { store.config.talkTimer.overtimeRepeatMinutes = Int($0.rounded()) }
                    ),
                    range: 0...Double(TalkTimerSettings.maxOvertimeRepeatMinutes),
                    step: 1,
                    format: "%.0f min",
                    defaultValue: 0
                )
            }

            MaterialSettingsSection("Floating pill") {
                MaterialSwitchItem(
                    "Show floating pill",
                    supporting: "When hidden, pacing cues flash briefly on screen instead.",
                    isOn: binding(\.showPill)
                )

                MaterialSwitchItem(
                    "Hide from screen sharing",
                    supporting: "Uses macOS window sharing type .none to keep the pill out of shares and recordings.",
                    isOn: binding(\.excludeFromCapture)
                )
                .searchAnchor("talk-timer.capture")

                MaterialPickItem(
                    title: "Default position",
                    supporting: "Where the pill appears when started. Drag it anywhere while visible.",
                    options: positionOptions,
                    selection: binding(\.pillPosition)
                )

                MaterialSliderItem(
                    title: "Opacity",
                    value: Binding(
                        get: { s.pillOpacity * 100 },
                        set: { store.config.talkTimer.pillOpacity = min(max($0 / 100, TalkTimerSettings.minOpacity), TalkTimerSettings.maxOpacity) }
                    ),
                    range: 40...100,
                    step: 2,
                    format: "%.0f%%",
                    defaultValue: 92
                )
            }

            MaterialSettingsSection("Teleprompter sync") {
                MaterialSwitchItem(
                    "Sync with Teleprompter",
                    supporting: "Opt-in: starting, pausing or resuming the Teleprompter also controls the Talk Timer, and vice versa.",
                    isOn: binding(\.syncWithTeleprompter)
                )
                .searchAnchor("talk-timer.teleprompter")
            }
        }
        .pageHeader("Talk Timer", detail: "Countdown timer with haptic pacing cues on compatible Logitech devices and a screen-share-excluded floating pill.", nav: nav)
        .onAppear {
            warningText = TalkTimerSettings.formatWarningMinutes(store.config.talkTimer.warningMinutes)
        }
        .onChange(of: store.config.talkTimer.warningMinutes) { _, newValue in
            if !warningFocused {
                warningText = TalkTimerSettings.formatWarningMinutes(newValue)
            }
        }
    }

    private func waveformRow(title: String, options: [(Int, String)], selection: Binding<Int>, onTest: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            MaterialPickItem(title: title, options: options, selection: selection)
            MaterialButton(title: "Test", systemImage: "bolt.fill", style: .tonal, size: .small, action: onTest)
                .padding(.trailing, 16)
        }
    }

    private func statusSupporting(_ status: TalkTimerStatus) -> String {
        switch status.phase {
        case .overtime: return "Counting up overtime. Add minutes to restart the countdown or stop the timer."
        case .paused: return "Countdown is paused. Resume when you continue."
        case .running: return "Urgency: \(status.urgency.rawValue). Haptic cues fire automatically at your thresholds."
        case .idle: return "Use Start, a quick preset below, Home, the menu bar panel, or perch talk-timer start."
        }
    }
}
