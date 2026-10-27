import Foundation

// The commands that need more than a route and an option map: ping, version, doctor, events, completion.

extension CliRunner {
    // MARK: ping and version

    func pingCommand(_ inv: CliInvocation) -> Int32 {
        let (maybeConn, code) = connect(needPing: false)
        guard let conn = maybeConn else { return code }
        guard let reply = try? env.send(CliCall(method: "GET", path: "/ping", authenticated: false, timeout: timeoutValue()), to: conn.discovery), reply.status == 200 else {
            return failExit("Perch did not answer.", 3)
        }
        let raw = String(decoding: reply.body, as: UTF8.self)
        if globals.json || globals.envelope { out(reply.json?.prettyText ?? raw) } else { out("Perch is running (\(raw))") }
        return 0
    }

    func versionCommand(_ g: CliGlobals) -> Int32 {
        globals = g
        var app: JSONValue?
        var result = discover()
        if case .found = result {} else { result = .missing(path: "") }
        if case .found(let d) = result, let reply = try? env.send(CliCall(method: "GET", path: "/ping", authenticated: false, timeout: min(timeoutValue(), 3)), to: d), reply.status == 200 { app = reply.json }
        if globals.json || globals.envelope {
            var o: [String: JSONValue] = ["tool": ["version": .string(env.toolVersion), "apiVersion": .string(AutomationAPI.version)]]
            if let app { o["app"] = ["version": app["version"] ?? .null, "platform": app["platform"] ?? .null, "apiVersion": app["apiVersion"] ?? .null] }
            out(JSONValue.object(o).prettyText)
        } else if let app {
            out("perch \(env.toolVersion) (api \(AutomationAPI.version)), Perch \(app["version"]?.asString ?? "?") on \(app["platform"]?.asString ?? "?")")
        } else {
            out("perch \(env.toolVersion) (api \(AutomationAPI.version)), Perch is not running")
        }
        return 0
    }

    // MARK: doctor

    func doctorCommand(_ inv: CliInvocation) -> Int32 {
        let strict = inv.options["strict"]?.asBool ?? false
        var checks: [JSONValue] = []
        func add(_ id: String, _ status: String, _ title: String, _ message: String? = nil, hint: String? = nil, command: String? = nil) {
            var o: [String: JSONValue] = ["id": .string(id), "status": .string(status), "title": .string(title), "origin": "cli"]
            if let message { o["message"] = .string(message) }
            if hint != nil || command != nil { var r: [String: JSONValue] = [:]; if let hint { r["hint"] = .string(hint) }; if let command { r["command"] = .string(command) }; o["remediation"] = .object(r) }
            checks.append(.object(o))
        }
        func finish(connected: Bool) -> Int32 {
            let count = { (s: String) in checks.filter { $0["status"]?.asString == s }.count }
            let healthy = count("fail") == 0
            let summary: JSONValue = ["pass": .num(count("pass")), "warn": .num(count("warn")), "fail": .num(count("fail")), "skip": .num(count("skip"))]
            if globals.json || globals.envelope {
                out(JSONValue.object(["healthy": .bool(healthy), "summary": summary, "checks": .array(checks)]).prettyText)
            } else {
                out("Perch doctor\n")
                for c in checks {
                    let status = (c["status"]?.asString ?? "").padding(toLength: 4, withPad: " ", startingAt: 0)
                    let id = (c["id"]?.asString ?? "").padding(toLength: 22, withPad: " ", startingAt: 0)
                    out("  \(status)  \(id) \(c["title"]?.asString ?? "")" + (c["message"]?.asString.map { ": \($0)" } ?? ""))
                    if let r = c["remediation"], let hint = r["hint"]?.asString { out("                              fix: \(hint)" + (r["command"]?.asString.map { "  (\($0))" } ?? "")) }
                }
                out("\n\(count("pass")) passed, \(count("warn")) warnings, \(count("fail")) failed, \(count("skip")) skipped")
            }
            if !connected { return 3 }
            if !healthy || (strict && count("warn") > 0) { return 1 }
            return 0
        }

        // Client checks (these work with Perch not running).
        let found = discover()
        switch found {
        case .found(let d): add("connect.discovery", "pass", "Automation file", d.path)
        case .missing(let p): add("connect.discovery", "fail", "Automation file", "No automation.json at \(p).", hint: "Start Perch, and check Settings, Automation, Allow automation."); add("version.tool", "pass", "perch tool", "perch \(env.toolVersion)"); return finish(connected: false)
        case .stale(let d): add("connect.discovery", "pass", "Automation file", d.path); add("connect.process", "fail", "Perch process", "automation.json is left over from a Perch that is no longer running (pid \(d.pid)).", hint: "Start Perch. The file is replaced when it starts."); add("version.tool", "pass", "perch tool", "perch \(env.toolVersion)"); return finish(connected: false)
        case .unreadable(let p): add("connect.discovery", "fail", "Automation file", "\(p) could not be read.", hint: "Check its permissions."); return finish(connected: false)
        }
        add("connect.process", "pass", "Perch process", "running")
        let (maybeConn, _) = connectQuietly()
        guard var conn = maybeConn else {
            add("connect.ping", "fail", "Ping", "Perch did not answer on the port in automation.json.", hint: "Quit and start Perch again.")
            add("version.tool", "pass", "perch tool", "perch \(env.toolVersion)")
            return finish(connected: false)
        }
        add("connect.ping", "pass", "Ping", "Perch \(conn.appVersion ?? "") on \(conn.platform ?? "")")
        if let major = conn.apiMajor {
            add("version.api", major == AutomationAPI.major ? "pass" : "fail", "API version", major == AutomationAPI.major ? "api \(AutomationAPI.version)" : "The tool speaks api \(AutomationAPI.version); this Perch speaks \(major).x.", hint: major == AutomationAPI.major ? nil : "Update the perch tool.")
        } else {
            add("version.api", "fail", "API version", "This Perch is older than the perch tool (no API v2).", hint: "Update Perch.")
        }
        add("version.tool", "pass", "perch tool", "perch \(env.toolVersion)")
        guard conn.v2 else { return finish(connected: true) }
        let (reply, _) = callQuietly(&conn, CliCall(method: "GET", path: "/v2/doctor", timeout: timeoutValue()))
        guard let reply else {
            add("connect.token", "fail", "Token", "Perch did not answer the authenticated request.")
            return finish(connected: true)
        }
        if reply.status == 401 { add("connect.token", "fail", "Token", "Perch refused the token in automation.json.", hint: "Use Make a new token in Settings, Automation, or restart Perch."); return finish(connected: true) }
        add("connect.token", "pass", "Token", "accepted")
        if reply.status == 200, let list = reply.json?["data"]?["checks"]?.asArray { checks += list }
        else if let f = Failure.from(json: reply.json?["error"]) { add("server.doctor", "fail", "Perch's own checks", f.message) }
        return finish(connected: true)
    }

    /// Like `connect` and `call` but silent: doctor reports instead of printing errors.
    func connectQuietly() -> (CliConnection?, Int32) {
        guard case .found(let d) = discover() else { return (nil, 3) }
        guard let reply = try? env.send(CliCall(method: "GET", path: "/ping", authenticated: false, timeout: timeoutValue()), to: d), reply.status == 200, let json = reply.json else { return (nil, 3) }
        var conn = CliConnection(discovery: d, apiMajor: nil, appVersion: json["version"]?.asString, platform: json["platform"]?.asString)
        if let api = json["apiVersion"]?.asString, let major = Int(api.split(separator: ".").first ?? "") { conn.apiMajor = major }
        return (conn, 0)
    }

    func callQuietly(_ conn: inout CliConnection, _ c: CliCall) -> (CliReply?, Int32) {
        var request = c
        request.headers["Authorization"] = "Bearer \(conn.discovery.token)"
        request.headers["X-Perch-Client"] = "cli"
        guard var reply = try? env.send(request, to: conn.discovery) else { return (nil, 3) }
        if reply.status == 401, case .found(let d) = discover(), d.token != conn.discovery.token {
            conn.discovery = d; request.headers["Authorization"] = "Bearer \(d.token)"
            if let again = try? env.send(request, to: d) { reply = again }
        }
        return (reply, 0)
    }

    // MARK: events

    func eventsCommand(_ inv: CliInvocation) -> Int32 {
        var (maybeConn, code) = connect()
        guard var conn = maybeConn else { return code }
        guard conn.v2 else { return failExit("This Perch is older than the perch tool.", 7, hint: "Update Perch.") }
        let wanted = inv.options["count"]?.asInt
        let deadline = globals.timeout.map { env.now().addingTimeInterval($0) }
        var lastId = inv.options["since"]?.asInt
        var printed = 0
        var attempts = 0
        var finished = false
        while !finished {
            var query = "heartbeat=\(deadline != nil ? 5 : 15)"
            if let f = inv.options["filter"]?.asString { query += "&types=\(percent(f))" }
            if let since = lastId { query += "&since=\(since)" }
            var call = CliCall(method: "GET", path: "/v2/events?\(query)", timeout: 15)
            call.headers["Authorization"] = "Bearer \(conn.discovery.token)"; call.headers["X-Perch-Client"] = "cli"
            var event = "", data = ""
            var gotAnything = false
            var status: Int?
            do {
                try env.stream(call, to: conn.discovery, until: deadline) { line in
                    gotAnything = true
                    if status == nil, line.hasPrefix("{") { status = 0 }
                    if line.hasPrefix("id:") { if let n = Int(line.dropFirst(3).trimmingCharacters(in: .whitespaces)) { lastId = n } }
                    else if line.hasPrefix("event:") { event = line.dropFirst(6).trimmingCharacters(in: .whitespaces) }
                    else if line.hasPrefix("data:") { data += line.dropFirst(5).trimmingCharacters(in: .whitespaces) }
                    else if line.isEmpty, !data.isEmpty {
                        defer { event = ""; data = "" }
                        guard let e = JSONValue.parse(data) else { return true }
                        if e["error"] != nil, e["ok"]?.asBool == false {          // an error envelope instead of a stream
                            if let f = Failure.from(json: e["error"]) { CliRender.errorLines(f).forEach { err($0) }; code = f.code.exitCode; finished = true; return false }
                        }
                        attempts = 0
                        if globals.json || globals.envelope { out(e.jsonText) }
                        else if let text = CliRender.eventLine(e) { out(text) }
                        else if e["type"]?.asString == "stream.hello" { }
                        if e["type"]?.asString != "stream.hello" && e["type"]?.asString != "stream.lost" { printed += 1 }
                        if let wanted, printed >= wanted { finished = true; return false }
                    }
                    if let deadline, env.now() >= deadline { finished = true; return false }
                    return true
                }
            } catch {
                if let deadline, env.now() >= deadline { return 0 }
            }
            if finished { return code == 0 && wanted != nil ? 0 : code }
            if let deadline, env.now() >= deadline { return 0 }
            _ = gotAnything
            // The connection ended: reconnect from the last id, up to five times, then say Perch has gone.
            attempts += 1
            if attempts > 5 { return failExit("Perch stopped sending events (it may have quit).", 3) }
            env.sleep(0.5)
            if case .found(let d) = discover() { var d2 = d; if let p = globals.port { d2.port = p }; conn.discovery = d2 }
        }
        return code
    }

    // MARK: completion

    func completionCommand(_ inv: CliInvocation) -> Int32 {
        guard let shell = inv.positionals["shell"] else { return failExit("completion needs a shell: bash, zsh or fish.", 2) }
        out(CliCompletion.script(shell: shell, table: table))
        return 0
    }
}

/// Shell completion scripts made from the command table: commands, subcommands and options.
public enum CliCompletion {
    public static func script(shell: String, table: CliTable) -> String {
        let top = table.topLevel.map { $0.path[0] }
        let globalFlags = CliGlobals.specs.map { "--\($0.name)" }
        func children(_ path: [String]) -> [String] { table.children(of: path).map { $0.path.last! } }
        func optionsFor(_ c: CliCommand) -> [String] { (c.options ?? []).map { "--\($0.name)" } }
        switch shell {
        case "bash":
            var out = "# perch completion for bash. Load with: source <(perch completion bash)\n_perch() {\n  local cur=\"${COMP_WORDS[COMP_CWORD]}\" w1=\"${COMP_WORDS[1]}\" w2=\"${COMP_WORDS[2]}\"\n"
            out += "  if [ \"$COMP_CWORD\" -eq 1 ]; then COMPREPLY=($(compgen -W \"\(top.joined(separator: " ")) \(globalFlags.joined(separator: " "))\" -- \"$cur\")); return; fi\n"
            out += "  case \"$w1\" in\n"
            for t in top {
                let kids = children([t])
                var words = (kids + globalFlags)
                if let c = table.command(at: [t]) { words += optionsFor(c) }
                if kids.isEmpty { out += "    \(t)) COMPREPLY=($(compgen -W \"\(words.joined(separator: " "))\" -- \"$cur\")) ;;\n"; continue }
                out += "    \(t)) if [ \"$COMP_CWORD\" -eq 2 ]; then COMPREPLY=($(compgen -W \"\(kids.joined(separator: " ")) \(globalFlags.joined(separator: " "))\" -- \"$cur\"))\n      else case \"$w2\" in\n"
                for k in kids {
                    var w = globalFlags
                    if let c = table.command(at: [t, k]) { w += optionsFor(c) + (c.positionals ?? []).flatMap { $0.enum ?? [] } }
                    out += "        \(k)) COMPREPLY=($(compgen -W \"\(w.joined(separator: " "))\" -- \"$cur\")) ;;\n"
                }
                out += "      esac; fi ;;\n"
            }
            out += "  esac\n}\ncomplete -F _perch perch\n"
            return out
        case "zsh":
            var out = "#compdef perch\n# perch completion for zsh. Load with: source <(perch completion zsh)\n_perch() {\n  local -a cmds\n  if (( CURRENT == 2 )); then\n    cmds=(\n"
            for c in table.topLevel { out += "      '\(c.path[0]):\(c.summary.replacingOccurrences(of: "'", with: ""))'\n" }
            out += "    )\n    _describe 'command' cmds\n    return\n  fi\n  case $words[2] in\n"
            for t in top {
                let kids = table.children(of: [t])
                if kids.isEmpty {
                    let w = (table.command(at: [t]).map(optionsFor) ?? []) + globalFlags
                    out += "    \(t)) _values 'option' \(w.map { "'\($0)'" }.joined(separator: " ")) ;;\n"
                } else {
                    out += "    \(t))\n      if (( CURRENT == 3 )); then\n        cmds=(\n"
                    for k in kids { out += "          '\(k.path.last!):\(k.summary.replacingOccurrences(of: "'", with: ""))'\n" }
                    out += "        )\n        _describe 'command' cmds\n      else\n        _values 'option' \((globalFlags + kids.flatMap(optionsFor)).map { "'\($0)'" }.joined(separator: " "))\n      fi ;;\n"
                }
            }
            out += "  esac\n}\ncompdef _perch perch\n"
            return out
        default:
            var out = "# perch completion for fish. Load with: perch completion fish | source\ncomplete -c perch -f\n"
            for c in table.topLevel { out += "complete -c perch -n '__fish_use_subcommand' -a '\(c.path[0])' -d '\(c.summary.replacingOccurrences(of: "'", with: ""))'\n" }
            for t in top {
                for k in table.children(of: [t]) {
                    out += "complete -c perch -n '__fish_seen_subcommand_from \(t); and not __fish_seen_subcommand_from \(table.children(of: [t]).map { $0.path.last! }.joined(separator: " "))' -a '\(k.path.last!)' -d '\(k.summary.replacingOccurrences(of: "'", with: ""))'\n"
                    for o in k.options ?? [] { out += "complete -c perch -n '__fish_seen_subcommand_from \(t); and __fish_seen_subcommand_from \(k.path.last!)' -l \(o.name) -d '\((o.description ?? "").replacingOccurrences(of: "'", with: ""))'\n" }
                }
                if let c = table.command(at: [t]), table.children(of: [t]).isEmpty { for o in c.options ?? [] { out += "complete -c perch -n '__fish_seen_subcommand_from \(t)' -l \(o.name) -d '\((o.description ?? "").replacingOccurrences(of: "'", with: ""))'\n" } }
            }
            for g in CliGlobals.specs { out += "complete -c perch -l \(g.name) -d '\(g.summary.replacingOccurrences(of: "'", with: ""))'\n" }
            return out
        }
    }
}
