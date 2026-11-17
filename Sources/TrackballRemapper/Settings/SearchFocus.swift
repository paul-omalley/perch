import RemapperCore
import SwiftUI

/// Where a search result wants the page to look: an anchor (the id a row was given with `.searchAnchor`). A page that can scroll puts
/// `.searchScroll()` on its scrolling content; a row that can be found puts `.searchAnchor("ring.size")` on itself. Choosing a result opens
/// the page, the page scrolls to the row once it has settled, and the row is lit for a moment and then goes quiet.
@MainActor
final class SearchFocus: ObservableObject {
    static let shared = SearchFocus()

    /// The anchor asked for. Pages read it when they appear and when a new request arrives.
    @Published private(set) var target: String?
    /// Changes with every request, so asking for the same row twice still scrolls twice.
    @Published private(set) var request = 0
    /// The anchor that is lit right now.
    @Published private(set) var lit: String?
    private var clear: Task<Void, Never>?

    /// How long the page is given to arrive (its slide is about a third of a second) before it scrolls.
    static let settle: UInt64 = 450_000_000
    /// How long a found row stays lit.
    static let litSeconds = 2.2

    func jump(to anchor: String) {
        target = anchor
        request += 1
        lit = nil
        clear?.cancel()
    }

    /// A page found the row and scrolled to it: light it, then let it go.
    func light(_ anchor: String) {
        guard target == anchor else { return }
        lit = anchor
        clear?.cancel()
        clear = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.litSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self, self.lit == anchor else { return }
            self.lit = nil
            self.target = nil
        }
    }

    func reset() { clear?.cancel(); target = nil; lit = nil }
}

/// Scrolls to the requested row. It goes on the scrolling content of a page (a `Form` or a `ScrollView`), under the page header.
private struct SearchScroll: ViewModifier {
    @ObservedObject private var focus = SearchFocus.shared

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onAppear { go(proxy) }
                .onChange(of: focus.request) { _, _ in go(proxy) }
        }
    }

    private func go(_ proxy: ScrollViewProxy) {
        guard let anchor = focus.target else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: SearchFocus.settle)
            guard focus.target == anchor else { return }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { proxy.scrollTo(SearchAnchorID.id(anchor), anchor: .center) }
            else { withAnimation(PerchMotion.page) { proxy.scrollTo(SearchAnchorID.id(anchor), anchor: .center) } }
            focus.light(anchor)
        }
    }
}

enum SearchAnchorID {
    static func id(_ anchor: String) -> String { "perch.search." + anchor }
}

/// Lights the row while it is the one that was found.
private struct SearchAnchorMark: ViewModifier {
    let anchor: String
    @ObservedObject private var focus = SearchFocus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .id(SearchAnchorID.id(anchor))
            .background {
                if focus.lit == anchor {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.material(PerchRoles.accent).opacity(0.16))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.material(PerchRoles.accent).opacity(0.7), lineWidth: 1.5))
                        .padding(.horizontal, -8).padding(.vertical, -4)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: focus.lit == anchor)
    }
}

extension View {
    /// Marks a row so a search result can scroll to it and light it. The anchor is the id used in `SearchCatalog`. A nil anchor leaves the row alone.
    @ViewBuilder func searchAnchor(_ anchor: String?) -> some View {
        if let anchor { modifier(SearchAnchorMark(anchor: anchor)) } else { self }
    }

    /// Lets a page scroll to a row a search result asked for. Put it on the page's scrolling content.
    func searchScroll() -> some View { modifier(SearchScroll()) }
}
