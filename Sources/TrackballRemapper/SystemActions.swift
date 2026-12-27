import AppKit
import Vision

/// Named macOS actions that are more reliable, or only possible, done directly rather than by
/// faking a keystroke. A synthetic Ctrl+Up does not reliably trigger the Mission Control
/// hotkey, because real arrow-key events carry flags a posted one lacks. Others have no
/// shortcut at all: a window picked by clicking, text read out of a screenshot, a colour
/// sampled from the screen.
enum SystemActions {
    /// Every name `run` understands. The catalogue's system actions must all be in here; the
    /// self-test checks that.
    static let handled: Set<String> = [
        "missionControl", "launchpad", "sleepDisplay", "screenSaver", "toggleDarkMode",
        "screenshotWindow", "screenshotWindowClipboard", "screenshotAreaClipboard",
        "screenshotScreenClipboard", "screenshotFrontWindow", "screenshotFrontWindowClipboard",
        "screenshotPointerScreen", "screenshotTimer",
        "copyTextFromScreen", "pickColour", "typeDate", "typeDateTime", "typeDateLong",
        "cheatSheet", "cheatSheetToggle", "toggleRatchet", "pushToTalk", "pushToMute", "toggleCursorRing", "toggleKeystrokes", "toggleKeepAwake", "toggleHideDesktop", "toggleFocusDim", "toggleMirror", "toggleAlwaysOnTop", "zoomStill", "zoomDraw", "liveDraw", "liveDrawThrough", "coverBoxes", "coverEdit", "privacyCurtain", "breakTimer", "teleprompterToggle", "teleprompterPlayPause", "teleprompterFaster", "teleprompterSlower", "teleprompterBack", "teleprompterForward", "teleprompterPrevSection", "teleprompterNextSection", "ringLens", "ringLensToggle", "snapLeft", "snapRight", "firstTwoThirds", "lastThird", "centreHalf", "topLeft", "topRight", "bottomLeft", "bottomRight", "firstThird", "centreThird", "centreTwoThirds", "lastTwoThirds", "almostMaximise", "maximiseHeight", "restoreWindow", "makeSmaller", "makeLarger", "moveLeft", "moveRight", "moveUp", "moveDown", "previousDisplay", "snapTop", "snapBottom", "maximise", "centreWindow", "nextDisplay",
    ]

    /// Shows a short message on screen. Set by the app.
    nonisolated(unsafe) static var flash: ((String) -> Void)?

    /// Turns the always-on cursor ring on or off. Set by the app.
    nonisolated(unsafe) static var toggleRing: (() -> Void)?

    /// Switches the wheel between ratchet and free spin. Set by the app.
    nonisolated(unsafe) static var toggleRatchet: (() -> Void)?

    /// Turns Keystrokes on or off. Set by the app.
    nonisolated(unsafe) static var toggleKeystrokes: (() -> Void)?

    static func run(_ name: String) {
        switch name {
        case "toggleRatchet": toggleRatchet?()
        case "pushToTalk", "pushToMute": Log.info("\(name) needs a held button")   // the engine handles the held ones
        case "toggleCursorRing": DispatchQueue.main.async { toggleRing?() }
        case "toggleKeystrokes": DispatchQueue.main.async { toggleKeystrokes?() }
        case "toggleKeepAwake": DispatchQueue.main.async { KeepAwakeService.shared.toggle() }
        case "toggleHideDesktop": DispatchQueue.main.async { DesktopService.shared.toggleHideDesktop() }
        case "toggleFocusDim": DispatchQueue.main.async { DesktopService.shared.toggleDim() }
        case "toggleMirror": DispatchQueue.main.async { MirrorService.shared.toggle() }
        case "toggleAlwaysOnTop": DispatchQueue.main.async { AlwaysOnTopService.shared.toggleFront() }
        case "zoomStill": DispatchQueue.main.async { ZoomToolsService.shared.toggleZoom() }
        case "zoomDraw": DispatchQueue.main.async { ZoomToolsService.shared.toggleDraw() }
        case "liveDraw": DispatchQueue.main.async { ZoomToolsService.shared.toggleLive() }
        case "liveDrawThrough": DispatchQueue.main.async { ZoomToolsService.shared.toggleLiveThrough() }
        case "coverBoxes": DispatchQueue.main.async { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleCovers()) }
        case "coverEdit": DispatchQueue.main.async { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleEdit()) }
        case "privacyCurtain": DispatchQueue.main.async { ZoomToolsService.shared.report(ZoomToolsService.shared.cover.toggleCurtain()) }
        case "breakTimer": DispatchQueue.main.async { ZoomToolsService.shared.toggleBreak() }
        // The teleprompter: TeleprompterService is not main-actor isolated, so every entry point hops to the main thread first.
        case "teleprompterToggle": DispatchQueue.main.async { TeleprompterService.shared.toggle() }
        case "teleprompterPlayPause": DispatchQueue.main.async { TeleprompterService.shared.togglePlay() }
        case "teleprompterFaster": DispatchQueue.main.async { TeleprompterService.shared.faster() }
        case "teleprompterSlower": DispatchQueue.main.async { TeleprompterService.shared.slower() }
        case "teleprompterBack": DispatchQueue.main.async { TeleprompterService.shared.step(by: -1) }
        case "teleprompterForward": DispatchQueue.main.async { TeleprompterService.shared.step(by: 1) }
        case "teleprompterPrevSection": DispatchQueue.main.async { TeleprompterService.shared.jump(sections: -1) }
        case "teleprompterNextSection": DispatchQueue.main.async { TeleprompterService.shared.jump(sections: 1) }
        case "ringLens", "ringLensToggle", "cheatSheet", "cheatSheetToggle": break   // held actions: the engine drives them, since they need the release
        case "missionControl": openApp("/System/Applications/Mission Control.app")
        case "launchpad": openApp("/System/Applications/Apps.app")
        case "sleepDisplay": runTool("/usr/bin/pmset", ["displaysleepnow"])
        case "screenSaver": openApp("/System/Library/CoreServices/ScreenSaverEngine.app")
        case "toggleDarkMode": toggleDarkMode()

        case "screenshotWindow": capture(["-i", "-w"], toFile: true)
        case "screenshotWindowClipboard": capture(["-i", "-w", "-c"])
        case "screenshotAreaClipboard": capture(["-i", "-c"])
        case "screenshotScreenClipboard": capture(["-c"])
        case "screenshotFrontWindow": captureFrontWindow(toFile: true)
        case "screenshotFrontWindowClipboard": captureFrontWindow(toFile: false)
        case "screenshotPointerScreen": captureScreenUnderPointer()
        case "screenshotTimer":
            flash?("Screenshot in 5 seconds")
            capture(["-T", "5"], toFile: true)

        case "copyTextFromScreen": copyTextFromScreen()
        case "pickColour": pickColour()

        case "typeDate": ActionRunner.typeText(format("yyyy-MM-dd"))
        case "typeDateTime": ActionRunner.typeText(format("yyyy-MM-dd HH:mm"))
        case "typeDateLong": ActionRunner.typeText(format("d MMMM yyyy", locale: "en_AU"))

        case "snapLeft": snap(.leftHalf)
        case "snapRight": snap(.rightHalf)
        case "firstTwoThirds": snap(.firstTwoThirds)
        case "lastThird": snap(.lastThird)
        case "snapTop": snap(.topHalf)
        case "snapBottom": snap(.bottomHalf)
        case "maximise": snap(.maximise)
        case "centreWindow": snap(.centre)
        case "centreHalf": snap(.centreHalf)
        case "topLeft": snap(.topLeft)
        case "topRight": snap(.topRight)
        case "bottomLeft": snap(.bottomLeft)
        case "bottomRight": snap(.bottomRight)
        case "firstThird": snap(.firstThird)
        case "centreThird": snap(.centreThird)
        case "centreTwoThirds": snap(.centreTwoThirds)
        case "lastTwoThirds": snap(.lastTwoThirds)
        case "almostMaximise": snap(.almostMaximise)
        case "maximiseHeight": snap(.maximiseHeight)
        case "restoreWindow": snap(.restoreWindow)
        case "makeSmaller": snap(.makeSmaller)
        case "makeLarger": snap(.makeLarger)
        case "moveLeft": snap(.moveLeft)
        case "moveRight": snap(.moveRight)
        case "moveUp": snap(.moveUp)
        case "moveDown": snap(.moveDown)
        case "previousDisplay": snap(.previousDisplay)
        case "nextDisplay": snap(.nextDisplay)

        default:
            Log.info("unknown system action '\(name)'")
        }
    }

    // MARK: Apps and tools

    private static func openApp(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { Log.info("\(path) failed to open: \(error.localizedDescription)") }
        }
    }

    private static func runTool(_ path: String, _ arguments: [String], then done: (@Sendable (Int32) -> Void)? = nil) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.terminationHandler = { p in
            if p.terminationStatus != 0 { Log.info("\(path) \(arguments.joined(separator: " ")) exited with status \(p.terminationStatus)") }
            done?(p.terminationStatus)
        }
        Log.info("running \(path) \(arguments.joined(separator: " "))")
        do { try process.run() } catch { Log.info("could not run \(path): \(error.localizedDescription)") }
    }

    private static func format(_ pattern: String, locale: String? = nil) -> String {
        let f = DateFormatter()
        f.dateFormat = pattern
        if let locale { f.locale = Locale(identifier: locale) }
        return f.string(from: Date())
    }

    private static func snap(_ layout: WindowManager.Layout) {
        if let message = WindowManager.apply(layout) { flash?(message) }
    }

    /// Light and dark appearance swap, the way System Settings does it. macOS asks once whether
    /// Perch may control System Events.
    private static func toggleDarkMode() {
        let script = NSAppleScript(source: """
            tell application "System Events" to tell appearance preferences to set dark mode to not dark mode
            """)
        var error: NSDictionary?
        script?.executeAndReturnError(&error)
        if let error { Log.info("dark mode toggle failed: \(error)"); flash?("Allow Perch to control System Events") }
    }

    // MARK: Screenshots (the system's own screencapture, so the result is the usual one)

    /// Where screenshots go: the folder chosen in the Screenshot app, or the Desktop.
    private static var screenshotFolder: URL {
        if let override = ProcessInfo.processInfo.environment["PERCH_SCREENSHOT_DIR"] { return URL(fileURLWithPath: override) }   // for testing
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
    }

    private static func newScreenshotURL() -> URL {
        screenshotFolder.appendingPathComponent("Screenshot \(format("yyyy-MM-dd 'at' HH.mm.ss")).png")
    }

    private static func capture(_ options: [String], toFile: Bool = false) {
        var args = options
        if toFile { args.append(newScreenshotURL().path) }
        runTool("/usr/sbin/screencapture", args)
    }

    /// The front window of the front app, without picking it.
    private static func captureFrontWindow(toFile: Bool) {
        guard let id = frontWindowID() else { flash?("No window to capture"); return }
        var args = ["-o", "-l\(id)"]
        if toFile { args.append(newScreenshotURL().path) } else { args.append("-c") }
        runTool("/usr/sbin/screencapture", args)
    }

    private static func frontWindowID() -> CGWindowID? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        // The list is front to back, so the first normal-layer window of the app is its front one.
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = w[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) > 60, (bounds["Height"] ?? 0) > 60,
                  let id = w[kCGWindowNumber as String] as? CGWindowID else { continue }
            return id
        }
        return nil
    }

    /// Everything on the display the pointer is on.
    private static func captureScreenUnderPointer() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let f = screen.frame
        let rect = "\(Int(f.minX)),\(Int(primaryHeight - f.maxY)),\(Int(f.width)),\(Int(f.height))"
        runTool("/usr/sbin/screencapture", ["-R", rect, newScreenshotURL().path])
    }

    // MARK: Text from the screen

    /// Pick an area, read the text in it, and put the text on the clipboard.
    private static func copyTextFromScreen() {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("perch-ocr-\(UUID().uuidString).png")
        runTool("/usr/sbin/screencapture", ["-i", "-x", temp.path]) { _ in
            defer { try? FileManager.default.removeItem(at: temp) }
            guard FileManager.default.fileExists(atPath: temp.path) else { return }   // cancelled with Escape
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            do {
                try VNImageRequestHandler(url: temp).perform([request])
            } catch {
                Log.info("text recognition failed: \(error.localizedDescription)")
                DispatchQueue.main.async { flash?("Could not read that") }
                return
            }
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            DispatchQueue.main.async {
                guard !text.isEmpty else { flash?("No text found"); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                flash?("Copied \(text.count) characters")
            }
        }
    }

    // MARK: Colour picker

    nonisolated(unsafe) private static var sampler: NSColorSampler?

    /// The system's magnifying colour picker; the colour's hex code goes on the clipboard.
    private static func pickColour() {
        DispatchQueue.main.async {
            let s = NSColorSampler()
            sampler = s
            s.show { colour in
                sampler = nil
                guard let rgb = colour?.usingColorSpace(.sRGB) else { return }
                let hex = String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                                 Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hex, forType: .string)
                flash?("Copied \(hex)")
            }
        }
    }
}
