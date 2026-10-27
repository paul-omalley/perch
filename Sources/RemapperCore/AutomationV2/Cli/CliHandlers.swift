import Foundation

// The commands that need more than a route and an option map: ping, version, doctor, events, completion.

extension CliRunner {
    // MARK: ping and version

    func pingCommand(_ inv: CliInvocation) -> Int32 {
        let (maybeConn, code) = connect(needPing: false)
        guard let conn = maybeConn else { return code }
        guard let reply = try? env.send(CliCall(method: "GET", path: "/ping", authenticated: false, timeout: timeoutValue()), to: conn.discovery), reply.status == 200 else {
            return failExit("Perch did not answer on port \(conn.discovery.port)." + (globals.launch ? " It could not be started." : ""), 3, hint: "Is it still starting? Try again, or run perch doctor.")
        }
        let raw = String(decoding: reply.body, as: UTF8.self)
        if globals.json || globals.envelope { out(reply.json?.prettyText ?? raw) } else { out("Perch is running (\(reply.json?.jsonText ?? raw))") }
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

    /// `perch doctor`: the client checks (they work with Perch not running), then Perch's own. The same six client checks are always listed, `skip` when an earlier one
    /// failed, so the output has one shape (docs/cli-api-v2.md section 11.1). The Windows tool prints the same text.
    func doctorCommand(_ inv: CliInvocation) -> Int32 {
        let strict = inv.options["strict"]?.asBool ?? false
        let wanted = (inv.options["check"]?.asString ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // --fix: the one safe, reversible fix. An automation.json whose Perch has gone is removed (Perch writes it again when it starts), with the token file beside it.
        var fixed: [String] = []
        if inv.options["fix"]?.asBool == true, case .stale(let d) = discover() {
            let token = ((d.path as NSString).deletingLastPathComponent as NSString).appendingPathComponent("automation.token")
            if env.removeFile(d.path) { fixed.append("Removed \(d.path), left over from a Perch that has quit.") }
            if env.removeFile(token) { fixed.append("Removed \(token).") }
        }
        var checks: [JSONValue] = []
        func add(_ id: String, _ status: String, _ title: String, _ message: String? = nil, hint: String? = nil, openPane: String? = nil) {
            var o: [String: JSONValue] = ["id": .string(id), "status": .string(status), "title": .string(title), "origin": "cli"]
            if let message { o["message"] = .string(message) }
            if hint != nil || openPane != nil {
                var r: [String: JSONValue] = [:]
                if let hint { r["hint"] = .string(hint) }
                if let openPane { r["openPane"] = .string(openPane) }
                o["remediation"] = .object(r)
            }
            checks.append(.object(o))
        }
        func finish(connected: Bool) -> Int32 {
            if !wanted.isEmpty {
                let matching = checks.filter { c in let id = c["id"]?.asString ?? ""; return wanted.contains { id == $0 || id.hasPrefix($0 + ".") } }
                if let unknown = wanted.first(where: { w in !checks.contains { c in let id = c["id"]?.asString ?? ""; return id == w || id.hasPrefix(w + ".") } }) {
                    let ids = checks.compactMap { $0["id"]?.asString }.joined(separator: ", ")
                    return failExit("There is no check called \"\(unknown)\".", 2, hint: "The checks are: \(ids)." + (connected ? "" : " Perch's own checks are listed only when Perch is running."))
                }
                checks = matching
            }
            let count = { (s: String) in checks.filter { $0["status"]?.asString == s }.count }
            let healthy = count("fail") == 0
            let summary: JSONValue = ["pass": .num(count("pass")), "warn": .num(count("warn")), "fail": .num(count("fail")), "skip": .num(count("skip"))]
            if globals.json || globals.envelope {
                var report: [String: JSONValue] = ["healthy": .bool(healthy), "summary": summary, "checks": .array(checks)]
                if !fixed.isEmpty { report["fixed"] = .array(fixed.map { .string($0) }) }
                out(JSONValue.object(report).prettyText)
            } else {
                for f in fixed { out("Fixed: \(f)") }
                out(CliRender.doctor(checks: checks, summary: summary))
            }
            if !connected && (wanted.isEmpty || checks.contains { $0["origin"]?.asString != "cli" }) { return 3 }
            if !healthy || (strict && count("warn") > 0) { return 1 }
            return 0
        }
        func toolCheck() { add("version.tool", "pass", "The perch tool", "perch \(env.toolVersion), API \(AutomationAPI.version).") }
        let startHint = "Start Perch (or use --launch). Is Allow automation on in Settings, Automation?"

        // Client checks.
        let found = discover()
        var discovery: CliDiscovery?
        var alive = false
        switch found {
        case .found(let d): discovery = d; alive = true
        case .stale(let d): discovery = d
        case .missing(let p), .unreadable(let p):
            add("connect.discovery", "fail", "Finding Perch", "There is no readable automation.json at \(p).", hint: startHint, openPane: "perch:Automation")
        }
        if let d = discovery {
            add("connect.discovery", "pass", "Finding Perch", "Read \(d.path) (port \(globals.port ?? d.port)).")
            if d.pid > 0 && !alive { add("connect.process", "fail", "Perch process", "\(d.path) is left over from a Perch that has quit.", hint: "Start Perch; it replaces the file.") }
            else { add("connect.process", "pass", "Perch process", d.pid > 0 ? "Process \(d.pid) is running." : "Running.") }
        } else { add("connect.process", "skip", "Perch process") }

        var conn: CliConnection?
        if discovery != nil && alive {
            let d = { () -> CliDiscovery in var x = discovery!; if let p = globals.port { x.port = p }; return x }()
            if let reply = try? env.send(CliCall(method: "GET", path: "/ping", authenticated: false, timeout: timeoutValue()), to: d) {
                if reply.status == 200, let json = reply.json {
                    var c = CliConnection(discovery: d, apiMajor: nil, appVersion: json["version"]?.asString, platform: json["platform"]?.asString)
                    if let api = json["apiVersion"]?.asString, let major = Int(api.split(separator: ".").first ?? "") { c.apiMajor = major }
                    c.apiVersion = json["apiVersion"]?.asString
                    conn = c
                } else { add("connect.ping", "fail", "Perch answers", "Nothing at port \(d.port) answered like Perch.") }
            } else { add("connect.ping", "fail", "Perch answers", "Nothing answered at port \(d.port).") }
        } else { add("connect.ping", "skip", "Perch answers") }

        guard var c = conn else {
            if !checks.contains(where: { $0["id"]?.asString == "connect.ping" }) { add("connect.ping", "skip", "Perch answers") }
            add("version.api", "skip", "API version"); add("connect.token", "skip", "Token"); toolCheck()
            return finish(connected: false)
        }
        add("connect.ping", "pass", "Perch answers", "Perch \(c.appVersion ?? "") on \(c.platform ?? "") at port \(c.discovery.port).")
        if let major = c.apiMajor {
            if major != AutomationAPI.major { add("version.api", "fail", "API version", "The tool speaks API \(AutomationAPI.version) but Perch speaks \(c.apiVersion ?? "\(major).x").", hint: major > AutomationAPI.major ? "Update the perch tool." : "Update Perch.") }
            else if c.apiVersion != AutomationAPI.version { add("version.api", "pass", "API version", "The tool speaks \(AutomationAPI.version); Perch speaks \(c.apiVersion ?? "") (the same major, so it works).") }
            else { add("version.api", "pass", "API version", "Tool and Perch both speak API \(AutomationAPI.version).") }
        } else {
            add("version.api", "fail", "API version", "This Perch is older than the perch tool and speaks only the first API; only the old commands work.", hint: "Update Perch.")
        }
        guard c.v2 else { add("connect.token", "skip", "Token"); toolCheck(); return finish(connected: true) }
        var serverChecks: [JSONValue] = []
        let (reply, _) = callQuietly(&c, CliCall(method: "GET", path: "/v2/doctor", timeout: timeoutValue()))
        if let reply, reply.status == 200, let list = reply.json?["data"]?["checks"]?.asArray {
            add("connect.token", "pass", "Token", "The token in automation.json is accepted.")
            serverChecks = list
        } else if let reply, reply.status == 401 {
            add("connect.token", "fail", "Token", "Perch refused the token.", hint: "Try again in a moment (Perch may have restarted). If it keeps happening, make a new token in Settings, Automation.", openPane: "perch:Automation")
        } else {
            add("connect.token", "pass", "Token", "The token in automation.json is accepted.")
            add("doctor.server", "warn", "Perch's own checks", "Perch could not run its checks (HTTP \(reply?.status ?? 0)).")
        }
        toolCheck()
        checks += serverChecks
        return finish(connected: true)
    }

    /// Like `call` but silent: doctor reports instead of printing errors.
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
                        if e["type"]?.asString == "stream.hello" { }
                        else if globals.json || globals.envelope { out(e.jsonText) }
                        else if let text = CliRender.eventLine(e) { out(text) }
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
        guard let shell = inv.positionals["shell"] else { return failExit("completion needs a shell: bash, zsh, fish or powershell.", 2) }
        out(CliCompletion.script(shell: shell, table: table))
        return 0
    }
}

/// Shell completion scripts made from the command table: commands, subcommands, options, enum values and refs (from `perch <noun> list --quiet`).
/// The same text as the Windows tool prints (`Completion.cs`), so `docs/conformance/golden/completion/` is compared on both.
public enum CliCompletion {
    public static let shells = ["bash", "zsh", "fish", "powershell"]

    static let globalOptions = ["--json", "--envelope", "--quiet", "--timeout", "--yes", "--wait", "--dry-run", "--include-sensitive", "--port", "--host-file", "--launch", "--fuzzy", "--exact", "--lenient", "--no-color", "--help", "--version"]

    public static func script(shell: String, table: CliTable) -> String {
        switch shell {
        case "bash": return bash(table)
        case "zsh": return zsh(table)
        case "fish": return fish(table)
        default: return powerShell(table)
        }
    }

    private static func words(_ w: [String]) -> String { w.joined(separator: " ") }

    private static func children(_ t: CliTable, _ path: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for c in t.children(of: path) { let n = c.path.last!; if seen.insert(n).inserted { out.append(n) } }
        return out
    }

    private static func optionNames(_ c: CliCommand) -> [String] { c.shownOptions.flatMap { o in ([o.name] + (o.legacyNames ?? [])).map { "--" + $0 } } }

    /// The options a command completes: its own, then --dry-run and --wait when it takes them.
    private static func optionWords(_ c: CliCommand) -> [String] {
        optionNames(c) + ((c.dryRun ?? false) ? ["--dry-run"] : []) + ((c.async ?? false) ? ["--wait"] : [])
    }

    private static func esc(_ s: String) -> String { s.replacingOccurrences(of: "'", with: "\\'") }

    // MARK: bash and zsh

    private static func zsh(_ t: CliTable) -> String {
        var out = "#compdef perch\n# perch completion for zsh (generated by: perch completion zsh)\n"
        out += functions(t)
        out += #"""
_perch() {
  local path="" w i cur="$words[CURRENT]" prev="$words[CURRENT-1]" enum kids
  local -a choices
  for ((i=2; i<CURRENT; i++)); do
    w="$words[i]"
    case "$w" in -*) continue ;; esac
    path="${path:+$path }$w"
  done
  enum="$(_perch_enum "$path $prev")"
  if [[ -n "$enum" ]]; then choices=(${=enum})
  elif [[ "$cur" == -* ]]; then choices=(${=$(_perch_opts "$path")} \#(words(globalOptions)))
  else
    kids="$(_perch_next "$path")"
    if [[ -z "$kids" ]]; then kids="$(_perch_enum "$path") $(_perch_ref "$path")"; fi
    choices=(${=kids})
  fi
  compadd -- $choices
}
compdef _perch perch

"""#
        return out
    }

    private static func bash(_ t: CliTable) -> String {
        var out = "# perch completion for bash (generated by: perch completion bash)\n"
        out += functions(t)
        out += #"""
_perch() {
  local cur prev path="" w i
  cur="${COMP_WORDS[COMP_CWORD]}"; prev="${COMP_WORDS[COMP_CWORD-1]}"
  for ((i=1; i<COMP_CWORD; i++)); do
    w="${COMP_WORDS[i]}"
    case "$w" in -*) continue ;; esac
    path="${path:+$path }$w"
  done
  local enum
  enum="$(_perch_enum "$path $prev")"
  if [ -n "$enum" ]; then COMPREPLY=( $(compgen -W "$enum" -- "$cur") ); return; fi
  if [[ "$cur" == -* ]]; then
    COMPREPLY=( $(compgen -W "$(_perch_opts "$path") \#(words(globalOptions))" -- "$cur") ); return
  fi
  local kids; kids="$(_perch_next "$path")"
  if [ -z "$kids" ]; then kids="$(_perch_enum "$path") $(_perch_ref "$path")"; fi
  COMPREPLY=( $(compgen -W "$kids" -- "$cur") )
}
complete -F _perch perch

"""#
        return out
    }

    /// The shell functions both bash and zsh use: the words that can follow a path, its options, enum values and refs.
    private static func functions(_ t: CliTable) -> String {
        var out = "_perch_next() {\n  case \"$1\" in\n"
        out += "    \"\") echo \"\(words(children(t, [])))\" ;;\n"
        for c in t.commands where t.hasChildren(c.path) { out += "    \"\(c.name)\") echo \"\(words(children(t, c.path)))\" ;;\n" }
        out += "  esac\n}\n_perch_opts() {\n  case \"$1\" in\n"
        for c in t.commands where !c.shownOptions.isEmpty || (c.dryRun ?? false) || (c.async ?? false) {
            out += "    \"\(c.name)\") echo \"\(words(optionWords(c)))\" ;;\n"
        }
        out += "  esac\n}\n_perch_enum() {\n  case \"$1\" in\n"
        for c in t.commands { for o in c.shownOptions where o.enum != nil { out += "    \"\(c.name) --\(o.name)\") echo \"\(words(o.enum!))\" ;;\n" } }
        for c in t.commands {
            if let p = (c.positionals ?? []).first(where: { $0.enum != nil }), (c.positionals ?? []).contains(where: { $0.enum != nil && $0.type == "enum" }) {
                out += "    \"\(c.name)\") echo \"\(words(p.enum!))\" ;;\n"
            }
        }
        out += "  esac\n}\n"
        out += "_perch_ref() {\n  case \"$1\" in\n"
        for c in t.commands where (c.positionals ?? []).contains(where: { ["workspace", "macro", "device", "job"].contains($0.ref ?? "") }) {
            let kind = (c.positionals ?? []).first { $0.ref != nil }!.ref!
            out += "    \"\(c.name)\") perch \(kind) list --quiet 2>/dev/null ;;\n"
        }
        out += "  esac\n}\n"
        return out
    }

    // MARK: fish

    private static func fish(_ t: CliTable) -> String {
        var out = "# perch completion for fish (generated by: perch completion fish)\ncomplete -c perch -f\n"
        for g in globalOptions { out += "complete -c perch -l \(g.dropFirst(2))\n" }
        for top in t.commands where top.path.count == 1 {
            out += "complete -c perch -n '__fish_use_subcommand' -a '\(top.path[0])' -d '\(esc(top.summary))'\n"
        }
        for c in t.commands where c.path.count >= 2 {
            let parent = c.path[c.path.count - 2]
            out += "complete -c perch -n '__fish_seen_subcommand_from \(parent); and not __fish_seen_subcommand_from \(c.path.last!)' -a '\(c.path.last!)' -d '\(esc(c.summary))'\n"
        }
        for c in t.commands {
            for o in c.shownOptions {
                let enumPart = o.enum != nil ? " -a '\(words(o.enum!))' -r" : (o.type == "bool" ? "" : " -r")
                out += "complete -c perch -n '__fish_seen_subcommand_from \(c.path.last!)' -l \(o.name)\(enumPart) -d '\(esc(o.description ?? ""))'\n"
            }
        }
        return out
    }

    // MARK: PowerShell

    private static func powerShell(_ t: CliTable) -> String {
        var out = "# perch completion for PowerShell (generated by: perch completion powershell)\n$script:PerchTree = @{\n"
        out += "  '' = '\(words(children(t, [])))'\n"
        for c in t.commands where t.hasChildren(c.path) { out += "  '\(c.name)' = '\(words(children(t, c.path)))'\n" }
        out += "}\n$script:PerchOptions = @{\n"
        for c in t.commands where !c.shownOptions.isEmpty || (c.dryRun ?? false) || (c.async ?? false) { out += "  '\(c.name)' = '\(words(optionWords(c)))'\n" }
        out += "}\n$script:PerchEnums = @{\n"
        for c in t.commands { for o in c.shownOptions where o.enum != nil { out += "  '\(c.name) --\(o.name)' = '\(words(o.enum!))'\n" } }
        for c in t.commands {
            if let p = (c.positionals ?? []).first(where: { $0.enum != nil }), (c.positionals ?? []).contains(where: { $0.enum != nil && $0.type == "enum" }) {
                out += "  '\(c.name)' = '\(words(p.enum!))'\n"
            }
        }
        out += "}\n$script:PerchGlobal = '" + words(globalOptions) + "'\n"
        out += #"""
Register-ArgumentCompleter -Native -CommandName perch -ScriptBlock {
  param($wordToComplete, $commandAst, $cursorPosition)
  $words = @($commandAst.CommandElements | Select-Object -Skip 1 | ForEach-Object { $_.ToString() })
  if ($wordToComplete -ne '') { $words = $words[0..($words.Count - 2)] }
  $path = ''
  $prev = ''
  foreach ($w in $words) {
    if ($w.StartsWith('-')) { $prev = $w; continue }
    $prev = ''
    $path = (@($path, $w) | Where-Object { $_ }) -join ' '
  }
  $last = if ($words.Count -gt 0) { $words[-1] } else { '' }
  $enum = $script:PerchEnums["$path $last"]
  if (-not $enum -and $last.StartsWith('-')) { $enum = $null }
  if ($enum) { $candidates = $enum -split ' ' }
  elseif ($wordToComplete.StartsWith('-')) { $candidates = (($script:PerchOptions[$path] + ' ' + $script:PerchGlobal) -split ' ') }
  else {
    $candidates = @()
    if ($script:PerchTree.ContainsKey($path)) { $candidates += $script:PerchTree[$path] -split ' ' }
    if ($script:PerchEnums.ContainsKey($path)) { $candidates += $script:PerchEnums[$path] -split ' ' }
  }
  $candidates | Where-Object { $_ -and $_ -like "$wordToComplete*" } | ForEach-Object { [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_) }
}

"""#
        return out
    }
}
