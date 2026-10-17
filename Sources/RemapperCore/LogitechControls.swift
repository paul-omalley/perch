import Foundation

/// What the Logitech control IDs (CIDs) mean. The IDs come from the devices themselves
/// (HID++ REPROG_CONTROLS_V4); the names and the Spotlight's from Logitech's own app data.
public enum LogitechControls {
    public static let leftClick = 0x50, rightClick = 0x51, middleClick = 0x52
    public static let back = 0x53, forward = 0x56
    public static let gestureButton = 0xC3, smartShiftButton = 0xC4, dpiChange = 0xD7
    /// Spotlight: the pointer button, and the long-press events of the next and back buttons.
    public static let pointerButton = 0xD8, holdNext = 0xDA, holdBack = 0xDC
    /// Spotlight 2: Next and Back presses, the hard press of the force-sensing highlight
    /// button, and the side Action button. (Following Options+'s slots for this model.)
    public static let next = 0xD9, presenterBack = 0xDB, highlightHard = 0x1A8, actionButton = 0xFB
    /// Not real control IDs: the MX thumb wheel turning left and right, as one step at a time.
    public static let thumbLeft = 0xF001, thumbRight = 0xF002
    public static let highlightLight = 0x50, actionButtonLong = 0xFC

    /// The standard job of controls that behave like an ordinary mouse button when nothing
    /// has taken them over.
    public static func defaultActionID(cid: Int) -> String {
        switch cid {
        case leftClick: return "leftClick"
        case rightClick: return "rightClick"
        case middleClick: return "middleClick"
        case back: return "mouseBack"
        case forward: return "mouseForward"
        case thumbLeft: return "scrollLeft"
        case thumbRight: return "scrollRight"
        default: return ActionCatalog.none
        }
    }
}
