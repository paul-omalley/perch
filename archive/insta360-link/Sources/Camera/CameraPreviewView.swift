import AVFoundation
import AppKit
import SwiftUI

/// The camera's live picture. The layer shows frames straight from the capture session, so it costs the
/// window almost nothing.
struct CameraPreviewView: NSViewRepresentable {
    let session: AVCaptureSession
    var mirrored = false

    func makeNSView(context: Context) -> PreviewHost {
        let host = PreviewHost()
        host.preview.session = session
        host.preview.videoGravity = .resizeAspect
        host.apply(mirrored: mirrored)
        return host
    }

    func updateNSView(_ host: PreviewHost, context: Context) {
        host.apply(mirrored: mirrored)
    }

    final class PreviewHost: NSView {
        let preview = AVCaptureVideoPreviewLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            layer?.backgroundColor = NSColor.black.cgColor
            layer?.addSublayer(preview)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            preview.frame = bounds
        }
        func apply(mirrored: Bool) {
            if let connection = preview.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirrored
            }
        }
    }
}
