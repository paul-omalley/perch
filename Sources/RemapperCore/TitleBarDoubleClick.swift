import CoreGraphics
import Foundation

/// What a double-click on the top of a window does. The settings window's content runs under its title bar (the rail and the top app bar fill it), so the
/// system's own double-click never reaches the window; the shell puts a strip behind its top controls that asks this instead, so the window answers the way
/// every other Mac window does, following System Settings, Desktop & Dock, "Double-click a window's title bar to".
public enum TitleBarDoubleClickAction: Equatable, Sendable {
    /// Zoom the window (what System Settings calls Zoom, stored as "Maximize"): fill the screen, or go back to the size it had.
    case zoom
    /// Minimise it to the Dock.
    case minimise
    /// Do nothing.
    case doNothing
}

public enum TitleBarDoubleClick {
    /// The system's setting, in the global domain (`defaults read -g AppleActionOnDoubleClick`): "Maximize", "Minimize" or "None".
    public static let preferenceKey = "AppleActionOnDoubleClick"

    /// The height of the title bar strip, in points: where the standard window buttons sit (the rail keeps its top 44 points clear for them; the strip is the
    /// 28 point bar a standard title bar is).
    public static let stripHeight: CGFloat = 28

    /// The action for the stored setting. A Mac that has never set it ("nil") zooms, which is the system default, and so does a value this build does not
    /// know (it is not guessed at). In full screen a double-click does nothing, whatever the setting: there is no title bar to double-click.
    public static func action(forPreference value: String?, inFullScreen: Bool = false) -> TitleBarDoubleClickAction {
        if inFullScreen { return .doNothing }
        switch value?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "minimize": return .minimise
        case "none": return .doNothing
        default: return .zoom        // "maximize", "zoom", nothing stored, or a value a later macOS adds
        }
    }
}
