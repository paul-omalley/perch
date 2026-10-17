import CoreGraphics
import Foundation

/// What Perch can tell about a product photo without understanding it: where the objects are, found by
/// separating them from the background (transparent, or the colour around the edge). Used to rank
/// candidate photos (one mouse beats several views side by side) and to crop to the main mouse.
public struct PhotoReport: Equatable, Sendable {
    /// Separate objects as fractions of the image (x, y, width, height, origin top left), biggest first.
    public var objects: [CGRect]
    /// Everything that is not background, as one box.
    public var bounds: CGRect?
    /// How many objects are big enough to be a view of the mouse.
    public var significantCount: Int { objects.count }
    public var looksLikeOneMouse: Bool { significantCount == 1 }
    /// The biggest object: the main view of the mouse.
    public var main: CGRect? { objects.first }
}

public enum PhotoAnalysis {
    /// A report for `image`. The picture is worked on at a small size, so this is quick.
    public static func analyze(_ image: CGImage, maxSide: Int = 220) -> PhotoReport {
        let scale = min(1, Double(maxSide) / Double(max(image.width, image.height)))
        let w = max(8, Int(Double(image.width) * scale)), h = max(8, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return PhotoReport(objects: [], bounds: nil)
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Foreground mask: not transparent, or not the edge colour.
        var transparent = 0
        for i in 0..<(w * h) where pixels[i * 4 + 3] < 16 { transparent += 1 }
        let hasAlpha = Double(transparent) / Double(w * h) > 0.05
        var mask = [Bool](repeating: false, count: w * h)
        if hasAlpha {
            for i in 0..<(w * h) { mask[i] = pixels[i * 4 + 3] >= 16 }
        } else {
            let bg = edgeColour(pixels, w, h)
            for i in 0..<(w * h) {
                let dr = abs(Int(pixels[i * 4]) - bg.0), dg = abs(Int(pixels[i * 4 + 1]) - bg.1), db = abs(Int(pixels[i * 4 + 2]) - bg.2)
                mask[i] = max(dr, dg, db) > 30
            }
        }

        // Join near neighbours (a mouse is not one flat colour), then find the separate objects.
        let joined = dilate(mask, w, h, radius: max(2, w / 70))
        var label = [Int32](repeating: 0, count: w * h)
        var boxes: [(rect: (Int, Int, Int, Int), area: Int)] = []
        var next: Int32 = 1
        var stack: [Int] = []
        for start in 0..<(w * h) where joined[start] && label[start] == 0 {
            var minX = w, minY = h, maxX = 0, maxY = 0, area = 0
            label[start] = next; stack.append(start)
            while let p = stack.popLast() {
                let x = p % w, y = p / w
                area += mask[p] ? 1 : 0
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                    let q = ny * w + nx
                    if joined[q], label[q] == 0 { label[q] = next; stack.append(q) }
                }
            }
            boxes.append(((minX, minY, maxX, maxY), area))
            next += 1
        }
        guard let biggest = boxes.map(\.area).max(), biggest > 0 else { return PhotoReport(objects: [], bounds: nil) }
        let total = Double(w * h)
        let significant = boxes.filter { Double($0.area) >= 0.12 * Double(biggest) && Double($0.area) / total >= 0.01 }
            .sorted { $0.area > $1.area }
        func norm(_ r: (Int, Int, Int, Int)) -> CGRect {
            CGRect(x: Double(r.0) / Double(w), y: Double(r.1) / Double(h),
                   width: Double(r.2 - r.0 + 1) / Double(w), height: Double(r.3 - r.1 + 1) / Double(h))
        }
        let all = boxes.filter { $0.area > 0 }
        var bounds: CGRect?
        for box in all { let r = norm(box.rect); bounds = bounds.map { $0.union(r) } ?? r }
        return PhotoReport(objects: significant.map { norm($0.rect) }, bounds: bounds)
    }

    /// `image` cut to `rect` (fractions, origin top left), grown by `padding` of its size on each side.
    public static func crop(_ image: CGImage, to rect: CGRect, padding: Double = 0.03) -> CGImage? {
        let W = Double(image.width), H = Double(image.height)
        var r = CGRect(x: rect.minX * W, y: rect.minY * H, width: rect.width * W, height: rect.height * H)
        r = r.insetBy(dx: -padding * r.width, dy: -padding * r.height)
        r = r.intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        guard r.width >= 8, r.height >= 8 else { return nil }
        return image.cropping(to: r)
    }

    // MARK: Helpers

    /// The commonest colour around the picture's edge.
    private static func edgeColour(_ p: [UInt8], _ w: Int, _ h: Int) -> (Int, Int, Int) {
        var counts: [Int: (n: Int, r: Int, g: Int, b: Int)] = [:]
        func add(_ x: Int, _ y: Int) {
            let i = (y * w + x) * 4
            let key = (Int(p[i]) / 16) << 8 | (Int(p[i + 1]) / 16) << 4 | Int(p[i + 2]) / 16
            var e = counts[key] ?? (0, 0, 0, 0)
            e.n += 1; e.r += Int(p[i]); e.g += Int(p[i + 1]); e.b += Int(p[i + 2])
            counts[key] = e
        }
        for x in 0..<w { add(x, 0); add(x, h - 1) }
        for y in 0..<h { add(0, y); add(w - 1, y) }
        guard let best = counts.values.max(by: { $0.n < $1.n }) else { return (255, 255, 255) }
        return (best.r / best.n, best.g / best.n, best.b / best.n)
    }

    /// Grows the mask by `radius` pixels in each direction (square window, done in two passes).
    private static func dilate(_ mask: [Bool], _ w: Int, _ h: Int, radius: Int) -> [Bool] {
        var horizontal = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            var run = Int.max / 2
            for x in 0..<w { run = mask[y * w + x] ? 0 : run + 1; if run <= radius { horizontal[y * w + x] = true } }
            run = Int.max / 2
            for x in stride(from: w - 1, through: 0, by: -1) { run = mask[y * w + x] ? 0 : run + 1; if run <= radius { horizontal[y * w + x] = true } }
        }
        var out = [Bool](repeating: false, count: w * h)
        for x in 0..<w {
            var run = Int.max / 2
            for y in 0..<h { run = horizontal[y * w + x] ? 0 : run + 1; if run <= radius { out[y * w + x] = true } }
            run = Int.max / 2
            for y in stride(from: h - 1, through: 0, by: -1) { run = horizontal[y * w + x] ? 0 : run + 1; if run <= radius { out[y * w + x] = true } }
        }
        return out
    }
}
