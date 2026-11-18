import AppKit
import RemapperCore
import SwiftUI

// The Material 3 Expressive menu, as a pop-up picker: a pill button (Material's outlined menu button) showing the chosen item, which opens a list
// of items under it. The chosen item is on a tertiary container; the item under the pointer or the arrow keys has a state layer. Sizes, colours
// and the keyboard rules are in RemapperCore (MaterialOverlayControls.swift); where the list goes on screen is `MaterialPopupPlacement`.
//
// HOW IT IS BUILT. The list is drawn in its own small window (`MaterialPopupWindow`, a borderless panel attached to the window of the button), not
// over the page, so it is never clipped by a scroll view or the window's edge, flips above the button when there is no room below, and stays on
// the screen the button is on. The button is a custom control; the list is a custom control (not an NSMenu), because Material's look cannot be drawn
// into one. It is deliberately built like the system's pop-up: it takes keyboard focus when it opens, closes on a click outside, on Escape,
// on Tab and when the window moves or loses focus, and gives focus back to the window.
//
// Keyboard on the button: Space, Return, Down and Up open the list; typing letters chooses the first item starting with them WITHOUT opening it,
// as the system's pop-up button does. Keyboard in the list: Down and Up move the highlight (wrapping, skipping disabled items), Home and End go to the
// ends, Return or Space choose, Escape closes, typing letters moves the highlight to the first matching item (a repeated letter steps through the
// matches, a pause of a second starts again), a click chooses. The rules are `MaterialMenuLogic` and `MaterialTypeAhead`, tested.
// VoiceOver: the button is a button named for the picker, saying the chosen item as its value; the list is a group named for the picker whose
// value is the highlighted item (so it is spoken as the arrow keys move) and whose items are buttons, the chosen one selected. This is NOT the
// system's pop-up button role: there is no way to give a custom SwiftUI control that role and keep its press action, and wrapping the system
// picker would open the system's menu instead of this one. Say so to anyone who needs it to be.
// Reduce Motion: the list appears without scaling.

struct MaterialMenuItem<ID: Hashable & Sendable>: Identifiable {
    let id: ID
    let title: String
    var systemImage: String?
    var supporting: String?
    var isEnabled = true

    init(id: ID, title: String, systemImage: String? = nil, supporting: String? = nil, isEnabled: Bool = true) {
        self.id = id; self.title = title; self.systemImage = systemImage; self.supporting = supporting; self.isEnabled = isEnabled
    }
}

/// Holds the open list, so the closures that close it do not keep it alive.
@MainActor
final class MaterialPopupHolder {
    var window: MaterialPopupWindow?
    var lastClosed = Date.distantPast
    func close() { window?.close() }
}

struct MaterialMenu<ID: Hashable & Sendable>: View {
    /// What VoiceOver calls the picker ("Pointer speed").
    let label: String
    let items: [MaterialMenuItem<ID>]
    @Binding var selection: ID
    /// The button's width: its own (as wide as the longest item) when nil.
    var width: CGFloat?
    /// For pictures only: the button drawn in a state, and as open (see `MaterialForcedState`).
    var forcedState: MaterialForcedState?
    var forcedOpen = false

    init(label: String, items: [MaterialMenuItem<ID>], selection: Binding<ID>, width: CGFloat? = nil, forcedState: MaterialForcedState? = nil, forcedOpen: Bool = false) {
        self.label = label; self.items = items; _selection = selection; self.width = width; self.forcedState = forcedState; self.forcedOpen = forcedOpen
    }

    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool
    @State private var box = MaterialViewBox()
    @State private var holder = MaterialPopupHolder()
    @State private var isOpen = false
    @State private var typeAhead = MaterialTypeAhead()

    private var selectedTitle: String { items.first { $0.id == selection }?.title ?? "" }

    var body: some View {
        Button(action: open) { Color.clear.frame(height: MaterialMenuMetrics.anchorHeight) }
            .buttonStyle(MaterialStatefulButtonStyle(forced: forcedState, minimumHit: CGSize(width: 40, height: MaterialMenuMetrics.anchorHeight)) { state in
                anchorVisual(state)
            })
            .background(MaterialViewReader(box: box).allowsHitTesting(false))
            .materialKeyboardActivation(action: open)
            .focused($focused)
            .onKeyPress(keys: [.downArrow, .upArrow], phases: .down) { _ in open(); return .handled }
            .onKeyPress(phases: .down) { press in
                // Typing chooses without opening.
                guard !press.modifiers.contains(.command), !press.modifiers.contains(.control), typeAhead.isTypeable(press.characters, now: ProcessInfo.processInfo.systemUptime) else { return .ignored }
                let buffer = typeAhead.type(press.characters, now: ProcessInfo.processInfo.systemUptime)
                let current = items.firstIndex { $0.id == selection }
                if let i = MaterialTypeAhead.match(buffer: buffer, titles: items.map(\.title), enabled: items.map(\.isEnabled), from: current) { selection = items[i].id }
                return .handled
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(label)
            .accessibilityValue(selectedTitle)
            .accessibilityHint("Opens a list of choices")
            .accessibilityAddTraits(.isButton)
            .onDisappear { holder.close() }
    }

    private func anchorVisual(_ state: MaterialControlState) -> some View {
        let colours = MaterialMenuMetrics.anchorColours(interaction: state.interaction, open: isOpen || forcedOpen, disabled: state.disabled)
        let shape = Capsule()
        let edge: CGFloat = (contrast == .increased && !state.disabled ? 1.5 : 1) * MaterialMenuMetrics.anchorOutlineWidth
        return HStack(spacing: 8) {
            Text(selectedTitle)
                .font(interfaceFont.materialFont(MaterialMenuMetrics.anchorLabelRole))
                .foregroundStyle(material.color(colours.label))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.down")
                .font(.system(size: MaterialMenuMetrics.anchorTrailingIconSize - 4, weight: .semibold))
                .foregroundStyle(material.color(colours.icon))
                .rotationEffect(.degrees(isOpen || forcedOpen ? 180 : 0))
                .frame(width: MaterialMenuMetrics.anchorTrailingIconSize, height: MaterialMenuMetrics.anchorTrailingIconSize)
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(width: width, height: MaterialMenuMetrics.anchorHeight)
        .frame(minWidth: width == nil ? 120 : nil)
        .background(shape.fill(material.color(colours.layer)).opacity(state.layerOpacity))
        .overlay { RoundedRectangle(cornerRadius: MaterialMenuMetrics.anchorHeight / 2, style: .circular).strokeBorder(material.color(colours.outline), lineWidth: edge) }
        .overlay { if state.focused { MaterialFocusRing(shape: RoundedRectangle(cornerRadius: MaterialMenuMetrics.anchorHeight / 2 + MaterialControlMetrics.ringPad, style: .circular)) } }
        .animation(PerchMotion.animation(.fastEffects), value: isOpen)
        .materialEffects(.fastEffects, value: state.interaction)
    }

    // MARK: Opening

    private func open() {
        guard enabled, holder.window == nil, Date().timeIntervalSince(holder.lastClosed) > 0.2,
              let parent = box.window, let anchor = box.screenFrame else { return }
        let scheme = material, dark = colorScheme, increased = contrast
        let titles = items
        let current = selection
        let currentLabel = label
        let holder = holder
        func content(_ choose: @escaping (ID) -> Void, _ close: @escaping () -> Void) -> AnyView {
            AnyView(MaterialMenuPopup(items: titles, selection: current, label: currentLabel, onChoose: choose, onClose: close)
                .padding(MaterialMenuPopupMetrics.shadowInset)
                .environment(\.colorScheme, dark)
                .environment(\._colorSchemeContrast, increased == .increased ? .increased : .standard)
                .perchWindowRoot(scheme: scheme, fillsSurface: false))
        }
        // The size it wants: as wide as its widest item (a menu is at least as wide as its button) and as tall as its items.
        let probe = NSHostingView(rootView: content({ _ in }, {}).fixedSize())      // `content` has perchWindowRoot(scheme:) on it
        let ideal = probe.fittingSize
        let inset = MaterialMenuPopupMetrics.shadowInset
        let menuWidth = MaterialMenuMetrics.width(content: ideal.width - 2 * inset, anchor: anchor.width)
        let size = CGSize(width: menuWidth + 2 * inset, height: ideal.height)
        isOpen = true
        let popup = MaterialPopupWindow(content: content({ id in
            selection = id
            holder.close()
        }, { holder.close() }), size: size, anchor: anchor, parent: parent, takesKey: true, gap: MaterialMenuMetrics.anchorGap - inset) {
            holder.window = nil
            holder.lastClosed = Date()
            isOpen = false
            // Once the list's window has gone, so the anchor's focus is not set while the key window is changing.
            DispatchQueue.main.async { focused = true }
        }
        holder.window = popup
    }
}

enum MaterialMenuPopupMetrics {
    /// Room around the list inside its window for the elevation shadow to draw in.
    static let shadowInset: CGFloat = 12
}

/// The list: the items in a raised container. Drawn by the window above, and on its own for pictures and checks.
struct MaterialMenuPopup<ID: Hashable & Sendable>: View {
    let items: [MaterialMenuItem<ID>]
    let selection: ID?
    let label: String
    let onChoose: (ID) -> Void
    let onClose: () -> Void
    /// For pictures only: the highlighted item and whether it is the keyboard's (a ring) or the pointer's (a hover layer).
    var forcedHighlight: Int?
    var forcedKeyboard = true
    /// For pictures only: no focus is taken.
    var takesFocus = true

    init(items: [MaterialMenuItem<ID>], selection: ID?, label: String, forcedHighlight: Int? = nil, forcedKeyboard: Bool = true, takesFocus: Bool = true,
         onChoose: @escaping (ID) -> Void = { _ in }, onClose: @escaping () -> Void = {}) {
        self.items = items; self.selection = selection; self.label = label; self.forcedHighlight = forcedHighlight
        self.forcedKeyboard = forcedKeyboard; self.takesFocus = takesFocus; self.onChoose = onChoose; self.onClose = onClose
    }

    @Environment(\.material) private var material
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var highlighted: Int?
    @State private var keyboardDriven = true
    @State private var typeAhead = MaterialTypeAhead()

    private var enabledFlags: [Bool] { items.map(\.isEnabled) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MaterialMenuMetrics.containerCorner.radius(forHeight: 0), style: .circular)
        let highlight = forcedHighlight ?? highlighted
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: MaterialMenuMetrics.itemGap) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        MaterialMenuRow(item: item, selected: item.id == selection, index: index, count: items.count,
                                        forced: highlight == index && (forcedHighlight != nil ? forcedKeyboard : keyboardDriven) ? .focus : nil) {
                            if item.isEnabled { onChoose(item.id) }
                        }
                        .id(index)
                        .onContinuousHover { phase in
                            // Only a real movement of the pointer takes the highlight, so a list scrolling under a resting pointer does not.
                            if case .active = phase, item.isEnabled, highlighted != index { highlighted = index; keyboardDriven = false }
                        }
                    }
                }
                .padding(MaterialMenuMetrics.containerPadding)
            }
            .onChange(of: highlighted) { _, now in
                if let now { proxy.scrollTo(now) }
            }
        }
        .background(shape.fill(material.color(MaterialMenuMetrics.container)))
        .clipShape(shape)
        .overlay { if contrast == .increased { shape.strokeBorder(material.color(PerchRoles.strongEdge), lineWidth: 1.5) } }
        .materialElevation(MaterialMenuMetrics.elevation)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in handle(press) }
        .onAppear {
            highlighted = MaterialMenuLogic.initialHighlight(selected: items.firstIndex { $0.id == selection }, enabled: enabledFlags)
            guard takesFocus else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { focused = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue(highlight.flatMap { items.indices.contains($0) ? items[$0].title : nil } ?? "")
    }

    private func handle(_ press: SwiftUI.KeyPress) -> SwiftUI.KeyPress.Result {
        let key: MaterialMenuLogic.Key?
        switch press.key {
        case .downArrow: key = .down
        case .upArrow: key = .up
        case .home: key = .home
        case .end: key = .end
        case .return: key = .return
        case .escape: key = .escape
        case .tab: key = .tab
        case .space: key = typeAhead.isActive(now: ProcessInfo.processInfo.systemUptime) ? nil : .space
        default: key = nil
        }
        if let key {
            switch MaterialMenuLogic.action(for: key, highlight: highlighted, enabled: enabledFlags) {
            case .highlight(let i): highlighted = i; keyboardDriven = true; return .handled
            case .choose(let i): onChoose(items[i].id); return .handled
            case .close: onClose(); return .handled
            case .ignore: return key == .return || key == .space ? .handled : .ignored
            }
        }
        // Typing.
        guard !press.modifiers.contains(.command), !press.modifiers.contains(.control), typeAhead.isTypeable(press.characters, now: ProcessInfo.processInfo.systemUptime) else { return .ignored }
        let buffer = typeAhead.type(press.characters, now: ProcessInfo.processInfo.systemUptime)
        if let i = MaterialTypeAhead.match(buffer: buffer, titles: items.map(\.title), enabled: enabledFlags, from: highlighted) {
            highlighted = i; keyboardDriven = true
        }
        return .handled
    }
}

/// One item of the list.
private struct MaterialMenuRow<ID: Hashable & Sendable>: View {
    let item: MaterialMenuItem<ID>
    let selected: Bool
    let index: Int
    let count: Int
    let forced: MaterialForcedState?
    let action: () -> Void

    var body: some View {
        Button(action: action) { Color.clear.frame(height: MaterialMenuMetrics.itemHeight) }
            .buttonStyle(MaterialStatefulButtonStyle(forced: forced, minimumHit: CGSize(width: 40, height: MaterialMenuMetrics.itemHeight)) { state in
                MaterialMenuRowVisual(item: item, selected: selected, index: index, count: count, state: state)
            })
            .focusable(false)
            .disabled(!item.isEnabled)
            .materialAccessibility(.groupMember(label: item.title, selected: selected, mode: .single, enabled: item.isEnabled))
            .modifier(MenuSupportingValue(supporting: item.supporting))
    }

    private struct MenuSupportingValue: ViewModifier {
        let supporting: String?
        func body(content: Content) -> some View {
            if let supporting { content.accessibilityValue(supporting) } else { content }
        }
    }
}

private struct MaterialMenuRowVisual<ID: Hashable & Sendable>: View {
    let item: MaterialMenuItem<ID>
    let selected: Bool
    let index: Int
    let count: Int
    let state: MaterialControlState

    @Environment(\.material) private var material
    @Environment(\.interfaceFont) private var interfaceFont

    var body: some View {
        let colours = MaterialMenuMetrics.itemColours(selected: selected)
        let corners = MaterialMenuMetrics.corners(index: index, count: count, selected: selected)
        let height = MaterialMenuMetrics.itemHeight
        let top = corners.top.radius(forHeight: height), bottom = corners.bottom.radius(forHeight: height)
        let shape = UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top), style: .circular)
        let dim = MaterialPaint.disabledContent
        HStack(spacing: MaterialMenuMetrics.itemBetweenSpace) {
            if let systemImage = item.systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: MaterialMenuMetrics.iconSize - 4))
                    .foregroundStyle(material.color(colours.icon).opacity(state.disabled ? dim : 1))
                    .frame(width: MaterialMenuMetrics.iconSize, height: MaterialMenuMetrics.iconSize)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .font(interfaceFont.materialFont(MaterialMenuMetrics.labelRole))
                    .foregroundStyle(material.color(colours.label).opacity(state.disabled ? dim : 1))
                    .lineLimit(1)
                if let supporting = item.supporting {
                    Text(supporting)
                        .font(interfaceFont.materialFont(MaterialMenuMetrics.supportingRole))
                        .foregroundStyle(material.color(colours.supporting).opacity(state.disabled ? dim : 1))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, MaterialMenuMetrics.itemLeadingSpace)
        .padding(.trailing, MaterialMenuMetrics.itemTrailingSpace)
        .padding(.vertical, MaterialMenuMetrics.itemVerticalSpace)
        .frame(minHeight: height)
        .background(shape.fill(colours.container.map { material.color($0) } ?? .clear))
        .overlay { shape.fill(material.color(colours.layer)).opacity(state.layerOpacity).allowsHitTesting(false) }
        .overlay {
            // The keyboard highlight is drawn inside the item, so it does not run into the next one (Material's inner focus offset).
            if state.focused {
                shape.inset(by: MaterialStateLayer.focusRingOffset)
                    .strokeBorder(material.color(PerchRoles.focusRing), lineWidth: MaterialStateLayer.focusRingThickness)
                    .allowsHitTesting(false)
            }
        }
        .materialEffects(.fastEffects, value: state.interaction)
    }
}
