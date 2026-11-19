import Foundation

/// The ready-made swipe sets a mouse gesture can start from, taken from Logi Options+ (control 195 in its default
/// configuration, `nestedCards`). Choosing one fills the tap and all four directions; changing any of them afterwards makes it
/// Custom, which is just whatever the five actions are.
///
/// Options+ has two more (Pan, Zoom and rotate). They need continuous scroll and pinch output, so they are not here.
///
/// The mapping, for review. "Catalogue" means the entry id in `ActionCatalog`; "shortcut" is a plain keystroke because the
/// catalogue has no entry for it.
///
///     Options+ card           Direction  Options+ action                  Perch action
///     window_navigation       tap        Mission Control                  catalogue missionControl
///                             up         Mission Control                  catalogue missionControl
///                             down       Application windows (App Expose) catalogue appExpose (control+down)
///                             left       Switch between desktops, left    catalogue spaceLeft (control+left)
///                             right      Switch between desktops, right   catalogue spaceRight (control+right)
///     media_control           tap        Play / pause                     catalogue playPause
///                             up         Volume up                        catalogue volumeUp
///                             down       Volume down                      catalogue volumeDown
///                             left       Previous track                   catalogue previousTrack
///                             right      Next track                       catalogue nextTrack
///     application_navigation  tap        Launchpad                        catalogue launchpad
///                             up         Mission Control                  catalogue missionControl
///                             down       Application windows (App Expose) catalogue appExpose (control+down)
///                             left       Switch applications, backwards   shortcut command+shift+tab (no catalogue entry)
///                             right      Switch applications, forwards    catalogue switchApp (command+tab)
///
/// Options+ gives "Switch applications" no macro of its own (task 2934711 is its built-in app switcher), so left and right are
/// the macOS app-switcher keystrokes in each direction.
public enum GesturePreset: String, Codable, CaseIterable, Sendable {
    case windowNavigation, media, applicationNavigation, custom

    public var title: String {
        switch self {
        case .windowNavigation: return "Window navigation"
        case .media: return "Media control"
        case .applicationNavigation: return "Application navigation"
        case .custom: return "Custom"
        }
    }

    /// The five actions, keyed like `GestureSpec.actions`: `tap`, `up`, `down`, `left`, `right`. Empty for Custom.
    public var actions: [String: ActionSpec] {
        switch self {
        case .windowNavigation:
            return [
                GestureSpec.tapKey: Self.catalogue("missionControl"),
                "up": Self.catalogue("missionControl"),
                "down": Self.catalogue("appExpose"),
                "left": Self.catalogue("spaceLeft"),
                "right": Self.catalogue("spaceRight"),
            ]
        case .media:
            return [
                GestureSpec.tapKey: Self.catalogue("playPause"),
                "up": Self.catalogue("volumeUp"),
                "down": Self.catalogue("volumeDown"),
                "left": Self.catalogue("previousTrack"),
                "right": Self.catalogue("nextTrack"),
            ]
        case .applicationNavigation:
            return [
                GestureSpec.tapKey: Self.catalogue("launchpad"),
                "up": Self.catalogue("missionControl"),
                "down": Self.catalogue("appExpose"),
                // Tab is key code 48.
                "left": ActionSpec(.shortcut, keyCode: 48, modifiers: ["command", "shift"]),
                "right": Self.catalogue("switchApp"),
            ]
        case .custom:
            return [:]
        }
    }

    /// The preset whose five actions are exactly `actions`, or Custom.
    public static func matching(_ actions: [String: ActionSpec]) -> GesturePreset {
        allCases.first { $0 != .custom && $0.actions == actions } ?? .custom
    }

    /// A catalogue entry's own action. The ids are fixed here, so a missing one is a programming error that the tests catch.
    private static func catalogue(_ id: String) -> ActionSpec {
        guard let spec = ActionCatalog.entry(id)?.spec else {
            assertionFailure("GesturePreset: no catalogue action \(id)")
            return ActionSpec(.none)
        }
        return spec
    }
}
