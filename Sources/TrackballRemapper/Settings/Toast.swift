import RemapperCore
import SwiftUI

/// A short message that floats at the bottom of the window and goes away by itself: for "Backed up", "Synced", "Restored", with an
/// optional action while it is there. Two and a half seconds, or six when there is something to tap. A deletion that can be taken back
/// stays for ten seconds with an Undo button (`offerUndo`), which is how Perch avoids "are you sure?" for anything it can restore exactly.
@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var symbol: String
        var actionTitle: String?
        var action: (() -> Void)?
        var seconds: Double
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    @Published private(set) var current: Toast?
    private var hide: Task<Void, Never>?

    func show(_ text: String, symbol: String = "checkmark.circle", actionTitle: String? = nil, action: (() -> Void)? = nil) {
        present(Toast(text: text, symbol: symbol, actionTitle: actionTitle, action: action, seconds: action == nil ? 2.5 : 6.0))
    }

    /// "Deleted Coding" with an Undo button for ten seconds. `undo` must put everything back exactly as it was. A newer toast replaces this one,
    /// so the change stays and the chance to undo it goes; that is the same as Mail or Finder.
    func offerUndo(_ text: String, symbol: String = "trash", undo: @escaping () -> Void) {
        present(Toast(text: text, symbol: symbol, actionTitle: "Undo", action: undo, seconds: PerchMotionTokens.undoSeconds))
    }

    private func present(_ toast: Toast) {
        current = toast
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(toast.seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self?.current == toast { self?.current = nil }
        }
    }

    func dismiss() { current = nil }

    /// The toast's button was pressed (or its accessibility action used): do what it offers, and give the tap an undo earns.
    func perform(_ toast: Toast) {
        if let action = toast.action {
            action()
            if toast.actionTitle == "Undo" { Haptics.fire(.undo) }
        }
        dismiss()
    }
}

private struct ToastHost: ViewModifier {
    @ObservedObject private var center = ToastCenter.shared

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let toast = center.current {
                HStack(spacing: 10) {
                    Image(systemName: toast.symbol).foregroundStyle(Color.perchSecondary)
                    Text(toast.text).lineLimit(2)
                    if let title = toast.actionTitle, let action = toast.action {
                        Button(title) { center.perform(toast) }.buttonStyle(.borderless).fontWeight(.semibold)
                    }
                }
                .perchFont(.callout)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .perchMaterial(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.bottom, 22)
                .perchTransition(.perchEdge(.bottom))
                .id(toast.id)
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: toast.actionTitle ?? "Dismiss") { center.perform(toast) }
                .onAppear {
                    let said = toast.actionTitle == "Undo" ? "\(toast.text). Undo is available for \(Int(toast.seconds)) seconds." : toast.text
                    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: said])
                }
            }
        }
        .perchAnimation(PerchMotion.state, value: center.current)
    }
}

extension View {
    func toastHost() -> some View { modifier(ToastHost()) }
}

extension SettingsStore {
    /// Makes a change to the configuration that can be taken back, and offers Undo. `edit` changes the copy it is given and returns what
    /// it replaced (see `ConfigEdits`), or nil if there was nothing to do, in which case no toast is shown.
    @MainActor func undoable(_ message: String, symbol: String = "trash", afterUndo: (() -> Void)? = nil, _ edit: (inout AppConfig) -> ConfigUndo?) {
        var changed = config
        guard let undo = edit(&changed) else { return }
        config = changed
        ToastCenter.shared.offerUndo(message, symbol: symbol) { [weak self] in
            guard let self else { return }
            var restored = self.config
            undo.restore(into: &restored)
            self.config = restored
            afterUndo?()
        }
    }
}

extension SettingsStore {
    /// Forget a mouse and offer Undo. Undo puts back its registry entry (name, details, order), its photo file, its own settings and its
    /// app profiles, exactly as they were; nothing else is touched.
    @MainActor func forgetWithUndo(_ kind: DeviceKind) {
        guard !kind.isBuiltIn else { return }
        let name = kind.title
        let registryBefore = DeviceCatalog.shared.snapshot()
        let traits = kind.traits
        let photoName = traits?.photo
        let photo = photoName.flatMap { try? Data(contentsOf: DeviceRegistryStore.artURL(for: $0)) }
        let wasDismissed = dismissedMice.contains(kind)
        let configBefore = ConfigEdits.forgetDevice(kind.rawValue, in: &config)    // changes the config and returns what it replaced
        forget(kind)                                                                // the registry, the photo and the (now already empty) config parts
        ToastCenter.shared.offerUndo("Forgot \(name)") { [weak self] in
            guard let self else { return }
            var restored = self.config
            configBefore.restore(into: &restored)
            self.config = restored
            if let photoName, let photo {
                try? FileManager.default.createDirectory(at: DeviceRegistryStore.artFolder, withIntermediateDirectories: true)
                try? photo.write(to: DeviceRegistryStore.artURL(for: photoName))
            }
            let now = DeviceCatalog.shared.snapshot()
            var expected = registryBefore.entries; expected[kind.rawValue] = nil
            if now.entries == expected {
                DeviceCatalog.shared.load(registryBefore.entries, order: registryBefore.order, ignored: registryBefore.ignored)
            } else if let traits {
                DeviceCatalog.shared.register(traits, as: kind)       // something else changed meanwhile: put just this one back
            }
            if wasDismissed { self.dismissedMice.insert(kind) }
            DeviceRegistryStore.save()
            self.registryRevision += 1
            self.onRegistryChanged?()
        }
    }
}

extension SettingsStore {
    /// Remove an app's profile (its own buttons or gestures) and offer Undo. The scope goes back to All Apps, and back to the app on Undo.
    @MainActor func removeAppProfileWithUndo(_ id: String) {
        let name = appName(id)
        undoable("Removed the profile for \(name)", afterUndo: { [weak self] in self?.scope.app = id }) { ConfigEdits.removeAppProfiles(id, in: &$0) }
        scope.app = nil
    }
}
