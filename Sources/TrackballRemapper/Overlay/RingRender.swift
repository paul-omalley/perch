import AppKit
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
    @MainActor static func shot(to url: URL) async {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return }
        let images = await ScreenSnapshot.captureAll(ScreenSnapshot.targets())
        guard let image = images[id] else { Log.info("ring demo: no screenshot (Screen Recording?)"); return }
        let scale = CGFloat(image.width) / screen.frame.width
        let w: CGFloat = 320, h: CGFloat = 240
        let x = (pointer.x - screen.frame.minX - w / 2) * scale
        let y = (screen.frame.maxY - pointer.y - h / 2) * scale
        let rect = CGRect(x: max(x, 0), y: max(y, 0), width: w * scale, height: h * scale)
        guard let crop = image.cropping(to: rect) else { return }
        try? NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:])?.write(to: url)
    }
}
