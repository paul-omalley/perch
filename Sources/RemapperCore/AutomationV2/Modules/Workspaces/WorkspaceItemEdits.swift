import Foundation

// Adding and changing one app of a workspace from what a script sends. Strict (a wrong type or an out of range value is an error, nothing is clamped);
// the app's own tolerant decoder is for files, not for typed requests. No system calls.

public struct WorkspaceItemFields: Equatable {
    public var app: String?
    public var window: String?
    public var display: String?
    public var layout: String?
    public var frame: WorkspaceFrame?
    public var titleGiven = false
    public var titleContains: String?
    public var launchIfClosed: Bool?
    public var launchTimeoutSeconds: Double?
    public var minimised: Bool?
    public var appName: String?

    public var isEmpty: Bool {
        app == nil && window == nil && display == nil && layout == nil && frame == nil && !titleGiven && launchIfClosed == nil && launchTimeoutSeconds == nil && minimised == nil && appName == nil
    }
}

public enum WorkspaceItemEdits {
    /// Read the members of `POST .../items` and `PATCH .../items/{item}`.
    public static func parse(_ body: JSONValue, adding: Bool) -> Result<WorkspaceItemFields, Failure> {
        var f = WorkspaceItemFields()
        func wrong(_ member: String, _ want: String) -> Failure { .invalid("\(member) must be \(want).", reason: "wrong-type", member: member) }
        if let o = body.asObject {
            if let v = o["app"] { guard let s = v.asString else { return .failure(wrong("app", "text")) }; f.app = s }
            if let v = o["window"] { guard let s = v.asString else { return .failure(wrong("window", "text")) }; f.window = s }
            if let v = o["display"] { guard let s = v.asString else { return .failure(wrong("display", "text")) }; f.display = s }
            if let v = o["layout"] { guard let s = v.asString else { return .failure(wrong("layout", "text")) }; f.layout = s }
            if let v = o["frame"] {
                switch WorkspaceFrames.parse(v) { case .success(let fr): f.frame = fr; case .failure(let e): return .failure(e) }
            }
            if let v = o["titleContains"] {
                if v.isNull { f.titleGiven = true; f.titleContains = nil }
                else if let s = v.asString { f.titleGiven = true; f.titleContains = s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s.trimmingCharacters(in: .whitespacesAndNewlines) }
                else { return .failure(wrong("titleContains", "text or null")) }
            }
            if let v = o["launchIfClosed"] { guard let b = v.asBool else { return .failure(wrong("launchIfClosed", "true or false")) }; f.launchIfClosed = b }
            if let v = o["minimised"] { guard let b = v.asBool else { return .failure(wrong("minimised", "true or false")) }; f.minimised = b }
            if let v = o["launchTimeoutSeconds"] {
                guard let n = v.asDouble, n.isFinite else { return .failure(wrong("launchTimeoutSeconds", "a number")) }
                guard n >= 1, n <= 120 else {
                    return .failure(.validation("launchTimeoutSeconds must be from 1 to 120.", problems: [Failure.problem(path: "launchTimeoutSeconds", code: "out-of-range", message: "Must be from 1 to 120 seconds.", min: 1, max: 120)]))
                }
                f.launchTimeoutSeconds = n
            }
            if let v = o["appName"] {
                guard let s = v.asString else { return .failure(wrong("appName", "text")) }
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return .failure(.validation("The app's name cannot be empty.", problems: [Failure.problem(path: "appName", code: "empty", message: "Give the app a name.")])) }
                f.appName = t
            }
        }
        if f.layout != nil && f.frame != nil { return .failure(.invalid("Give a layout or a frame, not both.", reason: "conflicting-members", member: "frame")) }
        if adding, f.app == nil && f.window == nil { return .failure(.invalid("Say which app: app (a bundle id or the name of an open app) or window (an id from capture).", reason: "missing-member", member: "app")) }
        if adding, f.app != nil && f.window != nil { return .failure(.invalid("Give app or window, not both.", reason: "conflicting-members", member: "window")) }
        if !adding && f.isEmpty { return .failure(.invalid("There is nothing to change.", reason: "empty-patch", hint: "Give at least one of display, layout, frame, titleContains, launchIfClosed, launchTimeoutSeconds, minimised, appName.")) }
        return .success(f)
    }

    /// The item with the given fields applied: place first (a layout or frame; a display with no place yet fills it), then the rest.
    public static func apply(_ f: WorkspaceItemFields, to item: WorkspaceItem, displays: [WorkspaceDisplay]) -> Result<WorkspaceItem, Failure> {
        var out = item
        var frame = f.frame
        var clearFrame = false
        if let name = f.layout {
            guard let l = WorkspaceLayouts.named(name) else {
                return .failure(.validation("\"\(name)\" is not a layout.", problems: [Failure.problem(path: "layout", code: "not-allowed", message: "Not a layout name.", allowed: WorkspaceLayouts.names)]))
            }
            if let lf = l.frame { frame = lf } else { clearFrame = true }
        }
        if let text = f.display {
            switch WorkspaceDisplayRefs.resolve(text, in: displays) {
            case .failure(let e): return .failure(e)
            case .success(let (d, _)):
                out.display = WorkspaceDisplayRefs.ref(for: d)
                if frame == nil && !clearFrame && out.frame == nil { frame = WorkspaceLayouts.all[0].frame }
            }
        }
        if clearFrame { out.frame = nil } else if let frame { out.frame = frame }
        if f.titleGiven { out.titleContains = f.titleContains }
        if let b = f.launchIfClosed { out.launchIfClosed = b }
        if let t = f.launchTimeoutSeconds { out.launchTimeoutSeconds = t }
        if let b = f.minimised { out.minimised = b }
        if let n = f.appName { out.appName = n }
        return .success(out)
    }

    /// A new item for an app a person named.
    public static func newItem(app: WorkspaceAppInfo, makeId: () -> String) -> WorkspaceItem {
        WorkspaceItem(id: makeId(), appName: app.name, mac: WorkspaceMacApp(bundleID: app.bundleID), launchIfClosed: true)
    }

    /// One item moved to a 1-based position. Nil when the position is outside the list.
    public static func move(_ items: [WorkspaceItem], id: String, to position: Int) -> [WorkspaceItem]? {
        guard position >= 1, position <= items.count, let from = items.firstIndex(where: { $0.id == id }) else { return nil }
        var out = items
        let item = out.remove(at: from)
        out.insert(item, at: position - 1)
        return out
    }

    /// 1-based positions of the items, for `reorder` events and replies.
    public static func position(of id: String, in items: [WorkspaceItem]) -> Int? { items.firstIndex { $0.id == id }.map { $0 + 1 } }
}
