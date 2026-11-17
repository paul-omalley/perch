import AppKit
import RemapperCore
import SwiftUI

/// Command-K: a panel over the settings window to find any page, setting, command, workspace or device. Type to narrow it; the arrow keys move
/// through the results, Return goes, Esc closes. The matching and ranking are pure and tested (`SearchEngine`); this is only the look and the keys.
struct SearchPalette: View {
    let entries: [SearchEntry]
    /// What was in the field when it opened (the pictures use it).
    var initialQuery = ""
    let choose: (SearchEntry) -> Void
    let close: () -> Void

    @State private var query = ""
    @State private var selected = 0
    @State private var recents: [String] = []
    /// The matches for the words typed, worked out when they change (not on every redraw).
    @State private var results: [SearchResult] = []
    @Environment(\.colorSchemeContrast) private var contrast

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
                Color.black.opacity(0.24)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                panel
                    .frame(width: max(320, min(600, proxy.size.width - 32)))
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

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .regular)).foregroundStyle(Color.perchSecondary).accessibilityHidden(true)
                PaletteTextField(text: $query, placeholder: "Search settings, actions and devices",
                                 up: { move(-1) }, down: { move(1) }, enter: activate, escape: close)
                    .frame(height: 24)
                    .accessibilityLabel("Search")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.perchTertiary) }
                        .buttonStyle(.plain).perchPress(radius: 10).accessibilityLabel("Clear the search")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 13)

            Divider().opacity(contrast == .increased ? 1 : 0.6)

            if ordered.isEmpty { emptyState } else { list }

            Divider().opacity(contrast == .increased ? 1 : 0.6)
            footer
        }
        .perchMaterial(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous), hairline: 0.12)
        .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows) { row in
                        switch row {
                        case .header(let title):
                            Text(title).perchFont(.caption, .semibold).foregroundStyle(Color.perchSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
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
            .frame(maxHeight: 352)
            .onChange(of: selected) { _, now in
                if ordered.indices.contains(now) { withAnimation(PerchMotion.quick) { scroll.scrollTo(ordered[now].id) } }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Text("Nothing found for \u{201C}\(query)\u{201D}").perchFont(.headline)
            Text("Try a different word, such as zoom, dpi, camera or sleep.").perchFont(.callout).foregroundStyle(Color.perchSecondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 30)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint("\u{2191}\u{2193}", "to move")
            hint("\u{21A9}", "to open")
            hint("esc", "to close")
            Spacer()
            Text("\u{2318}K").perchFont(.caption).foregroundStyle(Color.perchTertiary)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .accessibilityHidden(true)
    }

    private func hint(_ key: String, _ words: String) -> some View {
        HStack(spacing: 5) {
            Text(key).perchFont(.caption, .semibold)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(words)
        }
        .perchFont(.caption).foregroundStyle(Color.perchSecondary)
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

/// One result: its symbol, its name with what matched in bold, where it lives in grey, and what choosing it does.
private struct SearchRow: View {
    let result: SearchResult
    let selected: Bool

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
        HStack(spacing: 10) {
            Image(systemName: result.entry.symbol)
                .font(.system(size: 14))
                .foregroundStyle(selected ? Color.material(PerchRoles.accent) : Color.perchSecondary)
                .frame(width: 26, height: 26)
                .background(Color.material(PerchRoles.accent).opacity(selected ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            Text(title).perchFont(.body).lineLimit(1)
            if !place.isEmpty {
                Text(place).perchFont(.callout).foregroundStyle(Color.perchSecondary).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
            }
            Spacer(minLength: 6)
            if result.entry.kind == .command {
                Text("Runs").perchFont(.caption).foregroundStyle(Color.perchSecondary)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }
            if selected { Image(systemName: "return").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.perchSecondary).accessibilityHidden(true) }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.material(PerchRoles.accent).opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(result.entry.title)\(place.isEmpty ? "" : ", \(place)")\(result.entry.kind == .command ? ", runs a command" : "")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - The field

/// A text field that hands the arrow keys, Return and Escape to the palette instead of acting on them itself, so the list can be driven
/// without leaving the keyboard. (SwiftUI's own field does not give those keys up reliably, so this is an AppKit field.)
private struct PaletteTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let up: () -> Void
    let down: () -> Void
    let enter: () -> Void
    let escape: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 17)
        field.placeholderString = placeholder
        field.cell?.sendsActionOnEndEditing = false
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Search")
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }       // type straight away
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteTextField
        init(_ parent: PaletteTextField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.up(); return true
            case #selector(NSResponder.moveDown(_:)): parent.down(); return true
            case #selector(NSResponder.insertNewline(_:)): parent.enter(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.escape(); return true
            default: return false
            }
        }
    }
}

// MARK: - Opening it

extension SettingsNavigation {
    @MainActor func openPalette() { perchWithAnimation { paletteOpen = true } }
    @MainActor func closePalette() { perchWithAnimation { paletteOpen = false } }
    @MainActor func togglePalette() { paletteOpen ? closePalette() : openPalette() }
}

/// The palette over a page: it builds the index when it opens, runs a command or goes to a place when one is chosen, and puts the choice
/// among the recent ones.
struct SearchPaletteHost: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigation
    @State private var entries: [SearchEntry] = []

    var body: some View {
        SearchPalette(entries: entries, initialQuery: HomeDemo.searchQuery ?? "", choose: choose, close: { nav.closePalette() })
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
