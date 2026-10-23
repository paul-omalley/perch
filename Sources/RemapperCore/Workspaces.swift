import CoreGraphics
import Foundation

// Workspaces: named sets of apps and where their windows go, launched with one click. The model is shared with Windows (JSON item
// `global/workspaces`), so it reads tolerantly and keeps what it does not know about. No system calls here. See docs/workspaces.md.

/// Which display an item's window sits on: matched by name first, then by position in the list, then the main display.
public struct WorkspaceDisplayRef: Codable, Equatable, Sendable {
    public var index: Int
    public var name: String
    public init(index: Int, name: String) { self.index = index; self.name = name }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = (try? c.decodeIfPresent(Int.self, forKey: .index)) ?? 0
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
    }
}

/// A window's place as fractions of the display's usable area, top left origin, so a workspace survives another resolution.
public struct WorkspaceFrame: Codable, Equatable, Sendable {
    public var x: Double, y: Double, w: Double, h: Double
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func n(_ k: CodingKeys, _ d: Double) -> Double { let v = (try? c.decodeIfPresent(Double.self, forKey: k)) ?? d; return v.isFinite ? v : d }
        x = n(.x, 0); y = n(.y, 0); w = n(.w, 1); h = n(.h, 1)
    }

    /// Where it is, in words: "Left half", "Top right", "Fills the display", or sizes and a place.
    public var words: String {
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.03 }
        func pct(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
        let full = near(w, 1), fullH = near(h, 1), half = near(w, 0.5), halfH = near(h, 0.5)
        if full && fullH { return "Fills the display" }
        if half && fullH { return near(x, 0) ? "Left half" : (near(x, 0.5) ? "Right half" : "Half the width, full height") }
        if full && halfH { return near(y, 0) ? "Top half" : (near(y, 0.5) ? "Bottom half" : "Full width, half the height") }
        if half && halfH, (near(x, 0) || near(x, 0.5)), (near(y, 0) || near(y, 0.5)) { return (near(y, 0) ? "Top " : "Bottom ") + (near(x, 0) ? "left" : "right") }
        return "\(pct(w)) wide, \(pct(h)) tall, at \(pct(x)), \(pct(y))"
    }

    /// Inside the display: a size of at least 5 percent a side, and the whole window on it.
    public var clamped: WorkspaceFrame {
        let cw = min(max(w, 0.05), 1), ch = min(max(h, 0.05), 1)
        return WorkspaceFrame(x: min(max(x, 0), 1 - cw), y: min(max(y, 0), 1 - ch), w: cw, h: ch)
    }
}

public struct WorkspaceMacApp: Codable, Equatable, Sendable {
    public var bundleID: String
    public init(bundleID: String) { self.bundleID = bundleID }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = (try? c.decodeIfPresent(String.self, forKey: .bundleID)) ?? ""
    }
}

/// A key that is only known at run time (a field another platform or a later version added).
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

public struct WorkspaceItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var appName: String
    public var mac: WorkspaceMacApp?
    /// The Windows side of the item, kept as it came (`{"exe": "C:\\..."}` and whatever else the Windows app writes). The Mac only reads `exe`.
    public var windows: JSONValue?
    /// Only a window whose title has this in it (case does not matter), for an app with several windows.
    public var titleContains: String?
    public var display: WorkspaceDisplayRef?
    public var frame: WorkspaceFrame?
    public var launchIfClosed: Bool
    public var launchTimeoutSeconds: Double
    public var minimised: Bool
    /// Fields this build does not know, kept so a round trip through the Mac does not lose another platform's data.
    public var extras: [String: JSONValue]

    private static let known: Set<String> = ["appName", "mac", "windows", "titleContains", "display", "frame", "launchIfClosed", "launchTimeoutSeconds", "minimised", "id"]

    public init(id: String = UUID().uuidString, appName: String, mac: WorkspaceMacApp? = nil, windows: JSONValue? = nil, titleContains: String? = nil,
                display: WorkspaceDisplayRef? = nil, frame: WorkspaceFrame? = nil, launchIfClosed: Bool = true, launchTimeoutSeconds: Double = 15, minimised: Bool = false,
                extras: [String: JSONValue] = [:]) {
        self.id = id; self.appName = appName; self.mac = mac; self.windows = windows; self.titleContains = titleContains
        self.display = display; self.frame = frame; self.launchIfClosed = launchIfClosed; self.launchTimeoutSeconds = launchTimeoutSeconds
        self.minimised = minimised; self.extras = extras
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        func get<T: Decodable>(_ key: String, _ type: T.Type) -> T? { (try? c.decodeIfPresent(T.self, forKey: AnyKey(key))) ?? nil }
        id = get("id", String.self) ?? UUID().uuidString
        appName = get("appName", String.self) ?? ""
        mac = get("mac", WorkspaceMacApp.self)
        windows = get("windows", JSONValue.self)
        if case .null? = windows { windows = nil }
        titleContains = get("titleContains", String.self).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        display = get("display", WorkspaceDisplayRef.self)
        frame = get("frame", WorkspaceFrame.self)
        launchIfClosed = get("launchIfClosed", Bool.self) ?? true
        launchTimeoutSeconds = min(max(get("launchTimeoutSeconds", Double.self) ?? 15, 1), 120)
        minimised = get("minimised", Bool.self) ?? false
        var rest: [String: JSONValue] = [:]
        for key in c.allKeys where !Self.known.contains(key.stringValue) { if let v = try? c.decode(JSONValue.self, forKey: key) { rest[key.stringValue] = v } }
        extras = rest
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(id, forKey: AnyKey("id"))
        try c.encode(appName, forKey: AnyKey("appName"))
        try c.encodeIfPresent(mac, forKey: AnyKey("mac"))
        try c.encodeIfPresent(windows, forKey: AnyKey("windows"))
        try c.encodeIfPresent(titleContains, forKey: AnyKey("titleContains"))
        try c.encodeIfPresent(display, forKey: AnyKey("display"))
        try c.encodeIfPresent(frame, forKey: AnyKey("frame"))
        try c.encode(launchIfClosed, forKey: AnyKey("launchIfClosed"))
        try c.encode(launchTimeoutSeconds, forKey: AnyKey("launchTimeoutSeconds"))
        try c.encode(minimised, forKey: AnyKey("minimised"))
        for (k, v) in extras where !Self.known.contains(k) { try c.encode(v, forKey: AnyKey(k)) }
    }

    /// The Windows program, when the item has one (kept for display only).
    public var windowsExe: String? {
        if case .object(let o)? = windows, case .string(let s)? = o["exe"] { return s }
        return nil
    }
}

public struct Workspace: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var items: [WorkspaceItem]
    /// When it was made, as ISO 8601 text (kept as written).
    public var createdAt: String
    public var extras: [String: JSONValue]

    private static let known: Set<String> = ["id", "name", "items", "createdAt"]

    public init(id: String = UUID().uuidString, name: String, items: [WorkspaceItem] = [], createdAt: String = Workspace.timestamp(Date()), extras: [String: JSONValue] = [:]) {
        self.id = id; self.name = name; self.items = items; self.createdAt = createdAt; self.extras = extras
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        func get<T: Decodable>(_ key: String, _ type: T.Type) -> T? { (try? c.decodeIfPresent(T.self, forKey: AnyKey(key))) ?? nil }
        id = get("id", String.self) ?? UUID().uuidString
        name = get("name", String.self) ?? "Workspace"
        // A list with one odd item still keeps the others.
        if var list = try? c.nestedUnkeyedContainer(forKey: AnyKey("items")) {
            var out: [WorkspaceItem] = []
            while !list.isAtEnd { if let item = try? list.decode(WorkspaceItem.self) { out.append(item) } else { _ = try? list.decode(JSONValue.self) } }
            items = out
        } else { items = [] }
        createdAt = get("createdAt", String.self) ?? ""
        var rest: [String: JSONValue] = [:]
        for key in c.allKeys where !Self.known.contains(key.stringValue) { if let v = try? c.decode(JSONValue.self, forKey: key) { rest[key.stringValue] = v } }
        extras = rest
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(id, forKey: AnyKey("id"))
        try c.encode(name, forKey: AnyKey("name"))
        try c.encode(items, forKey: AnyKey("items"))
        try c.encode(createdAt, forKey: AnyKey("createdAt"))
        for (k, v) in extras where !Self.known.contains(k) { try c.encode(v, forKey: AnyKey(k)) }
    }

    public static func timestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    /// "4 apps on 2 displays", for the list.
    public var summary: String {
        let apps = items.count
        guard apps > 0 else { return "No apps yet" }
        let displays = Set(items.compactMap { $0.display.map { $0.name.isEmpty ? "\($0.index)" : $0.name } }).count
        return "\(apps) app\(apps == 1 ? "" : "s")" + (displays > 1 ? " on \(displays) displays" : "")
    }
}
