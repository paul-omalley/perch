import AppKit
import CoreMedia
import ScreenCaptureKit

/// Streams one window (any app's, even while it is covered by other windows) so a floating copy can show it live. Frames are IOSurface-backed and
/// go straight to a layer as its contents. The window's own app is never excluded, since this is the window itself: the filter is the window alone.
final class WindowLiveCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    let windowID: CGWindowID

    /// Called on the main queue with each new frame.
    var onFrame: ((IOSurfaceRef) -> Void)?
    /// Called on the main queue if the stream could not start or stopped with an error.
    var onFailure: ((String) -> Void)?

    private var stream: SCStream?
    private var config: SCStreamConfiguration?
    private let queue = DispatchQueue(label: "au.trackballremapper.windowcapture", qos: .userInteractive)
    private var stopped = false
    private var current: CVPixelBuffer?
    private(set) var frameCount = 0

    init(windowID: CGWindowID) { self.windowID = windowID }

    func start(pixelSize: CGSize, frameRate: Double = 30) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard !self.stopped else { return }
                guard let window = content.windows.first(where: { $0.windowID == self.windowID }) else {
                    DispatchQueue.main.async { self.onFailure?("macOS did not list that window for capture") }
                    return
                }
                let config = SCStreamConfiguration()
                config.width = max(Int(pixelSize.width.rounded()), 16)
                config.height = max(Int(pixelSize.height.rounded()), 16)
                config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(frameRate, 1)))
                config.queueDepth = 3
                config.showsCursor = false
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.colorSpaceName = CGColorSpace.sRGB
                let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                try await stream.startCapture()
                if self.stopped { try? await stream.stopCapture() } else { self.stream = stream; self.config = config }
            } catch {
                Log.info("window capture could not start: \(error.localizedDescription)")
                DispatchQueue.main.async { self.onFailure?(error.localizedDescription) }
            }
        }
    }

    /// The window changed shape: capture at its new size.
    func resize(pixelSize: CGSize) {
        guard let stream, let config else { return }
        config.width = max(Int(pixelSize.width.rounded()), 16)
        config.height = max(Int(pixelSize.height.rounded()), 16)
        Task { try? await stream.updateConfiguration(config) }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        let s = stream
        stream = nil
        onFrame = nil; onFailure = nil
        Task { try? await s?.stopCapture() }
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let rawStatus = attachments[.status] as? Int, SCFrameStatus(rawValue: rawStatus) == .complete,
              let pixelBuffer = sampleBuffer.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() else { return }
        frameCount += 1
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.stopped else { return }
            self.current = pixelBuffer              // keeps the buffer alive while the layer shows it
            self.onFrame?(surface)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.info("window capture stopped by the system: \(error.localizedDescription)")
        DispatchQueue.main.async { [weak self] in self?.onFailure?(error.localizedDescription) }
    }
}
