import AppKit
import RemapperCore
import SwiftUI

// The pieces Home is built from, in Material 3 Expressive: the quick tiles (large toggle buttons that change shape when on) and their grid, the hub
// cards (a segmented list whose leading shape morphs), their chips, the tonal attention cards, the Pause button and the bird mark. The numbers and
// roles are `HomeTileMetrics`, `HomeHubMetrics`, `HomeAttentionTone` and `HomeGreeting` in RemapperCore (HomeMaterial.swift, tested in
// HomeMaterialTests); this file draws them. docs/home-design.md has the layout.
//
// Keyboard: every control is one Tab stop with Material's focus ring. The tile grid and each hub card's chips are groups with roving focus: one
// stop for the group, the arrow keys move inside it (Up and Down by a row in the grid), Home and End go to the ends, Space or Return activates.

/// Lays its children out left to right and wraps them onto new lines, so chips never run off the edge.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    private func rows(_ subviews: Subviews, in width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.init(width: width.isFinite ? width : nil, height: nil))
            if x > 0, x + size.width > width { x = 0; y += lineHeight + lineSpacing; lineHeight = 0 }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: frames.isEmpty ? 0 : y + lineHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rows(subviews, in: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laid = rows(subviews, in: bounds.width)
        for (view, frame) in zip(subviews, laid.frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }
}

// MARK: - Roving focus

/// The keys a roving group answers, as moves (Left and Right swap in a right to left layout).
private func homeGridMove(_ key: KeyEquivalent, rtl: Bool) -> HomeGridFocus.Move? {
    switch key {
    case .leftArrow: return rtl ? .right : .left
    case .rightArrow: return rtl ? .left : .right
    case .upArrow: return .up
    case .downArrow: return .down
    case .home: return .first
    case .end: return .last
    default: return nil
    }
}

private extension View {
    /// One member of a roving group: focusable only while it holds the group's Tab stop, its focus handed to the Material chrome (which draws the
    /// ring), Space and Return run it.
    func homeRovingMember(index: Int, tabStop: Int?, focus: FocusState<Int?>.Binding, run: @escaping () -> Void) -> some View {
        self.focusable(false)
            .focusable(index == tabStop)
            .focused(focus, equals: index)
            .environment(\.materialFocused, focus.wrappedValue == index)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                guard press.key == .space || press.key == .return else { return .ignored }
                run()
                return .handled
            }
    }
}

// MARK: - Quick tiles

/// One tile's content and state, as the grid is given it.
struct QuickTileModel: Identifiable, Equatable {
    let action: HomeAction
    let on: Bool
    let line: String
    let working: Bool
    var id: String { action.id }
    var kind: HomeTileKind { action.kind == .act ? .act : (on ? .on : .off) }
}

/// The quick tiles: as many across as fit (`HomeTileMetrics.columns`), every tile in a row as tall as the tallest, never a horizontal scroll.
/// One Tab stop; the arrows move through it.
struct QuickActionGrid: View {
    let tiles: [QuickTileModel]
    let run: (QuickTileModel) -> Void
    @State private var width: CGFloat = 0
    @State private var roving: Int?
    @FocusState private var focused: Int?
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let columns = HomeTileMetrics.columns(forWidth: width)
        let stop = HomeGridFocus.tabStop(lastFocused: roving, count: tiles.count)
        let rows = stride(from: 0, to: tiles.count, by: columns).map { Array($0..<min($0 + columns, tiles.count)) }
        VStack(alignment: .leading, spacing: HomeTileMetrics.spacing) {
            ForEach(rows, id: \.first) { row in
                HStack(alignment: .top, spacing: HomeTileMetrics.spacing) {
                    ForEach(row, id: \.self) { index in
                        let tile = tiles[index]
                        QuickActionTile(tile: tile) { run(tile) }
                            .homeRovingMember(index: index, tabStop: stop, focus: $focused) { run(tile) }
                            .frame(maxHeight: .infinity)
                            .zIndex(focused == index ? 1 : 0)
                    }
                    ForEach(0..<(columns - row.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            guard let move = homeGridMove(press.key, rtl: layoutDirection == .rightToLeft), let from = focused ?? roving, !tiles.isEmpty else { return .ignored }
            let target = HomeGridFocus.target(from: from, move: move, count: tiles.count, columns: columns)
            roving = target
            DispatchQueue.main.async { focused = target }
            return .handled
        }
        .onChange(of: focused) { _, now in if let now { roving = now } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick actions")
    }
}

/// One quick tile: a toggle button (the filled toggle's chrome, `MaterialButtonChrome`, with the tile's own height and corners) with a symbol, a
/// title and a state line. Off it rests on surface container; on it is primary, the symbol fills, and the state line carries a tick as well as its
/// words, so "on" never depends on colour. The corner is the same modest one on and off (never a pill: a pill cut into the words); pressing tightens
/// it one step and it springs back. An action tile (Zoom, a workspace) looks like an off tile with a play mark, and is never lit. With Reduce Motion
/// the press does not change the shape and the symbol does not bounce; on and off still differ.
struct QuickActionTile: View {
    let tile: QuickTileModel
    let run: () -> Void
    var forcedState: MaterialForcedState?

    var body: some View {
        Button(action: run) { QuickTileLabel(tile: tile) }
            .buttonStyle(MaterialButtonChrome(style: .filled, size: HomeTileMetrics.size, shape: HomeTileMetrics.shape, destructive: false,
                                              selected: tile.kind == .on, forced: forcedState, minimumHeight: HomeTileMetrics.minimumHeight,
                                              corner: { selected, pressed, reduceMotion in
                                                  HomeTileMetrics.corner(kind: selected ? .on : .off, pressed: pressed, reduceMotion: reduceMotion)
                                              }))
            .modifier(QuickTileAccessibility(tile: tile))
    }
}

private struct QuickTileAccessibility: ViewModifier {
    let tile: QuickTileModel

    func body(content: Content) -> some View {
        let a = tile.action
        if a.kind == .toggle {
            // "Keep Awake, toggle button, on, until 5:00 pm".
            let state = tile.on ? "on" : "off"
            let detail = (tile.line == "On" || tile.line == "Off") ? "" : ", \(tile.line)"
            content
                .materialAccessibility(.toggle(label: a.title, isOn: tile.on))
                .accessibilityValue(tile.working ? "\(state), working" : state + detail)
                .accessibilityHint("Switches it \(tile.on ? "off" : "on")")
        } else {
            content
                .materialAccessibility(.button(label: a.title))
                .accessibilityValue(tile.working ? "Working" : tile.line)
                .accessibilityHint("Runs it")
        }
    }
}

private struct QuickTileLabel: View {
    let tile: QuickTileModel
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let roles = HomeTileMetrics.roles(tile.kind)
        let on = tile.kind == .on
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Group {
                    if tile.working {
                        ProgressView().controlSize(.small).tint(material.color(roles.icon))
                    } else {
                        Image(systemName: tile.action.symbol)
                            .font(.system(size: HomeTileMetrics.iconSize, weight: on ? .semibold : .regular))
                            .symbolVariant(on ? .fill : .none)
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                            .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? false : on)
                    }
                }
                .foregroundStyle(material.color(on ? roles.icon : HomeTileMetrics.offIcon))
                .frame(height: HomeTileMetrics.symbolRowHeight, alignment: .leading)
                Spacer(minLength: 0)
                if tile.kind == .act {
                    Image(systemName: "play.fill").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(material.color(HomeTileMetrics.playMark))
                        .frame(width: HomeTileMetrics.playMarkSize, height: HomeTileMetrics.playMarkSize)
                        .background(material.color(HomeTileMetrics.playMarkContainer), in: Circle())
                }
            }
            Spacer(minLength: HomeTileMetrics.rowSpace)
            Text(tile.action.title)
                .font(interfaceFont.materialFont(HomeTileMetrics.titleRole, emphasised: on))
                .foregroundStyle(material.color(roles.title))
                .lineLimit(HomeTileMetrics.titleLineLimit).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)) }
                Text(tile.working ? "Working" : tile.line).lineLimit(1).truncationMode(.tail)
            }
            .font(interfaceFont.materialFont(HomeTileMetrics.lineRole))
            .foregroundStyle(material.color(roles.line))
        }
        .padding(.leading, HomeTileMetrics.leadingSpace)
        .padding(.trailing, HomeTileMetrics.trailingSpace)
        .padding(.vertical, HomeTileMetrics.verticalSpace)
        .frame(maxWidth: .infinity, minHeight: HomeTileMetrics.minimumHeight, maxHeight: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? nil : PerchMotion.state, value: on)
    }
}

// MARK: - Attention

/// Something that needs a look, on a tonal container (`HomeAttentionTone`): the icon, the words, and the button that sorts it out. The words always
/// say what is wrong; the tone only backs them up.
struct AttentionCard: View {
    let symbol: String
    var tone: HomeAttentionTone = .conflict
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?
    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast
    @PerchTypeface private var interfaceFont
    @State private var width: CGFloat = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HomeAttentionTone.corner.radius(forHeight: 0), style: .continuous)
        let words = HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).frame(width: 28, height: 24)
            Text(text).font(interfaceFont.materialFont(.bodyLarge)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(material.color(tone.content))
        .accessibilityElement(children: .combine)      // one static text: macOS carries a static text's words as its value
        // The fix is the card's own: a filled pill in the card's pair turned round (`HomeAttentionTone.buttonContainer`).
        let button = Group { if let actionTitle, let action { AttentionFixButton(title: actionTitle, tone: tone, action: action).fixedSize() } }
        // Wide: the words wrap beside the button. Narrow (under 560, Perch's own): the button goes under the words.
        Group {
            if width == 0 || width >= 560 {
                HStack(alignment: .center, spacing: 16) { words; button }
            } else {
                VStack(alignment: .leading, spacing: 12) { words; HStack { Spacer(); button } }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding(.leading, 20).padding(.trailing, 16).padding(.vertical, 16)
        .background(material.color(tone.container), in: shape)
        .overlay { if contrast == .increased { shape.strokeBorder(material.color(.outline), lineWidth: 1) } }
        .accessibilityElement(children: .contain)
    }
}

/// The button on an attention card: a small filled Material button (40 tall, a pill that goes to the small corner while pressed, the label large
/// role, state layers, the focus ring, Space and Return) drawn in its card's own colours turned round, so it belongs to the card.
struct AttentionFixButton: View {
    let title: String
    let tone: HomeAttentionTone
    let action: () -> Void

    var body: some View {
        Button(action: action) { Color.clear.frame(width: 1, height: MaterialButtonMetrics.height(for: .small)) }
            .buttonStyle(MaterialStatefulButtonStyle { state in AttentionFixVisual(title: title, tone: tone, state: state) })
            .materialKeyboardActivation(action: action)
            .materialAccessibility(.button(label: title))
    }
}

private struct AttentionFixVisual: View {
    let title: String
    let tone: HomeAttentionTone
    let state: MaterialControlState
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let size = MaterialButtonSize.small
        let height = MaterialButtonMetrics.height(for: size)
        let corner = MaterialButtonMetrics.corner(shape: .round, size: size, pressed: state.pressed, reduceMotion: reduceMotion).radius(forHeight: height)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        Text(title)
            .font(interfaceFont.materialFont(MaterialButtonMetrics.textRole(for: size)))
            .foregroundStyle(material.color(tone.buttonLabel))
            .padding(.horizontal, MaterialButtonMetrics.horizontalPadding(for: size))
            .frame(minWidth: MaterialButtonMetrics.minimumWidth, minHeight: height)
            .background(material.color(tone.buttonContainer), in: shape)
            .overlay { shape.fill(material.color(tone.buttonLabel)).opacity(state.layerOpacity).allowsHitTesting(false) }
            .overlay {
                if state.focused {
                    RoundedRectangle(cornerRadius: corner + MaterialControlMetrics.ringPad, style: .continuous)
                        .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                        .padding(-MaterialControlMetrics.ringPad)
                }
            }
            .animation(reduceMotion ? nil : PerchMotion.morph, value: state.pressed)
            .materialEffects(.fastEffects, value: state.interaction)
    }
}

// MARK: - Hub cards

/// One of the three cards under "Your Perch": a segmented list item (`index` of `count`, so the outer ends get large corners and the inner ones
/// extra small) on the standard tier. The whole card is one button (an underlay that draws the surface, the state layer, the focus ring and the
/// leading shape, which goes from a rounded square to a circle while it is hovered, focused or pressed); the chips sit above it as a group of
/// their own, so a click on a chip opens that tool and a click anywhere else opens the hub.
struct HubRow: View {
    let title: String
    let symbol: String
    let status: String
    let chips: [HomeHubs.Chip]
    var more: String?
    var index = 0
    var count = 1
    let open: () -> Void
    let chipAction: (HomeHubs.Chip) -> (() -> Void)?
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        let pad = HomeHubMetrics.padding
        ZStack(alignment: .topLeading) {
            Button(action: open) { Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity) }
                .buttonStyle(MaterialStatefulButtonStyle { state in HubCardSurface(state: state, symbol: symbol, index: index, count: count) })
                .materialKeyboardActivation(action: open)
                .materialAccessibility(.button(label: "\(title). \(status)"))
                .accessibilityHint("Opens \(title)")

            HStack(alignment: .top, spacing: 16) {
                Color.clear.frame(width: HomeHubMetrics.iconContainerSize, height: HomeHubMetrics.iconContainerSize).allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(interfaceFont.materialFont(HomeHubMetrics.titleRole, emphasised: true)).foregroundStyle(material.color(.onSurface))
                        Text(status).font(interfaceFont.materialFont(HomeHubMetrics.statusRole)).foregroundStyle(material.color(.onSurfaceVariant))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    if !chips.isEmpty || more != nil { HubChipRow(title: title, chips: chips, more: more, chipAction: chipAction) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(material.color(.onSurfaceVariant))
                    .frame(height: HomeHubMetrics.iconContainerSize).allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(pad)
        }
        .accessibilityElement(children: .contain)
    }
}

/// The hub card's surface, drawn from the card button's state.
private struct HubCardSurface: View {
    let state: MaterialControlState
    let symbol: String
    let index: Int
    let count: Int
    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let corners = MaterialListMetrics.corners(index: index, count: count, selected: false)
        let top = corners.top.radius(forHeight: 0), bottom = corners.bottom.radius(forHeight: 0)
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top), style: .continuous)
        let active = state.interaction != .rest
        let side = HomeHubMetrics.iconContainerSize
        ZStack(alignment: .topLeading) {
            shape.fill(material.color(HomeHubMetrics.tier.role))
            shape.fill(material.color(.onSurface)).opacity(state.layerOpacity)
            if contrast == .increased { shape.strokeBorder(material.color(.outline), lineWidth: 1) }
            RoundedRectangle(cornerRadius: HomeHubMetrics.iconCorner(active: active, reduceMotion: reduceMotion).radius(forHeight: side), style: .continuous)
                .fill(material.color(HomeHubMetrics.iconContainer))
                .frame(width: side, height: side)
                .overlay {
                    Image(systemName: symbol).font(.system(size: HomeHubMetrics.iconSize)).foregroundStyle(material.color(HomeHubMetrics.icon))
                        .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? false : state.pressed)
                }
                .padding(HomeHubMetrics.padding)
            if state.focused {
                shape.inset(by: MaterialStateLayer.focusRingOffset)
                    .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? nil : PerchMotion.morph, value: active)
        .materialEffects(.fastEffects, value: state.interaction)
    }
}

/// A hub card's chips: one Tab stop, Left and Right (and Up and Down) move along them.
private struct HubChipRow: View {
    let title: String
    let chips: [HomeHubs.Chip]
    let more: String?
    let chipAction: (HomeHubs.Chip) -> (() -> Void)?
    @State private var roving: Int?
    @FocusState private var focused: Int?
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont

    var body: some View {
        let actions = chips.map(chipAction)
        let live = chips.indices.filter { actions[$0] != nil }      // the chips that are buttons, in order
        let stopPosition = HomeGridFocus.tabStop(lastFocused: roving.flatMap { live.firstIndex(of: $0) }, count: live.count)
        let stop = stopPosition.map { live[$0] }
        ChipFlow(spacing: 8, lineSpacing: 0) {       // the chips' 40 point hit areas already leave 8 between lines
            ForEach(chips.indices, id: \.self) { i in
                if let action = actions[i] {
                    HomeChip(chip: chips[i], action: action)
                        .homeRovingMember(index: i, tabStop: stop, focus: $focused, run: action)
                } else {
                    HomeChip(chip: chips[i], action: nil)
                }
            }
            if let more {
                Text(more).font(interfaceFont.materialFont(.labelLarge)).foregroundStyle(material.color(.onSurfaceVariant))
                    .frame(height: MaterialChipMetrics.hitHeight).padding(.horizontal, 4).allowsHitTesting(false)
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { press in
            guard let move = homeGridMove(press.key, rtl: layoutDirection == .rightToLeft), let from = focused.flatMap({ live.firstIndex(of: $0) }), !live.isEmpty else { return .ignored }
            let target = live[HomeGridFocus.target(from: from, move: move, count: live.count, columns: live.count)]
            roving = target
            DispatchQueue.main.async { focused = target }
            return .handled
        }
        .onChange(of: focused) { _, now in if let now { roving = now } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) shortcuts")
    }
}

/// A chip on a hub card, drawn as Material's assist chip (32 tall, small corners, an outline): the name, and for a connected device a dot and, where
/// known, its battery (in error under 20 percent, always with the percentage). A chip with an action is a button; one without is plain words.
struct HomeChip: View {
    let chip: HomeHubs.Chip
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) { Color.clear.frame(width: 1, height: MaterialChipMetrics.height) }
                .buttonStyle(MaterialStatefulButtonStyle(minimumHit: CGSize(width: 40, height: MaterialChipMetrics.hitHeight)) { state in
                    HomeChipVisual(chip: chip, state: state)
                })
                .materialAccessibility(.button(label: accessibility))
                .accessibilityHint("Opens it")
        } else {
            HomeChipVisual(chip: chip, state: MaterialControlState(interaction: .rest, disabled: false))
                .frame(minHeight: MaterialChipMetrics.hitHeight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibility)
        }
    }

    private var accessibility: String {
        var text = chip.text
        if chip.tone == .connected { text += ", connected" }
        if let pct = chip.battery { text += ", battery \(pct) percent" + (chip.charging ? ", charging" : "") }
        return text
    }
}

private struct HomeChipVisual: View {
    let chip: HomeHubs.Chip
    let state: MaterialControlState
    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast
    @PerchTypeface private var interfaceFont
    @MaterialReduceMotion private var reduceMotion

    var body: some View {
        let radius = (state.pressed && !reduceMotion ? MaterialCorner.extraSmall : MaterialChipMetrics.corner).radius(forHeight: MaterialChipMetrics.height)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let low = (chip.battery ?? 100) < 20
        HStack(spacing: 6) {
            if chip.tone == .connected { Circle().fill(material.color(HomeHubMetrics.connectedDot)).frame(width: 8, height: 8) }
            Text(chip.text).lineLimit(1).foregroundStyle(material.color(HomeHubMetrics.chipLabel))
            if let pct = chip.battery {
                Image(systemName: chip.charging ? "battery.100percent.bolt" : (low ? "battery.25percent" : "battery.75percent")).imageScale(.small)
                Text("\(pct)%").monospacedDigit()
            }
        }
        .font(interfaceFont.materialFont(MaterialChipMetrics.labelRole))
        .foregroundStyle(material.color(low ? HomeHubMetrics.lowBattery : HomeHubMetrics.chipIcon))
        .padding(.horizontal, 12)
        .frame(height: MaterialChipMetrics.height)
        .background(material.color(HomeHubMetrics.tier.role), in: shape)
        .overlay { shape.fill(material.color(.onSurface)).opacity(state.layerOpacity) }
        .overlay { shape.strokeBorder(material.color(contrast == .increased ? .outline : .outlineVariant), lineWidth: 1) }
        .overlay {
            if state.focused {
                RoundedRectangle(cornerRadius: radius + MaterialControlMetrics.ringPad, style: .continuous)
                    .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                    .padding(-MaterialControlMetrics.ringPad)
            }
        }
        .animation(reduceMotion ? nil : PerchMotion.morph, value: state.pressed)
        .materialEffects(.fastEffects, value: state.interaction)
    }
}

// MARK: - Header pieces

/// Pause Perch (every remap and effect) and resume it: the same thing as Pause Perch in the menu bar. Tonal while Perch runs; filled, with a play
/// symbol and "Resume Perch", while paused, so the state is in the words as well as the colour.
struct HomePauseButton: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let paused = HomeDemo.patched(AutomationService.shared.snapshot?())?.paused ?? false
            MaterialButton(title: paused ? "Resume Perch" : "Pause Perch", systemImage: paused ? "play.fill" : "pause.fill", style: paused ? .filled : .tonal, size: .small) {
                MainActor.assumeIsolated { _ = AutomationService.shared.execute?(AutomationInvocation(command: "perch.toggle")) }
            }
            .help(paused ? "Perch is paused: no button remaps or effects. Click to resume." : "Pause every button remap and effect for a moment.")
        }
    }
}

/// The bird: the app's own icon in a real app bundle; in a build run from the command line (no bundle, so the icon would be a folder) the bird symbol
/// in primary.
struct HomeMark: View {
    var size: CGFloat = 32
    @Environment(\.material) private var material

    var body: some View {
        Group {
            if Bundle.main.bundleURL.pathExtension == "app", let icon = NSApp.applicationIconImage { Image(nsImage: icon).resizable().interpolation(.high) }
            else {
                Image(systemName: "bird.fill").font(.system(size: size * 0.55, weight: .semibold)).foregroundStyle(material.color(.onPrimaryContainer))
                    .frame(width: size, height: size).background(material.color(.primaryContainer), in: Circle())
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
