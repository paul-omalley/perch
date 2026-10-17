import AppKit
import CoreImage
import RemapperCore
import Vision

/// Gets a photo ready to keep: empty margins trimmed away, or (for a picture of several views) only the
/// biggest view. Always hands back PNG data, so what is stored is only ever a decoded image.
enum PhotoPrep {
    static func cgImage(_ data: Data) -> CGImage? {
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        return rep.cgImage
    }

    static func png(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// The photo with its margins trimmed; with `mainViewOnly`, cut to the biggest object in it.
    static func trimmed(_ data: Data, mainViewOnly: Bool) -> Data {
        guard let image = cgImage(data) else { return data }
        let report = PhotoAnalysis.analyze(image)
        guard let rect = mainViewOnly ? report.main : report.bounds else { return png(image) ?? data }
        // Leave it alone if there is hardly anything to trim.
        guard rect.width * rect.height < 0.88, let cut = PhotoAnalysis.crop(image, to: rect) else { return png(image) ?? data }
        return png(cut) ?? data
    }

    /// The photo ready to keep: cut out of its background so it sits cleanly on the window (as the built-in
    /// mice do), after trimming or, for a picture of several views, cutting to the biggest. A picture that
    /// is already transparent is only trimmed, and if the cut-out finds no subject the trimmed photo is kept.
    static func prepared(_ data: Data, mainViewOnly: Bool) -> Data {
        let base = trimmed(data, mainViewOnly: mainViewOnly)
        guard let image = cgImage(base), !hasTransparency(image), let cut = cutOut(image) else { return base }
        return png(cut) ?? base
    }

    /// True when a noticeable part of the picture is transparent.
    static func hasTransparency(_ image: CGImage) -> Bool {
        let w = min(image.width, 64), h = min(image.height, 64)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let clear = stride(from: 3, to: pixels.count, by: 4).filter { pixels[$0] < 16 }.count
        return Double(clear) / Double(w * h) > 0.05
    }

    /// The main subject on a transparent background, cropped to it (macOS's own subject lifting).
    static func cutOut(_ image: CGImage) -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let observation = request.results?.first,
              !observation.allInstances.isEmpty,
              let buffer = try? observation.generateMaskedImage(ofInstances: observation.allInstances, from: handler,
                                                                croppedToInstancesExtent: true) else { return nil }
        let ci = CIImage(cvPixelBuffer: buffer)
        return CIContext().createCGImage(ci, from: ci.extent)
    }
}
