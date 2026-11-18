import AppKit
import RemapperCore
import SwiftUI

/// Command-K: the Material 3 Expressive search view over the settings window, to find any page, setting, command, workspace or device. Type to
/// narrow it; the arrow keys move through the results, Return goes, Esc closes. It is `MaterialSearchView` (the docked view: its field, divider and
/// container) holding the palette's own rows, empty state and key hints. The matching and ranking are pure and tested (`SearchEngine`); this is only
/// the look and the keys.
///
/// Keyboard: the field is the only Tab stop and keeps focus (Tab and Shift-Tab stay in it), because the view is drawn over the whole shell and nothing
/// behind it may take focus while it is open. VoiceOver: a modal group; the results are buttons that say which is selected.
struct SearchPalette: View {
    let entries: [SearchEntry]
    /// What was in the field when it opened (the pictures use it).
    var initialQuery = ""
    /// False for pictures: the field takes no focus.
    var takesFocus = true
    let choose: (SearchEntry) -> Void
    let close: () -> Void

    @State private var query = ""
    @State private var selected = 0
    @State private var recents: [String] = []
    /// The matches for the words typed, worked out when they change (not on every redraw).
    @State private var results: [SearchResult] = []
    @PerchTypeface private var interfaceFont

    private var searching: Bool { !SearchText.words(query).isEmpty }

    private func refresh() {
        recents = SearchRecentsStore.recents.existing(in: entries)        // only the ones that still exist (a deleted workspace is gone from it)
        results = SearchEngine.search(query, in: entries, recents: recents, limit: 40)
    }

    private enum Row: Identifiable {
        case header(String), result(SearchResult)
        var id: String {
            switch self { case .header(let t): return "header:\(t)"; case .result(let r): return r.id }
        }
    }

    private var rows: [Row] {
        let list = results
        guard !searching else { return list.map(Row.result) }
        var out: [Row] = []
        let recent = Set(recents)
        let recentOnes = list.filter { recent.contains($0.entry.id) }
        let rest = list.filter { !recent.contains($0.entry.id) }
        if !recentOnes.isEmpty { out.append(.header("Recent")); out += recentOnes.map(Row.result) }
        if !rest.isEmpty { out.append(.header("Pages")); out += rest.map(Row.result) }
        return out
    }

    /// Results in the order they are drawn, which the arrow keys follow.
    private var ordered: [SearchResult] {
        rows.compactMap { if case .result(let r) = $0 { return r } else { return nil } }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(.material(MaterialScrimMetrics.role).opacity(MaterialScrimMetrics.opacity))
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                MaterialSearchView(query: $query, placeholder: "Search settings, actions and devices", label: "Search",
                                   resultsMaxHeight: max(160, min(352, proxy.size.height - 220)),
                                   onMoveUp: { move(-1) }, onMoveDown: { move(1) }, onSubmit: activate, onCancel: close,
                                   takesFocus: takesFocus, trapsTab: true,
                                   scrollTarget: ordered.indices.contains(selected) ? AnyHashable(ordered[selected].id) : nil) {
                    if ordered.isEmpty { emptyState } else { list }
                } footer: {
                    footer
                }
                .frame(width: max(320, min(640, proxy.size.width - 32)))
                .padding(.top, min(72, max(16, proxy.size.height * 0.1)))
            }
        }
        .onAppear {
            query = initialQuery
            refresh()
        }
        .onChange(of: query) { _, _ in selected = 0; refresh() }
        .onChange(of: entries) { _, _ in refresh() }
        .accessibilityAddTraits(.isModal)
    }

    private var list: some View {
        LazyVStack(spacing: 2) {
            ForEach(rows) { row in
                switch row {
                case .header(let title):
                    Text(title)
                        .font(interfaceFont.materialFont(.titleSmall))
                        .foregroundStyle(.material(.onSurfaceVariant))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                case .result(let r):
                    let isSelected = ordered.indices.contains(selected) && ordered[selected].id == r.id
                    SearchRow(result: r, selected: isSelected)
                        .id(r.id)
                        .onTapGesture { selected = ordered.firstIndex { $0.id == r.id } ?? 0; activate() }
                        // Only a real movement of the pointer takes the selection, so a list scrolling under a resting pointer does not.
                        .onContinuousHover { phase in
                            if case .active = phase, let i = ordered.firstIndex(where: { $0.id == r.id }), i != selected { selected = i }
                        }
                }
            }
        }
        .padding(8)
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Text("Nothing found for \u{201C}\(query)\u{201D}")
                .font(interfaceFont.materialFont(.titleMedium))
                .foregroundStyle(.material(.onSurface))
            Text("Try a different word, such as zoom, dpi, camera or sleep.")
                .font(interfaceFont.materialFont(.bodyMedium))
                .foregroundStyle(.material(.onSurfaceVariant))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.material(MaterialSearchMetrics.divider)).frame(height: MaterialSearchMetrics.viewDividerWidth)
            HStack(spacing: 14) {
                hint("\u{2191}\u{2193}", "to move")
                hint("\u{21A9}", "to open")
                hint("esc", "to close")
                Spacer()
                Text("\u{2318}K").font(interfaceFont.materialFont(.labelMedium)).foregroundStyle(.material(.onSurfaceVariant))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .accessibilityHidden(true)
    }

    private func hint(_ key: String, _ words: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(interfaceFont.materialFont(.labelMedium, emphasised: true))
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(.material(.surfaceContainerHighest), in: RoundedRectangle(cornerRadius: MaterialCorner.extraSmall.radius(forHeight: 0), style: .continuous))
            Text(words).font(interfaceFont.materialFont(.labelMedium))
        }
        .foregroundStyle(.material(.onSurfaceVariant))
    }

    // MARK: Keys

    private func move(_ delta: Int) {
        let count = ordered.count
        guard count > 0 else { return }
        selected = (selected + delta + count) % count
    }

    private func activate() {
        guard ordered.indices.contains(selected) else { return }
        choose(ordered[selected].entry)
    }
}

/// One result, as a Material list row: its symbol, its name with what matched in bold, where it lives, and what choosing it does. The selected one
/// (the arrow keys' or the pointer's) sits on the secondary container.
private struct SearchRow: View {
    let result: SearchResult
    let selected: Bool
    @PerchTypeface private var interfaceFont

    private var title: AttributedString {
        var text = AttributedString(result.entry.title)
        for range in result.titleHighlights {
            let chars = text.characters
            guard let lo = chars.index(chars.startIndex, offsetBy: range.lowerBound, limitedBy: chars.endIndex),
                  let hi = chars.index(chars.startIndex, offsetBy: range.upperBound, limitedBy: chars.endIndex), lo < hi else { continue }
            text[lo..<hi].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }

    private var place: String {
        let crumb = result.entry.breadcrumbText
        if crumb.isEmpty { return result.entry.detail ?? "" }
        return "in \(crumb)"
    }

    var body: some View {
        let text: MaterialRole = selected ? .onSecondaryContainer : .onSurface
        let quiet: MaterialRole = selected ? .onSecondaryContainer : .onSurfaceVariant
        let shape = RoundedRectangle(cornerRadius: MaterialCorner.medium.radius(forHeight: 0), style: .continuous)
        HStack(spacing: 12) {
            Image(systemName: result.entry.symbol)
                .font(.system(size: 15))
                .foregroundStyle(.material(selected ? .onPrimaryContainer : .onSurfaceVariant))
                .frame(width: 32, height: 32)
                .background(.material(selected ? .primaryContainer : .surfaceContainerHighest), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(interfaceFont.materialFont(.bodyLarge)).foregroundStyle(.material(text)).lineLimit(1)
                if !place.isEmpty {
                    Text(place).font(interfaceFont.materialFont(.bodyMedium)).foregroundStyle(.material(quiet)).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 6)
            if result.entry.kind == .command {
                Text("Runs").font(interfaceFont.materialFont(.labelMedium)).foregroundStyle(.material(quiet))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .overlay(Capsule().strokeBorder(.material(.outline), lineWidth: 1))
            }
            if selected { Image(systemName: "return").font(.system(size: 12, weight: .medium)).foregroundStyle(.material(quiet)).accessibilityHidden(true) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .background { if selected { shape.fill(.material(.secondaryContainer)) } }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(result.entry.title)\(place.isEmpty ? "" : ", \(place)")\(result.entry.kind == .command ? ", runs a command" : "")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Opening it

extension SettingsNavigation {
    @MainActor func openPalette() { perchWithAnimation { paletteOpen = true } }
    @MainActor func closePalette() { perchWithAnimation { paletteOpen = false } }
    @MainActor func togglePalette() { paletteOpen ? closePalette() : openPalette() }
}

/// The palette over the shell: it builds the index when it opens, runs a command or goes to a place when one is chosen, and puts the choice
/// among the recent ones.
struct SearchPaletteHost: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    /// False for pictures: the field takes no focus.
    var takesFocus = true
    /// For pictures only (`--material-snapshot-shell`): what is typed in the field when it opens.
    nonisolated(unsafe) static var pictureQuery: String?
    @State private var entries: [SearchEntry] = []

    var body: some View {
        SearchPalette(entries: entries, initialQuery: HomeDemo.searchQuery ?? Self.pictureQuery ?? "", takesFocus: takesFocus, choose: choose, close: { nav.closePalette() })
            .onAppear { entries = SearchIndex.build(store: store) }
    }

    private func choose(_ entry: SearchEntry) {
        SearchRecentsStore.record(entry.id)
        nav.closePalette()
        switch entry.destination {
        case .command(let id, let args):
            run(entry, id, args)
        default:
            nav.route(entry.destination)
            if let anchor = entry.anchor { SearchFocus.shared.jump(to: anchor) } else { SearchFocus.shared.reset() }
        }
    }

    /// Runs a command and says so. A tap on the trackpad marks that it finished.
    private func run(_ entry: SearchEntry, _ id: String, _ args: [String: String]) {
        let invocation = AutomationInvocation(command: id, args: args.mapValues { JSONValue.string($0) })
        guard let result = AutomationService.shared.execute?(invocation) else { return }
        switch result {
        case .success(let reply):
            Haptics.fire(.commandCompleted)
            ToastCenter.shared.show(reply.message.isEmpty ? entry.title : reply.message, symbol: entry.symbol)
        case .failure(let error):
            ToastCenter.shared.show(error.message, symbol: "exclamationmark.triangle")
        }
    }
}
