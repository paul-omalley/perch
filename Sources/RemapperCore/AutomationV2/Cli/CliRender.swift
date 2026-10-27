import Foundation

/// Turning replies into the text a person (or a script) sees (docs/cli-api-v2.md section 12.2 and 12.5).
public enum CliRender {
    public static func pretty(_ v: JSONValue) -> String { v.prettyText }

    /// Pad with spaces up to `n` characters (never cut a longer text, which `String.padding(toLength:)` does).
    static func padded(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }

    /// `a.b.c` into nested objects.
    static func lookup(_ v: JSONValue, _ path: String) -> JSONValue? {
        var cur: JSONValue? = v
        for part in path.split(separator: ".") { cur = cur?[String(part)] }
        return cur
    }

    public static func scalar(_ v: JSONValue?) -> String {
        guard let v else { return "" }
        switch v {
        case .string(let s): return s
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .null: return ""
        default: return v.jsonText
        }
    }

    /// An aligned table with a header; the last column is not padded.
    public static func table(_ rows: [JSONValue], columns: [CliColumn]) -> String {
        guard !rows.isEmpty else { return "" }
        var cells: [[String]] = [columns.map(\.header)]
        for r in rows { cells.append(columns.map { scalar(lookup(r, $0.path)) }) }
        var widths: [Int] = []
        for (i, c) in columns.enumerated() { widths.append(c.width ?? (cells.map { $0[i].count }.max() ?? 0)) }
        var out = ""
        for row in cells {
            var line = ""
            for (i, cell) in row.enumerated() {
                if i == row.count - 1 { line += cell } else { line += cell.padding(toLength: max(widths[i], cell.count), withPad: " ", startingAt: 0) + " " }
            }
            out += line + "\n"
        }
        return out
    }

    /// `key: value` lines for a record. Nested values are shown as compact JSON.
    public static func record(_ v: JSONValue) -> String {
        guard let o = v.asObject else { return scalar(v) + "\n" }
        let w = (o.keys.map(\.count).max() ?? 0)
        return o.keys.sorted().map { "\($0):".padding(toLength: w + 2, withPad: " ", startingAt: 0) + scalar(o[$0]) }.joined(separator: "\n") + "\n"
    }

    /// The legacy `commands` line: id padded to 22, [guarded] marker, summary.
    public static func legacyCommands(_ items: [JSONValue]) -> String {
        items.map { c in
            let id = padded(c["id"]?.asString ?? "", 22)
            let tier = c["tier"]?.asString ?? c["safety"]?.asString ?? ""
            return "\(id) \(tier == "guarded" ? "[guarded] " : "")\(c["summary"]?.asString ?? "")"
        }.joined(separator: "\n") + "\n"
    }

    /// The v1 `commands` reply (a bare array) from the v2 items.
    public static func v1Commands(_ items: [JSONValue]) -> JSONValue {
        .array(items.map { c in
            ["id": c["id"] ?? .null, "title": c["title"] ?? .null, "safety": c["tier"] ?? .null,
             "args": .array((c["args"]?.asArray ?? []).compactMap { $0["name"] }), "summary": c["summary"] ?? .null]
        })
    }

    /// The v1 state shape: the v2 state without what v2 added.
    public static func v1State(_ data: JSONValue) -> JSONValue {
        guard var o = data.asObject else { return data }
        for k in ["apiVersion", "revision", "workspace", "macros", "breakTimer", "jobs"] { o[k] = nil }
        return .object(o)
    }

    /// `perch capabilities` as text: what exists on this Perch, and why anything does not.
    public static func capabilities(_ d: JSONValue) -> String {
        var out = "Perch \(scalar(d["build"]?["version"])) on \(scalar(d["build"]?["platform"])), api \(scalar(d["apiVersion"]))\n"
        func list(_ title: String, _ o: [String: JSONValue]?) {
            guard let o, !o.isEmpty else { return }
            out += "\n\(title):\n"
            let w = (o.keys.map(\.count).max() ?? 0) + 2
            for k in o.keys.sorted() {
                let v = o[k] ?? .null
                if let available = v["available"]?.asBool {
                    var line = "  " + k.padding(toLength: w, withPad: " ", startingAt: 0) + (available ? "available" : "not available")
                    if let mode = v["mode"]?.asString { line += " (\(mode))" }
                    if let reason = v["reason"]?.asString { line += ": \(reason)" }
                    out += line + "\n"
                } else { out += "  " + k.padding(toLength: w, withPad: " ", startingAt: 0) + scalar(v) + "\n" }
            }
        }
        list("Areas", d["areas"]?.asObject)
        list("Features", d["features"]?.asObject)
        list("Permissions", d["permissions"]?.asObject)
        list("Limits", d["limits"]?.asObject)
        return out
    }

    // MARK: Doctor

    /// `perch doctor` as text (the Windows tool prints the same): one line per check, a `fix:` line under a warning or failure, and a summary.
    public static func doctor(checks: [JSONValue], summary: JSONValue) -> String {
        func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }
        var out = "Perch doctor\n\n"
        for c in checks {
            let status = c["status"]?.asString ?? ""
            out += "\(pad(status, 4))  \(pad(c["id"]?.asString ?? "", 22))  \(c["title"]?.asString ?? "")"
            if let m = c["message"]?.asString { out += ": \(m)" }
            out += "\n"
            if let r = c["remediation"], status == "warn" || status == "fail" {
                out += "      fix: \(r["hint"]?.asString ?? "")"
                if let command = r["command"]?.asString { out += "  (run: \(command))" }
                out += "\n"
            }
        }
        out += "\n\(scalar(summary["pass"])) passed, \(scalar(summary["warn"])) warnings, \(scalar(summary["fail"])) failed, \(scalar(summary["skip"])) skipped\n"
        return out
    }

    // MARK: Errors

    public static func errorLines(_ f: Failure) -> [String] {
        var lines = ["perch: \(f.message)"]
        if let hint = f.hint { lines.append("hint: \(hint)") }
        if f.code == .ambiguous, let c = f.details?["candidates"]?.asArray {
            for item in c { lines.append("  \(item["id"]?.asString ?? "")  \(item["name"]?.asString ?? "")") }
        }
        if f.code == .needsConfirmation, let effects = f.details?["effects"]?.asArray {
            for e in effects { lines.append("  - \(e.asString ?? "")") }
            if let undo = f.details?["undo"]?.asString { lines.append("  Undo: \(undo)") }
        }
        if f.code == .validationFailed, let problems = f.details?["problems"]?.asArray, problems.count > 1 || f.message.isEmpty {
            for p in problems { lines.append("  \(p["path"]?.asString ?? ""): \(p["message"]?.asString ?? "")") }
        }
        if f.code == .invalidArgument, let s = f.details?["suggestion"]?.asString, !f.message.contains(s) { lines.append("hint: did you mean \"\(s)\"?") }
        return lines
    }

    // MARK: Jobs

    public static func jobHeadline(_ job: JSONValue) -> String {
        let id = job["jobId"]?.asString ?? "", kind = job["kind"]?.asString ?? ""
        if let name = job["target"]?["name"]?.asString { return "\(id) (\(kind): \(name))" }
        return "\(id) (\(kind))"
    }

    /// A job as text (the Windows tool prints the same): the state, what it is, progress while it runs, an error, the counts and one line per item.
    public static func jobResult(_ job: JSONValue) -> String {
        let state = job["state"]?.asString ?? ""
        var out = "Job \(job["jobId"]?.asString ?? ""): \(state)"
        if job["result"]?["status"]?.asString == "partial" { out += " (partial)" }
        out += "\n"
        let running = state == "accepted" || state == "running"
        if let kind = job["kind"]?.asString { out += "  \(kind)" + (job["target"]?["name"]?.asString.map { " \($0)" } ?? "") + "\n" }
        if running, let p = job["progress"] { out += "  step \(scalar(p["step"])) of \(scalar(p["of"]))" + (p["label"]?.asString.map { ": \($0)" } ?? "") + "\n" }
        if running, job["cancelRequested"]?.asBool == true { out += "  cancel requested\n" }
        if let e = job["error"], e.asObject != nil { out += "  error: \(scalar(e["message"])) (\(scalar(e["code"])))\n" }
        if let counts = job["result"]?["counts"]?.asObject, !counts.isEmpty { out += "  " + counts.keys.sorted().map { "\($0) \(scalar(counts[$0]))" }.joined(separator: ", ") + "\n" }
        if let items = job["result"]?["items"]?.asArray, !items.isEmpty {
            func name(_ i: JSONValue) -> String { i["item"]?["name"]?.asString ?? i["item"]?["id"]?.asString ?? "" }
            let nameW = items.map { name($0).count }.max() ?? 0
            for i in items {
                var line = "  \(name(i).padding(toLength: nameW, withPad: " ", startingAt: 0))  \(i["outcome"]?.asString ?? "")"
                if let note = i["note"]?.asString { line += ": \(note)" }
                out += line + "\n"
            }
        }
        return out
    }

    // MARK: Events

    public static func eventLine(_ e: JSONValue) -> String? {
        let type = e["type"]?.asString ?? "", data = e["data"] ?? .null
        var time = e["time"]?.asString ?? ""
        if let t = time.firstIndex(of: "T") { time = String(time[time.index(after: t)...]) }
        for sep in ["+", "-", "Z"] { if let r = time.firstIndex(of: Character(sep)) { time = String(time[..<r]); break } }
        let body: String
        switch type {
        case "stream.hello": return nil
        case "stream.lost": return "events lost (\(scalar(data["reason"]))); read the state again."
        case "feature.changed": body = "\(scalar(data["feature"])) \(data["on"]?.asBool == true ? "on" : "off")" + (data["detail"]?.asString.map { " (\($0))" } ?? "")
        case "job.updated":
            let j = data["job"] ?? .null
            var s = "\(scalar(j["jobId"])) \(scalar(j["kind"])) \(scalar(j["state"]))"
            if let p = j["progress"], let step = p["step"]?.asInt, let of = p["of"]?.asInt { s += " \(step)/\(of)"; if let l = p["label"]?.asString { s += " \(l)" } }
            body = s
        case "device.connected", "device.disconnected":
            body = "\(type == "device.connected" ? "connected" : "disconnected"): \(scalar(data["device"]?["name"])) (\(scalar(data["device"]?["id"])))"
        case "binding.changed": body = "\(scalar(data["action"])): \(scalar(data["id"]))"
        case "device.changed": body = "\(scalar(data["action"])): \(scalar(data["device"]?["name"])) (\(scalar(data["device"]?["id"])))"
        case "display.changed": body = "\(scalar(data["count"])) displays"
        case "workspace.changed", "macro.changed": body = "\(scalar(data["action"])): \(data["name"]?.asString ?? scalar(data["id"]))"
        case "setting.changed": body = "keys: \((data["keys"]?.asArray ?? []).map { scalar($0) }.joined(separator: ", ")) (\(scalar(data["source"])))"
        case "home.changed": body = "\((data["ids"]?.asArray ?? []).count) quick actions (\(scalar(data["source"])))"
        case "sync.changed": body = scalar(data["state"]) + (data["detail"]?.asString.map { " (\($0))" } ?? "")
        case "backup.created": body = "\(scalar(data["name"])) (\(scalar(data["size"])) bytes)"
        default: body = data.jsonText
        }
        return "\(time) \(padded(type, 18)) \(body)"
    }
}
