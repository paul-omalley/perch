import SwiftUI

/// A short message that floats at the bottom of the window and goes away by itself: for "Backed up", "Synced", "Restored", with an
/// optional action while it is there. Two seconds, or six when there is something to tap.
@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var symbol: String
        var actionTitle: String?
        var action: (() -> Void)?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    @Published private(set) var current: Toast?
    private var hide: Task<Void, Never>?

    func show(_ text: String, symbol: String = "checkmark.circle", actionTitle: String? = nil, action: (() -> Void)? = nil) {
        let toast = Toast(text: text, symbol: symbol, actionTitle: actionTitle, action: action)
        current = toast
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((action == nil ? 2.5 : 6.0) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self?.current == toast { self?.current = nil }
        }
    }

    func dismiss() { current = nil }
}

private struct ToastHost: ViewModifier {
    @ObservedObject private var center = ToastCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast = center.current {
                HStack(spacing: 10) {
                    Image(systemName: toast.symbol).foregroundStyle(.secondary)
                    Text(toast.text).lineLimit(2)
                    if let title = toast.actionTitle, let action = toast.action {
                        Button(title) { action(); center.dismiss() }.buttonStyle(.borderless).fontWeight(.semibold)
                    }
                }
                .perchFont(.callout)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(0.10), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.bottom, 22)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
                .accessibilityElement(children: .combine)
                .onAppear { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: toast.text]) }
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: center.current)
    }
}

extension View {
    func toastHost() -> some View { modifier(ToastHost()) }
}
