import AVFoundation
import AppKit
import CoreMedia
import RemapperCore

/// Mirror: your camera as a small window that floats over everything, for checking how you look before a call or putting yourself in a recording.
/// It has the cursor ring's shapes (circle, square, squircle, diamond), can be flipped like a mirror, fades out of the way while the pointer is over
/// it, and can be dragged anywhere. Whether it is showing is not saved. The camera is only on while the window is showing.
final class MirrorService: NSObject, ObservableObject {
    static let shared = MirrorService()

    @Published private(set) var isOn = false
    @Published private(set) var cameras: [(id: String, name: String)] = []
    @Published private(set) var message: String?

    private var settings = MirrorSettings()
    private var panel: MirrorPanel?
    private var session: AVCaptureSession?
    private var formatWatch: NSKeyValueObservation?
    private let queue = DispatchQueue(label: "perch.mirror")

    // MARK: Settings

    func apply(_ s: MirrorSettings) {
        let old = settings
        settings = s.clamped
        GlobalHotKey.mirror.register(keyCode: settings.toggleKeyCode, modifiers: settings.toggleModifiers)
        guard isOn else { return }
        if old.cameraID != settings.cameraID { startCamera() }
        panel?.configure(settings, restingPlace: old.position != settings.position || old.screens != settings.screens || old.size != settings.size || old.aspect != settings.aspect)
    }

    func refreshCameras() {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
        cameras = found.map { ($0.uniqueID, $0.localizedName) }
    }

    // MARK: Showing

    func toggle() { isOn ? hide() : show() }

    func show() {
        guard !isOn else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: open()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { granted ? self.open() : self.say("Perch needs camera access to show the Mirror") }
            }
        default:
            say("Camera access is off for Perch: turn it on in System Settings > Privacy & Security > Camera")
        }
    }

    private func open() {
        guard !isOn else { return }
        isOn = true
        message = nil
        let panel = MirrorPanel()
        self.panel = panel
        startCamera()
        panel.attach(session: session)
        panel.configure(settings, restingPlace: true)
        panel.orderFrontRegardless()
        Log.info("mirror on")
    }

    func hide() {
        guard isOn else { return }
        isOn = false
        let s = session
        session = nil
        formatWatch = nil
        queue.async { s?.stopRunning() }
        panel?.orderOut(nil); panel?.close(); panel = nil
        Log.info("mirror off")
    }

    private func say(_ text: String) {
        message = text
        NotificationCenter.default.post(name: .perchMirrorMessage, object: text)
    }

    /// (Re)start the camera the settings name, or the Mac's default.
    private func startCamera() {
        let old = session
        queue.async { old?.stopRunning() }
        let device = settings.cameraID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .video)
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else {
            session = nil
            say("No camera was found")
            panel?.attach(session: nil)
            return
        }
        let s = Self.makeSession(device: device, input: input)
        session = s
        panel?.attach(session: s)
        formatWatch = keepLandscape(device: device)
        queue.async {
            s.startRunning()
            _ = MirrorService.applyLandscape(to: device)             // the preset applies as the session starts: set the format again
        }
        // Say what the camera is really doing a moment after it starts (another app can change it).
        for delay in [1.0, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.session === s else { return }
                let d = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
                Log.info("mirror: \(delay) s after starting, \(device.localizedName) is in \(d.width)x\(d.height)\(d.height > d.width ? " PORTRAIT" : ""), in use by another app: \(device.isInUseByAnotherApplication), preset \(s.sessionPreset.rawValue)")
            }
        }
    }
}

extension MirrorService {
    /// A session on this camera. See `keepLandscape`: the format is chosen by Perch, not by a preset.
    static func makeSession(device: AVCaptureDevice, input: AVCaptureDeviceInput) -> AVCaptureSession {
        let s = AVCaptureSession()
        s.beginConfiguration()
        if s.canAddInput(input) { s.addInput(input) }
        s.commitConfiguration()
        _ = applyLandscape(to: device)
        return s
    }

    /// Put the camera into the landscape format Perch chooses. Returns whether the camera has one.
    /// A camera with portrait formats (the Insta360 Link with portrait resolution on) is switched into portrait by a preset ("high", "1080p"),
    /// because macOS picks by pixel count and 1080x1920 counts as 1080p. The preset is applied again when the session starts, so this is done
    /// again once it is running, and `keepLandscape` puts it back if anything changes it.
    @discardableResult
    static func applyLandscape(to device: AVCaptureDevice) -> Bool {
        let formats = device.formats.map { f -> CameraFormatChoice.Format in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return .init(width: Int(d.width), height: Int(d.height), maxFrameRate: f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0)
        }
        guard let index = CameraFormatChoice.best(formats) else { return false }
        let wanted = device.formats[index]
        let d = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        if d.width > d.height, device.activeFormat == wanted { return true }              // already there; leave the camera alone
        if d.width > d.height { return true }                                              // landscape already (another landscape size is fine)
        guard (try? device.lockForConfiguration()) != nil else { return false }
        device.activeFormat = wanted
        device.unlockForConfiguration()
        let f = formats[index]
        Log.info("mirror: \(device.localizedName) put into \(f.width)x\(f.height) (landscape)")
        return true
    }

    /// Watch the camera while Mirror has it, and put it back into landscape if it is switched to portrait (by the session's preset starting up,
    /// or another app). Stops after a few tries so two apps never fight over it.
    func keepLandscape(device: AVCaptureDevice) -> NSKeyValueObservation {
        var fixes = 0
        return device.observe(\.activeFormat, options: [.new]) { device, _ in
            let d = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            guard d.height > d.width, fixes < 6 else { return }
            fixes += 1
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) { _ = MirrorService.applyLandscape(to: device) }
        }
    }
}

extension Notification.Name {
    static let perchMirrorMessage = Notification.Name("PerchMirrorMessage")
}

/// The floating window: borderless, never takes focus, on every Space and over full-screen apps, and dragged by its picture.
final class MirrorPanel: NSPanel {
    private let mirrorView = MirrorView()
    private var settings = MirrorSettings()
    private var fadeTask: DispatchWorkItem?

    static let margin: CGFloat = 26          // room around the picture for its shadow

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = mirrorView
        mirrorView.onHover = { [weak self] inside in self?.hover(inside) }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func attach(session: AVCaptureSession?) { mirrorView.attach(session: session) }

    func configure(_ s: MirrorSettings, restingPlace: Bool) {
        settings = s
        let size = s.windowSize
        let frameSize = CGSize(width: size.width + Self.margin * 2, height: size.height + Self.margin * 2)
        if restingPlace {
            let screen = Self.targetScreen(s.screens)
            setFrame(CGRect(origin: Self.origin(for: s.position, size: frameSize, in: screen.visibleFrame), size: frameSize), display: true)
        } else {
            let centre = CGPoint(x: frame.midX, y: frame.midY)           // dragged somewhere: it keeps its place, and its centre
            setFrame(CGRect(x: centre.x - frameSize.width / 2, y: centre.y - frameSize.height / 2, width: frameSize.width, height: frameSize.height), display: true)
        }
        mirrorView.configure(s)
        alphaValue = CGFloat(s.opacity)
    }

    private static func targetScreen(_ choice: KeystrokeScreens) -> NSScreen {
        switch choice {
        case .main, .all: return NSScreen.screens.first ?? NSScreen.main!
        case .pointer: return NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        }
    }

    private static func origin(for p: ScreenPosition, size: CGSize, in area: CGRect) -> CGPoint {
        let inset: CGFloat = 12 - margin
        let x: CGFloat = p.horizontal == -1 ? area.minX + inset : (p.horizontal == 1 ? area.maxX - size.width - inset : area.midX - size.width / 2)
        let y: CGFloat = p.vertical == 1 ? area.maxY - size.height - inset : (p.vertical == -1 ? area.minY + inset : area.midY - size.height / 2)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    private func hover(_ inside: Bool) {
        guard settings.fadesOnHover else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            animator().alphaValue = CGFloat(inside ? min(settings.hoverOpacity, settings.opacity) : settings.opacity)
        }
    }
}

/// The picture inside its shape, with a border and a shadow.
final class MirrorView: NSView {
    private let shadowLayer = CALayer()
    private let clip = CALayer()
    private let maskLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private var preview: AVCaptureVideoPreviewLayer?
    private var settings = MirrorSettings()
    var onHover: ((Bool) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer = CALayer()
        layer?.addSublayer(shadowLayer)
        clip.mask = maskLayer
        clip.masksToBounds = true
        layer?.addSublayer(clip)
        borderLayer.fillColor = nil
        layer?.addSublayer(borderLayer)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func attach(session: AVCaptureSession?) {
        preview?.removeFromSuperlayer()
        preview = nil
        guard let session else { return }
        let p = AVCaptureVideoPreviewLayer(session: session)
        p.videoGravity = .resizeAspectFill
        clip.addSublayer(p)
        preview = p
        applyMirroring()
        applyColour()
        needsLayout = true
    }

    func configure(_ s: MirrorSettings) {
        settings = s
        applyMirroring()
        applyColour()
        needsLayout = true
    }

    private func applyMirroring() {
        guard let connection = preview?.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = settings.flipped
    }

    private func applyColour() {
        guard let preview else { return }
        let controls = CIFilter(name: "CIColorControls")
        controls?.setValue(settings.brightness, forKey: kCIInputBrightnessKey)
        controls?.setValue(settings.contrast, forKey: kCIInputContrastKey)
        controls?.setValue(settings.saturation, forKey: kCIInputSaturationKey)
        let unchanged = settings.brightness == 0 && settings.contrast == 1 && settings.saturation == 1
        preview.filters = unchanged || controls == nil ? nil : [controls!]
    }

    override func layout() {
        super.layout()
        let m = MirrorPanel.margin
        let area = bounds.insetBy(dx: m, dy: m)
        guard area.width > 4, area.height > 4 else { return }
        // The same outlines as the cursor ring, stretched to the picture's proportions.
        let unit = RingGraphics.path(settings.shape, radius: 1)
        var fit = CGAffineTransform(translationX: area.midX, y: area.midY).scaledBy(x: area.width / 2, y: area.height / 2)
        let shape = unit.copy(using: &fit) ?? CGPath(ellipseIn: area, transform: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        clip.frame = bounds
        maskLayer.frame = bounds
        maskLayer.path = shape
        preview?.frame = area
        borderLayer.frame = bounds
        borderLayer.path = shape
        let b = settings.borderColor
        borderLayer.strokeColor = NSColor(srgbRed: b.r, green: b.g, blue: b.b, alpha: 1).cgColor
        borderLayer.lineWidth = CGFloat(settings.borderWidth) * 2             // half of the stroke falls outside the clip, so double it
        borderLayer.isHidden = settings.borderWidth <= 0
        borderLayer.lineJoin = .round
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = shape
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = settings.shadow ? 0.45 : 0
        shadowLayer.shadowRadius = 12
        shadowLayer.shadowOffset = CGSize(width: 0, height: -4)
        shadowLayer.backgroundColor = nil
        shadowLayer.backgroundColor = NSColor.black.withAlphaComponent(0.001).cgColor
        CATransaction.commit()
    }
}
