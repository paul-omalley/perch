import ScreenCaptureKit
import AppKit
import AVFoundation
import RemapperCore

/// Draws the ring into a picture, for checking how it looks without putting anything on the screen.
enum RingRender {
    /// A dark and a light strip, each with the ring still, with the left button down, and with the right button down; then one ring per shape.
    static func sheet(to url: URL, settings: RingSettings = RingSettings(alwaysOn: true)) {
        let cell: CGFloat = 220
        let columns = 5, rows = 3
        let size = CGSize(width: cell * CGFloat(columns), height: cell * CGFloat(rows))
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: scale, y: scale)
        let backdrop = CALayer()
        backdrop.frame = CGRect(origin: .zero, size: size)
        backdrop.backgroundColor = CGColor(gray: 0.16, alpha: 1)
        let light = CALayer()
        light.frame = CGRect(x: 0, y: 0, width: size.width, height: cell)
        light.backgroundColor = CGColor(gray: 0.93, alpha: 1)
        backdrop.addSublayer(light)

        func place(_ s: RingSettings, left: Bool, right: Bool, column: Int, row: Int) {
            let g = RingGraphics(settings: s)
            g.setButtons(left: left, right: right)
            g.setCenter(CGPoint(x: cell * (CGFloat(column) + 0.5), y: cell * (CGFloat(rows - 1 - row) + 0.5)))
            backdrop.addSublayer(g.root)
        }
        for (column, state) in [(false, false), (true, false), (false, true), (true, true)].enumerated() {
            var s = settings; s.leftClickColorEnabled = true; s.rightClickColorEnabled = true
            place(s, left: state.0, right: state.1, column: column, row: 0)
        }
        place(settings, left: false, right: false, column: 4, row: 0)
        for (column, shape) in RingShape.allCases.enumerated() { var s = settings; s.shape = shape; place(s, left: false, right: false, column: column, row: 1) }
        var dashed = settings; dashed.style = .dashed
        place(dashed, left: false, right: false, column: 4, row: 1)
        // the light strip: the same ring on white, still and with the left button down
        place(settings, left: false, right: false, column: 0, row: 2)
        var tilted = settings; tilted.leftClickColorEnabled = true
        place(tilted, left: true, right: false, column: 1, row: 2)
        var cyber = settings; cyber.glow = 28
        place(cyber, left: false, right: false, column: 2, row: 2)
        var thin = settings; thin.thickness = 3; thin.glow = 0; thin.diameter = 64
        place(thin, left: false, right: false, column: 3, row: 2)
        var fill = settings; fill.fill = 0.25
        place(fill, left: false, right: false, column: 4, row: 2)

        CATransaction.flush()
        backdrop.render(in: ctx)
        guard let image = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// Exercises Keep Awake, Hide Desktop, Focus Dim and the Mirror's shapes, logs what the system says, and photographs what is on screen.
enum PresentingDemo {
    /// Says in the log what macOS calls the wallpaper's windows, and what capturing them gives.
    @MainActor static func wallpaperDiagnosis() async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { Log.info("wallpaper diagnosis: no shareable content"); return }
        let desktop = Int(CGWindowLevelForKey(.desktopWindow)), icons = Int(CGWindowLevelForKey(.desktopIconWindow))
        Log.info("wallpaper diagnosis: desktop level \(desktop), icon level \(icons), \(content.windows.count) windows, \(content.displays.count) displays")
        for w in content.windows where w.windowLayer < 0 {
            Log.info("wallpaper diagnosis: layer \(w.windowLayer) owner \(w.owningApplication?.applicationName ?? "?") title '\(w.title ?? "")' frame \(Int(w.frame.origin.x)),\(Int(w.frame.origin.y)) \(Int(w.frame.width))x\(Int(w.frame.height)) onScreen \(w.isOnScreen)")
        }
        for screen in NSScreen.screens {
            Log.info("wallpaper diagnosis: desktopImageURL \(NSWorkspace.shared.desktopImageURL(for: screen)?.lastPathComponent ?? "none")")
        }
    }

    private static func assertions() -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["-g", "assertions"]
        let pipe = Pipe(); p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.split(separator: "\n").filter { $0.contains("Perch") }.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " | ")
    }

    @MainActor static func run(prefix: String) async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let mid = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        let big = CGSize(width: min(screen.frame.width, 1100), height: min(screen.frame.height, 700))

        // Home really goes home from every presenting page, and the lens only opens while the ring is on.
        let nav = SettingsNavigation()
        for page in [PresentingPage.keepAwake, .desktop, .mirror] {
            nav.openPresenting(page); nav.goHome()
            Log.info("presenting demo: home from \(page): \(nav.isHome && nav.presentingPage == nil ? "ok" : "STUCK")")
        }
        nav.openKeystrokes(); nav.goHome(); Log.info("presenting demo: home from keystrokes: \(nav.isHome ? "ok" : "STUCK")")
        nav.openHub(.presenting); nav.openPresenting(.keepAwake)
        let inTool = nav.presentingPage == .keepAwake && nav.homeTitle == "Presenting"
        nav.goHome()
        let backToHub = nav.isHome && nav.presentingPage == nil && nav.hub == .presenting
        nav.goLanding()
        Log.info("presenting demo: hub navigation: tool shows '\(inTool ? "Presenting" : "?")' as its way back, back goes to the hub \(backToHub ? "ok" : "WRONG"), Home goes to the landing \(nav.hub == nil && nav.isHome ? "ok" : "WRONG")")
        let ring = CursorRingService.shared
        var blocked = 0
        ring.onLensBlocked = { blocked += 1 }
        ring.apply(RingSettings(alwaysOn: false))
        ring.lensDown(from: Trigger(.hidBit, 4)); ring.lensToggle()
        try? await Task.sleep(nanoseconds: 700_000_000)
        Log.info("presenting demo: ring OFF, lens bound buttons -> lens open \(ring.lensIsOpen), told the user \(blocked) times")
        ring.apply(RingSettings(alwaysOn: true))
        ring.lensDown(from: Trigger(.hidBit, 4))
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        Log.info("presenting demo: ring ON, lens bound button -> lens open \(ring.lensIsOpen)")
        ring.apply(RingSettings(alwaysOn: false))
        try? await Task.sleep(nanoseconds: 400_000_000)
        Log.info("presenting demo: ring turned OFF while the lens was open -> lens open \(ring.lensIsOpen)")

        await wallpaperDiagnosis()

        // Keep Awake: the system's own list of what is holding the Mac awake.
        KeepAwakeService.shared.turnOn(minutes: 1)
        try? await Task.sleep(nanoseconds: 800_000_000)
        Log.info("presenting demo: keep awake ON  -> \(assertions())")
        KeepAwakeService.shared.apply(KeepAwakeSettings(allowScreenSaver: true))
        try? await Task.sleep(nanoseconds: 400_000_000)
        Log.info("presenting demo: screen saver allowed -> \(assertions())")
        KeepAwakeService.shared.turnOff()
        try? await Task.sleep(nanoseconds: 400_000_000)
        Log.info("presenting demo: keep awake OFF -> \(assertions().isEmpty ? "nothing held" : assertions())")

        // Hide Desktop.
        await RingDemo.shot(to: URL(fileURLWithPath: "\(prefix)-desktop-before.png"), around: mid, size: big)
        DesktopService.shared.hideDesktop()
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        DesktopService.shared.saveCovers(prefix: prefix)
        Log.info("presenting demo: hide desktop covers -> \(DesktopService.shared.coverSummary)")
        await RingDemo.shot(to: URL(fileURLWithPath: "\(prefix)-desktop-hidden.png"), around: mid, size: big)
        DesktopService.shared.showDesktop()

        // Focus Dim: a window of ours is the active one; the rest of the screen should be dimmed around it.
        let window = NSWindow(contentRect: NSRect(x: mid.x - 220, y: mid.y - 150, width: 440, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Active window"
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.backgroundColor = NSColor.white.cgColor
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(nanoseconds: 800_000_000)
        DesktopService.shared.dimOnNow()
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        await RingDemo.shot(to: URL(fileURLWithPath: "\(prefix)-dim.png"), around: mid, size: big)
        DesktopService.shared.dimOff()
        window.close()

        // Mirror shapes (no camera: only the outline, border and shadow).
        for shape in RingShape.allCases {
            var s = MirrorSettings(); s.shape = shape; s.size = 260; s.position = .center; s.borderWidth = 6; s.fadesOnHover = false
            let panel = MirrorPanel()
            panel.configure(s, restingPlace: true)
            panel.orderFrontRegardless()
            try? await Task.sleep(nanoseconds: 500_000_000)
            await RingDemo.shot(to: URL(fileURLWithPath: "\(prefix)-mirror-\(shape.rawValue).png"), around: mid, size: CGSize(width: 420, height: 420))
            panel.orderOut(nil)
        }

        // The magnifier lens in every shape the ring has.
        for shape in LensShape.allCases {
            var e = EffectSettings()
            e.magnifierShape = shape; e.magnifierDiameterPercent = 30; e.magnification = 2; e.magnifierLive = false
            let images = await ScreenSnapshot.captureAll(ScreenSnapshot.targets())
            guard let session = OverlaySession.magnifier(settings: e, images: images) else { continue }
            session.show(at: mid)
            try? await Task.sleep(nanoseconds: 900_000_000)
            await RingDemo.shot(to: URL(fileURLWithPath: "\(prefix)-lens-\(shape.rawValue).png"), around: mid, size: CGSize(width: 520, height: 520))
            session.dismissNow()
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }
}

/// Shows key caps in each style on the real screen and photographs them, as <prefix>-<style>-<name>.png.
enum KeysDemo {
    @MainActor static func run(prefix: String) async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        var s = KeystrokeSettings()
        s.position = .center; s.size = .large; s.transition = .none; s.screens = .pointer
        let caps = [KeyCaps.modifierCap(59)!, KeyCaps.modifierCap(55)!, KeyCaps.cap(keyCode: 32, characters: "u")]
        let single = [KeyCaps.cap(keyCode: 51, characters: nil)]
        var n = 0
        for style in KeyCapStyle.allCases {
            s.style = style
            for (name, row) in [("combo", caps), ("delete", single)] {
                n += 1
                KeystrokeService.shared.demoShow(row, settings: s, generation: n)
                try? await Task.sleep(nanoseconds: 700_000_000)
                let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
                let mid = NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
                await RingDemo.shot(to: URL(fileURLWithPath: "\(prefix)-\(style.rawValue)-\(name).png"), around: mid, size: CGSize(width: 620, height: 260))
            }
        }
        KeystrokeService.shared.demoClear()
    }
}

/// Loads a keyboard sound pack, plays a few keys, and says in the log what happened.
enum KeysSoundCheck {
    @MainActor static func run() async {
        let player = KeySoundPlayer.shared
        player.setRunning(true)
        for pack in player.packNames {
            player.use(pack: pack)
            try? await Task.sleep(nanoseconds: 600_000_000)
            for code in [4, 14, 17, 40, 49, 36, 51] {
                player.play(keyCode: code, down: true, volume: 0.5, spread: 0.5)
                try? await Task.sleep(nanoseconds: 90_000_000)
                player.play(keyCode: code, down: false, volume: 0.5, spread: 0.5)
            }
            Log.info("sound check: \(player.statusLine)")
        }
        player.use(pack: "Cream")
        try? await Task.sleep(nanoseconds: 600_000_000)
        for volume in [0.0, 0.1, 0.3, 0.6, 1.0] {
            let peak = await player.peakLevel { for code in [4, 14, 17] { player.play(keyCode: code, down: true, volume: volume, spread: 0.5) } }
            Log.info("sound check: volume \(Int(volume * 100))% -> loudest output \(String(format: "%.3f", peak))")
        }
        Log.info("sound check: bell recordings present: \(player.hasBell)")
        let bellDown = await player.peakLevel { player.playBell(down: true, volume: 0.6) }
        let bellUp = await player.peakLevel { player.playBell(down: false, volume: 0.6) }
        let returnKey = await player.peakLevel { player.play(keyCode: 36, down: true, volume: 0.6, spread: 0.5) }
        Log.info("sound check: bell down \(String(format: "%.3f", bellDown)), bell up \(String(format: "%.3f", bellUp)), normal Return key \(String(format: "%.3f", returnKey))")
        try? await Task.sleep(nanoseconds: 500_000_000)
        player.setRunning(false)
    }
}

/// Switches between two real windows with Focus Dim on and logs how bright each one is over time (a white window reads 1.0 bright, about 0.45 dimmed).
enum DimTransitionDemo {
    @MainActor static func brightness(_ image: CGImage, at point: NSPoint, screen: NSScreen) -> Double {
        let scale = CGFloat(image.width) / screen.frame.width
        let x = Int((point.x - screen.frame.minX) * scale), y = Int((screen.frame.maxY - point.y) * scale)
        guard let crop = image.cropping(to: CGRect(x: max(x - 2, 0), y: max(y - 2, 0), width: 4, height: 4)),
              let provider = crop.dataProvider, let data = provider.data, let bytes = CFDataGetBytePtr(data) else { return -1 }
        let bpp = crop.bitsPerPixel / 8
        return (0..<3).map { Double(bytes[$0]) / 255 }.reduce(0, +) / 3 * (bpp > 0 ? 1 : 0)
    }

    @MainActor static func run() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let mid = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        func make(_ title: String, dx: CGFloat) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: mid.x + dx - 150, y: mid.y - 100, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
            w.title = title; w.isReleasedWhenClosed = false
            w.contentView?.wantsLayer = true; w.contentView?.layer?.backgroundColor = NSColor.white.cgColor
            w.orderFrontRegardless()
            return w
        }
        let a = make("A", dx: -200), b = make("B", dx: 200)
        let pa = NSPoint(x: mid.x - 200, y: mid.y), pb = NSPoint(x: mid.x + 200, y: mid.y)
        func sample(_ label: String) async {
            let images = await ScreenSnapshot.captureAll(ScreenSnapshot.targets())
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID, let image = images[id] else { return }
            Log.info("dim demo: \(label): A \(String(format: "%.2f", brightness(image, at: pa, screen: screen))) B \(String(format: "%.2f", brightness(image, at: pb, screen: screen)))")
        }
        var settings = DesktopSettings(); settings.dimStrength = 0.6; settings.dimFadeSeconds = 0.5; settings.dimSettleSeconds = 0.15
        DesktopService.shared.apply(settings)
        a.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(nanoseconds: 600_000_000)
        DesktopService.shared.dimOnNow()
        try? await Task.sleep(nanoseconds: 900_000_000)
        await sample("A active, settled")
        // A focus grab for a moment: B takes the focus and gives it straight back.
        b.makeKeyAndOrderFront(nil); try? await Task.sleep(nanoseconds: 60_000_000); a.makeKeyAndOrderFront(nil)
        try? await Task.sleep(nanoseconds: 500_000_000)
        await sample("after a 60 ms focus grab by B (nothing should have changed)")
        // A real switch to B, watched over time.
        b.makeKeyAndOrderFront(nil)
        let start = Date()
        for _ in 0..<9 {
            await sample(String(format: "switch to B, %3.0f ms in", Date().timeIntervalSince(start) * 1000))
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        await sample("B active, settled")
        DesktopService.shared.dimOff()
        a.close(); b.close()
    }
}

/// Measures how much detail is left in a window under each Focus Dim style: a striped window is dimmed or blurred and its contrast is read back.
enum DimBlurDemo {
    @MainActor static func contrast(_ image: CGImage, at point: NSPoint, screen: NSScreen) -> (mean: Double, spread: Double) {
        let scale = CGFloat(image.width) / screen.frame.width
        let x = Int((point.x - screen.frame.minX) * scale), y = Int((screen.frame.maxY - point.y) * scale)
        guard let crop = image.cropping(to: CGRect(x: max(x - 40, 0), y: max(y - 40, 0), width: 80, height: 80)),
              let data = crop.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (-1, -1) }
        let bpp = crop.bitsPerPixel / 8, row = crop.bytesPerRow
        var values: [Double] = []
        for yy in 0..<crop.height { for xx in 0..<crop.width { let i = yy * row + xx * bpp; values.append((Double(bytes[i]) + Double(bytes[i + 1]) + Double(bytes[i + 2])) / 765) } }
        let mean = values.reduce(0, +) / Double(values.count)
        return (mean, (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot())
    }

    @MainActor static func run() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.regular)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let mid = NSPoint(x: screen.frame.midX, y: screen.frame.midY)
        func make(_ title: String, dx: CGFloat, stripes: Bool) -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: mid.x + dx - 150, y: mid.y - 100, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
            w.title = title; w.isReleasedWhenClosed = false
            let view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200)); view.wantsLayer = true
            view.layer = CALayer(); view.layer?.backgroundColor = NSColor.white.cgColor
            if stripes {
                for i in stride(from: 0, to: 300, by: 8) {
                    let bar = CALayer(); bar.frame = CGRect(x: i, y: 0, width: 4, height: 200); bar.backgroundColor = NSColor.black.cgColor
                    view.layer?.addSublayer(bar)
                }
            }
            w.contentView = view; w.orderFrontRegardless()
            return w
        }
        let a = make("Striped", dx: -200, stripes: true), b = make("Active", dx: 200, stripes: false)
        let pa = NSPoint(x: mid.x - 200, y: mid.y)
        b.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        try? await Task.sleep(nanoseconds: 700_000_000)
        func sample(_ label: String) async {
            let images = await ScreenSnapshot.captureAll(ScreenSnapshot.targets())
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID, let image = images[id] else { return }
            let r = contrast(image, at: pa, screen: screen)
            await RingDemo.shot(to: URL(fileURLWithPath: "\(NSTemporaryDirectory())blur-\(label.replacingOccurrences(of: " ", with: "-")).png"), around: mid, size: CGSize(width: 900, height: 300))
            Log.info("blur demo: \(label): brightness \(String(format: "%.2f", r.mean)) detail \(String(format: "%.3f", r.spread))")
        }
        await sample("no dimming (the striped window as it is)")
        for (style, radius) in [(DimStyle.dim, 4.0), (.blur, 2), (.blur, 4), (.blur, 10), (.dimAndBlur, 4), (.dimAndBlur, 10)] {
            var s = DesktopSettings(); s.dimStyle = style; s.dimBlurRadius = radius; s.dimStrength = 0.4; s.dimAnimates = false; s.dimSettleSeconds = 0
            DesktopService.shared.apply(s)
            DesktopService.shared.dimOnNow()
            try? await Task.sleep(nanoseconds: 900_000_000)
            await sample("\(style.rawValue) radius \(Int(radius))")
            DesktopService.shared.dimOff()
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        a.close(); b.close()
    }
}

/// Lists each camera's capture formats and what each session preset makes it use (testing: why does the Link go into portrait?).
enum CameraFormatsDemo {
    static func describe(_ f: AVCaptureDevice.Format) -> String {
        let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        let fps = f.videoSupportedFrameRateRanges.map { "\(Int($0.maxFrameRate))" }.joined(separator: "/")
        let sub = String(format: "%08x", CMFormatDescriptionGetMediaSubType(f.formatDescription))
        return "\(d.width)x\(d.height)@\(fps) \(d.height > d.width ? "PORTRAIT" : "landscape") \(sub)"
    }

    /// What each quality and frame rate would choose for this camera (Mirror's own rule, `CameraFormatChoice.pick`). Starts nothing.
    static func printChoices(_ device: AVCaptureDevice) {
        let formats = MirrorService.formatList(of: device)
        let native = CMFormatDescriptionGetMediaSubType(device.activeFormat.formatDescription)
        let qualities = CameraFormatChoice.availableQualities(formats)
        Log.info("camera demo:    qualities offered: \(qualities.map(\.rawValue).joined(separator: ", "))")
        for q in MirrorQuality.allCases {
            let rates = CameraFormatChoice.availableFrameRates(formats, quality: q)
            Log.info("camera demo:    \(q.rawValue) \(qualities.contains(q) ? "" : "(not offered) ")rates offered: \(rates.map { $0 == 0 ? "auto" : "\($0)" }.joined(separator: ", "))")
            for r in [0] + MirrorQuality.frameRates {
                let c = CameraFormatChoice.pick(formats, quality: q, frameRate: r, nativePixelFormat: native)
                let f = c.index.map { describe(device.formats[$0]) } ?? "no landscape format"
                Log.info("camera demo:       \(q.rawValue) @ \(r == 0 ? "auto" : "\(r)") -> \(c.description) [\(f)]")
            }
        }
    }

    @MainActor static func run() async {
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
        Log.info("camera demo: default camera is \(AVCaptureDevice.default(for: .video)?.localizedName ?? "none")")
        for device in devices {
            Log.info("camera demo: \(device.localizedName) (\(device.uniqueID)) has \(device.formats.count) formats")
            for f in device.formats { Log.info("camera demo:    \(describe(f))") }
            printChoices(device)
        }
        // --table-only stops here: no camera is switched on. Without it the preset experiments below start the Link briefly.
        if CommandLine.arguments.contains("--table-only") { return }
        guard let link = devices.first(where: { $0.localizedName.contains("Link") }) else { return }
        // Mirror's own way of starting the camera, from a camera another app left in portrait.
        if let portrait = link.formats.first(where: { let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription); return d.height > d.width }), (try? link.lockForConfiguration()) != nil {
            link.activeFormat = portrait; link.unlockForConfiguration()
            Log.info("camera demo: left the camera in \(describe(link.activeFormat))")
        }
        if let input = try? AVCaptureDeviceInput(device: link) {
            let mirror = MirrorService.makeSession(device: link, input: input)
            mirror.startRunning()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            Log.info("camera demo: MIRROR'S SESSION -> \(describe(link.activeFormat))")
            mirror.stopRunning()
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
        for preset in [AVCaptureSession.Preset.high, .medium, .hd1280x720, .hd1920x1080, .hd4K3840x2160, .photo, .low] {
            guard let input = try? AVCaptureDeviceInput(device: link) else { continue }
            let s = AVCaptureSession(); s.beginConfiguration()
            guard s.canSetSessionPreset(preset) else { Log.info("camera demo: preset \(preset.rawValue) not offered"); continue }
            s.sessionPreset = preset
            if s.canAddInput(input) { s.addInput(input) }
            s.commitConfiguration()
            s.startRunning()
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            Log.info("camera demo: preset \(preset.rawValue) -> \(describe(link.activeFormat))")
            s.stopRunning()
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
    }
}

/// Draws every menu bar picture, off and with each Keep Awake mark, large enough to judge by eye.
enum MenuBarDemo {
    @MainActor static func run(prefix: String) {
        let icons = MenuBarIcon.allCases, styles = AwakeIconStyle.allCases
        let cell = 18 * 8, pad = 24
        let w = (styles.count + 1) * (cell + pad) + pad, h = icons.count * (cell + pad) + pad
        for dark in [false, true] {
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let ctx = NSGraphicsContext(bitmapImageRep: rep) else { continue }
            NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
            (dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
            for (row, icon) in icons.enumerated() {
                for col in 0...styles.count {
                    let image = col == 0 ? icon.image() : icon.image(awake: true, style: styles[col - 1])
                    let rect = NSRect(x: pad + col * (cell + pad), y: h - (row + 1) * (cell + pad), width: cell, height: cell)
                    // A template picture is drawn in the menu bar's ink colour: black on light, white on dark.
                    let tinted = NSImage(size: NSSize(width: cell, height: cell), flipped: false) { r in
                        image.draw(in: r)
                        if icon.isTemplate { (dark ? NSColor.white : NSColor.black).set(); r.fill(using: .sourceIn) }
                        return true
                    }
                    tinted.draw(in: rect)
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(prefix)-\(dark ? "dark" : "light").png"))
        }
    }
}

/// Runs each Keep Awake mode against the real caffeinate tool and logs what the system sees.
enum KeepAwakeCheck {
    static func run(_ command: String) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", command]
        let pipe = Pipe(); p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    @MainActor static func run() async {
        let k = KeepAwakeService.shared
        func state(_ label: String) {
            let procs = run("for p in $(pgrep -x caffeinate); do ps -o args= -p $p; done | tr '\\n' ';'")
            let assertion = run("pmset -g assertions | grep -c 'caffeinate'")
            Log.info("keep awake check: \(label): on=\(k.isOn) text='\(k.statusText())' processes=[\(procs)] pmset-lines=\(assertion)")
        }
        k.apply(KeepAwakeSettings())
        state("start")
        k.turnOn(minutes: 5); try? await Task.sleep(nanoseconds: 800_000_000); state("5 minutes")
        k.turnOff(); try? await Task.sleep(nanoseconds: 800_000_000); state("turned off")
        k.turnOn(); try? await Task.sleep(nanoseconds: 800_000_000); state("indefinitely")
        k.turnOff()
        let until = KeepAwakeSchedules.parseTime("11:59pm") ?? Date().addingTimeInterval(3600)
        _ = k.turnOn(until: until); try? await Task.sleep(nanoseconds: 800_000_000); state("until 11:59pm")
        k.turnOff()
        if let app = KeepAwakeService.openApps().first(where: { $0.localizedName == "Finder" }) ?? KeepAwakeService.openApps().first {
            k.turnOn(whileOpen: app); try? await Task.sleep(nanoseconds: 800_000_000); state("while \(app.localizedName ?? "?") is open")
            k.turnOff()
        }
        let cal = Calendar.current, now = Date()
        let names = KeepAwakeSchedules.dayNames
        let today = names[(cal.component(.weekday, from: now) + 5) % 7]
        let from = cal.date(byAdding: .minute, value: -5, to: now)!, to = cal.date(byAdding: .minute, value: 5, to: now)!
        func hm(_ d: Date) -> String { String(format: "%02d:%02d", cal.component(.hour, from: d), cal.component(.minute, from: d)) }
        var s = KeepAwakeSettings(); s.schedules = [KeepAwakeSchedule(days: [today], from: hm(from), to: hm(to))]
        k.apply(s); try? await Task.sleep(nanoseconds: 800_000_000); state("schedule window now")
        k.turnOff(); try? await Task.sleep(nanoseconds: 800_000_000); state("schedule turned off by hand (should stay off)")
        k.apply(KeepAwakeSettings())
        state("end")
        k.shutdown()
    }
}

/// Shows the real ring on the real screen and photographs it, to check how it looks in the window system (the 3D tilt, the glow over real content).
enum RingDemo {
    @MainActor static func run(prefix: String) async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        var settings = RingSettings(alwaysOn: true)
        if let raw = try? ConfigStore.loadOrCreate(at: AppDelegate.configURL) { settings = raw.ring }
        settings.alwaysOn = true; settings.hide = .never; settings.attention = .never
        CursorRingService.shared.apply(settings)
        for (name, left, right) in [("idle", false, false), ("left", true, false), ("right", false, true)] {
            CursorRingService.shared.demoButtons(left: left, right: right)
            try? await Task.sleep(nanoseconds: 700_000_000)
            await shot(to: URL(fileURLWithPath: "\(prefix)-\(name).png"))
        }
    }

    /// A close-up of the area around the pointer, from the screen as macOS shows it (the ring window included).
    @MainActor static func shot(to url: URL, around centre: NSPoint? = nil, size: CGSize = CGSize(width: 320, height: 240)) async {
        let pointer = centre ?? NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        let images = await ScreenSnapshot.captureAll(ScreenSnapshot.targets())
        guard let image = images[id] else { Log.info("ring demo: no screenshot (Screen Recording?)"); return }
        let scale = CGFloat(image.width) / screen.frame.width
        let w = size.width, h = size.height
        let x = (pointer.x - screen.frame.minX - w / 2) * scale
        let y = (screen.frame.maxY - pointer.y - h / 2) * scale
        let rect = CGRect(x: max(x, 0), y: max(y, 0), width: w * scale, height: h * scale)
        guard let crop = image.cropping(to: rect) else { return }
        try? NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:])?.write(to: url)
    }
}
