import Foundation

/// The pure half of the macros API (docs/cli-api-v2.md section 9, docs/perch-macros-format.md): what a macro looks like to a client, what a client may send, how steps are
/// edited, how an export is redacted and how an import is planned. It works on the shared file format's JSON, so the Windows module (`MacroApi.cs`) does the same
/// sums on the same shapes and the two return the same bytes. No system calls, nothing about the app.
public enum MacroApi {
    // MARK: Limits and words (docs/perch-macros-format.md)

    public static let modes = ["once", "repeatWhileHeld", "toggle", "repeatCount"]
    public static let ifRunningValues = ["ignore", "restart", "stop"]
    public static let keyActions = ["tap", "down", "up"]
    public static let mouseActions = ["click", "down", "up"]
    public static let mouseButtons = ["left", "right", "middle", "back", "forward"]
    public static let stepTypes = ["key", "text", "wait", "mouse", "scroll", "action"]
    /// The action kinds a step may carry. Never `shell` (a macro cannot run commands) or `macro` (a macro cannot start a macro).
    public static let actionKinds = ["shortcut", "system", "media", "launch", "typeText", "mouseClick", "scrollStep"]
    /// Action kinds whose `target` is what a person may not want shared.
    static let sensitiveActionKinds: Set<String> = ["launch", "typeText", "shell"]
    public static let maxSteps = 500
    public static let minWaitMs = 10, maxWaitMs = 60_000
    public static let minRepeat = 1, maxRepeat = 1000, defaultRepeat = 3
    public static let maxGapMs = 60_000
    public static let minClick = 1, maxClick = 3
    public static let minUsage = 0x04, maxUsage = 0xE7
    /// Scroll lines a step may carry through the API (the stricter of the two apps' own limits).
    public static let maxScrollLines = 100
    public static let maxNameLength = 200
    public static let maxConcurrent = 8
    public static let maxRunMs = 600_000
    /// Members of a macro this API knows. Anything else is kept as it is (the format is tolerant).
    static let knownKeys: Set<String> = ["id", "name", "mode", "repeatCount", "gapMs", "ifRunning", "steps"]
    /// Members that only exist in what the API shows. A file or body that carries them (a `show` saved to a file) is not refused: they are left out.
    static let viewOnlyKeys: Set<String> = ["bindingCount", "problems", "running", "containsSensitive", "_redacted"]

    // MARK: Small helpers

    static func whole(_ v: JSONValue?) -> Int? {
        guard case .number(let n)? = v, n.isFinite, n == n.rounded(), abs(n) < 1e12 else { return nil }
        return Int(n)
    }
    static func clamp(_ n: Int, _ lo: Int, _ hi: Int) -> Int { min(max(n, lo), hi) }
    static func isUuid(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [8, 4, 4, 4, 12] else { return false }
        return s.allSatisfy { $0.isHexDigit || $0 == "-" }
    }
    public static func fold(_ s: String) -> String { Ref.fold(s) }

    /// `base`, then `base 2`, `base 3`... the first that no macro has (case-insensitive, trimmed), as the apps name a new or copied macro.
    public static func uniqueName(_ base: String, taken: [String]) -> String {
        let used = Set(taken.map { fold($0) })
        if !used.contains(fold(base)) { return base }
        var n = 2
        while used.contains(fold("\(base) \(n)")) { n += 1 }
        return "\(base) \(n)"
    }

    // MARK: Reading a macro

    /// The macro as the API shows it before the read-only members are added: every member in its place, numbers inside their limits, members this version does not know kept.
    public static func canonical(_ raw: JSONValue) -> [String: JSONValue] {
        let o = raw.asObject ?? [:]
        var out: [String: JSONValue] = [:]
        for (k, v) in o where !knownKeys.contains(k) && !viewOnlyKeys.contains(k) { out[k] = v }
        out["id"] = .string(o["id"]?.asString ?? "")
        out["name"] = .string(o["name"]?.asString ?? "")
        let mode = o["mode"]?.asString.flatMap { modes.contains($0) ? $0 : nil } ?? "once"
        out["mode"] = .string(mode)
        if mode == "repeatCount" { out["repeatCount"] = .num(clamp(whole(o["repeatCount"]) ?? defaultRepeat, minRepeat, maxRepeat)) }
        out["gapMs"] = .num(clamp(whole(o["gapMs"]) ?? 0, 0, maxGapMs))
        out["ifRunning"] = .string(o["ifRunning"]?.asString.flatMap { ifRunningValues.contains($0) ? $0 : nil } ?? "ignore")
        out["steps"] = .array(o["steps"]?.asArray ?? [])
        return out
    }

    /// The step's type word when this version understands it, in the way the apps' own readers do: a step with a bad number or an unknown word is "not understood" (kept, never played).
    public static func knownType(_ step: JSONValue) -> String? {
        guard case .object(let o) = step, let type = o["type"]?.asString else { return nil }
        func optionalWord(_ key: String, in allowed: [String]) -> Bool {
            guard let v = o[key] else { return true }
            guard let s = v.asString else { return false }
            return allowed.contains(s)
        }
        switch type {
        case "key": return whole(o["usage"]) != nil && optionalWord("action", in: keyActions) ? type : nil
        case "text": return o["text"]?.asString != nil ? type : nil
        case "wait": return whole(o["ms"]) != nil ? type : nil
        case "mouse":
            guard let b = o["button"]?.asString, mouseButtons.contains(b), optionalWord("action", in: mouseActions) else { return nil }
            if let c = o["count"], whole(c) == nil { return nil }
            return type
        case "scroll":
            if let x = o["x"], whole(x) == nil { return nil }
            if let y = o["y"], whole(y) == nil { return nil }
            return type
        case "action": return o["action"]?["kind"]?.asString != nil ? type : nil
        default: return nil
        }
    }

    /// Whether a step does anything when it plays.
    static func plays(_ step: JSONValue) -> Bool {
        guard let type = knownType(step), let o = step.asObject else { return false }
        switch type {
        case "key": return (minUsage...maxUsage).contains(whole(o["usage"]) ?? -1)
        case "text": return !(o["text"]?.asString ?? "").isEmpty
        case "wait", "mouse": return true
        case "scroll": return (whole(o["x"]) ?? 0) != 0 || (whole(o["y"]) ?? 0) != 0
        default: return actionKinds.contains(o["action"]?["kind"]?.asString ?? "")
        }
    }

    /// The fields of a step that a person may not want shared: a typed text, the target of a launch, a typed-text action or a shell command.
    public static func sensitiveFields(_ step: JSONValue) -> [String] {
        guard let o = step.asObject else { return [] }
        switch o["type"]?.asString {
        case "text": return (o["text"]?.asString ?? "").isEmpty ? [] : ["text"]
        case "action":
            guard let spec = o["action"], let kind = spec["kind"]?.asString, sensitiveActionKinds.contains(kind) else { return [] }
            return (spec["target"]?.asString ?? "").isEmpty ? [] : ["action.target"]
        default: return []
        }
    }

    public static func containsSensitive(_ raw: JSONValue) -> Bool {
        (raw["steps"]?.asArray ?? []).contains { !sensitiveFields($0).isEmpty }
    }

    /// What is worth saying about a macro that is not an error: the same sentences as the Mac Macros page. Never what a step types or presses.
    public static func problems(_ raw: JSONValue) -> [String] {
        let o = canonical(raw)
        let steps = o["steps"]?.asArray ?? []
        var out: [String] = []
        if steps.isEmpty { out.append("This macro has no steps yet.") }
        if steps.count > maxSteps { out.append("A macro can have at most \(maxSteps) steps. Only the first \(maxSteps) will play.") }
        let unknown = steps.filter { knownType($0) == nil }.count
        if unknown > 0 { out.append("\(unknown) step\(unknown == 1 ? " is" : "s are") not understood by this version of Perch. \(unknown == 1 ? "It is" : "They are") kept, and skipped when the macro plays.") }
        let skipped = steps.filter { s in knownType(s) == "action" && !actionKinds.contains(s["action"]?["kind"]?.asString ?? "") }.count
        if skipped > 0 { out.append("\(skipped) action step\(skipped == 1 ? " uses" : "s use") an action a macro may not run (a shell command or another macro). \(skipped == 1 ? "It is" : "They are") skipped.") }
        if !steps.isEmpty, !steps.prefix(maxSteps).contains(where: plays) { out.append("None of the steps can play, so this macro does nothing.") }
        return out
    }

    /// A macro as `GET /v2/macros/{ref}` shows it.
    public static func view(_ raw: JSONValue, bindings: Int, running: Bool) -> JSONValue {
        var o = canonical(raw)
        o["bindingCount"] = .num(bindings)
        o["running"] = .bool(running)
        o["containsSensitive"] = .bool(containsSensitive(raw))
        o["problems"] = .array(problems(raw).map { .string($0) })
        return .object(o)
    }

    /// One row of `GET /v2/macros`.
    public static func listEntry(_ raw: JSONValue, bindings: Int, running: Bool) -> JSONValue {
        let o = canonical(raw)
        return ["id": o["id"] ?? "", "name": o["name"] ?? "", "mode": o["mode"] ?? "once", "stepCount": .num(o["steps"]?.asArray?.count ?? 0),
                "bindingCount": .num(bindings), "running": .bool(running), "containsSensitive": .bool(containsSensitive(raw))]
    }

    public static func candidates(_ list: [JSONValue]) -> [RefCandidate] {
        list.map { RefCandidate(id: $0["id"]?.asString ?? "", name: $0["name"]?.asString ?? "") }
    }

    // MARK: Checking what a client sends

    typealias Problems = [JSONValue]

    private static func add(_ problems: inout Problems, _ path: String, _ code: String, _ message: String, allowed: [String]? = nil, min: Double? = nil, max: Double? = nil) {
        problems.append(Failure.problem(path: path, code: code, message: message, allowed: allowed, min: min, max: max))
    }

    private static let stepMembers: [String: Set<String>] = [
        "key": ["type", "usage", "action"], "text": ["type", "text"], "wait": ["type", "ms"],
        "mouse": ["type", "button", "action", "count"], "scroll": ["type", "x", "y"], "action": ["type", "action"],
    ]

    /// One step the way a client sends it, checked strictly and written in its normal form. Out of range is refused, never clamped. `tolerate` lists members to let through
    /// that the step type does not define (the ones a step already holds when it is edited in place).
    static func normaliseStep(_ step: JSONValue, path: String, problems: inout Problems, tolerate: Set<String> = []) -> JSONValue? {
        guard case .object(let o) = step else { add(&problems, path, "wrong-type", "A step is an object such as {\"type\":\"wait\",\"ms\":100}."); return nil }
        guard let type = o["type"]?.asString else { add(&problems, "\(path).type", "missing-member", "A step needs a type.", allowed: stepTypes); return nil }
        guard let members = stepMembers[type] else { add(&problems, "\(path).type", "not-allowed", "\"\(type)\" is not a step type.", allowed: stepTypes); return nil }
        let before = problems.count
        for key in o.keys.sorted() where !members.contains(key) && !tolerate.contains(key) {
            add(&problems, "\(path).\(key)", "unknown-member", "A \(type) step has no \"\(key)\".")
        }
        var out: [String: JSONValue] = ["type": .string(type)]
        for key in tolerate where !members.contains(key) { if let v = o[key] { out[key] = v } }
        func word(_ key: String, allowed: [String], default dflt: String?) -> String? {
            guard let v = o[key] else { if dflt == nil { add(&problems, "\(path).\(key)", "missing-member", "A \(type) step needs \"\(key)\".", allowed: allowed) }; return dflt }
            guard let s = v.asString, allowed.contains(s) else { add(&problems, "\(path).\(key)", "not-allowed", "\"\(key)\" is one of \(allowed.joined(separator: ", ")).", allowed: allowed); return nil }
            return s
        }
        func number(_ key: String, _ lo: Int, _ hi: Int, default dflt: Int?) -> Int? {
            guard let v = o[key] else { if dflt == nil { add(&problems, "\(path).\(key)", "missing-member", "A \(type) step needs \"\(key)\".", min: Double(lo), max: Double(hi)) }; return dflt }
            guard let n = whole(v) else { add(&problems, "\(path).\(key)", "wrong-type", "\"\(key)\" is a whole number.", min: Double(lo), max: Double(hi)); return nil }
            guard (lo...hi).contains(n) else { add(&problems, "\(path).\(key)", "out-of-range", "\"\(key)\" is from \(lo) to \(hi).", min: Double(lo), max: Double(hi)); return nil }
            return n
        }
        switch type {
        case "key":
            if let u = number("usage", minUsage, maxUsage, default: nil) { out["usage"] = .num(u) }
            if let a = word("action", allowed: keyActions, default: "tap") { out["action"] = .string(a) }
        case "text":
            if let t = o["text"] {
                if let s = t.asString { if s.isEmpty { add(&problems, "\(path).text", "empty", "A text step needs some text to type.") } else { out["text"] = .string(s) } }
                else { add(&problems, "\(path).text", "wrong-type", "\"text\" is a string.") }
            } else { add(&problems, "\(path).text", "missing-member", "A text step needs \"text\".") }
        case "wait":
            if let ms = number("ms", minWaitMs, maxWaitMs, default: nil) { out["ms"] = .num(ms) }
        case "mouse":
            if let b = word("button", allowed: mouseButtons, default: nil) { out["button"] = .string(b) }
            let action = word("action", allowed: mouseActions, default: "click")
            if let action { out["action"] = .string(action) }
            if action == "click" { if let c = number("count", minClick, maxClick, default: 1) { out["count"] = .num(c) } }
            else if o["count"] != nil { add(&problems, "\(path).count", "not-allowed", "\"count\" is only for a click.") }
        case "scroll":
            let x = number("x", -maxScrollLines, maxScrollLines, default: 0), y = number("y", -maxScrollLines, maxScrollLines, default: 0)
            if let x, let y {
                if x == 0 && y == 0 { add(&problems, "\(path)", "empty", "A scroll step has to scroll somewhere: give x or y.") }
                out["x"] = .num(x); out["y"] = .num(y)
            }
        default: // action
            guard let spec = o["action"], case .object = spec else { add(&problems, "\(path).action", "missing-member", "An action step needs \"action\", an object such as {\"kind\":\"shortcut\",...}."); break }
            guard let kind = spec["kind"]?.asString else { add(&problems, "\(path).action.kind", "missing-member", "The action needs a kind.", allowed: actionKinds); break }
            guard actionKinds.contains(kind) else {
                add(&problems, "\(path).action.kind", "not-allowed", kind == "shell" || kind == "macro" ? "A macro may not run \(kind == "shell" ? "a shell command" : "another macro")." : "\"\(kind)\" is not an action a macro step can run.", allowed: actionKinds)
                break
            }
            out["action"] = spec
        }
        return problems.count == before ? .object(out) : nil
    }

    /// A whole list of steps. More than 500 is refused.
    static func normaliseSteps(_ list: [JSONValue], path: String, problems: inout Problems) -> [JSONValue]? {
        if list.count > maxSteps { add(&problems, path, "too-many", "A macro can have at most \(maxSteps) steps.", max: Double(maxSteps)); return nil }
        let before = problems.count
        var out: [JSONValue] = []
        for (i, s) in list.enumerated() { if let n = normaliseStep(s, path: "\(path)[\(i)]", problems: &problems) { out.append(n) } }
        return problems.count == before ? out : nil
    }

    /// Edits to the steps of one macro, in order: `add` (`step`, optional `at`), `remove` (`at`), `move` (`from`, `to`), `edit` (`at`, `set`).
    static func applyOps(_ ops: [JSONValue], to steps: [JSONValue], problems: inout Problems) -> [JSONValue]? {
        var list = steps
        let before = problems.count
        for (i, op) in ops.enumerated() {
            let path = "ops[\(i)]"
            guard case .object(let o) = op else { add(&problems, path, "wrong-type", "An edit is an object such as {\"op\":\"remove\",\"at\":2}."); continue }
            guard let kind = o["op"]?.asString, ["add", "remove", "move", "edit"].contains(kind) else {
                add(&problems, "\(path).op", "not-allowed", "\"op\" is one of add, remove, move, edit.", allowed: ["add", "remove", "move", "edit"]); continue
            }
            let allowed: Set<String> = kind == "add" ? ["op", "step", "at"] : kind == "remove" ? ["op", "at"] : kind == "move" ? ["op", "from", "to"] : ["op", "at", "set"]
            for key in o.keys.sorted() where !allowed.contains(key) { add(&problems, "\(path).\(key)", "unknown-member", "\(kind) has no \"\(key)\".") }
            func index(_ key: String, max hi: Int) -> Int? {
                guard let v = o[key] else { add(&problems, "\(path).\(key)", "missing-member", "\(kind) needs \"\(key)\" (a step number from 0).", min: 0, max: Double(Swift.max(hi, 0))); return nil }
                guard let n = whole(v) else { add(&problems, "\(path).\(key)", "wrong-type", "\"\(key)\" is a whole number.", min: 0, max: Double(Swift.max(hi, 0))); return nil }
                guard (0...hi).contains(n) else { add(&problems, "\(path).\(key)", "out-of-range", "There is no step \(n): the macro has \(list.count).", min: 0, max: Double(Swift.max(hi, 0))); return nil }
                return n
            }
            switch kind {
            case "add":
                var at = list.count
                if o["at"] != nil { guard let n = index("at", max: list.count) else { continue }; at = n }
                guard let step = o["step"] else { add(&problems, "\(path).step", "missing-member", "add needs \"step\"."); continue }
                if let n = normaliseStep(step, path: "\(path).step", problems: &problems) { list.insert(n, at: at) }
            case "remove":
                if let at = index("at", max: list.count - 1) { list.remove(at: at) }
            case "move":
                if let from = index("from", max: list.count - 1), let to = index("to", max: list.count - 1) { let s = list.remove(at: from); list.insert(s, at: to) }
            default:
                guard let at = index("at", max: list.count - 1) else { continue }
                guard case .object(let changes)? = o["set"] else { add(&problems, "\(path).set", "missing-member", "edit needs \"set\", the members to change."); continue }
                var merged = list[at].asObject ?? [:]
                if let t = changes["type"]?.asString, t != merged["type"]?.asString { add(&problems, "\(path).set.type", "not-allowed", "A step cannot change its type: remove it and add another."); continue }
                for (k, v) in changes { merged[k] = v }
                // Moving a mouse step off "click" drops its count (a click's count is not meant for down or up).
                if merged["type"]?.asString == "mouse", let a = merged["action"]?.asString, a != "click", changes["count"] == nil { merged["count"] = nil }
                let held = Set((list[at].asObject ?? [:]).keys)
                if let n = normaliseStep(.object(merged), path: "\(path).set", problems: &problems, tolerate: held) { list[at] = n }
            }
        }
        return problems.count == before ? list : nil
    }

    /// Check a macro definition the way create and update take it, and build the macro. `base` is the macro being changed (nil for a new one). `taken` are the other macros' names.
    static func build(body: [String: JSONValue], base: [String: JSONValue]?, taken: [String], id: String, defaultName: String, problems: inout Problems) -> [String: JSONValue]? {
        let before = problems.count
        var out: [String: JSONValue] = base ?? ["mode": "once", "gapMs": 0, "ifRunning": "ignore", "steps": []]
        out["id"] = .string(id)
        if let n = body["name"] {
            if let s = n.asString {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { add(&problems, "name", "empty", "A macro needs a name.") }
                else if trimmed.count > maxNameLength { add(&problems, "name", "too-long", "A name is at most \(maxNameLength) characters.", max: Double(maxNameLength)) }
                else if taken.contains(where: { fold($0) == fold(trimmed) }) { add(&problems, "name", "duplicate-name", "There is a macro called \"\(trimmed)\" already.") }
                else { out["name"] = .string(trimmed) }
            } else { add(&problems, "name", "wrong-type", "\"name\" is a string.") }
        } else if base == nil { out["name"] = .string(uniqueName(defaultName, taken: taken)) }
        if let v = body["mode"] {
            if let s = v.asString, modes.contains(s) { out["mode"] = .string(s) } else { add(&problems, "mode", "not-allowed", "\"mode\" is one of \(modes.joined(separator: ", ")).", allowed: modes) }
        }
        func number(_ key: String, _ lo: Int, _ hi: Int) {
            guard let v = body[key] else { return }
            guard let n = whole(v) else { add(&problems, key, "wrong-type", "\"\(key)\" is a whole number.", min: Double(lo), max: Double(hi)); return }
            guard (lo...hi).contains(n) else { add(&problems, key, "out-of-range", "\"\(key)\" is from \(lo) to \(hi).", min: Double(lo), max: Double(hi)); return }
            out[key] = .num(n)
        }
        number("repeatCount", minRepeat, maxRepeat)
        number("gapMs", 0, maxGapMs)
        if let v = body["ifRunning"] {
            if let s = v.asString, ifRunningValues.contains(s) { out["ifRunning"] = .string(s) } else { add(&problems, "ifRunning", "not-allowed", "\"ifRunning\" is one of \(ifRunningValues.joined(separator: ", ")).", allowed: ifRunningValues) }
        }
        if let steps = body["steps"] {
            if let list = steps.asArray { if let n = normaliseSteps(list, path: "steps", problems: &problems) { out["steps"] = .array(n) } }
            else { add(&problems, "steps", "wrong-type", "\"steps\" is a list of steps.") }
        }
        if out["mode"]?.asString == "repeatCount", whole(out["repeatCount"]) == nil { out["repeatCount"] = .num(defaultRepeat) }
        return problems.count == before ? out : nil
    }

    // MARK: Export

    /// The macro as an export item: the file format only, with sensitive fields set to null and named in the step's `_redacted` unless `includeSensitive`.
    public static func exportItem(_ raw: JSONValue, includeSensitive: Bool) -> JSONValue {
        var o = canonical(raw)
        guard !includeSensitive else { return .object(o) }
        o["steps"] = .array((o["steps"]?.asArray ?? []).map(redact))
        return .object(o)
    }

    static func redact(_ step: JSONValue) -> JSONValue {
        let fields = sensitiveFields(step)
        guard !fields.isEmpty, var o = step.asObject else { return step }
        for f in fields {
            if f == "text" { o["text"] = .null }
            else if f == "action.target", var spec = o["action"]?.asObject { spec["target"] = .null; o["action"] = .object(spec) }
        }
        o["_redacted"] = .array(fields.map { .string($0) })
        return .object(o)
    }

    /// The export file (`export-file.schema.json`).
    public static func exportFile(items: [JSONValue], includeSensitive: Bool, app: String, version: String, platform: String, exportedAt: String) -> JSONValue {
        let sensitive = includeSensitive && items.contains(where: containsSensitive)
        return ["format": "perch.export", "version": 1, "kind": "macros", "exportedAt": .string(exportedAt),
                "source": ["app": .string(app), "version": .string(version), "platform": .string(platform), "apiVersion": .string(AutomationAPI.version)],
                "redacted": .bool(!includeSensitive), "containsSensitive": .bool(sensitive),
                "items": .array(items.map { exportItem($0, includeSensitive: includeSensitive) })]
    }

    // MARK: Import

    public struct ImportOutcome {
        public var plan: [JSONValue]
        public var summary: JSONValue
        /// The whole list after the import, or nil when nothing is written.
        public var newList: [JSONValue]
        public var changes: [JSONValue]
        /// The macros an import would overwrite.
        public var replaced: [(id: String, name: String)]
        public var wouldChange: Bool
    }

    /// The paths of the fields in an imported item that were redacted when it was exported.
    static func redactedPaths(_ item: JSONValue, index: Int) -> [String] {
        var out: [String] = []
        for (j, step) in (item["steps"]?.asArray ?? []).enumerated() {
            for f in step["_redacted"]?.asArray?.compactMap(\.asString) ?? [] { out.append("file.items[\(index)].steps[\(j)].\(f)") }
        }
        return out
    }

    /// Plan an import (which is also what a dry run returns) and, with nothing refused, the list that results. Items are tolerant: unknown members are kept, a malformed one is
    /// reported as invalid and the others still import. A file that was exported redacted is refused unless `allowRedacted`.
    public static func planImport(file: JSONValue, onConflict: String, allowRedacted: Bool, existing: [JSONValue], newId: () -> String) -> Result<ImportOutcome, Failure> {
        var fileProblems: Problems = []
        guard case .object(let f) = file else { return .failure(.validation("The file is not a Perch export.", problems: [Failure.problem(path: "file", code: "wrong-type", message: "Send the export file as the \"file\" member.")])) }
        if f["format"]?.asString != "perch.export" { add(&fileProblems, "file.format", "not-allowed", "This is not a Perch export file (format perch.export).") }
        if let v = whole(f["version"]) { if v != 1 { add(&fileProblems, "file.version", "not-allowed", "This export file is version \(v); this Perch reads version 1.") } }
        else { add(&fileProblems, "file.version", "missing-member", "The export file has no version.") }
        if let k = f["kind"]?.asString { if k != "macros" { add(&fileProblems, "file.kind", "wrong-kind", "This file holds \(k), not macros.") } }
        else { add(&fileProblems, "file.kind", "missing-member", "The export file has no kind.") }
        guard let items = f["items"]?.asArray else { add(&fileProblems, "file.items", "missing-member", "The export file has no items."); return .failure(.validation("That is not a macro export file.", problems: fileProblems)) }
        if !fileProblems.isEmpty { return .failure(.validation("That is not a macro export file.", problems: fileProblems)) }

        if !allowRedacted {
            var refused: Problems = []
            for (i, item) in items.enumerated() { for p in redactedPaths(item, index: i) { add(&refused, p, "redacted", "This was removed when the file was exported.") } }
            if !refused.isEmpty {
                return .failure(Failure(.validationFailed, "The file was exported with the sensitive content removed.", details: ["problems": .array(refused)],
                                        hint: "Import with allowRedacted (--allow-redacted) to bring the rest in, with those fields empty."))
            }
        }

        var list = existing
        var plan: [JSONValue] = [], changes: [JSONValue] = []
        var replaced: [(id: String, name: String)] = []
        var counts = ["create": 0, "skip": 0, "replace": 0, "rename": 0, "invalid": 0]
        func indexOf(_ id: String) -> Int? { list.firstIndex { fold($0["id"]?.asString ?? "") == fold(id) } }
        func names() -> [String] { list.map { $0["name"]?.asString ?? "" } }

        for (i, item) in items.enumerated() {
            func invalid(_ message: String) {
                counts["invalid"]! += 1
                plan.append(["item": ["id": .opt(item["id"]?.asString), "name": .opt(item["name"]?.asString)], "action": "invalid", "repaired": [], "problems": [.string(message)]])
            }
            guard case .object(var o) = item else { invalid("This item is not a macro."); continue }
            guard let name = o["name"]?.asString?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { invalid("The macro has no name."); continue }
            guard o["steps"]?.asArray != nil else { invalid("The macro has no list of steps."); continue }
            var repaired: [String] = []
            o["name"] = .string(name)
            // The id: a lower-case UUID, kept when it is one; otherwise a new one.
            var id = (o["id"]?.asString ?? "").lowercased()
            if !isUuid(id) { id = newId(); repaired.append("a new id was made") }
            o["id"] = .string(id)
            // Numbers inside their limits.
            if let m = o["mode"]?.asString, !modes.contains(m) { o["mode"] = .string("once"); repaired.append("the mode was not understood, so it is once") }
            if o["mode"] != nil, o["mode"]?.asString == nil { o["mode"] = .string("once"); repaired.append("the mode was not understood, so it is once") }
            for (key, lo, hi) in [("repeatCount", minRepeat, maxRepeat), ("gapMs", 0, maxGapMs)] {
                if let v = o[key] {
                    if let n = whole(v) { if !(lo...hi).contains(n) { o[key] = .num(clamp(n, lo, hi)); repaired.append("\(key) was clamped to \(lo) to \(hi)") } }
                    else { o[key] = nil; repaired.append("\(key) was not a whole number and was left out") }
                }
            }
            if let s = o["ifRunning"]?.asString, !ifRunningValues.contains(s) { o["ifRunning"] = nil; repaired.append("ifRunning was not understood and was left out") }
            var steps = o["steps"]?.asArray ?? []
            if steps.count > maxSteps { steps = Array(steps.prefix(maxSteps)); repaired.append("the steps were cut to \(maxSteps)") }
            var fixed: [JSONValue] = []
            for (j, step) in steps.enumerated() {
                var s = step
                if case .object(var so) = step {
                    if so["type"]?.asString == "wait", let ms = whole(so["ms"]), !(minWaitMs...maxWaitMs).contains(ms) { so["ms"] = .num(clamp(ms, minWaitMs, maxWaitMs)); repaired.append("step \(j + 1): the wait was clamped to \(minWaitMs) to \(maxWaitMs) ms") }
                    if so["type"]?.asString == "mouse", let c = whole(so["count"]), !(minClick...maxClick).contains(c) { so["count"] = .num(clamp(c, minClick, maxClick)); repaired.append("step \(j + 1): the click count was clamped to \(minClick) to \(maxClick)") }
                    s = .object(so)
                }
                fixed.append(s)
            }
            o["steps"] = .array(fixed)

            let conflict = indexOf(id)
            var action = "create"
            var newName: String?
            var newIdValue: String?
            var target = o
            switch (conflict, onConflict) {
            case (nil, _): action = "create"
            case (_?, "replace"): action = "replace"
            case (_?, "rename"):
                action = "rename"
                newIdValue = newId(); target["id"] = .string(newIdValue!)
                let unique = uniqueName(name, taken: names())
                if unique != name { newName = unique; target["name"] = .string(unique) }
            default: action = "skip"
            }
            if action == "skip" {
                counts["skip"]! += 1
                plan.append(["item": ["id": .string(id), "name": .string(name)], "action": "skip", "repaired": .array(repaired.map { .string($0) }), "problems": .array(problems(.object(o)).map { .string($0) })])
                continue
            }
            // Redacted fields come in empty, and a replace never overwrites a field with one: it keeps what the macro held.
            var restored = false
            if allowRedacted {
                let old = conflict.map { list[$0]["steps"]?.asArray ?? [] } ?? []
                var rebuilt: [JSONValue] = []
                for (j, step) in (target["steps"]?.asArray ?? []).enumerated() {
                    guard var so = step.asObject, let fields = so["_redacted"]?.asArray?.compactMap(\.asString), !fields.isEmpty else { rebuilt.append(step); continue }
                    so["_redacted"] = nil
                    for field in fields {
                        let kept: JSONValue? = (action == "replace" && j < old.count && old[j]["type"]?.asString == so["type"]?.asString) ? (field == "text" ? old[j]["text"] : old[j]["action"]?["target"]) : nil
                        if field == "text" { so["text"] = kept ?? .string("") }
                        else if field == "action.target", var spec = so["action"]?.asObject { spec["target"] = kept; if kept == nil { spec["target"] = nil }; so["action"] = .object(spec) }
                        if kept != nil { restored = true }
                    }
                    rebuilt.append(.object(so))
                }
                target["steps"] = .array(rebuilt)
                if (items[i]["steps"]?.asArray ?? []).contains(where: { !($0["_redacted"]?.asArray ?? []).isEmpty }) {
                    repaired.append(restored ? "redacted fields kept what the macro held" : "redacted fields were left empty")
                }
            }
            target["_redacted"] = nil
            let clean = JSONValue.object(canonicalWithExtras(target))
            var entry: [String: JSONValue] = ["item": ["id": .string(id), "name": .string(name)], "action": .string(action), "repaired": .array(repaired.map { .string($0) }), "problems": .array(problems(clean).map { .string($0) })]
            if let newName { entry["newName"] = .string(newName) }
            if let newIdValue { entry["newId"] = .string(newIdValue) }
            plan.append(.object(entry))
            counts[action]! += 1
            switch action {
            case "replace":
                let at = conflict!
                replaced.append((id: list[at]["id"]?.asString ?? id, name: list[at]["name"]?.asString ?? ""))
                list[at] = clean
                changes.append(["action": "update", "id": .string(id), "name": .string(name)])
            default:
                list.append(clean)
                changes.append(["action": "import", "id": clean["id"] ?? .null, "name": clean["name"] ?? .null])
            }
        }
        let summary: JSONValue = ["create": .num(counts["create"]!), "skip": .num(counts["skip"]!), "replace": .num(counts["replace"]!), "rename": .num(counts["rename"]!), "invalid": .num(counts["invalid"]!)]
        return .success(ImportOutcome(plan: plan, summary: summary, newList: list, changes: changes, replaced: replaced, wouldChange: counts["create"]! + counts["replace"]! + counts["rename"]! > 0))
    }

    /// `canonical`, but a macro that was stored with a repeat count it does not use keeps it (a round trip must not lose it).
    static func canonicalWithExtras(_ o: [String: JSONValue]) -> [String: JSONValue] {
        var c = canonical(.object(o))
        if c["repeatCount"] == nil, let n = whole(o["repeatCount"]) { c["repeatCount"] = .num(clamp(n, minRepeat, maxRepeat)) }
        return c
    }
}
