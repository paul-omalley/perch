// Spike 1: does NSWindow.sharingType = .none hide a window from capture?
// Run: swift tools/capture-spike/main.swift   (needs Screen Recording for the terminal)
// Opens a bright magenta panel, captures the main display with ScreenCaptureKit and
// with /usr/sbin/screencapture, counts magenta pixels, repeats with .readOnly as control.
import AppKit
import ScreenCaptureKit

func magentaCount(_ image: CGImage) -> Int {
    let w = image.width, h = image.height
    guard w > 0, h > 0 else { return 0 }
    var data = [UInt8](repeating: 0, count: w * h * 4)
    let space = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    var n = 0
    var i = 0
    while i < data.count {
        let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2])
        if r > 200 && b > 200 && g < 80 { n += 1 }
        i += 4
    }
    return n
}

func sckCount() async -> String {
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { return "no display" }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.width = display.width * 2
        cfg.height = display.height * 2
        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        return String(magentaCount(img))
    } catch {
        return "error: \(error)"
    }
}

func screencaptureCount() -> String {
    let path = NSTemporaryDirectory() + "capture-spike-\(UUID().uuidString).png"
    defer { try? FileManager.default.removeItem(atPath: path) }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", path]
    let err = Pipe()
    p.standardError = err
    do { try p.run() } catch { return "error: \(error)" }
    p.waitUntilExit()
    let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    guard p.terminationStatus == 0, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        return "error: status \(p.terminationStatus) \(msg)"
    }
    return String(magentaCount(img))
}

@MainActor func run(_ type: NSWindow.SharingType, label: String) async {
    // Use the display ScreenCaptureKit and screencapture capture by default (CGMainDisplayID), not NSScreen.main.
    let screen = NSScreen.screens.first(where: {
        ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == CGMainDisplayID()
    }) ?? NSScreen.screens[0]
    let size = NSSize(width: 600, height: 400)
    let origin = NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2)
    let panel = NSPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    panel.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
    panel.isOpaque = true
    panel.hasShadow = false
    panel.level = .screenSaver
    panel.sharingType = type
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.orderFrontRegardless()
    print("\(label): panel visible = \(panel.isVisible), frame = \(panel.frame)")
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    let sck = await sckCount()
    let sc = screencaptureCount()
    print("\(label): ScreenCaptureKit magenta pixels = \(sck); screencapture magenta pixels = \(sc)")
    panel.orderOut(nil)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
Task { @MainActor in
    await run(.readOnly, label: "control (.readOnly)")
    await run(.none, label: "test (.none)")
    exit(0)
}
app.run()
