import Foundation

/// An open connection to a running Perch.
struct CliConnection {
    var discovery: CliDiscovery
    var apiMajor: Int?            // nil: an old Perch with no /v2
    var appVersion: String?
    var platform: String?
    var apiVersion: String?
    var v2: Bool { (apiMajor ?? 0) >= 2 }
}

/// The CLI: parse, ask Perch, print, and choose the exit code. Pure apart from the environment it is given, so it is tested with a script
/// instead of a server (docs/conformance/cli).
public final class CliRunner {
    public let env: CliEnvironment
    public let table: CliTable
    public var stdout: (String) -> Void = { _ in }
    public var stderr: (String) -> Void = { _ in }
    var globals = CliGlobals()

    public init(env: CliEnvironment, table: CliTable = .standard) { self.env = env; self.table = table }

    func out(_ text: String) { stdout(text.hasSuffix("\n") ? text : text + "\n") }
    func err(_ text: String) { stderr(text.hasSuffix("\n") ? text : text + "\n") }

    // MARK: Entry

    public func run(_ argv: [String]) -> Int32 {
        switch CliParser.parse(argv, table: table, environment: env.variables) {
        case .help(let path): return showHelp(path)
        case .version: return versionCommand(CliGlobals())
        case .usage(let e): return usage(e)
        case .legacy(let inv, let g, _): globals = g; return runLegacyFallback(inv)
        case .run(let inv):
            globals = inv.globals
            inv.warnings.forEach { err($0) }
            return dispatch(inv)
        }
    }

    func usage(_ e: CliUsageError) -> Int32 {
        err("perch: \(e.message)")
        if let path = e.usagePath {
            if path.isEmpty { err("Run \"perch --help\" for the commands.") }
            else if let c = table.command(at: path) { err("usage: \(CliHelp.usage(c, table: table))"); err("Run \"perch \(c.name) --help\" for details.") }
        }
        return 2
    }

    func showHelp(_ path: [String]) -> Int32 {
        if path.isEmpty { out(CliHelp.top(table)); return 0 }
        if let c = table.command(at: path) { out(CliHelp.command(c, table: table)); return 0 }
        return 2
    }

    func dispatch(_ inv: CliInvocation) -> Int32 {
        let path = inv.command.path.joined(separator: " ")
        switch path {
        case "help": return helpCommand(inv)
        case "version": return versionCommand(inv.globals)
        case "schema": out(table.schemaJSON().prettyText); return 0
        case "completion": return completionCommand(inv)
        case "mcp": return mcpCommand(inv)
        case "ping": return pingCommand(inv)
        case "doctor": return doctorCommand(inv)
        case "events": return eventsCommand(inv)
        case "job wait": return jobWaitCommand(inv)
        default: return execute(inv)
        }
    }

    /// Serve MCP until the input ends. Perch is looked for on each call, so the server can start before Perch does.
    func mcpCommand(_ inv: CliInvocation) -> Int32 {
        let deny = (inv.options["deny"]?.asString ?? "").split(separator: ",").map(String.init)
        let server = McpServer(table: table, version: env.toolVersion, deny: deny, readOnly: inv.options["read-only"]?.asBool == true) { method, path, body in
            self.mcpCall(method, path, body)
        }
        if globals.dryRun { err("perch: mcp has no --dry-run; use --read-only."); return 2 }
        if !server.unknownDenials.isEmpty { err("perch: --deny names no tool or command: \(server.unknownDenials.joined(separator: ", ")) (separate entries with commas)."); return 2 }
        while let line = env.readLine() {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if let reply = server.handle(line) { stdout(String(decoding: reply.serialized(), as: UTF8.self) + "\n") }
        }
        return 0
    }

    private func mcpCall(_ method: String, _ path: String, _ body: JSONValue?) -> McpReply {
        func no(_ code: String, _ message: String) -> McpReply { McpReply(ok: false, body: .object(["code": .string(code), "message": .string(message)])) }
        var result = discover()
        if case .found = result {} else if globals.launch {
            env.launchPerch()
            for _ in 0..<40 { result = discover(); if case .found = result { break }; env.sleep(0.25) }
        }
        guard case .found(let d) = result else { return no("not-running", "Perch is not running, or automation is switched off in its Settings.") }
        var headers = ["Authorization": "Bearer \(d.token)", "X-Perch-Client": "cli"]
        if body != nil { headers["Content-Type"] = "application/json; charset=utf-8" }
        let reply: CliReply
        do { reply = try env.send(CliCall(method: method, path: path, headers: headers, body: body?.serialized(), timeout: timeoutValue(default: 120)), to: d) }
        catch CliTransportError.timedOut { return no("timeout", "Perch did not answer in time; the change may still be happening.") }
        catch { return no("not-running", "Perch did not answer.") }
        guard let envelope = reply.json?.asObject else { return no("internal", "Perch sent a reply this tool cannot read (status \(reply.status)).") }
        let ok = envelope["ok"]?.asBool == true
        return McpReply(ok: ok, body: envelope[ok ? "data" : "error"])
    }

    func helpCommand(_ inv: CliInvocation) -> Int32 {
        let words = (inv.positionals["topic"] ?? "").split(separator: " ").map(String.init)
        if words.isEmpty { out(CliHelp.top(table)); return 0 }
        if words.count == 1, let text = CliHelp.topic(words[0]) { out(text); return 0 }
        if let (c, length) = table.longestMatch(words), length == words.count { out(CliHelp.command(c, table: table)); return 0 }
        err("perch: no help for \"\(words.joined(separator: " "))\".")
        err("Topics: \(CliHelp.topicNames.joined(separator: ", ")). Or a command, for example: perch help job wait")
        return 2
    }

    // MARK: Connecting

    func timeoutValue(default d: TimeInterval = 15) -> TimeInterval { globals.timeout ?? d }

    func failExit(_ message: String, _ code: Int32, hint: String? = nil) -> Int32 {
        if globals.json || globals.envelope {
            let f = Failure(ApiErrorCode.forExit(code) ?? .internal, message, hint: hint)
            out(globals.envelope ? Envelope.failure(f, meta: EnvelopeMeta(platform: "-", requestId: "-")).prettyText : f.json.prettyText)
        } else { err("perch: \(message)"); if let hint { err("hint: \(hint)") } }
        return code
    }

    func discover() -> CliDiscoveryResult {
        var hostFile = globals.hostFile
        if hostFile == nil, let v = env.variables["PERCH_HOST_FILE"], !v.isEmpty { hostFile = v }
        var result = env.discover(hostFile: hostFile)
        if case .found(var d) = result, let port = globals.port { d.port = port; result = .found(d) }
        return result
    }

    /// Find Perch (starting it with --launch), read /ping, and decide which API to speak.
    func connect(needPing: Bool = true) -> (CliConnection?, Int32) {
        var result = discover()
        if case .found = result {} else if globals.launch {
            env.launchPerch()
            for _ in 0..<40 { result = discover(); if case .found = result { break }; env.sleep(0.25) }
        }
        guard case .found(let d) = result else {
            if case .stale(let s) = result { return (nil, failExit("Perch is not running: \(s.path) is left over from a Perch that has quit.", 3, hint: "Start Perch (or use --launch); it replaces the file.")) }
            return (nil, failExit(globals.launch ? "Perch is not running and could not be started." : "Perch is not running (or automation is switched off in Settings).", 3,
                                  hint: "Start Perch (or use --launch), and check Settings, Automation, Allow automation."))
        }
        var conn = CliConnection(discovery: d, apiMajor: nil, appVersion: nil, platform: nil)
        if needPing {
            guard let reply = try? env.send(CliCall(method: "GET", path: "/ping", authenticated: false, timeout: timeoutValue()), to: d), reply.status == 200, let json = reply.json else {
                return (nil, failExit("Perch did not answer on port \(d.port)." + (globals.launch ? " It could not be started." : ""), 3, hint: "Is it still starting? Try again, or run perch doctor."))
            }
            conn.appVersion = json["version"]?.asString; conn.platform = json["platform"]?.asString
            if let api = json["apiVersion"]?.asString, let major = Int(api.split(separator: ".").first ?? "") { conn.apiMajor = major }
            if let major = conn.apiMajor, major > AutomationAPI.major { return (nil, failExit("This Perch speaks a newer API (\(json["apiVersion"]?.asString ?? "")) than this tool.", 7, hint: "Update the perch tool.")) }
        }
        return (conn, 0)
    }

    /// One authenticated call. A 401 re-reads automation.json once (the token may have been replaced) before giving up with exit 4.
    func call(_ conn: inout CliConnection, _ c: CliCall) -> (CliReply?, Int32) {
        var attempt = 0
        while true {
            var request = c
            request.headers["Authorization"] = "Bearer \(conn.discovery.token)"
            request.headers["X-Perch-Client"] = "cli"
            do {
                let reply = try env.send(request, to: conn.discovery)
                if reply.status == 401 {
                    attempt += 1
                    if attempt == 1, case .found(var d) = discover(), d.token != conn.discovery.token { if let port = globals.port { d.port = port }; conn.discovery = d; continue }
                    return (nil, failExit("Not authorised: Perch refused the token.", 4, hint: "Run perch doctor."))
                }
                return (reply, 0)
            } catch CliTransportError.timedOut {
                return (nil, failExit("Perch did not answer in time.", 9))
            } catch {
                return (nil, failExit("Perch did not answer.", 3))
            }
        }
    }

    // MARK: Building a request from the table

    struct Plan { var method: String; var path: String; var body: JSONValue?; var rpc: Bool }

    func fileValue(_ spec: String) -> JSONValue? {
        let data = spec == "-" ? env.readStdin() : env.readFile(spec)
        return data.flatMap { JSONValue.parse($0) }
    }

    func plan(_ inv: CliInvocation, confirm: Bool = false) -> (Plan?, Int32) {
        let c = inv.command
        guard let req = c.request else { return (nil, failExit("\(c.name) cannot be run on its own.", 2)) }
        var route = req.route
        func source(_ name: String) -> JSONValue? {
            if let o = inv.options[name] { return o }
            return inv.positionals[name].map { .string($0) }
        }
        // {name} in the route.
        while let open = route.firstIndex(of: "{"), let close = route[open...].firstIndex(of: "}") {
            let name = String(route[route.index(after: open)..<close])
            let raw = inv.positionals[name] ?? CliRender.scalar(inv.options[name])
            let encoded = raw.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? raw
            route.replaceSubrange(open...close, with: encoded)
        }
        var query: [(String, String)] = []
        for (param, option) in (req.query ?? [:]).sorted(by: { $0.key < $1.key }) { if let v = inv.options[option] { query.append((param, CliRender.scalar(v))) } }
        if inv.options["filter"] != nil, c.path == ["events"] { /* handled by the events command */ }
        if globals.dryRun && (c.dryRun ?? false) { query.append(("dryRun", "true")) }
        if globals.fuzzy { query.append(("fuzzy", "true")) }
        if globals.exact { query.append(("exact", "true")) }
        if globals.includeSensitive { query.append(("includeSensitive", "true")) }
        var body: JSONValue?
        if let rpc = req.rpc {
            var args: [String: JSONValue] = [:]
            for (arg, from) in (req.body ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard var v = source(from) else { continue }
                if arg == "value", let s = v.asString { v = Automation.coerce(s) }
                args[arg] = v
            }
            body = ["command": .string(rpc.command), "args": .object(args)]
        } else if let fileOption = req.bodyFromFile, let spec = inv.options[fileOption]?.asString {
            guard let v = fileValue(spec) else { return (nil, failExit("Could not read JSON from \(spec).", 2)) }
            body = v
        } else if let mapping = req.body, !mapping.isEmpty {
            var o: [String: JSONValue] = [:]
            for (member, from) in mapping.sorted(by: { $0.key < $1.key }) {
                if from.hasPrefix("@") { if let spec = inv.options[String(from.dropFirst())]?.asString, let v = fileValue(spec) { o[member] = v } }
                else if let v = source(from) { o[member] = v }
            }
            body = .object(o)
        }
        let writes = req.method != "GET"
        if confirm || (c.isDestructive && globals.yes) {
            if writes && req.method != "DELETE" {
                var o = body?.asObject ?? [:]; o["confirm"] = true; body = .object(o)
            } else { query.append(("confirm", "true")) }
        }
        var path = route
        if !query.isEmpty { path += "?" + query.map { "\($0.0)=\(percent($0.1))" }.joined(separator: "&") }
        return (Plan(method: req.method, path: path, body: body, rpc: req.rpc != nil), 0)
    }

    func percent(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~,*")) ?? s }

    func httpCall(_ p: Plan, timeout: TimeInterval? = nil) -> CliCall {
        var headers: [String: String] = [:]
        var data: Data?
        if let b = p.body { data = b.serialized(); headers["Content-Type"] = "application/json; charset=utf-8" }
        return CliCall(method: p.method, path: p.path, headers: headers, body: data, timeout: timeout ?? timeoutValue())
    }

    // MARK: Running a table command

    func execute(_ inv: CliInvocation, confirm: Bool = false) -> Int32 {
        let c = inv.command
        var (maybeConn, code) = connect()
        guard var conn = maybeConn else { return code }
        if !conn.v2 {
            // An old Perch: only the legacy forms exist.
            guard c.isLegacy else { return failExit("This Perch is older than the perch tool.", 7, hint: "Update Perch.") }
            return runOnV1(inv, &conn)
        }
        let (maybePlan, planCode) = plan(inv, confirm: confirm)
        guard let p = maybePlan else { return planCode }
        let (reply, callCode) = call(&conn, httpCall(p))
        guard let reply else { return callCode }
        return handle(reply, inv: inv, conn: &conn)
    }

    func handle(_ reply: CliReply, inv: CliInvocation, conn: inout CliConnection) -> Int32 {
        let c = inv.command
        guard let json = reply.json else { return failExit("Perch sent a reply this tool cannot read (status \(reply.status)).", 1) }
        let legacyShape = c.isLegacy && !globals.envelope && !globals.wait && !globals.dryRun
        if json["ok"]?.asBool != true {
            guard let f = Failure.from(json: json["error"]) else { return failExit("Perch refused that (status \(reply.status)).", 1) }
            if f.code == .needsConfirmation && !globals.yes && !globals.json && !globals.envelope {
                if env.stdinIsTTY && env.stderrIsTTY {
                    CliRender.errorLines(f).filter { $0.hasPrefix("  ") }.forEach { err($0) }
                    stderr("\(f.message) Continue? [y/N] ")
                    if let answer = env.readLine()?.lowercased(), answer == "y" || answer == "yes" { return execute(inv, confirm: true) }
                    return 13
                }
                CliRender.errorLines(f).forEach { err($0) }
                err("Run again with --yes to do it.")
                return 13
            }
            if globals.envelope { out(json.prettyText) }
            else if legacyShape && globals.json { out(JSONValue.object(["ok": false, "error": .string(f.message), "code": .string(f.code.rawValue)]).prettyText) }
            else if globals.json { out(f.json.prettyText) }
            else { CliRender.errorLines(f).forEach { err($0) } }
            return f.code.exitCode
        }
        let data = json["data"] ?? [:]
        if globals.envelope { out(json.prettyText) ; return jobExit(data) ?? 0 }
        for w in json["meta"]?["warnings"]?.asArray ?? [] { err("perch: warning: \(w.asString ?? "")") }

        // A job: say so, and follow it with --wait.
        if data["jobId"] != nil, data["state"] != nil {
            return jobOutcome(data, inv: inv, conn: &conn)
        }
        if legacyShape && globals.json {
            var body: [String: JSONValue] = ["ok": true, "message": data["message"] ?? .null]
            if let v = data["value"] { body["value"] = v }
            if let s = data["state"] { body["state"] = s }
            if c.path == ["state"] { out(CliRender.v1State(data).prettyText) }
            else if c.path == ["commands"] { out(CliRender.v1Commands(data["items"]?.asArray ?? []).prettyText) }
            else if c.output?.kind == "raw" { out(data.prettyText) }
            else { out(JSONValue.object(body).prettyText) }
            return 0
        }
        // --out <file> (an export): the data as pretty JSON into the file, the way --json would print it.
        if let path = inv.options["out"]?.asString {
            guard env.writeFile(path, Data((data.prettyText + "\n").utf8)) else { return failExit("Could not write \(path).", 1) }
            if !globals.quiet { out("Wrote \(path)") }
            return 0
        }
        if globals.json { out(data.prettyText); return 0 }
        render(data, command: c)
        return 0
    }

    func render(_ data: JSONValue, command c: CliCommand) {
        let kind = c.output?.kind ?? "message"
        if globals.quiet, kind == "message" { return }
        if c.path == ["capabilities"] { out(CliRender.capabilities(data)); return }
        if c.path == ["log", "tail"] { for line in data["lines"]?.asArray ?? [] { out(CliRender.scalar(line)) }; return }
        switch kind {
        case "message": out(data["message"]?.asString ?? "ok")
        case "value": out(CliRender.scalar(data["value"]))
        case "raw": out(data.prettyText)
        case "record": out(CliRender.record(data))
        case "job": out(data["jobId"] != nil ? CliRender.jobResult(data) : CliRender.record(data))     // a dry run answers with a plan, not a job
        case "table":
            let rows = CliRender.lookup(data, c.output?.itemsPath ?? "items")?.asArray ?? []
            if globals.quiet { for r in rows { out(CliRender.scalar(CliRender.lookup(r, c.output?.quietPath ?? "id"))) }; return }
            if c.path == ["commands"] { stdout(CliRender.legacyCommands(rows)); return }
            if rows.isEmpty { out("(none)") } else { stdout(CliRender.table(rows, columns: c.output?.columns ?? [])) }
        default: out(data.prettyText)
        }
    }

    // MARK: Jobs

    func jobExit(_ job: JSONValue) -> Int32? {
        guard let state = job["state"]?.asString else { return nil }
        switch state {
        case "succeeded": return job["result"]?["status"]?.asString == "ok" || job["result"]?["status"] == nil ? 0 : 1
        case "cancelled": return 11
        case "failed": return Failure.from(json: job["error"])?.code.exitCode ?? 1
        default: return nil
        }
    }

    func jobOutcome(_ job: JSONValue, inv: CliInvocation, conn: inout CliConnection) -> Int32 {
        let finished = ["succeeded", "failed", "cancelled"].contains(job["state"]?.asString ?? "")
        if !globals.wait || finished || inv.command.path == ["job", "show"] || inv.command.path == ["job", "cancel"] || inv.command.path == ["job", "list"] {
            if globals.json { out(job.prettyText); return jobExit(job) ?? 0 }
            if finished || inv.command.path.first == "job" { out(CliRender.jobResult(job)); return jobExit(job) ?? 0 }
            if !globals.quiet { out("Accepted job \(CliRender.jobHeadline(job))") } else { out(job["jobId"]?.asString ?? "") }
            return 0
        }
        if !globals.quiet && !globals.json { out("Accepted job \(CliRender.jobHeadline(job))") }
        return follow(job, &conn)
    }

    /// Follow a job with the long-poll route until it finishes or the wait runs out.
    func follow(_ first: JSONValue, _ conn: inout CliConnection) -> Int32 {
        guard let id = first["jobId"]?.asString else { return 1 }
        let deadline = env.now().addingTimeInterval(timeoutValue(default: 60))
        var job = first
        var lastLabel = ""
        while true {
            let remaining = deadline.timeIntervalSince(env.now())
            if remaining <= 0 {
                err("perch: timed out waiting; job \(id) is still running.")
                err("hint: perch job wait \(id)")
                if globals.json { out(job.prettyText) }
                return 9
            }
            let slice = Int(max(1, min(remaining, 25)))
            let seq = job["updateSeq"]?.asInt ?? 0
            let c = CliCall(method: "GET", path: "/v2/jobs/\(id)/wait?timeout=\(slice)&since=\(seq)", timeout: Double(slice) + 10)
            let (reply, code) = call(&conn, c)
            guard let reply else { return code }
            guard let json = reply.json, json["ok"]?.asBool == true, let data = json["data"] else {
                if let f = Failure.from(json: reply.json?["error"]) { CliRender.errorLines(f).forEach { err($0) }; return f.code.exitCode }
                return failExit("Perch sent a reply this tool cannot read.", 1)
            }
            job = data
            if let p = job["progress"], let step = p["step"]?.asInt, let of = p["of"]?.asInt, env.stderrIsTTY, !globals.quiet {
                let label = "\(step)/\(of) \(p["label"]?.asString ?? "")"
                if label != lastLabel { err("  \(label)"); lastLabel = label }
            }
            if ["succeeded", "failed", "cancelled"].contains(job["state"]?.asString ?? "") {
                if globals.json || globals.envelope { out(job.prettyText) } else { out(CliRender.jobResult(job)) }
                return jobExit(job) ?? 0
            }
        }
    }

    func jobWaitCommand(_ inv: CliInvocation) -> Int32 {
        guard let id = inv.positionals["id"] else { return 2 }
        var (maybeConn, code) = connect()
        guard var conn = maybeConn else { return code }
        guard conn.v2 else { return failExit("This Perch is older than the perch tool.", 7, hint: "Update Perch.") }
        let (reply, c) = call(&conn, CliCall(method: "GET", path: "/v2/jobs/\(percent(id))"))
        guard let reply else { return c }
        guard let json = reply.json, json["ok"]?.asBool == true, let data = json["data"] else {
            if let f = Failure.from(json: reply.json?["error"]) { CliRender.errorLines(f).forEach { err($0) }; return f.code.exitCode }
            return 1
        }
        let finished = ["succeeded", "failed", "cancelled"].contains(data["state"]?.asString ?? "")
        if finished { if globals.json { out(data.prettyText) } else { out(CliRender.jobResult(data)) }; return jobExit(data) ?? 0 }
        return follow(data, &conn)
    }

    // MARK: Old Perch (API v1 only)

    func runOnV1(_ inv: CliInvocation, _ conn: inout CliConnection) -> Int32 {
        let c = inv.command
        switch c.path {
        case ["state"]:
            let (r, code) = call(&conn, CliCall(method: "GET", path: "/v1/state", timeout: timeoutValue())); guard let r else { return code }
            out(r.json?.prettyText ?? ""); return 0
        case ["commands"]:
            let (r, code) = call(&conn, CliCall(method: "GET", path: "/v1/commands", timeout: timeoutValue())); guard let r else { return code }
            if globals.json { out(r.json?.prettyText ?? "") } else { stdout(CliRender.legacyCommands(r.json?.asArray ?? [])) }
            return 0
        default: break
        }
        let (maybePlan, planCode) = plan(inv)
        guard let p = maybePlan, p.rpc else { return planCode == 0 ? failExit("This Perch is older than the perch tool.", 7, hint: "Update Perch.") : planCode }
        let (r, code) = call(&conn, httpCall(Plan(method: p.method, path: "/v1/command", body: p.body, rpc: true)))
        guard let r else { return code }
        let json = r.json ?? [:]
        if json["ok"]?.asBool == true {
            if globals.json { out(json.prettyText) } else { render(["message": json["message"] ?? .null, "value": json["value"] ?? .null], command: c) }
            return 0
        }
        let text = json["error"]?.asString ?? "Perch refused that (status \(r.status))."
        let exitCode: Int32 = r.status == 400 ? 2 : 1
        if globals.json { out(JSONValue.object(["ok": false, "error": .string(text)]).prettyText) } else { err("perch: \(text)") }
        return exitCode
    }

    /// `perch keep-awake --minutes 30 on` and other spellings the table does not take: run as the old tool did.
    func runLegacyFallback(_ inv: AutomationInvocation) -> Int32 {
        guard let c = table.commands.first(where: { $0.request?.rpc?.command == inv.command }) else { return 2 }
        var options: [String: JSONValue] = [:], positionals: [String: String] = [:]
        for (k, v) in inv.args {
            if (c.options ?? []).contains(where: { $0.name == k }) { options[k] = v }
            else if let p = (c.positionals ?? []).first(where: { $0.name == k || (inv.command == "macro.run" && k == "id") }) { positionals[p.name] = Automation.fromArgumentText(v) }
        }
        return execute(CliInvocation(command: c, positionals: positionals, options: options, globals: globals, warnings: [], rest: []))
    }
}

extension Automation {
    static func fromArgumentText(_ v: JSONValue) -> String {
        switch v { case .string(let s): return s; case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n); case .bool(let b): return b ? "true" : "false"; default: return "" }
    }
}
