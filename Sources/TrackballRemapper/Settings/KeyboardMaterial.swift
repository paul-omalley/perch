import AppKit
import RemapperCore
import SwiftUI

// The pieces the keyboard pages share (Task 15a): Keys, Keyboard Settings, Advanced, Combos & More, Lighting & Settings, Macros and the two key testers.
// The status card a page shows while the keyboard is not on its cable or is being read, the layer chooser, a checkbox with its words, a key cap that is a
// button (a knob's turns), and `KeyboardPictures`: the pretend keyboards and the recorder the pictures and the accessibility check use instead of a real
// keyboard. The keyboard's picture and its key caps keep their own look; only what is drawn round them is Material.

// MARK: - Made-up state, for the pictures and the accessibility check only

/// For the pictures (`--material-snapshot-shell`) and the accessibility check only: the keyboards the pages show in place of the ones plugged in (real
/// `KeyboardBoard`s on a pretend keyboard, `ErgohavenSimulator`, made with `isPicture`, so they write nothing outside themselves), and where the buttons that
/// would open a file panel or a modal question go instead. While `active`, such a button writes a line in `recorded`. Nothing in the app sets any of it.
@MainActor
enum KeyboardPictures {
    static var active = false
    /// What the pages' buttons did while `active`, in order ("keys.save-layout", "keys.mirror 0 4").
    static var recorded: [String] = []
    /// The pretend keyboards, by kind.
    static var boards: [DeviceKind: KeyboardBoard] = [:]
    /// A keyboard being read (Vial), by kind: the reading state of the Keys page.
    static var reading: [DeviceKind: Double] = [:]
    /// What the Keys page shows for a keyboard off its cable: the keys as last read (nil: the not-connected card).
    static var lastKnown: (definition: VIADefinition, state: KeyboardState, date: Date)?
    /// Where a page opens for a picture: the key chosen on the Keys page (layer, row, column), the Lighting page's menu, the Combos page's kind.
    static var chosenKey: (layer: Int, row: Int, col: Int)?
    static var menuTab: Int?
    static var dynamicKind: VialDynamicKind?
    static var macroSlot: Int?
    /// Input Monitoring as the Key Tester sees it (nil: the real one).
    static var inputMonitoring: Bool?
    /// The Key Tester's watcher, so the check can type into it. While `active` it watches nothing: the check hands it key events itself.
    static var keyTester: KeyTestMonitor?

    static func reset() {
        active = false; recorded = []; boards = [:]; reading = [:]; lastKnown = nil; inputMonitoring = nil; keyTester = nil
        chosenKey = nil; menuTab = nil; dynamicKind = nil; macroSlot = nil
    }

    /// Runs `real`, or only writes `name` down while pictures are being made.
    static func perform(_ name: String, _ real: () -> Void) {
        if active { recorded.append(name) } else { real() }
    }

    /// The keyboard a page shows: the pretend one while `active` (nil when there is none for the kind: the not-connected state), else the one plugged in.
    static func board(for kind: DeviceKind, _ service: KeyboardService) -> KeyboardBoard? {
        active ? boards[kind] : service.board(for: kind)
    }

    static func vialReading(for kind: DeviceKind, _ service: KeyboardService) -> Double? {
        if active { return reading[kind] }
        guard let t = kind.traits else { return nil }
        return service.vialReading[KeyboardDefinitions.key(t.vendorID, t.productID)]
    }
}

// MARK: - The not-connected and reading states

/// A keyboard page with nothing to show yet: a status card on the page, saying why (not on its cable, being read) and what to do.
struct KeyboardStatusPage: View {
    var tone: SystemStatusTone = .quiet
    var symbol = "cable.connector"
    let title: String
    let message: String
    /// While the keyboard is being read: how far (nil: no card progress).
    var progress: Double?

    var body: some View {
        MaterialSettingsPage {
            SystemStatusCard(tone: tone, symbol: progress == nil ? symbol : nil, loading: progress != nil, loadingLabel: title, title: title, message: message) {
                if let progress { MaterialLinearProgress(value: progress, label: title).frame(maxWidth: 320) }
            }
        }
    }
}

extension KeyboardStatusPage {
    /// The page a keyboard's page shows while it is not on a USB cable. `what` is what would appear ("its macros", "its lighting and settings").
    static func unplugged(_ what: String, extra: String = "") -> KeyboardStatusPage {
        KeyboardStatusPage(title: "Not connected by cable",
                           message: "The keyboard isn't connected over USB. Plug it in by cable\(extra) and \(what) appear here.")
    }
}

// MARK: - Controls

/// A checkbox with its words beside it (a modifier of a mask, an option of an override): the box is the one Tab stop, named by the words; clicking the
/// words ticks it too.
struct KeyboardCheckItem: View {
    let title: String
    @Binding var isOn: Bool
    /// What VoiceOver calls it when the words alone repeat on the page ("Trigger modifiers, Ctrl"). It always holds the words shown.
    var spoken: String?
    @PerchTypeface private var interfaceFont

    var body: some View {
        HStack(spacing: 4) {
            MaterialCheckbox(isOn: $isOn, label: spoken ?? title)
            Text(title).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurface))
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle()).onTapGesture { isOn.toggle() }
                .accessibilityHidden(true)
        }
    }
}

/// The layer chooser: up to eight layers as one connected button group, more as rows of eight (each a group: one Tab stop a row, the arrows move, Space
/// chooses). Long names (a Keychron's "Layer 2 · Windows") that do not fit the column fall back to a menu.
struct KeyboardLayerPicker: View {
    let layers: Int
    @Binding var layer: Int
    /// A layer's name beside its number, for a Keychron's systems.
    var name: (Int) -> String? = { _ in nil }
    var live: Int?

    var body: some View {
        let rows = KeyboardLayerChoice.rows(layers: layers)
        // Every row as groups when they fit the column; otherwise one menu of every layer (never a row's menu that names another row's layer).
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    group(row, label: rows.count == 1 ? "Layer" : "Layers \(row.first ?? 0) to \(row.last ?? 0)", calm: rows.count > 1)
                }
            }
            MaterialMenu(label: "Layer", items: (0..<layers).map { MaterialMenuItem(id: $0, title: KeyboardLayerChoice.title($0, name: name($0), live: live)) },
                         selection: $layer)
        }
    }

    /// Many layers are outlined, so two rows of them do not fill the page with colour; the chosen one is filled in either.
    private func group(_ row: [Int], label: String, calm: Bool) -> some View {
        MaterialButtonGroup(label: label, items: row.map { MaterialButtonGroupItem(id: $0, title: KeyboardLayerChoice.title($0, name: name($0), live: live)) },
                            selected: Binding(get: { row.contains(layer) ? layer : nil }, set: { if let l = $0 { layer = l } }),
                            style: calm ? .outlined : .tonal, size: calm ? .extraSmall : .small)
            .fixedSize()
    }
}

/// A key cap that is a button (a knob's turn): the cap keeps its own look, with the Material state layer's focus ring round it. One Tab stop, Space and
/// Return press it, named by what it is and what it holds.
struct KeyCapButton<Cap: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder var cap: Cap
    @Environment(\.material) private var material

    var body: some View {
        Button(action: action) { Color.clear.frame(width: 70, height: 44) }
            .buttonStyle(MaterialStatefulButtonStyle { state in
                cap
                    .overlay {
                        if state.interaction == .focused {
                            MaterialFocusRing(shape: RoundedRectangle(cornerRadius: 8 + MaterialControlMetrics.ringPad, style: .continuous))
                        }
                    }
            })
            .materialKeyboardActivation(action: action)
            .materialAccessibility(.button(label: label))
    }
}

/// A minus and a plus for a number (Material has no stepper, and one Tab stop for the pair would have no name VoiceOver can read, so it is two named icon
/// buttons): "Decrease Tapping term" and "Increase Tapping term", each a Tab stop, held back at the ends. The keyboard pages and the mouse set-up sheet use it.
struct KeyboardNumberSteps: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    var step = 1
    /// A bigger step on two more buttons, for a long range ("Increase Tapping term by 100").
    var largeStep: Int?
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            if let largeStep {
                MaterialIconButton(systemImage: "chevron.left.2", label: "Decrease \(label) by \(largeStep)", style: .tonal, size: .small) { set(max(range.lowerBound, value - largeStep)) }
                    .disabled(value <= range.lowerBound)
            }
            MaterialIconButton(systemImage: "minus", label: "Decrease \(label)", style: .tonal, size: .small) { set(max(range.lowerBound, value - step)) }
                .disabled(value <= range.lowerBound)
            MaterialIconButton(systemImage: "plus", label: "Increase \(label)", style: .tonal, size: .small) { set(min(range.upperBound, value + step)) }
                .disabled(value >= range.upperBound)
            if let largeStep {
                MaterialIconButton(systemImage: "chevron.right.2", label: "Increase \(label) by \(largeStep)", style: .tonal, size: .small) { set(min(range.upperBound, value + largeStep)) }
                    .disabled(value >= range.upperBound)
            }
        }
    }
}
