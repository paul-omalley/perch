import AppKit
import ScreenCaptureKit

/// Captures this app's own settings window to a PNG, so the real rendering
/// (the window's own chrome and the Material content in it) can be checked without a person at the screen.
enum WindowSnapshot {
    static func capture(titleContains title: String, to path: String) async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let bundleID = Bundle.main.bundleIdentifier
            guard let window = content.windows.first(where: {
                $0.owningApplication?.bundleIdentifier == bundleID && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier && ($0.title ?? "").contains(title)
            }) else {
                Log.info("snapshot: no window titled '\(title)' found")
                return false
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            config.width = Int((window.frame.width * scale).rounded())
            config.height = Int((window.frame.height * scale).rounded())
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: image)
            guard let png = rep.representation(using: .png, properties: [:]) else { return false }
            try png.write(to: URL(fileURLWithPath: path))
            Log.info("snapshot written to \(path)")
            return true
        } catch {
            Log.info("snapshot failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Capture the overlay window the pointer is on (the lens or spotlight), to check it renders.
    static func captureOverlay(to path: String, at appKitPoint: CGPoint? = nil) async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let bundleID = Bundle.main.bundleIdentifier
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let m = appKitPoint ?? NSEvent.mouseLocation
            let pointer = CGPoint(x: m.x, y: primaryHeight - m.y)      // to top-left display coordinates
            guard let window = content.windows.first(where: {
                $0.owningApplication?.bundleIdentifier == bundleID && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier && ($0.title ?? "").isEmpty && $0.frame.contains(pointer)
            }) else {
                Log.info("snapshot: no overlay window under the pointer")
                return false
            }
            // Also the whole display as the compositor shows it, our overlay included. This is
            // what a person sees, so it checks the lens independently of the per-window path.
            if let display = content.displays.first(where: { $0.frame.contains(pointer) }) ?? content.displays.first {
                let dFilter = SCContentFilter(display: display, excludingWindows: [])
                let dConfig = SCStreamConfiguration()
                dConfig.width = display.width
                dConfig.height = display.height
                dConfig.showsCursor = false
                let shot = try await SCScreenshotManager.captureImage(contentFilter: dFilter, configuration: dConfig)
                if let dPNG = NSBitmapImageRep(cgImage: shot).representation(using: .png, properties: [:]) {
                    try dPNG.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "_display.png")))
                    Log.info("display snapshot written")
                }
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let config = SCStreamConfiguration()
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            config.width = Int((window.frame.width * scale).rounded())
            config.height = Int((window.frame.height * scale).rounded())
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
            try png.write(to: URL(fileURLWithPath: path))
            Log.info("overlay snapshot written to \(path)")

            return true
        } catch {
            Log.info("overlay snapshot failed: \(error.localizedDescription)")
            return false
        }
    }
}
