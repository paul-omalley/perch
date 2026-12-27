import AppKit
import Combine
import ScreenCaptureKit
import RemapperCore

/// Hide Desktop and Focus Dim.
///
/// Hide Desktop covers the desktop icons without touching Finder: a window per screen sits just above the icons and shows the wallpaper (taken
/// from the wallpaper's own window, so a dynamic wallpaper is the picture it has right now). Clicks go through it.
///
/// Focus Dim puts a dark window per screen just behind the active window (or the active app's windows), so everything else is dimmed, while the
/// menu bar and the Dock are left alone. It follows the active window as you move between windows and apps.
/// Both come back at the next start if they were on, unless "Turn back on when Perch starts" is off.
final class DesktopService: ObservableObject {
    static let shared = DesktopService()

    @Published private(set) var desktopHidden = false
    @Published private(set) var dimOn = false

    private var settings = DesktopSettings()
    private var covers: [CGDirectDisplayID: NSWindow] = [:]
    private var dims: [CGDirectDisplayID: NSWindow] = [:]
    private var refreshTimer: Timer?
    private var followTimer: Timer?
    private var follower = DimFollower()
    private var observers: [NSObjectProtocol] = []

    // MARK: Settings

    func apply(_ s: DesktopSettings) {
        let old = settings
        settings = s.clamped
        GlobalHotKey.hideDesktop.register(keyCode: settings.hideDesktopKeyCode, modifiers: settings.hideDesktopModifiers)
        GlobalHotKey.focusDim.register(keyCode: settings.dimKeyCode, modifiers: settings.dimModifiers)
        if dimOn {
            if old.dimColor != settings.dimColor || old.dimStrength != settings.dimStrength || old.dimStyle != settings.dimStyle || old.dimBlurRadius != settings.dimBlurRadius { paintDims() }
            if old.dimMode != settings.dimMode { follower.reset(); follow() }
        }
    }

    // MARK: Coming back after a restart

    private var remembering: Set<AnyCancellable> = []

    /// Turns on what was on when Perch last closed (if asked to), then keeps note of the switches. Called once, after the settings are applied.
    func restoreSwitches() {
        let defaults = UserDefaults.standard
        if settings.restoreSwitches {
            if defaults.bool(forKey: "switchHideDesktop") { hideDesktop() }
            if defaults.bool(forKey: "switchFocusDim") { dimOnNow() }
        }
        // Looked at afterwards, so a Scene that is switching things on has finished saying it is active; and not while one is,
        // because what was on before it is what to come back to.
        // Ending a Scene may change neither switch, so its state is watched too.
        Publishers.CombineLatest3($desktopHidden, $dimOn, SceneService.shared.$status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, status in
                MainActor.assumeIsolated {
                    guard let self, !status.active else { return }
                    defaults.set(self.desktopHidden, forKey: "switchHideDesktop")
                    defaults.set(self.dimOn, forKey: "switchFocusDim")
                }
            }
            .store(in: &remembering)
    }

    /// Quitting turns things off; that must not be noted.
    func stopRemembering() { remembering.removeAll() }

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
        follower.reset()
        follow()
        followTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in self?.follow() }
        Log.info("focus dim on")
    }

    func dimOff() {
        guard dimOn else { return }
        dimOn = false
        followTimer?.invalidate(); followTimer = nil
        let windows = Array(dims.values)
        dims = [:]
        retire(windows, fade: settings.dimAnimates ? settings.dimFadeSeconds : 0)
        unobserveIfIdle()
        Log.info("focus dim off")
    }

    /// Keep the dimming just behind the active window. The dimming only follows a window once it has held the focus for a moment, and never
    /// follows a system prompt or a background helper, so something that grabs the focus for a split second does not make the screen flash.
    private func follow() {
        guard dimOn else { return }
        if settings.dimIgnoreSystemPrompts, let front = NSWorkspace.shared.frontmostApplication,
           FocusDimRules.isTransientApp(bundleID: front.bundleIdentifier, regular: front.activationPolicy == .regular) { return }
        let windows = Self.onScreenWindows()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let anchor = front.flatMap { FocusDimRules.anchor(mode: settings.dimMode, windows: windows, frontPid: Int($0)) }
        if case .commit = follower.update(candidate: anchor?.number, now: CACurrentMediaTime(), settle: settings.dimSettleSeconds) {
            show(behind: anchor)
        } else if let current = follower.current, windows.contains(where: { $0.number == current }) {
            // A window that was raised for a moment (a focus grab) sits above the dimming and would stay bright: put the dimming back behind the
            // window it belongs behind. Putting it where it already is changes nothing on screen.
            for window in dims.values where window.isVisible { window.order(.below, relativeTo: current) }
        }
    }

    /// Put the dimming behind this window (or take it away when there is none). When it is already showing, a fresh sheet fades in behind the new
    /// window while the old one fades out, so the change is a crossfade, not a jump.
    private func show(behind anchor: ScreenWindow?) {
        let fade = settings.dimAnimates ? settings.dimFadeSeconds : 0
        guard let anchor else {
            let old = Array(dims.values)
            dims = [:]
            retire(old, fade: fade)
            return
        }
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            let previous = dims[id]
            if let previous, previous.isVisible, fade > 0 {
                let window = makeDim(for: screen)
                dims[id] = window
                window.alphaValue = 0
                window.order(.below, relativeTo: anchor.number)
                applyBlur(to: window)
                retire([previous], fade: fade)
                NSAnimationContext.runAnimationGroup { ctx in ctx.duration = fade; window.animator().alphaValue = 1 }
            } else {
                let window = previous ?? makeDim(for: screen)
                dims[id] = window
                window.setFrame(screen.frame, display: false)
                if fade > 0 && !window.isVisible { window.alphaValue = 0 }
                window.order(.below, relativeTo: anchor.number)
                applyBlur(to: window)
                if fade > 0 { NSAnimationContext.runAnimationGroup { ctx in ctx.duration = fade; window.animator().alphaValue = 1 } }
                else { window.alphaValue = 1 }
            }
        }
    }

    /// Fade some dimming windows out and take them away.
    private func retire(_ windows: [NSWindow], fade: Double) {
        guard !windows.isEmpty else { return }
        if fade <= 0 { windows.forEach { $0.orderOut(nil); $0.close() }; return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fade
            windows.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: { windows.forEach { $0.orderOut(nil); $0.close() } })
    }

    /// The look of one dimming window: a tint, a soft blur of what is behind it (you can still see where things are), or both.
    private func paint(_ window: NSWindow) {
        let c = settings.dimColor
        let root = NSView(frame: CGRect(origin: .zero, size: window.frame.size))
        root.wantsLayer = true
        root.layer = CALayer()
        // A blur-only window still needs a whisper of colour or macOS draws nothing for it to blur.
        let alpha = settings.dimStyle == .blur ? 0.02 : settings.dimStrength
        root.layer?.backgroundColor = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha).cgColor
        window.contentView = root
        applyBlur(to: window)
    }

    /// Set how much of what is behind the window is blurred (0 for none). Uses the window server's own blur, the way terminal apps do.
    private func applyBlur(to window: NSWindow) {
        guard window.windowNumber > 0 else { return }
        Self.setBlurRadius(settings.dimStyle == .dim ? 0 : Int32(settings.dimBlurRadius.rounded()), windowNumber: Int32(window.windowNumber))
    }

    private static let blurFunctions: (connection: @convention(c) () -> Int32, setRadius: @convention(c) (Int32, Int32, Int32) -> Int32)? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let conn = dlsym(handle, "CGSMainConnectionID"), let set = dlsym(handle, "CGSSetWindowBackgroundBlurRadius") else { return nil }
        return (unsafeBitCast(conn, to: (@convention(c) () -> Int32).self), unsafeBitCast(set, to: (@convention(c) (Int32, Int32, Int32) -> Int32).self))
    }()

    private static func setBlurRadius(_ radius: Int32, windowNumber: Int32) {
        guard let f = blurFunctions else { return }
        _ = f.setRadius(f.connection(), windowNumber, radius)
    }

    private func paintDims() { dims.values.forEach { paint($0) } }

    private func makeDim(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .normal                                   // it is put just behind the active window, so it must be an ordinary window
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        paint(window)
        return window
    }

    /// The windows on screen, front to back, as far as Focus Dim cares about them.
    private static func onScreenWindows() -> [ScreenWindow] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { w in
            guard let number = w[kCGWindowNumber as String] as? Int, let pid = w[kCGWindowOwnerPID as String] as? Int,
                  let layer = w[kCGWindowLayer as String] as? Int else { return nil }
            if (w[kCGWindowAlpha as String] as? Double ?? 1) < 0.05 { return nil }
            // Perch's own dimming and cover windows are not windows to stand behind.
            if pid == Int(ProcessInfo.processInfo.processIdentifier), (w[kCGWindowName as String] as? String) == nil, layer == 0 { return nil }
            return ScreenWindow(number: number, pid: pid, layer: layer)
        }
    }

    // MARK: Watching

    private func observe() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.desktopHidden { Task { @MainActor in await self.coverDesktop() } }
            self.follower.reset(); self.follow()
        })
        observers.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.follow()
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.desktopHidden { Task { @MainActor in await self.coverDesktop() } }
            self.dims.values.forEach { $0.orderOut(nil); $0.close() }; self.dims = [:]
            self.follower.reset(); self.follow()
        })
    }

    private func unobserveIfIdle() {
        guard !desktopHidden, !dimOn else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach { center.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers = []
    }
}
