import AppKit
import CoreGraphics
import RemapperCore

/// What the "Test capture" button found.
enum CaptureCheckResult: Equatable {
    /// With exclusion on, the test strip was left out of two of Perch's own screen captures after a control capture of the same strip
    /// (sharing allowed) had shown it.
    case hidden
    /// The strip showed up in the capture. `exclusionWasOn` says whether the window was set to be left out: if so, exclusion is not
    /// working on this Mac.
    case visible(exclusionWasOn: Bool)
    /// Perch could not capture the screen: Screen Recording is not allowed for it.
    case needsScreenRecording
    /// The test could not tell (no display, the strip never appeared, or the test was cancelled).
    case couldNotRun

    /// The text for the page. The test covers Perch's own capture (ScreenCaptureKit, the same family Zoom and QuickTime use) and
    /// the `screencapture` tool (Spike 1); it has not been checked against another app's share, so no message promises that.
    var message: String {
        switch self {
        case .hidden:
            return "The window stayed out of Perch's test capture. Other apps' screen sharing can behave differently, so try a short test share before you present."
        case .visible(exclusionWasOn: false):
            return "The window showed up in the test capture, which is what happens with \u{201C}Exclude from screen sharing\u{201D} off. Turn the setting on and test again."
        case .visible(exclusionWasOn: true):
            return "The window was still captured with \u{201C}Exclude from screen sharing\u{201D} on, so exclusion is not working on this Mac. Keep the teleprompter on a display that is not being shared."
        case .needsScreenRecording:
            return "Perch needs Screen Recording access to run this test. Allow it in System Settings, Privacy & Security, Screen & System Audio Recording, then test again."
        case .couldNotRun:
            return "The test could not tell either way. Check that a display is connected and try again."
        }
    }
}

/// The "Test capture" check. It puts a bright magenta strip inside the teleprompter window's frame (a separate, borderless window that
/// shares the live window's level, Spaces behaviour and sharing type, so no script text is ever on show and nothing on the live window
/// is touched), captures that display with ScreenCaptureKit, and counts the strip's magenta pixels. With exclusion on it first captures the
/// strip with sharing allowed (a control, so a strip that was only slow to appear cannot read as hidden), then with exclusion on, and says
/// "hidden" only when the control showed the strip and two captures with exclusion on did not. The strip is removed afterwards whatever
/// happens. Without Screen Recording it returns `.needsScreenRecording`.
@MainActor
enum CaptureCheck {
    /// How long to wait after a window change for the window server to draw it before capturing.
    private static let settle: UInt64 = 450_000_000

    static func run() async -> CaptureCheckResult {
        let live = TeleprompterService.shared.liveWindow
        let settings = TeleprompterService.shared.settings
        let excluded = live?.sharingType == NSWindow.SharingType.none || (live == nil && settings.excludeFromCapture)

        guard let screen = screen(for: live?.frame),
              let displayID = TeleprompterScreens.displayID(screen),
              let target = ScreenSnapshot.targets().first(where: { $0.displayID == displayID }) else { return .couldNotRun }

        let panelFrame = live?.frame ?? TeleprompterPlacement.restore(
            saved: TeleprompterFrames.saved(for: screen), visible: screen.visibleFrame, snapToTop: settings.snapToTop)
        let stripFrame = CaptureProbe.stripFrame(inside: panelFrame)

        let probe = makeProbe(frame: stripFrame, level: live?.level, behaviour: live?.collectionBehavior,
                              sharing: excluded ? .none : .readOnly)
        defer {
            probe.orderOut(nil)
            probe.close()
        }
        probe.orderFrontRegardless()

        // The control (sharing allowed) is captured first, so a strip that was only slow to appear can never read as "hidden".
        var control: CaptureProbe.Presence?
        var tests: [CaptureProbe.Presence] = []
        do {
            for _ in 0..<6 {
                switch CaptureProbe.nextStep(excluded: excluded, control: control, tests: tests) {
                case .captureControl:
                    probe.sharingType = .readOnly
                    guard let presence = try await measure(probe, target: target, screenFrame: screen.frame, strip: stripFrame) else {
                        return .needsScreenRecording
                    }
                    control = presence
                case .captureTest:
                    probe.sharingType = excluded ? .none : .readOnly
                    guard let presence = try await measure(probe, target: target, screenFrame: screen.frame, strip: stripFrame) else {
                        return .needsScreenRecording
                    }
                    tests.append(presence)
                case .done(.visible(let exclusionWasOn)): return .visible(exclusionWasOn: exclusionWasOn)
                case .done(.hidden): return .hidden
                case .done(.inconclusive): return .couldNotRun
                }
            }
            return .couldNotRun
        } catch {
            return .couldNotRun      // cancelled while waiting; the strip is removed by the defer above
        }
    }

    // MARK: Pieces

    /// The display holding the window, else the one with the pointer (where the window would open).
    private static func screen(for frame: CGRect?) -> NSScreen? {
        if let frame {
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            if let hit = NSScreen.screens.first(where: { $0.frame.contains(centre) }) { return hit }
            if let best = NSScreen.screens.max(by: { $0.frame.intersection(frame).area < $1.frame.intersection(frame).area }),
               best.frame.intersects(frame) { return best }
        }
        return TeleprompterScreens.pointerScreen()
    }

    private static func makeProbe(frame: CGRect, level: NSWindow.Level?, behaviour: NSWindow.CollectionBehavior?,
                                  sharing: NSWindow.SharingType) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = true
        panel.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        panel.hasShadow = false
        panel.alphaValue = 1
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = level ?? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
        panel.collectionBehavior = behaviour ?? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.sharingType = sharing
        panel.setFrame(frame, display: true)
        return panel
    }

    /// Waits for the window server, captures the display, and reports how much of the strip is magenta. `nil` when the capture failed.
    private static func measure(_ probe: NSPanel, target: ScreenSnapshot.Target, screenFrame: CGRect, strip: CGRect) async throws -> CaptureProbe.Presence? {
        probe.displayIfNeeded()
        try await Task.sleep(nanoseconds: settle)
        guard let image = await ScreenSnapshot.captureAll([target])[target.displayID] else { return nil }
        let rect = CaptureProbe.pixelRect(for: strip, onScreen: screenFrame, imageWidth: image.width, imageHeight: image.height)
        guard !rect.isEmpty, let cropped = image.cropping(to: rect) else { return .absent }
        let (matching, total) = countMagenta(in: cropped)
        return CaptureProbe.presence(matching: matching, of: total)
    }

    private static func countMagenta(in image: CGImage) -> (matching: Int, total: Int) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return (0, 0) }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var matching = 0
        for i in 0..<(width * height) {
            if CaptureProbe.isMagenta(r: pixels[i * 4], g: pixels[i * 4 + 1], b: pixels[i * 4 + 2]) { matching += 1 }
        }
        return (matching, width * height)
    }
}

private extension CGRect {
    var area: CGFloat { isNull || isEmpty ? 0 : width * height }
}
