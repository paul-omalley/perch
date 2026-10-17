import AVFoundation
import AppKit
import Foundation

/// The Insta360 Link's picture, for the preview and for tracking. It is separate from `CameraService` (which
/// only sends control requests): opening the picture needs the macOS Camera permission, the controls do not.
/// Other apps can use the camera at the same time.
final class CameraCapture: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = CameraCapture()

    enum Quality: String, CaseIterable, Identifiable {
        case p720 = "720p", p1080 = "1080p", k4 = "4K"
        var id: String { rawValue }
        var width: Int32 { switch self { case .p720: return 1280; case .p1080: return 1920; case .k4: return 3840 } }
    }

    @Published private(set) var running = false
    @Published private(set) var authorisation = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var message: String?
    @Published private(set) var activeFormat = ""
    /// Used for the preview; tracking asks for what it needs and stays at its own size.
    @Published var quality: Quality = .p1080
    /// The Link offers portrait formats too (1080 wide, 1920 tall); landscape is the default.
    @Published var portrait = false

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "perch.camera.capture", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?
    private var wanted = Set<String>()

    /// Called for each frame on a background queue (tracking, gestures).
    var onFrame: ((CMSampleBuffer) -> Void)?

    override init() {
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
    }

    // MARK: Finding the camera

    /// The Link among the capture devices, by its USB IDs (the unique ID embeds them) or its name.
    static func device() -> AVCaptureDevice? {
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified).devices
        return found.first { $0.uniqueID.lowercased().contains("2e1a4c01") || $0.modelID.contains("VendorID_11802") && $0.modelID.contains("ProductID_19457") }
            ?? found.first { $0.localizedName.localizedCaseInsensitiveContains("Insta360 Link") }
    }

    // MARK: Using it

    /// A reason to run the camera (the preview, tracking). The picture stays open until every reason is gone.
    func start(for reason: String) {
        wanted.insert(reason)
        requestAccessThenRun()
    }

    func stop(for reason: String) {
        wanted.remove(reason)
        guard wanted.isEmpty else { return }
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            DispatchQueue.main.async { self.running = false }
        }
    }

    func setQuality(_ q: Quality) {
        quality = q
        queue.async { [self] in
            guard let device = input?.device else { return }
            configure(device)
        }
    }

    private func requestAccessThenRun() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorisation = .authorized
            queue.async { [self] in run() }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.authorisation = granted ? .authorized : .denied
                    if granted { self.queue.async { self.run() } }
                    else { self.message = "Camera access was refused. Turn it on for Perch in System Settings > Privacy & Security > Camera." }
                }
            }
        default:
            authorisation = AVCaptureDevice.authorizationStatus(for: .video)
            message = "Perch doesn't have permission to use the camera. Turn it on in System Settings > Privacy & Security > Camera."
        }
    }

    private func run() {
        guard !wanted.isEmpty else { return }
        guard let device = Self.device() else {
            DispatchQueue.main.async { self.message = "The camera's picture isn't available. Is it plugged in?" }
            return
        }
        if input?.device.uniqueID != device.uniqueID {
            session.beginConfiguration()
            if let input { session.removeInput(input) }
            do {
                let new = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(new) else { throw NSError(domain: "perch", code: 1) }
                session.addInput(new)
                input = new
                if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
            } catch {
                session.commitConfiguration()
                DispatchQueue.main.async { self.message = "Could not open the camera: \(error.localizedDescription)" }
                return
            }
            session.commitConfiguration()
        }
        if !session.isRunning { session.startRunning() }
        // Choose the format once the session is up: on macOS that is what overrides the session's own preset.
        configure(device)
        DispatchQueue.main.async { self.running = self.session.isRunning; self.message = nil }
    }

    /// The closest format to the wanted quality, at 30 frames a second (smooth enough, and light).
    private func configure(_ device: AVCaptureDevice) {
        // Landscape: the wanted width and a 16:9 shape. Portrait: the same, turned on its side.
        let wide = quality.width
        let formats = device.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let (long, short) = (max(d.width, d.height), min(d.width, d.height))
            let sixteenNine = abs(Double(long) / Double(short) - 16.0 / 9.0) < 0.03
            let isPortrait = d.height > d.width
            return long >= wide && long <= wide + 16 && sixteenNine && isPortrait == portrait
                && f.videoSupportedFrameRateRanges.contains { abs($0.maxFrameRate - 30) < 0.5 }
        }
        Log.info("camera capture: configure quality=\(quality.rawValue) portrait=\(portrait) formats=\(device.formats.count) matching=\(formats.count)")
        guard let format = formats.first else {
            DispatchQueue.main.async { self.activeFormat = "no \(self.quality.rawValue) format" }
            return
        }
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            if let range = format.videoSupportedFrameRateRanges.first(where: { abs($0.maxFrameRate - 30) < 0.5 }) {
                device.activeVideoMinFrameDuration = range.minFrameDuration
                device.activeVideoMaxFrameDuration = range.maxFrameDuration
            }
            device.unlockForConfiguration()
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let now = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            Log.info("camera capture: asked for \(d.width)x\(d.height); device now reports \(now.width)x\(now.height); preset \(session.sessionPreset.rawValue)")
            DispatchQueue.main.async { self.activeFormat = "\(now.width)×\(now.height) at 30 fps" }
        } catch {
            Log.info("camera capture: could not set the format: \(error.localizedDescription)")
        }
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        onFrame?(sampleBuffer)
    }
}
