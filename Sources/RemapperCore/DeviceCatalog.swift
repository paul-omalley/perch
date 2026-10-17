import Foundation

/// Which family a mouse belongs to, which decides how Perch can talk to it.
public enum DeviceFamily: String, Codable, Sendable {
    case logitech, elecom, keyboard, other
}

/// What Perch knows about a mouse it was not built around: learned from USB when it was plugged
/// in, then added to by the person setting it up (a better name, a photo, names for its buttons).
public struct DeviceTraits: Codable, Equatable, Sendable {
    public var name: String
    public var maker: String
    public var vendorID: Int
    public var productID: Int
    public var family: DeviceFamily
    /// Physical buttons the mouse reports (1 left, 2 right, 3 middle, then side buttons).
    public var buttonCount: Int
    public var hasScrollWheel: Bool
    public var isTrackball: Bool
    /// Names for buttons by number (index 0 is button 1), where known.
    public var buttonNames: [String]
    /// File name of the photo inside the registry's art folder.
    public var photo: String?
    /// Where the details came from ("USB", "known table", "online lookup, approved").
    public var source: String
    /// Where each control's pin sits on the photo, as fractions of the photo (x, y), keyed by `pinKey`.
    /// nil until the person has placed them.
    public var pins: [String: [Double]]?

    public init(name: String, maker: String = "", vendorID: Int, productID: Int, family: DeviceFamily = .other,
                buttonCount: Int = 3, hasScrollWheel: Bool = true, isTrackball: Bool = false,
                buttonNames: [String] = [], photo: String? = nil, source: String = "USB") {
        self.name = name; self.maker = maker; self.vendorID = vendorID; self.productID = productID
        self.family = family; self.buttonCount = buttonCount; self.hasScrollWheel = hasScrollWheel
        self.isTrackball = isTrackball; self.buttonNames = buttonNames; self.photo = photo; self.source = source
    }

    /// The key for a control's pin: its trigger kind and value (for example "hidBit-3").
    public static func pinKey(kind: String, value: Int) -> String { "\(kind)-\(value)" }

    /// The name for button number `n` (1-based): the saved one, or the usual.
    public func buttonName(_ n: Int) -> String {
        if n >= 1, n <= buttonNames.count, !buttonNames[n - 1].isEmpty { return buttonNames[n - 1] }
        switch n {
        case 1: return "Left click"
        case 2: return "Right click"
        case 3: return "Middle click"
        case 4: return "Back"
        case 5: return "Forward"
        default: return "Button \(n)"
        }
    }
}

/// The mice Perch has registered, shared across the app. The settings window, the engine and the
/// input code all ask it about a `DeviceKind` that is not built in. Safe to read from any thread.
public final class DeviceCatalog: @unchecked Sendable {
    public static let shared = DeviceCatalog()

    private let lock = NSLock()
    private var entries: [String: DeviceTraits] = [:]
    private var order: [String] = []
    private var ignoredIDs: Set<String> = []

    public init() {}

    /// Devices the person said are not mice to manage (a keyboard with mouse keys, say).
    public var ignored: Set<DeviceKind> {
        lock.lock(); defer { lock.unlock() }
        return Set(ignoredIDs.map { DeviceKind($0) })
    }

    public func ignore(_ kind: DeviceKind) {
        lock.lock(); defer { lock.unlock() }
        ignoredIDs.insert(kind.rawValue)
    }

    public func unignore(_ kind: DeviceKind) {
        lock.lock(); defer { lock.unlock() }
        ignoredIDs.remove(kind.rawValue)
    }

    public func clearIgnored() {
        lock.lock(); defer { lock.unlock() }
        ignoredIDs.removeAll()
    }

    public var registeredKinds: [DeviceKind] {
        lock.lock(); defer { lock.unlock() }
        return order.map { DeviceKind($0) }
    }

    public func traits(for kind: DeviceKind) -> DeviceTraits? {
        lock.lock(); defer { lock.unlock() }
        return entries[kind.rawValue]
    }

    /// Adds or replaces a mouse.
    public func register(_ traits: DeviceTraits, as kind: DeviceKind) {
        lock.lock(); defer { lock.unlock() }
        if entries[kind.rawValue] == nil { order.append(kind.rawValue) }
        entries[kind.rawValue] = traits
    }

    public func forget(_ kind: DeviceKind) {
        lock.lock(); defer { lock.unlock() }
        entries[kind.rawValue] = nil
        order.removeAll { $0 == kind.rawValue }
    }

    /// Replaces everything (used when the saved registry is loaded).
    public func load(_ all: [String: DeviceTraits], order newOrder: [String], ignored: [String] = []) {
        lock.lock(); defer { lock.unlock() }
        entries = all
        ignoredIDs = Set(ignored)
        order = newOrder.filter { all[$0] != nil } + all.keys.filter { !newOrder.contains($0) }.sorted()
    }

    public func snapshot() -> (entries: [String: DeviceTraits], order: [String], ignored: [String]) {
        lock.lock(); defer { lock.unlock() }
        return (entries, order, ignoredIDs.sorted())
    }
}
