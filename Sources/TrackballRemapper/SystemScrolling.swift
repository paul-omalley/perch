import Combine
import Foundation

/// Whether macOS's natural scrolling is on. It is one setting for the trackpad and every mouse, and
/// it is on unless it has been switched off. It is read afresh every couple of seconds (and when
/// macOS announces a change), because the settings window can stay open while it is changed.
@MainActor
final class SystemScrolling: ObservableObject {
    static let shared = SystemScrolling()

    @Published private(set) var isNatural: Bool
    /// The same value, for code that is not on the main actor (the event tap reads it on every scroll).
    nonisolated(unsafe) static private(set) var isNaturalNow = SystemScrolling.read()
    /// Called when it changes.
    var onChange: ((Bool) -> Void)?

    private var timer: Timer?

    private init() {
        isNatural = SystemScrolling.read()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // macOS posts this when the switch is flipped; the timer covers it if the name ever changes.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("SwipeScrollDirectionDidChangeNotification"), object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    func refresh() {
        let now = SystemScrolling.read()
        SystemScrolling.isNaturalNow = now
        guard now != isNatural else { return }
        isNatural = now
        Log.info("macOS natural scrolling is now \(now ? "on" : "off")")
        onChange?(now)
    }

    nonisolated static func read() -> Bool {
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let value = CFPreferencesCopyValue("com.apple.swipescrolldirection" as CFString, kCFPreferencesAnyApplication,
                                           kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Bool
        return value ?? true
    }
}
