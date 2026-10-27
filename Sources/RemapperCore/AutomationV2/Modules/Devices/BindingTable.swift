import Foundation

// The bindings as the API sees them: the base list and the profiles of the shared file format, with the scope rules of `Profiles.swift` (`AppConfig.scopeChain`, `ownBindings`,
// `setOwnBindings`, `resolved`) written once over JSON so the Windows module does the same sums on the same shapes. Pure. Mirrors BindingTable.cs.

public struct BindingScope2: Equatable, Hashable, Sendable {
    public var device: String?
    public var app: String?
    public init(device: String? = nil, app: String? = nil) { self.device = device; self.app = app }
    public var isEverything: Bool { device == nil && app == nil }
    var json: JSONValue {
        var o: [String: JSONValue] = [:]
        if let device { o["device"] = .string(device) }
        if let app { o["app"] = .string(app) }
        return .object(o)
    }
}

/// One binding with where it lives.
public struct BindingRecord {
    public var scope: BindingScope2
    public var appName: String?
    public var trigger: TriggerRef
    /// The stored binding (`{trigger, action, note?}`).
    public var stored: JSONValue
    /// 1-based position in the scope's own list.
    public var order: Int
    public var id: String { BindingCodec.bindingId(device: scope.device, app: scope.app, trigger: trigger) }
}

public enum BindingTable {
    // MARK: Scopes

    /// Most specific first: device and app together, the app on any device, the device in any app, then everything (`AppConfig.scopeChain`).
    public static func scopeChain(_ scope: BindingScope2) -> [BindingScope2] {
        var chain: [BindingScope2] = []
        if scope.device != nil, scope.app != nil { chain.append(scope) }
        if let app = scope.app { chain.append(BindingScope2(app: app)) }
        if let device = scope.device { chain.append(BindingScope2(device: device)) }
        chain.append(BindingScope2())
        return chain
    }

    static func profileScope(_ p: JSONValue) -> BindingScope2 {
        BindingScope2(device: p["device"]?.asString.flatMap { $0.isEmpty ? nil : $0 }, app: p["app"]?.asString.flatMap { $0.isEmpty ? nil : $0 })
    }

    static func profileIndex(_ snap: BindingSnapshot, _ scope: BindingScope2) -> Int? { snap.profiles.firstIndex { profileScope($0) == scope } }

    /// The bindings stored for exactly this scope, with no inheritance.
    public static func own(_ snap: BindingSnapshot, _ scope: BindingScope2) -> [JSONValue] {
        if scope.isEverything { return snap.base }
        guard let i = profileIndex(snap, scope) else { return [] }
        return snap.profiles[i]["bindings"]?.asArray ?? []
    }

    /// Replace the bindings stored for exactly this scope. A device-only profile with nothing in it is dropped; an app profile is kept so the app stays in the list.
    public static func setOwn(_ snap: inout BindingSnapshot, _ scope: BindingScope2, _ list: [JSONValue], appName: String? = nil) {
        if scope.isEverything { snap.base = list; return }
        if let i = profileIndex(snap, scope) {
            var p = snap.profiles[i].asObject ?? [:]
            p["bindings"] = .array(list)
            if let appName { p["appName"] = .string(appName) }
            if list.isEmpty, scope.app == nil { snap.profiles.remove(at: i) } else { snap.profiles[i] = .object(p) }
        } else if !list.isEmpty || scope.app != nil {
            var p: [String: JSONValue] = ["bindings": .array(list)]
            if let d = scope.device { p["device"] = .string(d) }
            if let a = scope.app { p["app"] = .string(a) }
            if let appName { p["appName"] = .string(appName) }
            snap.profiles.append(.object(p))
        }
    }

    static func triggerOf(_ b: JSONValue) -> TriggerRef? { BindingCodec.trigger(of: b["trigger"]) }

    /// Every scope that holds bindings or an app profile: the base first, then the profiles in file order.
    public static func scopes(_ snap: BindingSnapshot) -> [(scope: BindingScope2, appName: String?, bindings: [JSONValue])] {
        var out: [(BindingScope2, String?, [JSONValue])] = []
        if !snap.base.isEmpty { out.append((BindingScope2(), nil, snap.base)) }
        for p in snap.profiles { out.append((profileScope(p), p["appName"]?.asString, p["bindings"]?.asArray ?? [])) }
        return out
    }

    /// Every binding, in the order of `scopes`, each with its place in its scope's list. A binding whose trigger cannot be read is left out (it cannot be addressed).
    public static func records(_ snap: BindingSnapshot) -> [BindingRecord] {
        var out: [BindingRecord] = []
        for (scope, appName, list) in scopes(snap) {
            var seen = Set<TriggerRef>()
            for (i, b) in list.enumerated() {
                guard let t = triggerOf(b), seen.insert(t).inserted else { continue }
                out.append(BindingRecord(scope: scope, appName: appName, trigger: t, stored: b, order: i + 1))
            }
        }
        return out
    }

    public static func find(_ snap: BindingSnapshot, device: String?, app: String?, trigger: TriggerRef) -> BindingRecord? {
        records(snap).first { $0.scope == BindingScope2(device: device, app: app) && $0.trigger == trigger }
    }

    // MARK: What is in force

    /// For each control, the binding that decides it when `device` is used in `app`, with the scope it came from. A passthrough reads as none (`AppConfig.resolved`).
    public static func effective(_ snap: BindingSnapshot, device: String, app: String?) -> [(record: BindingRecord, source: String)] {
        let all = records(snap)
        let want = BindingScope2(device: device, app: app)
        var winner: [TriggerRef: BindingRecord] = [:]
        var order: [TriggerRef] = []
        for s in scopeChain(want).reversed() {            // least specific first, so a more specific scope overwrites
            for r in all where r.scope == s {
                if r.stored["action"]?["kind"]?.asString == "passthrough" { winner[r.trigger] = nil; continue }
                if winner[r.trigger] == nil { order.append(r.trigger) }
                winner[r.trigger] = r
            }
        }
        return order.compactMap { t in winner[t].map { ($0, sourceName($0.scope, wanted: want)) } }
    }

    /// `own`, `inherited-app`, `inherited-device` or `inherited-global`.
    public static func sourceName(_ scope: BindingScope2, wanted: BindingScope2) -> String {
        if scope == wanted { return "own" }
        if scope.isEverything { return "inherited-global" }
        if scope.device == nil { return "inherited-app" }
        return "inherited-device"
    }

    // MARK: Views

    public static func defaultControlName(_ t: TriggerRef) -> String {
        switch t.kind {
        case "hidBit":
            switch t.value { case 0: return "Left click"; case 1: return "Right click"; case 2: return "Middle click"; case 3: return "Back"; case 4: return "Forward"; default: return "Button \(t.value + 1)" }
        case "wheel": return ["Wheel up", "Wheel down", "Tilt left", "Tilt right"].indices.contains(t.value) ? ["Wheel up", "Wheel down", "Tilt left", "Tilt right"][t.value] : "Wheel \(t.value)"
        case "key": return "Key \(t.value)"
        case "control": return "Control 0x" + String(t.value, radix: 16)
        default: return "Gesture \(t.value)"
        }
    }

    public static func triggerView(_ t: TriggerRef, controls: [ControlFact]) -> JSONValue {
        let name = controls.first { $0.kind == t.kind && $0.value == t.value }?.name ?? defaultControlName(t)
        return ["id": .string(BindingCodec.triggerId(t)), "kind": .string(t.kind), "value": .num(t.value), "name": .string(name)]
    }

    /// A binding as `binding show` and `binding list` print it.
    public static func view(_ r: BindingRecord, controls: [ControlFact], ctx: BindingCodec.ActionContext, source: String? = nil) -> JSONValue {
        let action = r.stored["action"] ?? ["kind": "none"]
        var o: [String: JSONValue] = [
            "id": .string(r.id), "scope": scopeView(r.scope, appName: r.appName), "trigger": triggerView(r.trigger, controls: controls),
            "action": BindingCodec.actionView(action, ctx), "order": .num(r.order),
        ]
        o["note"] = .opt(r.stored["note"]?.asString)
        var problems: [JSONValue] = []
        if let reason = ctx.support(action) { problems.append(.string(reason)) }
        if action["kind"]?.asString == "macro", !ctx.macros.contains(where: { $0.id.lowercased() == (action["target"]?.asString ?? "").lowercased() }) { problems.append("The macro this plays has been deleted.") }
        o["valid"] = .bool(problems.isEmpty)
        if !problems.isEmpty { o["problems"] = .array(problems) }
        if BindingCodec.isSensitive(action) { o["containsSensitive"] = true }
        if let source { o["source"] = .string(source) }
        return .object(o)
    }

    public static func scopeView(_ s: BindingScope2, appName: String?) -> JSONValue {
        var o = s.json.asObject ?? [:]
        if s.app != nil, let appName { o["appName"] = .string(appName) }
        return .object(o)
    }

    // MARK: Editing

    /// A new stored binding.
    public static func make(trigger: TriggerRef, action: JSONValue, note: String?) -> JSONValue {
        var o: [String: JSONValue] = ["trigger": BindingCodec.storedTrigger(trigger), "action": action]
        if let note { o["note"] = .string(note) }
        return .object(o)
    }

    /// Order the triggers in a list for display: nothing to do (the file's order is the order), kept here so both platforms say so in one place.
    public static func moved(_ list: [JSONValue], from: Int, to: Int) -> [JSONValue] {
        var l = list
        let item = l.remove(at: from)
        l.insert(item, at: min(max(to, 0), l.count))
        return l
    }
}
