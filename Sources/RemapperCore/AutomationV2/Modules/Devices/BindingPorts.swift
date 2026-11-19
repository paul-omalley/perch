import Foundation

// Binding export and import (docs/cli-api-v2.md section 10, kind `bindings`) and the diff behind `binding.changed`. Pure. Mirrors BindingPorts.cs.

public enum BindingPorts {
    // MARK: Export

    /// Takes the text out of a stored-or-shown action's launch, shell and typed-text targets (also inside a gesture, a press or an Actions Ring's slots), and names where.
    static func redact(_ action: JSONValue, path: String = "action") -> (JSONValue, [String]) {
        guard var o = action.asObject else { return (action, []) }
        var paths: [String] = []
        if BindingCodec.noteSensitiveKinds.contains(o["kind"]?.asString ?? "") {
            o["target"] = .null
            o["title"] = .string(o["kind"]?.asString == "launch" ? "Open an app, file or link" : (o["kind"]?.asString == "shell" ? "Run a command" : "Type text"))
            paths.append("\(path).target")
        }
        if let actions = o["actions"]?.asObject {
            var out: [String: JSONValue] = [:]
            for (k, v) in actions.sorted(by: { $0.key < $1.key }) { let (r, p) = redact(v, path: "\(path).actions.\(k)"); out[k] = r; paths += p }
            o["actions"] = .object(out)
        }
        if let slots = o["slots"]?.asArray {
            var out: [JSONValue] = []
            for (i, v) in slots.enumerated() { let (r, p) = redact(v, path: "\(path).slots.\(i)"); out.append(r); paths += p }
            o["slots"] = .array(out)
        }
        return (.object(o), paths)
    }

    public static func exportItem(_ r: BindingRecord, controls: [ControlFact], ctx: BindingCodec.ActionContext, includeSensitive: Bool) -> (item: JSONValue, sensitive: Bool) {
        var action = BindingCodec.actionView(r.stored["action"] ?? ["kind": "none"], ctx)
        var redacted: [String] = []
        let sensitive = BindingCodec.isSensitive(r.stored["action"] ?? .null)
        if !includeSensitive { (action, redacted) = redact(action) }
        var o: [String: JSONValue] = ["id": .string(r.id), "scope": BindingTable.scopeView(r.scope, appName: r.appName), "trigger": .string(BindingCodec.triggerId(r.trigger)),
                                       "triggerName": BindingTable.triggerView(r.trigger, controls: controls)["name"] ?? .null, "action": action]
        o["note"] = .opt(r.stored["note"]?.asString)
        if !redacted.isEmpty { o["_redacted"] = .array(redacted.map { .string($0) }) }
        return (.object(o), sensitive)
    }

    public static func exportFile(items: [JSONValue], sensitive: Bool, includeSensitive: Bool, app: String, version: String, platform: String, exportedAt: String) -> JSONValue {
        ["format": "perch.export", "version": 1, "kind": "bindings", "exportedAt": .string(exportedAt),
         "source": ["app": .string(app), "version": .string(version), "platform": .string(platform), "apiVersion": .string(AutomationAPI.version)],
         "redacted": .bool(!includeSensitive), "containsSensitive": .bool(includeSensitive && sensitive), "items": .array(items)]
    }

    // MARK: Import

    public struct ImportOutcome {
        public var plan: [JSONValue]
        public var summary: JSONValue
        public var newSnap: BindingSnapshot
        public var replaced: Int
        public var created: Int
        public var changes: [JSONValue]
        public var wouldChange: Bool { created > 0 || replaced > 0 }
    }

    /// Reads a bindings file and works out what importing it would do. The file as a whole is `validation-failed` when it is not a bindings export, when `onConflict` is `rename` (a binding has no
    /// name to change), or when it holds redacted items and `allowRedacted` is off. A bad item is reported (`invalid`) and the others still import.
    public static func plan(file: JSONValue, snap: BindingSnapshot, knownDevices: Set<String>, onConflict: String, allowRedacted: Bool, ctx: BindingCodec.ActionContext,
                            normaliseApp: (String) -> String?, appExample: String, controlsOf: (String) -> [ControlFact]) -> Result<ImportOutcome, Failure> {
        var problems: [JSONValue] = []
        if onConflict == "rename" { problems.append(Failure.problem(path: "onConflict", code: "not-allowed", message: "A binding has no name to change: use skip or replace.", allowed: ["skip", "replace"])) }
        if file["format"]?.asString != "perch.export" { problems.append(Failure.problem(path: "file.format", code: "wrong-value", message: "This is not a Perch export file.")) }
        if let k = file["kind"]?.asString, k != "bindings" { problems.append(Failure.problem(path: "file.kind", code: "wrong-kind", message: "This file holds \(k), not bindings.")) }
        else if file["kind"]?.asString == nil { problems.append(Failure.problem(path: "file.kind", code: "missing", message: "The file does not say what it holds.")) }
        if let v = file["version"]?.asInt, v > 1 { problems.append(Failure.problem(path: "file.version", code: "too-new", message: "This file is from a newer Perch (version \(v)).")) }
        guard let items = file["items"]?.asArray else {
            problems.append(Failure.problem(path: "file.items", code: "missing", message: "The file has no items."))
            return .failure(.validation("That is not a bindings export file.", problems: problems))
        }
        if !allowRedacted {
            for (i, item) in items.enumerated() where !(item["_redacted"]?.asArray ?? []).isEmpty {
                problems.append(Failure.problem(path: "file.items[\(i)]", code: "redacted", message: "This binding has private text taken out. Import it with allowRedacted, or export with includeSensitive."))
            }
        }
        if !problems.isEmpty { return .failure(.validation("That file cannot be imported.", problems: problems)) }

        var work = snap
        var plan: [JSONValue] = []
        var counts = ["create": 0, "skip": 0, "replace": 0, "rename": 0, "invalid": 0]
        var replaced = 0, created = 0
        var changes: [JSONValue] = []
        for (i, item) in items.enumerated() {
            func entry(_ id: String, _ name: String, _ action: String, problems: [String] = [], repaired: [String] = [], noDevice: Bool = false) -> JSONValue {
                .object(["item": ["id": .string(id), "name": .string(name)], "action": .string(action), "repaired": .array(repaired.map { .string($0) }),
                         "problems": .array(problems.map { .string($0) }), "noTargetHere": .bool(noDevice)])
            }
            func invalid(_ why: String, id: String = "item \(i + 1)", name: String = "") { counts["invalid"]! += 1; plan.append(entry(id, name, "skip", problems: [why])) }
            guard item.asObject != nil else { invalid("This item is not an object."); continue }
            let device = item["scope"]?["device"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
            var app = item["scope"]?["app"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
            guard let dev = device else { invalid("A binding needs a device in its scope."); continue }
            guard let trigText = item["trigger"]?.asString, let trig = BindingCodec.parseTrigger(trigText) ?? BindingCodec.trigger(of: item["trigger"]) else { invalid("The trigger is not one Perch knows.", id: "\(dev)~\(app ?? "")"); continue }
            if let a = app {
                guard let n = normaliseApp(a) else { invalid("\"\(a)\" is not an app on this computer (for example \(appExample)).", id: BindingCodec.bindingId(device: dev, app: a, trigger: trig), name: item["triggerName"]?.asString ?? ""); continue }
                app = n
            }
            let id = BindingCodec.bindingId(device: dev, app: app, trigger: trig)
            let name = item["triggerName"]?.asString ?? BindingTable.triggerView(trig, controls: controlsOf(dev))["name"]?.asString ?? ""
            let input = item["action"] ?? .null
            let redactedPaths = (item["_redacted"]?.asArray ?? []).compactMap { $0.asString }
            let built = BindingCodec.buildAction(input, lenient: !redactedPaths.isEmpty, ctx)
            guard case .success(let action) = built else {
                if case .failure(let ps) = built { invalid(ps.first?["message"]?.asString ?? "The action is not valid.", id: id, name: name) }
                continue
            }
            let scope = BindingScope2(device: dev, app: app)
            let noDevice = !knownDevices.contains(dev)
            var own = BindingTable.own(work, scope)
            let note = item["note"]?.asString ?? BindingCodec.defaultNote(action, ctx)
            let stored = BindingTable.make(trigger: trig, action: action, note: note)
            if let at = own.firstIndex(where: { BindingTable.triggerOf($0) == trig }) {
                if onConflict == "replace" {
                    if !redactedPaths.isEmpty {
                        counts["skip"]! += 1; plan.append(entry(id, name, "skip", problems: ["Private text that was taken out never replaces what is here."], noDevice: noDevice)); continue
                    }
                    own[at] = stored
                    BindingTable.setOwn(&work, scope, own)
                    counts["replace"]! += 1; replaced += 1
                    changes.append(["action": "update", "id": .string(id), "device": .string(dev), "app": .opt(app)])
                    plan.append(entry(id, name, "replace", noDevice: noDevice))
                } else { counts["skip"]! += 1; plan.append(entry(id, name, "skip", noDevice: noDevice)) }
            } else {
                own.append(stored)
                BindingTable.setOwn(&work, scope, own, appName: item["scope"]?["appName"]?.asString)
                counts["create"]! += 1; created += 1
                changes.append(["action": "create", "id": .string(id), "device": .string(dev), "app": .opt(app)])
                plan.append(entry(id, name, "create", noDevice: noDevice))
            }
        }
        let summary: JSONValue = .object(counts.mapValues { .num($0) })
        return .success(ImportOutcome(plan: plan, summary: summary, newSnap: work, replaced: replaced, created: created, changes: changes))
    }

    // MARK: What changed

    public struct Change: Equatable, Sendable {
        public var action: String, id: String, device: String?, app: String?
        public init(action: String, id: String, device: String?, app: String?) { self.action = action; self.id = id; self.device = device; self.app = app }
    }

    /// What differs between two sets of bindings: `create`, `delete`, `update` (the action or note changed) or `move` (only the position changed). In id order.
    public static func diff(old: BindingSnapshot, new: BindingSnapshot) -> [Change] {
        let before = Dictionary(BindingTable.records(old).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let after = Dictionary(BindingTable.records(new).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Change] = []
        for (id, r) in after {
            guard let was = before[id] else { out.append(Change(action: "create", id: id, device: r.scope.device, app: r.scope.app)); continue }
            if was.stored != r.stored { out.append(Change(action: "update", id: id, device: r.scope.device, app: r.scope.app)) }
            else if was.order != r.order { out.append(Change(action: "move", id: id, device: r.scope.device, app: r.scope.app)) }
        }
        for (id, r) in before where after[id] == nil { out.append(Change(action: "delete", id: id, device: r.scope.device, app: r.scope.app)) }
        return out.sorted { $0.id < $1.id }
    }
}
