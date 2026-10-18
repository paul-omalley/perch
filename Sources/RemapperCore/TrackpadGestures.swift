import Foundation

/// A swipe direction on the pad, as the fingers move: up is away from you.
public enum TrackpadSwipeDirection: Int, CaseIterable, Codable, Sendable {
    case up = 0, down = 1, left = 2, right = 3

    public var title: String { ["up", "down", "left", "right"][rawValue] }
}

/// A corner of the pad. The pad's origin is its bottom left.
public enum TrackpadCorner: Int, CaseIterable, Codable, Sendable {
    case bottomLeft = 0, bottomRight = 1, topLeft = 2, topRight = 3

    public var title: String { ["bottom left", "bottom right", "top left", "top right"][rawValue] }
}

/// What the trackpad recogniser can tell apart. A gesture is a control like a mouse button: it is stored in the config as a
/// `Trigger(.gesture, rawValue)` in the profile for the Trackpad device (`DeviceKind.trackpad`), so it has the same per-app
/// scoping and the same actions.
///
/// The raw values are part of the file format, which the Windows port reads too, so they never change or get reused:
///
///     2 to 5      a tap with that many fingers
///     30 to 33    a three finger swipe: up, down, left, right
///     40 to 43    a four finger swipe: up, down, left, right
///     100 to 103  a one finger tap in a corner: bottom left, bottom right, top left, top right
public enum TrackpadGesture: Int, CaseIterable, Codable, Sendable {
    case twoFingerTap = 2, threeFingerTap = 3, fourFingerTap = 4, fiveFingerTap = 5
    case threeFingerSwipeUp = 30, threeFingerSwipeDown = 31, threeFingerSwipeLeft = 32, threeFingerSwipeRight = 33
    case fourFingerSwipeUp = 40, fourFingerSwipeDown = 41, fourFingerSwipeLeft = 42, fourFingerSwipeRight = 43
    case cornerTapBottomLeft = 100, cornerTapBottomRight = 101, cornerTapTopLeft = 102, cornerTapTopRight = 103

    public static func tap(fingers: Int) -> TrackpadGesture? {
        [2: .twoFingerTap, 3: .threeFingerTap, 4: .fourFingerTap, 5: .fiveFingerTap][fingers]
    }

    public static func swipe(fingers: Int, _ direction: TrackpadSwipeDirection) -> TrackpadGesture? {
        let base = fingers == 3 ? 30 : (fingers == 4 ? 40 : 0)
        return base == 0 ? nil : TrackpadGesture(rawValue: base + direction.rawValue)
    }

    public static func cornerTap(_ corner: TrackpadCorner) -> TrackpadGesture {
        TrackpadGesture(rawValue: 100 + corner.rawValue) ?? .cornerTapBottomLeft
    }

    /// The config trigger for this gesture.
    public var trigger: Trigger { Trigger(.gesture, rawValue) }

    public init?(trigger: Trigger) {
        guard trigger.kind == .gesture else { return nil }
        self.init(rawValue: trigger.value)
    }

    public enum Group: Int, CaseIterable, Sendable {
        case taps, swipes, corners

        public var title: String { ["Taps", "Swipes", "Corner Taps"][rawValue] }
    }

    public var group: Group {
        switch rawValue {
        case 2...5: return .taps
        case 30...43: return .swipes
        default: return .corners
        }
    }

    /// How many fingers it takes.
    public var fingerCount: Int {
        switch group {
        case .taps: return rawValue
        case .swipes: return rawValue / 10
        case .corners: return 1
        }
    }

    public var swipeDirection: TrackpadSwipeDirection? {
        group == .swipes ? TrackpadSwipeDirection(rawValue: rawValue % 10) : nil
    }

    public var corner: TrackpadCorner? {
        group == .corners ? TrackpadCorner(rawValue: rawValue - 100) : nil
    }

    public var title: String {
        let count = ["", "One", "Two", "Three", "Four", "Five"][fingerCount]
        switch group {
        case .taps: return "\(count)-finger tap"
        case .swipes: return "\(count)-finger swipe \(swipeDirection?.title ?? "")"
        case .corners: return "Tap the \(corner?.title ?? "") corner"
        }
    }
}

extension TrackpadGesture: Identifiable {
    public var id: Int { rawValue }
}

/// How the recogniser judges a gesture. Distances are fractions of the pad (0 to 1 across), so they mean the same on a built-in
/// trackpad and a Magic Trackpad.
public struct TrackpadGestureSettings: Codable, Equatable, Sendable {
    /// A tap is over within this many seconds.
    public var tapTime: Double
    /// Fingers that move further than this are not tapping.
    public var tapTravel: Double
    /// How far the fingers travel together for a swipe.
    public var swipeDistance: Double
    /// The size of a corner, as a fraction of the pad's width and height.
    public var cornerSize: Double
    /// Contacts bigger than this are palms and are ignored.
    public var palmSize: Double
    /// The fingers of a tap have to land within this many seconds of the first.
    public var tapGroupWindow: Double
    /// After a gesture, nothing else counts for this long, so one gesture is one event.
    public var debounce: Double
    /// A swipe has to be this many times longer in its own direction than across it.
    public var swipeAxisRatio: Double

    public static let standard = TrackpadGestureSettings()

    public init(tapTime: Double = 0.25, tapTravel: Double = 0.03, swipeDistance: Double = 0.12, cornerSize: Double = 0.18,
                palmSize: Double = 3.0, tapGroupWindow: Double = 0.12, debounce: Double = 0.25, swipeAxisRatio: Double = 2.0) {
        self.tapTime = tapTime; self.tapTravel = tapTravel; self.swipeDistance = swipeDistance; self.cornerSize = cornerSize
        self.palmSize = palmSize; self.tapGroupWindow = tapGroupWindow; self.debounce = debounce; self.swipeAxisRatio = swipeAxisRatio
    }

    // Every field is optional on decode, so a file from another version still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TrackpadGestureSettings()
        tapTime = try c.decodeIfPresent(Double.self, forKey: .tapTime) ?? d.tapTime
        tapTravel = try c.decodeIfPresent(Double.self, forKey: .tapTravel) ?? d.tapTravel
        swipeDistance = try c.decodeIfPresent(Double.self, forKey: .swipeDistance) ?? d.swipeDistance
        cornerSize = try c.decodeIfPresent(Double.self, forKey: .cornerSize) ?? d.cornerSize
        palmSize = try c.decodeIfPresent(Double.self, forKey: .palmSize) ?? d.palmSize
        tapGroupWindow = try c.decodeIfPresent(Double.self, forKey: .tapGroupWindow) ?? d.tapGroupWindow
        debounce = try c.decodeIfPresent(Double.self, forKey: .debounce) ?? d.debounce
        swipeAxisRatio = try c.decodeIfPresent(Double.self, forKey: .swipeAxisRatio) ?? d.swipeAxisRatio
    }
}

public extension AppConfig {
    /// The recogniser's settings for the trackpad (the defaults until one is changed).
    var trackpadSettings: TrackpadGestureSettings {
        get { deviceSettings(for: .trackpad).trackpad ?? TrackpadGestureSettings() }
        set {
            var s = deviceSettings(for: .trackpad)
            s.trackpad = newValue == TrackpadGestureSettings() ? nil : newValue     // all defaults: nothing to keep
            setDeviceSettings(s, for: .trackpad)
        }
    }

    /// The gestures that do something on the trackpad in some app. While there are none, Perch does not read the pad at all.
    var boundTrackpadGestures: Set<TrackpadGesture> {
        var out = Set<TrackpadGesture>()
        let scopes = [bindings] + profiles.filter { $0.device == nil || $0.device == .trackpad }.map(\.bindings)
        for list in scopes {
            for b in list where b.action.kind != .passthrough {
                if let g = TrackpadGesture(trigger: b.trigger) { out.insert(g) }
            }
        }
        return out
    }

    /// What `gesture` does while `app` is in front, or nil to leave it to macOS.
    func trackpadBinding(for gesture: TrackpadGesture, app: String?) -> ButtonBinding? {
        resolved(device: .trackpad, app: app).binding(for: gesture.trigger)
    }
}

/// macOS has its own trackpad gestures, and they still happen when Perch sees one too (Perch only watches, it never blocks them).
/// This says which of the Mac's own settings overlap the gestures bound in Perch. The settings are read, never changed.
public enum TrackpadSystemGestures {
    /// The preference keys that matter, in both the built-in trackpad's domain and the Bluetooth one.
    public static let preferenceKeys = [
        "TrackpadThreeFingerHorizSwipeGesture", "TrackpadThreeFingerVertSwipeGesture",
        "TrackpadFourFingerHorizSwipeGesture", "TrackpadFourFingerVertSwipeGesture",
        "TrackpadThreeFingerDrag", "TrackpadThreeFingerTapGesture", "TrackpadRightClick", "TrackpadCornerSecondaryClick",
    ]
    public static let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]

    /// One line per overlap, in plain words. `settings` holds each preference's value (a key that is missing counts as off).
    public static func conflicts(bound: Set<TrackpadGesture>, settings: [String: Int]) -> [String] {
        func on(_ key: String) -> Bool { (settings[key] ?? 0) != 0 }
        var out: [String] = []
        let threeSideways = bound.contains { $0.fingerCount == 3 && $0.group == .swipes && [.left, .right].contains($0.swipeDirection) }
        let threeVertical = bound.contains { $0.fingerCount == 3 && $0.group == .swipes && [.up, .down].contains($0.swipeDirection) }
        let fourSideways = bound.contains { $0.fingerCount == 4 && $0.group == .swipes && [.left, .right].contains($0.swipeDirection) }
        let fourVertical = bound.contains { $0.fingerCount == 4 && $0.group == .swipes && [.up, .down].contains($0.swipeDirection) }
        if threeSideways && on("TrackpadThreeFingerHorizSwipeGesture") {
            out.append("macOS also uses three-finger swipes left and right (to switch pages or full-screen apps).")
        }
        if threeVertical && on("TrackpadThreeFingerVertSwipeGesture") {
            out.append("macOS also uses three-finger swipes up and down (Mission Control and App Exposé).")
        }
        // macOS's three-finger swipes also answer to four fingers when nothing is set to four, so a four-finger swipe in Perch overlaps with
        // macOS whether the macOS gesture is set to four fingers or to three (found on a real Mac: Mission Control and App Exposé on three
        // fingers still fired for four).
        if fourSideways && (on("TrackpadFourFingerHorizSwipeGesture") || on("TrackpadThreeFingerHorizSwipeGesture")) {
            out.append("macOS also reacts to four-finger swipes left and right (switching full-screen apps), whether it is set to three fingers or four.")
        }
        if fourVertical && (on("TrackpadFourFingerVertSwipeGesture") || on("TrackpadThreeFingerVertSwipeGesture")) {
            out.append("macOS also reacts to four-finger swipes up and down (Mission Control and App Exposé), whether it is set to three fingers or four. To avoid it, bind taps or corner taps instead, or move macOS's gestures to four fingers and use three-finger swipes here.")
        }
        if (threeSideways || threeVertical || bound.contains(.threeFingerTap)) && on("TrackpadThreeFingerDrag") {
            out.append("macOS is set to drag with three fingers, which moves things when you swipe or rest three fingers.")
        }
        if bound.contains(.threeFingerTap) && on("TrackpadThreeFingerTapGesture") {
            out.append("macOS also uses a three-finger tap (Look up and data detectors).")
        }
        if bound.contains(.twoFingerTap) && on("TrackpadRightClick") {
            out.append("macOS also uses a two-finger tap as a secondary click.")
        }
        if bound.contains(where: { $0.corner == .bottomLeft || $0.corner == .bottomRight }) && on("TrackpadCornerSecondaryClick") {
            out.append("macOS is set to treat a click in a bottom corner as a secondary click.")
        }
        return out
    }
}
