import RemapperCore
import SwiftUI

/// Reading: the mode, the pace (a stepper in fives, or worked out from "finish in N minutes"), the 3-2-1 count and what a clicker press moves.
struct TeleprompterReadingSection: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var state: TeleprompterPageState
    @State private var finishText = ""
    @State private var finishNote: String?
    @State private var finishWarning = false

    private func binding<T>(_ keyPath: WritableKeyPath<TeleprompterSettings, T>) -> Binding<T> {
        Binding(get: { store.config.teleprompter[keyPath: keyPath] }, set: { store.config.teleprompter[keyPath: keyPath] = $0 })
    }

    var body: some View {
        let s = store.config.teleprompter
        MaterialSettingsSection("Reading") {
            // Through the service, so Voice mode is refused (with its message) when there is no speech model, and nothing is downloaded unasked.
            MaterialChoiceItem(title: "Mode", choices: [(TeleprompterMode.manual, "Manual"), (.pace, "Pace"), (.voice, "Voice")],
                               selection: Binding(get: { store.config.teleprompter.mode }, set: { TeleprompterService.shared.setMode($0); state.reload() }),
                               note: modeNote(s.mode))
                .searchAnchor("teleprompter.mode")
            MaterialListBlock(spacing: 6) {
                HStack(spacing: 8) {
                    Text("Pace")
                    Spacer()
                    MaterialIconButton(systemImage: "minus", label: "Slower by 5 words a minute") { store.config.teleprompter.wpm = TeleprompterRun.stepped(s.wpm, by: -1) }
                        .disabled(s.wpm <= TeleprompterSettings.wpmRange.lowerBound)
                    Text(TeleprompterPageText.wpm(s.wpm)).monospacedDigit().frame(minWidth: 150)
                        .accessibilityLabel("Pace, \(TeleprompterPageText.wpm(s.wpm))")
                    MaterialIconButton(systemImage: "plus", label: "Faster by 5 words a minute") { store.config.teleprompter.wpm = TeleprompterRun.stepped(s.wpm, by: 1) }
                        .disabled(s.wpm >= TeleprompterSettings.wpmRange.upperBound)
                }
                MaterialRowNote(text: "Used in Pace mode, from 60 to 300 words a minute. The faster and slower shortcuts change it in steps of 5 while you read.")
            }
            .searchAnchor("teleprompter.pace")
            MaterialListBlock(spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    MaterialTextField(text: $finishText, label: "Finish in (minutes)", placeholder: "8 or 7:30")
                        .onSubmit { setPace() }
                    MaterialButton(title: "Set the pace", style: .tonal, size: .small) { setPace() }
                        .disabled(state.words == 0 || finishText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if state.words == 0 {
                    MaterialRowNote(text: "Open a script to work out a pace from a time.")
                } else if let finishNote {
                    MaterialRowNote(text: finishNote, warning: finishWarning)
                }
            }
            MaterialSwitchItem("Count 3, 2, 1 before Pace starts", isOn: binding(\.countdown))
            MaterialChoiceItem(title: "A clicker press moves", choices: [(true, "A sentence"), (false, "A paragraph")], selection: binding(\.clickerStepsBySentence))
                .searchAnchor("teleprompter.clicker")
            MaterialSwitchItem("Follow my slides (Page Up, Page Down and arrows)", isOn: binding(\.followSlides))
            MaterialRowNote(text: "Jumps to the matching \"# Slide N\" as your slideshow moves. Jump by section to correct the count.")
        }
    }

    private func modeNote(_ mode: TeleprompterMode) -> String {
        switch mode {
        case .manual: return "Scroll with the wheel, the arrow keys or a clicker. Nothing moves by itself."
        case .pace: return "The script moves at the pace below. Pause stops it at once."
        case .voice: return "The script follows what you say. The microphone is asked for only when you first press Play in Voice mode."
        }
    }

    private func setPace() {
        guard let minutes = TeleprompterPageText.minutes(from: finishText) else {
            finishNote = "Type a time in minutes, such as 8, 7.5 or 7:30"
            finishWarning = true
            return
        }
        guard let plan = TeleprompterPageText.finish(minutes: minutes, words: state.words) else { return }
        store.config.teleprompter.wpm = plan.wpm
        finishNote = plan.note
        finishWarning = false
    }
}

/// Appearance: how the window and its words look.
struct TeleprompterAppearanceSection: View {
    @ObservedObject var store: SettingsStore

    private func binding<T>(_ keyPath: WritableKeyPath<TeleprompterSettings, T>) -> Binding<T> {
        Binding(get: { store.config.teleprompter[keyPath: keyPath] }, set: { store.config.teleprompter[keyPath: keyPath] = $0 })
    }

    private func colour(_ keyPath: WritableKeyPath<TeleprompterSettings, RGBA>) -> Binding<Color> {
        Binding(get: { store.config.teleprompter[keyPath: keyPath].color },
                set: { c in store.config.teleprompter[keyPath: keyPath] = store.config.teleprompter[keyPath: keyPath].withColor(c) })
    }

    var body: some View {
        let s = store.config.teleprompter
        let d = TeleprompterSettings()
        let clickThroughKey = s.keys["clickThrough"]?.keyCode != nil
        MaterialSettingsSection("Appearance") {
            MaterialSliderItem(title: "Opacity", value: Binding(get: { s.opacity * 100 }, set: { store.config.teleprompter.opacity = $0 / 100 }),
                               range: 20...100, step: 5, format: "%.0f%%", defaultValue: d.opacity * 100)
                .searchAnchor("teleprompter.look")
            MaterialSliderItem(title: "Text size", value: binding(\.fontSize), range: TeleprompterSettings.fontSizeRange, step: 2, format: "%.0f pt", defaultValue: d.fontSize)
            MaterialSliderItem(title: "Line spacing", value: binding(\.lineSpacing), range: TeleprompterSettings.lineSpacingRange, step: 0.1, format: "%.1fx",
                               defaultValue: d.lineSpacing)
            MaterialSliderItem(title: "Side margins", value: binding(\.sideMargin), range: TeleprompterSettings.sideMarginRange, step: 5, format: "%.0f pt",
                               defaultValue: d.sideMargin)
            MaterialColourItem(title: "Text colour", colour: colour(\.textColor))
            MaterialColourItem(title: "Background colour", colour: colour(\.backgroundColor))
            MaterialActionsBlock {
                MaterialButton(title: "Light on dark", style: .tonal, size: .small) {
                    store.config.teleprompter.textColor = RGBA(1, 1, 1, 1); store.config.teleprompter.backgroundColor = RGBA(0, 0, 0, 1)
                }
                MaterialButton(title: "Dark on light", style: .tonal, size: .small) {
                    store.config.teleprompter.textColor = RGBA(0, 0, 0, 1); store.config.teleprompter.backgroundColor = RGBA(1, 1, 1, 1)
                }
            }
            MaterialSwitchItem("Mirror the text", supporting: "Flipped left to right, for a glass in front of the camera", isOn: binding(\.mirror))
            MaterialSwitchItem("Reading guide", supporting: "A band across the line you are reading", isOn: binding(\.guideBand))
            MaterialSwitchItem("Snap to the top of the screen", supporting: "Under the camera, centred, whenever you let go of the window", isOn: binding(\.snapToTop))
            MaterialSwitchItem("Click-through", supporting: "Clicks go to whatever is behind the window. To use the window again, press the click-through shortcut, or turn this off here.",
                               isOn: binding(\.clickThrough))
            if s.clickThrough && !clickThroughKey {
                MaterialNoteItem(text: "No click-through shortcut is set, so this page is the only way to turn click-through off. Set one under Keyboard shortcuts.", warning: true)
            }
        }
    }
}
