import AppKit
import RemapperCore
import SwiftUI

// A stepper made of a pair of Material icon buttons, a minus and a plus, that move a value by a step within a range. It replaces the system
// stepper. It is Perch's own (Material has no stepper); the buttons are Material 3 Expressive tonal icon buttons, joined as a connected
// pair (2 points apart), and the arithmetic is in RemapperCore (MaterialStepperLogic).
//
// Mouse: click a button. (Holding a button does not auto-repeat, unlike the system stepper; holding Up or Down on the keyboard does.)
// Keyboard: the pair is ONE Tab stop. With focus, Up increases and Down decreases, by the step, and a held key repeats. A button at the end of
// the range is disabled, so the keys stop there too.
// VoiceOver: the pair stands in for the system's own stepper (`accessibilityRepresentation`), so it is announced as a stepper with the label and
// value, and VoiceOver's increment and decrement move it by the step.

struct MaterialStepper: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// What VoiceOver calls the stepper.
    let label: String
    /// The text for the value: when given, it is shown between the buttons, and VoiceOver says it.
    var valueLabel: ((Double) -> String)?
    /// For pictures only (see `MaterialForcedState`): focus draws the ring.
    var forcedState: MaterialForcedState?

    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double = 1, label: String,
         valueLabel: ((Double) -> String)? = nil, forcedState: MaterialForcedState? = nil) {
        _value = value; self.range = range; self.step = step; self.label = label; self.valueLabel = valueLabel; self.forcedState = forcedState
    }

    /// A whole number stepper.
    init(value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, label: String,
         valueLabel: ((Int) -> String)? = nil, forcedState: MaterialForcedState? = nil) {
        self.init(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                  in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step), label: label,
                  valueLabel: valueLabel.map { f in { f(Int($0.rounded())) } }, forcedState: forcedState)
    }

    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont

    var body: some View {
        let current = MaterialStepperLogic.clamped(value, in: range, step: step)
        let canDown = enabled && MaterialStepperLogic.canDecrement(value, in: range, step: step)
        let canUp = enabled && MaterialStepperLogic.canIncrement(value, in: range, step: step)
        let focused = (forcedState?.focused ?? isFocused) && enabled
        HStack(spacing: MaterialButtonGroupLogic.connectedSpacing) {
            MaterialIconButton(systemImage: "minus", label: "Decrease \(label)", style: .tonal, isFocusable: false) { decrement() }
                .disabled(!canDown)
            if let valueLabel {
                Text(valueLabel(current))
                    .font(interfaceFont.materialFont(.labelLarge))
                    .foregroundStyle(material.color(MaterialPaint(.onSurface, enabled ? 1 : MaterialPaint.disabledContent)))
                    .monospacedDigit()
                    .frame(minWidth: 40)
                    .accessibilityHidden(true)
            }
            MaterialIconButton(systemImage: "plus", label: "Increase \(label)", style: .tonal, isFocusable: false) { increment() }
                .disabled(!canUp)
        }
        .padding(2)
        .overlay {
            if focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: 20 + 2, style: .circular)).padding(-2).allowsHitTesting(false) }
        }
        .focusable(enabled)
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            guard enabled else { return .ignored }
            if press.key == .upArrow { increment() } else { decrement() }
            return .handled
        }
        .accessibilityRepresentation {
            Stepper(label, value: $value, in: range, step: step)
                .accessibilityValue(valueLabel?(current) ?? String(format: "%g", current))
        }
    }

    private func increment() { value = MaterialStepperLogic.incremented(value, in: range, step: step) }
    private func decrement() { value = MaterialStepperLogic.decremented(value, in: range, step: step) }
}
