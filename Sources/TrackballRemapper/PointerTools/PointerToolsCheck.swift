import AppKit
import ScreenCaptureKit
import RemapperCore

/// `--pointer-tools-check <prefix>`: exercise Cursor Wrap, Auto Hide Cursor, the spotlight and Mouse Jump against the real screen, log what
/// happened and save pictures, then quit (testing; launch with `open -n -a` so Perch's Screen Recording permission applies). The pointer is
/// put back where it was.
enum PointerToolsCheck {
    @MainActor static func run(prefix: String) async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let start = CGEvent(source: nil)?.location ?? .zero
        var report: [String] = []
        func say(_ s: String) { report.append(s); Log.info("pointer tools check: \(s)") }
        defer { CGWarpMouseCursorPosition(start); try? report.joined(separator: "\n").write(toFile: prefix + "-report.txt", atomically: true, encoding: .utf8) }

        var displays: [CGRect] = []
        var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &n)
        displays = ids.prefix(Int(n)).map { CGDisplayBounds($0) }
        say("displays: \(displays.map { NSStringFromRect($0) })")

        // 1. Cursor Wrap with a pushed move at the left edge (a single display is allowed for the check).
        var tools = PointerToolsSettings(); tools.wrapEnabled = true; tools.wrapOnSingleDisplay = true
        PointerToolsService.shared.apply(tools)
        let union = displays.dropFirst().reduce(displays.first ?? .zero) { $0.union($1) }
        let edgeY = union.minY + 300
        CGWarpMouseCursorPosition(CGPoint(x: union.minX + 8, y: edgeY))
        try? await Task.sleep(nanoseconds: 200_000_000)
        CGWarpMouseCursorPosition(CGPoint(x: union.minX, y: edgeY))
        try? await Task.sleep(nanoseconds: 100_000_000)
        if let push = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: union.minX, y: edgeY), mouseButton: .left) {
            push.setIntegerValueField(.mouseEventDeltaX, value: -6)
            if let ns = NSEvent(cgEvent: push) { PointerToolsService.shared.handleForTesting(ns) }
        }
        try? await Task.sleep(nanoseconds: 400_000_000)
        let after = CGEvent(source: nil)?.location ?? .zero
        say("wrap: left edge at (\(union.minX), \(edgeY)) pushed left -> pointer now at (\(after.x), \(after.y)); far right edge is \(union.maxX); \(after.x > union.maxX - 10 ? "PASS" : "FAIL")")
        tools.wrapEnabled = false
        PointerToolsService.shared.apply(tools)

        // 2. Auto Hide Cursor: hide for real and compare the screen with the pointer drawn.
        CGWarpMouseCursorPosition(CGPoint(x: union.minX + 400, y: union.minY + 400))
        try? await Task.sleep(nanoseconds: 300_000_000)
        let shown = await pointerPixels(around: CGPoint(x: union.minX + 400, y: union.minY + 400))
        CursorHider.hide()
        say("hide: Perch says hidden = \(CursorHider.hidden)")
        try? await Task.sleep(nanoseconds: 400_000_000)
        let hidden = await pointerPixels(around: CGPoint(x: union.minX + 400, y: union.minY + 400))
        CursorHider.show()
        say("show: Perch says hidden = \(CursorHider.hidden)")
        if let a = shown, let b = hidden { say("hide picture: \(a == b ? "FAIL (pointer pixels did not change)" : "PASS (pointer pixels changed)")") } else { say("hide picture: no screenshot (Screen Recording?)") }

        // 3. Spotlight: shown by a real double tap of Control (synthetic key events), then looked at.
        tools = PointerToolsSettings(); tools.spotlightEnabled = true
        PointerToolsService.shared.apply(tools)
        CGWarpMouseCursorPosition(CGPoint(x: union.minX + 500, y: union.minY + 400))
        try? await Task.sleep(nanoseconds: 300_000_000)
        let t0 = ProcessInfo.processInfo.systemUptime
        for (offset, down) in [(0.0, true), (0.06, false), (0.20, true), (0.26, false)] {
            if let e = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: down ? [.control] : [], timestamp: t0 + offset, windowNumber: 0,
                                        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 59) {
                PointerToolsService.shared.handleForTesting(e)
            }
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        say("spotlight after a double tap of Control: \(PointerToolsService.shared.isSpotlightShowing ? "PASS (showing)" : "FAIL (not showing)")")
        _ = await WindowSnapshot.captureOverlay(to: prefix + "-spotlight.png")
        PointerToolsService.shared.endSpotlight(immediately: true)
        try? await Task.sleep(nanoseconds: 300_000_000)
        PointerToolsService.shared.showSpotlight()
        try? await Task.sleep(nanoseconds: 500_000_000)
        say("spotlight via showSpotlight: \(PointerToolsService.shared.isSpotlightShowing ? "PASS" : "FAIL")")
        PointerToolsService.shared.endSpotlight(immediately: true)
        tools.spotlightEnabled = false
        PointerToolsService.shared.apply(tools)

        // 4. Mouse Jump: open the map, look at it, click a display on it, and see where the pointer went.
        tools = PointerToolsSettings(); tools.jumpEnabled = true
        PointerToolsService.shared.apply(tools)
        PointerToolsService.shared.showJump()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        say("jump map showing: \(PointerToolsService.shared.isJumpShowing ? "PASS" : "FAIL")")
        _ = await WindowSnapshot.captureOverlay(to: prefix + "-jump.png", at: NSEvent.mouseLocation)
        if let last = displays.last {
            PointerToolsService.shared.move(to: CGPoint(x: last.midX, y: last.midY))
            try? await Task.sleep(nanoseconds: 300_000_000)
            let p = CGEvent(source: nil)?.location ?? .zero
            say("jump move to the centre of the last display: pointer at (\(p.x), \(p.y)); \(abs(p.x - last.midX) < 3 && abs(p.y - last.midY) < 3 ? "PASS" : "FAIL")")
        }
        PointerToolsService.shared.closeJump()
        say("jump closed: \(PointerToolsService.shared.isJumpShowing ? "FAIL" : "PASS")")
        PointerToolsService.shared.shutdown()
        say("pointer shown again at the end: \(CursorHider.hidden ? "FAIL" : "PASS")")
    }

    /// The screen around a point, with the pointer drawn if it is visible, as raw bytes to compare.
    @MainActor private static func pointerPixels(around p: CGPoint) async -> Data? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { CGDisplayBounds($0.displayID).contains(p) }) else { return nil }
        let bounds = CGDisplayBounds(display.displayID)
        let config = SCStreamConfiguration()
        config.showsCursor = true
        config.width = Int(bounds.width); config.height = Int(bounds.height)
        config.sourceRect = CGRect(x: p.x - bounds.minX - 40, y: p.y - bounds.minY - 40, width: 80, height: 80)
        config.width = 160; config.height = 160
        let filter = SCContentFilter(display: display, excludingWindows: [])
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        return data
    }
}
