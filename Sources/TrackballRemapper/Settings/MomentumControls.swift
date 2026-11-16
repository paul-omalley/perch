import RemapperCore
import SwiftUI

// The controls Coast, Inertia scrolling and each mouse's glide share: a preset menu and the three sliders behind it. What they do to
// the stored settings (a named preset writes its own values, moving a slider makes it Custom) is `MomentumTuning.choose` and
// `.move` in RemapperCore, where it is tested; these views only show it.

extension MomentumPreset {
    /// The name in the preset menu.
    var title: String {
        switch self {
        case .off: return "Off"
        case .lightBall: return "Light ball"
        case .heavyBall: return "Heavy ball"
        case .silky: return "Silky"
        case .custom: return "Custom"
        }
    }
}

/// The preset menu: Light ball, Heavy ball, Silky or Custom (the enable switch is the only off switch). Choosing a named preset sets the three sliders to its values.
struct MomentumPresetPicker: View {
    @Binding var tuning: MomentumTuning

    var body: some View {
        HStack {
            Text("Preset")
            Spacer(minLength: 12)
            Picker("Preset", selection: Binding(get: { tuning.displayedPreset }, set: { tuning.choose($0) })) {
                ForEach(MomentumPreset.choices, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// The preset menu and the three sliders. `sensitivityTitle` is "Flick sensitivity" for the trackpad and "Spin sensitivity" for a
/// wheel, because that is what the hand is doing.
struct MomentumTuningControls: View {
    @Binding var tuning: MomentumTuning
    let sensitivityTitle: String

    private func slider(_ keyPath: WritableKeyPath<MomentumTuning, Double>) -> Binding<Double> {
        Binding(get: { tuning[keyPath: keyPath] }, set: { tuning.move(keyPath, to: $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MomentumPresetPicker(tuning: $tuning)
            SliderRow(title: "Glide", value: slider(\.glide), range: 0...1, step: 0.05, format: "%.2f",
                      help: "Left is short and snappy; right is long and floaty.",
                      defaultValue: MomentumTuning().glide)
            SliderRow(title: "Stop firmness", value: slider(\.firmness), range: 0...1, step: 0.05, format: "%.2f",
                      help: "How firmly the glide comes to rest. Left is a lazy tail, right is a firm stop.",
                      defaultValue: MomentumTuning().firmness)
            SliderRow(title: sensitivityTitle, value: slider(\.sensitivity), range: 0...1, step: 0.05, format: "%.2f",
                      help: "How gentle a flick still starts a glide. Left needs a hard flick, right starts from a light one.",
                      defaultValue: MomentumTuning().sensitivity)
        }
    }
}
