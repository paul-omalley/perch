import Foundation

/// The `diagnostics` module: owns the server-side doctor checks and the log route (docs/cli-api-v2.md sections 11.1 and 9.1).
public enum DiagnosticsModule {
    public static func descriptor() -> ModuleDescriptor {
        ModuleDescriptor(id: "diagnostics", routes: [Route("GET", "/v2/log", handler: DiagnosticsLog.tail)],
                         doctorChecks: DiagnosticsChecks.all() + DiagnosticsMoreChecks.all(), cliFragments: ["diagnostics.json"])
    }
}

/// `GET /v2/log`: the last lines of the app's own log, with secrets taken out (`SecretFilter`).
enum DiagnosticsLog {
    static let maxLines = 1000
    /// How far back the host is asked to read (the filter and the tail work on this much).
    static let window = 5000

    static func tail(_ ctx: RouteContext) -> HandlerResult {
        var lines = 100
        if let l = ctx.query["lines"] {
            guard let n = Int(l), (1...maxLines).contains(n) else { return .failure(.invalid("lines is a whole number from 1 to \(maxLines).", reason: "out-of-range", member: "lines")) }
            lines = n
        }
        let grep = ctx.query["grep"]?.trimmingCharacters(in: .whitespaces) ?? ""
        guard let facts = ctx.host as? DiagnosticsFacts else {
            return .failure(Failure.unsupported(feature: "log", platform: ctx.host.platform, reason: "This build cannot read its own log."))
        }
        guard let raw = facts.logLines(max: window) else {
            return .failure(Failure(.notFound, "There is no log yet.", details: ["kind": "log", "ref": .string(facts.logPath() ?? "")], hint: "Perch writes its log as it runs."))
        }
        var redactions = 0
        var kept: [String] = []
        for line in raw {
            let r = SecretFilter.redact(line, known: [ctx.host.token])
            if !grep.isEmpty, r.text.range(of: grep, options: .caseInsensitive) == nil { continue }
            redactions += r.redactions
            kept.append(r.text)
        }
        let total = kept.count
        let tail = Array(kept.suffix(lines))
        var o: [String: JSONValue] = ["lines": .array(tail.map { .string($0) }), "total": .num(total), "redactions": .num(redactions)]
        if let p = facts.logPath() { o["path"] = .string(p) }
        return .ok(.object(o))
    }
}
