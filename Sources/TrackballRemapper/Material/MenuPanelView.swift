import AppKit
import Combine
import RemapperCore
import SwiftUI

// The menu bar panel's content (Task 16): the rows of `MenuPanelModel` for the page `MenuPanelNavigation` says is open, and a footer with Settings… and
// Quit Perch. The host (`MenuPanelHost`) holds the model and the page and hands a row's action to the app; `MenuBarPanel.swift` puts it in a panel.
//
// Keyboard: the rows are ONE Tab stop with roving focus (Up and Down move and wrap, Home and End go to the ends, Right opens a page, Left goes back,
// Space and Return use the row); Tab then reaches Settings… and Quit Perch, and comes round to the rows again. Escape goes back one level, then closes.
// Focus stays on the same row while the state changes under it (a row is identified by its id, never swapped by state), moves to the Back row when a
// page opens and back to the row that opened it when the page closes. VoiceOver: a switch row is a switch with its value, a sound device is a selected
// button in a group named for the choice, a page row says it opens a page, the Back row is named "Back from" the page.

@MainActor
final class MenuPanelHost: ObservableObject {
    @Published private(set) var model: MenuPanelModel
    @Published private(set) var navigation = MenuPanelNavigation()
    /// A row the view should give keyboard focus to (set on opening, on a page change and when the focused row goes away).
    @Published var focusRequest: FocusRequest?
    /// The tallest the panel may be on the display it opens on.
    @Published var maxHeight: CGFloat = 900
    /// The size the content wants, reported by the view (the panel follows it).
    @Published var contentSize: CGSize = .zero

    struct FocusRequest: Equatable {
        let id: String
        let serial: Int
    }

    /// The row with keyboard focus, as the view reports it.
    var focused: String?
    let perform: (MenuPanelAction) -> Void
    let appIcon: (Int32) -> NSImage?
    /// Closes the panel (set by the panel's controller); true when Escape asked.
    var requestClose: (_ byEscape: Bool) -> Void = { _ in }
    private var serial = 0

    init(model: MenuPanelModel, perform: @escaping (MenuPanelAction) -> Void, appIcon: @escaping (Int32) -> NSImage? = { _ in nil }) {
        self.model = model; self.perform = perform; self.appIcon = appIcon
    }

    /// The rows in the list: the page shown, without Settings… and Quit Perch (the footer's two buttons, always there).
    var sections: [MenuPanelSection] { navigation.sections(in: model).filter { $0.id != Self.footerSection } }
    static let footerSection = "app"

    func requestFocus(_ id: String?) {
        guard let id else { return }
        serial += 1
        focusRequest = FocusRequest(id: id, serial: serial)
    }

    /// Back to the top level, focus on the first row: how the panel is each time it opens.
    func reset() {
        navigation = MenuPanelNavigation()
        requestFocus(MenuPanelFocus.stops(in: sections).first)
    }

    /// New state. Nothing is redrawn when nothing changed; a page that went falls back to its parent; a focused row that went hands focus to its neighbour.
    func update(_ new: MenuPanelModel) {
        guard new != model else { return }
        let before = MenuPanelFocus.stops(in: sections)
        model = new
        if let moved = navigation.reconcile(with: new) {
            requestFocus(moved)
            return
        }
        let after = MenuPanelFocus.stops(in: sections)
        if let focused, !after.contains(focused) { requestFocus(MenuPanelFocus.survivor(focused, before: before, after: after)) }
    }

    /// A row was used (a click, Space, Return or VoiceOver's press).
    func activate(_ row: MenuPanelRow) {
        switch row.kind {
        case .page: open(row.id)
        case .back: back()
        default:
            guard let action = model.activate(row.id) else { return }
            if action.closesPanel { requestClose(false) }
            perform(action)
        }
    }

    func open(_ id: String) {
        guard navigation.open(id, in: model) else { return }
        requestFocus(navigation.focusOnOpen(in: model))
    }

    func back() { requestFocus(navigation.back()) }

    /// Escape: back one level, or close at the top.
    func escape() {
        switch navigation.escape() {
        case .back(let focus): requestFocus(focus)
        case .close: requestClose(true)
        }
    }
}

struct MenuPanelView: View {
    @ObservedObject var host: MenuPanelHost
    /// For pictures only: the row drawn as if it had keyboard focus.
    var pictureFocus: String?

    @FocusState private var focused: String?
    @State private var roving: String?
    @State private var listHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    @Environment(\.material) private var material
    @Environment(\.layoutDirection) private var layoutDirection
    @MaterialReduceMotion private var reduceMotion
    @PerchTypeface private var interfaceFont

    var body: some View {
        let sections = host.sections
        let stops = MenuPanelFocus.stops(in: sections)
        let stop = roving.flatMap { stops.contains($0) ? $0 : nil } ?? stops.first
        let page = host.navigation.path.joined(separator: "/")
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    rows(sections, stop: stop)
                        .padding(MenuPanelMetrics.padding)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .scrollIndicators(.automatic)
                .frame(height: max(1, min(listHeight, max(160, host.maxHeight - footerHeight))))
                .id(page)       // each page is its own scroll view: a new page starts at its top, a redraw of the same page keeps its place
                .transition(reduceMotion ? .identity : .asymmetric(insertion: .move(edge: layoutDirection == .rightToLeft ? .leading : .trailing).combined(with: .opacity),
                                                                   removal: .opacity))
                .onChange(of: focused) { _, now in
                    if let now { roving = now; host.focused = now; proxy.scrollTo(now) } else { host.focused = nil }
                }
            }
            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
        .frame(width: MenuPanelMetrics.width)
        .background(material.color(MenuPanelMetrics.container))
        .clipShape(RoundedRectangle(cornerRadius: MenuPanelMetrics.corner.radius(forHeight: 400), style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: page)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { host.contentSize = $0 }
        .onChange(of: host.focusRequest) { _, request in
            guard let request else { return }
            roving = request.id
            // After the new page (or the row's new place) has been drawn as the Tab stop.
            DispatchQueue.main.async { focused = request.id }
        }
        .onAppear { if let request = host.focusRequest { roving = request.id; DispatchQueue.main.async { focused = request.id } } }
        .onKeyPress(.escape) { host.escape(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Perch menu")
    }

    // MARK: Rows

    private func rows(_ sections: [MenuPanelSection], stop: String?) -> some View {
        VStack(alignment: .leading, spacing: MenuPanelMetrics.sectionGap) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 0) {
                    if let title = section.title {
                        Text(title)
                            .font(interfaceFont.materialFont(MenuPanelMetrics.sectionTitleRole))
                            .foregroundStyle(material.color(.onSurfaceVariant))
                            .padding(.horizontal, MenuPanelMetrics.leadingSpace).padding(.top, 4).padding(.bottom, 4)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.rows) { row in rowView(row, stop: stop).id(row.id) }
                }
                .modifier(SectionGroup(title: section.title))
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .home, .end, .leftArrow, .rightArrow]) { press in key(press.key, in: sections) }
    }

    @ViewBuilder private func rowView(_ row: MenuPanelRow, stop: String?) -> some View {
        if row.kind.isInteractive {
            MenuPanelRowButton(row: row, host: host, isStop: row.id == stop && row.isEnabled, focused: $focused, pictureFocus: pictureFocus == row.id)
        } else {
            MenuPanelRowVisual(row: row, state: MaterialControlState(interaction: .rest, disabled: false), icon: row.appIcon.flatMap(host.appIcon))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(row.id == "header" ? .isHeader : [])
        }
    }

    private func key(_ key: KeyEquivalent, in sections: [MenuPanelSection]) -> SwiftUI.KeyPress.Result {
        let rtl = layoutDirection == .rightToLeft
        let current = focused ?? roving
        let step: MenuPanelFocus.Step
        switch key {
        case .upArrow: step = .previous
        case .downArrow: step = .next
        case .home: step = .first
        case .end: step = .last
        case .rightArrow, .leftArrow:
            let forward = (key == .rightArrow) != rtl
            if forward, let id = current, let row = sections.flatMap(\.rows).first(where: { $0.id == id }), row.kind.isPage, row.isEnabled { host.open(id); return .handled }
            if !forward, !host.navigation.path.isEmpty { host.back(); return .handled }
            return .ignored
        default: return .ignored
        }
        guard let target = MenuPanelFocus.move(from: current, step, in: sections) else { return .ignored }
        roving = target
        DispatchQueue.main.async { focused = target }
        return .handled
    }

    // MARK: Footer

    private var footer: some View {
        let settings = host.model.row(id: "settings"), quit = host.model.row(id: "quit")
        return HStack(spacing: 8) {
            if let settings {
                MaterialButton(title: settings.title, systemImage: settings.systemImage, style: .tonal, size: .small) { host.activate(settings) }
                    .keyboardShortcut(",", modifiers: .command)
                    .accessibilityHint("Keyboard shortcut Command-Comma")
                    .fixedSize()
                if let hint = settings.shortcutHint {
                    Text(hint).font(interfaceFont.materialFont(MenuPanelMetrics.hintRole)).foregroundStyle(material.color(.onSurfaceVariant)).accessibilityHidden(true)
                }
            }
            Spacer(minLength: 8)
            if let quit {
                MaterialButton(title: quit.title, systemImage: quit.systemImage, style: .text, size: .small) { host.activate(quit) }.fixedSize()
            }
        }
        .padding(.horizontal, MenuPanelMetrics.padding + 4)
        .padding(.vertical, MenuPanelMetrics.padding)
        .background(material.color(MenuPanelMetrics.container))
    }

    private struct SectionGroup: ViewModifier {
        let title: String?
        func body(content: Content) -> some View {
            if let title { content.accessibilityElement(children: .contain).accessibilityLabel(title) } else { content }
        }
    }
}

/// One row that can be used: a Button drawn by `MenuPanelRowVisual`, a member of the rows' single Tab stop, with what VoiceOver needs for its kind.
private struct MenuPanelRowButton: View {
    let row: MenuPanelRow
    @ObservedObject var host: MenuPanelHost
    let isStop: Bool
    var focused: FocusState<String?>.Binding
    let pictureFocus: Bool

    var body: some View {
        let use = { host.activate(row) }
        let isFocused = focused.wrappedValue == row.id
        Button(action: use) { Color.clear.frame(height: MenuPanelMetrics.height(of: row)) }
            .buttonStyle(MaterialStatefulButtonStyle(forced: pictureFocus ? .focus : nil,
                                                     minimumHit: CGSize(width: 40, height: MenuPanelMetrics.rowHeight)) { state in
                MenuPanelRowVisual(row: row, state: state, icon: row.appIcon.flatMap(host.appIcon))
            })
            .disabled(!row.isEnabled)
            .focusable(false)
            .focusable(isStop)
            .focused(focused, equals: row.id)
            .environment(\.materialFocused, isFocused)
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                guard press.key == .space || press.key == .return, row.isEnabled else { return .ignored }
                use()
                return .handled
            }
            .modifier(RowAccessibility(row: row, use: use))
            .modifier(Tooltip(text: row.help))
    }
}

/// The pointer's help tag, only when the row has one (an empty `.help` would wipe the VoiceOver hint).
private struct Tooltip: ViewModifier {
    let text: String?
    func body(content: Content) -> some View { if let text { content.help(text) } else { content } }
}

/// What VoiceOver hears for each kind of row. The name always holds the words the row shows (Label in Name); `accessibilityIdentifier` is the shown words,
/// so the check can compare the two.
private struct RowAccessibility: ViewModifier {
    let row: MenuPanelRow
    let use: () -> Void

    func body(content: Content) -> some View {
        switch row.kind {
        case .toggle(let on):
            content
                .accessibilityRepresentation {
                    Toggle(row.title, isOn: Binding(get: { on }, set: { _ in use() })).toggleStyle(.switch).labelsHidden().disabled(!row.isEnabled)
                        .accessibilityLabel(row.title)
                        .accessibilityHint(row.help ?? (row.shortcutHint.map { "Keyboard shortcut \($0)" } ?? ""))
                        .accessibilityIdentifier(row.title)
                }
        case .choice(let selected):
            content
                .materialAccessibility(.groupMember(label: row.title, selected: selected, mode: .single, enabled: row.isEnabled))
                .accessibilityIdentifier(row.title)
        case .page:
            content
                .materialAccessibility(.button(label: row.title, enabled: row.isEnabled))
                .accessibilityValue(row.detail ?? "")
                .accessibilityHint("Opens a page")
                .accessibilityIdentifier(row.title)
        case .back:
            content
                .materialAccessibility(.button(label: "Back from \(row.title)"))
                .accessibilityHint("Goes back one page")
                .accessibilityIdentifier(row.title)
        case .action, .info:
            content
                .materialAccessibility(.button(label: row.title, enabled: row.isEnabled))
                .accessibilityHint(row.help ?? (row.shortcutHint.map { "Keyboard shortcut \($0)" } ?? ""))
                .accessibilityIdentifier(row.title)
        }
    }
}

/// How a row looks: its leading icon (or an app's own icon, or a check for the chosen device), its words and second line, a shortcut hint, and at the end
/// a switch (on or off), a check (chosen) or a chevron (a page). Filled rows (the header, the Back row, a chosen device) draw their own container.
struct MenuPanelRowVisual: View {
    let row: MenuPanelRow
    let state: MaterialControlState
    var icon: NSImage?

    @Environment(\.material) private var material
    @PerchTypeface private var interfaceFont
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let style = MenuPanelMetrics.style(of: row)
        let c = MenuPanelMetrics.colours(style)
        let shape = RoundedRectangle(cornerRadius: MenuPanelMetrics.rowCorner.radius(forHeight: MenuPanelMetrics.rowHeight), style: .continuous)
        let emphasised = style == .header || style == .back
        HStack(spacing: row.id == "header" ? 0 : MenuPanelMetrics.betweenSpace) {
            leading(c)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(interfaceFont.materialFont(style == .header ? MenuPanelMetrics.headerRole : MenuPanelMetrics.labelRole, emphasised: emphasised))
                    .foregroundStyle(material.color(c.label))
                    // Two lines at the default size; three once the text is larger (Task 17: at the largest size a warning row lost its last words).
                    .lineLimit(row.kind == .choice(true) || row.kind == .choice(false) || emphasised ? 1 : (textSize > .large ? 3 : 2))
                    .truncationMode(.tail)
                if let detail = row.detail {
                    Text(detail).font(interfaceFont.materialFont(MenuPanelMetrics.supportingRole)).foregroundStyle(material.color(c.supporting)).lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let hint = row.shortcutHint {
                Text(hint).font(interfaceFont.materialFont(MenuPanelMetrics.hintRole)).foregroundStyle(material.color(c.hint)).fixedSize()
            }
            trailing(c)
        }
        .opacity(state.disabled ? MaterialPaint.disabledContent : 1)
        .padding(.leading, MenuPanelMetrics.leadingSpace)
        .padding(.trailing, MenuPanelMetrics.trailingSpace)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: MenuPanelMetrics.height(of: row), alignment: .leading)
        .background { if c.fills { shape.fill(material.color(c.container)) } }
        .overlay { shape.fill(material.color(c.layer)).opacity(state.layerOpacity).allowsHitTesting(false) }
        .overlay {
            if state.focused {
                shape.inset(by: MaterialStateLayer.focusRingOffset)
                    .strokeBorder(material.color(c.ring), lineWidth: MaterialStateLayer.focusRingThickness)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(shape)
        .materialEffects(.fastEffects, value: state.interaction)
    }

    @ViewBuilder private func leading(_ c: MenuPanelMetrics.Colours) -> some View {
        Group {
            if row.id == "header" {
                EmptyView()
            } else if let icon {
                Image(nsImage: icon).resizable().interpolation(.high).frame(width: MenuPanelMetrics.iconSize, height: MenuPanelMetrics.iconSize)
            } else if case .choice(let chosen) = row.kind {
                Image(systemName: chosen ? "checkmark" : "speaker.wave.2").font(.system(size: 15, weight: chosen ? .semibold : .regular))
                    .foregroundStyle(material.color(c.icon)).opacity(chosen ? 1 : 0)
            } else if let symbol = row.systemImage {
                Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(material.color(c.icon))
            } else {
                Color.clear
            }
        }
        .frame(width: row.id == "header" ? 0 : MenuPanelMetrics.iconSize, height: MenuPanelMetrics.iconSize)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func trailing(_ c: MenuPanelMetrics.Colours) -> some View {
        switch row.kind {
        case .toggle(let on):
            // The switch is drawn only: the row is the control (one Tab stop, one press).
            MaterialSwitchVisual(isOn: on, icons: nil, state: MaterialControlState(interaction: .rest, disabled: state.disabled))
                .scaleEffect(0.75)
                .frame(width: MaterialSwitchMetrics.trackWidth * 0.75, height: MaterialSwitchMetrics.trackHeight * 0.75)
                .accessibilityHidden(true)
        case .page:
            Image(systemName: "chevron.forward").font(.system(size: 12, weight: .semibold)).foregroundStyle(material.color(c.icon)).accessibilityHidden(true)
        default:
            EmptyView()
        }
    }
}
