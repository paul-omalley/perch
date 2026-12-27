import Foundation

/// The wheel and tilt controls. Unlike buttons they have no press and release: each
/// notch is a single event, so a binding on one fires once per notch.
public enum WheelDirection: Int, CaseIterable, Codable, Sendable {
    case up = 0, down = 1, tiltLeft = 2, tiltRight = 3

    public var title: String {
        switch self {
        case .up: return "Scroll Up"
        case .down: return "Scroll Down"
        case .tiltLeft: return "Scroll Left (tilt)"
        case .tiltRight: return "Scroll Right (tilt)"
        }
    }

    /// Wheel up/down move the vertical axis; tilt moves the horizontal one.
    public var isVertical: Bool { self == .up || self == .down }

    /// HID convention: a positive wheel value is forward/up, a positive pan is right.
    public static func from(wheel: Int8, pan: Int8) -> [WheelDirection] {
        var out: [WheelDirection] = []
        if wheel > 0 { out += Array(repeating: .up, count: Int(wheel)) }
        if wheel < 0 { out += Array(repeating: .down, count: Int(-Int(wheel))) }
        if pan > 0 { out += Array(repeating: .tiltRight, count: Int(pan)) }
        if pan < 0 { out += Array(repeating: .tiltLeft, count: Int(-Int(pan))) }
        return out
    }
}

public enum CatalogCategory: String, CaseIterable, Sendable {
    case pointer, mouse, scroll, windows, editing, browser, capture, tools, media, system, launch, other

    public var title: String {
        switch self {
        case .pointer: return "Pointer & Effects"
        case .mouse: return "Mouse Buttons"
        case .scroll: return "Scrolling"
        case .windows: return "Windows & Spaces"
        case .editing: return "Editing"
        case .browser: return "Browser & Tabs"
        case .capture: return "Screenshots"
        case .tools: return "Screen Tools & Typing"
        case .media: return "Media & Display"
        case .system: return "System"
        case .launch: return "Launch & Automate"
        case .other: return "Other"
        }
    }
}

/// One choice in the action picker.
public struct CatalogEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: CatalogCategory
    /// The binding action this entry produces, for fixed presets. Nil for the
    /// entries that need extra input (a shortcut, an app, a command).
    public let spec: ActionSpec?

    init(_ id: String, _ title: String, _ category: CatalogCategory, _ spec: ActionSpec?) {
        self.id = id; self.title = title; self.category = category; self.spec = spec
    }
}

public enum ActionCatalog {
    // Ids for the choices that carry their own parameters.
    public static let none = "none"
    public static let highlighter = "highlighter"
    public static let slowPointer = "slowPointer"
    public static let scrollMode = "scrollMode"
    public static let customShortcut = "shortcut"
    public static let launch = "launch"
    public static let shell = "shell"
    public static let typeText = "text"
    public static let disable = "disable"
    public static let gesture = "gesture"
    public static let press = "press"
    public static let haptic = "haptic"
    public static let macro = "macro"
    public static let ring = "ring"

    /// Choices that support hold versus toggle.
    public static let modeIDs: Set<String> = [highlighter, slowPointer, scrollMode]

    private static func key(_ code: Int, _ mods: [String] = []) -> ActionSpec {
        ActionSpec(.shortcut, keyCode: code, modifiers: mods)
    }
    private static func click(_ button: Int) -> ActionSpec { ActionSpec(.mouseClick, button: button) }
    private static func media(_ name: String) -> ActionSpec { ActionSpec(.media, mediaKey: name) }
    private static func step(_ dir: String) -> ActionSpec { ActionSpec(.scrollStep, direction: dir) }
    private static func sys(_ name: String) -> ActionSpec { ActionSpec(.system, systemAction: name) }
    private static func open(_ target: String) -> ActionSpec { ActionSpec(.launch, target: target) }

    /// Everything the picker offers, in display order.
    public static let entries: [CatalogEntry] = {
        var e: [CatalogEntry] = [
            // Pointer & effects (these need hold/toggle, so they carry no fixed spec)
            CatalogEntry(highlighter, "Highlighter / magnifier", .pointer, nil),
            CatalogEntry(slowPointer, "Slow pointer (sniper)", .pointer, nil),
            CatalogEntry(scrollMode, "Scroll mode (ball scrolls)", .pointer, nil),
            CatalogEntry(gesture, "Gesture button (swipe the ball)…", .pointer, nil),
            CatalogEntry(press, "Short press and long press…", .pointer, nil),
            CatalogEntry(ring, "Actions Ring", .pointer, nil),
            CatalogEntry(haptic, "Haptic pulse (Spotlight 2)…", .pointer, nil),
            CatalogEntry("toggleRatchet", "Switch the wheel between ratchet and free spin", .pointer, sys("toggleRatchet")),
            CatalogEntry("ringLens", "Cursor ring magnifier (hold)", .pointer, sys("ringLens")),
            CatalogEntry("ringLensToggle", "Cursor ring magnifier (press to open, press to close)", .pointer, sys("ringLensToggle")),
            CatalogEntry("cheatSheet", "Cheat sheet of this app's controls (hold)", .pointer, sys("cheatSheet")),
            CatalogEntry("cheatSheetToggle", "Cheat sheet (press to open, press to close)", .pointer, sys("cheatSheetToggle")),

            // Mouse buttons
            CatalogEntry("leftClick", "Left click", .mouse, click(0)),
            CatalogEntry("rightClick", "Right click", .mouse, click(1)),
            CatalogEntry("middleClick", "Middle click", .mouse, click(2)),
            CatalogEntry("doubleClick", "Double click", .mouse, ActionSpec(.mouseClick, button: 0, clickCount: 2)),
            CatalogEntry("mouseBack", "Back (button 4)", .mouse, click(3)),
            CatalogEntry("mouseForward", "Forward (button 5)", .mouse, click(4)),

            // Scrolling
            CatalogEntry("scrollUp", "Scroll up", .scroll, step("up")),
            CatalogEntry("scrollDown", "Scroll down", .scroll, step("down")),
            CatalogEntry("scrollLeft", "Scroll left", .scroll, step("left")),
            CatalogEntry("scrollRight", "Scroll right", .scroll, step("right")),
            CatalogEntry("pageUp", "Page up", .scroll, key(116)),
            CatalogEntry("pageDown", "Page down", .scroll, key(121)),
            CatalogEntry("home", "Home", .scroll, key(115)),
            CatalogEntry("end", "End", .scroll, key(119)),

            // Windows & spaces
            CatalogEntry("missionControl", "Mission Control", .windows, ActionSpec(.system, systemAction: "missionControl")),
            CatalogEntry("appExpose", "Application windows (App Exposé)", .windows, key(125, ["control"])),
            CatalogEntry("showDesktop", "Show desktop", .windows, key(103)),
            CatalogEntry("spaceLeft", "Move to space on the left", .windows, key(123, ["control"])),
            CatalogEntry("spaceRight", "Move to space on the right", .windows, key(124, ["control"])),
            CatalogEntry("switchApp", "Switch to previous app", .windows, key(48, ["command"])),
            CatalogEntry("closeWindow", "Close window", .windows, key(13, ["command"])),
            CatalogEntry("minimise", "Minimise window", .windows, key(46, ["command"])),
            CatalogEntry("fullScreen", "Toggle full screen", .windows, key(3, ["control", "command"])),
            CatalogEntry("snapLeft", "Snap window to the left half", .windows, sys("snapLeft")),
            CatalogEntry("firstTwoThirds", "Window in the first two-thirds", .windows, sys("firstTwoThirds")),
            CatalogEntry("lastThird", "Window in the last third", .windows, sys("lastThird")),
            CatalogEntry("snapRight", "Snap window to the right half", .windows, sys("snapRight")),
            CatalogEntry("snapTop", "Snap window to the top half", .windows, sys("snapTop")),
            CatalogEntry("snapBottom", "Snap window to the bottom half", .windows, sys("snapBottom")),
            CatalogEntry("maximise", "Maximise window (fill the screen)", .windows, sys("maximise")),
            CatalogEntry("centreWindow", "Centre window", .windows, sys("centreWindow")),
            CatalogEntry("centreHalf", "Centred half", .windows, sys("centreHalf")),
            CatalogEntry("topLeft", "Top left quarter", .windows, sys("topLeft")),
            CatalogEntry("topRight", "Top right quarter", .windows, sys("topRight")),
            CatalogEntry("bottomLeft", "Bottom left quarter", .windows, sys("bottomLeft")),
            CatalogEntry("bottomRight", "Bottom right quarter", .windows, sys("bottomRight")),
            CatalogEntry("firstThird", "First third", .windows, sys("firstThird")),
            CatalogEntry("centreThird", "Centre third", .windows, sys("centreThird")),
            CatalogEntry("centreTwoThirds", "Centre two-thirds", .windows, sys("centreTwoThirds")),
            CatalogEntry("lastTwoThirds", "Last two-thirds", .windows, sys("lastTwoThirds")),
            CatalogEntry("almostMaximise", "Almost maximise", .windows, sys("almostMaximise")),
            CatalogEntry("maximiseHeight", "Maximise height", .windows, sys("maximiseHeight")),
            CatalogEntry("restoreWindow", "Restore window size and position", .windows, sys("restoreWindow")),
            CatalogEntry("makeSmaller", "Make window smaller", .windows, sys("makeSmaller")),
            CatalogEntry("makeLarger", "Make window larger", .windows, sys("makeLarger")),
            CatalogEntry("moveLeft", "Move window left", .windows, sys("moveLeft")),
            CatalogEntry("moveRight", "Move window right", .windows, sys("moveRight")),
            CatalogEntry("moveUp", "Move window up", .windows, sys("moveUp")),
            CatalogEntry("moveDown", "Move window down", .windows, sys("moveDown")),
            CatalogEntry("previousDisplay", "Move window to the previous display", .windows, sys("previousDisplay")),
            CatalogEntry("nextDisplay", "Move window to the next display", .windows, sys("nextDisplay")),
            CatalogEntry("nextWindow", "Next window of this app", .windows, key(50, ["command"])),
            CatalogEntry("previousWindow", "Previous window of this app", .windows, key(50, ["command", "shift"])),
            CatalogEntry("hideApp", "Hide app", .windows, key(4, ["command"])),
            CatalogEntry("hideOthers", "Hide all other apps", .windows, key(4, ["command", "option"])),
            CatalogEntry("newWindow", "New window", .windows, key(45, ["command"])),
            CatalogEntry("quitApp", "Quit app", .windows, key(12, ["command"])),

            // Editing
            CatalogEntry("copy", "Copy", .editing, key(8, ["command"])),
            CatalogEntry("paste", "Paste", .editing, key(9, ["command"])),
            CatalogEntry("cut", "Cut", .editing, key(7, ["command"])),
            CatalogEntry("undo", "Undo", .editing, key(6, ["command"])),
            CatalogEntry("redo", "Redo", .editing, key(6, ["command", "shift"])),
            CatalogEntry("selectAll", "Select all", .editing, key(0, ["command"])),
            CatalogEntry("save", "Save", .editing, key(1, ["command"])),
            CatalogEntry("find", "Find", .editing, key(3, ["command"])),
            CatalogEntry("print", "Print", .editing, key(35, ["command"])),
            CatalogEntry("pastePlain", "Paste without formatting", .editing, key(9, ["command", "option", "shift"])),
            CatalogEntry("deleteWord", "Delete the previous word", .editing, key(51, ["option"])),
            CatalogEntry("deleteLine", "Delete to the start of the line", .editing, key(51, ["command"])),
            CatalogEntry("deleteKey", "Delete", .editing, key(51)),
            CatalogEntry("escape", "Escape", .editing, key(53)),
            CatalogEntry("returnKey", "Return", .editing, key(36)),

            // Browser & tabs
            CatalogEntry("newTab", "New tab", .browser, key(17, ["command"])),
            CatalogEntry("closeTab", "Close tab", .browser, key(13, ["command"])),
            CatalogEntry("reopenTab", "Reopen closed tab", .browser, key(17, ["command", "shift"])),
            CatalogEntry("nextTab", "Next tab", .browser, key(48, ["control"])),
            CatalogEntry("previousTab", "Previous tab", .browser, key(48, ["control", "shift"])),
            CatalogEntry("reload", "Reload", .browser, key(15, ["command"])),
            CatalogEntry("navBack", "Navigate back", .browser, key(33, ["command"])),
            CatalogEntry("navForward", "Navigate forward", .browser, key(30, ["command"])),
            CatalogEntry("zoomIn", "Zoom in", .browser, key(24, ["command"])),
            CatalogEntry("zoomOut", "Zoom out", .browser, key(27, ["command"])),
            CatalogEntry("zoomReset", "Actual size", .browser, key(29, ["command"])),
            CatalogEntry("addressBar", "Address bar", .browser, key(37, ["command"])),

            // Screenshots
            CatalogEntry("screenshotArea", "Screenshot of a selected area", .capture, key(21, ["command", "shift"])),
            CatalogEntry("screenshotScreen", "Screenshot of the whole screen", .capture, key(20, ["command", "shift"])),
            CatalogEntry("screenshotTools", "Screenshot and recording tools", .capture, key(23, ["command", "shift"])),
            CatalogEntry("screenshotWindow", "Screenshot of a window (click to choose)", .capture, sys("screenshotWindow")),
            CatalogEntry("screenshotFrontWindow", "Screenshot of the front window", .capture, sys("screenshotFrontWindow")),
            CatalogEntry("screenshotPointerScreen", "Screenshot of the screen under the pointer", .capture, sys("screenshotPointerScreen")),
            CatalogEntry("screenshotTimer", "Screenshot of the whole screen in 5 seconds", .capture, sys("screenshotTimer")),
            CatalogEntry("screenshotAreaClipboard", "Screenshot of a selected area, to the clipboard", .capture, sys("screenshotAreaClipboard")),
            CatalogEntry("screenshotWindowClipboard", "Screenshot of a window, to the clipboard", .capture, sys("screenshotWindowClipboard")),
            CatalogEntry("screenshotFrontWindowClipboard", "Screenshot of the front window, to the clipboard", .capture, sys("screenshotFrontWindowClipboard")),
            CatalogEntry("screenshotScreenClipboard", "Screenshot of the whole screen, to the clipboard", .capture, sys("screenshotScreenClipboard")),

            // Screen tools & typing
            CatalogEntry("copyTextFromScreen", "Copy text from the screen (pick an area)", .tools, sys("copyTextFromScreen")),
            CatalogEntry("pickColour", "Pick a colour from the screen (copies its hex code)", .tools, sys("pickColour")),
            CatalogEntry("typeDate", "Type today's date (2026-10-16)", .tools, sys("typeDate")),
            CatalogEntry("typeDateTime", "Type today's date and time (2026-10-16 14:30)", .tools, sys("typeDateTime")),
            CatalogEntry("typeDateLong", "Type today's date in full (16 October 2026)", .tools, sys("typeDateLong")),
            CatalogEntry("toggleDarkMode", "Switch between light and dark mode", .tools, sys("toggleDarkMode")),
            CatalogEntry("toggleCursorRing", "Turn the ring around the pointer on or off", .tools, sys("toggleCursorRing")),
            CatalogEntry("toggleKeepAwake", "Turn Keep Awake (stop the Mac sleeping) on or off", .tools, sys("toggleKeepAwake")),
            CatalogEntry("toggleHideDesktop", "Hide or show the desktop icons", .tools, sys("toggleHideDesktop")),
            CatalogEntry("toggleFocusDim", "Turn Focus Dim (dim everything but the active window) on or off", .tools, sys("toggleFocusDim")),
            CatalogEntry("toggleMirror", "Show or hide the Mirror (your camera on the desktop)", .tools, sys("toggleMirror")),
            CatalogEntry("toggleKeystrokes", "Turn Keystrokes (key caps and keyboard sounds) on or off", .tools, sys("toggleKeystrokes")),
            CatalogEntry("zoomStill", "Zoom the screen (a still picture you can pan, zoom and draw on)", .tools, sys("zoomStill")),
            CatalogEntry("zoomDraw", "Draw on the screen", .tools, sys("zoomDraw")),
            CatalogEntry("coverBoxes", "Screen share cover boxes", .tools, sys("coverBoxes")),
            CatalogEntry("coverEdit", "Edit cover boxes", .tools, sys("coverEdit")),
            CatalogEntry("privacyCurtain", "Privacy curtain", .tools, sys("privacyCurtain")),
            CatalogEntry("pushToTalk", "Push-to-talk (hold)", .tools, sys("pushToTalk")),
            CatalogEntry("pushToMute", "Push-to-mute (hold)", .tools, sys("pushToMute")),
            CatalogEntry("liveDraw", "Live draw over the running apps", .tools, sys("liveDraw")),
            CatalogEntry("liveDrawThrough", "Live draw: draw or click through", .tools, sys("liveDrawThrough")),
            CatalogEntry("breakTimer", "Start or end a break timer", .tools, sys("breakTimer")),
            CatalogEntry("teleprompterToggle", "Show or hide the teleprompter", .tools, sys("teleprompterToggle")),
            CatalogEntry("teleprompterPlayPause", "Play or pause the teleprompter", .tools, sys("teleprompterPlayPause")),
            CatalogEntry("teleprompterFaster", "Teleprompter faster (Pace mode)", .tools, sys("teleprompterFaster")),
            CatalogEntry("teleprompterSlower", "Teleprompter slower (Pace mode)", .tools, sys("teleprompterSlower")),
            CatalogEntry("teleprompterBack", "Teleprompter back a step (a sentence or a paragraph, as set)", .tools, sys("teleprompterBack")),
            CatalogEntry("teleprompterForward", "Teleprompter forward a step (a sentence or a paragraph, as set)", .tools, sys("teleprompterForward")),
            CatalogEntry("teleprompterPrevSection", "Teleprompter to the previous section", .tools, sys("teleprompterPrevSection")),
            CatalogEntry("teleprompterNextSection", "Teleprompter to the next section", .tools, sys("teleprompterNextSection")),
            CatalogEntry("toggleAlwaysOnTop", "Keep the front window on top (pin or unpin it)", .windows, sys("toggleAlwaysOnTop")),

            // Media & display
            CatalogEntry("playPause", "Play / pause", .media, media("playPause")),
            CatalogEntry("nextTrack", "Next track", .media, media("next")),
            CatalogEntry("previousTrack", "Previous track", .media, media("previous")),
            CatalogEntry("volumeUp", "Volume up", .media, media("volumeUp")),
            CatalogEntry("volumeDown", "Volume down", .media, media("volumeDown")),
            CatalogEntry("mute", "Mute", .media, media("mute")),
            CatalogEntry("brightnessUp", "Brightness up", .media, media("brightnessUp")),
            CatalogEntry("brightnessDown", "Brightness down", .media, media("brightnessDown")),

            // System
            CatalogEntry("spotlight", "Spotlight", .system, key(49, ["command"])),
            CatalogEntry("emoji", "Emoji & symbols", .system, key(49, ["control", "command"])),
            CatalogEntry("lockScreen", "Lock screen", .system, key(12, ["control", "command"])),
            CatalogEntry("launchpad", "Apps (Launchpad)", .system, sys("launchpad")),
            CatalogEntry("forceQuit", "Force Quit Applications", .system, key(53, ["command", "option"])),
            CatalogEntry("toggleDock", "Hide or show the Dock", .system, key(2, ["command", "option"])),
            CatalogEntry("switchInput", "Next input source (keyboard language)", .system, key(49, ["control"])),
            CatalogEntry("lookUp", "Look up the selected word", .system, key(2, ["control", "command"])),
            CatalogEntry("sleepDisplay", "Put the display to sleep", .system, sys("sleepDisplay")),
            CatalogEntry("screenSaver", "Start the screen saver", .system, sys("screenSaver")),

            // Launch & automate: places to open, then the entries that take a parameter
            CatalogEntry("openFinder", "Open Finder", .launch, open("/System/Library/CoreServices/Finder.app")),
            CatalogEntry("openDownloads", "Open the Downloads folder", .launch, open("~/Downloads")),
            CatalogEntry("openHome", "Open the Home folder", .launch, open("~")),
            CatalogEntry(customShortcut, "Keyboard shortcut…", .launch, nil),
            CatalogEntry(launch, "Open an app, file or web page…", .launch, nil),
            CatalogEntry(shell, "Run a shell command…", .launch, nil),
            CatalogEntry(typeText, "Type some text…", .launch, nil),
            CatalogEntry(macro, "Run a macro…", .launch, nil),

            // Other
            CatalogEntry(disable, "Do nothing (disable)", .other, ActionSpec(.none)),
        ]
        return e
    }()

    private static let byID: [String: CatalogEntry] = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

    public static func entry(_ id: String) -> CatalogEntry? { byID[id] }

    public static func entries(in category: CatalogCategory) -> [CatalogEntry] {
        entries.filter { $0.category == category }
    }

    /// A short human description of an action, for the button list and the diagram.
    public static func title(for id: String) -> String {
        id == none ? "Nothing (default)" : (byID[id]?.title ?? id)
    }
}
