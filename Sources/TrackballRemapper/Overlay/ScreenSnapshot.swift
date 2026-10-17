import AppKit
import ScreenCaptureKit

/// One-off screen grabs for the magnifier, taken once per activation (as Logi
/// does). Uses `SCScreenshotManager` rather than `CGDisplayCreateImage` /
/// `CGWindowListCreateImage`, which Apple has obsoleted for new builds.
///
/// Needs Screen Recording. Capture happens *before* the overlay windows exist, so
/// there is no need to exclude them.
enum ScreenSnapshot {
    struct Target {
        let displayID: CGDirectDisplayID
        let pixelWidth: Int
        let pixelHeight: Int
    }

    /// Main thread only (reads NSScreen).
    static func targets() -> [Target] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { return nil }
            let scale = screen.backingScaleFactor
            return Target(displayID: id,
                          pixelWidth: Int((screen.frame.width * scale).rounded()),
                          pixelHeight: Int((screen.frame.height * scale).rounded()))
        }
    }

    /// Capture every display in parallel. A display that fails is simply absent.
    static func captureAll(_ targets: [Target]) async -> [CGDirectDisplayID: CGImage] {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            Log.info("screen capture unavailable: \(error.localizedDescription)")
            return [:]
        }

        return await withTaskGroup(of: (CGDirectDisplayID, CGImage?).self) { group in
            for target in targets {
                guard let display = content.displays.first(where: { $0.displayID == target.displayID }) else { continue }
                group.addTask {
                    let filter = SCContentFilter(display: display, excludingWindows: [])
                    let config = SCStreamConfiguration()
                    config.width = target.pixelWidth
                    config.height = target.pixelHeight
                    config.showsCursor = false
                    config.captureResolution = .best
                    do {
                        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                        return (target.displayID, image)
                    } catch {
                        Log.info("snapshot failed for display \(target.displayID): \(error.localizedDescription)")
                        return (target.displayID, nil)
                    }
                }
            }
            var result: [CGDirectDisplayID: CGImage] = [:]
            for await (id, image) in group {
                if let image { result[id] = image }
            }
            return result
        }
    }
}
