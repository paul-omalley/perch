import AppKit
import ScreenCaptureKit
import RemapperCore

/// Hide Desktop and Focus Dim.
///
/// Hide Desktop covers the desktop icons without touching Finder: a window per screen sits just above the icons and shows the wallpaper (taken
/// from the wallpaper's own window, so a dynamic wallpaper is the picture it has right now). Clicks go through it.
///
/// Focus Dim puts a dark window per screen just behind the active window (or the active app's windows), so everything else is dimmed, while the
/// menu bar and the Dock are left alone. It follows the active window as you move between windows and apps.
/// Neither is saved as on: Perch never starts with a hidden desktop or a dimmed screen.
final class DesktopService: ObservableObject {
    static let shared = DesktopService()

    @Published private(set) var desktopHidden = false
    @Published private(set) var dimOn = false

    private var settings = DesktopSettings()
    private var covers: [CGDirectDisplayID: NSWindow] = [:]
    private var dims: [CGDirectDisplayID: NSWindow] = [:]
    private var refreshTimer: Timer?
    private var followTimer: Timer?
    private var lastAnchor: Int?
    private var observers: [NSObjectProtocol] = []

    // MARK: Settings

    func apply(_ s: DesktopSettings) {
        let old = settings
        settings = s.clamped
        GlobalHotKey.hideDesktop.register(keyCode: settings.hideDesktopKeyCode, modifiers: settings.hideDesktopModifiers)
        GlobalHotKey.focusDim.register(keyCode: settings.dimKeyCode, modifiers: settings.dimModifiers)
        if dimOn {
            if old.dimColor != settings.dimColor || old.dimStrength != settings.dimStrength { paintDims() }
            lastAnchor = nil; follow()
        }
    }

    // MARK: Hide Desktop

    func toggleHideDesktop() { desktopHidden ? showDesktop() : hideDesktop() }

    func hideDesktop() {
        guard !desktopHidden else { return }
        desktopHidden = true
        observe()
        Task { @MainActor in await self.coverDesktop() }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in await self?.coverDesktop() } }
        Log.info("hide desktop on")
    }

    func showDesktop() {
        guard desktopHidden else { return }
        desktopHidden = false
        refreshTimer?.invalidate(); refreshTimer = nil
        covers.values.forEach { $0.orderOut(nil); $0.close() }
        covers = [:]
        unobserveIfIdle()
        Log.info("hide desktop off")
    }

    /// Put a cover with the wallpaper on every screen.
    @MainActor private func coverDesktop() async {
        guard desktopHidden else { return }
        // How many pixels each screen really has per point: asking for more than that gives a picture that fills only part of the canvas.
        var scales: [CGDirectDisplayID: CGFloat] = [:]
        for screen in NSScreen.screens {
            if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID { scales[id] = screen.backingScaleFactor }
        }
        let wallpapers = await Self.wallpaperImages(scales: scales)
        guard desktopHidden else { return }
        var seen = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            seen.insert(id)
            let window = covers[id] ?? makeCover(for: screen, id: id)
            window.setFrame(screen.frame, display: false)
            let layer = window.contentView?.layer
            if let image = wallpapers[id] ?? Self.wallpaperFile(for: screen) {
                layer?.contents = image
                layer?.contentsGravity = .resizeAspectFill
                layer?.backgroundColor = nil
            } else {
                layer?.contents = nil
                layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor      // no wallpaper to show: a plain dark desktop
            }
            window.orderFrontRegardless()
        }
        for (id, window) in covers where !seen.contains(id) { window.orderOut(nil); window.close(); covers[id] = nil }
    }

    private func makeCover(for screen: NSScreen, id: CGDirectDisplayID) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer = CALayer()
        window.contentView = view
        covers[id] = window
        return window
    }

    /// The wallpaper of each display as it is now, from the wallpaper's own windows (so the icons are not in it).
    private static func wallpaperImages(scales: [CGDirectDisplayID: CGFloat]) async -> [CGDirectDisplayID: CGImage] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return [:] }
        // The wallpaper is drawn by the Dock, one window per display titled "Wallpaper-<id>", on a layer just below the desktop's own.
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        var windows = content.windows.filter { $0.title?.hasPrefix("Wallpaper-") == true }
        if windows.isEmpty { windows = content.windows.filter { $0.windowLayer < iconLevel && $0.owningApplication?.bundleIdentifier == "com.apple.dock" } }
        guard !windows.isEmpty else { return [:] }
        var result: [CGDirectDisplayID: CGImage] = [:]
        for display in content.displays {
            let filter = SCContentFilter(display: display, including: windows)
            let config = SCStreamConfiguration()
            let scale = scales[display.displayID] ?? 1
            config.width = Int((CGFloat(display.width) * scale).rounded())
            config.height = Int((CGFloat(display.height) * scale).rounded())
            config.showsCursor = false
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { result[display.displayID] = image }
        }
        return result
    }

    /// The wallpaper's picture file, for when the wallpaper cannot be copied (a still picture only: a moving one has no file to show).
    private static func wallpaperFile(for screen: NSScreen) -> CGImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen), let image = NSImage(contentsOf: url) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Testing only: save the picture each cover shows, small, as <prefix>-cover-<display>.png.
    func saveCovers(prefix: String) {
        for (id, window) in covers {
            guard let image = window.contentView?.layer?.contents else { continue }
            let cg = image as! CGImage
            let rep = NSBitmapImageRep(cgImage: cg)
            let scale = 900.0 / Double(cg.width)
            let small = NSImage(size: NSSize(width: 900, height: Double(cg.height) * scale))
            small.lockFocus(); NSImage(cgImage: cg, size: .zero).draw(in: NSRect(origin: .zero, size: small.size)); small.unlockFocus()
            _ = rep
            if let tiff = small.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(prefix)-cover-\(id).png"))
            }
        }
    }

    /// Testing only: what each cover is showing, in words.
    var coverSummary: String {
        covers.map { id, window in
            guard let image = window.contentView?.layer?.contents else { return "display \(id): no picture (plain fill)" }
            let cg = image as! CGImage
            var px = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.interpolationQuality = .medium
            ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            // The four corners: a picture that fills only part of the screen has black ones.
            var corners: [String] = []
            for (cx, cy) in [(0.0, 0.0), (0.97, 0.0), (0.0, 0.97), (0.97, 0.97)] {
                if let piece = cg.cropping(to: CGRect(x: Double(cg.width) * cx, y: Double(cg.height) * cy, width: Double(cg.width) * 0.03, height: Double(cg.height) * 0.03)) {
                    var q = [UInt8](repeating: 0, count: 4)
                    let c2 = CGContext(data: &q, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    c2?.interpolationQuality = .medium
                    c2?.draw(piece, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    corners.append("\(q[0]),\(q[1]),\(q[2])")
                }
            }
            return "display \(id): picture \(cg.width)x\(cg.height), average colour \(px[0]),\(px[1]),\(px[2]), corners (top-left, top-right, bottom-left, bottom-right) \(corners.joined(separator: " | "))"
        }.joined(separator: " | ")
    }

    // MARK: Focus Dim

    func toggleDim() { dimOn ? dimOff() : dimOnNow() }

    func dimOnNow() {
        guard !dimOn else { return }
        dimOn = true
        observe()
        lastAnchor = nil
        follow()
        followTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.follow() }
        Log.info("focus dim on")
    }

    func dimOff() {
        guard dimOn else { return }
        dimOn = false
        followTimer?.invalidate(); followTimer = nil
        let windows = Array(dims.values)
        dims = [:]
        let animates = settings.dimAnimates
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = animates ? 0.25 : 0
            windows.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: { windows.forEach { $0.orderOut(nil); $0.close() } })
        unobserveIfIdle()
        Log.info("focus dim off")
    }

    /// Keep the dimming just behind the active window.
    private func follow() {
        guard dimOn else { return }
        let anchor = Self.anchorWindow(mode: settings.dimMode)
        guard anchor?.number != lastAnchor else { return }
        let firstShow = lastAnchor == nil
        lastAnchor = anchor?.number
        guard let anchor else { dims.values.forEach { $0.orderOut(nil) }; return }
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            let window = dims[id] ?? makeDim(for: screen, id: id)
            window.setFrame(screen.frame, display: false)
            let wasHidden = !window.isVisible
            if settings.dimAnimates && (wasHidden || firstShow) { window.alphaValue = 0 }
            window.order(.below, relativeTo: anchor.number)
            if settings.dimAnimates {
                NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.22; window.animator().alphaValue = 1 }
            } else { window.alphaValue = 1 }
        }
    }

    private func paintDims() {
        let c = settings.dimColor
        let colour = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: settings.dimStrength)
        dims.values.forEach { $0.contentView?.layer?.backgroundColor = colour.cgColor }
    }

    private func makeDim(for screen: NSScreen, id: CGDirectDisplayID) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .normal                                   // it is put just behind the active window, so it must be an ordinary window
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer = CALayer()
        window.contentView = view
        dims[id] = window
        paintDims()
        return window
    }

    /// The window the dimming sits behind, from the windows on screen, front to back.
    private static func anchorWindow(mode: DimMode) -> ScreenWindow? {
        guard let front = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let windows: [ScreenWindow] = info.compactMap { w in
            guard let number = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int,
                  let layer = w[kCGWindowLayer as String] as? Int else { return nil }
            if (w[kCGWindowAlpha as String] as? Double ?? 1) < 0.05 { return nil }
            // Perch's own dimming and cover windows are not windows to stand behind.
            if pid == Int(ProcessInfo.processInfo.processIdentifier), (w[kCGWindowName as String] as? String) == nil, layer == 0 { return nil }
            return ScreenWindow(number: number, pid: pid, layer: layer)
        }
        return FocusDimRules.anchor(mode: mode, windows: windows, frontPid: Int(front))
    }

    // MARK: Watching

    private func observe() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.desktopHidden { Task { @MainActor in await self.coverDesktop() } }
            self.lastAnchor = nil; self.follow()
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.desktopHidden { Task { @MainActor in await self.coverDesktop() } }
            self.dims.values.forEach { $0.orderOut(nil); $0.close() }; self.dims = [:]
            self.lastAnchor = nil; self.follow()
        })
    }

    private func unobserveIfIdle() {
        guard !desktopHidden, !dimOn else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers = []
    }
}
