import AppKit
import CoreMedia
import ScreenCaptureKit

/// Streams one display so the magnifier lens can show live content, where Logi's lens is
/// a single frozen snapshot. Frames are IOSurface-backed, so they go from the capture
/// straight to the GPU as a layer's contents without being copied through the CPU.
///
/// The stream excludes this app, so the lens never captures its own overlay windows (which
/// would feed back into itself).
final class LiveCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    let displayID: CGDirectDisplayID

    /// Called on the main queue with each new frame.
    var onFrame: ((IOSurfaceRef) -> Void)?
    /// Called on the main queue if the stream could not start or stopped with an error.
    var onFailure: (() -> Void)?

    private var stream: SCStream?
    private let queue = DispatchQueue(label: "au.trackballremapper.livecapture", qos: .userInteractive)
    private var stopped = false
    private var frameCount = 0
    private var startedAt = Date()
    private var loggedFirstFrame = false
    /// Keeps the current frame's buffer alive while a layer is showing its surface, so the
    /// capture pool cannot recycle it underneath the layer.
    private var current: CVPixelBuffer?

    init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }

    func start(pixelWidth: Int, pixelHeight: Int, frameRate: Double, showsCursor: Bool) {
        startedAt = Date()
        Task { [weak self] in
            guard let self else { return }
            do {
                // Off-screen windows too: the stream starts just before the lens is ordered in, and
                // an app with nothing on screen yet is not listed, so it would not be excluded and
                // the lens would end up filming itself.
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard !self.stopped,
                      let display = content.displays.first(where: { $0.displayID == self.displayID }) else { return }
                let ourID = Bundle.main.bundleIdentifier
                let us = content.applications.filter { $0.bundleIdentifier == ourID }
                let ourWindows = content.windows.filter { $0.owningApplication?.bundleIdentifier == ourID }
                if us.isEmpty { Log.info("live capture: this app is not in the shareable list; excluding its \(ourWindows.count) windows instead") }
                let filter = us.isEmpty
                    ? SCContentFilter(display: display, excludingWindows: ourWindows)
                    : SCContentFilter(display: display, excludingApplications: us, exceptingWindows: [])

                let config = SCStreamConfiguration()
                config.width = pixelWidth
                config.height = pixelHeight
                config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(frameRate, 1)))
                config.queueDepth = 4
                config.showsCursor = showsCursor
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.colorSpaceName = CGColorSpace.sRGB

                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                try await stream.startCapture()
                if self.stopped {
                    try? await stream.stopCapture()
                } else {
                    self.stream = stream
                }
            } catch {
                Log.info("live capture could not start: \(error.localizedDescription)")
                DispatchQueue.main.async { self.onFailure?() }
            }
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        let s = stream
        stream = nil
        onFrame = nil
        if frameCount > 0 {
            let seconds = Date().timeIntervalSince(startedAt)
            Log.info(String(format: "live capture stopped: %d frames in %.1f s (%.0f fps)",
                            frameCount, seconds, Double(frameCount) / max(seconds, 0.001)))
        }
        Task { try? await s?.stopCapture() }
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                                 as? [[SCStreamFrameInfo: Any]])?.first,
              let rawStatus = attachments[.status] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete,        // idle frames carry no new pixels
              let pixelBuffer = sampleBuffer.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() else { return }

        frameCount += 1
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.stopped else { return }
            if !self.loggedFirstFrame {
                self.loggedFirstFrame = true
                let ms = Date().timeIntervalSince(self.startedAt) * 1000
                Log.info(String(format: "live capture: first frame for display %u after %.0f ms", self.displayID, ms))
            }
            self.current = pixelBuffer
            self.onFrame?(surface)
        }
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.info("live capture stopped by the system: \(error.localizedDescription)")
        DispatchQueue.main.async { [weak self] in self?.onFailure?() }
    }
}
