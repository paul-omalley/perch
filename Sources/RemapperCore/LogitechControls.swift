import Foundation

/// What the Logitech control IDs (CIDs) mean. The IDs come from the devices themselves
/// (HID++ REPROG_CONTROLS_V4); the names and the Spotlight's from Logitech's own app data.
public enum LogitechControls {
    public static let leftClick = 0x50, rightClick = 0x51, middleClick = 0x52
    public static let back = 0x53, forward = 0x56
    public static let gestureButton = 0xC3, smartShiftButton = 0xC4
    /// MX Master 4: the Haptic Sense Panel under the thumb. A plain bindable button (divertable, not virtual).
    public static let hapticPanel = 0x1A0
    /// A virtual control (flags 0x80) the MX Master 3S and 4 both list, divertable with forced raw movement. It has no
    /// physical button and no pin; it was once misnamed "DPI change" (that is task 0xC4, not this control ID).
    public static let virtualGesture = 0xD7
    /// Spotlight: the pointer button, and the long-press events of the next and back buttons.
    public static let pointerButton = 0xD8, holdNext = 0xDA, holdBack = 0xDC
    /// Spotlight 2: Next and Back presses, the hard press of the force-sensing highlight
    /// button, and the side Action button. (Following Options+'s slots for this model.)
    public static let next = 0xD9, presenterBack = 0xDB, highlightHard = 0x1A8, actionButton = 0xFB
    /// Not real control IDs: the MX thumb wheel turning left and right, as one step at a time.
    public static let thumbLeft = 0xF001, thumbRight = 0xF002
    public static let highlightLight = 0x50, actionButtonLong = 0xFC

    /// Whether Perch may take a control over: it must be divertable, and the virtual gesture control (virtual and
    /// divertable, with forced raw movement) is never taken over, whether or not anything is bound to it, so a
    /// config or command that names it cannot start a stream of movement from a control nobody can press.
    public static func mayTakeOver(_ key: HIDPPKeyInfo) -> Bool {
        key.divertable && !(key.isVirtual && key.cid == virtualGesture)
    }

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

/// One pin on a Logitech mouse's picture: percentages from the top-left of the image. A pin with a callout is drawn at
/// (`calloutX`, `calloutY`) and joined by a line to the real spot (`x`, `y`).
public struct LogitechPin: Equatable, Sendable {
    public let cid: Int
    public let name: String
    public let label: String
    public let x: Double
    public let y: Double
    public let calloutX: Double?
    public let calloutY: Double?

    public init(cid: Int, name: String, label: String, x: Double, y: Double, calloutX: Double? = nil, calloutY: Double? = nil) {
        self.cid = cid; self.name = name; self.label = label; self.x = x; self.y = y
        self.calloutX = calloutX; self.calloutY = calloutY
    }
}

public enum LogitechPins {
    /// MX Master 4 on the Developer Edition side view (`MX-Master-4.png`, 657 x 1024). From the Options+ depot's
    /// core_metadata.json (636 x 1024 origin), each nudged by at most 3 points onto its control on this picture. The
    /// thumb wheel's two callouts sit on the dark body, so no line crosses a pin. Left and right click and the virtual
    /// gesture control (0xD7) have no pin.
    public static let mxMaster4: [LogitechPin] = [
        LogitechPin(cid: LogitechControls.middleClick, name: "Middle button (wheel click)", label: "1", x: 73, y: 22),
        LogitechPin(cid: LogitechControls.smartShiftButton, name: "Top button (SmartShift)", label: "2", x: 80.5, y: 42.5),
        LogitechPin(cid: LogitechControls.forward, name: "Forward", label: "3", x: 45, y: 48.5),
        LogitechPin(cid: LogitechControls.back, name: "Back", label: "4", x: 47.3, y: 60),
        LogitechPin(cid: LogitechControls.gestureButton, name: "Gesture button (thumb)", label: "5", x: 39.8, y: 39),
        LogitechPin(cid: LogitechControls.hapticPanel, name: "Haptic Sense Panel", label: "6", x: 30.4, y: 48.9),
        LogitechPin(cid: LogitechControls.thumbLeft, name: "Thumb wheel: left", label: "7", x: 56.5, y: 56.4, calloutX: 60, calloutY: 76),
        LogitechPin(cid: LogitechControls.thumbRight, name: "Thumb wheel: right", label: "8", x: 56.5, y: 56.4, calloutX: 72, calloutY: 70),
    ]
}
