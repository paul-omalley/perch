import RemapperCore
import SwiftUI

/// The Native tab of the key picker: actions only a keyboard running RMK (the Ergohaven Velvet) can hold at a key, which a 16-bit QMK keycode cannot say.
/// What is offered follows the keyboard's capability bits (Universal Symbols 0x02, Russian letters 0x04, morse 0x10, repeat key 0x80); what the
/// keyboard does not support is not shown. Picking one writes it to the key (or to the combo output or tap dance field being edited).
struct NativeActionPicker: View {
    @ObservedObject var board: KeyboardBoard
    let layer: Int
    /// What the place holds now, if it holds a native action.
    let current: RMK.KeyAction?
    /// True for a field of a combo or tap dance entry: a field holds one action, so tap-hold and tap dance references are not offered.
    var forField = false
    let pick: (RMK.KeyAction) -> Void

    enum Section: String, CaseIterable, Identifiable {
        case universal = "Universal", russian = "Russian", keys = "Keys", layers = "Layers", tapHold = "Tap-hold", special = "Special", tapDance = "Tap dance", raw = "Raw"
        var id: String { rawValue }
    }

    @State private var section: Section = Section(rawValue: ProcessInfo.processInfo.environment["PERCH_DEMO_NATIVE_SECTION"] ?? "") ?? .universal
    @State private var mods = RMK.Mods()
    @State private var usage = 0x04
    @State private var targetLayer = 1
    // The tap-hold builder.
    @State private var tapKind = TapKind.key
    @State private var tapUsage = 0x04
    @State private var tapSymbol = 0x90
    @State private var holdKind = HoldKind.modifier
    @State private var holdMods = RMK.Mods.leftControl
    @State private var holdUsage = 0xE0
    @State private var holdLayer = 1
    @State private var profile = RMK.MorseProfile()
    @State private var tapDanceIndex = 0
    @State private var rawText = ""

    enum TapKind: String, CaseIterable, Identifiable { case key = "Key", symbol = "Universal symbol"; var id: String { rawValue } }
    enum HoldKind: String, CaseIterable, Identifiable { case modifier = "Modifier", layer = "Layer", key = "Key"; var id: String { rawValue } }

    private var caps: Ergohaven.Capabilities { board.ergohavenCapabilities ?? [] }
    private var naming: KeyNaming { board.namingForLayer(layer) }
    private var layerCount: Int { max(1, board.keymap?.layers ?? 16) }

    private var sections: [Section] {
        Section.allCases.filter { s in
            switch s {
            case .universal: return caps.contains(.universalSymbols)
            case .russian: return caps.contains(.russianLetters)
            case .tapDance: return !forField && caps.contains(.morse) && board.dynamicSlotCount(.tapDance) > 0
            case .tapHold: return !forField
            default: return true
            }
        }
    }
    private var shown: Section { sections.contains(section) ? section : (sections.first ?? .keys) }

    /// Every plain keyboard key Perch names, as (usage, name), for a chooser.
    private var keyChoices: [(usage: Int, name: String)] {
        let wanted: Set<String> = ["Letters", "Numbers and symbols", "Editing", "Navigation", "Function keys", "Keypad", "Modifiers"]
        let groups = QMKKeycode.groups(layers: 1, macros: 0, custom: [], naming: naming).filter { wanted.contains($0.title) }
        return groups.flatMap(\.items).filter { $0.code < 0xE8 && RMK.hidIndex(usage: Int($0.code)) != nil }.map { (Int($0.code), $0.detail) }
    }

    private func name(_ usage: Int) -> String { keyChoices.first { $0.usage == usage }?.name ?? "Key" }
    private func hid(_ usage: Int) -> Int { RMK.hidIndex(usage: usage) ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let current {
                Label("Now: \(current.title(naming: naming))", systemImage: "wand.and.stars").foregroundStyle(.perchSecondary)
            }
            Text("Native actions are stored by the keyboard's own firmware (RMK). They can do things a standard keycode cannot, and they show here, on the key and in backups by name."
                 + (current != nil && !forField ? " To make this a normal key again, pick one on the Keys tab." : ""))
                .perchFont(.caption).foregroundStyle(.perchSecondary)
            Picker("Kind", selection: Binding(get: { shown }, set: { section = $0 })) {
                ForEach(sections) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            switch shown {
            case .universal: universal
            case .russian: russian
            case .keys: keys
            case .layers: layers
            case .tapHold: tapHold
            case .special: special
            case .tapDance: tapDance
            case .raw: raw
            }
        }
    }

    // MARK: Buttons

    private func choose(_ action: RMK.KeyAction, _ title: String, help: String? = nil) -> some View {
        Button { pick(action) } label: { Text(title).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 30) }
            .buttonStyle(.bordered)
            .help((help ?? action.title(naming: naming)) + (board.nativeRefusal(for: action).map { "\n" + $0 } ?? ""))
            .disabled(board.nativeRefusal(for: action) != nil || board.writesAreLocked)
    }

    private var grid: [GridItem] { [GridItem(.adaptive(minimum: 62, maximum: 92), spacing: 6)] }

    private func modifierToggles(_ binding: Binding<RMK.Mods>) -> some View {
        let names = naming == .mac ? ["⌃ Ctrl", "⇧ Shift", "⌥ Opt", "⌘ Cmd"] : ["Ctrl", "Shift", "Alt", "Win"]
        return VStack(alignment: .leading, spacing: 4) {
            ForEach([false, true], id: \.self) { right in
                HStack(spacing: 12) {
                    Text(right ? "Right" : "Left").foregroundStyle(.perchSecondary).frame(width: 40, alignment: .leading)
                    ForEach(0..<4, id: \.self) { i in
                        let bit = RMK.Mods(rawValue: UInt8(1 << (i + (right ? 4 : 0))))
                        Toggle(names[i], isOn: Binding(get: { binding.wrappedValue.contains(bit) }, set: { if $0 { binding.wrappedValue.insert(bit) } else { binding.wrappedValue.remove(bit) } }))
                            .toggleStyle(.checkbox).fixedSize()
                    }
                }
            }
        }
    }

    private func keyPicker(_ title: String, selection: Binding<Int>) -> some View {
        Picker(title, selection: selection) {
            ForEach(keyChoices, id: \.usage) { Text($0.name).tag($0.usage) }
        }
    }

    // MARK: Universal Symbols and Russian letters

    @ViewBuilder private var universal: some View {
        Text("Universal symbols type the same character whichever input layout (English or Russian) is active.").perchFont(.caption).foregroundStyle(.perchSecondary)
        LazyVGrid(columns: grid, alignment: .leading, spacing: 6) {
            ForEach(RMK.Universal.symbols, id: \.id) { s in choose(RMK.Universal.action(forSymbol: s), s.character, help: "Types \(s.character) (\(s.name.lowercased())) in any layout") }
        }
        Text("Layout switches").perchFont(.subheadline, .semibold).foregroundStyle(.perchSecondary)
        LazyVGrid(columns: grid, alignment: .leading, spacing: 6) {
            ForEach(RMK.Universal.controls, id: \.id) { c in choose(.single(.user(c.id)), c.cap, help: c.name) }
        }
    }

    @ViewBuilder private var russian: some View {
        Text("These Russian letters sit on punctuation keys of an English layout. They type their letter while the Russian layout is active (Shift for the capital).")
            .perchFont(.caption).foregroundStyle(.perchSecondary)
        LazyVGrid(columns: grid, alignment: .leading, spacing: 6) {
            ForEach(RMK.Universal.russianLetters, id: \.id) { l in choose(RMK.Universal.action(forLetter: l), l.character) }
        }
    }
}

// MARK: - Keys, layers, tap-hold, special, tap dance, raw

extension NativeActionPicker {

    /// A key with modifiers held, a one-shot, or a quick tap.
    @ViewBuilder fileprivate var keys: some View {
        Text("Pick the modifiers and the key, then how it is sent.").perchFont(.caption).foregroundStyle(.perchSecondary)
        modifierToggles($mods)
        keyPicker("Key", selection: $usage)
        let key = hid(usage)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], alignment: .leading, spacing: 6) {
            choose(.single(.keyWithModifier(hid: key, mods: mods)), "\(RMK.Action.keyWithModifier(hid: key, mods: mods).label(naming: naming).main) together", help: "The modifiers and the key, sent together")
                .disabled(mods.isEmpty)
            choose(.single(.oneShotKey(hid: key)), "One-shot key", help: "Types the key on the next key press only")
            choose(.single(.oneShotModifier(mods)), "One-shot modifier", help: "Holds the modifiers for the next key press only").disabled(mods.isEmpty)
            choose(.single(.modifier(mods)), "Modifiers held", help: "Holds the modifiers while the key is down").disabled(mods.isEmpty)
            choose(.tap(.key(.hid(key))), "Quick tap", help: "Taps the key at once, without waiting for the key to be let go")
            choose(.single(.key(.hid(key))), "Plain key (native)", help: "The key, stored as a native action")
        }
    }

    @ViewBuilder fileprivate var layers: some View {
        Picker("Layer", selection: $targetLayer) { ForEach(0..<layerCount, id: \.self) { Text("Layer \($0)").tag($0) } }
        let n = UInt8(clamping: targetLayer)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], alignment: .leading, spacing: 6) {
            choose(.single(.layerOn(n)), "Hold: layer \(n)")
            choose(.single(.layerToggle(n)), "Toggle layer \(n)")
            choose(.single(.layerToggleOnly(n)), "Only layer \(n)", help: "Turns the layer on and every other layer off")
            choose(.single(.defaultLayer(n)), "Default layer \(n)")
            choose(.single(.persistentDefaultLayer(n)), "Default, kept", help: "Default layer \(n), kept after a restart")
            choose(.single(.oneShotLayer(n)), "One-shot layer \(n)")
            choose(.single(.layerOff(n)), "Layer \(n) off")
        }
        Text("Hold a layer with modifiers").perchFont(.subheadline, .semibold).foregroundStyle(.perchSecondary)
        modifierToggles($mods)
        choose(.single(.layerOnWithModifier(n, mods)), "Hold: layer \(n) with \(RMK.words(mods, naming: naming))").disabled(mods.isEmpty)
    }

    private var holdAction: RMK.Action {
        switch holdKind {
        case .modifier: return .modifier(holdMods)
        case .layer: return .layerOn(UInt8(clamping: holdLayer))
        case .key: return .key(.hid(hid(holdUsage)))
        }
    }
    private var tapAction: RMK.Action {
        switch tapKind {
        case .key: return .key(.hid(hid(tapUsage)))
        case .symbol: return .user(UInt8(clamping: tapSymbol))
        }
    }

    /// A key that does one thing when tapped and another when held, with its own timing if wanted.
    @ViewBuilder fileprivate var tapHold: some View {
        Text("Tap does one thing, hold does another. The timing is the keyboard's default unless you set it below.").perchFont(.caption).foregroundStyle(.perchSecondary)
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                Text("On a tap").perchFont(.subheadline, .semibold)
                Picker("Tap", selection: $tapKind) {
                    ForEach(TapKind.allCases.filter { $0 == .key || caps.contains(.universalSymbols) }) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                if tapKind == .key { keyPicker("Key", selection: $tapUsage) }
                else {
                    Picker("Symbol", selection: $tapSymbol) { ForEach(RMK.Universal.symbols, id: \.id) { Text($0.character).tag(Int($0.id)) } }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("On a hold").perchFont(.subheadline, .semibold)
                Picker("Hold", selection: $holdKind) { ForEach(HoldKind.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
                switch holdKind {
                case .modifier: modifierToggles($holdMods)
                case .layer: Picker("Layer", selection: $holdLayer) { ForEach(0..<layerCount, id: \.self) { Text("Layer \($0)").tag($0) } }
                case .key: keyPicker("Key", selection: $holdUsage)
                }
            }
        }
        DisclosureGroup("Timing (optional)") {
            VStack(alignment: .leading, spacing: 6) {
                Stepper(value: Binding(get: { profile.holdTimeout ?? 0 }, set: { profile.holdTimeout = $0 == 0 ? nil : $0 }), in: 0...8191, step: 10) {
                    Text("Hold after: \(profile.holdTimeout.map { "\($0) ms" } ?? "the keyboard's default")")
                }
                Stepper(value: Binding(get: { profile.gapTimeout ?? 0 }, set: { profile.gapTimeout = $0 == 0 ? nil : $0 }), in: 0...8191, step: 10) {
                    Text("Gap between taps: \(profile.gapTimeout.map { "\($0) ms" } ?? "the keyboard's default")")
                }
                Picker("Decision", selection: Binding(get: { profile.mode }, set: { profile.mode = $0 })) {
                    Text("Keyboard default").tag(RMK.MorseProfile.Mode?.none)
                    Text("Permissive hold").tag(RMK.MorseProfile.Mode?.some(.permissiveHold))
                    Text("Hold on other press").tag(RMK.MorseProfile.Mode?.some(.holdOnOtherPress))
                    Text("By time only").tag(RMK.MorseProfile.Mode?.some(.normal))
                }
                Picker("Same-hand taps", selection: Binding(get: { profile.unilateralTap }, set: { profile.unilateralTap = $0 })) {
                    Text("Keyboard default").tag(Bool?.none); Text("Count as taps").tag(Bool?.some(true)); Text("Not special").tag(Bool?.some(false))
                }
                Picker("Flow tap", selection: Binding(get: { profile.flowTap }, set: { profile.flowTap = $0 })) {
                    Text("Keyboard default").tag(Bool?.none); Text("On").tag(Bool?.some(true)); Text("Off").tag(Bool?.some(false))
                }
            }
            .padding(.top, 6)
        }
        let action = RMK.KeyAction.tapHold(tap: tapAction, hold: holdAction, profile: profile)
        HStack {
            Text(action.title(naming: naming)).foregroundStyle(.perchSecondary).lineLimit(2)
            Spacer()
            choose(action, "Use this tap-hold")
                .frame(width: 170)
        }
    }

    @ViewBuilder fileprivate var special: some View {
        Text("Special keys of the firmware").perchFont(.subheadline, .semibold).foregroundStyle(.perchSecondary)
        LazyVGrid(columns: grid, alignment: .leading, spacing: 6) {
            if caps.contains(.repeatKey) { choose(.single(.special(1)), "Repeat", help: "Repeats the last key pressed") }
            choose(.single(.special(0)), "Esc `", help: "Escape, or the grave accent with Shift or the Windows key held")
            choose(.single(.triLayerLower), "Lower"); choose(.single(.triLayerUpper), "Upper")
            choose(.transparent, "▽", help: "Transparent: uses the layer below")
            choose(.no, "None", help: "Does nothing")
            ForEach(RMK.keyboardActionTable.indices, id: \.self) { i in choose(.single(.keyboardControl(i)), RMK.Action.keyboardControl(i).label().main) }
        }
        if board.macroCount > 0 {
            Text("Macros").perchFont(.subheadline, .semibold).foregroundStyle(.perchSecondary)
            LazyVGrid(columns: grid, alignment: .leading, spacing: 6) {
                ForEach(0..<min(board.macroCount, 64), id: \.self) { choose(.single(.triggerMacro(UInt8($0))), "M\($0)", help: "Runs macro \($0)") }
            }
        }
        Text("Lighting").perchFont(.subheadline, .semibold).foregroundStyle(.perchSecondary)
        LazyVGrid(columns: grid, alignment: .leading, spacing: 6) {
            ForEach(RMK.lightTable.indices, id: \.self) { i in choose(.single(.light(i)), RMK.Action.light(i).label().main) }
        }
    }

    @ViewBuilder fileprivate var tapDance: some View {
        let count = board.dynamicSlotCount(.tapDance)
        Text("This key runs one of the keyboard's tap dance (morse) entries. Set what each entry does on the Combos & More page.").perchFont(.caption).foregroundStyle(.perchSecondary)
        Stepper(value: $tapDanceIndex, in: 0...max(0, count - 1)) { Text("Tap dance \(tapDanceIndex) of \(count)") }
        choose(.morse(UInt8(clamping: tapDanceIndex)), "Use tap dance \(tapDanceIndex)")
            .frame(width: 200)
    }

    /// The firmware's own bytes, for an action Perch has no builder for. Whatever is typed is shown decoded before it is used.
    @ViewBuilder fileprivate var raw: some View {
        Text("The firmware's bytes for a key action, in hex (for example 02 04 01). They are shown decoded below. Only use bytes you know the keyboard accepts.").perchFont(.caption).foregroundStyle(.perchSecondary)
        TextField("Bytes in hex", text: $rawText).textFieldStyle(.roundedBorder).monospaced()
            .searchAnchor("device.native-bytes")
        let hex = rawText.filter(\.isHexDigit)
        let bytes = NativeActionBackup(layer: 0, row: 0, col: 0, hex: hex.lowercased()).payload
        if let bytes, !bytes.isEmpty {
            let action = RMK.KeyAction.decode(bytes)
            HStack {
                Text(action.isRaw ? "Perch cannot read these bytes; they would be sent as they are." : action.title(naming: naming)).foregroundStyle(.perchSecondary)
                Spacer()
                choose(action, "Use these bytes")
                    .frame(width: 170)
            }
        } else if !rawText.isEmpty {
            Text("Whole bytes only: two hex digits each.").foregroundStyle(.orange)
        }
    }
}
