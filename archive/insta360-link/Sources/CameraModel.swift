import CoreGraphics
import Foundation

/// Where a UVC camera is pointing and how far it is zoomed, in the camera's own units
/// (pan and tilt in 1/3600 of a degree, zoom 100 = 1.0x).
public struct CameraPose: Codable, Equatable, Sendable {
    public var pan: Int
    public var tilt: Int
    public var zoom: Int

    public init(pan: Int = 0, tilt: Int = 0, zoom: Int = 100) { self.pan = pan; self.tilt = tilt; self.zoom = zoom }

    public static let arcsecondsPerDegree = 3600
    public var panDegrees: Double { Double(pan) / Double(Self.arcsecondsPerDegree) }
    public var tiltDegrees: Double { Double(tilt) / Double(Self.arcsecondsPerDegree) }
    public var zoomFactor: Double { Double(zoom) / 100 }

    public static func arcseconds(degrees: Double) -> Int { Int((degrees * Double(arcsecondsPerDegree)).rounded()) }
}

/// A saved position the camera can be sent back to.
public struct CameraPreset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var pose: CameraPose

    public init(id: UUID = UUID(), name: String, pose: CameraPose) { self.id = id; self.name = name; self.pose = pose }
}

/// What Perch keeps about the camera: saved positions, the privacy position, and image settings to put back
/// when the camera is plugged in again.
public struct CameraConfig: Codable, Equatable, Sendable {
    public var presets: [CameraPreset]
    /// Where the lens turns to for privacy (looking down at the desk, say).
    public var privacy: CameraPose?
    /// Where it was before privacy was turned on, so turning it off goes back.
    public var beforePrivacy: CameraPose?
    /// Put the image settings back when the camera is connected.
    public var rememberImage: Bool
    /// Image settings by control name (see `CameraControl`).
    public var image: [String: Int]

    public init(presets: [CameraPreset] = [], privacy: CameraPose? = nil, beforePrivacy: CameraPose? = nil,
                rememberImage: Bool = true, image: [String: Int] = [:]) {
        self.presets = presets; self.privacy = privacy; self.beforePrivacy = beforePrivacy
        self.rememberImage = rememberImage; self.image = image
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        presets = try c.decodeIfPresent([CameraPreset].self, forKey: .presets) ?? []
        privacy = try c.decodeIfPresent(CameraPose.self, forKey: .privacy)
        beforePrivacy = try c.decodeIfPresent(CameraPose.self, forKey: .beforePrivacy)
        rememberImage = try c.decodeIfPresent(Bool.self, forKey: .rememberImage) ?? true
        image = try c.decodeIfPresent([String: Int].self, forKey: .image) ?? [:]
    }
}

/// The range a camera control accepts, as read from the camera.
public struct CameraRange: Equatable, Sendable {
    public var min: Int
    public var max: Int
    public var step: Int
    public var def: Int

    public init(min: Int, max: Int, step: Int = 1, def: Int) { self.min = min; self.max = max; self.step = Swift.max(1, step); self.def = def }

    /// `value` held inside the range and on a step the camera accepts.
    public func clamp(_ value: Int) -> Int {
        let held = Swift.min(Swift.max(value, min), max)
        guard step > 1 else { return held }
        return min + ((held - min) + step / 2) / step * step
    }

    /// 0...1 for a slider.
    public func fraction(_ value: Int) -> Double {
        max > min ? Double(value - min) / Double(max - min) : 0
    }
}

/// The single-value controls of a UVC camera that Perch offers, with where each lives and how big it is.
public enum CameraControl: String, CaseIterable, Codable, Sendable {
    case zoom, roll, focus, focusAuto
    case brightness, contrast, hue, saturation, sharpness
    case whiteBalance, whiteBalanceAuto, powerLine

    /// UVC unit (entity) and control selector, and the value's size in bytes and whether it is signed.
    public struct Address: Sendable { public let unit: UInt8; public let selector: UInt8; public let length: Int; public let signed: Bool }

    /// The Insta360 Link's units: camera terminal 1, processing unit 5.
    public var address: Address {
        switch self {
        case .focus: return .init(unit: 1, selector: 0x06, length: 2, signed: false)
        case .focusAuto: return .init(unit: 1, selector: 0x08, length: 1, signed: false)
        case .zoom: return .init(unit: 1, selector: 0x0B, length: 2, signed: false)
        case .roll: return .init(unit: 1, selector: 0x0F, length: 2, signed: true)
        case .brightness: return .init(unit: 5, selector: 0x02, length: 2, signed: true)
        case .contrast: return .init(unit: 5, selector: 0x03, length: 2, signed: false)
        case .hue: return .init(unit: 5, selector: 0x06, length: 2, signed: true)
        case .saturation: return .init(unit: 5, selector: 0x07, length: 2, signed: false)
        case .sharpness: return .init(unit: 5, selector: 0x08, length: 2, signed: false)
        case .whiteBalance: return .init(unit: 5, selector: 0x0A, length: 2, signed: false)
        case .whiteBalanceAuto: return .init(unit: 5, selector: 0x0B, length: 1, signed: false)
        case .powerLine: return .init(unit: 5, selector: 0x05, length: 1, signed: false)
        }
    }

    public var title: String {
        switch self {
        case .zoom: return "Zoom"
        case .roll: return "Roll"
        case .focus: return "Focus"
        case .focusAuto: return "Auto focus"
        case .brightness: return "Brightness"
        case .contrast: return "Contrast"
        case .hue: return "Hue"
        case .saturation: return "Saturation"
        case .sharpness: return "Sharpness"
        case .whiteBalance: return "Temperature"
        case .whiteBalanceAuto: return "Auto white balance"
        case .powerLine: return "Anti-flicker"
        }
    }
}

/// Little-endian value bytes, the way UVC sends them.
public enum UVCBytes {
    public static func decode(_ bytes: [UInt8], signed: Bool) -> Int {
        var v = 0
        for (i, b) in bytes.enumerated() { v |= Int(b) << (8 * i) }
        if signed, let last = bytes.last, last & 0x80 != 0 { v -= 1 << (8 * bytes.count) }
        return v
    }

    public static func encode(_ value: Int, length: Int) -> [UInt8] {
        (0..<length).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    /// Pan and tilt travel together as two signed 32-bit values.
    public static func decodePanTilt(_ bytes: [UInt8]) -> (pan: Int, tilt: Int)? {
        guard bytes.count >= 8 else { return nil }
        return (decode(Array(bytes[0..<4]), signed: true), decode(Array(bytes[4..<8]), signed: true))
    }

    public static func encodePanTilt(pan: Int, tilt: Int) -> [UInt8] { encode(pan, length: 4) + encode(tilt, length: 4) }
}

/// The Insta360 Link's own exposure, tracking and gesture controls (vendor extension unit 9; see docs/insta360-link-protocol.md).
public enum LinkVendor {
    public static let unit: UInt8 = 9
    public enum Selector {
        public static let status: UInt8 = 0x02      // 52-byte block: byte 0 is the video mode
        public static let gestures: UInt8 = 0x05
        public static let people: UInt8 = 0x14      // 240 bytes: count, then x/y/w/h floats
        public static let target: UInt8 = 0x15      // two floats: where to follow
        public static let iso: UInt8 = 0x19
        public static let flags: UInt8 = 0x1B
        public static let shutter: UInt8 = 0x1D
        public static let exposureMode: UInt8 = 0x1E
    }
    public enum Flag {
        public static let hdr = 0x0004
        public static let gestures = 0x0010
    }
    /// Video modes (byte 0 of the status block).
    public enum Mode { public static let normal: UInt8 = 0, tracking: UInt8 = 1 }

    public static let gestureBits: UInt8 = 0x0E
    public static let isoStops = [100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400]
    /// Shutter as 1/N second.
    public static let shutterStops = [30, 40, 50, 60, 80, 100, 120, 160, 200, 240, 320, 400, 500, 640, 800, 1000, 1250, 1600, 2000]

    /// The block that sets the video mode: the mode, then the "leave the pose alone" tail the app sends.
    public static func modeBlock(_ mode: UInt8) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 52)
        b[0] = mode
        let keep: [UInt8] = [0x1A, 0x0E, 0, 0, 0x1A, 0x0E, 0, 0, 0x1A, 0x0E, 0, 0, 0, 0]
        b.replaceSubrange(38..<52, with: keep)
        return b
    }

    /// The people the camera sees: normalised rectangles (origin top left).
    public static func people(from bytes: [UInt8]) -> [CGRect] {
        guard let count = bytes.first, count > 0 else { return [] }
        func float(_ i: Int) -> Double {
            guard i + 4 <= bytes.count else { return .nan }
            let bits = UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24
            return Double(Float(bitPattern: bits))
        }
        var out: [CGRect] = []
        for n in 0..<min(Int(count), 14) {
            let o = 1 + n * 16
            let (x, y, w, h) = (float(o), float(o + 4), float(o + 8), float(o + 12))
            guard [x, y, w, h].allSatisfy({ $0.isFinite }), w > 0.02, h > 0.02, w <= 1, h <= 1 else { continue }
            out.append(CGRect(x: x, y: y, width: w, height: h))
        }
        return out
    }

    /// The point to follow: the middle of the biggest person.
    public static func trackingTarget(in people: [CGRect]) -> CGPoint? {
        guard let best = people.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        return CGPoint(x: best.midX, y: best.midY)
    }

    public static func targetBytes(_ p: CGPoint) -> [UInt8] {
        var out: [UInt8] = []
        for v in [Float(p.x), Float(p.y)] {
            let bits = v.bitPattern
            out += [UInt8(bits & 0xFF), UInt8((bits >> 8) & 0xFF), UInt8((bits >> 16) & 0xFF), UInt8((bits >> 24) & 0xFF)]
        }
        return out
    }

    /// The nearest allowed ISO or shutter value.
    public static func nearest(_ value: Int, in stops: [Int]) -> Int {
        stops.min { abs($0 - value) < abs($1 - value) } ?? value
    }
}
