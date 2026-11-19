import AppKit
import RemapperCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The keyboard drawn from its definition

/// The keys of a VIA keyboard, drawn where they sit on the board. `label` gives each key's cap text.
struct KeyboardCanvas: View {
    let definition: VIADefinition
    let options: [Int]
    var label: (VIADefinition.Key) -> QMKKeycode.Label? = { _ in nil }
    var selection: (row: Int, col: Int)?
    var onSelect: ((VIADefinition.Key) -> Void)?
    /// How much a key is used, 0 to 1, to colour it (nil for an ordinary picture).
    var heat: ((VIADefinition.Key) -> Double?)?
    /// Keys to point out (the ones to hold to unlock a Vial keyboard).
    var highlight: ((VIADefinition.Key) -> Bool)?
    /// Keys the layout options leave off the picture. The trackball's own key is drawn where it would be, as a dashed ball; the others are listed apart.
    var ghosts: [VIADefinition.HiddenKey] = []
    /// A colour to wash over a key (for the key tester).
    var tint: ((VIADefinition.Key) -> Color?)?
    /// What a key does, in a sentence, for its tooltip.
    var help: ((VIADefinition.Key) -> String?)?

    var body: some View {
        let keys = definition.visibleKeys(options: options)
        let drawnGhosts = ghosts.filter(\.isTrackball)
        let box = definition.bounds(of: keys + drawnGhosts.map(\.key))
        GeometryReader { geo in
            let pad: CGFloat = 8
            let unit = max(8, min((geo.size.width - pad * 2) / max(box.width, 1), (geo.size.height - pad * 2) / max(box.height, 1)))
            ZStack(alignment: .topLeading) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    let c = key.center
                    let selected = selection.map { $0.row == key.row && $0.col == key.col } ?? false
                    KeyCap(label: label(key), selected: selected, unit: unit, heat: heat?(key), highlighted: highlight?(key) ?? false, tint: tint?(key))
                        .frame(width: max(2, (key.w - 0.08) * unit), height: max(2, (key.h - 0.08) * unit))
                        .rotationEffect(.degrees(key.r))
                        .position(x: pad + (c.x - box.minX) * unit, y: pad + (c.y - box.minY) * unit)
                        .onTapGesture { onSelect?(key) }
                        .help(help?(key) ?? "")
                        .accessibilityLabel(label(key)?.main ?? "Key")
                        .modifier(ChoosableKey(choose: onSelect.map { pick in { pick(key) } }))
                }
                ForEach(Array(drawnGhosts.enumerated()), id: \.offset) { _, ghost in
                    let key = ghost.key, c = key.center
                    let selected = selection.map { $0.row == key.row && $0.col == key.col } ?? false
                    ZStack {
                        KeyCap(label: label(key), selected: selected, unit: unit, highlighted: highlight?(key) ?? false, tint: tint?(key))
                        RoundedRectangle(cornerRadius: unit * 0.3, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.6, dash: [4, 3])).foregroundStyle(Color.material(PerchRoles.accent))
                    }
                    .overlay(alignment: .top) { Text("Ball tap").font(.system(size: max(6, unit * 0.2), weight: .semibold)).foregroundStyle(Color.material(PerchRoles.accent)).offset(y: -unit * 0.28) }
                    .frame(width: max(2, (key.w - 0.08) * unit), height: max(2, (key.h - 0.08) * unit))
                    .rotationEffect(.degrees(key.r))
                    .position(x: pad + (c.x - box.minX) * unit, y: pad + (c.y - box.minY) * unit)
                    .onTapGesture { onSelect?(key) }
                    .help("The trackball's own key: tapping the ball sends it. It is not on the keyboard's picture with the ball fitted, but it can still be changed.")
                    .accessibilityLabel("Trackball tap key")
                    .modifier(ChoosableKey(choose: onSelect.map { pick in { pick(key) } }))
                }
            }
        }
        .aspectRatio(max(box.width, 1) / max(box.height, 1), contentMode: .fit)
    }
}

/// A key of the picture that can be chosen: VoiceOver hears it as a button and can press it (the picture's keys are not Tab stops; a mouse clicks them).
private struct ChoosableKey: ViewModifier {
    let choose: (() -> Void)?
    func body(content: Content) -> some View {
        if let choose { content.accessibilityAddTraits(.isButton).accessibilityAction { choose() } } else { content }
    }
}

private struct KeyCap: View {
    let label: QMKKeycode.Label?
    let selected: Bool
    let unit: CGFloat
    var heat: Double?
    var highlighted = false
    var tint: Color?

    private var fill: Color {
        guard let kind = label?.kind else { return Color.primary.opacity(0.10) }
        switch kind {
        case .none, .transparent: return Color.primary.opacity(0.05)
        case .modifier, .wrapped, .modTap, .oneShotMod: return Color.blue.opacity(0.30)
        case .layer, .layerTap, .layerMod: return Color.green.opacity(0.32)
        case .macro, .tapDance: return Color.orange.opacity(0.34)
        case .media, .system, .mouse: return Color.purple.opacity(0.28)
        case .lighting, .custom, .quantum: return Color.pink.opacity(0.26)
        default: return Color.primary.opacity(0.13)
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: unit * 0.14, style: .continuous).fill(fill)
            if let heat { RoundedRectangle(cornerRadius: unit * 0.14, style: .continuous).fill(Color.orange.opacity(0.12 + 0.78 * heat)) }
            if let tint { RoundedRectangle(cornerRadius: unit * 0.14, style: .continuous).fill(tint.opacity(0.7)) }
            if highlighted { RoundedRectangle(cornerRadius: unit * 0.14, style: .continuous).fill(Color.orange.opacity(0.55)) }
            RoundedRectangle(cornerRadius: unit * 0.14, style: .continuous)
                .strokeBorder(highlighted ? Color.orange : (selected ? Color.material(KeyboardPagesMetrics.selectedKeyRing) : Color.primary.opacity(0.18)), lineWidth: highlighted ? 3 : (selected ? 2.5 : 0.8))
            VStack(spacing: 0) {
                Text(label?.main ?? "").font(.system(size: max(7, unit * 0.30), weight: .medium)).lineLimit(1).minimumScaleFactor(0.5)
                if let sub = label?.sub, !sub.isEmpty {
                    Text(sub).font(.system(size: max(6, unit * 0.22))).foregroundStyle(.perchSecondary).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .padding(2)
        }
        .perchAnimation(PerchMotion.state, value: selected)
        .opacity(label?.kind == .transparent ? 0.7 : 1)
    }
}

/// The keyboard's picture on a card: each half (and any pod between them) as a dark case with pale keycaps on it,
/// laid out the way the board's definition places the keys, in the layout the board is set to.
struct KeyboardGlyph: View {
    let kind: DeviceKind
    @ObservedObject private var service = KeyboardService.shared

    var body: some View {
        if let photo {
            Image(nsImage: photo).resizable().scaledToFit()
                .frame(maxWidth: 280, maxHeight: 140)
                .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                .accessibilityHidden(true)
        } else if let t = kind.traits, let def = KeyboardDefinitions.load(vendorID: t.vendorID, productID: t.productID) {
            KeyboardPicture(definition: def, options: options)
                .frame(maxWidth: 280, maxHeight: 130)
                .shadow(color: .black.opacity(0.22), radius: 8, y: 6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "keyboard").font(.system(size: 54)).foregroundStyle(.perchSecondary)
        }
    }

    /// The photo chosen for this keyboard, if there is one.
    private var photo: NSImage? {
        kind.traits?.photo.flatMap { NSImage(contentsOf: DeviceRegistryStore.artURL(for: $0)) }
    }

    /// What the board reports while it is plugged in, else what it reported last time.
    private var options: [Int] {
        if let live = service.board(for: kind)?.layoutOptions, !live.isEmpty { return live }
        return KeyboardBoard.rememberedOptions(for: kind)
    }
}

/// The drawing behind `KeyboardGlyph`.
private struct KeyboardPicture: View {
    let definition: VIADefinition
    let options: [Int]

    /// How far the case reaches past the outer keys, in key units.
    private static let rim: CGFloat = 0.42
    private static let margin: CGFloat = 0.55

    // Paul's own board: a Sand Gold case with the KAM Playground keycaps (black, with colourful legends).
    private static let caseTop = Color(red: 0.66, green: 0.57, blue: 0.48)
    private static let caseBottom = Color(red: 0.50, green: 0.42, blue: 0.35)
    private static let capTop = Color(red: 0.16, green: 0.16, blue: 0.18)
    private static let capSide = Color(red: 0.07, green: 0.07, blue: 0.08)

    var body: some View {
        let keys = definition.visibleKeys(options: options)
        let box = definition.bounds(of: keys)
        let width = box.width + Self.margin * 2, height = box.height + Self.margin * 2
        let groups = Self.groups(of: keys)
        Canvas { ctx, size in
            let unit = min(size.width / max(width, 1), size.height / max(height, 1))
            let ox = (size.width - box.width * unit) / 2 - box.minX * unit
            let oy = (size.height - box.height * unit) / 2 - box.minY * unit
            func point(_ p: CGPoint) -> CGPoint { CGPoint(x: ox + p.x * unit, y: oy + p.y * unit) }

            let caseFill = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Self.caseTop, Self.caseBottom]),
                startPoint: CGPoint(x: size.width / 2, y: 0), endPoint: CGPoint(x: size.width / 2, y: size.height))
            for group in groups {
                let hull = Self.hull(of: group.flatMap(\.corners)).map(point)
                guard hull.count > 2 else { continue }
                var outline = Path()
                outline.addLines(hull); outline.closeSubpath()
                ctx.fill(outline, with: caseFill)
                ctx.stroke(outline, with: caseFill, style: StrokeStyle(lineWidth: Self.rim * 2 * unit, lineJoin: .round))
            }
            for key in keys {
                let c = point(key.center)
                let w = max(2, (key.w - 0.1) * unit), h = max(2, (key.h - 0.1) * unit)
                let turn = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: key.r * .pi / 180)
                func cap(_ rect: CGRect, _ colour: Color) {
                    let path = Path(roundedRect: rect, cornerRadius: unit * 0.14, style: .continuous).applying(turn)
                    ctx.fill(path, with: .color(colour))
                }
                cap(CGRect(x: -w / 2, y: -h / 2 + unit * 0.06, width: w, height: h), Self.capSide)      // the cap's side
                cap(CGRect(x: -w / 2, y: -h / 2, width: w, height: h - unit * 0.06), Self.capTop)        // its top
            }
        }
        .aspectRatio(width / max(height, 1), contentMode: .fit)
    }

    /// Keys that sit next to one another: a left half, a right half, a pod.
    private static func groups(of keys: [VIADefinition.Key]) -> [[VIADefinition.Key]] {
        var parent = Array(keys.indices)
        func root(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        for i in keys.indices {
            for j in keys.indices where j > i {
                let a = keys[i].center, b = keys[j].center
                let reach = (keys[i].w + keys[j].w) / 2 + 0.3
                if hypot(a.x - b.x, a.y - b.y) < reach { parent[root(i)] = root(j) }
            }
        }
        return Dictionary(grouping: keys.indices, by: root).values.map { $0.map { keys[$0] } }
    }

    /// The smallest convex outline round some points (Andrew's monotone chain).
    private static func hull(of points: [CGPoint]) -> [CGPoint] {
        let pts = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard pts.count > 2 else { return pts }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for p in pts {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        for p in pts.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast()) + Array(upper.dropLast())
    }
}

// MARK: - Keys page

struct KeyboardKeysPage: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @ObservedObject private var service = KeyboardService.shared
    @ObservedObject private var history = ConfigHistory.shared
    @State private var layer = KeyboardPictures.chosenKey?.layer ?? 0
    @State private var selected: (row: Int, col: Int)? = KeyboardPictures.chosenKey.map { ($0.row, $0.col) }
    @State private var picking = false
    @State private var message: String?

    private var board: KeyboardBoard? { KeyboardPictures.board(for: kind, service) }

    /// The keys as last read, for a keyboard off its cable (the pictures hand one in; the app reads the newest snapshot that has keys).
    private var lastKnown: (definition: VIADefinition, state: KeyboardState, date: Date)? {
        if KeyboardPictures.active { return KeyboardPictures.lastKnown }
        guard let t = kind.traits, let definition = KeyboardDefinitions.load(vendorID: t.vendorID, productID: t.productID) else { return nil }
        guard let snapshot = history.snapshots(for: kind).first(where: { $0.keyboard != nil }), let state = snapshot.keyboard else { return nil }
        return (definition, state, snapshot.date)
    }

    var body: some View {
        if let board {
            BoardKeys(board: board, kind: kind, store: store, layer: $layer, selected: $selected, picking: $picking, message: $message)
        } else if let reading = KeyboardPictures.vialReading(for: kind, service) {
            KeyboardStatusPage(tone: .info, title: "Reading the keyboard", message: "Reading the keyboard's own definition (Vial)…", progress: reading)
        } else if let known = lastKnown {
            LastKnownKeys(kind: kind, definition: known.definition, state: known.state, date: known.date)
        } else {
            KeyboardStatusPage.unplugged("its keys", extra: " (Bluetooth and the 2.4 GHz receiver don't carry its settings)")
        }
    }
}

/// A keyboard that is not on a cable now (Bluetooth, or unplugged): its keys as Perch last read them, read only. Bluetooth and a 2.4 GHz receiver do not
/// carry a keyboard's settings channel on most boards, so nothing can be read or changed until it is plugged in.
private struct LastKnownKeys: View {
    let kind: DeviceKind
    let definition: VIADefinition
    let state: KeyboardState
    let date: Date
    @State private var layer = 0

    private var customNames: [String] { (definition.customKeycodes ?? []).map { $0.shortName ?? $0.name } }
    private var hasOSLayers: Bool {
        (kind.traits?.vendorID == Keychron.vendorID) && state.layers >= 4
            && !KeychronOS.macModifierIndexes(custom: (definition.customKeycodes ?? []).map { ($0.name, $0.shortName, $0.title) }).isEmpty
    }

    var body: some View {
        let map = state.keymap
        let options = state.layoutOptions.isEmpty ? KeyboardBoard.rememberedOptions(for: kind) : state.layoutOptions
        let naming: KeyNaming = hasOSLayers && KeychronOS.isWindows(layer) ? .windows : .mac
        MaterialSettingsPage(column: .wide) {
            SystemStatusCard(tone: .quiet, symbol: "cable.connector", title: "Read only until it is plugged in",
                             message: "Last read from the keyboard on \(date.formatted(date: .abbreviated, time: .shortened)). It isn't on a cable now (Bluetooth and the 2.4 GHz receiver don't carry its keys), so this is read only. Plug it in to change anything.")
            MaterialSettingsSection("Keys") {
                MaterialListBlock(spacing: 14) {
                    KeyboardLayerPicker(layers: map.layers, layer: $layer,
                                        name: { hasOSLayers ? KeychronOS.name(of: $0, layerCount: state.layers) : nil })
                    KeyboardCanvas(definition: definition, options: options,
                                   label: { key in map.code(layer: layer, row: key.row, col: key.col).map { QMKKeycode.label($0, custom: customNames, naming: naming) } })
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }
}

private struct BoardKeys: View {
    @ObservedObject var board: KeyboardBoard
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore
    @Binding var layer: Int
    @Binding var selected: (row: Int, col: Int)?
    @Binding var picking: Bool
    @Binding var message: String?

    @State private var includeMacros = false
    @State private var openedOnLive = false

    private func label(_ key: VIADefinition.Key) -> QMKKeycode.Label? { board.keyLabel(layer: layer, row: key.row, col: key.col) }

    private var selectedCode: UInt16? { selected.flatMap { board.code(layer: layer, row: $0.row, col: $0.col) } }

    var body: some View {
        MaterialSettingsPage(column: .wide) {
            // The page's tools: how far the keys have been read, and the picture on the keyboard's card on Home.
            // (The card picture's tooltip became words beside it: a tooltip would take the place of the button's "Opens a menu" hint.)
            HStack(spacing: 12) {
                if board.loading { MaterialLinearProgress(value: board.progress, label: "Reading the keys").frame(maxWidth: 200) }
                Spacer(minLength: 0)
                Text("A photo of your keyboard for its card on Home").font(.system(size: 12)).foregroundStyle(.material(.onSurfaceVariant))
                    .multilineTextAlignment(.trailing).accessibilityHidden(true)
                CardPictureMenu(kind: kind, store: store)
                    .searchAnchor("device.card-picture")
            }
            if let problem = board.problem { PageNoticeCard(text: problem) }
            if board.isVial { VialStatusCard(board: board) }
            if board.hasMacSwitch { macSwitchSection }
            if board.hasOSLayers { osLayersSection }
            if board.isSplitBoard || board.hasOlderProtocol { notesSection }
            if let keymap = board.keymap {
                MaterialSettingsSection("Keys", footer: "Click a key on the picture to see what it does and change it. Keys that hold the keys to unlock are marked while Vial unlocks.") {
                    MaterialListBlock(spacing: 14) {
                        KeyboardLayerPicker(layers: keymap.layers, layer: $layer, name: { board.hasOSLayers ? KeychronOS.name(of: $0, layerCount: keymap.layers) : nil },
                                            live: board.hasOSLayers || keymap.layers > 8 ? board.liveDefaultLayer : nil)
                        KeyboardCanvas(definition: board.definition, options: board.layoutOptions, label: label,
                                       selection: selected, onSelect: { selected = ($0.row, $0.col); picking = true },
                                       highlight: board.vial.map { v in { key in v.unlock.keysToHold.contains(Vial.UnlockKey(row: key.row, col: key.col)) } },
                                       ghosts: board.hiddenKeys, help: { board.keyHelp(layer: layer, row: $0.row, col: $0.col) })
                            .frame(maxWidth: .infinity)
                    }
                    inspector
                }
                hiddenKeysSection
                knobsSection
                layoutOptionsSection
                safetySection
                savedLayoutsSection
            } else if board.problem == nil {
                SystemStatusCard(tone: .info, loading: true, loadingLabel: "Reading the keys", title: "Reading the keys from the keyboard…")
            }
        }
        .onAppear {
            if let live = board.liveDefaultLayer, !openedOnLive { layer = live; openedOnLive = true }
            // PERCH_DEMO_PICK=<layer>,<row>,<column> opens the picker on that key (for a photograph of the demo keyboard).
            if let spec = ProcessInfo.processInfo.environment["PERCH_DEMO_PICK"] {
                let p = spec.split(separator: ",").compactMap { Int($0) }
                if p.count == 3 { layer = p[0]; selected = (p[1], p[2]); picking = true }
            }
        }
        .onChange(of: board.liveDefaultLayer) { _, live in if let live, !openedOnLive { layer = live; openedOnLive = true } }
        .materialNativeSheet(isPresented: $picking, title: selected.map { "Layer \(layer), \(KeyboardBoard.placeName(row: $0.row, col: $0.col))" } ?? "Choose a key") {
            if let selected, let code = selectedCode {
                KeycodePicker(board: board, layer: layer, row: selected.row, col: selected.col, current: code) { picking = false }
            }
        }
    }

    /// Keys the layout leaves off the picture (other than the trackball's, which is drawn): one item each, a button that opens the same editor.
    @ViewBuilder private var hiddenKeysSection: some View {
        let others = board.hiddenKeys.filter { !$0.isTrackball }
        if !others.isEmpty {
            MaterialSettingsSection("Not drawn with this layout", footer: "These keys are on the keyboard but the chosen layout leaves them off the picture. They can still be changed.") {
                ForEach(Array(others.enumerated()), id: \.offset) { _, hidden in
                    let current = selected.map { $0.row == hidden.row && $0.col == hidden.col } ?? false
                    let cap = board.keyLabel(layer: layer, row: hidden.row, col: hidden.col)?.main ?? "?"
                    MaterialListItem(headline: "\(hidden.title): \(cap.isEmpty ? "none" : cap)", supporting: "On layer \(layer)", isSelected: current,
                                     action: { selected = (hidden.row, hidden.col); picking = true }, trailing: {
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    })
                }
            }
        }
    }

    /// The Windows / macOS switch: which way it is, and the choice to use one layout at both positions. One switch item; only its words follow the switch.
    private var macSwitchSection: some View {
        MaterialSettingsSection("Windows and macOS switch",
                                footer: board.keepsLayoutOnMac ? nil : "Turn the option on to keep one layout at both positions instead of having the switch swap Option and Command.") {
            MaterialSwitchItem("Use the same layout at both switch positions",
                               supporting: board.keepsLayoutOnMac
                                ? "The keys are as you set them whichever way the switch is. Perch turns the switch's \"swap Alt and GUI\" setting off again each time you flip it, so Option and Command stay where they are shown (Command is the Windows key on a PC). Perch has to be running to do this."
                                : (board.swapsAltGui
                                   ? "The switch is at macOS, so the keyboard is swapping Option and Command. The keys below show what each one sends now."
                                   : "The switch is at Windows. The keys below are as stored: Alt and the Windows key."),
                               isOn: Binding(get: { board.keepsLayoutOnMac }, set: { board.keepsLayoutOnMac = $0 }))
        }
    }

    /// A Keychron's Mac/Windows switch: which system it is on, and keeping both sets of layers alike.
    private var osLayersSection: some View {
        MaterialSettingsSection("Mac and Windows layers") {
            if let live = board.liveDefaultLayer {
                MaterialNoteItem(text: "The keyboard's switch is at \(live >= 2 ? "Windows" : "Mac"): layer \(live) is the base layer now (\(live >= 2 ? "Fn is layer 3" : "Fn is layer 1")). The ● marks it.")
            } else {
                MaterialNoteItem(text: "This keyboard's firmware does not say which way its switch is, so Perch cannot mark the live layer. Layers 0 and 1 are the ones used at the Mac position of the switch, 2 and 3 at the Windows position.")
            }
            MaterialSwitchItem("Edit the Mac and Windows layers together",
                               supporting: "A change to a key on one system's layer is made on the other's too (layer 0 with 2, 1 with 3), so you get one layout whichever way the switch is. Layer keys follow their own system's layers, Keychron's Option and Command keys become the normal Alt and Windows keys, and keys that only exist on one system (Mission Control, Task View and the like) are left alone. One Undo takes back both.",
                               isOn: Binding(get: { board.mirrorsOSLayers }, set: { board.mirrorsOSLayers = $0 }))
            SystemActionsBlock {
                MaterialButton(title: "Make Windows match Mac…", style: .tonal, size: .small) { confirmMirror(from: 0) }
                MaterialButton(title: "Make Mac match Windows…", style: .tonal, size: .small) { confirmMirror(from: 2) }
            }
        }
    }

    private var notesSection: some View {
        MaterialSettingsSection("About this keyboard") {
            if board.isSplitBoard {
                MaterialNoteItem(text: "This keyboard is split. VIA only answers on the half that has the USB cable in it, so Perch reads and changes the keys through that half. If the keys do not load, check the cable is in the half you mean to configure.")
            }
            if board.hasOlderProtocol {
                MaterialNoteItem(text: "This keyboard uses an older version of VIA's protocol (\(board.protocolVersion)). Some keys may be numbered differently from what Perch shows, so check each change on the keyboard.", warning: true)
            }
        }
    }

    private func confirmMirror(from source: Int) {
        let changes = board.mirrorPlan(from: source)
        // The pictures and the check never open a modal question: the request is written down instead.
        if KeyboardPictures.active { KeyboardPictures.recorded.append("keys.mirror \(source) \(changes.count)"); return }
        let from = source == 0 ? "Mac" : "Windows", to = source == 0 ? "Windows" : "Mac"
        if changes.isEmpty {
            MaterialAlert.run(.notice("The \(to) layers already match", message: "Nothing needs changing."))
            return
        }
        // Each change as "Layer 2, row 5 column 2: Win to ⌥ Opt", so nothing is a surprise.
        let lines = changes.prefix(14).map { c -> String in
            let was = board.code(layer: c.layer, row: c.row, col: c.col).map { board.label($0, layer: c.layer).main } ?? "?"
            return "Layer \(c.layer), row \(c.row) column \(c.col): \(was.isEmpty ? "none" : was) to \(board.label(c.code, layer: c.layer).main.isEmpty ? "none" : board.label(c.code, layer: c.layer).main)"
        }
        let more = changes.count > lines.count ? "\n…and \(changes.count - lines.count) more." : ""
        let warning = changes.count > 20 ? "\n\nThe two sets differ in more than the modifier keys (macros, the function row and so on), and this copy replaces all of it. Editing keys together, one at a time, changes only what you pick." : ""
        let question = "\(changes.count) key\(changes.count == 1 ? "" : "s") on the \(to) layers will change. A backup is saved first and one Undo takes the whole copy back. Keys that only exist on one system are left alone.\n\n" + lines.joined(separator: "\n") + more + warning
        // A long message: the dialog scrolls it (see MaterialDialogMetrics.scrollsMessage), so the buttons stay on screen.
        if MaterialAlert.run(.confirmation("Make the \(to) layers match the \(from) ones?", message: question, confirmTitle: "Change \(changes.count)") {}) { board.applyMirror(from: source) }
    }

    /// What turning each knob does. A knob's push is one of the keys above; its two turns are chosen here, each a key cap that is a button.
    @ViewBuilder private var knobsSection: some View {
        let count = board.definition.encoderCount
        if count > 0 {
            MaterialSettingsSection(count == 1 ? "Knob" : "Knobs") {
                ForEach(0..<count, id: \.self) { index in
                    MaterialListBlock(spacing: 10) {
                        if count > 1 { Text("Knob \(index + 1)").accessibilityHidden(true) }
                        HStack(spacing: 18) {
                            ForEach([false, true], id: \.self) { clockwise in
                                let row = KeyboardBoard.encoderRow(index), col = clockwise ? 1 : 0
                                let code = board.code(layer: layer, row: row, col: col)
                                let cap = code.map { board.label($0) }
                                let turn = clockwise ? "Turn right ↻" : "Turn left ↺"
                                VStack(spacing: 6) {
                                    KeyCapButton(label: "Knob \(index + 1), \(turn), \(cap?.main ?? "none")", action: { selected = (row, col); picking = true }) {
                                        KeyCap(label: cap, selected: selected.map { $0.row == row && $0.col == col } ?? false, unit: 44).frame(width: 70, height: 44)
                                    }
                                    Text(turn).font(.system(size: 12)).foregroundStyle(.material(.onSurfaceVariant)).accessibilityHidden(true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    /// The chosen key: where it is, what it does, how it is stored, and Change (the page's one filled action).
    @ViewBuilder private var inspector: some View {
        if let selected, let code = selectedCode {
            let l = board.label(code, layer: layer)
            let native = board.nativeAction(layer: layer, row: selected.row, col: selected.col)
            let naming = board.namingForLayer(layer)
            let cap = native?.label(naming: naming).main ?? l.main
            let words = VStack(alignment: .leading, spacing: 3) {
                Text("Layer \(layer), \(KeyboardBoard.placeName(row: selected.row, col: selected.col))").font(.system(size: 12)).foregroundStyle(.material(.onSurfaceVariant))
                if let native {
                    Text("\(native.title(naming: naming)) · native action").font(.headline)
                    Text(native.detail(naming: naming)).fixedSize(horizontal: false, vertical: true)
                    Text("The firmware's own bytes: " + native.bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
                         + String(format: ". The keymap shows keycode 0x%04X for it.", code))
                        .font(.system(size: 12)).foregroundStyle(.material(.onSurfaceVariant)).monospaced().fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(board.detail(code)).fixedSize(horizontal: false, vertical: true)
                    Text(String(format: "Stored as keycode 0x%04X", code) + (board.shown(code) != code ? String(format: ", sent as 0x%04X while the switch is at macOS", board.shown(code)) : ""))
                        .font(.system(size: 12)).foregroundStyle(.material(.onSurfaceVariant)).monospaced().fixedSize(horizontal: false, vertical: true)
                }
                if let note = board.nativeNote { MaterialRowNote(text: note, warning: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            let change = HStack(spacing: 14) {
                Text(cap).font(.title2.weight(.semibold)).accessibilityHidden(true)
                MaterialButton(title: "Change…", style: .filled, size: .small) { picking = true }
                    .accessibilityLabel("Change… \(cap.isEmpty ? "this key" : cap)")
            }
            MaterialListBlock {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { words; change }
                    VStack(alignment: .leading, spacing: 12) { words; change }
                }
            }
        } else {
            MaterialNoteItem(text: "Click a key to see what it does and change it.")
        }
    }

    @ViewBuilder private var layoutOptionsSection: some View {
        let labels = board.definition.layouts.labels ?? []
        if !labels.isEmpty, board.layoutOptions.count == labels.count {
            MaterialSettingsSection("Layout", footer: "Which of the board's key shapes your keymap is drawn with. This is stored on the keyboard and only changes the picture.") {
                ForEach(labels.indices, id: \.self) { i in
                    if labels[i].choices.isEmpty {
                        MaterialSwitchItem(labels[i].name, isOn: Binding(
                            get: { board.layoutOptions[i] != 0 },
                            set: { var o = board.layoutOptions; o[i] = $0 ? 1 : 0; board.setLayoutOptions(o) }))
                    } else {
                        MaterialMenuChoiceItem(title: labels[i].name, choices: labels[i].choices.indices.map { ($0, labels[i].choices[$0]) },
                                               selection: Binding(get: { board.layoutOptions[i] },
                                                                  set: { var o = board.layoutOptions; o[i] = $0; board.setLayoutOptions(o) }))
                    }
                }
            }
        }
    }

    private var safetySection: some View {
        MaterialSettingsSection("Keys safety copy",
                                footer: (board.backupURL.map { "A copy of every key was saved before your first change: \($0.lastPathComponent). " }
                                         ?? "Perch saves a copy of every key before your first change, so nothing is ever lost. ")
                                    + "These copies hold keys and knobs\(board.canEditNative ? " and native actions" : "") only, never macros. For a backup of everything (all your devices and settings), use Backup & Sync.") {
            SystemActionsBlock {
                MaterialButton(title: "Undo Last Change", systemImage: "arrow.uturn.backward", style: .tonal, size: .small) { board.undo() }.disabled(!board.canUndo)
                MaterialButton(title: "Save Keys to a File…", style: .tonal, size: .small) { KeyboardPictures.perform("keys.save-keys") { exportBackup() } }
                MaterialButton(title: "Restore Keys from a File…", style: .tonal, size: .small) { KeyboardPictures.perform("keys.restore-keys") { restore() } }
            }
            if let message { MaterialNoteItem(text: message) }
        }
    }

    private var savedLayoutsSection: some View {
        MaterialSettingsSection("Layout files (VIA format)",
                                footer: "A layout file is every layer's keys\(board.definition.encoderCount > 0 ? ", the knob" : "") and, if you choose, this keyboard's macros, in the file format VIA's own app uses, so it loads there too and a layout from VIA loads here.") {
            MaterialSwitchItem("Include this keyboard's macros in layout files",
                               supporting: (includeMacros ? "Macros are written out as text, so a file with them holds anything typed in them, passwords included. Keep it somewhere private."
                                                          : "Macros are left out when saving, and left as they are when loading.")
                                   + " This only covers the layout files you save or load here, and resets each time. Backup & Sync has its own, separate macro setting.",
                               isOn: $includeMacros)
            SystemActionsBlock {
                MaterialButton(title: "Save Layout…", style: .tonal, size: .small) { KeyboardPictures.perform("keys.save-layout") { saveLayout() } }
                MaterialButton(title: "Load Layout…", style: .tonal, size: .small) { KeyboardPictures.perform("keys.load-layout") { loadLayout() } }
            }
        }
    }

    private func saveLayout() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = board.layoutFileName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try board.layoutText(includeMacros: includeMacros).write(to: url, atomically: true, encoding: .utf8)
            let natives = board.nativeActions.count
            message = "Saved the layout to \(url.lastPathComponent)."
                + (natives > 0 ? " A VIA layout file cannot hold native actions, so the \(natives) key\(natives == 1 ? "" : "s") that hold one are in it as the keymap shows them. \"Save Keys to a File\" keeps the native actions." : "")
        } catch { message = "Could not save the layout: \(error.localizedDescription)" }
    }

    private func loadLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let warning = "This changes the keyboard's keys to match the file. Perch saves a backup of how they are now first. "
            + (includeMacros ? "The keyboard's macros will be replaced too." : "Its macros are left alone.")
            + (board.nativeActions.isEmpty ? "" : " A layout file has no native actions, so the keys that hold one keep it unless the file puts a different key there.")
        guard MaterialAlert.run(.confirmation("Load \(url.lastPathComponent) onto \(kind.title)?", message: warning, confirmTitle: "Load") {}) else { return }
        board.applyLayout(data, includeMacros: includeMacros) { result in
            switch result {
            case .success(let text): message = text
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(board.definition.name) keymap.json"
        if panel.runModal() == .OK, let url = panel.url {
            do { try board.exportBackup(to: url); message = "Saved." } catch { message = "Could not save: \(error.localizedDescription)" }
        }
    }

    private func restore() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url {
            do { let n = try board.restore(from: url); message = n == 0 ? "Nothing to change: the keyboard already matches." : "Restored \(n) keys." }
            catch { message = error.localizedDescription }
        }
    }
}

// MARK: - Picking a keycode

struct KeycodePicker: View {
    @ObservedObject var board: KeyboardBoard
    let layer: Int
    let row: Int
    let col: Int
    let current: UInt16
    /// When set, the chosen code goes here instead of onto a key (for the fields of a tap dance, combo and so on). The sheet it is in is titled by its caller.
    var onPick: ((UInt16) -> Void)?
    /// For a field that can hold a native action (a combo's output, a tap dance field): where it goes and what it holds now. Without these, a picker for a
    /// field of a dynamic entry offers keycodes only.
    var nativeTarget: Ergohaven.DynamicTarget?
    var currentNative: RMK.KeyAction?
    var onPickNative: ((RMK.KeyAction) -> Void)?
    let done: () -> Void

    private enum Tab: String, CaseIterable, Identifiable { case keys = "Keys", native = "Native"; var id: String { rawValue } }
    @State private var tab = ProcessInfo.processInfo.environment["PERCH_DEMO_PICKER_TAB"] == "native" ? Tab.native : Tab.keys
    @State private var search = ""
    @State private var hex = ""
    @State private var mods = QMKKeycode.Mods()
    @State private var base: UInt16 = 0x04
    @PerchTypeface private var interfaceFont

    private var groups: [QMKKeycode.Group] {
        QMKKeycode.groups(layers: board.keymap?.layers ?? 4, macros: board.macroCount,
                          custom: (board.definition.customKeycodes ?? []).map { ($0.name, $0.shortName, $0.title) }, naming: board.namingForLayer(layer),
                          tapDances: board.dynamicCounts?.tapDance ?? 0)
    }

    /// The Native tab: for a key of the keymap, when the keyboard takes native actions; for a field of an entry, when it says so for that field.
    private var showsNative: Bool {
        if onPick != nil { return onPickNative != nil && (nativeTarget.map { board.canEditDynamicNative($0) } ?? false) }
        return row >= 0 && board.canEditNative
    }
    private var nativeNow: RMK.KeyAction? { onPick != nil ? currentNative : board.nativeAction(layer: layer, row: row, col: col) }

    private func applyNative(_ action: RMK.KeyAction) {
        if let onPickNative { onPickNative(action); done(); return }
        board.setNativeAction(layer: layer, row: row, col: col, action: action)
        done()
    }

    /// `code` is what the key should do now. With the switch at macOS the keyboard swaps Option and Command, so the code stored is the swapped one.
    /// A code typed in hex is stored exactly as typed.
    private func apply(_ code: UInt16, raw: Bool = false) {
        if let onPick { onPick(code); done(); return }
        board.setKeyEverywhere(layer: layer, row: row, col: col, code: raw ? code : board.stored(code))
        done()
    }

    var body: some View {
        VStack(spacing: 0) {
            // The heading ("Layer 2, row 5 column 2", or the field of an entry) is the title of the sheet this is shown in.
            HStack(spacing: 12) {
                Text("Now: \(nativeNow?.label(naming: board.namingForLayer(layer)).main ?? board.label(current, layer: layer).main)")
                    .font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(.onSurfaceVariant))
                Spacer()
                if showsNative {
                    MaterialButtonGroup(label: "Show", items: Tab.allCases.map { MaterialButtonGroupItem(id: $0, title: $0.rawValue) },
                                        selected: Binding(get: { tab }, set: { if let t = $0 { tab = t } }))
                        .fixedSize()
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 10)
            if showsNative && tab == .native {
                ScrollView {
                    NativeActionPicker(board: board, layer: layer, current: nativeNow, forField: onPick != nil, pick: applyNative).padding(16)
                }
                if board.writesAreLocked { MaterialRowNote(text: "Unlock the keyboard first: a locked keyboard keeps its keys as they are.", warning: true).padding(.horizontal, 24).padding(.bottom, 6) }
            } else {
                MaterialTextField(text: $search, label: "Search keys", leadingSystemImage: "magnifyingglass").padding(.horizontal, 24)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(filtered) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.title).font(interfaceFont.materialFont(.titleSmall)).foregroundStyle(.material(.onSurfaceVariant))
                                    .accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64, maximum: 96), spacing: 6)], alignment: .leading, spacing: 6) {
                                    ForEach(group.items) { item in
                                        KeyChoiceButton(title: item.label, help: "\(item.detail)\n" + String(format: "0x%04X", item.code)) { apply(item.code) }
                                    }
                                }
                            }
                        }
                        if filtered.isEmpty {
                            Text("No key is called \"\(search)\". Try another word, or type its code below.").font(interfaceFont.materialFont(.bodyMedium))
                                .foregroundStyle(.material(.onSurfaceVariant))
                        }
                        if search.isEmpty { builders }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 16)
                }
            }
            Rectangle().fill(.material(.outlineVariant)).frame(height: 1)
            HStack(spacing: 10) {
                if !(showsNative && tab == .native) {
                    MaterialTextField(text: $hex, label: "Keycode in hex", placeholder: "for example 0x0106").frame(width: 240)
                    MaterialButton(title: "Use", style: .tonal, size: .small) { if let v = parsedHex { apply(v, raw: true) } }.disabled(parsedHex == nil)
                }
                Spacer()
                MaterialButton(title: "Cancel", style: .text, action: done).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 640, height: 560)       // the sheet around it adds the 64 point title row
    }

    private var filtered: [QMKKeycode.Group] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return groups }
        return groups.compactMap { g in
            let items = g.items.filter { $0.label.lowercased().contains(q) || $0.detail.lowercased().contains(q) }
            return items.isEmpty ? nil : QMKKeycode.Group(title: g.title, items: items)
        }
    }

    private var parsedHex: UInt16? {
        let t = hex.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "0x", with: "")
        return UInt16(t, radix: 16)
    }

    /// A key with modifiers held (Ctrl+C), or a key that does one thing on tap and another on hold.
    @ViewBuilder private var builders: some View {
        let keys = QMKKeycode.groups(layers: 1, macros: 0, custom: []).filter { ["Letters", "Numbers and symbols", "Editing", "Navigation", "Function keys"].contains($0.title) }.flatMap(\.items)
        VStack(alignment: .leading, spacing: 10) {
            Text("Build a combination").font(interfaceFont.materialFont(.titleSmall)).foregroundStyle(.material(.onSurfaceVariant)).accessibilityAddTraits(.isHeader)
            ChipFlow(spacing: 14, lineSpacing: 4) {
                KeyboardCheckItem(title: "⌃ Ctrl", isOn: bit(.control)); KeyboardCheckItem(title: "⇧ Shift", isOn: bit(.shift))
                KeyboardCheckItem(title: board.naming == .mac ? "⌥ Option" : "Alt", isOn: bit(.alt)); KeyboardCheckItem(title: board.naming == .mac ? "⌘ Command" : "Win", isOn: bit(.gui))
                KeyboardCheckItem(title: "Right-hand", isOn: bit(.right))
            }
            HStack(spacing: 10) {
                Text("Key").font(interfaceFont.materialFont(.bodyMedium)).accessibilityHidden(true)
                MaterialMenu(label: "Key", items: keys.map { MaterialMenuItem(id: $0.code, title: $0.label) }, selection: $base)
            }
            ChipFlow(spacing: 8, lineSpacing: 8) {
                MaterialButton(title: "Press together (\(QMKKeycode.label(QMKKeycode.wrap(base, with: mods), naming: board.naming).main))", style: .tonal, size: .small) {
                    apply(QMKKeycode.wrap(base, with: mods))
                }
                .disabled(mods.isEmpty).fixedSize()
                MaterialButton(title: "Tap for the key, hold for the modifier", style: .tonal, size: .small) { apply(QMKKeycode.modTap(base, hold: mods)) }
                    .disabled(mods.isEmpty).fixedSize()
            }
        }
    }

    private func bit(_ m: QMKKeycode.Mods) -> Binding<Bool> {
        Binding(get: { mods.contains(m) }, set: { if $0 { mods.insert(m) } else { mods.remove(m) } })
    }
}

/// One key to choose in a grid of keys (the key picker, a macro's key): an outlined Material button, small, named by what it shows, its detail as the
/// tooltip. One Tab stop each, as the grid always had.
struct KeyChoiceButton: View {
    let title: String
    var help: String = ""
    var isSelected = false
    let action: () -> Void

    var body: some View {
        MaterialButton(title: title, style: isSelected ? .tonal : .outlined, size: .extraSmall, shape: .square, action: action)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
            .help(help)
    }
}

/// Choose the picture on this keyboard's card: a photo of the real board, or Perch's drawing of its keys. The system's own menu behind a tonal button.
private struct CardPictureMenu: View {
    let kind: DeviceKind
    @ObservedObject var store: SettingsStore

    var body: some View {
        MaterialActionMenuButton(look: .tonal(title: "Card Picture", systemImage: "photo"), label: "Card picture for Home",
                                 entries: { [.item(id: "choose", title: "Choose Photo…")] + (kind.traits?.photo != nil ? [.item(id: "drawing", title: "Use the Drawing Instead")] : []) },
                                 choose: { id in
            if id == "choose" { KeyboardPictures.perform("keys.card-photo") { choose() } } else { KeyboardPictures.perform("keys.card-drawing") { clear() } }
        })
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a photo of your keyboard, ideally from above on a plain background."
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let prepared = PhotoPrep.prepared(data, mainViewOnly: false)
        guard let stored = DeviceRegistryStore.storePhoto(prepared, for: kind) else { return }
        let old = kind.traits?.photo
        store.update(kind) { $0.photo = stored }
        if old != stored { DeviceRegistryStore.removePhoto(named: old) }
    }

    private func clear() {
        let old = kind.traits?.photo
        store.update(kind) { $0.photo = nil }
        DeviceRegistryStore.removePhoto(named: old)
    }
}
