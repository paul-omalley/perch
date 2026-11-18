import RemapperCore
import SwiftUI

/// A short message that floats at the bottom of the window and goes away by itself: for "Backed up", "Synced", "Restored", with an
/// optional action while it is there. Two and a half seconds, or six when there is something to tap. A deletion that can be taken back
/// stays for ten seconds with an Undo button (`offerUndo`), which is how Perch avoids "are you sure?" for anything it can restore exactly.
///
/// Since Task 10 the toast is a Material snackbar: `ToastCenter` keeps the API every caller already uses (`show`, `offerUndo`, `dismiss`) and hands each message to
/// a `MaterialSnackbarCenter`, which owns the queue, the clock (stopped while the pointer or keyboard focus is on it), the VoiceOver announcement and the
/// Undo action; `toastHost()` draws it. Perch's own calls, kept from the toast: a newer message REPLACES the one showing (`present`, not `enqueue`: "the change
/// stays and the chance to undo it goes", the same as Mail or Finder), and each keeps the length it had: 2.5 s, 6 s with an action, 10 s for an Undo.
/// With VoiceOver running the snackbar stays at least twice as long and never under 10 seconds (`SnackbarDuration.timeout`), which the old toast did not do.
@MainActor
final class ToastCenter {
    static let shared = ToastCenter()

    /// The snackbar queue every `toastHost()` draws.
    let snackbars: MaterialSnackbarCenter
    /// What an Undo that has just run gives back: the light tap Perch always gave (`Haptics`). Replaced in checks, which must not tap the trackpad.
    var undoFeedback: @MainActor () -> Void = { Haptics.fire(.undo) }

    init(snackbars: MaterialSnackbarCenter? = nil) { self.snackbars = snackbars ?? MaterialSnackbarCenter() }

    func show(_ text: String, symbol: String = "checkmark.circle", actionTitle: String? = nil, action: (() -> Void)? = nil) {
        // Any action called "Undo" is an Undo and earns its tap, however the toast was offered (a restored backup and a sync offer theirs through `show`, with 6 s;
        // the old toast fired the tap on `actionTitle == "Undo"`).
        present(text, symbol: symbol, actionTitle: actionTitle, isUndo: SnackbarAction.isUndoTitle(actionTitle), action: action, seconds: action == nil ? 2.5 : 6.0)
    }

    /// "Deleted Coding" with an Undo button for ten seconds. `undo` must put everything back exactly as it was. A newer toast replaces this one,
    /// so the change stays and the chance to undo it goes; that is the same as Mail or Finder.
    func offerUndo(_ text: String, symbol: String = "trash", undo: @escaping () -> Void) {
        present(text, symbol: symbol, actionTitle: "Undo", isUndo: true, action: undo, seconds: PerchMotionTokens.undoSeconds)
    }

    private func present(_ text: String, symbol: String, actionTitle: String?, isUndo: Bool, action: (() -> Void)?, seconds: Double) {
        var snackbarAction: SnackbarAction?
        if let actionTitle, let action {
            // The action runs on the main actor (the snackbar centre calls it from a button), then an undo earns its tap.
            nonisolated(unsafe) let run = action
            snackbarAction = SnackbarAction(title: actionTitle, isUndo: isUndo) { [weak self] in
                MainActor.assumeIsolated {
                    run()
                    if isUndo { self?.undoFeedback() }
                }
            }
        }
        // A fresh id for every message, so none is mistaken for a repeat of the one before it and each starts its own clock.
        snackbars.present(SnackbarItem(id: UUID().uuidString, message: text, systemImage: symbol, action: snackbarAction, duration: .seconds(seconds)))
    }

    func dismiss() { snackbars.dismiss() }
}

extension View {
    /// Draws the toasts (Material snackbars) at the bottom of this view. Apply it to the content at the root of a window or a sheet.
    func toastHost() -> some View { materialSnackbarHost(ToastCenter.shared.snackbars) }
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
