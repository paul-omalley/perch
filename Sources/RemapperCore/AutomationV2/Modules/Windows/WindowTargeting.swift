import Foundation

// Pure selection logic of the windows area: display ids and refs, window ids, the target of a window action. No system calls, so it is tested
// and the same rules are written again in C# (windows/src/Perch.Pointer.Core/AutomationV2/Modules/Windows).

public enum DisplayIds {
    /// The Mac id: the CGDisplay UUID in lower case. It survives reboots, re-plugging and a change of connector.
    public static func mac(uuid: String) -> String { uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    /// A display the Mac gave no UUID for: its vendor, model and serial, which is as stable as that monitor.
    public static func macFallback(vendor: UInt32, model: UInt32, serial: UInt32, index: Int) -> String {
        "m-" + String(format: "%04x%04x%08x", vendor & 0xffff, model & 0xffff, serial) + (serial == 0 ? "-\(index)" : "")
    }
}

public enum WindowIds {
    /// `w4182` and `4182` both mean window 4182.
    public static func normalise(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasPrefix("w") { t.removeFirst() }
        guard !t.isEmpty, t.allSatisfy(\.isNumber), t.count <= 18 else { return nil }
        return "w" + String(Int(t) ?? 0)
    }
}

/// Displays as the module presents them: numbered left to right, then top to bottom (1-based, for people; not stable).
public struct NumberedDisplay: Equatable, Sendable {
    public var index: Int
    public var record: DisplayRecord
    public var id: String { record.id }
}

public enum DisplayCatalog {
    public static func number(_ list: [DisplayRecord]) -> [NumberedDisplay] {
        let sorted = list.sorted { a, b in
            if a.frame.x != b.frame.x { return a.frame.x < b.frame.x }
            if a.frame.y != b.frame.y { return a.frame.y < b.frame.y }
            return a.id < b.id
        }
        return sorted.enumerated().map { NumberedDisplay(index: $0.offset + 1, record: $0.element) }
    }

    /// The display holding most of a rectangle (the first one when none overlaps), or nil when there are no displays.
    public static func holding(_ frame: WRect, in displays: [NumberedDisplay]) -> NumberedDisplay? {
        var best: NumberedDisplay?, bestArea = -1.0
        for d in displays {
            let a = frame.intersectionArea(d.record.frame)
            if a > bestArea { best = d; bestArea = a }
        }
        if bestArea <= 0 {            // nowhere on any display: the nearest centre
            let cx = frame.x + frame.w / 2, cy = frame.y + frame.h / 2
            return displays.min { dist($0.record.frame, cx, cy) < dist($1.record.frame, cx, cy) }
        }
        return best
    }
    private static func dist(_ f: WRect, _ cx: Double, _ cy: Double) -> Double {
        let dx = cx - (f.x + f.w / 2), dy = cy - (f.y + f.h / 2)
        return dx * dx + dy * dy
    }

    /// A display ref: `main`, `primary`, a 1-based index, an id, or a name (the one lookup rule).
    public static func resolve(_ ref: String, in displays: [NumberedDisplay], options: RefOptions = RefOptions()) -> Result<(NumberedDisplay, RefMatch?), Failure> {
        let text = ref.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return .failure(.invalid("Give a display: main, a number, its id or its name.", reason: "empty-ref", member: "display")) }
        let lower = text.lowercased()
        if lower == "main" || lower == "primary" {
            guard let d = displays.first(where: { $0.record.main }) ?? displays.first else { return .failure(.notFound(kind: "display", ref: ref)) }
            return .success((d, nil))
        }
        // An exact id or name beats a number (a monitor can be called "2").
        let candidates = displays.map { RefCandidate(id: $0.id, name: $0.record.name) }
        let found = Ref.resolve(kind: "display", ref: text, in: candidates, options: options)
        if case .success(let (c, how)) = found, let d = displays.first(where: { $0.id == c.id }) { return .success((d, how)) }
        if let n = Int(text) {
            guard let d = displays.first(where: { $0.index == n }) else {
                return .failure(Failure(.notFound, "There is no display \(n). There are \(displays.count).", details: ["kind": "display", "ref": .string(ref)], hint: "perch display list shows them."))
            }
            return .success((d, nil))
        }
        if case .failure(let f) = found { return .failure(f) }
        return .failure(.notFound(kind: "display", ref: ref))
    }
}

/// `target` of a window action (docs/cli-api-v2.md section 9): `window` beats `app`; else `app` (narrowed by `title`); else `display`; else the front window.
public struct TargetSpec: Equatable, Sendable {
    public var window: String?
    public var app: String?
    public var title: String?
    public var display: String?
    public init(window: String? = nil, app: String? = nil, title: String? = nil, display: String? = nil) { self.window = window; self.app = app; self.title = title; self.display = display }
    public var isEmpty: Bool { window == nil && app == nil && title == nil && display == nil }

    public static let members = ["window", "app", "title", "display"]

    /// From the body's `target` object and the query (`app`, `window`, `title`, `display`, what the CLI sends); a body member wins over the query.
    public static func parse(body: JSONValue, query: [String: String]) -> Result<TargetSpec, Failure> {
        var spec = TargetSpec()
        if let t = body["target"], !t.isNull {
            guard let o = t.asObject else { return .failure(.invalid("target must be an object: {window, app, title, display}.", reason: "wrong-type", member: "target")) }
            for key in o.keys.sorted() where !members.contains(key) {
                return .failure(.invalid("target has no member \"\(key)\". It takes window, app, title and display.", reason: "unknown-member", member: "target.\(key)", suggestion: V2Router.suggest(key, from: members)))
            }
            for (key, v) in o {
                guard let s = v.asString ?? v.asDouble.map({ String(Int($0)) }) else { return .failure(.invalid("target.\(key) must be text.", reason: "wrong-type", member: "target.\(key)")) }
                if s.trimmingCharacters(in: .whitespaces).isEmpty { return .failure(.invalid("target.\(key) is empty.", reason: "empty-ref", member: "target.\(key)")) }
                spec.set(key, s)
            }
        }
        for key in members where spec.get(key) == nil {
            if let s = query[key] { if s.trimmingCharacters(in: .whitespaces).isEmpty { return .failure(.invalid("\(key) is empty.", reason: "empty-ref", member: key)) }; spec.set(key, s) }
        }
        return .success(spec)
    }

    func get(_ key: String) -> String? { switch key { case "window": return window; case "app": return app; case "title": return title; default: return display } }
    mutating func set(_ key: String, _ value: String) { switch key { case "window": window = value; case "app": app = value; case "title": title = value; default: display = value } }
}

/// The window chosen for a request and how it was found.
public struct ResolvedWindow: Equatable, Sendable {
    public var window: WindowRecord
    /// `front`, `window`, `title`, `app-front`, `app-title`, `display-front`.
    public var matched: String
}

public enum WindowTargeting {
    /// Pick the window a request is about. `windows` is front to back (every window the host lists: the ordinary ones are what a name or the front can pick).
    public static func resolve(_ target: TargetSpec, windows: [WindowRecord], displays: [NumberedDisplay], frontId: String?, options: RefOptions = RefOptions()) -> Result<ResolvedWindow, Failure> {
        func displayId(of w: WindowRecord) -> String? { DisplayCatalog.holding(w.frame, in: displays)?.id }
        func describe(_ w: WindowRecord) -> RefCandidate { RefCandidate(id: w.id, name: w.title.isEmpty ? w.appName : "\(w.appName): \(w.title)") }
        let ordinary = windows.filter(\.ordinary)

        // A window id, or text that is not an id (which then means a title).
        var title = target.title
        if let ref = target.window {
            if let id = WindowIds.normalise(ref) {
                guard let w = windows.first(where: { $0.id == id }) else {
                    return .failure(Failure(.notFound, "There is no window \(id).", details: ["kind": "window", "ref": .string(ref)], hint: "Window ids last only while the window exists. perch window list shows them."))
                }
                return .success(ResolvedWindow(window: w, matched: "window"))
            }
            if title == nil { title = ref }
        }

        // Narrow by app, then title, then display.
        var pool = ordinary
        var matchedBy = "front"
        if let app = target.app {
            var apps: [String: WindowRecord] = [:]
            for w in ordinary where apps[w.appKey] == nil { apps[w.appKey] = w }
            let candidates = apps.values.map { RefCandidate(id: $0.appKey, name: $0.appName) }
            switch Ref.resolve(kind: "app", ref: app, in: candidates, options: options) {
            case .failure(let f): return .failure(f)
            case .success(let (c, _)): pool = ordinary.filter { $0.appKey == c.id }
            }
            matchedBy = "app-front"
        }
        if let display = target.display {
            switch DisplayCatalog.resolve(display, in: displays, options: options) {
            case .failure(let f): return .failure(f)
            case .success(let (d, _)): pool = pool.filter { displayId(of: $0) == d.id }
            }
            if target.app == nil && title == nil { matchedBy = "display-front" }
        }
        if let title {
            let needle = Ref.fold(title)
            pool = pool.filter { Ref.fold($0.title).contains(needle) }
            if pool.isEmpty {
                let who = target.app.map { "\($0) window" } ?? "window"
                return .failure(Failure(.notFound, "No \(who) has a title containing \"\(title)\".", details: ["kind": "window", "ref": .string(title)],
                                        hint: target.window != nil ? "That is not a window id (w123), so it was read as part of a title." : nil))
            }
            if pool.count > 1 {
                return .failure(Failure(.ambiguous, "More than one window has a title containing \"\(title)\".",
                                        details: ["kind": "window", "ref": .string(title), "candidates": .array(pool.prefix(10).map { ["id": .string($0.id), "name": .string(describe($0).name)] })],
                                        hint: "Use the window id (perch window list), or more of the title."))
            }
            matchedBy = target.app != nil ? "app-title" : "title"
            return .success(ResolvedWindow(window: pool[0], matched: matchedBy))
        }

        if target.app != nil || target.display != nil {
            // The frontmost of what is left: one that is showing before one that is minimised.
            guard let w = pool.first(where: { !$0.minimised }) ?? pool.first else {
                let what = target.app.map { "\($0) has no window" } ?? "There is no window"
                return .failure(Failure(.notFound, target.app != nil ? "\(what)\(target.display != nil ? " on that display" : "")." : "\(what) on that display.", details: ["kind": "window", "ref": .string(target.app ?? target.display ?? "")]))
            }
            return .success(ResolvedWindow(window: w, matched: matchedBy))
        }

        guard let frontId, let w = windows.first(where: { $0.id == frontId }) else {
            return .failure(Failure(.notFound, "There is no front window to act on.", details: ["kind": "window", "ref": "front"], hint: "Name one with --app, --window or --display."))
        }
        return .success(ResolvedWindow(window: w, matched: "front"))
    }
}
