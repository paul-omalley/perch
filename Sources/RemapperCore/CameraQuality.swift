import Foundation

/// The picture size Mirror records at. "auto" is Perch's own choice (about 720p); the others ask for that height where the camera has it.
public enum MirrorQuality: String, Codable, Sendable, CaseIterable {
    case auto
    case p480 = "480p", p720 = "720p", p1080 = "1080p", p2160 = "2160p"

    /// The picture height this asks for, or nil for auto.
    public var height: Int? {
        switch self { case .auto: return nil; case .p480: return 480; case .p720: return 720; case .p1080: return 1080; case .p2160: return 2160 }
    }
    public var title: String {
        switch self { case .auto: return "Auto"; case .p480: return "480p"; case .p720: return "720p"; case .p1080: return "1080p"; case .p2160: return "4K (2160p)" }
    }
    /// How a picture height is named in plain words ("1080p", "4K"), or nil when it is not one of the four.
    public static func name(forHeight h: Int) -> String? {
        switch h { case 480: return "480p"; case 720: return "720p"; case 1080: return "1080p"; case 2160: return "4K"; default: return nil }
    }

    /// The frame rates a setting may name (0 is the camera's own choice).
    public static let frameRates = [24, 25, 30, 60]
    /// Any number a settings file holds, as the nearest frame rate Perch offers (0 or less, or anything very small, is auto).
    public static func snapFrameRate(_ r: Int) -> Int {
        guard r >= 12 else { return 0 }
        return frameRates.min { abs($0 - r) < abs($1 - r) } ?? 0
    }
}

extension CameraFormatChoice.Format {
    /// Whether the camera can run this format at the given rate.
    public func supports(_ rate: Double) -> Bool {
        if frameRateRanges.isEmpty { return rate <= maxFrameRate + 0.01 }
        return frameRateRanges.contains { $0.lowerBound - 0.01 <= rate && rate <= $0.upperBound + 0.01 }
    }

    /// The rate this format can run at that is closest to the one asked for: the same rate first, then the nearest below, then the nearest above.
    /// How it was found is in `kind` (0 exact, 1 lower, 2 higher), so formats can be ranked.
    public func closestRate(to want: Double) -> (rate: Double, kind: Int)? {
        if supports(want) { return (want, 0) }
        let ranges = frameRateRanges.isEmpty ? [1.0...max(maxFrameRate, 1)] : frameRateRanges
        let below = ranges.filter { $0.lowerBound <= want }.map(\.upperBound)
        if let r = below.max() { return (r, 1) }
        if let r = ranges.map(\.lowerBound).min() { return (r, 2) }
        return nil
    }
}

extension CameraFormatChoice {
    /// What Mirror should do for a quality and frame rate.
    public struct Choice: Equatable, Sendable {
        /// The index into the formats given, or nil when the camera has no landscape format (the caller falls back to a preset).
        public var index: Int?
        /// The rate to run at, or nil to leave it to the camera.
        public var frameRate: Double?
        /// What is in use, in plain words.
        public var description: String
    }

    private static let preferredPixelFormats: [UInt32] = [0x34323076, 0x34323066, 0x32767579, 0x79757673]   // 420v, 420f, 2vuy, yuvs

    private static func usable(_ formats: [Format]) -> [(offset: Int, element: Format)] {
        let landscape = formats.enumerated().filter { $0.element.isLandscape }
        let quick = landscape.filter { $0.element.maxFrameRate >= 24 }
        return quick.isEmpty ? landscape : quick
    }

    /// The picture height to use for a quality: the exact one first, then the nearest lower, then the nearest higher. Auto is the height of `best`.
    static func resolvedHeight(_ formats: [Format], _ quality: MirrorQuality) -> Int? {
        guard let want = quality.height else { return best(formats).map { formats[$0].height } }
        let heights = Set(usable(formats).map { $0.element.height })
        if heights.contains(want) { return want }
        return heights.filter { $0 < want }.max() ?? heights.min()
    }

    /// The qualities this camera can do, "auto" first. Only a height the camera really has is offered.
    public static func availableQualities(_ formats: [Format]) -> [MirrorQuality] {
        let heights = Set(usable(formats).map { $0.element.height })
        return [.auto] + MirrorQuality.allCases.filter { q in q.height.map(heights.contains) ?? false }
    }

    /// The frame rates this camera can do at a quality (0, the camera's own choice, first). Only a rate some format at that size really supports.
    public static func availableFrameRates(_ formats: [Format], quality: MirrorQuality) -> [Int] {
        guard let h = resolvedHeight(formats, quality) else { return [0] }
        let atSize = usable(formats).filter { $0.element.height == h }.map(\.element)
        return [0] + MirrorQuality.frameRates.filter { r in atSize.contains { $0.supports(Double(r)) } }
    }

    /// Choose the format and rate for a quality and frame rate. Landscape only; "auto" keeps the rule `best` uses. Pure, so it is tested.
    /// `nativePixelFormat` is the pixel format the camera is in now, kept where the same size comes in more than one.
    public static func pick(_ formats: [Format], quality: MirrorQuality, frameRate: Int, nativePixelFormat: UInt32? = nil) -> Choice {
        guard let h = resolvedHeight(formats, quality) else {
            return Choice(index: nil, frameRate: nil, description: "This camera has no landscape picture size, so Mirror uses the Mac's standard setting")
        }
        let wantRate = frameRate > 0 ? Double(MirrorQuality.snapFrameRate(frameRate)) : nil
        let pool = usable(formats).filter { $0.element.height == h }
        func pixelRank(_ f: Format) -> Int {
            if let n = nativePixelFormat, n != 0, f.pixelFormat == n { return 0 }
            return 1 + (preferredPixelFormats.firstIndex(of: f.pixelFormat) ?? preferredPixelFormats.count)
        }
        // Rank: wide before 4:3, then the rate (when one is asked for), then the native pixel format, then the wider picture.
        func key(_ e: (offset: Int, element: Format)) -> [Double] {
            let f = e.element
            var k: [Double] = [f.isSixteenNine ? 0 : 1]
            if let w = wantRate, let c = f.closestRate(to: w) { k += [Double(c.kind), abs(c.rate - w)] } else if wantRate != nil { k += [3, 0] }
            k += [Double(pixelRank(f)), Double(-f.width), Double(e.offset)]
            return k
        }
        func less(_ a: [Double], _ b: [Double]) -> Bool {
            for (x, y) in zip(a, b) where x != y { return x < y }
            return false
        }
        // Auto keeps today's choice exactly (`best`), and only looks at the rate and pixel format among formats of that same shape.
        var chosen = pool.min { less(key($0), key($1)) }
        if quality == .auto, wantRate == nil, let b = best(formats), nativePixelFormat == nil || pixelRank(formats[b]) == 0 { chosen = (b, formats[b]) }
        guard let pick = chosen else { return Choice(index: nil, frameRate: nil, description: "This camera has no landscape picture size, so Mirror uses the Mac's standard setting") }
        let f = pick.element
        let sizeName = MirrorQuality.name(forHeight: f.height) ?? "\(f.width) x \(f.height)"
        var rate: Double?
        var note = ""
        if let w = wantRate {
            if let c = f.closestRate(to: w) {
                rate = c.rate
                if c.kind != 0 { note = " (\(Int(w)) fps is not available at \(sizeName))" }
            }
        }
        var text: String
        if quality == .auto {
            text = rate.map { "Automatic: using \(sizeName) at \(Int($0.rounded())) fps" + note } ?? "Automatic: using \(sizeName)"
        } else {
            let asked = quality.height.flatMap { MirrorQuality.name(forHeight: $0) } ?? quality.title
            let base = rate.map { "Using \(sizeName) at \(Int($0.rounded())) fps" } ?? "Using \(sizeName)"
            text = f.height == quality.height ? base + note : "This camera has no \(asked): using \(sizeName)" + (rate.map { " at \(Int($0.rounded())) fps" } ?? "") + note
        }
        return Choice(index: pick.offset, frameRate: rate, description: text)
    }
}
