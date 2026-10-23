import AppKit
import ScreenCaptureKit
import RemapperCore

/// `--zoom-check <prefix>`: show Zoom on the main display for a moment, draw a few synthetic strokes through the model and the view, save a picture
/// of the result to `<prefix>-zoom.png` (and the picture Copy and Save would make to `<prefix>-export.png`), show the break timer for a second and
/// save `<prefix>-break.png`, then write `<prefix>-report.txt` and quit (testing; launch with `open -n -a` so Perch's Screen Recording permission
/// applies). The screen flashes for a few seconds. Nothing is left showing, the pointer is put back, and the clipboard is never touched.
enum ZoomToolsCheck {
    @MainActor static func run(prefix: String) async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()                     // a check has no run loop of the app's own, so windows and activation need this
        let start = CGEvent(source: nil)?.location ?? .zero
        var report: [String] = []
        func say(_ s: String) { report.append(s); Log.info("zoom check: \(s)") }
        func verdict(_ ok: Bool, _ what: String) { say("\(what): \(ok ? "PASS" : "FAIL")") }
        let service = ZoomToolsService.shared
        defer {
            service.shutdown()
            CGWarpMouseCursorPosition(start)
            try? report.joined(separator: "\n").write(toFile: prefix + "-report.txt", atomically: true, encoding: .utf8)
        }

        let main = CGDisplayBounds(CGMainDisplayID())
        say("main display \(Int(main.width)) x \(Int(main.height)) points; Screen Recording \(Permissions.screenRecording ? "granted" : "NOT granted")")
        guard Permissions.screenRecording else { say("SKIPPED: Zoom needs Screen Recording, which this launch does not have"); return }

        var settings = ZoomToolsSettings()
        settings.zoomAnimates = false; settings.breakSound = false; settings.zoomStartLevel = 2
        service.apply(settings)
        CGWarpMouseCursorPosition(CGPoint(x: main.midX, y: main.midY))
        try? await Task.sleep(nanoseconds: 250_000_000)

        // 1. Zoom opens at the start level on the pointer's display.
        service.begin(.zoom)
        guard await wait({ service.currentSession != nil }, seconds: 5), let session = service.currentSession else { say("FAIL: Zoom did not open"); return }
        try? await Task.sleep(nanoseconds: 900_000_000)
        verdict(service.isZoomShowing && abs(session.level - 2) < 0.01, "zoom opened at 2x (level \(String(format: "%.2f", session.level)))")
        verdict(session.window.isVisible, "overlay window visible")
        // Informational: this check has no app run loop of its own, so activation may not complete here; in the running app it does.
        say("note: overlay key \(session.window.isKeyWindow), Perch active \(NSApp.isActive), front app \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")")
        let size = session.size
        verdict(abs(size.width - main.width) < 1 && abs(size.height - main.height) < 1, "overlay covers the display (\(Int(size.width)) x \(Int(size.height)))")

        // 2. Pan: the pointer at a quarter across shows the picture shifted by that much.
        session.testMove(to: CGPoint(x: size.width * 0.25, y: size.height * 0.3))
        let o = session.canvas.origin
        verdict(abs(o.x + size.width * 0.25) < 1 && abs(o.y + size.height * 0.3) < 1, "pan follows the pointer (corner \(Int(o.x)), \(Int(o.y)))")
        session.testMove(to: CGPoint(x: 0, y: 0))
        verdict(session.canvas.origin == .zero, "pointer at the top left shows the picture's top left")
        session.zoom(by: 2)
        verdict(abs(session.level - 2.5) < 0.01, "two notches in is 2.5x (level \(String(format: "%.2f", session.level)))")
        session.zoom(by: -2)
        session.testMove(to: CGPoint(x: size.width * 0.5, y: size.height * 0.5))

        // 3. Draw a few strokes through the model and the view: the first click enters drawing and freezes the picture.
        let w = size.width, h = size.height
        session.testMove(to: CGPoint(x: w * 0.30, y: h * 0.62))
        let frozen = session.canvas.origin
        session.testPress(at: CGPoint(x: w * 0.30, y: h * 0.62))
        for i in 1...40 {
            let t = Double(i) / 40
            session.testDrag(to: CGPoint(x: w * (0.30 + 0.40 * t), y: h * (0.62 + 0.06 * sin(t * 6.28 * 2))))
        }
        session.testRelease()
        verdict(session.isDrawing && session.canvas.origin == frozen, "a click while zoomed starts drawing and freezes the picture")
        session.testDrawKey("g")
        session.testPress(at: CGPoint(x: w * 0.30, y: h * 0.30), modifiers: DrawModifiers(rectangleKey: true))
        session.testDrag(to: CGPoint(x: w * 0.46, y: h * 0.44), modifiers: DrawModifiers(rectangleKey: true)); session.testRelease()
        session.testDrawKey("b")
        session.testPress(at: CGPoint(x: w * 0.52, y: h * 0.30), modifiers: DrawModifiers(ellipseKey: true))
        session.testDrag(to: CGPoint(x: w * 0.70, y: h * 0.44), modifiers: DrawModifiers(ellipseKey: true)); session.testRelease()
        session.testDrawKey("o")
        session.testPress(at: CGPoint(x: w * 0.30, y: h * 0.52), modifiers: DrawModifiers(shift: true, rectangleKey: true))
        session.testDrag(to: CGPoint(x: w * 0.46, y: h * 0.48), modifiers: DrawModifiers(shift: true, rectangleKey: true)); session.testRelease()
        session.testDrawKey("y", shift: true)
        session.testPress(at: CGPoint(x: w * 0.50, y: h * 0.50), modifiers: DrawModifiers(shift: true))
        session.testDrag(to: CGPoint(x: w * 0.72, y: h * 0.50), modifiers: DrawModifiers(shift: true)); session.testRelease()
        session.testDrawKey("p")
        session.testDrawKey("t")
        session.testPress(at: CGPoint(x: w * 0.32, y: h * 0.74))
        session.testType("Perch zoom and draw"); session.testFinishText()
        verdict(session.board.items.count == 6, "a freehand line, rectangle, ellipse, arrow, highlighter line and a text note were kept (\(session.board.items.count) items)")

        // 4. Undo, erase and the boards.
        session.testDrawKey("r")
        session.testPress(at: CGPoint(x: w * 0.8, y: h * 0.8)); session.testDrag(to: CGPoint(x: w * 0.9, y: h * 0.9)); session.testRelease()
        verdict(session.board.items.count == 7, "an extra stroke made")
        session.testUndo()
        verdict(session.board.items.count == 6, "undo took it away")
        session.testDrawKey("w")
        verdict(session.canvas.backdrop == .white, "W made a whiteboard")
        session.testDrawKey("w")
        verdict(session.canvas.backdrop == .picture, "W again gave the picture back")
        try? await Task.sleep(nanoseconds: 500_000_000)
        let shot = await captureDisplay(CGMainDisplayID(), to: prefix + "-zoom.png")
        verdict(shot, "screenshot of the display with the overlay on it (\(prefix)-zoom.png)")

        // 5. What Copy and Save would produce: the same picture at the display's pixel size.
        if let image = session.renderedImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: prefix + "-export.png"))
            let scale = session.screen.backingScaleFactor
            verdict(image.width == Int((size.width * scale).rounded()) && image.height == Int((size.height * scale).rounded()), "export is \(image.width) x \(image.height) pixels (\(prefix)-export.png)")
        } else {
            verdict(false, "export picture made")
        }

        // 6. A whiteboard with the drawing on it, for a second look at the board path.
        session.testDrawKey("k")
        try? await Task.sleep(nanoseconds: 300_000_000)
        _ = await captureDisplay(CGMainDisplayID(), to: prefix + "-blackboard.png")
        session.testDrawKey("k")

        service.endSession()
        try? await Task.sleep(nanoseconds: 300_000_000)
        verdict(!service.isSessionShowing && !session.window.isVisible, "Zoom left, nothing showing")

        // 7. Draw alone starts on a plain picture (1x) and a break timer comes up on the same display.
        service.begin(.draw)
        if await wait({ service.currentSession != nil }, seconds: 5), let d = service.currentSession {
            try? await Task.sleep(nanoseconds: 300_000_000)
            verdict(d.isDrawing && abs(d.level - 1) < 0.01, "Draw without Zoom opens at 1x")
            service.endSession()
        } else { say("FAIL: Draw did not open") }
        try? await Task.sleep(nanoseconds: 250_000_000)

        service.startBreak(minutes: 5)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        if let b = service.currentBreak {
            verdict(b.phase == .running && b.window.isVisible, "break timer showing: \(b.text.replacingOccurrences(of: "|", with: " "))")
            b.adjust(minutes: 1)
            try? await Task.sleep(nanoseconds: 250_000_000)
            verdict(b.timer.remainingSeconds(at: ProcessInfo.processInfo.systemUptime) > 5 * 60, "a minute added (\(b.text.replacingOccurrences(of: "|", with: " ")))")
            _ = await captureDisplay(CGMainDisplayID(), to: prefix + "-break.png")
            service.toggleBreak()
            try? await Task.sleep(nanoseconds: 250_000_000)
            verdict(!service.isBreakRunning, "break timer ended by starting it again")
        } else { say("FAIL: the break timer did not start") }

        // 8. The end of a break, on a clock of its own so it takes no waiting: the message, the count up, and the sound asked for once.
        if let screen = NSScreen.screens.first {
            var now: TimeInterval = 5000
            var soundPlays = 0
            var withSound = settings; withSound.breakSound = true
            let over = BreakSession(screen: screen, settings: withSound, minutes: 1, clock: { now })
            over.playSound = { _ in soundPlays += 1 }
            over.window.orderFrontRegardless()
            now += 60.4; over.tick()
            now += 12.2; over.tick()
            now += 1.0; over.tick()
            verdict(over.phase == .expired && soundPlays == 1, "break over: sound played once (\(soundPlays)), shows \(over.text.replacingOccurrences(of: "|", with: " "))")
            try? await Task.sleep(nanoseconds: 350_000_000)
            _ = await captureDisplay(CGDirectDisplayID(screenID(screen)), to: prefix + "-break-over.png")
            over.close()
        }
        verdict(!service.isSessionShowing && !service.isBreakRunning, "nothing left showing")
    }

    private static func screenID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32) ?? CGMainDisplayID()
    }

    @MainActor private static func wait(_ condition: () -> Bool, seconds: Double) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    /// The whole display as the compositor shows it, our overlay included.
    @MainActor private static func captureDisplay(_ id: CGDirectDisplayID, to path: String) async -> Bool {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == id }) else { return false }
        let config = SCStreamConfiguration()
        let mode = CGDisplayCopyDisplayMode(id)
        config.width = mode?.pixelWidth ?? display.width; config.height = mode?.pixelHeight ?? display.height
        config.showsCursor = false
        let filter = SCContentFilter(display: display, excludingWindows: [])
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}
