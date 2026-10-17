import AppKit
import SwiftUI

/// Light, dark, or follow the system. It is a preference of this Mac rather than part of the
/// button configuration, so it lives in the app's defaults.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    private static let key = "appearance"
    /// Set by a test flag so a screenshot can show one mode without changing the preference.
    nonisolated(unsafe) static var forced: AppearanceMode?

    static var saved: AppearanceMode {
        get { forced ?? AppearanceMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            apply()
        }
    }

    /// Nil follows the system, including its automatic light/dark switching.
    static func apply() {
        switch saved {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
